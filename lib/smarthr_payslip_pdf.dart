import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'smarthr_pdf_style.dart';

double _num(dynamic v) => double.tryParse('${v ?? 0}') ?? 0.0;

String _amt(dynamic v) => _num(v).toStringAsFixed(2);

/// Real number of days (28/29/30/31) in the month of a 'yyyy-MM-01' key.
int smarthrDaysInMonthKey(String monthKey) {
  final first = DateTime.tryParse(monthKey) ?? DateTime.now();
  return DateTime(first.year, first.month + 1, 0).day;
}

String formatPayslipMonthLabel(String payMonth) {
  final d = DateTime.tryParse(payMonth);
  if (d == null) return payMonth;
  const names = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];
  return '${names[d.month - 1]} ${d.year}';
}

/// Attaches optional monthly fixed salary, LOP cut amount, and LOP day estimate
/// so individual payslips match the Payroll Register across all screens.
Future<List<Map<String, dynamic>>> attachPayslipBreakupDetails(
  SupabaseClient db,
  List<Map<String, dynamic>> rows,
  String monthKey, {
  bool includeLopDays = true,
}) async {
  if (rows.isEmpty) return rows;
  final ids = rows
      .map((r) => '${r['employee_id'] ?? ''}')
      .where((s) => s.isNotEmpty)
      .toSet()
      .toList();
  if (ids.isEmpty) return rows;

  final structures = <String, Map<String, dynamic>>{};
  final versionsByEmp = <String, List<Map<String, dynamic>>>{};
  final dailyRates = <String, double>{};
  final lopDaysByEmp = <String, num>{};
  final payableByEmp = <String, double>{};

  await Future.wait([
    () async {
      try {
        for (var i = 0; i < ids.length; i += 100) {
          final batch = ids.skip(i).take(100).toList();
          final sRows = await db
              .from('salary_structures')
              .select('employee_id,basic,hra,allowances')
              .inFilter('employee_id', batch);
          for (final r in sRows) {
            structures['${r['employee_id']}'] = Map<String, dynamic>.from(r);
          }
        }
      } catch (_) {}
    }(),
    () async {
      try {
        for (var i = 0; i < ids.length; i += 100) {
          final batch = ids.skip(i).take(100).toList();
          final vRows = await db
              .from('salary_structure_versions')
              .select('employee_id,effective_from,basic,hra,allowances')
              .inFilter('employee_id', batch)
              .order('effective_from', ascending: true);
          for (final r in vRows) {
            versionsByEmp
                .putIfAbsent('${r['employee_id']}', () => [])
                .add(Map<String, dynamic>.from(r));
          }
        }
      } catch (_) {}
    }(),
    () async {
      try {
        for (var i = 0; i < ids.length; i += 100) {
          final batch = ids.skip(i).take(100).toList();
          final dRows = await db
              .from('employee_daily_wage')
              .select('employee_id,daily_rate')
              .inFilter('employee_id', batch);
          for (final r in dRows) {
            final rate = _num(r['daily_rate']);
            if (rate > 0) dailyRates['${r['employee_id']}'] = rate;
          }
        }
      } catch (_) {}
    }(),
    if (includeLopDays)
      () async {
        try {
          final result = await db.rpc(
            'payroll_paid_day_preview',
            params: {'p_month': monthKey},
          );
          final calDays = smarthrDaysInMonthKey(monthKey);
          for (final r in (result as List)) {
            if (r is! Map) continue;
            final eid = r['employee_id']?.toString();
            final payable = double.tryParse('${r['payable_days'] ?? ''}');
            if (eid != null && eid.isNotEmpty && payable != null) {
              payableByEmp[eid] = payable;
              final diff = (calDays - payable).clamp(0.0, 31.0);
              lopDaysByEmp[eid] = (diff - diff.roundToDouble()).abs() < 0.01
                  ? diff.round()
                  : double.parse(diff.toStringAsFixed(2));
            }
          }
        } catch (_) {}
      }(),
  ]);

  final parsedMonth = DateTime.tryParse(monthKey);
  final monthStart = parsedMonth == null
      ? null
      : DateTime(parsedMonth.year, parsedMonth.month, 1);
  final monthEnd = parsedMonth == null
      ? null
      : DateTime(parsedMonth.year, parsedMonth.month + 1, 0);

  return rows.map((row) {
    final copy = Map<String, dynamic>.from(row);
    final id = '${row['employee_id'] ?? ''}';
    if (dailyRates.containsKey(id)) {
      copy['daily_rate'] = dailyRates[id]!;
      copy['payable_days'] = payableByEmp[id];
      copy['fixed_basic'] = _num(row['basic']);
      copy['fixed_hra'] = 0.0;
      copy['fixed_allowances'] = 0.0;
      copy['lop_amount'] = 0.0;
      copy['lop_days'] = null;
      copy['is_daily_wage'] = true;
      return copy;
    }
    if (row['attendance_prorated'] == true && lopDaysByEmp.containsKey(id)) {
      copy['lop_days'] = lopDaysByEmp[id];
    } else {
      copy['lop_days'] = null;
    }

    double? fixedBasic;
    double? fixedHra;
    double? fixedAllowances;

    final empVersions = versionsByEmp[id];
    if (empVersions != null &&
        empVersions.isNotEmpty &&
        monthStart != null &&
        monthEnd != null) {
      double sumB = 0, sumH = 0, sumA = 0;
      var totalDays = 0;
      for (var idx = 0; idx < empVersions.length; idx++) {
        final v = empVersions[idx];
        final eff = DateTime.tryParse('${v['effective_from']}');
        if (eff == null) continue;
        final effDate = DateTime(eff.year, eff.month, eff.day);
        var endDate = monthEnd;
        if (idx + 1 < empVersions.length) {
          final nextEff =
              DateTime.tryParse('${empVersions[idx + 1]['effective_from']}');
          if (nextEff != null) {
            endDate = DateTime(nextEff.year, nextEff.month, nextEff.day)
                .subtract(const Duration(days: 1));
          }
        }
        final from = effDate.isAfter(monthStart) ? effDate : monthStart;
        final to = endDate.isBefore(monthEnd) ? endDate : monthEnd;
        if (!to.isBefore(from)) {
          final days = to.difference(from).inDays + 1;
          sumB += _num(v['basic']) * days;
          sumH += _num(v['hra']) * days;
          sumA += _num(v['allowances']) * days;
          totalDays += days;
        }
      }
      if (totalDays > 0) {
        fixedBasic = sumB / totalDays;
        fixedHra = sumH / totalDays;
        fixedAllowances = sumA / totalDays;
      }
    }

    final st = structures[id];
    if (fixedBasic == null && st != null) {
      fixedBasic = _num(st['basic']);
      fixedHra = _num(st['hra']);
      fixedAllowances = _num(st['allowances']);
    }

    final hasStructure = fixedBasic != null;
    final resolvedBasic = fixedBasic ?? _num(row['basic']);
    final resolvedHra = fixedHra ?? _num(row['hra']);
    final resolvedAllowances = fixedAllowances ?? _num(row['allowances']);

    var lopAmount = 0.0;
    if (hasStructure && row['attendance_prorated'] == true) {
      final fixedTotal = resolvedBasic + resolvedHra + resolvedAllowances;
      final earnedTotal =
          _num(row['basic']) + _num(row['hra']) + _num(row['allowances']);
      final diff = fixedTotal - earnedTotal;
      lopAmount =
          diff > 0.009 ? double.parse(diff.toStringAsFixed(2)) : 0.0;
    }

    copy['fixed_basic'] = resolvedBasic;
    copy['fixed_hra'] = resolvedHra;
    copy['fixed_allowances'] = resolvedAllowances;
    copy['lop_amount'] = lopAmount;
    copy['is_daily_wage'] = false;
    return copy;
  }).toList();
}

/// Builds a detailed SmartHr PDF salary payslip with itemized earnings,
/// itemized deductions, attendance summary, and monthly fixed/LOP context.
Future<Uint8List> buildSmartHrPayslipPdfBytes({
  required Map<String, dynamic> item,
  required String employeeName,
  required String employeeCode,
  required String payMonth,
  String statusLabel = 'Approved',
  bool? paymentConfirmed,
}) async {
  final pdf = pw.Document();
  final monthLabel = formatPayslipMonthLabel(payMonth);

  final earnedBasic = _num(item['basic']);
  final hra = _num(item['hra']);
  final allowances = _num(item['allowances']);
  final bonus = _num(item['bonus']);
  final incentive = _num(item['incentive']);
  final arrears = _num(item['arrears']);
  final overtimePay = _num(item['overtime_pay']);
  final gross = _num(item['gross']);
  final itemizedGross =
      earnedBasic + hra + allowances + bonus + incentive + arrears + overtimePay;
  final grossExtra = gross - itemizedGross;

  final earnings = <(String, double)>[
    ('Earned Basic', earnedBasic),
    ('HRA', hra),
    ('Allowances', allowances),
    ('Bonus', bonus),
    ('Incentive', incentive),
    ('Arrears', arrears),
    ('Overtime Pay', overtimePay),
    if (grossExtra > 0.009) ('Other Earnings', grossExtra),
  ];

  final pf = _num(item['pf_deduction']);
  final esi = _num(item['esi_deduction']);
  final pt = _num(item['pt_deduction']);
  final tds = _num(item['tds_deduction']);
  final advance = _num(item['advance_deduction']);
  final loan = _num(item['loan_deduction']);
  final otherDed = _num(item['other_deduction']);
  final totalDeductions = _num(item['deductions']);
  final itemizedDed = pf + esi + pt + tds + advance + loan + otherDed;
  final uncategorizedDed = totalDeductions - itemizedDed;

  final deductions = <(String, double)>[
    ('PF (Employee)', pf),
    ('ESI (Employee)', esi),
    ('Professional Tax', pt),
    ('TDS / Income Tax', tds),
    ('Advance Recovery', advance),
    ('Loan Recovery', loan),
    ('Other Deductions', otherDed),
    if (uncategorizedDed > 0.009) ('Additional Adjustments', uncategorizedDed),
  ];

  pw.Widget salaryTable(
    String heading,
    List<(String, double)> rows,
    String totalLabel,
    dynamic total,
  ) =>
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          SmartHrPdfStyle.section(heading),
          pw.SizedBox(height: 5),
          SmartHrPdfStyle.listTable(
            headers: const ['Particulars', 'Amount (INR)'],
            rows: [
              for (final e in rows) [e.$1, _amt(e.$2)],
              [totalLabel, _amt(total)],
            ],
            columnWidths: {
              0: const pw.FlexColumnWidth(3),
              1: const pw.FlexColumnWidth(2),
            },
          ),
        ],
      );

  final attended = item['attended_days'];
  final expected = item['expected_work_days'];
  final lopDays = item['lop_days'];
  final otMinutes = item['approved_overtime_minutes'] ?? 0;
  final lopAmount = _num(item['lop_amount']);

  pdf.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(28),
      footer: SmartHrPdfStyle.footer,
      build: (context) => [
        SmartHrPdfStyle.header('Salary Payslip', subtitle: monthLabel),
        pw.SizedBox(height: 16),
        SmartHrPdfStyle.section('Employee & Attendance Summary'),
        pw.SizedBox(height: 8),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(SmartHrPdfStyle.safe('Employee: $employeeName'),
                      style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10)),
                  pw.SizedBox(height: 4),
                  pw.Text(SmartHrPdfStyle.safe('Employee ID: $employeeCode'),
                      style: const pw.TextStyle(fontSize: 9.5)),
                  pw.SizedBox(height: 4),
                  pw.Text(
                    SmartHrPdfStyle.safe(
                      'Attended Days: ${attended ?? '-'} / ${expected ?? '-'}'
                      '${lopDays != null ? '  |  LOP Days: $lopDays' : ''}',
                    ),
                    style: const pw.TextStyle(fontSize: 9.5),
                  ),
                ],
              ),
            ),
            pw.SizedBox(width: 12),
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(SmartHrPdfStyle.safe('Payroll Month: $monthLabel'),
                      style: const pw.TextStyle(fontSize: 9.5)),
                  pw.SizedBox(height: 4),
                  pw.Text(
                    SmartHrPdfStyle.safe(
                      'Status: $statusLabel${paymentConfirmed == true ? ' (Paid)' : ''}',
                    ),
                    style: const pw.TextStyle(fontSize: 9.5),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Text('Approved OT: $otMinutes min', style: const pw.TextStyle(fontSize: 9.5)),
                ],
              ),
            ),
          ],
        ),
        if (item['fixed_basic'] != null) ...[
          pw.SizedBox(height: 8),
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: pw.BoxDecoration(
              color: const PdfColor.fromInt(0xFFF6F9FE),
              border: pw.Border.all(color: SmartHrPdfStyle.border, width: 0.6),
              borderRadius: pw.BorderRadius.circular(4),
            ),
            child: pw.Text(
              item['is_daily_wage'] == true
                  ? SmartHrPdfStyle.safe(
                      'Daily Wage Rate: INR ${_amt(item['daily_rate'])} / day'
                      '${item['payable_days'] != null ? '  |  Payable Days: ${_num(item['payable_days']) == _num(item['payable_days']).roundToDouble() ? _num(item['payable_days']).round() : _num(item['payable_days']).toStringAsFixed(1)}' : ''}'
                      '  |  Earned Daily Wages: INR ${_amt(item['fixed_basic'])}',
                    )
                  : 'Monthly Basic (Fixed): INR ${_amt(item['fixed_basic'])}'
                    '${_num(item['fixed_hra']) > 0 ? '  |  Fixed HRA: INR ${_amt(item['fixed_hra'])}' : ''}'
                    '${_num(item['fixed_allowances']) > 0 ? '  |  Fixed Allowances: INR ${_amt(item['fixed_allowances'])}' : ''}'
                    '${lopAmount > 0 ? '  |  Attendance LOP Cut: - INR ${_amt(lopAmount)}' : ''}',
              style: const pw.TextStyle(fontSize: 8.5),
            ),
          ),
        ],
        pw.SizedBox(height: 14),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: salaryTable(
                'Earnings',
                earnings,
                'Gross Earnings',
                item['gross'],
              ),
            ),
            pw.SizedBox(width: 12),
            pw.Expanded(
              child: salaryTable(
                'Deductions',
                deductions,
                'Total Deductions',
                item['deductions'],
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 16),
        SmartHrPdfStyle.amountBand(
          'Net Salary (Payable)',
          'INR ${_amt(item['net'])}',
        ),
        pw.SizedBox(height: 14),
        SmartHrPdfStyle.section('Notes'),
        pw.SizedBox(height: 6),
        if (lopAmount > 0)
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 3),
            child: pw.Text(
              'Attendance LOP Cut (INR ${_amt(lopAmount)}) is already prorated from monthly fixed salary to compute Earned Earnings.',
              style: const pw.TextStyle(fontSize: 8.5),
            ),
          ),
        pw.Text(
          'Generated from approved payroll records. All amounts are in Indian Rupees.',
          style: const pw.TextStyle(fontSize: 8.5),
        ),
        pw.SizedBox(height: 3),
        pw.Text(
          'This document is not proof of bank transfer.',
          style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey700),
        ),
      ],
    ),
  );

  return pdf.save();
}
