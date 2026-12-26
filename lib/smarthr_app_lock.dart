import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'smarthr_device_lock_native.dart'
    if (dart.library.js_interop) 'smarthr_device_lock_web.dart' as web_lock;
import 'smarthr_dialog_utils.dart';
import 'smarthr_error_messages.dart';
import 'smarthr_theme.dart';

/// App Lock controller supporting both Mobile/Desktop OS lock (fingerprint,
/// face unlock, Windows Hello, device password/PIN) and Desktop Web unlock
/// (Windows Hello / Touch ID via WebAuthn or SmartHr account password).
class SmartHrAppLockController {
  SmartHrAppLockController._();

  static const _kEnabledKey = 'smarthr_applock_enabled_v1';
  static const _kWebCredKey = 'smarthr_applock_webcred_v1';
  static const _kPinHashKey = 'smarthr_applock_pin_hash_v1';
  static const _kPinSaltKey = 'smarthr_applock_pin_salt_v1';
  static const int _backgroundRelockSeconds = 15;

  static final ValueNotifier<bool> enabled = ValueNotifier<bool>(false);
  static final ValueNotifier<bool> locked = ValueNotifier<bool>(false);

  static bool _loaded = false;
  static bool _deviceSupported = false;
  static bool _webPlatformLockSupported = false;
  static String? _webCredId;

  @visibleForTesting
  static bool? testDeviceSupported;
  @visibleForTesting
  static Future<bool> Function()? testDeviceAuthHandler;
  @visibleForTesting
  static Future<String?> Function(String password)? testPasswordVerifyHandler;

  static bool get isLoaded => _loaded;
  static bool get deviceSupported => testDeviceSupported ?? _deviceSupported;
  static bool get hasWebCredential =>
      _webPlatformLockSupported && (_webCredId?.isNotEmpty ?? false);

  static Future<void> init() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    final isEnabled = prefs.getBool(_kEnabledKey) ?? false;
    _webCredId = prefs.getString(_kWebCredKey);
    await checkDeviceLockSupported();

    enabled.value = isEnabled;
    locked.value = isEnabled;
    _loaded = true;
  }

  static Future<bool> checkDeviceLockSupported() async {
    if (testDeviceSupported != null) {
      _deviceSupported = testDeviceSupported!;
      return _deviceSupported;
    }
    if (kIsWeb) {
      _webPlatformLockSupported = await web_lock.isWebDeviceLockSupported();
      _deviceSupported = _webPlatformLockSupported;
      return _deviceSupported;
    }
    try {
      final auth = LocalAuthentication();
      final supported = await auth.isDeviceSupported();
      final canCheck = await auth.canCheckBiometrics;
      final list = await auth.getAvailableBiometrics();
      _deviceSupported = supported || canCheck || list.isNotEmpty;
      return _deviceSupported;
    } catch (_) {
      _deviceSupported = false;
      return false;
    }
  }

  static Future<void> setEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kEnabledKey, value);
    enabled.value = value;
    if (!value) {
      locked.value = false;
    }
  }

  static Future<void> disableAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kEnabledKey, false);
    await prefs.remove(_kWebCredKey);
    await prefs.remove(_kPinSaltKey);
    await prefs.remove(_kPinHashKey);
    _webCredId = null;
    enabled.value = false;
    locked.value = false;
  }

  static Future<({bool ok, String? error})> enrollWebLockIfAvailable() async {
    if (!kIsWeb) return (ok: false, error: null);
    final supported = await checkDeviceLockSupported();
    if (!supported) return (ok: false, error: null);
    final user = Supabase.instance.client.auth.currentUser;
    final cred = await web_lock.enrollWebDeviceLock(
      user?.id ?? 'smarthr-user',
      user?.email ?? 'user@smarthr.app',
    );
    if (cred != null && cred.isNotEmpty) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kWebCredKey, cred);
      _webCredId = cred;
      return (ok: true, error: null);
    }
    return (ok: false, error: 'Device biometric prompt was cancelled.');
  }

  static Future<({bool ok, String? error})> authenticateWithDevice() async {
    if (testDeviceAuthHandler != null) {
      final ok = await testDeviceAuthHandler!.call();
      if (ok) {
        locked.value = false;
        return (ok: true, error: null);
      }
      return (ok: false, error: 'Authentication cancelled or did not match.');
    }
    if (kIsWeb) {
      if (_webCredId == null || _webCredId!.isEmpty) {
        return (ok: false, error: null);
      }
      final supported = await checkDeviceLockSupported();
      if (!supported) {
        return (ok: false, error: null);
      }
      final ok = await web_lock.verifyWebDeviceLock(_webCredId!);
      if (ok) {
        locked.value = false;
        return (ok: true, error: null);
      }
      return (ok: false, error: 'Device verification cancelled. You can use your SmartHr password.');
    }
    try {
      final supported = await checkDeviceLockSupported();
      if (!supported) {
        return (
          ok: false,
          error: 'No OS screen lock set. Use your SmartHr password instead.',
        );
      }
      final auth = LocalAuthentication();
      final didAuth = await auth.authenticate(
        localizedReason: 'Unlock SmartHr using fingerprint or device lock',
        biometricOnly: false,
        sensitiveTransaction: true,
        persistAcrossBackgrounding: false,
      );
      if (didAuth) {
        locked.value = false;
        return (ok: true, error: null);
      }
      return (ok: false, error: 'Authentication cancelled or did not match.');
    } catch (e) {
      return (ok: false, error: 'Unlock failed: $e');
    }
  }

  static Future<String?> verifyAccountPassword(String password) async {
    final trimmed = password;
    if (trimmed.isEmpty) {
      return 'Enter your SmartHr account password.';
    }
    if (testPasswordVerifyHandler != null) {
      final err = await testPasswordVerifyHandler!.call(trimmed);
      if (err == null) {
        locked.value = false;
      }
      return err;
    }
    try {
      final auth = Supabase.instance.client.auth;
      final user = auth.currentUser;
      final email = user?.email?.trim() ?? '';
      if (user == null || email.isEmpty) {
        return 'Account email unavailable. Sign out and sign in again.';
      }
      final res = await auth.signInWithPassword(email: email, password: trimmed);
      if (res.user?.id != user.id) {
        return 'Account verification failed.';
      }
      locked.value = false;
      return null;
    } catch (e) {
      return smartHrErrorMessageOr(e, 'Incorrect password. Please try again.');
    }
  }

  static void lockNow() {
    if (enabled.value) {
      locked.value = true;
    }
  }

  static void unlockNow() {
    locked.value = false;
  }
}

class SmartHrAppLockGate extends StatefulWidget {
  final Widget child;
  final bool requireLock;
  final Future<void> Function() onSignOutReset;

  const SmartHrAppLockGate({
    super.key,
    required this.child,
    required this.requireLock,
    required this.onSignOutReset,
  });

  @override
  State<SmartHrAppLockGate> createState() => _SmartHrAppLockGateState();
}

class _SmartHrAppLockGateState extends State<SmartHrAppLockGate>
    with WidgetsBindingObserver {
  DateTime? _pausedAt;
  bool _ready =
      SmartHrAppLockController.isLoaded && SmartHrThemeController.isLoaded;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!_ready) {
      _bootstrapControllers();
    }
  }

  Future<void> _bootstrapControllers() async {
    await Future.wait([
      SmartHrThemeController.init(),
      SmartHrAppLockController.init(),
    ]);
    if (mounted) setState(() => _ready = true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!widget.requireLock || !SmartHrAppLockController.enabled.value) return;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _pausedAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final paused = _pausedAt;
      _pausedAt = null;
      if (paused != null) {
        final elapsed = DateTime.now().difference(paused).inSeconds;
        if (elapsed >= SmartHrAppLockController._backgroundRelockSeconds) {
          SmartHrAppLockController.lockNow();
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready && widget.requireLock) {
      final isDark = SmartHrTheme.isDark(context);
      return Stack(
        children: [
          widget.child,
          Positioned.fill(
            child: Material(
              color: isDark ? const Color(0xFF070D1A) : const Color(0xFFEEF4FC),
              child: const Center(child: CircularProgressIndicator()),
            ),
          ),
        ],
      );
    }
    return ValueListenableBuilder<bool>(
      valueListenable: SmartHrAppLockController.enabled,
      builder: (context, enabled, _) => ValueListenableBuilder<bool>(
        valueListenable: SmartHrAppLockController.locked,
        builder: (context, isLocked, _) {
          final showOverlay = widget.requireLock && enabled && isLocked;
          return Stack(
            children: [
              widget.child,
              if (showOverlay)
                Positioned.fill(
                  child: _SmartHrLockScreenOverlay(
                    onSignOutReset: widget.onSignOutReset,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _SmartHrLockScreenOverlay extends StatefulWidget {
  final Future<void> Function() onSignOutReset;

  const _SmartHrLockScreenOverlay({required this.onSignOutReset});

  @override
  State<_SmartHrLockScreenOverlay> createState() =>
      _SmartHrLockScreenOverlayState();
}

class _SmartHrLockScreenOverlayState extends State<_SmartHrLockScreenOverlay> {
  final _pwdCtrl = TextEditingController();
  bool _busy = false;
  bool _showPassword = false;
  bool _confirmReset = false;
  String? _statusMsg;

  bool get _canUseDeviceLock => kIsWeb
      ? SmartHrAppLockController.hasWebCredential
      : SmartHrAppLockController.deviceSupported;

  bool get _showPasswordFallback =>
      kIsWeb || !SmartHrAppLockController.deviceSupported;

  @override
  void initState() {
    super.initState();
    if (_canUseDeviceLock) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _tryDeviceUnlock());
    }
  }

  @override
  void dispose() {
    _pwdCtrl.dispose();
    super.dispose();
  }

  Future<void> _tryDeviceUnlock() async {
    if (_busy || !_canUseDeviceLock) return;
    setState(() {
      _busy = true;
      _statusMsg = null;
    });
    final res = await SmartHrAppLockController.authenticateWithDevice();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!res.ok && res.error != null) _statusMsg = res.error;
    });
  }

  Future<void> _tryPasswordUnlock() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMsg = null;
    });
    final err = await SmartHrAppLockController.verifyAccountPassword(_pwdCtrl.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (err != null) {
        _statusMsg = err;
      } else {
        _pwdCtrl.clear();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final hasDevice = _canUseDeviceLock;
    final showPwd = _showPasswordFallback;

    return Material(
      color: isDark ? const Color(0xFF070D1A) : const Color(0xFFEEF4FC),
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF131F35) : Colors.white,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: isDark
                        ? const Color(0xFF283B5E)
                        : const Color(0xFFDCE7F7),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.08),
                      blurRadius: 28,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF0756B8), Color(0xFF00A7A0)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Icon(
                        Icons.lock_outline_rounded,
                        color: Colors.white,
                        size: 34,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'SmartHr Locked',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      hasDevice && showPwd
                          ? 'Unlock with your device lock or SmartHr password.'
                          : hasDevice
                              ? 'Use fingerprint, face unlock, or your device password to continue.'
                              : 'Enter your SmartHr login password to unlock.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: SmartHrTheme.mutedInk(context),
                      ),
                    ),
                    if (_statusMsg != null) ...[
                      const SizedBox(height: 14),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.redAccent.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: Colors.redAccent.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Text(
                          _statusMsg!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.redAccent,
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                    if (hasDevice) ...[
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: _busy ? null : _tryDeviceUnlock,
                          icon: _busy
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.fingerprint_rounded),
                          label: Text(
                            _busy
                                ? 'Verifying...'
                                : (kIsWeb
                                    ? 'Unlock with Device Lock'
                                    : 'Unlock SmartHr'),
                          ),
                        ),
                      ),
                    ],
                    if (showPwd) ...[
                      SizedBox(height: hasDevice ? 14 : 18),
                      TextField(
                        controller: _pwdCtrl,
                        enabled: !_busy,
                        obscureText: !_showPassword,
                        decoration: InputDecoration(
                          labelText: 'SmartHr Password',
                          prefixIcon: const Icon(Icons.lock_outline),
                          suffixIcon: IconButton(
                            tooltip: _showPassword ? 'Hide' : 'Show',
                            icon: Icon(
                              _showPassword
                                  ? Icons.visibility_off_outlined
                                  : Icons.visibility_outlined,
                            ),
                            onPressed: () =>
                                setState(() => _showPassword = !_showPassword),
                          ),
                        ),
                        onSubmitted: (_) => _tryPasswordUnlock(),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: hasDevice
                            ? OutlinedButton.icon(
                                onPressed: _busy ? null : _tryPasswordUnlock,
                                icon: const Icon(Icons.lock_open_rounded),
                                label: const Text('Unlock with Password'),
                              )
                            : FilledButton.icon(
                                onPressed: _busy ? null : _tryPasswordUnlock,
                                icon: const Icon(Icons.lock_open_rounded),
                                label: Text(_busy ? 'Verifying...' : 'Unlock SmartHr'),
                              ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    if (!_confirmReset)
                      TextButton(
                        onPressed: () => setState(() => _confirmReset = true),
                        child: const Text('Switch account?'),
                      )
                    else
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.orange.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: Colors.orange.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Column(
                          children: [
                            const Text(
                              'This will sign you out of SmartHr on this device.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 12.5),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                TextButton(
                                  onPressed: () =>
                                      setState(() => _confirmReset = false),
                                  child: const Text('Cancel'),
                                ),
                                FilledButton(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: Colors.redAccent,
                                  ),
                                  onPressed: () async {
                                    await SmartHrAppLockController.disableAll();
                                    await widget.onSignOutReset();
                                  },
                                  child: const Text('Sign out'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SmartHrSecurityAppearanceCard extends StatefulWidget {
  const SmartHrSecurityAppearanceCard({super.key});

  @override
  State<SmartHrSecurityAppearanceCard> createState() =>
      _SmartHrSecurityAppearanceCardState();
}

class _SmartHrSecurityAppearanceCardState
    extends State<SmartHrSecurityAppearanceCard> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refreshSupport();
  }

  Future<void> _refreshSupport() async {
    await SmartHrAppLockController.checkDeviceLockSupported();
    if (mounted) setState(() {});
  }

  Future<bool> _confirmWithAccountPasswordDialog() async {
    final pwd = TextEditingController();
    var showPwd = false;
    var verifying = false;
    String? err;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setD) => AlertDialog(
          title: const SmartHrDialogHeader(
            icon: Icons.lock_outline_rounded,
            title: 'Enable App Lock',
            subtitle: 'Confirm your SmartHr login password',
          ),
          content: SmartHrDialogWidth(
            maxWidth: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: pwd,
                  enabled: !verifying,
                  obscureText: !showPwd,
                  decoration: InputDecoration(
                    labelText: 'SmartHr Password',
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      icon: Icon(
                        showPwd
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                      onPressed: () => setD(() => showPwd = !showPwd),
                    ),
                  ),
                ),
                if (err != null) ...[
                  const SizedBox(height: 10),
                  SmartHrDialogNotice(
                    icon: Icons.error_outline_rounded,
                    accent: Theme.of(context).colorScheme.error,
                    text: err!,
                  ),
                ],
              ],
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: verifying ? null : () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: verifying
                  ? null
                  : () async {
                      setD(() {
                        verifying = true;
                        err = null;
                      });
                      final msg =
                          await SmartHrAppLockController.verifyAccountPassword(
                        pwd.text,
                      );
                      if (!ctx.mounted) return;
                      if (msg != null) {
                        setD(() {
                          verifying = false;
                          err = msg;
                        });
                        return;
                      }
                      Navigator.pop(ctx, true);
                    },
              child: Text(verifying ? 'Verifying...' : 'Enable'),
            ),
          ],
        ),
      ),
    );
    pwd.dispose();
    return ok == true;
  }

  Future<void> _toggleAppLock(bool next) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (!next) {
        await SmartHrAppLockController.setEnabled(false);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('App Lock disabled.')),
          );
        }
        return;
      }

      if (kIsWeb) {
        final enrolled = await SmartHrAppLockController.enrollWebLockIfAvailable();
        if (!enrolled.ok) {
          if (!mounted) return;
          final pwdOk = await _confirmWithAccountPasswordDialog();
          if (!pwdOk) return;
        }
        await SmartHrAppLockController.setEnabled(true);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('App Lock enabled.')),
          );
        }
        return;
      }

      final supported =
          await SmartHrAppLockController.checkDeviceLockSupported();
      if (supported) {
        final check = await SmartHrAppLockController.authenticateWithDevice();
        if (!check.ok) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                check.error ?? 'Verify using device lock or fingerprint to enable.',
              ),
            ),
          );
          return;
        }
      } else {
        if (!mounted) return;
        final pwdOk = await _confirmWithAccountPasswordDialog();
        if (!pwdOk) return;
      }

      await SmartHrAppLockController.setEnabled(true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('App Lock enabled.')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final deviceSupported = SmartHrAppLockController.deviceSupported;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: SmartHrTheme.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        SmartHrTheme.isDark(context)
                            ? Icons.dark_mode_rounded
                            : Icons.light_mode_rounded,
                        color: SmartHrTheme.isDark(context)
                            ? SmartHrTheme.darkPrimary
                            : SmartHrTheme.primary,
                      ),
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Appearance & Theme',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            'Choose Light, Dark, or match your device theme',
                            style: TextStyle(fontSize: 12.5),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                ValueListenableBuilder<ThemeMode>(
                  valueListenable: SmartHrThemeController.mode,
                  builder: (context, mode, _) => SmartHrSingleRowSegmentBar<ThemeMode>(
                    selected: mode,
                    onSelected: (next) => SmartHrThemeController.setMode(next),
                    options: const [
                      SmartHrSegmentOption(
                        value: ThemeMode.light,
                        label: 'Light',
                        icon: Icons.light_mode_outlined,
                      ),
                      SmartHrSegmentOption(
                        value: ThemeMode.dark,
                        label: 'Dark',
                        icon: Icons.dark_mode_outlined,
                      ),
                      SmartHrSegmentOption(
                        value: ThemeMode.system,
                        label: 'Auto',
                        icon: Icons.brightness_auto_outlined,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: ValueListenableBuilder<bool>(
            valueListenable: SmartHrAppLockController.enabled,
            builder: (context, lockEnabled, _) => SmartHrSwitchTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 10,
              ),
              leading: Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: SmartHrTheme.secondary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.fingerprint_rounded,
                  color: SmartHrTheme.secondary,
                ),
              ),
              title: const Text(
                'App Lock',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
              ),
              subtitle: Text(
                kIsWeb
                    ? (deviceSupported
                        ? 'Use Windows Hello, Touch ID, or password'
                        : 'Use your SmartHr password to lock')
                    : (deviceSupported
                        ? 'Use fingerprint or phone password'
                        : 'Use your SmartHr password to lock'),
                style: TextStyle(
                  fontSize: 12.5,
                  color: SmartHrTheme.mutedInk(context),
                ),
              ),
              value: lockEnabled,
              onChanged: _busy ? null : _toggleAppLock,
            ),
          ),
        ),
      ],
    );
  }
}
