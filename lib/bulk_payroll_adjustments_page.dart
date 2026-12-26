import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'corporate_module_ui.dart';
import 'phase19_theme.dart';
import 'smarthr_dialog_utils.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_theme.dart';

/// Dedicated full-page workspace for bulk and common Payroll Adjustments
/// (Bonus, Incentive, Arrears, OT Pay, Total Deductions) on a draft run.
class BulkPayrollAdjustmentsPage extends StatefulWidget {
  const BulkPayrollAdjustmentsPage({
    super.key,
    required this.monthKey,
    required this.items,
    required this.employees,
    required this.assignedEmployeeCodes,
  });

  final String monthKey;
  final List<Map<String, dynamic>> items;
  final List<Map<String, dynamic>> employees;
  final Map<String, String> assignedEmployeeCodes;

  @override
  State<BulkPayrollAdjustmentsPage> createState() =>
      _BulkPayrollAdjustmentsPageState();
}

class _BulkPayrollAdjustmentsPageState
    extends State<BulkPayrollAdjustmentsPage> {
  final db = Supabase.instance.client;
  final TextEditingController _searchController = TextEditingController();
  final List<TextEditingController> _commonControllers =
      List.generate(5, (_) => TextEditingController());
  final Map<String, List<TextEditingController>> _controllers = {};
  final Set<String> _selectedIds = {};
  final Set<String> _savingIds = {};

  String _query = '';
  bool _savingBulk = false;
  bool _didSaveAny = false;

  @override
  void initState() {
    super.initState();
    for (final item in widget.items) {
      final id = item['id'].toString();
      _controllers[id] = [
        TextEditingController(text: '${item['bonus'] ?? 0}'),
        TextEditingController(text: '${item['incentive'] ?? 0}'),
        TextEditingController(text: '${item['arrears'] ?? 0}'),
        TextEditingController(text: '${item['overtime_pay'] ?? 0}'),
        TextEditingController(text: '${item['deductions'] ?? 0}'),
      ];
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    for (final c in _commonControllers) {
      c.dispose();
    }
    for (final list in _controllers.values) {
      for (final c in list) {
        c.dispose();
      }
    }
    super.dispose();
  }

  String _employeeName(String employeeId) {
    for (final e in widget.employees) {
      if (e['id'].toString() == employeeId) {
        return '${e['full_name'] ?? 'Employee'}';
      }
    }
    return 'Employee';
  }

  String _employeeCode(String employeeId) =>
      widget.assignedEmployeeCodes[employeeId] ?? 'ID not assigned';

  List<Map<String, dynamic>> get _filteredItems {
    return widget.items.where((i) {
      final eid = i['employee_id'].toString();
      return _query.isEmpty ||
          _employeeName(eid).toLowerCase().contains(_query) ||
          _employeeCode(eid).toLowerCase().contains(_query);
    }).toList();
  }

  Future<void> _saveOne(Map<String, dynamic> item) async {
    final id = item['id'].toString();
    final eid = item['employee_id'].toString();
    if (_savingBulk || _savingIds.contains(id)) return;
    final values =
        _controllers[id]!.map((c) => double.tryParse(c.text.trim())).toList();
    if (values.any((v) => v == null || !v.isFinite || v < 0)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter valid non-negative amounts for this employee.'),
        ),
      );
      return;
    }
    setState(() => _savingIds.add(id));
    try {
      await db.rpc('payroll_adjust_typed', params: {
        'p_item': id,
        'p_bonus': values[0],
        'p_incentive': values[1],
        'p_arrears': values[2],
        'p_overtime': values[3],
        'p_deductions': values[4],
      });
      _didSaveAny = true;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${_employeeName(eid)} saved successfully.'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(smartHrErrorMessage(e))),
        );
      }
    } finally {
      if (mounted) setState(() => _savingIds.remove(id));
    }
  }

  void _applyCommonToSelected() {
    if (_selectedIds.isEmpty) return;
    var appliedCount = 0;
    setState(() {
      for (final id in _selectedIds) {
        for (var n = 0; n < 5; n++) {
          final v = double.tryParse(_commonControllers[n].text.trim());
          if (v != null && v.isFinite && v >= 0) {
            _controllers[id]![n].text = v.toString();
            appliedCount++;
          }
        }
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          appliedCount > 0
              ? 'Applied common values to ${_selectedIds.length} selected employee(s).'
              : 'Enter at least one non-negative common amount first.',
        ),
      ),
    );
  }

  Future<void> _updateCommonForAllFiltered(
    List<Map<String, dynamic>> filtered,
  ) async {
    if (filtered.isEmpty || _savingBulk) return;
    final commonVals = <int, double>{};
    for (var n = 0; n < 5; n++) {
      final raw = _commonControllers[n].text.trim();
      if (raw.isEmpty) continue;
      final v = double.tryParse(raw);
      if (v == null || !v.isFinite || v < 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Common amounts must be valid non-negative numbers.'),
          ),
        );
        return;
      }
      commonVals[n] = v;
    }
    if (commonVals.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter at least one common amount first.')),
      );
      return;
    }

    final names = ['Bonus', 'Incentive', 'Arrears', 'OT Pay', 'Total Deductions'];
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const SmartHrDialogHeader(
          icon: Icons.edit_note,
          title: 'Update Common Adjustments',
          subtitle: 'Applies filled common amounts to all filtered employees',
        ),
        content: SmartHrDialogWidth(
          maxWidth: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SmartHrDialogInfoCard(
                rows: [
                  ('Employees', '${filtered.length} filtered item(s)'),
                  for (final e in commonVals.entries)
                    (names[e.key], 'INR ${e.value.toStringAsFixed(2)}'),
                ],
              ),
              const SizedBox(height: 12),
              const SmartHrDialogNotice(
                text:
                    'Blank common fields keep each employee\'s current amount unchanged.',
              ),
            ],
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.done_all, size: 18),
            label: Text('Update ${filtered.length} Employees'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    for (final item in filtered) {
      final id = item['id'].toString();
      for (final e in commonVals.entries) {
        _controllers[id]![e.key].text = e.value.toString();
      }
    }
    await _saveBatch(filtered.map((i) => i['id'].toString()).toList());
  }

  Future<void> _saveBatch(List<String> targetIds) async {
    if (targetIds.isEmpty || _savingBulk) return;
    final payload = <String, List<double>>{};
    for (final id in targetIds) {
      final values =
          _controllers[id]!.map((c) => double.tryParse(c.text.trim())).toList();
      if (values.any((v) => v == null || !v.isFinite || v < 0)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Enter valid non-negative amounts for all selected employees.'),
          ),
        );
        return;
      }
      payload[id] = values.cast<double>();
    }

    setState(() => _savingBulk = true);
    var saved = 0;
    final failures = <String>[];
    final succeeded = <String>{};
    try {
      for (final entry in payload.entries) {
        if (!mounted) break;
        try {
          await db.rpc('payroll_adjust_typed', params: {
            'p_item': entry.key,
            'p_bonus': entry.value[0],
            'p_incentive': entry.value[1],
            'p_arrears': entry.value[2],
            'p_overtime': entry.value[3],
            'p_deductions': entry.value[4],
          });
          saved++;
          succeeded.add(entry.key);
          _didSaveAny = true;
        } catch (e) {
          final eid = widget.items
              .firstWhere((x) => x['id'].toString() == entry.key)['employee_id']
              .toString();
          failures.add('${_employeeName(eid)}: ${smartHrErrorMessage(e)}');
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _savingBulk = false;
          _selectedIds.removeAll(succeeded);
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              failures.isEmpty
                  ? 'Updated payroll adjustments for $saved employee(s).'
                  : '$saved saved; ${failures.length} failed (${failures.first}).',
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredItems;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && mounted) Navigator.pop(context, _didSaveAny);
      },
      child: Theme(
        data: phase19Theme(context),
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Bulk Payroll Adjustments'),
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () => Navigator.pop(context, _didSaveAny),
            ),
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1080),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const SmartHrSectionHeader(
                    title: 'Bulk Payroll Adjustments',
                    subtitle:
                        'Update Bonus, Incentive, Arrears, OT Pay, and Deductions on draft payroll',
                    icon: Icons.edit_note,
                  ),
                  const SizedBox(height: 10),
                  CorporateMetricStrip(items: [
                    CorporateMetricItem(
                      'Payroll Items',
                      '${widget.items.length}',
                      Icons.receipt_long_outlined,
                      const Color(0xFF0756B8),
                    ),
                    CorporateMetricItem(
                      'Run Month',
                      widget.monthKey.substring(0, 7),
                      Icons.calendar_month_outlined,
                      const Color(0xFF008F88),
                    ),
                    CorporateMetricItem(
                      'Showing',
                      '${filtered.length}',
                      Icons.filter_list,
                      const Color(0xFF8646CB),
                    ),
                    CorporateMetricItem(
                      'Selected',
                      '${_selectedIds.length}',
                      Icons.checklist_rounded,
                      const Color(0xFF15803D),
                    ),
                  ]),
                  const SizedBox(height: 14),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Common Payroll Adjustments',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: SmartHrTheme.inkColor(context),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Fill any fields you want to apply together, then Apply to Selected or Save Common for All.',
                            style: TextStyle(
                              fontSize: 12,
                              color: SmartHrTheme.mutedInk(context),
                            ),
                          ),
                          const SizedBox(height: 12),
                          SmartHrResponsiveGrid(
                            mobileColumns: 2,
                            tabletColumns: 3,
                            desktopColumns: 5,
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              for (final field in [
                                (0, 'Common Bonus'),
                                (1, 'Common Incentive'),
                                (2, 'Common Arrears'),
                                (3, 'Common OT Pay'),
                                (4, 'Common Deductions'),
                              ])
                                TextField(
                                  controller: _commonControllers[field.$1],
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                                  decoration: InputDecoration(
                                    labelText: field.$2,
                                    isDense: true,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          SmartHrResponsiveGrid(
                            mobileColumns: 1,
                            tabletColumns: 2,
                            desktopColumns: 2,
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              OutlinedButton.icon(
                                onPressed: _savingBulk || _selectedIds.isEmpty
                                    ? null
                                    : _applyCommonToSelected,
                                icon: const Icon(Icons.fact_check_outlined, size: 18),
                                label: Text(
                                  'Apply to Selected (${_selectedIds.length})',
                                ),
                              ),
                              FilledButton.icon(
                                onPressed: _savingBulk || filtered.isEmpty
                                    ? null
                                    : () => _updateCommonForAllFiltered(filtered),
                                icon: const Icon(Icons.done_all, size: 18),
                                label: Text(
                                  'Update Common for All (${filtered.length})',
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final searchField = SmartHrKeyboardField(
                            controller: _searchController,
                            decoration: InputDecoration(
                              labelText: 'Search employee name or ID',
                              prefixIcon: const Icon(Icons.search),
                              suffixIcon: _query.isEmpty
                                  ? null
                                  : IconButton(
                                      icon: const Icon(Icons.clear),
                                      onPressed: () {
                                        _searchController.clear();
                                        setState(() => _query = '');
                                      },
                                    ),
                            ),
                            onChanged: (v) => setState(
                              () => _query = v.trim().toLowerCase(),
                            ),
                          );
                          final selectAllBtn = TextButton.icon(
                            onPressed: filtered.isEmpty
                                ? null
                                : () => setState(() {
                                      _selectedIds.addAll(
                                        filtered.map((i) => i['id'].toString()),
                                      );
                                    }),
                            icon: const Icon(Icons.select_all, size: 18),
                            label: Text('Select all (${filtered.length})'),
                          );
                          final clearBtn = TextButton(
                            onPressed: _selectedIds.isEmpty
                                ? null
                                : () => setState(_selectedIds.clear),
                            child: const Text('Clear selection'),
                          );
                          if (constraints.maxWidth >= 640) {
                            return Row(
                              children: [
                                Expanded(child: searchField),
                                const SizedBox(width: 12),
                                selectAllBtn,
                                const SizedBox(width: 6),
                                clearBtn,
                              ],
                            );
                          }
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              searchField,
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(child: selectAllBtn),
                                  const SizedBox(width: 8),
                                  Expanded(child: clearBtn),
                                ],
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                    child: Text(
                      'Employees (${filtered.length})',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: SmartHrTheme.inkColor(context),
                      ),
                    ),
                  ),
                  if (filtered.isEmpty)
                    const SmartHrEmptyCard(
                      icon: Icons.people_outline,
                      title: 'No matching payroll entries',
                      subtitle: 'Try another search query.',
                    )
                  else
                    for (final item in filtered)
                      Builder(
                        builder: (context) {
                          final id = item['id'].toString();
                          final eid = item['employee_id'].toString();
                          final c = _controllers[id]!;
                          final rowBusy =
                              _savingBulk || _savingIds.contains(id);
                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      Checkbox(
                                        value: _selectedIds.contains(id),
                                        onChanged: rowBusy
                                            ? null
                                            : (v) => setState(() {
                                                  if (v == true) {
                                                    _selectedIds.add(id);
                                                  } else {
                                                    _selectedIds.remove(id);
                                                  }
                                                }),
                                      ),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              _employeeName(eid),
                                              style: TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w700,
                                                color: SmartHrTheme.inkColor(context),
                                              ),
                                            ),
                                            Text(
                                              'Employee ID: ${_employeeCode(eid)}',
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: SmartHrTheme.mutedInk(context),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      FilledButton.tonalIcon(
                                        onPressed:
                                            rowBusy ? null : () => _saveOne(item),
                                        icon: _savingIds.contains(id)
                                            ? const SizedBox(
                                                width: 15,
                                                height: 15,
                                                child:
                                                    CircularProgressIndicator(
                                                  strokeWidth: 2,
                                                ),
                                              )
                                            : const Icon(
                                                Icons.save_outlined,
                                                size: 18,
                                              ),
                                        label: const Text('Save'),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  SmartHrResponsiveGrid(
                                    mobileColumns: 2,
                                    tabletColumns: 3,
                                    desktopColumns: 5,
                                    spacing: 10,
                                    runSpacing: 10,
                                    children: [
                                      for (final field in [
                                        (0, 'Bonus'),
                                        (1, 'Incentive'),
                                        (2, 'Arrears'),
                                        (3, 'OT Pay'),
                                        (4, 'Total Deductions'),
                                      ])
                                        TextField(
                                          controller: c[field.$1],
                                          keyboardType:
                                              const TextInputType.numberWithOptions(
                                            decimal: true,
                                          ),
                                          decoration: InputDecoration(
                                            labelText: field.$2,
                                            isDense: true,
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                  const SizedBox(height: 80),
                ],
              ),
            ),
          ),
          bottomNavigationBar: Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: BoxDecoration(
              color: SmartHrTheme.surface(context),
              border: Border(top: BorderSide(color: SmartHrTheme.border(context))),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x120E2954),
                  blurRadius: 12,
                  offset: Offset(0, -3),
                ),
              ],
            ),
            child: SafeArea(
              top: false,
              child: Center(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1080),
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'Selected: ${_selectedIds.length} employee(s)',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: SmartHrTheme.inkColor(context),
                        ),
                      ),
                      FilledButton.icon(
                        onPressed: _savingBulk || _selectedIds.isEmpty
                            ? null
                            : () => _saveBatch(_selectedIds.toList()),
                        icon: _savingBulk
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.save, size: 18),
                        label: Text('Save All (${_selectedIds.length})'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
