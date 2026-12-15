import 'package:supabase_flutter/supabase_flutter.dart';

/// UUIDs remain internal database foreign keys. The only public-facing employee
/// identifier is the code explicitly assigned by HR/admin in employee_records.
Future<Map<String, String>> loadAssignedEmployeeCodes(
  SupabaseClient db, Iterable<String> userIds,
) async {
  final ids = userIds.where((id) => id.isNotEmpty).toSet().toList();
  final codes = <String, String>{};
  for (var start = 0; start < ids.length; start += 100) {
    final batch = ids.skip(start).take(100).toList();
    final rows = await db.from('employee_records')
        .select('user_id,employee_code').inFilter('user_id', batch);
    for (final row in rows) {
      final code = row['employee_code']?.toString().trim() ?? '';
      if (code.isNotEmpty) codes[row['user_id'].toString()] = code;
    }
  }
  // A duplicated admin code would make an exported report ambiguous.
  final seenCodes = <String, String>{};
  for (final entry in codes.entries) {
    final normalized = entry.value.toUpperCase();
    final previousUser = seenCodes[normalized];
    if (previousUser != null && previousUser != entry.key) {
      throw StateError('Duplicate admin-assigned Employee ID: ${entry.value}. Resolve duplicates before exporting.');
    }
    seenCodes[normalized] = entry.key;
  }
  return codes;
}

/// Fail closed: never silently replace an unassigned ID with a UUID or number.
String requiredAssignedEmployeeCode(Map<String, String> codes, Object? userId) {
  final code = codes[userId?.toString()]?.trim() ?? '';
  if (code.isEmpty) {
    throw StateError('Employee ID not assigned by admin. Assign an Employee ID before exporting.');
  }
  return code;
}

String safeEmployeeCodeFilename(String code) =>
    code.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
