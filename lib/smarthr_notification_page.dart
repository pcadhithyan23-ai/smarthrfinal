import 'dart:async';
import 'smarthr_error_messages.dart';
import 'smarthr_notification_router.dart';
import 'smarthr_sound.dart';
import 'smarthr_theme.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Private, server-created notification inbox. No client INSERT permission.
class SmartHrNotificationPage extends StatefulWidget {
  const SmartHrNotificationPage({
    super.key,
    this.admin = false,
    this.canHrLetters = false,
    this.canHelpdesk = false,
    this.canAnnouncements = false,
    this.canAttendance = false,
    this.canLeave = false,
    this.canOvertime = false,
    this.canCompOff = false,
    this.onOpenDashboard,
  });
  final bool admin;
  final bool canHrLetters;
  final bool canHelpdesk;
  final bool canAnnouncements;
  final bool canAttendance;
  final bool canLeave;
  final bool canOvertime;
  final bool canCompOff;
  final VoidCallback? onOpenDashboard;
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
  int _refreshSeq = 0;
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
          callback: (payload) {
            if (payload.eventType == PostgresChangeEvent.insert) {
              final id = payload.newRecord['id']?.toString();
              unawaited(SmartHrSound.playNotification(dedupKey: id));
            }
            refresh();
          },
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
    final uid = db.auth.currentUser?.id;
    if (!mounted) return;
    if (uid == null) {
      setState(() { loading = false; error = 'Please sign in again.'; });
      return;
    }
    final seq = ++_refreshSeq;
    setState(() { loading = true; error = null; });
    try {
      final rows = await db.from('smarthr_notifications')
        .select('id,title,body,event_type,created_at,read_at').eq('recipient_id', uid)
        .order('created_at', ascending: false).limit(100);
      if (mounted && seq == _refreshSeq) {
        setState(() => items = List<Map<String,dynamic>>.from(rows));
      }
    } catch (e) {
      if (mounted && seq == _refreshSeq) {
        setState(() => error = 'Unable to load notifications. ${smartHrErrorMessage(e)}');
      }
    } finally {
      if (mounted && seq == _refreshSeq) setState(() => loading = false);
    }
  }

  bool _navigating = false;

  Future<void> markRead(String id) async {
    final uid = db.auth.currentUser?.id;
    if (uid == null) return;
    try {
      await db.from('smarthr_notifications')
        .update({'read_at': DateTime.now().toUtc().toIso8601String()})
        .eq('id', id).eq('recipient_id', uid).isFilter('read_at', null);
      if (mounted) {
        setState(() {
          for (final item in items) {
            if ('${item['id']}' == id && item['read_at'] == null) {
              item['read_at'] = DateTime.now().toUtc().toIso8601String();
            }
          }
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = 'Could not mark notification read: ${smartHrErrorMessage(e)}');
    }
  }

  Future<void> markAll() async {
    final uid = db.auth.currentUser?.id;
    if (markingRead || uid == null) return;
    setState(() => markingRead = true);
    try {
      await db.from('smarthr_notifications').update({'read_at': DateTime.now().toUtc().toIso8601String()}).eq('recipient_id', uid).isFilter('read_at', null);
      await refresh();
    } catch (e) { if (mounted) setState(() => error = smartHrErrorMessageOr(e, 'Unable to mark notifications read.')); }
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
        TextButton(
          onPressed: markingRead ? null : markAll,
          style: TextButton.styleFrom(foregroundColor: Colors.white),
          child: const Text('Mark all read'),
        ),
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
                    if (_navigating) return;
                    _navigating = true;
                    try {
                      if (unread) await markRead('${n['id']}');
                      if (!context.mounted) return;
                      await openSmartHrNotificationTarget(
                        context,
                        '${n['event_type'] ?? ''}',
                        canLeave: widget.canLeave,
                        canOvertime: widget.canOvertime,
                        canCompOff: widget.canCompOff,
                        canAttendance: widget.canAttendance,
                        canHrLetters: widget.canHrLetters,
                        canHelpdesk: widget.canHelpdesk,
                        canAnnouncements: widget.canAnnouncements,
                        onOpenDashboard: widget.onOpenDashboard,
                      );
                    } finally {
                      if (mounted) _navigating = false;
                    }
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

class SmartHrNotificationBellPlaceholder extends SizedBox {
  const SmartHrNotificationBellPlaceholder({super.key}) : super.shrink();
}
