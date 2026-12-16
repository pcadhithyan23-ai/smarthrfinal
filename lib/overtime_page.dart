import 'smarthr_review_dialog.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class OvertimePage extends StatefulWidget {
  final bool canReview;
  const OvertimePage({super.key, required this.canReview});
  @override
  State<OvertimePage> createState() => _OvertimePageState();
}

class _OvertimePageState extends State<OvertimePage> {
  final minutes = TextEditingController(text: '60');
  final reason = TextEditingController();
  DateTime date = DateTime.now();
  List<Map<String, dynamic>> rows = [];
  bool busy = false;
  bool loading = false;
  final Map<String, Map<String, String>> employeeDetails = {};
  String? error;
  @override
  void initState() {
    super.initState();
    refresh();
  }

  @override
  void dispose() {
    minutes.dispose();
    reason.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    if (mounted) setState(() => loading = true);
    try {
      final client = Supabase.instance.client;
      final data = await client.from('overtime_requests')
          .select('id,work_date,minutes,reason,status,employee_id,settlement_type,comp_off_credit_days')
          .order('created_at', ascending: false).limit(100);
      final fetched = List<Map<String, dynamic>>.from(data);
      final details = <String, Map<String, String>>{};
      if (widget.canReview) {
        final ids = fetched.map((r) => r['employee_id']?.toString())
            .whereType<String>().where((id) => id.isNotEmpty).toSet().toList();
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
            final id = profile['id']?.toString();
            if (id == null) continue;
            final name = profile['full_name']?.toString().trim() ?? '';
            details[id] = {
              'name': name.isEmpty ? 'Name unavailable' : name,
              'code': 'Not assigned',
            };
          }
          for (final record in lookups[1]) {
            final id = record['user_id']?.toString();
            if (id == null) continue;
            final code = record['employee_code']?.toString().trim() ?? '';
            details.putIfAbsent(id, () => {
              'name': 'Name unavailable', 'code': 'Not assigned',
            })['code'] = code.isEmpty ? 'Not assigned' : code;
          }
        }
      }
      // If a user reviews their own request, account metadata may help
      // display a name even when HR cannot read that profile row.
      final self = client.auth.currentUser;
      if (self != null && fetched.any((r) => r['employee_id']?.toString() == self.id)) {
        final current = details[self.id];
        if (current == null || current['name'] == 'Name unavailable') {
          final metadata = self.userMetadata ?? <String, dynamic>{};
          final fallback = (metadata['full_name'] ?? metadata['name'] ?? '').toString().trim();
          if (fallback.isNotEmpty) {
            details.putIfAbsent(self.id, () => {'name': fallback, 'code': 'Not assigned'})['name'] = fallback;
          }
        }
      }
      if (mounted) {
        setState(() {
        rows = fetched;
        employeeDetails..clear()..addAll(details);
        error = null;
      });
      }
    } catch (e) {
      if (mounted) setState(() => error = 'Could not load OT records: ${smartHrErrorMessage(e)}');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> submit() async {
    if (busy) return;
    final value = int.tryParse(minutes.text.trim());
    if (value == null ||
        value < 15 ||
        value > 720 ||
        reason.text.trim().length < 3) {
      setState(
          () => error = 'Enter 15–720 minutes and a reason (3+ characters).');
      return;
    }
    setState(() { busy = true; error = null; });
    try {
      await Supabase.instance.client.rpc('request_overtime', params: {
        'p_date': date.toIso8601String().substring(0, 10),
        'p_minutes': value,
        'p_reason': reason.text.trim()
      });
      if (!mounted) return;
      reason.clear();
      await refresh();
    } catch (e) {
      if (mounted) setState(() => error = smartHrErrorMessage(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> review(String id, bool approved) async {
    if (busy || !widget.canReview) return;
    final request = rows.where((r) => r['id']?.toString() == id).toList();
    if (request.isEmpty || request.first['status']?.toString().toLowerCase() != 'pending') return;
    if (request.first['employee_id']?.toString() == Supabase.instance.client.auth.currentUser?.id) {
      setState(() => error = 'You cannot approve or reject your own OT request. Another authorized reviewer must review it.');
      return;
    }

    // Comp Off is optional. HR explicitly chooses no credit, half-day or full-day.
    String settlement = 'none';
    double? creditDays;
    if (approved) {
      final choice = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('OT settlement'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Choose an optional Comp Off credit for this approved OT.'),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('No Comp Off'),
                subtitle: const Text('Approve OT without adding Comp Off balance'),
                onTap: () => Navigator.pop(dialogContext, 'none'),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('0.5 Day'),
                subtitle: const Text('Half-day Comp Off credit'),
                onTap: () => Navigator.pop(dialogContext, 'half'),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('1.0 Day'),
                subtitle: const Text('Full-day Comp Off credit'),
                onTap: () => Navigator.pop(dialogContext, 'full'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
          ],
        ),
      );
      if (choice == null || !mounted) return;
      if (choice == 'half') {
        settlement = 'comp_off';
        creditDays = 0.5;
      } else if (choice == 'full') {
        settlement = 'comp_off';
        creditDays = 1.0;
      }
    }

    final confirmed = await confirmSmartHrReview(context, subject: 'OT request', approve: approved);
    if (!confirmed || !mounted || busy) return;
    setState(() { busy = true; error = null; });
    try {
      final client = Supabase.instance.client;
      // Atomically approve/reject and save Comp Off settlement via SECURITY DEFINER RPC
      // so client-side RLS does not block HR/Admin updates on overtime_requests.
      await client.rpc('review_overtime_with_settlement', params: {
        'p_id': id,
        'p_approve': approved,
        'p_settlement_type': approved ? settlement : null,
        'p_comp_off_credit_days': approved ? creditDays : null,
      });
      await refresh();
    } catch (e) {
      final raw = '$e';
      if (mounted) {
        if (raw.contains('review_overtime_with_settlement') &&
            (raw.contains('PGRST202') ||
                raw.contains('Could not find') ||
                raw.contains('does not exist'))) {
          setState(() => error =
              'Database update needed: run PHASE121_OVERTIME_SETTLEMENT_RPC.sql in Supabase SQL Editor and retry.');
        } else if (raw.toLowerCase().contains('not authorized')) {
          setState(() => error =
              'Only an active HR or Super Admin account can approve or reject OT requests.');
        } else {
          setState(() => error = smartHrErrorMessage(e));
        }
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('OT Requests')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
      const SmartHrSectionHeader(title: 'OT', subtitle: 'Requests, review and OT history', icon: Icons.more_time_outlined),
          if (!widget.canReview) SmartHrReveal(delayMs: 70, child: Card(child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SmartHrSectionTitle(title: 'New OT request', icon: Icons.more_time_rounded),
          TextButton.icon(
              onPressed: busy
                  ? null
                  : () async {
                      final d = await showDatePicker(
                          context: context,
                          initialDate: date,
                          firstDate:
                              DateTime.now().subtract(const Duration(days: 90)),
                          lastDate: DateTime.now());
                      if (d != null && mounted) setState(() => date = d);
                    },
              icon: const Icon(Icons.event),
              label: Text(date.toIso8601String().substring(0, 10))),
          SmartHrKeyboardField(
              controller: minutes,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                  labelText: 'Minutes', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          SmartHrKeyboardField(
              controller: reason,
              maxLength: 1000,
              decoration: const InputDecoration(
                  labelText: 'Reason', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          FilledButton.icon(
              onPressed: busy ? null : submit,
              icon: const Icon(Icons.send_rounded),
              label: const Text('Submit OT request')),
          ])))),
          if (error != null)
            Text(error!, style: const TextStyle(color: Colors.red)),
          const SizedBox(height: 16),
          SmartHrSectionTitle(
            title: widget.canReview ? 'OT approval center' : 'My OT history',
            icon: Icons.history_rounded),
          if (loading) const LinearProgressIndicator(),
          if (!loading && rows.isEmpty)
            const Card(child: Padding(padding: EdgeInsets.all(20),
              child: Text('No OT requests found.'))),
          for (final r in rows)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.canReview) ...[
                      Text(employeeDetails[r['employee_id']?.toString()]?['name']
                          ?? 'Name unavailable',
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      const SizedBox(height: 3),
                      Text('Employee ID: ${employeeDetails[r['employee_id']?.toString()]?['code'] ?? 'Not assigned'}'),
                      const SizedBox(height: 8),
                    ],
                    Text('Date: ${r['work_date']}  •  OT: ${r['minutes']} minutes',
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text('Reason: ${r['reason']?.toString().isNotEmpty == true ? r['reason'] : 'Not provided'}'),
                    const SizedBox(height: 4),
                    Text('Status: ${r['status']?.toString().toUpperCase() ?? 'UNKNOWN'}'),
                    if (r['settlement_type']?.toString() == 'comp_off')
                      Text('Comp Off credit: ${r['comp_off_credit_days'] ?? 'Not selected'} day(s)',
                        style: const TextStyle(color: Colors.green, fontWeight: FontWeight.w600)),
                    if (widget.canReview &&
                        r['status']?.toString().toLowerCase() == 'pending' &&
                        r['employee_id']?.toString() == Supabase.instance.client.auth.currentUser?.id)
                      const Padding(
                        padding: EdgeInsets.only(top: 10),
                        child: Text('Your own OT request is awaiting review by another authorized HR/Admin account. Self-approval is not allowed.',
                          style: TextStyle(color: Colors.deepOrange)),
                      ),
                    if (widget.canReview && r['status']?.toString().toLowerCase() == 'pending' &&
                        r['employee_id']?.toString() != Supabase.instance.client.auth.currentUser?.id)
                      Align(
                        alignment: Alignment.centerRight,
                        child: Wrap(spacing: 8, children: [
                          OutlinedButton.icon(
                            onPressed: busy ? null : () => review(r['id'].toString(), false),
                            icon: const Icon(Icons.close), label: const Text('Reject')),
                          FilledButton.icon(
                            onPressed: busy ? null : () => review(r['id'].toString(), true),
                            icon: const Icon(Icons.check), label: const Text('Approve')),
                        ]),
                      ),
                  ],
                ),
              ),
            ),
        ]),
      );
}
