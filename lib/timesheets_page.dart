import 'smarthr_keyboard_field.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class TimesheetsPage extends StatefulWidget {
  const TimesheetsPage({super.key});
  @override
  State<TimesheetsPage> createState() => _TimesheetsPageState();
}

class _TimesheetsPageState extends State<TimesheetsPage> {
  final project = TextEditingController();
  final notes = TextEditingController();
  final minutes = TextEditingController(text: '60');
  final historySearch = TextEditingController();
  DateTime workDate = DateTime.now();
  DateTime? historyDate;
  bool busy = false;
  bool loadingMore = false;
  bool hasMore = true;
  static const int pageSize = 100;
  String? error;
  List<Map<String, dynamic>> entries = [];

  @override
  void initState() {
    super.initState();
    refresh();
  }

  @override
  void dispose() {
    project.dispose();
    notes.dispose();
    minutes.dispose();
    historySearch.dispose();
    super.dispose();
  }

  String get dateString =>
      '${workDate.year.toString().padLeft(4, '0')}-${workDate.month.toString().padLeft(2, '0')}-${workDate.day.toString().padLeft(2, '0')}';

  Future<void> refresh() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final uid = Supabase.instance.client.auth.currentUser?.id;
      if (uid == null) throw Exception('Please sign in');
      final result = await Supabase.instance.client
          .from('timesheet_entries')
          .select('id,work_date,project_name,minutes,notes,created_at')
          .eq('employee_id', uid)
          .order('work_date', ascending: false)
          .order('created_at', ascending: false)
          .range(0, pageSize - 1);
      if (mounted) {
        setState(() {
          entries = List<Map<String, dynamic>>.from(result);
          hasMore = result.length == pageSize;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = 'Could not load timesheets: ${smartHrErrorMessage(e)}');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> loadMore() async {
    if (busy || loadingMore || !hasMore) return;
    setState(() => loadingMore = true);
    try {
      final uid = Supabase.instance.client.auth.currentUser?.id;
      if (uid == null) throw Exception('Please sign in');
      final result = await Supabase.instance.client
          .from('timesheet_entries')
          .select('id,work_date,project_name,minutes,notes,created_at')
          .eq('employee_id', uid)
          .order('work_date', ascending: false)
          .order('created_at', ascending: false)
          .range(entries.length, entries.length + pageSize - 1);
      if (mounted) {
        setState(() {
        final knownIds = entries.map((entry) => entry['id'].toString()).toSet();
        entries.addAll(List<Map<String, dynamic>>.from(result)
            .where((entry) => !knownIds.contains(entry['id'].toString())));
        hasMore = result.length == pageSize;
      });
      }
    } catch (e) {
      if (mounted) setState(() => error = 'Could not load older entries: ${smartHrErrorMessage(e)}');
    } finally {
      if (mounted) setState(() => loadingMore = false);
    }
  }

  Future<void> addEntry() async {
    final m = int.tryParse(minutes.text.trim());
    if (project.text.trim().length < 2 ||
        m == null ||
        m < 1 ||
        m > 1440 ||
        notes.text.length > 1000) {
      setState(() => error =
          'Enter a project (2+ characters), minutes (1–1440), and notes under 1000 characters.');
      return;
    }
    if (busy) return;
    final taskName = project.text.trim();
    final taskNotes = notes.text.trim();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Row(children: [
          Icon(Icons.fact_check_outlined, color: SmartHrTheme.primary),
          SizedBox(width: 10),
          Expanded(child: Text('Confirm work entry')),
        ]),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Project / Task', style: Theme.of(dialogContext).textTheme.labelMedium),
            Text(taskName, style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            Text('Work date', style: Theme.of(dialogContext).textTheme.labelMedium),
            Text(dateString),
            const SizedBox(height: 12),
            Text('Duration', style: Theme.of(dialogContext).textTheme.labelMedium),
            Text('${m ~/ 60}h ${m % 60}m ($m minutes)'),
            if (taskNotes.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('Remarks', style: Theme.of(dialogContext).textTheme.labelMedium),
              Text(taskNotes, maxLines: 4, overflow: TextOverflow.ellipsis),
            ],
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.check),
            label: const Text('Save entry'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await Supabase.instance.client.rpc('add_timesheet', params: {
        'p_date': dateString,
        'p_project': taskName,
        'p_minutes': m,
        'p_notes': taskNotes,
      });
      project.clear();
      notes.clear();
    } on PostgrestException catch (e) {
      if (mounted) setState(() => error = smartHrErrorMessage(e));
    } catch (e) {
      if (mounted) setState(() => error = 'Could not add timesheet: ${smartHrErrorMessage(e)}');
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (mounted && error == null) await refresh();
  }

  @override
  Widget build(BuildContext context) {
    final today = DateTime.now();
    final earliest = DateTime(today.year, today.month, today.day)
        .subtract(const Duration(days: 90));
    final query = historySearch.text.trim().toLowerCase();
    final visibleEntries = entries.where((entry) {
      if (query.isNotEmpty) {
        final searchable = [entry['project_name'], entry['notes'], entry['work_date']]
            .map((value) => value?.toString().toLowerCase() ?? '').join(' ');
        if (!searchable.contains(query)) return false;
      }
      if (historyDate == null) return true;
      final d = DateTime.tryParse(entry['work_date']?.toString() ?? '');
      return d != null && d.year == historyDate!.year &&
          d.month == historyDate!.month && d.day == historyDate!.day;
    }).toList();
    final totalMinutes = visibleEntries.fold<int>(0, (sum, entry) =>
        sum + (int.tryParse(entry['minutes']?.toString() ?? '') ?? 0));
    return Scaffold(
      appBar: AppBar(title: const Text('My Timesheets')),
      body: RefreshIndicator(
          onRefresh: refresh,
          child: ListView(padding: const EdgeInsets.all(16), children: [
            SmartHrReveal(delayMs: 65, child: const SmartHrSectionHeader(
              title: 'My Timesheets',
              subtitle: 'Log project work and view your history',
              icon: Icons.schedule_outlined,
            )),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
            Row(children: [
              const Icon(Icons.edit_calendar_outlined, color: SmartHrTheme.primary),
              const SizedBox(width: 10),
              Text('Log project work', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
            ]),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: busy
                  ? null
                  : () async {
                      final chosen = await showDatePicker(
                          context: context,
                          initialDate: workDate,
                          firstDate: earliest,
                          lastDate: today);
                      if (chosen != null && mounted) {
                        setState(() => workDate = chosen);
                      }
                    },
              icon: const Icon(Icons.calendar_today),
              label: Text('Work date: $dateString'),
            ),
            const SizedBox(height: 10),
            SmartHrKeyboardField(
                controller: project,
                maxLength: 120,
                decoration: const InputDecoration(
                    labelText: 'Project / Task', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            SmartHrKeyboardField(
                controller: minutes,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                    labelText: 'Duration (minutes)',
                    border: OutlineInputBorder())),
            const SizedBox(height: 10),
            SmartHrKeyboardField(
                controller: notes,
                maxLines: 2,
                maxLength: 1000,
                decoration: const InputDecoration(
                    labelText: 'Work remarks / notes',
                    helperText: 'Explain the work completed or important observations',
                    border: OutlineInputBorder())),
            FilledButton.icon(
                onPressed: busy ? null : addEntry,
                icon: const Icon(Icons.add),
                label: const Text('Save work entry')),
                  ],
                ),
              ),
            ),
            if (busy) const LinearProgressIndicator(),
            if (error != null)
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child:
                      Text(error!, style: const TextStyle(color: Colors.red))),
            const SizedBox(height: 22),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Work history', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 4),
                  const Text('Totals reflect loaded entries only.'),
                  const SizedBox(height: 12),
                  SmartHrKeyboardField(
                    controller: historySearch,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      labelText: 'Search tasks or remarks',
                      hintText: 'Project, date or notes',
                      border: const OutlineInputBorder(),
                      suffixIcon: historySearch.text.isEmpty ? null : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() => historySearch.clear()),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    OutlinedButton.icon(
                      icon: const Icon(Icons.calendar_month_outlined),
                      label: Text(historyDate == null ? 'Select day' :
                          '${historyDate!.day.toString().padLeft(2, '0')}/${historyDate!.month.toString().padLeft(2, '0')}/${historyDate!.year}'),
                      onPressed: () async {
                        final selected = await showDatePicker(
                          context: context,
                          initialDate: historyDate ?? today,
                          firstDate: DateTime(2020), lastDate: today);
                        if (selected != null && mounted) setState(() => historyDate = selected);
                      },
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.today_outlined, size: 16),
                      label: const Text('Today'),
                      onPressed: () => setState(() => historyDate = DateTime(today.year, today.month, today.day)),
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.history_outlined, size: 16),
                      label: const Text('Yesterday'),
                      onPressed: () => setState(() => historyDate = DateTime(today.year, today.month, today.day).subtract(const Duration(days: 1))),
                    ),
                    if (historyDate != null) TextButton.icon(
                      onPressed: () => setState(() { historyDate = null; historySearch.clear(); }),
                      icon: const Icon(Icons.close), label: const Text('Clear date')),
                    Chip(avatar: const Icon(Icons.list_alt_outlined, size: 16),
                        label: Text('${visibleEntries.length} entries')),
                    Chip(avatar: const Icon(Icons.timer_outlined, size: 16),
                        label: Text('${(totalMinutes / 60).toStringAsFixed(1)} hours')),
                  ]),
                ]),
              ),
            ),
            if (visibleEntries.isEmpty && !busy)
              const Card(child: Padding(padding: EdgeInsets.all(18),
                  child: Text('No timesheet entries match the selected date or search. Clear filters to see all loaded entries.'))),
            if (hasMore && !busy)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: OutlinedButton.icon(
                  onPressed: loadingMore ? null : loadMore,
                  icon: loadingMore
                      ? const SizedBox(width: 18, height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.expand_more),
                  label: Text(loadingMore ? 'Loading older entries...' : 'Load older entries'),
                ),
              ),
            ...visibleEntries.map((entry) {
              final mins = int.tryParse(entry['minutes']?.toString() ?? '') ?? 0;
              final remarks = entry['notes']?.toString().trim() ?? '';
              return Card(child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    const Icon(Icons.work_outline, color: SmartHrTheme.primary),
                    const SizedBox(width: 10),
                    Expanded(child: Text(entry['project_name']?.toString() ?? 'Task',
                        style: const TextStyle(fontWeight: FontWeight.w700))),
                    Text('${mins ~/ 60}h ${mins % 60}m',
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                  ]),
                  const SizedBox(height: 8),
                  Text('Work date: ${entry['work_date'] ?? '-'}',
                      style: Theme.of(context).textTheme.bodySmall),
                  const Divider(height: 20),
                  Text('Remarks', style: Theme.of(context).textTheme.labelLarge),
                  const SizedBox(height: 4),
                  Text(remarks.isEmpty ? 'No remarks recorded' : remarks),
                ]),
              ));
            }),
          ])),
    );
  }
}
