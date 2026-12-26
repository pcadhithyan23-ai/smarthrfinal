import 'package:flutter/material.dart';
import 'smarthr_new_tag.dart';
import 'smarthr_theme.dart';

/// Corporate module cards shared across SmartHr navigation hubs.
/// Only UI; actions are supplied by the existing role-aware pages.
class CorporateModuleTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;
  final Color accent;
  final VoidCallback onTap;
  final bool? isNew;
  const CorporateModuleTile({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    required this.accent,
    required this.onTap,
    this.isNew,
  });

  @override
  Widget build(BuildContext context) {
    final showNew = isNew ?? smartHrHasNewUpdate(title);
    return SmartHrHoverCard(
      onTap: onTap,
      accent: accent,
      borderRadius: 20,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              accent.withValues(alpha: SmartHrTheme.isDark(context) ? 0.08 : 0.045),
              Colors.transparent,
            ],
          ),
          border: Border(left: BorderSide(color: accent, width: 4)),
        ),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    accent.withValues(alpha: .16),
                    accent.withValues(alpha: .06),
                  ],
                ),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: accent.withValues(alpha: .24)),
              ),
              child: Icon(icon, color: accent, size: 24),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: SmartHrTheme.inkColor(context),
                          ),
                        ),
                      ),
                      if (showNew) ...[
                        const SizedBox(width: 6),
                        const SmartHrNewTag(compact: true),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    description,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.38,
                      color: SmartHrTheme.mutedInk(context),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: .10),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Icon(
                Icons.arrow_forward_ios_rounded,
                size: 13,
                color: accent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class CorporateModuleGrid extends StatelessWidget {
  final List<Widget> children;
  const CorporateModuleGrid({super.key, required this.children});
  @override
  Widget build(BuildContext context) => SmartHrResponsiveGrid(
    mobileColumns: 1,
    tabletColumns: 2,
    desktopColumns: 3,
    spacing: 12,
    runSpacing: 12,
    stretchLastRow: false,
    crossAxisAlignment: WrapCrossAlignment.start,
    children: [
      for (var index = 0; index < children.length; index++)
        SmartHrReveal(
          delayMs: (index % 6) * 45,
          travel: 10,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 112),
            child: children[index],
          ),
        ),
    ],
  );
}

/// Compact responsive corporate metrics; callers provide only fetched values.
class CorporateMetricStrip extends StatelessWidget {
  final List<CorporateMetricItem> items;
  const CorporateMetricStrip({super.key, required this.items});
  @override
  Widget build(BuildContext context) {
    final isDark = SmartHrTheme.isDark(context);
    return LayoutBuilder(
      builder: (context, bounds) {
        final columns = bounds.maxWidth >= 850
            ? 4
            : bounds.maxWidth >= 340
                ? 2
                : 1;
        final width = (bounds.maxWidth - 12 * (columns - 1)) / columns;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: items
              .map(
                (item) => Container(
                  width: width,
                  decoration: BoxDecoration(
                    color: SmartHrTheme.surface(context),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: SmartHrTheme.border(context)),
                    boxShadow: [
                      BoxShadow(
                        color: item.color.withValues(
                          alpha: isDark ? 0.14 : 0.07,
                        ),
                        blurRadius: 14,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            item.color.withValues(
                              alpha: isDark ? 0.08 : 0.04,
                            ),
                            Colors.transparent,
                          ],
                        ),
                        border: Border(
                          left: BorderSide(color: item.color, width: 4),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    item.value,
                                    maxLines: 1,
                                    style: TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w800,
                                      color: SmartHrTheme.inkColor(context),
                                      height: 1.15,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  item.label,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: SmartHrTheme.mutedInk(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.all(9),
                            decoration: BoxDecoration(
                              color: item.color.withValues(
                                alpha: isDark ? 0.20 : 0.11,
                              ),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(item.icon, size: 20, color: item.color),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              )
              .toList(),
        );
      },
    );
  }
}

class CorporateMetricItem {
  final String label;
  final String value;
  final IconData icon;
  final Color color;
  const CorporateMetricItem(this.label, this.value, this.icon, this.color);
}
