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
  bool outNextDay = false;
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
      final requestsFuture = uid == null
          ? Future.value(<Map<String, dynamic>>[])
          : (widget.canReview
              ? client.from('attendance_corrections')
                  .select('id,session_id,employee_id,requested_clock_in,requested_clock_out,reason,status,created_at,correction_type,requested_attendance_date,requested_punch_time,reviewed_by,reviewed_at')
                  .order('created_at', ascending: false).limit(150)
              : client.from('attendance_corrections')
                  .select('id,session_id,employee_id,requested_clock_in,requested_clock_out,reason,status,created_at,correction_type,requested_attendance_date,requested_punch_time,reviewed_by,reviewed_at')
                  .eq('employee_id', uid)
                  .order('created_at', ascending: false).limit(100));
      final base = await Future.wait([
        requestsFuture,
        uid == null
            ? Future.value(<Map<String, dynamic>>[])
            : client.from('attendance_sessions')
                .select('id,clock_in,clock_out')
                .eq('user_id', uid)
                .order('clock_in', ascending: false).limit(250),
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
      if (mounted) {
        setState(() {
          requests = List<Map<String,dynamic>>.from(result);
          sessions = List<Map<String,dynamic>>.from(own);
          if (selectedSession != null && !_daySessions.any((s) => s['id']?.toString() == selectedSession)) {
            selectedSession = null;
            start = null;
            end = null;
            punchTime = null;
            outNextDay = false;
            _sessionResetKey++;
          }
          message = null;
        });
      }
    } catch (e) { if (mounted) setState(() => message = 'Unable to load: ${smartHrErrorMessage(e)}'); }
    finally { if (mounted) setState(() => busy = false); }
  }

  List<Map<String, dynamic>> get _daySessions => sessions.where((session) {
    if (selectedDay == null) return false;
    final date = DateTime.tryParse(session['clock_in'].toString())?.toLocal();
    final sameDay = date != null &&
        date.year == selectedDay!.year &&
        date.month == selectedDay!.month &&
        date.day == selectedDay!.day;
    return sameDay &&
        (correctionType == 'missing_out'
            ? session['clock_out'] == null
            : session['clock_out'] != null);
  }).toList();

  void _setSelectedDay(DateTime date) {
    final normalized = DateTime(date.year, date.month, date.day);
    setState(() {
      selectedDay = normalized;
      selectedSession = null;
      start = null;
      end = null;
      punchTime = null;
      outNextDay = false;
      message = null;
      _sessionResetKey++;
    });
  }

  void _selectSessionForDay(String? sessionId) {
    if (sessionId == null) {
      setState(() {
        selectedSession = null;
        start = null;
        end = null;
        outNextDay = false;
      });
      return;
    }
    final match = sessions.where((s) => s['id'].toString() == sessionId).firstOrNull;
    final inAt = DateTime.tryParse('${match?['clock_in'] ?? ''}')?.toLocal();
    final outAt = DateTime.tryParse('${match?['clock_out'] ?? ''}')?.toLocal();
    setState(() {
      selectedSession = sessionId;
      start = inAt;
      end = outAt;
      outNextDay = inAt != null &&
          outAt != null &&
          DateTime(outAt.year, outAt.month, outAt.day)
              .isAfter(DateTime(inAt.year, inAt.month, inAt.day));
      message = null;
    });
  }

  DateTime? _computedEnd(DateTime? clockIn, DateTime? rawEnd, {bool? forceNextDay}) {
    if (rawEnd == null || clockIn == null) return rawEnd;
    final nextDay = forceNextDay ?? outNextDay;
    final baseDay = DateTime(clockIn.year, clockIn.month, clockIn.day);
    var value = DateTime(
      baseDay.year,
      baseDay.month,
      baseDay.day,
      rawEnd.hour,
      rawEnd.minute,
    );
    if (nextDay) {
      value = value.add(const Duration(days: 1));
    }
    return value;
  }

  Future<void> pickTime(bool isStart) async {
    final day = selectedDay;
    if (day == null) {
      setState(() => message = 'Select the attendance date first.');
      return;
    }
    final existing = isStart ? start : end;
    final initial = existing != null
        ? TimeOfDay(hour: existing.hour, minute: existing.minute)
        : (isStart
            ? const TimeOfDay(hour: 9, minute: 0)
            : const TimeOfDay(hour: 18, minute: 0));
    final time = await showTimePicker(context: context, initialTime: initial);
    if (time == null || !mounted) return;
    setState(() {
      if (isStart) {
        start = DateTime(day.year, day.month, day.day, time.hour, time.minute);
        if (end != null) {
          final sameDayEnd = DateTime(day.year, day.month, day.day, end!.hour, end!.minute);
          outNextDay = !sameDayEnd.isAfter(start!);
          end = outNextDay ? sameDayEnd.add(const Duration(days: 1)) : sameDayEnd;
        }
      } else {
        var nextEnd = DateTime(
          day.year,
          day.month,
          day.day,
          time.hour,
          time.minute,
        );
        if (start != null && !nextEnd.isAfter(start!)) {
          nextEnd = nextEnd.add(const Duration(days: 1));
          outNextDay = true;
        } else {
          outNextDay = false;
        }
        end = nextEnd;
      }
      message = null;
    });
  }

  Future<void> pickPunchTime() async {
    final day = selectedDay;
    if (day == null) { setState(() => message = 'Select the attendance date first.'); return; }
    final initial = punchTime != null
        ? TimeOfDay(hour: punchTime!.hour, minute: punchTime!.minute)
        : TimeOfDay.now();
    final time = await showTimePicker(context: context, initialTime: initial);
    if (time == null || !mounted) return;
    setState(() {
      var candidate = DateTime(day.year, day.month, day.day, time.hour, time.minute);
      if (correctionType == 'missing_out' && selectedSession != null) {
        final open = sessions.where((s) => s['id'].toString() == selectedSession).firstOrNull;
        final openIn = DateTime.tryParse('${open?['clock_in'] ?? ''}')?.toLocal();
        if (openIn != null && !candidate.isAfter(openIn)) {
          candidate = candidate.add(const Duration(days: 1));
        }
      }
      punchTime = candidate;
      message = null;
    });
  }

  Future<void> submit() async {
    if (busy) return;
    final cleanReason = reason.text.trim();
    if (cleanReason.length < 10) {
      setState(() => message = 'Reason must contain at least 10 characters.');
      return;
    }
    final resolvedEnd = correctionType == 'edit_both' ? _computedEnd(start, end) : null;
    final now = DateTime.now();
    final validType = correctionType == 'edit_both'
        ? selectedSession != null &&
            start != null &&
            resolvedEnd != null &&
            resolvedEnd.isAfter(start!) &&
            !start!.isAfter(now) &&
            !resolvedEnd.isAfter(now)
        : punchTime != null &&
            !punchTime!.isAfter(now) &&
            (correctionType != 'missing_out' || selectedSession != null);
    if (selectedDay == null || !validType) {
      setState(() => message = 'Select the date, enter valid past punch times/session, and provide at least 10 characters in reason.'); return;
    }
    setState(() => busy = true);
    try {
      final date = DateTime(selectedDay!.year, selectedDay!.month, selectedDay!.day);
      await Supabase.instance.client.rpc('request_attendance_correction_v04', params: {
        'p_session_id': correctionType == 'missing_in' ? null : selectedSession,
        'p_correction_type': correctionType,
        'p_attendance_date': '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
        'p_punch_time': correctionType == 'edit_both' ? null : punchTime?.toUtc().toIso8601String(),
        'p_in': correctionType == 'edit_both' ? start?.toUtc().toIso8601String() : null,
        'p_out': correctionType == 'edit_both' ? resolvedEnd?.toUtc().toIso8601String() : null,
        'p_reason': cleanReason,
      });
      if (!mounted) return;
      reason.clear(); selectedSession = null; _sessionResetKey++; start = null; end = null; punchTime = null; outNextDay = false;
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

  String fmtShortTime(DateTime? d) {
    if (d == null) return '—';
    final l = d.toLocal();
    return '${l.day.toString().padLeft(2, '0')}/${l.month.toString().padLeft(2, '0')} '
        '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
  }

  Widget _buildRequestForm(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final daySessions = _daySessions;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          ChoiceChip(
            label: const Text('Today'),
            selected: selectedDay == today,
            onSelected: busy ? null : (_) => _setSelectedDay(today),
          ),
          ChoiceChip(
            label: const Text('Yesterday'),
            selected: selectedDay == yesterday,
            onSelected: busy ? null : (_) => _setSelectedDay(yesterday),
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.calendar_month_outlined),
            label: Text(
              selectedDay == null
                  ? 'Pick date'
                  : '${selectedDay!.day.toString().padLeft(2, '0')}/${selectedDay!.month.toString().padLeft(2, '0')}/${selectedDay!.year}',
            ),
            onPressed: busy
                ? null
                : () async {
                    final date = await showDatePicker(
                      context: context,
                      initialDate: selectedDay ?? today,
                      firstDate: DateTime(2020),
                      lastDate: today,
                    );
                    if (date != null && mounted) {
                      _setSelectedDay(date);
                    }
                  },
          ),
        ],
      ),
      const SizedBox(height: 10),
      DropdownButtonFormField<String>(
        isExpanded: true,
        initialValue: correctionType,
        decoration: const InputDecoration(
          labelText: 'Correction Type',
          border: OutlineInputBorder(),
        ),
        items: const [
          DropdownMenuItem(value: 'missing_in', child: Text('Missing Punch In', maxLines: 1, overflow: TextOverflow.ellipsis)),
          DropdownMenuItem(value: 'missing_out', child: Text('Missing Punch Out', maxLines: 1, overflow: TextOverflow.ellipsis)),
          DropdownMenuItem(value: 'edit_both', child: Text('Correct Punch In / Punch Out', maxLines: 1, overflow: TextOverflow.ellipsis)),
        ],
        onChanged: busy
            ? null
            : (value) => setState(() {
                  correctionType = value ?? 'edit_both';
                  selectedSession = null;
                  start = null;
                  end = null;
                  punchTime = null;
                  outNextDay = false;
                  _sessionResetKey++;
                }),
      ),
      const SizedBox(height: 10),
      if (correctionType != 'missing_in') ...[
        DropdownButtonFormField<String>(
          isExpanded: true,
          key: ValueKey('${selectedDay?.toIso8601String() ?? 'no-date'}-$correctionType-$_sessionResetKey'),
          initialValue: selectedSession,
          decoration: InputDecoration(
            labelText: correctionType == 'missing_out'
                ? 'Open attendance session'
                : 'Attendance session',
            helperText: selectedDay == null
                ? 'Select attendance date first'
                : (daySessions.isEmpty
                    ? (correctionType == 'missing_out'
                        ? 'No open punch session on this date'
                        : 'No completed session on this date')
                    : null),
            border: const OutlineInputBorder(),
          ),
          items: daySessions
              .map(
                (session) => DropdownMenuItem<String>(
                  value: session['id'].toString(),
                  child: Text(
                    '${fmtShortTime(DateTime.tryParse('${session['clock_in']}'))}'
                    ' — ${session['clock_out'] == null ? 'Open' : fmtShortTime(DateTime.tryParse('${session['clock_out']}'))}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(),
          onChanged: busy || selectedDay == null ? null : _selectSessionForDay,
        ),
        const SizedBox(height: 8),
      ],
      if (correctionType == 'edit_both') ...[
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: busy ? null : () => pickTime(true),
              icon: const Icon(Icons.login, size: 18),
              label: Text(start == null ? 'Pick Punch In' : 'In: ${fmtShortTime(start)}'),
            ),
            OutlinedButton.icon(
              onPressed: busy ? null : () => pickTime(false),
              icon: const Icon(Icons.logout, size: 18),
              label: Text(end == null ? 'Pick Punch Out' : 'Out: ${fmtShortTime(_computedEnd(start, end))}'),
            ),
          ],
        ),
        CheckboxListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('Punch out is next day (overnight shift)'),
          value: outNextDay,
          onChanged: busy
              ? null
              : (v) => setState(() {
                    outNextDay = v ?? false;
                    if (end != null && start != null) {
                      end = _computedEnd(start, end, forceNextDay: outNextDay);
                    }
                  }),
        ),
      ] else ...[
        OutlinedButton.icon(
          onPressed: busy ? null : pickPunchTime,
          icon: const Icon(Icons.schedule),
          label: Text(
            punchTime == null
                ? 'Select actual punch time'
                : 'Punch time: ${fmtShortTime(punchTime)}',
          ),
        ),
      ],
      const SizedBox(height: 10),
      SmartHrKeyboardField(
        controller: reason,
        maxLines: 2,
        maxLength: 1000,
        onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(
          labelText: 'Reason *',
          helperText: 'Minimum 10 characters required',
          border: OutlineInputBorder(),
        ),
      ),
      const SizedBox(height: 8),
      FilledButton.icon(
        onPressed: busy || reason.text.trim().length < 10 ? null : submit,
        icon: const Icon(Icons.send_outlined),
        label: const Text('Submit request'),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final currentUid = Supabase.instance.client.auth.currentUser?.id;
    return Scaffold(
      appBar: AppBar(title: const Text('Attendance Corrections')),
      body: RefreshIndicator(onRefresh: load, child: ListView(padding: const EdgeInsets.all(16), children: [
        SmartHrReveal(delayMs: 65, child: const SmartHrSectionHeader(title: 'Attendance Corrections', subtitle: 'Submit, track and review attendance adjustments', icon: Icons.edit_calendar_outlined)),
        const SizedBox(height: 14),
        if (busy) const LinearProgressIndicator(),
        if (message != null)
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(children: [
                Icon(Icons.info_outline_rounded, size: 18, color: SmartHrTheme.isDark(context) ? SmartHrTheme.darkPrimary : SmartHrTheme.primary),
                const SizedBox(width: 10),
                Expanded(child: Text(message!)),
              ]),
            ),
          ),
        if (!widget.canReview)
          Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SmartHrSectionTitle(title: 'Request a correction', icon: Icons.edit_calendar_rounded),
            const SizedBox(height: 8),
            _buildRequestForm(context),
          ])))
        else
          Card(
            child: ExpansionTile(
              leading: const Icon(Icons.edit_calendar_rounded),
              title: const Text('Submit my own correction request', style: TextStyle(fontWeight: FontWeight.w700)),
              children: [Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), child: _buildRequestForm(context))],
            ),
          ),
        const SizedBox(height: 20),
        Row(children: [const Icon(Icons.history_outlined), const SizedBox(width: 8), Expanded(child: Text(widget.canReview ? 'All correction requests' : 'My correction requests', style: Theme.of(context).textTheme.titleLarge))]),
        if (requests.isEmpty && !busy)
          const SmartHrEmptyCard(
            icon: Icons.edit_calendar_outlined,
            title: 'No correction requests found',
            subtitle: 'Submitted and reviewed attendance corrections will appear here.',
          ),
        ...requests.map((r) {
          final person = employeeNames[r['employee_id']?.toString()];
          final status = r['status']?.toString() ?? 'unknown';
          final isPending = status.toLowerCase() == 'pending';
          final isOwnRequest = currentUid != null && r['employee_id']?.toString() == currentUid;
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
                  SmartHrStatusPill(status.toUpperCase()),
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
                if (widget.canReview && isPending && !isOwnRequest) ...[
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
}
