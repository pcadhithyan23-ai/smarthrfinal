import 'package:supabase_flutter/supabase_flutter.dart';

/// One shared definition of "which shift applies to this employee on this day".
///
/// Resolution order (identical for Attendance Report, Daily Attendance,
/// Exception Dashboard, Payroll readiness and the dashboard):
///   1. A date-specific row in `shift_assignments` wins for that date.
///   2. Otherwise the recurring shift in `employee_default_shifts` (and, when
///      the history table from migration PHASE110 exists, previous recurring
///      shifts) with the latest `effective_from` on or before that date.
///      A recurring shift has no expiry date; a newer assignment replaces the
///      older one only from its own effective date onward.
///   3. Weekly off and holidays are NOT given a shift row, so the caller can
///      report them as Weekly Off / Holiday instead of Absent.

String smarthrDateKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

int? smarthrClockMinutes(Object? value) {
  final parts = (value?.toString() ?? '').split(':');
  if (parts.length < 2) return null;
  final h = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  if (h == null || m == null) return null;
  return h * 60 + m;
}

/// True for 24-hour shifts where start and end clock times match (e.g. 09:00-09:00 next day).
bool smarthrIs24HourShift(Object? start, Object? end) {
  final a = smarthrClockMinutes(start);
  final b = smarthrClockMinutes(end);
  return a != null && b != null && a == b;
}

/// True for shifts that finish on the next calendar day (e.g. 22:00-06:00 or 24-hour 09:00-09:00).
bool smarthrIsOvernight(Object? start, Object? end) {
  final a = smarthrClockMinutes(start);
  final b = smarthrClockMinutes(end);
  return a != null && b != null && b <= a;
}

/// Display suffix for shift duration type (`' (24 hrs)'`, `' (overnight)'`, or `''`).
String smarthrShiftBadge(Object? start, Object? end) {
  if (smarthrIs24HourShift(start, end)) return ' (24 hrs)';
  if (smarthrIsOvernight(start, end)) return ' (overnight)';
  return '';
}

/// Local start of the shift that belongs to [day].
DateTime? smarthrShiftStart(DateTime day, Object? start) {
  final a = smarthrClockMinutes(start);
  if (a == null) return null;
  return DateTime(day.year, day.month, day.day, a ~/ 60, a % 60);
}

/// Local end of the shift that belongs to [day]; next day for overnight shifts.
DateTime? smarthrShiftEnd(DateTime day, Object? start, Object? end) {
  final b = smarthrClockMinutes(end);
  if (b == null) return null;
  final base = DateTime(day.year, day.month, day.day, b ~/ 60, b % 60);
  return smarthrIsOvernight(start, end) ? base.add(const Duration(days: 1)) : base;
}

class SmartHrScheduleContext {
  SmartHrScheduleContext(this.weeklyOff, this.holidays, this.employeeBranch);
  final Map<String, Set<int>> weeklyOff; // Monday=1 ... Sunday=7
  final Map<String, Set<String>> holidays; // branch id (or '*' for all) -> yyyy-mm-dd
  final Map<String, String?> employeeBranch;

  bool isWeeklyOff(String employeeId, DateTime day) =>
      weeklyOff[employeeId]?.contains(day.weekday) ?? false;

  bool isHoliday(String employeeId, DateTime day) {
    final key = smarthrDateKey(day);
    if (holidays['*']?.contains(key) ?? false) return true;
    final branch = employeeBranch[employeeId];
    return branch != null && (holidays[branch]?.contains(key) ?? false);
  }
}

Future<List<Map<String, dynamic>>> _smarthrAll(
  SupabaseClient db,
  String table,
  String columns, {
  String? orderBy,
  String? filterColumn,
  List<String>? filterIds,
}) async {
  if (filterColumn != null && filterIds != null && filterIds.isNotEmpty && filterIds.length <= 200) {
    final chunks = <List<String>>[];
    for (var start = 0; start < filterIds.length; start += 100) {
      chunks.add(filterIds.skip(start).take(100).toList());
    }
    final batches = await Future.wait<List<Map<String, dynamic>>>(
      chunks.map((chunk) async {
        final query = db.from(table).select(columns).inFilter(filterColumn, chunk);
        final batch = orderBy == null ? await query : await query.order(orderBy);
        return List<Map<String, dynamic>>.from(batch);
      }),
    );
    return [for (final batch in batches) ...batch];
  }
  final out = <Map<String, dynamic>>[];
  for (var offset = 0; ; offset += 500) {
    final query = db.from(table).select(columns);
    final batch = orderBy == null
        ? await query.range(offset, offset + 499)
        : await query.order(orderBy).range(offset, offset + 499);
    out.addAll(List<Map<String, dynamic>>.from(batch));
    if (batch.length < 500) break;
  }
  return out;
}

/// Adds the effective recurring shift as synthetic `shift_assignments`-shaped
/// rows (`employee_id`, `work_date`, `shift_id`, `shift_templates{...}`) to
/// [shifts] for every day in [from]..[to] that has no date-specific row and is
/// not a weekly off or holiday. Returns the weekly-off / holiday context so the
/// caller can label those days correctly.
Future<SmartHrScheduleContext> smarthrFillRecurringShifts(
  SupabaseClient db,
  List<Map<String, dynamic>> shifts, {
  required DateTime from,
  required DateTime to,
  Set<String>? employeeIds,
}) async {
  final scopedIds = employeeIds?.where((id) => id.isNotEmpty).toList();
  final historyFuture = _smarthrAll(
    db, 'employee_default_shift_history', 'employee_id,shift_id,effective_from',
    orderBy: 'employee_id', filterColumn: 'employee_id', filterIds: scopedIds,
  ).catchError((_) => <Map<String, dynamic>>[]);

  final results = await Future.wait<List<Map<String, dynamic>>>([
    _smarthrAll(db, 'employee_default_shifts', 'employee_id,shift_id,effective_from',
        orderBy: 'employee_id', filterColumn: 'employee_id', filterIds: scopedIds),
    _smarthrAll(db, 'shift_templates', 'id,name,start_time,end_time,grace_minutes'),
    _smarthrAll(db, 'employee_weekly_off', 'employee_id,weekdays',
        orderBy: 'employee_id', filterColumn: 'employee_id', filterIds: scopedIds),
    _smarthrAll(db, 'employee_records', 'user_id,branch_id',
        orderBy: 'user_id', filterColumn: 'user_id', filterIds: scopedIds),
    _smarthrAll(db, 'holidays', 'holiday_date,branch_id,is_optional', orderBy: 'holiday_date'),
    historyFuture,
  ]);
  final history = results[5];
  final templates = <String, Map<String, dynamic>>{
    for (final t in results[1]) t['id'].toString(): t,
  };
  final weeklyOff = <String, Set<int>>{
    for (final r in results[2])
      r['employee_id'].toString(): (r['weekdays'] as List? ?? const []).whereType<num>().map((n) => n.toInt()).toSet(),
  };
  final branches = <String, String?>{
    for (final r in results[3]) r['user_id'].toString(): r['branch_id']?.toString(),
  };
  final holidays = <String, Set<String>>{};
  for (final h in results[4]) {
    if (h['is_optional'] == true) continue;
    final key = (h['holiday_date']?.toString() ?? '');
    if (key.length < 10) continue;
    holidays.putIfAbsent(h['branch_id']?.toString() ?? '*', () => <String>{}).add(key.substring(0, 10));
  }
  final context = SmartHrScheduleContext(weeklyOff, holidays, branches);

  // Recurring assignments per employee, oldest first.
  // rank 0 = history row, rank 1 = current row: on the same effective date the
  // current assignment replaces the older one.
  final timeline = <String, List<({DateTime date, String shiftId, int rank})>>{};
  void addTimeline(List<Map<String, dynamic>> rows, int rank) {
    for (final r in rows) {
      final id = r['employee_id']?.toString();
      final shiftId = r['shift_id']?.toString();
      final effective = DateTime.tryParse('${r['effective_from']}');
      if (id == null || shiftId == null || effective == null) continue;
      if (employeeIds != null && !employeeIds.contains(id)) continue;
      timeline.putIfAbsent(id, () => []).add((date: DateTime(effective.year, effective.month, effective.day), shiftId: shiftId, rank: rank));
    }
  }
  addTimeline(history, 0);
  addTimeline(results[0], 1);
  for (final list in timeline.values) {
    list.sort((a, b) { final c = a.date.compareTo(b.date); return c != 0 ? c : a.rank.compareTo(b.rank); });
  }

  final explicit = <String>{
    for (final s in shifts)
      '${s['employee_id']}|${(s['work_date']?.toString() ?? '').padLeft(10).substring(0, 10).trim()}',
  };
  final first = DateTime(from.year, from.month, from.day);
  final last = DateTime(to.year, to.month, to.day);
  for (final entry in timeline.entries) {
    final id = entry.key;
    for (var day = first; !day.isAfter(last); day = DateTime(day.year, day.month, day.day + 1)) {
      final key = smarthrDateKey(day);
      if (explicit.contains('$id|$key')) continue;
      if (context.isWeeklyOff(id, day) || context.isHoliday(id, day)) continue;
      String? shiftId;
      for (final candidate in entry.value) {
        if (candidate.date.isAfter(day)) break;
        shiftId = candidate.shiftId;
      }
      final template = shiftId == null ? null : templates[shiftId];
      if (shiftId == null || template == null) continue;
      shifts.add(<String, dynamic>{
        'employee_id': id,
        'work_date': key,
        'shift_id': shiftId,
        'recurring': true,
        'shift_templates': <String, dynamic>{
          'name': template['name'],
          'start_time': template['start_time'],
          'end_time': template['end_time'],
          'grace_minutes': template['grace_minutes'],
        },
      });
    }
  }
  return context;
}
