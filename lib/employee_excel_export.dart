import 'dart:typed_data';

import 'package:excel/excel.dart' as xl;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'smarthr_dialog_utils.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_excel_style.dart';
import 'smarthr_theme.dart';
import 'xlsx_export.dart' as xlsx_export;

class _EmployeeExportField {
  final String key;
  final String label;
  final String group;

  const _EmployeeExportField(this.key, this.label, this.group);
}

const _allExportFields = <_EmployeeExportField>[
  _EmployeeExportField('employee_code', 'Employee ID', 'Identity & Work'),
  _EmployeeExportField('full_name', 'Full Name', 'Identity & Work'),
  _EmployeeExportField('email', 'Email Address', 'Identity & Work'),
  _EmployeeExportField('role', 'Account Role', 'Identity & Work'),
  _EmployeeExportField('status', 'Account Status', 'Identity & Work'),
  _EmployeeExportField('employment_status', 'Employment Status', 'Identity & Work'),
  _EmployeeExportField('branch', 'Branch', 'Identity & Work'),
  _EmployeeExportField('department', 'Department', 'Identity & Work'),
  _EmployeeExportField('designation', 'Designation', 'Identity & Work'),
  _EmployeeExportField('joining_date', 'Joining Date', 'Personal & Contact'),
  _EmployeeExportField('date_of_birth', 'Date of Birth', 'Personal & Contact'),
  _EmployeeExportField('phone', 'Mobile / Phone', 'Personal & Contact'),
  _EmployeeExportField('address', 'Address', 'Personal & Contact'),
  _EmployeeExportField('weekly_off', 'Weekly Off Days', 'Personal & Contact'),
  _EmployeeExportField('aadhaar', 'Aadhaar Number', 'KYC & Statutory'),
  _EmployeeExportField('pan', 'PAN Number', 'KYC & Statutory'),
  _EmployeeExportField('pf_number', 'PF / UAN Number', 'KYC & Statutory'),
  _EmployeeExportField('esi_number', 'ESI Number', 'KYC & Statutory'),
  _EmployeeExportField('insurance_number', 'Insurance Number', 'KYC & Statutory'),
  _EmployeeExportField('bank_name', 'Bank Name', 'Bank Details'),
  _EmployeeExportField('bank_holder', 'Bank Account Holder', 'Bank Details'),
  _EmployeeExportField('bank_account', 'Bank Account Number', 'Bank Details'),
  _EmployeeExportField('bank_ifsc', 'IFSC Code', 'Bank Details'),
  _EmployeeExportField('bank_branch', 'Bank Branch', 'Bank Details'),
];

Future<void> showEmployeeFullExcelExportDialog({
  required BuildContext context,
  required SupabaseClient client,
  required List<Map<String, dynamic>> allPeople,
  required List<Map<String, dynamic>> filteredPeople,
  required List<Map<String, dynamic>> branches,
  required List<Map<String, dynamic>> departments,
  required List<Map<String, dynamic>> designations,
}) async {
  if (allPeople.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('No employees available to export.')),
    );
    return;
  }

  final selectedKeys = <String>{for (final f in _allExportFields) f.key};
  bool useFilteredOnly = filteredPeople.length != allPeople.length;
  bool exporting = false;
  String? dialogError;

  String unitName(List<Map<String, dynamic>> units, Object? id) {
    if (id == null) return '—';
    for (final u in units) {
      if ('${u['id']}' == '$id') return '${u['name'] ?? '—'}';
    }
    return '—';
  }

  String weekdaysLabel(dynamic raw) {
    if (raw is! List || raw.isEmpty) return 'None';
    const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return raw
        .whereType<num>()
        .map((n) => n.toInt())
        .where((d) => d >= 1 && d <= 7)
        .map((d) => names[d - 1])
        .join(', ');
  }

  await showDialog<void>(
    context: context,
    barrierDismissible: !exporting,
    builder: (ctx) => StatefulBuilder(
      builder: (context, setD) {
        final targetPeople = useFilteredOnly ? filteredPeople : allPeople;
        return AlertDialog(
          title: const SmartHrDialogHeader(
            icon: Icons.grid_on_rounded,
            title: 'Export Employee Excel Sheet',
            subtitle: 'Select columns & full employee details to include in .xlsx',
          ),
          content: SmartHrDialogWidth(
            maxWidth: 620,
            child: SizedBox(
              height: 460,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SmartHrSingleRowSegmentBar<bool>(
                    selected: useFilteredOnly,
                    enabled: !exporting,
                    onSelected: (v) => setD(() => useFilteredOnly = v),
                    options: [
                      SmartHrSegmentOption(
                        value: false,
                        label: 'All Employees (${allPeople.length})',
                      ),
                      SmartHrSegmentOption(
                        value: true,
                        label: 'Filtered (${filteredPeople.length})',
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      ActionChip(
                        label: const Text('Select All'),
                        onPressed: exporting
                            ? null
                            : () => setD(
                                  () => selectedKeys.addAll(
                                    _allExportFields.map((e) => e.key),
                                  ),
                                ),
                      ),
                      ActionChip(
                        label: const Text('Deselect All'),
                        onPressed: exporting ? null : () => setD(selectedKeys.clear),
                      ),
                      ActionChip(
                        label: const Text('ID + Name + KYC + Bank'),
                        onPressed: exporting
                            ? null
                            : () => setD(() {
                                  selectedKeys
                                    ..clear()
                                    ..addAll(const [
                                      'employee_code',
                                      'full_name',
                                      'email',
                                      'phone',
                                      'aadhaar',
                                      'pan',
                                      'pf_number',
                                      'esi_number',
                                      'bank_name',
                                      'bank_holder',
                                      'bank_account',
                                      'bank_ifsc',
                                      'bank_branch',
                                    ]);
                                }),
                      ),
                    ],
                  ),
                  if (exporting) ...[
                    const SizedBox(height: 8),
                    const LinearProgressIndicator(),
                  ],
                  if (dialogError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      dialogError!,
                      style: const TextStyle(color: Colors.redAccent, fontSize: 12.5),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final group in const [
                            'Identity & Work',
                            'Personal & Contact',
                            'KYC & Statutory',
                            'Bank Details',
                          ]) ...[
                            Padding(
                              padding: const EdgeInsets.only(top: 10, bottom: 4),
                              child: Text(
                                group.toUpperCase(),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: SmartHrTheme.mutedInk(context),
                                ),
                              ),
                            ),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final f in _allExportFields.where((x) => x.group == group))
                                  FilterChip(
                                    label: Text(f.label),
                                    selected: selectedKeys.contains(f.key),
                                    onSelected: exporting
                                        ? null
                                        : (v) => setD(() {
                                              if (v) {
                                                selectedKeys.add(f.key);
                                              } else {
                                                selectedKeys.remove(f.key);
                                              }
                                            }),
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: exporting ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: exporting || selectedKeys.isEmpty || targetPeople.isEmpty
                  ? null
                  : () async {
                      setD(() {
                        exporting = true;
                        dialogError = null;
                      });
                      try {
                        final ids = targetPeople.map((p) => '${p['id']}').toList();

                        final needsPrivate = selectedKeys.any(const {
                          'aadhaar',
                          'pan',
                          'pf_number',
                          'esi_number',
                          'insurance_number',
                          'bank_name',
                          'bank_holder',
                          'bank_account',
                          'bank_ifsc',
                          'bank_branch',
                        }.contains);

                        final privateByUid = <String, Map<String, dynamic>>{};
                        final emailByUid = <String, String>{};
                        final weeklyByUid = <String, String>{};
                        bool partialWarning = false;

                        if (needsPrivate) {
                          try {
                            for (var off = 0; off < ids.length; off += 200) {
                              final chunk = ids.sublist(
                                off,
                                off + 200 > ids.length ? ids.length : off + 200,
                              );
                              final pvtRows = await client
                                  .from('employee_self_service_details')
                                  .select(
                                    'user_id,aadhaar,pan,pf_number,esi_number,insurance_number,bank_name,bank_holder,bank_account,bank_ifsc,bank_branch',
                                  )
                                  .inFilter('user_id', chunk);
                              for (final r in List<Map<String, dynamic>>.from(pvtRows)) {
                                privateByUid['${r['user_id']}'] = r;
                              }
                            }
                          } catch (_) {
                            partialWarning = true;
                          }
                        }

                        if (selectedKeys.contains('email')) {
                          try {
                            final emailRows = await client.rpc('hr_list_employee_emails');
                            for (final r in List<Map<String, dynamic>>.from(emailRows as List)) {
                              emailByUid['${r['user_id']}'] = '${r['email'] ?? ''}';
                            }
                          } catch (_) {
                            partialWarning = true;
                          }
                        }

                        if (selectedKeys.contains('weekly_off')) {
                          try {
                            for (var off = 0; off < ids.length; off += 200) {
                              final chunk = ids.sublist(
                                off,
                                off + 200 > ids.length ? ids.length : off + 200,
                              );
                              final wRows = await client
                                  .from('employee_weekly_off')
                                  .select('employee_id,weekdays')
                                  .inFilter('employee_id', chunk);
                              for (final r in List<Map<String, dynamic>>.from(wRows)) {
                                weeklyByUid['${r['employee_id']}'] =
                                    weekdaysLabel(r['weekdays']);
                              }
                            }
                          } catch (_) {}
                        }

                        final cols = _allExportFields
                            .where((f) => selectedKeys.contains(f.key))
                            .toList();

                        final book = xl.Excel.createExcel();
                        final sheet = book['Employees Full Details'];
                        book.delete('Sheet1');
                        sheet.appendRow(
                          cols.map((c) => xl.TextCellValue(c.label)).toList(),
                        );

                        String strVal(Object? v) {
                          final s = '${v ?? ''}'.trim();
                          return s.isEmpty ? '—' : s;
                        }

                        for (final p in targetPeople) {
                          final uid = '${p['id']}';
                          final rec = p['employee_records'] is Map
                              ? p['employee_records'] as Map
                              : const <String, dynamic>{};
                          final pvt = privateByUid[uid] ?? const <String, dynamic>{};
                          final rowValues = <String>[
                            for (final c in cols)
                              switch (c.key) {
                                'employee_code' => strVal(rec['employee_code']),
                                'full_name' => strVal(p['full_name']),
                                'email' => strVal(emailByUid[uid]),
                                'role' => strVal(p['role']),
                                'status' => strVal(p['status']),
                                'employment_status' => strVal(rec['employment_status']),
                                'branch' => unitName(branches, rec['branch_id']),
                                'department' => unitName(departments, rec['department_id']),
                                'designation' => unitName(designations, rec['designation_id']),
                                'joining_date' => strVal(rec['joining_date']),
                                'date_of_birth' => strVal(rec['date_of_birth']),
                                'phone' => strVal(rec['phone']),
                                'address' => strVal(rec['address']),
                                'weekly_off' => weeklyByUid[uid] ?? 'None',
                                'aadhaar' => strVal(pvt['aadhaar']),
                                'pan' => strVal(pvt['pan']),
                                'pf_number' => strVal(pvt['pf_number']),
                                'esi_number' => strVal(pvt['esi_number']),
                                'insurance_number' => strVal(pvt['insurance_number']),
                                'bank_name' => strVal(pvt['bank_name']),
                                'bank_holder' => strVal(pvt['bank_holder']),
                                'bank_account' => strVal(pvt['bank_account']),
                                'bank_ifsc' => strVal(pvt['bank_ifsc']),
                                'bank_branch' => strVal(pvt['bank_branch']),
                                _ => '—',
                              },
                          ];
                          sheet.appendRow(
                            rowValues.map((v) => xl.TextCellValue(v)).toList(),
                          );
                        }

                        SmartHrExcelStyle.apply(
                          sheet,
                          columns: cols.length,
                          rows: targetPeople.length + 1,
                        );
                        final bytes = book.encode();
                        if (bytes == null) {
                          throw StateError('Excel workbook encoding failed.');
                        }
                        final stamp = DateTime.now().toIso8601String().substring(0, 10);
                        await xlsx_export.saveXlsx(
                          Uint8List.fromList(bytes),
                          'smarthr_employees_full_$stamp.xlsx',
                        );
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                partialWarning
                                    ? 'Exported ${targetPeople.length} employees. Run PHASE131 SQL in Supabase to include KYC/Bank/Email columns.'
                                    : 'Exported ${targetPeople.length} employees (${cols.length} columns) to Excel.',
                              ),
                            ),
                          );
                        }
                      } catch (e) {
                        if (ctx.mounted) {
                          setD(() {
                            exporting = false;
                            dialogError = smartHrErrorMessage(e);
                          });
                        }
                      }
                    },
              icon: const Icon(Icons.download_rounded, size: 18),
              label: Text(
                exporting
                    ? 'Exporting...'
                    : 'Download .xlsx (${selectedKeys.length} cols)',
              ),
            ),
          ],
        );
      },
    ),
  );
}
