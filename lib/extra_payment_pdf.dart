import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'smarthr_pdf_style.dart';

Future<void> shareExtraPaymentPdf(Map<String, dynamic> r) async {
  final db = Supabase.instance.client;
  final id = r['employee_id'].toString();
  final profile = await db.from('profiles').select('full_name').eq('id', id).maybeSingle();
  final record = await db.from('employee_records').select('employee_code').eq('user_id',id).maybeSingle();
  final employeeCode = record?['employee_code']?.toString() ?? 'Not assigned';
  final name = profile?['full_name']?.toString() ?? 'Employee';
  final kind = (r['kind']?.toString() ?? 'Extra Payment').trim();
  final amount = (num.tryParse('${r['amount']}') ?? 0).toStringAsFixed(2);
  final period = r['period']?.toString() ?? 'Not available';
  final paid = DateTime.tryParse('${r['paid_at']}')?.toLocal();
  final date = paid == null ? 'Not available' : '${paid.day}/${paid.month}/${paid.year}';
  final doc = pw.Document();
  pw.Widget paymentTable(String heading, List<(String,String)> entries,
      String totalLabel, String total) => pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      SmartHrPdfStyle.section(heading),
      pw.SizedBox(height: 5),
      SmartHrPdfStyle.listTable(
        headers: const ['Particulars', 'Amount (INR)'],
        rows: [for (final entry in entries) [entry.$1, entry.$2], [totalLabel, total]],
        columnWidths: {0: const pw.FlexColumnWidth(3), 1: const pw.FlexColumnWidth(2)},
      ),
    ]);
  doc.addPage(pw.MultiPage(pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(30), footer: SmartHrPdfStyle.footer,
    build: (_) => [
      SmartHrPdfStyle.header('$kind Payslip', subtitle: period),
      pw.SizedBox(height:20),
      SmartHrPdfStyle.section('Employee Details'),
      pw.SizedBox(height:9),
      pw.Row(children:[
        pw.Expanded(child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,
          children:[pw.Text(SmartHrPdfStyle.safe('Employee: $name')),pw.SizedBox(height:5),
            pw.Text(SmartHrPdfStyle.safe('Employee ID: $employeeCode'))])),
        pw.Expanded(child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,
          children:[pw.Text(SmartHrPdfStyle.safe('Payroll month: $period')),pw.SizedBox(height:5),
            pw.Text(SmartHrPdfStyle.safe('Payment status: ${r['status']}'))])),
      ]),
      pw.SizedBox(height:20),
      pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
        pw.Expanded(child:paymentTable('Earnings',[(kind,amount)],
          'Gross Earnings',amount)),
        pw.SizedBox(width:12),
        pw.Expanded(child:paymentTable('Deductions',[],
          'Total Deductions','0.00')),
      ]),
      pw.SizedBox(height:20),
      SmartHrPdfStyle.amountBand('Net $kind (Paid)', 'INR $amount'),
      pw.SizedBox(height:18),
      SmartHrPdfStyle.section('Payment Details'),
      pw.SizedBox(height:8),
      SmartHrPdfStyle.listTable(
        headers: const ['Field', 'Details'],
        rows: [
          ['Payment type', kind],
          ['Payment period', period],
          ['Payment date', date],
          ['Payment mode', r['mode']?.toString() ?? 'Not available'],
          ['Payment reference', r['payment_reference']?.toString() ?? 'Not available'],
        ],
        columnWidths: {0: const pw.FlexColumnWidth(2), 1: const pw.FlexColumnWidth(3)},
      ),
      pw.SizedBox(height:14),
      SmartHrPdfStyle.section('Notes'),pw.SizedBox(height:8),
      if ('${r['reason']??''}'.trim().isNotEmpty) ...[
        pw.SizedBox(height:4),pw.Text(SmartHrPdfStyle.safe('Remarks: ${r['reason']}'),
          style:const pw.TextStyle(fontSize:9))],
      pw.SizedBox(height:4),
      pw.Text('This document is not proof of bank transfer.',
        style:const pw.TextStyle(fontSize:9,color:PdfColors.grey700)),
    ]));
  final safeKind = kind.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');
  final safePeriod = period.replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_');
  await Printing.sharePdf(bytes: await doc.save(),
    filename: 'smarthr_${safeKind}_${safePeriod}_${r['id']}.pdf');
}
