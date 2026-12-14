import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Listening stage: ink field, orange halo, soft vinyl rings.
class HomeStage extends StatefulWidget {
  const HomeStage({super.key, required this.playing, required this.child});

  final bool playing;
  final Widget child;

  @override
  State<HomeStage> createState() => _HomeStageState();
}

class _HomeStageState extends State<HomeStage> with TickerProviderStateMixin {
  late final AnimationController _breathe;
  late final AnimationController _enter;

  @override
  void initState() {
    super.initState();
    _breathe = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 4200),
    )..repeat(reverse: true);
    _enter = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..forward();
  }

  @override
  void dispose() {
    _breathe.dispose();
    _enter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([_breathe, _enter]),
      builder: (context, _) {
        final enter = Curves.easeOutCubic.transform(_enter.value);
        return Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: AppTheme.ink),
            CustomPaint(
              painter: _AtmospherePainter(
                breathe: _breathe.value,
                playing: widget.playing,
              ),
            ),
            Opacity(
              opacity: enter,
              child: Transform.translate(
                offset: Offset(0, (1 - enter) * 18),
                child: widget.child,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Spinning vinyl with fixed center control.
class VinylPlayControl extends StatefulWidget {
  const VinylPlayControl({
    super.key,
    required this.playing,
    required this.enabled,
    required this.onPressed,
    this.size = 280,
  });

  final bool playing;
  final bool enabled;
  final VoidCallback? onPressed;
  final double size;

  @override
  State<VinylPlayControl> createState() => _VinylPlayControlState();
}

class _VinylPlayControlState extends State<VinylPlayControl>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin;
  bool _hover = false;

  @override
  void initState() {
    super.initState();
    _spin = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 5200),
    );
    if (widget.playing) _spin.repeat();
  }

  @override
  void didUpdateWidget(covariant VinylPlayControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playing == oldWidget.playing) return;
    if (widget.playing) {
      _spin.repeat();
    } else {
      _spin.stop();
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final playSize = widget.size * 0.30;
    final scale = _hover && widget.enabled ? 1.025 : 1.0;
    final accent = widget.playing ? AppTheme.lime : AppTheme.paper;

    return MouseRegion(
      cursor: widget.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedScale(
        scale: scale,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        child: SizedBox(
          width: widget.size,
          height: widget.size,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              // Soft floor shadow.
              Positioned(
                bottom: -widget.size * 0.04,
                child: IgnorePointer(
                  child: Container(
                    width: widget.size * 0.72,
                    height: widget.size * 0.10,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.55),
                          blurRadius: 28,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              // Playing halo.
              IgnorePointer(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 420),
                  width: widget.size * (widget.playing ? 1.08 : 1.0),
                  height: widget.size * (widget.playing ? 1.08 : 1.0),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: AppTheme.lime.withValues(
                          alpha: widget.playing
                              ? 0.28
                              : (_hover ? 0.12 : 0.06),
                        ),
                        blurRadius: widget.playing ? 48 : 28,
                        spreadRadius: widget.playing ? 2 : 0,
                      ),
                    ],
                  ),
                ),
              ),
              RotationTransition(
                turns: _spin,
                child: CustomPaint(
                  size: Size.square(widget.size),
                  painter: _VinylPainter(playing: widget.playing),
                ),
              ),
              GestureDetector(
                onTap: widget.enabled ? widget.onPressed : null,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 280),
                  width: playSize,
                  height: playSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: !widget.enabled
                        ? AppTheme.paperMuted.withValues(alpha: 0.28)
                        : accent,
                    border: Border.all(
                      color: widget.playing
                          ? AppTheme.lime.withValues(alpha: 0.0)
                          : AppTheme.lime.withValues(alpha: 0.55),
                      width: 1.5,
                    ),
                    boxShadow: widget.enabled
                        ? [
                            BoxShadow(
                              color: accent.withValues(alpha: 0.35),
                              blurRadius: widget.playing ? 28 : 16,
                            ),
                          ]
                        : null,
                  ),
                  child: Center(
                    child: Transform.translate(
                      offset: Offset(
                        widget.playing ? 0 : playSize * 0.02,
                        0,
                      ),
                      child: Icon(
                        widget.playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: playSize * 0.46,
                        color: AppTheme.ink,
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

class _VinylPainter extends CustomPainter {
  const _VinylPainter({required this.playing});

  final bool playing;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2;

    // Body.
    canvas.drawCircle(c, r, Paint()..color = const Color(0xFF111111));

    // Outer rim.
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..color = const Color(0xFF2C2C2C),
    );
    canvas.drawCircle(
      c,
      r * 0.985,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white.withValues(alpha: 0.08),
    );

    // Fine grooves.
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = const Color(0xFF1C1C1C);
    for (var i = 10; i < 46; i++) {
      canvas.drawCircle(c, r * (i / 50), groove);
    }

    // Stronger ring bands.
    final band = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = const Color(0xFF262626);
    for (final t in [0.42, 0.58, 0.74, 0.88]) {
      canvas.drawCircle(c, r * t, band);
    }

    // Specular sector — reads as spin.
    final highlight = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = Colors.white.withValues(alpha: playing ? 0.18 : 0.12);
    for (var i = 12; i < 44; i += 2) {
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: r * (i / 50)),
        -0.55,
        0.72,
        false,
        highlight,
      );
    }

    // Warm accent arc when playing.
    if (playing) {
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: r * 0.92),
        -1.1,
        0.9,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round
          ..color = AppTheme.lime.withValues(alpha: 0.55),
      );
    }

    // Label plate.
    canvas.drawCircle(
      c,
      r * 0.34,
      Paint()..color = const Color(0xFF1A1A1A),
    );
    canvas.drawCircle(
      c,
      r * 0.34,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = AppTheme.lime.withValues(alpha: playing ? 0.45 : 0.22),
    );
    canvas.drawCircle(c, r * 0.28, Paint()..color = const Color(0xFF0E0E0E));

    // Offset mark so rotation is obvious.
    final mark = Offset(c.dx + r * 0.20, c.dy - r * 0.06);
    canvas.drawCircle(
      mark,
      r * 0.028,
      Paint()..color = AppTheme.lime.withValues(alpha: 0.9),
    );

    // Sweep sheen.
    final sheen = Paint()
      ..shader = SweepGradient(
        startAngle: -0.4,
        endAngle: math.pi * 2 - 0.4,
        colors: [
          Colors.white.withValues(alpha: 0.0),
          Colors.white.withValues(alpha: 0.14),
          Colors.white.withValues(alpha: 0.0),
          Colors.white.withValues(alpha: 0.05),
          Colors.white.withValues(alpha: 0.0),
        ],
        stops: const [0.0, 0.08, 0.22, 0.55, 0.72],
      ).createShader(Rect.fromCircle(center: c, radius: r));
    canvas.drawCircle(c, r, sheen);
  }

  @override
  bool shouldRepaint(covariant _VinylPainter oldDelegate) =>
      oldDelegate.playing != playing;
}

class _AtmospherePainter extends CustomPainter {
  _AtmospherePainter({required this.breathe, required this.playing});

  final double breathe;
  final bool playing;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width * 0.5;
    final cy = size.height * 0.48;
    final center = Offset(cx, cy);
    final short = size.shortestSide;
    final energy = playing ? 1.0 : 0.72;
    final pulse = 0.85 + breathe * 0.15;

    // Main orange halo behind vinyl.
    canvas.drawCircle(
      center,
      short * 0.38 * pulse * energy,
      Paint()
        ..color = AppTheme.lime.withValues(alpha: playing ? 0.16 : 0.08)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 90),
    );
    canvas.drawCircle(
      center.translate(0, short * 0.02),
      short * 0.22 * pulse,
      Paint()
        ..color = AppTheme.lime.withValues(alpha: playing ? 0.10 : 0.05)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 60),
    );

    // Quiet cool counter-glow upper left.
    canvas.drawCircle(
      Offset(size.width * 0.18, size.height * 0.18),
      short * 0.28,
      Paint()
        ..color = AppTheme.paper.withValues(alpha: 0.03)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 70),
    );

    // Concentric atmosphere rings (vinyl motif).
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (var i = 1; i <= 5; i++) {
      final t = i / 5;
      ring.color = AppTheme.paper.withValues(
        alpha: (playing ? 0.045 : 0.028) * (1 - t * 0.55),
      );
      canvas.drawCircle(
        center,
        short * (0.22 + t * 0.34) * (0.96 + breathe * 0.02),
        ring,
      );
    }

    // Edge vignette.
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = RadialGradient(
          center: Alignment(0, -0.05),
          radius: 1.15,
          colors: [
            const Color(0x000A0A0A),
            AppTheme.ink.withValues(alpha: 0.35),
            AppTheme.ink.withValues(alpha: 0.92),
          ],
          stops: const [0.35, 0.72, 1.0],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(covariant _AtmospherePainter oldDelegate) =>
      oldDelegate.breathe != breathe || oldDelegate.playing != playing;
}

/// Frosted now-playing strip for the home hero.
class HomeNowPlayingBar extends StatelessWidget {
  const HomeNowPlayingBar({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.08),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
            child: child,
          ),
        ),
      ),
    );
  }
}
