import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'corporate_module_ui.dart';
import 'phase19_theme.dart';
import 'smarthr_dialog_utils.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_theme.dart';

/// Dedicated full-page workspace for bulk and common shift assignments
/// (both one-off dated shifts and recurring default shifts).
class BulkShiftAssignmentPage extends StatefulWidget {
  const BulkShiftAssignmentPage({
    super.key,
    this.initialEmployees = const [],
    this.initialTemplates = const [],
    this.initialBranches = const {},
    this.initialDepartments = const {},
    this.initialDate,
    this.onOpenRoster,
  });

  final List<Map<String, dynamic>> initialEmployees;
  final List<Map<String, dynamic>> initialTemplates;
  final Map<String, String> initialBranches;
  final Map<String, String> initialDepartments;
  final DateTime? initialDate;
  final VoidCallback? onOpenRoster;

  @override
  State<BulkShiftAssignmentPage> createState() =>
      _BulkShiftAssignmentPageState();
}

class _BulkShiftAssignmentPageState extends State<BulkShiftAssignmentPage> {
  final api = Supabase.instance.client;
  final TextEditingController _searchController = TextEditingController();

  List<Map<String, dynamic>> _employees = [];
  List<Map<String, dynamic>> _templates = [];
  Map<String, String> _branchLabels = {};
  Map<String, String> _departmentLabels = {};
  final Map<String, String> _currentDefaultShiftName = {};
  final Map<String, String> _assignmentsByEmployee = {};
  final Set<String> _selectedIds = {};
  final Set<String> _savingIds = {};

  late DateTime _workDate;
  String _query = '';
  String _branch = 'All';
  String _department = 'All';
  String? _commonShift;
  bool _recurring = false;
  bool _loading = true;
  bool _savingBulk = false;
  bool _didSaveAny = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _workDate = widget.initialDate ?? DateTime.now();
    _employees = widget.initialEmployees
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    _templates = widget.initialTemplates
        .map((t) => Map<String, dynamic>.from(t))
        .toList();
    _branchLabels = Map<String, String>.from(widget.initialBranches);
    _departmentLabels = Map<String, String>.from(widget.initialDepartments);
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _dateString(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String _shiftName(dynamic id) {
    for (final t in _templates) {
      if (t['id']?.toString() == id?.toString()) {
        return t['name']?.toString() ?? 'Shift';
      }
    }
    return 'Shift';
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = _employees.isEmpty || _templates.isEmpty;
      _error = null;
    });
    try {
      final base = await Future.wait<dynamic>([
        api
            .from('shift_templates')
            .select('id,name,start_time,end_time,grace_minutes')
            .order('name'),
        api
            .from('profiles')
            .select('id,full_name,status')
            .eq('status', 'active')
            .order('full_name'),
        api.from('employee_default_shifts').select('employee_id,shift_id'),
        api
            .from('branches')
            .select('id,name')
            .then((v) => List<Map<String, dynamic>>.from(v))
            .catchError((_) => <Map<String, dynamic>>[]),
        api
            .from('departments')
            .select('id,name')
            .then((v) => List<Map<String, dynamic>>.from(v))
            .catchError((_) => <Map<String, dynamic>>[]),
      ]);

      final templates = List<Map<String, dynamic>>.from(base[0] as List);
      final people = List<Map<String, dynamic>>.from(base[1] as List);
      final defaults = List<Map<String, dynamic>>.from(base[2] as List);
      final branches = base[3] as List<Map<String, dynamic>>;
      final depts = base[4] as List<Map<String, dynamic>>;

      if (people.isNotEmpty) {
        final byId = {for (final p in people) p['id'].toString(): p};
        final ids = byId.keys.toList();
        for (var i = 0; i < ids.length; i += 100) {
          final batch = ids.skip(i).take(100).toList();
          try {
            final recs = await api
                .from('employee_records')
                .select('user_id,employee_code,branch_id,department_id')
                .inFilter('user_id', batch);
            for (final r in recs) {
              final person = byId[r['user_id'].toString()];
              if (person != null) {
                person['employee_code'] = r['employee_code'];
                person['branch_id'] = r['branch_id'];
                person['department_id'] = r['department_id'];
              }
            }
          } catch (_) {}
        }
      }

      final templateNames = {
        for (final t in templates) t['id'].toString(): t['name'].toString(),
      };
      final nextDefaults = <String, String>{};
      for (final d in defaults) {
        final eid = d['employee_id'].toString();
        final sid = d['shift_id']?.toString();
        if (sid != null && templateNames.containsKey(sid)) {
          nextDefaults[eid] = templateNames[sid]!;
        }
      }

      if (!mounted) return;
      final activeIds = people.map((p) => p['id'].toString()).toSet();
      final templateIds = templates.map((t) => t['id'].toString()).toSet();
      setState(() {
        _templates = templates;
        _employees = people;
        _branchLabels = {
          for (final b in branches) b['id'].toString(): b['name'].toString(),
        };
        _departmentLabels = {
          for (final d in depts) d['id'].toString(): d['name'].toString(),
        };
        _currentDefaultShiftName
          ..clear()
          ..addAll(nextDefaults);
        _assignmentsByEmployee.removeWhere(
          (eid, sid) => !activeIds.contains(eid) || !templateIds.contains(sid),
        );
        _selectedIds.retainAll(activeIds);
        if (_commonShift != null && !templateIds.contains(_commonShift)) {
          _commonShift = null;
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = smartHrErrorMessage(e));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> get _filteredEmployees {
    return _employees.where((p) {
      final term =
          '${p['full_name'] ?? ''} ${p['employee_code'] ?? ''}'.toLowerCase();
      return (_query.isEmpty || term.contains(_query)) &&
          (_branch == 'All' || p['branch_id']?.toString() == _branch) &&
          (_department == 'All' || p['department_id']?.toString() == _department);
    }).toList();
  }

  Future<void> _saveSingle(Map<String, dynamic> person) async {
    final id = person['id'].toString();
    final shift = _assignmentsByEmployee[id];
    if (shift == null || _savingBulk || _savingIds.contains(id)) return;
    setState(() => _savingIds.add(id));
    try {
      if (_recurring) {
        await api.rpc('set_employee_default_shift', params: {
          'p_employee': id,
          'p_shift': shift,
          'p_effective_from': _dateString(_workDate),
        });
      } else {
        await api.rpc('assign_shift', params: {
          'p_employee': id,
          'p_shift': shift,
          'p_date': _dateString(_workDate),
        });
      }
      _didSaveAny = true;
      if (!mounted) return;
      setState(() {
        if (_recurring) _currentDefaultShiftName[id] = _shiftName(shift);
        _assignmentsByEmployee.remove(id);
        _selectedIds.remove(id);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${person['full_name'] ?? 'Employee'} shift saved.'),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Shift save failed: ${smartHrErrorMessage(e)}')),
        );
      }
    } finally {
      if (mounted) setState(() => _savingIds.remove(id));
    }
  }

  void _applyCommonToSelected() {
    if (_commonShift == null || _selectedIds.isEmpty) return;
    setState(() {
      for (final id in _selectedIds) {
        _assignmentsByEmployee[id] = _commonShift!;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Applied ${_shiftName(_commonShift)} to ${_selectedIds.length} selected employee(s).',
        ),
      ),
    );
  }

  Future<void> _updateCommonForAllFiltered(List<Map<String, dynamic>> filtered) async {
    if (_commonShift == null || filtered.isEmpty || _savingBulk) return;
    final shiftTitle = _shiftName(_commonShift);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const SmartHrDialogHeader(
          icon: Icons.calendar_month_outlined,
          title: 'Update Common Shift',
          subtitle: 'Applies the chosen shift across all filtered employees',
        ),
        content: SmartHrDialogWidth(
          maxWidth: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SmartHrDialogInfoCard(
                rows: [
                  ('Employees', '${filtered.length} filtered employee(s)'),
                  ('Shift', shiftTitle),
                  (
                    'Mode',
                    _recurring
                        ? 'Recurring default (from ${_dateString(_workDate)})'
                        : 'Single date (${_dateString(_workDate)})',
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const SmartHrDialogNotice(
                text:
                    'This immediately assigns the shift to every employee shown in the filtered list.',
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
    final entries = <String, String>{
      for (final p in filtered) p['id'].toString(): _commonShift!,
    };
    await _saveEntries(entries);
  }

  Future<void> _saveEntries(Map<String, String> entries) async {
    if (entries.isEmpty || _savingBulk) return;
    setState(() => _savingBulk = true);
    var saved = 0;
    final failures = <String>[];
    final succeeded = <String>{};
    try {
      for (final entry in entries.entries) {
        try {
          if (_recurring) {
            await api.rpc('set_employee_default_shift', params: {
              'p_employee': entry.key,
              'p_shift': entry.value,
              'p_effective_from': _dateString(_workDate),
            });
            _currentDefaultShiftName[entry.key] = _shiftName(entry.value);
          } else {
            await api.rpc('assign_shift', params: {
              'p_employee': entry.key,
              'p_shift': entry.value,
              'p_date': _dateString(_workDate),
            });
          }
          saved++;
          succeeded.add(entry.key);
          _didSaveAny = true;
        } catch (e) {
          final empName = _employees.firstWhere(
                (p) => p['id'].toString() == entry.key,
                orElse: () => {'full_name': 'Employee'},
              )['full_name'] ??
              'Employee';
          failures.add('$empName: ${smartHrErrorMessage(e)}');
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _savingBulk = false;
          for (final id in succeeded) {
            _assignmentsByEmployee.remove(id);
            _selectedIds.remove(id);
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              failures.isEmpty
                  ? 'Saved $saved ${_recurring ? 'recurring ' : ''}shift assignment(s).'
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
    final readyCount = _assignmentsByEmployee.length;
    final canSaveBottom =
        readyCount > 0 || (_commonShift != null && _selectedIds.isNotEmpty);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && mounted) Navigator.pop(context, _didSaveAny);
      },
      child: Theme(
        data: phase19Theme(context),
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Bulk Shift Assignment'),
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () => Navigator.pop(context, _didSaveAny),
            ),
            actions: [
              if (widget.onOpenRoster != null)
                TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                  onPressed: _savingBulk
                      ? null
                      : () {
                          Navigator.pop(context, _didSaveAny);
                          widget.onOpenRoster!();
                        },
                  icon: const Icon(Icons.grid_view_rounded, size: 18),
                  label: const Text('Monthly Roster'),
                ),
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
                          title: 'Bulk Shift Assignment',
                          subtitle:
                              'Assign one-off or recurring shifts across selected, filtered, or individual staff',
                          icon: Icons.calendar_month_outlined,
                        ),
                        const SizedBox(height: 10),
                        if (_error != null)
                          Card(
                            color: SmartHrTheme.isDark(context)
                                ? const Color(0xFF33181C)
                                : const Color(0xFFFEF2F2),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: SelectableText(
                                _error!,
                                style: TextStyle(
                                  color: SmartHrTheme.isDark(context)
                                      ? const Color(0xFFFCA5A5)
                                      : const Color(0xFFB91C1C),
                                ),
                              ),
                            ),
                          ),
                        CorporateMetricStrip(items: [
                          CorporateMetricItem(
                            'Active Employees',
                            '${_employees.length}',
                            Icons.people_outline,
                            const Color(0xFF0756B8),
                          ),
                          CorporateMetricItem(
                            'Shift Templates',
                            '${_templates.length}',
                            Icons.schedule_outlined,
                            const Color(0xFF008F88),
                          ),
                          CorporateMetricItem(
                            'Assignments Ready',
                            '$readyCount',
                            Icons.assignment_turned_in_outlined,
                            const Color(0xFF15803D),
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
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Common Shift & Schedule Settings',
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w800,
                                          color: SmartHrTheme.inkColor(context),
                                        ),
                                      ),
                                    ),
                                    if (widget.onOpenRoster != null)
                                      OutlinedButton.icon(
                                        style: OutlinedButton.styleFrom(
                                          minimumSize: const Size(0, 34),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 6,
                                          ),
                                        ),
                                        onPressed: _savingBulk
                                            ? null
                                            : () {
                                                Navigator.pop(
                                                  context,
                                                  _didSaveAny,
                                                );
                                                widget.onOpenRoster!();
                                              },
                                        icon: const Icon(
                                          Icons.grid_view_rounded,
                                          size: 16,
                                        ),
                                        label: const Text(
                                          'Monthly Roster',
                                          style: TextStyle(fontSize: 12),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                SmartHrSwitchTile(
                                  dense: true,
                                  title: const Text('Recurring shift (until changed)'),
                                  subtitle: const Text(
                                    'Turn on to save as default recurring shift starting from the chosen date',
                                  ),
                                  value: _recurring,
                                  onChanged: _savingBulk
                                      ? null
                                      : (v) => setState(() => _recurring = v),
                                ),
                                const SizedBox(height: 8),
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
                                              final d = await showDatePicker(
                                                context: context,
                                                initialDate: _workDate,
                                                firstDate: DateTime(2020),
                                                lastDate: DateTime(2100),
                                              );
                                              if (d != null && mounted) {
                                                setState(() => _workDate = d);
                                              }
                                            },
                                      icon: const Icon(Icons.event, size: 18),
                                      label: Text(
                                        '${_recurring ? 'Effective from' : 'Work date'}: ${_dateString(_workDate)}',
                                      ),
                                    ),
                                    DropdownButtonFormField<String>(
                                      key: ValueKey(
                                        'common-shift-$_commonShift-${_templates.length}',
                                      ),
                                      initialValue: _templates.any(
                                        (t) =>
                                            t['id'].toString() == _commonShift,
                                      )
                                          ? _commonShift
                                          : null,
                                      isExpanded: true,
                                      decoration: const InputDecoration(
                                        labelText: 'Common shift',
                                        isDense: true,
                                      ),
                                      items: _templates
                                          .map(
                                            (t) => DropdownMenuItem(
                                              value: t['id'].toString(),
                                              child: Text(
                                                t['name'].toString(),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                          )
                                          .toList(),
                                      onChanged: _savingBulk
                                          ? null
                                          : (v) =>
                                              setState(() => _commonShift = v),
                                    ),
                                    OutlinedButton.icon(
                                      onPressed: _savingBulk ||
                                              _commonShift == null ||
                                              _selectedIds.isEmpty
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
                                      onPressed: _savingBulk ||
                                              _commonShift == null ||
                                              filtered.isEmpty
                                          ? null
                                          : () =>
                                              _updateCommonForAllFiltered(filtered),
                                      icon: const Icon(Icons.done_all, size: 18),
                                      label: Text(
                                        'Update Common Shift for All (${filtered.length})',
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
                        if (_templates.isEmpty)
                          const SmartHrEmptyCard(
                            icon: Icons.schedule_outlined,
                            title: 'No shift templates found',
                            subtitle: 'Create a shift template before assigning employees.',
                          )
                        else if (filtered.isEmpty)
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
                                final rowBusy =
                                    _savingBulk || _savingIds.contains(id);
                                final defaultShift = _currentDefaultShiftName[id];
                                return Card(
                                  key: ValueKey('page-bulk-shift-$id'),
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
                                                        '${person['full_name'] ?? 'Employee'}',
                                                        style: TextStyle(
                                                          fontSize: 15,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          color: SmartHrTheme.inkColor(
                                                            context,
                                                          ),
                                                        ),
                                                      ),
                                                      if (defaultShift != null)
                                                        SmartHrStatusPill(
                                                          'Default: $defaultShift',
                                                          color: const Color(
                                                            0xFF008F88,
                                                          ),
                                                        ),
                                                    ],
                                                  ),
                                                  Text(
                                                    'ID: ${person['employee_code'] ?? 'Not assigned'}',
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      color: SmartHrTheme.mutedInk(
                                                        context,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        );

                                        final dropdown = DropdownButtonFormField<String>(
                                          key: ValueKey(
                                            'page-shift-pick-$id-${_assignmentsByEmployee[id]}',
                                          ),
                                          initialValue: _templates.any(
                                            (t) =>
                                                t['id'].toString() ==
                                                _assignmentsByEmployee[id],
                                          )
                                              ? _assignmentsByEmployee[id]
                                              : null,
                                          isExpanded: true,
                                          decoration: const InputDecoration(
                                            labelText: 'Assign Shift',
                                            isDense: true,
                                          ),
                                          items: _templates
                                              .map(
                                                (t) => DropdownMenuItem(
                                                  value: t['id'].toString(),
                                                  child: Text(
                                                    t['name'].toString(),
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                              )
                                              .toList(),
                                          onChanged: rowBusy
                                              ? null
                                              : (v) => setState(() {
                                                    if (v == null) {
                                                      _assignmentsByEmployee
                                                          .remove(id);
                                                    } else {
                                                      _assignmentsByEmployee[
                                                          id] = v;
                                                    }
                                                  }),
                                        );

                                        final picker = Row(
                                          mainAxisSize: narrow
                                              ? MainAxisSize.max
                                              : MainAxisSize.min,
                                          children: [
                                            if (narrow)
                                              Expanded(child: dropdown)
                                            else
                                              SizedBox(
                                                width: 220,
                                                child: dropdown,
                                              ),
                                            const SizedBox(width: 8),
                                            FilledButton.tonalIcon(
                                              onPressed: rowBusy ||
                                                      _assignmentsByEmployee[
                                                              id] ==
                                                          null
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
                                              picker,
                                            ],
                                          );
                                        }
                                        return Row(
                                          children: [
                                            Expanded(child: info),
                                            const SizedBox(width: 12),
                                            picker,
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
                        'Selected: ${_selectedIds.length}  •  Ready to save: $readyCount',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: SmartHrTheme.inkColor(context),
                        ),
                      ),
                      FilledButton.icon(
                        onPressed: _savingBulk || !canSaveBottom
                            ? null
                            : () {
                                final entries = Map<String, String>.from(
                                  _assignmentsByEmployee,
                                );
                                if (_commonShift != null) {
                                  for (final id in _selectedIds) {
                                    entries.putIfAbsent(id, () => _commonShift!);
                                  }
                                }
                                _saveEntries(entries);
                              },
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
                        label: Text(
                          'Save All (${() {
                            final ids = <String>{..._assignmentsByEmployee.keys};
                            if (_commonShift != null) ids.addAll(_selectedIds);
                            return ids.length;
                          }()})',
                        ),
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
