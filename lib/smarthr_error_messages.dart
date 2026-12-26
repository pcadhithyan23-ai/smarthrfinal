const String kSmartHrDefaultErrorMessage =
    'Something went wrong. Please try again. If it continues, contact your HR administrator.';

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
  if (raw.contains('pgrst') ||
      raw.contains('could not find the function') ||
      raw.contains('functionexception') ||
      raw.contains('requested function was not found') ||
      (raw.contains('function ') && raw.contains(' does not exist')) ||
      raw.contains('42883')) {
    return 'This feature is temporarily unavailable. Please try again later or contact your HR administrator.';
  }
  if ((raw.contains('column ') && raw.contains(' does not exist')) ||
      (raw.contains('relation ') && raw.contains(' does not exist')) ||
      raw.contains('42p01') ||
      raw.contains('42703') ||
      raw.contains('postgrest') ||
      raw.contains('supabase')) {
    return 'Unable to complete this action right now. Please try again later or contact your HR administrator.';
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
    return 'This is taking longer than expected. Check your connection and try again.';
  }
  if (raw.contains('user_already_exists') ||
      raw.contains('user already registered') ||
      raw.contains('already been registered') ||
      raw.contains('email_exists') ||
      raw.contains('email address already registered') ||
      raw.contains('account with this email already exists') ||
      raw.contains('account already exists')) {
    return 'An account already exists with this email address. Please sign in instead, or use Forgot password to reset your password.';
  }
  if (raw.contains('signup_disabled') || raw.contains('signups not allowed')) {
    return 'Self-registration is currently disabled. Contact your HR administrator.';
  }
  if (raw.contains('invalid login') || raw.contains('invalid credentials') ||
      raw.contains('invalid_credentials') || raw.contains('invalid email or password')) {
    return 'Incorrect email or password. Please check your credentials and try again.';
  }
  if (raw.contains('email not confirmed') || raw.contains('email_not_confirmed')) {
    return 'Your email is not verified yet. Verify your email or contact your HR administrator.';
  }
  if (raw.contains('inactive account')) {
    return 'Your account is inactive or pending administrator approval. Contact your HR administrator.';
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
  if (raw.contains('future payroll not allowed')) {
    return 'Cannot generate or open payroll for a future month.';
  }
  if (raw.contains('payroll from that month is already approved')) {
    return 'Payroll from that effective date onward is already approved. Choose an effective date after the last approved month.';
  }
  if (raw.contains('draft already contains salary records') ||
      raw.contains('draft payroll already contains salary records')) {
    return 'A draft payroll already exists for this month. Review it or use Regenerate draft.';
  }
  if (raw.contains('extra payment can only be linked') ||
      raw.contains('already linked to payroll') ||
      raw.contains('only approved with salary')) {
    return 'Only approved "With salary" payments that are not yet linked can be linked to a draft payroll.';
  }
  if (raw.contains('draft payroll item for this employee')) {
    return 'No draft payroll entry exists for this employee in the selected month.';
  }
  if (raw.contains('salary structure not found')) {
    return 'Assign a monthly salary structure for this employee first before saving PF/ESI/Tax settings.';
  }
  if (raw.contains('invalid salary amounts')) {
    return 'Enter valid non-negative salary amounts within the allowed limit.';
  }
  if (raw.contains('invalid pf / esi settings') ||
      raw.contains('invalid employer esi settings') ||
      raw.contains('invalid tax settings')) {
    return 'Check PF, ESI, or Tax settings (percentages must be 0 to 100%).';
  }
  if (raw.contains('hr access required') || raw.contains('hr/admin')) {
    return 'HR or administrator access is required for this action.';
  }
  if (raw.contains('confirmed payments exist') || raw.contains('paid extra payments reference')) {
    return 'This payroll run has confirmed or paid entries and cannot be regenerated.';
  }
  if (raw.contains('code verifier') || raw.contains('otp_expired') ||
      raw.contains('token has expired') || raw.contains('expired or is invalid') ||
      raw.contains('link is invalid or has expired')) {
    return 'This reset code or link is invalid or already used/expired. Request a new reset code and enter only the latest code.';
  }
  if (raw.contains('overlapping leave request')) {
    return 'You already have a pending or approved leave request covering this date or session.';
  }
  if (raw.contains('half-day leave can only be requested for a single date')) {
    return 'Half-day leave can only be applied for a single day (start and end date must match).';
  }
  if (raw.contains('leave day fraction')) {
    return 'Select either Full day (1.0) or Half day (0.5).';
  }
  if (raw.contains('invalid date range')) {
    return 'Selected leave date range is invalid. Ensure end date is on or after start date.';
  }
  if (raw.contains('adjustment would make comp off balance negative')) {
    final bal = RegExp(r'current balance:\s*([0-9.]+)').firstMatch(raw);
    return bal != null
        ? 'Adjustment would make Comp Off balance negative (current balance: ${bal.group(1)} days).'
        : 'Adjustment would reduce Comp Off balance below zero.';
  }
  if (raw.contains('adjustment must be in 0.5-day increments')) {
    return 'Comp Off adjustment must be in 0.5-day steps (e.g. 0.5, 1.0, or -0.5).';
  }
  if (raw.contains('select 0.5 or 1.0 comp off day')) {
    return 'Select 0.5 or 1.0 Comp Off day before approving.';
  }
  if (raw.contains('insufficient comp off') || raw.contains('comp off balance')) {
    return 'Insufficient Comp Off balance for this request.';
  }
  if (raw.contains('invalid aadhaar')) {
    return 'Enter a valid 12-digit Aadhaar number.';
  }
  if (raw.contains('invalid pan')) {
    return 'Enter a valid PAN number (for example, ABCDE1234F).';
  }
  if (raw.contains('invalid ifsc')) {
    return 'Enter a valid 11-character bank IFSC code.';
  }
  if (raw.contains('bank account must contain 6 to 20 digits')) {
    return 'Bank account number must contain 6 to 20 digits.';
  }
  if (raw.contains('submitted fields are locked') ||
      raw.contains('profile already submitted') ||
      raw.contains('profile locked') ||
      raw.contains('field already submitted')) {
    return 'Submitted details are locked. Contact your HR administrator to request changes.';
  }
  if (raw.contains('valid phone, address and date of birth are required')) {
    return 'Valid phone number, address, and date of birth are required.';
  }
  if (raw.contains('unauthorized') || raw.contains('forbidden') ||
      raw.contains('permission denied') || raw.contains('row-level security') ||
      raw.contains('403') || raw.contains('42501') || raw.contains('not allowed')) {
    return 'You do not have permission to complete this action. Please contact your HR administrator.';
  }
  if (raw.contains('session expired') || raw.contains('jwt expired') ||
      raw.contains('refresh token') || raw.contains('invalid jwt') ||
      raw.contains('not authenticated') || raw.contains('authentication required') ||
      raw.contains('login required')) {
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
  if (raw.contains('email_address_invalid') ||
      raw.contains('unable to validate email') ||
      raw.contains('invalid email')) {
    return 'Please enter a valid work email address (for example, name@company.com).';
  }
  if (raw.contains('user_not_found') ||
      raw.contains('user not found') ||
      raw.contains('email not found')) {
    return 'No account found with this work email. Please check the spelling or contact your HR administrator.';
  }
  if (raw.contains('error sending recovery') ||
      raw.contains('error sending confirmation') ||
      raw.contains('error sending magic') ||
      raw.contains('error sending email') ||
      raw.contains('smtp') ||
      raw.contains('535 ') ||
      raw.contains('email template') ||
      raw.contains('mail template')) {
    return 'Unable to send email right now. Please check your email address and try again, or contact your HR administrator.';
  }
  if (raw.contains('unexpected_failure') ||
      raw.contains('statuscode: 500') ||
      raw.contains('statuscode: 502') ||
      raw.contains('statuscode: 503') ||
      raw.contains('statuscode: 504')) {
    return 'The server could not complete your request right now. Please try again later, or contact your HR administrator.';
  }
  if (raw.contains('authentication failed')) {
    return 'Authentication failed. Please check your details and try again.';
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
  if (raw.contains('reason must contain 3 to 1000 characters')) {
    return 'Please enter a reason of at least 3 characters.';
  }
  if (raw.contains('review note must be 5-500 characters')) {
    return 'Please enter an HR review note of 5 to 500 characters.';
  }
  if (raw.contains('employee already has an open attendance session') ||
      raw.contains('already clocked in') ||
      raw.contains('session already has a punch-out')) {
    return 'This employee already has an open or completed attendance session conflicting with this action.';
  }
  if (raw.contains('an attendance session already exists for this date')) {
    return 'An attendance session already exists for this date.';
  }
  if (raw.contains('requested times overlap') ||
      raw.contains('overlaps another session')) {
    return 'The requested punch times overlap an existing attendance session on this employee.';
  }
  if (raw.contains('valid punch-in and punch-out required')) {
    return 'Both valid punch-in and punch-out times (not in the future) are required.';
  }
  if (raw.contains('future attendance') || raw.contains('future punch times') ||
      raw.contains('no future times') || raw.contains('invalid or future punch-out')) {
    return 'Future dates or times cannot be submitted.';
  }
  if (raw.contains('corrected attendance cannot exceed 24 hours') ||
      raw.contains('invalid punch out time') ||
      raw.contains('punch-out must follow punch-in')) {
    return 'Punch-out must follow punch-in and cannot exceed 24 hours.';
  }
  if (raw.contains('punch time must match') || raw.contains('session must match') ||
      raw.contains('must match the selected')) {
    return 'Selected punch time or session does not match the chosen attendance date.';
  }
  if (raw.contains('no assigned shift for review date')) {
    return 'This employee has no assigned shift on the selected review date.';
  }
  if (raw.contains('choose another active colleague to swap shifts')) {
    return 'Select another active colleague to swap shifts with.';
  }
  if (raw.contains('target employee is not active')) {
    return 'The selected colleague is not active.';
  }
  if (raw.contains('choose today or an upcoming date within 90 days')) {
    return 'Choose today or an upcoming date within 90 days.';
  }
  if (raw.contains('already have a pending shift swap request')) {
    return 'You already have a pending shift swap request for this date.';
  }
  if (raw.contains('shifts module permission required')) {
    return 'Shifts module permission is required to approve or reject shift swaps.';
  }
  if (raw.contains('shift swap request unavailable or already reviewed')) {
    return 'This shift swap request was already reviewed or is unavailable.';
  }
  if (raw.contains('cannot review your own shift swap request')) {
    return 'You cannot review your own shift swap request.';
  }
  if (raw.contains('both employees must have an assigned shift on that date')) {
    return 'Both employees must have an assigned shift on that date before swapping.';
  }
  if (raw.contains('both employees already have the same shift')) {
    return 'Both employees already have the same shift assigned on that date.';
  }
  if (raw.contains('annual quota must be between 0 and 365')) {
    return 'Annual leave quota must be between 0 and 365 days.';
  }
  if (raw.contains('reason must contain 3 to 500 characters')) {
    return 'Please enter a reason between 3 and 500 characters.';
  }
  if (raw.contains('attendance session no longer exists') ||
      raw.contains('attendance session not found')) {
    return 'This attendance session was removed or updated. Refresh and try again.';
  }
  if (raw.contains('active employee not found') ||
      raw.contains('active employee required') ||
      raw.contains('employee unavailable') ||
      raw.contains('employee inactive') ||
      raw.contains('employee not found')) {
    return 'Selected active employee could not be found.';
  }
  if (raw.contains('cannot delete a shift that is assigned') ||
      raw.contains('shift is assigned') ||
      raw.contains('cannot delete shift')) {
    return 'This shift template is assigned to employees or schedules. Reassign them before deleting.';
  }
  if (raw.contains('invalid shift details')) {
    return 'Enter a valid shift name (2–80 characters) and grace period (0–240 minutes).';
  }
  if (raw.contains('latitude and longitude must both') ||
      raw.contains('latitude or longitude is outside') ||
      raw.contains('geofence radius must be greater than zero')) {
    return 'Configure valid branch latitude, longitude, and geofence radius (greater than 0).';
  }
  if (raw.contains('cannot review your own attendance correction')) {
    return 'You cannot approve or reject your own attendance correction request.';
  }
  if (raw.contains('cannot remove your own account')) {
    return 'You cannot deactivate your own account.';
  }
  if (raw.contains('super admin accounts cannot be removed')) {
    return 'Super Admin accounts cannot be deactivated using this action.';
  }
  if (raw.contains('while punch-out is missing')) {
    return 'This punch session is still open. Choose Correct Out Time or Correct Both Times.';
  }
  if (raw.contains('already pending for this')) {
    return 'A correction request is already pending for this date or session.';
  }
  if (raw.contains('request not available') ||
      raw.contains('request unavailable or already reviewed') ||
      raw.contains('only pending requests can be reviewed') ||
      raw.contains('letter unavailable or already processed') ||
      raw.contains('action not available') ||
      raw.contains('action not allowed')) {
    return 'This item was already updated or is no longer available. Refresh and try again.';
  }
  if (raw.contains('already exists') || raw.contains('duplicate key') ||
      raw.contains('23505')) {
    return 'This record already exists. Please review your details.';
  }
  if (raw.contains('storage') || raw.contains('upload') || raw.contains('file too large')) {
    return 'We could not complete the file action. Please check the file and try again.';
  }
  return kSmartHrDefaultErrorMessage;
}

/// Returns the specific mapped message for [error] when recognized, or falls
/// back to [fallback] instead of a generic catch-all message.
String smartHrErrorMessageOr(Object? error, String fallback) {
  final msg = smartHrErrorMessage(error);
  return msg == kSmartHrDefaultErrorMessage ? fallback : msg;
}
