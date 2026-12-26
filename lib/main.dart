import 'dart:async';
import 'dart:convert';
import 'smarthr_shift_resolver.dart';
import 'smarthr_permissions.dart';
import 'helpdesk_page.dart' deferred as helpdesk_page;
import 'announcements_events_page.dart' deferred as announcements_page;
import 'hr_letters_page.dart' deferred as hr_letters_page;
import 'profile_avatar.dart';
import 'smarthr_error_messages.dart';
import 'dashboard_punch_card.dart';
import 'smarthr_notification_bell.dart';
import 'smarthr_notification_page.dart' deferred as notif_page;
import 'smarthr_notification_router.dart';
import 'attendance_management_page.dart' deferred as attendance_mgmt_page;
import 'admin_manual_correction_page.dart' deferred as manual_corr_page;
import 'employee_profile_page.dart' deferred as profile_page;
import 'audit_logs_page.dart' deferred as audit_logs_page;
import 'smarthr_dialog_utils.dart';
import 'smarthr_theme.dart';
import 'smarthr_app_lock.dart';
import 'smarthr_live_tags.dart';
import 'smarthr_charts.dart';
import 'custom_email_page.dart';
import 'scheduled_reports_page.dart';
import 'smarthr_new_tag.dart';
import 'smarthr_celebration.dart';
import 'smarthr_announcement_popup.dart';
import 'hr_daily_attendance_details_page.dart' deferred as daily_att_details_page;
import 'hr_daily_attendance_report_page.dart' deferred as daily_att_report_page;
import 'hr_reports_hub_page.dart' deferred as hr_reports_hub_page;
import 'hr_approval_inbox_page.dart' deferred as hr_approval_inbox_page;
import 'organization_page.dart' deferred as organization_page;
import 'payroll_page.dart' deferred as payroll_page;
import 'holidays_page.dart' deferred as holidays_page;
import 'attendance_corrections_page.dart' deferred as att_corr_page;
import 'timesheets_page.dart' deferred as timesheets_page;
import 'overtime_page.dart' deferred as overtime_page;
import 'hr_comp_off_balance_overview_page.dart' deferred as comp_off_overview_page;
import 'leave_page.dart' deferred as leave_page;
import 'shifts_page.dart' deferred as shifts_page;
import 'admin_users_page.dart' deferred as admin_users_page;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'attendance_page.dart' deferred as attendance_page;
import 'smarthr_push.dart' deferred as push;
import 'smarthr_sound.dart';
import 'employees_page.dart' deferred as employees_page;

final GlobalKey<ScaffoldMessengerState> _smarthrMessengerKey =
    GlobalKey<ScaffoldMessengerState>();
final GlobalKey<NavigatorState> _smarthrNavigatorKey =
    GlobalKey<NavigatorState>();
final ValueNotifier<bool> _passwordRecoveryMode = ValueNotifier<bool>(false);
String? _initialAuthLinkError;
StreamSubscription<AuthState>? _recoverySub;

const String _kPendingRecoveryPref = 'smarthr_pending_recovery_at';

Future<void> _setPendingRecovery(bool active) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    if (active) {
      await prefs.setInt(
        _kPendingRecoveryPref,
        DateTime.now().millisecondsSinceEpoch,
      );
    } else {
      await prefs.remove(_kPendingRecoveryPref);
    }
  } catch (_) {}
}

Future<bool> _hasFreshPendingRecovery() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final ts = prefs.getInt(_kPendingRecoveryPref);
    if (ts == null) return false;
    final ageMs = DateTime.now().millisecondsSinceEpoch - ts;
    return ageMs >= 0 && ageMs <= const Duration(minutes: 60).inMilliseconds;
  } catch (_) {
    return false;
  }
}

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
  static bool _isSecretSupabaseKey(String key) {
    if (key.startsWith('sb_secret_')) return true;
    final parts = key.split('.');
    if (parts.length != 3) return false;
    try {
      final normalized = base64Url.normalize(parts[1]);
      final payload = jsonDecode(utf8.decode(base64Url.decode(normalized)));
      return payload is Map && payload['role'] == 'service_role';
    } catch (_) {
      return false;
    }
  }
  bool get _configured => widget.url.startsWith('https://') &&
      widget.keyValue.isNotEmpty && !_isSecretSupabaseKey(widget.keyValue);
  @override
  void initState() {
    super.initState();
    _startup = _initialize();
  }
  Future<void> _initialize() async {
    if (!_configured) throw StateError('Missing public configuration');
    SmartHrSound.warmUp();

    var hadRecoveryFlag = false;
    if (kIsWeb) {
      try {
        final qp = Uri.base.queryParameters;
        final frag = Uri.base.fragment.contains('=')
            ? Uri.splitQueryString(Uri.base.fragment.replaceFirst(RegExp(r'^/?\??'), ''))
            : const <String, String>{};
        final err = qp['error_description'] ?? frag['error_description'] ?? qp['error'] ?? frag['error'];
        if (err != null && err.trim().isNotEmpty) {
          _initialAuthLinkError = smartHrErrorMessage('${qp['error_code'] ?? frag['error_code'] ?? ''} $err');
        }
        final type = qp['type'] ?? frag['type'];
        if (type == 'recovery') {
          hadRecoveryFlag = true;
        }
      } catch (_) {}
    }

    final pendingRecoveryBeforeInit = await _hasFreshPendingRecovery();

    if (kIsWeb) {
      try {
        final qp = Uri.base.queryParameters;
        final frag = Uri.base.fragment.contains('=')
            ? Uri.splitQueryString(Uri.base.fragment.replaceFirst(RegExp(r'^/?\??'), ''))
            : const <String, String>{};
        final err = qp['error_description'] ?? frag['error_description'] ?? qp['error'] ?? frag['error'];
        final type = qp['type'] ?? frag['type'];
        final hasAuthError = err != null && err.trim().isNotEmpty;
        if (type == 'recovery' || (!hasAuthError && qp.containsKey('code') && pendingRecoveryBeforeInit)) {
          hadRecoveryFlag = true;
        }
      } catch (_) {}
    }

    await Future.wait<void>([
      Supabase.initialize(url: widget.url, publishableKey: widget.keyValue).then<void>((_) {
        _recoverySub?.cancel();
        _recoverySub = Supabase.instance.client.auth.onAuthStateChange.listen(
          (data) {
            if (data.event == AuthChangeEvent.passwordRecovery) {
              _passwordRecoveryMode.value = true;
              _smarthrNavigatorKey.currentState?.popUntil((r) => r.isFirst);
            } else if (data.event == AuthChangeEvent.signedOut) {
              _passwordRecoveryMode.value = false;
              unawaited(_setPendingRecovery(false));
            }
          },
          onError: (Object err) {
            _initialAuthLinkError = smartHrErrorMessage(err);
          },
        );
        if ((hadRecoveryFlag || pendingRecoveryBeforeInit) &&
            Supabase.instance.client.auth.currentSession != null) {
          _passwordRecoveryMode.value = true;
          _smarthrNavigatorKey.currentState?.popUntil((r) => r.isFirst);
        }
        unawaited(_setPendingRecovery(false));
      }),
      SmartHrThemeController.init(),
      SmartHrAppLockController.init(),
    ]);
    unawaited(
      push.loadLibrary().then((_) => push.SmartHrPush.start(
        key: _smarthrMessengerKey,
        navigatorKey: _smarthrNavigatorKey,
        isRecoveryActive: () => _passwordRecoveryMode.value,
      )).catchError((_) {}),
    );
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
        themeMode: ThemeMode.light,
        home: Scaffold(
          backgroundColor: Colors.white,
          body: SafeArea(child: Stack(children: [
            Center(child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  padding: const EdgeInsets.all(22),
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [Color(0x140756B8), Color(0x000756B8)],
                    ),
                  ),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0.0, end: 1.0),
                    duration: const Duration(milliseconds: 450),
                    curve: Curves.easeOutCubic,
                    builder: (context, value, child) => Opacity(
                      opacity: value,
                      child: Transform.scale(scale: .85 + .15 * value, child: child)),
                    child: Image.asset('assets/images/smarthr_logo.png',
                      width: 250, cacheWidth: 500, fit: BoxFit.contain),
                  ),
                ),
                const SizedBox(height: 22),
                if (failed) ...[
                  Text(_configured ? 'Unable to start SmartHr. Please check your connection.' :
                    'SmartHr setup is incomplete. Please contact your administrator.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Color(0xFF475569), fontSize: 14)),
                  if (_configured) TextButton(onPressed: () => setState(() {
                    _startup = _initialize();
                  }), child: const Text('Retry')),
                ] else ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: const SizedBox(
                      width: 116,
                      child: LinearProgressIndicator(
                        minHeight: 4,
                        color: Color(0xFF1688E8),
                        backgroundColor: Color(0xFFE5EFF9),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text('Starting SmartHr', style: TextStyle(
                    color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.w600)),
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

class SmartHrApp extends StatefulWidget {
  const SmartHrApp({super.key});
  @override
  State<SmartHrApp> createState() => _SmartHrAppState();
}

class _SmartHrAppState extends State<SmartHrApp> {
  late final Stream<AuthState> _authStream = Supabase
      .instance
      .client
      .auth
      .onAuthStateChange
      .distinct(
        (prev, next) =>
            prev.session?.user.id == next.session?.user.id &&
            next.event != AuthChangeEvent.passwordRecovery,
      );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
      valueListenable: _passwordRecoveryMode,
      builder: (context, recovering, _) => ValueListenableBuilder<bool>(
          valueListenable: _employeeTheme,
          builder: (context, employee, _) => ValueListenableBuilder<ThemeMode>(
            valueListenable: SmartHrThemeController.mode,
            builder: (context, themeMode, _) => MaterialApp(
              title: 'SmartHr',
              navigatorKey: _smarthrNavigatorKey,
              scaffoldMessengerKey: _smarthrMessengerKey,
              debugShowCheckedModeBanner: false,
              theme: employee ? SmartHrTheme.employee : SmartHrTheme.light,
              darkTheme: employee ? SmartHrTheme.employeeDark : SmartHrTheme.dark,
              themeMode: themeMode,
              builder: (context, child) {
                final isDark = Theme.of(context).brightness == Brightness.dark;
                final content = child ?? const SizedBox.shrink();
                final backed = isDark
                    ? DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: employee
                                ? const [
                                    Color(0xFF07131E),
                                    Color(0xFF0A1B2B),
                                    Color(0xFF0D2338),
                                  ]
                                : const [
                                    Color(0xFF070D19),
                                    Color(0xFF0B1426),
                                    Color(0xFF101D36),
                                  ],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                        ),
                        child: content,
                      )
                    : SmartHrWorkspaceBackground(
                        employee: employee,
                        child: content,
                      );
                return SmartHrAppLockGate(
                  requireLock: !recovering &&
                      Supabase.instance.client.auth.currentUser != null,
                  onSignOutReset: () async {
                    await Supabase.instance.client.auth.signOut();
                  },
                  child: backed,
                );
              },
            home: recovering
                ? const ResetPasswordPage()
                : StreamBuilder<AuthState>(
                    stream: _authStream,
                    builder: (context, snapshot) {
                      if (snapshot.data?.event == AuthChangeEvent.passwordRecovery || _passwordRecoveryMode.value) {
                        return const ResetPasswordPage();
                      }
                      return Supabase.instance.client.auth.currentUser == null
                          ? const LoginPage()
                          : const DashboardPage();
                    },
                  ),
            ),
          )));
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

  Widget _featurePill(IconData icon, String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: .11),
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: Colors.white.withValues(alpha: .18)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: const Color(0xFF7CE8FF)),
        const SizedBox(width: 7),
        Text(
          text,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final isDark = SmartHrTheme.isDark(context);
    final formCard = SmartHrReveal(
      travel: 16,
      child: Container(
        padding: const EdgeInsets.fromLTRB(28, 30, 28, 22),
        decoration: BoxDecoration(
          color: SmartHrTheme.surface(context),
          borderRadius: BorderRadius.circular(26),
          border: Border.all(color: SmartHrTheme.border(context)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.27),
              blurRadius: 44,
              offset: const Offset(0, 18),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                padding: isDark
                    ? const EdgeInsets.symmetric(horizontal: 14, vertical: 8)
                    : EdgeInsets.zero,
                decoration: isDark
                    ? BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                      )
                    : null,
                child: Image.asset(
                  'assets/images/smarthr_logo.png',
                  width: 210,
                  height: 74,
                  cacheWidth: 480,
                  fit: BoxFit.contain,
                  semanticLabel: 'SmartHr Attendance & Payroll logo',
                ),
              ),
            ),
            const SizedBox(height: 18),
            Center(
              child: Container(
                width: 44,
                height: 4,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF0756B8), Color(0xFF00A7A0)],
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 27,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
                color: isDark ? SmartHrTheme.darkInk : const Color(0xFF0A2754),
              ),
            ),
            const SizedBox(height: 7),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: SmartHrTheme.mutedInk(context)),
            ),
            const SizedBox(height: 24),
            ...children,
          ],
        ),
      ),
    );

    return Scaffold(
      backgroundColor: const Color(0xFF071B3B),
      body: Stack(
        children: [
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF051836), Color(0xFF0A4396), Color(0xFF0B85D6)],
                ),
              ),
            ),
          ),
          Positioned(
            top: -150,
            right: -90,
            child: IgnorePointer(
              child: Container(
                width: 420,
                height: 420,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white12, width: 52),
                ),
              ),
            ),
          ),
          Positioned(
            bottom: -180,
            left: -120,
            child: IgnorePointer(
              child: Container(
                width: 480,
                height: 480,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: .06),
                ),
              ),
            ),
          ),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, bounds) {
                final splitDesktop = bounds.maxWidth >= 900;
                if (splitDesktop) {
                  return Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1040),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              flex: 11,
                              child: Padding(
                                padding: const EdgeInsets.only(right: 36),
                                child: SmartHrReveal(
                                  delayMs: 60,
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const SmartHrCompanyHeroArt(
                                        width: 310,
                                        height: 235,
                                        floatAmplitude: 5,
                                      ),
                                      const SizedBox(height: 16),
                                      const Text(
                                        'Attendance,\nShifts & Payroll',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 34,
                                          fontWeight: FontWeight.w800,
                                          height: 1.15,
                                          letterSpacing: -0.7,
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      const Text(
                                        'Real-time GPS check-ins, smart shift schedules, and instant salary slips — built for fast teams.',
                                        style: TextStyle(
                                          color: Color(0xFFD5E6FF),
                                          fontSize: 14,
                                          height: 1.5,
                                        ),
                                      ),
                                      const SizedBox(height: 18),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        children: [
                                          _featurePill(Icons.location_on_outlined, 'GPS Attendance'),
                                          _featurePill(Icons.calendar_month_outlined, 'Smart Shifts'),
                                          _featurePill(Icons.payments_outlined, 'Instant Payslips'),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 10,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 460),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    formCard,
                                    const SizedBox(height: 12),
                                    const SmartHrCopyrightFooter(onDark: true),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }

                return Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 460),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          formCard,
                          const SizedBox(height: 12),
                          const SmartHrCopyrightFooter(onDark: true),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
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
  bool hidePassword = true;
  String? error;
  @override
  void initState() {
    super.initState();
    if (_initialAuthLinkError != null) {
      error = _initialAuthLinkError;
      _initialAuthLinkError = null;
    }
  }
  @override
  void dispose() {
    email.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> signIn() async {
    final targetEmail = email.text.trim();
    if (targetEmail.isEmpty) {
      setState(() => error = 'Enter your work email address.');
      return;
    }
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$').hasMatch(targetEmail)) {
      setState(() => error = 'Please enter a valid work email address (for example, name@company.com).');
      return;
    }
    if (password.text.isEmpty) {
      setState(() => error = 'Enter your password.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await _setPendingRecovery(false);
      await Supabase.instance.client.auth.signInWithPassword(
          email: targetEmail, password: password.text);
      TextInput.finishAutofillContext();
    } catch (e) {
      if (mounted) {
        setState(() => error = smartHrErrorMessageOr(
          e,
          'Unable to sign in. Check your email and password and try again.',
        ));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SmartHrAuthShell(
    title: 'Welcome back', subtitle: 'Sign in to your SmartHr workspace',
    children: [
      AutofillGroup(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: email,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.username, AutofillHints.email],
              textInputAction: TextInputAction.next,
              onSubmitted: (_) => FocusScope.of(context).nextFocus(),
              decoration: const InputDecoration(
                labelText: 'Work email',
                prefixIcon: Icon(Icons.mail_outline_rounded),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 15),
            TextField(
              controller: password,
              obscureText: hidePassword,
              autofillHints: const [AutofillHints.password],
              textInputAction: TextInputAction.done,
              onSubmitted: (_) { if (!busy) signIn(); },
              decoration: InputDecoration(
                labelText: 'Password',
                prefixIcon: const Icon(Icons.lock_outline_rounded),
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: hidePassword ? 'Show password' : 'Hide password',
                  onPressed: () => setState(() => hidePassword = !hidePassword),
                  icon: Icon(hidePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                ),
              ),
            ),
          ],
        ),
      ),
      if (error != null) Padding(padding: const EdgeInsets.only(top: 12),
        child: SmartHrErrorBanner(error!, margin: EdgeInsets.zero)),
      Align(alignment: Alignment.centerRight, child: TextButton(
        onPressed: busy ? null : () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ForgotPasswordPage())),
        child: const Text('Forgot password?'))),
      const SizedBox(height: 8),
      SizedBox(height: 48, child: FilledButton.icon(onPressed: busy ? null : signIn,
        icon: const Icon(Icons.login_rounded), label: Text(busy ? 'Signing in...' : 'Sign in'))),
      const SizedBox(height: 14),
      Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const Text('New employee?', style: TextStyle(color: Color(0xFF64748B))),
          TextButton(onPressed: busy ? null : () => Navigator.push(context,
            MaterialPageRoute(builder: (_) => const RegisterPage())), child: const Text('Create account')),
        ],
      ),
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
  bool hidePassword = true;
  bool hideConfirm = true;
  String? message;
  bool success = false;
  bool alreadyRegistered = false;

  @override
  void dispose() {
    name.dispose(); email.dispose(); password.dispose(); confirm.dispose();
    super.dispose();
  }

  Future<void> register() async {
    final n = name.text.trim();
    final e = email.text.trim();
    if (n.isEmpty) {
      setState(() { success = false; alreadyRegistered = false; message = 'Enter your full name.'; });
      return;
    }
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$').hasMatch(e)) {
      setState(() {
        success = false;
        alreadyRegistered = false;
        message = 'Please enter a valid work email address (for example, name@company.com).';
      });
      return;
    }
    if (password.text.length < 8) {
      setState(() {
        success = false;
        alreadyRegistered = false;
        message = 'Password must be at least 8 characters.';
      });
      return;
    }
    if (password.text != confirm.text) {
      setState(() {
        success = false;
        alreadyRegistered = false;
        message = 'Passwords do not match.';
      });
      return;
    }
    setState(() { busy = true; message = null; alreadyRegistered = false; });
    try {
      final result = await Supabase.instance.client.auth.signUp(
        email: e, password: password.text,
        data: {'full_name': n},
      );
      final user = result.user;
      if (user == null) throw const AuthException('Registration was not completed.');
      // Supabase hides duplicate sign-ups by returning a user with empty identities.
      final identities = user.identities;
      if (identities == null || identities.isEmpty) {
        if (mounted) {
          setState(() {
            success = false;
            alreadyRegistered = true;
            message =
                'An account with this email ($e) already exists. Please sign in instead, or use Forgot password if you need to reset your password.';
          });
        }
        return;
      }
      TextInput.finishAutofillContext();
      // Never grant a role or active status from the client.
      // Database trigger must create a pending employee profile.
      if (result.session != null) {
        await Supabase.instance.client.auth.signOut();
      }
      if (mounted) {
        setState(() {
        success = true;
        alreadyRegistered = false;
        message = 'Registration submitted. Verify your email if requested, then wait for administrator approval.';
      });
      }
    } on AuthException catch (e) {
      final raw = e.toString().toLowerCase();
      final isDuplicate = raw.contains('already registered') ||
          raw.contains('already been registered') ||
          raw.contains('user_already_exists') ||
          raw.contains('email_exists') ||
          raw.contains('already exists');
      if (mounted) {
        setState(() {
          success = false;
          alreadyRegistered = isDuplicate;
          message = isDuplicate
              ? 'An account already exists with this email. Please sign in instead, or use Forgot password to reset it.'
              : smartHrErrorMessageOr(e, 'Unable to create your account. Please try again.');
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          success = false;
          alreadyRegistered = false;
          message = smartHrErrorMessageOr(
            e,
            'Unable to create your account right now. Check your connection and try again.',
          );
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SmartHrAuthShell(
    title: 'Create your account', subtitle: 'Register to join your organization',
    children: [
      AutofillGroup(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(controller: name, autofillHints: const [AutofillHints.name], textInputAction: TextInputAction.next,
              onSubmitted: (_) => FocusScope.of(context).nextFocus(),
              decoration: const InputDecoration(labelText: 'Full name', prefixIcon: Icon(Icons.person_outline), border: OutlineInputBorder())),
            const SizedBox(height: 13),
            TextField(controller: email, keyboardType: TextInputType.emailAddress, autofillHints: const [AutofillHints.username, AutofillHints.email], textInputAction: TextInputAction.next,
              onSubmitted: (_) => FocusScope.of(context).nextFocus(),
              decoration: const InputDecoration(labelText: 'Work email', prefixIcon: Icon(Icons.mail_outline), border: OutlineInputBorder())),
            const SizedBox(height: 13),
            TextField(controller: password, obscureText: hidePassword, autofillHints: const [AutofillHints.newPassword], textInputAction: TextInputAction.next,
              onSubmitted: (_) => FocusScope.of(context).nextFocus(),
              decoration: InputDecoration(
                labelText: 'Password (8+ characters)',
                prefixIcon: const Icon(Icons.lock_outline),
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: hidePassword ? 'Show password' : 'Hide password',
                  onPressed: () => setState(() => hidePassword = !hidePassword),
                  icon: Icon(hidePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                ),
              )),
            const SizedBox(height: 13),
            TextField(controller: confirm, obscureText: hideConfirm, autofillHints: const [AutofillHints.newPassword], textInputAction: TextInputAction.done,
              onSubmitted: (_) { if (!busy && !success) register(); },
              decoration: InputDecoration(
                labelText: 'Confirm password',
                prefixIcon: const Icon(Icons.verified_user_outlined),
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: hideConfirm ? 'Show password' : 'Hide password',
                  onPressed: () => setState(() => hideConfirm = !hideConfirm),
                  icon: Icon(hideConfirm ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                ),
              )),
          ],
        ),
      ),
      if (message != null) Padding(padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (success)
              Text(message!, style: const TextStyle(color: Color(0xFF14803C)))
            else
              SmartHrErrorBanner(message!, margin: EdgeInsets.zero),
            if (alreadyRegistered) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.login_rounded, size: 18),
                label: const Text('Go to Sign in'),
              ),
            ],
          ],
        )),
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
  final recoveryCode = TextEditingController();
  bool busy = false;
  bool sent = false;
  bool showOtpEntry = false;
  bool isError = false;
  String? message;
  @override
  void dispose() {
    email.dispose();
    recoveryCode.dispose();
    super.dispose();
  }

  static final RegExp _emailPattern =
      RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$');

  Future<void> sendReset() async {
    final target = email.text.trim();
    if (!_emailPattern.hasMatch(target)) {
      setState(() {
        isError = true;
        message =
            'Please enter a valid work email address (for example, name@company.com).';
      });
      return;
    }
    setState(() { busy = true; message = null; isError = false; });
    try {
      final redirect = kIsWeb
          ? Uri.base.resolve('.').toString()
          : 'in.smarthr.app://reset-callback';
      await Supabase.instance.client.auth.resetPasswordForEmail(
        target,
        redirectTo: redirect,
      );
      await _setPendingRecovery(true);
      if (mounted) {
        recoveryCode.clear();
        setState(() {
          sent = true;
          showOtpEntry = true;
          isError = false;
          message =
              'If an active account exists for $target, a reset code has been sent. Check your inbox or spam folder and enter the 6–8 digit code below.';
        });
      }
    } on AuthException catch (e) {
      final raw = e.toString().toLowerCase();
      String friendly;
      if (raw.contains('over_email_send_rate_limit') ||
          raw.contains('rate limit') ||
          raw.contains('only request this after') ||
          raw.contains('once every') ||
          raw.contains('too many requests') ||
          raw.contains('429')) {
        friendly = 'Too many requests. Please wait 60 seconds and try again.';
      } else if (raw.contains('email_address_invalid') ||
          raw.contains('unable to validate email') ||
          raw.contains('invalid email') ||
          raw.contains('validation_failed')) {
        friendly =
            'Please enter a valid work email address (for example, name@company.com).';
      } else if (raw.contains('user_not_found') ||
          raw.contains('user not found')) {
        friendly =
            'No account found with this work email. Please check the spelling or contact your HR administrator.';
      } else if (raw.contains('socketexception') ||
          raw.contains('failed host lookup') ||
          raw.contains('network') ||
          raw.contains('xmlhttprequest') ||
          raw.contains('timeout') ||
          raw.contains('timed out')) {
        friendly = smartHrErrorMessage(e);
      } else {
        friendly =
            'Unable to send a reset code to this email. Check that your work email address is correct or contact your HR administrator.';
      }
      if (mounted) setState(() { isError = true; message = friendly; });
    } catch (e) {
      if (mounted) {
        setState(() {
          isError = true;
          message = smartHrErrorMessageOr(
            e,
            'Unable to send a reset code right now. Please check your work email and try again.',
          );
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> verifyRecoveryCode() async {
    final target = email.text.trim();
    final code = recoveryCode.text.replaceAll(RegExp(r'[\s-]+'), '');
    if (!_emailPattern.hasMatch(target)) {
      setState(() {
        isError = true;
        message =
            'Please enter a valid work email address (for example, name@company.com).';
      });
      return;
    }
    if (!RegExp(r'^\d{6,10}$').hasMatch(code)) {
      setState(() {
        isError = true;
        message = 'Enter the 6–8 digit reset code sent to your email.';
      });
      return;
    }
    setState(() { busy = true; message = null; isError = false; });
    _passwordRecoveryMode.value = true;
    try {
      final res = await Supabase.instance.client.auth.verifyOTP(
        email: target,
        token: code,
        type: OtpType.recovery,
      );
      if (res.session == null) {
        throw const AuthException('Could not verify recovery code.');
      }
      await _setPendingRecovery(true);
      _smarthrNavigatorKey.currentState?.popUntil((r) => r.isFirst);
    } on AuthException catch (e) {
      _passwordRecoveryMode.value = false;
      var friendly = smartHrErrorMessage(e);
      final raw = e.toString().toLowerCase();
      if (friendly.startsWith('Something went wrong') ||
          friendly.startsWith('The server could not complete') ||
          friendly.startsWith('You do not have permission') ||
          raw.contains('403') ||
          raw.contains('otp') ||
          raw.contains('token')) {
        friendly =
            'Invalid email or reset code, or the code has expired. Check your email address and enter the latest code without clicking any email link.';
      }
      if (mounted) setState(() { isError = true; message = friendly; });
    } catch (e) {
      _passwordRecoveryMode.value = false;
      if (mounted) {
        setState(() {
          isError = true;
          message = smartHrErrorMessageOr(
            e,
            'Invalid email or reset code, or the code has expired. Request a new code and try again.',
          );
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SmartHrAuthShell(
    title: 'Reset your password',
    subtitle: 'Reset using an email verification code',
    children: [
      TextField(controller: email, keyboardType: TextInputType.emailAddress,
        textInputAction: showOtpEntry ? TextInputAction.next : TextInputAction.done,
        onSubmitted: (_) { if (!busy && !showOtpEntry) sendReset(); },
        decoration: const InputDecoration(labelText: 'Work email', prefixIcon: Icon(Icons.mail_outline_rounded), border: OutlineInputBorder())),
      if (showOtpEntry) ...[
        const SizedBox(height: 12),
        TextField(
          controller: recoveryCode,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) { if (!busy) verifyRecoveryCode(); },
          decoration: const InputDecoration(
            labelText: 'Reset code (6–8 digits)',
            helperText: 'Enter the 6 or 8 digit code shown in your email',
            prefixIcon: Icon(Icons.pin_outlined),
            border: OutlineInputBorder(),
          ),
        ),
      ],
      if (message != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: isError
              ? SmartHrErrorBanner(message!, margin: EdgeInsets.zero)
              : Text(
                  message!,
                  style: const TextStyle(color: Color(0xFF14803C)),
                ),
        ),
      const SizedBox(height: 16),
      SizedBox(height: 48, child: FilledButton.icon(
        onPressed: busy ? null : (showOtpEntry ? verifyRecoveryCode : sendReset),
        icon: Icon(showOtpEntry ? Icons.verified_outlined : Icons.send_rounded),
        label: Text(busy ? 'Please wait...' : (showOtpEntry ? 'Verify code & reset' : 'Send reset code')),
      )),
      const SizedBox(height: 10),
      SizedBox(
        height: 44,
        child: OutlinedButton.icon(
          onPressed: busy
              ? null
              : () {
                  if (showOtpEntry) {
                    sendReset();
                  } else {
                    setState(() { showOtpEntry = true; message = null; });
                  }
                },
          icon: Icon(showOtpEntry ? Icons.refresh_rounded : Icons.pin_outlined, size: 18),
          label: Text(showOtpEntry ? 'Resend reset code' : 'Already have a code? Enter code'),
        ),
      ),
      const SizedBox(height: 6),
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Back to sign in')),
    ],
  );
}

class ResetPasswordPage extends StatefulWidget {
  const ResetPasswordPage({super.key});
  @override
  State<ResetPasswordPage> createState() => _ResetPasswordPageState();
}

class _ResetPasswordPageState extends State<ResetPasswordPage> {
  final password = TextEditingController();
  final confirm = TextEditingController();
  bool hidePassword = true;
  bool hideConfirm = true;
  bool busy = false;
  String? error;

  @override
  void dispose() {
    password.dispose();
    confirm.dispose();
    super.dispose();
  }

  Future<void> _updatePassword() async {
    final next = password.text;
    if (next.length < 8) {
      setState(() => error = 'Password must be at least 8 characters.');
      return;
    }
    if (next != confirm.text) {
      setState(() => error = 'Passwords do not match.');
      return;
    }
    setState(() { busy = true; error = null; });
    try {
      await Supabase.instance.client.auth.updateUser(UserAttributes(password: next));
      await _setPendingRecovery(false);
      _passwordRecoveryMode.value = false;
      _smarthrMessengerKey.currentState?.showSnackBar(
        const SnackBar(content: Text('Password updated successfully.')),
      );
    } on AuthException catch (e) {
      if (mounted) setState(() => error = smartHrErrorMessageOr(e, 'Unable to reset password. Request a new reset code and try again.'));
    } catch (e) {
      if (mounted) setState(() => error = smartHrErrorMessageOr(e, 'Unable to reset password. Request a new reset code and try again.'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _cancelRecovery() async {
    await _setPendingRecovery(false);
    try {
      await Supabase.instance.client.auth.signOut(scope: SignOutScope.local);
    } catch (_) {}
    _passwordRecoveryMode.value = false;
  }

  @override
  Widget build(BuildContext context) => SmartHrAuthShell(
    title: 'Set new password',
    subtitle: 'Enter a new password for your SmartHr account',
    children: [
      TextField(
        controller: password,
        obscureText: hidePassword,
        textInputAction: TextInputAction.next,
        onSubmitted: (_) => FocusScope.of(context).nextFocus(),
        decoration: InputDecoration(
          labelText: 'New password (8+ characters)',
          prefixIcon: const Icon(Icons.lock_outline_rounded),
          border: const OutlineInputBorder(),
          suffixIcon: IconButton(
            tooltip: hidePassword ? 'Show password' : 'Hide password',
            onPressed: () => setState(() => hidePassword = !hidePassword),
            icon: Icon(hidePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined),
          ),
        ),
      ),
      const SizedBox(height: 14),
      TextField(
        controller: confirm,
        obscureText: hideConfirm,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) { if (!busy) _updatePassword(); },
        decoration: InputDecoration(
          labelText: 'Confirm new password',
          prefixIcon: const Icon(Icons.verified_user_outlined),
          border: const OutlineInputBorder(),
          suffixIcon: IconButton(
            tooltip: hideConfirm ? 'Show password' : 'Hide password',
            onPressed: () => setState(() => hideConfirm = !hideConfirm),
            icon: Icon(hideConfirm ? Icons.visibility_outlined : Icons.visibility_off_outlined),
          ),
        ),
      ),
      if (error != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: SmartHrErrorBanner(error!, margin: EdgeInsets.zero),
        ),
      const SizedBox(height: 20),
      SizedBox(
        height: 48,
        child: FilledButton.icon(
          onPressed: busy ? null : _updatePassword,
          icon: const Icon(Icons.lock_reset_rounded),
          label: Text(busy ? 'Updating...' : 'Save new password'),
        ),
      ),
      const SizedBox(height: 10),
      TextButton(
        onPressed: busy ? null : _cancelRecovery,
        child: const Text('Cancel & back to sign in'),
      ),
    ],
  );
}

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});
  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> with WidgetsBindingObserver {
  Map<String, dynamic>? profile;
  List<String>? customModules;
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
  List<SmartHrNewsItem> _tickerItems = const [];
  bool _tickerLoaded = false;
  SmartHrCelebrationConfig? _activeDecoration;
  String _lastCelebrationActivation = '';
  bool _popupShowing = false;
  List<({String name, String code, bool isBirthday, String dateLabel, int daysAway, int years})> _milestones = const [];
  bool _milestonesLoaded = false;
  String selected = 'Dashboard';
  int photoRefresh = 0;
  int punchRefresh = 0;
  int bellRefresh = 0;
  int _statsSeq = 0;
  bool _openingRoute = false;
  Timer? _liveTimer;
  DateTime? _lastAutoRefresh;

  @override
  void initState() {
    super.initState();
    SmartHrNotificationRouter.focusDashboard = _focusDashboardPunch;
    WidgetsBinding.instance.addObserver(this);
    load();
    _liveTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (!mounted) return;
      if (profile?['status'] != 'active') return;
      if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
      setState(() {
        punchRefresh++;
      });
      loadStats();
      _loadTickerNews();
    });
  }

  @override
  void dispose() {
    if (SmartHrNotificationRouter.focusDashboard == _focusDashboardPunch) {
      SmartHrNotificationRouter.focusDashboard = null;
    }
    WidgetsBinding.instance.removeObserver(this);
    _liveTimer?.cancel();
    super.dispose();
  }

  void _focusDashboardPunch() {
    if (!mounted) return;
    setState(() {
      selected = 'Dashboard';
      punchRefresh++;
    });
  }

  Future<void> _loadMilestones() async {
    try {
      final client = Supabase.instance.client;
      final res = await Future.wait<dynamic>([
        client.from('profiles').select('id,full_name,status').eq('status', 'active').limit(2000),
        client.from('employee_records').select('user_id,employee_code,date_of_birth,joining_date').limit(2000),
      ]);
      final names = <String, String>{};
      for (final p in List<Map<String, dynamic>>.from(res[0])) {
        names[p['id'].toString()] = (p['full_name'] ?? 'Employee').toString();
      }
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      DateTime safeDate(int y, int m, int d) {
        final maxDay = DateTime(y, m + 1, 0).day;
        return DateTime(y, m, d > maxDay ? maxDay : d);
      }
      const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
      final upcoming = <({String name, String code, bool isBirthday, String dateLabel, int daysAway, int years})>[];
      for (final rec in List<Map<String, dynamic>>.from(res[1])) {
        final uid = rec['user_id']?.toString() ?? '';
        final name = names[uid];
        if (name == null) continue;
        final code = (rec['employee_code'] ?? '').toString();
        void check(dynamic raw, bool isBday) {
          final parsed = DateTime.tryParse('${raw ?? ''}');
          if (parsed == null) return;
          var next = safeDate(today.year, parsed.month, parsed.day);
          if (next.isBefore(today)) {
            next = safeDate(today.year + 1, parsed.month, parsed.day);
          }
          final diff = next.difference(today).inDays;
          if (diff < 0 || diff > 30) return;
          final years = next.year - parsed.year;
          if (!isBday && years <= 0) return;
          upcoming.add((
            name: name,
            code: code,
            isBirthday: isBday,
            dateLabel: diff == 0
                ? 'Today!'
                : diff == 1
                    ? 'Tomorrow'
                    : '${next.day} ${months[next.month - 1]}',
            daysAway: diff,
            years: years,
          ));
        }
        check(rec['date_of_birth'], true);
        check(rec['joining_date'], false);
      }
      upcoming.sort((a, b) => a.daysAway.compareTo(b.daysAway));
      if (mounted) {
        setState(() {
          _milestones = upcoming;
          _milestonesLoaded = true;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _milestonesLoaded = true);
    }
  }

  Widget _buildMilestonesCard() {
    if (!_milestonesLoaded) return const SizedBox.shrink();
    final isDark = SmartHrTheme.isDark(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEC4899).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.cake_outlined,
                    color: Color(0xFFEC4899),
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Birthdays & Work Anniversaries',
                        style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                      ),
                      Text(
                        'Next 30 days across active team members',
                        style: TextStyle(fontSize: 12, color: SmartHrTheme.mutedInk(context)),
                      ),
                    ],
                  ),
                ),
                if (_milestones.isNotEmpty)
                  SmartHrStatusPill(
                    '${_milestones.length} upcoming',
                    color: const Color(0xFFDB2777),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (_milestones.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: SmartHrTheme.subtleSurface(context),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: SmartHrTheme.border(context)),
                ),
                child: Text(
                  'No upcoming birthdays or work anniversaries in the next 30 days.',
                  style: TextStyle(fontSize: 12.5, color: SmartHrTheme.mutedInk(context)),
                ),
              )
            else
              SmartHrResponsiveGrid(
                mobileColumns: 1,
                tabletColumns: 2,
                desktopColumns: 3,
                spacing: 10,
                runSpacing: 10,
                stretchLastRow: false,
                children: [
                  for (final m in _milestones.take(9))
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: m.daysAway == 0
                            ? (m.isBirthday
                                ? const Color(0xFFEC4899).withValues(alpha: isDark ? 0.22 : 0.10)
                                : const Color(0xFF0EA5E9).withValues(alpha: isDark ? 0.22 : 0.10))
                            : SmartHrTheme.subtleSurface(context),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: m.daysAway == 0
                              ? (m.isBirthday ? const Color(0xFFEC4899) : const Color(0xFF0EA5E9))
                              : SmartHrTheme.border(context),
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: (m.isBirthday
                                      ? const Color(0xFFEC4899)
                                      : const Color(0xFF0284C7))
                                  .withValues(alpha: isDark ? 0.22 : 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              m.isBirthday ? Icons.cake_rounded : Icons.workspace_premium_rounded,
                              size: 19,
                              color: m.isBirthday ? const Color(0xFFEC4899) : const Color(0xFF0284C7),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  m.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                                ),
                                Text(
                                  '${m.isBirthday ? 'Birthday' : '${m.years} yr anniversary'} • ${m.dateLabel}${m.code.isNotEmpty ? ' · ${m.code}' : ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: m.daysAway == 0 ? FontWeight.w800 : FontWeight.w500,
                                    color: m.daysAway == 0
                                        ? (m.isBirthday ? const Color(0xFFDB2777) : const Color(0xFF0284C7))
                                        : SmartHrTheme.mutedInk(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _openQuickSearch(String role, List<String> modules) async {
    final searchCtrl = TextEditingController();
    List<Map<String, String>> directory = const [];
    bool dirLoaded = false;
    final canSearchPeople = role == 'super_admin' ||
        canManageModule(role, customModules, 'Employees') ||
        canManageModule(role, customModules, 'Payroll') ||
        canManageModule(role, customModules, 'Reports');

    Future<List<Map<String, String>>> loadDirectory() async {
      if (!canSearchPeople) return const [];
      try {
        final client = Supabase.instance.client;
        final res = await Future.wait<dynamic>([
          client.from('profiles').select('id,full_name,role,status').eq('status', 'active').limit(1500),
          client.from('employee_records').select('user_id,employee_code').limit(1500),
        ]);
        final codeById = <String, String>{};
        for (final r in List<Map<String, dynamic>>.from(res[1])) {
          codeById[r['user_id'].toString()] = (r['employee_code'] ?? '').toString();
        }
        return List<Map<String, dynamic>>.from(res[0]).map((p) => {
          'name': (p['full_name'] ?? 'Employee').toString(),
          'code': codeById[p['id'].toString()] ?? '',
          'role': (p['role'] ?? 'employee').toString(),
        }).toList();
      } catch (_) {
        return const [];
      }
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setD) {
          if (canSearchPeople && !dirLoaded) {
            dirLoaded = true;
            loadDirectory().then((rows) {
              if (ctx.mounted) setD(() => directory = rows);
            });
          }
          final q = searchCtrl.text.trim().toLowerCase();
          final matchedModules = modules
              .where((m) =>
                  q.isEmpty ||
                  m.toLowerCase().contains(q) ||
                  moduleSubtitle(m).toLowerCase().contains(q))
              .toList();
          final matchedPeople = q.isEmpty
              ? const <Map<String, String>>[]
              : directory
                  .where((p) =>
                      p['name']!.toLowerCase().contains(q) ||
                      p['code']!.toLowerCase().contains(q))
                  .take(8)
                  .toList();

          return AlertDialog(
            title: const SmartHrDialogHeader(
              icon: Icons.search_rounded,
              title: 'Quick Search',
              subtitle: 'Jump to workspace modules, actions, or employees',
            ),
            content: SmartHrDialogWidth(
              maxWidth: 520,
              child: SizedBox(
                height: 420,
                child: Column(
                  children: [
                    TextField(
                      controller: searchCtrl,
                      autofocus: true,
                      decoration: InputDecoration(
                        hintText: canSearchPeople
                            ? 'Type module, action, employee name, or ID...'
                            : 'Type module or action name...',
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: q.isEmpty
                            ? null
                            : IconButton(
                                onPressed: () => setD(() => searchCtrl.clear()),
                                icon: const Icon(Icons.close),
                              ),
                      ),
                      onChanged: (_) => setD(() {}),
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: ListView(
                        children: [
                          if (q.isEmpty) ...[
                            ListTile(
                              dense: true,
                              leading: Icon(
                                SmartHrTheme.isDark(context)
                                    ? Icons.light_mode_outlined
                                    : Icons.dark_mode_outlined,
                              ),
                              title: Text(
                                SmartHrTheme.isDark(context)
                                    ? 'Switch to Light Mode'
                                    : 'Switch to Dark Mode',
                              ),
                              onTap: () {
                                final isDark = SmartHrTheme.isDark(context);
                                Navigator.pop(ctx);
                                SmartHrThemeController.setMode(
                                  isDark ? ThemeMode.light : ThemeMode.dark,
                                );
                              },
                            ),
                            ListTile(
                              dense: true,
                              leading: const Icon(Icons.fingerprint_rounded),
                              title: const Text('Appearance & Biometric App Lock'),
                              onTap: () {
                                Navigator.pop(ctx);
                                openModule('Profile', role);
                              },
                            ),
                            if (role == 'super_admin')
                              ListTile(
                                dense: true,
                                leading: const Icon(Icons.new_releases_outlined),
                                title: const Text('Manage Live NEW Badges'),
                                onTap: () {
                                  Navigator.pop(ctx);
                                  SmartHrLiveFeatureTags.showAdminFeatureTagsDialog(
                                    this.context,
                                    modules,
                                  );
                                },
                              ),
                            const Divider(),
                          ],
                          if (matchedPeople.isNotEmpty) ...[
                            const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              child: Text(
                                'EMPLOYEES',
                                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
                              ),
                            ),
                            for (final p in matchedPeople)
                              ListTile(
                                dense: true,
                                leading: const CircleAvatar(
                                  radius: 16,
                                  child: Icon(Icons.person_outline, size: 17),
                                ),
                                title: Text(p['name']!),
                                subtitle: Text(
                                  '${p['code']!.isEmpty ? 'No ID' : p['code']!} • ${p['role']!.replaceAll('_', ' ')}',
                                ),
                                trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 14),
                                onTap: () {
                                  Navigator.pop(ctx);
                                  if (canManageModule(role, customModules, 'Employees')) {
                                    openModule('Employees', role);
                                  }
                                },
                              ),
                            const Divider(),
                          ],
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            child: Text(
                              'MODULES',
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
                            ),
                          ),
                          if (matchedModules.isEmpty)
                            const Padding(
                              padding: EdgeInsets.all(14),
                              child: Text('No matching modules found.'),
                            )
                          else
                            for (final m in matchedModules)
                              ListTile(
                                dense: true,
                                leading: Icon(moduleIcon(m)),
                                title: Text(m),
                                subtitle: Text(
                                  moduleSubtitle(m),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                onTap: () {
                                  Navigator.pop(ctx);
                                  openModule(m, role);
                                },
                              ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Close'),
              ),
            ],
          );
        },
      ),
    );
    searchCtrl.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !mounted) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    final now = DateTime.now();
    if (_lastAutoRefresh != null && now.difference(_lastAutoRefresh!).inSeconds < 10) {
      return;
    }
    _refreshDashboard(reloadProfile: false, reloadPhoto: false);
  }

  Future<void> _refreshDashboard({bool reloadProfile = true, bool reloadPhoto = true}) async {
    if (!mounted) return;
    setState(() {
      punchRefresh++;
      bellRefresh++;
      if (reloadPhoto) photoRefresh++;
    });
    if (reloadProfile || profile == null) {
      await load();
    } else {
      await Future.wait([loadStats(), _loadTickerNews()]);
    }
  }

  Future<void> load() async {
    try {
      final client = Supabase.instance.client;
      final user = client.auth.currentUser;
      if (user == null) {
        if (mounted) setState(() { failure = 'Please sign in again.'; loading = false; });
        return;
      }
      final boot = await Future.wait<dynamic>([
        client.from('profiles')
            .select('full_name,role,status').eq('id', user.id).maybeSingle()
            .timeout(const Duration(seconds: 15)),
        fetchMyCustomModules(client),
        SmartHrUpdateTagTracker.ensureLoaded(user.id),
      ]);
      unawaited(
        SmartHrLiveFeatureTags.syncFromServer(client).then((_) {
          if (mounted) setState(() {});
        }).catchError((Object _) {}),
      );
      if (!mounted) return;
      final row = boot[0] as Map<String, dynamic>?;
      final loadedModules = row?['status'] == 'active'
          ? boot[1] as List<String>?
          : null;
      _employeeTheme.value = row?['role'] == 'employee' && row?['status'] == 'active';
      setState(() {
        profile = row;
        customModules = loadedModules;
        failure = null;
        loading = false;
        photoRefresh++;
      });
      if (row?['status'] == 'active') {
        await Future.wait([loadStats(), _loadTickerNews(), _loadMilestones()]);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
        failure = smartHrErrorMessage(e);
        loading = false;
      });
      }
    }
  }

  bool _canViewOrgStats(String role) =>
      role == 'super_admin' ||
      canManageModule(role, customModules, 'Attendance Management') ||
      canManageModule(role, customModules, 'Reports') ||
      canManageModule(role, customModules, 'Payroll');

  bool _canOpenApprovalCenter(String role) =>
      role == 'super_admin' ||
      canManageModule(role, customModules, 'Leave') ||
      canManageModule(role, customModules, 'OT') ||
      canManageModule(role, customModules, 'Attendance Management');

  Future<void> loadStats() async {
    final role = profile?['role']?.toString() ?? '';
    if (!mounted || !_canViewOrgStats(role)) return;
    final seq = ++_statsSeq;
    _lastAutoRefresh = DateTime.now();
    setState(() { statsLoading = true; statsError = null; });
    try {
      final client = Supabase.instance.client;
      final now = DateTime.now();
      final dayStart = DateTime(now.year, now.month, now.day);
      final dayEnd = DateTime(now.year, now.month, now.day + 1);
      final today = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

      final openSessionsFuture = client.from('attendance_sessions')
          .select('user_id')
          .isFilter('clock_out', null)
          .gte('clock_in', dayStart.subtract(const Duration(hours: 18)).toUtc().toIso8601String())
          .limit(2000)
          .then<Set<String>?>((rows) => rows
              .map((r) => r['user_id']?.toString())
              .whereType<String>()
              .toSet())
          .catchError((_) => null);
      final pendingFuture = role == 'super_admin'
          ? client.from('profiles').select('id').eq('status', 'pending').count(CountOption.exact)
              .then<int?>((v) => v.count)
          : Future<int?>.value(null);

      Future<Set<String>?> loadTodayPunches() async {
        try {
          final ids = <String>{};
          for (var offset = 0; ; offset += 500) {
            final batch = await client.from('attendance_sessions')
                .select('user_id')
                .gte('clock_in', dayStart.toUtc().toIso8601String())
                .lt('clock_in', dayEnd.toUtc().toIso8601String())
                .order('clock_in').order('id')
                .range(offset, offset + 499);
            for (final r in batch) {
              if (r['user_id'] != null) ids.add(r['user_id'].toString());
            }
            if (batch.length < 500) break;
          }
          return ids;
        } catch (_) {
          return null;
        }
      }

      Future<Set<String>?> loadTodayLeaves() async {
        try {
          final ids = <String>{};
          for (var offset = 0; ; offset += 500) {
            final batch = await client.from('leave_requests')
                .select('employee_id')
                .eq('status', 'approved')
                .lte('start_date', today)
                .gte('end_date', today)
                .order('employee_id')
                .range(offset, offset + 499);
            for (final r in batch) {
              if (r['employee_id'] != null) ids.add(r['employee_id'].toString());
            }
            if (batch.length < 500) break;
          }
          return ids;
        } catch (_) {
          return null;
        }
      }

      Future<Set<String>> loadActiveProfiles() async {
        final activeSet = <String>{};
        for (var offset = 0; ; offset += 500) {
          final batch = await client.from('profiles').select('id')
              .eq('status', 'active').order('id').range(offset, offset + 499);
          for (final r in batch) { activeSet.add(r['id'].toString()); }
          if (batch.length < 500) break;
        }
        return activeSet;
      }

      Future<List<Map<String, dynamic>>?> loadTodayAssignments() async {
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
          return shifts;
        } catch (_) {
          return null;
        }
      }

      Future<({int? scheduled, int? absent, bool failed})> loadShiftSummary(
          Set<String>? punchSet, Set<String>? leaveSet, Set<String> activeSet,
          List<Map<String, dynamic>>? explicitShifts) async {
        try {
          if (punchSet == null || leaveSet == null || explicitShifts == null) {
            return (scheduled: null, absent: null, failed: true);
          }
          final shifts = List<Map<String, dynamic>>.from(explicitShifts);
          final schedule = await smarthrFillRecurringShifts(
            client, shifts, from: now, to: now, employeeIds: activeSet,
          );
          var eligible = 0;
          var absent = 0;
          final seenEmployees = <String>{};
          for (final shift in shifts) {
            final id = shift['employee_id']?.toString();
            if (id == null || !activeSet.contains(id) || !seenEmployees.add(id)) continue;
            if (schedule.isWeeklyOff(id, now)) continue;
            if (leaveSet.contains(id)) continue;
            if (schedule.isHoliday(id, now)) continue;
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
          return (scheduled: eligible, absent: absent, failed: false);
        } catch (_) {
          return (scheduled: null, absent: null, failed: true);
        }
      }

      final topResults = await Future.wait<dynamic>([
        openSessionsFuture,
        pendingFuture,
        loadTodayPunches(),
        loadTodayLeaves(),
        loadActiveProfiles(),
        loadTodayAssignments(),
      ]);
      final openSessionIds = topResults[0] as Set<String>?;
      final pending = topResults[1] as int?;
      final punchedIds = topResults[2] as Set<String>?;
      final leaveIds = topResults[3] as Set<String>?;
      final activeSet = topResults[4] as Set<String>;
      final todayAssignments = topResults[5] as List<Map<String, dynamic>>?;

      final summaryParts = <String>[];
      if (punchedIds == null) summaryParts.add('Unable to load today’s attendance.');
      if (leaveIds == null) summaryParts.add('Unable to load approved leave.');

      final shiftSummary = await loadShiftSummary(punchedIds, leaveIds, activeSet, todayAssignments);
      if (shiftSummary.failed && punchedIds != null && leaveIds != null) {
        summaryParts.add('Unable to load shift attendance.');
      }

      if (!mounted || seq != _statsSeq) return;
      final activePunched = punchedIds?.intersection(activeSet);
      final activeLeaves = leaveIds?.intersection(activeSet);
      final activeOpenSessions = openSessionIds?.intersection(activeSet);
      setState(() {
        punchedInToday = activePunched?.length;
        approvedLeaveToday = activeLeaves?.length;
        absentToday = shiftSummary.absent;
        scheduledToday = shiftSummary.scheduled;
        attendanceSummaryError = summaryParts.isEmpty ? null : summaryParts.join(' ');
        activeEmployees = activeSet.length;
        clockedInNow = activeOpenSessions?.length;
        pendingAccounts = pending;
      });
    } catch (e) {
      if (mounted && seq == _statsSeq) {
        setState(() { statsError = smartHrErrorMessageOr(e, 'Unable to load some dashboard details. Please refresh.'); });
      }
    } finally {
      if (mounted && seq == _statsSeq) setState(() { statsLoading = false; });
    }
  }

  static String _tickerDateLabel(dynamic raw) {
    final dt = DateTime.tryParse('$raw');
    if (dt == null) return '';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${dt.day} ${months[dt.month - 1]}';
  }

  static String _tickerTimeLabel(dynamic raw) {
    final text = '${raw ?? ''}'.trim();
    final parts = text.split(':');
    if (parts.length < 2) return '';
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null) return '';
    final suffix = h >= 12 ? 'PM' : 'AM';
    final h12 = h % 12 == 0 ? 12 : h % 12;
    return '$h12:${m.toString().padLeft(2, '0')} $suffix';
  }

  Future<List<Map<String, dynamic>>> _fetchActiveAnnouncements(
    SupabaseClient client,
  ) async {
    final nowUtc = DateTime.now().toUtc();
    final nowIso = nowUtc.toIso8601String();
    List<dynamic> rawRows;
    try {
      final rows = await client
          .from('company_announcements')
          .select(
            'id,title,message,item_type,event_date,event_time,venue,created_at,display_days,expires_at',
          )
          .eq('is_published', true)
          .or('expires_at.is.null,expires_at.gt.$nowIso')
          .order('created_at', ascending: false)
          .limit(15)
          .timeout(const Duration(seconds: 8));
      rawRows = rows as List<dynamic>;
    } on PostgrestException catch (pe) {
      if (pe.message.contains('display_days') ||
          pe.message.contains('expires_at') ||
          pe.code == '42703') {
        final fallback = await client
            .from('company_announcements')
            .select(
              'id,title,message,item_type,event_date,event_time,venue,created_at',
            )
            .eq('is_published', true)
            .order('created_at', ascending: false)
            .limit(15)
            .timeout(const Duration(seconds: 8));
        rawRows = fallback as List<dynamic>;
      } else {
        rethrow;
      }
    }
    final active = <Map<String, dynamic>>[];
    for (final raw in rawRows) {
      final item = Map<String, dynamic>.from(raw as Map);
      final expRaw = item['expires_at'];
      if (expRaw != null) {
        final exp = DateTime.tryParse('$expRaw');
        if (exp != null && !exp.isAfter(nowUtc)) continue;
      }
      active.add(item);
    }
    return active;
  }

  Future<void> _presentAnnouncementPopup(
    List<Map<String, dynamic>> unseen,
    SharedPreferences prefs,
    String seenAnnKey,
    Set<String> seenIds,
  ) async {
    if (!mounted || _popupShowing || unseen.isEmpty) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    _popupShowing = true;
    try {
      final action = await showSmartHrAnnouncementPopup(
        context,
        items: unseen,
      );
      seenIds.addAll(unseen.map((a) => '${a['id']}'));
      final stored = seenIds.toList();
      await prefs.setStringList(
        seenAnnKey,
        stored.length > 150 ? stored.sublist(stored.length - 150) : stored,
      );
      if (action == 'view_all' && mounted) {
        openModule('Announcements & Events', '${profile?['role'] ?? 'employee'}');
      }
    } finally {
      _popupShowing = false;
    }
  }

  Future<void> _loadTickerNews() async {
    try {
      final client = Supabase.instance.client;
      final now = DateTime.now();
      final todayIso =
          '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final until = now.add(const Duration(days: 30));
      final untilIso =
          '${until.year.toString().padLeft(4, '0')}-${until.month.toString().padLeft(2, '0')}-${until.day.toString().padLeft(2, '0')}';

      final uid = client.auth.currentUser?.id;
      final res = await Future.wait<dynamic>([
        _fetchActiveAnnouncements(client)
            .catchError((_) => <Map<String, dynamic>>[]),
        client
            .from('holidays')
            .select('id,holiday_date,title,branch_id,is_optional')
            .gte('holiday_date', todayIso)
            .lte('holiday_date', untilIso)
            .order('holiday_date')
            .limit(8)
            .timeout(const Duration(seconds: 8))
            .then<List<dynamic>>((v) => List<dynamic>.from(v))
            .catchError((_) => <dynamic>[]),
        if (uid != null && !_canViewOrgStats('${profile?['role'] ?? 'employee'}'))
          client
              .from('employee_records')
              .select('branch_id')
              .eq('user_id', uid)
              .maybeSingle()
              .timeout(const Duration(seconds: 8))
              .catchError((_) => null)
        else
          Future<dynamic>.value(null),
        fetchSmartHrCelebrationConfig(client).catchError((_) => null),
      ]);

      final announcementsList = res[0] as List<Map<String, dynamic>>;
      final holidaysList = res[1] as List<dynamic>;
      final myBranchId = (res[2] as Map<String, dynamic>?)?['branch_id']?.toString();
      final celebrationCfg = res[3] as SmartHrCelebrationConfig?;
      final isOrgViewer = _canViewOrgStats('${profile?['role'] ?? 'employee'}');

      final nextItems = <SmartHrNewsItem>[];
      for (final item in announcementsList) {
        final title = '${item['title'] ?? ''}'.trim();
        if (title.isEmpty) continue;
        final isEvent = '${item['item_type'] ?? ''}' == 'event';
        final cleanMsg =
            '${item['message'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (isEvent) {
          final d = _tickerDateLabel(item['event_date']);
          final t = _tickerTimeLabel(item['event_time']);
          final when = [d, t].where((s) => s.isNotEmpty).join(', ');
          final venue = '${item['venue'] ?? ''}'.trim();
          final meta = [title, when, venue].where((s) => s.isNotEmpty).join(' • ');
          final line = cleanMsg.isNotEmpty &&
                  cleanMsg.toLowerCase() != title.toLowerCase()
              ? '$meta — $cleanMsg'
              : meta;
          nextItems.add(SmartHrNewsItem(
            tag: 'EVENT',
            text: line,
            dotColor: const Color(0xFF10B981),
          ));
        } else {
          final line = cleanMsg.isNotEmpty &&
                  cleanMsg.toLowerCase() != title.toLowerCase()
              ? '$title — $cleanMsg'
              : title;
          nextItems.add(SmartHrNewsItem(
            tag: 'ANNOUNCEMENT',
            text: line,
            dotColor: const Color(0xFF0756B8),
          ));
        }
      }

      for (final raw in holidaysList) {
        final h = Map<String, dynamic>.from(raw as Map);
        final hBranch = h['branch_id']?.toString();
        if (!isOrgViewer && hBranch != null && hBranch != myBranchId) continue;
        final title = '${h['title'] ?? ''}'.trim();
        if (title.isEmpty) continue;
        final dateStr = _tickerDateLabel(h['holiday_date']);
        nextItems.add(SmartHrNewsItem(
          tag: h['is_optional'] == true ? 'OPTIONAL HOLIDAY' : 'HOLIDAY',
          text: dateStr.isNotEmpty ? '$title ($dateStr)' : title,
          dotColor: const Color(0xFF7C3AED),
        ));
      }

      SmartHrCelebrationConfig? nextDecoration;
      bool updateDecoration = false;
      final prefs = await SharedPreferences.getInstance();
      String? pendingSeenDecoKey;
      String? pendingSeenDecoActId;
      if (celebrationCfg != null) {
        if (!celebrationCfg.isActive) {
          nextDecoration = null;
          updateDecoration = true;
        } else if (celebrationCfg.displayMode == 'always') {
          nextDecoration = celebrationCfg;
          updateDecoration = true;
        } else if (celebrationCfg.displayMode == 'once') {
          final seenDecoKey = 'smarthr_seen_deco_${uid ?? 'user'}';
          final actId = celebrationCfg.activationId.isNotEmpty
              ? celebrationCfg.activationId
              : '${celebrationCfg.themeKey}_${celebrationCfg.durationSeconds}';
          if (prefs.getString(seenDecoKey) != actId) {
            pendingSeenDecoKey = seenDecoKey;
            pendingSeenDecoActId = actId;
            nextDecoration = celebrationCfg;
            updateDecoration = true;
          }
        } else {
          final actId = celebrationCfg.activationId.isNotEmpty
              ? celebrationCfg.activationId
              : '${celebrationCfg.themeKey}_${celebrationCfg.durationSeconds}';
          if (_lastCelebrationActivation != actId) {
            _lastCelebrationActivation = actId;
            nextDecoration = celebrationCfg;
            updateDecoration = true;
          }
        }
      }

      if (!mounted) return;
      final isCurrentRoute = ModalRoute.of(context)?.isCurrent ?? true;
      final applyDecoration =
          updateDecoration && (nextDecoration == null || isCurrentRoute);
      setState(() {
        _tickerItems = nextItems;
        _tickerLoaded = true;
        if (applyDecoration) {
          _activeDecoration = nextDecoration;
        }
      });
      if (applyDecoration &&
          pendingSeenDecoKey != null &&
          pendingSeenDecoActId != null) {
        await prefs.setString(pendingSeenDecoKey, pendingSeenDecoActId);
      }

      if (mounted &&
          uid != null &&
          profile?['status'] == 'active' &&
          announcementsList.isNotEmpty &&
          !_popupShowing &&
          (ModalRoute.of(context)?.isCurrent ?? true)) {
        final seenAnnKey = 'smarthr_seen_announcements_$uid';
        final seenIds =
            (prefs.getStringList(seenAnnKey) ?? const <String>[]).toSet();
        final unseen = announcementsList
            .where((a) => !seenIds.contains('${a['id']}'))
            .take(5)
            .toList();
        if (unseen.isNotEmpty && mounted) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _presentAnnouncementPopup(unseen, prefs, seenAnnKey, seenIds);
          });
        }
      }
    } catch (_) {
      if (mounted && !_tickerLoaded) {
        setState(() => _tickerLoaded = true);
      }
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
    'Comp Off': Icons.account_balance_wallet_outlined,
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
    'Email': Icons.mail_outline_rounded,
    'Auto Reports': Icons.schedule_send_outlined,
  }[m] ?? Icons.dashboard_outlined;

  String moduleSubtitle(String m) => {
    'User Approvals': 'Approve accounts, add HR / Manager & roles',
    'Employees': 'Employee records and status',
    'Organization': 'Branches, departments and designations',
    'Attendance Management': 'Punches, corrections and HR adjustments',
    'Attendance': 'Clock in/out and attendance history',
    'Corrections': 'Attendance correction requests',
    'Manual Punch Out': 'HR correction for missed punch-out',
    'Leave': 'Leave requests and approvals',
    'Comp Off': 'Adjust balances, overview & history',
    'OT': 'OT requests',
    'Timesheets': 'Project work hours',
    'Holidays': 'Company holiday calendar',
    'Payroll': 'Salary processing',
    'Payslips': 'Monthly salary records',
    'Shifts': 'Shift templates and assignments',
    'Audit Logs': 'Review administrator activity history',
    'Announcements & Events': 'Company announcements and upcoming events',
    'Email': 'Send official emails & documents',
    'Auto Reports': 'Daily HR digest & absentee alerts',
  }[m] ?? 'Available from your workspace';

  Future<void> _pushAndRefresh(
    Widget page, {
    bool reloadStats = true,
    bool reloadPunch = false,
    bool reloadPhoto = false,
    bool reloadNews = false,
  }) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (!mounted) return;
    setState(() {
      if (reloadPhoto) photoRefresh++;
      if (reloadPunch) punchRefresh++;
      bellRefresh++;
    });
    if (reloadStats) {
      await loadStats();
    }
    if (reloadNews) {
      await _loadTickerNews();
    }
  }

  Future<void> _openDeferred(
    Future<void> Function() loadLib,
    Widget Function() builder, {
    bool reloadStats = true,
    bool reloadPunch = false,
    bool reloadPhoto = false,
    bool reloadNews = false,
  }) async {
    if (_openingRoute) return;
    _openingRoute = true;
    try {
      await loadLib();
    } catch (e) {
      _openingRoute = false;
      if (mounted) {
        showSmartHrErrorSnackBar(
          context,
          smartHrErrorMessageOr(e, 'Unable to load screen. Check your connection and try again.'),
        );
      }
      return;
    }
    _openingRoute = false;
    if (!mounted) return;
    await _pushAndRefresh(
      builder(),
      reloadStats: reloadStats,
      reloadPunch: reloadPunch,
      reloadPhoto: reloadPhoto,
      reloadNews: reloadNews,
    );
  }

  void openModule(String m, String role) {
    bool canManage(String mod) => canManageModule(role, customModules, mod);
    if (m == 'Email' &&
        (role == 'super_admin' ||
            canManage('Employees') ||
            canManage('HR Letters') ||
            canManage('Announcements & Events') ||
            canManage('Reports'))) {
      _pushAndRefresh(const CustomEmailPage(), reloadStats: false);
      return;
    }
    if (m == 'Auto Reports' &&
        (role == 'super_admin' ||
            canManage('Reports') ||
            canManage('Attendance Management') ||
            canManage('Payroll'))) {
      _pushAndRefresh(const ScheduledReportsPage(), reloadStats: false);
      return;
    }
    if (m == 'Announcements & Events') {
      _openDeferred(announcements_page.loadLibrary,
          () => announcements_page.AnnouncementsEventsPage(
            admin: canManage('Announcements & Events'),
            canManageTags: role == 'super_admin',
            tagModules: <String>{
              ...resolveDashboardModules(role, customModules),
              for (final item in smartHrSelectableModules) item.id,
              'Email',
              'Auto Reports',
              'Attendance',
              'Payslips',
              'Corrections',
              'Profile',
            }.toList(),
          ),
          reloadStats: false,
          reloadNews: true);
      return;
    }
    if (m == 'Helpdesk') {
      _openDeferred(helpdesk_page.loadLibrary,
          () => helpdesk_page.HelpdeskPage(admin: canManage('Helpdesk')),
          reloadStats: false);
      return;
    }
    if (m == 'HR Letters' || m == 'My HR Letters') {
      _openDeferred(hr_letters_page.loadLibrary,
          () => hr_letters_page.HrLettersPage(admin: m == 'HR Letters' && canManage('HR Letters')),
          reloadStats: false);
      return;
    }
    if (m == 'Attendance Management') {
      _openDeferred(attendance_mgmt_page.loadLibrary,
          () => attendance_mgmt_page.AttendanceManagementPage(role: role, canManageOverride: canManage('Attendance Management')),
          reloadPunch: true);
      return;
    }
    if (m == 'Profile') {
      _openDeferred(profile_page.loadLibrary,
          () => profile_page.EmployeeProfilePage(),
          reloadStats: true, reloadPhoto: true);
      return;
    }
    if (m == 'Manual Punch Out' && canManage('Attendance Management')) {
      _openDeferred(manual_corr_page.loadLibrary,
          () => manual_corr_page.AdminManualCorrectionPage(),
          reloadPunch: true);
      return;
    }
    if (m == 'Audit Logs' && role == 'super_admin') {
      _openDeferred(audit_logs_page.loadLibrary,
          () => audit_logs_page.AuditLogsPage(),
          reloadStats: false);
      return;
    }
    if (m == 'Reports' && canManage('Reports')) {
      _openDeferred(hr_reports_hub_page.loadLibrary,
          () => hr_reports_hub_page.HrReportsHubPage(),
          reloadPunch: true);
      return;
    }
    if (m == 'Comp Off' && canManage('Comp Off')) {
      _openDeferred(comp_off_overview_page.loadLibrary,
          () => comp_off_overview_page.HrCompOffBalanceOverviewPage());
      return;
    }
    final action = m == 'Organization' && canManage('Organization')
        ? () => _openDeferred(organization_page.loadLibrary, () => organization_page.OrganizationPage())
        : m == 'User Approvals' && role == 'super_admin'
            ? () => _openDeferred(admin_users_page.loadLibrary, () => admin_users_page.AdminUsersPage())
            : m == 'Corrections'
                ? () => _openDeferred(att_corr_page.loadLibrary, () => att_corr_page.AttendanceCorrectionsPage(canReview: canManage('Attendance Management')), reloadPunch: true)
                : m == 'Attendance'
                    ? () => _openDeferred(attendance_page.loadLibrary, () => attendance_page.AttendancePage(), reloadPunch: true)
                    : m == 'Leave'
                        ? () => _openDeferred(leave_page.loadLibrary, () => leave_page.LeavePage(canReview: canManage('Leave'), canManageCompOff: canManage('Comp Off'), canReviewShifts: canManage('Shifts')))
                        : m == 'OT'
                            ? () => _openDeferred(overtime_page.loadLibrary, () => overtime_page.OvertimePage(canReview: canManage('OT')), reloadStats: false)
                            : m == 'Timesheets'
                                ? () => _openDeferred(timesheets_page.loadLibrary, () => timesheets_page.TimesheetsPage(), reloadStats: false)
                                : m == 'Holidays'
                                    ? () => _openDeferred(holidays_page.loadLibrary, () => holidays_page.HolidaysPage(canManage: canManage('Holidays')), reloadPunch: true, reloadNews: true)
                                    : m == 'Shifts'
                                        ? () => _openDeferred(shifts_page.loadLibrary, () => shifts_page.ShiftsPage(canManage: canManage('Shifts')), reloadPunch: true)
                                        : m == 'Payroll' && canManage('Payroll')
                                            ? () => _openDeferred(payroll_page.loadLibrary, () => payroll_page.PayrollPage(admin: true, canDistributeSalary: role == 'super_admin'), reloadStats: false)
                                            : m == 'Payslips'
                                                ? () => _openDeferred(payroll_page.loadLibrary, () => payroll_page.PayrollPage(admin: false, canDistributeSalary: false), reloadStats: false)
                                                : m == 'Employees' && canManage('Employees')
                                                    ? () => _openDeferred(employees_page.loadLibrary, () => employees_page.EmployeesPage(canManageHrLetters: canManage('HR Letters'), canManageReports: canManage('Reports')), reloadPunch: true)
                                                    : null;
    if (action != null) {
      action();
    } else {
      showSmartHrErrorSnackBar(
        context,
        '$m is not available for your account access.',
      );
    }
  }

  Widget statCard(String label, String value, IconData icon, Color color) {
    return SmartHrReveal(
      travel: 12,
      child: SmartHrHoverCard(
        accent: color,
        borderRadius: 18,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: color, width: 4)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        value,
                        maxLines: 1,
                        style: TextStyle(
                          color: SmartHrTheme.inkColor(context),
                          fontSize: 23,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                          height: 1.1,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: SmartHrTheme.mutedInk(context),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      color.withValues(alpha: .16),
                      color.withValues(alpha: .06),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: color.withValues(alpha: .22)),
                ),
                child: Icon(icon, color: color, size: 21),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final role = profile?['role']?.toString() ?? 'unknown';
    final active = profile?['status'] == 'active';
    final admin = role == 'super_admin';
    final showOrgOverview = _canViewOrgStats(role);
    final showApprovals = _canOpenApprovalCenter(role);
    final baseModules = resolveDashboardModules(role, customModules);
    final modules = orderDashboardModules(<String>{
      ...baseModules,
      if (active &&
          (admin ||
              canManageModule(role, customModules, 'Employees') ||
              canManageModule(role, customModules, 'HR Letters') ||
              canManageModule(role, customModules, 'Announcements & Events') ||
              canManageModule(role, customModules, 'Reports')))
        'Email',
      if (active &&
          (admin ||
              canManageModule(role, customModules, 'Reports') ||
              canManageModule(role, customModules, 'Attendance Management') ||
              canManageModule(role, customModules, 'Payroll')))
        'Auto Reports',
    });

    Widget moduleTile(String m) {
      final palette = <Color>[
        const Color(0xFF16A34A), const Color(0xFF2563EB),
        const Color(0xFF7C3AED), const Color(0xFFF59E0B),
        const Color(0xFF0891B2), const Color(0xFFE11D48),
      ];
      final idx = modules.indexOf(m);
      final color = palette[idx % palette.length];
      final hasNew = smartHrHasNewUpdate(m);
      return SmartHrReveal(
        delayMs: (idx % 8) * 35,
        travel: 10,
        child: SmartHrHoverCard(
          onTap: () => openModule(m, role),
          accent: color,
          borderRadius: 18,
          padding: EdgeInsets.zero,
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              color.withValues(alpha: .17),
                              color.withValues(alpha: .06),
                            ],
                          ),
                          borderRadius: BorderRadius.circular(17),
                          border: Border.all(color: color.withValues(alpha: .22)),
                        ),
                        child: Icon(moduleIcon(m), color: color, size: 25),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        m,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
                          color: SmartHrTheme.inkColor(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                top: 7,
                right: 7,
                child: IgnorePointer(
                  child: SmartHrLiveNewBadge(
                    optionKey: m,
                    inline: true,
                    fallbackBuilder: hasNew
                        ? () => const SmartHrNewTag(compact: true)
                        : null,
                    child: const SizedBox.shrink(),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Stack(
      children: [
        Scaffold(
      appBar: AppBar(
        title: Image.asset('assets/images/smarthr_logo_light.png', width: 168, height: 44, cacheWidth: 360, fit: BoxFit.contain),
        actions: [
          if (active)
            IconButton(
              tooltip: 'Quick Search',
              icon: const Icon(Icons.search_rounded),
              onPressed: () => _openQuickSearch(role, modules),
            ),
          ValueListenableBuilder<ThemeMode>(
            valueListenable: SmartHrThemeController.mode,
            builder: (context, _, __) {
              final dark = SmartHrTheme.isDark(context);
              return IconButton(
                tooltip: dark ? 'Switch to Light Mode' : 'Switch to Dark Mode',
                icon: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
                onPressed: () => SmartHrThemeController.setMode(
                  dark ? ThemeMode.light : ThemeMode.dark,
                ),
              );
            },
          ),
          if (active)
            SmartHrNotificationBell(
              admin: showApprovals,
              canHrLetters: canManageModule(role, customModules, 'HR Letters'),
              canHelpdesk: canManageModule(role, customModules, 'Helpdesk'),
              canAnnouncements: canManageModule(role, customModules, 'Announcements & Events'),
              canAttendance: canManageModule(role, customModules, 'Attendance Management'),
              canLeave: canManageModule(role, customModules, 'Leave'),
              canOvertime: canManageModule(role, customModules, 'OT'),
              canCompOff: canManageModule(role, customModules, 'Comp Off'),
              onOpenDashboard: _focusDashboardPunch,
              refreshTick: bellRefresh,
            ),
          if (active && showApprovals)
            IconButton(
              tooltip: 'Approval Center',
              icon: Badge(
                backgroundColor: const Color(0xFFF59E0B),
                isLabelVisible: admin && (pendingAccounts ?? 0) > 0,
                label: Text('${pendingAccounts ?? 0}'),
                child: const Icon(Icons.fact_check_outlined),
              ),
              onPressed: () => _openDeferred(hr_approval_inbox_page.loadLibrary, () => hr_approval_inbox_page.HrApprovalInboxPage()),
            ),
          IconButton(tooltip: 'Refresh dashboard', onPressed: loading ? null : () {
            _refreshDashboard();
          }, icon: const Icon(Icons.refresh)),
          IconButton(tooltip: 'Sign out',
            onPressed: () async {
              try {
                await Supabase.instance.client.auth.signOut();
                _employeeTheme.value = false;
              } catch (e) {
                if (context.mounted) {
                  showSmartHrErrorSnackBar(
                    context,
                    'Sign out failed: ${smartHrErrorMessage(e)}',
                  );
                }
              }
            },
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
                  Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)), child: Image.asset('assets/images/smarthr_logo.png', width: 174, height: 58, cacheWidth: 360, fit: BoxFit.contain)),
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
              Padding(padding: const EdgeInsets.fromLTRB(18, 16, 12, 6),
                child: Text('WORKSPACE', style: TextStyle(fontSize: 11,
                  letterSpacing: 1.2, fontWeight: FontWeight.w800,
                  color: SmartHrTheme.mutedInk(context)))),
              ...modules.map((m) => ListTile(leading: Icon(moduleIcon(m), size: 21),
                dense: true,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                title: Text(m, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: SmartHrLiveNewBadge(
                  optionKey: m,
                  inline: true,
                  fallbackBuilder: smartHrHasNewUpdate(m)
                      ? () => const SmartHrNewTag(compact: true)
                      : null,
                  child: const SizedBox.shrink(),
                ),
                onTap: () {
                  Navigator.pop(context);
                  openModule(m, role);
                })),
              const Divider(height: 28),
              const SmartHrCopyrightFooter(),
            ])))
          : null,
      body: loading
        ? const SmartHrSkeletonLoader.dashboard()
        : failure != null
          ? Center(child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.wifi_off_outlined, size: 42, color: Color(0xFFDC2626)),
                const SizedBox(height: 12),
                SmartHrErrorBanner(failure!, margin: EdgeInsets.zero),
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
                final sidebarWidth = wide ? 248.0 : 0.0;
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
                          Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)), child: Image.asset('assets/images/smarthr_logo.png', width: 174, height: 58, cacheWidth: 360, fit: BoxFit.contain)),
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
                        title: Text(m, maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: SmartHrLiveNewBadge(
                          optionKey: m,
                          inline: true,
                          fallbackBuilder: smartHrHasNewUpdate(m)
                              ? () => const SmartHrNewTag(compact: true)
                              : null,
                          child: const SizedBox.shrink(),
                        ),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        hoverColor: const Color(0x1E60A5FA),
                        iconColor: const Color(0xFF8CCBFF), textColor: Colors.white, onTap: () => openModule(m, role))),
                      const SizedBox(height: 20),
                      const Divider(color: Color(0xFF284466)),
                      const SmartHrCopyrightFooter(onDark: true),
                    ]),
                  )),
                  Expanded(child: Column(
                    children: [
                      SmartHrNewsTicker(
                        items: _tickerLoaded
                            ? _tickerItems
                            : const [
                                SmartHrNewsItem(
                                  tag: 'UPDATES',
                                  text: 'Loading latest announcements & upcoming events…',
                                  dotColor: Color(0xFF0756B8),
                                ),
                              ],
                        onTap: () => openModule('Announcements & Events', role),
                      ),
                      Expanded(child: RefreshIndicator(
                        onRefresh: () => _refreshDashboard(),
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.all(18),
                          children: [
                    SmartHrReveal(
                      travel: 14,
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(28),
                          gradient: const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [Color(0xFF062554), Color(0xFF084FA8), Color(0xFF0E7AD6)],
                          ),
                          boxShadow: const [BoxShadow(color: Color(0x2B09377B), blurRadius: 26, offset: Offset(0, 12))],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(28),
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              if (available >= 720)
                                const Positioned(
                                  right: 76,
                                  top: -16,
                                  bottom: -16,
                                  child: IgnorePointer(
                                    child: SmartHrBlendedHeroArt(
                                      size: 158,
                                      opacity: 0.90,
                                      floatAmplitude: 4,
                                    ),
                                  ),
                                ),
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
                                child: Row(children: [
                                  Expanded(child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 6,
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                            decoration: BoxDecoration(
                                              color: Colors.white.withValues(alpha: .14),
                                              borderRadius: BorderRadius.circular(999),
                                              border: Border.all(color: Colors.white.withValues(alpha: .22)),
                                            ),
                                            child: Text(
                                              'WELCOME BACK  •  ${DateTime.now().day}/${DateTime.now().month}/${DateTime.now().year}',
                                              style: const TextStyle(color: Color(0xFFE0EDFF), fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: .6),
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFF10B981).withValues(alpha: .22),
                                              borderRadius: BorderRadius.circular(999),
                                              border: Border.all(color: const Color(0xFF34D399).withValues(alpha: .45)),
                                            ),
                                            child: Text(
                                              role.replaceAll('_', ' ').toUpperCase(),
                                              style: const TextStyle(color: Color(0xFFD1FAE5), fontSize: 11, fontWeight: FontWeight.w700),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 12),
                                      Text('${profile?['full_name'] ?? 'Team'}',
                                        maxLines: 2, overflow: TextOverflow.ellipsis,
                                        style: TextStyle(color: Colors.white, fontSize: available < 420 ? 22 : 27, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
                                      const SizedBox(height: 6),
                                      const Text('Your people, attendance and payroll command center',
                                        style: TextStyle(color: Color(0xFFDCEAFF), fontSize: 12.5)),
                                    ],
                                  )),
                                  if (available >= 720) const SizedBox(width: 148),
                                  const SizedBox(width: 12),
                                  GestureDetector(
                                    onTap: () => openModule('Profile', role),
                                    child: Container(
                                      padding: const EdgeInsets.all(2.5),
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: Colors.white.withValues(alpha: .24),
                                        boxShadow: const [BoxShadow(color: Color(0x28000000), blurRadius: 12)],
                                      ),
                                      child: ProfileAvatar(userId: Supabase.instance.client.auth.currentUser?.id ?? '', size: available > 500 ? 74 : 52, light: true, refresh: photoRefresh),
                                    ),
                                  ),
                                ]),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    DashboardPunchCard(
                      refreshTick: punchRefresh,
                      onAttendanceChanged: loadStats,
                    ),
                    const SizedBox(height: 20),
                    if (showOrgOverview) Row(children: [
                      Icon(Icons.dashboard_customize_rounded,
                        color: SmartHrTheme.isDark(context) ? SmartHrTheme.darkPrimary : const Color(0xFF0756B8),
                        size: 23),
                      const SizedBox(width: 10),
                      Expanded(child: Text('Organization overview',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: SmartHrTheme.isDark(context)
                              ? const Color(0xFF10B981).withValues(alpha: 0.18)
                              : const Color(0xFFDCFCE7),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: SmartHrTheme.isDark(context)
                                ? const Color(0xFF34D399).withValues(alpha: 0.4)
                                : const Color(0xFFBBF7D0),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const SmartHrLivePulse(color: Color(0xFF16A34A), size: 6.5),
                            const SizedBox(width: 5),
                            Text('LIVE', style: TextStyle(
                              color: SmartHrTheme.isDark(context)
                                  ? const Color(0xFF4ADE80)
                                  : const Color(0xFF15803D),
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                            )),
                          ],
                        ),
                      ),
                    ]),
                    const SizedBox(height: 8),
                    if (showOrgOverview) ...[
                      if (statsLoading) const LinearProgressIndicator(),
                      if (statsError != null) SmartHrErrorBanner(statsError!),
                      if (attendanceSummaryError != null)
                        SmartHrErrorBanner(attendanceSummaryError!),
                      LayoutBuilder(builder: (context, size) {
                        final cols = size.maxWidth >= 860 ? 3 : (size.maxWidth >= 340 ? 2 : 1);
                        final statCards = <Widget>[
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
                        ];
                        return SmartHrResponsiveGrid(
                          mobileColumns: cols == 1 ? 1 : 2,
                          tabletColumns: cols,
                          desktopColumns: cols,
                          spacing: 12,
                          runSpacing: 12,
                          stretchLastRow: false,
                          crossAxisAlignment: WrapCrossAlignment.start,
                          children: [
                            for (final c in statCards)
                              ConstrainedBox(
                                constraints: const BoxConstraints(minHeight: 84),
                                child: c,
                              ),
                          ],
                        );
                      }),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          icon: const Icon(Icons.list_alt_outlined),
                          label: const Text('Employee-wise attendance details'),
                          onPressed: () => _openDeferred(daily_att_details_page.loadLibrary, () => daily_att_details_page.HrDailyAttendanceDetailsPage(), reloadPunch: true),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          'Counts are live. Punched in today is not verified Present status. '
                          'Absent counts employees whose shift has started (after grace time) without a punch, excluding '
                          'approved leave, weekly offs and mandatory holidays.',
                          style: TextStyle(fontSize: 12, color: SmartHrTheme.mutedInk(context), height: 1.4),
                        ),
                      ),
                      const SizedBox(height: 20),
                      LayoutBuilder(builder: (context, panel) {
                        final narrow = panel.maxWidth < 660;
                        final chart = SmartHrAnalyticsCard(
                          title: 'Attendance snapshot',
                          subtitle: 'Live operational counts • today • Donut & Bar view',
                          icon: Icons.donut_large_rounded,
                          centerTitle: (punchedInToday == null || approvedLeaveToday == null || absentToday == null)
                              ? '—'
                              : '${(punchedInToday ?? 0) + (approvedLeaveToday ?? 0) + (absentToday ?? 0)}',
                          centerSubtitle: 'Recorded',
                          slices: [
                            SmartHrChartSlice(
                              label: 'Punched in',
                              value: (punchedInToday ?? 0).toDouble(),
                              color: const Color(0xFF0BA85D),
                            ),
                            SmartHrChartSlice(
                              label: 'On leave',
                              value: (approvedLeaveToday ?? 0).toDouble(),
                              color: const Color(0xFF8242D7),
                            ),
                            SmartHrChartSlice(
                              label: 'Absent',
                              value: (absentToday ?? 0).toDouble(),
                              color: const Color(0xFFE54758),
                            ),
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
                      _CorporateShiftPanel(
                        openShifts: () => openModule('Shifts', role),
                        openAttendance: () => _openDeferred(
                          daily_att_report_page.loadLibrary,
                          () => daily_att_report_page.HrDailyAttendanceReportPage(),
                          reloadPunch: true,
                        ),
                        punchedIn: punchedInToday,
                        openSessions: clockedInNow,
                        absentAfterShift: absentToday,
                      ),
                      const SizedBox(height: 20),
                    ],
                    if (showOrgOverview || showApprovals) ...[
                      LayoutBuilder(builder: (context, bounds) {
                        final approvalTarget = admin
                            ? 'User Approvals'
                            : canManageModule(role, customModules, 'Leave')
                                ? 'Leave'
                                : canManageModule(role, customModules, 'OT')
                                    ? 'OT'
                                    : 'Attendance Management';
                        final approvalLabel = admin
                            ? 'Open user approvals'
                            : approvalTarget == 'Leave'
                                ? 'Open leave requests'
                                : approvalTarget == 'OT'
                                    ? 'Open OT requests'
                                    : 'Open attendance management';
                        final approvals = _CorporateActionPanel(
                          title: 'Pending approvals',
                          icon: Icons.fact_check_outlined,
                          accent: const Color(0xFF0B63C7),
                          caption: admin
                              ? 'Employee registrations awaiting review'
                              : 'Review leave and OT requests',
                          count: admin ? pendingAccounts : null,
                          actionLabel: approvalLabel,
                          onPressed: () => openModule(approvalTarget, role),
                        );
                        final notifications = _CorporateActionPanel(
                          title: 'Notifications',
                          icon: Icons.notifications_active_outlined,
                          accent: const Color(0xFF8741CF),
                          caption: 'Your latest HR and attendance updates',
                          count: null,
                          actionLabel: 'View my notifications',
                          onPressed: () => _openDeferred(
                            notif_page.loadLibrary,
                            () => notif_page.SmartHrNotificationPage(
                              admin: showApprovals,
                              canHrLetters: canManageModule(role, customModules, 'HR Letters'),
                              canHelpdesk: canManageModule(role, customModules, 'Helpdesk'),
                              canAnnouncements: canManageModule(role, customModules, 'Announcements & Events'),
                              canAttendance: canManageModule(role, customModules, 'Attendance Management'),
                              canLeave: canManageModule(role, customModules, 'Leave'),
                              canOvertime: canManageModule(role, customModules, 'OT'),
                              canCompOff: canManageModule(role, customModules, 'Comp Off'),
                              onOpenDashboard: _focusDashboardPunch,
                            ),
                            reloadStats: false,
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
                      const SizedBox(height: 20),
                    ],
                    if (_milestonesLoaded && (_milestones.isNotEmpty || showOrgOverview)) ...[
                      _buildMilestonesCard(),
                      const SizedBox(height: 18),
                    ],
                    Text('Quick Access', style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text(
                      'Choose a workspace module to continue.',
                      style: TextStyle(fontSize: 13, color: SmartHrTheme.mutedInk(context)),
                    ),
                    const SizedBox(height: 12),
                    GridView.builder(
                      shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
                      itemCount: modules.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns, crossAxisSpacing: 10, mainAxisSpacing: 10,
                        mainAxisExtent: 122),
                      itemBuilder: (context, index) => moduleTile(modules[index]),
                    ),
                  ]))),
                    ],
                  )),
                ]);
              }),
        ),
        if (_activeDecoration != null && _activeDecoration!.isActive)
          SmartHrCelebrationOverlay(
            config: _activeDecoration!,
            onCompleted: () {
              if (mounted) setState(() => _activeDecoration = null);
            },
          ),
      ],
    );
  }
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
      decoration: BoxDecoration(
        color: SmartHrTheme.surface(context),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: SmartHrTheme.border(context)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: SmartHrTheme.isDark(context) ? 0.28 : 0.06),
            blurRadius: 18,
            offset: const Offset(0, 7),
          ),
        ],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.bolt_rounded,
            color: SmartHrTheme.isDark(context) ? SmartHrTheme.darkPrimary : const Color(0xFF0756B8)),
          const SizedBox(width: 9),
          const Text('Quick actions', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        ]),
        const SizedBox(height: 18),
        if (entries.isEmpty) Text('No quick actions for this role',
          style: TextStyle(color: SmartHrTheme.mutedInk(context))),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: entries.length,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2, crossAxisSpacing: 10, mainAxisSpacing: 10,
            mainAxisExtent: 114),
          itemBuilder: (context, index) {
            final entry = entries[index];
            final hasNew = smartHrHasNewUpdate(entry.$1);
            return SmartHrHoverCard(
              accent: entry.$3,
              borderRadius: 15,
              color: entry.$3.withValues(alpha: SmartHrTheme.isDark(context) ? 0.14 : 0.08),
              onTap: () => onOpen(entry.$1),
              padding: EdgeInsets.zero,
              lift: 2.5,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 14, 10, 10),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(entry.$2, color: entry.$3, size: 26),
                        const SizedBox(height: 8),
                        Text(
                          entry.$1,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: entry.$3,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    top: 6,
                    right: 6,
                    child: IgnorePointer(
                      child: SmartHrLiveNewBadge(
                        optionKey: entry.$1,
                        inline: true,
                        fallbackBuilder: hasNew
                            ? () => const SmartHrNewTag(compact: true)
                            : null,
                        child: const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ],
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
      color: SmartHrTheme.surface(context),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: SmartHrTheme.border(context)),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: SmartHrTheme.isDark(context) ? 0.28 : 0.06),
          blurRadius: 18,
          offset: const Offset(0, 7),
        ),
      ],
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
        Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(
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
      Text(caption, style: TextStyle(
        fontSize: 13, color: SmartHrTheme.mutedInk(context), height: 1.4)),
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
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF062048), Color(0xFF0B3A78)],
      ),
      borderRadius: BorderRadius.circular(22),
      boxShadow: const [BoxShadow(color: Color(0x280B3169),
        blurRadius: 22, offset: Offset(0, 10))],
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
        final narrow = box.maxWidth < 680;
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
