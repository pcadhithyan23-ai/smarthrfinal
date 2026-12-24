import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// Shared design system applied to every page via MaterialApp.
class SmartHrTheme {
  static const primary = Color(0xFF0756B8);
  static const secondary = Color(0xFF00A7A0);
  static const canvas = Color(0xFFF1F5FC);
  static const ink = Color(0xFF10294B);

  static ThemeData get employee => light.copyWith(
    scaffoldBackgroundColor: Colors.transparent,
    appBarTheme: light.appBarTheme.copyWith(backgroundColor: const Color(0xFF176D9B)),
  );

  static ThemeData get light {
    final scheme = ColorScheme.fromSeed(
      seedColor: primary,
      primary: primary,
      secondary: secondary,
      surface: Colors.white,
      brightness: Brightness.light,
    );
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: canvas,
      visualDensity: VisualDensity.standard,
    );
    return base.copyWith(
      // Applied to every Navigator page without modifying feature logic.
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.android: _SmartHrPageTransitionsBuilder(),
        TargetPlatform.iOS: _SmartHrPageTransitionsBuilder(),
        TargetPlatform.windows: _SmartHrPageTransitionsBuilder(),
        TargetPlatform.macOS: _SmartHrPageTransitionsBuilder(),
        TargetPlatform.linux: _SmartHrPageTransitionsBuilder(),
      }),
      textTheme: base.textTheme.apply(bodyColor: ink, displayColor: ink),
      appBarTheme: const AppBarTheme(
        backgroundColor: primary,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: Colors.white, fontSize: 21, fontWeight: FontWeight.w700,
          letterSpacing: -0.4,
        ),
        iconTheme: IconThemeData(color: Colors.white),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: primary,
          highlightColor: const Color(0x16263F7B),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
      ),
      cardTheme: CardThemeData(
        color: Colors.white,
        elevation: 2,
        shadowColor: const Color(0x180F294A),
        surfaceTintColor: Colors.transparent,
        margin: const EdgeInsets.symmetric(vertical: 5),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: Color(0xFFE0E9F6)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        prefixIconConstraints: const BoxConstraints(minWidth: 42, minHeight: 42),
        suffixIconConstraints: const BoxConstraints(minWidth: 42, minHeight: 42),
        labelStyle: const TextStyle(color: Color(0xFF475569), fontWeight: FontWeight.w500),
        helperStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 11.5),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: const BorderSide(color: Color(0xFFD5E1F0)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: const BorderSide(color: Color(0xFFD5E1F0)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: const BorderSide(color: primary, width: 1.7),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: Colors.white,
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: Colors.white,
          elevation: 0,
          minimumSize: const Size(0, 48),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: primary,
          side: const BorderSide(color: Color(0xFFCBD5E8)),
          minimumSize: const Size(0, 48),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: primary),
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: primary, foregroundColor: Colors.white,
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: const Color(0xFFF3F7FD),
        selectedColor: const Color(0xFFDDEAFF),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        labelStyle: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: ink,
        ),
        side: const BorderSide(color: Color(0xFFD6E3F5)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      ),
      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        backgroundColor: Colors.white,
        selectedItemColor: primary,
        unselectedItemColor: Color(0xFF64748B),
        type: BottomNavigationBarType.fixed,
        elevation: 4,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: Colors.white,
        indicatorColor: const Color(0xFFD5E4FF),
        labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
          fontSize: 12,
          fontWeight: states.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
          color: states.contains(WidgetState.selected) ? primary : const Color(0xFF64748B),
        )),
      ),
      tabBarTheme: const TabBarThemeData(
        labelColor: primary,
        unselectedLabelColor: Color(0xFF64748B),
        indicatorColor: primary,
        dividerColor: Color(0xFFE2E8F0),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: primary),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
        fillColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected) ? primary : null),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected) ? Colors.white : null),
        trackColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected) ? primary : null),
      ),
      dividerTheme: const DividerThemeData(
        color: Color(0xFFE7ECF4), thickness: 1,
      ),
      listTileTheme: const ListTileThemeData(
        iconColor: primary,
        contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      ),
      navigationRailTheme: const NavigationRailThemeData(
        backgroundColor: Colors.white,
        selectedIconTheme: IconThemeData(color: primary),
        selectedLabelTextStyle: TextStyle(color: primary, fontWeight: FontWeight.w700),
      ),
      drawerTheme: const DrawerThemeData(backgroundColor: Colors.white),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: ink,
        contentTextStyle: const TextStyle(color: Colors.white),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      dialogTheme: DialogThemeData(
        barrierColor: const Color(0x5A061A38),
        backgroundColor: const Color(0xFAFFFFFF),
        surfaceTintColor: Colors.transparent,
        elevation: 18,
        shadowColor: const Color(0x3305193B),
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        actionsPadding: const EdgeInsets.fromLTRB(22, 8, 22, 20),
        titleTextStyle: const TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.3,
          color: ink,
        ),
        contentTextStyle: const TextStyle(
          fontSize: 14,
          height: 1.5,
          color: Color(0xFF334155),
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: Color(0xFFDCE8FA), width: 1.2),
        ),
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 12,
        headerBackgroundColor: primary,
        headerForegroundColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: Color(0xFFDCE8FA), width: 1.2),
        ),
      ),
      timePickerTheme: TimePickerThemeData(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: Color(0xFFDCE8FA), width: 1.2),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 10,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      expansionTileTheme: ExpansionTileThemeData(
        backgroundColor: Colors.transparent,
        collapsedBackgroundColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        collapsedShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        iconColor: primary,
        collapsedIconColor: const Color(0xFF64748B),
      ),
      dataTableTheme: DataTableThemeData(
        headingRowColor: const WidgetStatePropertyAll(Color(0xFFDCEAFF)),
        dataRowColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.hovered)) {
            return const Color(0xFFEDF5FF);
          }
          if (states.contains(WidgetState.selected)) {
            return const Color(0xFFE3EEFF);
          }
          return null;
        }),
        headingTextStyle: const TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 13,
          color: ink,
        ),
        dataTextStyle: const TextStyle(fontSize: 13, color: Color(0xFF1E293B)),
        dividerThickness: 0.6,
      ),
    );
  }
}

/// A subtle workspace backdrop shared by every SmartHr route and role.
class SmartHrWorkspaceBackground extends StatelessWidget {
  final Widget child;
  final bool employee;
  const SmartHrWorkspaceBackground({super.key, required this.child, this.employee = false});

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: employee ? const [Color(0xFFE0F2FE), Color(0xFFF5FBFF), Color(0xFFDDF4F1)] : const [Color(0xFFF2F6FD), Color(0xFFFAFCFF), Color(0xFFEAF2FC)],
              stops: [0, .56, 1],
            ),
          ),
        ),
      ),
      Positioned(
        top: -130,
        right: -110,
        child: IgnorePointer(
          child: Container(
            width: 380, height: 380,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(colors: [Color(0x280756B8), Color(0x000756B8)]),
            ),
          ),
        ),
      ),
      Positioned(
        bottom: -140,
        left: -120,
        child: IgnorePointer(
          child: Container(
            width: 340, height: 340,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(colors: [Color(0x2000A7A0), Color(0x0000A7A0)]),
            ),
          ),
        ),
      ),
      Positioned.fill(child: child),
    ],
  );
}

class SmartHrSectionHeader extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  const SmartHrSectionHeader({super.key, required this.title, required this.subtitle, required this.icon});

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: const Duration(milliseconds: 380),
    curve: Curves.easeOutCubic,
    builder: (context, progress, child) => Opacity(
      opacity: progress,
      child: Transform.translate(
        offset: Offset(0, 12 * (1 - progress)), child: child,
      ),
    ),
    child: Container(
    margin: const EdgeInsets.only(bottom: 10),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(24),
      gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF062554), Color(0xFF0756B8), Color(0xFF0E7AD6)]),
      boxShadow: const [BoxShadow(color: Color(0x2607479E), blurRadius: 22, offset: Offset(0, 9))],
    ),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          Positioned(
            right: -12,
            top: -18,
            bottom: -18,
            child: IgnorePointer(
              child: SmartHrBlendedHeroArt(
                size: 132,
                opacity: 0.72,
                floatAmplitude: 2.5,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            child: Row(children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: .16),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white.withValues(alpha: .24)),
                ),
                child: Icon(icon, color: Colors.white, size: 26),
              ),
              const SizedBox(width: 15),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800, letterSpacing: -0.35)),
                const SizedBox(height: 3),
                Text(subtitle, style: const TextStyle(color: Color(0xFFE0EAFF), fontSize: 12.5)),
              ])),
              const SizedBox(width: 72),
            ]),
          ),
        ],
      ),
    ),
  ));
}


/// Consistent, responsive review summary for HR read-only screens.
class SmartHrReviewSummary extends StatelessWidget {
  final String title;
  final String description;
  final IconData icon;
  final List<Widget> metrics;
  const SmartHrReviewSummary({super.key, required this.title,
    required this.description, required this.icon, this.metrics = const []});

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(padding: const EdgeInsets.all(18), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(
            color: const Color(0xFFF0F5FC), borderRadius: BorderRadius.circular(15)),
            child: Icon(icon, color: SmartHrTheme.primary, size: 25)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w800, color: SmartHrTheme.ink)),
            const SizedBox(height: 5),
            Text(description, style: Theme.of(context).textTheme.bodyMedium),
          ])),
        ]),
        if (metrics.isNotEmpty) ...[
          const SizedBox(height: 14),
          Wrap(spacing: 8, runSpacing: 8, children: metrics),
        ],
      ],
    )),
  );
}

class SmartHrReviewMetric extends StatelessWidget {
  final String label;
  final String value;
  final Color? color;
  const SmartHrReviewMetric({super.key, required this.label, required this.value, this.color});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    decoration: BoxDecoration(color: color?.withValues(alpha: 0.09) ?? const Color(0xFFF1F5FF),
      borderRadius: BorderRadius.circular(13)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(value, style: Theme.of(context).textTheme.titleMedium?.copyWith(
        color: color ?? SmartHrTheme.primary, fontWeight: FontWeight.w800)),
      Text(label, style: Theme.of(context).textTheme.labelMedium),
    ]),
  );
}

class SmartHrReviewNotice extends StatelessWidget {
  final String message;
  const SmartHrReviewNotice({super.key, required this.message});
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.symmetric(vertical: 8),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: const Color(0xFFFFF8E9),
      border: Border.all(color: const Color(0xFFF2DBA6)),
      borderRadius: BorderRadius.circular(15)),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Icon(Icons.info_outline, color: Color(0xFF9A6511)),
      const SizedBox(width: 10),
      Expanded(child: Text(message, style: Theme.of(context).textTheme.bodyMedium)),
    ]),
  );
}


/// Subtle one-shot entrance used across SmartHr workspaces.
/// The child remains fully interactive; no animation repeats during normal use.
class SmartHrReveal extends StatelessWidget {
  final Widget child;
  final int delayMs;
  final double travel;
  const SmartHrReveal({
    super.key, required this.child, this.delayMs = 0, this.travel = 14,
  });

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: Duration(milliseconds: 360 + delayMs),
    curve: Curves.easeOutCubic,
    builder: (context, value, content) {
      final progress = delayMs == 0
          ? value
          : ((value * (360 + delayMs) - delayMs) / 360).clamp(0.0, 1.0);
      return Opacity(
        opacity: progress,
        child: Transform.translate(
          offset: Offset(0, travel * (1 - progress)),
          child: Transform.scale(
            scale: 0.97 + (0.03 * progress),
            child: content,
          ),
        ),
      );
    },
    child: child,
  );
}

/// Interactive hover-lift container with accent border glow for cards & tiles.
class SmartHrHoverCard extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final Color accent;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final Color? color;
  final double lift;
  const SmartHrHoverCard({
    super.key,
    required this.child,
    this.onTap,
    this.accent = SmartHrTheme.primary,
    this.borderRadius = 18,
    this.padding,
    this.color,
    this.lift = 3,
  });

  @override
  State<SmartHrHoverCard> createState() => _SmartHrHoverCardState();
}

class _SmartHrHoverCardState extends State<SmartHrHoverCard> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(widget.borderRadius);
    final dy = _pressed ? 0.0 : (_hovered ? -widget.lift : 0.0);
    return MouseRegion(
      cursor: widget.onTap != null ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        transform: Matrix4.translationValues(0, dy, 0),
        decoration: BoxDecoration(
          color: widget.color ?? Colors.white,
          borderRadius: radius,
          border: Border.all(
            color: _hovered
                ? widget.accent.withValues(alpha: 0.42)
                : const Color(0xFFDCE7F5),
            width: _hovered ? 1.3 : 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: _hovered
                  ? widget.accent.withValues(alpha: 0.16)
                  : const Color(0x0E0F294A),
              blurRadius: _hovered ? 22 : 12,
              offset: Offset(0, _hovered ? 8 : 4),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: radius,
              onTap: widget.onTap,
              onHighlightChanged: (v) {
                if (mounted) setState(() => _pressed = v);
              },
              child: widget.padding == null
                  ? widget.child
                  : Padding(padding: widget.padding!, child: widget.child),
            ),
          ),
        ),
      ),
    );
  }
}

/// Pulsing status dot with gentle halo ring for live operational indicators.
class SmartHrLivePulse extends StatefulWidget {
  final Color color;
  final double size;
  const SmartHrLivePulse({
    super.key,
    this.color = const Color(0xFF16A34A),
    this.size = 8,
  });

  @override
  State<SmartHrLivePulse> createState() => _SmartHrLivePulseState();
}

class _SmartHrLivePulseState extends State<SmartHrLivePulse>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return SizedBox(
      width: s * 2.2,
      height: s * 2.2,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final t = Curves.easeOut.transform(_controller.value);
          return Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: s + (s * 1.15 * t),
                height: s + (s * 1.15 * t),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.color.withValues(alpha: (1 - t) * 0.42),
                ),
              ),
              Container(
                width: s,
                height: s,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.color,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Gentle continuous floating animation for hero/spot illustrations.
class SmartHrFloatMotion extends StatefulWidget {
  final Widget child;
  final double amplitude;
  const SmartHrFloatMotion({
    super.key,
    required this.child,
    this.amplitude = 5.0,
  });

  @override
  State<SmartHrFloatMotion> createState() => _SmartHrFloatMotionState();
}

class _SmartHrFloatMotionState extends State<SmartHrFloatMotion>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2800),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final offset = (Curves.easeInOut.transform(_controller.value) - 0.5) *
            2 *
            widget.amplitude;
        return Transform.translate(offset: Offset(0, offset), child: child);
      },
      child: widget.child,
    );
  }
}

/// Compact professional section heading for form and history areas.
class SmartHrSectionTitle extends StatelessWidget {
  final String title;
  final IconData icon;
  final Color accent;
  const SmartHrSectionTitle({
    super.key, required this.title, required this.icon,
    this.accent = SmartHrTheme.primary,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(children: [
      Container(
        padding: const EdgeInsets.all(9),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: .10),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Icon(icon, size: 19, color: accent),
      ),
      const SizedBox(width: 10),
      Expanded(child: Text(title,
        style: Theme.of(context).textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w800, color: SmartHrTheme.ink))),
    ]),
  );
}

/// Reusable colored pill status badge with indicator dot for tables and cards.
class SmartHrStatusPill extends StatelessWidget {
  final String label;
  final Color? color;
  const SmartHrStatusPill(this.label, {super.key, this.color});

  static Color _inferColor(String text) {
    final s = text.trim().toLowerCase();
    if (s.contains('approv') || s.contains('present') || s.contains('paid') ||
        s.contains('active') || s.contains('resolv') || s.contains('credit') ||
        s.contains('verified') || s.contains('pass')) {
      return const Color(0xFF16A34A);
    }
    if (s.contains('reject') || s.contains('absent') || s.contains('fail') ||
        s.contains('inact') || s.contains('revok') || s.contains('deduct') ||
        s.contains('urgent') || s.contains('lock') || s.contains('cancel')) {
      return const Color(0xFFDC2626);
    }
    if (s.contains('late') || s.contains('pend') || s.contains('draft') ||
        s.contains('warn') || s.contains('high') || s.contains('missing') ||
        s.contains('early')) {
      return const Color(0xFFD97706);
    }
    if (s.contains('duty') || s.contains('open') || s.contains('progress') ||
        s.contains('onboard')) {
      return const Color(0xFF0284C7);
    }
    if (s.contains('leave') || s.contains('comp')) {
      return const Color(0xFF7C3AED);
    }
    if (s.contains('holiday') || s.contains('weekly') || s.contains('off')) {
      return const Color(0xFF0D9488);
    }
    return const Color(0xFF475569);
  }

  @override
  Widget build(BuildContext context) {
    final accent = color ?? _inferColor(label);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: accent.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: accent,
            ),
          ),
        ],
      ),
    );
  }
}

/// Consistent modern empty state card with icon badge and message.
class SmartHrEmptyCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  const SmartHrEmptyCard({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) => SmartHrReveal(
    travel: 10,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              alignment: Alignment.center,
              children: [
                SmartHrBlendedSpotArt(
                  size: 74,
                  opacity: 0.28,
                  floatAmplitude: 2.5,
                ),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0F5FF).withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFD6E4FA)),
                  ),
                  child: Icon(icon, size: 28, color: SmartHrTheme.primary),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: SmartHrTheme.ink,
              ),
            ),
            if (subtitle != null && subtitle!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                subtitle!,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

/// Seamless radial-faded 3D hero artwork that melts into royal blue gradients
/// with zero rectangular edges or borders.
class SmartHrBlendedHeroArt extends StatelessWidget {
  final double size;
  final double opacity;
  final double floatAmplitude;
  const SmartHrBlendedHeroArt({
    super.key,
    this.size = 120,
    this.opacity = 1.0,
    this.floatAmplitude = 4.0,
  });

  @override
  Widget build(BuildContext context) {
    final art = Opacity(
      opacity: opacity,
      child: ShaderMask(
        shaderCallback: (rect) => const RadialGradient(
          center: Alignment.center,
          radius: 0.5,
          colors: [Colors.white, Colors.white, Colors.transparent],
          stops: [0.0, 0.42, 1.0],
        ).createShader(rect),
        blendMode: BlendMode.dstIn,
        child: Image.asset(
          'assets/images/smarthr_hero_art.jpg',
          width: size,
          height: size,
          cacheWidth: (size * 2).round().clamp(160, 520),
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => SizedBox(width: size, height: size),
        ),
      ),
    );
    return floatAmplitude > 0
        ? SmartHrFloatMotion(amplitude: floatAmplitude, child: art)
        : art;
  }
}

/// Seamless borderless spot illustration whose pure white backdrop blends
/// cleanly into light cards using multiply compositing + soft radial fade.
class SmartHrBlendedSpotArt extends StatelessWidget {
  final double size;
  final double opacity;
  final double floatAmplitude;
  const SmartHrBlendedSpotArt({
    super.key,
    this.size = 76,
    this.opacity = 1.0,
    this.floatAmplitude = 3.0,
  });

  @override
  Widget build(BuildContext context) {
    final art = Opacity(
      opacity: opacity,
      child: ShaderMask(
        shaderCallback: (rect) => const RadialGradient(
          center: Alignment.center,
          radius: 0.5,
          colors: [Colors.white, Colors.white, Colors.transparent],
          stops: [0.0, 0.65, 1.0],
        ).createShader(rect),
        blendMode: BlendMode.dstIn,
        child: Image.asset(
          'assets/images/smarthr_punch_art.jpg',
          width: size,
          height: size,
          cacheWidth: (size * 2).round().clamp(140, 320),
          fit: BoxFit.cover,
          colorBlendMode: BlendMode.multiply,
          color: Colors.white,
          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
        ),
      ),
    );
    return floatAmplitude > 0
        ? SmartHrFloatMotion(amplitude: floatAmplitude, child: art)
        : art;
  }
}

class _SmartHrPageTransitionsBuilder extends PageTransitionsBuilder {
  const _SmartHrPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.025),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }
}

/// Shared zebra row color resolver with subtle blue hover & selection highlight.
WidgetStateProperty<Color?> smartHrZebraRowColor(int index) {
  return WidgetStateProperty.resolveWith((states) {
    if (states.contains(WidgetState.hovered)) {
      return const Color(0xFFECF4FF);
    }
    if (states.contains(WidgetState.selected)) {
      return const Color(0xFFE0ECFF);
    }
    return index.isOdd ? const Color(0xFFF8FBFF) : Colors.white;
  });
}

/// Modern animated shimmer skeleton loader replacing plain loading spinners.
class SmartHrSkeletonLoader extends StatefulWidget {
  final bool dashboardLayout;
  final int rows;
  final bool withMetrics;

  const SmartHrSkeletonLoader.page({
    super.key,
    this.rows = 5,
    this.withMetrics = true,
  }) : dashboardLayout = false;

  const SmartHrSkeletonLoader.dashboard({
    super.key,
  })  : dashboardLayout = true,
        rows = 4,
        withMetrics = true;

  @override
  State<SmartHrSkeletonLoader> createState() => _SmartHrSkeletonLoaderState();
}

class _SmartHrSkeletonLoaderState extends State<SmartHrSkeletonLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1350),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _bar(double sweep, double? width, double height, {double radius = 10}) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment(-1.5 + (sweep * 3.0), -0.2),
          end: Alignment(-0.5 + (sweep * 3.0), 0.2),
          colors: const [
            Color(0xFFE2EAF5),
            Color(0xFFF4F8FF),
            Color(0xFFE2EAF5),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final sweep = Curves.easeInOut.transform(_controller.value);
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1080),
            child: ListView(
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              children: [
                // Top Hero Banner Skeleton
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: const Color(0xFFDCE7F5)),
                  ),
                  child: Row(
                    children: [
                      _bar(sweep, 48, 48, radius: 14),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _bar(sweep, 200, 18, radius: 8),
                            const SizedBox(height: 8),
                            _bar(sweep, 260, 12, radius: 6),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                if (widget.dashboardLayout) ...[
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(color: const Color(0xFFDCE7F5)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _bar(sweep, 150, 26, radius: 8),
                        const SizedBox(height: 10),
                        _bar(sweep, double.infinity, 34, radius: 10),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(child: _bar(sweep, null, 46, radius: 14)),
                            const SizedBox(width: 10),
                            Expanded(child: _bar(sweep, null, 46, radius: 14)),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
                if (widget.withMetrics) ...[
                  LayoutBuilder(
                    builder: (ctx, box) {
                      final cols = box.maxWidth >= 650 ? 4 : 2;
                      final w = (box.maxWidth - 12 * (cols - 1)) / cols;
                      return Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          for (var i = 0; i < 4; i++)
                            Container(
                              width: w,
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: const Color(0xFFDCE7F5)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _bar(sweep, 54, 22, radius: 7),
                                  const SizedBox(height: 8),
                                  _bar(sweep, 96, 12, radius: 6),
                                ],
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                ],
                for (var i = 0; i < widget.rows; i++)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: const Color(0xFFDCE7F5)),
                    ),
                    child: Row(
                      children: [
                        _bar(sweep, 42, 42, radius: 21),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _bar(sweep, 180, 15, radius: 7),
                              const SizedBox(height: 8),
                              _bar(sweep, 120, 11, radius: 6),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        _bar(sweep, 68, 26, radius: 13),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Compact item shown in the dashboard's continuous running news ticker bar.
class SmartHrNewsItem {
  final String tag;
  final String text;
  final Color dotColor;

  const SmartHrNewsItem({
    required this.tag,
    required this.text,
    required this.dotColor,
  });
}

/// Ultra-slim (~24px) continuous TV-style horizontal marquee for events,
/// announcements, and upcoming holidays, flush below the AppBar.
class SmartHrNewsTicker extends StatefulWidget {
  final List<SmartHrNewsItem> items;
  final VoidCallback? onTap;
  final double speedPxPerSecond;

  const SmartHrNewsTicker({
    super.key,
    required this.items,
    this.onTap,
    this.speedPxPerSecond = 50,
  });

  @override
  State<SmartHrNewsTicker> createState() => _SmartHrNewsTickerState();
}

class _SmartHrNewsTickerState extends State<SmartHrNewsTicker>
    with SingleTickerProviderStateMixin {
  final GlobalKey _segmentKey = GlobalKey();
  final ValueNotifier<double> _offsetPx = ValueNotifier<double>(0);
  late final Ticker _ticker;
  Duration? _lastElapsed;
  double _segmentWidth = 0;
  bool _paused = false;

  String get _signature =>
      widget.items.map((e) => '${e.tag}|${e.text}|${e.dotColor.toARGB32()}').join('::');

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
    _scheduleMeasure();
  }

  @override
  void didUpdateWidget(covariant SmartHrNewsTicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldSig = oldWidget.items
        .map((e) => '${e.tag}|${e.text}|${e.dotColor.toARGB32()}')
        .join('::');
    if (oldSig != _signature) {
      _offsetPx.value = 0;
      _segmentWidth = 0;
      _scheduleMeasure();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _offsetPx.dispose();
    super.dispose();
  }

  void _scheduleMeasure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ro = _segmentKey.currentContext?.findRenderObject();
      if (ro is RenderBox && ro.hasSize) {
        final w = ro.size.width;
        if (w > 0 && (w - _segmentWidth).abs() > 0.5) {
          setState(() => _segmentWidth = w);
        }
      }
    });
  }

  void _onTick(Duration elapsed) {
    final prev = _lastElapsed;
    _lastElapsed = elapsed;
    if (prev == null || _paused || _segmentWidth <= 0) return;
    final dt = (elapsed - prev).inMicroseconds / 1000000.0;
    if (dt <= 0 || dt > 0.2) return;
    _offsetPx.value =
        (_offsetPx.value + dt * widget.speedPxPerSecond) % _segmentWidth;
  }

  Widget _buildSegment({Key? key}) {
    final displayItems = widget.items.isEmpty
        ? const [
            SmartHrNewsItem(
              tag: 'UPDATES',
              text: 'No active events or announcements right now — tap to view',
              dotColor: Color(0xFF0756B8),
            ),
          ]
        : widget.items;
    return Row(
      key: key,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final item in displayItems) ...[
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: item.dotColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '${item.tag}: ',
            maxLines: 1,
            softWrap: false,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: SmartHrTheme.ink,
              height: 1.1,
            ),
          ),
          Text(
            item.text,
            maxLines: 1,
            softWrap: false,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: Color(0xFF1E3A5F),
              height: 1.1,
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 14),
            child: Text(
              '•',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Color(0xFF94A3B8),
                height: 1.1,
              ),
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_segmentWidth <= 0) {
      _scheduleMeasure();
    }
    return MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => _paused = true,
      onExit: (_) => _paused = false,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          height: 24,
          width: double.infinity,
          decoration: const BoxDecoration(
            color: Color(0xFFE8F1FF),
            border: Border(
              bottom: BorderSide(color: Color(0xFFC8DCF8), width: 1),
            ),
          ),
          child: Row(
            children: [
              Container(
                margin: const EdgeInsets.only(left: 10, right: 8),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: SmartHrTheme.primary,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: Color(0xFF34D399),
                        shape: BoxShape.circle,
                      ),
                      child: SizedBox(width: 5, height: 5),
                    ),
                    SizedBox(width: 4),
                    Text(
                      'UPDATES',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        letterSpacing: 0.5,
                        height: 1.0,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, bounds) {
                    final vw = bounds.maxWidth;
                    final copies = _segmentWidth > 0 && vw > 0
                        ? ((vw / _segmentWidth).ceil().clamp(1, 64) + 1)
                        : 1;
                    final strip = Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < copies; i++)
                          _buildSegment(key: i == 0 ? _segmentKey : null),
                      ],
                    );
                    return RepaintBoundary(
                      child: ShaderMask(
                        blendMode: BlendMode.dstIn,
                        shaderCallback: (rect) => const LinearGradient(
                          colors: [
                            Colors.transparent,
                            Colors.white,
                            Colors.white,
                            Colors.transparent,
                          ],
                          stops: [0.0, 0.025, 0.96, 1.0],
                        ).createShader(rect),
                        child: ClipRect(
                          child: OverflowBox(
                            minWidth: 0,
                            maxWidth: double.infinity,
                            minHeight: 0,
                            maxHeight: 24,
                            alignment: Alignment.centerLeft,
                            child: ValueListenableBuilder<double>(
                              valueListenable: _offsetPx,
                              child: strip,
                              builder: (_, offset, child) => Transform.translate(
                                offset: Offset(-offset, 0),
                                child: child,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              if (widget.onTap != null)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10),
                  child: Text(
                    'All ›',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: SmartHrTheme.primary,
                      height: 1.0,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Responsive symmetric multi-column layout that prevents narrow half-empty
/// rows on mobile while keeping side-by-side layout on tablet/desktop.
class SmartHrResponsiveGrid extends StatelessWidget {
  final List<Widget> children;
  final int mobileColumns;
  final int tabletColumns;
  final int desktopColumns;
  final double tabletBreakpoint;
  final double desktopBreakpoint;
  final double spacing;
  final double runSpacing;
  final bool stretchLastRow;
  final WrapCrossAlignment crossAxisAlignment;

  const SmartHrResponsiveGrid({
    super.key,
    required this.children,
    this.mobileColumns = 2,
    this.tabletColumns = 3,
    this.desktopColumns = 4,
    this.tabletBreakpoint = 580,
    this.desktopBreakpoint = 920,
    this.spacing = 10,
    this.runSpacing = 10,
    this.stretchLastRow = true,
    this.crossAxisAlignment = WrapCrossAlignment.center,
  });

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, bounds) {
        final rawCols = bounds.maxWidth >= desktopBreakpoint
            ? desktopColumns
            : bounds.maxWidth >= tabletBreakpoint
                ? tabletColumns
                : mobileColumns;
        final cols = rawCols.clamp(1, children.length);
        return Wrap(
          spacing: spacing,
          runSpacing: runSpacing,
          crossAxisAlignment: crossAxisAlignment,
          children: [
            for (var i = 0; i < children.length; i++)
              SizedBox(
                width: () {
                  final rowStart = (i ~/ cols) * cols;
                  final itemsInRow = math.min(cols, children.length - rowStart);
                  final effectiveCols = stretchLastRow ? itemsInRow : cols;
                  return math.max(
                    0.0,
                    (bounds.maxWidth - spacing * (effectiveCols - 1)) /
                        effectiveCols,
                  );
                }(),
                child: children[i],
              ),
          ],
        );
      },
    );
  }
}

/// Compact edge-to-edge metric pill with aligned label and right value.
class SmartHrCompactMetricChip extends StatelessWidget {
  final String label;
  final String value;
  final Color accent;
  final Color? dotColor;

  const SmartHrCompactMetricChip({
    super.key,
    required this.label,
    required this.value,
    this.accent = SmartHrTheme.primary,
    this.dotColor,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
    decoration: BoxDecoration(
      color: const Color(0xFFF5F8FE),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: const Color(0xFFD8E4F5)),
    ),
    child: Row(
      children: [
        if (dotColor != null) ...[
          Icon(Icons.circle, size: 8, color: dotColor),
          const SizedBox(width: 6),
        ],
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Color(0xFF334155),
            ),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          value,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            color: accent,
          ),
        ),
      ],
    ),
  );
}

/// Symmetrical status legend chip for responsive grid rows.
class SmartHrLegendChip extends StatelessWidget {
  final String label;
  final Color color;

  const SmartHrLegendChip({
    super.key,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(
      color: const Color(0xFFF5F8FE),
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: const Color(0xFFD8E4F5)),
    ),
    child: Row(
      children: [
        Icon(Icons.circle, size: 9, color: color),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: SmartHrTheme.ink,
            ),
          ),
        ),
      ],
    ),
  );
}

/// Single-row equal-width option selector where all options remain visible
/// without awkward wrapping onto an orphan second line on phones.
class SmartHrSegmentOption<T> {
  final T value;
  final String label;
  final IconData? icon;
  final Color? accent;
  const SmartHrSegmentOption({
    required this.value,
    required this.label,
    this.icon,
    this.accent,
  });
}

class SmartHrSingleRowSegmentBar<T> extends StatelessWidget {
  final List<SmartHrSegmentOption<T>> options;
  final T selected;
  final ValueChanged<T>? onSelected;
  final bool enabled;

  const SmartHrSingleRowSegmentBar({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < options.length; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          Expanded(
            child: Builder(
              builder: (context) {
                final opt = options[i];
                final active = opt.value == selected;
                final accent = opt.accent ?? SmartHrTheme.primary;
                return Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: enabled && onSelected != null
                        ? () => onSelected!(opt.value)
                        : null,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      constraints: const BoxConstraints(minHeight: 42),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: active
                            ? accent.withValues(alpha: 0.12)
                            : const Color(0xFFF6F9FF),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: active ? accent : const Color(0xFFD6E3F5),
                          width: active ? 1.3 : 1,
                        ),
                      ),
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (opt.icon != null) ...[
                                Icon(
                                  opt.icon,
                                  size: 15,
                                  color: active
                                      ? accent
                                      : const Color(0xFF475569),
                                ),
                                const SizedBox(width: 4),
                              ] else if (active) ...[
                                Icon(Icons.check_rounded, size: 15, color: accent),
                                const SizedBox(width: 4),
                              ],
                              Text(
                                opt.label,
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: active
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                  color: active
                                      ? accent
                                      : SmartHrTheme.ink,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    ),
  );
}

/// Search field + unit filters that give the search bar 100% width on phones
/// and place dropdowns cleanly side-by-side in 50/50 pairs below it.
class SmartHrSearchFilterPanel extends StatelessWidget {
  final Widget search;
  final List<Widget> filters;
  final double desktopBreakpoint;
  final double spacing;

  const SmartHrSearchFilterPanel({
    super.key,
    required this.search,
    required this.filters,
    this.desktopBreakpoint = 740,
    this.spacing = 10,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      if (filters.isEmpty) return search;
      if (bounds.maxWidth.isFinite && bounds.maxWidth >= desktopBreakpoint) {
        return Row(
          children: [
            Expanded(flex: 3, child: search),
            for (final filter in filters) ...[
              SizedBox(width: spacing),
              Expanded(flex: 2, child: filter),
            ],
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          search,
          SizedBox(height: spacing),
          SmartHrResponsiveGrid(
            mobileColumns: filters.length >= 2 ? 2 : 1,
            tabletColumns: filters.length >= 2 ? 2 : 1,
            desktopColumns: filters.length,
            spacing: spacing,
            runSpacing: spacing,
            children: filters,
          ),
        ],
      );
    },
  );
}

/// Single-row Mon–Sun selector that fits all 7 days evenly on mobile screens.
class SmartHrWeekdayChipRow extends StatelessWidget {
  final List<String> labels;
  final Set<int> selectedDays;
  final void Function(int day, bool selected)? onToggle;
  final bool enabled;

  const SmartHrWeekdayChipRow({
    super.key,
    required this.labels,
    required this.selectedDays,
    required this.onToggle,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < labels.length; i++) ...[
          if (i > 0) const SizedBox(width: 4),
          Expanded(
            child: Builder(
              builder: (context) {
                final day = i + 1;
                final active = selectedDays.contains(day);
                return Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: enabled && onToggle != null
                        ? () => onToggle!(day, !active)
                        : null,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 36),
                      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
                      decoration: BoxDecoration(
                        color: active
                            ? const Color(0xFFDDEAFF)
                            : const Color(0xFFF6F9FF),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: active
                              ? SmartHrTheme.primary
                              : const Color(0xFFD6E3F5),
                          width: active ? 1.2 : 1,
                        ),
                      ),
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            labels[i],
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                              color: active ? SmartHrTheme.primary : SmartHrTheme.ink,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    ),
  );
}
