import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'csv_export.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AttendancePage extends StatefulWidget {
  const AttendancePage({super.key});
  @override
  State<AttendancePage> createState() => _AttendancePageState();
}

class _AttendancePageState extends State<AttendancePage> {
  bool busy = false;
  String? error;
  List<Map<String, dynamic>> records = [];
  Map<String, dynamic>? latestSession;
  DateTime? recentSelectedDay; // null = latest sessions

  DateTime selectedMonth = DateTime(DateTime.now().year, DateTime.now().month);
  List<Map<String, dynamic>> monthRecords = [];
  List<Map<String, dynamic>> monthLeaves = [];
  List<Map<String, dynamic>> monthHolidays = [];
  List<Map<String, dynamic>> monthShifts = [];
  Map<String, Map<String, dynamic>> shiftTemplates = {};
  List<int> weeklyOffDays = [];
  Set<String> monthApprovedOtDates = {};
  bool monthBusy = false;
  int _monthLoadSeq = 0;
  String? monthError;

  @override
  void initState() {
    super.initState();
    refresh();
    loadMonth();
  }

  String dayLabel(DateTime day) =>
      '${day.day.toString().padLeft(2, '0')}/${day.month.toString().padLeft(2, '0')}/${day.year}';

  Future<void> chooseRecentDay() async {
    final today = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: recentSelectedDay ?? today,
      firstDate: DateTime(2020),
      lastDate: today,
      helpText: 'Select attendance date',
    );
    if (picked == null || !mounted) return;
    setState(() => recentSelectedDay = picked);
    await refresh();
  }

  Future<void> refresh() async {
    if (!mounted) return;
    setState(() { busy = true; error = null; });
    try {
      final client = Supabase.instance.client;
      final uid = client.auth.currentUser?.id;
      final day = recentSelectedDay;
      final latestFuture = uid == null || day == null
          ? Future<Map<String, dynamic>?>.value(null)
          : client
              .from('attendance_sessions')
              .select('id,clock_in,clock_out')
              .eq('user_id', uid)
              .order('clock_in', ascending: false)
              .limit(1)
              .maybeSingle();
      // Fetch only the current user's sessions (HR/Admin RLS allows reading all users).
      final rowsFuture = uid == null
          ? Future.value(<Map<String, dynamic>>[])
          : (() {
              final query = client
                  .from('attendance_sessions')
                  .select('id,clock_in,clock_out')
                  .eq('user_id', uid);
              return day == null
                  ? query.order('clock_in', ascending: false).limit(50)
                  : query
                      .gte('clock_in', DateTime(day.year, day.month, day.day).toUtc().toIso8601String())
                      .lt('clock_in', DateTime(day.year, day.month, day.day + 1).toUtc().toIso8601String())
                      .order('clock_in', ascending: false);
            })();
      final fetched = await Future.wait<dynamic>([rowsFuture, latestFuture]);
      final rowList = List<Map<String, dynamic>>.from(fetched[0] as List);
      final latestRow = day == null
          ? (rowList.isEmpty ? null : Map<String, dynamic>.from(rowList.first))
          : (fetched[1] as Map<String, dynamic>?);
      if (mounted) {
        setState(() {
          records = rowList;
          latestSession = latestRow;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = 'Unable to load attendance: ${smartHrErrorMessage(e)}');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> loadMonth() async {
    if (!mounted) return;
    final seq = ++_monthLoadSeq;
    setState(() { monthBusy = true; monthError = null; });
    try {
      final client = Supabase.instance.client;
      final uid = client.auth.currentUser?.id;
      final start = DateTime(selectedMonth.year, selectedMonth.month, 1);
      final end = DateTime(selectedMonth.year, selectedMonth.month + 1, 1);
      final startKey = '${start.year}-${start.month.toString().padLeft(2, '0')}-01';
      final endExclusiveKey = '${end.year}-${end.month.toString().padLeft(2, '0')}-01';
      final lastDayKey = '${end.subtract(const Duration(days: 1)).year}-${end.subtract(const Duration(days: 1)).month.toString().padLeft(2, '0')}-${end.subtract(const Duration(days: 1)).day.toString().padLeft(2, '0')}';

      final fetchStart = start.subtract(const Duration(days: 1));
      final fetchEnd = end.add(const Duration(days: 1));
      final baseResults = await Future.wait<dynamic>([
        uid == null ? Future.value(<Map<String, dynamic>>[]) :
            client.from('attendance_sessions').select('id,clock_in,clock_out')
                .eq('user_id', uid)
                .gte('clock_in', fetchStart.toUtc().toIso8601String())
                .lt('clock_in', fetchEnd.toUtc().toIso8601String())
                .order('clock_in', ascending: true).limit(1000),
        uid == null ? Future.value(<Map<String, dynamic>>[]) :
            client.from('leave_requests').select('start_date,end_date,status,leave_type,day_fraction,half_day_period')
                .eq('employee_id', uid).eq('status', 'approved')
                .lte('start_date', lastDayKey).gte('end_date', startKey)
                .then((v) => List<Map<String, dynamic>>.from(v))
                .catchError((_) => client.from('leave_requests').select('start_date,end_date,status,leave_type')
                    .eq('employee_id', uid).eq('status', 'approved')
                    .lte('start_date', lastDayKey).gte('end_date', startKey)
                    .then((v) => List<Map<String, dynamic>>.from(v))),
        uid == null ? Future.value(null) :
            client.from('employee_records').select('branch_id').eq('user_id', uid).maybeSingle(),
        client.from('holidays').select('holiday_date,title,is_optional,branch_id')
            .gte('holiday_date', startKey).lt('holiday_date', endExclusiveKey),
        uid == null ? Future.value(<Map<String, dynamic>>[]) :
            client.from('shift_assignments').select('work_date,shift_id')
                .eq('employee_id', uid).gte('work_date', startKey).lt('work_date', endExclusiveKey),
        uid == null ? Future.value(null) :
            client.from('employee_default_shifts').select('shift_id,effective_from')
                .eq('employee_id', uid).maybeSingle(),
        uid == null ? Future.value(<Map<String, dynamic>>[]) :
            client.from('employee_default_shift_history').select('shift_id,effective_from')
                .eq('employee_id', uid)
                .then((v) => List<Map<String, dynamic>>.from(v))
                .catchError((_) => <Map<String, dynamic>>[]),
        uid == null ? Future.value(null) :
            client.from('employee_weekly_off').select('weekdays').eq('employee_id', uid).maybeSingle(),
        uid == null ? Future.value(<Map<String, dynamic>>[]) :
            client.from('overtime_requests').select('work_date')
                .eq('employee_id', uid)
                .eq('status', 'approved')
                .gte('work_date', startKey)
                .lt('work_date', endExclusiveKey)
                .then((v) => List<Map<String, dynamic>>.from(v))
                .catchError((_) => <Map<String, dynamic>>[]),
      ]);

      if (!mounted || seq != _monthLoadSeq) return;

      final rows = List<Map<String, dynamic>>.from(baseResults[0] as List);
      final leaves = List<Map<String, dynamic>>.from(baseResults[1] as List);
      final branchId = (baseResults[2] as Map?)?['branch_id']?.toString();
      final allHolidays = List<Map<String, dynamic>>.from(baseResults[3] as List);
      final holidays = allHolidays.where((holiday) =>
          holiday['branch_id'] == null ||
          (branchId != null && holiday['branch_id'].toString() == branchId)).toList();
      final shifts = List<Map<String, dynamic>>.from(baseResults[4] as List);
      final recurring = baseResults[5] as Map<String, dynamic>?;
      final history = List<Map<String, dynamic>>.from(baseResults[6] as List);
      final weeklyOff = baseResults[7] as Map<String, dynamic>?;
      final approvedOtRows = List<Map<String, dynamic>>.from(baseResults[8] as List);
      final approvedOtDates = approvedOtRows
          .map((r) => r['work_date']?.toString().split('T').first)
          .whereType<String>()
          .where((s) => s.isNotEmpty)
          .toSet();
      final weeklySet = (weeklyOff?['weekdays'] as List<dynamic>? ?? [])
          .whereType<num>().map((n) => n.toInt()).toSet();
      final mandatoryHolidayKeys = holidays
          .where((r) => r['is_optional'] != true)
          .map((r) => r['holiday_date']?.toString())
          .whereType<String>()
          .toSet();

      // Build recurring timeline matching smarthrFillRecurringShifts (history + current).
      final timeline = <({DateTime date, String shiftId, int rank})>[];
      for (final h in history) {
        final sid = h['shift_id']?.toString();
        final eff = DateTime.tryParse('${h['effective_from']}');
        if (sid != null && eff != null) {
          timeline.add((date: DateTime(eff.year, eff.month, eff.day), shiftId: sid, rank: 0));
        }
      }
      if (recurring != null) {
        final sid = recurring['shift_id']?.toString();
        final eff = DateTime.tryParse('${recurring['effective_from']}');
        if (sid != null && eff != null) {
          timeline.add((date: DateTime(eff.year, eff.month, eff.day), shiftId: sid, rank: 1));
        }
      }
      if (timeline.isNotEmpty) {
        timeline.sort((a, b) { final c = a.date.compareTo(b.date); return c != 0 ? c : a.rank.compareTo(b.rank); });
        final existingDates = shifts.map((s) => s['work_date']?.toString()).toSet();
        final dayCount = DateTime(start.year, start.month + 1, 0).day;
        for (var day = 1; day <= dayCount; day++) {
          final date = DateTime(start.year, start.month, day);
          final key = '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
          if (existingDates.contains(key)) continue;
          if (weeklySet.contains(date.weekday) || mandatoryHolidayKeys.contains(key)) {
            continue;
          }
          String? matchedShiftId;
          for (final c in timeline) {
            if (c.date.isAfter(date)) break;
            matchedShiftId = c.shiftId;
          }
          if (matchedShiftId != null) {
            shifts.add({'work_date': key, 'shift_id': matchedShiftId});
          }
        }
      }

      // Fetch templates separately; no PostgREST foreign-key relationship required.
      final shiftIds = shifts.map((s) => s['shift_id']?.toString())
          .whereType<String>().toSet().toList();
      final templates = shiftIds.isEmpty ? <Map<String, dynamic>>[] :
          List<Map<String, dynamic>>.from(await client
              .from('shift_templates')
              .select('id,name,start_time,end_time,grace_minutes')
              .inFilter('id', shiftIds));
      final templateMap = <String, Map<String, dynamic>>{
        for (final t in templates) t['id'].toString(): t,
      };
      if (mounted && seq == _monthLoadSeq) {
        setState(() {
        weeklyOffDays = (weeklyOff?['weekdays'] as List<dynamic>? ?? [])
            .whereType<num>().map((n) => n.toInt()).toList();
        monthApprovedOtDates = approvedOtDates;
        monthShifts = shifts;
        shiftTemplates = templateMap;
        monthRecords = rows;
        monthLeaves = leaves;
        monthHolidays = holidays;
      });
      }
    } catch (e) {
      if (mounted && seq == _monthLoadSeq) setState(() => monthError = 'Unable to load calendar: ${smartHrErrorMessage(e)}');
    } finally {
      if (mounted && seq == _monthLoadSeq) setState(() => monthBusy = false);
    }
  }

  void changeMonth(int offset) {
    setState(() {
      selectedMonth = DateTime(selectedMonth.year, selectedMonth.month + offset);
      monthRecords = [];
      monthLeaves = [];
      monthHolidays = [];
      monthShifts = [];
      shiftTemplates = {};
      weeklyOffDays = [];
      monthApprovedOtDates = {};
    });
    loadMonth();
  }

  String _leaveStatusLabel(Map<String, dynamic> leave) {
    final raw = (leave['leave_type']?.toString() ?? '').toLowerCase().trim();
    return switch (raw) {
      'casual' || 'casual leave' => 'Casual Leave',
      'sick' || 'sick leave' => 'Sick Leave',
      'earned' || 'earned leave' => 'Earned Leave',
      'unpaid' || 'unpaid leave' => 'Unpaid Leave',
      'comp_off' || 'comp off' => 'Comp Off',
      _ => 'Leave',
    };
  }

  String _daySessionStatus(List<Map<String, dynamic>> sessions) =>
      sessions.any((r) => r['clock_out'] == null) ? 'Open' : 'Present';

  String _formatCount(num value) =>
      value == value.roundToDouble() ? '${value.toInt()}' : value.toStringAsFixed(1);

  List<Map<String, dynamic>> _leavesForDate(DateTime date) => monthLeaves.where((r) {
    final from = DateTime.tryParse('${r['start_date']}');
    final to = DateTime.tryParse('${r['end_date']}');
    return from != null && to != null && !date.isBefore(from) && !date.isAfter(to);
  }).toList();

  double _leaveDayFraction(List<Map<String, dynamic>> leaves) {
    if (leaves.isEmpty) return 0;
    var sum = 0.0;
    for (final l in leaves) {
      final frac = double.tryParse('${l['day_fraction'] ?? 1}') ?? 1.0;
      sum += frac <= 0 ? 1.0 : frac;
    }
    return sum > 1.0 ? 1.0 : sum;
  }

  Map<String, num> monthlySummary() {
    final counts = <String, num>{
      'Present': 0, 'Open': 0, 'Casual Leave': 0, 'Sick Leave': 0, 'Earned Leave': 0, 'Unpaid Leave': 0, 'Comp Off': 0, 'Leave': 0, 'Holiday': 0,
      'Weekly off': 0, 'Absent': 0, 'No record': 0,
      'Future shifts': 0,
    };
    final today = DateTime.now();
    final lastDay = DateTime(selectedMonth.year, selectedMonth.month + 1, 0).day;
    final sessionsByDay = <int, List<Map<String, dynamic>>>{};
    for (final session in monthRecords) {
      final dt = DateTime.tryParse('${session['clock_in']}')?.toLocal();
      if (dt != null && dt.year == selectedMonth.year && dt.month == selectedMonth.month) {
        sessionsByDay.putIfAbsent(dt.day, () => []).add(session);
      }
    }
    for (var day = 1; day <= lastDay; day++) {
      final date = DateTime(selectedMonth.year, selectedMonth.month, day);
      final key = '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
      final sessions = sessionsByDay[day] ?? [];
      final dayLeaves = _leavesForDate(date);
      final approvedLeave = dayLeaves.firstOrNull;
      final holiday = monthHolidays.any((r) => r['holiday_date'] == key && r['is_optional'] != true);
      final hasApprovedOt = monthApprovedOtDates.contains(key);
      final scheduled = monthShifts.any((r) => r['work_date'] == key);
      final future = date.isAfter(DateTime(today.year, today.month, today.day));
      final status = sessions.isNotEmpty
          ? _daySessionStatus(sessions)
          : hasApprovedOt ? 'Present'
          : holiday ? 'Holiday'
          : weeklyOffDays.contains(date.weekday) ? 'Weekly off'
          : approvedLeave != null ? _leaveStatusLabel(approvedLeave)
          : future ? (scheduled ? 'Future shifts' : '')
          : scheduled && date.isBefore(DateTime(today.year, today.month, today.day)) ? 'Absent' : 'No record';
      if (counts.containsKey(status)) {
        final inc = (sessions.isEmpty && !hasApprovedOt && !holiday && !weeklyOffDays.contains(date.weekday) && approvedLeave != null)
            ? _leaveDayFraction(dayLeaves)
            : 1;
        counts[status] = counts[status]! + inc;
      }
    }
    return counts;
  }


  String _csvCell(Object? value) {
    final v = (value ?? '').toString();
    // Quote every cell; neutralize spreadsheet formula injection.
    final safe = (RegExp(r'^[\s]*[=+@\-]').hasMatch(v) || v.startsWith('\t') || v.startsWith('\r')) ? "'$v" : v;
    return '"${safe.replaceAll('"', '""')}"';
  }

  Future<void> exportMonthlyCsv() async {
    if (monthBusy || monthError != null) return;
    try {
      final today = DateTime.now();
      final lastDay = DateTime(selectedMonth.year, selectedMonth.month + 1, 0).day;
      final lines = <List<String>>[
        ['Date', 'Status', 'Sessions', 'First clock in (local)', 'Last clock out (local)']
      ];
      for (var day = 1; day <= lastDay; day++) {
        final date = DateTime(selectedMonth.year, selectedMonth.month, day);
        final key = '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
        final sessions = monthRecords.where((r) {
          final dt = DateTime.tryParse('${r['clock_in']}')?.toLocal();
          return dt != null && dt.year == date.year && dt.month == date.month && dt.day == day;
        }).toList();
        final approvedLeave = monthLeaves.where((r) {
          final from = DateTime.tryParse('${r['start_date']}');
          final to = DateTime.tryParse('${r['end_date']}');
          return from != null && to != null && !date.isBefore(from) && !date.isAfter(to);
        }).firstOrNull;
        final holiday = monthHolidays.any((r) => r['holiday_date'] == key && r['is_optional'] != true);
        final hasApprovedOt = monthApprovedOtDates.contains(key);
        final scheduled = monthShifts.any((r) => r['work_date'] == key);
        final future = date.isAfter(DateTime(today.year, today.month, today.day));
        final status = sessions.isNotEmpty
            ? _daySessionStatus(sessions)
            : hasApprovedOt ? 'Present'
            : holiday ? 'Holiday'
            : weeklyOffDays.contains(date.weekday) ? 'Weekly off'
            : approvedLeave != null ? _leaveStatusLabel(approvedLeave)
            : future ? (scheduled ? 'Future shifts' : 'Future')
            : scheduled && date.isBefore(DateTime(today.year, today.month, today.day)) ? 'Absent' : 'No record';
        final ins = sessions.map((r) => DateTime.tryParse('${r['clock_in']}')?.toLocal())
            .whereType<DateTime>().toList()..sort();
        final outs = sessions.map((r) => DateTime.tryParse('${r['clock_out']}')?.toLocal())
            .whereType<DateTime>().toList()..sort();
        lines.add([key, status, '${sessions.length}',
          ins.isEmpty ? '' : ins.first.toIso8601String(),
          outs.isEmpty ? '' : outs.last.toIso8601String()]);
      }
      final summary = monthlySummary();
      lines.add([]);
      lines.add(['Summary status', 'Days']);
      for (final entry in summary.entries) {
        lines.add([entry.key, _formatCount(entry.value)]);
      }
      lines.add([]);
      lines.add(['Note', 'Indicative calendar data only. Absent is shown for past scheduled days without punches or approved leave. Not for payroll approval.']);
      final csv = '\uFEFF${lines.map((line) => line.map(_csvCell).join(',')).join('\r\n')}\r\n';
      await saveCsv(Uint8List.fromList(utf8.encode(csv)),
          'smarthr_attendance_${selectedMonth.year}_${selectedMonth.month.toString().padLeft(2, '0')}.csv');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('CSV export failed: ${smartHrErrorMessage(e)}')));
      }
    }
  }

  // Indicative metrics only; payroll approval requires separate validation.
  // Shift times are interpreted in the phone's local timezone.
  static const int overtimeThresholdMinutes = 60;

  DateTime? _shiftTime(DateTime day, Object? value) {
    final parts = value?.toString().split(':') ?? [];
    if (parts.length < 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
      return null;
    }
    return DateTime(day.year, day.month, day.day, h, m);
  }

  Map<String, Map<String, int>> _allShiftMetricsByDate() {
    final sorted = List<Map<String, dynamic>>.from(monthShifts)
      ..sort((a, b) => '${a['work_date']}'.compareTo('${b['work_date']}'));
    final windows = <({String key, DateTime date, DateTime start, DateTime end, int grace, bool is24h, Duration lookback})>[];
    for (final assignment in sorted) {
      final date = DateTime.tryParse('${assignment['work_date']}');
      final template = shiftTemplates[assignment['shift_id']?.toString()];
      if (date == null || template == null) continue;
      final start = _shiftTime(date, template['start_time']);
      var end = _shiftTime(date, template['end_time']);
      if (start == null || end == null) continue;
      if (!end.isAfter(start)) end = end.add(const Duration(days: 1));
      final is24h = '${template['start_time'] ?? ''}' == '${template['end_time'] ?? ''}';
      final grace = (template['grace_minutes'] as num?)?.toInt() ?? 0;
      windows.add((
        key: '${assignment['work_date']}',
        date: date,
        start: start,
        end: end,
        grace: grace,
        is24h: is24h,
        lookback: const Duration(hours: 2),
      ));
    }
    final result = <String, Map<String, int>>{};
    final usedKeys = <String>{};
    for (var i = 0; i < windows.length; i++) {
      final w = windows[i];
      final lookbackStart = w.start.subtract(w.lookback);
      var matchEnd = w.is24h ? w.end.subtract(const Duration(hours: 2)) : w.end;
      if (i + 1 < windows.length) {
        final nextLookback = windows[i + 1].start.subtract(windows[i + 1].lookback);
        if (nextLookback.isBefore(matchEnd)) matchEnd = nextLookback;
      }
      if (!matchEnd.isAfter(w.start)) matchEnd = w.end;
      final relevant = monthRecords.where((r) {
        final sKey = '${r['id'] ?? r['clock_in']}';
        if (usedKeys.contains(sKey)) return false;
        final clockIn = DateTime.tryParse('${r['clock_in']}')?.toLocal();
        return clockIn != null && !clockIn.isBefore(lookbackStart) && clockIn.isBefore(matchEnd);
      }).toList();
      final completed = relevant.where((r) => r['clock_out'] != null).toList();
      if (completed.isEmpty) continue;
      for (final r in relevant) {
        usedKeys.add('${r['id'] ?? r['clock_in']}');
      }
      final ins = completed.map((r) => DateTime.tryParse('${r['clock_in']}')?.toLocal())
          .whereType<DateTime>().toList()..sort();
      final outs = completed.map((r) => DateTime.tryParse('${r['clock_out']}')?.toLocal())
          .whereType<DateTime>().toList()..sort();
      if (ins.isEmpty || outs.isEmpty) continue;
      final dayLeaves = _leavesForDate(w.date);
      final exemptFirstHalf = dayLeaves.any((l) {
        final period = l['half_day_period']?.toString();
        final frac = double.tryParse('${l['day_fraction'] ?? 1}') ?? 1.0;
        return period == 'first_half' || frac >= 1.0;
      });
      final exemptSecondHalf = dayLeaves.any((l) {
        final period = l['half_day_period']?.toString();
        final frac = double.tryParse('${l['day_fraction'] ?? 1}') ?? 1.0;
        return period == 'second_half' || frac >= 1.0;
      });
      final lateMin = ins.first.isAfter(w.start.add(Duration(minutes: w.grace)))
          ? ins.first.difference(w.start).inMinutes
          : 0;
      final earlyMin = w.end.difference(outs.last).inMinutes;
      final otStart = w.end.add(const Duration(minutes: overtimeThresholdMinutes));
      final overtimeMin = outs.last.difference(otStart).inMinutes;
      result[w.key] = {
        'late': exemptFirstHalf ? 0 : (lateMin > 0 ? lateMin : 0),
        'early': exemptSecondHalf ? 0 : (earlyMin > 0 ? earlyMin : 0),
        'overtime': overtimeMin > 0 ? overtimeMin : 0,
      };
    }
    return result;
  }

  Map<String, int> monthlyShiftMetrics([Map<String, Map<String, int>>? byDate]) {
    final map = byDate ?? _allShiftMetricsByDate();
    final totals = <String, int>{
      'lateDays': 0, 'earlyDays': 0, 'overtimeMinutes': 0,
      'evaluatedShifts': 0,
    };
    for (final metrics in map.values) {
      totals['evaluatedShifts'] = totals['evaluatedShifts']! + 1;
      if (metrics['late']! > 0) totals['lateDays'] = totals['lateDays']! + 1;
      if (metrics['early']! > 0) totals['earlyDays'] = totals['earlyDays']! + 1;
      totals['overtimeMinutes'] = totals['overtimeMinutes']! + metrics['overtime']!;
    }
    return totals;
  }

  Widget monthlySummaryCard() {
    final counts = monthlySummary();
    final shiftMetrics = monthlyShiftMetrics();
    final entries = counts.entries.where((e) => e.key != 'Future shifts' || e.value > 0).toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('Monthly Attendance Summary', style: Theme.of(context).textTheme.titleMedium)),
            TextButton.icon(
              onPressed: monthBusy || monthError != null ? null : exportMonthlyCsv,
              icon: const Icon(Icons.download_outlined),
              label: const Text('Export CSV'),
            ),
          ]),
          const SizedBox(height: 8),
          if (monthBusy) const LinearProgressIndicator(),
          if (monthError != null)
            Text('Summary unavailable until calendar data loads successfully.',
                style: TextStyle(color: Theme.of(context).colorScheme.error))
          else SmartHrResponsiveGrid(
            mobileColumns: 2,
            tabletColumns: 3,
            desktopColumns: 4,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final entry in entries)
                SmartHrCompactMetricChip(
                  label: entry.key,
                  value: _formatCount(entry.value),
                ),
            ],
          ),
          if (!monthBusy && monthError == null) ...[
            const SizedBox(height: 8),
            SmartHrResponsiveGrid(
              mobileColumns: 2,
              tabletColumns: 3,
              desktopColumns: 3,
              spacing: 8,
              runSpacing: 8,
              children: [
                SmartHrCompactMetricChip(
                  label: 'Late',
                  value: '${shiftMetrics['lateDays']}d',
                  accent: const Color(0xFFB45309),
                ),
                SmartHrCompactMetricChip(
                  label: 'Early Exit',
                  value: '${shiftMetrics['earlyDays']}d',
                  accent: const Color(0xFFB45309),
                ),
                SmartHrCompactMetricChip(
                  label: 'OT',
                  value: '${shiftMetrics['overtimeMinutes']! ~/ 60}h '
                      '${shiftMetrics['overtimeMinutes']! % 60}m',
                  accent: const Color(0xFF047857),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text('Calculated from ${shiftMetrics['evaluatedShifts']} completed assigned shifts. '
                'Preliminary only; not approved for payroll.',
                style: const TextStyle(fontSize: 11)),
          ],
          const SizedBox(height: 6),
          const Text('Counts are calendar-day indicators, not approved payroll or absence totals. '
              'Absence indicators require HR review before payroll.',
              style: TextStyle(fontSize: 11)),
        ]),
      ),
    );
  }

  String _dayKey(DateTime day) =>
      '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

  String _clockLabel(Object? value) {
    final time = DateTime.tryParse(value?.toString() ?? '')?.toLocal();
    if (time == null) return 'Not recorded';
    final hour = time.hour % 12 == 0 ? 12 : time.hour % 12;
    return '$hour:${time.minute.toString().padLeft(2, '0')} ${time.hour < 12 ? 'AM' : 'PM'}';
  }

  String _minutesLabel(int minutes) => '${minutes ~/ 60}h ${minutes % 60}m';

  Future<void> _showDayDetails(DateTime day, List<Map<String, dynamic>> sessions,
      String status, Map<String, dynamic>? assignment, Map<String, int>? metrics) async {
    final template = assignment == null ? null :
        shiftTemplates[assignment['shift_id']?.toString()];
    final completedMinutes = sessions.fold<int>(0, (total, session) {
      final start = DateTime.tryParse('${session['clock_in']}');
      final end = DateTime.tryParse('${session['clock_out']}');
      if (start == null || end == null || end.isBefore(start)) return total;
      return total + end.difference(start).inMinutes;
    });
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${_dayKey(day)} • $status',
                  style: Theme.of(sheetContext).textTheme.titleLarge),
              const SizedBox(height: 12),
              if (template != null) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.schedule),
                  title: Text('${template['name'] ?? 'Assigned shift'}'),
                  subtitle: Text('Scheduled: ${template['start_time']} – ${template['end_time']}'),
                ),
              ] else const ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('No assigned shift for this date'),
              ),
              for (final session in sessions)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.access_time),
                  title: Text('In: ${_clockLabel(session['clock_in'])}'),
                  subtitle: Text('Out: ${_clockLabel(session['clock_out'])}'),
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Recorded working time'),
                trailing: Text(_minutesLabel(completedMinutes)),
              ),
              if (monthApprovedOtDates.contains(_dayKey(day)))
                const ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.verified_outlined, color: Colors.green),
                  title: Text('Worked on Holiday / Weekly off'),
                  subtitle: Text('Approved OT / Comp Off credit recorded for this date'),
                ),
              if (metrics != null) ...[
                ListTile(title: const Text('Late'), trailing: Text(_minutesLabel(metrics['late'] ?? 0))),
                ListTile(title: const Text('Early exit'), trailing: Text(_minutesLabel(metrics['early'] ?? 0))),
                ListTile(title: const Text('Eligible overtime'), trailing: Text(_minutesLabel(metrics['overtime'] ?? 0))),
              ],
              const Text('Indicative only. Sessions and breaks require HR review; overtime is not payroll-approved.',
                  style: TextStyle(fontSize: 12)),
            ],
          )),
        ),
      ),
    );
  }

  Widget attendanceCalendar() {
    final first = DateTime(selectedMonth.year, selectedMonth.month, 1);
    final days = DateTime(selectedMonth.year, selectedMonth.month + 1, 0).day;
    final today = DateTime.now();
    final sessionsByDay = <int, List<Map<String, dynamic>>>{};
    for (final r in monthRecords) {
      final date = DateTime.tryParse('${r['clock_in']}')?.toLocal();
      if (date != null && date.year == selectedMonth.year && date.month == selectedMonth.month) {
        sessionsByDay.putIfAbsent(date.day, () => []).add(r);
      }
    }
    final shiftMetricsByDate = _allShiftMetricsByDate();
    final offset = first.weekday - 1; // Monday-first
    final cells = <Widget>[];
    for (var i = 0; i < offset; i++) {
      cells.add(const SizedBox.shrink());
    }
    for (var day = 1; day <= days; day++) {
      final sessions = sessionsByDay[day] ?? [];
      final isFuture = DateTime(selectedMonth.year, selectedMonth.month, day).isAfter(DateTime(today.year, today.month, today.day));
      final isToday = selectedMonth.year == today.year && selectedMonth.month == today.month && day == today.day;
      final date = DateTime(selectedMonth.year, selectedMonth.month, day);
      final approvedLeave = _leavesForDate(date).firstOrNull;
      final holiday = monthHolidays.any((r) => r['holiday_date'] ==
          '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}'
          && r['is_optional'] != true);
      final dayKey = '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
      final assignment = monthShifts.where((r) => r['work_date'] == dayKey).firstOrNull;
      final scheduled = assignment != null;
      final metrics = shiftMetricsByDate[dayKey];
      final weeklyOff = weeklyOffDays.contains(date.weekday);
      final hasApprovedOt = monthApprovedOtDates.contains(dayKey);
      final label = sessions.isNotEmpty
          ? _daySessionStatus(sessions)
          : hasApprovedOt ? 'Present'
          : holiday ? 'Holiday'
          : weeklyOff ? 'Weekly off'
          : approvedLeave != null ? _leaveStatusLabel(approvedLeave)
          : isFuture ? (scheduled ? 'Shift' : '')
          : scheduled && !isToday ? 'Absent' : 'No record';
      final displayLabel = !holiday && !weeklyOff && label == 'Present' && (metrics?['late'] ?? 0) > 0
          ? 'Late' : label;
      final statusColor = switch (displayLabel) {
        'Present' => Colors.green,
        'Late' => Colors.orange,
        'Open' => Colors.blue,
        'Casual Leave' || 'Sick Leave' || 'Earned Leave' || 'Unpaid Leave' || 'Comp Off' => Colors.purple,
        'Holiday' || 'Weekly off' => Colors.teal,
        'Absent' => Colors.red,
        'Leave' => Colors.purple,
        _ => Theme.of(context).colorScheme.onSurfaceVariant,
      };
      cells.add(InkWell(
        onTap: monthBusy || monthError != null ? null : () =>
            _showDayDetails(date, sessions, displayLabel, assignment, metrics),
        borderRadius: BorderRadius.circular(12),
        child: Container(
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
        decoration: BoxDecoration(
          color: statusColor.withValues(alpha: 0.075),
          border: Border.all(color: isToday ? Theme.of(context).colorScheme.primary : statusColor.withValues(alpha: 0.24), width: isToday ? 2 : 1),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('$day', style: TextStyle(fontWeight: FontWeight.w700, color: isToday ? Theme.of(context).colorScheme.primary : null)),
              if (isToday) Container(
                width: 4, height: 4,
                margin: const EdgeInsets.only(top: 2),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primary,
                  shape: BoxShape.circle),
              ),
              const SizedBox(height: 2),
              Text(displayLabel, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600,
                color: statusColor)),
            ]),
          ),
        ),
      )));
    }
    final presentDays = sessionsByDay.keys.length;
    return Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          IconButton(tooltip: 'Previous month', onPressed: monthBusy ? null : () => changeMonth(-1), icon: const Icon(Icons.chevron_left)),
          Expanded(child: Text('${selectedMonth.year}-${selectedMonth.month.toString().padLeft(2, '0')}  Attendance Calendar',
            textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium)),
          IconButton(tooltip: 'Next month', onPressed: monthBusy ? null : () => changeMonth(1), icon: const Icon(Icons.chevron_right)),
        ]),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: monthBusy ||
                (selectedMonth.year == DateTime.now().year &&
                 selectedMonth.month == DateTime.now().month)
              ? null
              : () {
                  final now = DateTime.now();
                  final delta = (now.year - selectedMonth.year) * 12 +
                      now.month - selectedMonth.month;
                  changeMonth(delta);
                },
            icon: const Icon(Icons.today_outlined, size: 18),
            label: const Text('Current month'),
          ),
        ),
        if (monthBusy) const LinearProgressIndicator(),
        if (monthError != null) Text(monthError!, style: const TextStyle(color: Colors.red)),
        Text('Days with sessions: $presentDays • Sessions: ${monthRecords.length}'),
        const SizedBox(height: 8),
        const SmartHrResponsiveGrid(
          mobileColumns: 2,
          tabletColumns: 3,
          desktopColumns: 6,
          spacing: 8,
          runSpacing: 8,
          children: [
            SmartHrLegendChip(label: 'Present', color: Colors.green),
            SmartHrLegendChip(label: 'Late', color: Colors.orange),
            SmartHrLegendChip(label: 'Approved leave', color: Colors.purple),
            SmartHrLegendChip(label: 'Absent', color: Colors.red),
            SmartHrLegendChip(label: 'Holiday / Off', color: Colors.teal),
            SmartHrLegendChip(label: 'Open punch', color: Colors.blue),
          ],
        ),
        const SizedBox(height: 8),
        const Row(children: [
          Expanded(child: Center(child: Text('Mon'))), Expanded(child: Center(child: Text('Tue'))),
          Expanded(child: Center(child: Text('Wed'))), Expanded(child: Center(child: Text('Thu'))),
          Expanded(child: Center(child: Text('Fri'))), Expanded(child: Center(child: Text('Sat'))),
          Expanded(child: Center(child: Text('Sun'))),
        ]),
        const SizedBox(height: 6),
        LayoutBuilder(builder: (context, constraints) {
          // Wider cells on small screens avoid cramped calendar labels.
          final ratio = constraints.maxWidth < 450 ? 0.56 :
              constraints.maxWidth < 750 ? 0.85 : 1.15;
          return GridView.count(
            crossAxisCount: 7,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 4,
            crossAxisSpacing: 4,
            childAspectRatio: ratio,
            children: cells,
          );
        }),
        const SizedBox(height: 6),
        const Text('Tap any date to view punches, assigned shift and indicative time calculations.',
          style: TextStyle(fontSize: 12)),
        const SizedBox(height: 6),
        const Text('Weekly off follows the HR-configured employee weekdays (Monday=1 to Sunday=7). Past scheduled days without punches are marked Absent; HR must review before payroll.',
          style: TextStyle(fontSize: 11)),
      ],
    )));
  }

  Future<Position> _capturePunchLocation() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw Exception('Enable device location services before punching.');
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      throw Exception('Location permission is required for GPS attendance.');
    }
    final position = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 25),
      ),
    );
    if (!position.accuracy.isFinite || position.accuracy <= 0 || position.accuracy > 150) {
      throw Exception('GPS accuracy is ${position.accuracy.toStringAsFixed(0)}m (needs <= 150m). Move to an open area and retry.');
    }
    return position;
  }

  Future<void> punch(bool clockIn) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final position = await _capturePunchLocation();
      await Supabase.instance.client.rpc(
        clockIn ? 'gps_clock_in' : 'gps_clock_out',
        params: {
          'p_latitude': position.latitude,
          'p_longitude': position.longitude,
          'p_accuracy_m': position.accuracy,
        },
      );
    } on PostgrestException catch (e) {
      if (mounted) setState(() => error = smartHrErrorMessage(e));
    } catch (e) {
      if (mounted) setState(() => error = 'Attendance request failed: ${smartHrErrorMessage(e)}');
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (mounted && error == null) { await refresh(); await loadMonth(); }
  }

  @override
  Widget build(BuildContext context) {
    final open = latestSession != null && latestSession!['clock_out'] == null;
    String format(dynamic date) => date == null
        ? 'In progress'
        : DateTime.tryParse(date.toString())
                ?.toLocal()
                .toString()
                .split('.')
                .first ??
            date.toString();
    return Scaffold(
      appBar: AppBar(title: const Text('My Attendance')),
      body: RefreshIndicator(
          onRefresh: () async { await refresh(); await loadMonth(); },
          child: ListView(padding: const EdgeInsets.all(16), children: [
            SmartHrReveal(delayMs: 70, child: const SmartHrSectionHeader(title: 'My Attendance', subtitle: 'GPS verified check-in and shift history', icon: Icons.location_on_outlined)),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: [Color(0xFF07346C), Color(0xFF0758B8)]),
                borderRadius: BorderRadius.circular(24),
                boxShadow: const [BoxShadow(color: Color(0x24234F99), blurRadius: 20, offset: Offset(0, 9))],
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Container(padding: const EdgeInsets.all(11), decoration: BoxDecoration(color: Colors.white.withValues(alpha: .16), borderRadius: BorderRadius.circular(14)), child: const Icon(Icons.fingerprint, color: Colors.white, size: 27)),
                  const SizedBox(width: 12),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('TODAY’S ATTENDANCE', style: TextStyle(color: Color(0xFFCFDEFF), fontSize: 11, letterSpacing: 1.1, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(open ? 'Currently on duty' : 'Ready for your shift', style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800)),
                  ])),
                  Icon(open ? Icons.check_circle : Icons.access_time_filled, color: const Color(0xFF8BE7D4), size: 29),
                ]),
                const SizedBox(height: 16),
                const Text('Secure GPS check-in and check-out', style: TextStyle(color: Color(0xFFE0EAFF), fontSize: 13)),
                const SizedBox(height: 4),
                const Text('Punch times are verified by the server.', style: TextStyle(color: Color(0xFFCEDDFA), fontSize: 12)),
              ]),
            ),
            const SizedBox(height: 14),
            if (busy) const LinearProgressIndicator(),
            if (error != null)
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child:
                      Text(error!, style: const TextStyle(color: Colors.red))),
            const SizedBox(height: 18),
            attendanceCalendar(),
            const SizedBox(height: 12),
            monthlySummaryCard(),
            const SizedBox(height: 18),
            Row(children: [
              Expanded(child: Text('Recent sessions',
                  style: Theme.of(context).textTheme.titleLarge)),
              IconButton(tooltip: 'Refresh sessions',
                  onPressed: busy ? null : refresh,
                  icon: const Icon(Icons.refresh)),
            ]),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              OutlinedButton.icon(
                onPressed: busy ? null : chooseRecentDay,
                icon: const Icon(Icons.calendar_month, size: 19),
                label: Text(recentSelectedDay == null
                    ? 'Select day' : dayLabel(recentSelectedDay!)),
              ),
              TextButton.icon(
                onPressed: busy ? null : () {
                  final now = DateTime.now();
                  setState(() => recentSelectedDay = DateTime(now.year, now.month, now.day));
                  refresh();
                },
                icon: const Icon(Icons.today, size: 18), label: const Text('Today')),
              if (recentSelectedDay != null)
                TextButton.icon(
                  onPressed: busy ? null : () {
                    setState(() => recentSelectedDay = null);
                    refresh();
                  },
                  icon: const Icon(Icons.clear, size: 18),
                  label: const Text('Clear filter')),
            ]),
            const SizedBox(height: 8),
            if (recentSelectedDay != null)
              Text('Sessions for ${dayLabel(recentSelectedDay!)} • ${records.length} session(s)',
                  style: Theme.of(context).textTheme.bodyMedium),
            if (busy) const LinearProgressIndicator(),
            if (records.isEmpty && !busy && error == null)
              Card(child: ListTile(
                leading: const Icon(Icons.event_busy_outlined),
                title: Text(recentSelectedDay == null
                    ? 'No attendance records yet'
                    : 'No attendance recorded on ${dayLabel(recentSelectedDay!)}'))),
            ...records.map((r) {
              final clockIn = DateTime.tryParse('${r['clock_in']}')?.toLocal();
              final clockOut = r['clock_out'] == null
                  ? null : DateTime.tryParse('${r['clock_out']}')?.toLocal();
              final duration = clockIn == null || clockOut == null
                  ? null : clockOut.difference(clockIn);
              final hours = duration == null || duration.isNegative
                  ? 'In progress'
                  : '${duration.inHours}h ${duration.inMinutes.remainder(60)}m';
              return Card(child: ListTile(
                leading: Icon(clockOut == null
                    ? Icons.timelapse : Icons.check_circle_outline,
                    color: const Color(0xFF0758B8)),
                title: Text(clockIn == null ? 'Attendance session'
                    : dayLabel(clockIn),
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Text('Punch In: ${format(r['clock_in'])}\n'
                      'Punch Out: ${format(r['clock_out'])}\n'
                      'Worked: $hours')),
                isThreeLine: true,
              ));
            }),
          ])),
    );
  }
}
