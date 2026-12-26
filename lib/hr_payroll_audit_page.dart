import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';
import 'employee_code_lookup.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Read-only payroll audit. Does not generate, approve or modify payroll.
class HrPayrollAuditPage extends StatefulWidget {
  const HrPayrollAuditPage({super.key});
  @override
  State<HrPayrollAuditPage> createState() => _HrPayrollAuditPageState();
}

class _HrPayrollAuditPageState extends State<HrPayrollAuditPage> {
  final db = Supabase.instance.client;
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month);
  bool busy = false;
  int _loadSeq = 0;
  String? error;
  String? runStatus;
  List<Map<String, dynamic>> items = [];
  final Map<String, String> names = {};
  Map<String, String> assignedCodes = {};
  String get monthKey => '${month.year}-${month.month.toString().padLeft(2, '0')}-01';
  double? amount(dynamic v) => v == null ? null : double.tryParse(v.toString());
  @override
  void initState() { super.initState(); load(); }

  Future<void> load() async {
    final seq = ++_loadSeq;
    final requestedMonth = monthKey;
    setState(() { busy = true; error = null; items = []; runStatus = null; assignedCodes = {}; names.clear(); });
    try {
      final runs = await db.from('payroll_runs')
          .select('id,status,created_at').eq('pay_month', requestedMonth)
          .order('created_at', ascending: false).limit(1);
      if (!mounted || seq != _loadSeq) return;
      if (runs.isNotEmpty) {
        runStatus = runs.first['status']?.toString();
        final id = runs.first['id'];
        final loaded = <Map<String, dynamic>>[];
        for (var offset = 0; ; offset += 500) {
          final batch = await db.from('payroll_items')
              .select('employee_id,basic,hra,allowances,deductions,bonus,incentive,arrears,overtime_pay,gross,net,attended_days,expected_work_days,attendance_prorated,approved_overtime_minutes')
              .eq('run_id', id).order('employee_id').range(offset, offset + 499);
          if (!mounted || seq != _loadSeq) return;
          loaded.addAll(List<Map<String, dynamic>>.from(batch));
          if (batch.length < 500) break;
        }
        if (!mounted || seq != _loadSeq) return;
        items = loaded;
        final fetchedCodesAndNames = await Future.wait([
          loadAssignedEmployeeCodes(
            db,
            loaded.map((row) => row['employee_id']?.toString() ?? ''),
          ),
          () async {
            final map = <String, String>{};
            for (var offset = 0; ; offset += 500) {
              final batch = await db.from('profiles')
                  .select('id,full_name').order('id').range(offset, offset + 499);
              for (final r in batch) {
                map[r['id'].toString()] = (r['full_name'] ?? 'Employee').toString();
              }
              if (batch.length < 500) break;
            }
            return map;
          }(),
        ]);
        if (!mounted || seq != _loadSeq) return;
        assignedCodes = fetchedCodesAndNames[0];
        names.addAll(fetchedCodesAndNames[1]);
      } else {
        for (var offset = 0; ; offset += 500) {
          final batch = await db.from('profiles')
              .select('id,full_name').order('id').range(offset, offset + 499);
          if (!mounted || seq != _loadSeq) return;
          for (final r in batch) {
            names[r['id'].toString()] = (r['full_name'] ?? 'Employee').toString();
          }
          if (batch.length < 500) break;
        }
      }
    } catch (e) { if (seq == _loadSeq) error = smartHrErrorMessage(e); }
    if (mounted && seq == _loadSeq) setState(() => busy = false);
  }

  List<String> issues(Map<String, dynamic> r) {
    final out = <String>[];
    for (final field in ['gross', 'net', 'basic', 'hra', 'allowances', 'deductions']) {
      if (amount(r[field]) == null) out.add('$field is missing or invalid');
    }
    if (amount(r['gross']) != null && amount(r['gross'])! < 0) out.add('Negative gross');
    if (amount(r['net']) != null && amount(r['net'])! < 0) out.add('Negative net');
    if (amount(r['gross']) != null && amount(r['net']) != null && amount(r['net'])! > amount(r['gross'])!) {
      out.add('Net exceeds gross: review allowances and adjustments');
    }
    final attended = amount(r['attended_days']);
    final expected = amount(r['expected_work_days']);
    if (r['attendance_prorated'] == true && (expected == null || expected <= 0)) {
      out.add('Prorated salary without valid expected work days');
    }
    if (attended != null && expected != null && attended > expected) {
      out.add('Attended days exceed expected days: review attendance');
    }
    if ((amount(r['approved_overtime_minutes']) ?? 0) < 0) out.add('Negative OT minutes');
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final flagged = items.where((r) => issues(r).isNotEmpty).length;
    return Scaffold(
      appBar: AppBar(title: const Text('Payroll Validation'), actions: [
        IconButton(onPressed: busy ? null : load, icon: const Icon(Icons.refresh), tooltip: 'Refresh'),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
      const SmartHrSectionHeader(title: 'Payroll Validation', subtitle: 'Employee-wise payroll checks', icon: Icons.verified_user_outlined),
      SmartHrReviewSummary(title: 'Validation overview',
        description: 'Review payroll amounts and flagged entries.',
        icon: Icons.rule_outlined,
        metrics: [
          SmartHrReviewMetric(label: 'Employees', value: '${items.length}'),
          SmartHrReviewMetric(label: 'Flagged', value: '$flagged', color: const Color(0xFFB45309)),
          SmartHrReviewMetric(label: 'No basic flags', value: '${items.length - flagged}', color: const Color(0xFF087E76)),
          SmartHrReviewMetric(label: 'Run', value: runStatus ?? 'Not generated'),
        ]),
        Row(children: [
          IconButton(onPressed: busy ? null : () { month = DateTime(month.year, month.month - 1); load(); }, icon: const Icon(Icons.chevron_left)),
          Expanded(child: Text(monthKey.substring(0, 7), textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge)),
          IconButton(onPressed: busy ? null : () { month = DateTime(month.year, month.month + 1); load(); }, icon: const Icon(Icons.chevron_right)),
        ]),
        const SizedBox(height: 8),
        if (busy) const LinearProgressIndicator(),
        if (error != null) SmartHrErrorBanner('Could not load payroll: $error'),
        if (!busy && error == null) ...[
          const SizedBox(height: 12),
          if (runStatus == null) const Card(child: ListTile(title: Text('No payroll run found'),
            subtitle: Text('Create a draft in the existing Payroll module first.'))),
          ...items.map((r) {
            final id = r['employee_id']?.toString() ?? 'Unknown';
            final problems = issues(r);
            final assignedCode = assignedCodes[id];
            return Card(child: ListTile(
              leading: Icon(problems.isEmpty ? Icons.check_circle_outline : Icons.warning_amber_outlined,
                color: problems.isEmpty ? Colors.green : Colors.orange),
              title: Text('${names[id] ?? 'Employee'} · ${assignedCode ?? 'ID not assigned'}'),
              subtitle: Text([
                if (assignedCode == null) 'Admin must assign an Employee ID',
                if (problems.isEmpty) 'No payroll amount issues found' else ...problems,
              ].join(' • ')),
              isThreeLine: assignedCode == null || problems.isNotEmpty,
            ));
          }),
        ],
      ]),
    );
  }
}
