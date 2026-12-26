import 'employee_code_lookup.dart';
import 'smarthr_shift_resolver.dart';
import 'smarthr_excel_style.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_pdf_style.dart';
import 'smarthr_theme.dart';
import 'package:pdf/pdf.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:excel/excel.dart' as xl;
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'csv_export.dart';
import 'xlsx_export.dart' as xlsx_export;
import 'hr_attendance_report_page.dart';

/// Read-only, shift-aware daily attendance report. No database writes.
class HrDailyAttendanceReportPage extends StatefulWidget {
  const HrDailyAttendanceReportPage({super.key});
  @override
  State<HrDailyAttendanceReportPage> createState() => _HrDailyAttendanceReportPageState();
}

class _HrDailyAttendanceReportPageState extends State<HrDailyAttendanceReportPage> {
  final db = Supabase.instance.client;
  DateTime day = DateTime.now();
  bool loading = false;
  bool shiftViewMode = false;
  int _loadSeq = 0;
  String? error;
  String branch = 'all', department = 'all', shift = 'all', status = 'All', search = '';
  final searchInput = TextEditingController();
  final _tableHorizontalController = ScrollController();
  int pageIndex = 0;
  int pageSize = 50;
  final Set<String> selectedEmployeeIds = {};
  bool get hasSelection => selectedEmployeeIds.isNotEmpty;
  List<Map<String, dynamic>> branches = [], departments = [], rows = [];
  @override
  void initState() { super.initState(); load(); }
  @override
  void dispose() { searchInput.dispose(); _tableHorizontalController.dispose(); super.dispose(); }
  String get dateKey => '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
  String label(List<Map<String,dynamic>> options, Object? id) {
    for (final r in options) { if (r['id']?.toString() == id?.toString()) return r['name']?.toString() ?? 'Unassigned'; }
    return 'Unassigned';
  }
  String time(Object? value) {
    final dt = DateTime.tryParse(value?.toString() ?? '')?.toLocal();
    if (dt == null) return '--';
    final h = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    return '$h:${dt.minute.toString().padLeft(2,'0')} ${dt.hour >= 12 ? 'PM' : 'AM'}';
  }
  String shiftTime(Object? value) {
    final parts = (value?.toString() ?? '').split(':');
    if (parts.length < 2) return '--';
    final h = int.tryParse(parts[0]); final m = int.tryParse(parts[1]);
    if (h == null || m == null) return '--';
    return '${h % 12 == 0 ? 12 : h % 12}:${m.toString().padLeft(2,'0')} ${h >= 12 ? 'PM' : 'AM'}';
  }
  Future<List<Map<String,dynamic>>> allRows(String table, String fields, String orderColumn) async {
    final result = <Map<String,dynamic>>[];
    for (var offset = 0; ; offset += 500) {
      final batch = await db.from(table).select(fields).order(orderColumn).range(offset, offset + 499);
      result.addAll(List<Map<String,dynamic>>.from(batch));
      if (batch.length < 500) break;
    }
    return result;
  }
  Future<void> load() async {
    if (!mounted) return;
    final seq = ++_loadSeq;
    setState(() { loading = true; error = null; });
    try {
      final selectedDay = DateTime(day.year, day.month, day.day);
      final selectedKey = smarthrDateKey(selectedDay);
      final previousDay = DateTime(selectedDay.year, selectedDay.month, selectedDay.day - 1);
      final previousKey = smarthrDateKey(previousDay);
      final fetchStart = previousDay.toUtc();
      final fetchEnd = selectedDay.add(const Duration(days: 2)).toUtc();

      Future<List<Map<String, dynamic>>> loadPunches() async {
        final punches = <Map<String, dynamic>>[];
        for (var offset = 0; ; offset += 500) {
          final batch = await db.from('attendance_sessions').select('id,user_id,clock_in,clock_out')
              .gte('clock_in', fetchStart.toIso8601String()).lt('clock_in', fetchEnd.toIso8601String())
              .order('clock_in').order('id').range(offset, offset + 499);
          punches.addAll(List<Map<String, dynamic>>.from(batch));
          if (batch.length < 500) break;
        }
        return punches;
      }

      Future<List<Map<String, dynamic>>> loadShifts() async {
        final allShifts = <Map<String, dynamic>>[];
        for (var offset = 0; ; offset += 500) {
          final batch = await db.from('shift_assignments')
              .select('employee_id,work_date,shift_templates(name,start_time,end_time,grace_minutes)')
              .gte('work_date', previousKey).lte('work_date', selectedKey)
              .order('work_date').order('employee_id').range(offset, offset + 499);
          allShifts.addAll(List<Map<String, dynamic>>.from(batch));
          if (batch.length < 500) break;
        }
        return allShifts;
      }

      Future<List<Map<String, dynamic>>> loadLeaves() async {
        final leave = <Map<String, dynamic>>[];
        var withHalf = true;
        for (var offset = 0; ; offset += 500) {
          try {
            final batch = await db.from('leave_requests')
                .select(withHalf
                    ? 'employee_id,leave_type,start_date,end_date,day_fraction,half_day_period'
                    : 'employee_id,leave_type,start_date,end_date')
                .eq('status', 'approved').lte('start_date', selectedKey).gte('end_date', selectedKey)
                .order('employee_id').range(offset, offset + 499);
            leave.addAll(List<Map<String, dynamic>>.from(batch));
            if (batch.length < 500) break;
          } on PostgrestException catch (pe) {
            if (withHalf && (pe.message.contains('day_fraction') || pe.code == '42703')) {
              withHalf = false;
              leave.clear();
              offset = -500;
              continue;
            }
            rethrow;
          }
        }
        return leave;
      }

      Future<List<Map<String, dynamic>>> loadApprovedOvertime() async {
        try {
          final rows = <Map<String, dynamic>>[];
          for (var offset = 0; ; offset += 500) {
            final batch = await db.from('overtime_requests')
                .select('employee_id')
                .eq('status', 'approved')
                .eq('work_date', selectedKey)
                .order('employee_id')
                .range(offset, offset + 499);
            rows.addAll(List<Map<String, dynamic>>.from(batch));
            if (batch.length < 500) break;
          }
          return rows;
        } catch (_) {
          return <Map<String, dynamic>>[];
        }
      }

      final fetched = await Future.wait<List<Map<String, dynamic>>>([
        allRows('profiles', 'id,full_name,status', 'id'),
        allRows('employee_records', 'user_id,employee_code,branch_id,department_id', 'user_id'),
        allRows('branches', 'id,name', 'name'),
        allRows('departments', 'id,name', 'name'),
        loadPunches(),
        loadShifts(),
        loadLeaves(),
        loadApprovedOvertime(),
      ]);

      final profiles = fetched[0];
      final records = fetched[1];
      final branchList = fetched[2];
      final deptList = fetched[3];
      final punches = fetched[4];
      final allShifts = fetched[5];
      final leave = fetched[6];
      final approvedOvertime = fetched[7];

      final assignments = <String,Map<String,dynamic>>{for (final r in records) r['user_id'].toString(): r};
      final activeIds = profiles.where((p) => p['status']?.toString() == 'active').map((p) => p['id'].toString()).toSet();
      // Recurring shifts (employee_default_shifts) use the same effective-shift
      // resolution as every other attendance/payroll screen. Weekly offs and
      // holidays get no shift row and are labelled below.
      final schedule = await smarthrFillRecurringShifts(db, allShifts, from: previousDay, to: selectedDay, employeeIds: activeIds);
      if (!mounted || seq != _loadSeq) return;
      final shifts = allShifts.where((s) => (s['work_date']?.toString() ?? '').startsWith(selectedKey)).toList();
      final previousShifts = allShifts.where((s) => (s['work_date']?.toString() ?? '').startsWith(previousKey)).toList();
      final byPunch = <String,List<Map<String,dynamic>>>{};
      for (final p in punches) { byPunch.putIfAbsent(p['user_id'].toString(), () => []).add(p); }
      final byShift = <String,Map<String,dynamic>>{for (final s in shifts) s['employee_id'].toString(): s};
      final byPreviousShift = <String,Map<String,dynamic>>{for (final s in previousShifts) s['employee_id'].toString(): s};
      final leaveByEmp = <String, List<Map<String, dynamic>>>{};
      for (final r in leave) {
        leaveByEmp.putIfAbsent(r['employee_id'].toString(), () => []).add(r);
      }
      final approvedOtIds = approvedOvertime
          .map((r) => r['employee_id']?.toString())
          .whereType<String>()
          .toSet();
      final now = DateTime.now();
      final todayLocal = DateTime(now.year, now.month, now.day);
      final nextDayStart = selectedDay.add(const Duration(days: 1));
      final isFutureDay = selectedDay.isAfter(todayLocal);
      final isToday = selectedDay == todayLocal;
      final result = <Map<String,dynamic>>[];
      for (final p in profiles) {
        if (p['status']?.toString() != 'active') continue;
        final id = p['id'].toString();
        final assigned = byShift[id];
        final template = assigned?['shift_templates'];
        final shiftData = template is Map ? template : <String,dynamic>{};
        final startTime = shiftData['start_time']; final endTime = shiftData['end_time'];
        DateTime? shiftStart;
        final parts = (startTime?.toString() ?? '').split(':');
        if (parts.length >= 2) {
          final h = int.tryParse(parts[0]); final m = int.tryParse(parts[1]);
          if (h != null && m != null) {
            shiftStart = DateTime(selectedDay.year, selectedDay.month, selectedDay.day, h, m);
          }
        }
        final is24h = smarthrIs24HourShift(startTime, endTime);
        final lookback = is24h ? const Duration(hours: 2) : const Duration(hours: 6);
        final shiftEnd = shiftStart != null ? smarthrShiftEnd(selectedDay, startTime, endTime) : null;
        final previousTemplate = byPreviousShift[id]?['shift_templates'];
        DateTime? previousShiftCutoff;
        if (previousTemplate is Map && smarthrIsOvernight(previousTemplate['start_time'], previousTemplate['end_time'])) {
          final prevEnd = smarthrShiftEnd(previousDay, previousTemplate['start_time'], previousTemplate['end_time']);
          if (prevEnd != null) {
            previousShiftCutoff = smarthrIs24HourShift(previousTemplate['start_time'], previousTemplate['end_time'])
                ? prevEnd.subtract(const Duration(hours: 2))
                : prevEnd;
          }
        }
        var windowStart = shiftStart != null ? shiftStart.subtract(lookback) : selectedDay;
        if (previousShiftCutoff != null && previousShiftCutoff.isAfter(windowStart)) {
          windowStart = previousShiftCutoff;
        }
        final windowEnd = shiftEnd != null
            ? (is24h ? shiftEnd.subtract(const Duration(hours: 2)) : shiftEnd)
            : nextDayStart;
        final sessions = (byPunch[id] ?? []).where((s) {
          final clockIn = DateTime.tryParse(s['clock_in']?.toString() ?? '')?.toLocal();
          if (clockIn == null) return false;
          if (shiftStart != null && !clockIn.isBefore(windowStart) && clockIn.isBefore(windowEnd)) {
            return true;
          }
          // Fall back to punches logged on the selected local calendar date (not stolen by yesterday's overnight shift).
          return !clockIn.isBefore(selectedDay) &&
              clockIn.isBefore(nextDayStart) &&
              (previousShiftCutoff == null || !clockIn.isBefore(previousShiftCutoff));
        }).toList();
        final shiftTitle = shiftData['name']?.toString().trim() ?? '';
        final shiftRange = '${shiftTime(startTime)} - ${shiftTime(endTime)}${smarthrShiftBadge(startTime, endTime)}';
        final shiftLabel = assigned == null
            ? 'Unassigned'
            : (shiftTitle.isNotEmpty ? '$shiftTitle ($shiftRange)' : shiftRange);
        final first = sessions.isEmpty ? null : sessions.first['clock_in'];
        final hasOpenSession = sessions.any((s) => s['clock_out'] == null);
        final last = hasOpenSession
            ? null
            : (sessions.where((s) => s['clock_out'] != null).lastOrNull?['clock_out']);
        var minutes = 0;
        for (final s in sessions) {
          final a = DateTime.tryParse(s['clock_in']?.toString() ?? '');
          final b = DateTime.tryParse(s['clock_out']?.toString() ?? '');
          if (a != null && b != null && !b.isBefore(a)) minutes += b.difference(a).inMinutes;
        }
        final grace = (shiftData['grace_minutes'] as num?)?.toInt() ?? 15;
        final empLeaves = leaveByEmp[id] ?? const <Map<String, dynamic>>[];
        final hasAnyLeave = empLeaves.isNotEmpty;
        final leaveFrac = empLeaves.fold<double>(
            0, (s, l) => s + (double.tryParse('${l['day_fraction'] ?? 1}') ?? 1.0));
        final isFirstHalfLeave = leaveFrac >= 1.0 ||
            empLeaves.any((l) {
              final period = l['half_day_period']?.toString();
              final frac = double.tryParse('${l['day_fraction'] ?? 1}') ?? 1.0;
              return period == 'first_half' || frac >= 1.0;
            });
        String state;
        final isWeeklyOff = schedule.isWeeklyOff(id, selectedDay);
        final isHoliday = schedule.isHoliday(id, selectedDay);
        final isOffOrHoliday = isWeeklyOff || isHoliday;
        if (sessions.isNotEmpty) {
          if (hasOpenSession) {
            state = 'On Duty';
          } else {
            state = 'Present';
            if (!isOffOrHoliday && !isFirstHalfLeave && shiftStart != null) {
              final inTime = DateTime.tryParse(first?.toString() ?? '')?.toLocal();
              if (inTime != null && inTime.isAfter(shiftStart.add(Duration(minutes: grace)))) {
                state = 'Late';
              }
            }
          }
        } else if (approvedOtIds.contains(id)) { state = 'Present'; }
        else if (hasAnyLeave) { state = 'On Leave'; }
        else if (isWeeklyOff) { state = 'Weekly Off'; }
        else if (isHoliday) { state = 'Holiday'; }
        else if (assigned != null) {
          final shiftNotStartedYet = isFutureDay ||
              (isToday && shiftStart != null && !now.isAfter(shiftStart.add(Duration(minutes: grace))));
          state = shiftNotStartedYet ? 'Scheduled' : 'Absent';
        }
        else { state = 'Not Scheduled'; }
        result.add({
          'id':id, 'employee_code': assignments[id]?['employee_code']?.toString() ?? '', 'name':p['full_name']?.toString() ?? 'Unnamed employee',
          'branch_id':assignments[id]?['branch_id'], 'department_id':assignments[id]?['department_id'],
          'shift':shiftLabel, 'status':state, 'in':time(first), 'out':time(last), 'minutes':minutes,
        });
      }
      result.sort((a,b) => a['name'].toString().compareTo(b['name'].toString()));
      if (mounted && seq == _loadSeq) {
        setState(() {
          rows = result;
          branches = branchList;
          departments = deptList;
          if (branch != 'all' && !branchList.any((b) => b['id'].toString() == branch)) {
            branch = 'all';
          }
          if (department != 'all' && !deptList.any((d) => d['id'].toString() == department)) {
            department = 'all';
          }
          if (shift != 'all' && !result.any((r) => r['shift'] == shift)) {
            shift = 'all';
          }
        });
      }
    } catch (e) { if (mounted && seq == _loadSeq) setState(() => error=smartHrErrorMessage(e)); }
    finally { if (mounted && seq == _loadSeq) setState(() => loading=false); }
  }
  List<Map<String,dynamic>> get filtered => rows.where((r) =>
    (branch=='all' || r['branch_id']?.toString()==branch) &&
    (department=='all' || r['department_id']?.toString()==department) &&
    (shift=='all' || r['shift']==shift) &&
    (status=='All' || r['status']==status) &&
    '${r['name']} ${r['employee_code']}'.toLowerCase().contains(search.toLowerCase())).toList();
  String duration(int minutes) => minutes == 0 ? '--' : '${(minutes~/60).toString().padLeft(2,'0')}:${(minutes%60).toString().padLeft(2,'0')}';
  List<Map<String,dynamic>> get exportSelection => hasSelection ? filtered.where((r) => selectedEmployeeIds.contains(r['id'].toString())).toList() : filtered;
  List<List<String>> get exportRows => [
    ['Employee Code','Employee Name','Department','Branch','Shift','Status','In Time','Out Time','Worked (HH:MM)'],
    for (final r in exportSelection) [r['employee_code'].toString().isEmpty ? 'Not assigned' : r['employee_code'].toString(),r['name'].toString(),label(departments,r['department_id']),label(branches,r['branch_id']),r['shift'].toString(),r['status'].toString(),r['in'].toString(),r['out'].toString(),duration(r['minutes'] as int)],
  ];
  Future<void> export(String type) async {
    if (exportSelection.isEmpty) return;
    try {
      final codes = await loadAssignedEmployeeCodes(Supabase.instance.client,
          exportSelection.map((r) => r['id'].toString()));
      for (final row in exportSelection) {
        final assigned = requiredAssignedEmployeeCode(codes, row['id']);
        if (row['employee_code'].toString().trim() != assigned) {
          throw StateError('Employee ID changed. Refresh the report before exporting.');
        }
      }
      final name='smarthr_daily_attendance_$dateKey';
      if (type=='CSV') {
        String cell(String s) {
          final trimmed = s.trimLeft();
          final safe = (s.isNotEmpty && '\t\r'.contains(s[0])) ||
                  (trimmed.isNotEmpty && '=+-@'.contains(trimmed[0]))
              ? "'$s"
              : s;
          return '"${safe.replaceAll('"', '""')}"';
        }
        final csv='\uFEFF${exportRows.map((r)=>r.map(cell).join(',')).join('\r\n')}\r\n';
        await saveCsv(Uint8List.fromList(utf8.encode(csv)),'$name.csv');
      } else if (type=='Excel') {
        final book=xl.Excel.createExcel(); final sheet=book['Daily Attendance']; book.delete('Sheet1');
        for (final row in exportRows) { sheet.appendRow(row.map((s)=>xl.TextCellValue(s)).toList()); }
        SmartHrExcelStyle.apply(sheet, columns: exportRows.first.length, rows: exportRows.length);
        final bytes=book.encode(); if (bytes==null) throw StateError('Excel encoding failed');
        await xlsx_export.saveXlsx(Uint8List.fromList(bytes),'$name.xlsx');
      } else {
        final pdf=pw.Document();
        pdf.addPage(pw.MultiPage(maxPages: 200, pageFormat: PdfPageFormat.a4.landscape, footer: SmartHrPdfStyle.footer, build: (_) => [SmartHrPdfStyle.header('Daily Attendance Report', subtitle: dateKey),pw.SizedBox(height:12),SmartHrPdfStyle.listTable(headers:exportRows.first,rows:exportRows.skip(1).toList())]));
        await Printing.layoutPdf(onLayout: (_) async => pdf.save());
      }
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Export failed: ${smartHrErrorMessage(e)}'))); }
  }
  Widget dropdown(String title,String selected,List<String> choices,ValueChanged<String?> changed) {
    final safeValue = choices.contains(selected) ? selected : 'all';
    return DropdownButtonFormField<String>(
      key: ValueKey('$title-$safeValue-${choices.length}'), initialValue:safeValue, isExpanded:true,
      decoration:InputDecoration(labelText:title,filled:true,fillColor:SmartHrTheme.surface(context),border:OutlineInputBorder(borderRadius:BorderRadius.circular(12))),
      items:choices.map((s)=>DropdownMenuItem(value:s,child:Text(s=='all'?'All Shifts':s, maxLines: 1, overflow:TextOverflow.ellipsis))).toList(),onChanged:changed);
  }
  Widget unitDropdown(String title,String value,List<Map<String,dynamic>> options,ValueChanged<String?> changed) {
    final safeValue = (value == 'all' || options.any((r) => r['id'].toString() == value)) ? value : 'all';
    return DropdownButtonFormField<String>(
      key:ValueKey('$title-$safeValue-${options.length}'),initialValue:safeValue,isExpanded:true,
      decoration:InputDecoration(labelText:title,filled:true,fillColor:SmartHrTheme.surface(context),border:OutlineInputBorder(borderRadius:BorderRadius.circular(12))),
      items:[DropdownMenuItem(value:'all',child:Text('All $title', maxLines: 1, overflow: TextOverflow.ellipsis)), ...options.map((r)=>DropdownMenuItem(value:r['id'].toString(),child:Text(r['name']?.toString() ?? 'Unnamed', maxLines: 1, overflow:TextOverflow.ellipsis)))],onChanged:changed);
  }
  ({Color accent, Color bg, Color border, Color text}) _statusStyle(String state) {
    return switch (state) {
      'Present' => (
          accent: const Color(0xFF16A34A),
          bg: const Color(0xFFDCFCE7),
          border: const Color(0xFFBBF7D0),
          text: const Color(0xFF15803D),
        ),
      'Late' => (
          accent: const Color(0xFFD97706),
          bg: const Color(0xFFFEF3C7),
          border: const Color(0xFFFDE68A),
          text: const Color(0xFFB45309),
        ),
      'On Duty' => (
          accent: const Color(0xFF0284C7),
          bg: const Color(0xFFE0F2FE),
          border: const Color(0xFFBAE6FD),
          text: const Color(0xFF0369A1),
        ),
      'On Leave' => (
          accent: const Color(0xFF7C3AED),
          bg: const Color(0xFFF3E8FF),
          border: const Color(0xFFDDD6FE),
          text: const Color(0xFF6D28D9),
        ),
      'Absent' => (
          accent: const Color(0xFFDC2626),
          bg: const Color(0xFFFEE2E2),
          border: const Color(0xFFFECACA),
          text: const Color(0xFFB91C1C),
        ),
      'Weekly Off' => (
          accent: const Color(0xFF0D9488),
          bg: const Color(0xFFCCFBF1),
          border: const Color(0xFF99F6E4),
          text: const Color(0xFF0F766E),
        ),
      'Holiday' => (
          accent: const Color(0xFF0891B2),
          bg: const Color(0xFFCFFAFE),
          border: const Color(0xFFA5F3FC),
          text: const Color(0xFF0E7490),
        ),
      'Total Employees' => (
          accent: const Color(0xFF0862E7),
          bg: const Color(0xFFEFF6FF),
          border: const Color(0xFFBFDBFE),
          text: const Color(0xFF1D4ED8),
        ),
      _ => (
          accent: const Color(0xFF64748B),
          bg: const Color(0xFFF1F5F9),
          border: const Color(0xFFE2E8F0),
          text: const Color(0xFF475569),
        ),
    };
  }

  Widget _statusPill(String value) {
    final s = _statusStyle(value);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: s.bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: s.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: s.accent, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: s.text,
            ),
          ),
        ],
      ),
    );
  }

  Widget statCard(
    String name,
    int count,
    IconData icon,
    String filterKey,
  ) {
    final s = _statusStyle(name);
    final selectedCard = filterKey != 'All' && status == filterKey;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => setState(() {
          status = (filterKey == 'All' || status == filterKey) ? 'All' : filterKey;
          pageIndex = 0;
          selectedEmployeeIds.clear();
        }),
        child: Container(
          decoration: BoxDecoration(
            color: selectedCard
                ? s.bg.withValues(alpha: SmartHrTheme.isDark(context) ? 0.22 : 0.45)
                : SmartHrTheme.surface(context),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selectedCard ? s.accent : SmartHrTheme.border(context),
              width: selectedCard ? 1.5 : 1,
            ),
            boxShadow: [
              BoxShadow(
                color: s.accent.withValues(
                  alpha: SmartHrTheme.isDark(context) ? 0.14 : 0.06,
                ),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(color: s.accent, width: 4),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Align(
                    alignment: Alignment.centerRight,
                    child: Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: s.bg.withValues(
                          alpha: SmartHrTheme.isDark(context) ? 0.24 : 1.0,
                        ),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(icon, size: 18, color: s.accent),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: SmartHrTheme.inkColor(context),
                      height: 1.1,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: SmartHrTheme.mutedInk(context),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
  Widget _buildShiftBreakdownCard(BuildContext context, List<String> shiftNames, List<Map<String, dynamic>> unitRows) {
    final isDark = SmartHrTheme.isDark(context);
    final entries = <String>['all', ...shiftNames];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: SmartHrTheme.primary.withValues(alpha: isDark ? 0.22 : 0.10),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(
                    Icons.layers_rounded,
                    size: 20,
                    color: isDark ? SmartHrTheme.darkPrimary : SmartHrTheme.primary,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Shift Attendance Overview',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          color: SmartHrTheme.inkColor(context),
                        ),
                      ),
                      Text(
                        'Tap any shift below to filter employees (${shiftNames.length} shift groups)',
                        style: TextStyle(
                          fontSize: 12,
                          color: SmartHrTheme.mutedInk(context),
                        ),
                      ),
                    ],
                  ),
                ),
                if (shift != 'all')
                  TextButton(
                    onPressed: () => setState(() {
                      shift = 'all';
                      pageIndex = 0;
                      selectedEmployeeIds.clear();
                    }),
                    child: const Text('Show all'),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (shiftNames.isEmpty)
              const SmartHrEmptyCard(
                icon: Icons.layers_clear_outlined,
                title: 'No shifts found',
                subtitle: 'No active shift assignments match the current date or unit filters.',
              )
            else
              SmartHrResponsiveGrid(
                mobileColumns: 1,
                tabletColumns: 2,
                desktopColumns: 3,
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final s in entries)
                    Builder(builder: (context) {
                      final isAll = s == 'all';
                      final isSelected = shift == s;
                      final list = isAll
                          ? unitRows
                          : unitRows.where((r) => r['shift'] == s).toList();
                      final presentCnt = list.where((r) => r['status'] == 'Present' || r['status'] == 'On Duty').length;
                      final lateCnt = list.where((r) => r['status'] == 'Late').length;
                      final absentCnt = list.where((r) => r['status'] == 'Absent').length;
                      final accent = isAll
                          ? SmartHrTheme.primary
                          : (s == 'Unassigned' ? const Color(0xFF64748B) : const Color(0xFF008F88));
                      return Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => setState(() {
                            shift = isAll ? 'all' : (isSelected ? 'all' : s);
                            pageIndex = 0;
                            selectedEmployeeIds.clear();
                          }),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? accent.withValues(alpha: isDark ? 0.20 : 0.09)
                                  : SmartHrTheme.subtleSurface(context),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: isSelected ? accent : SmartHrTheme.border(context),
                                width: isSelected ? 1.5 : 1.0,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        isAll ? 'All Shifts' : s,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w800,
                                          color: SmartHrTheme.inkColor(context),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    SmartHrStatusPill('${list.length}', color: accent),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'Present/Duty: $presentCnt  •  Late: $lateCnt  •  Absent: $absentCnt',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: SmartHrTheme.mutedInk(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                ],
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final inkColor = SmartHrTheme.inkColor(context);
    final mutedColor = SmartHrTheme.mutedInk(context);
    final isDark = SmartHrTheme.isDark(context);
    final unitFiltered = rows.where((r) =>
      (branch == 'all' || r['branch_id']?.toString() == branch) &&
      (department == 'all' || r['department_id']?.toString() == department)
    ).toList();
    final selected=filtered;
    final pages = selected.isEmpty ? 1 : (selected.length + pageSize - 1) ~/ pageSize;
    final safePage = pageIndex.clamp(0, pages - 1);
    final visibleRows = selected.skip(safePage * pageSize).take(pageSize).toList();
    final shiftNames=rows.map((r)=>r['shift'].toString()).toSet().toList()
      ..sort((a, b) {
        if (a == 'Unassigned' && b != 'Unassigned') return 1;
        if (b == 'Unassigned' && a != 'Unassigned') return -1;
        return a.compareTo(b);
      });
    return Scaffold(appBar:AppBar(title:const Text('Attendance Report'),actions:[IconButton(tooltip:'Refresh',onPressed:loading?null:load,icon:const Icon(Icons.refresh))]),
      body:ListView(padding:const EdgeInsets.all(16),children:[
        const SmartHrSectionHeader(title:'Attendance Report',subtitle:'View, filter and download employees’ attendance',icon:Icons.calendar_month_rounded),
        const SizedBox(height:12),
        SmartHrResponsiveGrid(
          mobileColumns: 2,
          tabletColumns: 4,
          desktopColumns: 4,
          spacing: 10,
          runSpacing: 10,
          children: [
            if (!shiftViewMode)
              FilledButton.icon(
                onPressed: () => setState(() {
                  shiftViewMode = false;
                  shift = 'all';
                  pageIndex = 0;
                  selectedEmployeeIds.clear();
                }),
                icon: const Icon(Icons.today, size: 18),
                label: const Text('Daily Attendance', maxLines: 1, overflow: TextOverflow.ellipsis),
              )
            else
              OutlinedButton.icon(
                onPressed: () => setState(() {
                  shiftViewMode = false;
                  shift = 'all';
                  pageIndex = 0;
                  selectedEmployeeIds.clear();
                }),
                icon: const Icon(Icons.today, size: 18),
                label: const Text('Daily Attendance', maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            OutlinedButton.icon(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const HrAttendanceReportPage())),
              icon: const Icon(Icons.calendar_view_month, size: 18),
              label: const Text('Monthly Attendance', maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            if (shiftViewMode)
              FilledButton.icon(
                onPressed: () => setState(() {
                  shiftViewMode = false;
                  pageIndex = 0;
                  selectedEmployeeIds.clear();
                }),
                icon: const Icon(Icons.layers_rounded, size: 18),
                label: const Text('Shift Attendance', maxLines: 1, overflow: TextOverflow.ellipsis),
              )
            else
              OutlinedButton.icon(
                onPressed: () => setState(() {
                  shiftViewMode = true;
                  pageIndex = 0;
                  selectedEmployeeIds.clear();
                }),
                icon: const Icon(Icons.layers_outlined, size: 18),
                label: const Text('Shift Attendance', maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            PopupMenuButton<String>(
              tooltip: 'Export',
              onSelected: export,
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'Excel', child: ListTile(leading: Icon(Icons.table_view, color: Colors.green), title: Text('Download Excel (.xlsx)'))),
                const PopupMenuItem(value: 'CSV', child: ListTile(leading: Icon(Icons.description, color: Colors.green), title: Text('Download CSV (.csv)'))),
                const PopupMenuItem(value: 'PDF', child: ListTile(leading: Icon(Icons.picture_as_pdf, color: Colors.red), title: Text('Download PDF'))),
              ],
              child: Container(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF143322) : const Color(0xFFE5F8EA),
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(color: Colors.green),
                ),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.download, color: Colors.green, size: 18),
                    SizedBox(width: 7),
                    Text('Export', style: TextStyle(color: Colors.green, fontWeight: FontWeight.bold)),
                    Icon(Icons.arrow_drop_down, color: Colors.green),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (shiftViewMode) ...[
          const SizedBox(height: 12),
          _buildShiftBreakdownCard(context, shiftNames, unitFiltered),
        ],
        const SizedBox(height:14),Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(children:[
          LayoutBuilder(builder:(context,constraints){final narrow=constraints.maxWidth<750; final width=narrow?constraints.maxWidth:(constraints.maxWidth-36)/4;return Wrap(spacing:12,runSpacing:12,children:[
            SizedBox(width:width,child:InkWell(onTap:() async {final d=await showDatePicker(context:context,initialDate:day,firstDate:DateTime(2020),lastDate:DateTime.now().add(const Duration(days:365)));if(d!=null&&mounted){setState(()=>day=d);load();}},child:InputDecorator(decoration:InputDecoration(labelText:'Date',prefixIcon:const Icon(Icons.calendar_today),border:OutlineInputBorder(borderRadius:BorderRadius.circular(12))),child:Text(dateKey)))),
            SizedBox(width:width,child:unitDropdown('Branches',branch,branches,(v)=>setState((){branch=v??'all';pageIndex=0;selectedEmployeeIds.clear();}))),
            SizedBox(width:width,child:unitDropdown('Departments',department,departments,(v)=>setState((){department=v??'all';pageIndex=0;selectedEmployeeIds.clear();}))),
            SizedBox(width:width,child:dropdown('Shift',shift,['all',...shiftNames],(v)=>setState((){shift=v??'all';pageIndex=0;selectedEmployeeIds.clear();}))),
          ]);}),const SizedBox(height:14),Align(alignment:Alignment.centerLeft,child:Text('Attendance Status',style:TextStyle(fontWeight:FontWeight.bold,color:inkColor))),const SizedBox(height:8),SmartHrResponsiveGrid(
            mobileColumns: 3,
            tabletColumns: 5,
            desktopColumns: 9,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in ['All','Present','Absent','Late','On Leave','On Duty','Weekly Off','Holiday','Not Scheduled'])
                Builder(builder: (context) {
                  final isSel = status == s;
                  final st = _statusStyle(s == 'All' ? 'Total Employees' : s);
                  return Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: () => setState(() { status = s; pageIndex = 0; selectedEmployeeIds.clear(); }),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                        decoration: BoxDecoration(
                          color: isSel
                              ? st.bg.withValues(alpha: isDark ? 0.28 : 1.0)
                              : SmartHrTheme.subtleSurface(context),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: isSel ? st.accent : SmartHrTheme.border(context),
                          ),
                        ),
                        child: Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (s != 'All') ...[
                                  Container(width: 7, height: 7, decoration: BoxDecoration(color: st.accent, shape: BoxShape.circle)),
                                  const SizedBox(width: 5),
                                ],
                                Text(
                                  s,
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: isSel ? FontWeight.w700 : FontWeight.w500,
                                    color: isSel ? (isDark ? st.bg : st.text) : inkColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }),
            ],
          ),const SizedBox(height:12),Row(children:[Expanded(child:SmartHrKeyboardField(controller:searchInput,onChanged:(s)=>setState((){search=s;pageIndex=0;selectedEmployeeIds.clear();}),decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Search employee name or ID',border:OutlineInputBorder()))),const SizedBox(width:8),TextButton.icon(onPressed:(){searchInput.clear();setState((){branch='all';department='all';shift='all';status='All';search='';pageIndex=0;selectedEmployeeIds.clear();});},icon:const Icon(Icons.restart_alt),label:const Text('Reset'))])]))),
        const SizedBox(height:14),LayoutBuilder(builder:(context,c)=>Wrap(spacing:10,runSpacing:10,children:[
          for(final entry in <(String,int,IconData,String)>[
            ('Present',rows.where((r)=>r['status']=='Present').length,Icons.check_circle_outline_rounded,'Present'),
            ('Absent',rows.where((r)=>r['status']=='Absent').length,Icons.cancel_outlined,'Absent'),
            ('Late',rows.where((r)=>r['status']=='Late').length,Icons.schedule_rounded,'Late'),
            ('On Leave',rows.where((r)=>r['status']=='On Leave').length,Icons.event_available_rounded,'On Leave'),
            ('On Duty',rows.where((r)=>r['status']=='On Duty').length,Icons.sensors_rounded,'On Duty'),
            ('Total Employees',rows.length,Icons.groups_rounded,'All'),
          ])
            SizedBox(width:c.maxWidth<700?(c.maxWidth-10)/2:(c.maxWidth<1050?(c.maxWidth-20)/3:(c.maxWidth-50)/6),child:statCard(entry.$1,entry.$2,entry.$3,entry.$4))])),
        const SizedBox(height:14),if(loading)const LinearProgressIndicator(),if(error!=null)Padding(padding:const EdgeInsets.all(12),child:Text('Report unavailable: $error',style:TextStyle(color:Theme.of(context).colorScheme.error))),
        Card(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Padding(padding:const EdgeInsets.fromLTRB(14,14,14,6),child:LayoutBuilder(builder: (context, bounds) {
            final title = Text('Employee attendance  •  ${selected.length} employees${hasSelection ? '  •  ${selectedEmployeeIds.length} selected' : ''}',style:TextStyle(fontWeight:FontWeight.bold,color:inkColor));
            final hint = Row(mainAxisSize:MainAxisSize.min,children:[Icon(Icons.swipe,size:15,color:mutedColor),const SizedBox(width:4),Text('Scroll horizontally for all columns',style:TextStyle(fontSize:11,color:mutedColor))]);
            if (bounds.maxWidth >= 560) {
              return Row(children:[Expanded(child:title), const SizedBox(width: 8), hint]);
            }
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children:[title, const SizedBox(height: 4), hint]);
          })),
          LayoutBuilder(builder:(context,tableBounds)=>Scrollbar(
            controller:_tableHorizontalController,
            thumbVisibility:true,
            trackVisibility:true,
            scrollbarOrientation:ScrollbarOrientation.bottom,
            child:SingleChildScrollView(
              controller:_tableHorizontalController,
              scrollDirection:Axis.horizontal,
              child:ConstrainedBox(
                constraints:BoxConstraints(minWidth:tableBounds.maxWidth),
                child:DataTable(
                  columnSpacing:16,
                  horizontalMargin:12,
                  headingRowColor:WidgetStateProperty.all(isDark ? SmartHrTheme.darkSubtleSurface : const Color(0xFFDCEAFF)),
                  columns:[DataColumn(label:Checkbox(value:visibleRows.isNotEmpty && visibleRows.every((r)=>selectedEmployeeIds.contains(r['id'].toString())),onChanged:(checked)=>setState((){for(final r in visibleRows){if(checked==true){selectedEmployeeIds.add(r['id'].toString());}else{selectedEmployeeIds.remove(r['id'].toString());}}}))),const DataColumn(label:Text('Employee Code')),const DataColumn(label:Text('Employee Name')),const DataColumn(label:Text('Department')),const DataColumn(label:Text('Branch')),const DataColumn(label:Text('Shift')),const DataColumn(label:Text('Status')),const DataColumn(label:Text('In Time')),const DataColumn(label:Text('Out Time')),const DataColumn(label:Text('Work Duration'))],
                  rows:visibleRows.asMap().entries.map((entry){final r=entry.value;return DataRow(color:smartHrZebraRowColor(entry.key),cells:[DataCell(Checkbox(value:selectedEmployeeIds.contains(r['id'].toString()),onChanged:(checked)=>setState((){if(checked==true){selectedEmployeeIds.add(r['id'].toString());}else{selectedEmployeeIds.remove(r['id'].toString());}}))),DataCell(Text(r['employee_code'].toString().isEmpty ? 'Not assigned' : r['employee_code'].toString())),DataCell(Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[Text(r['name'].toString(),style:const TextStyle(fontWeight:FontWeight.w600)),Text(r['employee_code'].toString().isEmpty ? 'Code not assigned' : r['employee_code'].toString(),style:TextStyle(fontSize:10,color:mutedColor))])),DataCell(Text(label(departments,r['department_id']))),DataCell(Text(label(branches,r['branch_id']))),DataCell(Text(r['shift'].toString())),DataCell(_statusPill(r['status'].toString())),DataCell(Text(r['in'].toString())),DataCell(Text(r['out'].toString())),DataCell(Text(duration(r['minutes'] as int)))]);}).toList()))))),
          Padding(padding:const EdgeInsets.symmetric(horizontal:14,vertical:10),child:Wrap(spacing:12,runSpacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:[Text(selected.isEmpty ? 'Showing 0 employees' : 'Showing ${safePage*pageSize+1}–${safePage*pageSize+visibleRows.length} of ${selected.length} employees'),const SizedBox(width:12),const Text('Rows per page:'),DropdownButton<int>(value:pageSize,items:[10,25,50,100].map((n)=>DropdownMenuItem(value:n,child:Text('$n'))).toList(),onChanged:(n)=>setState((){pageSize=n??50;pageIndex=0;})),IconButton(tooltip:'Previous page',onPressed:safePage>0?()=>setState(()=>pageIndex=safePage-1):null,icon:const Icon(Icons.chevron_left)),Text('${safePage+1} / $pages'),IconButton(tooltip:'Next page',onPressed:safePage<pages-1?()=>setState(()=>pageIndex=safePage+1):null,icon:const Icon(Icons.chevron_right))])),
          if(selected.isEmpty && !loading)const Padding(padding:EdgeInsets.all(16),child:SmartHrEmptyCard(icon:Icons.groups_outlined,title:'No matching employees',subtitle:'Adjust branch, department, shift or status filters above.')),
          const SizedBox(height:4)
        ])),
      ]));
  }
}
