import 'corporate_module_ui.dart';
import 'smarthr_dialog_utils.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class HolidaysPage extends StatefulWidget {
  final bool canManage;
  const HolidaysPage({super.key, required this.canManage});
  @override
  State<HolidaysPage> createState() => _HolidaysPageState();
}

class _HolidaysPageState extends State<HolidaysPage> {
  final api = Supabase.instance.client;
  final title = TextEditingController();
  DateTime date = DateTime.now();
  String? branchId;
  bool optional = false, busy = false, loading = true;
  int viewingYear = DateTime.now().year;
  bool upcomingOnly = false;
  int? viewingMonth; // null means all remaining months
  String? filterBranchId; // null means all branches
  String? error;
  String? employeeBranchId;
  String typeFilter = "All Types";
  int page = 0;
  static const int pageSize = 8;
  List<Map<String, dynamic>> holidays = [], branches = [];
  @override
  void initState() {
    super.initState();
    refresh();
  }

  @override
  void dispose() {
    title.dispose();
    super.dispose();
  }

  String iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  Future<void> refresh() async {
    if (mounted) setState(() { loading = true; error = null; });
    try {
      final user = api.auth.currentUser;
      if (!widget.canManage && user == null) throw StateError('Sign in required');
      final results = await Future.wait<dynamic>([
        widget.canManage
            ? Future.value(null)
            : api.from('employee_records').select('branch_id').eq('user_id', user!.id).maybeSingle(),
        api.from('holidays').select('id,holiday_date,title,branch_id,is_optional').order('holiday_date'),
        api.from('branches').select('id,name').eq('active', true).order('name'),
      ]);
      if (!widget.canManage) {
        final record = results[0] as Map<String, dynamic>?;
        employeeBranchId = record?['branch_id']?.toString();
      }
      final h = results[1] as List;
      final b = results[2] as List;
      if (mounted) {
        setState(() {
          holidays = List<Map<String, dynamic>>.from(h);
          branches = List<Map<String, dynamic>>.from(b);
          error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = smartHrErrorMessage(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  // These three nationwide fixed-date public holidays can be calculated
  // without a network feed. Variable-date Kerala holidays require official
  // annual notifications and must not be guessed.
  List<Map<String, dynamic>> get nationalHolidays {
    final year = viewingYear;
    return [
      {'id': 'national-$year-01-26', 'holiday_date': '$year-01-26',
       'title': 'Republic Day', 'branch_id': null, 'is_optional': false,
       'source': 'India – fixed national holiday'},
      {'id': 'national-$year-08-15', 'holiday_date': '$year-08-15',
       'title': 'Independence Day', 'branch_id': null, 'is_optional': false,
       'source': 'India – fixed national holiday'},
      {'id': 'national-$year-10-02', 'holiday_date': '$year-10-02',
       'title': 'Gandhi Jayanti', 'branch_id': null, 'is_optional': false,
       'source': 'India – fixed national holiday'},
    ];
  }

  List<Map<String, dynamic>> get visibleHolidaySource {
    final merged = <String, Map<String, dynamic>>{};
    for (final h in nationalHolidays) {
      merged['${h['holiday_date']}|${h['title'].toString().toLowerCase()}|${h['branch_id'] ?? ''}'] = h;
    }
    for (final h in holidays) {
      merged['${h['holiday_date']}|${h['title'].toString().toLowerCase()}|${h['branch_id'] ?? ''}'] = h;
    }
    final values = merged.values.toList();
    values.sort((a, b) => a['holiday_date'].toString()
        .compareTo(b['holiday_date'].toString()));
    return values;
  }

  void message(String value) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(value)));
    }
  }

  Future<void> create() async {
    if (!mounted) return;
    if (title.text.trim().length < 2) {
      message('Enter a holiday name');
      return;
    }
    setState(() => busy = true);
    try {
      await api.rpc('save_holiday', params: {
        'p_date': iso(date),
        'p_title': title.text.trim(),
        'p_branch_id': branchId,
        'p_optional': optional
      });
      if (!mounted) return;
      title.clear();
      await refresh();
      message('Holiday saved');
    } catch (e) {
      message('Unable to save: ${smartHrErrorMessage(e)}');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> remove(String id) async {
    final ok = await showSmartHrGlassDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
                title: SmartHrDialogHeader(
                  icon: Icons.event_busy_outlined,
                  accent: Colors.red.shade700,
                  title: 'Delete Holiday',
                  subtitle: 'This action will be recorded in the audit log',
                ),
                content: SmartHrDialogWidth(
                  maxWidth: 400,
                  child: SmartHrDialogNotice(
                    icon: Icons.warning_amber_rounded,
                    accent: Colors.red.shade700,
                    text: 'Are you sure you want to delete this holiday? It will immediately disappear from employee calendars.',
                  ),
                ),
                actions: [
                  OutlinedButton(
                      onPressed: () => Navigator.pop(c, false),
                      child: const Text('Cancel')),
                  FilledButton.icon(
                      icon: const Icon(Icons.delete_outline, size: 18),
                      style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
                      onPressed: () => Navigator.pop(c, true),
                      label: const Text('Delete'))
                ]));
    if (ok != true || !mounted) return;
    try {
      await api.rpc('remove_holiday', params: {'p_id': id});
      if (!mounted) return;
      await refresh();
      message('Holiday deleted');
    } catch (e) {
      message('Unable to delete: ${smartHrErrorMessage(e)}');
    }
  }

  String branchName(Map<String, dynamic> h) {
    if (h['branch_id'] == null) return 'All Branches';
    for (final b in branches) {
      if (b['id'].toString() == h['branch_id'].toString()) return b['name'].toString();
    }
    return 'Branch';
  }

  List<Map<String, dynamic>> get filteredHolidays {
    return visibleHolidaySource.where((h) {
      final d = DateTime.tryParse(h['holiday_date']?.toString() ?? '');
      if (d == null || d.year != viewingYear) return false;
      if (!widget.canManage && h['branch_id'] != null && h['branch_id'].toString() != employeeBranchId) return false;
      if (!widget.canManage && viewingMonth != null && d.month != viewingMonth) return false;
      if (filterBranchId != null && h['branch_id'] != null && h['branch_id'].toString() != filterBranchId) return false;
      if (typeFilter == 'Optional' && h['is_optional'] != true) return false;
      if (typeFilter == 'Public Holiday' && h['is_optional'] == true) return false;
      return true;
    }).toList();
  }

  Future<void> addHolidayDialog() async {
    title.clear();
    date = DateTime.now();
    branchId = null;
    optional = false;
    String? dialogError;
    await showSmartHrGlassDialog<void>(context: context, builder: (dialogContext) => StatefulBuilder(
      builder: (context, updateDialog) => AlertDialog(
        title: const SmartHrDialogHeader(
          icon: Icons.event_available_outlined,
          title: 'Add Holiday',
          subtitle: 'Configure date, branch scope and optional flag',
        ),
        content: SmartHrDialogWidth(maxWidth: 440, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SmartHrKeyboardField(controller: title, maxLength: 120, textInputAction: TextInputAction.done,
            onChanged: (_) { if (dialogError != null) updateDialog(() => dialogError = null); },
            onSubmitted: (_) async {
              if (busy) return;
              if (title.text.trim().length < 2) { updateDialog(() => dialogError = 'Enter a holiday name (at least 2 characters).'); return; }
              Navigator.pop(dialogContext);
              await create();
            }, decoration: const InputDecoration(labelText: 'Holiday name *', helperText: 'Minimum 2 characters required', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          OutlinedButton.icon(onPressed: () async {
            final selected = await showDatePicker(context: dialogContext, initialDate: date, firstDate: DateTime(2020), lastDate: DateTime(2100));
            if (selected != null && dialogContext.mounted) updateDialog(() => date = selected);
          }, icon: const Icon(Icons.calendar_month_outlined), label: Text('Date: ${iso(date)}')),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(initialValue: branchId == null || branches.any((b) => b['id'].toString() == branchId) ? branchId : null, isExpanded: true,
            decoration: const InputDecoration(labelText: 'Branch', border: OutlineInputBorder()),
            items: [const DropdownMenuItem<String>(value: null, child: Text('All Branches', maxLines: 1, overflow: TextOverflow.ellipsis)),
              ...branches.map((b) => DropdownMenuItem<String>(value: b['id'].toString(), child: Text(b['name'].toString(), maxLines: 1, overflow: TextOverflow.ellipsis)))],
            onChanged: (v) => updateDialog(() => branchId = v)),
          const SizedBox(height: 6),
          SmartHrSwitchTile(leading: const Icon(Icons.event_note_outlined), title: const Text('Optional holiday'), subtitle: const Text('Employees may choose whether to observe this holiday'), value: optional,
            onChanged: (v) => updateDialog(() => optional = v)),
          if (dialogError != null) ...[
            const SizedBox(height: 10),
            SmartHrDialogNotice(icon: Icons.error_outline_rounded, accent: Colors.red.shade700, text: dialogError!),
          ],
        ]))),
        actions: [OutlinedButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
          FilledButton.icon(icon: const Icon(Icons.save_outlined, size: 18), onPressed: busy ? null : () async {
            if (title.text.trim().length < 2) { updateDialog(() => dialogError = 'Enter a holiday name (at least 2 characters).'); return; }
            Navigator.pop(dialogContext);
            await create();
          }, label: const Text('Save Holiday'))],
      )));
  }

  static const months = ['January','February','March','April','May','June','July','August','September','October','November','December'];
  Widget employeeView() {
    final dark = SmartHrTheme.isDark(context);
    final allRecords = filteredHolidays.where((h) => DateTime.tryParse(h['holiday_date'].toString()) != null).toList();
    final today = DateTime.now();
    final start = DateTime(today.year, today.month, today.day);
    final upcoming = allRecords.where((h) => !(DateTime.tryParse(h['holiday_date'].toString())?.isBefore(start) ?? true)).toList();
    upcoming.sort((a,b) => a['holiday_date'].toString().compareTo(b['holiday_date'].toString()));
    final next = upcoming.isEmpty ? null : upcoming.first;
    final nextDate = next == null ? null : DateTime.tryParse(next['holiday_date'].toString());
    final records = upcomingOnly ? upcoming : allRecords;
    return Scaffold(
      appBar: AppBar(title: const Text('My Holidays'), actions: [IconButton(onPressed: refresh, icon: const Icon(Icons.refresh))]),
      body: loading ? const SmartHrSkeletonLoader.page(rows: 5, withMetrics: false) : error != null ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [const Text('Unable to load holidays'), TextButton(onPressed: refresh, child: const Text('Retry'))])) : ListView(padding: const EdgeInsets.all(18), children: [
        Container(padding: const EdgeInsets.all(22), decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), gradient: const LinearGradient(colors: [Color(0xFF146B91), Color(0xFF159BBA)])), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('UPCOMING HOLIDAY', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.bold)),
          const SizedBox(height: 12), Text(next == null ? 'No upcoming holidays in this view' : next['title'].toString(), style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold)),
          if (next != null && nextDate != null) ...[
            Text('${next['holiday_date']}  •  ${branchName(next)}', style: const TextStyle(color: Colors.white)),
            const SizedBox(height: 8),
            Text('${nextDate.difference(start).inDays} days to go', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
          ],
        ])),
        const SizedBox(height: 18),
        SmartHrResponsiveGrid(
          mobileColumns: 2,
          tabletColumns: 3,
          desktopColumns: 3,
          spacing: 10,
          runSpacing: 10,
          children: [
            DropdownButtonFormField<int>(
              isExpanded: true,
              initialValue: viewingYear,
              decoration: const InputDecoration(labelText: 'Year'),
              items: List.generate(11, (i) => today.year - 5 + i)
                  .map((y) => DropdownMenuItem(value: y, child: Text('$y', maxLines: 1, overflow: TextOverflow.ellipsis)))
                  .toList(),
              onChanged: (v) => setState(() => viewingYear = v ?? viewingYear),
            ),
            DropdownButtonFormField<int>(
              isExpanded: true,
              initialValue: viewingMonth,
              decoration: const InputDecoration(labelText: 'Month'),
              items: [
                const DropdownMenuItem<int>(value: null, child: Text('All months', maxLines: 1, overflow: TextOverflow.ellipsis)),
                ...List.generate(
                  12,
                  (i) => DropdownMenuItem<int>(value: i + 1, child: Text(months[i], maxLines: 1, overflow: TextOverflow.ellipsis)),
                ),
              ],
              onChanged: (v) => setState(() => viewingMonth = v),
            ),
            OutlinedButton.icon(
              onPressed: () => setState(() => upcomingOnly = !upcomingOnly),
              style: OutlinedButton.styleFrom(
                backgroundColor: upcomingOnly
                    ? SmartHrTheme.primary.withValues(alpha: 0.12)
                    : null,
                foregroundColor:
                    upcomingOnly ? SmartHrTheme.primary : SmartHrTheme.inkColor(context),
                side: BorderSide(
                  color: upcomingOnly
                      ? SmartHrTheme.primary
                      : SmartHrTheme.border(context),
                ),
              ),
              icon: Icon(
                upcomingOnly
                    ? Icons.check_circle_rounded
                    : Icons.upcoming_outlined,
                size: 18,
              ),
              label: const Text('Upcoming only', maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
        const SizedBox(height: 12), Text('${records.length} holidays', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        if (records.isEmpty) const Padding(padding: EdgeInsets.only(top: 12), child: SmartHrEmptyCard(icon: Icons.event_busy_outlined, title: 'No holidays for this period', subtitle: 'Try switching the year, month, or Upcoming only filter.')),
        for (var i = 0; i < records.length; i++) ...[
          Builder(builder: (_) {
            final curDate = DateTime.tryParse(records[i]['holiday_date'].toString()) ?? start;
            final prevDate = i == 0 ? null : DateTime.tryParse(records[i-1]['holiday_date'].toString());
            final badgeBg = SmartHrTheme.primary.withValues(alpha: dark ? .20 : .10);
            final badgeFg = dark ? const Color(0xFF60A5FA) : const Color(0xFF095CB9);
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (i == 0 || prevDate == null || curDate.month != prevDate.month)
                Padding(padding: const EdgeInsets.only(top: 18, bottom: 8), child: Text(months[curDate.month - 1], style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16))),
              Card(child: ListTile(contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6), leading: Container(width: 48, height: 52, decoration: BoxDecoration(color: badgeBg, borderRadius: BorderRadius.circular(12)), alignment: Alignment.center, child: Text('${curDate.day}', style: TextStyle(fontSize: 22, color: badgeFg, fontWeight: FontWeight.bold))), title: Text(records[i]['title'].toString(), style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text('${['Mon','Tue','Wed','Thu','Fri','Sat','Sun'][curDate.weekday - 1]} • ${branchName(records[i])}', style: TextStyle(color: SmartHrTheme.mutedInk(context))), trailing: SmartHrStatusPill(records[i]['is_optional'] == true ? 'Optional' : curDate.isBefore(start) ? 'Past' : 'Upcoming', color: records[i]['is_optional'] == true ? const Color(0xFF7C3AED) : curDate.isBefore(start) ? const Color(0xFF64748B) : const Color(0xFF0284C7)))),
            ]);
          }),
        ],
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.canManage) return employeeView();
    final dark = SmartHrTheme.isDark(context);
    final records = filteredHolidays;
    final maxPage = records.isEmpty ? 0 : (records.length - 1) ~/ pageSize;
    final currentPage = page > maxPage ? maxPage : page;
    final visible = records.skip(currentPage * pageSize).take(pageSize).toList();
    final holidaysCount = records.where((h) => h['is_optional'] != true).length;
    final optionalCount = records.length - holidaysCount;
    return Scaffold(
      appBar: AppBar(title: const Text('Holiday Management'), actions: [IconButton(onPressed: refresh, icon: const Icon(Icons.refresh), tooltip: 'Refresh')]),
      body: ListView(padding: const EdgeInsets.all(18), children: [
        const SmartHrSectionHeader(
          title: 'Holiday Management',
          subtitle: 'Create public and optional holidays across branches',
          icon: Icons.calendar_month_outlined,
        ),
        if (widget.canManage)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: busy ? null : addHolidayDialog,
                icon: const Icon(Icons.add),
                label: const Text('Add Holiday'),
              ),
            ),
          ),
        CorporateMetricStrip(items: [
          CorporateMetricItem('Holidays', '$holidaysCount', Icons.event_available_outlined, const Color(0xFF059669)),
          CorporateMetricItem('Optional', '$optionalCount', Icons.event_note_outlined, const Color(0xFF7C3AED)),
          CorporateMetricItem('Upcoming', '${records.where((h) => h['holiday_date'].toString().compareTo(iso(DateTime.now())) >= 0).length}', Icons.calendar_today_outlined, const Color(0xFF0756B8)),
          CorporateMetricItem('Year', '$viewingYear', Icons.date_range_outlined, const Color(0xFFD97706)),
        ]),
        const SizedBox(height: 18),
        Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(children: [
          SmartHrResponsiveGrid(
            mobileColumns: 2,
            tabletColumns: 4,
            desktopColumns: 4,
            spacing: 10,
            runSpacing: 10,
            children: [
              DropdownButtonFormField<int>(
                isExpanded: true,
                initialValue: viewingYear,
                decoration: const InputDecoration(
                  labelText: 'Year',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: List.generate(11, (i) => DateTime.now().year - 5 + i)
                    .map((y) => DropdownMenuItem(value: y, child: Text('$y', maxLines: 1, overflow: TextOverflow.ellipsis)))
                    .toList(),
                onChanged: (v) => setState(() {
                  viewingYear = v ?? viewingYear;
                  page = 0;
                }),
              ),
              DropdownButtonFormField<String>(
                initialValue: filterBranchId == null ||
                        branches.any((b) => b['id'].toString() == filterBranchId)
                    ? filterBranchId
                    : null,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Branch',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: [
                  const DropdownMenuItem<String>(
                    value: null,
                    child: Text('All Branches', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  ...branches.map(
                    (b) => DropdownMenuItem<String>(
                      value: b['id'].toString(),
                      child: Text(
                        b['name'].toString(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
                onChanged: (v) => setState(() {
                  filterBranchId = v;
                  page = 0;
                }),
              ),
              DropdownButtonFormField<String>(
                initialValue: typeFilter,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Type',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: ['All Types', 'Public Holiday', 'Optional']
                    .map((v) => DropdownMenuItem(value: v, child: Text(v, maxLines: 1, overflow: TextOverflow.ellipsis)))
                    .toList(),
                onChanged: (v) => setState(() {
                  typeFilter = v ?? 'All Types';
                  page = 0;
                }),
              ),
              OutlinedButton.icon(
                onPressed: refresh,
                icon: const Icon(Icons.search),
                label: const Text('Search'),
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (loading) const LinearProgressIndicator(),
          if (error != null) Column(children: [Text('Unable to load holidays', style: TextStyle(color: Theme.of(context).colorScheme.error)),
            SelectableText(error!), TextButton(onPressed: refresh, child: const Text('Retry'))]),
          if (!loading && error == null) ...[
            LayoutBuilder(builder: (context, layout) {
              const days = ['Mon','Tue','Wed','Thu','Fri','Sat','Sun'];
              if (records.isEmpty) {
                return const SmartHrEmptyCard(
                  icon: Icons.calendar_today_outlined,
                  title: 'No holidays found',
                  subtitle: 'Adjust the year, branch, or holiday type filter above.',
                );
              }
              if (layout.maxWidth < 700) {
                return Column(
                  children: [
                    for (final h in visible) ...[
                      Builder(builder: (context) {
                        final parsedDate = DateTime.tryParse(h['holiday_date'].toString());
                        final system = h['id'].toString().startsWith('national-');
                        final optional = h['is_optional'] == true;
                        final badgeColor = optional ? const Color(0xFF7C3AED) : const Color(0xFF059669);
                        return Card(
                          margin: const EdgeInsets.only(bottom: 10),
                          child: ListTile(
                            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                            leading: Container(
                              width: 46,
                              height: 48,
                              decoration: BoxDecoration(
                                color: SmartHrTheme.primary.withValues(alpha: dark ? .20 : .10),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                parsedDate == null ? '--' : '${parsedDate.day}',
                                style: TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w800,
                                  color: dark ? const Color(0xFF60A5FA) : const Color(0xFF095CB9),
                                ),
                              ),
                            ),
                            title: Text(h['title'].toString(), style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    '${parsedDate == null ? h['holiday_date'] : '${parsedDate.day.toString().padLeft(2, '0')}/${parsedDate.month.toString().padLeft(2, '0')}/${parsedDate.year}'} • ${parsedDate == null ? '—' : days[parsedDate.weekday - 1]} • ${branchName(h)}',
                                    style: TextStyle(fontSize: 12, color: SmartHrTheme.mutedInk(context)),
                                  ),
                                  SmartHrStatusPill(optional ? 'Optional' : 'Holiday', color: badgeColor),
                                ],
                              ),
                            ),
                            trailing: widget.canManage && !system
                                ? IconButton(
                                    onPressed: () => remove(h['id'].toString()),
                                    icon: Icon(Icons.delete_outline, color: Theme.of(context).colorScheme.error),
                                    tooltip: 'Delete',
                                  )
                                : Icon(Icons.lock_outline, size: 17, color: SmartHrTheme.mutedInk(context)),
                          ),
                        );
                      }),
                    ],
                  ],
                );
              }
              return Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: SmartHrTheme.surface(context),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: SmartHrTheme.border(context)),
                ),
                child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: ConstrainedBox(constraints: BoxConstraints(minWidth: layout.maxWidth), child: DataTable(
                  headingRowHeight: 44, dataRowMinHeight: 44, dataRowMaxHeight: 52, columnSpacing: 18,
                  headingRowColor: WidgetStateProperty.all(SmartHrTheme.subtleSurface(context)),
                  columns: const [DataColumn(label: Text('#')), DataColumn(label: Text('Date')),
                    DataColumn(label: Text('Day')), DataColumn(label: Text('Holiday Name')),
                    DataColumn(label: Text('Type')), DataColumn(label: Text('Branch')),
                    DataColumn(label: Text('Action'))],
                  rows: visible.asMap().entries.map((entry) {
                    final h = entry.value;
                    final parsedDate = DateTime.tryParse(h['holiday_date'].toString());
                    final system = h['id'].toString().startsWith('national-');
                    return DataRow(color: smartHrZebraRowColor(entry.key), cells: [
                      DataCell(Text('${currentPage * pageSize + entry.key + 1}')),
                      DataCell(Text(parsedDate == null ? '${h['holiday_date'] ?? '—'}' : '${parsedDate.day.toString().padLeft(2, '0')}/${parsedDate.month.toString().padLeft(2, '0')}/${parsedDate.year}')),
                      DataCell(Text(parsedDate == null ? '—' : days[parsedDate.weekday - 1])),
                      DataCell(SizedBox(width: 190, child: Text(h['title'].toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)))),
                      DataCell(SmartHrStatusPill(
                        h['is_optional'] == true ? 'Optional' : 'Holiday',
                        color: h['is_optional'] == true ? const Color(0xFF7C3AED) : const Color(0xFF16A34A),
                      )),
                      DataCell(SizedBox(width: 135, child: Text(branchName(h), maxLines: 2, overflow: TextOverflow.ellipsis))),
                      DataCell(widget.canManage && !system
                        ? IconButton(onPressed: () => remove(h['id'].toString()),
                            icon: Icon(Icons.delete_outline, color: Theme.of(context).colorScheme.error), tooltip: 'Delete')
                        : Icon(Icons.lock_outline, size: 17, color: SmartHrTheme.mutedInk(context))),
                    ]);
                  }).toList(),
                ))),
              );
            }),
            const SizedBox(height: 12),
            Row(children: [Expanded(child: Text(records.isEmpty ? '0 records' :
              'Showing ${currentPage * pageSize + 1}–${currentPage * pageSize + visible.length} of ${records.length} records',
              style: TextStyle(fontSize: 12.5, color: SmartHrTheme.mutedInk(context)))),
              IconButton(onPressed: currentPage == 0 ? null : () => setState(() => page = currentPage - 1), icon: const Icon(Icons.chevron_left)),
              Text('${currentPage + 1} / ${maxPage + 1}', style: const TextStyle(fontWeight: FontWeight.w600)),
              IconButton(onPressed: currentPage >= maxPage ? null : () => setState(() => page = currentPage + 1), icon: const Icon(Icons.chevron_right)),
            ]),
          ],
        ]))),
      ]),
    );
  }
}
