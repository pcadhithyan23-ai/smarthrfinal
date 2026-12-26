import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'smarthr_error_messages.dart';
import 'smarthr_keyboard_field.dart';
import 'smarthr_theme.dart';

class ScheduledReportsPage extends StatefulWidget {
  const ScheduledReportsPage({super.key});

  @override
  State<ScheduledReportsPage> createState() => _ScheduledReportsPageState();
}

class _ScheduledReportsPageState extends State<ScheduledReportsPage> {
  final db = Supabase.instance.client;
  bool loading = true;
  bool saving = false;
  bool sendingDigest = false;
  String? error;

  bool dailyAbsentEnabled = true;
  bool pendingApprovalsEnabled = true;
  bool sendEmail = true;
  bool sendPush = true;
  int scheduleHourIst = 10;
  DateTime? lastSentAt;
  final emailsCtrl = TextEditingController();

  Map<String, dynamic> digest = const {};

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    emailsCtrl.dispose();
    super.dispose();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final results = await Future.wait<dynamic>([
        db
            .from('hr_auto_report_settings')
            .select(
              'daily_absent_enabled,pending_approvals_enabled,send_email,send_push,schedule_hour_ist,recipient_emails,last_sent_at',
            )
            .eq('id', 1)
            .maybeSingle(),
        db.rpc('hr_daily_digest_summary'),
      ]);

      final cfg = results[0] as Map<String, dynamic>?;
      final summary = results[1] is Map
          ? Map<String, dynamic>.from(results[1] as Map)
          : <String, dynamic>{};

      if (!mounted) return;
      setState(() {
        if (cfg != null) {
          dailyAbsentEnabled = cfg['daily_absent_enabled'] != false;
          pendingApprovalsEnabled = cfg['pending_approvals_enabled'] != false;
          sendEmail = cfg['send_email'] != false;
          sendPush = cfg['send_push'] != false;
          scheduleHourIst =
              ((cfg['schedule_hour_ist'] as num?)?.toInt() ?? 10).clamp(0, 23);
          final list = (cfg['recipient_emails'] as List?)
                  ?.map((e) => e.toString())
                  .where((e) => e.trim().isNotEmpty)
                  .toList() ??
              const [];
          emailsCtrl.text = list.join(', ');
          lastSentAt = DateTime.tryParse('${cfg['last_sent_at'] ?? ''}');
        }
        digest = summary;
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = smartHrErrorMessage(e);
      });
    }
  }

  List<String> _parsedEmails() => emailsCtrl.text
      .split(RegExp(r'[,;\n]+'))
      .map((s) => s.trim().toLowerCase())
      .where((s) => s.contains('@') && s.contains('.'))
      .toSet()
      .toList();

  Future<void> saveSettings() async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await db.rpc('hr_save_auto_report_settings', params: {
        'p_daily_absent': dailyAbsentEnabled,
        'p_pending_approvals': pendingApprovalsEnabled,
        'p_send_email': sendEmail,
        'p_send_push': sendPush,
        'p_schedule_hour_ist': scheduleHourIst,
        'p_recipient_emails': _parsedEmails(),
      });
      await load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Scheduled report preferences saved.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(smartHrErrorMessage(e))),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> sendDigestNow() async {
    if (sendingDigest) return;
    final recipients = _parsedEmails();
    if (recipients.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add at least one recipient email first.')),
      );
      return;
    }
    setState(() => sendingDigest = true);
    try {
      final d = digest;
      final activeCount = (d['active_employees'] as num?)?.toInt() ?? 0;
      final punchedCount = (d['punched_in'] as num?)?.toInt() ?? 0;
      final leaveCount = (d['on_approved_leave'] as num?)?.toInt() ?? 0;
      final pendingUsers = (d['pending_users'] as num?)?.toInt() ?? 0;
      final pendingLeaves = (d['pending_leaves'] as num?)?.toInt() ?? 0;
      final pendingOt = (d['pending_ot'] as num?)?.toInt() ?? 0;
      final pendingCorr = (d['pending_corrections'] as num?)?.toInt() ?? 0;
      final pendingSwaps = (d['pending_shift_swaps'] as num?)?.toInt() ?? 0;
      final reportDate = '${d['date'] ?? DateTime.now().toIso8601String().substring(0, 10)}';

      final body = [
        'SmartHr Daily HR Operations Digest ($reportDate)',
        '',
        'Attendance Snapshot:',
        '- Active Employees: $activeCount',
        '- Punched In Today: $punchedCount',
        '- On Approved Leave: $leaveCount',
        '- Not Punched / Remaining: ${(activeCount - punchedCount - leaveCount).clamp(0, activeCount)}',
        '',
        'Pending Approvals Queue:',
        '- Employee Registrations: $pendingUsers',
        '- Leave Requests: $pendingLeaves',
        '- Overtime Requests: $pendingOt',
        '- Attendance Corrections: $pendingCorr',
        '- Shift Swap Requests: $pendingSwaps',
        '',
        'Generated directly from SmartHr Scheduled Reports.',
      ].join('\n');

      final res = await db.functions.invoke(
        'custom-email',
        body: {
          'employee_ids': const [],
          'custom_recipients': [
            for (final email in recipients) {'email': email, 'name': 'HR Team'},
          ],
          'subject': 'SmartHr Daily HR Digest — $reportDate',
          'message': body,
        },
      );
      if (res.status >= 400) {
        throw StateError('Email function returned status ${res.status}: ${res.data}');
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Daily digest emailed to ${recipients.length} recipient(s).')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not send digest: ${smartHrErrorMessage(e)}')),
        );
      }
    } finally {
      if (mounted) setState(() => sendingDigest = false);
    }
  }

  String _hourLabel(int h) {
    final h12 = h % 12 == 0 ? 12 : h % 12;
    return '$h12:00 ${h >= 12 ? 'PM' : 'AM'} IST';
  }

  Widget _toggleRow({
    required IconData icon,
    required Color accent,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) =>
      InkWell(
        onTap: () => onChanged(!value),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: SmartHrTheme.mutedInk(context),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              SmartHrSwitch(
                value: value,
                onChanged: onChanged,
              ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final activeCount = (digest['active_employees'] as num?)?.toInt() ?? 0;
    final punchedCount = (digest['punched_in'] as num?)?.toInt() ?? 0;
    final leaveCount = (digest['on_approved_leave'] as num?)?.toInt() ?? 0;
    final notPunched = (activeCount - punchedCount - leaveCount).clamp(0, activeCount);

    final pendingUsers = (digest['pending_users'] as num?)?.toInt() ?? 0;
    final pendingLeaves = (digest['pending_leaves'] as num?)?.toInt() ?? 0;
    final pendingOt = (digest['pending_ot'] as num?)?.toInt() ?? 0;
    final pendingCorr = (digest['pending_corrections'] as num?)?.toInt() ?? 0;
    final pendingSwaps = (digest['pending_shift_swaps'] as num?)?.toInt() ?? 0;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Auto Reports'),
        actions: [
          IconButton(
            tooltip: 'Refresh digest',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: loading ? null : load,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SmartHrSectionHeader(
            title: 'Auto Reports & HR Digest',
            subtitle: 'Automate daily absentee summaries, pending approval alerts, and email digests',
            icon: Icons.schedule_send_outlined,
          ),
          if (loading || saving || sendingDigest) const LinearProgressIndicator(),
          if (error != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  'Digest settings unavailable ($error). Run PHASE131 SQL migration in Supabase SQL Editor.',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: SmartHrTheme.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          Icons.summarize_outlined,
                          size: 18,
                          color: SmartHrTheme.isDark(context)
                              ? SmartHrTheme.darkPrimary
                              : SmartHrTheme.primary,
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Live Today Digest Preview',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                        ),
                      ),
                      if (digest['date'] != null)
                        SmartHrStatusPill('${digest['date']}', color: SmartHrTheme.primary),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SmartHrResponsiveGrid(
                    mobileColumns: 2,
                    tabletColumns: 4,
                    desktopColumns: 4,
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      SmartHrCompactMetricChip(
                        label: 'Active Staff',
                        value: '$activeCount',
                        accent: const Color(0xFF2563EB),
                      ),
                      SmartHrCompactMetricChip(
                        label: 'Punched In',
                        value: '$punchedCount',
                        accent: const Color(0xFF16A34A),
                      ),
                      SmartHrCompactMetricChip(
                        label: 'On Leave',
                        value: '$leaveCount',
                        accent: const Color(0xFF7C3AED),
                      ),
                      SmartHrCompactMetricChip(
                        label: 'Not Punched',
                        value: '$notPunched',
                        accent: const Color(0xFFDC2626),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'PENDING APPROVAL QUEUE',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                      color: SmartHrTheme.mutedInk(context),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      SmartHrStatusPill('New Signups: $pendingUsers', color: const Color(0xFF0284C7)),
                      SmartHrStatusPill('Leave Pending: $pendingLeaves', color: const Color(0xFFD97706)),
                      SmartHrStatusPill('OT Pending: $pendingOt', color: const Color(0xFF7C3AED)),
                      SmartHrStatusPill('Corrections: $pendingCorr', color: const Color(0xFFDC2626)),
                      SmartHrStatusPill('Shift Swaps: $pendingSwaps', color: const Color(0xFF0D9488)),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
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
                          color: SmartHrTheme.secondary.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.tune_rounded,
                          size: 18,
                          color: SmartHrTheme.secondary,
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Digest Schedule & Channels',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                  if (lastSentAt != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        'Last dispatched: ${lastSentAt!.toLocal().toString().substring(0, 16)}',
                        style: TextStyle(fontSize: 12, color: SmartHrTheme.mutedInk(context)),
                      ),
                    ),
                  const SizedBox(height: 12),
                  Container(
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: SmartHrTheme.subtleSurface(context),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: SmartHrTheme.border(context)),
                    ),
                    child: Column(
                      children: [
                        _toggleRow(
                          icon: Icons.person_off_outlined,
                          accent: const Color(0xFFDC2626),
                          title: 'Daily Absentee Summary',
                          subtitle: 'Include staff who have not clocked in yet',
                          value: dailyAbsentEnabled,
                          onChanged: (v) => setState(() => dailyAbsentEnabled = v),
                        ),
                        Divider(height: 1, color: SmartHrTheme.border(context)),
                        _toggleRow(
                          icon: Icons.pending_actions_outlined,
                          accent: const Color(0xFFD97706),
                          title: 'Pending Approval Alert',
                          subtitle: 'Summarize pending signups, leaves, OT, corrections & swaps',
                          value: pendingApprovalsEnabled,
                          onChanged: (v) => setState(() => pendingApprovalsEnabled = v),
                        ),
                        Divider(height: 1, color: SmartHrTheme.border(context)),
                        _toggleRow(
                          icon: Icons.email_outlined,
                          accent: const Color(0xFF0756B8),
                          title: 'Email Digest Delivery',
                          subtitle: 'Send formatted daily summary to configured HR emails',
                          value: sendEmail,
                          onChanged: (v) => setState(() => sendEmail = v),
                        ),
                        Divider(height: 1, color: SmartHrTheme.border(context)),
                        _toggleRow(
                          icon: Icons.notifications_active_outlined,
                          accent: const Color(0xFF0D9488),
                          title: 'In-App Notification Digest',
                          subtitle: 'Send daily summary inside SmartHr Notification Center',
                          value: sendPush,
                          onChanged: (v) => setState(() => sendPush = v),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<int>(
                    initialValue: scheduleHourIst,
                    decoration: const InputDecoration(
                      labelText: 'Preferred Daily Dispatch Time (IST)',
                      prefixIcon: Icon(Icons.access_time_rounded),
                    ),
                    items: [
                      for (var h = 6; h <= 22; h++)
                        DropdownMenuItem(value: h, child: Text(_hourLabel(h))),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => scheduleHourIst = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  SmartHrKeyboardField(
                    controller: emailsCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'HR Recipient Emails (comma separated)',
                      hintText: 'hr@company.com, admin@company.com',
                      prefixIcon: Icon(Icons.alternate_email_rounded),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    alignment: WrapAlignment.end,
                    children: [
                      OutlinedButton.icon(
                        onPressed: sendingDigest ? null : sendDigestNow,
                        icon: const Icon(Icons.send_rounded, size: 18),
                        label: Text(sendingDigest ? 'Sending...' : 'Send Digest Email Now'),
                      ),
                      FilledButton.icon(
                        onPressed: saving ? null : saveSettings,
                        icon: const Icon(Icons.save_outlined, size: 18),
                        label: Text(saving ? 'Saving...' : 'Save Schedule'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
