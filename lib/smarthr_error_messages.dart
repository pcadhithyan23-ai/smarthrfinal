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
  if (raw.contains('code verifier') || raw.contains('otp_expired') ||
      raw.contains('token has expired') || raw.contains('expired or is invalid') ||
      raw.contains('link is invalid or has expired')) {
    return 'This reset code or link is invalid or already used/expired. Request a new reset code and enter only the latest code.';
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
  if (raw.contains('over_email_send_rate_limit') ||
      raw.contains('rate limit') ||
      raw.contains('only request this after') ||
      raw.contains('once every') ||
      raw.contains('too many requests') ||
      raw.contains('statuscode: 429')) {
    return 'Too many requests. Please wait 60 seconds and try again.';
  }
  if (raw.contains('error sending recovery') ||
      raw.contains('error sending confirmation') ||
      raw.contains('error sending magic') ||
      raw.contains('error sending email') ||
      raw.contains('unexpected_failure') ||
      raw.contains('statuscode: 500') ||
      raw.contains('statuscode: 502') ||
      raw.contains('statuscode: 503') ||
      raw.contains('statuscode: 504') ||
      raw.contains('smtp') ||
      raw.contains('535 ') ||
      raw.contains('authentication failed') ||
      raw.contains('email template') ||
      raw.contains('mail template')) {
    return 'Unable to send email. Verify Custom SMTP host, port, sender Gmail, 16-digit App Password (without spaces), and email template.';
  }
  if (raw.contains('email_address_invalid')) {
    return 'Enter a valid email address.';
  }
  if (raw.contains('different from the old password') || raw.contains('same_password')) {
    return 'Choose a new password that is different from your current password.';
  }
  if (raw.contains('weak_password') || raw.contains('password should be at least')) {
    return 'Password is too weak. Use at least 8 characters with letters and numbers.';
  }
  if (raw.contains('reason must contain at least 10 characters') ||
      raw.contains('reason must have at least 10 characters') ||
      raw.contains('reason must be 10 to 1000 characters')) {
    return 'Please enter a reason of at least 10 characters.';
  }
  if (raw.contains('review note must be 5-500 characters')) {
    return 'Please enter an HR review note of 5 to 500 characters.';
  }
  if (raw.contains('employee already has an open attendance session') ||
      raw.contains('already clocked in')) {
    return 'Employee already has an unclosed attendance session. Close the open session first.';
  }
  if (raw.contains('requested times overlap') || raw.contains('overlaps another session')) {
    return 'The requested punch times overlap an existing attendance session on this employee.';
  }
  if (raw.contains('valid punch-in and punch-out required')) {
    return 'Both valid punch-in and punch-out times (not in the future) are required.';
  }
  if (raw.contains('future attendance') || raw.contains('no future times')) {
    return 'Future dates or times cannot be submitted for attendance correction.';
  }
  if (raw.contains('corrected attendance cannot exceed 24 hours') ||
      raw.contains('invalid punch out time')) {
    return 'Punch-out must follow punch-in and cannot exceed 24 hours.';
  }
  if (raw.contains('punch time must match') || raw.contains('session must match') ||
      raw.contains('must match the selected')) {
    return 'Selected punch time or session does not match the chosen attendance date.';
  }
  if (raw.contains('active employee not found')) {
    return 'Only active employees can have attendance adjusted.';
  }
  if (raw.contains('cannot delete a shift that is assigned') ||
      raw.contains('shift is assigned') ||
      raw.contains('cannot delete shift')) {
    return 'This shift template is assigned to employees or schedules. Reassign them before deleting.';
  }
  if (raw.contains('cannot review your own attendance correction')) {
    return 'You cannot approve or reject your own attendance correction request.';
  }
  if (raw.contains('while punch-out is missing')) {
    return 'This punch session is still open. Choose Correct Out Time or Correct Both Times.';
  }
  if (raw.contains('already pending for this')) {
    return 'A correction request is already pending for this date or session.';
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
