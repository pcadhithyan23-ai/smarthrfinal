import 'smarthr_shift_resolver.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _displayMonth(DateTime date) => '${const ['January','February','March','April','May','June','July','August','September','October','November','December'][date.month - 1]} ${date.year}';

/// Read-only review of stored payroll inputs, not an independent payable-days engine.
class HrPayrollReadinessPage extends StatefulWidget {
  const HrPayrollReadinessPage({super.key});
  @override
  State<HrPayrollReadinessPage> createState() => _HrPayrollReadinessPageState();
}

class _HrPayrollReadinessPageState extends State<HrPayrollReadinessPage> {
  final db = Supabase.instance.client;
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month);
  bool loading = false;
  String? error;
  List<Map<String, dynamic>> runs = [];
  List<Map<String, dynamic>> items = [];
  Map<String, String> names = {};
  Map<String, String> employeeCodes = {};
  Map<String, double> approvedCalendarLeaveDays = {};
  String? leaveError;
  Map<String, Set<String>> paidLeaveDates = {};
  Map<String, Set<String>> unpaidLeaveDates = {};
  Map<String, Set<String>> ambiguousLeaveDates = {};
  Map<String, Map<String, Set<String>>> leaveTypesByDate = {};
  Map<String, Set<String>> punchedDates = {};
  Map<String, Set<String>> assignedDates = {};
  String? coverageError;
  Map<String, Set<int>> weeklyOffs = {};
  Map<String, Set<String>> holidayDates = {};
  Map<String, String?> employeeBranches = {};



  Map<String, Map<String, double>> leaveByType = {};
  final Set<String> paidTypes = {'casual', 'sick', 'earned', 'comp_off'};

  String reviewFilter = 'all';
  String exceptionFilter = 'all';
  String employeeSearch = '';
  String? selectedEmployee;
  String? runId;
  bool canEditPolicy = false;
  bool policySaving = false;
  String? policyMessage;
  bool policyLoaded = false;
  int _loadSeq = 0;

  void _recomputeLeaveDates(Map<String, Map<String, Set<String>>> dayTypes) {
    paidLeaveDates = {};
    unpaidLeaveDates = {};
    ambiguousLeaveDates = {};
    for (final entry in dayTypes.entries) {
      for (final day in entry.value.entries) {
        final hasPaid = day.value.any(paidTypes.contains);
        final hasUnpaid = day.value.any((t) => !paidTypes.contains(t));
        final target = hasPaid && hasUnpaid
            ? ambiguousLeaveDates
            : hasPaid
                ? paidLeaveDates
                : unpaidLeaveDates;
        target.putIfAbsent(entry.key, () => <String>{}).add(day.key);
      }
    }
  }

  Widget _summaryTile(String label, String number, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Theme.of(context).dividerColor),
      ),
      child: Row(children: [
        Icon(icon, size: 19), const SizedBox(width: 8),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(number, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
        ])),
      ]),
    );
  }

  Widget _reviewNote(IconData icon, String title, String description) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 19, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
          children: [Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(description, style: Theme.of(context).textTheme.bodySmall)])),
      ]),
    );
  }

  Future<void> savePolicy() async {
    final uid = db.auth.currentUser?.id;
    if (!canEditPolicy || policySaving || !policyLoaded || uid == null) return;
    setState(() { policySaving = true; policyMessage = null; });
    try {
      for (final type in const ['casual','sick','earned','comp_off','unpaid']) {
        await db.from('leave_type_policy').upsert({
          'leave_type': type,
          'is_paid': paidTypes.contains(type),
          'updated_at': DateTime.now().toUtc().toIso8601String(),
          'updated_by': uid,
        }, onConflict: 'leave_type');
      }
      if (mounted) setState(() => policyMessage = 'Company policy saved.');
    } catch (e) {
      if (mounted) setState(() => policyMessage = 'Save failed: ${smartHrErrorMessage(e)}');
    } finally {
      if (mounted) setState(() => policySaving = false);
    }
  }

  Future<void> loadPolicy() async {
    try {
      final id = db.auth.currentUser?.id;
      if (id == null) return;
      final profile = await db.from('profiles').select('role,status').eq('id', id).single();
      final policy = await db.from('leave_type_policy').select('leave_type,is_paid');
      if (!mounted) return;
      setState(() {
        canEditPolicy = profile['role'] == 'super_admin' && profile['status'] == 'active';
        paidTypes
          ..clear()
          ..addAll(policy.where((r) => r['is_paid'] == true)
              .map((r) => r['leave_type'].toString()));
        policyLoaded = true;
        _recomputeLeaveDates(leaveTypesByDate);
      });
    } catch (e) {
      if (mounted) {
        setState(() {
        policyLoaded = false;
        policyMessage = 'Policy unavailable right now. Please verify permissions or contact your HR administrator: ${smartHrErrorMessage(e)}';
      });
      }
    }
  }


  String get monthKey => '${month.year}-${month.month.toString().padLeft(2, '0')}-01';
  String value(dynamic v) => v == null ? '—' : v.toString();

  @override
  void initState() { super.initState(); load(); loadPolicy(); }

  Future<void> load() async {
    final seq = ++_loadSeq;
    setState(() { loading = true; selectedEmployee = null; error = null; coverageError = null; leaveError = null; });
    try {
      final start = DateTime(month.year, month.month, 1);
      final end = DateTime(month.year, month.month + 1, 1);
      final monthEndDay = DateTime(month.year, month.month + 1, 0);
      String dayKey(DateTime d) =>
          '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

      final runFuture = () async {
        final monthRuns = await db.from('payroll_runs')
            .select('id,pay_month,status,created_at')
            .eq('pay_month', monthKey)
            .order('created_at', ascending: false);
        final selected = monthRuns.isEmpty ? null : monthRuns.first['id'].toString();
        final allItems = <Map<String, dynamic>>[];
        if (selected != null) {
          for (var offset = 0; ; offset += 500) {
            final batch = await db.from('payroll_items')
                .select('employee_id,attended_days,expected_work_days,attendance_prorated,approved_overtime_minutes')
                .eq('run_id', selected).order('employee_id')
                .range(offset, offset + 499);
            allItems.addAll(List<Map<String, dynamic>>.from(batch));
            if (batch.length < 500) break;
          }
        }
        return (runs: monthRuns, selected: selected, items: allItems);
      }();

      final namesFuture = () async {
        final displayNames = <String, String>{};
        for (var offset = 0; ; offset += 500) {
          final batch = await db.from('profiles')
              .select('id,full_name').order('id').range(offset, offset + 499);
          for (final p in batch) {
            displayNames[p['id'].toString()] = (p['full_name'] ?? p['id']).toString();
          }
          if (batch.length < 500) break;
        }
        return displayNames;
      }();

      final codesFuture = () async {
        final codes = <String, String>{};
        try {
          for (var offset = 0; ; offset += 500) {
            final batch = await db.from('employee_records')
                .select('user_id,employee_code').order('user_id')
                .range(offset, offset + 499);
            for (final row in batch) {
              final code = row['employee_code']?.toString().trim() ?? '';
              if (code.isNotEmpty) codes[row['user_id'].toString()] = code;
            }
            if (batch.length < 500) break;
          }
        } catch (_) {
          // HR may lack employee record read permission; never display UUID as code.
        }
        return codes;
      }();

      final leaveFuture = () async {
        final leaveDays = <String, double>{};
        final typedDays = <String, Map<String, double>>{};
        final dayTypes = <String, Map<String, Set<String>>>{};
        String? leaveLoadError;
        var hasHalfDayCols = true;
        try {
          for (var offset = 0; ; offset += 500) {
            try {
              final batch = await db.from('leave_requests')
                  .select(hasHalfDayCols
                      ? 'id,employee_id,start_date,end_date,leave_type,day_fraction,half_day_period'
                      : 'id,employee_id,start_date,end_date,leave_type')
                  .eq('status', 'approved')
                  .lte('start_date', dayKey(monthEndDay))
                  .gte('end_date', dayKey(start))
                  .order('employee_id').order('id').range(offset, offset + 499);
              for (final r in batch) {
                final id = r['employee_id']?.toString();
                final first = DateTime.tryParse(r['start_date']?.toString() ?? '');
                final last = DateTime.tryParse(r['end_date']?.toString() ?? '');
                if (id == null || first == null || last == null || last.isBefore(first)) continue;
                final frac = double.tryParse('${r['day_fraction'] ?? 1}') ?? 1.0;
                final dayWeight = (frac > 0 && frac < 1.0) ? frac : 1.0;
                var d = first.isBefore(start) ? start : first;
                final stop = last.isAfter(monthEndDay) ? monthEndDay : last;
                while (!d.isAfter(stop)) {
                  final date = dayKey(d);
                  leaveDays[id] = (leaveDays[id] ?? 0) + dayWeight;
                  final kind = r['leave_type']?.toString() ?? 'unknown';
                  dayTypes.putIfAbsent(id, () => {})
                      .putIfAbsent(date, () => <String>{}).add(kind);
                  final byType = typedDays.putIfAbsent(id, () => {});
                  byType[kind] = (byType[kind] ?? 0) + dayWeight;
                  d = DateTime(d.year, d.month, d.day + 1);
                }
              }
              if (batch.length < 500) break;
            } on PostgrestException catch (pe) {
              if (hasHalfDayCols && (pe.message.contains('day_fraction') || pe.code == '42703')) {
                hasHalfDayCols = false;
                leaveDays.clear();
                typedDays.clear();
                dayTypes.clear();
                offset = -500;
                continue;
              }
              rethrow;
            }
          }
        } catch (e) {
          leaveLoadError = 'Approved leave details unavailable: ${smartHrErrorMessage(e)}';
        }
        return (days: leaveDays, typedDays: typedDays, dayTypes: dayTypes, error: leaveLoadError);
      }();

      final coverageFuture = () async {
        var weeklyOffs = <String, Set<int>>{};
        var holidayDates = <String, Set<String>>{};
        var employeeBranches = <String, String?>{};
        final punches = <String, Set<String>>{};
        final assigned = <String, Set<String>>{};
        String? dayError;
        try {
          final punchesFuture = () async {
            for (var offset = 0; ; offset += 500) {
              final batch = await db.from('attendance_sessions')
                  .select('user_id,clock_in')
                  .gte('clock_in', start.toUtc().toIso8601String())
                  .lt('clock_in', end.toUtc().toIso8601String())
                  .order('clock_in').order('id').range(offset, offset + 499);
              for (final row in batch) {
                final id = row['user_id']?.toString();
                final time = DateTime.tryParse(row['clock_in']?.toString() ?? '');
                if (id != null && time != null) {
                  punches.putIfAbsent(id, () => <String>{}).add(dayKey(time.toLocal()));
                }
              }
              if (batch.length < 500) break;
            }
          }();
          final explicitFuture = () async {
            final explicitShiftRows = <Map<String, dynamic>>[];
            for (var offset = 0; ; offset += 500) {
              final batch = await db.from('shift_assignments')
                  .select('employee_id,work_date')
                  .gte('work_date', dayKey(start))
                  .lt('work_date', dayKey(end))
                  .order('work_date').order('id').range(offset, offset + 499);
              for (final row in batch) {
                final id = row['employee_id']?.toString();
                final date = row['work_date']?.toString();
                if (id != null && date != null) {
                  assigned.putIfAbsent(id, () => <String>{}).add(date);
                  explicitShiftRows.add({'employee_id': id, 'work_date': date});
                }
              }
              if (batch.length < 500) break;
            }
            return explicitShiftRows;
          }();

          await punchesFuture;
          final explicitShiftRows = await explicitFuture;
          // Payroll must see the same effective recurring shifts as the attendance reports.
          final explicitCount = explicitShiftRows.length;
          final scheduleContext = await smarthrFillRecurringShifts(
            db,
            explicitShiftRows,
            from: start,
            to: DateTime(end.year, end.month, end.day - 1),
          );
          for (final row in explicitShiftRows.skip(explicitCount)) {
            assigned.putIfAbsent(row['employee_id'].toString(), () => <String>{}).add(row['work_date'].toString());
          }
          weeklyOffs = scheduleContext.weeklyOff;
          holidayDates = scheduleContext.holidays;
          employeeBranches = scheduleContext.employeeBranch;
        } catch (e) {
          dayError = 'Attendance/shift day details unavailable: ${smartHrErrorMessage(e)}';
        }
        return (
          weeklyOffs: weeklyOffs,
          holidayDates: holidayDates,
          employeeBranches: employeeBranches,
          punches: punches,
          assigned: assigned,
          error: dayError,
        );
      }();

      final runResFuture = Future.wait<dynamic>([
        runFuture,
        namesFuture,
        codesFuture,
        leaveFuture,
        coverageFuture,
      ]);
      final settled = await runResFuture;
      if (!mounted || seq != _loadSeq) return;

      final runData = settled[0] as ({List<Map<String, dynamic>> runs, String? selected, List<Map<String, dynamic>> items});
      final displayNames = settled[1] as Map<String, String>;
      final codes = settled[2] as Map<String, String>;
      final leaveData = settled[3] as ({Map<String, double> days, Map<String, Map<String, double>> typedDays, Map<String, Map<String, Set<String>>> dayTypes, String? error});
      final covData = settled[4] as ({
        Map<String, Set<int>> weeklyOffs,
        Map<String, Set<String>> holidayDates,
        Map<String, String?> employeeBranches,
        Map<String, Set<String>> punches,
        Map<String, Set<String>> assigned,
        String? error,
      });

      setState(() {
        employeeCodes = codes;
        runs = List<Map<String, dynamic>>.from(runData.runs);
        runId = runData.selected;
        items = runData.items;
        names = displayNames;
        punchedDates = covData.punches;
        assignedDates = covData.assigned;
        coverageError = covData.error;
        weeklyOffs = covData.weeklyOffs;
        holidayDates = covData.holidayDates;
        employeeBranches = covData.employeeBranches;
        approvedCalendarLeaveDays = leaveData.days;
        leaveError = leaveData.error;
        leaveTypesByDate = leaveData.dayTypes;
        leaveByType = leaveData.typedDays;
        _recomputeLeaveDates(leaveData.dayTypes);
      });
    } catch (e) {
      if (mounted && seq == _loadSeq) {
        setState(() { error = smartHrErrorMessage(e); runs = []; items = []; runId = null; });
      }
    } finally {
      if (mounted && seq == _loadSeq) setState(() => loading = false);
    }
  }

  /// Unique scheduled days covered by punch OR paid leave.
  /// Read-only estimate; holiday, weekly-off and partial-day rules remain unverified.
  int? indicativeCoverage(Map<String, dynamic> item) {
    if (!policyLoaded || leaveError != null || coverageError != null) return null;
    final id = item['employee_id']?.toString() ?? '';
    final assigned = assignedDates[id] ?? <String>{};
    if (assigned.isEmpty) return null;
    final punches = punchedDates[id] ?? <String>{};
    final leaves = leaveTypesByDate[id] ?? <String, Set<String>>{};
    final covered = <String>{};
    for (final day in assigned) {
      final parsed = DateTime.tryParse(day);
      if (parsed == null) return null;
      if (weeklyOffs[id]?.contains(parsed.weekday) ?? false) continue;
      final branch = employeeBranches[id];
      if ((holidayDates['*']?.contains(day) ?? false) ||
          (branch != null && (holidayDates[branch]?.contains(day) ?? false))) {
        continue;
      }
      final types = leaves[day] ?? <String>{};
      if (types.any(paidTypes.contains) &&
          types.any((type) => !paidTypes.contains(type))) {
        return null;
      }
      if (punches.contains(day) || types.any(paidTypes.contains)) {
        covered.add(day);
      }
    }
    return covered.length;
  }

  int excludedRestDays(String id) {
    final branch = employeeBranches[id];
    return (assignedDates[id] ?? <String>{}).where((day) {
      final date = DateTime.tryParse(day);
      if (date == null) return false;
      return (weeklyOffs[id]?.contains(date.weekday) ?? false) ||
          (holidayDates['*']?.contains(day) ?? false) ||
          (branch != null && (holidayDates[branch]?.contains(day) ?? false));
    }).length;
  }

  int overlapDays(String id) {
    final punches = punchedDates[id] ?? <String>{};
    final assigned = assignedDates[id] ?? <String>{};
    final leaves = leaveTypesByDate[id] ?? <String, Set<String>>{};
    return assigned.where((d) =>
      punches.contains(d) && (leaves[d]?.any(paidTypes.contains) ?? false)).length;
  }

  /// Scheduled dates after configured rest days and mandatory holidays.
  /// This is a review denominator, NOT the payroll engine's work-day count.
  int? eligibleAssignedDays(String id) {
    if (coverageError != null) return null;
    final days = assignedDates[id];
    if (days == null || days.isEmpty) return null;
    return days.length - excludedRestDays(id);
  }

  /// Possible uncovered scheduled dates, not a definitive LOP balance.
  int? uncoveredAssignedDays(Map<String, dynamic> item) {
    final id = item['employee_id']?.toString() ?? '';
    final eligible = eligibleAssignedDays(id);
    final covered = indicativeCoverage(item);
    if (eligible == null || covered == null) return null;
    return (eligible - covered).clamp(0, eligible);
  }

  /// Review-only warnings. Do not use this output to calculate or post salary.
  List<String> payrollWarnings(Map<String, dynamic> item) {
    final id = item['employee_id']?.toString() ?? '';
    final warnings = <String>[];
    if (!policyLoaded) warnings.add('Company leave policy unavailable');
    if (leaveError != null) warnings.add('Approved leave records unavailable');
    if (coverageError != null) warnings.add('Attendance, shifts or holiday records unavailable');
    final expected = num.tryParse(item['expected_work_days']?.toString() ?? '');
    final attended = num.tryParse(item['attended_days']?.toString() ?? '');
    if (expected == null || expected <= 0) warnings.add('Expected working days missing or invalid');
    if (attended == null || attended < 0) warnings.add('Attended days missing or invalid');
    if (expected != null && attended != null && attended > expected) {
      warnings.add('Attended days exceed expected working days');
    }
    if ((assignedDates[id] ?? <String>{}).isEmpty) {
      warnings.add('No assigned shift dates; payable days cannot be assessed');
    }
    if ((ambiguousLeaveDates[id] ?? <String>{}).isNotEmpty) {
      warnings.add('Conflicting paid/unpaid leave on the same dates');
    }
    final eligible = eligibleAssignedDays(id);
    final covered = indicativeCoverage(item);
    if (eligible != null && expected != null && eligible != expected) {
      warnings.add('Roster working dates ($eligible) differ from stored expected days ($expected)');
    }
    if (covered == null) {
      warnings.add('Scheduled-date coverage cannot be verified');
    } else if (attended != null && attended != covered) {
      warnings.add('Stored attended days ($attended) differ from covered scheduled dates ($covered); definitions may differ');
    }
    final uncovered = uncoveredAssignedDays(item);
    if (uncovered != null && uncovered > 0) {
      warnings.add('$uncovered assigned working dates lack a punch or paid-type leave; NOT confirmed LOP');
    }
    if (overlapDays(id) > 0) {
      warnings.add('Punch and approved paid leave overlap; manual review required');
    }
    warnings.add('Overnight-shift edge cases and final LOP rules should still be verified before approval');
    return warnings;
  }

  /// Review status is informational and never authorizes payroll approval.
  bool needsDataReview(Map<String, dynamic> item) {
    final id = item['employee_id']?.toString() ?? '';
    final expected = num.tryParse(item['expected_work_days']?.toString() ?? '');
    final attended = num.tryParse(item['attended_days']?.toString() ?? '');
    final eligible = eligibleAssignedDays(id);
    final covered = indicativeCoverage(item);
    return !policyLoaded || leaveError != null || coverageError != null ||
        expected == null || expected <= 0 || attended == null || attended < 0 ||
        attended > expected || eligible == null || covered == null ||
        eligible != expected || covered != attended ||
        (ambiguousLeaveDates[id]?.isNotEmpty ?? false) || overlapDays(id) > 0 ||
        (uncoveredAssignedDays(item) ?? 0) > 0;
  }

  /// Categories are review flags only, not approval or deduction decisions.
  Set<String> exceptionCategories(Map<String, dynamic> item) {
    final id = value(item['employee_id']);
    final warnings = payrollWarnings(item);
    final categories = <String>{};
    if (warnings.any((w) => w.contains('missing') || w.contains('cannot be verified') ||
        w.contains('No assigned') || w.contains('cannot be assessed'))) {
      categories.add('missing');
    }
    if (warnings.any((w) => w.contains('differ') || w.contains('exceed'))) {
      categories.add('mismatch');
    }
    if (overlapDays(id) > 0 || (ambiguousLeaveDates[id]?.isNotEmpty ?? false)) {
      categories.add('overlap');
    }
    if ((uncoveredAssignedDays(item) ?? 0) > 0) categories.add('uncovered');
    return categories;
  }

  List<Map<String, dynamic>> filteredPayrollItems() {
    final search = employeeSearch.trim().toLowerCase();
    return items.where((item) {
      final id = value(item['employee_id']);
      if (selectedEmployee != null && id != selectedEmployee) return false;
      final flagged = needsDataReview(item);
      if (exceptionFilter != 'all' && !exceptionCategories(item).contains(exceptionFilter)) return false;
      if (reviewFilter == 'data' && !flagged) return false;
      if (reviewFilter == 'manual' && flagged) return false;
      if (search.isNotEmpty &&
          !(employeeCodes[id] ?? '').toLowerCase().contains(search) &&
          !(names[id] ?? '').toLowerCase().contains(search)) {
        return false;
      }
      return true;
    }).toList();
  }

  String csvCell(Object? value) {
    var content = (value ?? '').toString();
    final trimmed = content.trimLeft();
    if ((content.isNotEmpty && '\t\r'.contains(content[0])) ||
        (trimmed.isNotEmpty && '=+-@'.contains(trimmed[0]))) {
      content = "'$content";
    }
    return '"${content.replaceAll('"', '""')}"';
  }

  Future<void> copyReviewCsv() async {
    final rows = <List<String>>[
      ['Month', 'Employee ID', 'Employee', 'Review status',
        'Roster eligible dates', 'Covered dates (not payable)',
        'Uncovered dates (not confirmed LOP)', 'Payroll attended days',
        'Payroll expected days', 'Exception categories', 'Warnings'],
      for (final item in filteredPayrollItems()) [
        '${month.year}-${month.month.toString().padLeft(2, '0')}',
        employeeCodes[value(item['employee_id'])] ?? 'ID unavailable',
        names[value(item['employee_id'])] ?? '',
        needsDataReview(item) ? 'Data review' : 'Manual review',
        eligibleAssignedDays(value(item['employee_id']))?.toString() ?? '',
        indicativeCoverage(item)?.toString() ?? '',
        uncoveredAssignedDays(item)?.toString() ?? '',
        value(item['attended_days']), value(item['expected_work_days']),
        (exceptionCategories(item).toList()..sort()).join('; '),
        payrollWarnings(item).join('; '),
      ],
    ];
    await Clipboard.setData(ClipboardData(
      text: rows.map((row) => row.map(csvCell).join(',')).join('\r\n')));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Copied ${rows.length - 1} filtered review rows as CSV')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = runs.isEmpty ? 'No payroll run' : value(runs.first['status']);
    final flaggedCount = items.where(needsDataReview).length;
    final baselineCount = items.length - flaggedCount;
    return Scaffold(
      appBar: AppBar(title: const Text('Payroll Readiness'), actions: [
        IconButton(tooltip: 'Refresh', onPressed: loading ? null : load,
            icon: const Icon(Icons.refresh)),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
      SmartHrReveal(delayMs: 65, child: const SmartHrSectionHeader(title: 'Payroll Readiness', subtitle: 'Review monthly payroll inputs before processing', icon: Icons.fact_check_outlined)),
      SmartHrReviewSummary(title: 'Monthly payroll review',
        description: 'Read-only readiness checks. Review all flagged records and missing policy inputs.',
        icon: Icons.account_balance_wallet_outlined,
        metrics: [
          SmartHrReviewMetric(label: 'Employees', value: '${items.length}'),
          SmartHrReviewMetric(label: 'Needs review', value: '$flaggedCount', color: const Color(0xFFB45309)),
          SmartHrReviewMetric(label: 'Basic checks clear', value: '$baselineCount', color: const Color(0xFF087E76)),
          SmartHrReviewMetric(label: 'Run status', value: status),
        ]),
        Row(children: [
          IconButton(tooltip: 'Previous month', icon: const Icon(Icons.chevron_left),
            onPressed: loading ? null : () { month = DateTime(month.year, month.month - 1); load(); }),
          Expanded(child: Text(_displayMonth(month),
            textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge)),
          IconButton(tooltip: 'Next month', icon: const Icon(Icons.chevron_right),
            onPressed: loading ? null : () { month = DateTime(month.year, month.month + 1); load(); }),
        ]),
        const SizedBox(height: 8),
        const SmartHrReviewNotice(message: 'Data load failures and missing policies must be resolved before payroll review. This screen does not authorize payroll approval.'),
        const SizedBox(height: 8),
        const ExpansionTile(title: Text('About this review'), children: [Padding(padding: EdgeInsets.all(12), child: Text('Read-only payroll input review. Values come from an existing '
          'payroll run and are not independently recalculated. '
          'Final payable days and policy-adjusted leave days are not '
          'separately available in this summary; verify them before approving payroll.'))]),
        const SizedBox(height: 12),
        Text('Leave classification (review-only)',
          style: Theme.of(context).textTheme.titleMedium),
        const Text('Paid/unpaid classification is stored company-wide. '
          'Only an active Super Admin can save changes. '
          'Payroll calculations are not automatically updated.'),
        for (final type in const ['casual', 'sick', 'earned', 'comp_off', 'unpaid'])
          Card(child: CheckboxListTile(
            dense: true,
            title: Text(type.replaceAll('_', ' ').toUpperCase()),
            subtitle: Text(paidTypes.contains(type) ? 'Paid leave (preview)' : 'Unpaid leave (preview)'),
            value: paidTypes.contains(type),
            onChanged: !canEditPolicy || !policyLoaded ? null : (checked) => setState(() {
              if (checked == true) { paidTypes.add(type); }
              else { paidTypes.remove(type); }
              _recomputeLeaveDates(leaveTypesByDate);
            }),
          )),
        if (canEditPolicy && policyLoaded)
          FilledButton.icon(
            onPressed: policySaving ? null : savePolicy,
            icon: const Icon(Icons.save_outlined),
            label: Text(policySaving ? 'Saving...' : 'Save company leave policy'),
          ),
        if (policyMessage != null) SmartHrErrorBanner(policyMessage!),
        const SizedBox(height: 8),
        const Text('Approved leave = unique calendar dates overlapping this month. '
          'These are NOT payable leave days: half-days, weekly offs, holidays, '
          'leave policy and LOP classification are not applied. '
          'Payable days cannot be safely calculated from this data alone.'),
        if (!policyLoaded) const Text('Leave policy not verified; paid/unpaid classification is provisional.'),
        if (coverageError != null)
          Text(coverageError!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        if (leaveError != null)
          Text(leaveError!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        const SizedBox(height: 8),
        const SizedBox(height: 12),
        Text('Payroll overview', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        SmartHrResponsiveGrid(
          mobileColumns: 2,
          tabletColumns: 2,
          desktopColumns: 4,
          spacing: 8,
          runSpacing: 8,
          children: [
            _summaryTile('Employees', '${items.length}', Icons.people_outline),
            _summaryTile('Needs review', '$flaggedCount', Icons.rule_outlined),
            _summaryTile('No mismatch found', '$baselineCount', Icons.check_circle_outline),
            _summaryTile('Run status', status.toUpperCase(), Icons.payments_outlined),
          ],
        ),
        const SizedBox(height: 16),
        Text('Employee review', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          isExpanded: true, initialValue: items.any((r) => r['employee_id'].toString() == selectedEmployee) ? selectedEmployee : null,
          decoration: const InputDecoration(labelText: 'Select employee', prefixIcon: Icon(Icons.person_outline)),
          items: [const DropdownMenuItem<String>(value: null, child: Text('All employees', maxLines: 1, overflow: TextOverflow.ellipsis)),
            for (final id in items.map((r) => r['employee_id'].toString()).toSet())
              DropdownMenuItem(value: id, child: Text('${names[id] ?? "Employee"} • ${employeeCodes[id] ?? "ID unavailable"}', maxLines: 1, overflow: TextOverflow.ellipsis))],
          onChanged: (v) => setState(() => selectedEmployee = v),
        ),
        const SizedBox(height: 8),
        SmartHrKeyboardField(
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            labelText: 'Search employee name or ID'),
          onChanged: (text) => setState(() => employeeSearch = text),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          isExpanded: true,
          initialValue: reviewFilter,
          decoration: const InputDecoration(labelText: 'Review category'),
          items: const [
            DropdownMenuItem(value: 'all', child: Text('All employees', maxLines: 1, overflow: TextOverflow.ellipsis)),
            DropdownMenuItem(value: 'data', child: Text('Data review required', maxLines: 1, overflow: TextOverflow.ellipsis)),
            DropdownMenuItem(value: 'manual', child: Text('Manual review required', maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (value) => setState(() => reviewFilter = value ?? 'all'),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          isExpanded: true,
          initialValue: exceptionFilter,
          decoration: const InputDecoration(labelText: 'Exception category'),
          items: const [
            DropdownMenuItem(value: 'all', child: Text('All exception categories', maxLines: 1, overflow: TextOverflow.ellipsis)),
            DropdownMenuItem(value: 'missing', child: Text('Missing / unverified data', maxLines: 1, overflow: TextOverflow.ellipsis)),
            DropdownMenuItem(value: 'mismatch', child: Text('Payroll / roster mismatch', maxLines: 1, overflow: TextOverflow.ellipsis)),
            DropdownMenuItem(value: 'overlap', child: Text('Leave / punch overlap', maxLines: 1, overflow: TextOverflow.ellipsis)),
            DropdownMenuItem(value: 'uncovered', child: Text('Uncovered scheduled dates', maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (value) => setState(() => exceptionFilter = value ?? 'all'),
        ),
        const SizedBox(height: 8),
        if (!loading && error == null && runId != null)
          SmartHrResponsiveGrid(
            mobileColumns: 2,
            tabletColumns: 4,
            desktopColumns: 4,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final category in const [
                ('missing', 'Missing records', Color(0xFFB45309)),
                ('mismatch', 'Data mismatch', Color(0xFFDC2626)),
                ('overlap', 'Overlaps', Color(0xFF7C3AED)),
                ('uncovered', 'Uncovered days', Color(0xFF0284C7)),
              ])
                SmartHrCompactMetricChip(
                  label: category.$2,
                  value: '${items.where((item) => exceptionCategories(item).contains(category.$1)).length}',
                  accent: category.$3,
                  dotColor: category.$3,
                ),
            ],
          ),
        Text('${filteredPayrollItems().length} employees shown'),
        OutlinedButton.icon(
          onPressed: loading || error != null || runId == null
            ? null : copyReviewCsv,
          icon: const Icon(Icons.copy_all_outlined),
          label: const Text('Copy CSV'),
        ),
        if (loading) const LinearProgressIndicator(),
        if (error != null) Padding(padding: const EdgeInsets.all(12),
          child: const SmartHrErrorBanner('Unable to load payroll details. Please refresh or contact your administrator.')),
        if (!loading && error == null && runId == null)
          const Padding(padding: EdgeInsets.all(12),
            child: Text('No payroll run for this month. Generate one from the '
              'Payroll module after reviewing attendance and leave data.')),
        if (!loading && error == null)
          ...filteredPayrollItems().map((item) {
            final id = value(item['employee_id']);
            final problems = payrollWarnings(item);
            final categories = exceptionCategories(item);
            final expected = value(item['expected_work_days']);
            final attended = value(item['attended_days']);
            final covered = indicativeCoverage(item);
            final rosterDays = eligibleAssignedDays(id);
            final code = employeeCodes[id] ?? 'Not assigned';
            final mismatch = categories.contains('mismatch');
            final missing = categories.contains('missing');
            final overlap = categories.contains('overlap');
            final uncovered = categories.contains('uncovered');
            return Card(
              margin: const EdgeInsets.symmetric(vertical: 7),
              clipBehavior: Clip.antiAlias,
              child: ExpansionTile(
                tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                leading: CircleAvatar(child: Text((names[id] ?? '?').isNotEmpty
                  ? (names[id] ?? '?')[0].toUpperCase() : '?')),
                title: Text(names[id] ?? 'Employee name unavailable',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('Employee ID: $code  •  ${problems.isEmpty ? 'Manual verification' : 'Needs review'}'),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                children: [
                  const SizedBox(height: 6),
                  Align(alignment: Alignment.centerLeft,
                    child: Text('Attendance summary',
                      style: Theme.of(context).textTheme.titleSmall)),
                  const SizedBox(height: 8),
                  SmartHrResponsiveGrid(
                    mobileColumns: 2,
                    tabletColumns: 3,
                    desktopColumns: 6,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _summaryTile('Recorded days', attended, Icons.fact_check_outlined),
                      _summaryTile('Expected days', expected, Icons.calendar_month_outlined),
                      _summaryTile('Roster days', rosterDays?.toString() ?? '—', Icons.event_note_outlined),
                      _summaryTile('Covered roster days', covered?.toString() ?? '—', Icons.event_available_outlined),
                      _summaryTile('Approved leave days',
                        leaveError == null
                            ? ((approvedCalendarLeaveDays[id] ?? 0) == (approvedCalendarLeaveDays[id] ?? 0).roundToDouble()
                                ? '${(approvedCalendarLeaveDays[id] ?? 0).round()}'
                                : (approvedCalendarLeaveDays[id] ?? 0).toStringAsFixed(1))
                            : '—',
                        Icons.beach_access_outlined),
                      _summaryTile('OT minutes', value(item['approved_overtime_minutes']), Icons.timer_outlined),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Align(alignment: Alignment.centerLeft,
                    child: Text('What needs attention?',
                      style: Theme.of(context).textTheme.titleSmall)),
                  const SizedBox(height: 8),
                  if (problems.isEmpty)
                    const Align(alignment: Alignment.centerLeft,
                      child: Text('No specific data mismatch detected. HR must still verify salary and payable days.')),
                  if (mismatch) _reviewNote(Icons.compare_arrows_outlined,
                    'Attendance numbers do not match',
                    'Compare the shift roster with recorded attendance and approved leave.'),
                  if (missing) _reviewNote(Icons.info_outline,
                    'Some records could not be verified',
                    'Check assigned shifts, leave policy and attendance records.'),
                  if (overlap) _reviewNote(Icons.layers_outlined,
                    'Overlapping records',
                    'Check dates with both leave and attendance, or conflicting leave types.'),
                  if (uncovered) _reviewNote(Icons.event_busy_outlined,
                    'Scheduled days not covered',
                    'Review missing punches or approved leave before payroll.'),
                  if (problems.isNotEmpty && categories.isEmpty)
                    _reviewNote(Icons.rule_outlined, 'Review required',
                      'Check the detailed payroll warnings below.'),
                  const SizedBox(height: 10),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('Technical details',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: const Text('For HR verification only'),
                    children: [
                      Align(alignment: Alignment.centerLeft,
                        child: SelectableText([
                          ...problems.map((w) => '• $w'),
                          'Uncovered roster days: ${uncoveredAssignedDays(item)?.toString() ?? 'Unknown'}',
                          'Rest/holiday dates excluded: ${excludedRestDays(id)}',
                          'Punch and paid leave overlap: ${overlapDays(id)}',
                          'Unpaid leave dates: ${unpaidLeaveDates[id]?.length ?? 0}',
                          'Conflicting leave dates: ${ambiguousLeaveDates[id]?.length ?? 0}',
                        ].join('\n'))),
                    ],
                  ),
                  const Align(alignment: Alignment.centerLeft,
                    child: Text('Review only — not a final salary or payable-days calculation.',
                      style: TextStyle(fontSize: 12))),
                ],
              ),
            );
          }),
      ]),
    );
  }
}
