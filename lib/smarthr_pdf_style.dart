import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Shared SmartHr PDF branding. Pure presentation; no payroll or database logic.
class SmartHrPdfStyle {
  static const navy = PdfColor.fromInt(0xFF092766);
  static const blue = PdfColor.fromInt(0xFF075BE8);
  static const pale = PdfColor.fromInt(0xFFEAF3FF);
  static const border = PdfColor.fromInt(0xFFDCE6F3);
  static const ink = PdfColor.fromInt(0xFF14284A);
  /// Normalizes common Unicode punctuation and currency symbols into
  /// printable ASCII so PDF Type1 Helvetica never renders missing-glyph boxes.
  static String safe(Object? value) {
    final text = (value ?? '').toString();
    if (text.isEmpty) return '';
    return text
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll('\u2013', '-')
        .replaceAll('\u2014', '-')
        .replaceAll('\u2212', '-')
        .replaceAll('\u2010', '-')
        .replaceAll('\u2011', '-')
        .replaceAll(' \u2022 ', ' - ')
        .replaceAll(' \u00B7 ', ' - ')
        .replaceAll('\u2022', '*')
        .replaceAll('\u00B7', '-')
        .replaceAll('\u2192', '->')
        .replaceAll('\u2190', '<-')
        .replaceAll('\u20B9 ', 'INR ')
        .replaceAll('\u20B9', 'INR ')
        .replaceAll('\u2026', '...')
        .replaceAll('\u2018', "'")
        .replaceAll('\u2019', "'")
        .replaceAll('\u201C', '"')
        .replaceAll('\u201D', '"')
        .replaceAll('\u00A0', ' ')
        .replaceAll('\u2007', ' ')
        .replaceAll('\u202F', ' ')
        .replaceAll('\u200B', '')
        .replaceAll('\uFEFF', '')
        .replaceAll(RegExp(r'[^\x0A\x20-\x7E]'), ' ');
  }

  static pw.Widget header(String title, {String? subtitle}) => pw.Container(
    padding: const pw.EdgeInsets.symmetric(vertical: 13, horizontal: 15),
    decoration: pw.BoxDecoration(color: pale, borderRadius: pw.BorderRadius.circular(9)),
    child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
      pw.Container(width: 6, height: 42, decoration: pw.BoxDecoration(color: blue, borderRadius: pw.BorderRadius.circular(3))),
      pw.SizedBox(width: 12),
      pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text('SmartHr', style: pw.TextStyle(color: navy, fontWeight: pw.FontWeight.bold, fontSize: 19)),
        pw.Text('Attendance & Payroll', style: const pw.TextStyle(color: ink, fontSize: 8)),
      ]),
      pw.Spacer(),
      pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
        pw.Text(safe(title), style: pw.TextStyle(color: navy, fontWeight: pw.FontWeight.bold, fontSize: 16)),
        if (subtitle != null) pw.Text(safe(subtitle), style: const pw.TextStyle(color: ink, fontSize: 9)),
      ]),
    ]),
  );
  static pw.Widget section(String title) => pw.Container(
    width: double.infinity, padding: const pw.EdgeInsets.all(8),
    decoration: pw.BoxDecoration(color: pale, borderRadius: pw.BorderRadius.circular(5)),
    child: pw.Text(safe(title), style: pw.TextStyle(color: navy, fontWeight: pw.FontWeight.bold, fontSize: 11)),
  );
  static pw.Widget footer(pw.Context context) => pw.Column(children: [
    pw.Divider(color: PdfColors.blueGrey200),
    pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
      pw.Text('SmartHr | System-generated document', style: const pw.TextStyle(color: PdfColors.grey700, fontSize: 8)),
      pw.Text('Page ${context.pageNumber} of ${context.pagesCount}', style: const pw.TextStyle(color: PdfColors.grey700, fontSize: 8)),
    ]),
  ]);
  /// Consistent list-style table for employee, attendance and payroll exports.
  /// Data is kept as supplied; this helper only changes presentation.
  static pw.Widget listTable({
    required List<String> headers,
    required List<List<String>> rows,
    Map<int, pw.TableColumnWidth>? columnWidths,
  }) => pw.TableHelper.fromTextArray(
    headers: headers.map(safe).toList(),
    data: rows.map((row) => row.map(safe).toList()).toList(),
    headerDecoration: const pw.BoxDecoration(color: pale),
    headerStyle: pw.TextStyle(color: navy, fontWeight: pw.FontWeight.bold, fontSize: 9),
    cellStyle: const pw.TextStyle(color: ink, fontSize: 8),
    cellPadding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    oddRowDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF6F9FE)),
    border: pw.TableBorder(
      horizontalInside: const pw.BorderSide(color: border, width: 0.5),
      bottom: const pw.BorderSide(color: border, width: 0.8),
      top: const pw.BorderSide(color: border, width: 0.8),
    ),
    columnWidths: columnWidths,
  );
  static pw.Widget amountBand(String label, String amount) => pw.Container(
    padding: const pw.EdgeInsets.all(15),
    decoration: pw.BoxDecoration(color: navy, borderRadius: pw.BorderRadius.circular(8)),
    child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
      pw.Text(safe(label), style: pw.TextStyle(color: PdfColors.white, fontWeight: pw.FontWeight.bold, fontSize: 14)),
      pw.Text(safe(amount), style: pw.TextStyle(color: PdfColors.white, fontWeight: pw.FontWeight.bold, fontSize: 19)),
    ]),
  );
}
