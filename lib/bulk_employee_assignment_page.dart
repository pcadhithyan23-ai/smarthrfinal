import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'corporate_module_ui.dart';
import 'phase19_theme.dart';
import 'smarthr_dialog_utils.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_theme.dart';

/// Dedicated full-page workspace for bulk updating Branch, Department,
/// Designation, Employment Status, and Joining Date across employees.
class BulkEmployeeAssignmentPage extends StatefulWidget {
  const BulkEmployeeAssignmentPage({
    super.key,
    required this.people,
    required this.branches,
    required this.departments,
    required this.designations,
  });

  final List<Map<String, dynamic>> people;
  final List<Map<String, dynamic>> branches;
  final List<Map<String, dynamic>> departments;
  final List<Map<String, dynamic>> designations;

  @override
  State<BulkEmployeeAssignmentPage> createState() =>
      _BulkEmployeeAssignmentPageState();
}

class _BulkEmployeeAssignmentPageState
    extends State<BulkEmployeeAssignmentPage> {
  static const String _keepValue = '__keep__';
  static const String _unassignedFilter = '__unassigned__';

  final client = Supabase.instance.client;
  final TextEditingController _searchController = TextEditingController();
  final Map<String, TextEditingController> _codeControllers = {};
  final Set<String> _selectedIds = {};

  late List<Map<String, dynamic>> _eligiblePeople;
  String _query = '';
  String _filterBranch = 'all';
  String _filterDept = 'all';
  String _filterDesig = 'all';

  String _branchChoice = _keepValue;
  String _deptChoice = _keepValue;
  String _desigChoice = _keepValue;
  String _statusChoice = _keepValue;
  DateTime? _bulkJoiningDate;

  bool _saving = false;
  bool _didSaveAny = false;

  @override
  void initState() {
    super.initState();
    _eligiblePeople = widget.people
        .where((p) => p['status'] != 'removed')
        .map((p) => Map<String, dynamic>.from(p))
        .toList();
  }

  @override
  void dispose() {
    _searchController.dispose();
    for (final c in _codeControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _codeCtrlFor(String id) =>
      _codeControllers.putIfAbsent(id, TextEditingController.new);

  String? _existingCode(Map<String, dynamic> person) {
    final rec = person['employee_records'];
    if (rec is! Map) return null;
    final c = (rec['employee_code'] ?? '').toString().trim();
    return c.length >= 2 ? c : null;
  }

  String _unitName(List<Map<String, dynamic>> units, dynamic id) {
    if (id == null) return 'Not assigned';
    for (final u in units) {
      if (u['id']?.toString() == id.toString()) {
        return u['name']?.toString() ?? 'Unnamed';
      }
    }
    return 'Not assigned';
  }

  bool get _hasAnyChange =>
      _branchChoice != _keepValue ||
      _deptChoice != _keepValue ||
      _desigChoice != _keepValue ||
      _statusChoice != _keepValue ||
      _bulkJoiningDate != null;

  List<Map<String, dynamic>> get _filteredPeople {
    return _eligiblePeople.where((p) {
      final rec = p['employee_records'] is Map
          ? p['employee_records'] as Map
          : const <String, dynamic>{};
      final label =
          '${p['full_name'] ?? ''} ${rec['employee_code'] ?? ''}'.toLowerCase();
      final b = rec['branch_id']?.toString();
      final d = rec['department_id']?.toString();
      final g = rec['designation_id']?.toString();
      final bOk = _filterBranch == 'all' ||
          (_filterBranch == _unassignedFilter
              ? (b == null || b.isEmpty)
              : b == _filterBranch);
      final dOk = _filterDept == 'all' ||
          (_filterDept == _unassignedFilter
              ? (d == null || d.isEmpty)
              : d == _filterDept);
      final gOk = _filterDesig == 'all' ||
          (_filterDesig == _unassignedFilter
              ? (g == null || g.isEmpty)
              : g == _filterDesig);
      return (_query.isEmpty || label.contains(_query)) && bOk && dOk && gOk;
    }).toList();
  }

  List<DropdownMenuItem<String>> _unitItems(
    String keepLabel,
    List<Map<String, dynamic>> units,
  ) =>
      [
        DropdownMenuItem(value: _keepValue, child: Text(keepLabel, maxLines: 1, overflow: TextOverflow.ellipsis)),
        const DropdownMenuItem(value: '', child: Text('Clear (Not assigned)', maxLines: 1, overflow: TextOverflow.ellipsis)),
        ...units.map(
          (u) => DropdownMenuItem<String>(
            value: u['id'].toString(),
            child: Text(
              u['name']?.toString() ?? '-',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ];

  String? _resolveUnit(String choice, dynamic existing) {
    if (choice == _keepValue) {
      final s = existing?.toString();
      return (s == null || s.isEmpty) ? null : s;
    }
    return choice.isEmpty ? null : choice;
  }

  Future<void> _applyToTarget(List<Map<String, dynamic>> targets) async {
    if (_saving || targets.isEmpty || !_hasAnyChange) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const SmartHrDialogHeader(
          icon: Icons.group_add_outlined,
          title: 'Confirm Bulk Assignment',
          subtitle: 'Review changes before updating employee records',
        ),
        content: SmartHrDialogWidth(
          maxWidth: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SmartHrDialogInfoCard(
                rows: [
                  ('Employees', '${targets.length} employee(s)'),
                  if (_branchChoice != _keepValue)
                    (
                      'Branch',
                      _branchChoice.isEmpty
                          ? 'Clear (Not assigned)'
                          : _unitName(widget.branches, _branchChoice),
                    ),
                  if (_deptChoice != _keepValue)
                    (
                      'Department',
                      _deptChoice.isEmpty
                          ? 'Clear (Not assigned)'
                          : _unitName(widget.departments, _deptChoice),
                    ),
                  if (_desigChoice != _keepValue)
                    (
                      'Designation',
                      _desigChoice.isEmpty
                          ? 'Clear (Not assigned)'
                          : _unitName(widget.designations, _desigChoice),
                    ),
                  if (_statusChoice != _keepValue)
                    ('Status', _statusChoice),
                  if (_bulkJoiningDate != null)
                    (
                      'Joining Date',
                      _bulkJoiningDate!.toIso8601String().substring(0, 10),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              const SmartHrDialogNotice(
                text:
                    'Fields left as "Keep existing" stay unchanged. Employees without an Employee ID must have a valid ID entered to save.',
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
            label: Text('Update ${targets.length} Employees'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _saving = true);
    var saved = 0;
    var skippedNoId = 0;
    final errors = <String>[];
    final succeededIds = <String>{};
    try {
      for (final p in targets) {
        if (!mounted) break;
        final id = p['id'].toString();
        final rec = p['employee_records'] is Map
            ? Map<String, dynamic>.from(p['employee_records'] as Map)
            : <String, dynamic>{};
        final code = _existingCode(p) ?? _codeControllers[id]?.text.trim() ?? '';
        if (code.length < 2) {
          skippedNoId++;
          continue;
        }
        final effectiveStatus = _statusChoice == _keepValue
            ? (rec['employment_status']?.toString() ?? 'onboarding')
            : _statusChoice;
        final effectiveJoining = _bulkJoiningDate != null
            ? _bulkJoiningDate!.toIso8601String().substring(0, 10)
            : rec['joining_date']?.toString();
        final nextBranch = _resolveUnit(_branchChoice, rec['branch_id']);
        final nextDept = _resolveUnit(_deptChoice, rec['department_id']);
        final nextDesig = _resolveUnit(_desigChoice, rec['designation_id']);
        try {
          await client.rpc('hr_save_employee_assignment', params: {
            'p_user_id': id,
            'p_employee_code': code,
            'p_joining_date': (effectiveJoining == null || effectiveJoining.isEmpty)
                ? null
                : effectiveJoining,
            'p_employment_status': effectiveStatus,
            'p_branch_id': nextBranch,
            'p_department_id': nextDept,
            'p_designation_id': nextDesig,
          });
          saved++;
          succeededIds.add(id);
          _didSaveAny = true;
          p['employee_records'] = {
            ...rec,
            'employee_code': code,
            'employment_status': effectiveStatus,
            'joining_date': effectiveJoining,
            'branch_id': nextBranch,
            'department_id': nextDept,
            'designation_id': nextDesig,
          };
        } catch (e) {
          errors.add('${p['full_name'] ?? 'Employee'}: ${smartHrErrorMessage(e)}');
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _selectedIds.removeAll(succeededIds);
        });
        final parts = <String>['Updated $saved employee(s)'];
        if (skippedNoId > 0) parts.add('$skippedNoId skipped (Employee ID required)');
        if (errors.isNotEmpty) parts.add('${errors.length} failed (${errors.first})');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${parts.join(' • ')}.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredPeople;
    final missingUnitsCount = _eligiblePeople.where((p) {
      final rec = p['employee_records'];
      if (rec is! Map) return true;
      return rec['branch_id'] == null ||
          rec['department_id'] == null ||
          rec['designation_id'] == null;
    }).length;
    final missingCodeCount =
        _eligiblePeople.where((p) => _existingCode(p) == null).length;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && mounted) Navigator.pop(context, _didSaveAny);
      },
      child: Theme(
        data: phase19Theme(context),
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Bulk Employee Assignment'),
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
                    title: 'Bulk Employee Assignment',
                    subtitle:
                        'Assign Branch, Department, Designation, Status, and Joining Date across selected or filtered employees',
                    icon: Icons.group_add_outlined,
                  ),
                  const SizedBox(height: 10),
                  CorporateMetricStrip(items: [
                    CorporateMetricItem(
                      'Eligible Employees',
                      '${_eligiblePeople.length}',
                      Icons.groups_outlined,
                      const Color(0xFF0756B8),
                    ),
                    CorporateMetricItem(
                      'Unassigned Units',
                      '$missingUnitsCount',
                      Icons.domain_disabled_outlined,
                      const Color(0xFFD48A0C),
                    ),
                    CorporateMetricItem(
                      'Missing Employee ID',
                      '$missingCodeCount',
                      Icons.badge_outlined,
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
                            'Common Assignment Values',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: SmartHrTheme.inkColor(context),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Any field left as "Keep existing" remains unchanged for each employee.',
                            style: TextStyle(fontSize: 12, color: SmartHrTheme.mutedInk(context)),
                          ),
                          const SizedBox(height: 12),
                          SmartHrResponsiveGrid(
                            mobileColumns: 2,
                            tabletColumns: 3,
                            desktopColumns: 5,
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              DropdownButtonFormField<String>(
                                initialValue: _branchChoice,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Branch',
                                  isDense: true,
                                ),
                                items: _unitItems(
                                  'Keep existing branch',
                                  widget.branches,
                                ),
                                onChanged: _saving
                                    ? null
                                    : (v) => setState(
                                          () => _branchChoice = v ?? _keepValue,
                                        ),
                              ),
                              DropdownButtonFormField<String>(
                                initialValue: _deptChoice,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Department',
                                  isDense: true,
                                ),
                                items: _unitItems(
                                  'Keep existing department',
                                  widget.departments,
                                ),
                                onChanged: _saving
                                    ? null
                                    : (v) => setState(
                                          () => _deptChoice = v ?? _keepValue,
                                        ),
                              ),
                              DropdownButtonFormField<String>(
                                initialValue: _desigChoice,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Designation',
                                  isDense: true,
                                ),
                                items: _unitItems(
                                  'Keep existing designation',
                                  widget.designations,
                                ),
                                onChanged: _saving
                                    ? null
                                    : (v) => setState(
                                          () => _desigChoice = v ?? _keepValue,
                                        ),
                              ),
                              DropdownButtonFormField<String>(
                                initialValue: _statusChoice,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Employment status',
                                  isDense: true,
                                ),
                                items: const [
                                  DropdownMenuItem(
                                    value: _keepValue,
                                    child: Text('Keep existing status'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'onboarding',
                                    child: Text('onboarding'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'active',
                                    child: Text('active'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'on_leave',
                                    child: Text('on_leave'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'resigned',
                                    child: Text('resigned'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'terminated',
                                    child: Text('terminated'),
                                  ),
                                ],
                                onChanged: _saving
                                    ? null
                                    : (v) => setState(
                                          () => _statusChoice = v ?? _keepValue,
                                        ),
                              ),
                              Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      onPressed: _saving
                                          ? null
                                          : () async {
                                              final picked =
                                                  await showDatePicker(
                                                context: context,
                                                initialDate: _bulkJoiningDate ??
                                                    DateTime.now(),
                                                firstDate: DateTime(1980),
                                                lastDate: DateTime(2100),
                                              );
                                              if (picked != null && mounted) {
                                                setState(
                                                  () =>
                                                      _bulkJoiningDate = picked,
                                                );
                                              }
                                            },
                                      icon: const Icon(Icons.event, size: 18),
                                      label: Text(
                                        _bulkJoiningDate == null
                                            ? 'Joining date: Keep existing'
                                            : 'Joining: ${_bulkJoiningDate!.toIso8601String().substring(0, 10)}',
                                      ),
                                    ),
                                  ),
                                  if (_bulkJoiningDate != null)
                                    IconButton(
                                      tooltip: 'Keep existing joining dates',
                                      onPressed: _saving
                                          ? null
                                          : () => setState(
                                                () => _bulkJoiningDate = null,
                                              ),
                                      icon: const Icon(Icons.close, size: 18),
                                    ),
                                ],
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          LayoutBuilder(
                            builder: (context, bounds) {
                              final btn = FilledButton.icon(
                                onPressed: _saving ||
                                        filtered.isEmpty ||
                                        !_hasAnyChange
                                    ? null
                                    : () => _applyToTarget(filtered),
                                icon: const Icon(Icons.done_all, size: 18),
                                label: Text(
                                  'Apply Changes to All Filtered (${filtered.length})',
                                ),
                              );
                              if (bounds.maxWidth < 520) {
                                return SizedBox(
                                  width: double.infinity,
                                  child: btn,
                                );
                              }
                              return Align(
                                alignment: Alignment.centerRight,
                                child: btn,
                              );
                            },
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
                                initialValue: _filterBranch,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Filter branch',
                                  isDense: true,
                                ),
                                items: [
                                  const DropdownMenuItem(
                                    value: 'all',
                                    child: Text('All branches', maxLines: 1, overflow: TextOverflow.ellipsis),
                                  ),
                                  const DropdownMenuItem(
                                    value: _unassignedFilter,
                                    child: Text('Not assigned', maxLines: 1, overflow: TextOverflow.ellipsis),
                                  ),
                                  ...widget.branches.map(
                                    (u) => DropdownMenuItem(
                                      value: u['id'].toString(),
                                      child: Text(
                                        u['name']?.toString() ?? '-',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                ],
                                onChanged: (v) => setState(
                                  () => _filterBranch = v ?? 'all',
                                ),
                              ),
                              DropdownButtonFormField<String>(
                                initialValue: _filterDept,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Filter dept',
                                  isDense: true,
                                ),
                                items: [
                                  const DropdownMenuItem(
                                    value: 'all',
                                    child: Text('All departments', maxLines: 1, overflow: TextOverflow.ellipsis),
                                  ),
                                  const DropdownMenuItem(
                                    value: _unassignedFilter,
                                    child: Text('Not assigned', maxLines: 1, overflow: TextOverflow.ellipsis),
                                  ),
                                  ...widget.departments.map(
                                    (u) => DropdownMenuItem(
                                      value: u['id'].toString(),
                                      child: Text(
                                        u['name']?.toString() ?? '-',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                ],
                                onChanged: (v) => setState(
                                  () => _filterDept = v ?? 'all',
                                ),
                              ),
                              DropdownButtonFormField<String>(
                                initialValue: _filterDesig,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Filter designation',
                                  isDense: true,
                                ),
                                items: [
                                  const DropdownMenuItem(
                                    value: 'all',
                                    child: Text('All designations', maxLines: 1, overflow: TextOverflow.ellipsis),
                                  ),
                                  const DropdownMenuItem(
                                    value: _unassignedFilter,
                                    child: Text('Not assigned', maxLines: 1, overflow: TextOverflow.ellipsis),
                                  ),
                                  ...widget.designations.map(
                                    (u) => DropdownMenuItem(
                                      value: u['id'].toString(),
                                      child: Text(
                                        u['name']?.toString() ?? '-',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                ],
                                onChanged: (v) => setState(
                                  () => _filterDesig = v ?? 'all',
                                ),
                              ),
                            ],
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
                      subtitle: 'Adjust your search query or unit filters.',
                    )
                  else
                    for (final p in filtered)
                      Builder(
                        builder: (context) {
                          final id = p['id'].toString();
                          final rec = p['employee_records'] is Map
                              ? p['employee_records'] as Map
                              : const <String, dynamic>{};
                          final code = _existingCode(p);
                          final checked = _selectedIds.contains(id);
                          final empStatus =
                              rec['employment_status']?.toString() ?? 'onboarding';
                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  CheckboxListTile(
                                    contentPadding: EdgeInsets.zero,
                                    value: checked,
                                    onChanged: _saving
                                        ? null
                                        : (v) => setState(() {
                                              if (v == true) {
                                                _selectedIds.add(id);
                                              } else {
                                                _selectedIds.remove(id);
                                              }
                                            }),
                                    title: Wrap(
                                      spacing: 8,
                                      runSpacing: 4,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          '${p['full_name'] ?? 'Employee'}',
                                          style: TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w700,
                                            color: SmartHrTheme.inkColor(context),
                                          ),
                                        ),
                                        SmartHrStatusPill(empStatus),
                                      ],
                                    ),
                                    subtitle: Text(
                                      'ID: ${code ?? 'Not assigned'} • ${_unitName(widget.branches, rec['branch_id'])} • ${_unitName(widget.departments, rec['department_id'])} • ${_unitName(widget.designations, rec['designation_id'])}',
                                    ),
                                  ),
                                  if (code == null)
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        40,
                                        4,
                                        8,
                                        4,
                                      ),
                                      child: SmartHrKeyboardField(
                                        controller: _codeCtrlFor(id),
                                        decoration: const InputDecoration(
                                          labelText:
                                              'Employee ID required to save (e.g. EM020)',
                                          isDense: true,
                                        ),
                                      ),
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
                        onPressed:
                            _saving || _selectedIds.isEmpty || !_hasAnyChange
                                ? null
                                : () => _applyToTarget(
                                      _eligiblePeople
                                          .where(
                                            (p) => _selectedIds.contains(
                                              p['id'].toString(),
                                            ),
                                          )
                                          .toList(),
                                    ),
                        icon: _saving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.done_all, size: 18),
                        label: Text('Apply to ${_selectedIds.length} Selected'),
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
