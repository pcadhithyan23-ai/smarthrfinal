import 'smarthr_keyboard_field.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _displayMonth(DateTime date) => '${const ['January','February','March','April','May','June','July','August','September','October','November','December'][date.month - 1]} ${date.year}';

/// Read-only arithmetic checks against an existing payroll run.
/// Does not assume an LOP formula or modify any financial records.
class HrPayrollFormulaPreviewPage extends StatefulWidget {
  const HrPayrollFormulaPreviewPage({super.key});
  @override
  State<HrPayrollFormulaPreviewPage> createState() => _HrPayrollFormulaPreviewPageState();
}

class _HrPayrollFormulaPreviewPageState extends State<HrPayrollFormulaPreviewPage> {
  final db = Supabase.instance.client;
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month);
  bool busy = false;
  String? error;
  String? status;
  int _requestVersion = 0;
  String filter = 'All';
  String employeeQuery = '';
  String? selectedEmployee;
  List<Map<String, dynamic>> rows = [];
  final Map<String, String> names = {};
  final Map<String, String> employeeCodes = {};
  String get monthKey => '${month.year}-${month.month.toString().padLeft(2, '0')}-01';
  double? numValue(dynamic v) {
    if (v == null) return null;
    final parsed = double.tryParse(v.toString());
    return parsed != null && parsed.isFinite ? parsed : null;
  }
  String money(double? value) => value == null ? 'Not available' : value.toStringAsFixed(2);

  @override
  void initState() { super.initState(); load(); }

  Future<void> load() async {
    if (!mounted) return;
    final request = ++_requestVersion;
    final requestedMonth = monthKey;
    setState(() { busy = true; error = null; selectedEmployee = null; rows = []; status = null; });
    String? loadedStatus;
    try {
      final runFuture = () async {
        final runs = await db.from('payroll_runs')
            .select('id,status,created_at').eq('pay_month', requestedMonth)
            .order('created_at', ascending: false).limit(1);
        final found = <Map<String, dynamic>>[];
        if (runs.isNotEmpty) {
          loadedStatus = runs.first['status']?.toString();
          final runId = runs.first['id'];
          for (var offset = 0; ; offset += 500) {
            final batch = await db.from('payroll_items')
                .select('employee_id,basic,hra,allowances,deductions,bonus,incentive,arrears,overtime_pay,gross,net,attended_days,expected_work_days,attendance_prorated')
                .eq('run_id', runId).order('employee_id').range(offset, offset + 499);
            found.addAll(List<Map<String, dynamic>>.from(batch));
            if (batch.length < 500) break;
          }
        }
        return found;
      }();

      final namesFuture = () async {
        final displayNames = <String, String>{};
        for (var offset = 0; ; offset += 500) {
          final batch = await db.from('profiles')
              .select('id,full_name').order('id').range(offset, offset + 499);
          for (final r in batch) {
            displayNames[r['id'].toString()] = (r['full_name'] ?? r['id']).toString();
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
            for (final r in batch) {
              final code = r['employee_code']?.toString().trim() ?? '';
              if (code.isNotEmpty) codes[r['user_id'].toString()] = code;
            }
            if (batch.length < 500) break;
          }
        } catch (_) {
          // Never fall back to exposing raw UUIDs if employee_code is unavailable.
        }
        return codes;
      }();

      final settled = await Future.wait<dynamic>([
        runFuture,
        namesFuture,
        codesFuture,
      ]);
      if (!mounted || request != _requestVersion) return;
      final found = settled[0] as List<Map<String, dynamic>>;
      final displayNames = settled[1] as Map<String, String>;
      final codes = settled[2] as Map<String, String>;
      setState(() {
        rows = found;
        status = loadedStatus;
        names..clear()..addAll(displayNames);
        employeeCodes..clear()..addAll(codes);
      });
    } catch (e) {
      if (mounted && request == _requestVersion) setState(() => error = smartHrErrorMessage(e));
    } finally {
      if (mounted && request == _requestVersion) setState(() => busy = false);
    }
  }

  // Review formula is informational and never writes to payroll.
  // Gross = Basic + HRA + Allowances + Bonus + Incentive + Arrears + OT pay.
  // Net = max(0, Gross - Deductions). Attendance proration is reviewed
  // separately and is not inferred by this arithmetic check.
  String issueDetail(Map<String, dynamic> r) {
    final values = <String, double?>{
      for (final key in ['basic','hra','allowances','bonus','incentive','arrears','overtime_pay','deductions','gross','net'])
        key: numValue(r[key]),
    };
    final missing = values.entries.where((e) => e.value == null)
        .map((e) => e.key).toList();
    if (missing.isNotEmpty) return 'Missing/invalid: ${missing.join(', ')}';
    final expectedGross = values['basic']! + values['hra']! + values['allowances']!
        + values['bonus']! + values['incentive']! + values['arrears']! + values['overtime_pay']!;
    final expectedNet = (expectedGross - values['deductions']!).clamp(0.0, double.infinity);
    final issues = <String>[];
    final grossDelta = values['gross']! - expectedGross;
    final netDelta = values['net']! - expectedNet;
    if (grossDelta.abs() > 0.02) issues.add('Gross delta: ${grossDelta.toStringAsFixed(2)}');
    if (netDelta.abs() > 0.02) issues.add('Net delta: ${netDelta.toStringAsFixed(2)}');
    return issues.isEmpty ? 'Arithmetic matches' : issues.join(' • ');
  }

  /// Categorizes arithmetic discrepancies without asserting payroll correctness.
  List<String> reviewCategories(Map<String, dynamic> r) {
    final fields = ['basic', 'hra', 'allowances', 'bonus', 'incentive', 'arrears', 'overtime_pay',
      'deductions', 'gross', 'net'];
    final v = {for (final field in fields) field: numValue(r[field])};
    final result = <String>[];
    if (v.values.any((value) => value == null)) result.add('Missing/invalid data');
    if (v.values.any((value) => value != null && value < 0)) {
      result.add('Negative amount');
    }
    if (result.contains('Missing/invalid data')) return result;
    final gross = v['basic']! + v['hra']! + v['allowances']! +
      v['bonus']! + v['incentive']! + v['arrears']! + v['overtime_pay']!;
    final net = (gross - v['deductions']!).clamp(0.0, double.infinity);
    if ((gross - v['gross']!).abs() > 0.02) result.add('Gross mismatch');
    if ((net - v['net']!).abs() > 0.02) result.add('Net mismatch');
    return result;
  }

  bool matchesFilter(Map<String, dynamic> r) {
    final id = r['employee_id']?.toString() ?? '';
    if (selectedEmployee != null && r['employee_id'].toString() != selectedEmployee) return false;
    final query = employeeQuery.trim().toLowerCase();
    if (query.isNotEmpty &&
        !(employeeCodes[id] ?? '').toLowerCase().contains(query) &&
        !(names[id] ?? '').toLowerCase().contains(query)) {
      return false;
    }
    if (filter == 'All') return true;
    final categories = reviewCategories(r);
    if (filter == 'Review') return categories.isNotEmpty;
    return categories.contains(filter);
  }

  String csvCell(Object? v) {
    var content = (v ?? '').toString();
    final trimmed = content.trimLeft();
    if ((content.isNotEmpty && '\t\r'.contains(content[0])) ||
        (trimmed.isNotEmpty && '=+-@'.contains(trimmed[0]))) {
      content = "'$content";
    }
    return '"${content.replaceAll('"', '""')}"';
  }

  Future<void> copyReviewCsv() async {
    final selected = rows.where(matchesFilter);
    final lines = <String>[
      ['month','employee_id','employee_name','basic','hra','allowances','bonus','incentive','arrears',
        'overtime_pay','deductions','stored_gross','stored_net','review_categories','review_detail']
          .map(csvCell).join(','),
      for (final r in selected)
        [monthKey, employeeCodes[r['employee_id'].toString()] ?? 'ID unavailable', names[r['employee_id'].toString()],
          r['basic'],r['hra'],r['allowances'],r['bonus'],r['incentive'],r['arrears'],r['overtime_pay'],
          r['deductions'],r['gross'],r['net'],reviewCategories(r).join(' | '),issueDetail(r)]
            .map(csvCell).join(','),
    ];
    await Clipboard.setData(ClipboardData(text: lines.join('\n')));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Payroll review CSV copied to clipboard')));
    }
  }

  bool hasIssue(Map<String, dynamic> r) {
    final parts = ['basic', 'hra', 'allowances', 'bonus', 'incentive', 'arrears', 'overtime_pay', 'deductions', 'gross', 'net']
        .map((key) => numValue(r[key])).toList();
    if (parts.any((v) => v == null)) return true;
    final gross = parts[0]! + parts[1]! + parts[2]! + parts[3]! + parts[4]! + parts[5]! + parts[6]!;
    final net = (gross - parts[7]!).clamp(0.0, double.infinity);
    return (gross - parts[8]!).abs() > 0.02 || (net - parts[9]!).abs() > 0.02;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Payroll Review'), actions: [
      IconButton(onPressed: busy ? null : load, tooltip: 'Refresh',
          icon: const Icon(Icons.refresh)),
    ]),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      const SmartHrSectionHeader(title: 'Payroll Review', subtitle: 'Inspect stored salary components and calculation flags', icon: Icons.calculate_outlined),
      SmartHrReviewSummary(title: 'Formula comparison',
        description: 'Read-only gross and net arithmetic checks for the selected payroll run.',
        icon: Icons.analytics_outlined,
        metrics: [
          SmartHrReviewMetric(label: 'Employees', value: '${rows.length}'),
          SmartHrReviewMetric(label: 'Review flags', value: '${rows.where((r) => reviewCategories(r).isNotEmpty).length}', color: const Color(0xFFB45309)),
          SmartHrReviewMetric(label: 'No arithmetic flags', value: '${rows.where((r) => reviewCategories(r).isEmpty).length}', color: const Color(0xFF087E76)),
          SmartHrReviewMetric(label: 'Run', value: status ?? 'Not generated'),
        ]),
      Row(children: [
        IconButton(icon: const Icon(Icons.chevron_left), tooltip: 'Previous month',
          onPressed: busy ? null : () { month = DateTime(month.year, month.month - 1); load(); }),
        Expanded(child: Text(_displayMonth(month), textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge)),
        IconButton(icon: const Icon(Icons.chevron_right), tooltip: 'Next month',
          onPressed: busy ? null : () { month = DateTime(month.year, month.month + 1); load(); }),
      ]),
      const SmartHrReviewNotice(message: 'Arithmetic review only. Verify leave, deductions and policy before approving payroll.'),
      const SizedBox(height: 12),
      if (busy) const LinearProgressIndicator(),
      if (error != null) const Text('Unable to load payroll review. Please refresh or contact your administrator.'),
      if (!busy && error == null && rows.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text('Exception summary (all loaded employees)',
          style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        SmartHrResponsiveGrid(
          mobileColumns: 2,
          tabletColumns: 3,
          desktopColumns: 5,
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final category in const [
              ('Missing/invalid data', Color(0xFFB45309)),
              ('Gross mismatch', Color(0xFFDC2626)),
              ('Net mismatch', Color(0xFFDC2626)),
              ('Negative amount', Color(0xFF7C3AED)),
            ])
              SmartHrCompactMetricChip(
                label: category.$1,
                value: '${rows.where((r) => reviewCategories(r).contains(category.$1)).length}',
                accent: category.$2,
                dotColor: category.$2,
              ),
            SmartHrCompactMetricChip(
              label: 'No arithmetic flags',
              value: '${rows.where((r) => reviewCategories(r).isEmpty).length}',
              accent: const Color(0xFF047857),
              dotColor: const Color(0xFF059669),
            ),
          ],
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          isExpanded: true, initialValue: selectedEmployee,
          decoration: const InputDecoration(labelText: 'Select employee', prefixIcon: Icon(Icons.person_outline)),
          items: [const DropdownMenuItem<String>(value: null, child: Text('All employees')),
            for (final id in rows.map((r) => r['employee_id'].toString()).toSet())
              DropdownMenuItem(value: id, child: Text(names[id] ?? 'Employee name unavailable', overflow: TextOverflow.ellipsis))],
          onChanged: (v) => setState(() => selectedEmployee = v),
        ),
        const SizedBox(height: 8),
        SmartHrKeyboardField(
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search),
            labelText: 'Search employee name or ID', border: OutlineInputBorder()),
          onChanged: (value) => setState(() => employeeQuery = value),
        ),
        const SizedBox(height: 8),
        Text('Visible employees: ${rows.where(matchesFilter).length} / ${rows.length}'),
      ],
      if (!busy && error == null && rows.isNotEmpty) ...[
        Row(
          children: [
            Expanded(
              child: Text(
                'Review flags: ${rows.where((r) => reviewCategories(r).isNotEmpty).length}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            OutlinedButton.icon(
              onPressed: copyReviewCsv,
              icon: const Icon(Icons.copy, size: 18),
              label: const Text('Copy review CSV'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SmartHrResponsiveGrid(
          mobileColumns: 2,
          tabletColumns: 3,
          desktopColumns: 6,
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final option in const [
              ('All', 'All'),
              ('Review', 'Review only'),
              ('Missing/invalid data', 'Missing/invalid data'),
              ('Gross mismatch', 'Gross mismatch'),
              ('Net mismatch', 'Net mismatch'),
              ('Negative amount', 'Negative amount'),
            ])
              OutlinedButton(
                onPressed: () => setState(() => filter = option.$1),
                style: OutlinedButton.styleFrom(
                  backgroundColor: filter == option.$1
                      ? SmartHrTheme.primary.withValues(alpha: 0.12)
                      : const Color(0xFFF6F9FF),
                  foregroundColor: filter == option.$1
                      ? SmartHrTheme.primary
                      : SmartHrTheme.ink,
                  side: BorderSide(
                    color: filter == option.$1
                        ? SmartHrTheme.primary
                        : const Color(0xFFD6E3F5),
                  ),
                ),
                child: Text(
                  option.$2,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
      ],
      if (!busy && error == null && rows.isEmpty)
        const Padding(padding: EdgeInsets.all(16),
          child: Text('No payroll items for this month. Generate a payroll run '
              'in the Payroll module before reviewing formulas.')),
      if (!busy && error == null && rows.isNotEmpty &&
          rows.where(matchesFilter).isEmpty)
        const Padding(padding: EdgeInsets.all(12),
          child: Text('No employees match the selected search and review filter.')),
      for (final r in rows.where(matchesFilter)) Builder(builder: (context) {
        final basic = numValue(r['basic']);
        final hra = numValue(r['hra']);
        final allowances = numValue(r['allowances']);
        final bonus = numValue(r['bonus']);
        final incentive = numValue(r['incentive']);
        final arrears = numValue(r['arrears']);
        final ot = numValue(r['overtime_pay']);
        final deductions = numValue(r['deductions']);
        final gross = numValue(r['gross']);
        final net = numValue(r['net']);
        final complete = [basic, hra, allowances, bonus, incentive, arrears, ot, deductions, gross, net]
            .every((v) => v != null);
        final expectedGross = complete ? basic! + hra! + allowances! + bonus! + incentive! + arrears! + ot! : null;
        final expectedNet = complete
            ? (expectedGross! - deductions! < 0 ? 0.0 : expectedGross - deductions)
            : null;
        final differs = complete && ((expectedGross! - gross!).abs() > 0.02 ||
            (expectedNet! - net!).abs() > 0.02);
        final id = r['employee_id'].toString();
        final message = !complete ? 'Missing/invalid salary inputs' :
            differs ? 'Stored and calculated amounts differ' : 'Arithmetic matches';
        return Card(child: ListTile(
          title: Text('${names[id] ?? id} • $message'),
          subtitle: Text('Gross salary: ₹${money(gross)}  •  Deductions: ₹${money(deductions)}\n'
              'Net salary: ₹${money(net)}\n'
              'Attended: ${r['attended_days'] ?? '—'} / Expected: ${r['expected_work_days'] ?? '—'}'
              ' • Tap to view calculation'),
          isThreeLine: true,
          onTap: () => showDialog<void>(context: context, builder: (dialogContext) =>
            AlertDialog(title: Text(names[id] ?? id),
              content: SelectableText('Employee ID: $id\n${issueDetail(r)}\n\n'
                'Gross (stored): ${money(gross)}\nGross (formula): ${money(expectedGross)}\n'
                'Net (stored): ${money(net)}\nNet (formula): ${money(expectedNet)}\n'
                'Categories: ${reviewCategories(r).join(', ').isEmpty ? 'None' : reviewCategories(r).join(', ')}\n\n'
                'Read-only arithmetic check; not payroll approval.'),
              actions: [TextButton(onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Close'))])),
          trailing: Icon(complete ? (differs ? Icons.info_outline : Icons.check_circle_outline)
              : Icons.help_outline, color: differs ? Colors.orange : null),
        ));
      }),
    ]),
  );
}
