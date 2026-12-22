import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'smarthr_sound.dart';
import 'smarthr_notification_page.dart' deferred as notif_page;

class SmartHrNotificationBell extends StatefulWidget {
  const SmartHrNotificationBell({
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
    this.refreshTick = 0,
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
  final int refreshTick;

  @override
  State<SmartHrNotificationBell> createState() =>
      _SmartHrNotificationBellState();
}

class _SmartHrNotificationBellState extends State<SmartHrNotificationBell> {
  final db = Supabase.instance.client;
  int count = 0;
  int? _lastCount;
  bool _opening = false;
  Timer? timer;
  RealtimeChannel? channel;

  @override
  void initState() {
    super.initState();
    refresh();
    final uid = db.auth.currentUser?.id;
    if (uid != null) {
      channel = db
          .channel('dashboard-bell-$uid')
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
          )
          .subscribe();
      timer = Timer.periodic(const Duration(seconds: 60), (_) => refresh());
    }
  }

  @override
  void didUpdateWidget(covariant SmartHrNotificationBell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTick != widget.refreshTick) {
      refresh();
    }
  }

  Future<void> refresh() async {
    final uid = db.auth.currentUser?.id;
    if (uid == null) return;
    try {
      final res = await db
          .from('smarthr_notifications')
          .select('id')
          .eq('recipient_id', uid)
          .isFilter('read_at', null)
          .count(CountOption.exact);
      if (mounted) {
        if (_lastCount != null && res.count > _lastCount!) {
          unawaited(SmartHrSound.playNotification());
        }
        _lastCount = res.count;
        setState(() => count = res.count);
      }
    } catch (_) {}
  }

  Future<void> _openInbox() async {
    if (_opening) return;
    _opening = true;
    try {
      await notif_page.loadLibrary();
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => notif_page.SmartHrNotificationPage(
            admin: widget.admin,
            canHrLetters: widget.canHrLetters,
            canHelpdesk: widget.canHelpdesk,
            canAnnouncements: widget.canAnnouncements,
            canAttendance: widget.canAttendance,
            canLeave: widget.canLeave,
            canOvertime: widget.canOvertime,
            canCompOff: widget.canCompOff,
            onOpenDashboard: widget.onOpenDashboard,
          ),
        ),
      );
      if (mounted) refresh();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Unable to open notifications. Please try again.'),
          ),
        );
      }
    } finally {
      _opening = false;
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    final c = channel;
    if (c != null) db.removeChannel(c);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Notifications',
    icon: Badge(
      backgroundColor: Colors.red,
      isLabelVisible: count > 0,
      label: Text(count >= 100 ? '99+' : '$count'),
      child: const Icon(Icons.notifications_outlined),
    ),
    onPressed: _openInbox,
  );
}
