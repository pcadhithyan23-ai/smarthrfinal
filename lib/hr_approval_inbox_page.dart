import 'dart:convert';
import 'csv_export.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_permissions.dart';
import 'smarthr_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'leave_page.dart';
import 'admin_users_page.dart';
import 'overtime_page.dart';

/// Approval Center: concise request overview; approval actions stay in guarded pages.
class HrApprovalInboxPage extends StatefulWidget {
  const HrApprovalInboxPage({super.key});
  @override
  State<HrApprovalInboxPage> createState() => _HrApprovalInboxPageState();
}

class _HrApprovalInboxPageState extends State<HrApprovalInboxPage> {
  final db = Supabase.instance.client;
  List<Map<String, dynamic>> leave = [];
  List<Map<String, dynamic>> overtime = [];
  List<Map<String, dynamic>> registrations = [];
  String filter = 'all';
  String view = 'pending';
  String search = '';
  final TextEditingController searchController = TextEditingController();
  String historyStatus = 'all';
  String ageFilter = 'all';
  String sortOrder = 'newest';
  int batchPage = 0;
  DateTime? createdFrom;
  DateTime? createdThrough;
  int attentionThresholdDays = 3;
  bool showAttentionPanel = true;
  bool includeUnknownDatesInDraft = true;
  bool loading = false;
  String? error;
  int generation = 0;
  DateTime? lastUpdated;
  bool accountLookupFailed = false;
  bool leaveOtLookupFailed = false;
  bool preferencesLoaded = false;
  bool canReviewRequests = false;
  bool canReviewLeave = false;
  bool canReviewOt = false;
  bool canManageCompOff = false;
  String? preferencesWarning;
  Map<String, String> employeeNames = {};
  Map<String, String> employeeCodes = {};

  @override
  void initState() {
    super.initState();
    loadPreferences();
    refresh();
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  String? get preferencePrefix {
    final user = db.auth.currentUser;
    return user == null ? null : 'smarthr_hr_attention_${user.id}_';
  }

  Future<void> loadPreferences() async {
    final prefix = preferencePrefix;
    if (prefix == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || prefix != preferencePrefix) return;
      final threshold = prefs.getInt('${prefix}threshold');
      setState(() {
        attentionThresholdDays = const [1, 3, 7].contains(threshold)
            ? threshold! : 3;
        showAttentionPanel = prefs.getBool('${prefix}show') ?? true;
        includeUnknownDatesInDraft = prefs.getBool('${prefix}unknown') ?? true;
        preferencesLoaded = true;
        preferencesWarning = null;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
        preferencesLoaded = true;
        preferencesWarning = 'Could not load saved preferences on this device.';
      });
      }
    }
  }

  Future<void> savePreferences() async {
    final prefix = preferencePrefix;
    if (prefix == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('${prefix}threshold', attentionThresholdDays);
      await prefs.setBool('${prefix}show', showAttentionPanel);
      await prefs.setBool('${prefix}unknown', includeUnknownDatesInDraft);
      if (mounted) setState(() => preferencesWarning = null);
    } catch (_) {
      if (mounted) {
        setState(() => preferencesWarning =
          'Could not save preferences on this device.');
      }
    }
  }

  Future<void> refresh() async {
    if (!mounted) return;
    final request = ++generation;
    final requestedView = view;
    final sessionUserId = db.auth.currentUser?.id;
    setState(() {
      loading = true;
      error = null;
      canReviewRequests = false;
      canReviewLeave = false;
      canReviewOt = false;
      canManageCompOff = false;
      accountLookupFailed = false;
      leaveOtLookupFailed = false;
      // Never display prior snapshot as if it belonged to the new refresh.
      leave = [];
      overtime = [];
      registrations = [];
      lastUpdated = null;
    });
    try {
      Future<List<dynamic>> loadLeaveRows() async {
        const colsWithHalf =
            'id,employee_id,leave_type,start_date,end_date,reason,created_at,status,day_fraction,half_day_period';
        const colsBase =
            'id,employee_id,leave_type,start_date,end_date,reason,created_at,status';
        Future<List<dynamic>> run(String cols) {
          final q = db.from('leave_requests').select(cols);
          return (requestedView == 'pending'
                  ? q.eq('status', 'pending')
                  : q.neq('status', 'pending'))
              .order('created_at', ascending: false)
              .limit(200);
        }
        try {
          return await run(colsWithHalf);
        } catch (_) {
          return await run(colsBase);
        }
      }
      final overtimeQuery = db.from('overtime_requests')
          .select('id,employee_id,work_date,minutes,reason,status,created_at');
      if (db.auth.currentUser == null) {
        throw StateError('Session expired. Sign in again to view approvals.');
      }
      // The inbox must never pass review privileges to an employee.
      final actor = await db.from('profiles')
          .select('role,status').eq('id', db.auth.currentUser!.id).maybeSingle();
      final actorRole = actor?['role']?.toString().toLowerCase() ?? '';
      final actorStatus = actor?['status']?.toString().toLowerCase() ?? '';
      final customModules = actorRole == 'super_admin'
          ? null
          : await fetchMyCustomModules(db);
      final leaveAllowed = actorStatus == 'active' &&
          canManageModule(actorRole, customModules, 'Leave');
      final otAllowed = actorStatus == 'active' &&
          canManageModule(actorRole, customModules, 'OT');
      final compOffAllowed = actorStatus == 'active' &&
          canManageModule(actorRole, customModules, 'Comp Off');
      final reviewer = actorStatus == 'active' &&
          (actorRole == 'super_admin' || leaveAllowed || otAllowed);
      if (!reviewer) {
        throw StateError('Only authorized active HR, managers or administrators can review requests.');
      }
      final accountsFuture = () async {
        // Account approvals are restricted to Super Admin by the existing UI/RLS.
        // Do not block leave/OT inbox if this account cannot read profiles.
        final pendingAccounts = <Map<String, dynamic>>[];
        bool accountsUnavailable = false;
        try {
          if (actorRole == 'super_admin' && requestedView == 'pending') {
            final accounts = await db.from('profiles')
                .select('id,full_name,role,status')
                .eq('status', 'pending').order('id').limit(200);
            pendingAccounts.addAll(List<Map<String, dynamic>>.from(accounts));
          }
        } catch (_) {
          // Leave/OT inbox remains usable even when profiles access is restricted.
          accountsUnavailable = true;
        }
        return (accounts: pendingAccounts, unavailable: accountsUnavailable);
      }();
      final directoryFuture = () async {
        final names = <String, String>{};
        final codes = <String, String>{};
        try {
          final profiles = await db.from('profiles').select('id,full_name').limit(1000);
          for (final p in profiles) {
            final pid = p['id']?.toString();
            if (pid != null) names[pid] = p['full_name']?.toString() ?? 'Employee';
          }
        } catch (_) {}
        try {
          final records = await db.from('employee_records').select('user_id,employee_code').limit(2000);
          for (final r in records) {
            final uid = r['user_id']?.toString();
            final code = r['employee_code']?.toString().trim() ?? '';
            if (uid != null && code.isNotEmpty) codes[uid] = code;
          }
        } catch (_) {}
        return (names: names, codes: codes);
      }();

      final settled = await Future.wait<dynamic>([
        loadLeaveRows(),
        (requestedView == 'pending'
            ? overtimeQuery.eq('status', 'pending')
            : overtimeQuery.neq('status', 'pending'))
          .order('work_date', ascending: false).limit(200),
        accountsFuture,
        directoryFuture,
      ]);
      final acctData = settled[2] as ({List<Map<String, dynamic>> accounts, bool unavailable});
      final dirData = settled[3] as ({Map<String, String> names, Map<String, String> codes});
      final pendingAccounts = acctData.accounts;
      final accountsUnavailable = acctData.unavailable;
      if (!mounted || request != generation ||
          db.auth.currentUser?.id != sessionUserId) {
        return;
      }
      setState(() {
        canReviewRequests = reviewer;
        canReviewLeave = leaveAllowed;
        canReviewOt = otAllowed;
        canManageCompOff = compOffAllowed;
        registrations = pendingAccounts;
        accountLookupFailed = accountsUnavailable;
        employeeNames = dirData.names;
        employeeCodes = dirData.codes;
        lastUpdated = DateTime.now();
        leave = List<Map<String, dynamic>>.from(settled[0] as List);
        overtime = List<Map<String, dynamic>>.from(settled[1] as List);
      });
    } catch (e) {
      if (mounted && request == generation &&
          db.auth.currentUser?.id == sessionUserId) {
        setState(() {
          error = smartHrErrorMessage(e);
          leaveOtLookupFailed = true;
        });
      }
    } finally {
      if (mounted && request == generation) {
        if (db.auth.currentUser?.id != sessionUserId) {
          setState(() {
            leave = [];
            overtime = [];
            registrations = [];
            lastUpdated = null;
            canReviewRequests = false;
            error = 'Session changed. Refresh after signing in.';
            loading = false;
          });
        } else {
          setState(() => loading = false);
        }
      }
    }
  }

  Future<void> openRequests(bool isLeave) async {
    if (!canReviewRequests || db.auth.currentUser == null) return;
    final userId = db.auth.currentUser!.id;
    var leaveOk = false;
    var otOk = false;
    var compOffOk = false;
    try {
      final profile = await db.from('profiles')
          .select('role,status').eq('id', userId).maybeSingle();
      final role = profile?['role']?.toString().toLowerCase() ?? '';
      final status = profile?['status']?.toString().toLowerCase() ?? '';
      final customModules = role == 'super_admin'
          ? null
          : await fetchMyCustomModules(db);
      if (!mounted || db.auth.currentUser?.id != userId) return;
      leaveOk = status == 'active' && canManageModule(role, customModules, 'Leave');
      otOk = status == 'active' && canManageModule(role, customModules, 'OT');
      compOffOk = status == 'active' && canManageModule(role, customModules, 'Comp Off');
      final allowed = isLeave ? leaveOk : otOk;
      if (!allowed) {
        setState(() {
          canReviewLeave = leaveOk;
          canReviewOt = otOk;
          canManageCompOff = compOffOk;
          canReviewRequests = leaveOk || otOk || role == 'super_admin';
        });
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('${isLeave ? 'Leave' : 'OT'} approval access is not enabled for your account.'),
        ));
        return;
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(smartHrErrorMessageOr(e, 'Could not verify approval access. Try again.')),
      ));
      }
      return;
    }
    if (!mounted) return;
    await Navigator.push(context, MaterialPageRoute(
      builder: (_) => isLeave
          ? LeavePage(canReview: leaveOk, canManageCompOff: compOffOk)
          : OvertimePage(canReview: otOk),
    ));
    if (mounted) await refresh();
  }

  /// Verify the latest request status before opening an approval screen.
  /// Approval permissions are still enforced by the destination and database RLS.
  Future<void> openCurrentPendingRequest(
      Map<String, dynamic> request, {required bool isLeave}) async {
    final userId = db.auth.currentUser?.id;
    final id = request['id'];
    if (userId == null || id == null || !canReviewRequests) return;
    try {
      final table = isLeave ? 'leave_requests' : 'overtime_requests';
      final current = await db.from(table)
          .select('status').eq('id', id).maybeSingle();
      if (!mounted || db.auth.currentUser?.id != userId) return;
      if (current == null) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Request unavailable or access restricted. Refreshing.'),
        ));
        await refresh();
        return;
      }
      if (current['status']?.toString().toLowerCase() != 'pending') {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Request status changed. Refreshing the inbox.'),
        ));
        await refresh();
        return;
      }
      await openRequests(isLeave);
    } catch (e) {
      if (!mounted || db.auth.currentUser?.id != userId) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(smartHrErrorMessageOr(e, 'Could not verify request status. Please retry.')),
      ));
    }
  }

  /// Reconcile a loaded pending snapshot with current database statuses.
  /// This is a read-only preflight, not an approval or an automated notification.
  Future<void> verifyPendingSnapshot() async {
    final userId = db.auth.currentUser?.id;
    if (userId == null || !canReviewRequests || loading) return;
    final pendingLeave = leave.where((r) =>
        r['status']?.toString().toLowerCase() == 'pending').toList();
    final pendingOt = overtime.where((r) =>
        r['status']?.toString().toLowerCase() == 'pending').toList();
    if (pendingLeave.isEmpty && pendingOt.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('No loaded pending leave or OT requests to verify.'),
      ));
      return;
    }
    setState(() => loading = true);
    try {
      int changed = 0;
      int checked = 0;
      for (final entry in <MapEntry<String, List<Map<String, dynamic>>>>[
        MapEntry('leave_requests', pendingLeave),
        MapEntry('overtime_requests', pendingOt),
      ]) {
        final ids = entry.value.map((r) => r['id']).where((id) => id != null)
            .toList();
        if (ids.isEmpty) continue;
        final current = await db.from(entry.key).select('id,status').inFilter('id', ids);
        if (!mounted || db.auth.currentUser?.id != userId) return;
        final statuses = <String, String>{
          for (final row in current)
            row['id'].toString(): row['status']?.toString().toLowerCase() ?? ''
        };
        for (final row in entry.value) {
          final id = row['id']?.toString();
          if (id == null) continue;
          checked++;
          if (statuses[id] != 'pending') changed++;
        }
      }
      if (!mounted || db.auth.currentUser?.id != userId) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Verified $checked loaded requests; $changed changed or inaccessible. Refreshing inbox.'),
      ));
      // refresh() manages its own loading state and generation.
      setState(() => loading = false);
      await refresh();
    } catch (e) {
      if (!mounted || db.auth.currentUser?.id != userId) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(smartHrErrorMessageOr(e, 'Verification incomplete. Check connectivity and permissions.')),
      ));
    } finally {
      if (mounted && db.auth.currentUser?.id == userId) {
        setState(() => loading = false);
      }
    }
  }

  String _employeeLabel(Object? rawId) {
    final id = rawId?.toString() ?? '';
    if (id.isEmpty) return 'Unknown';
    final name = employeeNames[id];
    final code = employeeCodes[id];
    if (name != null && code != null) return '$name ($code)';
    if (name != null) return name;
    if (code != null) return code;
    return 'Employee';
  }

  /// Inspect one request without changing its status or granting new permissions.
  Future<void> showRequestDetails(Map<String, dynamic> request,
      {required bool isLeave}) async {
    final fields = isLeave
        ? <String>['id', 'employee_id', 'status', 'leave_type', 'start_date',
            'end_date', 'reason', 'created_at']
        : <String>['id', 'employee_id', 'status', 'work_date', 'minutes',
            'reason', 'created_at'];
    final lines = fields.map((key) {
      final val = key == 'employee_id'
          ? _employeeLabel(request[key])
          : (request[key] ?? 'Not available');
      final label = key == 'employee_id' ? 'employee' : key.replaceAll('_', ' ');
      return '$label: $val';
    }).join('\n');
    final pending = request['status']?.toString().toLowerCase() == 'pending';
    if (!mounted) return;
    await showDialog<void>(context: context, builder: (dialogContext) =>
      AlertDialog(
        title: Text(isLeave ? 'Leave request details' : 'OT request details'),
        content: SingleChildScrollView(child: SelectableText('$lines\nTriage: ${triageLabel(request)}')),
        actions: [
          if (pending) TextButton.icon(
            onPressed: () async {
              final kind = isLeave ? 'leave' : 'overtime';
              final id = request['id']?.toString() ?? 'Unknown';
              final employee = _employeeLabel(request['employee_id']);
              final created = DateTime.tryParse(
                  request['created_at']?.toString() ?? '');
              final age = created == null || created.isAfter(DateTime.now())
                  ? 'unknown'
                  : '${DateTime.now().difference(created).inDays} days';
              final draft = 'SmartHr approval follow-up (manual draft)\n'
                  'Request type: $kind\n'
                  'Request ID: $id\n'
                  'Employee ID: $employee\n'
                  'Pending age: $age\n'
                  'Snapshot: ${lastUpdated?.toLocal().toIso8601String() ?? 'unknown'}\n'
                  'Please review this pending request in SmartHr.\n'
                  'This is a copied draft, not a sent notification.';
              await Clipboard.setData(ClipboardData(text: draft));
              if (dialogContext.mounted) Navigator.pop(dialogContext);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Follow-up draft copied; not sent')));
              }
            },
            icon: const Icon(Icons.notifications_none_outlined),
            label: const Text('Copy follow-up'),
          ),
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: lines));
              if (dialogContext.mounted) Navigator.pop(dialogContext);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Request details copied')));
              }
            },
            icon: const Icon(Icons.copy_outlined),
            label: const Text('Copy details'),
          ),
          if (pending) TextButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              openCurrentPendingRequest(request, isLeave: isLeave);
            },
            child: const Text('Open approval page'),
          ),
          TextButton(onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Close')),
        ],
      ),
    );
  }

  /// UI-only triage category, not a company SLA or notification.
  String triageLabel(Map<String, dynamic> row) {
    if (row['status']?.toString().toLowerCase() != 'pending') {
      return 'Not pending';
    }
    final created = DateTime.tryParse(row['created_at']?.toString() ?? '');
    if (created == null || created.isAfter(DateTime.now())) return 'Date unknown';
    final age = DateTime.now().difference(created).inDays;
    if (age >= 7) return '7+ days';
    if (age >= 3) return '3-6 days';
    return 'Under 3 days';
  }

  String csvCell(Object? value) {
    final text = (value ?? '').toString();
    // Spreadsheet applications may interpret user-entered values as formulas.
    // Prefix dangerous leading characters before exporting to CSV.
    final trimmed = text.trimLeft();
    final safe = (text.isNotEmpty && '\t\r'.contains(text[0])) ||
            (trimmed.isNotEmpty && '=+-@'.contains(trimmed[0]))
        ? "'$text" : text;
    return '"${safe.replaceAll('"', '""')}"';
  }

  String exportCsv({
    required List<Map<String, dynamic>> leaveRows,
    required List<Map<String, dynamic>> overtimeRows,
    required List<Map<String, dynamic>> accountRows,
  }) {
    final lines = <String>[
      'type,id,employee_id,status,date,detail,reason,created_at,pending_age_days,triage_category',
    ];
    void add(List<Object?> values) => lines.add(values.map(csvCell).join(','));
    int? age(Map<String, dynamic> row) {
      final created = DateTime.tryParse(row['created_at']?.toString() ?? '');
      if (created == null || created.isAfter(DateTime.now())) return null;
      return DateTime.now().difference(created).inDays;
    }
    for (final row in leaveRows) {
      final eid = row['employee_id']?.toString() ?? '';
      add(['leave', row['id'], employeeCodes[eid] ?? employeeNames[eid] ?? 'ID unavailable', row['status'],
        row['start_date'], '${row['leave_type'] ?? ''} to ${row['end_date'] ?? ''}',
        row['reason'], row['created_at'], row['status'] == 'pending' ? age(row) : null, triageLabel(row)]);
    }
    for (final row in overtimeRows) {
      final eid = row['employee_id']?.toString() ?? '';
      add(['overtime', row['id'], employeeCodes[eid] ?? employeeNames[eid] ?? 'ID unavailable', row['status'],
        row['work_date'], '${row['minutes'] ?? ''} minutes', row['reason'],
        row['created_at'], row['status'] == 'pending' ? age(row) : null, triageLabel(row)]);
    }
    for (final row in accountRows) {
      add(['employee_account', row['id'], row['full_name'] ?? 'Pending user', 'pending', '',
        '${row['full_name'] ?? ''} (${row['role'] ?? ''})', '', '', '', 'Date unknown']);
    }
    return '\uFEFF${lines.join('\r\n')}\r\n';
  }

  @override
  Widget build(BuildContext context) {
    int? requestAgeDays(Map<String, dynamic> r) {
      final created = DateTime.tryParse(r['created_at']?.toString() ?? '');
      if (created == null || created.isAfter(DateTime.now())) return null;
      return DateTime.now().difference(created).inDays;
    }
    bool matches(Map<String, dynamic> r) {
      if (createdFrom != null || createdThrough != null) {
        final created = DateTime.tryParse(r['created_at']?.toString() ?? '')?.toLocal();
        if (created == null) return false;
        final createdDay = DateTime(created.year, created.month, created.day);
        if (createdFrom != null && createdDay.isBefore(createdFrom!)) return false;
        if (createdThrough != null && createdDay.isAfter(createdThrough!)) return false;
      }
      if (view == 'pending' && ageFilter != 'all') {
        final days = requestAgeDays(r);
        if (ageFilter == 'unknown') {
          if (days != null) return false;
        } else {
          if (days == null) return false;
          if (ageFilter == 'under3' && days >= 3) return false;
          if (ageFilter == '3to6' && (days < 3 || days >= 7)) return false;
          if (ageFilter == '3' && days < 3) return false;
          if (ageFilter == '7' && days < 7) return false;
        }
      }

      if (view == 'history' && historyStatus != 'all' &&
          r['status']?.toString().toLowerCase() != historyStatus) {
        return false;
      }
      final query = search.trim().toLowerCase();
      if (query.isEmpty) return true;
      final eid = r['employee_id']?.toString() ?? '';
      return [employeeNames[eid], employeeCodes[eid], r['id'], r['full_name'], r['role'], r['reason'], r['leave_type'],
        r['start_date'], r['end_date'], r['work_date'], r['status']]
          .any((v) => (v?.toString().toLowerCase() ?? '').contains(query));
    }
    int compareRequests(Map<String, dynamic> a, Map<String, dynamic> b) {
      final first = DateTime.tryParse(a['created_at']?.toString() ?? '');
      final second = DateTime.tryParse(b['created_at']?.toString() ?? '');
      if (first == null && second == null) return 0;
      if (first == null) return 1;
      if (second == null) return -1;
      return sortOrder == 'oldest' ? first.compareTo(second) : second.compareTo(first);
    }
    final matchingLeave = leave.where(matches).toList()..sort(compareRequests);
    final matchingOt = overtime.where(matches).toList()..sort(compareRequests);
    final visibleAccounts = filter == 'all' || filter == 'accounts';
    // Profile creation time is not selected; do not guess account age.
    final matchingAccounts = ageFilter == 'all' && createdFrom == null && createdThrough == null
        ? registrations.where(matches).toList()
        : <Map<String, dynamic>>[];
    final visibleLeave = filter == 'all' || filter == 'leave';
    final visibleOt = filter == 'all' || filter == 'overtime';
    final visibleCount = (visibleLeave ? matchingLeave.length : 0) +
        (visibleOt ? matchingOt.length : 0) +
        (view == 'pending' && visibleAccounts ? matchingAccounts.length : 0);
    // Pages are scoped to the currently loaded, permission-visible filtered rows.
    final batchEntries = <String>[
      if (visibleLeave)
        ...matchingLeave.map((r) => 'Leave | ${r['id'] ?? 'unknown'} | ${triageLabel(r)}'),
      if (visibleOt)
        ...matchingOt.map((r) => 'OT | ${r['id'] ?? 'unknown'} | ${triageLabel(r)}'),
    ];
    final batchPageCount = (batchEntries.length + 29) ~/ 30;
    final effectiveBatchPage = batchPageCount == 0 ? 0 :
        (batchPage >= batchPageCount ? batchPageCount - 1 : batchPage);
    // Local attention indicators only: no push, email, or database notification.
    final pendingWithDates = [...leave, ...overtime];
    final overdueSeven = pendingWithDates.where((r) {
      final created = DateTime.tryParse(r['created_at']?.toString() ?? '');
      return created != null && !created.isAfter(DateTime.now()) &&
          DateTime.now().difference(created).inDays >= 7;
    }).length;
    final unknownAge = pendingWithDates.where((r) =>
        DateTime.tryParse(r['created_at']?.toString() ?? '') == null).length;
    final pendingTotal = leave.length + overtime.length + registrations.length;
    final thresholdCount = pendingWithDates.where((r) {
      final age = requestAgeDays(r);
      return age != null && age >= attentionThresholdDays;
    }).length;
    final hasLoadError = leaveOtLookupFailed || accountLookupFailed;
    final atLimit = leave.length >= 200 || overtime.length >= 200 ||
        registrations.length >= 200;
    final pendingSummary = 'SmartHr HR inbox (loaded snapshot)\n'
        'Leave: ${leave.length}\n'
        'OT: ${overtime.length}\n'
        'Employee accounts: ${registrations.length}\n'
        'Last refreshed: ${lastUpdated?.toLocal().toIso8601String() ?? 'Never'}\n'
        'Scope: first 200 visible items per type, subject to RLS. '
        'This is not a company-wide total.';
    String timestamp(DateTime date) =>
        '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')} '
        '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
    return Scaffold(
      appBar: AppBar(title: const Text('Approval Center'), actions: [
        IconButton(tooltip: 'Refresh', onPressed: loading ? null : refresh,
          icon: const Icon(Icons.refresh)),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
      SmartHrReveal(delayMs: 70, child: const SmartHrSectionHeader(title: 'Requests & Approvals', subtitle: 'Review pending requests and history', icon: Icons.fact_check_rounded)),
        const SizedBox(height: 12),
        if (loading) const LinearProgressIndicator(),
        if (error != null || hasLoadError)
          ListTile(leading: const Icon(Icons.warning_amber_outlined),
            title: const Text('Some requests could not be loaded'),
            trailing: TextButton(onPressed: loading ? null : refresh, child: const Text('Retry'))),
        if (atLimit) const Text('Showing the latest 200 requests per category.'),
        SmartHrResponsiveGrid(
          mobileColumns: 3,
          tabletColumns: 3,
          desktopColumns: 3,
          spacing: 8,
          runSpacing: 8,
          children: [
            SmartHrCompactMetricChip(label: view == 'pending' ? 'Pending' : 'History', value: '${leave.length + overtime.length + registrations.length}'),
            SmartHrCompactMetricChip(label: 'Leave', value: '${leave.length}', accent: const Color(0xFF0284C7)),
            SmartHrCompactMetricChip(label: 'OT', value: '${overtime.length}', accent: const Color(0xFFD97706)),
          ],
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          isExpanded: true,
          key: ValueKey('view-$view'),
          initialValue: view,
          decoration: const InputDecoration(labelText: 'Request status'),
          items: const [
            DropdownMenuItem(value: 'pending', child: Text('Pending requests', maxLines: 1, overflow: TextOverflow.ellipsis)),
            DropdownMenuItem(value: 'history', child: Text('Non-pending history', maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (value) {
            if (value != null && value != view) {
              setState(() {
                view = value;
                ageFilter = 'all';
                historyStatus = 'all';
                batchPage = 0;
                leave = [];
                overtime = [];
                registrations = [];
                lastUpdated = null;
              });
              refresh();
            }
          },
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          isExpanded: true,
          key: ValueKey('type-$filter'),
          initialValue: filter,
          decoration: const InputDecoration(labelText: 'Request type'),
          items: const [
            DropdownMenuItem(value: 'all', child: Text('All types', maxLines: 1, overflow: TextOverflow.ellipsis)),
            DropdownMenuItem(value: 'accounts', child: Text('Employee accounts', maxLines: 1, overflow: TextOverflow.ellipsis)),
            DropdownMenuItem(value: 'leave', child: Text('Leave only', maxLines: 1, overflow: TextOverflow.ellipsis)),
            DropdownMenuItem(value: 'overtime', child: Text('OT only', maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (value) { if (value != null) setState(() => filter = value); },
        ),
        Card(child: ExpansionTile(
          title: const Text('Advanced filters'),
          leading: const Icon(Icons.filter_list),
          childrenPadding: const EdgeInsets.all(12),
          children: [
        const SizedBox(height: 12),
        Text('Request date',
            style: Theme.of(context).textTheme.titleMedium),
        SmartHrResponsiveGrid(
          mobileColumns: 2,
          tabletColumns: 3,
          desktopColumns: 3,
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: createdFrom ?? DateTime.now(),
                  firstDate: DateTime(2000),
                  lastDate: DateTime.now().add(const Duration(days: 1)),
                );
                if (picked != null && mounted) setState(() => createdFrom = picked);
              },
              icon: const Icon(Icons.event, size: 18),
              label: Text(
                createdFrom == null ? 'From date' : '${createdFrom!.year}-${createdFrom!.month}-${createdFrom!.day}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: createdThrough ?? DateTime.now(),
                  firstDate: DateTime(2000),
                  lastDate: DateTime.now().add(const Duration(days: 1)),
                );
                if (picked != null && mounted) setState(() => createdThrough = picked);
              },
              icon: const Icon(Icons.event_available, size: 18),
              label: Text(
                createdThrough == null ? 'Through date' : '${createdThrough!.year}-${createdThrough!.month}-${createdThrough!.day}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            OutlinedButton.icon(
              onPressed: () => setState(() {
                createdFrom = null;
                createdThrough = null;
                ageFilter = 'all';
                historyStatus = 'all';
                filter = 'all';
                sortOrder = 'newest';
                search = '';
                searchController.clear();
                batchPage = 0;
              }),
              icon: const Icon(Icons.filter_alt_off_outlined, size: 18),
              label: const Text('Reset all filters', maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
        if (createdFrom != null && createdThrough != null &&
            createdFrom!.isAfter(createdThrough!))
          const Text('Date range is reversed; no requests will match.'),
        
        const SizedBox(height: 12),
        SmartHrKeyboardField(
          controller: searchController,
          decoration: const InputDecoration(
            labelText: 'Search requests',
            hintText: 'Employee ID, request, reason or date',
            prefixIcon: Icon(Icons.search),
            border: OutlineInputBorder(),
          ),
          onChanged: (value) => setState(() => search = value),
        ),
        if (view == 'pending') ...[
          const SizedBox(height: 12),
          Text('Pending age', style: Theme.of(context).textTheme.titleMedium),
          Wrap(spacing: 8, runSpacing: 6, children: [
            ActionChip(
              avatar: const Icon(Icons.priority_high, size: 18),
              label: const Text('7+ days overdue'),
              onPressed: () => setState(() {
                ageFilter = '7';
                filter = 'all';
                sortOrder = 'oldest';
                batchPage = 0;
              }),
            ),
            ActionChip(
              avatar: const Icon(Icons.schedule, size: 18),
              label: const Text('3+ days pending'),
              onPressed: () => setState(() {
                ageFilter = '3';
                filter = 'all';
                sortOrder = 'oldest';
                batchPage = 0;
              }),
            ),
            ActionChip(
              avatar: const Icon(Icons.help_outline, size: 18),
              label: const Text('Unknown request dates'),
              onPressed: () => setState(() {
                ageFilter = 'unknown';
                filter = 'all';
                batchPage = 0;
              }),
            ),
            ActionChip(
              avatar: const Icon(Icons.restart_alt, size: 18),
              label: const Text('All pending ages'),
              onPressed: () => setState(() {
                ageFilter = 'all';
                batchPage = 0;
              }),
            ),
          ]),
          
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            isExpanded: true,
            key: ValueKey('age-$ageFilter'),
            initialValue: ageFilter,
            decoration: const InputDecoration(labelText: 'Request age (leave / OT only)'),
            items: const [
              DropdownMenuItem(value: 'all', child: Text('Any age', maxLines: 1, overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(value: 'under3', child: Text('Under 3 days', maxLines: 1, overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(value: '3to6', child: Text('3–6 days', maxLines: 1, overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(value: '3', child: Text('3+ days pending', maxLines: 1, overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(value: '7', child: Text('7+ days pending', maxLines: 1, overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(value: 'unknown', child: Text('Unknown / future creation date', maxLines: 1, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (value) {
              if (value != null) setState(() => ageFilter = value);
            },
          ),
          const Text('Age is calculated from request creation time where available. '
              'Use Unknown to inspect missing or future dates. This is not an SLA or automatic reminder.'),
        ],
        if (view == 'history') ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            isExpanded: true,
            key: ValueKey('history-$historyStatus'),
            initialValue: historyStatus,
            decoration: const InputDecoration(labelText: 'History status'),
            items: const [
              DropdownMenuItem(value: 'all', child: Text('All non-pending statuses', maxLines: 1, overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(value: 'approved', child: Text('Approved', maxLines: 1, overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(value: 'rejected', child: Text('Rejected', maxLines: 1, overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(value: 'cancelled', child: Text('Cancelled', maxLines: 1, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (value) {
              if (value != null) setState(() => historyStatus = value);
            },
          ),
        ],
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          isExpanded: true,
          key: ValueKey('sort-$sortOrder'),
          initialValue: sortOrder,
          decoration: const InputDecoration(labelText: 'Sort by date'),
          items: const [
            DropdownMenuItem(value: 'newest', child: Text('Newest first', maxLines: 1, overflow: TextOverflow.ellipsis)),
            DropdownMenuItem(value: 'oldest', child: Text('Oldest first (pending triage)', maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (value) { if (value != null) setState(() => sortOrder = value); },
        ),
        
        
        if (loading) const LinearProgressIndicator(),
        if (view == 'history') const ListTile(
          leading: Icon(Icons.info_outline),
          title: Text('History is not an audit log'),
          subtitle: Text('Approval actor, timestamp and changes are not verified here.'),
        ),
        if (error != null) Padding(padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text('Unable to load requests: $error',
            style: TextStyle(color: Theme.of(context).colorScheme.error))),
        if (error != null) TextButton.icon(onPressed: refresh,
          icon: const Icon(Icons.refresh), label: const Text('Retry loading')),
          ],
        )),
        const SizedBox(height: 8),
        Text('$visibleCount matching requests', style: Theme.of(context).textTheme.titleMedium),
        if (view == 'pending' && visibleAccounts) ...[
          const SizedBox(height: 12),
          const Text('Pending employee account approvals',
              style: TextStyle(fontWeight: FontWeight.bold)),
          const Text('Super Admin only. Open Account Management to approve or reject.'),
          if (matchingAccounts.isEmpty) const ListTile(
            title: Text('No pending accounts visible')),
          for (final account in matchingAccounts)
            Card(child: ListTile(
              leading: const Icon(Icons.person_add_alt_1_outlined),
              title: Text(account['full_name']?.toString() ?? 'Unnamed account'),
              subtitle: Text('Account ID: ${account['id']} • Role: ${account['role']}'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.push(context, MaterialPageRoute(
                    builder: (_) => const AdminUsersPage()));
                if (mounted) await refresh();
              },
            )),
        ],
        if (visibleLeave) ...[
          const SizedBox(height: 16),
          Text('Leave requests', style: Theme.of(context).textTheme.titleLarge),
          for (final r in matchingLeave)
            Card(child: ListTile(
              leading: const Icon(Icons.event_available_outlined),
              title: Text(
                (double.tryParse('${r['day_fraction'] ?? 1}') ?? 1.0) < 0.99
                    ? '${r['leave_type'] ?? 'Leave'} • ${r['start_date']} (0.5 day • ${r['half_day_period'] == 'second_half' ? 'Second half' : 'First half'})'
                    : '${r['leave_type'] ?? 'Leave'} • ${r['start_date']} – ${r['end_date']}',
              ),
              subtitle: Text('Status: ${r['status'] ?? 'Unknown'} • ${_employeeLabel(r['employee_id'])}\n${r['reason'] ?? ''}\n${view == 'pending' ? 'Pending age' : 'Age since creation'}: ${requestAgeDays(r)?.toString() ?? 'Unknown'} days'),
              isThreeLine: true,
              trailing: const Icon(Icons.info_outline),
              onTap: () => showRequestDetails(r, isLeave: true),
            )),
          if (!loading && error == null && matchingLeave.isEmpty)
            const ListTile(title: Text('No matching leave requests visible')),
        ],
        if (visibleOt) ...[
          const SizedBox(height: 16),
          Text('OT requests', style: Theme.of(context).textTheme.titleLarge),
          for (final r in matchingOt)
            Card(child: ListTile(
              leading: const Icon(Icons.more_time_outlined),
              title: Text('OT • ${r['work_date'] ?? 'Date unknown'}'),
              subtitle: Text('Status: ${r['status'] ?? 'Unknown'} • ${_employeeLabel(r['employee_id'])} • '
                '${r['minutes'] ?? '?'} minutes\n${r['reason'] ?? ''}\n${view == 'pending' ? 'Pending age' : 'Age since creation'}: ${requestAgeDays(r)?.toString() ?? 'Unknown'} days'),
              isThreeLine: true,
              trailing: const Icon(Icons.info_outline),
              onTap: () => showRequestDetails(r, isLeave: false),
            )),
          if (!loading && error == null && matchingOt.isEmpty)
            const ListTile(title: Text('No matching OT requests visible')),
        ],
        const SizedBox(height: 12),
        Card(child: ExpansionTile(
          title: const Text('Reports & follow-up tools'),
          leading: const Icon(Icons.assessment_outlined),
          childrenPadding: const EdgeInsets.all(12),
          children: [
        Text(view == 'pending'
            ? 'Pending requests visible to your account. Tap a request for details, then open its existing approval page.'
            : 'Non-pending request history visible to your account. Tap a request for read-only details. This is not a full audit trail.'),
        if (atLimit) const ListTile(
          leading: Icon(Icons.info_outline),
          title: Text('Request list may be truncated'),
          subtitle: Text('At least one request type reached its 200-row limit. '
              'Search, counts, and CSV export only cover loaded records.'),
        ),
        if (error != null) ListTile(
          leading: const Icon(Icons.error_outline),
          title: const Text('Approval data could not be loaded'),
          subtitle: Text(error!),
          trailing: TextButton(onPressed: loading ? null : refresh,
            child: const Text('Retry')),
        ),
        if (hasLoadError) const ListTile(
          leading: Icon(Icons.warning_amber_outlined),
          title: Text('Some request data may be missing'),
          subtitle: Text('Do not use this snapshot as a complete approval count.'),
        ),
        if (lastUpdated != null)
          Text('Last refreshed: ${timestamp(lastUpdated!)} (device time)'),
        if (view == 'pending')
          Text('Loaded pending items: $pendingTotal (not a company-wide total)'),
        if (view == 'pending' && !loading && lastUpdated != null) ...[
          const SizedBox(height: 8),
          Text('Pending request triage (loaded leave / OT only)',
              style: Theme.of(context).textTheme.titleMedium),
          SmartHrResponsiveGrid(
            mobileColumns: 2,
            tabletColumns: 4,
            desktopColumns: 4,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final category in const ['7+ days', '3-6 days', 'Under 3 days', 'Date unknown'])
                SmartHrCompactMetricChip(
                  label: category,
                  value: '${[...leave, ...overtime].where((r) => triageLabel(r) == category).length}',
                ),
            ],
          ),
          const Text('Age categories are informational only; no SLA, automatic escalation or notification is configured.'),
        ],
        Text('Matching visible items: $visibleCount'),
        if (view == 'history' && !loading && lastUpdated != null)
          SmartHrResponsiveGrid(
            mobileColumns: 3,
            tabletColumns: 3,
            desktopColumns: 3,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final status in const ['approved', 'rejected', 'cancelled'])
                SmartHrCompactMetricChip(
                  label: status[0].toUpperCase() + status.substring(1),
                  value: '${[...leave, ...overtime].where((r) => r['status']?.toString().toLowerCase() == status).length}',
                ),
            ],
          ),

        if (view == 'pending') ...[
          const SizedBox(height: 12),
          Text('Attention preferences (saved on this device)',
              style: Theme.of(context).textTheme.titleMedium),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Show pending request attention summary'),
            subtitle: const Text('On-screen only; no automatic notifications are sent.'),
            value: showAttentionPanel,
            onChanged: preferencesLoaded ? (value) {
              setState(() => showAttentionPanel = value);
              savePreferences();
            } : null,
          ),
          DropdownButtonFormField<int>(
            isExpanded: true,
            key: ValueKey('attention-$attentionThresholdDays'),
            initialValue: attentionThresholdDays,
            decoration: const InputDecoration(labelText: 'Attention threshold'),
            items: const [
              DropdownMenuItem(value: 1, child: Text('1+ day pending', maxLines: 1, overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(value: 3, child: Text('3+ days pending', maxLines: 1, overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(value: 7, child: Text('7+ days pending', maxLines: 1, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (value) {
              if (value != null && preferencesLoaded) {
                setState(() => attentionThresholdDays = value);
                savePreferences();
              }
            },
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Mention requests with unknown age in copied draft'),
            value: includeUnknownDatesInDraft,
            onChanged: preferencesLoaded ? (value) {
              setState(() => includeUnknownDatesInDraft = value ?? true);
              savePreferences();
            } : null,
          ),
          const Text('Preferences are saved locally per signed-in user on this device. They do not sync across devices and do not send notifications.'),
          if (preferencesWarning != null) Text(preferencesWarning!,
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
        if (view == 'pending' && !loading && lastUpdated != null) ...[
          const SizedBox(height: 12),
          ExpansionTile(
            leading: const Icon(Icons.assessment_outlined),
            title: const Text('Approval priority report'),
            subtitle: const Text('Leave and overtime aging by type; loaded snapshot only'),
            children: [
              Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFDCE7F5)),
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    headingRowColor: WidgetStateProperty.all(const Color(0xFFDCEAFF)),
                    columns: const [
                      DataColumn(label: Text('Age')),
                      DataColumn(label: Text('Leave')),
                      DataColumn(label: Text('OT')),
                    ],
                    rows: [
                      for (var idx = 0; idx < 4; idx++)
                        () {
                          const cats = ['7+ days', '3-6 days', 'Under 3 days', 'Date unknown'];
                          final category = cats[idx];
                          return DataRow(
                            color: smartHrZebraRowColor(idx),
                            cells: [
                              DataCell(Text(category, style: const TextStyle(fontWeight: FontWeight.w600))),
                              DataCell(Text('${leave.where((r) => triageLabel(r) == category).length}')),
                              DataCell(Text('${overtime.where((r) => triageLabel(r) == category).length}')),
                            ],
                          );
                        }(),
                    ],
                  ),
                ),
              ),
              const ListTile(
                dense: true,
                title: Text('Review oldest requests first'),
                subtitle: Text('Showing available requests. No approvals have been changed.'),
              ),
              TextButton.icon(
                onPressed: hasLoadError ? null : () async {
                  final lines = <String>[
                    'SmartHr approval priority report (manual draft)',
                    'Snapshot: ${lastUpdated!.toLocal().toIso8601String()}',
                    for (final category in const [
                      '7+ days', '3-6 days', 'Under 3 days', 'Date unknown'
                    ])
                      '$category | Leave: ${leave.where((r) => triageLabel(r) == category).length} | OT: ${overtime.where((r) => triageLabel(r) == category).length}',
                    'Review in SmartHr. No messages were sent.',
                    'Partial loaded snapshot only; RLS and 200-row limits apply.',
                  ];
                  await Clipboard.setData(ClipboardData(text: lines.join('\n')));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Priority report copied; not sent')),
                    );
                  }
                },
                icon: const Icon(Icons.copy_all_outlined),
                label: const Text('Copy priority report'),
              ),
            ],
          ),
        ],
        if (view == 'pending' && showAttentionPanel && lastUpdated != null && !loading) ...[
          const SizedBox(height: 8),
          Text('Attention summary (loaded leave / OT only)',
              style: Theme.of(context).textTheme.titleMedium),
          SmartHrResponsiveGrid(
            mobileColumns: 3,
            tabletColumns: 3,
            desktopColumns: 3,
            spacing: 8,
            runSpacing: 8,
            children: [
              SmartHrCompactMetricChip(label: '$attentionThresholdDays+ d', value: '$thresholdCount'),
              SmartHrCompactMetricChip(label: '7+ d', value: '$overdueSeven', accent: const Color(0xFFDC2626)),
              SmartHrCompactMetricChip(label: 'Unknown', value: '$unknownAge', accent: const Color(0xFF64748B)),
            ],
          ),
          const Text('These are on-screen indicators, not delivered notifications. '
              'Age is based on device time and available creation timestamps.'),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: hasLoadError ? null : () async {
                final summary = 'SmartHr pending approval follow-up (manual draft)\n'
                    'Leave requests loaded: ${leave.length}\n'
                    'OT requests loaded: ${overtime.length}\n'
                    'Pending $attentionThresholdDays+ days: $thresholdCount\n'
                    'Pending 7+ days: $overdueSeven\n'
                    '${includeUnknownDatesInDraft ? 'Unknown creation date: $unknownAge' : ''}'
                    '${includeUnknownDatesInDraft ? '\n' : ''}'
                    'Snapshot: ${lastUpdated?.toLocal().toIso8601String()}\n'
                    'Please review pending approvals in SmartHr. '
                    'This message was copied, not sent. '
                    'Counts reflect loaded, permission-visible records only.';
                await Clipboard.setData(ClipboardData(text: summary));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Manual follow-up draft copied; not sent')));
                }
              },
              icon: const Icon(Icons.content_copy_outlined),
              label: const Text('Copy HR follow-up draft'),
            ),
          ),
        ],

        // Batch follow-up is a clipboard-only draft, never a sent notification.
        // It respects the active filters and the loaded/RLS-visible snapshot.
        if (view == 'pending' && !loading && lastUpdated != null) ...[
          const SizedBox(height: 8),
          ExpansionTile(
            title: const Text('Batch follow-up drafts'),
            subtitle: const Text('Copy filtered pending leave / overtime IDs; manual sending only'),
            children: [
              const ListTile(
                leading: Icon(Icons.privacy_tip_outlined),
                title: Text('No automatic delivery or status changes'),
                subtitle: Text('The draft includes request IDs and type, not employee names, reasons, or sensitive leave details.'),
              ),
              ListTile(
                title: Text('Filtered leave: ${visibleLeave ? matchingLeave.length : 0}; '
                    'overtime: ${visibleOt ? matchingOt.length : 0}'),
                subtitle: const Text('Up to 30 entries per draft; search/date/age/type filters apply. '
                    'Accounts are excluded because they use a separate approval flow.'),
              ),
              if (batchPageCount > 0)
                ListTile(
                  title: Text('Draft page ${effectiveBatchPage + 1} of $batchPageCount'),
                  subtitle: const Text('30 request IDs per page. Change pages to copy all matching loaded IDs.'),
                  trailing: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                    IconButton(
                      tooltip: 'Previous draft page',
                      onPressed: effectiveBatchPage == 0 ? null : () =>
                          setState(() => batchPage = effectiveBatchPage - 1),
                      icon: const Icon(Icons.chevron_left),
                    ),
                    IconButton(
                      tooltip: 'Next draft page',
                      onPressed: effectiveBatchPage >= batchPageCount - 1 ? null : () =>
                          setState(() => batchPage = effectiveBatchPage + 1),
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ]),
                ),
              // Copying all IDs is still a local clipboard operation; no messages sent.
              TextButton.icon(
                onPressed: hasLoadError || batchEntries.isEmpty ||
                    (createdFrom != null && createdThrough != null &&
                        createdFrom!.isAfter(createdThrough!))
                    ? null : () async {
                  final draft = 'SmartHr pending approvals - all filtered IDs (manual draft)\n'
                      'Snapshot: ${lastUpdated!.toLocal().toIso8601String()}\n'
                      '${batchEntries.length} loaded matching requests\n'
                      '${batchEntries.join('\n')}\n'
                      'Manual follow-up only; not sent. Data may be incomplete '
                      'due to RLS or the 200-record per-type load limit.';
                  await Clipboard.setData(ClipboardData(text: draft));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('All filtered IDs copied; not sent')));
                  }
                },
                icon: const Icon(Icons.copy_all),
                label: Text('Copy all ${batchEntries.length} filtered request IDs'),
              ),
              TextButton.icon(
                onPressed: hasLoadError ||
                    (createdFrom != null && createdThrough != null &&
                      createdFrom!.isAfter(createdThrough!)) ||
                    ((visibleLeave ? matchingLeave.length : 0) +
                     (visibleOt ? matchingOt.length : 0)) == 0
                    ? null : () async {
                  final start = effectiveBatchPage * 30;
                  final selected = batchEntries.skip(start).take(30).toList();
                  final draft = 'SmartHr filtered approval follow-up (manual draft)\n'
                      'Snapshot: ${lastUpdated!.toLocal().toIso8601String()}\n'
                      'Page ${effectiveBatchPage + 1} of $batchPageCount; '
                      '${selected.length} of ${batchEntries.length} matching loaded requests\n'
                      '${selected.join('\n')}\n'
                      'Please review these requests in SmartHr.\n'
                      'Not sent. Data is permission-visible and limited to loaded records.';
                  await Clipboard.setData(ClipboardData(text: draft));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Batch follow-up draft copied; not sent')));
                  }
                },
                icon: const Icon(Icons.copy_all_outlined),
                label: const Text('Copy current batch page'),
              ),
            ],
          ),
        ],

        // Export scope information; this is a loaded, filtered snapshot only.
        if (!loading && lastUpdated != null) ...[
          const SizedBox(height: 8),
          ExpansionTile(
            title: const Text('Loaded-record export scope & validation'),
            subtitle: Text('$visibleCount matching records from the loaded snapshot'),
            children: [
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: const Text('CSV contains only currently loaded, filtered rows'),
                subtitle: Text('Leave: ${visibleLeave ? matchingLeave.length : 0}; '
                    'OT: ${visibleOt ? matchingOt.length : 0}; '
                    'Accounts: ${view == 'pending' && visibleAccounts ? matchingAccounts.length : 0}. '
                    'Maximum 200 loaded records per type; account records depend on permissions.'),
              ),
              if (atLimit) const ListTile(
                leading: Icon(Icons.warning_amber_outlined),
                title: Text('Truncated data risk'),
                subtitle: Text('One or more lists reached the server fetch limit. '
                    'This export must not be treated as a complete report.'),
              ),
              if (hasLoadError) const ListTile(
                leading: Icon(Icons.error_outline),
                title: Text('Export disabled due to incomplete data'),
              ),
              if (createdFrom != null && createdThrough != null &&
                  createdFrom!.isAfter(createdThrough!))
                const ListTile(
                  leading: Icon(Icons.error_outline),
                  title: Text('Invalid date range: start is after end'),
                ),
            ],
          ),
        ],
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: loading || hasLoadError || lastUpdated == null || visibleCount == 0 ||
              (createdFrom != null && createdThrough != null && createdFrom!.isAfter(createdThrough!))
                ? null : () async {
              final csv = exportCsv(
                leaveRows: visibleLeave ? matchingLeave : [],
                overtimeRows: visibleOt ? matchingOt : [],
                accountRows: view == 'pending' && visibleAccounts ? matchingAccounts : [],
              );
              try {
                await saveCsv(Uint8List.fromList(utf8.encode(csv)),
                    'smarthr_approval_center_filtered.csv');
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('$visibleCount filtered requests exported')));
                }
              } catch (error) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('CSV export failed: ${smartHrErrorMessage(error)}')));
                }
              }
            },
            icon: const Icon(Icons.table_rows_outlined),
            label: const Text('Download filtered CSV'),
          ),
        ),

        if (view == 'pending') Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: loading || hasLoadError || lastUpdated == null ? null : () async {
              await Clipboard.setData(ClipboardData(text: pendingSummary));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Loaded approval summary copied')));
              }
            },
            icon: const Icon(Icons.copy_outlined),
            label: const Text('Copy loaded approval summary'),
          ),
        ),
        if (accountLookupFailed && view == 'pending')
          const Text('Employee account lookup unavailable. Leave and OT requests may still be displayed.'),
          ],
        )),
      ]),
    );
  }
}
