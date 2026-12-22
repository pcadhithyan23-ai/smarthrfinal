import 'smarthr_shift_resolver.dart';
import 'smarthr_dialog_utils.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_pdf_style.dart';
import 'smarthr_theme.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'csv_export.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Read-only HR exception overview. No payroll or punch changes.
class HrExceptionDashboardPage extends StatefulWidget {
  const HrExceptionDashboardPage({super.key});
  @override
  State<HrExceptionDashboardPage> createState() => _HrExceptionDashboardPageState();
}

class _HrExceptionDashboardPageState extends State<HrExceptionDashboardPage> {
  final client = Supabase.instance.client;
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month);
  bool loading = false;
  String? error;
  String filter = 'all';
  String search = '';
  String issueFilter = 'all';
  String branchFilter = 'all';
  String departmentFilter = 'all';
  List<Map<String, dynamic>> branches = [];
  List<Map<String, dynamic>> departments = [];
  DateTimeRange? dateRange;
  List<Map<String, dynamic>> items = [];
  final Set<String> selectedExceptions = <String>{};
  bool bulkSaving = false;

  String exceptionKey(Map<String, dynamic> r) => '${r['id']}|${r['date']}';

  @override
  void initState() { super.initState(); refresh(); }

  DateTime? localShiftTime(String date, Object? value) {
    final d = DateTime.tryParse(date);
    final parts = (value ?? '').toString().split(':');
    if (d == null || parts.length < 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null || h > 23 || m > 59 || h < 0 || m < 0) return null;
    return DateTime(d.year, d.month, d.day, h, m);
  }

  Future<List<Map<String, dynamic>>> fetchAll(String table, String columns,
      String dateColumn, String start, String end) async {
    final result = <Map<String, dynamic>>[];
    for (var offset = 0; ; offset += 500) {
      final batch = await client.from(table).select(columns)
          .gte(dateColumn, start).lt(dateColumn, end)
          .order(dateColumn).range(offset, offset + 499);
      result.addAll(List<Map<String, dynamic>>.from(batch));
      if (batch.length < 500) break;
      if (offset >= 19500) throw Exception('Report exceeds 20,000 records; narrow the month or use server pagination.');
    }
    return result;
  }

  Future<void> refresh() async {
    if (loading) return;
    setState(() { loading = true; error = null; });
    try {
      final start = DateTime(month.year, month.month);
      final end = DateTime(month.year, month.month + 1);
      String day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2,'0')}-${d.day.toString().padLeft(2,'0')}';
      // Include preceding evening and following morning for overnight shifts.
      final punchStart = start.subtract(const Duration(days: 1)).toUtc().toIso8601String();
      final punchEnd = end.add(const Duration(days: 1)).toUtc().toIso8601String();

      final shiftsFuture = fetchAll(
        'shift_assignments',
        'employee_id,work_date,shift_templates(start_time,end_time,grace_minutes)',
        'work_date',
        day(start),
        day(end),
      );
      final reviewsFuture = fetchAll(
        'attendance_exception_reviews',
        'employee_id,work_date,decision,note,reviewed_at,reviewed_by',
        'work_date',
        day(start),
        day(end),
      );
      final sessionsFuture = fetchAll(
        'attendance_sessions',
        'user_id,clock_in,clock_out',
        'clock_in',
        punchStart,
        punchEnd,
      );
      final profilesFuture = () async {
        final profiles = <String, String>{};
        for (var offset = 0; ; offset += 500) {
          final batch = await client.from('profiles').select('id,full_name').order('id').range(offset, offset + 499);
          for (final p in batch) { profiles[p['id'].toString()] = (p['full_name'] ?? 'Unnamed').toString(); }
          if (batch.length < 500) break;
        }
        return profiles;
      }();
      final assignmentsFuture = () async {
        final assignments = <String, Map<String,dynamic>>{};
        var withCode = true;
        try {
          for (var offset = 0; ; offset += 500) {
            final batch = await client.from('employee_records')
                .select('user_id,branch_id,department_id,employee_code')
                .order('user_id').range(offset, offset + 499);
            for (final record in batch) {
              assignments[record['user_id'].toString()] = Map<String,dynamic>.from(record);
            }
            if (batch.length < 500) break;
          }
        } catch (_) {
          withCode = false;
        }
        if (!withCode) {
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
        return assignments;
      }();

      final leavesFuture = () async {
        final byEmp = <String, List<Map<String, dynamic>>>{};
        try {
          for (var offset = 0; ; offset += 500) {
            final batch = await client
                .from('leave_requests')
                .select('employee_id,start_date,end_date,day_fraction,half_day_period')
                .eq('status', 'approved')
                .lte('start_date', day(end))
                .gte('end_date', day(start))
                .order('start_date')
                .range(offset, offset + 499);
            for (final r in batch) {
              final sDate = DateTime.tryParse('${r['start_date']}');
              final eDate = DateTime.tryParse('${r['end_date']}');
              if (sDate == null || eDate == null) continue;
              byEmp.putIfAbsent('${r['employee_id']}', () => []).add({
                'start': sDate,
                'end': eDate,
                'halfPeriod': r['half_day_period']?.toString(),
              });
            }
            if (batch.length < 500) break;
          }
        } catch (_) {}
        return byEmp;
      }();

      final settled = await Future.wait<dynamic>([
        shiftsFuture,
        reviewsFuture,
        sessionsFuture,
        profilesFuture,
        client.from('branches').select('id,name').order('name'),
        client.from('departments').select('id,name').order('name'),
        assignmentsFuture,
        leavesFuture,
      ]);

      final shifts = settled[0] as List<Map<String, dynamic>>;
      // Recurring shifts follow the same effective-shift resolution as the other reports.
      await smarthrFillRecurringShifts(client, shifts, from: start, to: DateTime(end.year, end.month, end.day - 1));
      shifts.sort((a, b) => '${a['work_date']}'.compareTo('${b['work_date']}'));
      final reviews = settled[1] as List<Map<String, dynamic>>;
      final sessions = settled[2] as List<Map<String, dynamic>>;
      final profiles = settled[3] as Map<String, String>;
      final units = <List<dynamic>>[settled[4] as List<dynamic>, settled[5] as List<dynamic>];
      final assignments = settled[6] as Map<String, Map<String,dynamic>>;
      final leavesByEmp = settled[7] as Map<String, List<Map<String, dynamic>>>;
      final byUser = <String,List<Map<String,dynamic>>>{};
      for (final s in sessions) { byUser.putIfAbsent(s['user_id'].toString(), () => []).add(s); }
      final byKey = <String,Map<String,dynamic>>{};
      for (final r in reviews) { byKey['${r['employee_id']}|${r['work_date']}'] = r; }
      final usedSessionKeys = <String, Set<String>>{};
      final result = <Map<String,dynamic>>[];
      for (final shift in shifts) {
        final id = shift['employee_id'].toString();
        final date = shift['work_date'].toString();
        final shiftDay = DateTime.tryParse(date);
        final template = shift['shift_templates'];
        if (template is! Map) continue;
        final begin = localShiftTime(date, template['start_time']);
        var finish = localShiftTime(date, template['end_time']);
        if (begin == null || finish == null) continue;
        if (!finish.isAfter(begin)) finish = finish.add(const Duration(days: 1));
        final is24h = smarthrIs24HourShift(template['start_time'], template['end_time']);
        final lookback = is24h ? const Duration(hours: 2) : const Duration(hours: 6);
        final empUsed = usedSessionKeys.putIfAbsent(id, () => <String>{});
        final matched = (byUser[id] ?? []).where((s) {
          final skey = '${s['id'] ?? s['clock_in']}';
          if (empUsed.contains(skey)) return false;
          final t = DateTime.tryParse(s['clock_in']?.toString() ?? '')?.toLocal();
          return t != null && !t.isBefore(begin.subtract(lookback)) && t.isBefore(finish!);
        }).toList();
        if (matched.isEmpty) continue; // No punch is not automatically a late/early exception.
        for (final s in matched) {
          empUsed.add('${s['id'] ?? s['clock_in']}');
        }
        final dayLeave = shiftDay == null
            ? null
            : (leavesByEmp[id] ?? const <Map<String, dynamic>>[])
                .where((l) =>
                    !shiftDay.isBefore(l['start'] as DateTime) &&
                    !shiftDay.isAfter(l['end'] as DateTime))
                .firstOrNull;
        final halfPeriod = dayLeave?['halfPeriod']?.toString();
        final starts = matched.map((s) => DateTime.tryParse(s['clock_in']?.toString() ?? '')?.toLocal())
            .whereType<DateTime>().toList()..sort();
        final ends = matched.map((s) => DateTime.tryParse(s['clock_out']?.toString() ?? '')?.toLocal())
            .whereType<DateTime>().toList()..sort();
        if (starts.isEmpty) continue;
        final grace = (template['grace_minutes'] as num?)?.toInt() ?? 0;
        final late = halfPeriod != 'first_half' && starts.first.isAfter(begin.add(Duration(minutes: grace)));
        final early = halfPeriod != 'second_half' && ends.isNotEmpty && ends.last.isBefore(finish);
        if (!late && !early) continue;
        final review = byKey['$id|$date'];
        final code = assignments[id]?['employee_code']?.toString().trim() ?? '';
        result.add({
          'employee': profiles[id] ?? 'Unnamed', 'id': id,
          'employee_code': code.isNotEmpty ? code : 'Not assigned',
          'date': date,
          'branch_id': assignments[id]?['branch_id']?.toString(),
          'department_id': assignments[id]?['department_id']?.toString(),
          'issue': [if (late) 'Late in', if (early) 'Early out'].join(' + '),
          'status': review?['decision'] ?? 'pending',
          'note': review?['note'] ?? '', 'reviewed_at': review?['reviewed_at'] ?? '',
          'scheduled_start': begin.toIso8601String(),
          'scheduled_end': finish.toIso8601String(),
          'actual_first_in': starts.first.toIso8601String(),
          'actual_last_out': ends.isEmpty ? null : ends.last.toIso8601String(),
          'grace_minutes': grace,
          'late_minutes': late ? starts.first.difference(begin.add(Duration(minutes: grace))).inMinutes : 0,
          'early_minutes': early ? finish.difference(ends.last).inMinutes : 0,
          'session_count': matched.length,
          'reviewed_by': review?['reviewed_by'] ?? '',
        });
      }
      result.sort((a,b) => (b['date'] as String).compareTo(a['date'] as String));
      if (mounted) {
        setState(() {
        items = result;
        selectedExceptions.clear();
        branches = List<Map<String, dynamic>>.from(units[0]);
        departments = List<Map<String, dynamic>>.from(units[1]);
      });
      }
    } catch (e) {
      if (mounted) setState(() => error = smartHrErrorMessage(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> bulkReview(String decision) async {
    if (bulkSaving || selectedExceptions.isEmpty) return;
    final eligible = items.where((r) =>
        r['status'] == 'pending' && selectedExceptions.contains(exceptionKey(r))).toList();
    if (eligible.isEmpty) return;
    final controller = TextEditingController();
    final note = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, updateDialog) => AlertDialog(
          title: SmartHrDialogHeader(
            icon: decision == 'approved' ? Icons.fact_check_outlined : Icons.gpp_bad_outlined,
            accent: decision == 'approved' ? Colors.green.shade700 : Colors.red.shade700,
            title: '${decision == 'approved' ? 'Approve' : 'Reject'} ${eligible.length} Exceptions?',
            subtitle: '${eligible.length} selected pending case(s) will be reviewed',
          ),
          content: SmartHrDialogWidth(maxWidth: 440, child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SmartHrDialogNotice(
                text: 'Attendance punches and payroll totals will not be modified automatically.',
              ),
              const SizedBox(height: 14),
              SmartHrKeyboardField(
                controller: controller,
                onChanged: (_) => updateDialog(() {}),
                maxLength: 500,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: 'HR reason *',
                  helperText: 'At least 5 characters required',
                  border: const OutlineInputBorder(),
                  errorText: controller.text.trim().isNotEmpty && controller.text.trim().length < 5
                    ? 'Enter at least 5 characters' : null,
                ),
              ),
            ],
          ))),
          actions: [
            OutlinedButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
            FilledButton.icon(
              style: decision == 'approved'
                  ? FilledButton.styleFrom(backgroundColor: const Color(0xFF087F69))
                  : FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
              onPressed: controller.text.trim().length < 5 ? null : () => Navigator.pop(dialogContext, controller.text.trim()),
              icon: Icon(decision == 'approved' ? Icons.check_circle_outline : Icons.cancel_outlined, size: 18),
              label: Text(decision == 'approved' ? 'Approve selected' : 'Reject selected'),
            ),
          ],
        ),
      ),
    );
    smarthrDisposeLater([controller]);
    if (note == null || !mounted) return;
    setState(() => bulkSaving = true);
    var success = 0;
    final failures = <String>[];
    try {
      for (final r in eligible) {
        try {
          await client.rpc('hr_review_attendance_exception', params: {
            'p_employee_id': r['id'],
            'p_work_date': r['date'],
            'p_decision': decision,
            'p_note': note,
          });
          success++;
        } catch (e) {
          failures.add('${r['employee']} (${r['date']}): ${smartHrErrorMessage(e)}');
        }
      }
    } finally {
      if (mounted) setState(() => bulkSaving = false);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(seconds: 8),
      content: Text('$success reviewed; ${failures.length} failed.'
        '${failures.isEmpty ? '' : ' First failure: ${failures.first}'}'),
    ));
    await refresh();
  }

  void showExceptionDetails(Map<String, dynamic> row) {
    String displayTime(Object? value) {
      if (value == null || value.toString().isEmpty) return 'Not recorded';
      final dt = DateTime.tryParse(value.toString());
      if (dt == null) return value.toString();
      final local = dt.toLocal();
      String two(int n) => n.toString().padLeft(2, '0');
      return '${local.year}-${two(local.month)}-${two(local.day)} '
          '${two(local.hour)}:${two(local.minute)}';
    }
    Widget field(String label, Object? value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 145, child: Text(label,
          style: const TextStyle(fontWeight: FontWeight.w600))),
        Expanded(child: SelectableText(value?.toString() ?? '—')),
      ]),
    );
    showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(
      title: const SmartHrDialogHeader(
        icon: Icons.fact_check_outlined,
        title: 'Attendance Exception Details',
        subtitle: 'Provisional timing comparison for HR review',
      ),
      content: SmartHrDialogWidth(maxWidth: 520, child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          field('Employee', row['employee']),
          field('Employee ID', row['employee_code'] ?? 'Not assigned'),
          field('Work date', row['date']),
          field('Branch', unitName(branches, row['branch_id'])),
          field('Department', unitName(departments, row['department_id'])),
          const Divider(),
          field('Exception', row['issue']),
          field('Shift start', displayTime(row['scheduled_start'])),
          field('Shift end', displayTime(row['scheduled_end'])),
          field('First punch in', displayTime(row['actual_first_in'])),
          field('Last punch out', displayTime(row['actual_last_out'])),
          field('Grace (minutes)', row['grace_minutes']),
          field('Late (minutes)', row['late_minutes']),
          field('Early (minutes)', row['early_minutes']),
          field('Matched sessions', row['session_count']),
          const Divider(),
          field('Review status', row['status']),
          field('HR remarks', row['note']),
          field('Reviewed by', row['reviewed_by']),
          field('Reviewed at', row['reviewed_at']),
          const SizedBox(height: 8),
          const Text('Provisional calculation for HR review only. '
              'Does not change punch records, approvals, or payroll.',
              style: TextStyle(fontSize: 12)),
        ],
      ))),
      actions: [TextButton(onPressed: () => Navigator.pop(dialogContext),
        child: const Text('Close'))],
    ));
  }

  String csvCell(Object? value) {
    final raw = value?.toString() ?? '';
    final trimmed = raw.trimLeft();
    final safe = (raw.isNotEmpty && '\t\r'.contains(raw[0])) ||
            (trimmed.isNotEmpty && '=+-@'.contains(trimmed[0]))
        ? "'$raw"
        : raw;
    return '"${safe.replaceAll('"', '""')}"';
  }

  Future<void> exportVisible(List<Map<String, dynamic>> rows) async {
    final values = <List<Object?>>[
      ['Employee', 'Employee ID', 'Branch', 'Department', 'Work date', 'Exception', 'Review status', 'HR note', 'Reviewed at'],
      for (final r in rows) [r['employee'], r['employee_code'] ?? 'Not assigned', unitName(branches,r['branch_id']), unitName(departments,r['department_id']), r['date'], r['issue'], r['status'], r['note'], r['reviewed_at']],
      [],
      ['Note', 'Provisional shift-based exceptions. Not payroll-approved. Open sessions and missing punches excluded.'],
    ];
    final csv = '\uFEFF${values.map((row) => row.map(csvCell).join(',')).join('\r\n')}\r\n';
    final suffix = '${month.year}_${month.month.toString().padLeft(2, '0')}';
    await saveCsv(Uint8List.fromList(utf8.encode(csv)), 'smarthr_exceptions_$suffix.csv');
  }

  /// Generate a printable, read-only report from the same filtered rows as CSV.
  Future<void> printAnalyticsPdf(List<Map<String, dynamic>> rows) async {
    final document = pw.Document();
    String safe(Object? value) => SmartHrPdfStyle.safe(value);
    String statusCount(String value) =>
        rows.where((r) => r['status'] == value).length.toString();
    final late = rows.where((r) => r['issue'].toString().contains('Late in')).length;
    final early = rows.where((r) => r['issue'].toString().contains('Early out')).length;
    final byEmployee = <String, int>{};
    for (final r in rows) {
      final name = safe(r['employee']);
      byEmployee.update(name, (n) => n + 1, ifAbsent: () => 1);
    }
    final leaders = byEmployee.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final period = '${month.year}-${month.month.toString().padLeft(2, '0')}';
    final range = dateRange == null ? 'Full month' :
        '${dateRange!.start.toIso8601String().substring(0, 10)} to '
        '${dateRange!.end.toIso8601String().substring(0, 10)}';
    final headers = ['Employee', 'Date', 'Exception', 'Status', 'Branch', 'Department'];
    final tableRows = rows.map((r) => [
      safe(r['employee']), safe(r['date']), safe(r['issue']), safe(r['status']),
      safe(unitName(branches, r['branch_id'])),
      safe(unitName(departments, r['department_id'])),
    ]).toList();
    document.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(28),
      footer: (context) => pw.Align(alignment: pw.Alignment.centerRight,
        child: pw.Text('SmartHr | Page ${context.pageNumber} of ${context.pagesCount}',
          style: const pw.TextStyle(fontSize: 9))),
      build: (context) => [
        SmartHrPdfStyle.header('HR Attendance Exception Analytics'),
        pw.SizedBox(height: 8),
        pw.Text(safe('Month: $period  |  Work dates: $range')),
        pw.Text(safe('Review: $filter  |  Issue: $issueFilter  |  Search: ${search.isEmpty ? 'All' : search}')),
        pw.Text(safe('Branch: ${branchFilter == 'all' ? 'All' : branchFilter == 'unassigned' ? 'Unassigned' : unitName(branches, branchFilter)}  |  Department: ${departmentFilter == 'all' ? 'All' : departmentFilter == 'unassigned' ? 'Unassigned' : unitName(departments, departmentFilter)}')),
        pw.SizedBox(height: 12),
        pw.Text('Total: ${rows.length}   Pending: ${statusCount('pending')}   Approved: ${statusCount('approved')}   Rejected: ${statusCount('rejected')}'),
        pw.Text('Late in: $late   Early out: $early (one record may count in both)'),
        pw.SizedBox(height: 10),
        pw.Text('Employees with most exceptions',
          style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
        if (leaders.isEmpty) pw.Text('No matching records'),
        ...leaders.take(5).map((e) => pw.Text('${e.key}: ${e.value}')),
        pw.SizedBox(height: 12),
        pw.Text('Filtered exception details',
          style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
        if (tableRows.isNotEmpty)
          SmartHrPdfStyle.listTable(headers: headers, rows: tableRows)
        else pw.Text('No matching exceptions for the selected filters.'),
        pw.SizedBox(height: 10),
        pw.Text('Provisional shift-based exceptions only. Missing punches and open sessions are excluded. This report does not approve payroll or change attendance records.',
          style: const pw.TextStyle(fontSize: 9)),
      ],
    ));
    await Printing.layoutPdf(
      name: 'smarthr_exception_analytics_$period.pdf',
      onLayout: (format) async => document.save(),
    );
  }

  String unitName(List<Map<String, dynamic>> units, Object? id) {
    if (id == null) return 'Unassigned';
    for (final u in units) {
      if (u['id']?.toString() == id.toString()) return u['name']?.toString() ?? 'Unnamed';
    }
    return 'Unavailable';
  }

  Widget unitFilter(String title, List<Map<String, dynamic>> units,
      String selected, ValueChanged<String?> changed) {
    final valid = selected == 'all' || selected == 'unassigned' ||
        units.any((u) => u['id'].toString() == selected);
    return DropdownButtonFormField<String>(
      key: ValueKey('$title:$selected'),
      initialValue: valid ? selected : 'all',
      isExpanded: true,
      decoration: InputDecoration(labelText: title, border: const OutlineInputBorder()),
      items: [
        const DropdownMenuItem(value: 'all', child: Text('All')),
        const DropdownMenuItem(value: 'unassigned', child: Text('Unassigned')),
        ...units.map((u) => DropdownMenuItem(
          value: u['id'].toString(),
          child: Text(u['name']?.toString() ?? 'Unnamed', overflow: TextOverflow.ellipsis),
        )),
      ],
      onChanged: changed,
    );
  }

  /// Analytics are calculated from the currently filtered exception rows.
  /// These are detected exceptions, not payroll deductions or absence totals.
  Widget analyticsPanel(List<Map<String, dynamic>> visible) {
    final total = visible.length;
    int statusCount(String status) => visible.where((r) => r['status'] == status).length;
    final pending = statusCount('pending');
    final approved = statusCount('approved');
    final rejected = statusCount('rejected');
    final late = visible.where((r) => r['issue'].toString().contains('Late in')).length;
    final early = visible.where((r) => r['issue'].toString().contains('Early out')).length;
    final byEmployee = <String, int>{};
    final byDate = <String, int>{};
    for (final r in visible) {
      final name = (r['employee'] ?? 'Unknown').toString();
      final day = (r['date'] ?? '').toString();
      byEmployee.update(name, (n) => n + 1, ifAbsent: () => 1);
      byDate.update(day, (n) => n + 1, ifAbsent: () => 1);
    }
    final employees = byEmployee.entries.toList()
      ..sort((a, b) { final c = b.value.compareTo(a.value); return c != 0 ? c : a.key.compareTo(b.key); });
    final days = byDate.entries.toList()..sort((a, b) => a.key.compareTo(b.key));
    Widget bar(String label, int count, Color color) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(label), Text('$count (${total == 0 ? 0 : (count * 100 / total).round()}%)'),
        ]),
        const SizedBox(height: 4),
        LinearProgressIndicator(value: total == 0 ? 0 : count / total,
          minHeight: 8, color: color, backgroundColor: color.withValues(alpha: 0.12)),
      ]),
    );
    final scheme = Theme.of(context).colorScheme;
    return Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Exception analytics', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        Text('Based on $total currently filtered records. Late and early counts may overlap.',
          style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 12),
        bar('Pending review', pending, scheme.tertiary),
        bar('Approved', approved, Colors.green),
        bar('Rejected', rejected, scheme.error),
        const Divider(height: 22),
        bar('Late in', late, scheme.primary),
        bar('Early out', early, scheme.secondary),
        const SizedBox(height: 12),
        Text('Employees with most exceptions', style: Theme.of(context).textTheme.titleSmall),
        if (employees.isEmpty) const Text('No data for selected filters'),
        ...employees.take(5).map((e) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [Expanded(child: Text(e.key, overflow: TextOverflow.ellipsis)),
            Text('${e.value}')]),
        )),
        const SizedBox(height: 10),
        Text('Exceptions by work date', style: Theme.of(context).textTheme.titleSmall),
        if (days.isEmpty) const Text('No data for selected filters'),
        ...days.map((e) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [SizedBox(width: 105, child: Text(e.key)),
            Expanded(child: LinearProgressIndicator(
              value: total == 0 ? 0 : e.value / total, minHeight: 7)),
            const SizedBox(width: 12), Text('${e.value}')]),
        )),
      ],
    )));
  }

  // In-app alerts only: evaluated from the loaded exception records.
  // No background polling, device push, or email is configured.
  void showExceptionAlerts() {
    final pending = items.where((r) => r['status'] == 'pending').toList();
    final now = DateTime.now();
    final overdue = pending.where((r) {
      final date = DateTime.tryParse(r['date'].toString());
      return date != null && now.difference(date).inDays >= 2;
    }).toList();
    final alerts = <String>[
      if (pending.isNotEmpty) '${pending.length} attendance exceptions are pending HR review.',
      if (overdue.isNotEmpty) '${overdue.length} pending exceptions are at least 2 days old.',
      if (pending.length >= 5) 'High pending workload: review the oldest exceptions first.',
      if (pending.isEmpty) 'No pending attendance exceptions for this month.',
    ];
    showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(
      title: const SmartHrDialogHeader(
        icon: Icons.notifications_active_outlined,
        accent: Color(0xFFD97706),
        title: 'HR Exception Alerts',
        subtitle: 'Pending exception summary for this month',
      ),
      content: SmartHrDialogWidth(maxWidth: 420, child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
        children: [for (final alert in alerts) Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: SmartHrDialogNotice(accent: const Color(0xFFD97706), icon: Icons.notifications_none_rounded, text: alert))]))),
      actions: [FilledButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close'))],
    ));
  }

  @override
  Widget build(BuildContext context) {
    final visible = items.where((r) {
      if (filter != 'all' && r['status'] != filter) return false;
      if (branchFilter != 'all' && (branchFilter == 'unassigned' ? r['branch_id'] != null : r['branch_id']?.toString() != branchFilter)) return false;
      if (departmentFilter != 'all' && (departmentFilter == 'unassigned' ? r['department_id'] != null : r['department_id']?.toString() != departmentFilter)) return false;
      final issue = r['issue'].toString();
      if (issueFilter == 'late' && !issue.contains('Late in')) return false;
      if (issueFilter == 'early' && !issue.contains('Early out')) return false;
      if (issueFilter == 'both' && !(issue.contains('Late in') && issue.contains('Early out'))) return false;
      if (dateRange != null) {
        final date = DateTime.tryParse(r['date'].toString());
        if (date == null || date.isBefore(dateRange!.start) || date.isAfter(dateRange!.end)) return false;
      }
      return '${r['employee']} ${r['employee_code']} ${r['id']} ${r['date']} ${r['note']}'.toLowerCase().contains(search);
    }).toList();
    int count(String status) => items.where((r) => r['status'] == status).length;
    return Scaffold(
      appBar: AppBar(title: const Text('Attendance Exceptions'), actions: [
        IconButton(tooltip: 'View HR exception alerts',
          onPressed: loading || error != null ? null : showExceptionAlerts,
          icon: Badge(
            isLabelVisible: count('pending') > 0,
            label: Text('${count('pending')}'),
            child: const Icon(Icons.notifications_outlined),
          )),
        IconButton(tooltip: 'Print / save filtered PDF',
          onPressed: loading || bulkSaving ? null : () async {
            try { await printAnalyticsPdf(visible); }
            catch (e) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('PDF report failed: ${smartHrErrorMessage(e)}')));
              }
            }
          }, icon: const Icon(Icons.picture_as_pdf_outlined)),
        IconButton(tooltip: 'Export filtered CSV', onPressed: loading || bulkSaving || visible.isEmpty ? null : () async {
          try { await exportVisible(visible); }
          catch (e) { if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('CSV export failed: ${smartHrErrorMessage(e)}'))); }
        }, icon: const Icon(Icons.download_outlined)),
        IconButton(tooltip: 'Refresh', onPressed: loading || bulkSaving ? null : refresh, icon: const Icon(Icons.refresh)),
      ]),
      body: loading ? const SmartHrSkeletonLoader.page(rows: 6) :
      error != null ? Center(child: SelectableText('Unable to load dashboard: $error')) :
      ListView(padding: const EdgeInsets.all(16), children: [
        SmartHrReveal(delayMs: 70, child: SmartHrReveal(delayMs: 65, child: const SmartHrSectionHeader(title: 'Attendance Exceptions', subtitle: 'Investigate late arrivals and early departures', icon: Icons.fact_check_outlined))),
        const SizedBox(height: 16),
        Card(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8), child: Row(children: [
          IconButton(onPressed: () { setState(() { month = DateTime(month.year,month.month-1); dateRange = null; }); refresh(); }, icon: const Icon(Icons.chevron_left)),
          Expanded(child: Text('${month.year}-${month.month.toString().padLeft(2,'0')}', textAlign: TextAlign.center)),
          IconButton(onPressed: () { setState(() { month = DateTime(month.year,month.month+1); dateRange = null; }); refresh(); }, icon: const Icon(Icons.chevron_right)),
        ]))),
        Wrap(spacing: 8, runSpacing: 8, children: [
          Chip(label: Text('Pending: ${count('pending')}')),
          Chip(label: Text('Approved: ${count('approved')}')),
          Chip(label: Text('Rejected: ${count('rejected')}')),
          Chip(label: Text('Total: ${items.length}')),
        ]),
        const SizedBox(height: 12),
        SmartHrKeyboardField(decoration: const InputDecoration(labelText: 'Search employee or date', prefixIcon: Icon(Icons.search), border: OutlineInputBorder()),
          onChanged: (v) => setState(() => search = v.trim().toLowerCase())),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(key: ValueKey(filter), initialValue: filter,
          decoration: const InputDecoration(labelText: 'Review status', border: OutlineInputBorder()),
          items: const [
            DropdownMenuItem(value: 'all', child: Text('All')),
            DropdownMenuItem(value: 'pending', child: Text('Pending')),
            DropdownMenuItem(value: 'approved', child: Text('Approved')),
            DropdownMenuItem(value: 'rejected', child: Text('Rejected')),
          ], onChanged: (v) => setState(() => filter = v ?? 'all')),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(key: ValueKey(issueFilter), initialValue: issueFilter,
          decoration: const InputDecoration(labelText: 'Exception type', border: OutlineInputBorder()),
          items: const [
            DropdownMenuItem(value: 'all', child: Text('All exception types')),
            DropdownMenuItem(value: 'late', child: Text('Late in (including both)')),
            DropdownMenuItem(value: 'early', child: Text('Early out (including both)')),
            DropdownMenuItem(value: 'both', child: Text('Late in + Early out only')),
          ], onChanged: (v) => setState(() => issueFilter = v ?? 'all')),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: unitFilter('Branch', branches, branchFilter,
            (v) => setState(() => branchFilter = v ?? 'all'))),
          const SizedBox(width: 8),
          Expanded(child: unitFilter('Department', departments, departmentFilter,
            (v) => setState(() => departmentFilter = v ?? 'all'))),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          OutlinedButton.icon(
            icon: const Icon(Icons.date_range),
            label: Text(dateRange == null ? 'Filter by work date' :
              '${dateRange!.start.toIso8601String().substring(0,10)} to ${dateRange!.end.toIso8601String().substring(0,10)}'),
            onPressed: () async {
              final first = DateTime(month.year, month.month);
              final last = DateTime(month.year, month.month + 1, 0);
              final selected = await showDateRangePicker(context: context,
                firstDate: first, lastDate: last,
                initialDateRange: dateRange);
              if (selected != null && mounted) setState(() => dateRange = selected);
            },
          ),
          TextButton.icon(onPressed: () => setState(() {
            filter = 'all'; issueFilter = 'all'; dateRange = null;
            branchFilter = 'all'; departmentFilter = 'all';
          }), icon: const Icon(Icons.filter_alt_off), label: const Text('Clear filters')),
        ]),
        const SizedBox(height: 8),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          OutlinedButton.icon(
            icon: const Icon(Icons.checklist), label: const Text('Select visible pending (max 25)'),
            onPressed: bulkSaving ? null : () => setState(() {
              final pending = visible.where((r) => r['status'] == 'pending').take(25);
              selectedExceptions..clear()..addAll(pending.map(exceptionKey));
            }),
          ),
          TextButton(onPressed: bulkSaving ? null : () => setState(selectedExceptions.clear),
            child: const Text('Clear selection')),
          Text('${selectedExceptions.length} selected'),
          FilledButton.icon(icon: const Icon(Icons.check_circle_outline),
            label: const Text('Approve selected'),
            onPressed: bulkSaving || selectedExceptions.isEmpty ? null : () => bulkReview('approved')),
          OutlinedButton.icon(icon: const Icon(Icons.cancel_outlined),
            label: const Text('Reject selected'),
            onPressed: bulkSaving || selectedExceptions.isEmpty ? null : () => bulkReview('rejected')),
        ]),
        if (bulkSaving) const LinearProgressIndicator(),
        analyticsPanel(visible),
        const SizedBox(height: 8),
        Text('Showing ${visible.length} of ${items.length} detected exceptions'),
        if (visible.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('No matching exceptions')),
        ...visible.map((r) => Card(child: ListTile(
          onTap: () => showExceptionDetails(r),
          trailing: r['status'] == 'pending' ? Checkbox(
            value: selectedExceptions.contains(exceptionKey(r)),
            onChanged: bulkSaving ? null : (value) => setState(() {
              final key = exceptionKey(r);
              if (value == true && selectedExceptions.length < 25) {
                selectedExceptions.add(key);
              } else if (value != true) {
                selectedExceptions.remove(key);
              }
            }),
          ) : const Icon(Icons.chevron_right),
          title: Text('${r['employee']} • ${r['issue']}'),
          subtitle: Text('${r['date']} • ${r['status']}\n${unitName(branches, r['branch_id'])} / ${unitName(departments, r['department_id'])}\n${r['note']}'),
          isThreeLine: true,
        ))),
        const SizedBox(height: 12),
      ]),
    );
  }
}
