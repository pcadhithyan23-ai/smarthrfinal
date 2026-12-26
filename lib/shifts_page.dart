import 'bulk_shift_assignment_page.dart';
import 'corporate_module_ui.dart';
import 'smarthr_dialog_utils.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_shift_resolver.dart';
import 'smarthr_theme.dart';
import 'shifts_roster_swap_widgets.dart';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ShiftsPage extends StatefulWidget {
  final bool canManage;
  final bool openBulkOnStart;
  final int initialSection;
  const ShiftsPage({
    super.key,
    required this.canManage,
    this.openBulkOnStart = false,
    this.initialSection = 0,
  });

  @override
  State<ShiftsPage> createState() => _ShiftsPageState();
}

class _ShiftsPageState extends State<ShiftsPage> {
  final api = Supabase.instance.client;
  final name = TextEditingController();
  final templateSearch = TextEditingController();
  final employeeSearch = TextEditingController();

  TimeOfDay start = const TimeOfDay(hour: 9, minute: 0);
  TimeOfDay end = const TimeOfDay(hour: 18, minute: 0);
  DateTime workDate = DateTime.now();

  List<Map<String, dynamic>> templates = [];
  List<Map<String, dynamic>> assignments = [];
  List<Map<String, dynamic>> defaults = [];
  List<Map<String, dynamic>> employees = [];
  final Map<String,String> branchLabels = {};
  final Map<String,String> departmentLabels = {};

  String? employeeId;
  String? shiftId;
  String? error;
  bool busy = false;
  bool loading = true;
  bool _bulkOpened = false;

  @override
  void initState() {
    super.initState();
    _activeSection = widget.initialSection.clamp(0, 2);
    refresh().then((_) {
      if (mounted &&
          widget.openBulkOnStart &&
          widget.canManage &&
          !_bulkOpened) {
        _bulkOpened = true;
        bulkAssignShifts();
      }
    });
  }

  @override
  void dispose() {
    name.dispose();
    templateSearch.dispose();
    employeeSearch.dispose();
    super.dispose();
  }

  String sqlTime(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}:00';

  String dateString(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  Future<void> refresh() async {
    if (!mounted) return;
    setState(() => loading = true);
    try {
      final base = await Future.wait([
        api.from('shift_templates').select('id,name,start_time,end_time,grace_minutes').order('name'),
        api.from('shift_assignments').select('employee_id,shift_id,work_date').order('work_date', ascending: false).limit(1000),
        api.from('employee_default_shifts').select('employee_id,shift_id,effective_from'),
        widget.canManage
            ? api.from('profiles').select('id,full_name,status').eq('status', 'active').order('full_name')
            : Future.value(<Map<String,dynamic>>[]),
        api.from('branches').select('id,name').then((v) => List<Map<String,dynamic>>.from(v)).catchError((_) => <Map<String,dynamic>>[]),
        api.from('departments').select('id,name').then((v) => List<Map<String,dynamic>>.from(v)).catchError((_) => <Map<String,dynamic>>[]),
      ]);
      final t = base[0];
      final a = base[1];
      final defaultsData = base[2];
      List<Map<String, dynamic>> people = List<Map<String,dynamic>>.from(base[3]);
      if (widget.canManage && people.isNotEmpty) {
        final byId = <String, Map<String, dynamic>>{
          for (final person in people) person['id'].toString(): person,
        };
        final ids = byId.keys.toList();
        await Future.wait([
          for (var offset = 0; offset < ids.length; offset += 100)
            () async {
              final batch = ids.skip(offset).take(100).toList();
              try {
                final records = await api.from('employee_records').select('user_id,employee_code,branch_id,department_id').inFilter('user_id', batch);
                for (final r in records) {
                  final person = byId[r['user_id'].toString()];
                  if (person != null) {
                    person['employee_code'] = r['employee_code'];
                    person['branch_id'] = r['branch_id'];
                    person['department_id'] = r['department_id'];
                  }
                }
              } catch (_) {
                try {
                  final records = await api.from('employee_records').select('user_id,employee_code').inFilter('user_id', batch);
                  for (final r in records) {
                    final person = byId[r['user_id'].toString()];
                    if (person != null) person['employee_code'] = r['employee_code'];
                  }
                } catch (_) {}
              }
            }(),
        ]);
      }
      final nextBranches = <String, String>{};
      for (final b in base[4]) { nextBranches[b['id'].toString()] = b['name'].toString(); }
      final nextDepts = <String, String>{};
      for (final d in base[5]) { nextDepts[d['id'].toString()] = d['name'].toString(); }

      if (!mounted) return;
      setState(() {
        branchLabels..clear()..addAll(nextBranches);
        departmentLabels..clear()..addAll(nextDepts);
        templates = List<Map<String, dynamic>>.from(t);
        assignments = List<Map<String, dynamic>>.from(a);
        defaults = List<Map<String, dynamic>>.from(defaultsData);
        employees = people;
        error = null;

        if (!templates.any((x) => x['id'] == shiftId)) {
          shiftId = null;
        }
        if (!employees.any((x) => x['id'] == employeeId)) {
          employeeId = null;
        }
      });
    } catch (e) {
      if (mounted) setState(() => error = smartHrErrorMessage(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text)),
    );
  }

  int _activeSection = 0;

  TimeOfDay _parseShiftTime(dynamic raw) {
    final parts = (raw?.toString() ?? '').split(':');
    final hour = parts.isNotEmpty ? int.tryParse(parts[0]) : null;
    final minute = parts.length > 1 ? int.tryParse(parts[1]) : null;
    return TimeOfDay(
      hour: (hour ?? 9).clamp(0, 23),
      minute: (minute ?? 0).clamp(0, 59),
    );
  }

  Future<void> create() async {
    if (name.text.trim().length < 2) {
      message('Shift name must be at least 2 characters');
      return;
    }

    setState(() => busy = true);
    try {
      await api.rpc('create_shift', params: {
        'p_name': name.text.trim(),
        'p_start': sqlTime(start),
        'p_end': sqlTime(end),
        'p_grace': 15,
      });
      if (!mounted) return;
      name.clear();
      await refresh();
      message('Shift created successfully');
    } catch (e) {
      message('Create failed: ${smartHrErrorMessage(e)}');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> editShift(Map<String, dynamic> template) async {
    final shiftIdToEdit = template['id']?.toString();
    if (shiftIdToEdit == null || busy) return;
    final nameCtrl = TextEditingController(
      text: template['name']?.toString() ?? '',
    );
    final graceCtrl = TextEditingController(
      text: '${template['grace_minutes'] ?? 15}',
    );
    var startVal = _parseShiftTime(template['start_time']);
    var endVal = _parseShiftTime(template['end_time']);
    String? dialogError;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const SmartHrDialogHeader(
            icon: Icons.edit_calendar_outlined,
            title: 'Edit Shift Template',
            subtitle: 'Update working hours and grace window',
          ),
          content: SmartHrDialogWidth(
            maxWidth: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: nameCtrl,
                    maxLength: 80,
                    decoration: const InputDecoration(
                      labelText: 'Shift Name *',
                      helperText: 'Minimum 2 characters required',
                      prefixIcon: Icon(Icons.badge_outlined),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.login, size: 18),
                          onPressed: () async {
                            final picked = await showTimePicker(
                              context: context,
                              initialTime: startVal,
                            );
                            if (picked != null && dialogContext.mounted) {
                              setDialogState(() => startVal = picked);
                            }
                          },
                          label: Text('Start ${startVal.format(context)}'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.logout, size: 18),
                          onPressed: () async {
                            final picked = await showTimePicker(
                              context: context,
                              initialTime: endVal,
                            );
                            if (picked != null && dialogContext.mounted) {
                              setDialogState(() => endVal = picked);
                            }
                          },
                          label: Text('End ${endVal.format(context)}'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: ActionChip(
                      avatar: const Icon(Icons.schedule_rounded, size: 16),
                      label: const Text('24-Hour Shift (End = Start)'),
                      onPressed: () => setDialogState(() => endVal = startVal),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: graceCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Grace Minutes *',
                      helperText: 'Enter 0 to 240 minutes',
                      prefixIcon: Icon(Icons.timelapse_outlined),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (dialogError != null) ...[
                    const SizedBox(height: 10),
                    SmartHrDialogNotice(
                      icon: Icons.error_outline_rounded,
                      accent: Colors.red.shade700,
                      text: dialogError!,
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              icon: const Icon(Icons.save_outlined, size: 18),
              onPressed: () {
                final cleanName = nameCtrl.text.trim();
                final grace = int.tryParse(graceCtrl.text.trim());
                if (cleanName.length < 2) {
                  setDialogState(
                    () => dialogError = 'Shift name must be at least 2 characters.',
                  );
                  return;
                }
                if (grace == null || grace < 0 || grace > 240) {
                  setDialogState(
                    () => dialogError = 'Grace minutes must be between 0 and 240.',
                  );
                  return;
                }
                Navigator.pop(dialogContext, true);
              },
              label: const Text('Save Changes'),
            ),
          ],
        ),
      ),
    );

    final nextName = nameCtrl.text.trim();
    final nextGrace = int.tryParse(graceCtrl.text.trim()) ?? 15;
    smarthrDisposeLater([nameCtrl, graceCtrl]);

    if (saved != true || !mounted) return;
    setState(() => busy = true);
    try {
      await api.rpc('update_shift', params: {
        'p_id': shiftIdToEdit,
        'p_name': nextName,
        'p_start': sqlTime(startVal),
        'p_end': sqlTime(endVal),
        'p_grace': nextGrace,
      });
      await refresh();
      message('Shift updated successfully');
    } catch (e) {
      message('Update failed: ${smartHrErrorMessage(e)}');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> deleteShift(Map<String, dynamic> template) async {
    final shiftIdToDelete = template['id']?.toString();
    if (shiftIdToDelete == null || busy) return;
    final title = template['name']?.toString() ?? 'this shift';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: SmartHrDialogHeader(
          icon: Icons.delete_outline_rounded,
          accent: Colors.red.shade700,
          title: 'Delete Shift Template',
          subtitle: 'This template will be permanently removed',
        ),
        content: SmartHrDialogWidth(
          maxWidth: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SmartHrDialogInfoCard(
                rows: [
                  ('Shift Name', title),
                  ('Timing', '${template['start_time']} — ${template['end_time']}'),
                  ('Grace', '${template['grace_minutes'] ?? 0} min'),
                ],
              ),
              const SizedBox(height: 12),
              SmartHrDialogNotice(
                icon: Icons.warning_amber_rounded,
                accent: Colors.red.shade700,
                text: 'Assigned shifts cannot be deleted until employees are reassigned to another shift.',
              ),
            ],
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.delete_outline, size: 18),
            label: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => busy = true);
    try {
      await api.rpc('delete_shift', params: {'p_id': shiftIdToDelete});
      await refresh();
      message('Shift deleted successfully');
    } catch (e) {
      message('Delete failed: ${smartHrErrorMessage(e)}');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> assignShift() async {
    if (employeeId == null || shiftId == null) {
      message('Select employee and shift');
      return;
    }

    setState(() => busy = true);
    try {
      await api.rpc('assign_shift', params: {
        'p_employee': employeeId,
        'p_shift': shiftId,
        'p_date': dateString(workDate),
      });

      await refresh();
      message('Shift assigned successfully');
    } catch (e) {
      message('Assignment failed: ${smartHrErrorMessage(e)}');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> assignPermanentShift() async {
    if (employeeId == null || shiftId == null) { message('Select employee and shift'); return; }
    final selectedEmployee = employeeId!;
    final selectedShift = shiftId!;
    final effectiveDate = dateString(workDate);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const SmartHrDialogHeader(
          icon: Icons.repeat_rounded,
          title: 'Confirm Recurring Shift',
          subtitle: 'Applies automatically until another shift is set',
        ),
        content: SmartHrDialogWidth(
          maxWidth: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SmartHrDialogInfoCard(
                rows: [
                  ('Employee', employeeName(selectedEmployee)),
                  ('Shift', shiftName(selectedShift)),
                  ('Effective from', effectiveDate),
                ],
              ),
              const SizedBox(height: 12),
              const SmartHrDialogNotice(
                text: 'This recurring schedule skips the employee’s weekly off days and mandatory holidays.',
              ),
            ],
          ),
        ),
        actions: [
          OutlinedButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.check, size: 18),
            label: const Text('Confirm Shift'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => busy = true);
    try {
      await api.rpc('set_employee_default_shift', params: {
        'p_employee': selectedEmployee, 'p_shift': selectedShift,
        'p_effective_from': effectiveDate,
      });
      await refresh();
      message('Recurring shift saved; stays active until changed');
    } catch (e) { message('Recurring shift failed: ${smartHrErrorMessage(e)}'); }
    finally { if (mounted) setState(() => busy = false); }
  }

  Future<void> bulkAssignShifts() async {
    if (employees.isEmpty || templates.isEmpty) {
      message('Add employees and shift templates first');
      return;
    }
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => BulkShiftAssignmentPage(
          initialEmployees: employees,
          initialTemplates: templates,
          initialBranches: branchLabels,
          initialDepartments: departmentLabels,
          initialDate: workDate,
          onOpenRoster: () {
            if (mounted) setState(() => _activeSection = 1);
          },
        ),
      ),
    );
    if (changed == true && mounted) {
      await refresh();
    }
  }

  Future<void> chooseTime(bool beginning) async {
    final t = await showTimePicker(
      context: context,
      initialTime: beginning ? start : end,
    );
    if (t == null || !mounted) return;
    setState(() {
      if (beginning) {
        start = t;
      } else {
        end = t;
      }
    });
  }

  Future<void> chooseDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: workDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (d != null && mounted) {
      setState(() => workDate = d);
    }
  }

  // Only the CURRENT recurring shift of each employee is listed (the newest effective date).
  List<Map<String, dynamic>> get currentDefaults {
    final latest = <String, Map<String, dynamic>>{};
    for (final d in defaults) {
      final id = '${d['employee_id']}';
      final cur = latest[id];
      if (cur == null || '${d['effective_from']}'.compareTo('${cur['effective_from']}') > 0) latest[id] = d;
    }
    return latest.values.toList()..sort((a, b) => employeeName(a['employee_id']).compareTo(employeeName(b['employee_id'])));
  }
  // Dated assignments for today and later; older ones are kept as history.
  List<Map<String, dynamic>> get upcomingAssignments {
    final today = dateString(DateTime.now());
    return assignments.where((a) => '${a['work_date']}'.compareTo(today) >= 0).toList();
  }
  List<Map<String, dynamic>> get pastAssignments {
    final today = dateString(DateTime.now());
    return assignments.where((a) => '${a['work_date']}'.compareTo(today) < 0).toList();
  }

  String employeeName(dynamic id) {
    for (final p in employees) {
      if (p['id'] == id) {
        return p['full_name']?.toString() ?? id.toString();
      }
    }
    return id?.toString() ?? 'Unknown';
  }

  String shiftName(dynamic id) {
    for (final t in templates) {
      if (t['id'] == id) {
        return t['name']?.toString() ?? id.toString();
      }
    }
    return id?.toString() ?? 'Unknown';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Shift Management'),
          actions: [
            IconButton(
              onPressed: busy ? null : refresh,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: loading
            ? const SmartHrSkeletonLoader.page(rows: 5)
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  SmartHrReveal(delayMs: 70, child: const SmartHrSectionHeader(title: 'Shifts & Scheduling', subtitle: 'Manage work hours, assignments and shift templates', icon: Icons.schedule_outlined)),
                  const SizedBox(height: 12),
                  CorporateMetricStrip(items: [
                    CorporateMetricItem(
                      'Shift templates',
                      '${templates.length}',
                      Icons.schedule_rounded,
                      const Color(0xFF0756B8),
                    ),
                    CorporateMetricItem(
                      'Dated assignments',
                      '${assignments.length}',
                      Icons.event_available_rounded,
                      const Color(0xFF008F88),
                    ),
                    CorporateMetricItem(
                      'Default shifts',
                      '${defaults.length}',
                      Icons.repeat_rounded,
                      const Color(0xFF8741CF),
                    ),
                  ]),
                  const SizedBox(height: 12),
                  if (error != null)
                    Text(
                      error!,
                      style: const TextStyle(color: Colors.red),
                    ),
                  SmartHrSingleRowSegmentBar<int>(
                    selected: _activeSection,
                    options: const [
                      SmartHrSegmentOption(
                        value: 0,
                        label: 'Templates & Assign',
                        icon: Icons.schedule_outlined,
                      ),
                      SmartHrSegmentOption(
                        value: 1,
                        label: 'Monthly Roster',
                        icon: Icons.grid_view_rounded,
                      ),
                      SmartHrSegmentOption(
                        value: 2,
                        label: 'Shift Swaps',
                        icon: Icons.swap_horiz_rounded,
                      ),
                    ],
                    onSelected: (v) => setState(() => _activeSection = v),
                  ),
                  const SizedBox(height: 12),
                  if (_activeSection == 1)
                    ShiftRosterMatrixSection(
                      api: api,
                      employees: employees,
                      templates: templates,
                      assignments: assignments,
                      defaults: defaults,
                      branches: branchLabels,
                      departments: departmentLabels,
                      canManage: widget.canManage,
                      onChanged: refresh,
                    ),
                  if (_activeSection == 2)
                    ShiftSwapSection(
                      api: api,
                      employees: employees,
                      canManage: widget.canManage,
                      onChanged: refresh,
                    ),
                  if (_activeSection == 0) ...[

                  if (widget.canManage) ...[
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: SmartHrTheme.primary.withValues(alpha: .10),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: const Icon(Icons.add_alarm_rounded, color: SmartHrTheme.primary, size: 20),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    'Create Shift Template',
                                    style: Theme.of(context).textTheme.titleLarge,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            SmartHrKeyboardField(
                              controller: name,
                              decoration: const InputDecoration(
                                labelText: 'Shift name',
                                border: OutlineInputBorder(),
                              ),
                            ),
                            const SizedBox(height: 10),
                            SmartHrResponsiveGrid(
                              mobileColumns: 2,
                              tabletColumns: 3,
                              desktopColumns: 3,
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: () => chooseTime(true),
                                  icon: const Icon(Icons.login_rounded, size: 17),
                                  label: Text('Start ${start.format(context)}', maxLines: 1, overflow: TextOverflow.ellipsis),
                                ),
                                OutlinedButton.icon(
                                  onPressed: () => chooseTime(false),
                                  icon: const Icon(Icons.logout_rounded, size: 17),
                                  label: Text('End ${end.format(context)}', maxLines: 1, overflow: TextOverflow.ellipsis),
                                ),
                                OutlinedButton.icon(
                                  onPressed: () => setState(() => end = start),
                                  icon: const Icon(Icons.schedule_rounded, size: 17),
                                  label: const Text('24-Hour Shift (End = Start)', maxLines: 1, overflow: TextOverflow.ellipsis),
                                ),
                              ],
                            ),
                            Padding(
                              padding: const EdgeInsets.only(top: 6, bottom: 10),
                              child: Text(
                                'Tip: For a 24-hour duty shift, set Start and End to the same time (e.g. 9:00 AM — 9:00 AM).',
                                style: TextStyle(fontSize: 12, color: SmartHrTheme.mutedInk(context)),
                              ),
                            ),
                            Align(alignment: Alignment.centerRight, child: FilledButton.icon(
                              onPressed: busy ? null : create,
                              icon: const Icon(Icons.add, size: 18),
                              label: const Text('Create Shift'),
                            )),
                          ],
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Shift Templates',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      SmartHrStatusPill('${templates.length}', color: SmartHrTheme.primary),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SmartHrKeyboardField(
                    controller: templateSearch,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: 'Search shift templates',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: templateSearch.text.isEmpty ? null : IconButton(
                        tooltip: 'Clear search',
                        onPressed: () => setState(() => templateSearch.clear()),
                        icon: const Icon(Icons.close)),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (!templates.any((t) => (t['name']?.toString() ?? '')
                      .toLowerCase().contains(templateSearch.text.trim().toLowerCase())))
                    const SmartHrEmptyCard(
                      icon: Icons.schedule_outlined,
                      title: 'No matching shift templates',
                      subtitle: 'Try another search term or create a new shift template.',
                    ),
                  ...templates.where((t) => (t['name']?.toString() ?? '')
                      .toLowerCase().contains(templateSearch.text.trim().toLowerCase())).map(
                    (t) => Card(
                      child: ListTile(
                        leading: Container(
                          padding: const EdgeInsets.all(9),
                          decoration: BoxDecoration(
                            color: SmartHrTheme.primary.withValues(alpha: .10),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.access_time_rounded, color: SmartHrTheme.primary, size: 20),
                        ),
                        title: Text(
                          '${t['name']}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          '${t['start_time']} — ${t['end_time']}${smarthrShiftBadge(t['start_time'], t['end_time'])}  •  Grace: ${t['grace_minutes'] ?? '—'} min',
                          style: TextStyle(color: SmartHrTheme.mutedInk(context)),
                        ),
                        trailing: widget.canManage
                            ? Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Edit shift template',
                                    icon: const Icon(Icons.edit_outlined, size: 20),
                                    onPressed: busy ? null : () => editShift(t),
                                  ),
                                  IconButton(
                                    tooltip: 'Delete shift template',
                                    icon: Icon(
                                      Icons.delete_outline,
                                      size: 20,
                                      color: Theme.of(context).colorScheme.error,
                                    ),
                                    onPressed: busy ? null : () => deleteShift(t),
                                  ),
                                ],
                              )
                            : null,
                      ),
                    ),
                  ),

                  if (widget.canManage) ...[
                    const SizedBox(height: 18),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF008F88).withValues(alpha: .10),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: const Icon(Icons.groups_2_outlined, color: Color(0xFF008F88), size: 20),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    'Shift Assignment',
                                    style: Theme.of(context).textTheme.titleLarge,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Assign one employee or multiple employees from the same screen. Each employee can have a different shift.',
                              style: TextStyle(color: SmartHrTheme.mutedInk(context), height: 1.4),
                            ),
                            const SizedBox(height: 14),
                            Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                FilledButton.icon(
                                  onPressed: busy ? null : bulkAssignShifts,
                                  icon: const Icon(Icons.groups_2),
                                  label: const Text('Bulk Shift Assignment'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: busy
                                      ? null
                                      : () => setState(() => _activeSection = 1),
                                  icon: const Icon(Icons.grid_view_rounded),
                                  label: const Text('Monthly Roster'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Assigned Shifts',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      SmartHrStatusPill(
                        '${currentDefaults.length + upcomingAssignments.length}',
                        color: const Color(0xFF008F88),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 4, bottom: 10),
                    child: Text(
                      'Current shifts only. Older dated assignments are kept under Previous shift history.',
                      style: TextStyle(fontSize: 12.5, color: SmartHrTheme.mutedInk(context)),
                    ),
                  ),
                  for (final item in currentDefaults) Card(child: ListTile(
                    leading: Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: const Color(0xFF8741CF).withValues(alpha: .10),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.repeat, color: Color(0xFF8741CF), size: 20),
                    ),
                    title: Text(
                      '${employeeName(item['employee_id'])}: ${shiftName(item['shift_id'])}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      'Recurring from ${item['effective_from']} until changed',
                      style: TextStyle(color: SmartHrTheme.mutedInk(context)),
                    ),
                  )),
                  if (assignments.isEmpty && defaults.isEmpty)
                    const SmartHrEmptyCard(
                      icon: Icons.event_busy_outlined,
                      title: 'No shifts assigned yet',
                      subtitle: 'Use Bulk Shift Assignment above to schedule shifts.',
                    ),
                  ...upcomingAssignments.map(
                    (a) => Card(
                      child: ListTile(
                        leading: Container(
                          padding: const EdgeInsets.all(9),
                          decoration: BoxDecoration(
                            color: const Color(0xFF008F88).withValues(alpha: .10),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.event_available, color: Color(0xFF008F88), size: 20),
                        ),
                        title: Text(
                          employeeName(a['employee_id']),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          '${shiftName(a['shift_id'])}\n'
                          'Date: ${a['work_date']}',
                          style: TextStyle(color: SmartHrTheme.mutedInk(context), height: 1.35),
                        ),
                        isThreeLine: true,
                      ),
                    ),
                  ),
                  if (pastAssignments.isNotEmpty)
                    Card(
                      clipBehavior: Clip.antiAlias,
                      child: ExpansionTile(
                        title: Text(
                          'Previous shift history (${pastAssignments.length})',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        children: [
                          for (final a in pastAssignments.take(300))
                            ListTile(
                              dense: true,
                              title: Text('${employeeName(a['employee_id'])}: ${shiftName(a['shift_id'])}'),
                              subtitle: Text('Date: ${a['work_date']}', style: TextStyle(color: SmartHrTheme.mutedInk(context))),
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
      );
}
