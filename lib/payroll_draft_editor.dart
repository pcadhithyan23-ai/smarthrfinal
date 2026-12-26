import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'smarthr_dialog_utils.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_theme.dart';

Future<bool> showPayrollDraftEditDialog({
  required BuildContext context,
  required SupabaseClient db,
  required Map<String, dynamic> item,
  required String employeeName,
  required String employeeCode,
}) async {
  double numVal(Object? v) => double.tryParse('${v ?? 0}') ?? 0.0;
  String initStr(Object? v) {
    final d = numVal(v);
    return d == d.roundToDouble() ? d.toStringAsFixed(0) : d.toStringAsFixed(2);
  }

  final basicCtrl = TextEditingController(text: initStr(item['basic']));
  final hraCtrl = TextEditingController(text: initStr(item['hra']));
  final allowCtrl = TextEditingController(text: initStr(item['allowances']));
  final bonusCtrl = TextEditingController(text: initStr(item['bonus']));
  final incCtrl = TextEditingController(text: initStr(item['incentive']));
  final arrCtrl = TextEditingController(text: initStr(item['arrears']));
  final otCtrl = TextEditingController(text: initStr(item['overtime_pay']));

  final pfCtrl = TextEditingController(text: initStr(item['pf_deduction']));
  final esiCtrl = TextEditingController(text: initStr(item['esi_deduction']));
  final ptCtrl = TextEditingController(text: initStr(item['pt_deduction']));
  final tdsCtrl = TextEditingController(text: initStr(item['tds_deduction']));
  final otherCtrl = TextEditingController(text: initStr(item['other_deduction']));
  final reasonCtrl = TextEditingController();

  final fixedAdvance = numVal(item['advance_deduction']);
  final fixedLoan = numVal(item['loan_deduction']);

  double? parseNonNeg(TextEditingController c) {
    final v = double.tryParse(c.text.trim());
    if (v == null || !v.isFinite || v < 0) return null;
    return v;
  }

  bool saving = false;
  String? dialogError;

  final saved = await showDialog<bool>(
    context: context,
    barrierDismissible: !saving,
    builder: (ctx) => StatefulBuilder(
      builder: (context, setD) {
        final b = parseNonNeg(basicCtrl) ?? 0;
        final h = parseNonNeg(hraCtrl) ?? 0;
        final al = parseNonNeg(allowCtrl) ?? 0;
        final bo = parseNonNeg(bonusCtrl) ?? 0;
        final inc = parseNonNeg(incCtrl) ?? 0;
        final arr = parseNonNeg(arrCtrl) ?? 0;
        final ot = parseNonNeg(otCtrl) ?? 0;

        final pf = parseNonNeg(pfCtrl) ?? 0;
        final esi = parseNonNeg(esiCtrl) ?? 0;
        final pt = parseNonNeg(ptCtrl) ?? 0;
        final tds = parseNonNeg(tdsCtrl) ?? 0;
        final oth = parseNonNeg(otherCtrl) ?? 0;

        final liveGross = b + h + al + bo + inc + arr + ot;
        final liveDed = pf + esi + pt + tds + oth + fixedAdvance + fixedLoan;
        final liveNet = liveGross - liveDed;

        Widget numField(String label, TextEditingController ctrl) => SmartHrKeyboardField(
              controller: ctrl,
              readOnly: saving,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => setD(() {}),
              decoration: InputDecoration(
                labelText: label,
                prefixText: '₹ ',
                isDense: true,
              ),
            );

        return AlertDialog(
          title: SmartHrDialogHeader(
            icon: Icons.edit_note_rounded,
            title: 'Edit Draft Salary',
            subtitle: '$employeeName ($employeeCode)',
          ),
          content: SmartHrDialogWidth(
            maxWidth: 580,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: SmartHrTheme.subtleSurface(context),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: SmartHrTheme.border(context)),
                    ),
                    child: SmartHrResponsiveGrid(
                      mobileColumns: 1,
                      tabletColumns: 3,
                      desktopColumns: 3,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        SmartHrCompactMetricChip(
                          label: 'Gross Earnings',
                          value: '₹${liveGross.toStringAsFixed(2)}',
                          accent: const Color(0xFF2563EB),
                        ),
                        SmartHrCompactMetricChip(
                          label: 'Total Deductions',
                          value: '₹${liveDed.toStringAsFixed(2)}',
                          accent: const Color(0xFFDC2626),
                        ),
                        SmartHrCompactMetricChip(
                          label: 'Net Salary',
                          value: '₹${liveNet.toStringAsFixed(2)}',
                          accent: liveNet >= 0
                              ? const Color(0xFF16A34A)
                              : const Color(0xFFDC2626),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'EARNINGS COMPONENTS',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  SmartHrResponsiveGrid(
                    mobileColumns: 2,
                    tabletColumns: 2,
                    desktopColumns: 2,
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      numField('Earned Basic', basicCtrl),
                      numField('HRA', hraCtrl),
                      numField('Other Allowances', allowCtrl),
                      numField('Overtime Pay', otCtrl),
                      numField('Bonus', bonusCtrl),
                      numField('Incentive', incCtrl),
                      numField('Arrears', arrCtrl),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'DEDUCTIONS COMPONENTS',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  SmartHrResponsiveGrid(
                    mobileColumns: 2,
                    tabletColumns: 2,
                    desktopColumns: 2,
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      numField('PF Deduction', pfCtrl),
                      numField('ESI Deduction', esiCtrl),
                      numField('Professional Tax (PT)', ptCtrl),
                      numField('Income Tax / TDS', tdsCtrl),
                      numField('Other Deductions', otherCtrl),
                    ],
                  ),
                  if (fixedAdvance > 0 || fixedLoan > 0) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Linked Advance (₹${fixedAdvance.toStringAsFixed(2)}) & Loan EMI (₹${fixedLoan.toStringAsFixed(2)}) stay synced automatically.',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: SmartHrTheme.mutedInk(context),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  SmartHrKeyboardField(
                    controller: reasonCtrl,
                    readOnly: saving,
                    maxLength: 300,
                    decoration: const InputDecoration(
                      labelText: 'Correction note / audit reason (optional)',
                      prefixIcon: Icon(Icons.comment_outlined),
                    ),
                  ),
                  if (liveNet < 0)
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text(
                        'Warning: Total deductions exceed gross earnings.',
                        style: TextStyle(
                          color: Color(0xFFD97706),
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  if (dialogError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      dialogError!,
                      style: const TextStyle(color: Colors.redAccent, fontSize: 12.5),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: saving ? null : () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: saving
                  ? null
                  : () async {
                      final fields = [
                        basicCtrl,
                        hraCtrl,
                        allowCtrl,
                        bonusCtrl,
                        incCtrl,
                        arrCtrl,
                        otCtrl,
                        pfCtrl,
                        esiCtrl,
                        ptCtrl,
                        tdsCtrl,
                        otherCtrl,
                      ];
                      final parsed = fields.map(parseNonNeg).toList();
                      if (parsed.any((v) => v == null)) {
                        setD(() => dialogError =
                            'Enter valid non-negative numbers in every salary field.');
                        return;
                      }
                      setD(() {
                        saving = true;
                        dialogError = null;
                      });
                      try {
                        await db.rpc('payroll_edit_draft_item', params: {
                          'p_item': item['id'],
                          'p_basic': parsed[0],
                          'p_hra': parsed[1],
                          'p_allowances': parsed[2],
                          'p_bonus': parsed[3],
                          'p_incentive': parsed[4],
                          'p_arrears': parsed[5],
                          'p_overtime': parsed[6],
                          'p_pf': parsed[7],
                          'p_esi': parsed[8],
                          'p_pt': parsed[9],
                          'p_tds': parsed[10],
                          'p_other': parsed[11],
                          'p_reason': reasonCtrl.text.trim(),
                        });
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx, true);
                      } catch (e) {
                        if (ctx.mounted) {
                          setD(() {
                            saving = false;
                            dialogError = smartHrErrorMessage(e);
                          });
                        }
                      }
                    },
              icon: const Icon(Icons.save_rounded, size: 18),
              label: Text(saving ? 'Saving...' : 'Save Salary'),
            ),
          ],
        );
      },
    ),
  );

  smarthrDisposeLater([
    basicCtrl,
    hraCtrl,
    allowCtrl,
    bonusCtrl,
    incCtrl,
    arrCtrl,
    otCtrl,
    pfCtrl,
    esiCtrl,
    ptCtrl,
    tdsCtrl,
    otherCtrl,
    reasonCtrl,
  ]);
  return saved == true;
}
