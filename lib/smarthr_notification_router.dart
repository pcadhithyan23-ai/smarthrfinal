import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'announcements_events_page.dart' deferred as announcements_page;
import 'attendance_corrections_page.dart' deferred as att_corr_page;
import 'helpdesk_page.dart' deferred as helpdesk_page;
import 'hr_letters_page.dart' deferred as hr_letters_page;
import 'leave_page.dart' deferred as leave_page;
import 'overtime_page.dart' deferred as overtime_page;
import 'payroll_page.dart' deferred as payroll_page;
import 'smarthr_error_messages.dart';
import 'smarthr_permissions.dart';
import 'smarthr_theme.dart';

/// Shared navigation helper for SmartHr inbox items and push notifications.
class SmartHrNotificationRouter {
  /// Callback registered by the root dashboard so attendance/punch alerts
  /// return directly to the Dashboard punch card and refresh its state.
  static VoidCallback? focusDashboard;
}

/// Navigates from a notification [rawEventType] to the matching SmartHr screen.
Future<void> openSmartHrNotificationTarget(
  BuildContext context,
  String rawEventType, {
  NavigatorState? navigator,
  bool? canLeave,
  bool? canOvertime,
  bool? canCompOff,
  bool? canShifts,
  bool? canAttendance,
  bool? canHrLetters,
  bool? canHelpdesk,
  bool? canAnnouncements,
  VoidCallback? onOpenDashboard,
}) async {
  final nav = navigator ?? Navigator.maybeOf(context);
  final event = rawEventType.trim().toLowerCase();
  if (event.isEmpty) return;

  final db = Supabase.instance.client;
  final uid = db.auth.currentUser?.id;
  if (uid == null) return;

  final needsRoleLookup = canLeave == null ||
      canOvertime == null ||
      canCompOff == null ||
      canShifts == null ||
      canAttendance == null ||
      canHrLetters == null ||
      canHelpdesk == null ||
      canAnnouncements == null;

  var resolvedLeave = canLeave ?? false;
  var resolvedOvertime = canOvertime ?? false;
  var resolvedCompOff = canCompOff ?? false;
  var resolvedShifts = canShifts ?? false;
  var resolvedAttendance = canAttendance ?? false;
  var resolvedHrLetters = canHrLetters ?? false;
  var resolvedHelpdesk = canHelpdesk ?? false;
  var resolvedAnnouncements = canAnnouncements ?? false;

  if (needsRoleLookup) {
    try {
      final results = await Future.wait<dynamic>([
        db.from('profiles').select('role,status').eq('id', uid).maybeSingle(),
        fetchMyCustomModules(db),
      ]);
      final profile = results[0] as Map<String, dynamic>?;
      final customModules = results[1] as List<String>?;
      final role = '${profile?['role'] ?? 'employee'}';
      final isActive = profile?['status'] == 'active';
      if (isActive) {
        resolvedLeave = canLeave ?? canManageModule(role, customModules, 'Leave');
        resolvedOvertime = canOvertime ?? canManageModule(role, customModules, 'OT');
        resolvedCompOff = canCompOff ?? canManageModule(role, customModules, 'Comp Off');
        resolvedShifts = canShifts ?? canManageModule(role, customModules, 'Shifts');
        resolvedAttendance =
            canAttendance ?? canManageModule(role, customModules, 'Attendance Management');
        resolvedHrLetters =
            canHrLetters ?? canManageModule(role, customModules, 'HR Letters');
        resolvedHelpdesk = canHelpdesk ?? canManageModule(role, customModules, 'Helpdesk');
        resolvedAnnouncements =
            canAnnouncements ?? canManageModule(role, customModules, 'Announcements & Events');
      }
    } catch (_) {}
    if (!context.mounted && !(nav?.mounted ?? false)) return;
  }

  // Missed punch-in/out & shift punch reminders bring the employee straight
  // back to the Dashboard punch card rather than opening Attendance Calendar.
  if (event == 'attendance_punch_in' ||
      event == 'attendance_punch_in_reminder' ||
      event == 'attendance_punch_out' ||
      event == 'attendance_punch_out_reminder') {
    (onOpenDashboard ?? SmartHrNotificationRouter.focusDashboard)?.call();
    nav?.popUntil((route) => route.isFirst);
    return;
  }

  Widget? page;
  try {
    if (event.startsWith('leave')) {
      await leave_page.loadLibrary();
      final reviewLeave = event == 'leave_submitted' && resolvedLeave;
      page = leave_page.LeavePage(
        canReview: reviewLeave,
        canManageCompOff: reviewLeave && resolvedCompOff,
        canReviewShifts: resolvedShifts,
      );
    } else if (event.startsWith('shift_swap')) {
      await leave_page.loadLibrary();
      page = leave_page.LeavePage(
        canReview: resolvedLeave,
        canManageCompOff: resolvedCompOff,
        canReviewShifts: resolvedShifts,
        initialShiftSwapTab: true,
      );
    } else if (event.startsWith('overtime')) {
      await overtime_page.loadLibrary();
      page = overtime_page.OvertimePage(
        canReview: event == 'overtime_submitted' && resolvedOvertime,
      );
    } else if (event == 'attendance_late_in' ||
        event == 'attendance_early_out' ||
        event.startsWith('correction')) {
      await att_corr_page.loadLibrary();
      page = att_corr_page.AttendanceCorrectionsPage(
        canReview: event == 'correction_submitted' && resolvedAttendance,
      );
    } else if (event.startsWith('attendance')) {
      (onOpenDashboard ?? SmartHrNotificationRouter.focusDashboard)?.call();
      nav?.popUntil((route) => route.isFirst);
      return;
    } else if (event.startsWith('hr_letter')) {
      await hr_letters_page.loadLibrary();
      page = hr_letters_page.HrLettersPage(admin: resolvedHrLetters);
    } else if (event.startsWith('helpdesk')) {
      await helpdesk_page.loadLibrary();
      page = helpdesk_page.HelpdeskPage(admin: resolvedHelpdesk);
    } else if (event.startsWith('payroll')) {
      await payroll_page.loadLibrary();
      page = payroll_page.PayrollPage(admin: false, canDistributeSalary: false);
    } else if (event == 'announcement' || event == 'company_event') {
      await announcements_page.loadLibrary();
      page = announcements_page.AnnouncementsEventsPage(admin: resolvedAnnouncements);
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          smartHrErrorSnackBar(
            smartHrErrorMessageOr(e, 'Unable to open screen. Check your connection and try again.'),
          ),
        );
    }
    return;
  }

  if (page == null || nav == null || !nav.mounted) return;
  await nav.push(MaterialPageRoute(builder: (_) => page!));
}
