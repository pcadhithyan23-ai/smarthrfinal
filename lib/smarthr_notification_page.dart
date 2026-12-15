import 'dart:async';
import 'hr_letters_page.dart';
import 'helpdesk_page.dart';
import 'payroll_page.dart';
import 'announcements_events_page.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Private, server-created notification inbox. No client INSERT permission.
class SmartHrNotificationPage extends StatefulWidget {
  const SmartHrNotificationPage({super.key, this.admin = false});
  final bool admin;
  @override
  State<SmartHrNotificationPage> createState() => _SmartHrNotificationPageState();
}

class _SmartHrNotificationPageState extends State<SmartHrNotificationPage> {
  final db = Supabase.instance.client;
  List<Map<String, dynamic>> items = [];
  bool loading = false;
  String inboxFilter = 'all';
  bool markingRead = false;
  String? error;
  RealtimeChannel? channel;

  @override
  void initState() {
    super.initState();
    refresh();
    final uid = db.auth.currentUser?.id;
    if (uid != null) {
      channel = db.channel('my-notifications-$uid')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'smarthr_notifications',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'recipient_id',
            value: uid,
          ),
          callback: (_) => refresh(),
        ).subscribe();
    }
  }

  @override
  void dispose() {
    final c = channel;
    if (c != null) db.removeChannel(c);
    super.dispose();
  }

  Future<void> refresh() async {
    if (!mounted) return;
    setState(() { loading = true; error = null; });
    try {
      final rows = await db.from('smarthr_notifications')
        .select('id,title,body,event_type,created_at,read_at').eq('recipient_id', db.auth.currentUser!.id)
        .order('created_at', ascending: false).limit(100);
      if (mounted) setState(() => items = List<Map<String,dynamic>>.from(rows));
    } catch (e) {
      if (mounted) setState(() => error = 'Unable to load notifications. ${smartHrErrorMessage(e)}');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> markRead(String id) async {
    if (markingRead) return;
    setState(() => markingRead = true);
    try {
      await db.from('smarthr_notifications')
        .update({'read_at': DateTime.now().toUtc().toIso8601String()})
        .eq('id', id).isFilter('read_at', null);
      await refresh();
    } catch (e) {
      if (mounted) setState(() => error = 'Could not mark notification read: ${smartHrErrorMessage(e)}');
    } finally {
      if (mounted) setState(() => markingRead = false);
    }
  }

  Future<void> markAll() async {
    setState(() => markingRead = true);
    try {
      await db.from('smarthr_notifications').update({'read_at': DateTime.now().toUtc().toIso8601String()}).eq('recipient_id', db.auth.currentUser!.id).isFilter('read_at', null);
      await refresh();
    } catch (_) { if (mounted) setState(() => error = 'Unable to mark notifications read.'); }
    finally { if (mounted) setState(() => markingRead = false); }
  }

  IconData eventIcon(String event) {
    final e = event.toLowerCase();
    if (e.contains('hr_letter')) return Icons.description_outlined;
    if (e.contains('announcement')) return Icons.campaign_outlined;
    if (e.contains('company_event')) return Icons.event_available_rounded;
    if (e.contains('helpdesk')) return Icons.chat_bubble_outline;
    if (e.contains('leave')) return Icons.event_available_rounded;
    if (e.contains('overtime')) return Icons.more_time_rounded;
    if (e.contains('attendance')) return Icons.fingerprint_rounded;
    if (e.contains('payroll')) return Icons.account_balance_wallet_rounded;
    if (e.contains('approval')) return Icons.verified_user_rounded;
    return Icons.notifications_active_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final unreadCount = items.where((n) => n['read_at'] == null).length;
    final visibleItems = items.where((n) => inboxFilter == 'all' ||
      (inboxFilter == 'unread' ? n['read_at'] == null : n['read_at'] != null)).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('My Notifications'), actions: [
        TextButton(onPressed: markingRead ? null : markAll, child: const Text('Mark all read')),
        IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh_rounded), onPressed: loading ? null : refresh),
      ]),
      body: Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 12), child: Column(children: [
          SmartHrReveal(delayMs: 70, child: const SmartHrSectionHeader(title: 'Notifications', subtitle: 'Updates, approvals and important alerts', icon: Icons.notifications_active_outlined)),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [Color(0xFF223B78), Color(0xFF426AC0)]),
              borderRadius: BorderRadius.circular(22)),
            child: Row(children: [
              const Icon(Icons.mark_email_unread_rounded, color: Colors.white, size: 38),
              const SizedBox(width: 14),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('$unreadCount unread', style: const TextStyle(color: Colors.white, fontSize: 23, fontWeight: FontWeight.w800)),
                Text('Your latest SmartHr updates', style: TextStyle(color: Colors.white.withValues(alpha: .84))),
              ])),
            ]),
          ),
        ])),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
          child: Wrap(spacing: 8, runSpacing: 5, children: [
            for (final option in const [('all', 'All'), ('unread', 'Unread'), ('read', 'Read')])
              ChoiceChip(
                label: Text(option.$2),
                selected: inboxFilter == option.$1,
                onSelected: (_) => setState(() => inboxFilter = option.$1),
              ),
          ]),
        ),
        if (loading || markingRead) const LinearProgressIndicator(),
        if (error != null) Padding(padding: const EdgeInsets.all(12), child: SelectableText(error!, style: const TextStyle(color: Colors.red))),
        Expanded(child: RefreshIndicator(onRefresh: refresh, child: visibleItems.isEmpty && !loading
          ? ListView(children: const [SizedBox(height: 70), Center(child: Icon(Icons.notifications_none_rounded, size: 56, color: Colors.blueGrey)), SizedBox(height: 12), Center(child: Text('No notifications match this filter.'))])
          : ListView.builder(padding: const EdgeInsets.fromLTRB(12, 0, 12, 20), itemCount: visibleItems.length, itemBuilder: (context, i) {
              final n = visibleItems[i];
              final unread = n['read_at'] == null;
              final dt = DateTime.tryParse('${n['created_at'] ?? ''}')?.toLocal();
              final icon = eventIcon('${n['event_type'] ?? ''}');
              return Card(
                margin: const EdgeInsets.symmetric(vertical: 5),
                child: InkWell(borderRadius: BorderRadius.circular(16),
                  onTap: () async {
                    if (unread) await markRead('${n['id']}');
                    if (!context.mounted) return;
                    final event = '${n['event_type']}';
                    final Widget? page = event == 'hr_letter' ? HrLettersPage(admin: widget.admin) : event == 'helpdesk' ? HelpdeskPage(admin: widget.admin) : event == 'payroll_extra' ? PayrollPage(admin: widget.admin) : (event == 'announcement' || event == 'company_event') ? AnnouncementsEventsPage(admin: widget.admin) : null;
                    if (page != null) await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
                  },
                  child: Padding(padding: const EdgeInsets.all(14), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Container(padding: const EdgeInsets.all(11), decoration: BoxDecoration(
                      color: (unread ? const Color(0xFF3768CF) : const Color(0xFF8491A8)).withValues(alpha: .12),
                      borderRadius: BorderRadius.circular(13)),
                      child: Icon(icon, color: unread ? const Color(0xFF3768CF) : const Color(0xFF8491A8))),
                    const SizedBox(width: 12),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${n['title'] ?? 'Notification'}', style: TextStyle(fontWeight: unread ? FontWeight.w800 : FontWeight.w600)),
                      const SizedBox(height: 5),
                      Text('${n['body'] ?? ''}'),
                      if (dt != null) ...[const SizedBox(height: 8), Text('${dt.day}/${dt.month}/${dt.year}  ${TimeOfDay.fromDateTime(dt).format(context)}', style: Theme.of(context).textTheme.bodySmall)],
                    ])),
                    if (unread) const Padding(padding: EdgeInsets.only(top: 5), child: Icon(Icons.circle, size: 9, color: Color(0xFF3768CF))),
                  ])),
                ),
              );
            }))),
      ]),
    );
  }
}

class SmartHrNotificationBell extends StatefulWidget {
  const SmartHrNotificationBell({super.key, required this.admin});
  final bool admin;
  @override State<SmartHrNotificationBell> createState() => _SmartHrNotificationBellState();
}
class _SmartHrNotificationBellState extends State<SmartHrNotificationBell> {
  final db = Supabase.instance.client;
  int count = 0;
  Timer? timer;
  RealtimeChannel? channel;
  @override void initState() {
    super.initState(); refresh();
    final uid = db.auth.currentUser?.id;
    if (uid != null) {
      channel = db.channel('dashboard-bell-$uid').onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'smarthr_notifications', filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'recipient_id', value: uid), callback: (_) => refresh()).subscribe();
      timer = Timer.periodic(const Duration(seconds: 15), (_) => refresh());
    }
  }
  Future<void> refresh() async {
    final uid = db.auth.currentUser?.id;
    if (uid == null) return;
    try {
      final rows = await db.from('smarthr_notifications').select('id').eq('recipient_id', uid).isFilter('read_at', null).limit(100);
      if (mounted) setState(() => count = rows.length);
    } catch (_) {}
  }
  @override void dispose() { timer?.cancel(); final c = channel; if (c != null) db.removeChannel(c); super.dispose(); }
  @override Widget build(BuildContext context) => IconButton(tooltip: 'Notifications', icon: Badge(backgroundColor: Colors.red, isLabelVisible: count > 0, label: Text(count >= 100 ? '99+' : '$count'), child: const Icon(Icons.notifications_outlined)), onPressed: () async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => SmartHrNotificationPage(admin: widget.admin)));
    if (mounted) refresh();
  });
}
