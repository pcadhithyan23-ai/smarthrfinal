import 'dart:ui';
import 'package:flutter/material.dart';

/// Disposes text controllers (or any ChangeNotifier) that were handed to a
/// dialog, but only after the dialog's exit transition has completely
/// finished.
///
/// Calling `controller.dispose()` right after `await showDialog(...)` returns
/// is unsafe: the route is popped, yet the dialog is still on screen while it
/// animates out. Its TextFields keep using the controller, which raises
/// "A TextEditingController was used after being disposed" and then cascades
/// into dirty-widget / `_dependents.isEmpty` / duplicate-key framework errors.
void smarthrDisposeLater(Iterable<ChangeNotifier> notifiers) {
  final items = List<ChangeNotifier>.of(notifiers, growable: false);
  Future<void>.delayed(const Duration(milliseconds: 800), () {
    for (final item in items) {
      try {
        item.dispose();
      } catch (_) {
        // Already disposed elsewhere; nothing more to release.
      }
    }
  });
}

/// Consistent icon-badge header for SmartHr dialogs.
class SmartHrDialogHeader extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Color accent;
  final Widget? trailing;

  const SmartHrDialogHeader({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.accent = const Color(0xFF0756B8),
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.11),
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: accent.withValues(alpha: 0.22)),
              ),
              child: Icon(icon, size: 22, color: accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                      color: Theme.of(context).brightness == Brightness.dark
                          ? const Color(0xFFF1F5F9)
                          : const Color(0xFF10294B),
                    ),
                  ),
                  if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: Theme.of(context).brightness == Brightness.dark
                            ? const Color(0xFF94A3B8)
                            : const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 8), trailing!],
          ],
        ),
        const SizedBox(height: 12),
        Divider(
          height: 1,
          color: Theme.of(context).brightness == Brightness.dark
              ? const Color(0xFF263859)
              : const Color(0xFFE7EFFA),
        ),
      ],
    );
  }
}

/// Structured key-value summary panel inside confirmation dialogs.
class SmartHrDialogInfoCard extends StatelessWidget {
  final List<(String, String)> rows;
  final Color? backgroundColor;
  final Color? borderColor;

  const SmartHrDialogInfoCard({
    super.key,
    required this.rows,
    this.backgroundColor,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = backgroundColor ??
        (isDark ? const Color(0xFF192844) : const Color(0xFFF3F7FF));
    final border = borderColor ??
        (isDark ? const Color(0xFF263859) : const Color(0xFFDCE7F5));
    final labelColor =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final valueColor =
        isDark ? const Color(0xFFF1F5F9) : const Color(0xFF10294B);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 74, maxWidth: 112),
                  child: Text(
                    rows[i].$1,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: labelColor,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    rows[i].$2,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: valueColor,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Displays a frosted-glass backdrop dialog with a crisp pop-in spring
/// animation (`BackdropFilter` blur + scale + fade).
Future<T?> showSmartHrGlassDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: const Color(0x5A061A38),
    transitionDuration: const Duration(milliseconds: 240),
    pageBuilder: (dialogContext, _, __) => builder(dialogContext),
    transitionBuilder: (dialogContext, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutBack,
        reverseCurve: Curves.easeInCubic,
      );
      final fade = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOut,
      );
      return Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: FadeTransition(
                opacity: fade,
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 7, sigmaY: 7),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
          FadeTransition(
            opacity: fade,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
              child: child,
            ),
          ),
        ],
      );
    },
  );
}

/// Responsive width wrapper with smooth pop-in entrance so dialogs remain
/// crisp on mobile and desktop.
class SmartHrDialogWidth extends StatelessWidget {
  final Widget child;
  final double maxWidth;

  const SmartHrDialogWidth({
    super.key,
    required this.child,
    this.maxWidth = 480,
  });

  @override
  Widget build(BuildContext context) {
    final width = (MediaQuery.of(context).size.width - 56)
        .clamp(280.0, maxWidth)
        .toDouble();
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.95, end: 1.0),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      builder: (context, scale, content) {
        final alpha = ((scale - 0.95) / 0.05).clamp(0.0, 1.0);
        return Opacity(
          opacity: alpha,
          child: Transform.scale(scale: scale, child: content),
        );
      },
      child: SizedBox(width: width, child: child),
    );
  }
}

/// Soft notice strip for cautions or audit notes inside dialogs.
class SmartHrDialogNotice extends StatelessWidget {
  final String text;
  final Color accent;
  final IconData icon;

  const SmartHrDialogNotice({
    super.key,
    required this.text,
    this.accent = const Color(0xFF0756B8),
    this.icon = Icons.info_outline_rounded,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.2)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 17, color: accent),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.4,
                color: accent == const Color(0xFF0756B8)
                    ? (Theme.of(context).brightness == Brightness.dark
                        ? const Color(0xFFCBD5E1)
                        : const Color(0xFF1E3A5F))
                    : accent,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Outer dialog padding tuned so employee-list and bulk dialogs use more
/// screen width and height while staying comfortably clear of screen edges.
const EdgeInsets smartHrDialogInsetPadding = EdgeInsets.symmetric(
  horizontal: 16,
  vertical: 16,
);

/// Computes a generous responsive dialog size for employee lists and bulk tools.
Size smartHrBulkDialogSize(
  BuildContext context, {
  double maxWidth = 840,
  double maxHeight = 760,
}) {
  final screen = MediaQuery.of(context).size;
  return Size(
    (screen.width - 32).clamp(290.0, maxWidth).toDouble(),
    (screen.height * 0.88).clamp(380.0, maxHeight).toDouble(),
  );
}

/// Single scrollable container for dialogs containing filter controls above an
/// employee list so users scroll vertically through all employees smoothly
/// instead of being squeezed into a short inner list box.
class SmartHrDialogScrollView extends StatefulWidget {
  final List<Widget> slivers;

  const SmartHrDialogScrollView({
    super.key,
    required this.slivers,
  });

  @override
  State<SmartHrDialogScrollView> createState() =>
      _SmartHrDialogScrollViewState();
}

class _SmartHrDialogScrollViewState extends State<SmartHrDialogScrollView> {
  final ScrollController _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scrollbar(
      controller: _controller,
      thumbVisibility: true,
      child: CustomScrollView(
        controller: _controller,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: widget.slivers,
      ),
    );
  }
}
