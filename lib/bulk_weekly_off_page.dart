import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'corporate_module_ui.dart';
import 'phase19_theme.dart';
import 'smarthr_dialog_utils.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_theme.dart';

/// Dedicated full-page workspace for configuring individual, bulk-selected,
/// or common recurring weekly off days across active employees.
class BulkWeeklyOffPage extends StatefulWidget {
  const BulkWeeklyOffPage({
    super.key,
    required this.activePeople,
  });

  final List<Map<String, dynamic>> activePeople;

  @override
  State<BulkWeeklyOffPage> createState() => _BulkWeeklyOffPageState();
}

class _BulkWeeklyOffPageState extends State<BulkWeeklyOffPage> {
  static const List<String> _labels = [
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
    'Sun',
  ];

  final client = Supabase.instance.client;
  final TextEditingController _searchController = TextEditingController();

  late List<Map<String, dynamic>> _people;
  final Map<String, Set<int>> _values = {};
  final Map<String, Set<int>> _savedValues = {};
  final Set<int> _commonDays = {};
  final Set<String> _selectedIds = {};
  final Set<String> _savingIds = {};
  final Map<String, String> _branchOptions = {};
  final Map<String, String> _departmentOptions = {};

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
    _people = widget.activePeople
        .map((p) => Map<String, dynamic>.from(p))
        .toList();
    for (final p in _people) {
      final id = p['id'].toString();
      _values[id] = <int>{};
      _savedValues[id] = <int>{};
      final row = p['employee_records'];
      if (row is Map) {
        if (row['employee_code'] != null) p['employee_code'] = row['employee_code'];
        final b = row['branch_id']?.toString();
        final d = row['department_id']?.toString();
        if (b != null) _branchOptions[b] = b;
        if (d != null) _departmentOptions[d] = d;
      }
    }
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final ids = _people.map((p) => p['id'].toString()).toList();
      final weeklyOffFuture = () async {
        final rows = <dynamic>[];
        for (var i = 0; i < ids.length; i += 100) {
          final chunk = ids.skip(i).take(100).toList();
          final batch = await client
              .from('employee_weekly_off')
              .select('employee_id,weekdays')
              .inFilter('employee_id', chunk);
          rows.addAll(batch as List);
        }
        return rows;
      }();
      final futures = <Future<dynamic>>[
        weeklyOffFuture,
        client
            .from('branches')
            .select('id,name')
            .then((v) => List<Map<String, dynamic>>.from(v))
            .catchError((_) => <Map<String, dynamic>>[]),
        client
            .from('departments')
            .select('id,name')
            .then((v) => List<Map<String, dynamic>>.from(v))
            .catchError((_) => <Map<String, dynamic>>[]),
      ];
      final res = await Future.wait(futures);
      for (final row in (res[0] as List)) {
        final id = row['employee_id'].toString();
        final days = row['weekdays'];
        if (_values.containsKey(id) && days is List) {
          final parsed = days
              .whereType<num>()
              .where((d) => d >= 1 && d <= 7)
              .map((d) => d.toInt())
              .toSet();
          _values[id]!
            ..clear()
            ..addAll(parsed);
          _savedValues[id]!
            ..clear()
            ..addAll(parsed);
        }
      }
      for (final row in (res[1] as List<Map<String, dynamic>>)) {
        _branchOptions[row['id'].toString()] = row['name'].toString();
      }
      for (final row in (res[2] as List<Map<String, dynamic>>)) {
        _departmentOptions[row['id'].toString()] = row['name'].toString();
      }
    } catch (e) {
      if (mounted) {
        _error = 'Could not load weekly-off settings: ${smartHrErrorMessage(e)}';
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> get _filteredPeople {
    return _people.where((p) {
      final rec = p['employee_records'];
      final code =
          rec is Map ? '${rec['employee_code'] ?? ''}' : '${p['employee_code'] ?? ''}';
      final b = rec is Map ? rec['branch_id']?.toString() : null;
      final d = rec is Map ? rec['department_id']?.toString() : null;
      return (_query.isEmpty ||
              '${p['full_name'] ?? ''} $code'.toLowerCase().contains(_query)) &&
          (_branch == 'All' || b == _branch) &&
          (_department == 'All' || d == _department);
    }).toList();
  }

  String _formatDays(Set<int> days) {
    if (days.isEmpty) return 'No weekly off';
    final sorted = days.toList()..sort();
    return sorted.map((d) => _labels[d - 1]).join(', ');
  }

  Future<void> _saveSingle(Map<String, dynamic> p) async {
    final id = p['id'].toString();
    if (_savingBulk || _savingIds.contains(id)) return;
    setState(() => _savingIds.add(id));
    try {
      final days = _values[id]!.toList()..sort();
      await client.rpc('hr_set_employee_weekly_off', params: {
        'p_employee_id': id,
        'p_weekdays': days,
      });
      _didSaveAny = true;
      if (!mounted) return;
      setState(() {
        _savedValues[id]!
          ..clear()
          ..addAll(days);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${p['full_name'] ?? 'Employee'} weekly off saved.'),
        ),
      );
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
    setState(() {
      for (final id in _selectedIds) {
        _values[id]!
          ..clear()
          ..addAll(_commonDays);
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Applied (${_formatDays(_commonDays)}) to ${_selectedIds.length} selected employee(s). Tap Save Selected to confirm.',
        ),
      ),
    );
  }

  Future<void> _updateCommonForAllFiltered(List<Map<String, dynamic>> filtered) async {
    if (filtered.isEmpty || _savingBulk) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const SmartHrDialogHeader(
          icon: Icons.event_repeat,
          title: 'Update Common Weekly Off Days',
          subtitle: 'Applies the selected days across multiple employees',
        ),
        content: SmartHrDialogWidth(
          maxWidth: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SmartHrDialogInfoCard(
                rows: [
                  ('Target Group', '${filtered.length} filtered employee(s)'),
                  ('Weekly Off Days', _formatDays(_commonDays)),
                ],
              ),
              const SizedBox(height: 12),
              const SmartHrDialogNotice(
                text:
                    'This saves the selected recurring weekly off days immediately for all employees shown in the filtered list.',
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
    final previous = <String, Set<int>>{};
    for (final p in filtered) {
      final id = p['id'].toString();
      previous[id] = Set<int>.from(_values[id] ?? const {});
      _values[id]!
        ..clear()
        ..addAll(_commonDays);
    }
    await _saveBatch(
      filtered.map((p) => p['id'].toString()).toList(),
      revertOnFailure: previous,
    );
  }

  Future<void> _saveBatch(
    List<String> targetIds, {
    Map<String, Set<int>>? revertOnFailure,
  }) async {
    if (targetIds.isEmpty || _savingBulk) return;
    setState(() => _savingBulk = true);
    var saved = 0;
    final failures = <String>[];
    final succeeded = <String>{};
    try {
      for (final id in targetIds) {
        if (!mounted) break;
        try {
          final days = _values[id]!.toList()..sort();
          await client.rpc('hr_set_employee_weekly_off', params: {
            'p_employee_id': id,
            'p_weekdays': days,
          });
          saved++;
          succeeded.add(id);
          _didSaveAny = true;
          _savedValues[id]!
            ..clear()
            ..addAll(days);
        } catch (e) {
          if (revertOnFailure != null && revertOnFailure.containsKey(id)) {
            _values[id]!
              ..clear()
              ..addAll(revertOnFailure[id]!);
          }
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
                  ? 'Weekly off updated for $saved employee(s).'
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
    final assignedCount =
        _savedValues.values.where((days) => days.isNotEmpty).length;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && mounted) Navigator.pop(context, _didSaveAny);
      },
      child: Theme(
        data: phase19Theme(context),
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Bulk Weekly Off Assignment'),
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
                          title: 'Weekly Off Management',
                          subtitle:
                              'Assign common weekly off days to all or selected staff, or edit per employee',
                          icon: Icons.event_repeat,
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
                            'Weekly Off Configured',
                            '$assignedCount',
                            Icons.event_available_outlined,
                            const Color(0xFF15803D),
                          ),
                          CorporateMetricItem(
                            'No Weekly Off',
                            '${_people.length - assignedCount}',
                            Icons.event_busy_outlined,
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
                                const Text(
                                  'Common Weekly Off Days',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF10294B),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                const Text(
                                  'Pick recurring weekly off days to apply to selected or filtered employees.',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: [
                                    for (var i = 0; i < 7; i++)
                                      FilterChip(
                                        label: Text(_labels[i]),
                                        selected: _commonDays.contains(i + 1),
                                        onSelected: _savingBulk
                                            ? null
                                            : (v) => setState(
                                                  () => v
                                                      ? _commonDays.add(i + 1)
                                                      : _commonDays.remove(i + 1),
                                                ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Wrap(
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
                                        'Update Common Days for All (${filtered.length})',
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
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 10,
                                  children: [
                                    SizedBox(
                                      width: 240,
                                      child: SmartHrKeyboardField(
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
                                    ),
                                    SizedBox(
                                      width: 200,
                                      child: DropdownButtonFormField<String>(
                                        initialValue: _branch,
                                        isExpanded: true,
                                        decoration: const InputDecoration(
                                          labelText: 'Branch',
                                          isDense: true,
                                        ),
                                        items: [
                                          const DropdownMenuItem(
                                            value: 'All',
                                            child: Text('All branches'),
                                          ),
                                          ..._branchOptions.entries.map(
                                            (e) => DropdownMenuItem(
                                              value: e.key,
                                              child: Text(
                                                e.value,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                          ),
                                        ],
                                        onChanged: (v) => setState(
                                          () => _branch = v ?? 'All',
                                        ),
                                      ),
                                    ),
                                    SizedBox(
                                      width: 200,
                                      child: DropdownButtonFormField<String>(
                                        initialValue: _department,
                                        isExpanded: true,
                                        decoration: const InputDecoration(
                                          labelText: 'Department',
                                          isDense: true,
                                        ),
                                        items: [
                                          const DropdownMenuItem(
                                            value: 'All',
                                            child: Text('All departments'),
                                          ),
                                          ..._departmentOptions.entries.map(
                                            (e) => DropdownMenuItem(
                                              value: e.key,
                                              child: Text(
                                                e.value,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                          ),
                                        ],
                                        onChanged: (v) => setState(
                                          () => _department = v ?? 'All',
                                        ),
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
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF10294B),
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
                          for (final p in filtered)
                            Builder(
                              builder: (context) {
                                final id = p['id'].toString();
                                final rec = p['employee_records'];
                                final code = rec is Map
                                    ? '${rec['employee_code'] ?? 'Not assigned'}'
                                    : '${p['employee_code'] ?? 'Not assigned'}';
                                final rowBusy =
                                    _savingBulk || _savingIds.contains(id);
                                return Card(
                                  margin: const EdgeInsets.only(bottom: 10),
                                  child: Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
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
                                                  Wrap(
                                                    spacing: 8,
                                                    runSpacing: 4,
                                                    crossAxisAlignment:
                                                        WrapCrossAlignment.center,
                                                    children: [
                                                      Text(
                                                        '${p['full_name'] ?? 'Employee'}',
                                                        style: const TextStyle(
                                                          fontSize: 15,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          color:
                                                              Color(0xFF10294B),
                                                        ),
                                                      ),
                                                      SmartHrStatusPill(
                                                        _formatDays(
                                                          _savedValues[id]!,
                                                        ),
                                                        color: _savedValues[id]!
                                                                .isEmpty
                                                            ? const Color(
                                                                0xFF64748B,
                                                              )
                                                            : const Color(
                                                                0xFF0D9488,
                                                              ),
                                                      ),
                                                    ],
                                                  ),
                                                  Text(
                                                    'ID: $code',
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      color: Color(0xFF64748B),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            FilledButton.tonalIcon(
                                              onPressed: rowBusy
                                                  ? null
                                                  : () => _saveSingle(p),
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
                                        const SizedBox(height: 8),
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 6,
                                          children: [
                                            for (var i = 0; i < 7; i++)
                                              FilterChip(
                                                label: Text(_labels[i]),
                                                selected:
                                                    _values[id]!.contains(i + 1),
                                                onSelected: rowBusy
                                                    ? null
                                                    : (v) => setState(
                                                          () => v
                                                              ? _values[id]!
                                                                  .add(i + 1)
                                                              : _values[id]!
                                                                  .remove(i + 1),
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
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: Color(0xFFDCE7F5))),
              boxShadow: [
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
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF10294B),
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
