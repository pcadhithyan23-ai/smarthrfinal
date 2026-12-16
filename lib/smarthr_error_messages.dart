/// Friendly, non-technical messages for app users.
/// Do not show raw exception strings, service names, URLs or identifiers.
String smartHrErrorMessage(Object? error) {
  final raw = (error ?? '').toString().toLowerCase();
  // Give HR an actionable explanation without exposing internal UUIDs or SQL.
  if (raw.contains('employee id not assigned') || raw.contains('assign an employee id')) {
    return 'An employee has no admin-assigned Employee ID. Assign it in Employees, then retry the export.';
  }
  if (raw.contains('duplicate admin-assigned employee id') || raw.contains('duplicate employee id')) {
    return 'Two employees have the same Employee ID. Assign unique IDs before exporting.';
  }
  if (raw.contains('employee id changed')) {
    return 'An Employee ID was changed. Refresh the report and try exporting again.';
  }
  if (raw.contains('no payroll entries') || raw.contains('no attendance') || raw.contains('no records to export')) {
    return 'There are no records available to export for the selected filters.';
  }
  if (raw.contains('column ') && raw.contains(' does not exist')) {
    return 'A required database field is missing. Ask your administrator to check the database migrations.';
  }
  if (raw.contains('gps accuracy') || raw.contains('location accuracy') || raw.contains('accuracy too low') || raw.contains('accuracy too poor')) {
    return 'GPS accuracy is low. Move outdoors or near an open area, enable precise location and try again.';
  }
  if (raw.contains('location services') || raw.contains('locationservicedisabled')) {
    return 'Turn on your phone location (GPS) and try again.';
  }
  if (raw.contains('gps permission') || raw.contains('location permission') || raw.contains('permissiondeniedexception')) {
    return 'Allow precise location in SmartHr app settings and try again.';
  }
  if (raw.contains('socketexception') || raw.contains('failed host lookup') ||
      raw.contains('network') || raw.contains('connection refused') ||
      raw.contains('clientexception') || raw.contains('xmlhttprequest') ||
      raw.contains('no internet') || raw.contains('connection reset') ||
      raw.contains('connection closed') || raw.contains('network is unreachable')) {
    return 'You appear to be offline. Check your internet connection and try again.';
  }
  if (raw.contains('timeout') || raw.contains('timed out') ||
      raw.contains('deadline exceeded')) {
    return 'This is taking longer than expected. Please try again.';
  }
  if (raw.contains('invalid login') || raw.contains('invalid credentials') ||
      raw.contains('invalid email or password')) {
    return 'Incorrect email or password. Please try again.';
  }
  if (raw.contains('email not confirmed')) {
    return 'Please verify your email address before signing in.';
  }
  if (raw.contains('complete and confirm payroll review')) {
    return 'Payroll review confirmation is required before approval. Please refresh and try again.';
  }
  if (raw.contains('salary calculation discrepancies')) {
    return 'Resolve salary calculation discrepancies in this draft payroll before approving.';
  }
  if (raw.contains('approved payroll is locked') || raw.contains('only draft payroll')) {
    return 'Only draft payroll runs can be modified or regenerated. Approved payroll is locked.';
  }
  if (raw.contains('salary structure not found')) {
    return 'Assign a monthly salary structure for this employee first before saving PF/ESI/Tax settings.';
  }
  if (raw.contains('hr access required')) {
    return 'HR or administrator access is required for this payroll action.';
  }
  if (raw.contains('confirmed payments exist') || raw.contains('paid extra payments reference')) {
    return 'This payroll run has confirmed or paid entries and cannot be regenerated.';
  }
  if (raw.contains('unauthorized') || raw.contains('forbidden') ||
      raw.contains('permission denied') || raw.contains('row-level security') ||
      raw.contains('403') || raw.contains('42501') || raw.contains('not allowed')) {
    return 'You do not have permission to complete this action. Please contact your HR administrator.';
  }
  if (raw.contains('session expired') || raw.contains('jwt expired') ||
      raw.contains('refresh token') || raw.contains('invalid jwt')) {
    return 'Your session has expired. Please sign in again.';
  }
  if (raw.contains('already exists') || raw.contains('duplicate key') ||
      raw.contains('23505')) {
    return 'This record already exists. Please review your details.';
  }
  if (raw.contains('storage') || raw.contains('upload') || raw.contains('file too large')) {
    return 'We could not complete the file action. Please check the file and try again.';
  }
  return 'Something went wrong. Please try again. If it continues, contact your HR administrator.';
}
