import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'smarthr_theme.dart';

class SmartHrChartSlice {
  final String label;
  final double value;
  final Color color;
  final String? valueText;

  const SmartHrChartSlice({
    required this.label,
    required this.value,
    required this.color,
    this.valueText,
  });
}

class SmartHrDonutChart extends StatefulWidget {
  final List<SmartHrChartSlice> slices;
  final String centerTitle;
  final String centerSubtitle;
  final double size;

  const SmartHrDonutChart({
    super.key,
    required this.slices,
    required this.centerTitle,
    required this.centerSubtitle,
    this.size = 166,
  });

  @override
  State<SmartHrDonutChart> createState() => _SmartHrDonutChartState();
}

class _SmartHrDonutChartState extends State<SmartHrDonutChart> {
  int? _selectedIndex;

  @override
  Widget build(BuildContext context) {
    final activeSlices =
        widget.slices.where((s) => s.value > 0).toList(growable: false);
    final total =
        activeSlices.fold<double>(0, (sum, item) => sum + item.value);
    final sel = (_selectedIndex != null &&
            _selectedIndex! >= 0 &&
            _selectedIndex! < activeSlices.length)
        ? activeSlices[_selectedIndex!]
        : null;

    final centerVal = sel != null
        ? (sel.valueText ?? sel.value.toStringAsFixed(sel.value == sel.value.roundToDouble() ? 0 : 1))
        : widget.centerTitle;
    final centerSub = sel != null
        ? '${sel.label} (${total > 0 ? ((sel.value / total) * 100).toStringAsFixed(0) : '0'}%)'
        : widget.centerSubtitle;

    return LayoutBuilder(
      builder: (context, bounds) {
        final wide = bounds.maxWidth >= 430;
        final donut = TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0, end: 1),
          duration: const Duration(milliseconds: 680),
          curve: Curves.easeOutCubic,
          builder: (context, progress, _) => SizedBox(
            width: widget.size,
            height: widget.size,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CustomPaint(
                  size: Size.square(widget.size),
                  painter: _SmartHrDonutPainter(
                    slices: activeSlices,
                    total: total,
                    progress: progress,
                    selectedIndex: _selectedIndex,
                    trackColor: SmartHrTheme.subtleSurface(context),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          centerVal,
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            color: sel?.color ?? SmartHrTheme.inkColor(context),
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        centerSub,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: SmartHrTheme.mutedInk(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );

        final legend = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < widget.slices.length; i++)
              Builder(
                builder: (context) {
                  final s = widget.slices[i];
                  final activeIdx = activeSlices.indexOf(s);
                  final selected =
                      activeIdx >= 0 && _selectedIndex == activeIdx;
                  final pct = total > 0 ? ((s.value / total) * 100) : 0.0;
                  final formatted = s.valueText ??
                      s.value.toStringAsFixed(
                        s.value == s.value.roundToDouble() ? 0 : 1,
                      );
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: activeIdx >= 0
                          ? () => setState(
                                () => _selectedIndex =
                                    selected ? null : activeIdx,
                              )
                          : null,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: selected
                              ? s.color.withValues(alpha: 0.14)
                              : SmartHrTheme.subtleSurface(context),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: selected
                                ? s.color
                                : SmartHrTheme.border(context),
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(
                                color: s.color,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                s.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '$formatted (${pct.toStringAsFixed(0)}%)',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: SmartHrTheme.inkColor(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
          ],
        );

        if (wide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              donut,
              const SizedBox(width: 18),
              Expanded(child: legend),
            ],
          );
        }
        return Column(
          children: [
            Center(child: donut),
            const SizedBox(height: 12),
            legend,
          ],
        );
      },
    );
  }
}

class _SmartHrDonutPainter extends CustomPainter {
  final List<SmartHrChartSlice> slices;
  final double total;
  final double progress;
  final int? selectedIndex;
  final Color trackColor;

  const _SmartHrDonutPainter({
    required this.slices,
    required this.total,
    required this.progress,
    required this.selectedIndex,
    required this.trackColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final baseStroke = size.width * 0.16;
    final radius = (size.shortestSide - baseStroke) / 2 - 4;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = baseStroke;
    canvas.drawCircle(center, radius, trackPaint);

    if (total <= 0 || slices.isEmpty) return;

    var start = -math.pi / 2;
    final gap = slices.length > 1 ? 0.035 : 0.0;
    for (var i = 0; i < slices.length; i++) {
      final slice = slices[i];
      final rawSweep = (slice.value / total) * (2 * math.pi) * progress;
      final sweep = math.max(0.0, rawSweep - gap);
      if (sweep > 0.001) {
        final isSel = selectedIndex == i;
        final paint = Paint()
          ..color = slice.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSel ? baseStroke + 4.5 : baseStroke
          ..strokeCap = StrokeCap.round;
        canvas.drawArc(rect, start + (gap / 2), sweep, false, paint);
      }
      start += rawSweep;
    }
  }

  @override
  bool shouldRepaint(covariant _SmartHrDonutPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.total != total ||
      oldDelegate.selectedIndex != selectedIndex ||
      oldDelegate.slices != slices ||
      oldDelegate.trackColor != trackColor;
}

class SmartHrBarChart extends StatelessWidget {
  final List<SmartHrChartSlice> bars;
  final double height;

  const SmartHrBarChart({
    super.key,
    required this.bars,
    this.height = 190,
  });

  @override
  Widget build(BuildContext context) {
    final maxVal = bars.fold<double>(
      1,
      (mx, b) => b.value > mx ? b.value : mx,
    );
    final isDark = SmartHrTheme.isDark(context);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: const Duration(milliseconds: 650),
      curve: Curves.easeOutCubic,
      builder: (context, progress, _) => SizedBox(
        height: height,
        child: LayoutBuilder(
          builder: (context, bounds) {
            final barAreaHeight = height - 48;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < bars.length; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              bars[i].valueText ??
                                  bars[i].value.toStringAsFixed(
                                    bars[i].value == bars[i].value.roundToDouble()
                                        ? 0
                                        : 1,
                                  ),
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: SmartHrTheme.inkColor(context),
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Container(
                            height: barAreaHeight,
                            alignment: Alignment.bottomCenter,
                            decoration: BoxDecoration(
                              color: isDark
                                  ? SmartHrTheme.darkSubtleSurface
                                  : const Color(0xFFF3F7FE),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: FractionallySizedBox(
                              widthFactor: 0.78,
                              heightFactor: ((bars[i].value / maxVal) * progress)
                                  .clamp(0.04, 1.0),
                              child: Container(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.bottomCenter,
                                    end: Alignment.topCenter,
                                    colors: [
                                      bars[i].color.withValues(alpha: 0.78),
                                      bars[i].color,
                                    ],
                                  ),
                                  borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(9),
                                    bottom: Radius.circular(4),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            bars[i].label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: SmartHrTheme.mutedInk(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class SmartHrAnalyticsCard extends StatefulWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final List<SmartHrChartSlice> slices;
  final String centerTitle;
  final String centerSubtitle;

  const SmartHrAnalyticsCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.slices,
    required this.centerTitle,
    required this.centerSubtitle,
  });

  @override
  State<SmartHrAnalyticsCard> createState() => _SmartHrAnalyticsCardState();
}

class _SmartHrAnalyticsCardState extends State<SmartHrAnalyticsCard> {
  bool _barMode = false;

  @override
  Widget build(BuildContext context) {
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
                    color: SmartHrTheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(
                    widget.icon,
                    size: 19,
                    color: SmartHrTheme.isDark(context)
                        ? SmartHrTheme.darkPrimary
                        : SmartHrTheme.primary,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        widget.subtitle,
                        style: TextStyle(
                          fontSize: 12,
                          color: SmartHrTheme.mutedInk(context),
                        ),
                      ),
                    ],
                  ),
                ),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(
                      value: false,
                      icon: Icon(Icons.pie_chart_outline, size: 16),
                    ),
                    ButtonSegment(
                      value: true,
                      icon: Icon(Icons.bar_chart_rounded, size: 16),
                    ),
                  ],
                  selected: {_barMode},
                  onSelectionChanged: (v) =>
                      setState(() => _barMode = v.first),
                  showSelectedIcon: false,
                  style: const ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              child: _barMode
                  ? SmartHrBarChart(
                      key: const ValueKey('bars'),
                      bars: widget.slices,
                    )
                  : SmartHrDonutChart(
                      key: const ValueKey('donut'),
                      slices: widget.slices,
                      centerTitle: widget.centerTitle,
                      centerSubtitle: widget.centerSubtitle,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}


class SmartHrShiftProgressRing extends StatelessWidget {
  final DateTime clockIn;
  final DateTime? shiftStart;
  final DateTime? shiftEnd;
  final String shiftLabel;
  final String? punchInText;
  final bool showShiftLabel;
  final bool offOrHoliday;
  final bool is24h;

  const SmartHrShiftProgressRing({
    super.key,
    required this.clockIn,
    required this.shiftStart,
    required this.shiftEnd,
    required this.shiftLabel,
    this.punchInText,
    this.showShiftLabel = true,
    required this.offOrHoliday,
    this.is24h = false,
  });

  static String _fmtHms(Duration d) {
    final s = d.isNegative ? 0 : d.inSeconds;
    final h = (s ~/ 3600).toString().padLeft(2, '0');
    final m = ((s % 3600) ~/ 60).toString().padLeft(2, '0');
    final sec = (s % 60).toString().padLeft(2, '0');
    return '$h:$m:$sec';
  }

  static String _fmtHm(Duration d) {
    final m = d.inMinutes.abs();
    final h = m ~/ 60;
    final rem = m % 60;
    if (h == 0) return '${rem}m';
    if (rem == 0) return '${h}h';
    return '${h}h ${rem}m';
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final elapsed = now.isAfter(clockIn) ? now.difference(clockIn) : Duration.zero;
    final hasTarget = !offOrHoliday &&
        shiftStart != null &&
        shiftEnd != null &&
        shiftEnd!.isAfter(shiftStart!);
    final totalTarget =
        hasTarget ? shiftEnd!.difference(shiftStart!) : const Duration(hours: 8);
    final rawRatio = totalTarget.inSeconds > 0
        ? elapsed.inSeconds / totalTarget.inSeconds
        : 0.0;
    final progress = rawRatio.clamp(0.0, 1.0);
    final remaining = hasTarget ? shiftEnd!.difference(now) : Duration.zero;
    final isOvertime = hasTarget && remaining.isNegative;
    final isDark = SmartHrTheme.isDark(context);

    final accentColor = isOvertime
        ? const Color(0xFFF59E0B)
        : offOrHoliday
            ? const Color(0xFF0EA5E9)
            : const Color(0xFF16A34A);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark
            ? SmartHrTheme.darkSubtleSurface
            : accentColor.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: accentColor.withValues(alpha: isDark ? 0.42 : 0.24),
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 82,
            height: 82,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CustomPaint(
                  size: const Size.square(82),
                  painter: _ShiftRingPainter(
                    progress: progress,
                    accent: accentColor,
                    track: isDark
                        ? const Color(0xFF233556)
                        : accentColor.withValues(alpha: 0.16),
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      hasTarget ? '${(progress * 100).round()}%' : 'LIVE',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                        color: accentColor,
                      ),
                    ),
                    Text(
                      is24h ? '24h' : (isOvertime ? 'Extra' : 'Shift'),
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: SmartHrTheme.mutedInk(context),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    SmartHrLivePulse(color: accentColor, size: 7),
                    const SizedBox(width: 6),
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'On Duty • ${_fmtHms(elapsed)}',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: SmartHrTheme.inkColor(context),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  hasTarget
                      ? (isOvertime
                          ? 'Scheduled shift complete • +${_fmtHm(remaining)} beyond shift end'
                          : '${_fmtHm(remaining)} remaining of ${_fmtHm(totalTarget)} shift')
                      : (offOrHoliday
                          ? 'Working on weekly off / holiday • Overtime eligible'
                          : 'Target ${_fmtHm(totalTarget)} • No fixed shift assigned today'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: SmartHrTheme.mutedInk(context),
                  ),
                ),
                if (punchInText != null && punchInText!.trim().isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    punchInText!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: accentColor,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ] else if (showShiftLabel && hasTarget) ...[
                  const SizedBox(height: 4),
                  Text(
                    shiftLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: accentColor,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ShiftRingPainter extends CustomPainter {
  final double progress;
  final Color accent;
  final Color track;

  const _ShiftRingPainter({
    required this.progress,
    required this.accent,
    required this.track,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    const stroke = 8.0;
    final radius = (size.shortestSide - stroke) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = track
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke,
    );

    if (progress <= 0.001) return;
    canvas.drawArc(
      rect,
      -math.pi / 2,
      2 * math.pi * progress,
      false,
      Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _ShiftRingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.accent != accent ||
      oldDelegate.track != track;
}
