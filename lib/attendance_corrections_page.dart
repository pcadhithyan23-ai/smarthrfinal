import 'smarthr_review_dialog.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AttendanceCorrectionsPage extends StatefulWidget {
  final bool canReview;
  const AttendanceCorrectionsPage({super.key, required this.canReview});
  @override
  State<AttendanceCorrectionsPage> createState() => _AttendanceCorrectionsPageState();
}

class _AttendanceCorrectionsPageState extends State<AttendanceCorrectionsPage> {
  bool busy = false;
  String? message;
  List<Map<String, dynamic>> requests = [];
  List<Map<String, dynamic>> sessions = [];
  final reason = TextEditingController();
  String? selectedSession;
  DateTime? selectedDay;
  Map<String, Map<String, String>> employeeNames = {};
  DateTime? start;
  DateTime? end;
  DateTime? punchTime;
  String correctionType = 'edit_both';
  int _sessionResetKey = 0;

  @override
  void initState() { super.initState(); load(); }
  @override
  void dispose() { reason.dispose(); super.dispose(); }

  Future<void> load() async {
    if (!mounted) return;
    setState(() => busy = true);
    try {
      final client = Supabase.instance.client;
      final uid = client.auth.currentUser?.id;
      final base = await Future.wait([
        client.from('attendance_corrections')
            .select('id,session_id,employee_id,requested_clock_in,requested_clock_out,reason,status,created_at,correction_type,requested_attendance_date,requested_punch_time,reviewed_by,reviewed_at')
            .order('created_at', ascending: false).limit(100),
        uid == null
            ? Future.value(<Map<String, dynamic>>[])
            : client.from('attendance_sessions')
                .select('id,clock_in,clock_out')
                .eq('user_id', uid)
                .order('clock_in', ascending: false).limit(100),
      ]);
      final result = base[0];
      final own = base[1];
      if (widget.canReview) {
        final ids = result.map((r) => r['employee_id']?.toString())
            .whereType<String>().where((id) => id.isNotEmpty).toSet().toList();
        final names = <String, Map<String, String>>{};
        if (ids.isNotEmpty) {
          final lookups = await Future.wait<List<Map<String, dynamic>>>([
            client.from('profiles').select('id,full_name').inFilter('id', ids)
                .then((v) => List<Map<String, dynamic>>.from(v))
                .catchError((_) => <Map<String, dynamic>>[]),
            client.from('employee_records').select('user_id,employee_code').inFilter('user_id', ids)
                .then((v) => List<Map<String, dynamic>>.from(v))
                .catchError((_) => <Map<String, dynamic>>[]),
          ]);
          for (final profile in lookups[0]) {
            final uid = profile['id']?.toString();
            if (uid == null) continue;
            final name = profile['full_name']?.toString().trim() ?? '';
            names[uid] = {
              'name': name.isEmpty ? 'Name not available' : name,
              'id': 'Not assigned',
            };
          }
          for (final record in lookups[1]) {
            final uid = record['user_id']?.toString();
            if (uid == null) continue;
            final code = record['employee_code']?.toString().trim() ?? '';
            names.putIfAbsent(uid, () => {
              'name': 'Name not available', 'id': 'Not assigned',
            })['id'] = code.isEmpty ? 'Not assigned' : code;
          }
        }
        employeeNames = names;
      }
      if (mounted) setState(() { requests = List<Map<String,dynamic>>.from(result); sessions = List<Map<String,dynamic>>.from(own); message = null; });
    } catch (e) { if (mounted) setState(() => message = 'Unable to load: ${smartHrErrorMessage(e)}'); }
    finally { if (mounted) setState(() => busy = false); }
  }

  Future<void> pickTime(bool isStart) async {
    final current = DateTime.now();
    final day = await showDatePicker(context: context, firstDate: DateTime(2020), lastDate: current.add(const Duration(days: 1)), initialDate: current);
    if (day == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.now());
    if (time == null || !mounted) return;
    setState(() { final value = DateTime(day.year,day.month,day.day,time.hour,time.minute); if (isStart) { start = value; } else { end = value; } });
  }

  Future<void> pickPunchTime() async {
    final day = selectedDay;
    if (day == null) { setState(() => message = 'Select the attendance date first.'); return; }
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.now());
    if (time == null || !mounted) return;
    setState(() => punchTime = DateTime(day.year, day.month, day.day, time.hour, time.minute));
  }

  Future<void> submit() async {
    if (busy) return;
    final validReason = reason.text.trim().length >= 10;
    final validType = correctionType == 'edit_both'
        ? selectedSession != null && start != null && end != null && end!.isAfter(start!)
        : punchTime != null && (correctionType != 'missing_out' || selectedSession != null);
    if (selectedDay == null || !validType || !validReason) {
      setState(() => message = 'Select the date, enter the required punch time/session, and provide a reason of at least 10 characters.'); return;
    }
    setState(() => busy = true);
    try {
      final date = DateTime(selectedDay!.year, selectedDay!.month, selectedDay!.day);
      await Supabase.instance.client.rpc('request_attendance_correction_v04', params: {
        'p_session_id': selectedSession,
        'p_correction_type': correctionType,
        'p_attendance_date': date.toIso8601String().split('T').first,
        'p_punch_time': punchTime?.toUtc().toIso8601String(),
        'p_in': start?.toUtc().toIso8601String(),
        'p_out': end?.toUtc().toIso8601String(),
        'p_reason': reason.text.trim(),
      });
      if (!mounted) return;
      reason.clear(); selectedSession = null; _sessionResetKey++; start = null; end = null; punchTime = null;
      await load();
      if (mounted) setState(() => message = 'Request submitted for review.');
    } catch (e) { if (mounted) setState(() => message = 'Request failed: ${smartHrErrorMessage(e)}'); }
    finally { if (mounted) setState(() => busy = false); }
  }

  Future<void> review(String id, bool approve) async {
    final confirmed = await confirmSmartHrReview(context, subject: 'attendance correction', approve: approve);
    if (!confirmed || !mounted) return;
    setState(() => busy = true);
    try {
      await Supabase.instance.client.rpc('review_attendance_correction_v04', params: {'p_request_id':id,'p_approve':approve});
      if (!mounted) return;
      await load();
    } catch (e) { if (mounted) setState(() => message = 'Review failed: ${smartHrErrorMessage(e)}'); }
    finally { if (mounted) setState(() => busy = false); }
  }

  String fmt(dynamic value) {
    if (value == null) return '—';
    return DateTime.tryParse(value.toString())?.toLocal().toString().split('.').first ?? value.toString();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Attendance Corrections')),
    body: RefreshIndicator(onRefresh: load, child: ListView(padding: const EdgeInsets.all(16), children: [
      SmartHrReveal(delayMs: 65, child: const SmartHrSectionHeader(title: 'Attendance Corrections', subtitle: 'Submit, track and review attendance adjustments', icon: Icons.edit_calendar_outlined)),
      const SizedBox(height: 14),
      if (busy) const LinearProgressIndicator(),
      if (message != null) Padding(padding: const EdgeInsets.all(8), child: Text(message!)),
      if (!widget.canReview)
      Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SmartHrSectionTitle(title: 'Request a correction', icon: Icons.edit_calendar_rounded),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        icon: const Icon(Icons.calendar_month_outlined),
        label: Text(selectedDay == null ? 'Select attendance date'
            : 'Selected: ${selectedDay!.day}/${selectedDay!.month}/${selectedDay!.year}'),
        onPressed: busy ? null : () async {
          final date = await showDatePicker(context: context,
            initialDate: selectedDay ?? DateTime.now(),
            firstDate: DateTime(2020), lastDate: DateTime.now());
          if (date != null && mounted) {
            setState(() { selectedDay = date; selectedSession = null; start = null; end = null; punchTime = null; });
          }
        },
      ),
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(
        initialValue: correctionType,
        decoration: const InputDecoration(labelText: 'Correction Type', border: OutlineInputBorder()),
        items: const [
          DropdownMenuItem(value: 'missing_in', child: Text('Missing Punch In')),
          DropdownMenuItem(value: 'missing_out', child: Text('Missing Punch Out')),
          DropdownMenuItem(value: 'edit_both', child: Text('Correct Punch In / Punch Out')),
        ],
        onChanged: busy ? null : (value) => setState(() {
          correctionType = value ?? 'edit_both';
          selectedSession = null; start = null; end = null; punchTime = null;
        }),
      ),
      const SizedBox(height: 8),
      if (correctionType != 'missing_in') DropdownButtonFormField<String>(
        key: ValueKey('${selectedDay?.toIso8601String() ?? 'no-date'}-$correctionType-$_sessionResetKey'),
        initialValue: selectedSession,
        decoration: InputDecoration(labelText: correctionType == 'missing_out' ? 'Open attendance session' : 'Attendance session', border: const OutlineInputBorder()),
        items: sessions.where((session) {
          if (selectedDay == null) return false;
          final date = DateTime.tryParse(session['clock_in'].toString())?.toLocal();
          final sameDay = date != null && date.year == selectedDay!.year && date.month == selectedDay!.month && date.day == selectedDay!.day;
          return sameDay && (correctionType == 'missing_out' ? session['clock_out'] == null : session['clock_out'] != null);
        }).map((session) => DropdownMenuItem<String>(
          value: session['id'].toString(), child: Text(fmt(session['clock_in'])))).toList(),
        onChanged: busy || selectedDay == null ? null : (value) => setState(() => selectedSession = value)),
      if (correctionType == 'edit_both') ...[
        const SizedBox(height: 8),
        OutlinedButton(onPressed: busy ? null : () => pickTime(true), child: Text(start == null ? 'Select corrected clock-in' : 'Clock-in: $start')),
        OutlinedButton(onPressed: busy ? null : () => pickTime(false), child: Text(end == null ? 'Select corrected clock-out' : 'Clock-out: $end')),
      ] else ...[
        const SizedBox(height: 8),
        OutlinedButton.icon(onPressed: busy ? null : pickPunchTime, icon: const Icon(Icons.schedule), label: Text(punchTime == null ? 'Select actual punch time' : 'Punch time: ${punchTime!.hour.toString().padLeft(2, '0')}:${punchTime!.minute.toString().padLeft(2, '0')}')),
      ],
      SmartHrKeyboardField(controller: reason, maxLines: 2, maxLength: 1000, decoration: const InputDecoration(labelText: 'Reason (minimum 10 characters)', border: OutlineInputBorder())),
      FilledButton.icon(onPressed: busy ? null : submit, icon: const Icon(Icons.send_outlined), label: const Text('Submit request')),
      ]))),
      const SizedBox(height: 20),
      Row(children: [const Icon(Icons.history_outlined), const SizedBox(width: 8), Expanded(child: Text(widget.canReview ? 'All correction requests' : 'My correction requests', style: Theme.of(context).textTheme.titleLarge))]),
      if (requests.isEmpty && !busy)
        const Padding(padding: EdgeInsets.all(20),
          child: Center(child: Text('No correction requests found.'))),
      ...requests.map((r) {
        final person = employeeNames[r['employee_id']?.toString()];
        final status = r['status']?.toString() ?? 'unknown';
        final isPending = status.toLowerCase() == 'pending';
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const Icon(Icons.person_outline, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text(
                  widget.canReview
                    ? '${person?['name'] ?? 'Name not available'}  •  Employee ID: ${person?['id'] ?? 'Not assigned'}'
                    : 'My attendance correction',
                  style: const TextStyle(fontWeight: FontWeight.w700))),
                Chip(label: Text(status.toUpperCase())),
              ]),
              const SizedBox(height: 8),
              Text('Type: ${r['correction_type'] ?? 'Punch correction'}'),
              if (r['correction_type'] == 'missing_in' || r['correction_type'] == 'missing_out') ...[
                Text('Attendance date: ${r['requested_attendance_date'] ?? '—'}'),
                Text('Requested punch time: ${fmt(r['requested_punch_time'])}'),
              ] else ...[
                Text('Date / In: ${fmt(r['requested_clock_in'])}'),
                Text('Out: ${fmt(r['requested_clock_out'])}'),
              ],
              const SizedBox(height: 6),
              Text('Reason: ${r['reason']?.toString().trim().isNotEmpty == true ? r['reason'] : 'Not provided'}'),
              if (widget.canReview && isPending) ...[
                const Divider(height: 20),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  FilledButton.icon(
                    onPressed: busy ? null : () => review(r['id'].toString(), true),
                    icon: const Icon(Icons.check_circle_outline),
                    label: const Text('Approve')),
                  OutlinedButton.icon(
                    onPressed: busy ? null : () => review(r['id'].toString(), false),
                    icon: const Icon(Icons.cancel_outlined),
                    label: const Text('Reject')),
                ]),
              ],
            ]),
          ),
        );
      }),
    ])),
  );
}
