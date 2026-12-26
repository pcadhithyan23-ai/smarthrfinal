import 'smarthr_dialog_utils.dart';
import 'smarthr_shift_resolver.dart';
import 'smarthr_excel_style.dart';
import 'employee_code_lookup.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';
import 'smarthr_charts.dart';
import 'smarthr_pdf_style.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'csv_export.dart';
import 'package:excel/excel.dart' as xl;
import 'xlsx_export.dart' as xlsx_export;
import 'hr_exception_dashboard_page.dart';

class HrAttendanceReportPage extends StatefulWidget {
  const HrAttendanceReportPage({super.key});
  @override
  State<HrAttendanceReportPage> createState() => _HrAttendanceReportPageState();
}

class _HrAttendanceReportPageState extends State<HrAttendanceReportPage> {
  final client = Supabase.instance.client;
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month);
  DateTimeRange? customRange;
  final Map<String, List<Map<String,dynamic>>> employeeSessions = {};
  final Map<String, List<Map<String,dynamic>>> employeeShifts = {};
  SmartHrScheduleContext? scheduleContext;
  // Approved leave per employee: {start, end, paid}. All approved leaves show as On leave.
  final Map<String, List<Map<String,dynamic>>> employeeLeaves = {};
  final Map<String, Set<String>> employeeOvertimeDates = {};
  bool loading = false;
  bool exporting = false;
  String? error;
  int _loadSeq = 0;
  final Map<String, Map<String, int>> _punctualityCache = {};
  String search = '';
  String dayStatusFilter = 'all';
  DateTime? selectedReportDate;
  final searchController = TextEditingController();

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  Widget _buildAnalyticsSummaryCard() {
    if (selectedReportDate != null) {
      var present = 0;
      var absent = 0;
      var onLeave = 0;
      var offHoliday = 0;
      var other = 0;
      for (final r in visible) {
        final st = attendanceStatus(r, selectedReportDate!);
        if (st == 'Present') {
          present++;
        } else if (st == 'Absent') {
          absent++;
        } else if (st == 'On leave') {
          onLeave++;
        } else if (st == 'Weekly off' || st == 'Holiday') {
          offHoliday++;
        } else {
          other++;
        }
      }
      return SmartHrAnalyticsCard(
        title: 'Day Attendance Analytics (${dateKey(selectedReportDate!)})',
        subtitle: '${visible.length} filtered employees • Tap slices to inspect',
        icon: Icons.donut_large_rounded,
        centerTitle: '${visible.length}',
        centerSubtitle: 'Employees',
        slices: [
          SmartHrChartSlice(label: 'Present', value: present.toDouble(), color: const Color(0xFF16A34A)),
          SmartHrChartSlice(label: 'Absent', value: absent.toDouble(), color: const Color(0xFFDC2626)),
          SmartHrChartSlice(label: 'On Leave', value: onLeave.toDouble(), color: const Color(0xFF7C3AED)),
          SmartHrChartSlice(label: 'Off / Holiday', value: offHoliday.toDouble(), color: const Color(0xFF0D9488)),
          SmartHrChartSlice(label: 'Not Scheduled', value: other.toDouble(), color: const Color(0xFF64748B)),
        ],
      );
    }

    var punchedDays = 0;
    var lateCount = 0;
    var earlyCount = 0;
    var openCount = 0;
    for (final r in visible) {
      punchedDays += (r['days'] as num?)?.toInt() ?? 0;
      openCount += (r['open'] as num?)?.toInt() ?? 0;
      final punct = _punctualityCache.putIfAbsent(
        r['id'].toString(),
        () => punctuality(r['id'].toString()),
      );
      lateCount += punct['late'] ?? 0;
      earlyCount += punct['early'] ?? 0;
    }
    final regularDays = (punchedDays - lateCount).clamp(0, punchedDays);
    return SmartHrAnalyticsCard(
      title: 'Attendance & Punctuality Mix',
      subtitle: '${visible.length} filtered employees • Donut & Bar view',
      icon: Icons.insights_rounded,
      centerTitle: '$punchedDays',
      centerSubtitle: 'Punched days',
      slices: [
        SmartHrChartSlice(label: 'On-time Days', value: regularDays.toDouble(), color: const Color(0xFF16A34A)),
        SmartHrChartSlice(label: 'Late Check-ins', value: lateCount.toDouble(), color: const Color(0xFFF59E0B)),
        SmartHrChartSlice(label: 'Early Exits', value: earlyCount.toDouble(), color: const Color(0xFFEF4444)),
        SmartHrChartSlice(label: 'Open Sessions', value: openCount.toDouble(), color: const Color(0xFF0284C7)),
      ],
    );
  }

  void resetFilters() {
    searchController.clear();
    setState(() {
      search = '';
      dayStatusFilter = 'all';
      selectedReportDate = null;
      branchFilter = 'all';
      departmentFilter = 'all';
    });
  }
  String branchFilter = 'all';
  String departmentFilter = 'all';
  List<Map<String,dynamic>> branches = [];
  List<Map<String,dynamic>> departments = [];
  List<Map<String, dynamic>> report = [];
  @override
  void initState() { super.initState(); load(); }

  // Sum completed punch sessions only; open/invalid sessions are excluded.
  Duration completedWorkTime(List<Map<String, dynamic>> sessions) {
    var seconds = 0;
    for (final r in sessions) {
      final start = DateTime.tryParse(r['clock_in']?.toString() ?? '');
      final end = DateTime.tryParse(r['clock_out']?.toString() ?? '');
      if (start != null && end != null && !end.isBefore(start)) {
        seconds += end.difference(start).inSeconds;
      }
    }
    return Duration(seconds: seconds);
  }

  String formatWorkTime(Duration duration) {
    final hours = duration.inMinutes ~/ 60;
    final minutes = duration.inMinutes % 60;
    return '${hours}h ${minutes.toString().padLeft(2, '0')}m';
  }

  DateTime? shiftDateTime(DateTime date, Object? time) {
    final parts = (time?.toString() ?? '').split(':');
    if (parts.length < 2) return null;
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null || hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
    return DateTime(date.year, date.month, date.day, hour, minute);
  }

  bool _hasLeaveExempt(List<Map<String, dynamic>> empLeaves, DateTime date, String targetPeriod) {
    final dayLeaves = empLeaves.where((l) =>
        !date.isBefore(l['start'] as DateTime) && !date.isAfter(l['end'] as DateTime)).toList();
    if (dayLeaves.isEmpty) return false;
    var fractionSum = 0.0;
    for (final l in dayLeaves) {
      final p = l['halfPeriod']?.toString();
      final f = (l['fraction'] as num?)?.toDouble() ?? 1.0;
      fractionSum += f;
      if (p == targetPeriod || f >= 1.0) return true;
    }
    return fractionSum >= 1.0;
  }

  Map<String, int> punctuality(String id) {
    final sessions = employeeSessions[id] ?? [];
    final assignments = List<Map<String, dynamic>>.from(employeeShifts[id] ?? [])
      ..sort((a, b) => '${a['work_date']}'.compareTo('${b['work_date']}'));
    final windows = <({Map<String, dynamic> shift, DateTime date, DateTime start, DateTime end, int grace, bool is24h, Duration lookback})>[];
    for (final shift in assignments) {
      final date = DateTime.tryParse(shift['work_date']?.toString() ?? '');
      final template = shift['shift_templates'];
      if (date == null || template is! Map) continue;
      final start = shiftDateTime(date, template['start_time']);
      var end = shiftDateTime(date, template['end_time']);
      if (start == null || end == null) continue;
      if (!end.isAfter(start)) end = end.add(const Duration(days: 1));
      final is24h = smarthrIs24HourShift(template['start_time'], template['end_time']);
      windows.add((
        shift: shift,
        date: date,
        start: start,
        end: end,
        grace: (template['grace_minutes'] as num?)?.toInt() ?? 0,
        is24h: is24h,
        lookback: is24h ? const Duration(hours: 2) : const Duration(hours: 6),
      ));
    }
    final empLeaves = employeeLeaves[id] ?? const <Map<String, dynamic>>[];
    final usedSessionKeys = <String>{};
    var late = 0, early = 0, assessed = 0;
    for (var i = 0; i < windows.length; i++) {
      final w = windows[i];
      var matchEnd = w.is24h ? w.end.subtract(const Duration(hours: 2)) : w.end;
      if (i + 1 < windows.length) {
        final nextLookback = windows[i + 1].start.subtract(windows[i + 1].lookback);
        if (nextLookback.isBefore(matchEnd)) matchEnd = nextLookback;
      }
      if (!matchEnd.isAfter(w.start)) matchEnd = w.end;
      final matched = sessions.where((r) {
        final key = '${r['id'] ?? r['clock_in']}';
        if (usedSessionKeys.contains(key)) return false;
        final t = DateTime.tryParse(r['clock_in']?.toString() ?? '')?.toLocal();
        return t != null && !t.isBefore(w.start.subtract(w.lookback)) && t.isBefore(matchEnd);
      }).toList();
      if (matched.isEmpty) continue;
      for (final r in matched) {
        usedSessionKeys.add('${r['id'] ?? r['clock_in']}');
      }
      final exemptFirstHalf = _hasLeaveExempt(empLeaves, w.date, 'first_half');
      final exemptSecondHalf = _hasLeaveExempt(empLeaves, w.date, 'second_half');
      final starts = matched.map((r) => DateTime.tryParse(r['clock_in'].toString())?.toLocal())
          .whereType<DateTime>().toList()..sort();
      final ends = matched.map((r) => DateTime.tryParse(r['clock_out']?.toString() ?? '')?.toLocal())
          .whereType<DateTime>().toList()..sort();
      if (starts.isEmpty) continue;
      assessed++;
      if (!exemptFirstHalf && starts.first.isAfter(w.start.add(Duration(minutes: w.grace)))) late++;
      // Count early-out only when punch-out was actually recorded.
      if (!exemptSecondHalf && ends.isNotEmpty && ends.last.isBefore(w.end)) early++;
    }
    return {'late': late, 'early': early, 'assessed': assessed};
  }

  Future<void> load() async {
    if (!mounted) return;
    final seq = ++_loadSeq;
    setState(() { loading = true; error = null; report = []; });
    try {
      final start = customRange == null
          ? DateTime(month.year, month.month, 1).toUtc()
          : DateTime(customRange!.start.year, customRange!.start.month, customRange!.start.day).toUtc();
      final end = customRange == null
          ? DateTime(month.year, month.month + 1, 1).toUtc()
          : DateTime(customRange!.end.year, customRange!.end.month, customRange!.end.day + 1).toUtc();
      final firstDay = DateTime(start.toLocal().year, start.toLocal().month, start.toLocal().day);
      final lastDay = DateTime(end.toLocal().year, end.toLocal().month, end.toLocal().day - 1);

      final profilesFuture = () async {
        final employees = <Map<String, dynamic>>[];
        for (var offset = 0; ; offset += 500) {
          final batch = await client.from('profiles').select('id,full_name,status')
            .order('id').range(offset, offset + 499);
          employees.addAll(List<Map<String, dynamic>>.from(batch));
          if (batch.length < 500) break;
        }
        return employees;
      }();

      final recordsFuture = () async {
        final assignments = <String, Map<String,dynamic>>{};
        final employeeCodes = <String, String>{};
        var readAllCols = true;
        try {
          for (var offset = 0; ; offset += 500) {
            final batch = await client.from('employee_records')
                .select('user_id,branch_id,department_id,employee_code')
                .order('user_id').range(offset, offset + 499);
            for (final record in batch) {
              final uid = record['user_id'].toString();
              assignments[uid] = Map<String,dynamic>.from(record);
              final code = record['employee_code']?.toString().trim() ?? '';
              if (code.isNotEmpty) employeeCodes[uid] = code;
            }
            if (batch.length < 500) break;
          }
        } catch (_) {
          readAllCols = false;
        }
        if (!readAllCols) {
          assignments.clear();
          for (var offset = 0; ; offset += 500) {
            final batch = await client.from('employee_records')
                .select('user_id,branch_id,department_id')
                .order('user_id').range(offset, offset + 499);
            for (final record in batch) {
              assignments[record['user_id'].toString()] = Map<String,dynamic>.from(record);
            }
            if (batch.length < 500) break;
          }
        }
        return (assignments: assignments, codes: employeeCodes);
      }();

      final sessionsFuture = () async {
        final sessionDetails = <String, List<Map<String,dynamic>>>{};
        final periodSessions = <String, List<Map<String,dynamic>>>{};
        final counts = <String, Map<String, dynamic>>{};
        final fetchStart = start.subtract(const Duration(days: 1));
        final fetchEnd = end.add(const Duration(days: 1));
        for (var offset = 0; ; offset += 500) {
          final batch = await client.from('attendance_sessions')
            .select('id,user_id,clock_in,clock_out')
            .gte('clock_in', fetchStart.toIso8601String())
            .lt('clock_in', fetchEnd.toIso8601String())
            .order('clock_in').order('id').range(offset, offset + 499);
          for (final session in batch) {
            final id = session['user_id'].toString();
            final row = Map<String, dynamic>.from(session);
            sessionDetails.putIfAbsent(id, () => []).add(row);
            final dtUtc = DateTime.tryParse(session['clock_in'].toString())?.toUtc();
            if (dtUtc == null || dtUtc.isBefore(start) || !dtUtc.isBefore(end)) {
              continue;
            }
            periodSessions.putIfAbsent(id, () => []).add(row);
            final entry = counts.putIfAbsent(id, () => <String,dynamic>{
              'days': <String>{}, 'sessions': 0, 'openDays': <String>{}, 'completedDays': <String>{},
            });
            final dt = dtUtc.toLocal();
            final dayKey = '${dt.year}-${dt.month}-${dt.day}';
            (entry['days'] as Set<String>).add(dayKey);
            if (session['clock_out'] == null) {
              (entry['openDays'] as Set<String>).add(dayKey);
            } else {
              (entry['completedDays'] as Set<String>).add(dayKey);
            }
            entry['sessions'] = (entry['sessions'] as int) + 1;
          }
          if (batch.length < 500) break;
        }
        for (final entry in counts.values) {
          final openDays = entry['openDays'] as Set<String>;
          final completedDays = entry['completedDays'] as Set<String>;
          entry['open'] = openDays.difference(completedDays).length;
        }
        return (sessionDetails: sessionDetails, periodSessions: periodSessions, counts: counts);
      }();

      final shiftsFuture = () async {
        final shiftDetails = <String, List<Map<String,dynamic>>>{};
        for (var offset = 0; ; offset += 500) {
          final batch = await client.from('shift_assignments')
              .select('employee_id,work_date,shift_templates(start_time,end_time,grace_minutes)')
              .gte('work_date', dateKey(firstDay))
              .lt('work_date', dateKey(end.toLocal()))
              .order('work_date').order('employee_id').range(offset, offset + 499);
          for (final item in batch) {
            shiftDetails.putIfAbsent(item['employee_id'].toString(), () => []).add(Map<String,dynamic>.from(item));
          }
          if (batch.length < 500) break;
        }
        // Recurring shifts use the shared effective-shift resolution (same as the
        // Daily Attendance report, exception dashboard and payroll readiness).
        final flatShifts = <Map<String,dynamic>>[for (final list in shiftDetails.values) ...list];
        final knownRows = flatShifts.length;
        final schedule = await smarthrFillRecurringShifts(client, flatShifts, from: firstDay, to: lastDay);
        for (final extra in flatShifts.skip(knownRows)) {
          shiftDetails.putIfAbsent(extra['employee_id'].toString(), () => []).add(extra);
        }
        return (shiftDetails: shiftDetails, schedule: schedule);
      }();

      final leavesFuture = () async {
        final leaveDetails = <String, List<Map<String,dynamic>>>{};
        try {
          final paidTypes = <String>{};
          try {
            final policies = await client.from('leave_type_policy').select('leave_type,is_paid');
            for (final p in policies) {
              if (p['is_paid'] == true) paidTypes.add(p['leave_type'].toString());
            }
          } catch (_) {}
          var withHalf = true;
          for (var offset = 0; ; offset += 500) {
            try {
              final batch = await client.from('leave_requests')
                  .select(withHalf
                      ? 'id,employee_id,leave_type,start_date,end_date,day_fraction,half_day_period'
                      : 'id,employee_id,leave_type,start_date,end_date')
                  .eq('status', 'approved').lte('start_date', dateKey(lastDay)).gte('end_date', dateKey(firstDay))
                  .order('start_date').order('id').range(offset, offset + 499);
              for (final r in batch) {
                final a = DateTime.tryParse('${r['start_date']}'); final b = DateTime.tryParse('${r['end_date']}');
                if (a == null || b == null) continue;
                leaveDetails.putIfAbsent(r['employee_id'].toString(), () => []).add({
                  'start': a,
                  'end': b,
                  'paid': paidTypes.contains(r['leave_type']?.toString()),
                  'halfPeriod': r['half_day_period']?.toString(),
                  'fraction': double.tryParse('${r['day_fraction'] ?? 1}') ?? 1.0,
                });
              }
              if (batch.length < 500) break;
            } on PostgrestException catch (pe) {
              if (withHalf && (pe.message.contains('day_fraction') || pe.code == '42703')) {
                withHalf = false;
                leaveDetails.clear();
                offset = -500;
                continue;
              }
              rethrow;
            }
          }
        } catch (_) { /* Leave overlay is optional; the report still works without it. */ }
        return leaveDetails;
      }();

      final overtimeFuture = () async {
        final otDates = <String, Set<String>>{};
        try {
          for (var offset = 0; ; offset += 500) {
            final batch = await client
                .from('overtime_requests')
                .select('employee_id,work_date')
                .eq('status', 'approved')
                .gte('work_date', dateKey(firstDay))
                .lte('work_date', dateKey(lastDay))
                .order('work_date')
                .range(offset, offset + 499);
            for (final r in batch) {
              final eid = r['employee_id']?.toString();
              final wdate = r['work_date']?.toString().split('T').first;
              if (eid != null && wdate != null && wdate.isNotEmpty) {
                otDates.putIfAbsent(eid, () => <String>{}).add(wdate);
              }
            }
            if (batch.length < 500) break;
          }
        } catch (_) {}
        return otDates;
      }();

      final settled = await Future.wait<dynamic>([
        profilesFuture,
        client.from('branches').select('id,name').order('name'),
        client.from('departments').select('id,name').order('name'),
        recordsFuture,
        sessionsFuture,
        shiftsFuture,
        leavesFuture,
        overtimeFuture,
      ]);
      if (!mounted || seq != _loadSeq) return;

      final employees = settled[0] as List<Map<String, dynamic>>;
      final branchList = List<Map<String,dynamic>>.from(settled[1] as List);
      final deptList = List<Map<String,dynamic>>.from(settled[2] as List);
      final recData = settled[3] as ({Map<String, Map<String,dynamic>> assignments, Map<String, String> codes});
      final sessData = settled[4] as ({Map<String, List<Map<String,dynamic>>> sessionDetails, Map<String, List<Map<String,dynamic>>> periodSessions, Map<String, Map<String, dynamic>> counts});
      final shiftData = settled[5] as ({Map<String, List<Map<String,dynamic>>> shiftDetails, SmartHrScheduleContext schedule});
      final leaveDetails = settled[6] as Map<String, List<Map<String,dynamic>>>;
      final otDetails = settled[7] as Map<String, Set<String>>;

      final rows = employees.map((person) {
        final pid = person['id'].toString();
        final data = sessData.counts[pid];
        return <String,dynamic>{
          'name': person['full_name']?.toString() ?? '',
          'id': pid,
          'employee_code': recData.codes[pid] ?? 'Not assigned',
          'status': person['status']?.toString() ?? '',
          'branch_id': recData.assignments[pid]?['branch_id']?.toString(),
          'department_id': recData.assignments[pid]?['department_id']?.toString(),
          'days': (data?['days'] as Set<String>?)?.length ?? 0,
          'sessions': data?['sessions'] ?? 0,
          'open': data?['open'] ?? 0,
          'work_time': completedWorkTime(sessData.periodSessions[pid] ?? []),
        };
      }).toList()..sort((a,b) => (a['name'] as String).compareTo(b['name'] as String));

      setState(() {
        _punctualityCache.clear();
        employeeSessions..clear()..addAll(sessData.sessionDetails);
        employeeShifts..clear()..addAll(shiftData.shiftDetails);
        employeeLeaves..clear()..addAll(leaveDetails);
        employeeOvertimeDates..clear()..addAll(otDetails);
        scheduleContext = shiftData.schedule;
        report = rows;
        branches = branchList;
        departments = deptList;
      });
    } catch (e) {
      if (mounted && seq == _loadSeq) setState(() => error = smartHrErrorMessage(e));
    } finally {
      if (mounted && seq == _loadSeq) setState(() => loading = false);
    }
  }

  // Day-wise attendance is assessed only for assigned shifts. Without a shift,
  // a missing punch is not sufficient evidence that an employee was absent.
  String dateKey(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  DateTime get periodStart => customRange?.start ?? DateTime(month.year, month.month, 1);
  DateTime get periodEnd => customRange?.end ?? DateTime(month.year, month.month + 1, 0);

  String attendanceStatus(Map<String,dynamic> employee, DateTime date) {
    final now = DateTime.now();
    final todayLocal = DateTime(now.year, now.month, now.day);
    if (date.isAfter(todayLocal)) return 'Future';
    final id = employee['id'].toString();
    final key = dateKey(date);
    final shifts = employeeShifts[id] ?? const <Map<String,dynamic>>[];
    final assignedShift = shifts.where((r) => (r['work_date']?.toString() ?? '').startsWith(key)).firstOrNull;
    final assigned = assignedShift != null;
    final punched = (employeeSessions[id] ?? const <Map<String,dynamic>>[]).any((r) {
      final time = DateTime.tryParse(r['clock_in']?.toString() ?? '')?.toLocal();
      return time != null && dateKey(time) == key;
    });
    final hasApprovedOt = employeeOvertimeDates[id]?.contains(key) ?? false;
    if (punched || hasApprovedOt) return 'Present';
    final onApprovedLeave = (employeeLeaves[id] ?? const <Map<String,dynamic>>[]).any((l) =>
        !date.isBefore(l['start'] as DateTime) && !date.isAfter(l['end'] as DateTime));
    if (onApprovedLeave) return 'On leave';
    if (scheduleContext?.isWeeklyOff(id, date) ?? false) return 'Weekly off';
    if (scheduleContext?.isHoliday(id, date) ?? false) return 'Holiday';
    if (assigned) {
      if (date == todayLocal) {
        final tpl = assignedShift['shift_templates'];
        if (tpl is Map) {
          final start = shiftDateTime(date, tpl['start_time']);
          final grace = (tpl['grace_minutes'] as num?)?.toInt() ?? 0;
          if (start != null && !now.isAfter(start.add(Duration(minutes: grace)))) {
            return 'Future';
          }
        }
      }
      return 'Absent';
    }
    return 'Not scheduled';
  }

  List<Map<String,dynamic>> get dateFilteredEmployees {
    final rows = report.where((r) =>
      '${r['name']} ${r['employee_code']}'.toLowerCase().contains(search.toLowerCase()) &&
      (branchFilter == 'all' || (branchFilter == 'unassigned' ? r['branch_id'] == null : r['branch_id'] == branchFilter)) &&
      (departmentFilter == 'all' || (departmentFilter == 'unassigned' ? r['department_id'] == null : r['department_id'] == departmentFilter)));
    if (selectedReportDate == null || dayStatusFilter == 'all') return rows.toList();
    return rows.where((r) => attendanceStatus(r, selectedReportDate!) == dayStatusFilter).toList();
  }

  List<List<String>> get dayWiseRows {
    final employees = dateFilteredEmployees;
    final first = selectedReportDate ?? periodStart;
    final last = selectedReportDate ?? periodEnd;
    final output = <List<String>>[];
    for (var day = DateTime(first.year, first.month, first.day);
        !day.isAfter(last);
        day = DateTime(day.year, day.month, day.day + 1)) {
      for (final employee in employees) {
        final status = attendanceStatus(employee, day);
        if (dayStatusFilter != 'all' && status != dayStatusFilter) continue;
        output.add([
          dateKey(day), employee['name'].toString(), employee['employee_code'].toString(),
          unitName(branches, employee['branch_id']),
          unitName(departments, employee['department_id']), status,
        ]);
      }
    }
    return output;
  }

  Future<void> chooseReportDate() async {
    final picked = await showDatePicker(
      context: context, initialDate: selectedReportDate ?? periodStart,
      firstDate: periodStart, lastDate: periodEnd);
    if (picked != null && mounted) setState(() => selectedReportDate = picked);
  }

  Future<void> exportDayWisePdf() async {
    final rows = dayWiseRows;
    if (rows.isEmpty) throw StateError('No attendance rows match the selected filters.');
    final codes = await assignedCodesForExport(dateFilteredEmployees);
    for (final row in dateFilteredEmployees) {
      final assigned = requiredAssignedEmployeeCode(codes, row['id']);
      if (row['employee_code'] != assigned) {
        throw StateError('Employee ID changed. Refresh the report before exporting.');
      }
    }
    final document = pw.Document();
    document.addPage(pw.MultiPage(
      maxPages: 200,
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(24),
      header: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        SmartHrPdfStyle.header('Date-wise Attendance Report'),
        pw.Text(SmartHrPdfStyle.safe('Period: ${dateKey(selectedReportDate ?? periodStart)} to ${dateKey(selectedReportDate ?? periodEnd)} | Status: $dayStatusFilter')),
        pw.SizedBox(height: 8),
      ]),
      footer: SmartHrPdfStyle.footer,
      build: (_) => [SmartHrPdfStyle.listTable(
        headers: const ['Date', 'Employee', 'Employee ID', 'Branch', 'Department', 'Status'], rows: rows)],
    ));
    await Printing.layoutPdf(onLayout: (_) async => document.save(),
      name: 'smarthr_datewise_attendance_${dateKey(selectedReportDate ?? periodStart)}.pdf');
  }

  Future<void> exportDayWiseExcel() async {
    final rows = dayWiseRows;
    if (rows.isEmpty) throw StateError('No attendance rows match the selected filters.');
    final codes = await assignedCodesForExport(dateFilteredEmployees);
    for (final row in dateFilteredEmployees) {
      final assigned = requiredAssignedEmployeeCode(codes, row['id']);
      if (row['employee_code'] != assigned) {
        throw StateError('Employee ID changed. Refresh the report before exporting.');
      }
    }
    final workbook = xl.Excel.createExcel();
    final sheet = workbook['Date-wise Attendance'];
    workbook.delete('Sheet1');
    const headers = ['Date', 'Employee', 'Employee ID', 'Branch', 'Department', 'Status'];
    sheet.appendRow(headers.map((h) => xl.TextCellValue(h)).toList());
    for (final row in rows) {
      sheet.appendRow(row.map((cell) => xl.TextCellValue(cell)).toList());
    }
    final notes = workbook['Notes'];
    notes.appendRow([xl.TextCellValue('Present: recorded punch on the date')]);
    notes.appendRow([xl.TextCellValue('Absent: assigned shift but no recorded punch')]);
    notes.appendRow([xl.TextCellValue('Not scheduled: no assigned shift and no punch')]);
    notes.appendRow([xl.TextCellValue('Approved leave and holidays must be reviewed separately before payroll')]);
    SmartHrExcelStyle.apply(sheet, columns: headers.length, rows: rows.length + 1);
    SmartHrExcelStyle.apply(notes, columns: 1, rows: 4);
    final bytes = workbook.encode();
    if (bytes == null) throw StateError('Excel workbook encoding failed.');
    await xlsx_export.saveXlsx(Uint8List.fromList(bytes),
      'smarthr_datewise_attendance_${dateKey(selectedReportDate ?? periodStart)}.xlsx');
  }

  List<Map<String,dynamic>> get visible => dateFilteredEmployees;

  String unitName(List<Map<String,dynamic>> units, Object? id) {
    if (id == null) return 'Unassigned';
    for (final unit in units) {
      if (unit['id'].toString() == id.toString()) return unit['name']?.toString() ?? 'Unnamed';
    }
    return 'Unknown';
  }

  Widget unitFilter(String title, List<Map<String,dynamic>> units,
      String value, ValueChanged<String?> onChanged) {
    final safeValue = value == 'all' || value == 'unassigned' ||
            units.any((u) => u['id'].toString() == value)
        ? value
        : 'all';
    return DropdownButtonFormField<String>(
      key: ValueKey('unitFilter_${title}_$safeValue'),
      initialValue: safeValue,
      isExpanded: true,
      decoration: InputDecoration(labelText: title, border: const OutlineInputBorder(), isDense: true),
      items: [
        const DropdownMenuItem(value: 'all', child: Text('All', maxLines: 1, overflow: TextOverflow.ellipsis)),
        const DropdownMenuItem(value: 'unassigned', child: Text('Unassigned', maxLines: 1, overflow: TextOverflow.ellipsis)),
        ...units.map((u) => DropdownMenuItem(value: u['id'].toString(),
          child: Text(u['name']?.toString() ?? 'Unnamed', maxLines: 1, overflow: TextOverflow.ellipsis))),
      ],
      onChanged: onChanged,
    );
  }

  Future<Map<String,String>> assignedCodesForExport(List<Map<String,dynamic>> selected) async {
    final codes = await loadAssignedEmployeeCodes(client, selected.map((r) => r['id'].toString()));
    for (final row in selected) {
      requiredAssignedEmployeeCode(codes, row['id']);
    }
    return codes;
  }

  Future<void> exportPdf() async {
    final selected = visible;
    if (selected.isEmpty) {
      throw StateError('No employees in the current report filters');
    }
    final codes = await assignedCodesForExport(selected);
    final document = pw.Document();
    final rangeLabel = customRange == null
        ? '${month.year}-${month.month.toString().padLeft(2, '0')}'
        : '${customRange!.start.toIso8601String().substring(0, 10)} to ${customRange!.end.toIso8601String().substring(0, 10)}';
    final data = <List<String>>[
      ['Employee', 'ID', 'Branch', 'Department', 'Days', 'Sessions', 'Work time', 'Late', 'Early'],
      for (final r in selected)
        [
          (r['name'] ?? '').toString(),
          requiredAssignedEmployeeCode(codes, r['id']),
          unitName(branches, r['branch_id']),
          unitName(departments, r['department_id']),
          (r['days'] ?? 0).toString(),
          (r['sessions'] ?? 0).toString(),
          formatWorkTime(r['work_time'] as Duration),
          (punctuality(r['id'].toString())['late'] ?? 0).toString(),
          (punctuality(r['id'].toString())['early'] ?? 0).toString(),
        ]
    ];
    document.addPage(pw.MultiPage(
      maxPages: 200,
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(24),
      header: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        SmartHrPdfStyle.header('Monthly Attendance Summary'),
        pw.SizedBox(height: 4),
        pw.Text(SmartHrPdfStyle.safe('Period: $rangeLabel | Employees: ${selected.length}')),
        pw.SizedBox(height: 10),
      ]),
      footer: SmartHrPdfStyle.footer,
      build: (_) => [
        SmartHrPdfStyle.listTable(
          headers: data.first,
          rows: data.skip(1).toList(),
        )
      ],
    ));
    await Printing.layoutPdf(
      onLayout: (_) async => document.save(),
      name: 'smarthr_attendance_summary_$rangeLabel.pdf',
    );
  }

  Future<void> export() async {
    String cell(Object? value) {
      final raw = value?.toString() ?? '';
      final trimmed = raw.trimLeft();
      final safe = (raw.isNotEmpty && '\t\r'.contains(raw[0])) ||
              (trimmed.isNotEmpty && '=+-@'.contains(trimmed[0]))
          ? "'$raw"
          : raw;
      return '"${safe.replaceAll('"', '""')}"';
    }
    final codes = await assignedCodesForExport(visible);
    final rows = <List<Object?>>[
      ['Employee', 'Employee ID', 'Branch', 'Department', 'Account status', 'Days with punches', 'Sessions', 'Open sessions', 'Completed work time', 'Late in', 'Early out', 'Assessed shifts'],
      for (final r in visible) [r['name'],requiredAssignedEmployeeCode(codes,r['id']),unitName(branches,r['branch_id']),unitName(departments,r['department_id']),r['status'],r['days'],r['sessions'],r['open'],formatWorkTime(r['work_time'] as Duration),punctuality(r['id'].toString())['late'],punctuality(r['id'].toString())['early'],punctuality(r['id'].toString())['assessed']],
    ];
    final csv = '\uFEFF${rows.map((r) => r.map(cell).join(',')).join('\r\n')}\r\n';
    await saveCsv(Uint8List.fromList(utf8.encode(csv)),
      'smarthr_hr_attendance_${customRange == null ? '${month.year}_${month.month.toString().padLeft(2,'0')}' : '${customRange!.start.year}-${customRange!.start.month}-${customRange!.start.day}_to_${customRange!.end.year}-${customRange!.end.month}-${customRange!.end.day}'}.csv');
  }

  /// Native Excel workbook with typed numeric columns, using the same
  /// filtered report rows as the existing CSV and PDF exports.
  Future<void> exportXlsx() async {
    final selected = visible;
    if (selected.isEmpty) throw StateError('No employees match the report filters.');
    final codes = await assignedCodesForExport(selected);
    final workbook = xl.Excel.createExcel();
    final sheet = workbook['Attendance'];
    workbook.delete('Sheet1');
    const headers = [
      'Employee', 'Employee ID', 'Branch', 'Department', 'Account status',
      'Days with punches', 'Sessions', 'Open sessions',
      'Completed work minutes', 'Late in', 'Early out', 'Assessed shifts'
    ];
    sheet.appendRow(headers.map((h) => xl.TextCellValue(h)).toList());
    for (final r in selected) {
      final status = punctuality(r['id'].toString());
      final values = <dynamic>[
        r['name'], requiredAssignedEmployeeCode(codes,r['id']),
        unitName(branches, r['branch_id']),
        unitName(departments, r['department_id']),
        r['status'], r['days'], r['sessions'], r['open'],
        (r['work_time'] as Duration).inMinutes,
        status['late'], status['early'], status['assessed'],
      ];
      sheet.appendRow(values.map((v) {
        if (v is num) return xl.IntCellValue(v.toInt());
        // Always text, never formulas, for names and identifiers.
        return xl.TextCellValue(v?.toString() ?? '');
      }).toList());
    }
    final notes = workbook['Notes'];
    notes.appendRow([xl.TextCellValue('SmartHr Attendance Report')]);
    notes.appendRow([xl.TextCellValue('Period'),
      xl.TextCellValue(customRange == null
        ? '${month.year}-${month.month.toString().padLeft(2, '0')}'
        : '${customRange!.start.toIso8601String().substring(0, 10)} to ${customRange!.end.toIso8601String().substring(0, 10)}')]);
    notes.appendRow([xl.TextCellValue('Scope'),
      xl.TextCellValue('Filtered employee rows only')]);
    notes.appendRow([xl.TextCellValue('Work time'),
      xl.TextCellValue('Completed punch sessions only; minutes')]);
    notes.appendRow([xl.TextCellValue('Late / early'),
      xl.TextCellValue('Provisional shift-based counts; HR review required')]);
    notes.appendRow([xl.TextCellValue('Payroll'),
      xl.TextCellValue('This report does not approve payroll')]);
    SmartHrExcelStyle.apply(sheet, columns: headers.length, rows: selected.length + 1);
    SmartHrExcelStyle.apply(notes, columns: 2, rows: 6);
    final bytes = workbook.encode();
    if (bytes == null) throw StateError('Excel workbook encoding failed.');
    final period = customRange == null
      ? '${month.year}_${month.month.toString().padLeft(2, '0')}'
      : '${customRange!.start.toIso8601String().substring(0, 10)}_to_${customRange!.end.toIso8601String().substring(0, 10)}';
    await xlsx_export.saveXlsx(
      Uint8List.fromList(bytes), 'smarthr_attendance_$period.xlsx');
  }

  // HR review decisions are recorded separately; punch data is never modified.
  Future<void> reviewException(String employeeId, String workDate, String decision) async {
    final noteController = TextEditingController();
    final note = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, updateDialog) => AlertDialog(
          title: SmartHrDialogHeader(
            icon: decision == 'approved'
                ? Icons.check_circle_outline_rounded
                : Icons.cancel_outlined,
            accent: decision == 'approved'
                ? const Color(0xFF087F69)
                : Colors.red.shade700,
            title: decision == 'approved' ? 'Approve Exception' : 'Reject Exception',
            subtitle: 'Work date: $workDate',
          ),
          content: SmartHrDialogWidth(
            maxWidth: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SmartHrKeyboardField(
                    controller: noteController,
                    autofocus: true,
                    maxLines: 3,
                    maxLength: 500,
                    onChanged: (_) => updateDialog(() {}),
                    decoration: InputDecoration(
                      labelText: 'HR review note *',
                      helperText: 'Minimum 5 characters required',
                      errorText: noteController.text.trim().isNotEmpty && noteController.text.trim().length < 5
                          ? 'Enter at least 5 characters'
                          : null,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  const SmartHrDialogNotice(
                    text: 'Review notes are audit-logged and do not alter punch timestamps.',
                  ),
                ],
              ),
            ),
          ),
          actions: [
            OutlinedButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
            FilledButton.icon(
              icon: Icon(decision == 'approved' ? Icons.check_rounded : Icons.close_rounded, size: 18),
              style: decision == 'approved'
                  ? FilledButton.styleFrom(backgroundColor: const Color(0xFF087F69))
                  : FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
              onPressed: noteController.text.trim().length < 5
                  ? null
                  : () => Navigator.pop(dialogContext, noteController.text.trim()),
              label: const Text('Confirm'),
            ),
          ],
        ),
      ),
    );
    smarthrDisposeLater([noteController]);
    if (note == null || !mounted) return;
    try {
      await client.rpc('hr_review_attendance_exception', params: {
        'p_employee_id': employeeId,
        'p_work_date': workDate,
        'p_decision': decision,
        'p_note': note,
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Exception $decision. Punch records unchanged.')),
      );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Review failed: ${smartHrErrorMessage(e)}')),
      );
      }
    }
  }

  // Shift evidence and HR exception decisions (separate from attendance corrections).
  Future<void> showExceptionHistory(Map<String, dynamic> employee) async {
    final id = employee['id'].toString();
    try {
      final rows = List<Map<String, dynamic>>.from(await client
          .from('attendance_exception_review_audit')
          .select('work_date,decision,note,reviewed_by,reviewed_at,previous_decision')
          .eq('employee_id', id)
          .order('reviewed_at', ascending: false).limit(1000));
      if (!mounted) return;
      final reviewerNames = <String, String>{
        for (final row in report)
          if ((row['id']?.toString() ?? '').isNotEmpty)
            row['id'].toString():
                '${row['name'] ?? 'HR Reviewer'}'
                '${(row['employee_code']?.toString().isNotEmpty ?? false) && row['employee_code'] != 'Not assigned' ? ' (${row['employee_code']})' : ''}',
      };
      String formatAuditStamp(Object? raw) {
        final dt = DateTime.tryParse('${raw ?? ''}')?.toLocal();
        if (dt == null) return '${raw ?? '—'}';
        String two(int n) => n.toString().padLeft(2, '0');
        return '${two(dt.day)}/${two(dt.month)}/${dt.year} ${two(dt.hour)}:${two(dt.minute)}';
      }
      String decisionFilter = 'all';
      DateTimeRange? range;
      final dialogSize = smartHrBulkDialogSize(context, maxWidth: 650, maxHeight: 540);
      await showDialog<void>(context: context, builder: (dialogContext) =>
        StatefulBuilder(builder: (dialogContext, update) {
          final filtered = rows.where((r) {
            if (decisionFilter != 'all' && r['decision'] != decisionFilter) return false;
            if (range != null) {
              final date = DateTime.tryParse(r['reviewed_at']?.toString() ?? '')?.toLocal();
              if (date == null) return false;
              final day = DateTime(date.year, date.month, date.day);
              if (day.isBefore(range!.start) || day.isAfter(range!.end)) return false;
            }
            return true;
          }).toList();
          Future<void> exportAudit() async {
            String cell(Object? value) {
              final raw = value?.toString() ?? '';
              final trimmed = raw.trimLeft();
              final safe = (raw.isNotEmpty && '\t\r'.contains(raw[0])) ||
                      (trimmed.isNotEmpty && '=+-@'.contains(trimmed[0]))
                  ? "'$raw"
                  : raw;
              return '"${safe.replaceAll('"', '""')}"';
            }
            // Resolve both employee and reviewer identifiers from current admin-assigned codes.
            final auditIds = <String>{id, ...filtered.map((r) => r['reviewed_by']?.toString() ?? '').where((v) => v.isNotEmpty)};
            final codes = await loadAssignedEmployeeCodes(client, auditIds);
            final employeeCode = requiredAssignedEmployeeCode(codes, id);
            String reviewerExportCode(Object? reviewerId) {
              final key = reviewerId?.toString().trim() ?? '';
              if (key.isEmpty) return '';
              final code = codes[key]?.trim() ?? '';
              return code.isEmpty ? 'Not assigned' : code;
            }
            final csvRows = <List<Object?>>[
              ['Employee', 'Employee ID', 'Work date', 'Decision', 'Previous decision', 'Note', 'Reviewer Employee ID', 'Reviewed at'],
              for (final r in filtered) [employee['name'],employeeCode,r['work_date'],r['decision'],r['previous_decision'],r['note'],
                reviewerExportCode(r['reviewed_by']),r['reviewed_at']],
            ];
            final csv = '\uFEFF${csvRows.map((r) => r.map(cell).join(',')).join('\r\n')}\r\n';
            await saveCsv(Uint8List.fromList(utf8.encode(csv)),
                'smarthr_exception_audit_${safeEmployeeCodeFilename(employeeCode)}.csv');
          }
          return AlertDialog(
            insetPadding: smartHrDialogInsetPadding,
            title: SmartHrDialogHeader(
              icon: Icons.history_rounded,
              title: 'Review Audit History',
              subtitle: '${employee['name']}',
            ),
            content: SizedBox(width: dialogSize.width, height: dialogSize.height, child: Column(children: [
              Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                DropdownButton<String>(value: decisionFilter, items: const [
                  DropdownMenuItem(value: 'all', child: Text('All decisions', maxLines: 1, overflow: TextOverflow.ellipsis)),
                  DropdownMenuItem(value: 'approved', child: Text('Approved', maxLines: 1, overflow: TextOverflow.ellipsis)),
                  DropdownMenuItem(value: 'rejected', child: Text('Rejected', maxLines: 1, overflow: TextOverflow.ellipsis)),
                ], onChanged: (value) => update(() => decisionFilter = value ?? 'all')),
                OutlinedButton.icon(icon: const Icon(Icons.date_range),
                  label: Text(
                    range == null
                        ? 'Review date range'
                        : '${range!.start.year}-${range!.start.month.toString().padLeft(2, '0')}-${range!.start.day.toString().padLeft(2, '0')} to ${range!.end.year}-${range!.end.month.toString().padLeft(2, '0')}-${range!.end.day.toString().padLeft(2, '0')}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onPressed: () async {
                    final picked = await showDateRangePicker(
                      context: dialogContext,
                      firstDate: DateTime(2020), lastDate: DateTime.now(),
                      initialDateRange: range,
                    );
                    if (picked != null && dialogContext.mounted) update(() => range = picked);
                  }),
                if (range != null) TextButton(onPressed: () => update(() => range = null), child: const Text('Clear dates')),
              ]),
              const SizedBox(height: 6),
              Align(alignment: Alignment.centerLeft, child: Text('Showing ${filtered.length} of ${rows.length} loaded audit entries', style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)))),
              const SizedBox(height: 8),
              Expanded(child: filtered.isEmpty
                ? const Center(child: Text('No matching audit entries'))
                : ListView.separated(itemCount: filtered.length,
                    separatorBuilder: (_, __) => const Divider(),
                    itemBuilder: (_, index) {
                      final r = filtered[index];
                      final reviewerId = r['reviewed_by']?.toString() ?? '';
                      final reviewerDisplay = reviewerId.isEmpty
                          ? 'HR Reviewer'
                          : (reviewerNames[reviewerId] ?? 'HR Reviewer');
                      return ListTile(
                        title: Text('${r['work_date']} • ${r['decision']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text('${r['note']}\nPrevious: ${r['previous_decision'] ?? 'none'} • Reviewed: ${formatAuditStamp(r['reviewed_at'])}\nReviewer: $reviewerDisplay'),
                        isThreeLine: true,
                      );
                    })),
            ])),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close')),
              FilledButton.icon(icon: const Icon(Icons.download), label: const Text('Export filtered CSV'),
                onPressed: filtered.isEmpty ? null : () async {
                  try { await exportAudit(); }
                  catch (e) {
                    if (dialogContext.mounted) {
                      ScaffoldMessenger.of(dialogContext).showSnackBar(
                      SnackBar(content: Text('Export failed: ${smartHrErrorMessage(e)}')));
                    }
                  }
                }),
            ],
          );
        }));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Cannot load audit history: ${smartHrErrorMessage(e)}')));
      }
    }
  }

  Future<void> showShiftReview(Map<String, dynamic> employee) async {
    final id = employee['id'].toString();
    final sessions = employeeSessions[id] ?? [];
    final shifts = employeeShifts[id] ?? [];
    final reviews = <String, Map<String, dynamic>>{};
    try {
      final rows = await client.from('attendance_exception_reviews')
          .select('work_date,decision,note,reviewed_at')
          .eq('employee_id', id).limit(250);
      for (final r in rows) { reviews[r['work_date'].toString()] = Map<String, dynamic>.from(r); }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Review status unavailable: ${smartHrErrorMessage(e)}')));
      }
    }
    if (!mounted) return;
    final details = <Widget>[];
    VoidCallback? closeDialog;
    final usedReviewKeys = <String>{};
    final empLeaves = employeeLeaves[id] ?? const <Map<String, dynamic>>[];
    final sortedShifts = List<Map<String, dynamic>>.from(shifts)
      ..sort((a, b) => '${a['work_date']}'.compareTo('${b['work_date']}'));
    final reviewWindows = <({Map<String, dynamic> shift, DateTime date, DateTime start, DateTime end, int grace, bool is24h, Duration lookback})>[];
    for (final shift in sortedShifts) {
      final date = DateTime.tryParse(shift['work_date']?.toString() ?? '');
      final template = shift['shift_templates'];
      if (date == null || template is! Map) continue;
      final start = shiftDateTime(date, template['start_time']);
      var end = shiftDateTime(date, template['end_time']);
      if (start == null || end == null) continue;
      if (!end.isAfter(start)) end = end.add(const Duration(days: 1));
      final is24h = smarthrIs24HourShift(template['start_time'], template['end_time']);
      reviewWindows.add((
        shift: shift,
        date: date,
        start: start,
        end: end,
        grace: (template['grace_minutes'] as num?)?.toInt() ?? 0,
        is24h: is24h,
        lookback: is24h ? const Duration(hours: 2) : const Duration(hours: 6),
      ));
    }
    for (var i = 0; i < reviewWindows.length; i++) {
      final w = reviewWindows[i];
      var matchEnd = w.is24h ? w.end.subtract(const Duration(hours: 2)) : w.end;
      if (i + 1 < reviewWindows.length) {
        final nextLookback = reviewWindows[i + 1].start.subtract(reviewWindows[i + 1].lookback);
        if (nextLookback.isBefore(matchEnd)) matchEnd = nextLookback;
      }
      if (!matchEnd.isAfter(w.start)) matchEnd = w.end;
      final matched = sessions.where((r) {
        final key = '${r['id'] ?? r['clock_in']}';
        if (usedReviewKeys.contains(key)) return false;
        final t = DateTime.tryParse(r['clock_in']?.toString() ?? '')?.toLocal();
        return t != null && !t.isBefore(w.start.subtract(w.lookback))
            && t.isBefore(matchEnd);
      }).toList();
      for (final r in matched) {
        usedReviewKeys.add('${r['id'] ?? r['clock_in']}');
      }
      final exemptFirstHalf = _hasLeaveExempt(empLeaves, w.date, 'first_half');
      final exemptSecondHalf = _hasLeaveExempt(empLeaves, w.date, 'second_half');
      final starts = matched.map((r) => DateTime.tryParse(r['clock_in']?.toString() ?? '')?.toLocal())
          .whereType<DateTime>().toList()..sort();
      final ends = matched.map((r) => DateTime.tryParse(r['clock_out']?.toString() ?? '')?.toLocal())
          .whereType<DateTime>().toList()..sort();
      final late = !exemptFirstHalf && starts.isNotEmpty && starts.first.isAfter(w.start.add(Duration(minutes: w.grace)));
      final early = !exemptSecondHalf && starts.isNotEmpty && ends.isNotEmpty && ends.last.isBefore(w.end);
      String fmt(DateTime? d) => d == null ? '—' : d.toString().substring(0, 16);
      final workDate = w.shift['work_date']?.toString() ?? '';
      final review = reviews[workDate];
      details.add(ListTile(
        isThreeLine: true,
        leading: Icon(starts.isEmpty ? Icons.help_outline : late || early ? Icons.warning_amber_outlined : Icons.check_circle_outline),
        title: Text('Shift: ${fmt(w.start)} – ${fmt(w.end)}'),
        subtitle: Text('First in: ${starts.isEmpty ? 'No punch' : fmt(starts.first)}  |  Last out: ${ends.isEmpty ? '—' : fmt(ends.last)}\n'
            'Grace: ${w.grace} min  •  ${starts.isEmpty ? 'Not assessed' : '${late ? 'Late' : 'On-time in'} / ${early ? 'Early out' : ends.isEmpty ? 'Open session' : 'No early out'}'}'
            '${review == null ? '' : '\nHR review: ${review['decision']} • ${review['note']}'}'),
        trailing: (late || early) ? PopupMenuButton<String>(
          tooltip: 'HR exception decision',
          onSelected: (decision) async {
            closeDialog?.call();
            await reviewException(id, workDate, decision);
            if (mounted) await showShiftReview(employee);
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'approved', child: Text('Approve exception')),
            PopupMenuItem(value: 'rejected', child: Text('Reject exception')),
          ],
        ) : null,
      ));
    }
    showDialog<void>(context: context, builder: (dialogContext) {
      closeDialog = () {
        if (dialogContext.mounted) Navigator.pop(dialogContext);
      };
      return AlertDialog(
        title: SmartHrDialogHeader(
          icon: Icons.schedule_rounded,
          title: 'Shift Review',
          subtitle: '${employee['name']}',
        ),
        content: SizedBox(width: 600, height: 440, child: details.isEmpty
            ? const Center(child: Text('No assigned shifts with valid times in this period'))
            : ListView(children: details)),
        actions: [
          OutlinedButton.icon(onPressed: () {
            Navigator.pop(dialogContext);
            showExceptionHistory(employee);
          }, icon: const Icon(Icons.history, size: 18), label: const Text('Review history')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close')),
        ],
      );
    });
  }

  Future<void> selectDateRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 2),
      initialDateRange: customRange ?? DateTimeRange(
        start: DateTime(month.year, month.month, 1),
        end: DateTime(month.year, month.month + 1, 0),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() { customRange = picked; selectedReportDate = null; dayStatusFilter = 'all'; });
    await load();
  }

  void showEmployeeDetails(Map<String,dynamic> employee) {
    final sessions = employeeSessions[employee['id'].toString()] ?? [];
    showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(
      title: SmartHrDialogHeader(
        icon: Icons.access_time_rounded,
        title: 'Attendance Sessions',
        subtitle: '${employee['name']}',
      ),
      content: SizedBox(width: 480, height: 380, child: sessions.isEmpty
          ? const Center(child: Text('No punch sessions in this date range'))
          : ListView.builder(itemCount: sessions.length, itemBuilder: (_, i) {
              final r = sessions[i];
              final start = DateTime.tryParse('${r['clock_in']}')?.toLocal();
              final end = r['clock_out'] == null ? null : DateTime.tryParse('${r['clock_out']}')?.toLocal();
              return ListTile(
                leading: const Icon(Icons.access_time),
                title: Text(start?.toString().substring(0,16) ?? 'Unknown clock-in'),
                subtitle: Text(end == null ? 'Open session (excluded from work time)' : 'Clock out: ${end.toString().substring(0,16)} • Worked: ${start == null || end.isBefore(start) ? 'Invalid time' : formatWorkTime(end.difference(start))}'),
              );
            })),
      actions: [FilledButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close'))],
    ));
  }

  Future<void> runExport(String format, Future<void> Function() operation) async {
    if (loading || exporting || error != null || visible.isEmpty) return;
    setState(() => exporting = true);
    try {
      await operation();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$format export completed.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$format export failed: ${smartHrErrorMessage(e)}')));
      }
    } finally {
      if (mounted) setState(() => exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasDayRows = !loading && error == null && dayWiseRows.isNotEmpty;
    return Scaffold(
    appBar: AppBar(title: const Text('HR Monthly Attendance'), actions: [IconButton(tooltip: 'Exception dashboard', icon: const Icon(Icons.fact_check_outlined), onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const HrExceptionDashboardPage())))]),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      const SmartHrSectionHeader(
        title: 'Monthly Attendance Report',
        subtitle: 'Analyze employee presence, leave, holidays, and punctuality across the period',
        icon: Icons.calendar_view_month_rounded,
      ),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LayoutBuilder(builder: (context, bounds) {
                final monthText = customRange == null
                    ? '${month.year}-${month.month.toString().padLeft(2, '0')}'
                    : '${customRange!.start.day}/${customRange!.start.month}/${customRange!.start.year} – ${customRange!.end.day}/${customRange!.end.month}/${customRange!.end.year}';
                final exportDisabled = loading || exporting || error != null || visible.isEmpty;
                if (bounds.maxWidth >= 500) {
                  return Row(children: [
                    IconButton(tooltip: 'Previous month', onPressed: loading ? null : () { setState(() { customRange = null; selectedReportDate = null; dayStatusFilter = 'all'; month = DateTime(month.year, month.month - 1); }); load(); }, icon: const Icon(Icons.chevron_left)),
                    InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: loading ? null : selectDateRange,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Text(monthText, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                          const SizedBox(width: 6),
                          const Icon(Icons.date_range, size: 18, color: SmartHrTheme.primary),
                        ]),
                      ),
                    ),
                    IconButton(tooltip: 'Next month', onPressed: loading ? null : () { setState(() { customRange = null; selectedReportDate = null; dayStatusFilter = 'all'; month = DateTime(month.year, month.month + 1); }); load(); }, icon: const Icon(Icons.chevron_right)),
                    const Spacer(),
                    if (exporting) const Padding(padding: EdgeInsets.only(right: 8), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
                    IconButton(tooltip: 'Refresh report', onPressed: loading ? null : load, icon: const Icon(Icons.refresh)),
                    IconButton(tooltip: 'Export PDF', onPressed: exportDisabled ? null : () => runExport('PDF', exportPdf), icon: const Icon(Icons.picture_as_pdf_outlined)),
                    IconButton(tooltip: 'Export CSV', onPressed: exportDisabled ? null : () => runExport('CSV', export), icon: const Icon(Icons.download)),
                    IconButton(tooltip: 'Export Excel XLSX', onPressed: exportDisabled ? null : () => runExport('Excel', exportXlsx), icon: const Icon(Icons.grid_on_outlined)),
                  ]);
                }
                return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    IconButton(tooltip: 'Previous month', onPressed: loading ? null : () { setState(() { customRange = null; selectedReportDate = null; dayStatusFilter = 'all'; month = DateTime(month.year, month.month - 1); }); load(); }, icon: const Icon(Icons.chevron_left)),
                    Expanded(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: loading ? null : selectDateRange,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                            Flexible(child: Text(monthText, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
                            const SizedBox(width: 6),
                            const Icon(Icons.date_range, size: 18, color: SmartHrTheme.primary),
                          ]),
                        ),
                      ),
                    ),
                    IconButton(tooltip: 'Next month', onPressed: loading ? null : () { setState(() { customRange = null; selectedReportDate = null; dayStatusFilter = 'all'; month = DateTime(month.year, month.month + 1); }); load(); }, icon: const Icon(Icons.chevron_right)),
                    IconButton(tooltip: 'Refresh report', onPressed: loading ? null : load, icon: const Icon(Icons.refresh)),
                  ]),
                  const SizedBox(height: 6),
                  if (exporting) const Padding(padding: EdgeInsets.only(bottom: 6), child: LinearProgressIndicator()),
                  SmartHrResponsiveGrid(
                    mobileColumns: 3,
                    tabletColumns: 3,
                    desktopColumns: 3,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: exportDisabled ? null : () => runExport('PDF', exportPdf),
                        icon: const Icon(Icons.picture_as_pdf_outlined, size: 17),
                        label: const Text('PDF', maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                      OutlinedButton.icon(
                        onPressed: exportDisabled ? null : () => runExport('CSV', export),
                        icon: const Icon(Icons.download, size: 17),
                        label: const Text('CSV', maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                      OutlinedButton.icon(
                        onPressed: exportDisabled ? null : () => runExport('Excel', exportXlsx),
                        icon: const Icon(Icons.grid_on_outlined, size: 17),
                        label: const Text('Excel', maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                    ],
                  ),
                ]);
              }),
              const SizedBox(height: 8),
              SmartHrKeyboardField(controller: searchController, decoration: InputDecoration(labelText: 'Search employee',prefixIcon: const Icon(Icons.search), suffixIcon: search.isEmpty ? null : IconButton(tooltip: 'Clear search', onPressed: () { searchController.clear(); setState(() => search = ''); }, icon: const Icon(Icons.close))),
                onChanged: (value) => setState(() => search = value)),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(child: unitFilter('Branch', branches, branchFilter,
                  (v) => setState(() => branchFilter = v ?? 'all'))),
                const SizedBox(width: 10),
                Expanded(child: unitFilter('Department', departments, departmentFilter,
                  (v) => setState(() => departmentFilter = v ?? 'all'))),
              ]),
            ],
          ),
        ),
      ),
      const SizedBox(height: 8),
      SmartHrResponsiveGrid(
        mobileColumns: 2,
        tabletColumns: 4,
        desktopColumns: 4,
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            onPressed: loading ? null : chooseReportDate,
            icon: const Icon(Icons.event, size: 18),
            label: Text(
              selectedReportDate == null ? 'All dates' : dateKey(selectedReportDate!),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          DropdownButtonFormField<String>(
            key: ValueKey('dayStatusFilter_$dayStatusFilter'),
            initialValue: dayStatusFilter,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Attendance status', isDense: true, border: OutlineInputBorder()),
            items: const [
              DropdownMenuItem(value: 'all', child: Text('All statuses', maxLines: 1, overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(value: 'Present', child: Text('Present', maxLines: 1, overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(value: 'Absent', child: Text('Absent', maxLines: 1, overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(value: 'On leave', child: Text('On leave', maxLines: 1, overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(value: 'Weekly off', child: Text('Weekly off', maxLines: 1, overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(value: 'Holiday', child: Text('Holiday', maxLines: 1, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) => setState(() => dayStatusFilter = v ?? 'all'),
          ),
          OutlinedButton.icon(
            onPressed: exporting || !hasDayRows ? null : () => runExport('Date-wise PDF', exportDayWisePdf),
            icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
            label: const Text('Date PDF', maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          OutlinedButton.icon(
            onPressed: exporting || !hasDayRows ? null : () => runExport('Date-wise Excel', exportDayWiseExcel),
            icon: const Icon(Icons.grid_on_outlined, size: 18),
            label: const Text('Date Excel', maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
      if (selectedReportDate != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(() { selectedReportDate = null; dayStatusFilter = 'all'; }),
            icon: const Icon(Icons.clear, size: 16),
            label: const Text('Clear date filter'),
          ),
        ),
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(
          'Absent = assigned shift without a punch. Check approved leave and holidays before treating as payroll absence.',
          style: TextStyle(fontSize: 11.5, color: SmartHrTheme.mutedInk(context), height: 1.35),
        ),
      ),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(child: Text('Showing ${visible.length} of ${report.length} employees',
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: SmartHrTheme.mutedInk(context)))),
        if (search.isNotEmpty || branchFilter != 'all' || departmentFilter != 'all' || selectedReportDate != null || dayStatusFilter != 'all')
          TextButton.icon(onPressed: resetFilters, icon: const Icon(Icons.filter_alt_off_outlined, size: 18), label: const Text('Clear filters')),
      ]),
      const SizedBox(height: 8),
      if (loading) const LinearProgressIndicator(),
      if (error != null) SelectableText('Report unavailable: $error', style: TextStyle(color: Theme.of(context).colorScheme.error)),
      const SizedBox(height: 4),
      if (!loading && error == null && visible.isEmpty)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: SmartHrEmptyCard(
            icon: Icons.event_busy_outlined,
            title: 'No matching report records',
            subtitle: 'Try adjusting your month, branch, department, or status filters.',
          ),
        ),
      const SizedBox(height: 8),
      if (!loading && error == null && visible.isNotEmpty) ...[
        _buildAnalyticsSummaryCard(),
        const SizedBox(height: 10),
      ],
      for (final r in visible)
        Builder(builder: (_) {
          final punct = _punctualityCache.putIfAbsent(
            r['id'].toString(),
            () => punctuality(r['id'].toString()),
          );
          return Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  CircleAvatar(
                    backgroundColor: SmartHrTheme.primary.withValues(alpha: SmartHrTheme.isDark(context) ? .20 : .10),
                    child: const Icon(Icons.person_outline, color: SmartHrTheme.primary),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(r['name'].toString(), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5), maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 2),
                    Text('Employee ID: ${r['employee_code']}  •  ${unitName(branches,r['branch_id'])} • ${unitName(departments,r['department_id'])}',
                      style: TextStyle(fontSize: 12, color: SmartHrTheme.mutedInk(context))),
                  ])),
                  IconButton(tooltip: 'Review late/early details',
                    icon: const Icon(Icons.fact_check_outlined),
                    onPressed: () => showShiftReview(r)),
                ]),
                const SizedBox(height: 10),
                SmartHrResponsiveGrid(
                  mobileColumns: 2,
                  tabletColumns: 3,
                  desktopColumns: 5,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (selectedReportDate != null)
                      SmartHrCompactMetricChip(
                        label: 'Status',
                        value: attendanceStatus(r, selectedReportDate!),
                      ),
                    SmartHrCompactMetricChip(label: 'Days', value: '${r['days']}'),
                    SmartHrCompactMetricChip(label: 'Sessions', value: '${r['sessions']}'),
                    SmartHrCompactMetricChip(label: 'Worked', value: formatWorkTime(r['work_time'] as Duration)),
                    SmartHrCompactMetricChip(
                      label: 'Late',
                      value: '${punct['late']}',
                      accent: const Color(0xFFD97706),
                    ),
                    SmartHrCompactMetricChip(
                      label: 'Early',
                      value: '${punct['early']}',
                      accent: const Color(0xFFD97706),
                    ),
                    if ((r['open'] as int) > 0)
                      SmartHrCompactMetricChip(
                        label: 'Open',
                        value: '${r['open']}',
                        accent: const Color(0xFF0284C7),
                      ),
                  ],
                ),
                const Divider(height: 18),
                Align(alignment: Alignment.centerRight,
                  child: TextButton.icon(onPressed: () => showEmployeeDetails(r),
                    icon: const Icon(Icons.visibility_outlined, size: 18), label: const Text('View sessions'))),
              ]),
            ),
          );
        }),
    ]),
  );
  }
}
