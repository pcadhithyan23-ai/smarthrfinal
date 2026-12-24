import 'smarthr_error_messages.dart';
import 'smarthr_help_note.dart';
import 'smarthr_permissions.dart';
import 'smarthr_theme.dart';
import 'corporate_module_ui.dart';
import 'hr_approval_inbox_page.dart' deferred as approval_inbox;
import 'hr_payroll_formula_preview_page.dart' deferred as formula_preview;
import 'hr_payroll_audit_page.dart' deferred as payroll_audit;
import 'hr_payroll_readiness_page.dart' deferred as payroll_readiness;
import 'package:flutter/material.dart';
import 'hr_attendance_report_page.dart' deferred as att_report;
import 'hr_daily_attendance_report_page.dart' deferred as daily_att_report;
import 'hr_exception_dashboard_page.dart' deferred as exception_dash;
import 'admin_users_page.dart' deferred as admin_users;
import 'leave_page.dart' deferred as leave_page;
import 'overtime_page.dart' deferred as overtime_page;
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> _pushReportDeferred(
  BuildContext context,
  Future<void> Function() loadLib,
  Widget Function() builder, {
  VoidCallback? onAfter,
}) async {
  try {
    await loadLib();
    if (!context.mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => builder()));
    onAfter?.call();
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(smartHrErrorMessageOr(e, 'Unable to load report screen. Please try again.'))),
      );
    }
  }
}

class HrReportsHubPage extends StatelessWidget {
  const HrReportsHubPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('HR Reports')),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      SmartHrReveal(delayMs: 70, child: const SmartHrSectionHeader(title: 'Insights & Reports', subtitle: 'Attendance and payroll reports', icon: Icons.analytics_rounded)),
      const SizedBox(height: 18),
      const Text('Reports & analytics', style: TextStyle(
        fontSize: 21, fontWeight: FontWeight.w800, color: Color(0xFF10294B))),
      const SizedBox(height: 6),
      const SizedBox(height: 18),
      CorporateModuleGrid(children: [
        CorporateModuleTile(
          icon: Icons.today_outlined, title: 'Daily Attendance Report',
          description: 'Filter by status, branch, department and shift; export Excel, CSV or PDF',
          accent: const Color(0xFF0862E7),
          onTap: () => _pushReportDeferred(context, daily_att_report.loadLibrary, () => daily_att_report.HrDailyAttendanceReportPage())),
        CorporateModuleTile(
          icon: Icons.calculate_outlined, title: 'Payroll Formula Review',
          description: 'Read-only salary component comparison',
          accent: const Color(0xFF6744C7),
          onTap: () => _pushReportDeferred(context, formula_preview.loadLibrary, () => formula_preview.HrPayrollFormulaPreviewPage())),
        CorporateModuleTile(
          icon: Icons.rule_folder_outlined, title: 'Payroll Validation',
          description: 'Pre-approval checks for payroll runs',
          accent: const Color(0xFFD97706),
          onTap: () => _pushReportDeferred(context, payroll_audit.loadLibrary, () => payroll_audit.HrPayrollAuditPage())),
        CorporateModuleTile(
          icon: Icons.fact_check_outlined, title: 'Payroll Readiness',
          description: 'Attendance inputs and stored payroll checks',
          accent: const Color(0xFF0D9488),
          onTap: () => _pushReportDeferred(context, payroll_readiness.loadLibrary, () => payroll_readiness.HrPayrollReadinessPage())),
        CorporateModuleTile(
          icon: Icons.calendar_month_outlined, title: 'Monthly Attendance',
          description: 'Hours, late/early entries and CSV export',
          accent: const Color(0xFF2563EB),
          onTap: () => _pushReportDeferred(context, att_report.loadLibrary, () => att_report.HrAttendanceReportPage())),
        CorporateModuleTile(
          icon: Icons.warning_amber_rounded, title: 'Attendance Exceptions',
          description: 'Attendance alerts, reviews and exports',
          accent: const Color(0xFFDB2777),
          onTap: () => _pushReportDeferred(context, exception_dash.loadLibrary, () => exception_dash.HrExceptionDashboardPage())),
      ]),
    ]),
  );
}

class HrNotificationsPage extends StatefulWidget {
  final bool isSuperAdmin;
  final int? pendingApprovals;
  const HrNotificationsPage({super.key, required this.isSuperAdmin,
      required this.pendingApprovals});

  @override
  State<HrNotificationsPage> createState() => _HrNotificationsPageState();
}

class _HrNotificationsPageState extends State<HrNotificationsPage> {
  int? pendingLeave;
  int? pendingOvertime;
  bool loading = true;
  bool canLeave = false;
  bool canOvertime = false;
  bool canCompOff = false;
  String? loadError;

  @override
  void initState() { super.initState(); refresh(); }

  Future<void> refresh() async {
    setState(() { loading = true; loadError = null; });
    try {
      final db = Supabase.instance.client;
      final uid = db.auth.currentUser?.id;
      String role = '';
      List<String>? customModules;
      if (uid != null) {
        final actor = await db.from('profiles').select('role,status').eq('id', uid).maybeSingle();
        if (actor?['status']?.toString().toLowerCase() == 'active') {
          role = actor?['role']?.toString().toLowerCase() ?? '';
          customModules = role == 'super_admin' ? null : await fetchMyCustomModules(db);
        }
      }
      final results = await Future.wait([
        db.from('leave_requests').select('id').eq('status', 'pending').count(CountOption.exact),
        db.from('overtime_requests').select('id').eq('status', 'pending').count(CountOption.exact),
      ]);
      if (!mounted) return;
      setState(() {
        pendingLeave = results[0].count;
        pendingOvertime = results[1].count;
        canLeave = canManageModule(role, customModules, 'Leave');
        canOvertime = canManageModule(role, customModules, 'OT');
        canCompOff = canManageModule(role, customModules, 'Comp Off');
      });
    } catch (e) {
      if (mounted) {
        setState(() {
        loadError = smartHrErrorMessageOr(e, 'Unable to load request counts. Check your Supabase permissions.');
      });
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Notifications & Alerts'), actions: [
      IconButton(tooltip: 'Refresh notifications', icon: const Icon(Icons.refresh),
        onPressed: loading ? null : refresh),
    ]),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      const Text('Action Center',
        style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      const SmartHrHelpNote('Only requests you have permission to view are shown.'),
      if (loading) const LinearProgressIndicator(),
      if (loadError != null) Padding(padding: const EdgeInsets.all(8),
        child: Text(loadError!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
      const SizedBox(height: 12),
      if (widget.isSuperAdmin)
        Card(child: ListTile(
          leading: const Icon(Icons.person_add_alt_1_outlined),
          title: const Text('Employee account approvals'),
          subtitle: Text('Pending: ${widget.pendingApprovals?.toString() ?? 'Unavailable'}'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _pushReportDeferred(context, admin_users.loadLibrary, () => admin_users.AdminUsersPage()),
        )),
      Card(child: ListTile(
        leading: const Icon(Icons.inbox_outlined),
        title: const Text('Approval Center'),
        subtitle: const Text('Review pending leave and overtime in one place'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _pushReportDeferred(context, approval_inbox.loadLibrary, () => approval_inbox.HrApprovalInboxPage(), onAfter: refresh),
      )),
      if (canLeave)
        Card(child: ListTile(
          leading: const Icon(Icons.event_available_outlined),
          title: const Text('Leave requests'),
          subtitle: Text('Pending: ${pendingLeave?.toString() ?? 'Unavailable'}'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _pushReportDeferred(context, leave_page.loadLibrary, () => leave_page.LeavePage(canReview: canLeave, canManageCompOff: canCompOff), onAfter: refresh),
        )),
      if (canOvertime)
        Card(child: ListTile(
          leading: const Icon(Icons.more_time_outlined),
          title: const Text('Overtime requests'),
          subtitle: Text('Pending: ${pendingOvertime?.toString() ?? 'Unavailable'}'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _pushReportDeferred(context, overtime_page.loadLibrary, () => overtime_page.OvertimePage(canReview: canOvertime), onAfter: refresh),
        )),
      Card(child: ListTile(
        leading: const Icon(Icons.notification_important_outlined),
        title: const Text('Attendance exception alerts'),
        subtitle: const Text('View pending, overdue and high-volume exceptions'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _pushReportDeferred(context, exception_dash.loadLibrary, () => exception_dash.HrExceptionDashboardPage()),
      )),
    ]),
  );
}
