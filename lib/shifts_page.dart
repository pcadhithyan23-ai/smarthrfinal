import 'smarthr_keyboard_field.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ShiftsPage extends StatefulWidget {
  final bool canManage;
  final bool openBulkOnStart;
  const ShiftsPage({
    super.key,
    required this.canManage,
    this.openBulkOnStart = false,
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

  Future<void> create() async {
    if (name.text.trim().isEmpty) {
      message('Enter shift name');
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
      name.clear();
      await refresh();
      message('Shift created successfully');
    } catch (e) {
      message('Create failed: ${smartHrErrorMessage(e)}');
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
        title: const Row(children: [
          Icon(Icons.repeat, color: Color(0xFF1765B3)),
          SizedBox(width: 10),
          Expanded(child: Text('Confirm Recurring Shift')),
        ]),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('This shift will apply from the selected date until it is changed.'),
            const SizedBox(height: 14),
            Text('Employee: ${employeeName(selectedEmployee)}'),
            const SizedBox(height: 6),
            Text('Shift: ${shiftName(selectedShift)}'),
            const SizedBox(height: 6),
            Text('Effective from: $effectiveDate'),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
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
    if(employees.isEmpty||templates.isEmpty){message('Add employees and shift templates first');return;}
    final assignmentsByEmployee=<String,String>{};
    String query='',branch='All',department='All';
    bool saving=false;
    bool anySingleSaved=false;
    bool recurring=false;
    final selected=<String>{};
    String? commonShift;
    bool matches(Map<String,dynamic> p){final term='${p['full_name']??''} ${p['employee_code']??''}'.toLowerCase();return (query.isEmpty||term.contains(query))&&(branch=='All'||p['branch_id']?.toString()==branch)&&(department=='All'||p['department_id']?.toString()==department);}
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>AlertDialog(
      title:const Text('Bulk Shift Assignment'),
      content:SizedBox(width:(MediaQuery.of(ctx).size.width-96).clamp(260.0,680.0).toDouble(),height:(MediaQuery.of(ctx).size.height*0.72).clamp(340.0,540.0).toDouble(),child:Column(mainAxisSize:MainAxisSize.min,children:[
        TextField(decoration:const InputDecoration(labelText:'Search employee name or ID',prefixIcon:Icon(Icons.search)),onChanged:(v)=>update(()=>query=v.trim().toLowerCase())),
        const SizedBox(height:8),
        Wrap(spacing:8,children:[
          SizedBox(width:190,child:DropdownButtonFormField<String>(initialValue:branch=='All'||branchLabels.containsKey(branch)?branch:'All',decoration:const InputDecoration(labelText:'Branch',isDense:true),items:[const DropdownMenuItem(value:'All',child:Text('All branches')),...branchLabels.entries.map((e)=>DropdownMenuItem(value:e.key,child:Text(e.value,overflow:TextOverflow.ellipsis)))],onChanged:(v)=>update(()=>branch=v??'All'))),
          SizedBox(width:190,child:DropdownButtonFormField<String>(initialValue:department=='All'||departmentLabels.containsKey(department)?department:'All',decoration:const InputDecoration(labelText:'Department',isDense:true),items:[const DropdownMenuItem(value:'All',child:Text('All departments')),...departmentLabels.entries.map((e)=>DropdownMenuItem(value:e.key,child:Text(e.value,overflow:TextOverflow.ellipsis)))],onChanged:(v)=>update(()=>department=v??'All'))),
        ]),
        const SizedBox(height:8),
        SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Recurring shift (until changed)'),subtitle:const Text('Turn on to save these as default shifts from the selected date'),value:recurring,onChanged:(v)=>update(()=>recurring=v)),
        Align(alignment:Alignment.centerLeft,child:Text('${recurring?'Effective from':'Work date'}: ${dateString(workDate)}  •  ${assignmentsByEmployee.length} assignments ready')),
        Wrap(spacing:8,runSpacing:4,crossAxisAlignment:WrapCrossAlignment.center,children:[
          TextButton(onPressed:saving?null:()=>update(()=>selected.addAll(employees.where(matches).map((p)=>p['id'].toString()))),child:const Text('Select all filtered')),
          TextButton(onPressed:saving?null:()=>update(selected.clear),child:const Text('Clear selection')),
          Text('${selected.length} selected'),
        ]),
        Wrap(spacing:8,runSpacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:[
          SizedBox(width:200,child:DropdownButtonFormField<String>(initialValue:commonShift,isExpanded:true,decoration:const InputDecoration(labelText:'Common shift',isDense:true),items:templates.map((t)=>DropdownMenuItem(value:t['id'].toString(),child:Text(t['name'].toString(),overflow:TextOverflow.ellipsis))).toList(),onChanged:(v)=>update(()=>commonShift=v))),
          FilledButton.tonal(onPressed:saving||commonShift==null||selected.isEmpty?null:()=>update((){for(final id in selected){assignmentsByEmployee[id]=commonShift!;}}),child:const Text('Apply to selected')),
        ]),
        Expanded(child:ListView(children:[for(final person in employees.where(matches))
          Builder(builder: (context) {
            final id = person['id'].toString();
            return Card(
              key: ValueKey('bulk-shift-row-$id'),
              margin: const EdgeInsets.symmetric(vertical: 3),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Row(children: [
                  Checkbox(value: selected.contains(id), onChanged: saving ? null : (v) => update(() { if (v == true) { selected.add(id); } else { selected.remove(id); } })),
                  Expanded(flex: 3, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${person['full_name'] ?? 'Employee'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text('ID: ${person['employee_code'] ?? 'Not assigned'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
                  ])),
                  Flexible(flex: 3, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 190), child: DropdownButtonFormField<String>(
                    key: ValueKey('bulk-shift-pick-$id-${assignmentsByEmployee[id]}'),
                    initialValue: assignmentsByEmployee[id], isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Shift', isDense: true, border: OutlineInputBorder()),
                    items: templates.map((t) => DropdownMenuItem(value: t['id'].toString(), child: Text(t['name'].toString(), overflow: TextOverflow.ellipsis))).toList(),
                    onChanged: (v) => update(() => v == null ? assignmentsByEmployee.remove(id) : assignmentsByEmployee[id] = v),
                  ))),
                  IconButton(
                    tooltip: 'Save this employee',
                    onPressed: saving || assignmentsByEmployee[id] == null ? null : () async {
                      update(() => saving = true);
                      try {
                        if (recurring) {
                          await api.rpc('set_employee_default_shift', params: {'p_employee': id, 'p_shift': assignmentsByEmployee[id], 'p_effective_from': dateString(workDate)});
                        } else {
                          await api.rpc('assign_shift', params: {'p_employee': id, 'p_shift': assignmentsByEmployee[id], 'p_date': dateString(workDate)});
                        }
                        anySingleSaved = true;
                        assignmentsByEmployee.remove(id);
                        if (ctx.mounted) message('${person['full_name'] ?? 'Employee'} shift saved.');
                      } catch (e) {
                        if (ctx.mounted) message('Shift save failed: ${smartHrErrorMessage(e)}');
                      } finally { if (ctx.mounted) update(() => saving = false); }
                    },
                    icon: const Icon(Icons.save_outlined),
                  ),
                ]),
              ),
            );
          }),
        ])),
        TextButton(onPressed:()async{final d=await showDatePicker(context:ctx,initialDate:workDate,firstDate:DateTime(2020),lastDate:DateTime(2100));if(d!=null&&ctx.mounted)update(()=>workDate=d);},child:Text('Change ${recurring?'effective date':'work date'}: ${dateString(workDate)}')),
      ])),
      actions:[TextButton(onPressed:saving?null:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:saving||(assignmentsByEmployee.isEmpty&&(commonShift==null||selected.isEmpty))?null:(){if(commonShift!=null){for(final id in selected){assignmentsByEmployee.putIfAbsent(id,()=>commonShift!);}}Navigator.pop(ctx,true);},child:Text(assignmentsByEmployee.length==1?'Save':'Save All (${assignmentsByEmployee.length})'))],
    )));
    if(ok!=true||assignmentsByEmployee.isEmpty){
      if(anySingleSaved&&mounted) await refresh();
      return;
    }
    setState(()=>busy=true);
    var saved=0; final failures=<String>[];
    try {
      for(final entry in assignmentsByEmployee.entries){
        try{
          if(recurring){await api.rpc('set_employee_default_shift',params:{'p_employee':entry.key,'p_shift':entry.value,'p_effective_from':dateString(workDate)});}
          else{await api.rpc('assign_shift',params:{'p_employee':entry.key,'p_shift':entry.value,'p_date':dateString(workDate)});}
          saved++;
        }catch(e){failures.add('${employeeName(entry.key)}: ${smartHrErrorMessage(e)}');}
      }
      await refresh();
      message(failures.isEmpty?'Saved $saved ${recurring?'recurring ':''}shift assignment(s)':'Saved $saved; ${failures.length} failed (${failures.first}). Retry the failed employees.');
    }
    catch(e){message('Bulk assignment stopped: ${smartHrErrorMessage(e)}');}
    finally{if(mounted)setState(()=>busy=false);}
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
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  SmartHrReveal(delayMs: 70, child: const SmartHrSectionHeader(title: 'Shifts & Scheduling', subtitle: 'Manage work hours, assignments and shift templates', icon: Icons.schedule_outlined)),
                  const SizedBox(height: 12),
                  LayoutBuilder(builder: (context, constraints) {
                    final cols = constraints.maxWidth >= 850 ? 3 :
                        constraints.maxWidth >= 500 ? 2 : 1;
                    final metrics = [
                      ('Shift templates', templates.length, Icons.schedule_rounded,
                        const Color(0xFF0756B8)),
                      ('Dated assignments', assignments.length, Icons.event_available_rounded,
                        const Color(0xFF008F88)),
                      ('Default shifts', defaults.length, Icons.repeat_rounded,
                        const Color(0xFF8741CF)),
                    ];
                    final width = (constraints.maxWidth - 12 * (cols - 1)) / cols;
                    return Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        for (final metric in metrics)
                          SizedBox(
                            width: width,
                            child: Card(
                            color: Colors.white,
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Row(children: [
                                CircleAvatar(
                                  backgroundColor: metric.$4.withValues(alpha: .12),
                                  child: Icon(metric.$3, color: metric.$4)),
                                const SizedBox(width: 12),
                                Expanded(child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text('${metric.$2}', style: TextStyle(
                                      fontSize: 22, fontWeight: FontWeight.w800,
                                      color: metric.$4)),
                                    Text(metric.$1, style: const TextStyle(fontSize: 12)),
                                  ],
                                )),
                              ]),
                            ),
                          ),
                          ),
                      ],
                    );
                  }),
                  const SizedBox(height: 12),
                  if (error != null)
                    Text(
                      error!,
                      style: const TextStyle(color: Colors.red),
                    ),

                  if (widget.canManage) ...[
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Create Shift Template',
                              style: Theme.of(context)
                                  .textTheme.titleLarge,
                            ),
                            const SizedBox(height: 12),
                            SmartHrKeyboardField(
                              controller: name,
                              decoration: const InputDecoration(
                                labelText: 'Shift name',
                                border: OutlineInputBorder(),
                              ),
                            ),
                            Wrap(
                              spacing: 8,
                              children: [
                                TextButton(
                                  onPressed: () => chooseTime(true),
                                  child: Text(
                                    'Start ${start.format(context)}',
                                  ),
                                ),
                                TextButton(
                                  onPressed: () => chooseTime(false),
                                  child: Text(
                                    'End ${end.format(context)}',
                                  ),
                                ),
                              ],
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

                  const SizedBox(height: 12),
                  Text(
                    'Shift Templates',
                    style: Theme.of(context).textTheme.titleLarge,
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
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: Text('No matching shift templates.'),
                    ),
                  ...templates.where((t) => (t['name']?.toString() ?? '')
                      .toLowerCase().contains(templateSearch.text.trim().toLowerCase())).map(
                    (t) => Card(
                      child: ListTile(
                        title: Text('${t['name']}'),
                        subtitle: Text(
                          '${t['start_time']} — ${t['end_time']}  •  Grace: ${t['grace_minutes'] ?? '—'} min',
                        ),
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
                            Text('Shift Assignment',style:Theme.of(context).textTheme.titleLarge),
                            const SizedBox(height: 8),
                            const Text('Assign one employee or multiple employees from the same screen. Each employee can have a different shift.'),
                            const SizedBox(height: 14),
                            FilledButton.icon(
                              onPressed: busy ? null : bulkAssignShifts,
                              icon: const Icon(Icons.groups_2),
                              label: const Text('Bulk Shift Assignment'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 18),
                  Text(
                    'Assigned Shifts',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const Padding(padding: EdgeInsets.only(top: 4, bottom: 8), child: Text('Current shifts only. Older dated assignments are kept under Previous shift history.', style: TextStyle(fontSize: 12, color: Color(0xFF64748B)))),
                  for (final item in currentDefaults) Card(child: ListTile(
                    leading: const Icon(Icons.repeat),
                    title: Text('${employeeName(item['employee_id'])}: ${shiftName(item['shift_id'])}'),
                    subtitle: Text('Recurring from ${item['effective_from']} until changed'),
                  )),
                  if (assignments.isEmpty && defaults.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('No shifts assigned yet'),
                    ),
                  ...upcomingAssignments.map(
                    (a) => Card(
                      child: ListTile(
                        leading: const Icon(Icons.event_available),
                        title: Text(
                          employeeName(a['employee_id']),
                        ),
                        subtitle: Text(
                          '${shiftName(a['shift_id'])}\n'
                          'Date: ${a['work_date']}',
                        ),
                        isThreeLine: true,
                      ),
                    ),
                  ),
                  if (pastAssignments.isNotEmpty)
                    ExpansionTile(
                      title: Text('Previous shift history (${pastAssignments.length})'),
                      children: [
                        for (final a in pastAssignments.take(300))
                          ListTile(dense: true, title: Text('${employeeName(a['employee_id'])}: ${shiftName(a['shift_id'])}'), subtitle: Text('Date: ${a['work_date']}')),
                      ],
                    ),
                ],
              ),
      );
}
