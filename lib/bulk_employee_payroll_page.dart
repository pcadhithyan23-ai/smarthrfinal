import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'corporate_module_ui.dart';
import 'phase19_theme.dart';
import 'smarthr_dialog_utils.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_theme.dart';

/// Dedicated full-page workspace for bulk, common, and individual setup of
/// Attendance Proration (`kind == 'proration'`), Salary Advances (`'advance'`),
/// or Employee Loans (`'loan'`).
class BulkEmployeePayrollPage extends StatefulWidget {
  const BulkEmployeePayrollPage({
    super.key,
    required this.kind,
    required this.monthKey,
    required this.employees,
    required this.assignedEmployeeCodes,
  });

  final String kind; // 'proration' | 'advance' | 'loan'
  final String monthKey;
  final List<Map<String, dynamic>> employees;
  final Map<String, String> assignedEmployeeCodes;

  @override
  State<BulkEmployeePayrollPage> createState() =>
      _BulkEmployeePayrollPageState();
}

class _BulkEmployeePayrollPageState extends State<BulkEmployeePayrollPage> {
  final db = Supabase.instance.client;
  final TextEditingController _searchController = TextEditingController();
  late final TextEditingController _commonPrimary;
  final TextEditingController _commonSecondary =
      TextEditingController(text: '0');
  final Map<String, TextEditingController> _primaryControllers = {};
  final Map<String, TextEditingController> _secondaryControllers = {};
  final Map<String, bool> _rowEnabled = {};
  final Map<String, Map<String, String?>> _employeeUnits = {};
  final Map<String, String> _branchLabels = {};
  final Map<String, String> _departmentLabels = {};
  final Set<String> _selectedIds = {};
  final Set<String> _savingIds = {};

  String _query = '';
  String _branch = 'All';
  String _department = 'All';
  bool _commonEnabled = false;
  bool _loading = true;
  bool _savingBulk = false;
  bool _didSaveAny = false;

  String get _pageTitle => widget.kind == 'proration'
      ? 'Attendance Proration'
      : widget.kind == 'advance'
          ? 'Salary Advances'
          : 'Employee Loans & EMI';

  @override
  void initState() {
    super.initState();
    _commonPrimary =
        TextEditingController(text: widget.kind == 'proration' ? '26' : '0');
    for (final e in widget.employees) {
      final id = e['id'].toString();
      _primaryControllers[id] =
          TextEditingController(text: widget.kind == 'proration' ? '26' : '0');
      if (widget.kind == 'loan') {
        _secondaryControllers[id] = TextEditingController(text: '0');
      }
      _rowEnabled[id] = false;
    }
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _commonPrimary.dispose();
    _commonSecondary.dispose();
    for (final c in _primaryControllers.values) {
      c.dispose();
    }
    for (final c in _secondaryControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final ids = widget.employees.map((e) => e['id'].toString()).toList();
      if (ids.isEmpty) return;

      Future<List<Map<String, dynamic>>> chunkInFilter(
        String table,
        String fields,
        String column,
      ) async {
        final out = <Map<String, dynamic>>[];
        for (var i = 0; i < ids.length; i += 100) {
          final chunk = ids.skip(i).take(100).toList();
          final batch = await db.from(table).select(fields).inFilter(column, chunk);
          out.addAll(List<Map<String, dynamic>>.from(batch as List));
        }
        return out;
      }

      final futures = <Future<dynamic>>[
        chunkInFilter(
          'employee_records',
          'user_id,branch_id,department_id',
          'user_id',
        ).catchError((_) => <Map<String, dynamic>>[]),
        db
            .from('branches')
            .select('id,name')
            .then((v) => List<Map<String, dynamic>>.from(v))
            .catchError((_) => <Map<String, dynamic>>[]),
        db
            .from('departments')
            .select('id,name')
            .then((v) => List<Map<String, dynamic>>.from(v))
            .catchError((_) => <Map<String, dynamic>>[]),
        if (widget.kind == 'proration')
          chunkInFilter(
            'salary_structures',
            'employee_id,expected_work_days,prorate_attendance',
            'employee_id',
          ),
        if (widget.kind == 'advance')
          () async {
            final out = <Map<String, dynamic>>[];
            for (var i = 0; i < ids.length; i += 100) {
              final chunk = ids.skip(i).take(100).toList();
              final batch = await db
                  .from('salary_advances')
                  .select('employee_id,amount')
                  .eq('pay_month', widget.monthKey)
                  .inFilter('employee_id', chunk);
              out.addAll(List<Map<String, dynamic>>.from(batch as List));
            }
            return out;
          }().catchError((_) => <Map<String, dynamic>>[]),
      ];
      final res = await Future.wait(futures);
      if (!mounted) return;
      for (final row in (res[0] as List<Map<String, dynamic>>)) {
        _employeeUnits[row['user_id'].toString()] = {
          'branch': row['branch_id']?.toString(),
          'department': row['department_id']?.toString(),
        };
      }
      _branchLabels.clear();
      for (final row in (res[1] as List<Map<String, dynamic>>)) {
        _branchLabels[row['id'].toString()] = row['name'].toString();
      }
      _departmentLabels.clear();
      for (final row in (res[2] as List<Map<String, dynamic>>)) {
        _departmentLabels[row['id'].toString()] = row['name'].toString();
      }
      if (widget.kind == 'proration' && res.length > 3) {
        final saved = res[3] as List<Map<String, dynamic>>;
        for (final row in saved) {
          final id = '${row['employee_id']}';
          final days = int.tryParse('${row['expected_work_days']}');
          if (days != null && _primaryControllers.containsKey(id)) {
            _primaryControllers[id]!.text = '$days';
          }
          if (_rowEnabled.containsKey(id)) {
            _rowEnabled[id] = row['prorate_attendance'] == true;
          }
        }
        _commonEnabled =
            saved.isNotEmpty && saved.every((r) => r['prorate_attendance'] == true);
      } else if (widget.kind == 'advance' && res.length > 3) {
        final saved = res[3] as List<Map<String, dynamic>>;
        for (final row in saved) {
          final id = '${row['employee_id']}';
          final amt = double.tryParse('${row['amount']}');
          if (amt != null && amt.isFinite && _primaryControllers.containsKey(id)) {
            _primaryControllers[id]!.text =
                amt == amt.roundToDouble() ? '${amt.toInt()}' : amt.toStringAsFixed(2);
          }
        }
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _employeeName(String id) {
    for (final e in widget.employees) {
      if (e['id'].toString() == id) {
        return '${e['full_name'] ?? 'Employee'}';
      }
    }
    return 'Employee';
  }

  List<Map<String, dynamic>> get _filteredEmployees {
    return widget.employees.where((e) {
      final rawId = e['id'].toString();
      final name = '${e['full_name'] ?? ''}'.toLowerCase();
      final code = (widget.assignedEmployeeCodes[rawId] ?? '').toLowerCase();
      final units = _employeeUnits[rawId] ?? const <String, String?>{};
      return (_query.isEmpty ||
              name.contains(_query) ||
              code.contains(_query) ||
              rawId.toLowerCase().contains(_query)) &&
          (_branch == 'All' || units['branch'] == _branch) &&
          (_department == 'All' || units['department'] == _department);
    }).toList();
  }

  Future<void> _saveEmployee(String id) async {
    if (widget.kind == 'proration') {
      final days = int.tryParse(_primaryControllers[id]!.text.trim());
      if (days == null || days < 1 || days > 31) {
        throw Exception(
          'Enter 1-31 expected work days for ${_employeeName(id)}.',
        );
      }
      await db.rpc('payroll_set_proration', params: {
        'p_employee': id,
        'p_enabled': _rowEnabled[id] == true,
        'p_days': days,
      });
    } else if (widget.kind == 'advance') {
      final amount = double.tryParse(_primaryControllers[id]!.text.trim());
      if (amount == null || !amount.isFinite || amount < 0) {
        throw Exception(
          'Enter a valid recovery amount (>= 0) for ${_employeeName(id)}.',
        );
      }
      await db.rpc('payroll_set_advance', params: {
        'p_employee': id,
        'p_month': widget.monthKey,
        'p_amount': amount,
        'p_notes': 'Bulk/individual payroll screen',
      });
    } else {
      final principal = double.tryParse(_primaryControllers[id]!.text.trim());
      final installment =
          double.tryParse(_secondaryControllers[id]!.text.trim());
      if (principal == null ||
          !principal.isFinite ||
          installment == null ||
          !installment.isFinite ||
          principal <= 0 ||
          installment <= 0 ||
          installment > principal) {
        throw StateError(
          'Loan principal and monthly EMI must be valid; EMI cannot exceed principal for ${_employeeName(id)}.',
        );
      }
      // Prevent duplicate loan rows when Save is pressed twice or Save All is retried.
      final existing = await db
          .from('employee_loans')
          .select('id,status')
          .eq('employee_id', id)
          .eq('principal', principal)
          .eq('monthly_installment', installment)
          .eq('start_month', widget.monthKey)
          .limit(5);
      final hasOpen = existing.any((r) {
        final st = '${r['status'] ?? ''}'.toLowerCase();
        return st != 'closed' && st != 'cancelled' && st != 'completed';
      });
      if (hasOpen) {
        throw StateError(
          'An identical loan already exists for ${_employeeName(id)} and month, so it was not created again.',
        );
      }
      await db.rpc('payroll_create_loan', params: {
        'p_employee': id,
        'p_principal': principal,
        'p_installment': installment,
        'p_start': widget.monthKey,
        'p_notes': 'Bulk/individual payroll screen',
      });
    }
  }

  Future<void> _saveSingle(String id) async {
    if (_savingBulk || _savingIds.contains(id)) return;
    setState(() => _savingIds.add(id));
    try {
      await _saveEmployee(id);
      _didSaveAny = true;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${_employeeName(id)} saved successfully.')),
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

  bool _validateCommonInputs() {
    final p = _commonPrimary.text.trim();
    if (widget.kind == 'proration') {
      final days = int.tryParse(p);
      if (days == null || days < 1 || days > 31) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Enter 1–31 expected work days first.')),
        );
        return false;
      }
    } else if (widget.kind == 'advance') {
      final amount = double.tryParse(p);
      if (amount == null || !amount.isFinite || amount < 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Enter a valid recovery amount (>= 0) first.')),
        );
        return false;
      }
    } else {
      final principal = double.tryParse(p);
      final installment = double.tryParse(_commonSecondary.text.trim());
      if (principal == null ||
          !principal.isFinite ||
          installment == null ||
          !installment.isFinite ||
          principal <= 0 ||
          installment <= 0 ||
          installment > principal) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Enter valid loan principal (> 0) and monthly EMI (<= principal) first.',
            ),
          ),
        );
        return false;
      }
    }
    return true;
  }

  void _applyCommonToSelected() {
    if (_selectedIds.isEmpty || !_validateCommonInputs()) return;
    setState(() {
      for (final id in _selectedIds) {
        _primaryControllers[id]!.text = _commonPrimary.text;
        if (widget.kind == 'proration') {
          _rowEnabled[id] = _commonEnabled;
        } else if (widget.kind == 'loan') {
          _secondaryControllers[id]!.text = _commonSecondary.text;
        }
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Applied common settings to ${_selectedIds.length} selected employee(s).',
        ),
      ),
    );
  }

  Future<void> _updateCommonForAllFiltered(
    List<Map<String, dynamic>> filtered,
  ) async {
    if (filtered.isEmpty || _savingBulk || !_validateCommonInputs()) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: SmartHrDialogHeader(
          icon: widget.kind == 'proration'
              ? Icons.event_available
              : widget.kind == 'advance'
                  ? Icons.payments
                  : Icons.account_balance_wallet,
          title: 'Update Common $_pageTitle',
          subtitle: 'Applies common settings across all filtered employees',
        ),
        content: SmartHrDialogWidth(
          maxWidth: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SmartHrDialogInfoCard(
                rows: [
                  ('Employees', '${filtered.length} filtered employee(s)'),
                  ('Month', widget.monthKey.substring(0, 7)),
                  if (widget.kind == 'proration') ...[
                    ('LOP Proration', _commonEnabled ? 'ON' : 'OFF (Full Pay)'),
                    ('Expected Days', _commonPrimary.text.trim()),
                  ] else if (widget.kind == 'advance') ...[
                    ('Recovery Amount', 'INR ${_commonPrimary.text.trim()}'),
                  ] else ...[
                    ('Loan Principal', 'INR ${_commonPrimary.text.trim()}'),
                    ('Monthly EMI', 'INR ${_commonSecondary.text.trim()}'),
                  ],
                ],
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
    for (final e in filtered) {
      final id = e['id'].toString();
      _primaryControllers[id]!.text = _commonPrimary.text;
      if (widget.kind == 'proration') {
        _rowEnabled[id] = _commonEnabled;
      } else if (widget.kind == 'loan') {
        _secondaryControllers[id]!.text = _commonSecondary.text;
      }
    }
    await _saveBatch(filtered.map((e) => e['id'].toString()).toList());
  }

  Future<void> _saveBatch(List<String> targetIds) async {
    if (targetIds.isEmpty || _savingBulk) return;
    setState(() => _savingBulk = true);
    var saved = 0;
    final failures = <String>[];
    final succeeded = <String>{};
    try {
      for (final id in targetIds) {
        if (!mounted) break;
        try {
          await _saveEmployee(id);
          saved++;
          succeeded.add(id);
          _didSaveAny = true;
        } catch (e) {
          failures.add('${_employeeName(id)}: ${smartHrErrorMessage(e)}');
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
                  ? '$saved employee(s) saved.'
                  : '$saved saved; ${failures.length} failed (${failures.first}).',
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredEmployees;
    final activeProrationCount =
        _rowEnabled.values.where((v) => v == true).length;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && mounted) Navigator.pop(context, _didSaveAny);
      },
      child: Theme(
        data: phase19Theme(context),
        child: Scaffold(
          appBar: AppBar(
            title: Text(_pageTitle),
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () => Navigator.pop(context, _didSaveAny),
            ),
            actions: [
              IconButton(
                tooltip: 'Refresh',
                onPressed: _loading || _savingBulk ? null : _load,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          body: _loading
              ? const SmartHrSkeletonLoader.page(rows: 6)
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1080),
                    child: ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        SmartHrSectionHeader(
                          title: '$_pageTitle (Bulk + Individual)',
                          subtitle: widget.kind == 'proration'
                              ? 'Enable attendance-based LOP proration and set expected work days'
                              : widget.kind == 'advance'
                                  ? 'Record salary advance recovery for ${widget.monthKey.substring(0, 7)}'
                                  : 'Create employee loan & monthly EMI recovery schedules',
                          icon: widget.kind == 'proration'
                              ? Icons.event_available
                              : widget.kind == 'advance'
                                  ? Icons.payments
                                  : Icons.account_balance_wallet,
                        ),
                        const SizedBox(height: 10),
                        CorporateMetricStrip(items: [
                          CorporateMetricItem(
                            'Active Employees',
                            '${widget.employees.length}',
                            Icons.people_outline,
                            const Color(0xFF0756B8),
                          ),
                          CorporateMetricItem(
                            widget.kind == 'proration'
                                ? 'Proration Enabled'
                                : 'Payroll Month',
                            widget.kind == 'proration'
                                ? '$activeProrationCount'
                                : widget.monthKey.substring(0, 7),
                            Icons.calendar_month_outlined,
                            const Color(0xFF008F88),
                          ),
                          CorporateMetricItem(
                            'Filtered',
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
                                  'Common $_pageTitle Update',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    color: SmartHrTheme.inkColor(context),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                if (widget.kind == 'proration') ...[
                                  SmartHrSwitchTile(
                                    dense: true,
                                    title: const Text(
                                      'Enable attendance salary proration',
                                    ),
                                    subtitle: const Text(
                                      'Salary is divided by real calendar days (28/29/30/31).',
                                    ),
                                    value: _commonEnabled,
                                    onChanged: _savingBulk
                                        ? null
                                        : (v) => setState(() => _commonEnabled = v),
                                  ),
                                  const SizedBox(height: 6),
                                ],
                                SmartHrResponsiveGrid(
                                  mobileColumns: 1,
                                  tabletColumns: 2,
                                  desktopColumns: 2,
                                  spacing: 10,
                                  runSpacing: 10,
                                  children: [
                                    SmartHrKeyboardField(
                                      controller: _commonPrimary,
                                      keyboardType:
                                          const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                      decoration: InputDecoration(
                                        labelText: widget.kind == 'proration'
                                            ? 'Common expected work days'
                                            : widget.kind == 'advance'
                                                ? 'Common recovery amount (INR)'
                                                : 'Common loan principal (INR)',
                                        isDense: true,
                                      ),
                                    ),
                                    if (widget.kind == 'loan')
                                      SmartHrKeyboardField(
                                        controller: _commonSecondary,
                                        keyboardType:
                                            const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                        decoration: const InputDecoration(
                                          labelText: 'Common monthly EMI (INR)',
                                          isDense: true,
                                        ),
                                      ),
                                    OutlinedButton.icon(
                                      onPressed: _savingBulk || _selectedIds.isEmpty
                                          ? null
                                          : _applyCommonToSelected,
                                      icon: const Icon(
                                        Icons.fact_check_outlined,
                                        size: 18,
                                      ),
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
                                if (widget.kind == 'advance')
                                  const Padding(
                                    padding: EdgeInsets.only(top: 8),
                                    child: Text(
                                      'Recovery is recorded for the selected payroll month; this does not disburse money.',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Color(0xFF64748B),
                                      ),
                                    ),
                                  ),
                                if (widget.kind == 'loan')
                                  const Padding(
                                    padding: EdgeInsets.only(top: 8),
                                    child: Text(
                                      'Creates a loan record for each selected employee. Check Loan ledger before adding duplicates.',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Color(0xFF64748B),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SmartHrSearchFilterPanel(
                                  search: SmartHrKeyboardField(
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
                                  ),
                                  filters: [
                                    DropdownButtonFormField<String>(
                                      initialValue: _branch == 'All' ||
                                              _branchLabels.containsKey(_branch)
                                          ? _branch
                                          : 'All',
                                      isExpanded: true,
                                      decoration: const InputDecoration(
                                        labelText: 'Branch',
                                        isDense: true,
                                      ),
                                      items: [
                                        const DropdownMenuItem(
                                          value: 'All',
                                          child: Text('All branches', maxLines: 1, overflow: TextOverflow.ellipsis),
                                        ),
                                        ..._branchLabels.entries.map(
                                          (e) => DropdownMenuItem(
                                            value: e.key,
                                            child: Text(
                                              e.value,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ),
                                      ],
                                      onChanged: (v) => setState(
                                        () => _branch = v ?? 'All',
                                      ),
                                    ),
                                    DropdownButtonFormField<String>(
                                      initialValue: _department == 'All' ||
                                              _departmentLabels
                                                  .containsKey(_department)
                                          ? _department
                                          : 'All',
                                      isExpanded: true,
                                      decoration: const InputDecoration(
                                        labelText: 'Department',
                                        isDense: true,
                                      ),
                                      items: [
                                        const DropdownMenuItem(
                                          value: 'All',
                                          child: Text('All departments', maxLines: 1, overflow: TextOverflow.ellipsis),
                                        ),
                                        ..._departmentLabels.entries.map(
                                          (e) => DropdownMenuItem(
                                            value: e.key,
                                            child: Text(
                                              e.value,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ),
                                      ],
                                      onChanged: (v) => setState(
                                        () => _department = v ?? 'All',
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  children: [
                                    TextButton.icon(
                                      onPressed: filtered.isEmpty
                                          ? null
                                          : () => setState(() {
                                                _selectedIds.addAll(
                                                  filtered.map((e) => e['id'].toString()),
                                                );
                                              }),
                                      icon: const Icon(Icons.select_all, size: 18),
                                      label: Text(
                                        'Select all filtered (${filtered.length})',
                                      ),
                                    ),
                                    TextButton(
                                      onPressed: _selectedIds.isEmpty
                                          ? null
                                          : () => setState(_selectedIds.clear),
                                      child: const Text('Clear selection'),
                                    ),
                                  ],
                                ),
                              ],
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
                            title: 'No matching employees',
                            subtitle: 'Try adjusting your search or filters.',
                          )
                        else
                          for (final e in filtered)
                            Builder(
                              builder: (context) {
                                final id = e['id'].toString();
                                final rowBusy =
                                    _savingBulk || _savingIds.contains(id);
                                return Card(
                                  key: ValueKey('page-bulk-${widget.kind}-$id'),
                                  margin: const EdgeInsets.only(bottom: 10),
                                  child: Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: LayoutBuilder(
                                      builder: (ctx, box) {
                                        final narrow = box.maxWidth < 640;
                                        final info = Row(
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
                                                  Wrap(
                                                    spacing: 8,
                                                    runSpacing: 4,
                                                    crossAxisAlignment:
                                                        WrapCrossAlignment.center,
                                                    children: [
                                                      Text(
                                                        '${e['full_name'] ?? 'Employee'}',
                                                        style: TextStyle(
                                                          fontSize: 15,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          color: SmartHrTheme.inkColor(
                                                            context,
                                                          ),
                                                        ),
                                                      ),
                                                      if (widget.kind == 'proration')
                                                        SmartHrStatusPill(
                                                          _rowEnabled[id] == true
                                                              ? 'LOP Cut: ON'
                                                              : 'Full Pay: OFF',
                                                          color: _rowEnabled[id] ==
                                                                  true
                                                              ? const Color(
                                                                  0xFF0756B8,
                                                                )
                                                              : SmartHrTheme.mutedInk(
                                                                  context,
                                                                ),
                                                        ),
                                                    ],
                                                  ),
                                                  Text(
                                                    'ID: ${widget.assignedEmployeeCodes[id] ?? 'Not assigned'}',
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      color: Color(0xFF64748B),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        );

                                        final fields = Row(
                                          mainAxisSize: narrow
                                              ? MainAxisSize.max
                                              : MainAxisSize.min,
                                          children: [
                                            if (widget.kind == 'proration') ...[
                                              SmartHrSwitch(
                                                value: _rowEnabled[id] == true,
                                                onChanged: rowBusy
                                                    ? null
                                                    : (v) => setState(
                                                          () => _rowEnabled[id] = v,
                                                        ),
                                              ),
                                              const SizedBox(width: 8),
                                            ],
                                            SizedBox(
                                              width: widget.kind == 'loan'
                                                  ? (narrow ? 120 : 140)
                                                  : (narrow ? 150 : 170),
                                              child: SmartHrKeyboardField(
                                                key: ValueKey(
                                                  'page-${widget.kind}-p-$id',
                                                ),
                                                controller:
                                                    _primaryControllers[id],
                                                keyboardType:
                                                    const TextInputType.numberWithOptions(
                                                  decimal: true,
                                                ),
                                                decoration: InputDecoration(
                                                  isDense: true,
                                                  labelText:
                                                      widget.kind == 'proration'
                                                          ? 'Expected Days'
                                                          : widget.kind ==
                                                                  'advance'
                                                              ? 'Recovery (INR)'
                                                              : 'Principal (INR)',
                                                ),
                                              ),
                                            ),
                                            if (widget.kind == 'loan') ...[
                                              const SizedBox(width: 8),
                                              SizedBox(
                                                width: narrow ? 120 : 140,
                                                child: SmartHrKeyboardField(
                                                  key: ValueKey(
                                                    'page-${widget.kind}-s-$id',
                                                  ),
                                                  controller:
                                                      _secondaryControllers[id],
                                                  keyboardType:
                                                      const TextInputType.numberWithOptions(
                                                    decimal: true,
                                                  ),
                                                  decoration:
                                                      const InputDecoration(
                                                    isDense: true,
                                                    labelText: 'Monthly EMI',
                                                  ),
                                                ),
                                              ),
                                            ],
                                            const SizedBox(width: 8),
                                            FilledButton.tonalIcon(
                                              onPressed: rowBusy
                                                  ? null
                                                  : () => _saveSingle(id),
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
                                        );

                                        if (narrow) {
                                          return Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.stretch,
                                            children: [
                                              info,
                                              const SizedBox(height: 10),
                                              SingleChildScrollView(
                                                scrollDirection: Axis.horizontal,
                                                child: fields,
                                              ),
                                            ],
                                          );
                                        }
                                        return Row(
                                          children: [
                                            Expanded(child: info),
                                            const SizedBox(width: 12),
                                            fields,
                                          ],
                                        );
                                      },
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
