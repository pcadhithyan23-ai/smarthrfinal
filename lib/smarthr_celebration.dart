import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Metadata describing an available app-wide celebration decoration theme.
class SmartHrCelebrationSpec {
  final String key;
  final String label;
  final String subtitle;
  final String defaultGreeting;
  final IconData icon;
  final Color accent;
  final List<Color> palette;

  const SmartHrCelebrationSpec({
    required this.key,
    required this.label,
    required this.subtitle,
    required this.defaultGreeting,
    required this.icon,
    required this.accent,
    required this.palette,
  });
}

const List<SmartHrCelebrationSpec> smartHrCelebrationThemes = [
  SmartHrCelebrationSpec(
    key: 'none',
    label: 'Off',
    subtitle: 'No decoration active',
    defaultGreeting: '',
    icon: Icons.visibility_off_outlined,
    accent: Color(0xFF64748B),
    palette: [],
  ),
  SmartHrCelebrationSpec(
    key: 'new_year',
    label: 'New Year',
    subtitle: 'Fireworks & gold confetti',
    defaultGreeting: 'Happy New Year!',
    icon: Icons.auto_awesome_rounded,
    accent: Color(0xFF0756B8),
    palette: [
      Color(0xFFF59E0B),
      Color(0xFF38BDF8),
      Color(0xFFEC4899),
      Color(0xFF10B981),
      Color(0xFFFDE047),
    ],
  ),
  SmartHrCelebrationSpec(
    key: 'diwali',
    label: 'Diwali',
    subtitle: 'Warm lights & golden sparkles',
    defaultGreeting: 'Happy Diwali!',
    icon: Icons.flare_rounded,
    accent: Color(0xFFEA580C),
    palette: [
      Color(0xFFF59E0B),
      Color(0xFFEA580C),
      Color(0xFFFDE047),
      Color(0xFFFB7185),
    ],
  ),
  SmartHrCelebrationSpec(
    key: 'christmas',
    label: 'Christmas',
    subtitle: 'Snowfall & festive lights',
    defaultGreeting: 'Merry Christmas!',
    icon: Icons.ac_unit_rounded,
    accent: Color(0xFFDC2626),
    palette: [
      Color(0xFFFFFFFF),
      Color(0xFFE0F2FE),
      Color(0xFFDC2626),
      Color(0xFF16A34A),
      Color(0xFFFBBF24),
    ],
  ),
  SmartHrCelebrationSpec(
    key: 'onam',
    label: 'Onam / Festival',
    subtitle: 'Flower petals & festive gold',
    defaultGreeting: 'Happy Onam!',
    icon: Icons.local_florist_rounded,
    accent: Color(0xFFD97706),
    palette: [
      Color(0xFFF59E0B),
      Color(0xFFF97316),
      Color(0xFFEC4899),
      Color(0xFF10B981),
      Color(0xFFFACC15),
    ],
  ),
  SmartHrCelebrationSpec(
    key: 'confetti',
    label: 'Celebration',
    subtitle: 'Vibrant confetti shower',
    defaultGreeting: 'Let’s Celebrate!',
    icon: Icons.celebration_rounded,
    accent: Color(0xFF7C3AED),
    palette: [
      Color(0xFF0756B8),
      Color(0xFF10B981),
      Color(0xFFF59E0B),
      Color(0xFF7C3AED),
      Color(0xFFEC4899),
    ],
  ),
];

SmartHrCelebrationSpec smartHrCelebrationSpecFor(String key) {
  for (final spec in smartHrCelebrationThemes) {
    if (spec.key == key) return spec;
  }
  return smartHrCelebrationThemes.first;
}

/// Active celebration settings loaded from Supabase `app_celebration_settings`.
class SmartHrCelebrationConfig {
  final String themeKey;
  final String greetingText;
  final int durationSeconds;
  final String displayMode; // 'once' | 'every_open' | 'always'
  final DateTime? expiresAt;
  final String activationId;

  const SmartHrCelebrationConfig({
    this.themeKey = 'none',
    this.greetingText = '',
    this.durationSeconds = 8,
    this.displayMode = 'once',
    this.expiresAt,
    this.activationId = '',
  });

  factory SmartHrCelebrationConfig.fromMap(Map<String, dynamic> map) {
    final key = '${map['theme_key'] ?? 'none'}'.trim();
    final spec = smartHrCelebrationSpecFor(key);
    final rawGreeting = '${map['greeting_text'] ?? ''}'.trim();
    final rawDuration = (map['duration_seconds'] as num?)?.toInt() ?? 8;
    final mode = '${map['display_mode'] ?? 'once'}'.trim();
    final exp = map['expires_at'] != null
        ? DateTime.tryParse('${map['expires_at']}')
        : null;
    return SmartHrCelebrationConfig(
      themeKey: spec.key,
      greetingText: rawGreeting.isNotEmpty ? rawGreeting : spec.defaultGreeting,
      durationSeconds: rawDuration.clamp(3, 120),
      displayMode: (mode == 'every_open' || mode == 'always') ? mode : 'once',
      expiresAt: exp,
      activationId: '${map['activation_id'] ?? ''}'.trim(),
    );
  }

  bool get isActive {
    if (themeKey == 'none') return false;
    if (expiresAt != null && !expiresAt!.isAfter(DateTime.now())) {
      return false;
    }
    return true;
  }
}

/// Reads the workspace celebration config safely (returns null if table is not created yet).
Future<SmartHrCelebrationConfig?> fetchSmartHrCelebrationConfig(
  SupabaseClient client,
) async {
  try {
    final row = await client
        .from('app_celebration_settings')
        .select(
          'theme_key,greeting_text,duration_seconds,display_mode,expires_at,activation_id',
        )
        .eq('id', 1)
        .maybeSingle()
        .timeout(const Duration(seconds: 6));
    if (row == null) return const SmartHrCelebrationConfig();
    return SmartHrCelebrationConfig.fromMap(Map<String, dynamic>.from(row));
  } catch (_) {
    return null;
  }
}

/// Non-blocking animated celebration overlay supporting Christmas, Diwali,
/// New Year, Onam/Festival petals, and Confetti themes.
class SmartHrCelebrationOverlay extends StatefulWidget {
  final SmartHrCelebrationConfig config;
  final VoidCallback? onCompleted;

  const SmartHrCelebrationOverlay({
    super.key,
    required this.config,
    this.onCompleted,
  });

  @override
  State<SmartHrCelebrationOverlay> createState() =>
      _SmartHrCelebrationOverlayState();
}

class _SmartHrCelebrationOverlayState extends State<SmartHrCelebrationOverlay>
    with TickerProviderStateMixin {
  late final AnimationController _loopController;
  late final AnimationController _fadeController;
  final List<_CelebrationParticle> _particles = [];
  bool _exiting = false;
  int _runToken = 0;

  @override
  void initState() {
    super.initState();
    _loopController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    )..repeat();
    _fadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
      reverseDuration: const Duration(milliseconds: 700),
    );
    _seedParticles();
    _startRun();
  }

  @override
  void didUpdateWidget(covariant SmartHrCelebrationOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.config.themeKey != widget.config.themeKey ||
        oldWidget.config.activationId != widget.config.activationId ||
        oldWidget.config.durationSeconds != widget.config.durationSeconds ||
        oldWidget.config.displayMode != widget.config.displayMode) {
      _seedParticles();
      _startRun();
    }
  }

  void _seedParticles() {
    _particles.clear();
    final rng = math.Random(widget.config.themeKey.hashCode ^ 0x5A3F);
    final spec = smartHrCelebrationSpecFor(widget.config.themeKey);
    final palette = spec.palette.isEmpty
        ? const [Color(0xFF0756B8), Color(0xFFF59E0B)]
        : spec.palette;
    final count = widget.config.themeKey == 'christmas' ? 56 : 52;
    for (var i = 0; i < count; i++) {
      _particles.add(_CelebrationParticle(
        x: rng.nextDouble(),
        yOffset: rng.nextDouble(),
        speed: 0.35 + rng.nextDouble() * 0.75,
        size: 3.5 + rng.nextDouble() * 6.0,
        driftFreq: 1.0 + rng.nextDouble() * 2.2,
        driftAmp: 0.015 + rng.nextDouble() * 0.03,
        phase: rng.nextDouble() * math.pi * 2,
        spin: (rng.nextDouble() - 0.5) * 6.0,
        color: palette[i % palette.length],
        shapeSeed: i,
      ));
    }
  }

  Future<void> _startRun() async {
    final token = ++_runToken;
    _exiting = false;
    _fadeController.forward(from: 0);
    if (widget.config.displayMode == 'always') return;
    final holdMs = math.max(1500, widget.config.durationSeconds * 1000 - 700);
    await Future<void>.delayed(Duration(milliseconds: holdMs));
    if (!mounted || token != _runToken || _exiting) return;
    _exiting = true;
    await _fadeController.reverse();
    if (!mounted || token != _runToken) return;
    widget.onCompleted?.call();
  }

  @override
  void dispose() {
    _runToken++;
    _loopController.dispose();
    _fadeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final spec = smartHrCelebrationSpecFor(widget.config.themeKey);
    if (!widget.config.isActive) return const SizedBox.shrink();
    final greeting = widget.config.greetingText.trim();
    return IgnorePointer(
      ignoring: true,
      child: RepaintBoundary(
        child: FadeTransition(
          opacity: _fadeController,
          child: Stack(
            fit: StackFit.expand,
            children: [
              AnimatedBuilder(
                animation: _loopController,
                builder: (_, __) => CustomPaint(
                  painter: _CelebrationPainter(
                    themeKey: widget.config.themeKey,
                    progress: _loopController.value,
                    particles: _particles,
                    palette: spec.palette,
                  ),
                ),
              ),
              if (greeting.isNotEmpty)
                Positioned(
                  top: MediaQuery.paddingOf(context).top + 12,
                  left: 16,
                  right: 16,
                  child: Center(
                    child: Material(
                      type: MaterialType.transparency,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xECFFFFFF),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: spec.accent.withValues(alpha: 0.35),
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: spec.accent.withValues(alpha: 0.18),
                              blurRadius: 16,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(spec.icon, size: 16, color: spec.accent),
                            const SizedBox(width: 7),
                            Flexible(
                              child: Text(
                                greeting,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: spec.accent,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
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

class _CelebrationParticle {
  final double x;
  final double yOffset;
  final double speed;
  final double size;
  final double driftFreq;
  final double driftAmp;
  final double phase;
  final double spin;
  final Color color;
  final int shapeSeed;

  const _CelebrationParticle({
    required this.x,
    required this.yOffset,
    required this.speed,
    required this.size,
    required this.driftFreq,
    required this.driftAmp,
    required this.phase,
    required this.spin,
    required this.color,
    required this.shapeSeed,
  });
}

class _CelebrationPainter extends CustomPainter {
  final String themeKey;
  final double progress;
  final List<_CelebrationParticle> particles;
  final List<Color> palette;

  const _CelebrationPainter({
    required this.themeKey,
    required this.progress,
    required this.particles,
    required this.palette,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    // Top festive light garland for festive themes
    if (themeKey == 'christmas' ||
        themeKey == 'diwali' ||
        themeKey == 'new_year' ||
        themeKey == 'onam') {
      _paintTopGarland(canvas, size);
    }

    if (themeKey == 'new_year') {
      _paintFireworkBursts(canvas, size);
    }

    for (final p in particles) {
      final t = (progress * p.speed + p.yOffset) % 1.0;
      final sway = math.sin(progress * math.pi * 2 * p.driftFreq + p.phase) *
          p.driftAmp *
          size.width;
      final px = (p.x * size.width + sway).clamp(0.0, size.width);

      // Diwali warm lights rise gracefully upward; other themes drift downward
      final isRising = themeKey == 'diwali' && p.shapeSeed.isEven;
      final py = isRising ? (1.05 - t * 1.1) * size.height : (t * 1.1 - 0.05) * size.height;
      final edgeAlpha = (py < 40
              ? (py / 40).clamp(0.0, 1.0)
              : (py > size.height - 60
                  ? ((size.height - py) / 60).clamp(0.0, 1.0)
                  : 1.0)) *
          0.9;
      if (edgeAlpha <= 0.02) continue;

      if (themeKey == 'christmas') {
        _paintSnowflake(canvas, Offset(px, py), p, edgeAlpha);
      } else if (themeKey == 'diwali') {
        _paintDiwaliSparkle(canvas, Offset(px, py), p, edgeAlpha);
      } else if (themeKey == 'onam') {
        _paintPetal(canvas, Offset(px, py), p, edgeAlpha);
      } else {
        _paintConfetti(canvas, Offset(px, py), p, edgeAlpha);
      }
    }
  }

  void _paintTopGarland(Canvas canvas, Size size) {
    final garlandColors = themeKey == 'diwali'
        ? const [Color(0xFFFDE047), Color(0xFFF59E0B), Color(0xFFFB923C)]
        : themeKey == 'christmas'
            ? const [Color(0xFFEF4444), Color(0xFF22C55E), Color(0xFFFACC15), Color(0xFF38BDF8)]
            : palette;
    if (garlandColors.isEmpty) return;

    final bulbCount = math.max(10, (size.width / 46).round());
    final cordPaint = Paint()
      ..color = const Color(0x330F294A)
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;

    final path = Path();
    for (var i = 0; i <= bulbCount; i++) {
      final x = (i / bulbCount) * size.width;
      final sag = (i % 2 == 0) ? 4.0 : 12.0;
      if (i == 0) {
        path.moveTo(x, sag);
      } else {
        final prevX = ((i - 1) / bulbCount) * size.width;
        path.quadraticBezierTo((prevX + x) / 2, 16, x, sag);
      }
    }
    canvas.drawPath(path, cordPaint);

    for (var i = 1; i < bulbCount; i++) {
      final x = (i / bulbCount) * size.width;
      final y = (i % 2 == 0) ? 5.5 : 13.5;
      final twinkle =
          0.55 + 0.45 * math.sin(progress * math.pi * 4 + i * 0.9);
      final c = garlandColors[i % garlandColors.length];
      canvas.drawCircle(
        Offset(x, y),
        8.0,
        Paint()
          ..color = c.withValues(alpha: 0.24 * twinkle)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
      canvas.drawCircle(
        Offset(x, y),
        3.1,
        Paint()..color = c.withValues(alpha: 0.85 * twinkle),
      );
    }
  }

  void _paintSnowflake(
    Canvas canvas,
    Offset center,
    _CelebrationParticle p,
    double alpha,
  ) {
    final c = p.shapeSeed % 5 == 0
        ? const Color(0xFFBAE6FD)
        : Colors.white;
    canvas.drawCircle(
      center,
      p.size * 0.65,
      Paint()
        ..color = const Color(0xFF0756B8).withValues(alpha: 0.12 * alpha)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );
    if (p.shapeSeed % 3 == 0) {
      final paint = Paint()
        ..color = c.withValues(alpha: 0.92 * alpha)
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round;
      final r = p.size * 0.72;
      final angle = progress * p.spin;
      for (var k = 0; k < 3; k++) {
        final a = angle + k * (math.pi / 3);
        final dx = math.cos(a) * r;
        final dy = math.sin(a) * r;
        canvas.drawLine(
          Offset(center.dx - dx, center.dy - dy),
          Offset(center.dx + dx, center.dy + dy),
          paint,
        );
      }
    } else {
      canvas.drawCircle(
        center,
        p.size * 0.45,
        Paint()..color = c.withValues(alpha: 0.88 * alpha),
      );
    }
  }

  void _paintDiwaliSparkle(
    Canvas canvas,
    Offset center,
    _CelebrationParticle p,
    double alpha,
  ) {
    final twinkle = 0.6 + 0.4 * math.sin(progress * math.pi * 6 + p.phase);
    canvas.drawCircle(
      center,
      p.size * 1.15,
      Paint()
        ..color = p.color.withValues(alpha: 0.25 * alpha * twinkle)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );
    if (p.shapeSeed.isOdd) {
      final paint = Paint()
        ..color = p.color.withValues(alpha: 0.9 * alpha * twinkle)
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round;
      final r = p.size * 0.8;
      canvas.drawLine(Offset(center.dx - r, center.dy), Offset(center.dx + r, center.dy), paint);
      canvas.drawLine(Offset(center.dx, center.dy - r), Offset(center.dx, center.dy + r), paint);
    } else {
      canvas.drawCircle(
        center,
        p.size * 0.48,
        Paint()..color = p.color.withValues(alpha: 0.85 * alpha * twinkle),
      );
    }
  }

  void _paintPetal(
    Canvas canvas,
    Offset center,
    _CelebrationParticle p,
    double alpha,
  ) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(progress * p.spin + p.phase);
    final rect = Rect.fromCenter(
      center: Offset.zero,
      width: p.size * 1.4,
      height: p.size * 0.78,
    );
    canvas.drawOval(
      rect,
      Paint()..color = p.color.withValues(alpha: 0.85 * alpha),
    );
    canvas.restore();
  }

  void _paintConfetti(
    Canvas canvas,
    Offset center,
    _CelebrationParticle p,
    double alpha,
  ) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(progress * p.spin + p.phase);
    final tilt = math.cos(progress * math.pi * 6 + p.phase).abs().clamp(0.35, 1.0);
    if (p.shapeSeed % 4 == 0) {
      canvas.drawCircle(
        Offset.zero,
        p.size * 0.42,
        Paint()..color = p.color.withValues(alpha: 0.88 * alpha),
      );
    } else {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset.zero,
            width: p.size * 1.25,
            height: p.size * 0.56 * tilt,
          ),
          const Radius.circular(2),
        ),
        Paint()..color = p.color.withValues(alpha: 0.88 * alpha),
      );
    }
    canvas.restore();
  }

  void _paintFireworkBursts(Canvas canvas, Size size) {
    const origins = [
      Offset(0.18, 0.22),
      Offset(0.82, 0.24),
      Offset(0.50, 0.16),
    ];
    for (var b = 0; b < origins.length; b++) {
      final cycle = (progress * 2.0 + b * 0.34) % 1.0;
      if (cycle > 0.78) continue;
      final norm = cycle / 0.78;
      final radius = 14.0 + norm * 62.0;
      final alpha = (1.0 - norm) * 0.85;
      final origin = Offset(
        origins[b].dx * size.width,
        origins[b].dy * size.height,
      );
      final c = palette.isNotEmpty
          ? palette[b % palette.length]
          : const Color(0xFFF59E0B);
      final paint = Paint()
        ..color = c.withValues(alpha: alpha)
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round;
      for (var r = 0; r < 12; r++) {
        final a = r * (math.pi * 2 / 12);
        final inner = radius * 0.55;
        canvas.drawLine(
          Offset(origin.dx + math.cos(a) * inner, origin.dy + math.sin(a) * inner),
          Offset(origin.dx + math.cos(a) * radius, origin.dy + math.sin(a) * radius),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CelebrationPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.themeKey != themeKey;
}
