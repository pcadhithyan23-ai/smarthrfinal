import 'dart:async';
import 'smarthr_error_messages.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Self-service GPS attendance for every active role. Uses the same server RPCs
/// as My Attendance; never inserts or edits attendance rows directly.
class DashboardPunchCard extends StatefulWidget {
  const DashboardPunchCard({
    super.key,
    this.onAttendanceChanged,
    this.refreshTick = 0,
  });

  final VoidCallback? onAttendanceChanged;
  final int refreshTick;

  @override
  State<DashboardPunchCard> createState() => _DashboardPunchCardState();
}

class _DashboardPunchCardState extends State<DashboardPunchCard> {
  bool busy = false;
  bool loading = true;
  bool isError = false;
  String? message;
  Map<String, dynamic>? session;
  Timer? _clockTimer;

  @override
  void initState() {
    super.initState();
    refresh();
    _clockTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(covariant DashboardPunchCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTick != widget.refreshTick) {
      refresh();
    }
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    super.dispose();
  }

  Future<void> refresh() async {
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null) {
      if (mounted) setState(() => loading = false);
      return;
    }
    if (mounted) setState(() { loading = true; message = null; isError = false; });
    try {
      final row = await Supabase.instance.client.from('attendance_sessions')
          .select('id,clock_in,clock_out')
          .eq('user_id', uid).order('clock_in', ascending: false)
          .limit(1).maybeSingle();
      if (mounted) setState(() => session = row);
    } catch (e) {
      if (mounted) setState(() { isError = true; message = 'Unable to load attendance: ${smartHrErrorMessage(e)}'; });
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<Position> location() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw Exception('Enable device location services to punch.');
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      throw Exception('GPS permission is required for attendance.');
    }
    final position = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 25),
      ),
    );
    if (!position.accuracy.isFinite || position.accuracy < 0 || position.accuracy > 300) {
      throw Exception('GPS accuracy ${position.accuracy.toStringAsFixed(0)}m. Move outdoors and retry.');
    }
    return position;
  }

  Future<void> punch(bool clockIn) async {
    if (busy || loading) return;
    setState(() { busy = true; message = null; isError = false; });
    try {
      final position = await location();
      await Supabase.instance.client.rpc(clockIn ? 'gps_clock_in' : 'gps_clock_out', params: {
        'p_latitude': position.latitude,
        'p_longitude': position.longitude,
        'p_accuracy_m': position.accuracy,
      });
      await refresh();
      widget.onAttendanceChanged?.call();
      if (mounted) {
        setState(() {
          isError = false;
          message = clockIn ? 'Punch in recorded successfully.' : 'Punch out recorded successfully.';
        });
      }
    } on PostgrestException catch (e) {
      if (mounted) setState(() { isError = true; message = smartHrErrorMessage(e); });
    } catch (e) {
      if (mounted) setState(() { isError = true; message = 'Punch failed: ${smartHrErrorMessage(e)}'; });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String timeOf(dynamic value) {
    final date = DateTime.tryParse(value?.toString() ?? '');
    if (date == null) return '--:--';
    final local = date.toLocal();
    final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
    return '$hour:${local.minute.toString().padLeft(2, '0')} ${local.hour >= 12 ? 'PM' : 'AM'}';
  }

  @override
  Widget build(BuildContext context) {
    final open = session != null && session!['clock_out'] == null;
    final inTime = DateTime.tryParse(session?['clock_in']?.toString() ?? '')?.toLocal();
    final today = DateTime.now();
    final fromToday = inTime != null && inTime.year == today.year &&
        inTime.month == today.month && inTime.day == today.day;
    final outTime = session?['clock_out'];
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(22),
        boxShadow: const [BoxShadow(color: Color(0x170B376B), blurRadius: 15, offset: Offset(0, 5))]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.location_on_rounded, color: Color(0xFF0758B8)),
          const SizedBox(width: 7),
          const Expanded(child: Text("Today's Attendance", style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
          IconButton(tooltip: 'Refresh attendance', onPressed: busy ? null : () async {
            await refresh();
            widget.onAttendanceChanged?.call();
          }, icon: const Icon(Icons.refresh, size: 20)),
        ]),
        const SizedBox(height: 8),
        Text(timeOf(DateTime.now().toIso8601String()), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: Color(0xFF0A2B5A))),
        Text('${today.day}/${today.month}/${today.year}  •  GPS required',
          style: const TextStyle(fontSize: 12, color: Color(0xFF526781))),
        const SizedBox(height: 12),
        if (loading || busy) const LinearProgressIndicator(),
        if (!loading) Row(children: [
          Expanded(child: FilledButton.icon(
            onPressed: busy || open ? null : () => punch(true),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF008F43),
              padding: const EdgeInsets.symmetric(vertical: 14)),
            icon: const Icon(Icons.login), label: const Text('Punch In'))),
          const SizedBox(width: 10),
          Expanded(child: OutlinedButton.icon(
            onPressed: busy || !open ? null : () => punch(false),
            style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
            icon: const Icon(Icons.logout), label: const Text('Punch Out'))),
        ]),
        const SizedBox(height: 12),
        Text(open ? 'Status: On duty' : (fromToday ? 'Status: Shift completed' : 'Status: Not punched in'),
          style: TextStyle(fontWeight: FontWeight.w700,
            color: open ? const Color(0xFF008F43) : const Color(0xFF425B78))),
        if (fromToday || open) ...[
          const SizedBox(height: 4),
          Text('In: ${timeOf(session?['clock_in'])}   •   Out: ${outTime == null ? '--:--' : timeOf(outTime)}',
            style: const TextStyle(fontSize: 12)),
        ],
        if (message != null) Padding(padding: const EdgeInsets.only(top: 8),
          child: Text(message!, style: TextStyle(fontSize: 12,
            color: isError ? theme.colorScheme.error : const Color(0xFF007A3D),
            fontWeight: isError ? FontWeight.normal : FontWeight.w600))),
      ]),
    );
  }
}
