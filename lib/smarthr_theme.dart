import 'package:flutter/material.dart';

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
        TargetPlatform.android: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.iOS: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.windows: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.macOS: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.linux: FadeUpwardsPageTransitionsBuilder(),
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
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 10,
        shadowColor: const Color(0x1F0F294A),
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
          borderRadius: BorderRadius.circular(22),
          side: const BorderSide(color: Color(0xFFD6E3F5)),
        ),
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 10,
        headerBackgroundColor: primary,
        headerForegroundColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: const BorderSide(color: Color(0xFFD6E3F5)),
        ),
      ),
      timePickerTheme: TimePickerThemeData(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: const BorderSide(color: Color(0xFFD6E3F5)),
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
        headingTextStyle: const TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 13,
          color: ink,
        ),
        dataTextStyle: const TextStyle(fontSize: 13, color: Color(0xFF1E293B)),
        dividerThickness: 0.7,
        horizontalMargin: 16,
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
            width: 340, height: 340,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(colors: [Color(0x25263F7B), Color(0x00263F7B)]),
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
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(22),
      gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF072D61), Color(0xFF0756B8), Color(0xFF1482DB)]),
      boxShadow: const [BoxShadow(color: Color(0x2007479E), blurRadius: 20, offset: Offset(0, 8))],
    ),
    child: Row(children: [
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: .16),
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: Colors.white.withValues(alpha: .22)),
        ),
        child: Icon(icon, color: Colors.white, size: 26),
      ),
      const SizedBox(width: 15),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800, letterSpacing: -0.3)),
        const SizedBox(height: 3),
        Text(subtitle, style: const TextStyle(color: Color(0xFFE0EAFF), fontSize: 12.5)),
      ])),
    ]),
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
    duration: Duration(milliseconds: 340 + delayMs),
    curve: Curves.easeOutCubic,
    builder: (context, value, content) {
      final progress = delayMs == 0
          ? value
          : ((value * (340 + delayMs) - delayMs) / 340).clamp(0.0, 1.0);
      return Opacity(
        opacity: progress,
        child: Transform.translate(
          offset: Offset(0, travel * (1 - progress)),
          child: content,
        ),
      );
    },
    child: child,
  );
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
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFF0F5FF),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(icon, size: 28, color: SmartHrTheme.primary),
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
  );
}
