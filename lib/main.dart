import 'smarthr_shift_resolver.dart';
import 'helpdesk_page.dart';
import 'announcements_events_page.dart';
import 'hr_letters_page.dart';
import 'profile_avatar.dart';
import 'smarthr_error_messages.dart';
import 'dashboard_punch_card.dart';
import 'smarthr_notification_page.dart';
import 'attendance_management_page.dart';
import 'admin_manual_correction_page.dart';
import 'employee_profile_page.dart';
import 'audit_logs_page.dart';
import 'smarthr_theme.dart';
import 'hr_daily_attendance_details_page.dart';
import 'hr_reports_hub_page.dart';
import 'hr_approval_inbox_page.dart';
import 'organization_page.dart';
import 'payroll_page.dart';
import 'holidays_page.dart';
import 'attendance_corrections_page.dart';
import 'timesheets_page.dart';
import 'overtime_page.dart';
import 'leave_page.dart';
import 'shifts_page.dart';
import 'admin_users_page.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'attendance_page.dart';
import 'smarthr_push.dart';
import 'employees_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const url = String.fromEnvironment('SUPABASE_URL');
  const key = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
  runApp(SmartHrStartup(url: url, keyValue: key));
}

class SmartHrStartup extends StatefulWidget {
  const SmartHrStartup({super.key, required this.url, required this.keyValue});
  final String url;
  final String keyValue;
  @override
  State<SmartHrStartup> createState() => _SmartHrStartupState();
}

class _SmartHrStartupState extends State<SmartHrStartup> {
  late Future<void> _startup;
  bool get _configured => widget.url.startsWith('https://') &&
      widget.keyValue.isNotEmpty && !widget.keyValue.startsWith('sb_secret_');
  @override
  void initState() {
    super.initState();
    _startup = _initialize();
  }
  Future<void> _initialize() async {
    if (!_configured) throw StateError('Missing public configuration');
    await Future.wait<void>([
      Supabase.initialize(url: widget.url, publishableKey: widget.keyValue).then<void>((_) {}),
      Future<void>.delayed(const Duration(milliseconds: 1600)),
    ]);
    SmartHrPush.start(); // push notifications; never blocks start-up
  }
  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: _startup,
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.done && !snapshot.hasError) {
        return const SmartHrApp();
      }
      final failed = snapshot.hasError;
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData.light(),
        home: Scaffold(
          backgroundColor: Colors.white,
          body: SafeArea(child: Stack(children: [
            Center(child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0.0, end: 1.0),
                  duration: const Duration(milliseconds: 1100),
                  curve: Curves.easeOutCubic,
                  builder: (context, value, child) => Opacity(
                    opacity: value,
                    child: Transform.scale(scale: .85 + .15 * value, child: child)),
                  child: Image.asset('assets/images/smarthr_logo.png',
                    width: 250, fit: BoxFit.contain),
                ),
                const SizedBox(height: 30),
                if (failed) ...[
                  Text(_configured ? 'Unable to start SmartHr. Please check your connection.' :
                    'SmartHr setup is incomplete. Please contact your administrator.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Color(0xFF475569), fontSize: 14)),
                  if (_configured) TextButton(onPressed: () => setState(() {
                    _startup = _initialize();
                  }), child: const Text('Retry')),
                ] else ...[
                  const SizedBox(width: 100, child: LinearProgressIndicator(
                    minHeight: 3, color: Color(0xFF1688E8),
                    backgroundColor: Color(0xFFE5EFF9))),
                  const SizedBox(height: 14),
                  const Text('Starting SmartHr', style: TextStyle(
                    color: Color(0xFF64748B), fontSize: 12)),
                ],
              ]),
            )),
            const Positioned(left: 0, right: 0, bottom: 24,
              child: Text('Developed by Adhithyan', textAlign: TextAlign.center,
                style: TextStyle(fontSize: 9, color: Color(0xFF64748B)))),
          ])),
        ),
      );
    },
  );
}

final _employeeTheme = ValueNotifier<bool>(false);

class SmartHrApp extends StatelessWidget {
  const SmartHrApp({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
      valueListenable: _employeeTheme,
      builder: (context, employee, _) => MaterialApp(
        title: 'SmartHr',
        debugShowCheckedModeBanner: false,
        theme: employee ? SmartHrTheme.employee : SmartHrTheme.light,
        builder: (context, child) => SmartHrWorkspaceBackground(employee: employee, child: child ?? const SizedBox.shrink()),
        home: StreamBuilder<AuthState>(
          stream: Supabase.instance.client.auth.onAuthStateChange,
          builder: (context, _) =>
              Supabase.instance.client.auth.currentUser == null
                  ? const LoginPage()
                  : const DashboardPage(),
        ),
      ));
}

class SmartHrCopyrightFooter extends StatelessWidget {
  const SmartHrCopyrightFooter({super.key, this.onDark = false});
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final year = DateTime.now().year;
    final mainColor = onDark ? const Color(0xFFDCE8F7) : const Color(0xFF64748B);
    final creditColor = onDark ? const Color(0xFF9DB4D0) : const Color(0xFF94A3B8);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('© $year SmartHr. All Rights Reserved.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 11, color: mainColor)),
        const SizedBox(height: 3),
        Text('Developed by Adhithyan',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 9, color: creditColor)),
      ]),
    );
  }
}

class SmartHrAuthShell extends StatelessWidget {
  const SmartHrAuthShell({super.key, required this.title, required this.subtitle, required this.children});
  final String title;
  final String subtitle;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFF081F43),
    body: Stack(children: [
      const Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
          colors: [Color(0xFF071A38), Color(0xFF124D9C), Color(0xFF087FC7)]),
      ))),
      Positioned(top: -160, right: -100, child: IgnorePointer(child: Container(
        width: 420, height: 420, decoration: BoxDecoration(shape: BoxShape.circle,
          border: Border.all(color: Colors.white12, width: 55)),
      ))),
      Positioned(bottom: -180, left: -120, child: IgnorePointer(child: Container(
        width: 480, height: 480, decoration: BoxDecoration(shape: BoxShape.circle,
          color: Colors.white.withValues(alpha: .06)),
      ))),
      SafeArea(child: Center(child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              padding: const EdgeInsets.fromLTRB(28, 30, 28, 22),
              decoration: BoxDecoration(color: Colors.white,
                borderRadius: BorderRadius.circular(28),
                boxShadow: const [BoxShadow(color: Color(0x55031838), blurRadius: 48, offset: Offset(0, 18))]),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Center(child: Image.asset('assets/images/smarthr_logo.png',
                  width: 210, height: 74, fit: BoxFit.contain,
                  semanticLabel: 'SmartHr Attendance & Payroll logo')),
                const SizedBox(height: 20),
                Center(child: Container(width: 38, height: 4, decoration: BoxDecoration(
                  color: const Color(0xFF1688E8), borderRadius: BorderRadius.circular(8)))),
                const SizedBox(height: 18),
                Text(title, textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 27, fontWeight: FontWeight.w800, color: Color(0xFF0A2754))),
                const SizedBox(height: 8),
                Text(subtitle, textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, color: Color(0xFF64748B))),
                const SizedBox(height: 26),
                ...children,
              ])),
            const SizedBox(height: 12),
            const SmartHrCopyrightFooter(onDark: true),
          ]))),
      )),
    ]),
  );
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final email = TextEditingController();
  final password = TextEditingController();
  bool busy = false;
  String? error;
  @override
  void dispose() {
    email.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> signIn() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await Supabase.instance.client.auth.signInWithPassword(
          email: email.text.trim(), password: password.text);
    } catch (e) {
      if (mounted) {
        setState(() =>
            error = e is AuthException ? smartHrErrorMessage(e) : 'Unable to sign in.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SmartHrAuthShell(
    title: 'Welcome back', subtitle: 'Sign in to your SmartHr workspace',
    children: [
      TextField(controller: email, keyboardType: TextInputType.emailAddress,
        textInputAction: TextInputAction.next,
        onSubmitted: (_) => FocusScope.of(context).nextFocus(),
        decoration: const InputDecoration(labelText: 'Work email', prefixIcon: Icon(Icons.mail_outline_rounded), border: OutlineInputBorder())),
      const SizedBox(height: 15),
      TextField(controller: password, obscureText: true,
        textInputAction: TextInputAction.done, onSubmitted: (_) { if (!busy) signIn(); },
        decoration: const InputDecoration(labelText: 'Password', prefixIcon: Icon(Icons.lock_outline_rounded), border: OutlineInputBorder())),
      if (error != null) Padding(padding: const EdgeInsets.only(top: 12),
        child: Text(error!, style: const TextStyle(color: Color(0xFFB42318)))),
      Align(alignment: Alignment.centerRight, child: TextButton(
        onPressed: busy ? null : () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ForgotPasswordPage())),
        child: const Text('Forgot password?'))),
      const SizedBox(height: 8),
      SizedBox(height: 48, child: FilledButton.icon(onPressed: busy ? null : signIn,
        icon: const Icon(Icons.login_rounded), label: Text(busy ? 'Signing in...' : 'Sign in'))),
      const SizedBox(height: 14),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        const Text('New employee?', style: TextStyle(color: Color(0xFF64748B))),
        TextButton(onPressed: busy ? null : () => Navigator.push(context,
          MaterialPageRoute(builder: (_) => const RegisterPage())), child: const Text('Create account')),
      ]),
    ],
  );
}

class RegisterPage extends StatefulWidget {
  const RegisterPage({super.key});
  @override
  State<RegisterPage> createState() => _RegisterPageState();
}

class _RegisterPageState extends State<RegisterPage> {
  final name = TextEditingController();
  final email = TextEditingController();
  final password = TextEditingController();
  final confirm = TextEditingController();
  bool busy = false;
  String? message;
  bool success = false;

  @override
  void dispose() {
    name.dispose(); email.dispose(); password.dispose(); confirm.dispose();
    super.dispose();
  }

  Future<void> register() async {
    final n = name.text.trim();
    final e = email.text.trim();
    if (n.isEmpty || !e.contains('@') || password.text.length < 8 ||
        password.text != confirm.text) {
      setState(() { success = false; message =
          'Enter your name, valid email, matching passwords (at least 8 characters).'; });
      return;
    }
    setState(() { busy = true; message = null; });
    try {
      final result = await Supabase.instance.client.auth.signUp(
        email: e, password: password.text,
        data: {'full_name': n},
      );
      if (result.user == null) throw const AuthException('Registration was not completed.');
      // Never grant a role or active status from the client.
      // Database trigger must create a pending employee profile.
      if (result.session != null) {
        await Supabase.instance.client.auth.signOut();
      }
      if (mounted) {
        setState(() {
        success = true;
        message = 'Registration submitted. Verify your email if requested, then wait for administrator approval.';
      });
      }
    } on AuthException catch (e) {
      if (mounted) setState(() { success = false; message = smartHrErrorMessage(e); });
    } catch (_) {
      if (mounted) setState(() { success = false; message = 'Unable to create your account. Please try again.'; });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SmartHrAuthShell(
    title: 'Create your account', subtitle: 'Register to join your organization',
    children: [
      TextField(controller: name, textInputAction: TextInputAction.next,
        onSubmitted: (_) => FocusScope.of(context).nextFocus(),
        decoration: const InputDecoration(labelText: 'Full name', prefixIcon: Icon(Icons.person_outline), border: OutlineInputBorder())),
      const SizedBox(height: 13),
      TextField(controller: email, keyboardType: TextInputType.emailAddress, textInputAction: TextInputAction.next,
        onSubmitted: (_) => FocusScope.of(context).nextFocus(),
        decoration: const InputDecoration(labelText: 'Work email', prefixIcon: Icon(Icons.mail_outline), border: OutlineInputBorder())),
      const SizedBox(height: 13),
      TextField(controller: password, obscureText: true, textInputAction: TextInputAction.next,
        onSubmitted: (_) => FocusScope.of(context).nextFocus(),
        decoration: const InputDecoration(labelText: 'Password (8+ characters)', prefixIcon: Icon(Icons.lock_outline), border: OutlineInputBorder())),
      const SizedBox(height: 13),
      TextField(controller: confirm, obscureText: true, textInputAction: TextInputAction.done,
        onSubmitted: (_) { if (!busy && !success) register(); },
        decoration: const InputDecoration(labelText: 'Confirm password', prefixIcon: Icon(Icons.verified_user_outlined), border: OutlineInputBorder())),
      if (message != null) Padding(padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(message!, style: TextStyle(color: success ? const Color(0xFF14803C) : Theme.of(context).colorScheme.error))),
      const SizedBox(height: 20),
      SizedBox(height: 48, child: FilledButton.icon(onPressed: busy || success ? null : register,
        icon: const Icon(Icons.person_add_alt_1_rounded),
        label: Text(busy ? 'Creating account...' : 'Create account'))),
      const SizedBox(height: 12),
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Already have an account? Sign in')),
    ],
  );
}

class ForgotPasswordPage extends StatefulWidget {
  const ForgotPasswordPage({super.key});
  @override
  State<ForgotPasswordPage> createState() => _ForgotPasswordPageState();
}

class _ForgotPasswordPageState extends State<ForgotPasswordPage> {
  final email = TextEditingController();
  bool busy = false;
  String? message;
  @override
  void dispose() { email.dispose(); super.dispose(); }

  Future<void> sendReset() async {
    if (!email.text.trim().contains('@')) {
      setState(() => message = 'Enter a valid email address.');
      return;
    }
    setState(() { busy = true; message = null; });
    try {
      await Supabase.instance.client.auth.resetPasswordForEmail(email.text.trim());
      if (mounted) {
        setState(() => message =
        'If this email is registered, a password reset email will be sent.');
      }
    } on AuthException catch (e) {
      if (mounted) setState(() => message = smartHrErrorMessage(e));
    } catch (_) {
      if (mounted) setState(() => message = 'Could not send reset email. Try again.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SmartHrAuthShell(
    title: 'Reset your password', subtitle: 'Enter your work email to receive a reset link',
    children: [
      TextField(controller: email, keyboardType: TextInputType.emailAddress,
        textInputAction: TextInputAction.done, onSubmitted: (_) { if (!busy) sendReset(); },
        decoration: const InputDecoration(labelText: 'Work email', prefixIcon: Icon(Icons.mail_outline_rounded), border: OutlineInputBorder())),
      if (message != null) Padding(padding: const EdgeInsets.symmetric(vertical: 14), child: Text(message!)),
      const SizedBox(height: 20),
      SizedBox(height: 48, child: FilledButton.icon(onPressed: busy ? null : sendReset,
        icon: const Icon(Icons.send_rounded), label: Text(busy ? 'Sending...' : 'Send reset link'))),
      const SizedBox(height: 12),
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Back to sign in')),
    ],
  );
}

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});
  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  Map<String, dynamic>? profile;
  String? failure;
  bool loading = true;
  bool statsLoading = false;
  String? statsError;
  int? activeEmployees;
  int? clockedInNow;
  int? pendingAccounts;
  int? punchedInToday;
  int? approvedLeaveToday;
  int? absentToday;
  int? scheduledToday;
  String? attendanceSummaryError;
  String selected = 'Dashboard';
  int photoRefresh = 0;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final user = Supabase.instance.client.auth.currentUser!;
      final row = await Supabase.instance.client.from('profiles')
          .select('full_name,role,status').eq('id', user.id).maybeSingle()
          .timeout(const Duration(seconds: 15));
      if (!mounted) return;
      _employeeTheme.value = row?['role'] == 'employee' && row?['status'] == 'active';
      setState(() { profile = row; failure = null; loading = false; photoRefresh++; });
      if (row?['status'] == 'active') await loadStats();
    } catch (e) {
      if (mounted) {
        setState(() {
        failure = smartHrErrorMessage(e);
        loading = false;
      });
      }
    }
  }

  Future<void> loadStats() async {
    final role = profile?['role']?.toString() ?? '';
    if (!mounted || statsLoading || (role != 'super_admin' && role != 'hr')) return;
    setState(() { statsLoading = true; statsError = null; });
    try {
      final client = Supabase.instance.client;
      final employees = await client.from('profiles')
          .select('id').eq('status', 'active').count(CountOption.exact);
      // Open sessions count represents currently punched-in sessions,
      // not unique people present or today's attendance total.
      final openSessions = await client.from('attendance_sessions')
          .select('id').isFilter('clock_out', null).count(CountOption.exact);
      int? pending;
      if (role == 'super_admin') {
        final approvals = await client.from('profiles')
            .select('id').eq('status', 'pending').count(CountOption.exact);
        pending = approvals.count;
      }
      int? todayPunches;
      int? todayLeaves;
      String? summaryError;
      // Use local calendar-day boundaries converted to UTC for timestamptz.
      final now = DateTime.now();
      final dayStart = DateTime(now.year, now.month, now.day);
      final dayEnd = dayStart.add(const Duration(days: 1));
      final today = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final punchedIds = <String>{};
      final leaveIds = <String>{};
      try {
        for (var offset = 0; ; offset += 500) {
          final batch = await client.from('attendance_sessions')
              .select('user_id')
              .gte('clock_in', dayStart.toUtc().toIso8601String())
              .lt('clock_in', dayEnd.toUtc().toIso8601String())
              .order('clock_in').order('id')
              .range(offset, offset + 499);
          for (final r in batch) {
            if (r['user_id'] != null) punchedIds.add(r['user_id'].toString());
          }
          if (batch.length < 500) break;
        }
        todayPunches = punchedIds.length;
      } catch (_) {
        summaryError = 'Unable to load today’s attendance.';
      }
      try {
        for (var offset = 0; ; offset += 500) {
          final batch = await client.from('leave_requests')
              .select('employee_id')
              .eq('status', 'approved')
              .lte('start_date', today)
              .gte('end_date', today)
              .order('employee_id')
              .range(offset, offset + 499);
          for (final r in batch) {
            if (r['employee_id'] != null) leaveIds.add(r['employee_id'].toString());
          }
          if (batch.length < 500) break;
        }
        todayLeaves = leaveIds.length;
      } catch (_) {
        summaryError = '${summaryError ?? ''} Unable to load approved leave.'.trim();
      }
      int? absentCount;
      int? scheduledCount;
      // Only assess employees with an explicitly assigned shift whose end has passed.
      // Do not classify unassigned staff or shifts still in progress as absent.
      try {
        final shifts = <Map<String, dynamic>>[];
        for (var offset = 0; ; offset += 500) {
          final batch = await client.from('shift_assignments')
              .select('employee_id,work_date,shift_templates(start_time,end_time,grace_minutes)')
              .eq('work_date', today)
              .order('employee_id').range(offset, offset + 499);
          shifts.addAll(List<Map<String, dynamic>>.from(batch));
          if (batch.length < 500) break;
        }
        // Recurring shifts count as assigned shifts on the dashboard as well.
        final dashboardToday = DateTime.now();
        await smarthrFillRecurringShifts(client, shifts, from: dashboardToday, to: dashboardToday);
        final weeklyOff = <String, Set<int>>{};
        for (var offset = 0; ; offset += 500) {
          final batch = await client.from('employee_weekly_off')
              .select('employee_id,weekdays')
              .order('employee_id').range(offset, offset + 499);
          for (final r in batch) {
            weeklyOff[r['employee_id'].toString()] =
              (r['weekdays'] as List? ?? []).whereType<num>().map((v) => v.toInt()).toSet();
          }
          if (batch.length < 500) break;
        }
        final branchByEmployee = <String, String?>{};
        for (var offset = 0; ; offset += 500) {
          final batch = await client.from('employee_records')
              .select('user_id,branch_id').order('user_id').range(offset, offset + 499);
          for (final r in batch) {
            branchByEmployee[r['user_id'].toString()] = r['branch_id']?.toString();
          }
          if (batch.length < 500) break;
        }
        final holidayRows = await client.from('holidays')
            .select('branch_id,is_optional').eq('holiday_date', today);
        final mandatoryHolidays = holidayRows.where((h) => h['is_optional'] != true).toList();
        // Reuse this refresh's complete attendance and leave results.
        // Never calculate absence from a partially failed query.
        if (todayPunches == null || todayLeaves == null) {
          throw StateError('Attendance summary unavailable');
        }
        final leaveSet = leaveIds;
        final punchSet = punchedIds;
        final activeSet = <String>{};
        for (var offset = 0; ; offset += 500) {
          final batch = await client.from('profiles').select('id')
              .eq('status', 'active').order('id').range(offset, offset + 499);
          for (final r in batch) { activeSet.add(r['id'].toString()); }
          if (batch.length < 500) break;
        }
        var eligible = 0;
        var absent = 0;
        for (final shift in shifts) {
          final id = shift['employee_id']?.toString();
          if (id == null || !activeSet.contains(id)) continue;
          if (weeklyOff[id]?.contains(now.weekday) ?? false) continue;
          if (leaveSet.contains(id)) continue;
          final branch = branchByEmployee[id];
          if (mandatoryHolidays.any((h) =>
              h['branch_id'] == null ||
              (branch != null && h['branch_id'].toString() == branch))) {
            continue;
          }
          final template = shift['shift_templates'];
          if (template is! Map) continue;
          final startParts = template['start_time']?.toString().split(':') ?? [];
          final endParts = template['end_time']?.toString().split(':') ?? [];
          if (startParts.length < 2 || endParts.length < 2) continue;
          final sh = int.tryParse(startParts[0]); final sm = int.tryParse(startParts[1]);
          final eh = int.tryParse(endParts[0]); final em = int.tryParse(endParts[1]);
          if (sh == null || sm == null || eh == null || em == null ||
              sh > 23 || eh > 23 || sm > 59 || em > 59) {
            continue;
          }
          final startAt = DateTime(now.year, now.month, now.day, sh, sm);
          // Absent = shift already started (plus its grace time) and no punch today.
          final graceMinutes = int.tryParse('${template['grace_minutes']}') ?? 0;
          if (now.isBefore(startAt.add(Duration(minutes: graceMinutes)))) continue;
          eligible++;
          if (!punchSet.contains(id)) absent++;
        }
        scheduledCount = eligible;
        absentCount = absent;
      } catch (_) {
        summaryError = '${summaryError ?? ''} Unable to load shift attendance.'.trim();
      }
      if (mounted) {
        setState(() {
        punchedInToday = todayPunches;
        approvedLeaveToday = todayLeaves;
        absentToday = absentCount;
        scheduledToday = scheduledCount;
        attendanceSummaryError = summaryError;
        activeEmployees = employees.count;
        clockedInNow = openSessions.count;
        pendingAccounts = pending;
      });
      }
    } catch (_) {
      if (mounted) setState(() { statsError = 'Unable to load some dashboard details. Please refresh.'; });
    } finally {
      if (mounted) setState(() { statsLoading = false; });
    }
  }

  IconData moduleIcon(String m) => {
    'User Approvals': Icons.admin_panel_settings_outlined,
    'Employees': Icons.groups_outlined,
    'Helpdesk': Icons.support_agent,
    'Announcements & Events': Icons.campaign_outlined,
    'HR Letters': Icons.description_outlined,
    'My HR Letters': Icons.description_outlined,
    'Organization': Icons.apartment_outlined,
    'Attendance Management': Icons.fingerprint,
    'Attendance': Icons.fingerprint,
    'Corrections': Icons.edit_calendar_outlined,
    'Manual Punch Out': Icons.edit_note_outlined,
    'Leave': Icons.event_available_outlined,
    'OT': Icons.more_time_outlined,
    'Timesheets': Icons.schedule_outlined,
    'Holidays': Icons.celebration_outlined,
    'Payroll': Icons.payments_outlined,
    'Payslips': Icons.receipt_long_outlined,
    'Shifts': Icons.calendar_month_outlined,
    'Reports': Icons.analytics_outlined,
    'Team': Icons.group_work_outlined,
    'Profile': Icons.person_outline,
    'Audit Logs': Icons.history_outlined,
  }[m] ?? Icons.dashboard_outlined;

  String moduleSubtitle(String m) => {
    'User Approvals': 'Approve accounts and manage roles',
    'Employees': 'Employee records and status',
    'Organization': 'Branches, departments and designations',
    'Attendance Management': 'Punches, corrections and HR adjustments',
    'Attendance': 'Clock in/out and attendance history',
    'Corrections': 'Attendance correction requests',
    'Manual Punch Out': 'HR correction for missed punch-out',
    'Leave': 'Leave requests and approvals',
    'OT': 'OT requests',
    'Timesheets': 'Project work hours',
    'Holidays': 'Company holiday calendar',
    'Payroll': 'Salary processing',
    'Payslips': 'Monthly salary records',
    'Shifts': 'Shift templates and assignments',
    'Audit Logs': 'Review administrator activity history',
    'Announcements & Events': 'Company announcements and upcoming events',
  }[m] ?? 'Available from your workspace';

  void openModule(String m, String role) {
    if (m == 'Announcements & Events') { Navigator.push(context, MaterialPageRoute(builder: (_) => AnnouncementsEventsPage(admin: role == 'hr' || role == 'super_admin'))); return; }
    if (m == 'Helpdesk') { Navigator.push(context, MaterialPageRoute(builder: (_) => HelpdeskPage(admin: role == 'hr' || role == 'super_admin'))); return; }
    if (m == 'HR Letters' || m == 'My HR Letters') {
      Navigator.push(context, MaterialPageRoute(builder: (_) => HrLettersPage(admin: role == 'hr' || role == 'super_admin'))); return;
    }
    if (m == 'Attendance Management') {
      Navigator.push(context, MaterialPageRoute(
        builder: (_) => AttendanceManagementPage(role: role)));
      return;
    }
    if (m == 'Profile') {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const EmployeeProfilePage())).then((_) { if (mounted) setState(() => photoRefresh++); });
      return;
    }
    if (m == 'Manual Punch Out' && (role == 'super_admin' || role == 'hr')) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const AdminManualCorrectionPage()));
      return;
    }
    if (m == 'Audit Logs' && role == 'super_admin') {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const AuditLogsPage()));
      return;
    }
    if (m == 'Reports' && (role == 'super_admin' || role == 'hr')) {
      Navigator.push(context, MaterialPageRoute(
        builder: (_) => const HrReportsHubPage()));
      return;
    }
    final action = m == 'Organization' && (role == 'super_admin' || role == 'hr')
                                  ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => const OrganizationPage()))
                                  : m == 'User Approvals' &&
                                      role == 'super_admin'
                                  ? () => Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                          builder: (_) =>
                                              const AdminUsersPage()))
                                  : m == 'Corrections'
                                      ? () => Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                              builder: (_) => AttendanceCorrectionsPage(
                                                  canReview:
                                                      role == 'super_admin' ||
                                                          role == 'hr')))
                                      : m == 'Attendance'
                                          ? () => Navigator.push(
                                              context,
                                              MaterialPageRoute(
                                                  builder: (_) =>
                                                      const AttendancePage()))
                                          : m == 'Leave'
                                              ? () => Navigator.push(
                                                  context, MaterialPageRoute(builder: (_) => LeavePage(canReview: role == 'super_admin' || role == 'hr')))
                                              : m == 'OT'
                                                  ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => OvertimePage(canReview: role == 'super_admin' || role == 'hr')))
                                                  : m == 'Timesheets'
                                                      ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => const TimesheetsPage()))
                                                      : m == 'Holidays'
                                                          ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => HolidaysPage(canManage: role == 'super_admin' || role == 'hr')))
                                                          : m == 'Shifts'
                                                              ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => ShiftsPage(canManage: role == 'super_admin' || role == 'hr')))
                                                              : m == 'Payroll' || m == 'Payslips'
                                      ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => PayrollPage(admin: m == 'Payroll', canDistributeSalary: role == 'super_admin')))
                                  : m == 'Employees' && (role == 'super_admin' || role == 'hr')
                                                                  ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => const EmployeesPage()))
                                                                  : null;
    if (action != null) {
      action();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$m is not available for this role yet.')),
      );
    }
  }

  Widget statCard(String label, String value, IconData icon, Color color) {
    final end = Color.lerp(color, const Color(0xFF071C3A), .19)!;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 480),
      curve: Curves.easeOutCubic,
      builder: (context, progress, child) => Opacity(
        opacity: progress,
        child: Transform.translate(offset: Offset(0, 10 * (1 - progress)), child: child),
      ),
      child: Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        gradient: LinearGradient(
          begin: Alignment.topLeft, end: Alignment.bottomRight,
          colors: [color, end],
        ),
        boxShadow: [BoxShadow(
          color: color.withValues(alpha: .18),
          blurRadius: 14, offset: const Offset(0, 6),
        )],
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Row(children: [
        Container(
          width: 32, height: 32,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: .18),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: Colors.white, size: 18),
        ),
        const SizedBox(width: 8),
        Expanded(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(label, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 11,
                fontWeight: FontWeight.w600)),
            const SizedBox(height: 3),
            Text(value, style: const TextStyle(color: Colors.white,
              fontSize: 21, fontWeight: FontWeight.w800)),
          ],
        )),
      ]),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final role = profile?['role']?.toString() ?? 'unknown';
    final active = profile?['status'] == 'active';
    final admin = role == 'super_admin';
    final hr = role == 'hr';
    final manager = role == 'manager';
    final modules = admin
        ? ['User Approvals','Employees','Organization','Attendance Management',
           'Leave','OT','Timesheets','Holidays','Payroll','Shifts','Reports','Audit Logs','HR Letters','Helpdesk','Announcements & Events']
        : hr
            ? ['Employees','Organization','Attendance Management','Leave',
               'OT','Timesheets','Holidays','Payroll','Reports','HR Letters','Helpdesk','Announcements & Events']
            : manager
                ? ['Team','Attendance Management','Leave','OT',
                   'Timesheets','Holidays','Reports','Announcements & Events']
                : ['Attendance Management','Leave','OT','Timesheets',
                   'Holidays','Payslips','Profile','My HR Letters','Helpdesk','Announcements & Events'];

    Widget moduleTile(String m) {
      final palette = <Color>[
        const Color(0xFF16A34A), const Color(0xFF2563EB),
        const Color(0xFF7C3AED), const Color(0xFFF59E0B),
        const Color(0xFF0891B2), const Color(0xFFE11D48),
      ];
      final color = palette[modules.indexOf(m) % palette.length];
      return Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => openModule(m, role),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Container(
                width: 50, height: 50,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: .13),
                  borderRadius: BorderRadius.circular(17),
                ),
                child: Icon(moduleIcon(m), color: color, size: 25),
              ),
              const SizedBox(height: 8),
              Text(m, maxLines: 2, overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
            ]),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Image.asset('assets/images/smarthr_logo_light.png', width: 168, height: 44, fit: BoxFit.contain),
        actions: [
          if (active)
            SmartHrNotificationBell(admin: admin || hr),
          if (active && (admin || hr))
            IconButton(
              tooltip: 'Approval Center',
              icon: Badge(
                backgroundColor: const Color(0xFFF59E0B),
                isLabelVisible: admin && (pendingAccounts ?? 0) > 0,
                label: Text('${pendingAccounts ?? 0}'),
                child: const Icon(Icons.fact_check_outlined),
              ),
              onPressed: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const HrApprovalInboxPage())),
            ),
          IconButton(tooltip: 'Refresh dashboard', onPressed: loading ? null : () {
            load();
          }, icon: const Icon(Icons.refresh)),
          IconButton(tooltip: 'Sign out',
            onPressed: () async { _employeeTheme.value = false; await Supabase.instance.client.auth.signOut(); },
            icon: const Icon(Icons.logout)),
        ],
      ),
      drawer: MediaQuery.sizeOf(context).width < 850 && active
          ? Drawer(child: SafeArea(child: ListView(children: [
              Container(
                margin: const EdgeInsets.all(12),
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  gradient: const LinearGradient(colors: [Color(0xFF06356C), Color(0xFF096CC9)]),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)), child: Image.asset('assets/images/smarthr_logo.png', width: 174, height: 58, fit: BoxFit.contain)),
                  const SizedBox(height: 12),
                  Text('${profile?['full_name'] ?? 'Team'}', maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                  Text(role.replaceAll('_', ' ').toUpperCase(),
                    style: const TextStyle(color: Color(0xFFD9E8FF), fontSize: 11)),
                ]),
              ),
              ListTile(leading: const Icon(Icons.dashboard_rounded),
                title: const Text('Dashboard', style: TextStyle(fontWeight: FontWeight.w700)),
                selected: true,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                onTap: () => Navigator.pop(context)),
              const Padding(padding: EdgeInsets.fromLTRB(18, 16, 12, 6),
                child: Text('WORKSPACE', style: TextStyle(fontSize: 11,
                  letterSpacing: 1.2, fontWeight: FontWeight.w800,
                  color: Color(0xFF64748B)))),
              ...modules.map((m) => ListTile(leading: Icon(moduleIcon(m), size: 21),
                dense: true,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                title: Text(m), onTap: () {
                  Navigator.pop(context);
                  openModule(m, role);
                })),
              const Divider(height: 28),
              const SmartHrCopyrightFooter(),
            ])))
          : null,
      body: loading
        ? const Center(child: CircularProgressIndicator())
        : failure != null
          ? Center(child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.wifi_off_outlined, size: 42),
                const SizedBox(height: 12),
                SelectableText(failure!, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () {
                    setState(() { loading = true; failure = null; });
                    load();
                  },
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry'),
                ),
              ]),
            ))
          : !active
            ? const Center(child: Text('Account pending administrator approval'))
            : LayoutBuilder(builder: (context, outer) {
                final wide = outer.maxWidth >= 850;
                final sidebarWidth = wide ? 230.0 : 0.0;
                final available = outer.maxWidth - sidebarWidth;
                final columns = available >= 960 ? 4 : available >= 580 ? 3 : 2;
                return Row(children: [
                  if (wide) SizedBox(width: sidebarWidth, child: Material(
                    color: const Color(0xFF071E3E),
                    child: ListView(padding: const EdgeInsets.all(12), children: [
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(20),
                          gradient: const LinearGradient(colors: [Color(0xFF06356C), Color(0xFF096CC9)]),
                        ),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)), child: Image.asset('assets/images/smarthr_logo.png', width: 174, height: 58, fit: BoxFit.contain)),
                          const SizedBox(height: 10),
                          Text(role.replaceAll('_', ' ').toUpperCase(),
                            style: const TextStyle(color: Color(0xFFD9E8FF), fontSize: 11,
                              letterSpacing: .8, fontWeight: FontWeight.w600)),
                        ]),
                      ),
                      const SizedBox(height: 14),
                      ListTile(leading: const Icon(Icons.dashboard_rounded),
                        title: const Text('Dashboard', style: TextStyle(fontWeight: FontWeight.w700, color: Colors.white)),
                        iconColor: Colors.white,
                        selected: true, selectedTileColor: const Color(0xFF1264C0),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        onTap: () {}),
                      const Padding(padding: EdgeInsets.fromLTRB(12, 18, 12, 8),
                        child: Text('WORKSPACE', style: TextStyle(color: Color(0xFFB2C8E4),
                          fontSize: 11, letterSpacing: 1.1, fontWeight: FontWeight.w800))),
                      ...modules.map((m) => ListTile(
                        dense: true, leading: Icon(moduleIcon(m), size: 20),
                        title: Text(m), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        iconColor: const Color(0xFF8CCBFF), textColor: Colors.white, onTap: () => openModule(m, role))),
                      const SizedBox(height: 20),
                      const Divider(color: Color(0xFF284466)),
                      const SmartHrCopyrightFooter(onDark: true),
                    ]),
                  )),
                  Expanded(child: ListView(padding: const EdgeInsets.all(18), children: [
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(28),
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF07346C), Color(0xFF0758B8), Color(0xFF1594E5)],
                        ),
                        boxShadow: const [BoxShadow(color: Color(0x25284B9B), blurRadius: 22, offset: Offset(0, 10))],
                      ),
                      child: Row(children: [
                        Expanded(child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('WELCOME BACK  •  ${DateTime.now().day}/${DateTime.now().month}/${DateTime.now().year}',
                              style: const TextStyle(color: Color(0xFFC7DCFF), fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: .7)),
                            const SizedBox(height: 12),
                            Text('${profile?['full_name'] ?? 'Team'}',
                              maxLines: 2, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontSize: 27, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 8),
                            Text(role.replaceAll('_', ' ').toUpperCase(),
                              style: const TextStyle(color: Color(0xFFE0EDFF), fontSize: 12, fontWeight: FontWeight.w600)),
                            const SizedBox(height: 14),
                            const Text('Your people, attendance and payroll workspace',
                              style: TextStyle(color: Color(0xFFE3ECFF), fontSize: 12)),
                          ],
                        )),
                        const SizedBox(width: 12),
                        GestureDetector(
                          onTap: () => openModule('Profile', role),
                          child: ProfileAvatar(userId: Supabase.instance.client.auth.currentUser?.id ?? '', size: available > 500 ? 84 : 54, light: true, refresh: photoRefresh),
                        ),
                      ]),
                    ),
                    const SizedBox(height: 14),
                    const DashboardPunchCard(),
                    const SizedBox(height: 20),
                    if (admin || hr) Row(children: [
                      const Icon(Icons.dashboard_customize_rounded, color: Color(0xFF0756B8), size: 23),
                      const SizedBox(width: 10),
                      Expanded(child: Text('Organization overview',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
                      Text('LIVE', style: TextStyle(color: Color(0xFF0B906B),
                        fontSize: 11, fontWeight: FontWeight.w800)),
                    ]),
                    const SizedBox(height: 8),
                    if (admin || hr) ...[
                      if (statsLoading) const LinearProgressIndicator(),
                      if (statsError != null) Text(statsError!,
                        style: TextStyle(color: Theme.of(context).colorScheme.error)),
                      if (attendanceSummaryError != null)
                        Text(attendanceSummaryError!,
                          style: TextStyle(color: Theme.of(context).colorScheme.error)),
                      LayoutBuilder(builder: (context, size) {
                        final cols = size.maxWidth >= 1050 ? 4 : (size.maxWidth >= 650 ? 3 : (size.maxWidth >= 360 ? 2 : 1));
                        return GridView.count(
                          crossAxisCount: cols,
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          crossAxisSpacing: 12, mainAxisSpacing: 12,
                          childAspectRatio: cols == 1 ? 5.5 : (cols == 2 ? 2.45 : (cols == 3 ? 2.15 : 1.95)),
                          children: [
                            statCard('Active employees', activeEmployees?.toString() ?? '—',
                              Icons.groups_rounded, const Color(0xFF1265C8)),
                            statCard('Punched in today', punchedInToday?.toString() ?? '—',
                              Icons.how_to_reg_rounded, const Color(0xFF059C5D)),
                            statCard('On approved leave', approvedLeaveToday?.toString() ?? '—',
                              Icons.event_available_rounded, const Color(0xFF8138D5)),
                            statCard('Absent (no punch)', absentToday?.toString() ?? '—',
                              Icons.person_off_rounded, const Color(0xFFDD315C)),
                            statCard('Open punch sessions', clockedInNow?.toString() ?? '—',
                              Icons.timer_outlined, const Color(0xFF008F9A)),
                            statCard('Pending approvals',
                              admin ? (pendingAccounts?.toString() ?? '—') : 'Admin only',
                              Icons.pending_actions_rounded, const Color(0xFFE18A07)),
                          ],
                        );
                      }),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          icon: const Icon(Icons.list_alt_outlined),
                          label: const Text('Employee-wise attendance details'),
                          onPressed: () => Navigator.push(context,
                            MaterialPageRoute(builder: (_) =>
                              const HrDailyAttendanceDetailsPage())),
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: Text(
                          'Counts are live. Punched in today is not verified Present status. '
                          'Absent counts employees whose shift has started (after grace time) without a punch, excluding '
                          'approved leave, weekly offs and mandatory holidays.',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                      const SizedBox(height: 20),
                      LayoutBuilder(builder: (context, panel) {
                        final narrow = panel.maxWidth < 660;
                        final chart = _CorporateOverviewPanel(
                          title: 'Attendance snapshot',
                          subtitle: 'Live operational counts • today',
                          items: [
                            _CorporateMetric('Punched in', punchedInToday, const Color(0xFF0BA85D)),
                            _CorporateMetric('On leave', approvedLeaveToday, const Color(0xFF8242D7)),
                            _CorporateMetric('Absent', absentToday, const Color(0xFFE54758)),
                          ],
                        );
                        final actions = _CorporateQuickActions(onOpen: (module) => openModule(module, role),
                          modules: modules);
                        return narrow
                            ? Column(children: [chart, const SizedBox(height: 14), actions])
                            : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Expanded(flex: 3, child: chart), const SizedBox(width: 14),
                                Expanded(flex: 2, child: actions),
                              ]);
                      }),
                      const SizedBox(height: 18),
                      LayoutBuilder(builder: (context, bounds) {
                        final approvals = _CorporateActionPanel(
                          title: 'Pending approvals',
                          icon: Icons.fact_check_outlined,
                          accent: const Color(0xFF0B63C7),
                          caption: admin
                              ? 'Employee registrations awaiting review'
                              : 'Review leave and OT requests',
                          count: admin ? pendingAccounts : null,
                          actionLabel: admin ? 'Open user approvals' : 'Open leave requests',
                          onPressed: () => openModule(
                            admin ? 'User Approvals' : 'Leave', role),
                        );
                        final notifications = _CorporateActionPanel(
                          title: 'Notifications',
                          icon: Icons.notifications_active_outlined,
                          accent: const Color(0xFF8741CF),
                          caption: 'Your latest HR and attendance updates',
                          count: null,
                          actionLabel: 'View my notifications',
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) =>
                              const SmartHrNotificationPage()),
                          ),
                        );
                        if (bounds.maxWidth < 700) {
                          return Column(children: [
                            approvals, const SizedBox(height: 12), notifications,
                          ]);
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: approvals),
                            const SizedBox(width: 14),
                            Expanded(child: notifications),
                          ],
                        );
                      }),
                      const SizedBox(height: 18),
                      _CorporateShiftPanel(
                        openShifts: () => openModule('Shifts', role),
                        openAttendance: () => openModule('Attendance Management', role),
                        punchedIn: punchedInToday,
                        openSessions: clockedInNow,
                        absentAfterShift: absentToday,
                      ),
                      const SizedBox(height: 20),
                    ],
                    Text('Quick Access', style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold)),
                    const SizedBox(height: 5),
                    const Text('Choose a workspace module to continue.'),
                    const SizedBox(height: 12),
                    GridView.builder(
                      shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
                      itemCount: modules.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns, crossAxisSpacing: 10, mainAxisSpacing: 10,
                        mainAxisExtent: 112),
                      itemBuilder: (context, index) => moduleTile(modules[index]),
                    ),
                  ])),
                ]);
              }),
    );
  }
}


class _CorporateMetric {
  final String label;
  final int? value;
  final Color color;
  const _CorporateMetric(this.label, this.value, this.color);
}

class _CorporateOverviewPanel extends StatelessWidget {
  final String title;
  final String subtitle;
  final List<_CorporateMetric> items;
  const _CorporateOverviewPanel({required this.title, required this.subtitle, required this.items});

  @override
  Widget build(BuildContext context) {
    final total = items.fold<int>(0, (sum, item) => sum + (item.value ?? 0));
    final hasUnknown = items.any((item) => item.value == null);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white, borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE1EAF6)),
        boxShadow: const [BoxShadow(color: Color(0x100E3269),
          blurRadius: 18, offset: Offset(0, 7))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.donut_large_rounded, color: Color(0xFF0756B8)),
          const SizedBox(width: 9),
          Expanded(child: Text(title,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
        ]),
        const SizedBox(height: 4),
        Text(subtitle, style: const TextStyle(fontSize: 12, color: Color(0xFF657891))),
        const SizedBox(height: 18),
        LayoutBuilder(builder: (context, size) {
          final narrow = size.maxWidth < 410;
          final donut = SizedBox(
            width: 166, height: 166,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 720),
              curve: Curves.easeOutCubic,
              builder: (context, progress, _) => Stack(
                alignment: Alignment.center,
                children: [
                  CustomPaint(
                    size: const Size.square(166),
                    painter: _CorporateDonutPainter(items, progress),
                  ),
                  Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(hasUnknown ? '—' : '$total',
                      style: const TextStyle(fontSize: 27,
                        fontWeight: FontWeight.w800, color: Color(0xFF10294B))),
                    const Text('Recorded', style: TextStyle(
                      fontSize: 11, color: Color(0xFF657891))),
                  ]),
                ],
              ),
            ),
          );
          final legend = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: items.map((item) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(children: [
                Container(width: 11, height: 11, decoration: BoxDecoration(
                  color: item.color, borderRadius: BorderRadius.circular(3))),
                const SizedBox(width: 9),
                Expanded(child: Text(item.label,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
                const SizedBox(width: 8),
                Text(item.value?.toString() ?? '—',
                  style: const TextStyle(fontWeight: FontWeight.w800)),
              ]),
            )).toList(),
          );
          return narrow
            ? Column(children: [Center(child: donut), const SizedBox(height: 12), legend])
            : Row(children: [
                donut, const SizedBox(width: 22), Expanded(child: legend),
              ]);
        }),
        const SizedBox(height: 14),
        const Text('Live snapshot only. Categories may overlap; this is not a weekly trend or unique employee total.',
          style: TextStyle(fontSize: 11, color: Color(0xFF718096))),
      ]),
    );
  }
}

class _CorporateDonutPainter extends CustomPainter {
  final List<_CorporateMetric> items;
  final double progress;
  const _CorporateDonutPainter(this.items, this.progress);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(12, 12, size.width - 24, size.height - 24);
    final background = Paint()
      ..color = const Color(0xFFEAF0F8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 19;
    canvas.drawArc(rect, 0, 2 * 3.141592653589793, false, background);
    final total = items.fold<int>(0, (sum, item) => sum + (item.value ?? 0));
    if (total == 0) return;
    var angle = -3.141592653589793 / 2;
    for (final item in items) {
      final value = item.value ?? 0;
      if (value <= 0) continue;
      final sweep = value / total * 2 * 3.141592653589793 * progress;
      final paint = Paint()
        ..color = item.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 19
        ..strokeCap = StrokeCap.butt;
      canvas.drawArc(rect, angle, sweep, false, paint);
      angle += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _CorporateDonutPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.items != items;
}

class _CorporateQuickActions extends StatelessWidget {
  final void Function(String) onOpen;
  final List<String> modules;
  const _CorporateQuickActions({required this.onOpen, required this.modules});

  @override
  Widget build(BuildContext context) {
    final entries = <(String, IconData, Color)>[
      ('Attendance Management', Icons.location_on_outlined, const Color(0xFF078A55)),
      ('Leave', Icons.event_available_outlined, const Color(0xFF1268CF)),
      ('OT', Icons.more_time_rounded, const Color(0xFF7844C7)),
      ('Payroll', Icons.account_balance_wallet_outlined, const Color(0xFFBF7213)),
    ].where((entry) => modules.contains(entry.$1)).toList();
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE1EAF6)),
        boxShadow: const [BoxShadow(color: Color(0x100E3269), blurRadius: 18, offset: Offset(0, 7))]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Row(children: [Icon(Icons.bolt_rounded, color: Color(0xFF0756B8)),
          SizedBox(width: 9), Text('Quick actions', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800))]),
        const SizedBox(height: 18),
        if (entries.isEmpty) const Text('No quick actions for this role'),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: entries.length,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2, crossAxisSpacing: 10, mainAxisSpacing: 10,
            mainAxisExtent: 106),
          itemBuilder: (context, index) {
            final entry = entries[index];
            return Material(
              color: entry.$3.withValues(alpha: .10),
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => onOpen(entry.$1),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(entry.$2, color: entry.$3, size: 29),
                    const SizedBox(height: 9),
                    Text(entry.$1, textAlign: TextAlign.center,
                      maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: entry.$3, fontSize: 12,
                        fontWeight: FontWeight.w800)),
                  ]),
                ),
              ),
            );
          },
        ),
      ]),
    );
  }
}


/// Role-aware corporate dashboard panel; uses only values already loaded
/// by the existing dashboard. No additional Supabase queries are introduced.
class _CorporateActionPanel extends StatelessWidget {
  final String title;
  final IconData icon;
  final Color accent;
  final String caption;
  final int? count;
  final String actionLabel;
  final VoidCallback onPressed;
  const _CorporateActionPanel({
    required this.title, required this.icon, required this.accent,
    required this.caption, required this.count, required this.actionLabel,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 195),
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: const Color(0xFFE1EAF6)),
      boxShadow: const [BoxShadow(
        color: Color(0x100E3269), blurRadius: 18, offset: Offset(0, 7))],
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Container(
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: .10),
            borderRadius: BorderRadius.circular(12)),
          child: Icon(icon, color: accent, size: 23)),
        const SizedBox(width: 12),
        Expanded(child: Text(title, style: const TextStyle(
          fontSize: 17, fontWeight: FontWeight.w800))),
        if (count != null) Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: .10),
            borderRadius: BorderRadius.circular(20)),
          child: Text('$count', style: TextStyle(
            color: accent, fontWeight: FontWeight.w800))),
      ]),
      const SizedBox(height: 16),
      Text(caption, style: const TextStyle(
        fontSize: 13, color: Color(0xFF657891))),
      const SizedBox(height: 16),
      SizedBox(width: double.infinity, child: OutlinedButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.arrow_forward_rounded, size: 18),
        label: Text(actionLabel),
      )),
    ]),
  );
}


/// Live shift operations overview. This intentionally does not claim to show
/// an employee's assigned shift or a weekly trend: those require dedicated
/// permission-aware queries. Existing navigation and attendance rules remain.
class _CorporateShiftPanel extends StatelessWidget {
  final VoidCallback openShifts;
  final VoidCallback openAttendance;
  final int? punchedIn;
  final int? openSessions;
  final int? absentAfterShift;

  const _CorporateShiftPanel({
    required this.openShifts,
    required this.openAttendance,
    required this.punchedIn,
    required this.openSessions,
    required this.absentAfterShift,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: const Color(0xFF082B59),
      borderRadius: BorderRadius.circular(20),
      boxShadow: const [BoxShadow(color: Color(0x220B3169),
        blurRadius: 18, offset: Offset(0, 8))],
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Row(children: [
        Icon(Icons.schedule_rounded, color: Color(0xFF78D7FF), size: 25),
        SizedBox(width: 10),
        Expanded(child: Text('Today’s shift operations',
          style: TextStyle(color: Colors.white, fontSize: 18,
            fontWeight: FontWeight.w800))),
      ]),
      const SizedBox(height: 6),
      const Text('Live attendance overview · assigned shift details are available in Shifts',
        style: TextStyle(color: Color(0xFFB9D1EE), fontSize: 12)),
      const SizedBox(height: 16),
      LayoutBuilder(builder: (context, box) {
        final narrow = box.maxWidth < 550;
        final metrics = [
          ('Punched in today', punchedIn, Icons.how_to_reg_rounded,
            const Color(0xFF46E5B2)),
          ('Currently clocked in', openSessions, Icons.timer_outlined,
            const Color(0xFF80C9FF)),
          ('Absent (no punch)', absentAfterShift, Icons.person_off_outlined,
            const Color(0xFFFFB46B)),
        ];
        return Wrap(
          spacing: 10, runSpacing: 10,
          children: metrics.map((item) => SizedBox(
            width: narrow ? box.maxWidth : (box.maxWidth - 20) / 3,
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: .09),
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: Colors.white.withValues(alpha: .12)),
              ),
              child: Row(children: [
                Icon(item.$3, color: item.$4, size: 23),
                const SizedBox(width: 10),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.$1, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Color(0xFFCBDEF5), fontSize: 11)),
                    const SizedBox(height: 3),
                    Text(item.$2?.toString() ?? '—',
                      style: const TextStyle(color: Colors.white, fontSize: 22,
                        fontWeight: FontWeight.w800)),
                  ])),
              ]),
            ),
          )).toList(),
        );
      }),
      const SizedBox(height: 15),
      Wrap(spacing: 10, runSpacing: 6, children: [
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.white,
            side: const BorderSide(color: Color(0xFF85B6E9))),
          onPressed: openShifts,
          icon: const Icon(Icons.calendar_month_outlined),
          label: const Text('Manage shifts')),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.white,
            side: const BorderSide(color: Color(0xFF85B6E9))),
          onPressed: openAttendance,
          icon: const Icon(Icons.fact_check_outlined),
          label: const Text('Attendance details')),
      ]),
    ]),
  );
}
