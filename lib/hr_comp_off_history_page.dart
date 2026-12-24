import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'smarthr_error_messages.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:excel/excel.dart' as xl;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'csv_export.dart';
import 'xlsx_export.dart';
import 'smarthr_excel_style.dart';
import 'smarthr_pdf_style.dart';
import 'smarthr_theme.dart';

class HrCompOffHistoryPage extends StatefulWidget {
  final String? initialEmployeeId;
  const HrCompOffHistoryPage({super.key, this.initialEmployeeId});
  @override
  State<HrCompOffHistoryPage> createState() => _HrCompOffHistoryPageState();
}

class _HrCompOffHistoryPageState extends State<HrCompOffHistoryPage> {
  final client = Supabase.instance.client;
  List<Map<String, dynamic>> employees = [];
  List<Map<String, dynamic>> rows = [];
  String employeeId = 'all';
  DateTimeRange? range;
  bool loading = false, exporting = false;
  int _loadSeq = 0;
  String? error;

  @override
  void initState() {
    super.initState();
    employeeId = widget.initialEmployeeId ?? 'all';
    load();
  }

  String dateKey(DateTime d) =>
      '${d.year.toString().padLeft(4,'0')}-${d.month.toString().padLeft(2,'0')}-${d.day.toString().padLeft(2,'0')}';

  Future<void> load() async {
    final seq = ++_loadSeq;
    setState(() { loading = true; error = null; });
    try {
      final empFuture = () async {
        final list = <Map<String, dynamic>>[];
        for (var offset = 0; ; offset += 500) {
          final batch = await client
              .from('profiles')
              .select('id,full_name')
              .order('full_name')
              .range(offset, offset + 499);
          list.addAll(List<Map<String, dynamic>>.from(batch));
          if (batch.length < 500) break;
        }
        return list;
      }();
      final results = await Future.wait<dynamic>([
        empFuture,
        client.rpc('smarthr_comp_off_ledger', params: {
          'p_start_date': range == null ? null : dateKey(range!.start),
          'p_end_date': range == null ? null : dateKey(range!.end),
          'p_employee_id': employeeId == 'all' ? null : employeeId,
        }),
      ]);
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        employees = results[0] as List<Map<String, dynamic>>;
        rows = List<Map<String, dynamic>>.from(results[1] as List);
      });
    } catch (e) {
      if (mounted && seq == _loadSeq) setState(() => error = smartHrErrorMessage(e));
    } finally {
      if (mounted && seq == _loadSeq) setState(() => loading = false);
    }
  }

  double _days(Map<String, dynamic> r) => (num.tryParse('${r['days'] ?? 0}') ?? 0).toDouble();
  double get totalCredits => rows.where((r) => _days(r) > 0).fold<double>(0, (v, r) => v + _days(r));
  double get totalUsed => rows.where((r) => r['event_type'] == 'Used').fold<double>(0, (v, r) => v + _days(r).abs());
  double get netMovement => rows.fold<double>(0, (v, r) => v + _days(r));

  String _csvCell(Object? v) {
    var s = (v ?? '').toString();
    final trimmed = s.trimLeft();
    if (trimmed.isNotEmpty && RegExp(r'^[=+@\-\t\r]').hasMatch(trimmed)) {
      s = "'$s";
    }
    return '"${s.replaceAll('"', '""')}"';
  }
  List<String> get _headers => ['Employee','Event','Days','Date','Reason','Recorded By','Timestamp'];
  List<List<String>> get _exportRows => rows.map((r) => [
    '${r['employee_name'] ?? ''}', '${r['event_type'] ?? ''}',
    _days(r).toStringAsFixed(2), '${r['event_date'] ?? ''}',
    '${r['reason'] ?? ''}', '${r['actor_name'] ?? ''}', '${r['created_at'] ?? ''}',
  ]).toList();

  Future<void> exportCsv() async {
    final content = '\uFEFF${[_headers, ..._exportRows].map((r) => r.map(_csvCell).join(',')).join('\r\n')}';
    await saveCsv(Uint8List.fromList(utf8.encode(content)), 'SmartHr_CompOff_History.csv');
  }

  Future<void> exportXlsx() async {
    final book = xl.Excel.createExcel();
    final sheet = book['Comp Off History'];
    book.delete('Sheet1');
    sheet.appendRow(_headers.map((v) => xl.TextCellValue(v)).toList());
    for (final r in rows) {
      sheet.appendRow([
        xl.TextCellValue('${r['employee_name'] ?? ''}'),
        xl.TextCellValue('${r['event_type'] ?? ''}'),
        xl.DoubleCellValue(_days(r)),
        xl.TextCellValue('${r['event_date'] ?? ''}'),
        xl.TextCellValue('${r['reason'] ?? ''}'),
        xl.TextCellValue('${r['actor_name'] ?? ''}'),
        xl.TextCellValue('${r['created_at'] ?? ''}'),
      ]);
    }
    SmartHrExcelStyle.apply(sheet, columns: _headers.length, rows: rows.length + 1);
    final bytes = book.encode();
    if (bytes != null) await saveXlsx(Uint8List.fromList(bytes), 'SmartHr_CompOff_History.xlsx');
  }

  Future<void> exportPdf() async {
    final doc = pw.Document();
    doc.addPage(pw.MultiPage(
      maxPages: 200,
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(24),
      header: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text('SmartHr', style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold)),
        pw.Text('Comp Off History & HR Report'),
        pw.SizedBox(height: 12),
      ]),
      build: (_) => [
        pw.Text('Credits: ${totalCredits.toStringAsFixed(2)} days   Used: ${totalUsed.toStringAsFixed(2)} days   Net movement: ${netMovement.toStringAsFixed(2)} days'),
        pw.SizedBox(height: 12),
        pw.TableHelper.fromTextArray(
          headers: _headers.map(SmartHrPdfStyle.safe).toList(),
          data: _exportRows
              .map((row) => row.map(SmartHrPdfStyle.safe).toList())
              .toList(),
          headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 8),
          cellStyle: const pw.TextStyle(fontSize: 7),
          cellPadding: const pw.EdgeInsets.all(5),
        ),
      ],
    ));
    await Printing.sharePdf(bytes: await doc.save(), filename: 'SmartHr_CompOff_History.pdf');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Comp Off History & Reports'), actions: [
        IconButton(tooltip: 'Refresh', onPressed: loading ? null : load, icon: const Icon(Icons.refresh)),
      ]),
      body: RefreshIndicator(onRefresh: load, child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SmartHrSectionHeader(
            title: 'Comp Off History & Reports',
            subtitle: 'Audit OT credits, manual adjustments and Comp Off leave usage',
            icon: Icons.history_rounded,
          ),
          const SizedBox(height: 12),
          Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Report filters', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                key: ValueKey('compoff-emp-$employeeId-${employees.length}'),
                initialValue: employees.any((e) => e['id'].toString() == employeeId) ? employeeId : 'all',
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Employee', border: OutlineInputBorder()),
                items: [
                  const DropdownMenuItem(value: 'all', child: Text('All employees', maxLines: 1, overflow: TextOverflow.ellipsis)),
                  ...employees.map((e) => DropdownMenuItem(
                    value: e['id'].toString(),
                    child: Text((e['full_name'] ?? 'Unnamed employee').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
                  )),
                ],
                onChanged: (v) { setState(() => employeeId = v ?? 'all'); load(); },
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () async {
                  final now = DateTime.now();
                  final picked = await showDateRangePicker(
                    context: context,
                    firstDate: DateTime(2000), lastDate: DateTime(now.year + 5),
                    initialDateRange: range ?? DateTimeRange(
                      start: DateTime(now.year, now.month, 1), end: now),
                  );
                  if (picked != null && mounted) { setState(() => range = picked); load(); }
                },
                icon: const Icon(Icons.date_range), label: Text(range == null
                  ? 'All dates' : '${dateKey(range!.start)} – ${dateKey(range!.end)}'),
              ),
              if (range != null) TextButton(
                onPressed: () { setState(() => range = null); load(); },
                child: const Text('Clear date filter')),
              FilledButton(onPressed: loading ? null : load, child: const Text('Apply filters')),
            ],
          ))),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: _metric('Credits', totalCredits, Icons.add_circle_outline)),
            const SizedBox(width: 8),
            Expanded(child: _metric('Used', totalUsed, Icons.remove_circle_outline)),
            const SizedBox(width: 8),
            Expanded(child: _metric('Net', netMovement, Icons.account_balance_wallet_outlined)),
          ]),
          const SizedBox(height: 14),
          Row(children: [
            const Expanded(child: Text('Ledger entries', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
            PopupMenuButton<String>(
              tooltip: 'Export report',
              onSelected: (v) async {
                if (exporting) return;
                setState(() => exporting = true);
                try {
                  if (v == 'csv') await exportCsv();
                  if (v == 'xlsx') await exportXlsx();
                  if (v == 'pdf') await exportPdf();
                } catch (e) { if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Export failed: ${smartHrErrorMessage(e)}'))); }
                finally { if (mounted) setState(() => exporting = false); }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'pdf', child: Text('Export PDF')),
                PopupMenuItem(value: 'csv', child: Text('Export CSV')),
                PopupMenuItem(value: 'xlsx', child: Text('Export Excel')),
              ],
              child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.file_download_outlined)),
            ),
          ]),
          if (exporting) const LinearProgressIndicator(),
          if (loading) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
          if (error != null) Padding(padding: const EdgeInsets.all(12), child: Text(error!, style: const TextStyle(color: Colors.red))),
        const SizedBox(height: 14),
        if (!loading && rows.isEmpty)
          const Card(child: Padding(padding: EdgeInsets.all(24), child: Center(child: Text('No Comp Off ledger entries found for the selected filters.')))),
          ...rows.map((r) {
            final days = _days(r);
            final positive = days >= 0;
            final color = positive ? Colors.green : Colors.red;
            return Card(margin: const EdgeInsets.only(bottom: 8), child: ListTile(
              leading: CircleAvatar(backgroundColor: color.withValues(alpha: .12),
                child: Icon(positive ? Icons.add : Icons.remove, color: color)),
              title: Text('${r['employee_name']} · ${r['event_type']}',
                style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${r['event_date']}  •  ${r['reason']}\nBy ${r['actor_name']}',
                maxLines: 3, overflow: TextOverflow.ellipsis),
              isThreeLine: true,
              trailing: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.11),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: color.withValues(alpha: 0.3)),
                ),
                child: Text('${days > 0 ? '+' : ''}${days.toStringAsFixed(2)} d',
                  style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12)),
              ),
            ));
          }),
          const SizedBox(height: 20),
          const Center(child: Text('Developed by Vignesh', style: TextStyle(fontSize: 11, color: Colors.grey))),
        ],
      )),
    );
  }

  Widget _metric(String label, double value, IconData icon) => Card(
    child: Padding(padding: const EdgeInsets.all(10), child: Column(children: [
      Icon(icon, size: 20), const SizedBox(height: 5),
      Text(value.toStringAsFixed(2), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
      Text(label, style: const TextStyle(fontSize: 11)),
    ])),
  );
}
