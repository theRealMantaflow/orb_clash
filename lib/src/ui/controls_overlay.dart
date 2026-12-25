import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:google_fonts/google_fonts.dart';

import '../config.dart';
import '../orbit_clash_game.dart';

/// Landscape two-thumb touch controls overlay:
/// - Left 65% of screen: floating virtual joystick (multi-touch safe)
/// - Bottom-right: FLIP tap button + SHOTGUN hold/release button
/// - Minimal top-left polarity & shotgun status indicator
class ControlsOverlay extends StatefulWidget {
  const ControlsOverlay({super.key, required this.game});

  final OrbitClashGame game;

  @override
  State<ControlsOverlay> createState() => _ControlsOverlayState();
}

class _ControlsOverlayState extends State<ControlsOverlay> {
  // Independent pointer IDs allow simultaneous joystick + FLIP + SHOTGUN touches.
  int? _joystickPointerId;
  Offset? _joystickOrigin;
  Offset _joystickDelta = Offset.zero;

  int? _flipPointerId;
  bool _flipPressed = false;

  int? _shotgunPointerId;

  void _onJoystickDown(PointerDownEvent event) {
    if (_joystickPointerId != null) return;
    setState(() {
      _joystickPointerId = event.pointer;
      _joystickOrigin = event.localPosition;
      _joystickDelta = Offset.zero;
    });
    widget.game.setMoveInput(0, 0);
  }

  void _onJoystickMove(PointerMoveEvent event) {
    if (event.pointer != _joystickPointerId || _joystickOrigin == null) return;
    final Offset raw = event.localPosition - _joystickOrigin!;
    final double dist = raw.distance;
    const double maxR = GameConfig.joystickMaxRadius;

    final Offset clamped = dist > maxR ? raw * (maxR / dist) : raw;
    setState(() {
      _joystickDelta = clamped;
    });

    final double normMag = (dist / maxR).clamp(0.0, 1.0);
    if (normMag < GameConfig.joystickDeadZone) {
      widget.game.setMoveInput(0, 0);
    } else {
      final Offset dir = raw / dist;
      widget.game.setMoveInput(dir.dx * normMag, dir.dy * normMag);
    }
  }

  void _onJoystickEnd(PointerEvent event) {
    if (event.pointer != _joystickPointerId) return;
    setState(() {
      _joystickPointerId = null;
      _joystickOrigin = null;
      _joystickDelta = Offset.zero;
    });
    widget.game.setMoveInput(0, 0);
  }

  void _onFlipDown(PointerDownEvent event) {
    if (_flipPointerId != null) return;
    setState(() {
      _flipPointerId = event.pointer;
      _flipPressed = true;
    });
    widget.game.tryFlipPolarity();
  }

  void _onFlipEnd(PointerEvent event) {
    if (event.pointer != _flipPointerId) return;
    setState(() {
      _flipPointerId = null;
      _flipPressed = false;
    });
  }

  void _onShotgunDown(PointerDownEvent event) {
    if (_shotgunPointerId != null) return;
    _shotgunPointerId = event.pointer;
    widget.game.setShotgunHeld(true);
  }

  void _onShotgunEnd(PointerEvent event) {
    if (event.pointer != _shotgunPointerId) return;
    _shotgunPointerId = null;
    widget.game.setShotgunHeld(false);
  }

  void _onGlobalPointerEnd(PointerEvent event) {
    if (event.pointer == _joystickPointerId) {
      _onJoystickEnd(event);
    }
    if (event.pointer == _flipPointerId) {
      _onFlipEnd(event);
    }
    if (event.pointer == _shotgunPointerId) {
      _onShotgunEnd(event);
    }
  }

  @override
  void dispose() {
    widget.game.setMoveInput(0, 0);
    widget.game.setShotgunHeld(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerUp: _onGlobalPointerEnd,
      onPointerCancel: _onGlobalPointerEnd,
      child: Stack(
        fit: StackFit.expand,
        children: [
        // Left 65% floating joystick touch zone.
        Align(
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: GameConfig.joystickZoneFraction,
            heightFactor: 1.0,
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: _onJoystickDown,
              onPointerMove: _onJoystickMove,
              onPointerUp: _onJoystickEnd,
              onPointerCancel: _onJoystickEnd,
              child: ValueListenableBuilder<Polarity>(
                valueListenable: widget.game.polarityNotifier,
                builder: (context, polarity, _) {
                  return CustomPaint(
                    painter: _FloatingJoystickPainter(
                      origin: _joystickOrigin,
                      delta: _joystickDelta,
                      polarity: polarity,
                    ),
                    child: const SizedBox.expand(),
                  );
                },
              ),
            ),
          ),
        ),

        // Subtle top-left HUD pill below MatchHud's timer/alive row.
        IgnorePointer(
          child: SafeArea(
            child: Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: const EdgeInsets.only(left: 16, top: 46),
                child: ValueListenableBuilder<Polarity>(
                  valueListenable: widget.game.polarityNotifier,
                  builder: (context, polarity, _) {
                    return ValueListenableBuilder<int>(
                      valueListenable: widget.game.orbCountNotifier,
                      builder: (context, orbCount, _) {
                        return ValueListenableBuilder<bool>(
                          valueListenable: widget.game.hasCrownNotifier,
                          builder: (context, hasCrown, _) {
                            return ValueListenableBuilder<bool>(
                              valueListenable: widget.game.shotgunHeldNotifier,
                              builder: (context, shotgunHeld, _) {
                                return Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _PolarityPill(
                                      polarity: polarity,
                                      orbCount: orbCount,
                                      hasCrown: hasCrown,
                                    ),
                                    const SizedBox(width: 10),
                                    AnimatedOpacity(
                                      opacity: shotgunHeld ? 1.0 : 0.0,
                                      duration: const Duration(milliseconds: 110),
                                      child: _ShotgunActiveBadge(
                                        color: polarity.color,
                                        hasOrbs: orbCount > 0,
                                      ),
                                    ),
                                  ],
                                );
                              },
                            );
                          },
                        );
                      },
                    );
                  },
                ),
              ),
            ),
          ),
        ),

        // Bottom-right thumb action buttons: FLIP & SHOTGUN.
        SafeArea(
          child: Align(
            alignment: Alignment.bottomRight,
            child: Padding(
              padding: const EdgeInsets.only(right: 26, bottom: 22),
              child: ValueListenableBuilder<Polarity>(
                valueListenable: widget.game.polarityNotifier,
                builder: (context, polarity, _) {
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      // Button 1: FLIP (Tap)
                      ValueListenableBuilder<double>(
                        valueListenable:
                            widget.game.flipCooldownProgressNotifier,
                        builder: (context, cooldownProgress, _) {
                          return Listener(
                            behavior: HitTestBehavior.opaque,
                            onPointerDown: _onFlipDown,
                            onPointerUp: _onFlipEnd,
                            onPointerCancel: _onFlipEnd,
                            child: _FlipButton(
                              currentPolarity: polarity,
                              cooldownProgress: cooldownProgress,
                              pressed: _flipPressed,
                            ),
                          );
                        },
                      ),
                      const SizedBox(width: 18),
                      // Button 2: SHOTGUN (Hold & Release)
                      ValueListenableBuilder<bool>(
                        valueListenable: widget.game.shotgunHeldNotifier,
                        builder: (context, shotgunHeld, _) {
                          return Listener(
                            behavior: HitTestBehavior.opaque,
                            onPointerDown: _onShotgunDown,
                            onPointerUp: _onShotgunEnd,
                            onPointerCancel: _onShotgunEnd,
                            child: _ShotgunButton(
                              polarity: polarity,
                              active: shotgunHeld,
                            ),
                          );
                        },
                      ),
                    ],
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
}

class _PolarityPill extends StatelessWidget {
  const _PolarityPill({
    required this.polarity,
    required this.orbCount,
    required this.hasCrown,
  });

  final Polarity polarity;
  final int orbCount;
  final bool hasCrown;

  @override
  Widget build(BuildContext context) {
    final color = polarity.color;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: GameConfig.backgroundColor.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: (hasCrown ? const Color(0xFFFFD54F) : color)
              .withValues(alpha: 0.7),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: (hasCrown ? const Color(0xFFFFD54F) : color)
                .withValues(alpha: 0.25),
            blurRadius: 10,
            spreadRadius: 0.5,
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color,
              boxShadow: [
                BoxShadow(
                  color: color.withValues(alpha: 0.9),
                  blurRadius: 6,
                ),
              ],
            ),
          ),
          const SizedBox(width: 7),
          Text(
            polarity.label,
            style: GoogleFonts.orbitron(
              color: Colors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(width: 8),
          Container(
            width: 1,
            height: 11,
            color: color.withValues(alpha: 0.4),
          ),
          const SizedBox(width: 8),
          Text(
            '$orbCount/${GameConfig.maxOrbitOrbs}',
            style: GoogleFonts.orbitron(
              color: color,
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.7,
            ),
          ),
          if (hasCrown) ...[
            const SizedBox(width: 6),
            const Icon(
              Icons.workspace_premium_rounded,
              color: Color(0xFFFFD54F),
              size: 14,
            ),
          ],
        ],
      ),
    );
  }
}

class _ShotgunActiveBadge extends StatelessWidget {
  const _ShotgunActiveBadge({required this.color, required this.hasOrbs});

  final Color color;
  final bool hasOrbs;

  @override
  Widget build(BuildContext context) {
    final badgeColor = hasOrbs ? color : Colors.white54;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: badgeColor.withValues(alpha: 0.22),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: badgeColor, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: badgeColor.withValues(alpha: 0.55),
            blurRadius: 14,
            spreadRadius: 1,
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.bolt_rounded, color: badgeColor, size: 15),
          const SizedBox(width: 4),
          Text(
            hasOrbs ? 'SHOTGUN CHARGING' : 'NO ORBS',
            style: GoogleFonts.orbitron(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.1,
            ),
          ),
        ],
      ),
    );
  }
}

class _FlipButton extends StatelessWidget {
  const _FlipButton({
    required this.currentPolarity,
    required this.cooldownProgress,
    required this.pressed,
  });

  final Polarity currentPolarity;
  final double cooldownProgress;
  final bool pressed;

  @override
  Widget build(BuildContext context) {
    final nextColor = currentPolarity.opposite.color;
    final currentColor = currentPolarity.color;
    const double size = 78;

    return AnimatedScale(
      scale: pressed ? 0.90 : 1.0,
      duration: const Duration(milliseconds: 80),
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: GameConfig.backgroundColor.withValues(alpha: 0.78),
                border: Border.all(
                  color: cooldownProgress > 0
                      ? nextColor.withValues(alpha: 0.4)
                      : nextColor,
                  width: 2.6,
                ),
                boxShadow: [
                  BoxShadow(
                    color: (pressed ? currentColor : nextColor).withValues(
                      alpha: pressed ? 0.65 : 0.35,
                    ),
                    blurRadius: pressed ? 22 : 14,
                    spreadRadius: pressed ? 2 : 0,
                  ),
                ],
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.sync_rounded,
                    color: nextColor,
                    size: 26,
                  ),
                  const SizedBox(height: 1),
                  Text(
                    'FLIP',
                    style: GoogleFonts.orbitron(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.1,
                    ),
                  ),
                ],
              ),
            ),
            if (cooldownProgress > 0)
              IgnorePointer(
                child: CustomPaint(
                  size: const Size.square(size),
                  painter: _CooldownArcPainter(
                    progress: cooldownProgress,
                    color: currentColor,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ShotgunButton extends StatelessWidget {
  const _ShotgunButton({
    required this.polarity,
    required this.active,
  });

  final Polarity polarity;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final color = polarity.color;
    const double size = 94;

    return AnimatedScale(
      scale: active ? 1.08 : 1.0,
      duration: const Duration(milliseconds: 90),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 90),
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: active
              ? RadialGradient(
                  colors: [
                    color.withValues(alpha: 0.58),
                    color.withValues(alpha: 0.22),
                    GameConfig.backgroundColor.withValues(alpha: 0.85),
                  ],
                )
              : null,
          color: active
              ? null
              : GameConfig.backgroundColor.withValues(alpha: 0.78),
          border: Border.all(
            color: active ? Colors.white : color,
            width: active ? 3.4 : 2.6,
          ),
          boxShadow: [
            BoxShadow(
              color: color.withValues(alpha: active ? 0.85 : 0.35),
              blurRadius: active ? 30 : 14,
              spreadRadius: active ? 5 : 0,
            ),
          ],
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.scatter_plot_rounded,
              color: active ? Colors.white : color,
              size: active ? 30 : 28,
            ),
            const SizedBox(height: 2),
            Text(
              active ? 'RELEASE' : 'SHOTGUN',
              style: GoogleFonts.orbitron(
                color: Colors.white,
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.9,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FloatingJoystickPainter extends CustomPainter {
  _FloatingJoystickPainter({
    required this.origin,
    required this.delta,
    required this.polarity,
  });

  final Offset? origin;
  final Offset delta;
  final Polarity polarity;

  @override
  void paint(Canvas canvas, Size size) {
    final center = origin;
    if (center == null) return;

    final color = polarity.color;
    const double baseR = GameConfig.joystickMaxRadius;
    const double knobR = GameConfig.joystickKnobRadius;

    // Outer base ring.
    final baseFill = Paint()
      ..color = GameConfig.backgroundColor.withValues(alpha: 0.42)
      ..style = PaintingStyle.fill;
    final baseStroke = Paint()
      ..color = color.withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2;
    canvas.drawCircle(center, baseR, baseFill);
    canvas.drawCircle(center, baseR, baseStroke);

    // Inner guide ring.
    final innerGuide = Paint()
      ..color = color.withValues(alpha: 0.18)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    canvas.drawCircle(center, baseR * 0.48, innerGuide);

    // Connector line from base center to thumb knob.
    final knobCenter = center + delta;
    if (delta.distanceSquared > 9) {
      final linePaint = Paint()
        ..color = color.withValues(alpha: 0.35)
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(center, knobCenter, linePaint);
    }

    // Thumb knob glow + solid circle.
    final knobGlow = Paint()
      ..color = color.withValues(alpha: 0.45)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10);
    final knobFill = Paint()
      ..color = color.withValues(alpha: 0.90)
      ..style = PaintingStyle.fill;
    final knobRim = Paint()
      ..color = Colors.white.withValues(alpha: 0.9)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    canvas.drawCircle(knobCenter, knobR, knobGlow);
    canvas.drawCircle(knobCenter, knobR, knobFill);
    canvas.drawCircle(knobCenter, knobR - 1, knobRim);
  }

  @override
  bool shouldRepaint(covariant _FloatingJoystickPainter oldDelegate) {
    return oldDelegate.origin != origin ||
        oldDelegate.delta != delta ||
        oldDelegate.polarity != polarity;
  }
}

class _CooldownArcPainter extends CustomPainter {
  _CooldownArcPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final paint = Paint()
      ..color = color.withValues(alpha: 0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      rect.deflate(2),
      -math.pi / 2,
      math.pi * 2 * progress,
      false,
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _CooldownArcPainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.color != color;
  }
}
