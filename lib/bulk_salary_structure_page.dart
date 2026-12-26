import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'corporate_module_ui.dart';
import 'phase19_theme.dart';
import 'smarthr_dialog_utils.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_theme.dart';

/// Dedicated full-page workspace for bulk and individual Salary Structure,
/// OT Rate, PF, ESI, Tax / TDS, and Employer ESI management.
class BulkSalaryStructurePage extends StatefulWidget {
  const BulkSalaryStructurePage({
    super.key,
    required this.employees,
  });

  final List<Map<String, dynamic>> employees;

  @override
  State<BulkSalaryStructurePage> createState() =>
      _BulkSalaryStructurePageState();
}

class _BulkSalaryStructurePageState extends State<BulkSalaryStructurePage> {
  final db = Supabase.instance.client;
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _commonBasicController = TextEditingController();

  late List<Map<String, dynamic>> _people;
  final Map<String, String> _branches = {};
  final Map<String, String> _departments = {};
  final Map<String, List<TextEditingController>> _controllers = {};
  final Map<String, List<String>> _modes = {};
  final Map<String, List<double>> _original = {};
  final Set<String> _selectedIds = {};
  final Set<String> _savingIds = {};

  late DateTime _effectiveFrom;
  String _query = '';
  String _branch = 'All';
  String _department = 'All';
  bool _loading = true;
  bool _savingBulk = false;
  bool _didSaveAny = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _effectiveFrom = DateTime(DateTime.now().year, DateTime.now().month, 1);
    _people = widget.employees
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    for (final p in _people) {
      final id = p['id'].toString();
      _controllers[id] = List.generate(9, (_) => TextEditingController(text: '0'));
      _modes[id] = ['none', 'none', 'none', 'none'];
    }
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _commonBasicController.dispose();
    for (final list in _controllers.values) {
      for (final c in list) {
        c.dispose();
      }
    }
    super.dispose();
  }

  String _effectiveKey() =>
      '${_effectiveFrom.year.toString().padLeft(4, '0')}-${_effectiveFrom.month.toString().padLeft(2, '0')}-${_effectiveFrom.day.toString().padLeft(2, '0')}';

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final ids = _people.map((e) => e['id'].toString()).toList();
      if (ids.isEmpty) return;

      try {
        await db.rpc('payroll_apply_due_salary_versions');
      } catch (_) {}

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

      final settled = await Future.wait<dynamic>([
        chunkInFilter(
          'employee_records',
          'user_id,employee_code,branch_id,department_id',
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
        chunkInFilter('salary_structures', '*', 'employee_id'),
      ]);
      if (!mounted) return;

      for (final r in (settled[0] as List<Map<String, dynamic>>)) {
        final p = _people.firstWhere(
          (e) => e['id'].toString() == r['user_id'].toString(),
          orElse: () => {},
        );
        if (p.isNotEmpty) {
          p['employee_code'] = r['employee_code'];
          p['branch_id'] = r['branch_id'];
          p['department_id'] = r['department_id'];
        }
      }
      _branches.clear();
      for (final r in (settled[1] as List<Map<String, dynamic>>)) {
        _branches[r['id'].toString()] = r['name'].toString();
      }
      _departments.clear();
      for (final r in (settled[2] as List<Map<String, dynamic>>)) {
        _departments[r['id'].toString()] = r['name'].toString();
      }
      for (final row in (settled[3] as List<Map<String, dynamic>>)) {
        final id = row['employee_id'].toString();
        if (!_controllers.containsKey(id)) continue;
        final c = _controllers[id]!;
        c[0].text = '${row['basic'] ?? row['basic_salary'] ?? 0}';
        c[1].text = '${row['hra'] ?? 0}';
        c[2].text = '${row['allowances'] ?? 0}';
        c[3].text = '${row['standard_deductions'] ?? row['deductions'] ?? 0}';
        c[4].text =
            '${row['overtime_hourly_rate'] ?? row['overtime_rate'] ?? row['overtime_rate_per_hour'] ?? 0}';
        _original[id] = [
          for (final i in [0, 1, 2, 3]) double.tryParse(c[i].text) ?? 0,
        ];
        _modes[id] = [
          '${row['pf_mode'] ?? 'none'}',
          '${row['esi_mode'] ?? 'none'}',
          '${row['tds_mode'] ?? 'none'}',
          '${row['employer_esi_mode'] ?? 'none'}',
        ];
        c[5].text = '${row['pf_value'] ?? 0}';
        c[6].text = '${row['esi_value'] ?? 0}';
        c[7].text = '${row['tds_value'] ?? 0}';
        c[8].text = '${row['employer_esi_value'] ?? 0}';
      }
    } catch (e) {
      if (mounted) _error = smartHrErrorMessage(e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> get _filteredPeople {
    return _people.where((p) {
      final term =
          '${p['full_name'] ?? ''} ${p['employee_code'] ?? ''}'.toLowerCase();
      return (_query.isEmpty || term.contains(_query)) &&
          (_branch == 'All' || p['branch_id']?.toString() == _branch) &&
          (_department == 'All' || p['department_id']?.toString() == _department);
    }).toList();
  }

  bool _salaryChanged(String id, List<double?> v) {
    final o = _original[id];
    if (o == null) return true;
    for (var i = 0; i < 4; i++) {
      if ((v[i]! - o[i]).abs() > 0.004) return true;
    }
    return false;
  }

  Future<void> _saveSalaryAmounts(String id, List<double?> v) async {
    if (!_salaryChanged(id, v)) return;
    try {
      await db.rpc('payroll_schedule_salary_change', params: {
        'p_employee': id,
        'p_effective_from': _effectiveKey(),
        'p_basic': v[0],
        'p_hra': v[1],
        'p_allowances': v[2],
        'p_deductions': v[3],
        'p_note': 'Salary structure update',
      });
    } catch (e) {
      final text = '$e';
      if (text.contains('payroll_schedule_salary_change') &&
          (text.contains('Could not find') ||
              text.contains('does not exist') ||
              text.contains('PGRST202'))) {
        await db.rpc('payroll_set_salary', params: {
          'p_employee': id,
          'p_basic': v[0],
          'p_hra': v[1],
          'p_allowances': v[2],
          'p_deductions': v[3],
        });
      } else {
        rethrow;
      }
    }
    _original[id] = [v[0]!, v[1]!, v[2]!, v[3]!];
  }

  Future<void> _saveEmployeeRecord(String id) async {
    final c = _controllers[id]!;
    final v = c.map((x) => double.tryParse(x.text.trim())).toList();
    final m = _modes[id]!;
    if (v.any((x) => x == null || !x.isFinite || x < 0) ||
        (m[0] == 'percentage' && v[5]! > 100) ||
        (m[1] == 'percentage' && v[6]! > 100) ||
        (m[2] == 'percentage' && v[7]! > 100) ||
        (m[3] == 'percentage' && v[8]! > 100)) {
      throw Exception('Enter valid non-negative salary values and percentages (0-100).');
    }
    await _saveSalaryAmounts(id, v);
    _didSaveAny = true;
    await db.rpc('payroll_set_overtime_rate', params: {
      'p_employee': id,
      'p_rate': v[4],
    });
    await db.rpc('payroll_set_pf_esi_settings', params: {
      'p_employee': id,
      'p_pf_mode': m[0],
      'p_pf_value': v[5],
      'p_esi_mode': m[1],
      'p_esi_value': v[6],
    });
    await db.rpc('payroll_set_tax_settings', params: {
      'p_employee': id,
      'p_tds_mode': m[2],
      'p_tds_value': v[7],
    });
    await db.rpc('payroll_set_employer_esi_settings', params: {
      'p_employee': id,
      'p_mode': m[3],
      'p_value': v[8],
    });
  }

  Future<void> _saveSingle(Map<String, dynamic> person) async {
    final id = person['id'].toString();
    if (_savingBulk || _savingIds.contains(id)) return;
    setState(() => _savingIds.add(id));
    try {
      await _saveEmployeeRecord(id);
      _didSaveAny = true;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${person['full_name'] ?? 'Employee'} salary settings saved.'),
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

  Future<void> _showSalaryHistory(Map<String, dynamic> person) async {
    final id = person['id'].toString();
    try {
      final rows = List<Map<String, dynamic>>.from(
        await db
            .from('salary_structure_versions')
            .select(
              'effective_from,basic,hra,allowances,standard_deductions',
            )
            .eq('employee_id', id)
            .order('effective_from', ascending: false),
      );
      if (!mounted) return;
      final size = smartHrBulkDialogSize(context, maxWidth: 580, maxHeight: 540);
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          insetPadding: smartHrDialogInsetPadding,
          title: SmartHrDialogHeader(
            icon: Icons.history,
            title: 'Salary History',
            subtitle: '${person['full_name'] ?? 'Employee'}',
          ),
          content: SizedBox(
            width: size.width,
            height: size.height * 0.65,
            child: rows.isEmpty
                ? const Center(child: Text('No salary changes recorded yet.'))
                : Scrollbar(
                    child: ListView(
                      children: [
                        for (final r in rows)
                          Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              dense: true,
                              title: Text(
                                '${r['effective_from']}'.startsWith('2000-01-01')
                                    ? 'Opening salary (before history)'
                                    : 'From ${r['effective_from']}',
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                              subtitle: Text(
                                'Basic ${r['basic']}  |  HRA ${r['hra']}  |  Allowances ${r['allowances']}  |  Deductions ${r['standard_deductions']}',
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(smartHrErrorMessage(e))),
        );
      }
    }
  }

  void _applyCommonBasicToSelected() {
    if (_selectedIds.isEmpty) return;
    final val = double.tryParse(_commonBasicController.text.trim());
    if (val == null || !val.isFinite || val < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid non-negative common basic salary.')),
      );
      return;
    }
    final formatted = val.toStringAsFixed(2).replaceAll(RegExp(r'\.?0+$'), '');
    setState(() {
      for (final id in _selectedIds) {
        _controllers[id]![0].text = formatted;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Applied INR $formatted to ${_selectedIds.length} selected employee(s).',
        ),
      ),
    );
  }

  Future<void> _updateCommonBasicForAllFiltered(
    List<Map<String, dynamic>> filtered,
  ) async {
    if (filtered.isEmpty || _savingBulk) return;
    final val = double.tryParse(_commonBasicController.text.trim());
    if (val == null || !val.isFinite || val < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid non-negative common basic salary.')),
      );
      return;
    }
    final formatted = val.toStringAsFixed(2).replaceAll(RegExp(r'\.?0+$'), '');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const SmartHrDialogHeader(
          icon: Icons.groups,
          title: 'Update Common Basic Salary',
          subtitle: 'Applies basic salary across filtered employees',
        ),
        content: SmartHrDialogWidth(
          maxWidth: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SmartHrDialogInfoCard(
                rows: [
                  ('Employees', '${filtered.length} filtered employee(s)'),
                  ('Basic Salary', 'INR $formatted'),
                  ('Effective From', _effectiveKey()),
                ],
              ),
              const SizedBox(height: 12),
              const SmartHrDialogNotice(
                text:
                    'Each employee keeps their existing HRA, allowances, deductions, OT, PF, ESI & tax values while Basic Salary updates.',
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
    for (final p in filtered) {
      _controllers[p['id'].toString()]![0].text = formatted;
    }
    await _saveBatch(filtered.map((p) => p['id'].toString()).toList());
  }

  Future<void> _saveBatch(List<String> targetIds) async {
    if (targetIds.isEmpty || _savingBulk) return;
    for (final id in targetIds) {
      final v = _controllers[id]!.map((x) => double.tryParse(x.text.trim())).toList();
      final m = _modes[id]!;
      if (v.any((x) => x == null || !x.isFinite || x < 0) ||
          (m[0] == 'percentage' && v[5]! > 100) ||
          (m[1] == 'percentage' && v[6]! > 100) ||
          (m[2] == 'percentage' && v[7]! > 100) ||
          (m[3] == 'percentage' && v[8]! > 100)) {
        final name = _people.firstWhere(
              (p) => p['id'].toString() == id,
              orElse: () => {'full_name': 'Employee'},
            )['full_name'] ??
            'Employee';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Invalid values or percentage >100 for $name.')),
        );
        return;
      }
    }

    setState(() => _savingBulk = true);
    var saved = 0;
    final failures = <String>[];
    final succeeded = <String>{};
    try {
      for (final id in targetIds) {
        if (!mounted) break;
        try {
          await _saveEmployeeRecord(id);
          saved++;
          succeeded.add(id);
          _didSaveAny = true;
        } catch (e) {
          final name = _people.firstWhere(
                (p) => p['id'].toString() == id,
                orElse: () => {'full_name': 'Employee'},
              )['full_name'] ??
              'Employee';
          failures.add('$name: ${smartHrErrorMessage(e)}');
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
                  ? 'Saved salary structure for $saved employee(s).'
                  : '$saved saved; ${failures.length} failed (${failures.first}).',
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredPeople;
    final configuredCount = _people
        .where((p) => (double.tryParse(_controllers[p['id'].toString()]![0].text.trim()) ?? 0) > 0)
        .length;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && mounted) Navigator.pop(context, _didSaveAny);
      },
      child: Theme(
        data: phase19Theme(context),
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Salary Structure (Bulk & Individual)'),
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
                        const SmartHrSectionHeader(
                          title: 'Salary Structure Management',
                          subtitle:
                              'Configure Basic, HRA, Allowances, OT Rate, PF, ESI, and Tax with dated history',
                          icon: Icons.groups,
                        ),
                        const SizedBox(height: 10),
                        if (_error != null)
                          Card(
                            color: const Color(0xFFFEF2F2),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: SelectableText(
                                _error!,
                                style: const TextStyle(color: Color(0xFFB91C1C)),
                              ),
                            ),
                          ),
                        CorporateMetricStrip(items: [
                          CorporateMetricItem(
                            'Active Employees',
                            '${_people.length}',
                            Icons.people_outline,
                            const Color(0xFF0756B8),
                          ),
                          CorporateMetricItem(
                            'Basic Configured',
                            '$configuredCount',
                            Icons.currency_rupee,
                            const Color(0xFF15803D),
                          ),
                          CorporateMetricItem(
                            'Effective Date',
                            _effectiveKey(),
                            Icons.event_outlined,
                            const Color(0xFF008F88),
                          ),
                          CorporateMetricItem(
                            'Selected',
                            '${_selectedIds.length}',
                            Icons.checklist_rounded,
                            const Color(0xFF7C3AED),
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
                                  'Common Salary Update & Effective Date',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    color: SmartHrTheme.inkColor(context),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Salary changes apply from ${_effectiveKey()}. Old salary is preserved in history.',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: SmartHrTheme.mutedInk(context),
                                  ),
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
                                      onPressed: _savingBulk
                                          ? null
                                          : () async {
                                              final picked = await showDatePicker(
                                                context: context,
                                                initialDate: _effectiveFrom,
                                                firstDate: DateTime(2000, 1, 2),
                                                lastDate: DateTime(2100),
                                              );
                                              if (picked != null && mounted) {
                                                setState(
                                                  () => _effectiveFrom = picked,
                                                );
                                              }
                                            },
                                      icon: const Icon(Icons.event, size: 18),
                                      label: Text('Effective: ${_effectiveKey()}'),
                                    ),
                                    SmartHrKeyboardField(
                                      controller: _commonBasicController,
                                      keyboardType:
                                          const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                      decoration: const InputDecoration(
                                        labelText: 'Common basic salary (INR)',
                                        prefixIcon: Icon(Icons.currency_rupee),
                                        isDense: true,
                                      ),
                                    ),
                                    OutlinedButton.icon(
                                      onPressed:
                                          _savingBulk || _selectedIds.isEmpty
                                              ? null
                                              : _applyCommonBasicToSelected,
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
                                          : () => _updateCommonBasicForAllFiltered(
                                                filtered,
                                              ),
                                      icon: const Icon(Icons.done_all, size: 18),
                                      label: Text(
                                        'Update Common Basic for All (${filtered.length})',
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
                                      key: ValueKey('branch-$_branch-${_branches.length}'),
                                      initialValue: (_branch == 'All' || _branches.containsKey(_branch))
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
                                        ..._branches.entries.map(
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
                                      key: ValueKey('dept-$_department-${_departments.length}'),
                                      initialValue: (_department == 'All' || _departments.containsKey(_department))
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
                                        ..._departments.entries.map(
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
                                                  filtered.map((p) => p['id'].toString()),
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
                            subtitle: 'Try adjusting your search or branch/department filter.',
                          )
                        else
                          for (final person in filtered)
                            Builder(
                              builder: (context) {
                                final id = person['id'].toString();
                                final c = _controllers[id]!;
                                final m = _modes[id]!;
                                final rowBusy =
                                    _savingBulk || _savingIds.contains(id);
                                return Card(
                                  margin: const EdgeInsets.only(bottom: 10),
                                  child: ExpansionTile(
                                    leading: Checkbox(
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
                                    title: Wrap(
                                      spacing: 8,
                                      runSpacing: 4,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          '${person['full_name'] ?? 'Employee'}',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w700,
                                            color: SmartHrTheme.inkColor(context),
                                          ),
                                        ),
                                        SmartHrStatusPill(
                                          'Basic: INR ${c[0].text.isEmpty ? '0' : c[0].text}',
                                          color: const Color(0xFF0756B8),
                                        ),
                                      ],
                                    ),
                                    subtitle: Text(
                                      'ID: ${person['employee_code'] ?? 'Not assigned'}  •  HRA: ${c[1].text}  •  Allowances: ${c[2].text}',
                                    ),
                                    childrenPadding: const EdgeInsets.fromLTRB(
                                      16,
                                      4,
                                      16,
                                      14,
                                    ),
                                    children: [
                                      SmartHrResponsiveGrid(
                                        mobileColumns: 2,
                                        tabletColumns: 3,
                                        desktopColumns: 5,
                                        spacing: 10,
                                        runSpacing: 10,
                                        children: [
                                          for (final item in [
                                            (0, 'Basic Salary'),
                                            (1, 'HRA'),
                                            (2, 'Other Allowances'),
                                            (3, 'Standard Deductions'),
                                            (4, 'OT Rate / Hour'),
                                          ])
                                            TextField(
                                              controller: c[item.$1],
                                              keyboardType:
                                                  const TextInputType.numberWithOptions(
                                                decimal: true,
                                              ),
                                              onChanged: (_) =>
                                                  setState(() {}),
                                              decoration: InputDecoration(
                                                labelText: item.$2,
                                                isDense: true,
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 12),
                                      for (final item in [
                                        (0, 'PF', 5),
                                        (1, 'ESI', 6),
                                        (2, 'Tax / TDS', 7),
                                        (3, 'Employer ESI', 8),
                                      ])
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(bottom: 8),
                                          child: LayoutBuilder(
                                            builder: (context, rowBounds) {
                                              final label = Text(
                                                item.$2,
                                                style: const TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              );
                                              final modeDropdown =
                                                  DropdownButtonFormField<String>(
                                                isExpanded: true,
                                                initialValue: const {'none', 'amount', 'percentage'}.contains(m[item.$1])
                                                    ? m[item.$1]
                                                    : 'none',
                                                decoration:
                                                    const InputDecoration(
                                                  isDense: true,
                                                ),
                                                items: const [
                                                  DropdownMenuItem(
                                                    value: 'none',
                                                    child: Text('Off', maxLines: 1, overflow: TextOverflow.ellipsis),
                                                  ),
                                                  DropdownMenuItem(
                                                    value: 'amount',
                                                    child: Text('Amount ₹', maxLines: 1, overflow: TextOverflow.ellipsis),
                                                  ),
                                                  DropdownMenuItem(
                                                    value: 'percentage',
                                                    child: Text('%', maxLines: 1, overflow: TextOverflow.ellipsis),
                                                  ),
                                                ],
                                                onChanged: rowBusy
                                                    ? null
                                                    : (v) => setState(
                                                          () => m[item.$1] =
                                                              v ?? 'none',
                                                        ),
                                              );
                                              final valueField = TextField(
                                                controller: c[item.$3],
                                                keyboardType:
                                                    const TextInputType.numberWithOptions(
                                                  decimal: true,
                                                ),
                                                decoration:
                                                    const InputDecoration(
                                                  labelText: 'Value',
                                                  isDense: true,
                                                ),
                                              );
                                              if (rowBounds.maxWidth < 380) {
                                                return Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    label,
                                                    const SizedBox(height: 6),
                                                    Row(
                                                      children: [
                                                        Expanded(
                                                          flex: 5,
                                                          child: modeDropdown,
                                                        ),
                                                        const SizedBox(width: 8),
                                                        Expanded(
                                                          flex: 6,
                                                          child: valueField,
                                                        ),
                                                      ],
                                                    ),
                                                  ],
                                                );
                                              }
                                              return Row(
                                                children: [
                                                  SizedBox(
                                                    width: 86,
                                                    child: label,
                                                  ),
                                                  SizedBox(
                                                    width: 132,
                                                    child: modeDropdown,
                                                  ),
                                                  const SizedBox(width: 8),
                                                  Expanded(child: valueField),
                                                ],
                                              );
                                            },
                                          ),
                                        ),
                                      Text(
                                        'Percentage PF: Basic | ESI: Basic | Tax: Gross | Employer ESI: same base as ESI (company cost, not deducted)',
                                        style:
                                            Theme.of(context).textTheme.bodySmall,
                                      ),
                                      const SizedBox(height: 10),
                                      SmartHrResponsiveGrid(
                                        mobileColumns: 2,
                                        tabletColumns: 2,
                                        desktopColumns: 2,
                                        spacing: 10,
                                        runSpacing: 10,
                                        children: [
                                          OutlinedButton.icon(
                                            onPressed: () =>
                                                _showSalaryHistory(person),
                                            icon: const Icon(
                                              Icons.history,
                                              size: 18,
                                            ),
                                            label: const Text('Salary history', maxLines: 1, overflow: TextOverflow.ellipsis),
                                          ),
                                          FilledButton.tonalIcon(
                                            onPressed: rowBusy
                                                ? null
                                                : () => _saveSingle(person),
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
                                            label: const Text(
                                              'Save Employee',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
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
