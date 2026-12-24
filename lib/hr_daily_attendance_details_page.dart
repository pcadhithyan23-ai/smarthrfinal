import 'smarthr_shift_resolver.dart';
import 'employee_code_lookup.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'csv_export.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// HR daily snapshot. "Punched in" is not a payroll-approved present decision.
class HrDailyAttendanceDetailsPage extends StatefulWidget {
  const HrDailyAttendanceDetailsPage({super.key});
  @override
  State<HrDailyAttendanceDetailsPage> createState() => _HrDailyAttendanceDetailsPageState();
}

class _HrDailyAttendanceDetailsPageState extends State<HrDailyAttendanceDetailsPage> {
  final db = Supabase.instance.client;
  DateTime date = DateTime.now();
  String filter = 'all';
  String search = '';
  String branchFilter = 'all';
  String departmentFilter = 'all';
  Map<String, String> branchNames = {};
  Map<String, String> departmentNames = {};
  bool loading = false;
  String? error;
  List<Map<String, String>> rows = [];

  @override
  void initState() { super.initState(); load(); }

  String ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<List<Map<String, dynamic>>> pages(String table, String columns,
      PostgrestFilterBuilder<List<Map<String, dynamic>>> Function(
          PostgrestFilterBuilder<List<Map<String, dynamic>>>) apply,
      String orderColumn) async {
    final result = <Map<String, dynamic>>[];
    for (var offset = 0; ; offset += 500) {
      final batch = await apply(db.from(table).select(columns))
          .order(orderColumn).range(offset, offset + 499);
      result.addAll(List<Map<String, dynamic>>.from(batch));
      if (batch.length < 500) break;
    }
    return result;
  }

  Future<void> load() async {
    if (!mounted) return;
    setState(() { loading = true; error = null; });
    try {
      final selected = DateTime(date.year, date.month, date.day);
      final previousDay = DateTime(date.year, date.month, date.day - 1);
      final day = ymd(selected);
      final previousKey = ymd(previousDay);
      final fetchStart = previousDay.toUtc();
      final fetchEnd = selected.add(const Duration(days: 2)).toUtc();
      final next = selected.add(const Duration(days: 1));
      final fetched = await Future.wait<List<Map<String, dynamic>>>([
        pages('profiles', 'id,full_name,status', (q) => q.eq('status', 'active'), 'id'),
        pages('attendance_sessions', 'id,user_id,clock_in',
            (q) => q.gte('clock_in', fetchStart.toIso8601String())
                .lt('clock_in', fetchEnd.toIso8601String()), 'clock_in'),
        pages('leave_requests', 'employee_id,day_fraction,half_day_period',
            (q) => q.eq('status', 'approved').lte('start_date', day).gte('end_date', day), 'employee_id')
            .catchError((_) => pages('leave_requests', 'employee_id',
                (q) => q.eq('status', 'approved').lte('start_date', day).gte('end_date', day), 'employee_id')),
        pages('shift_assignments', 'employee_id,work_date,shift_templates(start_time,end_time)',
            (q) => q.gte('work_date', previousKey).lte('work_date', day), 'employee_id'),
        pages('employee_records', 'user_id,employee_code,branch_id,department_id', (q) => q, 'user_id'),
        pages('branches', 'id,name', (q) => q, 'id'),
        pages('departments', 'id,name', (q) => q, 'id'),
        pages('overtime_requests', 'employee_id',
            (q) => q.eq('status', 'approved').eq('work_date', day), 'employee_id')
            .catchError((_) => <Map<String, dynamic>>[]),
      ]);
      final profiles = fetched[0];
      final sessions = fetched[1];
      final leaves = fetched[2];
      final allShifts = <Map<String, dynamic>>[...fetched[3]];
      final records = fetched[4];
      final branchRows = fetched[5];
      final deptRows = fetched[6];
      final approvedOt = fetched[7];

      final activeIds = profiles.map((p) => p['id'].toString()).toSet();
      // Recurring shifts (no expiry) use the shared effective-shift resolution.
      final schedule = await smarthrFillRecurringShifts(
        db, allShifts, from: previousDay, to: selected, employeeIds: activeIds,
      );
      final shifts = allShifts.where((s) => (s['work_date']?.toString() ?? '').startsWith(day)).toList();
      final byShift = <String, Map<String, dynamic>>{
        for (final s in shifts) s['employee_id'].toString(): s,
      };
      final previousShifts = allShifts.where((s) => (s['work_date']?.toString() ?? '').startsWith(previousKey)).toList();
      final byPreviousShift = <String, Map<String, dynamic>>{
        for (final s in previousShifts) s['employee_id'].toString(): s,
      };
      final branchLabels = {for (final r in branchRows) r['id'].toString(): (r['name'] ?? 'Unnamed').toString()};
      final deptLabels = {for (final r in deptRows) r['id'].toString(): (r['name'] ?? 'Unnamed').toString()};
      final departments = {for (final r in records) r['user_id'].toString(): r['department_id']?.toString()};
      final assignedCodes = {for (final r in records) r['user_id'].toString(): (r['employee_code']?.toString().trim() ?? '')};
      final punched = <String>{
        ...approvedOt.map((r) => r['employee_id']?.toString()).whereType<String>(),
      };
      for (final r in sessions) {
        final uid = r['user_id']?.toString();
        if (uid == null) continue;
        final clockIn = DateTime.tryParse(r['clock_in']?.toString() ?? '')?.toLocal();
        if (clockIn == null) continue;
        DateTime? previousShiftCutoff;
        final prevTpl = byPreviousShift[uid]?['shift_templates'];
        if (prevTpl is Map && smarthrIsOvernight(prevTpl['start_time'], prevTpl['end_time'])) {
          final prevEnd = smarthrShiftEnd(previousDay, prevTpl['start_time'], prevTpl['end_time']);
          if (prevEnd != null) {
            previousShiftCutoff = smarthrIs24HourShift(prevTpl['start_time'], prevTpl['end_time'])
                ? prevEnd.subtract(const Duration(hours: 2))
                : prevEnd;
          }
        }
        final selTpl = byShift[uid]?['shift_templates'];
        var matchesSelectedShift = false;
        if (selTpl is Map) {
          final sStart = smarthrShiftStart(selected, selTpl['start_time']);
          final sEnd = smarthrShiftEnd(selected, selTpl['start_time'], selTpl['end_time']);
          if (sStart != null && sEnd != null) {
            final is24h = smarthrIs24HourShift(selTpl['start_time'], selTpl['end_time']);
            var winStart = sStart.subtract(is24h ? const Duration(hours: 2) : const Duration(hours: 6));
            if (previousShiftCutoff != null && previousShiftCutoff.isAfter(winStart)) {
              winStart = previousShiftCutoff;
            }
            final winEnd = is24h ? sEnd.subtract(const Duration(hours: 2)) : sEnd;
            matchesSelectedShift = !clockIn.isBefore(winStart) && clockIn.isBefore(winEnd);
          }
        }
        final onSelectedDate = !clockIn.isBefore(selected) &&
            clockIn.isBefore(next) &&
            (previousShiftCutoff == null || !clockIn.isBefore(previousShiftCutoff));
        if (matchesSelectedShift || onSelectedDate) {
          punched.add(uid);
        }
      }
      final onLeave = leaves.map((r) => r['employee_id']?.toString()).whereType<String>().toSet();
      final branches = <String, String?>{
        for (final r in records) r['user_id'].toString(): r['branch_id']?.toString(),
      };
      final eligible = <String>{};
      final now = DateTime.now();
      for (final shift in shifts) {
        final id = shift['employee_id']?.toString();
        if (id == null || schedule.isWeeklyOff(id, selected)) continue;
        if (onLeave.contains(id)) continue;
        if (schedule.isHoliday(id, selected)) continue;
        final template = shift['shift_templates'];
        if (template is! Map) continue;
        final startParts = template['start_time']?.toString().split(':') ?? [];
        final endParts = template['end_time']?.toString().split(':') ?? [];
        if (startParts.length < 2 || endParts.length < 2) continue;
        final sh = int.tryParse(startParts[0]); final sm = int.tryParse(startParts[1]);
        final eh = int.tryParse(endParts[0]); final em = int.tryParse(endParts[1]);
        if (sh == null || sm == null || eh == null || em == null ||
            sh < 0 || sh > 23 || eh < 0 || eh > 23 ||
            sm < 0 || sm > 59 || em < 0 || em > 59) {
          continue;
        }
        final startAt = DateTime(selected.year, selected.month, selected.day, sh, sm);
        var endAt = DateTime(selected.year, selected.month, selected.day, eh, em);
        if (!endAt.isAfter(startAt)) endAt = endAt.add(const Duration(days: 1));
        if (!now.isBefore(endAt)) eligible.add(id);
      }
      final items = profiles.map((p) {
        final id = p['id'].toString();
        final status = punched.contains(id) ? 'punched' :
            onLeave.contains(id) ? 'leave' :
            eligible.contains(id) ? 'absent' : 'unassessed';
        return <String, String>{
          'id': id,
          'employee_code': assignedCodes[id] ?? '',
          'name': p['full_name']?.toString() ?? 'Unnamed employee',
          'status': status,
          'branch': branches[id] ?? '',
          'department': departments[id] ?? '',
        };
      }).toList()..sort((a, b) => a['name']!.compareTo(b['name']!));
      if (mounted) {
        setState(() {
        rows = items;
        branchNames = branchLabels;
        departmentNames = deptLabels;
        if (branchFilter != 'all' && branchFilter.isNotEmpty && !branchLabels.containsKey(branchFilter)) {
          branchFilter = 'all';
        }
        if (departmentFilter != 'all' && departmentFilter.isNotEmpty && !deptLabels.containsKey(departmentFilter)) {
          departmentFilter = 'all';
        }
      });
      }
    } catch (e) {
      if (mounted) setState(() => error = 'Daily report unavailable: ${smartHrErrorMessage(e)}');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  String csvCell(String value) {
    final trimmed = value.trimLeft();
    final needsEscape = (trimmed.isNotEmpty && '=+-@'.contains(trimmed[0])) ||
        value.startsWith('\t') || value.startsWith('\r');
    final safe = needsEscape ? "'$value" : value;
    return '"${safe.replaceAll('"', '""')}"';
  }

  String exportCsv(List<Map<String, String>> items, Map<String, String> verifiedCodes) {
    final lines = <String>['Date,Employee,Employee ID,Branch,Department,Status'];
    for (final r in items) {
      lines.add([
        ymd(date), r['name'] ?? '', requiredAssignedEmployeeCode(verifiedCodes, r['id']),
        branchNames[r['branch']] ?? 'Unassigned',
        departmentNames[r['department']] ?? 'Unassigned',
        r['status'] ?? '',
      ].map(csvCell).join(','));
    }
    return '\uFEFF${lines.join('\r\n')}';
  }

  @override
  Widget build(BuildContext context) {
    final visible = rows.where((r) =>
        (filter == 'all' || r['status'] == filter) &&
        (branchFilter == 'all' || r['branch'] == branchFilter) &&
        (departmentFilter == 'all' || r['department'] == departmentFilter) &&
        '${r['name']} ${r['employee_code']}'.toLowerCase().contains(search.toLowerCase())).toList();
    final counts = <String, int>{
      for (final status in ['punched', 'leave', 'absent', 'unassessed'])
        status: rows.where((r) => r['status'] == status).length,
    };
    return Scaffold(
      appBar: AppBar(title: const Text('Daily Attendance Details'), actions: [
        IconButton(
          tooltip: 'Download filtered CSV',
          icon: const Icon(Icons.file_download_outlined),
          onPressed: () async {
            try {
              final verifiedCodes = await loadAssignedEmployeeCodes(
                db, visible.map((r) => r['id'] ?? ''));
              for (final row in visible) {
                final verified = requiredAssignedEmployeeCode(verifiedCodes, row['id']);
                if (verified != row['employee_code']) {
                  throw StateError('Employee ID changed. Refresh the report before exporting.');
                }
              }
              await saveCsv(Uint8List.fromList(utf8.encode(exportCsv(visible, verifiedCodes))), 'smarthr_daily_attendance_${ymd(date)}.csv');
            } catch (e) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('CSV download failed: ${smartHrErrorMessage(e)}')));
              }
            }
          },
        ),
        IconButton(tooltip: 'Refresh', onPressed: loading ? null : load,
            icon: const Icon(Icons.refresh)),
      ]),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SmartHrSectionHeader(
                    title: 'Daily Attendance Snapshot',
                    subtitle: 'Check punch activity, approved leaves, and unpunched shifts by date',
                    icon: Icons.fact_check_outlined,
                  ),
                  const SizedBox(height: 6),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SmartHrResponsiveGrid(
                            mobileColumns: 2,
                            tabletColumns: 3,
                            desktopColumns: 3,
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              DropdownButtonFormField<String>(
                                initialValue: branchFilter == 'all' || branchFilter.isEmpty || branchNames.containsKey(branchFilter) ? branchFilter : 'all',
                                isExpanded: true,
                                decoration: const InputDecoration(labelText: 'Branch', isDense: true),
                                items: [
                                  const DropdownMenuItem(value: 'all', child: Text('All branches', maxLines: 1, overflow: TextOverflow.ellipsis)),
                                  const DropdownMenuItem(value: '', child: Text('Unassigned branch', maxLines: 1, overflow: TextOverflow.ellipsis)),
                                  for (final e in branchNames.entries)
                                    DropdownMenuItem(value: e.key, child: Text(e.value, maxLines: 1, overflow: TextOverflow.ellipsis)),
                                ],
                                onChanged: (v) => setState(() => branchFilter = v ?? 'all'),
                              ),
                              DropdownButtonFormField<String>(
                                initialValue: departmentFilter == 'all' || departmentFilter.isEmpty || departmentNames.containsKey(departmentFilter) ? departmentFilter : 'all',
                                isExpanded: true,
                                decoration: const InputDecoration(labelText: 'Department', isDense: true),
                                items: [
                                  const DropdownMenuItem(value: 'all', child: Text('All departments', maxLines: 1, overflow: TextOverflow.ellipsis)),
                                  const DropdownMenuItem(value: '', child: Text('Unassigned department', maxLines: 1, overflow: TextOverflow.ellipsis)),
                                  for (final e in departmentNames.entries)
                                    DropdownMenuItem(value: e.key, child: Text(e.value, maxLines: 1, overflow: TextOverflow.ellipsis)),
                                ],
                                onChanged: (v) => setState(() => departmentFilter = v ?? 'all'),
                              ),
                              OutlinedButton.icon(onPressed: loading ? null : () async {
                                final picked = await showDatePicker(context: context,
                                  initialDate: date, firstDate: DateTime(2020), lastDate: DateTime.now());
                                if (picked != null && mounted) { setState(() => date = picked); await load(); }
                              }, icon: const Icon(Icons.date_range), label: Text(ymd(date))),
                            ],
                          ),
                          const SizedBox(height: 10),
                          SmartHrResponsiveGrid(
                            mobileColumns: 2,
                            tabletColumns: 3,
                            desktopColumns: 5,
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final entry in <String, String>{
                                'all': 'All (${rows.length})',
                                'punched': 'Punched in (${counts['punched']})',
                                'leave': 'Approved leave (${counts['leave']})',
                                'absent': 'Absent (${counts['absent']})',
                                'unassessed': 'Not assessed (${counts['unassessed']})',
                              }.entries)
                                ChoiceChip(
                                  label: SizedBox(
                                    width: double.infinity,
                                    child: Text(entry.value, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis),
                                  ),
                                  selected: filter == entry.key,
                                  showCheckmark: false,
                                  onSelected: (_) => setState(() => filter = entry.key),
                                ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          SmartHrKeyboardField(decoration: const InputDecoration(labelText: 'Search employee',
                              prefixIcon: Icon(Icons.search), border: OutlineInputBorder()),
                              onChanged: (v) => setState(() => search = v)),
                        ],
                      ),
                    ),
                  ),
                  if (loading) const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: LinearProgressIndicator()),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 4),
                    child: Text('Punched in = at least one clock-in or approved Comp-Off/OT work on this date. '
                        'Absent = active employee with a completed assigned shift and no punch, '
                        'excluding approved leave, weekly off and mandatory holidays.',
                        style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B))),
                  ),
                  if (error != null) Padding(padding: const EdgeInsets.only(bottom: 6), child: SelectableText(error!, style: const TextStyle(color: Colors.red))),
                ],
              ),
            ),
          ),
          if (visible.isEmpty && !loading)
            const SliverPadding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 24),
              sliver: SliverToBoxAdapter(
                child: SmartHrEmptyCard(
                  icon: Icons.people_outline,
                  title: 'No matching employees',
                  subtitle: 'Adjust the selected status, branch, department or date.',
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              sliver: SliverList.builder(
                itemCount: visible.length,
                itemBuilder: (_, i) {
                  final row = visible[i];
                  final status = row['status']!;
                  final labelText = {
                    'punched': 'Punched in', 'leave': 'Approved leave',
                    'absent': 'Absent', 'unassessed': 'Not assessed',
                  }[status]!;
                  final pillColor = switch (status) {
                    'punched' => const Color(0xFF16A34A),
                    'leave' => const Color(0xFF7C3AED),
                    'absent' => const Color(0xFFDC2626),
                    _ => const Color(0xFF64748B),
                  };
                  return Card(child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: pillColor.withValues(alpha: 0.12),
                      child: Icon(status == 'punched' ? Icons.login :
                          status == 'leave' ? Icons.event_available :
                          status == 'absent' ? Icons.event_busy : Icons.help_outline,
                          color: pillColor),
                    ),
                    title: Text(row['name']!, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('${row['employee_code']?.isNotEmpty == true ? row['employee_code'] : 'No ID'} • ${branchNames[row['branch']] ?? 'Unassigned branch'}'
                      ' • ${departmentNames[row['department']] ?? 'Unassigned department'}'),
                    trailing: SmartHrStatusPill(labelText, color: pillColor),
                  ));
                },
              ),
            ),
        ],
      ),
    );
  }
}
