import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'celebration_event.dart';
import 'celebration_registry.dart';

/// Provides the active IST celebration event (if any and enabled) to
/// descendants such as `HomeScreen`'s header.
class CelebrationScope extends InheritedWidget {
  const CelebrationScope({
    super.key,
    required this.todayEvent,
    required super.child,
  });

  final CelebrationEvent? todayEvent;

  static CelebrationEvent? todayEventOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<CelebrationScope>()
        ?.todayEvent;
  }

  @override
  bool updateShouldNotify(covariant CelebrationScope oldWidget) {
    return oldWidget.todayEvent?.id != todayEvent?.id ||
        oldWidget.todayEvent?.title != todayEvent?.title;
  }
}

/// Full-screen, strictly non-blocking visual celebration layer mounted above
/// the app's navigator via `MaterialApp.builder`.
///
/// Uses [IgnorePointer] so every tap, scroll, and navigation action passes
/// through uninterrupted while the 5-second festive animation plays.
class CelebrationOverlay extends StatefulWidget {
  const CelebrationOverlay({
    super.key,
    required this.enabled,
    required this.child,
    this.nowProvider,
  });

  final bool enabled;
  final Widget child;

  /// Optional clock override for deterministic tests.
  final DateTime Function()? nowProvider;

  @override
  State<CelebrationOverlay> createState() => _CelebrationOverlayState();
}

class _CelebrationOverlayState extends State<CelebrationOverlay>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _controller;
  Timer? _midnightTimer;
  CelebrationEvent? _todayEvent;
  CelebrationEvent? _activeEvent;
  List<_Particle> _particles = const [];
  List<_FireworkBurst> _bursts = const [];
  List<_AmbientSparkle> _sparkles = const [];
  String? _lastTriggeredDateKey;
  bool _wasBackgrounded = false;

  DateTime _now() => (widget.nowProvider ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 5000),
    )..addStatusListener(_onAnimationStatus);
    WidgetsBinding.instance.addObserver(this);
    _scheduleMidnightTimer();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _triggerIfEligible();
    });
  }

  void _clearCelebration({bool clearTodayEvent = false}) {
    _controller.stop();
    _controller.reset();
    if (_activeEvent != null || (clearTodayEvent && _todayEvent != null)) {
      setState(() {
        _activeEvent = null;
        if (clearTodayEvent) _todayEvent = null;
        _particles = const [];
        _bursts = const [];
        _sparkles = const [];
      });
    }
  }

  @override
  void didUpdateWidget(covariant CelebrationOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled) {
      _clearCelebration(clearTodayEvent: true);
    } else if (!oldWidget.enabled && widget.enabled) {
      _triggerIfEligible();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _wasBackgrounded = true;
    } else if (state == AppLifecycleState.resumed) {
      _scheduleMidnightTimer();
      if (_wasBackgrounded) {
        _wasBackgrounded = false;
        _triggerIfEligible();
      }
    }
  }

  @override
  void dispose() {
    _midnightTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeStatusListener(_onAnimationStatus);
    _controller.dispose();
    super.dispose();
  }

  void _onAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) {
      setState(() {
        _activeEvent = null;
        _particles = const [];
        _bursts = const [];
        _sparkles = const [];
      });
    }
  }

  void _scheduleMidnightTimer() {
    _midnightTimer?.cancel();
    final delay = CelebrationRegistry.durationUntilNextIstMidnight(_now());
    _midnightTimer = Timer(delay, () {
      if (!mounted) return;
      _scheduleMidnightTimer();
      if (!_wasBackgrounded) {
        _triggerIfEligible(onlyIfNewIstDate: true);
      }
    });
  }

  void _triggerIfEligible({bool onlyIfNewIstDate = false}) {
    if (!widget.enabled || !mounted) {
      _clearCelebration(clearTodayEvent: true);
      return;
    }
    final now = _now();
    final dateKey = CelebrationRegistry.istDateKey(now);
    if (onlyIfNewIstDate && _lastTriggeredDateKey == dateKey) {
      return;
    }
    final event = CelebrationRegistry.activeEvent(now);
    if (event == null) {
      _lastTriggeredDateKey = dateKey;
      _clearCelebration(clearTodayEvent: true);
      return;
    }
    _lastTriggeredDateKey = dateKey;
    _startCelebration(event);
  }

  void _startCelebration(CelebrationEvent event) {
    final seed = event.id.hashCode ^ _now().day;
    final rng = math.Random(seed);
    final particles = _generateParticles(event, rng);
    final bursts = event.style == CelebrationStyle.fireworks
        ? _generateFireworks(event, rng)
        : const <_FireworkBurst>[];
    final sparkles = _generateAmbientSparkles(event, rng);

    _controller.duration = event.duration;
    setState(() {
      _todayEvent = event;
      _activeEvent = event;
      _particles = particles;
      _bursts = bursts;
      _sparkles = sparkles;
    });
    _controller.forward(from: 0);
  }

  static List<_Particle> _generateParticles(
    CelebrationEvent event,
    math.Random rng,
  ) {
    final count = switch (event.style) {
      CelebrationStyle.confetti => 88,
      CelebrationStyle.fireworks => 72,
      CelebrationStyle.sparkles => 56,
      CelebrationStyle.petals => 56,
      CelebrationStyle.tricolorRibbons => 56,
    };
    return List.generate(count, (i) {
      final color = event.palette[i % event.palette.length];
      final shapeRoll = rng.nextDouble();
      final isCircle = switch (event.style) {
        CelebrationStyle.confetti => shapeRoll < 0.46,
        CelebrationStyle.fireworks => shapeRoll < 0.50,
        CelebrationStyle.tricolorRibbons => shapeRoll < 0.40,
        CelebrationStyle.petals => shapeRoll < 0.25,
        CelebrationStyle.sparkles => shapeRoll < 0.35,
      };
      return _Particle(
        x: rng.nextDouble(),
        phaseOffset: rng.nextDouble(),
        loopSpeed: switch (event.style) {
          CelebrationStyle.confetti => 0.85 + rng.nextDouble() * 0.70,
          CelebrationStyle.fireworks => 0.80 + rng.nextDouble() * 0.75,
          CelebrationStyle.tricolorRibbons => 0.65 + rng.nextDouble() * 0.55,
          CelebrationStyle.petals => 0.58 + rng.nextDouble() * 0.50,
          CelebrationStyle.sparkles => 0.45 + rng.nextDouble() * 0.45,
        },
        drift: (rng.nextDouble() - 0.5) * 0.16,
        swayFreq: 1.5 + rng.nextDouble() * 2.2,
        swayAmp: 8 + rng.nextDouble() * 18,
        phase: rng.nextDouble() * math.pi * 2,
        rotationStart: rng.nextDouble() * math.pi * 2,
        rotationSpeed: (rng.nextDouble() - 0.5) * 14.0,
        size: switch (event.style) {
          CelebrationStyle.confetti => 5.5 + rng.nextDouble() * 8.0,
          CelebrationStyle.fireworks => 5.0 + rng.nextDouble() * 7.5,
          CelebrationStyle.petals => 7.0 + rng.nextDouble() * 7.5,
          CelebrationStyle.sparkles => 5.0 + rng.nextDouble() * 7.0,
          CelebrationStyle.tricolorRibbons => 5.5 + rng.nextDouble() * 6.5,
        },
        color: color,
        isCircle: isCircle,
        maxOpacity: switch (event.style) {
          CelebrationStyle.confetti => 0.82 + rng.nextDouble() * 0.18,
          CelebrationStyle.fireworks => 0.76 + rng.nextDouble() * 0.22,
          _ => 0.68 + rng.nextDouble() * 0.28,
        },
      );
    });
  }

  static List<_AmbientSparkle> _generateAmbientSparkles(
    CelebrationEvent event,
    math.Random rng,
  ) {
    final count = event.style == CelebrationStyle.sparkles ? 20 : 14;
    return List.generate(count, (i) {
      return _AmbientSparkle(
        x: 0.06 + rng.nextDouble() * 0.88,
        y: 0.06 + rng.nextDouble() * 0.82,
        size: 8.0 + rng.nextDouble() * 10.0,
        color: event.palette[i % event.palette.length],
        phase: rng.nextDouble() * math.pi * 2,
        twinkleFreq: 2.2 + rng.nextDouble() * 2.4,
      );
    });
  }

  static List<_FireworkBurst> _generateFireworks(
    CelebrationEvent event,
    math.Random rng,
  ) {
    // Multi-wave staggered bursts spanning the full 5-second window so 2–4
    // vibrant starbursts are blossoming simultaneously across the screen.
    const anchors = <Offset>[
      Offset(0.18, 0.20),
      Offset(0.82, 0.18),
      Offset(0.50, 0.30),
      Offset(0.16, 0.56),
      Offset(0.84, 0.52),
      Offset(0.34, 0.74),
      Offset(0.70, 0.72),
      Offset(0.24, 0.32),
      Offset(0.76, 0.36),
      Offset(0.46, 0.17),
      Offset(0.20, 0.66),
      Offset(0.80, 0.64),
      Offset(0.54, 0.58),
      Offset(0.38, 0.24),
    ];
    const starts = <double>[
      0.00,
      0.05,
      0.11,
      0.18,
      0.24,
      0.30,
      0.36,
      0.42,
      0.48,
      0.54,
      0.60,
      0.66,
      0.72,
      0.78,
    ];

    return List.generate(anchors.length, (i) {
      final anchor = anchors[i];
      final color = event.palette[i % event.palette.length];
      final secondary = event.palette[(i + 2) % event.palette.length];
      final rayCount = 20 + rng.nextInt(9);
      final rays = List.generate(rayCount, (r) {
        final angle =
            (r / rayCount) * math.pi * 2 + (rng.nextDouble() - 0.5) * 0.14;
        final isOuter = r.isEven;
        final lengthFactor = isOuter
            ? (0.78 + rng.nextDouble() * 0.32)
            : (0.45 + rng.nextDouble() * 0.26);
        return _FireworkRay(
          angle: angle,
          lengthFactor: lengthFactor,
          color: isOuter ? color : secondary,
          isOuter: isOuter,
        );
      });
      return _FireworkBurst(
        center: Offset(
          (anchor.dx + (rng.nextDouble() - 0.5) * 0.06).clamp(0.10, 0.90),
          (anchor.dy + (rng.nextDouble() - 0.5) * 0.05).clamp(0.12, 0.84),
        ),
        start: starts[i],
        span: 0.24,
        radiusFactor: 0.22 + rng.nextDouble() * 0.09,
        primaryColor: color,
        secondaryColor: secondary,
        rays: rays,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final event = _activeEvent;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final showParticles = event != null && !disableAnimations;

    return CelebrationScope(
      todayEvent: widget.enabled ? _todayEvent : null,
      child: Stack(
        children: [
          widget.child,
          if (showParticles)
            Positioned.fill(
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: AnimatedBuilder(
                    animation: _controller,
                    builder: (context, _) {
                      final t = _controller.value;
                      final envelope = _globalEnvelope(t);
                      return ExcludeSemantics(
                        child: CustomPaint(
                          key: const ValueKey('celebration-particles'),
                          painter: _CelebrationPainter(
                            event: event,
                            progress: t,
                            envelope: envelope,
                            isDark: isDark,
                            particles: _particles,
                            bursts: _bursts,
                            sparkles: _sparkles,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  static double _globalEnvelope(double t) {
    if (t < 0.07) {
      return Curves.easeOut.transform(t / 0.07);
    }
    if (t > 0.86) {
      return Curves.easeIn.transform(((1.0 - t) / 0.14).clamp(0.0, 1.0));
    }
    return 1.0;
  }
}

class _CelebrationPainter extends CustomPainter {
  const _CelebrationPainter({
    required this.event,
    required this.progress,
    required this.envelope,
    required this.isDark,
    required this.particles,
    required this.bursts,
    required this.sparkles,
  });

  final CelebrationEvent event;
  final double progress;
  final double envelope;
  final bool isDark;
  final List<_Particle> particles;
  final List<_FireworkBurst> bursts;
  final List<_AmbientSparkle> sparkles;

  /// Slightly deepens bright hues on light backgrounds so confetti and sparks
  /// stay crisp and vibrant instead of looking washed out.
  Color _vivid(Color color) {
    if (isDark || color == Colors.white) return color;
    final hsl = HSLColor.fromColor(color);
    return hsl
        .withSaturation((hsl.saturation * 1.12).clamp(0.0, 1.0))
        .withLightness((hsl.lightness * 0.80).clamp(0.28, 0.54))
        .toColor();
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || envelope <= 0) return;

    // Soft celebratory radial glow (inspired by Arrow Arena's level-complete
    // overlay) so the whole viewport feels warmly lit.
    final glowAlpha = (isDark ? 0.24 : 0.16) * envelope;
    final secondaryGlow = event.palette[1 % event.palette.length];
    final glowPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0, -0.35),
        radius: 1.05,
        colors: [
          event.accentColor.withValues(alpha: glowAlpha),
          secondaryGlow.withValues(alpha: glowAlpha * 0.48),
          Colors.transparent,
        ],
        stops: const [0.0, 0.46, 1.0],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, glowPaint);

    switch (event.style) {
      case CelebrationStyle.fireworks:
        // Rich combo: looping confetti rain + multi-wave luminous fireworks +
        // 8-point twinkling sparkles.
        _paintLoopingConfetti(canvas, size, loopCycles: 1.9);
        _paintFireworks(canvas, size);
        _paintAmbientSparkles(canvas, size);
      case CelebrationStyle.confetti:
        _paintLoopingConfetti(canvas, size, loopCycles: 2.0);
        _paintAmbientSparkles(canvas, size);
      case CelebrationStyle.tricolorRibbons:
        _paintTricolorRibbons(canvas, size);
        _paintLoopingConfetti(
          canvas,
          size,
          loopCycles: 1.5,
          outlineWhiteInLightMode: true,
        );
        _paintAmbientSparkles(canvas, size);
      case CelebrationStyle.sparkles:
        _paintLoopingSparkles(canvas, size, loopCycles: 1.3);
        _paintAmbientSparkles(canvas, size);
      case CelebrationStyle.petals:
        _paintLoopingPetals(canvas, size, loopCycles: 1.45);
        _paintAmbientSparkles(canvas, size);
    }
  }

  void _paintFireworks(Canvas canvas, Size size) {
    final minDim = math.min(size.width, size.height);
    final glowStroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final rayPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final dotPaint = Paint()..style = PaintingStyle.fill;
    final haloPaint = Paint()..style = PaintingStyle.fill;
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    for (final burst in bursts) {
      final local = (progress - burst.start) / burst.span;
      if (local <= 0 || local >= 1) continue;

      final center = Offset(
        burst.center.dx * size.width,
        burst.center.dy * size.height,
      );
      final maxRadius = minDim * burst.radiusFactor;
      final primary = _vivid(burst.primaryColor);

      if (local < 0.22) {
        // Luminous rising rocket trail.
        final rise = Curves.easeOut.transform(local / 0.22);
        final startY = center.dy + maxRadius * 0.95;
        final currentY = startY + (center.dy - startY) * rise;
        final alpha = (0.60 + 0.40 * rise) * envelope;

        glowStroke
          ..color = primary.withValues(alpha: alpha * 0.32)
          ..strokeWidth = 7.5;
        canvas.drawLine(
          Offset(center.dx, currentY + 34),
          Offset(center.dx, currentY),
          glowStroke,
        );
        rayPaint
          ..color = primary.withValues(alpha: alpha)
          ..strokeWidth = 3.0;
        canvas.drawLine(
          Offset(center.dx, currentY + 26),
          Offset(center.dx, currentY),
          rayPaint,
        );
        dotPaint.color = (isDark ? Colors.white : primary).withValues(
          alpha: alpha,
        );
        canvas.drawCircle(Offset(center.dx, currentY), 3.6, dotPaint);
        continue;
      }

      // Big vivid radial blossom with soft bloom glow, shockwave ring,
      // inner + outer spark rings, and bright tip orbs.
      final bloom = (local - 0.22) / 0.78;
      final eased = Curves.easeOutCubic.transform(bloom);
      final fade = (1.0 - math.pow(bloom, 1.85).toDouble()).clamp(0.0, 1.0) *
          envelope;
      final gravity = bloom * bloom * 30.0;

      // Central flash halo right on detonation.
      if (bloom < 0.42) {
        final flash = (1.0 - bloom / 0.42) * envelope;
        haloPaint.color = primary.withValues(
          alpha: flash * (isDark ? 0.38 : 0.24),
        );
        canvas.drawCircle(center, maxRadius * (0.35 + 0.42 * eased), haloPaint);

        ringPaint.color = primary.withValues(
          alpha: flash * (isDark ? 0.55 : 0.40),
        );
        canvas.drawCircle(center, maxRadius * 0.72 * eased, ringPaint);
      }

      for (final ray in burst.rays) {
        final rayColor = _vivid(ray.color);
        final radius = maxRadius * ray.lengthFactor * eased;
        final innerRadius = radius * (0.28 + 0.50 * bloom);
        final dx = math.cos(ray.angle);
        final dy = math.sin(ray.angle);
        final p1 = Offset(
          center.dx + dx * innerRadius,
          center.dy + dy * innerRadius + gravity * 0.45,
        );
        final p2 = Offset(
          center.dx + dx * radius,
          center.dy + dy * radius + gravity,
        );

        final coreAlpha = ((isDark ? 0.98 : 0.92) * fade).clamp(0.0, 1.0);
        // Wide soft glow stroke beneath the crisp spark streak.
        glowStroke
          ..color = rayColor.withValues(alpha: coreAlpha * 0.30)
          ..strokeWidth = (ray.isOuter ? 7.0 : 5.4) * (1.0 - 0.35 * bloom);
        canvas.drawLine(p1, p2, glowStroke);

        rayPaint
          ..color = rayColor.withValues(alpha: coreAlpha)
          ..strokeWidth = (ray.isOuter ? 3.5 : 2.6) * (1.0 - 0.38 * bloom);
        canvas.drawLine(p1, p2, rayPaint);

        // Glowing tip orb with a hot center glint.
        final tipR = (ray.isOuter ? 4.2 : 3.2) * (1.0 - 0.35 * bloom);
        haloPaint.color = rayColor.withValues(alpha: coreAlpha * 0.38);
        canvas.drawCircle(p2, tipR * 1.9, haloPaint);

        dotPaint.color = rayColor.withValues(alpha: coreAlpha);
        canvas.drawCircle(p2, tipR, dotPaint);

        dotPaint.color = Colors.white.withValues(alpha: coreAlpha * 0.85);
        canvas.drawCircle(p2, tipR * 0.42, dotPaint);
      }
    }
  }

  /// Arrow Arena-inspired continuously looping confetti shower with a mix of
  /// bright circles and spinning rectangles across the full viewport.
  void _paintLoopingConfetti(
    Canvas canvas,
    Size size, {
    required double loopCycles,
    bool outlineWhiteInLightMode = false,
  }) {
    final fillPaint = Paint()..style = PaintingStyle.fill;
    final outlinePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9;
    const chakra = Color(0xFF1A4B9C);

    for (final p in particles) {
      final t = (p.phaseOffset + progress * loopCycles * p.loopSpeed) % 1.0;
      final y = (-0.12 + t * 1.24) * size.height;
      final x =
          (p.x + p.drift * (t - 0.5)) * size.width +
          math.sin(t * math.pi * 2 * p.swayFreq + p.phase) * p.swayAmp;
      if (y > size.height + p.size * 2) continue;

      final localFade = t < 0.06
          ? t / 0.06
          : t > 0.88
              ? (1.0 - t) / 0.12
              : 1.0;
      final alpha = (localFade * p.maxOpacity * envelope).clamp(0.0, 1.0);
      final color = _vivid(p.color);
      fillPaint.color = color.withValues(alpha: alpha);

      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(p.rotationStart + p.rotationSpeed * progress);

      if (p.isCircle) {
        canvas.drawCircle(Offset.zero, p.size / 2, fillPaint);
        if (outlineWhiteInLightMode && !isDark && p.color == Colors.white) {
          outlinePaint.color = chakra.withValues(alpha: alpha * 0.40);
          canvas.drawCircle(Offset.zero, p.size / 2, outlinePaint);
        }
      } else {
        final flip = math.cos(progress * math.pi * 5 * p.swayFreq + p.phase);
        canvas.scale(1.0, 0.38 + 0.62 * flip.abs());
        final rrect = RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset.zero,
            width: p.size * 1.25,
            height: p.size * 0.58,
          ),
          const Radius.circular(2),
        );
        canvas.drawRRect(rrect, fillPaint);
        if (outlineWhiteInLightMode && !isDark && p.color == Colors.white) {
          outlinePaint.color = chakra.withValues(alpha: alpha * 0.40);
          canvas.drawRRect(rrect, outlinePaint);
        }
      }
      canvas.restore();
    }
  }

  /// Crisp 8-point twinkling stars (matching Arrow Arena's `_SparkleP`).
  void _paintAmbientSparkles(Canvas canvas, Size size) {
    final fillPaint = Paint()..style = PaintingStyle.fill;
    final haloPaint = Paint()..style = PaintingStyle.fill;

    for (final s in sparkles) {
      final pulse =
          0.25 + 0.75 * math.sin(progress * math.pi * 2 * s.twinkleFreq + s.phase).abs();
      final alpha = (pulse * envelope * (isDark ? 0.95 : 0.85)).clamp(0.0, 1.0);
      if (alpha < 0.06) continue;

      final color = _vivid(s.color);
      final cx = s.x * size.width;
      final cy = s.y * size.height;
      final r = s.size * (0.55 + 0.55 * pulse);

      haloPaint.color = color.withValues(alpha: alpha * 0.22);
      canvas.drawCircle(Offset(cx, cy), r * 1.4, haloPaint);

      fillPaint.color = color.withValues(alpha: alpha);
      _drawEightPointStar(canvas, Offset(cx, cy), r, fillPaint);
    }
  }

  void _drawEightPointStar(
    Canvas canvas,
    Offset center,
    double outerRadius,
    Paint paint,
  ) {
    final innerRadius = outerRadius * 0.36;
    final path = Path();
    for (var i = 0; i < 8; i++) {
      final angle = (i * 45 - 90) * math.pi / 180;
      final radius = i.isEven ? outerRadius : innerRadius;
      final x = center.dx + radius * math.cos(angle);
      final y = center.dy + radius * math.sin(angle);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    path.close();
    canvas.drawPath(path, paint);
  }

  void _paintTricolorRibbons(Canvas canvas, Size size) {
    const saffron = Color(0xFFFF9933);
    const green = Color(0xFF138808);
    const chakra = Color(0xFF1A4B9C);
    final bandAlpha = (isDark ? 0.28 : 0.24) * envelope;

    _drawRibbonBand(
      canvas,
      size,
      yBase: size.height * 0.11,
      thickness: 17,
      color: saffron.withValues(alpha: bandAlpha),
      phase: progress * math.pi * 3,
      direction: 1,
    );
    _drawRibbonBand(
      canvas,
      size,
      yBase: size.height * 0.146,
      thickness: 14,
      color: Colors.white.withValues(alpha: (isDark ? 0.22 : 0.65) * envelope),
      strokeColor: chakra.withValues(alpha: (isDark ? 0.28 : 0.22) * envelope),
      phase: progress * math.pi * 3 + 0.45,
      direction: 1,
    );
    _drawRibbonBand(
      canvas,
      size,
      yBase: size.height * 0.182,
      thickness: 17,
      color: green.withValues(alpha: bandAlpha),
      phase: progress * math.pi * 3 + 0.9,
      direction: 1,
    );

    _drawRibbonBand(
      canvas,
      size,
      yBase: size.height * 0.87,
      thickness: 15,
      color: saffron.withValues(alpha: bandAlpha * 0.9),
      phase: -progress * math.pi * 3,
      direction: -1,
    );
    _drawRibbonBand(
      canvas,
      size,
      yBase: size.height * 0.905,
      thickness: 13,
      color: Colors.white.withValues(alpha: (isDark ? 0.18 : 0.58) * envelope),
      strokeColor: chakra.withValues(alpha: (isDark ? 0.24 : 0.18) * envelope),
      phase: -progress * math.pi * 3 + 0.4,
      direction: -1,
    );
    _drawRibbonBand(
      canvas,
      size,
      yBase: size.height * 0.94,
      thickness: 15,
      color: green.withValues(alpha: bandAlpha * 0.9),
      phase: -progress * math.pi * 3 + 0.8,
      direction: -1,
    );
  }

  void _drawRibbonBand(
    Canvas canvas,
    Size size, {
    required double yBase,
    required double thickness,
    required Color color,
    Color? strokeColor,
    required double phase,
    required double direction,
  }) {
    final path = Path();
    const steps = 18;
    const amp = 14.0;
    final tilt = 22.0 * direction;

    for (var i = 0; i <= steps; i++) {
      final frac = i / steps;
      final x = frac * size.width;
      final wave = math.sin(frac * math.pi * 2.2 + phase) * amp;
      final y = yBase + wave + (frac - 0.5) * tilt;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = thickness
      ..strokeCap = StrokeCap.round
      ..color = color;
    canvas.drawPath(path, paint);

    if (strokeColor != null) {
      final edge = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = strokeColor;
      canvas.drawPath(path, edge);
    }
  }

  void _paintLoopingSparkles(
    Canvas canvas,
    Size size, {
    required double loopCycles,
  }) {
    final starPaint = Paint()..style = PaintingStyle.fill;
    final glowPaint = Paint()..style = PaintingStyle.fill;

    for (final p in particles) {
      final t = (p.phaseOffset + progress * loopCycles * p.loopSpeed) % 1.0;
      final y = (-0.08 + t * 1.16) * size.height;
      final x =
          (p.x + p.drift * (t - 0.5)) * size.width +
          math.sin(t * math.pi * 2 * p.swayFreq + p.phase) * p.swayAmp * 0.75;
      if (y > size.height + 24) continue;

      final localFade = t < 0.08
          ? t / 0.08
          : t > 0.88
              ? (1.0 - t) / 0.12
              : 1.0;
      final twinkle =
          0.45 + 0.55 * math.sin(progress * math.pi * 8 + p.phase).abs();
      final alpha =
          (localFade * p.maxOpacity * envelope * twinkle).clamp(0.0, 1.0);
      final color = _vivid(p.color);
      final radius = p.size * (0.72 + 0.48 * twinkle);

      glowPaint.color = color.withValues(alpha: alpha * 0.24);
      canvas.drawCircle(Offset(x, y), radius * 1.6, glowPaint);

      starPaint.color = color.withValues(alpha: alpha);
      if (p.isCircle) {
        canvas.drawCircle(Offset(x, y), radius * 0.52, starPaint);
      } else {
        _drawEightPointStar(canvas, Offset(x, y), radius, starPaint);
      }
    }
  }

  void _paintLoopingPetals(
    Canvas canvas,
    Size size, {
    required double loopCycles,
  }) {
    final petalPaint = Paint()..style = PaintingStyle.fill;

    for (final p in particles) {
      final t = (p.phaseOffset + progress * loopCycles * p.loopSpeed) % 1.0;
      final y = (-0.12 + t * 1.24) * size.height;
      final x =
          (p.x + p.drift * (t - 0.5) * 1.4) * size.width +
          math.sin(t * math.pi * 2 * p.swayFreq + p.phase) * p.swayAmp;
      if (y > size.height + 24) continue;

      final localFade = t < 0.07
          ? t / 0.07
          : t > 0.88
              ? (1.0 - t) / 0.12
              : 1.0;
      final alpha = (localFade * p.maxOpacity * envelope).clamp(0.0, 1.0);
      final color = _vivid(p.color);
      petalPaint.color = color.withValues(alpha: alpha);

      final s = p.size;
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(p.rotationStart + p.rotationSpeed * progress * 0.45);
      if (p.isCircle) {
        canvas.drawCircle(Offset.zero, s * 0.36, petalPaint);
      } else {
        final flutter =
            0.52 + 0.48 * math.cos(progress * math.pi * 4 + p.phase).abs();
        canvas.scale(1.0, flutter);
        final path = Path()
          ..moveTo(0, -s * 0.9)
          ..quadraticBezierTo(s * 0.78, -s * 0.18, 0, s * 0.9)
          ..quadraticBezierTo(-s * 0.78, -s * 0.18, 0, -s * 0.9)
          ..close();
        canvas.drawPath(path, petalPaint);
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _CelebrationPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.event != event ||
        oldDelegate.isDark != isDark;
  }
}

class _Particle {
  const _Particle({
    required this.x,
    required this.phaseOffset,
    required this.loopSpeed,
    required this.drift,
    required this.swayFreq,
    required this.swayAmp,
    required this.phase,
    required this.rotationStart,
    required this.rotationSpeed,
    required this.size,
    required this.color,
    required this.isCircle,
    required this.maxOpacity,
  });

  final double x;
  final double phaseOffset;
  final double loopSpeed;
  final double drift;
  final double swayFreq;
  final double swayAmp;
  final double phase;
  final double rotationStart;
  final double rotationSpeed;
  final double size;
  final Color color;
  final bool isCircle;
  final double maxOpacity;
}

class _AmbientSparkle {
  const _AmbientSparkle({
    required this.x,
    required this.y,
    required this.size,
    required this.color,
    required this.phase,
    required this.twinkleFreq,
  });

  final double x;
  final double y;
  final double size;
  final Color color;
  final double phase;
  final double twinkleFreq;
}

class _FireworkBurst {
  const _FireworkBurst({
    required this.center,
    required this.start,
    required this.span,
    required this.radiusFactor,
    required this.primaryColor,
    required this.secondaryColor,
    required this.rays,
  });

  final Offset center;
  final double start;
  final double span;
  final double radiusFactor;
  final Color primaryColor;
  final Color secondaryColor;
  final List<_FireworkRay> rays;
}

class _FireworkRay {
  const _FireworkRay({
    required this.angle,
    required this.lengthFactor,
    required this.color,
    required this.isOuter,
  });

  final double angle;
  final double lengthFactor;
  final Color color;
  final bool isOuter;
}
