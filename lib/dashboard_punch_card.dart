import 'dart:async';
import 'smarthr_charts.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_shift_resolver.dart';
import 'smarthr_theme.dart';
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
  String? _shiftText;
  bool _isOffOrHoliday = false;
  bool _isUnassignedShift = false;
  bool _is24hShift = false;
  DateTime? _shiftStart;
  DateTime? _shiftEnd;
  int _refreshSeq = 0;
  Timer? _clockTimer;

  @override
  void initState() {
    super.initState();
    refresh();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(covariant DashboardPunchCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTick != widget.refreshTick && !busy) {
      refresh(silent: true);
    }
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    super.dispose();
  }

  String _formatShiftClock(Object? raw) {
    final text = raw?.toString().trim() ?? '';
    final parts = text.split(':');
    if (parts.length < 2) return text;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
      return text;
    }
    final hour = h % 12 == 0 ? 12 : h % 12;
    return '$hour:${m.toString().padLeft(2, '0')} ${h >= 12 ? 'PM' : 'AM'}';
  }

  DateTime? _parseShiftClock(DateTime day, Object? raw) {
    final text = raw?.toString().trim() ?? '';
    final parts = text.split(':');
    if (parts.length < 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
      return null;
    }
    return DateTime(day.year, day.month, day.day, h, m);
  }

  Future<({String label, bool offOrHoliday, bool unassigned, bool is24h, DateTime? start, DateTime? end})> _loadTodayShift(
    String uid,
  ) async {
    final db = Supabase.instance.client;
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    final todayKey = smarthrDateKey(day);

    final initial = await Future.wait<List<Map<String, dynamic>>>([
      db
          .from('shift_assignments')
          .select('employee_id,work_date,shift_id,shift_templates(name,start_time,end_time,grace_minutes)')
          .eq('employee_id', uid)
          .eq('work_date', todayKey),
      db
          .from('holidays')
          .select('title,holiday_date,branch_id,is_optional')
          .eq('holiday_date', todayKey),
    ]);

    final shifts = List<Map<String, dynamic>>.from(initial[0]);
    final holidays = initial[1];
    final schedule = await smarthrFillRecurringShifts(
      db,
      shifts,
      from: day,
      to: day,
      employeeIds: {uid},
    );

    final todayShift = shifts
        .where((s) => (s['work_date']?.toString() ?? '').startsWith(todayKey))
        .firstOrNull;
    final template = todayShift?['shift_templates'];
    if (template is Map) {
      final rawName = (template['name'] ?? '').toString().trim();
      final shiftName = rawName.isEmpty ? 'Assigned Shift' : rawName;
      final startTime = template['start_time'];
      final endTime = template['end_time'];
      final startLabel = _formatShiftClock(startTime);
      final endLabel = _formatShiftClock(endTime);
      final badge = smarthrShiftBadge(startTime, endTime);
      final timeRange = (startLabel.isNotEmpty && endLabel.isNotEmpty)
          ? '$startLabel - $endLabel$badge'
          : '';
      final line = timeRange.isEmpty
          ? "Today's Shift: $shiftName"
          : "Today's Shift: $shiftName ($timeRange)";
      final parsedStart = _parseShiftClock(day, startTime);
      var parsedEnd = _parseShiftClock(day, endTime);
      final is24h = smarthrIs24HourShift(startTime, endTime);
      if (parsedStart != null && parsedEnd != null && !parsedEnd.isAfter(parsedStart)) {
        parsedEnd = parsedEnd.add(const Duration(days: 1));
      }
      return (
        label: line,
        offOrHoliday: false,
        unassigned: false,
        is24h: is24h,
        start: parsedStart,
        end: parsedEnd,
      );
    }

    if (schedule.isHoliday(uid, day)) {
      final empBranch = schedule.employeeBranch[uid];
      final matchedHoliday = holidays.where((h) {
        if (h['is_optional'] == true) return false;
        final b = h['branch_id']?.toString();
        return b == null || (empBranch != null && b == empBranch);
      }).firstOrNull;
      final title = (matchedHoliday?['title'] ?? '').toString().trim();
      return (
        label: title.isEmpty
            ? "Today's Schedule: Holiday"
            : "Today's Schedule: Holiday ($title)",
        offOrHoliday: true,
        unassigned: false,
        is24h: false,
        start: null,
        end: null,
      );
    }

    if (schedule.isWeeklyOff(uid, day)) {
      return (
        label: "Today's Schedule: Weekly Off",
        offOrHoliday: true,
        unassigned: false,
        is24h: false,
        start: null,
        end: null,
      );
    }

    return (
      label: "Today's Shift: Not assigned",
      offOrHoliday: false,
      unassigned: true,
      is24h: false,
      start: null,
      end: null,
    );
  }

  Future<void> refresh({bool silent = false}) async {
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null) {
      if (mounted) setState(() => loading = false);
      return;
    }
    final seq = ++_refreshSeq;
    if (mounted && !silent) {
      setState(() {
        loading = true;
        message = null;
        isError = false;
      });
    }
    try {
      final sessionFuture = Supabase.instance.client
          .from('attendance_sessions')
          .select('id,clock_in,clock_out')
          .eq('user_id', uid)
          .order('clock_in', ascending: false)
          .limit(1)
          .maybeSingle();
      final shiftFuture = _loadTodayShift(uid)
          .then<({String label, bool offOrHoliday, bool unassigned, bool is24h, DateTime? start, DateTime? end})?>((v) => v)
          .catchError((_) => null);

      final results = await Future.wait<dynamic>([sessionFuture, shiftFuture]);
      if (!mounted || seq != _refreshSeq) return;
      final row = results[0] as Map<String, dynamic>?;
      final shiftInfo = results[1]
          as ({String label, bool offOrHoliday, bool unassigned, bool is24h, DateTime? start, DateTime? end})?;
      setState(() {
        session = row;
        if (shiftInfo != null) {
          _shiftText = shiftInfo.label;
          _isOffOrHoliday = shiftInfo.offOrHoliday;
          _isUnassignedShift = shiftInfo.unassigned;
          _is24hShift = shiftInfo.is24h;
          _shiftStart = shiftInfo.start;
          _shiftEnd = shiftInfo.end;
        }
      });
    } catch (e) {
      if (mounted && seq == _refreshSeq) {
        setState(() {
          isError = true;
          message = 'Unable to load attendance: ${smartHrErrorMessage(e)}';
        });
      }
    } finally {
      if (mounted && seq == _refreshSeq) setState(() => loading = false);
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
    if (!position.accuracy.isFinite || position.accuracy <= 0 || position.accuracy > 150) {
      throw Exception('GPS accuracy ${position.accuracy.toStringAsFixed(0)}m (needs <= 150m). Move outdoors and retry.');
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
      if (!mounted) return;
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
    final isDark = SmartHrTheme.isDark(context);
    DateTime? activeShiftStart = _shiftStart;
    DateTime? activeShiftEnd = _shiftEnd;
    if (open && inTime != null && activeShiftStart != null && activeShiftEnd != null) {
      if (inTime.isBefore(activeShiftStart.subtract(const Duration(hours: 6)))) {
        activeShiftStart = activeShiftStart.subtract(const Duration(days: 1));
        activeShiftEnd = activeShiftEnd.subtract(const Duration(days: 1));
      }
    }
    final shiftBg = isDark
        ? SmartHrTheme.darkSubtleSurface
        : (_isOffOrHoliday
            ? const Color(0xFFECFEFF)
            : _isUnassignedShift
                ? const Color(0xFFFFFBEB)
                : const Color(0xFFECF4FF));
    final shiftBorder = isDark
        ? SmartHrTheme.darkBorder
        : (_isOffOrHoliday
            ? const Color(0xFF99F6E4)
            : _isUnassignedShift
                ? const Color(0xFFFDE68A)
                : const Color(0xFFBFDBFE));
    final shiftFg = isDark
        ? (_isOffOrHoliday
            ? const Color(0xFF5EEAD4)
            : _isUnassignedShift
                ? const Color(0xFFFCD34D)
                : const Color(0xFF93C5FD))
        : (_isOffOrHoliday
            ? const Color(0xFF0D7A5F)
            : _isUnassignedShift
                ? const Color(0xFF92400E)
                : const Color(0xFF0F4C9C));

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: isDark ? SmartHrTheme.darkSurface : Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: open
              ? const Color(0xFF10B981).withValues(alpha: isDark ? 0.55 : 0.45)
              : (isDark ? SmartHrTheme.darkBorder : const Color(0xFFDCE7F5)),
          width: open ? 1.4 : 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.08),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: isDark
                            ? SmartHrTheme.darkSubtleSurface
                            : const Color(0xFFEAF2FF),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.location_on_rounded,
                        color: isDark
                            ? SmartHrTheme.darkPrimary
                            : const Color(0xFF0758B8),
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        "Today's Attendance",
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: SmartHrTheme.inkColor(context),
                        ),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 8),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          timeOf(DateTime.now().toIso8601String()),
                          style: TextStyle(
                            fontSize: 27,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.6,
                            color: SmartHrTheme.inkColor(context),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: SmartHrTheme.subtleSurface(context),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: SmartHrTheme.border(context)),
                          ),
                          child: Text(
                            ':${today.second.toString().padLeft(2, '0')}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: isDark
                                  ? SmartHrTheme.darkPrimary
                                  : const Color(0xFF0756B8),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${today.day}/${today.month}/${today.year}  •  GPS verified check-in',
                    style: TextStyle(
                      fontSize: 12,
                      color: SmartHrTheme.mutedInk(context),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const SmartHrBlendedSpotArt(size: 84, floatAmplitude: 3.5),
          ],
        ),
        if (_shiftText != null) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: shiftBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: shiftBorder),
            ),
            child: Row(children: [
              Icon(
                _isOffOrHoliday ? Icons.event_available_rounded : Icons.schedule_rounded,
                size: 16,
                color: shiftFg,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  _shiftText!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: shiftFg,
                  ),
                ),
              ),
            ]),
          ),
        ],
        if (!loading && open && inTime != null) ...[
          const SizedBox(height: 12),
          SmartHrShiftProgressRing(
            clockIn: inTime,
            shiftStart: activeShiftStart,
            shiftEnd: activeShiftEnd,
            shiftLabel: _shiftText ?? 'Assigned Shift',
            punchInText: 'Punched in at ${timeOf(session?['clock_in'])}',
            showShiftLabel: false,
            offOrHoliday: _isOffOrHoliday,
            is24h: _is24hShift,
          ),
        ],
        const SizedBox(height: 12),
        if (loading || busy) const LinearProgressIndicator(),
        if (!loading) Row(children: [
          Expanded(child: FilledButton.icon(
            onPressed: busy || open ? null : () => punch(true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF008F43),
              foregroundColor: Colors.white,
              disabledBackgroundColor: isDark
                  ? SmartHrTheme.darkSubtleSurface
                  : const Color(0xFFE2E8F0),
              disabledForegroundColor: isDark
                  ? SmartHrTheme.darkMutedInk
                  : const Color(0xFF94A3B8),
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            icon: const Icon(Icons.login), label: const Text('Punch In'))),
          const SizedBox(width: 10),
          Expanded(child: FilledButton.icon(
            onPressed: busy || !open ? null : () => punch(false),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF008F43),
              foregroundColor: Colors.white,
              disabledBackgroundColor: isDark
                  ? SmartHrTheme.darkSubtleSurface
                  : const Color(0xFFE2E8F0),
              disabledForegroundColor: isDark
                  ? SmartHrTheme.darkMutedInk
                  : const Color(0xFF94A3B8),
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            icon: const Icon(Icons.logout), label: const Text('Punch Out'))),
        ]),
        if (!(!loading && open && inTime != null)) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            decoration: BoxDecoration(
              color: isDark
                  ? SmartHrTheme.darkSubtleSurface
                  : (open
                      ? const Color(0xFFECFDF5)
                      : fromToday
                          ? const Color(0xFFEFF6FF)
                          : const Color(0xFFF8FAFC)),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: isDark
                    ? SmartHrTheme.darkBorder
                    : (open
                        ? const Color(0xFFA7F3D0)
                        : fromToday
                            ? const Color(0xFFBFDBFE)
                            : const Color(0xFFE2E8F0)),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (open)
                  const SmartHrLivePulse(color: Color(0xFF008F43), size: 7)
                else
                  Icon(
                    fromToday ? Icons.verified_rounded : Icons.radio_button_unchecked_rounded,
                    size: 14,
                    color: fromToday ? const Color(0xFF0756B8) : const Color(0xFF64748B),
                  ),
                const SizedBox(width: 6),
                Text(
                  open
                      ? 'Status: On duty'
                      : (fromToday ? 'Status: Shift completed' : 'Status: Not punched in'),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: open
                        ? const Color(0xFF007A3D)
                        : fromToday
                            ? (isDark ? const Color(0xFF93C5FD) : const Color(0xFF0756B8))
                            : SmartHrTheme.mutedInk(context),
                  ),
                ),
              ],
            ),
          ),
          if (fromToday || open) ...[
            const SizedBox(height: 4),
            Text('In: ${timeOf(session?['clock_in'])}   •   Out: ${outTime == null ? '--:--' : timeOf(outTime)}',
              style: const TextStyle(fontSize: 12)),
          ],
        ],
        if (message != null) Padding(padding: const EdgeInsets.only(top: 8),
          child: Text(message!, style: TextStyle(fontSize: 12,
            color: isError ? theme.colorScheme.error : const Color(0xFF007A3D),
            fontWeight: isError ? FontWeight.normal : FontWeight.w600))),
      ]),
    );
  }
}
