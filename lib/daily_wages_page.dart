import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'corporate_module_ui.dart';
import 'employee_code_lookup.dart';
import 'phase19_theme.dart';
import 'smarthr_dialog_utils.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_theme.dart';

/// Dedicated Daily Wages workspace supporting individual, bulk-selected,
/// and common rate updates across active employees.
class DailyWagesPage extends StatefulWidget {
  const DailyWagesPage({
    super.key,
    this.initialEmployees = const [],
    this.initialCodes = const {},
  });

  final List<Map<String, dynamic>> initialEmployees;
  final Map<String, String> initialCodes;

  @override
  State<DailyWagesPage> createState() => _DailyWagesPageState();
}

class _DailyWagesPageState extends State<DailyWagesPage> {
  final db = Supabase.instance.client;
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _commonRateController = TextEditingController();

  List<Map<String, dynamic>> _people = [];
  Map<String, String> _codes = {};
  Map<String, String> _branchNames = {};
  Map<String, String> _departmentNames = {};
  final Map<String, double> _savedRates = {};
  final Map<String, TextEditingController> _rateControllers = {};
  final Set<String> _selectedIds = {};
  final Set<String> _savingIds = {};

  String _query = '';
  String _branchFilter = 'all';
  String _departmentFilter = 'all';
  String _modeFilter = 'all'; // 'all' | 'daily' | 'fixed'
  bool _loading = true;
  bool _savingBulk = false;
  bool _didSaveAny = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.initialEmployees.isNotEmpty) {
      _people = widget.initialEmployees
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      _codes = Map<String, String>.from(widget.initialCodes);
      for (final p in _people) {
        _controllerFor(p['id'].toString());
      }
    }
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _commonRateController.dispose();
    for (final c in _rateControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _controllerFor(String id) =>
      _rateControllers.putIfAbsent(id, () => TextEditingController(text: '0'));

  String _formatRateInput(double value) {
    if (value <= 0) return '0';
    return value.toStringAsFixed(2).replaceAll(RegExp(r'\.?0+$'), '');
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final active = <Map<String, dynamic>>[];
      for (var offset = 0; ; offset += 500) {
        final batch = List<Map<String, dynamic>>.from(
          await db
              .from('profiles')
              .select('id,full_name')
              .eq('status', 'active')
              .order('full_name')
              .order('id')
              .range(offset, offset + 499),
        );
        active.addAll(batch);
        if (batch.length < 500) break;
      }
      final settled = await Future.wait<dynamic>([
        Future.value(active),
        db
            .from('branches')
            .select('id,name')
            .eq('active', true)
            .order('name')
            .then((v) => List<Map<String, dynamic>>.from(v))
            .catchError((_) => <Map<String, dynamic>>[]),
        db
            .from('departments')
            .select('id,name')
            .eq('active', true)
            .order('name')
            .then((v) => List<Map<String, dynamic>>.from(v))
            .catchError((_) => <Map<String, dynamic>>[]),
      ]);

      final branches = settled[1] as List<Map<String, dynamic>>;
      final departments = settled[2] as List<Map<String, dynamic>>;
      final ids = active.map((e) => e['id'].toString()).toList();

      final nextRates = <String, double>{};
      final nextUnits = <String, Map<String, String?>>{};
      var loadedCodes = Map<String, String>.from(_codes);
      Object? wageReadError;

      if (ids.isNotEmpty) {
        try {
          loadedCodes = await loadAssignedEmployeeCodes(db, ids);
        } catch (_) {}

        for (var i = 0; i < ids.length; i += 100) {
          final batch = ids.skip(i).take(100).toList();
          try {
            final recs = await db
                .from('employee_records')
                .select('user_id,branch_id,department_id')
                .inFilter('user_id', batch);
            for (final r in recs) {
              nextUnits[r['user_id'].toString()] = {
                'branch_id': r['branch_id']?.toString(),
                'department_id': r['department_id']?.toString(),
              };
            }
          } catch (_) {}

          try {
            final wageRows = await db
                .from('employee_daily_wage')
                .select('employee_id,daily_rate')
                .inFilter('employee_id', batch);
            for (final r in wageRows) {
              final empId = r['employee_id'].toString();
              final val = double.tryParse('${r['daily_rate'] ?? 0}') ?? 0.0;
              if (val > 0) nextRates[empId] = val;
            }
          } catch (e) {
            wageReadError ??= e;
          }
        }
      }

      if (!mounted) return;
      for (final p in active) {
        final id = p['id'].toString();
        p['branch_id'] = nextUnits[id]?['branch_id'];
        p['department_id'] = nextUnits[id]?['department_id'];
        if (wageReadError == null) {
          final ctrl = _controllerFor(id);
          ctrl.text = _formatRateInput(nextRates[id] ?? 0);
        }
      }
      setState(() {
        _people = active;
        _codes = loadedCodes;
        _branchNames = {
          for (final b in branches) b['id'].toString(): '${b['name'] ?? '-'}',
        };
        _departmentNames = {
          for (final d in departments) d['id'].toString(): '${d['name'] ?? '-'}',
        };
        _savedRates
          ..clear()
          ..addAll(nextRates);
        _selectedIds.removeWhere((id) => !ids.contains(id));
        if (wageReadError != null) {
          _error =
              'Saved daily wage rates could not be loaded (${smartHrErrorMessage(wageReadError)}). Apply the latest database migration SQL and tap Refresh.';
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Could not load daily wages: ${smartHrErrorMessage(e)}');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _employeeName(Map<String, dynamic> person) =>
      '${person['full_name'] ?? 'Employee'}';

  String _employeeCode(String id) => _codes[id]?.trim().isNotEmpty == true
      ? _codes[id]!.trim()
      : 'ID not assigned';

  bool _isDailyWage(String id) => (_savedRates[id] ?? 0) > 0;

  bool _isModified(String id) {
    final raw = _controllerFor(id).text.trim();
    if (raw.isEmpty) return true;
    final current = double.tryParse(raw);
    if (current == null || !current.isFinite) return true;
    final saved = _savedRates[id] ?? 0;
    return (current - saved).abs() > 0.004;
  }

  List<Map<String, dynamic>> get _filteredPeople {
    return _people.where((p) {
      final id = p['id'].toString();
      final name = _employeeName(p).toLowerCase();
      final code = _employeeCode(id).toLowerCase();
      final b = p['branch_id']?.toString() ?? '';
      final d = p['department_id']?.toString() ?? '';
      final queryOk = _query.isEmpty || name.contains(_query) || code.contains(_query);
      final branchOk = _branchFilter == 'all' ||
          (_branchFilter == '__none__' ? b.isEmpty : b == _branchFilter);
      final deptOk = _departmentFilter == 'all' ||
          (_departmentFilter == '__none__' ? d.isEmpty : d == _departmentFilter);
      final isDw = _isDailyWage(id);
      final modeOk = _modeFilter == 'all' ||
          (_modeFilter == 'daily' && isDw) ||
          (_modeFilter == 'fixed' && !isDw);
      return queryOk && branchOk && deptOk && modeOk;
    }).toList();
  }

  double? _parseValidRate(String raw) {
    final v = double.tryParse(raw.trim());
    if (v == null || !v.isFinite || v < 0 || v > 1000000) return null;
    return v;
  }

  Future<void> _saveSingle(Map<String, dynamic> person, {double? overrideRate}) async {
    final id = person['id'].toString();
    if (_savingBulk || _savingIds.contains(id)) return;
    final value = overrideRate ?? _parseValidRate(_controllerFor(id).text);
    if (value == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid daily rate between 0 and 1000000.')),
      );
      return;
    }
    setState(() => _savingIds.add(id));
    try {
      await db.rpc('payroll_set_daily_wage', params: {
        'p_employee': id,
        'p_daily_rate': value,
      });
      _didSaveAny = true;
      if (!mounted) return;
      setState(() {
        if (value <= 0) {
          _savedRates.remove(id);
        } else {
          _savedRates[id] = value;
        }
        _controllerFor(id).text = _formatRateInput(value);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            value <= 0
                ? '${_employeeName(person)} switched to Monthly Fixed salary.'
                : '${_employeeName(person)} daily rate saved: INR ${value.toStringAsFixed(2)}',
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save ${_employeeName(person)}: ${smartHrErrorMessage(e)}')),
        );
      }
    } finally {
      if (mounted) setState(() => _savingIds.remove(id));
    }
  }

  void _applyCommonToSelected() {
    if (_selectedIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select at least one employee first.')),
      );
      return;
    }
    final rate = _parseValidRate(_commonRateController.text);
    if (rate == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid common rate (0 to 1000000).')),
      );
      return;
    }
    final formatted = _formatRateInput(rate);
    setState(() {
      for (final id in _selectedIds) {
        _controllerFor(id).text = formatted;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Applied INR $formatted to ${_selectedIds.length} selected employee(s). Tap Save Selected to confirm.',
        ),
      ),
    );
  }

  Future<void> _updateCommonForAllFiltered(List<Map<String, dynamic>> filtered) async {
    if (filtered.isEmpty || _savingBulk) return;
    final rate = _parseValidRate(_commonRateController.text);
    if (rate == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid common daily rate (0 to 1000000).')),
      );
      return;
    }
    final scopeLabel = _query.isEmpty &&
            _branchFilter == 'all' &&
            _departmentFilter == 'all' &&
            _modeFilter == 'all'
        ? 'all ${filtered.length} active employee(s)'
        : '${filtered.length} filtered employee(s)';
    final confirmed = await showSmartHrGlassDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const SmartHrDialogHeader(
          icon: Icons.currency_rupee,
          title: 'Update Common Daily Rate',
          subtitle: 'Applies the same rate to multiple employees at once',
        ),
        content: SmartHrDialogWidth(
          maxWidth: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SmartHrDialogInfoCard(
                rows: [
                  ('Target Group', scopeLabel),
                  (
                    'Common Rate',
                    rate <= 0
                        ? 'INR 0 (Switch to Monthly Fixed Salary)'
                        : 'INR ${rate.toStringAsFixed(2)} / day',
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const SmartHrDialogNotice(
                text: 'This immediately saves the common daily rate for every employee in the target list above.',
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
    await _saveBatch(
      filtered.map((p) => (p, rate)).toList(),
      clearSavedFromSelection: false,
    );
  }

  Future<void> _saveSelected() async {
    if (_selectedIds.isEmpty || _savingBulk) return;
    final entries = <(Map<String, dynamic>, double)>[];
    for (final p in _people) {
      final id = p['id'].toString();
      if (!_selectedIds.contains(id)) continue;
      final raw = _controllerFor(id).text.trim();
      final rate = _parseValidRate(raw);
      if (rate == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Enter a valid rate (0-1000000) for ${_employeeName(p)}.')),
        );
        return;
      }
      entries.add((p, rate));
    }
    await _saveBatch(entries, clearSavedFromSelection: true);
  }

  Future<void> _saveModifiedOnly() async {
    if (_savingBulk) return;
    final entries = <(Map<String, dynamic>, double)>[];
    for (final p in _people) {
      final id = p['id'].toString();
      if (!_isModified(id)) continue;
      final rate = _parseValidRate(_controllerFor(id).text);
      if (rate == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Invalid rate entered for ${_employeeName(p)}.')),
        );
        return;
      }
      entries.add((p, rate));
    }
    if (entries.isEmpty) return;
    await _saveBatch(entries, clearSavedFromSelection: true);
  }

  Future<void> _saveBatch(
    List<(Map<String, dynamic>, double)> entries, {
    required bool clearSavedFromSelection,
  }) async {
    if (entries.isEmpty) return;
    setState(() => _savingBulk = true);
    var saved = 0;
    final failures = <String>[];
    final succeededIds = <String>{};
    try {
      for (final (person, rate) in entries) {
        if (!mounted) break;
        final id = person['id'].toString();
        try {
          await db.rpc('payroll_set_daily_wage', params: {
            'p_employee': id,
            'p_daily_rate': rate,
          });
          saved++;
          succeededIds.add(id);
          _didSaveAny = true;
          if (rate <= 0) {
            _savedRates.remove(id);
          } else {
            _savedRates[id] = rate;
          }
          if (mounted) _controllerFor(id).text = _formatRateInput(rate);
        } catch (e) {
          failures.add('${_employeeName(person)}: ${smartHrErrorMessage(e)}');
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _savingBulk = false;
          if (clearSavedFromSelection) {
            _selectedIds.removeAll(succeededIds);
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              failures.isEmpty
                  ? 'Daily wages updated for $saved employee(s).'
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
    final dailyCount = _people.where((p) => _isDailyWage(p['id'].toString())).length;
    final fixedCount = _people.length - dailyCount;
    final modifiedCount = _people.where((p) => _isModified(p['id'].toString())).length;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && mounted) Navigator.pop(context, _didSaveAny);
      },
      child: Theme(
        data: phase19Theme(context),
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Daily Wages'),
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
          body: _loading && _people.isEmpty
              ? const SmartHrSkeletonLoader.page(rows: 6)
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1080),
                    child: ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        const SmartHrSectionHeader(
                          title: 'Daily Wages Management',
                          subtitle:
                              'Update common rates across employees, bulk-edit selected staff, or adjust per employee',
                          icon: Icons.currency_rupee_rounded,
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
                            'Daily Wage Active',
                            '$dailyCount',
                            Icons.currency_rupee_rounded,
                            const Color(0xFF15803D),
                          ),
                          CorporateMetricItem(
                            'Monthly Fixed',
                            '$fixedCount',
                            Icons.account_balance_wallet_outlined,
                            const Color(0xFF64748B),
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
                                Row(children: [
                                  Container(
                                    padding: const EdgeInsets.all(9),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFEAF3FF),
                                      borderRadius: BorderRadius.circular(11),
                                    ),
                                    child: const Icon(
                                      Icons.groups_2_outlined,
                                      color: Color(0xFF0756B8),
                                      size: 20,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Common & Bulk Daily Rate Update',
                                          style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w800,
                                            color: SmartHrTheme.inkColor(context),
                                          ),
                                        ),
                                        Text(
                                          'Enter 0 to switch employees back to Monthly Fixed salary',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: SmartHrTheme.mutedInk(context),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ]),
                                const SizedBox(height: 14),
                                SmartHrResponsiveGrid(
                                  mobileColumns: 1,
                                  tabletColumns: 2,
                                  desktopColumns: 2,
                                  spacing: 10,
                                  runSpacing: 10,
                                  children: [
                                    SmartHrKeyboardField(
                                      controller: _commonRateController,
                                      keyboardType: const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                      decoration: const InputDecoration(
                                        labelText: 'Common Daily Rate (INR)',
                                        hintText: 'e.g. 650 or 0',
                                        prefixIcon: Icon(Icons.currency_rupee),
                                      ),
                                    ),
                                    OutlinedButton.icon(
                                      onPressed: _savingBulk ? null : _applyCommonToSelected,
                                      icon: const Icon(Icons.fact_check_outlined, size: 18),
                                      label: Text('Apply to Selected (${_selectedIds.length})'),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                SizedBox(
                                  width: double.infinity,
                                  child: FilledButton.icon(
                                    onPressed: _savingBulk || filtered.isEmpty
                                        ? null
                                        : () => _updateCommonForAllFiltered(filtered),
                                    icon: _savingBulk
                                        ? const SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.white,
                                            ),
                                          )
                                        : const Icon(Icons.done_all, size: 18),
                                    label: Text(
                                      'Update Common Rate for All (${filtered.length})',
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
                                      initialValue: _branchFilter == 'all' ||
                                              _branchFilter == '__none__' ||
                                              _branchNames.containsKey(_branchFilter)
                                          ? _branchFilter
                                          : 'all',
                                      isExpanded: true,
                                      decoration: const InputDecoration(
                                        labelText: 'Branch',
                                        isDense: true,
                                      ),
                                      items: [
                                        const DropdownMenuItem(
                                          value: 'all',
                                          child: Text('All branches', maxLines: 1, overflow: TextOverflow.ellipsis),
                                        ),
                                        const DropdownMenuItem(
                                          value: '__none__',
                                          child: Text('Unassigned branch', maxLines: 1, overflow: TextOverflow.ellipsis),
                                        ),
                                        for (final b in _branchNames.entries)
                                          DropdownMenuItem(
                                            value: b.key,
                                            child: Text(
                                              b.value,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                      ],
                                      onChanged: (v) =>
                                          setState(() => _branchFilter = v ?? 'all'),
                                    ),
                                    DropdownButtonFormField<String>(
                                      initialValue: _departmentFilter == 'all' ||
                                              _departmentFilter == '__none__' ||
                                              _departmentNames.containsKey(_departmentFilter)
                                          ? _departmentFilter
                                          : 'all',
                                      isExpanded: true,
                                      decoration: const InputDecoration(
                                        labelText: 'Department',
                                        isDense: true,
                                      ),
                                      items: [
                                        const DropdownMenuItem(
                                          value: 'all',
                                          child: Text('All departments', maxLines: 1, overflow: TextOverflow.ellipsis),
                                        ),
                                        const DropdownMenuItem(
                                          value: '__none__',
                                          child: Text('Unassigned department', maxLines: 1, overflow: TextOverflow.ellipsis),
                                        ),
                                        for (final d in _departmentNames.entries)
                                          DropdownMenuItem(
                                            value: d.key,
                                            child: Text(
                                              d.value,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                      ],
                                      onChanged: (v) =>
                                          setState(() => _departmentFilter = v ?? 'all'),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                SmartHrSingleRowSegmentBar<String>(
                                  selected: _modeFilter,
                                  options: [
                                    SmartHrSegmentOption(
                                      value: 'all',
                                      label: 'All (${_people.length})',
                                    ),
                                    SmartHrSegmentOption(
                                      value: 'daily',
                                      label: 'Daily ($dailyCount)',
                                    ),
                                    SmartHrSegmentOption(
                                      value: 'fixed',
                                      label: 'Fixed ($fixedCount)',
                                    ),
                                  ],
                                  onSelected: (v) =>
                                      setState(() => _modeFilter = v),
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  crossAxisAlignment: WrapCrossAlignment.center,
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
                                      label: Text('Select all filtered (${filtered.length})'),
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
                            subtitle: 'Try adjusting your search text, branch, or mode filter.',
                          )
                        else
                          for (final person in filtered)
                            Builder(
                              builder: (context) {
                                final id = person['id'].toString();
                                final saved = _savedRates[id] ?? 0;
                                final isDw = saved > 0;
                                final edited = _isModified(id);
                                final rowBusy = _savingBulk || _savingIds.contains(id);
                                final bName = _branchNames[person['branch_id']?.toString() ?? ''];
                                final dName =
                                    _departmentNames[person['department_id']?.toString() ?? ''];
                                final unitSubtitle = [
                                  _employeeCode(id),
                                  if (bName != null) bName,
                                  if (dName != null) dName,
                                ].join(' • ');

                                return Card(
                                  margin: const EdgeInsets.only(bottom: 10),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 12,
                                    ),
                                    child: LayoutBuilder(
                                      builder: (ctx, box) {
                                        final narrow = box.maxWidth < 620;
                                        final infoRow = Row(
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
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Wrap(
                                                    spacing: 8,
                                                    runSpacing: 4,
                                                    crossAxisAlignment:
                                                        WrapCrossAlignment.center,
                                                    children: [
                                                      Text(
                                                        _employeeName(person),
                                                        style: TextStyle(
                                                          fontSize: 15,
                                                          fontWeight: FontWeight.w700,
                                                          color: SmartHrTheme.inkColor(context),
                                                        ),
                                                      ),
                                                      SmartHrStatusPill(
                                                        isDw
                                                            ? 'Daily: INR ${_formatRateInput(saved)}/day'
                                                            : 'Monthly Fixed',
                                                        color: isDw
                                                            ? const Color(0xFF16A34A)
                                                            : SmartHrTheme.mutedInk(context),
                                                      ),
                                                      if (edited)
                                                        const SmartHrStatusPill(
                                                          'Unsaved change',
                                                          color: Color(0xFFD97706),
                                                        ),
                                                    ],
                                                  ),
                                                  const SizedBox(height: 3),
                                                  Text(
                                                    unitSubtitle,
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

                                        final rateControls = Wrap(
                                          spacing: 8,
                                          runSpacing: 8,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            SizedBox(
                                              width: narrow ? 155 : 170,
                                              child: SmartHrKeyboardField(
                                                controller: _controllerFor(id),
                                                keyboardType:
                                                    const TextInputType.numberWithOptions(
                                                  decimal: true,
                                                ),
                                                onChanged: (_) => setState(() {}),
                                                decoration: const InputDecoration(
                                                  labelText: 'Daily Rate (INR)',
                                                  isDense: true,
                                                ),
                                              ),
                                            ),
                                            FilledButton.tonalIcon(
                                              onPressed: rowBusy
                                                  ? null
                                                  : () => _saveSingle(person),
                                              icon: _savingIds.contains(id)
                                                  ? const SizedBox(
                                                      width: 15,
                                                      height: 15,
                                                      child: CircularProgressIndicator(
                                                        strokeWidth: 2,
                                                      ),
                                                    )
                                                  : const Icon(Icons.save_outlined, size: 18),
                                              label: const Text('Save'),
                                            ),
                                            if (isDw)
                                              IconButton(
                                                tooltip: 'Switch to Monthly Fixed (INR 0)',
                                                onPressed: rowBusy
                                                    ? null
                                                    : () => _saveSingle(
                                                          person,
                                                          overrideRate: 0,
                                                        ),
                                                icon: const Icon(
                                                  Icons.restart_alt,
                                                  color: Color(0xFF64748B),
                                                ),
                                              ),
                                          ],
                                        );

                                        if (narrow) {
                                          return Column(
                                            crossAxisAlignment: CrossAxisAlignment.stretch,
                                            children: [
                                              infoRow,
                                              const SizedBox(height: 10),
                                              rateControls,
                                            ],
                                          );
                                        }
                                        return Row(
                                          children: [
                                            Expanded(child: infoRow),
                                            const SizedBox(width: 12),
                                            rateControls,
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
                        'Selected: ${_selectedIds.length}  •  Unsaved edits: $modifiedCount',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: SmartHrTheme.inkColor(context),
                        ),
                      ),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          if (modifiedCount > 0)
                            OutlinedButton.icon(
                              onPressed: _savingBulk ? null : _saveModifiedOnly,
                              icon: const Icon(Icons.edit_note, size: 18),
                              label: Text('Save Edits ($modifiedCount)'),
                            ),
                          FilledButton.icon(
                            onPressed: _savingBulk || _selectedIds.isEmpty
                                ? null
                                : _saveSelected,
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
                            label: Text('Save Selected (${_selectedIds.length})'),
                          ),
                        ],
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
