import 'smarthr_keyboard_field.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';
import 'package:flutter/material.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'csv_export.dart';
import 'employee_code_lookup.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Read-only audit viewer. Supabase RLS is the authorization boundary.
class AuditLogsPage extends StatefulWidget {
  const AuditLogsPage({super.key});
  @override
  State<AuditLogsPage> createState() => _AuditLogsPageState();
}

class _AuditLogsPageState extends State<AuditLogsPage> {
  final searchController = TextEditingController();
  bool loading = false;
  int page = 0;
  int pageSize = 500;
  bool filtersOpen = false;
  final Map<String, String> names = {};
  final Map<String, String> codes = {};
  String person(Object? id) {
    if (id == null) return 'System';
    final key = id.toString();
    final name = names[key];
    final code = codes[key];
    return [if (name != null && name.isNotEmpty) name, if (code != null && code.isNotEmpty) code].isEmpty ? key : [if (name != null && name.isNotEmpty) name, if (code != null && code.isNotEmpty) code].join(' · ');
  }
  String? error;
  String category = 'All';
  String status = 'All';
  DateTimeRange? range;
  List<Map<String, dynamic>> events = [];
  static const categories = ['All', 'Attendance', 'Leave', 'Payroll', 'Employee', 'Login', 'Other'];

  @override
  void initState() {
    super.initState();
    searchController.addListener(_refresh);
    load();
  }

  void _refresh() { if (mounted) setState(() { page = 0; }); }

  @override
  void dispose() {
    searchController.removeListener(_refresh);
    searchController.dispose();
    super.dispose();
  }

  String _category(String action) {
    final a = action.toLowerCase();
    if (a.contains('attendance') || a.contains('punch') || a.contains('clock') || a.contains('correction') || a.contains('shift')) return 'Attendance';
    if (a.contains('leave') || a.contains('holiday')) return 'Leave';
    if (a.contains('payroll') || a.contains('salary') || a.contains('loan') || a.contains('payslip')) return 'Payroll';
    if (a.contains('employee') || a.contains('profile') || a.contains('user') || a.contains('approval')) return 'Employee';
    if (a.contains('login') || a.contains('sign_in') || a.contains('auth')) return 'Login';
    return 'Other';
  }

  String _status(Map<String, dynamic> e) {
    final d = e['details'];
    if (d is Map) {
      final s = '${d['status'] ?? d['result'] ?? ''}'.toLowerCase();
      if (s.contains('fail') || s.contains('error') || s.contains('reject')) return 'Failed';
      if (s.contains('success') || s.contains('approved')) return 'Success';
    }
    return 'Unknown';
  }

  DateTime? _date(Map<String, dynamic> e) => DateTime.tryParse('${e['created_at'] ?? ''}')?.toLocal();

  List<Map<String, dynamic>> get visible {
    final q = searchController.text.trim().toLowerCase();
    return events.where((e) {
      final action = '${e['action'] ?? ''}';
      final date = _date(e);
      if (category != 'All' && _category(action) != category) return false;
      if (status != 'All' && _status(e) != status) return false;
      if (range != null) {
        final endExclusive = DateTime(range!.end.year, range!.end.month, range!.end.day + 1);
        if (date == null || date.isBefore(range!.start) || !date.isBefore(endExclusive)) return false;
      }
      if (q.isNotEmpty && !'${person(e['actor_id'])} ${person(e['target_user_id'])} ${e['actor_id']} ${e['target_user_id']} $action ${e['details']}'.toLowerCase().contains(q)) return false;
      return true;
    }).toList();
  }

  Future<void> load() async {
    setState(() { loading = true; error = null; });
    try {
      final data = await Supabase.instance.client.from('audit_events')
          .select('id,actor_id,action,target_user_id,details,created_at')
          .gte('created_at', DateTime.now().toUtc().subtract(const Duration(days: 30)).toIso8601String())
          .order('created_at', ascending: false).limit(500);
      final loaded = List<Map<String, dynamic>>.from(data);
      final nextNames = <String, String>{};
      final nextCodes = <String, String>{};
      final ids = loaded.expand((e) => [e['actor_id'], e['target_user_id']]).whereType<String>().toSet().toList();
      final client = Supabase.instance.client;
      await Future.wait([
        for (var i = 0; i < ids.length; i += 50)
          () async {
            final batch = ids.skip(i).take(50).toList();
            try {
              final rows = await client.from('profiles').select('id,full_name').inFilter('id', batch);
              for (final r in rows) { nextNames['${r['id']}'] = '${r['full_name'] ?? ''}'; }
            } catch (_) { /* Restricted profiles retain ID fallback. */ }
            try {
              final rows = await client.from('employee_records').select('user_id,employee_code').inFilter('user_id', batch);
              for (final r in rows) { nextCodes['${r['user_id']}'] = '${r['employee_code'] ?? ''}'; }
            } catch (_) { /* Restricted records retain ID fallback. */ }
          }(),
      ]);
      if (mounted) {
        setState(() {
          names
            ..clear()
            ..addAll(nextNames);
          codes
            ..clear()
            ..addAll(nextCodes);
          events = loaded;
          page = 0;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = 'Unable to load audit events. Check your role and connection.\n${smartHrErrorMessage(e)}');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  String _displayTime(Map<String, dynamic> event) {
    final date = _date(event);
    if (date == null) return '${event['created_at'] ?? 'Unknown date'}';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(date.day)}/${two(date.month)}/${date.year}  ${two(date.hour)}:${two(date.minute)}';
  }

  // Escape quotes/newlines and prevent spreadsheet formula execution from log data.
  String _csvCell(Object? value) {
    var text = (value ?? '').toString().replaceAll('\r\n', ' ').replaceAll('\n', ' ').replaceAll('\r', ' ');
    final trimmed = text.trimLeft();
    if ((text.isNotEmpty && '\t\r'.contains(text[0])) ||
        (trimmed.isNotEmpty && '=+-@'.contains(trimmed[0]))) {
      text = "'$text";
    }
    return '"${text.replaceAll('"', '""')}"';
  }

  // Audit exports must never substitute an internal auth UUID for an
  // admin-assigned Employee ID. System actors have no employee identifier.
  Future<void> exportCsv() async {
    try {
      final selected = visible;
      final employeeIds = selected.expand((e) => [e['actor_id'], e['target_user_id']])
          .whereType<String>().toSet();
      final assigned = await loadAssignedEmployeeCodes(
        Supabase.instance.client, employeeIds,
      );
      String assignedId(Object? userId) {
        if (userId == null) return '';
        final code = assigned[userId.toString()]?.trim() ?? '';
        return code.isEmpty ? 'Not assigned' : code;
      }
      String displayName(Object? userId) {
        if (userId == null) return 'System';
        final name = names[userId.toString()]?.trim() ?? '';
        return name.isEmpty ? 'Employee' : name;
      }
      final rows = <List<Object?>>[
        ['Date & Time (Local)', 'Action', 'Category', 'Status',
         'Performed By', 'Performed By Employee ID',
         'Affected Employee', 'Affected Employee ID', 'Details'],
        for (final e in selected)
          [_displayTime(e), e['action'], _category('${e['action']}'),
           _status(e), displayName(e['actor_id']), assignedId(e['actor_id']),
           displayName(e['target_user_id']), assignedId(e['target_user_id']),
           e['details'] is Map || e['details'] is List
               ? jsonEncode(e['details']) : e['details']],
      ];
      final csv = '\uFEFF${rows.map((r) => r.map(_csvCell).join(',')).join('\r\n')}\r\n';
      await saveCsv(Uint8List.fromList(utf8.encode(csv)), 'smarthr_audit_logs_30_days.csv');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('CSV download failed: ${smartHrErrorMessage(e)}'),
        ));
      }
    }
  }

  Widget _filter(String label, String value, List<String> options, ValueChanged<String?> changed) {
    return DropdownButtonFormField<String>(
      key: ValueKey('$label-$value'),
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true),
      items: options.map((s) => DropdownMenuItem(value: s, child: Text(s, maxLines: 1, overflow: TextOverflow.ellipsis))).toList(),
      onChanged: changed,
    );
  }

  void _details(Map<String, dynamic> e) {
    showModalBottomSheet<void>(
      context: context, isScrollControlled: true, showDragHandle: true,
      builder: (context) => SafeArea(child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text('${e['action'] ?? 'Activity'}'.replaceAll('_', ' '), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 16),
          _detailRow('Time', _displayTime(e)),
          _detailRow('Category', _category('${e['action']}')),
          _detailRow('Status', _status(e)),
          _detailRow('Performed by', person(e['actor_id'])),
          _detailRow('Affected employee', e['target_user_id'] == null ? '—' : person(e['target_user_id'])),
          _detailRow('Event ID', '${e['id'] ?? '—'}'),
          const SizedBox(height: 12),
          const Text('Recorded details', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          SelectableText('${e['details'] ?? {}}'),
          const SizedBox(height: 12),
          const Text('Before/after values appear only when the event recorded them.', style: TextStyle(fontSize: 12)),
        ])),
      )),
    );
  }

  Widget _detailRow(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey)),
      SelectableText(value),
    ]),
  );

  @override
  Widget build(BuildContext context) {
    final items = visible;
    final shown = items;
    return Scaffold(
      appBar: AppBar(title: const Text('Audit Logs'), actions: [
        IconButton(tooltip: 'Download filtered CSV', onPressed: loading || items.isEmpty ? null : exportCsv, icon: const Icon(Icons.file_download_outlined)),
        IconButton(tooltip: 'Refresh', onPressed: loading ? null : load, icon: const Icon(Icons.refresh)),
      ]),
      body: SafeArea(child: LayoutBuilder(builder: (context, constraints) {
        final wide = constraints.maxWidth >= 850;
        return ListView(padding: const EdgeInsets.all(16), children: [
          const SmartHrSectionHeader(
            title: 'Audit Logs',
            subtitle: 'Track security-sensitive changes and approvals (last 30 days)',
            icon: Icons.policy_outlined,
          ),
          const SizedBox(height: 8),
          SmartHrResponsiveGrid(
            mobileColumns: 2,
            tabletColumns: 4,
            desktopColumns: 4,
            spacing: 8,
            runSpacing: 8,
            children: [
              SmartHrCompactMetricChip(
                label: 'Total',
                value: '${events.length}',
                accent: SmartHrTheme.primary,
                dotColor: SmartHrTheme.primary,
              ),
              SmartHrCompactMetricChip(
                label: 'Success',
                value: '${events.where((e) => _status(e) == 'Success').length}',
                accent: const Color(0xFF16A34A),
                dotColor: const Color(0xFF16A34A),
              ),
              SmartHrCompactMetricChip(
                label: 'Failed',
                value: '${events.where((e) => _status(e) == 'Failed').length}',
                accent: const Color(0xFFDC2626),
                dotColor: const Color(0xFFDC2626),
              ),
              SmartHrCompactMetricChip(
                label: 'Unknown',
                value: '${events.where((e) => _status(e) == 'Unknown').length}',
                accent: const Color(0xFF64748B),
                dotColor: const Color(0xFF64748B),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: SmartHrKeyboardField(controller: searchController, decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search activity, name or ID', isDense: true, border: OutlineInputBorder()))),
            const SizedBox(width: 8),
            OutlinedButton.icon(onPressed: () => setState(() => filtersOpen = !filtersOpen), icon: const Icon(Icons.tune), label: const Text('Filters')),
          ]),
          if (filtersOpen) ...[
            const SizedBox(height: 8),
            SmartHrResponsiveGrid(
              mobileColumns: 2,
              tabletColumns: 4,
              desktopColumns: 4,
              spacing: 8,
              runSpacing: 8,
              children: [
                _filter('Activity', category, categories, (v) => setState(() { category = v ?? 'All'; page = 0; })),
                _filter('Status', status, const ['All', 'Success', 'Failed', 'Unknown'], (v) => setState(() { status = v ?? 'All'; page = 0; })),
                OutlinedButton.icon(onPressed: () async {
                  final selected = await showDateRangePicker(context: context, firstDate: DateTime(2020), lastDate: DateTime.now(), initialDateRange: range);
                  if (selected != null && mounted) setState(() { range = selected; page = 0; });
                }, icon: const Icon(Icons.date_range, size: 18), label: Text(
                  range == null ? 'Date range' : '${range!.start.toString().substring(0, 10)} – ${range!.end.toString().substring(0, 10)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                )),
                OutlinedButton(
                  onPressed: () {
                    searchController.clear();
                    setState(() { category = 'All'; status = 'All'; range = null; page = 0; });
                  },
                  child: const Text('Clear filters'),
                ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Text('${items.length} matching · Last 30 days · Unknown is not failure', style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 8),
          if (loading) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
          else if (error != null) Card(child: Padding(padding: const EdgeInsets.all(14), child: SelectableText(error!, style: TextStyle(color: Theme.of(context).colorScheme.error))))
          else if (shown.isEmpty) const SmartHrEmptyCard(icon: Icons.history_toggle_off, title: 'No matching audit events', subtitle: 'Adjust your search or filters to view other events.')
          else if (wide) Card(child: Column(children: [
            Container(
              decoration: BoxDecoration(
                color: SmartHrTheme.subtleSurface(context),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(children: [
                Expanded(flex: 3, child: Text('Activity', style: TextStyle(fontWeight: FontWeight.w700, color: SmartHrTheme.inkColor(context)))),
                Expanded(flex: 2, child: Text('Performed by', style: TextStyle(fontWeight: FontWeight.w700, color: SmartHrTheme.inkColor(context)))),
                Expanded(flex: 2, child: Text('Date & time', style: TextStyle(fontWeight: FontWeight.w700, color: SmartHrTheme.inkColor(context)))),
                Expanded(child: Text('Status', style: TextStyle(fontWeight: FontWeight.w700, color: SmartHrTheme.inkColor(context)))),
                const SizedBox(width: 24),
              ]),
            ),
            const Divider(height: 1),
            for (final e in shown) InkWell(onTap: () => _details(e), child: Column(children: [Padding(padding: const EdgeInsets.all(12), child: Row(children: [
              Expanded(flex: 3, child: Text('${e['action'] ?? 'Activity'}'.replaceAll('_', ' '), style: const TextStyle(fontWeight: FontWeight.w600))),
              Expanded(flex: 2, child: Text(person(e['actor_id']), maxLines: 2, overflow: TextOverflow.ellipsis)),
              Expanded(flex: 2, child: Text(_displayTime(e))),
              Expanded(child: Align(alignment: Alignment.centerLeft, child: SmartHrStatusPill(_status(e)))),
              Icon(Icons.chevron_right, color: SmartHrTheme.mutedInk(context)),
            ])), const Divider(height: 1)])),
          ]))
          else for (final e in shown) Card(child: ListTile(
            title: Text('${e['action'] ?? 'Activity'}'.replaceAll('_', ' '), style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text('${person(e['actor_id'])}\n${_displayTime(e)}'),
            isThreeLine: true,
            trailing: SmartHrStatusPill(_status(e)),
            onTap: () => _details(e),
          )),

        ]);
      })),
    );
  }
}
