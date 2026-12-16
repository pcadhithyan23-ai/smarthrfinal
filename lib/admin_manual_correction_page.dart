import 'smarthr_review_dialog.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_error_messages.dart';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AdminManualCorrectionPage extends StatefulWidget {
  const AdminManualCorrectionPage({super.key});

  @override
  State<AdminManualCorrectionPage> createState() =>
      _AdminManualCorrectionPageState();
}

class _AdminManualCorrectionPageState
    extends State<AdminManualCorrectionPage> {
  final db = Supabase.instance.client;
  final reason = TextEditingController();
  final employeeSearch = TextEditingController();
  bool showEmployeeMatches = false;

  List<Map<String, dynamic>> employees = [];
  List<Map<String, dynamic>> sessions = [];
  List<Map<String, dynamic>> monthSessions = [];

  String? employeeId;
  String? selectedEmployeeName;
  String? selectedEmployeeCode;
  String? sessionId;
  String action = 'both';
  String? error;

  DateTime selectedDate = DateTime.now();
  DateTime visibleMonth =
      DateTime(DateTime.now().year, DateTime.now().month);

  TimeOfDay inTime = const TimeOfDay(hour: 9, minute: 0);
  TimeOfDay outTime = const TimeOfDay(hour: 18, minute: 0);

  bool dayChosen = false;
  bool loading = false;
  int _monthSeq = 0;

  @override
  void initState() {
    super.initState();
    loadEmployees();
  }

  @override
  void dispose() {
    reason.dispose();
    employeeSearch.dispose();
    bulkReason.dispose();
    super.dispose();
  }

  DateTime onDay(TimeOfDay t) => DateTime(
        selectedDate.year,
        selectedDate.month,
        selectedDate.day,
        t.hour,
        t.minute,
      );

  String formatDate(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/'
      '${d.month.toString().padLeft(2, '0')}/${d.year}';

  String formatTime(DateTime d) =>
      '${d.hour.toString().padLeft(2, '0')}:'
      '${d.minute.toString().padLeft(2, '0')}';

  DateTime? parsed(dynamic value) {
    if (value == null) return null;
    return DateTime.tryParse(value.toString())?.toLocal();
  }

  Future<void> loadEmployees() async {
    setState(() {
      loading = true;
      error = null;
    });

    try {
      final results = await Future.wait<List<Map<String, dynamic>>>([
        db
            .from('profiles')
            .select('id,full_name')
            .order('full_name')
            .limit(1000)
            .then((v) => List<Map<String, dynamic>>.from(v)),
        // Human-readable employee IDs are stored separately from auth UUIDs.
        // Search still works by name if the records query is unavailable.
        db
            .from('employee_records')
            .select('user_id,employee_code')
            .limit(2000)
            .then((v) => List<Map<String, dynamic>>.from(v))
            .catchError((_) => <Map<String, dynamic>>[]),
      ]);

      final loaded = results[0];
      final codes = <String, String>{};
      for (final record in results[1]) {
        final userId = record['user_id']?.toString();
        if (userId != null) {
          codes[userId] = record['employee_code']?.toString() ?? '';
        }
      }
      for (final employee in loaded) {
        employee['employee_code'] = codes[employee['id']?.toString()] ?? '';
      }
      if (!mounted) return;
      setState(() { employees = loaded; });
    } catch (e) {
      if (mounted) {
        setState(() => error = 'Cannot load employees: ${smartHrErrorMessage(e)}');
      }
    } finally {
      if (mounted) {
        setState(() => loading = false);
      }
    }
  }

  Future<void> loadMonth() async {
    if (employeeId == null) return;
    final seq = ++_monthSeq;

    setState(() {
      loading = true;
      error = null;
      sessions = [];
      monthSessions = [];
      sessionId = null;
      bulkSelectedIds.clear();
    });

    try {
      final first =
          DateTime(visibleMonth.year, visibleMonth.month, 1);
      final last =
          DateTime(visibleMonth.year, visibleMonth.month + 1, 1);

      final rows = await db
          .from('attendance_sessions')
          .select('id,clock_in,clock_out')
          .eq('user_id', employeeId!)
          .lt('clock_in', last.toUtc().toIso8601String())
          .or(
            'clock_out.gte.${first.toUtc().toIso8601String()},'
            'clock_out.is.null',
          )
          .order('clock_in', ascending: false)
          .limit(1000);

      if (!mounted || seq != _monthSeq) return;

      setState(() {
        monthSessions =
            List<Map<String, dynamic>>.from(rows);
      });

      if (dayChosen) {
        selectDay(selectedDate.day);
      }
    } catch (e) {
      if (mounted && seq == _monthSeq) {
        setState(() => error = 'Cannot load attendance: ${smartHrErrorMessage(e)}');
      }
    } finally {
      if (mounted && seq == _monthSeq) {
        setState(() => loading = false);
      }
    }
  }

  List<Map<String, dynamic>> sessionsFor(DateTime day) {
    final start = DateTime(day.year, day.month, day.day);
    final end = DateTime(
      day.year,
      day.month,
      day.day + 1,
    );

    return monthSessions.where((s) {
      final clockIn = parsed(s['clock_in']);
      final clockOut = parsed(s['clock_out']);

      return clockIn != null &&
          clockIn.isBefore(end) &&
          (clockOut == null || clockOut.isAfter(start));
    }).toList();
  }

  String dayStatus(DateTime day) {
    final rows = sessionsFor(day);

    if (rows.isEmpty) {
      final today = DateTime(
        DateTime.now().year,
        DateTime.now().month,
        DateTime.now().day,
      );

      return day.isBefore(today)
          ? 'No record / Absent'
          : 'No record';
    }

    if (rows.any((s) => s['clock_out'] == null)) {
      return 'Missing Out';
    }

    return 'Recorded';
  }

  Color statusColor(String status) {
    if (status == 'Missing Out') return Colors.red;
    if (status == 'Recorded') return Colors.green;
    return Colors.grey;
  }

  void selectDay(int day) {
    final date = DateTime(
      visibleMonth.year,
      visibleMonth.month,
      day,
    );

    final rows = sessionsFor(date);

    final startedToday = rows.where((s) {
      final start = parsed(s['clock_in']);

      return start != null &&
          start.year == date.year &&
          start.month == date.month &&
          start.day == date.day;
    }).toList();

    setState(() {
      selectedDate = date;
      dayChosen = true;
      sessions = rows;
      sessionId = null;
      action = 'both';
      error = null;

      inTime = const TimeOfDay(hour: 9, minute: 0);
      outTime = const TimeOfDay(hour: 18, minute: 0);

      // Never automatically select an overnight
      // session from a previous date.
      if (rows.length == 1 && startedToday.length == 1) {
        final s = startedToday.first;

        sessionId = s['id'].toString();

        final start = parsed(s['clock_in']);
        final end = parsed(s['clock_out']);

        if (start != null) {
          inTime = TimeOfDay.fromDateTime(start);
        }

        if (end != null) {
          outTime = TimeOfDay.fromDateTime(end);
        }

        action = end == null ? 'out' : 'both';
      }

      reason.clear();
    });
  }

  Future<void> changeMonth(int offset) async {
    final next = DateTime(
      visibleMonth.year,
      visibleMonth.month + offset,
    );

    final current = DateTime(
      DateTime.now().year,
      DateTime.now().month,
    );

    if (next.isAfter(current)) return;

    setState(() {
      visibleMonth = next;
      selectedDate = DateTime(next.year, next.month, 1);
      dayChosen = false;
      sessionId = null;
    });

    await loadMonth();
  }

  Future<void> pickTime(bool isIn) async {
    final t = await showTimePicker(
      context: context,
      initialTime: isIn ? inTime : outTime,
    );

    if (t == null || !mounted) return;

    setState(() {
      if (isIn) {
        inTime = t;
      } else {
        outTime = t;
      }
    });
  }

  Future<void> save() async {
    if (employeeId == null || !dayChosen || loading) return;
    if (reason.text.trim().isEmpty) { setState(() => error = 'Reason for correction is required.'); return; }
    if (selectedDate.isAfter(DateTime.now())) {
      setState(() => error = 'Future attendance dates cannot be corrected.');
      return;
    }



    if (sessionId == null && action != 'both') {
      setState(() {
        error = 'Select an existing session to correct '
            'only punch-in or punch-out.';
      });
      return;
    }

    if (sessionId == null && sessions.isNotEmpty) {
      setState(() {
        error = 'This date already contains an attendance '
            'session. Select the existing session to edit. '
            'Resolve overnight conflicts before adding '
            'another attendance record.';
      });
      return;
    }

    if (sessionId != null &&
        !sessions.any((s) => s['id'].toString() == sessionId)) {
      setState(() {
        error = 'Selected session is no longer available. '
            'Reload the calendar.';
      });
      return;
    }

    final newIn = onDay(inTime);
    var newOut = onDay(outTime);

    // Overnight shifts may finish the next day.
    if (action == 'both' && !newOut.isAfter(newIn)) {
      newOut = newOut.add(const Duration(days: 1));
    }

    if ((action == 'both' && !newOut.isAfter(newIn)) ||
        (action != 'in' && newOut.isAfter(DateTime.now())) ||
        (action != 'out' && newIn.isAfter(DateTime.now()))) {
      setState(() {
        error = 'Invalid attendance time. '
            'Please verify punch-in and punch-out.';
      });
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm Attendance Correction'),
        content: Text(
          'Employee: ${selectedEmployeeName ?? 'Unknown'}\n'
          'Employee ID: ${selectedEmployeeCode?.isNotEmpty == true ? selectedEmployeeCode : 'Not assigned'}\n'
          'Date: ${formatDate(selectedDate)}\n'
          'Correction: $action\n'
          'Punch In: ${formatTime(newIn)}\n'
          'Punch Out: ${formatTime(newOut)}\n\n'
          'This will update attendance and save an audit '
          'record. Original GPS evidence is preserved.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      loading = true;
      error = null;
    });

    try {
      await db.rpc(
        'admin_adjust_attendance',
        params: {
          'p_employee_id': employeeId,
          'p_session_id': sessionId,
          'p_action': action,
          'p_clock_in': action == 'out'
              ? null
              : newIn.toUtc().toIso8601String(),
          'p_clock_out': action == 'in'
              ? null
              : newOut.toUtc().toIso8601String(),
          'p_reason': reason.text.trim(),
        },
      );

      reason.clear();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Attendance updated successfully'),
          ),
        );
      }

      await loadMonth();
    } catch (e) {
      if (mounted) {
        setState(() {
          error = 'Adjustment failed: ${smartHrErrorMessage(e)}';
        });
      }
    } finally {
      if (mounted) {
        setState(() => loading = false);
      }
    }
  }


  List<Map<String, dynamic>> correctionRequests = [];
  List<Map<String, dynamic>> correctionAudit = [];
  String requestStatus = 'All';
  String historySearch = '';
  bool loadingActivity = false;
  String? activityError;

  Future<void> loadActivity() async {
    if (loadingActivity) return;
    setState(() { loadingActivity = true; activityError = null; });
    try {
      if (uiTab == 1) {
        final result = await db.from('attendance_corrections')
            .select('id,employee_id,session_id,correction_type,requested_attendance_date,requested_clock_in,requested_clock_out,requested_punch_time,reason,status,created_at')
            .order('created_at', ascending: false).limit(300);
        if (mounted) setState(() => correctionRequests = List<Map<String, dynamic>>.from(result));
      } else if (uiTab == 2) {
        final result = await db.from('audit_events')
            .select('id,actor_id,target_user_id,action,details,created_at')
            .order('created_at', ascending: false).limit(500);
        if (mounted) {
          setState(() => correctionAudit = List<Map<String, dynamic>>.from(result).where((e) {
          final action = '${e['action'] ?? ''}'.toLowerCase();
          return action.contains('attendance') || action.contains('correction') || action.contains('adjust');
        }).toList());
        }
      }
    } catch (e) {
      if (mounted) setState(() => activityError = 'Unable to load records: ${smartHrErrorMessage(e)}');
    } finally {
      if (mounted) setState(() => loadingActivity = false);
    }
  }

  Future<void> reviewRequest(String id, bool approve) async {
    final confirmed = await confirmSmartHrReview(context, subject: 'attendance correction', approve: approve);
    if (confirmed != true || !mounted) return;
    setState(() { loadingActivity = true; activityError = null; });
    try {
      try {
        await db.rpc('review_attendance_correction_v04', params: {'p_request_id': id, 'p_approve': approve});
      } on PostgrestException catch (rpcErr) {
        if (rpcErr.code != 'PGRST202' && rpcErr.code != '42883') rethrow;
        await db.rpc('review_attendance_correction', params: {'p_request_id': id, 'p_approve': approve});
      }
      if (!mounted) return;
      setState(() => loadingActivity = false);
      await loadActivity();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Correction request reviewed.')));
    } catch (e) {
      if (mounted) setState(() => activityError = 'Review failed: ${smartHrErrorMessage(e)}');
    } finally {
      if (mounted) setState(() => loadingActivity = false);
    }
  }

  String readableDate(dynamic raw) {
    final d = DateTime.tryParse('${raw ?? ''}')?.toLocal();
    return d == null ? '—' : '${formatDate(d)} ${formatTime(d)}';
  }

  Widget activityPanel() {
    if (uiTab == 1) {
      final rows = correctionRequests.where((r) => requestStatus == 'All' ||
        '${r['status'] ?? ''}'.toLowerCase() == requestStatus.toLowerCase()).toList();
      return panel('Correction Requests (${rows.length})', Icons.pending_actions_outlined,
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(spacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
            DropdownButton<String>(value: requestStatus,
              items: ['All', 'Pending', 'Approved', 'Rejected'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
              onChanged: (v) => setState(() => requestStatus = v ?? 'All')),
            OutlinedButton.icon(onPressed: loadingActivity ? null : loadActivity,
              icon: const Icon(Icons.refresh), label: const Text('Refresh')),
          ]),
          if (rows.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('No matching correction requests.')),
          ...rows.map((r) {
            final status = '${r['status'] ?? 'Unknown'}';
            final isPending = status.toLowerCase() == 'pending';
            final uid = '${r['employee_id'] ?? ''}';
            final matches = employees.where((e) => '${e['id']}' == uid);
            final emp = matches.isEmpty ? null : matches.first;
            return Card(elevation: 0, child: Padding(padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [Expanded(child: Text('${emp?['full_name'] ?? 'Employee'}  •  ${emp?['employee_code'] ?? 'Code not assigned'}',
                  style: const TextStyle(fontWeight: FontWeight.bold))), Chip(label: Text(status))]),
                Text('Requested: ${readableDate(r['created_at'])}'),
                Text('Type: ${r['correction_type'] ?? 'Punch correction'}'),
                if (r['correction_type'] == 'missing_in' || r['correction_type'] == 'missing_out') ...[
                  Text('Attendance date: ${r['requested_attendance_date'] ?? '—'}'),
                  Text('Requested punch time: ${readableDate(r['requested_punch_time'])}'),
                ] else ...[
                  Text('Clock In: ${readableDate(r['requested_clock_in'])}'),
                  Text('Clock Out: ${readableDate(r['requested_clock_out'])}'),
                ],
                Text('Reason: ${r['reason'] ?? '—'}'),
                if (isPending) Align(alignment: Alignment.centerRight, child: Wrap(spacing: 8, children: [
                  OutlinedButton(onPressed: loadingActivity ? null : () => reviewRequest('${r['id']}', false), child: const Text('Reject')),
                  FilledButton(onPressed: loadingActivity ? null : () => reviewRequest('${r['id']}', true), child: const Text('Approve')),
                ])),
              ])));
          }),
        ]));
    }
    final q = historySearch.trim().toLowerCase();
    final rows = correctionAudit.where((r) => q.isEmpty || '${r['action']} ${r['details']}'.toLowerCase().contains(q)).toList();
    return panel('Correction History (${rows.length})', Icons.history_outlined,
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SmartHrKeyboardField(decoration: const InputDecoration(labelText: 'Search action or details', prefixIcon: Icon(Icons.search), border: OutlineInputBorder()),
          onChanged: (v) => setState(() => historySearch = v)),
        const SizedBox(height: 10),
        Align(alignment: Alignment.centerRight, child: OutlinedButton.icon(onPressed: loadingActivity ? null : loadActivity,
          icon: const Icon(Icons.refresh), label: const Text('Refresh'))),
        if (rows.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('No correction audit records found.')),
        ...rows.map((r) => Card(elevation: 0, child: ExpansionTile(
          leading: const Icon(Icons.history, color: Color(0xFF0864F8)),
          title: Text('${r['action'] ?? 'Attendance update'}'.replaceAll('_', ' ')),
          subtitle: Text(readableDate(r['created_at'])),
          children: [Padding(padding: const EdgeInsets.all(14), child: SelectableText('Recorded details: ${r['details'] ?? {}}'))],
        ))),
      ]));
  }

  int uiTab = 0;
  int pageSize = 10;
  int currentPage = 0;
  String recordFilter = 'All';
  final Set<String> bulkSelectedIds = <String>{};
  final bulkReason = TextEditingController();
  bool bulkSaving = false;
  String bulkAction = 'in';
  TimeOfDay bulkInTime = const TimeOfDay(hour: 9, minute: 0);
  TimeOfDay bulkOutTime = const TimeOfDay(hour: 18, minute: 0);

  Widget panel(String title, IconData icon, Widget child, {Widget? action}) => Card(
    elevation: 0, margin: EdgeInsets.zero,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: Color(0xFFE1E8F5))),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.fromLTRB(18, 16, 18, 12), child: Row(children: [
        Icon(icon, color: const Color(0xFF0864F8)), const SizedBox(width: 9),
        Expanded(child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Color(0xFF101E4B)))),
        if (action != null) action,
      ])), const Divider(height: 1), Padding(padding: const EdgeInsets.all(16), child: child),
    ]),
  );

  Widget correctionEditor() => panel('Correct Attendance', Icons.edit_calendar_outlined,
    Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (employeeId == null) const Padding(padding: EdgeInsets.all(12), child: Text('Select an employee from the search to begin.')),
      if (employeeId != null) ...[
        Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: const Color(0xFFF0F5FF), borderRadius: BorderRadius.circular(12)),
          child: Row(children: [const CircleAvatar(child: Icon(Icons.person)), const SizedBox(width: 12), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(selectedEmployeeName ?? 'Employee', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            Text(selectedEmployeeCode?.isNotEmpty == true ? selectedEmployeeCode! : 'Employee code not assigned'),
          ]))])),
        const SizedBox(height: 16),
        OutlinedButton.icon(icon: const Icon(Icons.calendar_month), label: Text(dayChosen ? formatDate(selectedDate) : 'Select attendance date'),
          onPressed: loading ? null : () async {
            final now = DateTime.now();
            final date = await showDatePicker(context: context, initialDate: selectedDate.isAfter(now) ? now : selectedDate,
              firstDate: DateTime(2020), lastDate: now);
            if (date == null || !mounted) return;
            final changed = date.year != visibleMonth.year || date.month != visibleMonth.month;
            setState(() { visibleMonth = DateTime(date.year, date.month); selectedDate = date; dayChosen = false; });
            if (changed) await loadMonth();
            if (mounted) selectDay(date.day);
          }),
        if (dayChosen) ...[
          const SizedBox(height: 10), Text('Attendance status: ${dayStatus(selectedDate)}', style: const TextStyle(fontWeight: FontWeight.w600)),
          if (sessions.isNotEmpty) ...[
            const SizedBox(height: 10), const Text('Select existing session', style: TextStyle(fontWeight: FontWeight.w700)),
            RadioGroup<String>(
              groupValue: sessionId,
              onChanged: (value) {
                if (loading || value == null) return;
                final session = sessions.where((s) => s['id'].toString() == value).firstOrNull;
                if (session == null) return;
                final start = parsed(session['clock_in']);
                final end = parsed(session['clock_out']);
                setState(() {
                  sessionId = value;
                  if (start != null) inTime = TimeOfDay.fromDateTime(start);
                  if (end != null) outTime = TimeOfDay.fromDateTime(end);
                  action = end == null ? 'out' : 'both'; error = null;
                });
              },
              child: Column(children: sessions.map((session) {
                final start = parsed(session['clock_in']);
                final end = parsed(session['clock_out']);
                return RadioListTile<String>(dense: true, contentPadding: EdgeInsets.zero,
                  enabled: !loading, value: session['id'].toString(),
                  title: Text('${start == null ? '--' : formatTime(start)} – ${end == null ? 'Missing Out' : formatTime(end)}'));
              }).toList()),
            ),
          ],
          if (sessions.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('No recorded session. Add only after verifying attendance.')),
          OutlinedButton.icon(onPressed: loading ? null : () => setState(() {sessionId = null; action = 'both'; error = null;}),
            icon: const Icon(Icons.add), label: const Text('Add attendance for absent day')),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(key: ValueKey('correction-$sessionId-$action'), initialValue: action,
            decoration: const InputDecoration(labelText: 'Correction Type', border: OutlineInputBorder()),
            items: [if (sessionId == null) const DropdownMenuItem(value: 'both', child: Text('Add In & Out')),
              if (sessionId != null) ...const [DropdownMenuItem(value: 'both', child: Text('Correct Both Times')),
                DropdownMenuItem(value: 'in', child: Text('Correct In Time')),
                DropdownMenuItem(value: 'out', child: Text('Correct Out Time'))]],
            onChanged: loading ? null : (value) { if (value != null) setState(() => action = value); }),
          const SizedBox(height: 12),
          if (action != 'out') OutlinedButton.icon(onPressed: loading ? null : () => pickTime(true), icon: const Icon(Icons.login), label: Text('In Time  ${inTime.format(context)}')),
          if (action != 'in') ...[const SizedBox(height: 8), OutlinedButton.icon(onPressed: loading ? null : () => pickTime(false), icon: const Icon(Icons.logout), label: Text('Out Time  ${outTime.format(context)}'))],
          const SizedBox(height: 12),
          SmartHrKeyboardField(controller: reason, onChanged: (_) => setState(() {}), maxLines: 3, maxLength: 1000, decoration: const InputDecoration(labelText: 'Reason for Correction *', hintText: 'Explain the verified reason', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          Row(children: [Expanded(child: OutlinedButton.icon(onPressed: loading ? null : () { selectDay(selectedDate.day); }, icon: const Icon(Icons.restart_alt), label: const Text('Reset'))),
            const SizedBox(width: 8), Expanded(child: FilledButton.icon(onPressed: loading || reason.text.trim().isEmpty ? null : save, icon: const Icon(Icons.check), label: const Text('Save Correction')))]),
        ],
      ],
    ]));

  Future<void> submitBulkCorrections() async {
    if (bulkSaving || loading || employeeId == null || bulkSelectedIds.isEmpty) return;
    final explanation = bulkReason.text.trim();
    if (explanation.isEmpty) {
      setState(() => error = 'Bulk correction requires a reason.');
      return;
    }
    final selected = monthSessions.where((r) => bulkSelectedIds.contains('${r['id']}')).toList();
    if (selected.length != bulkSelectedIds.length) {
      setState(() => error = 'Attendance records changed. Refresh and select again.');
      return;
    }
    // Bulk correction is restricted to existing sessions. Every change is
    // individually validated and passed through the existing audited RPC.
    final changes = <Map<String, dynamic>>[];
    for (final row in selected) {
      final originalIn = parsed(row['clock_in']);
      final originalOut = parsed(row['clock_out']);
      if (originalIn == null) {
        setState(() => error = 'A selected record has no valid punch-in.');
        return;
      }
      final proposedIn = DateTime(originalIn.year, originalIn.month, originalIn.day,
          bulkInTime.hour, bulkInTime.minute);
      final outDate = originalOut ?? originalIn;
      var proposedOut = DateTime(outDate.year, outDate.month, outDate.day,
          bulkOutTime.hour, bulkOutTime.minute);
      if (bulkAction == 'both' && !proposedOut.isAfter(proposedIn)) {
        proposedOut = proposedOut.add(const Duration(days: 1));
      }
      if ((bulkAction != 'out' && proposedIn.isAfter(DateTime.now())) ||
          (bulkAction != 'in' && proposedOut.isAfter(DateTime.now())) ||
          (bulkAction == 'both' && !proposedOut.isAfter(proposedIn)) ||
          (bulkAction == 'out' && !proposedOut.isAfter(originalIn)) ||
          (bulkAction == 'in' && originalOut != null && !originalOut.isAfter(proposedIn))) {
        setState(() => error = 'Invalid bulk time for ${formatDate(originalIn)}. Review selected sessions.');
        return;
      }
      changes.add({'id': '${row['id']}', 'in': proposedIn, 'out': proposedOut});
    }
    final accepted = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Confirm bulk attendance correction'),
      content: Text('Employee: ${selectedEmployeeName ?? 'Employee'}\n'
        'Existing sessions: ${changes.length}\n'
        'Correction: $bulkAction\n'
        'Reason: $explanation\n\n'
        'Each session will be updated separately through the audited correction workflow. '
        'If an update fails, earlier successful updates cannot be automatically rolled back.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirm changes'))],
    ));
    if (accepted != true || !mounted) return;
    setState(() { bulkSaving = true; error = null; });
    var completed = 0;
    String? failure;
    try {
      for (final item in changes) {
        try {
          await db.rpc('admin_adjust_attendance', params: {
            'p_employee_id': employeeId,
            'p_session_id': item['id'],
            'p_action': bulkAction,
            'p_clock_in': bulkAction == 'out' ? null : (item['in'] as DateTime).toUtc().toIso8601String(),
            'p_clock_out': bulkAction == 'in' ? null : (item['out'] as DateTime).toUtc().toIso8601String(),
            'p_reason': explanation,
          });
          completed++;
        } catch (e) {
          failure = 'Stopped after $completed of ${changes.length} updates: ${smartHrErrorMessage(e)}';
          break;
        }
      }
    } finally {
      if (mounted) {
        setState(() { bulkSaving = false; bulkSelectedIds.clear(); error = failure; });
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
          failure ?? '$completed attendance records corrected.')));
        await loadMonth();
      }
    }
  }

  Widget bulkCorrectionPanel() => panel('Bulk Correction', Icons.library_add_check_outlined,
    Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('${bulkSelectedIds.length} existing attendance sessions selected. Only the current employee can be edited.',
        style: const TextStyle(fontWeight: FontWeight.w600)),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(initialValue: bulkAction,
        decoration: const InputDecoration(labelText: 'Correction type', border: OutlineInputBorder()),
        items: const [DropdownMenuItem(value: 'in', child: Text('Correct In Time')),
          DropdownMenuItem(value: 'out', child: Text('Correct Out Time')),
          DropdownMenuItem(value: 'both', child: Text('Correct Both Times'))],
        onChanged: bulkSaving ? null : (v) => setState(() => bulkAction = v ?? 'in')),
      const SizedBox(height: 12),
      if (bulkAction != 'out') OutlinedButton.icon(icon: const Icon(Icons.login),
        label: Text('In Time: ${bulkInTime.format(context)}'),
        onPressed: bulkSaving ? null : () async {
          final time = await showTimePicker(context: context, initialTime: bulkInTime);
          if (time != null && mounted) setState(() => bulkInTime = time);
        }),
      if (bulkAction != 'in') OutlinedButton.icon(icon: const Icon(Icons.logout),
        label: Text('Out Time: ${bulkOutTime.format(context)}'),
        onPressed: bulkSaving ? null : () async {
          final time = await showTimePicker(context: context, initialTime: bulkOutTime);
          if (time != null && mounted) setState(() => bulkOutTime = time);
        }),
      const SizedBox(height: 12),
      SmartHrKeyboardField(controller: bulkReason, maxLines: 2, maxLength: 1000,
        decoration: const InputDecoration(labelText: 'Reason for all corrections *', border: OutlineInputBorder())),
      const SizedBox(height: 8),
      Wrap(spacing: 10, children: [
        OutlinedButton(onPressed: bulkSaving ? null : () => setState(() => bulkSelectedIds.clear()),
          child: const Text('Clear selection')),
        FilledButton.icon(onPressed: bulkSaving ? null : submitBulkCorrections,
          icon: const Icon(Icons.check_circle_outline),
          label: Text(bulkSaving ? 'Updating...' : 'Apply to ${bulkSelectedIds.length} records')),
      ]),
    ]));

  Widget recordTable() {
    final rows = monthSessions.where((session) {
      if (recordFilter == 'All') return true;
      final status = session['clock_out'] == null ? 'Missing Out' : 'Present';
      return status == recordFilter;
    }).toList();
    final start = currentPage * pageSize;
    final visible = rows.skip(start).take(pageSize).toList();
    return panel('Attendance Records (${rows.length})', Icons.fact_check_outlined,
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [const Text('Status: '), const SizedBox(width: 8),
          DropdownButton<String>(value: recordFilter, items: ['All', 'Present', 'Missing Out'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
            onChanged: (v) => setState(() { recordFilter = v ?? 'All'; currentPage = 0; })),
          const Spacer(), IconButton(tooltip: 'Refresh', onPressed: employeeId == null ? null : loadMonth, icon: const Icon(Icons.refresh))]),
        if (bulkSelectedIds.isNotEmpty) ...[bulkCorrectionPanel(), const SizedBox(height: 12)],
        if (employeeId == null) const Padding(padding: EdgeInsets.all(20), child: Text('Select an employee to view attendance records.')),
        if (employeeId != null && rows.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Text('No attendance records found for this month.')),
        if (visible.isNotEmpty) SingleChildScrollView(scrollDirection: Axis.horizontal, child: DataTable(
          headingRowColor: WidgetStateProperty.all(const Color(0xFFF0F5FF)),
          columns: [DataColumn(label: Checkbox(value: visible.isNotEmpty && visible.every((r) => bulkSelectedIds.contains('${r['id']}')), onChanged: loading || bulkSaving ? null : (checked) => setState(() { for (final r in visible) { if (checked == true) { bulkSelectedIds.add('${r['id']}'); } else { bulkSelectedIds.remove('${r['id']}'); } } }))), const DataColumn(label: Text('Emp. Code')), DataColumn(label: Text('Employee Name')),
            DataColumn(label: Text('Date')), DataColumn(label: Text('In Time')), DataColumn(label: Text('Out Time')),
            DataColumn(label: Text('Status')), DataColumn(label: Text('Action'))],
          rows: visible.map((session) {
            final startAt = parsed(session['clock_in']); final endAt = parsed(session['clock_out']);
            return DataRow(cells: [DataCell(Checkbox(value: bulkSelectedIds.contains('${session['id']}'), onChanged: loading || bulkSaving ? null : (checked) => setState(() { if (checked == true) { bulkSelectedIds.add('${session['id']}'); } else { bulkSelectedIds.remove('${session['id']}'); } }))), DataCell(Text(selectedEmployeeCode ?? '—')),
              DataCell(Text(selectedEmployeeName ?? 'Employee')),
              DataCell(Text(startAt == null ? '—' : formatDate(startAt))),
              DataCell(Text(startAt == null ? '—' : formatTime(startAt))),
              DataCell(Text(endAt == null ? '—' : formatTime(endAt))),
              DataCell(Text(endAt == null ? 'Missing Out' : 'Present')),
              DataCell(IconButton(icon: const Icon(Icons.edit_outlined, color: Color(0xFF0864F8)), tooltip: 'Edit record', onPressed: loading || startAt == null ? null : () async {
                final targetMonth = DateTime(startAt.year, startAt.month);
                final monthChanged = targetMonth.year != visibleMonth.year || targetMonth.month != visibleMonth.month;
                if (monthChanged) {
                  setState(() { visibleMonth = targetMonth; });
                  await loadMonth();
                  if (!mounted) return;
                }
                selectDay(startAt.day);
                setState(() { sessionId = session['id'].toString(); inTime = TimeOfDay.fromDateTime(startAt);
                  if (endAt != null) outTime = TimeOfDay.fromDateTime(endAt);
                  action = endAt == null ? 'out' : 'both'; uiTab = 0; });
              }))]);
          }).toList())),
        Row(children: [Text('Page ${currentPage + 1} of ${rows.isEmpty ? 1 : ((rows.length - 1) ~/ pageSize) + 1}'), const Spacer(),
          DropdownButton<int>(value: pageSize, items: [10, 25, 50].map((n) => DropdownMenuItem(value: n, child: Text('$n / page'))).toList(),
            onChanged: (v) => setState(() {pageSize = v ?? 10; currentPage = 0;})),
          IconButton(onPressed: currentPage > 0 ? () => setState(() => currentPage--) : null, icon: const Icon(Icons.chevron_left)),
          IconButton(onPressed: (currentPage + 1) * pageSize < rows.length ? () => setState(() => currentPage++) : null, icon: const Icon(Icons.chevron_right))]),
      ]));
  }

  @override
  Widget build(BuildContext context) {
    const navy = Color(0xFF101E4B);
    return Scaffold(
      backgroundColor: const Color(0xFFF2F6FF),
      appBar: AppBar(title: const Text('Manual Attendance Correction'), backgroundColor: const Color(0xFF0864F8), foregroundColor: Colors.white),
      body: LayoutBuilder(builder: (context, constraints) {
        final wide = constraints.maxWidth >= 980;
        return SingleChildScrollView(padding: const EdgeInsets.all(18), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Row(children: [Icon(Icons.edit_calendar_outlined, size: 32, color: Color(0xFF0864F8)), SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Manual Attendance Correction', style: TextStyle(fontSize: 23, fontWeight: FontWeight.w800, color: navy)),
              Text('View attendance records and make necessary corrections.'),
            ]))]),
          const SizedBox(height: 18),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final tab in [(Icons.edit_outlined, 'Attendance Correction'), (Icons.history_outlined, 'Correction Requests'), (Icons.receipt_long_outlined, 'Correction History')])
              ChoiceChip(label: Text(tab.$2), avatar: Icon(tab.$1, size: 18, color: uiTab == [(Icons.edit_outlined, 'Attendance Correction'), (Icons.history_outlined, 'Correction Requests'), (Icons.receipt_long_outlined, 'Correction History')].indexOf(tab) ? Colors.white : navy),
                selected: uiTab == [(Icons.edit_outlined, 'Attendance Correction'), (Icons.history_outlined, 'Correction Requests'), (Icons.receipt_long_outlined, 'Correction History')].indexOf(tab),
                selectedColor: const Color(0xFF0864F8), labelStyle: TextStyle(color: uiTab == [(Icons.edit_outlined, 'Attendance Correction'), (Icons.history_outlined, 'Correction Requests'), (Icons.receipt_long_outlined, 'Correction History')].indexOf(tab) ? Colors.white : navy),
                onSelected: (_) { setState(() => uiTab = [(Icons.edit_outlined, 'Attendance Correction'), (Icons.history_outlined, 'Correction Requests'), (Icons.receipt_long_outlined, 'Correction History')].indexOf(tab)); if (uiTab != 0) loadActivity(); }),
          ]),
          const SizedBox(height: 14),
          if (loading) const LinearProgressIndicator(),
          if (error != null) Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: SelectableText(error!, style: const TextStyle(color: Colors.red))),
          if (uiTab != 0) ...[
            if (loadingActivity) const LinearProgressIndicator(),
            if (activityError != null) Padding(padding: const EdgeInsets.all(10), child: SelectableText(activityError!, style: const TextStyle(color: Colors.red))),
            activityPanel(),
          ],
          if (uiTab == 0) ...[
            panel('Find Attendance Record', Icons.manage_search, Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SmartHrKeyboardField(controller: employeeSearch, decoration: InputDecoration(labelText: 'Employee', hintText: 'Search employee name or code',
                prefixIcon: const Icon(Icons.search), border: const OutlineInputBorder(),
                suffixIcon: IconButton(icon: const Icon(Icons.clear), onPressed: () => setState(() {employeeSearch.clear(); showEmployeeMatches = false; employeeId = null; sessions = []; monthSessions = []; dayChosen = false;}))),
                onTap: () => setState(() => showEmployeeMatches = true), onChanged: (_) => setState(() {
                  showEmployeeMatches = true; employeeId = null; selectedEmployeeName = null; selectedEmployeeCode = null;
                  sessions = []; monthSessions = []; sessionId = null; dayChosen = false;
                })),
              if (showEmployeeMatches && employeeSearch.text.trim().isNotEmpty) ...[
                const SizedBox(height: 6),
                ...employees.where((employee) {
                  final q = employeeSearch.text.trim().toLowerCase();
                  return (employee['full_name'] ?? '').toString().toLowerCase().contains(q) ||
                    (employee['employee_code'] ?? '').toString().toLowerCase().contains(q);
                }).take(7).map((employee) => ListTile(dense: true, leading: const Icon(Icons.person_outline),
                  title: Text((employee['full_name'] ?? 'Employee').toString()),
                  subtitle: Text((employee['employee_code'] ?? 'Not assigned').toString()),
                  onTap: () {setState(() {employeeId = employee['id'].toString(); selectedEmployeeName = (employee['full_name'] ?? 'Employee').toString();
                    selectedEmployeeCode = (employee['employee_code'] ?? '').toString(); employeeSearch.text = selectedEmployeeName!;
                    showEmployeeMatches = false; dayChosen = false; currentPage = 0;}); loadMonth();})),
              ],
              const SizedBox(height: 12),
              Row(children: [OutlinedButton.icon(onPressed: employeeId == null || loading ? null : () => changeMonth(-1), icon: const Icon(Icons.chevron_left), label: const Text('Previous')),
                const SizedBox(width: 8), Expanded(child: Text('${visibleMonth.month}/${visibleMonth.year}', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.bold))),
                OutlinedButton.icon(onPressed: employeeId == null || loading ? null : () => changeMonth(1), icon: const Icon(Icons.chevron_right), label: const Text('Next'))]),
            ])),
            const SizedBox(height: 14),
            if (wide) Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(flex: 7, child: recordTable()), const SizedBox(width: 14), Expanded(flex: 4, child: correctionEditor()),
            ]) else Column(children: [recordTable(), const SizedBox(height: 14), correctionEditor()]),
            const SizedBox(height: 12),
            const Text('Manual adjustments are audit-logged. Original GPS evidence is preserved.', style: TextStyle(fontSize: 12, color: Colors.black54)),
          ],
        ]));
      }),
    );
  }
}
