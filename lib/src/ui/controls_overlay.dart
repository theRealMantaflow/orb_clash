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
  final _JoystickState _joystickState = _JoystickState();
  final ValueNotifier<bool> _flipPressedNotifier = ValueNotifier<bool>(false);

  int? _joystickPointerId;
  int? _flipPointerId;
  int? _shotgunPointerId;

  void _onJoystickDown(PointerDownEvent event) {
    if (_joystickPointerId != null) return;
    _joystickPointerId = event.pointer;
    _joystickState.update(event.localPosition, Offset.zero);
    widget.game.setMoveInput(0, 0);
  }

  void _onJoystickMove(PointerMoveEvent event) {
    final origin = _joystickState.origin;
    if (event.pointer != _joystickPointerId || origin == null) return;
    final Offset raw = event.localPosition - origin;
    final double dist = raw.distance;
    const double maxR = GameConfig.joystickMaxRadius;

    final Offset clamped = dist > maxR ? raw * (maxR / dist) : raw;
    _joystickState.update(origin, clamped);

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
    _joystickPointerId = null;
    _joystickState.clear();
    widget.game.setMoveInput(0, 0);
  }

  void _onFlipDown(PointerDownEvent event) {
    if (_flipPointerId != null) return;
    _flipPointerId = event.pointer;
    _flipPressedNotifier.value = true;
    widget.game.tryFlipPolarity();
  }

  void _onFlipEnd(PointerEvent event) {
    if (event.pointer != _flipPointerId) return;
    _flipPointerId = null;
    _flipPressedNotifier.value = false;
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
    _joystickState.dispose();
    _flipPressedNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.game.storage,
      builder: (context, _) {
        final bool leftHanded = widget.game.storage.leftHandedMode;

        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerUp: _onGlobalPointerEnd,
          onPointerCancel: _onGlobalPointerEnd,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 65% floating joystick touch zone (left normally, right in left-handed mode).
              Align(
                alignment: leftHanded
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: GameConfig.joystickZoneFraction,
                  heightFactor: 1.0,
                  child: Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerDown: _onJoystickDown,
                    onPointerMove: _onJoystickMove,
                    onPointerUp: _onJoystickEnd,
                    onPointerCancel: _onJoystickEnd,
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _FloatingJoystickPainter(
                          joystickState: _joystickState,
                          polarityNotifier: widget.game.polarityNotifier,
                        ),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                ),
              ),

              // Subtle top-left HUD pill below MatchHud's timer/alive/pause row.
              IgnorePointer(
                child: SafeArea(
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 16, top: 46),
                      child: RepaintBoundary(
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
                                      valueListenable:
                                          widget.game.shotgunHeldNotifier,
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
                                              duration: const Duration(
                                                milliseconds: 110,
                                              ),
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
              ),

              // Thumb action buttons: bottom-right normally, bottom-left in left-handed mode.
              SafeArea(
                child: Align(
                  alignment: leftHanded
                      ? Alignment.bottomLeft
                      : Alignment.bottomRight,
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: leftHanded ? 26 : 0,
                      right: leftHanded ? 0 : 26,
                      bottom: 22,
                    ),
                    child: RepaintBoundary(
                      child: ValueListenableBuilder<Polarity>(
                        valueListenable: widget.game.polarityNotifier,
                        builder: (context, polarity, _) {
                          final flipWidget = ValueListenableBuilder<double>(
                            valueListenable:
                                widget.game.flipCooldownProgressNotifier,
                            builder: (context, cooldownProgress, _) {
                              return ValueListenableBuilder<bool>(
                                valueListenable: _flipPressedNotifier,
                                builder: (context, flipPressed, _) {
                                  return Listener(
                                    behavior: HitTestBehavior.opaque,
                                    onPointerDown: _onFlipDown,
                                    onPointerUp: _onFlipEnd,
                                    onPointerCancel: _onFlipEnd,
                                    child: _FlipButton(
                                      currentPolarity: polarity,
                                      cooldownProgress: cooldownProgress,
                                      pressed: flipPressed,
                                    ),
                                  );
                                },
                              );
                            },
                          );

                          final shotgunWidget = ValueListenableBuilder<bool>(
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
                          );

                          return Row(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: leftHanded
                                ? [
                                    shotgunWidget,
                                    const SizedBox(width: 18),
                                    flipWidget,
                                  ]
                                : [
                                    flipWidget,
                                    const SizedBox(width: 18),
                                    shotgunWidget,
                                  ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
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
        color: GameConfig.backgroundColor.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: (hasCrown ? const Color(0xFFFFD54F) : color)
              .withValues(alpha: 0.75),
          width: 1.6,
        ),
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
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.55),
                width: 1.0,
              ),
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
        color: badgeColor.withValues(alpha: 0.24),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: badgeColor, width: 1.6),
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
    final bool onCooldown = cooldownProgress > 0;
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
                color: onCooldown
                    ? GameConfig.voidColor.withValues(alpha: 0.88)
                    : (pressed
                          ? currentColor.withValues(alpha: 0.24)
                          : GameConfig.backgroundColor.withValues(alpha: 0.82)),
                border: Border.all(
                  color: onCooldown
                      ? nextColor.withValues(alpha: 0.35)
                      : (pressed ? Colors.white : nextColor),
                  width: pressed ? 3.2 : 2.6,
                ),
              ),
              child: Opacity(
                opacity: onCooldown ? 0.52 : 1.0,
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
                      onCooldown
                          ? '${(cooldownProgress * GameConfig.flipCooldown * 1000).ceil()}ms'
                          : 'FLIP',
                      style: GoogleFonts.orbitron(
                        color: Colors.white,
                        fontSize: onCooldown ? 9.5 : 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: onCooldown ? 0.4 : 1.1,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (onCooldown)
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
              : GameConfig.backgroundColor.withValues(alpha: 0.82),
          border: Border.all(
            color: active ? Colors.white : color,
            width: active ? 3.6 : 2.6,
          ),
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

class _JoystickState extends ChangeNotifier {
  Offset? origin;
  Offset delta = Offset.zero;

  void update(Offset newOrigin, Offset newDelta) {
    origin = newOrigin;
    delta = newDelta;
    notifyListeners();
  }

  void clear() {
    if (origin == null && delta == Offset.zero) return;
    origin = null;
    delta = Offset.zero;
    notifyListeners();
  }
}

class _FloatingJoystickPainter extends CustomPainter {
  _FloatingJoystickPainter({
    required this.joystickState,
    required this.polarityNotifier,
  }) : super(repaint: Listenable.merge([joystickState, polarityNotifier]));

  final _JoystickState joystickState;
  final ValueNotifier<Polarity> polarityNotifier;

  // Hoisted static Paints: zero allocations and zero MaskFilter.blur per frame.
  static final Paint _baseFillPaint = Paint()
    ..color = GameConfig.backgroundColor.withValues(alpha: 0.42)
    ..style = PaintingStyle.fill;
  static final Paint _baseStrokePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.2;
  static final Paint _innerGuidePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.2;
  static final Paint _linePaint = Paint()
    ..strokeWidth = 2.5
    ..strokeCap = StrokeCap.round;
  static final Paint _knobOuterGlowPaint = Paint()..style = PaintingStyle.fill;
  static final Paint _knobInnerGlowPaint = Paint()..style = PaintingStyle.fill;
  static final Paint _knobFillPaint = Paint()..style = PaintingStyle.fill;
  static final Paint _knobRimPaint = Paint()
    ..color = Colors.white.withValues(alpha: 0.9)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.0;

  static final Color _cyanStroke = GameConfig.neonCyan.withValues(alpha: 0.55);
  static final Color _cyanGuide = GameConfig.neonCyan.withValues(alpha: 0.18);
  static final Color _cyanLine = GameConfig.neonCyan.withValues(alpha: 0.35);
  static final Color _cyanGlowOuter = GameConfig.neonCyan.withValues(alpha: 0.16);
  static final Color _cyanGlowInner = GameConfig.neonCyan.withValues(alpha: 0.32);
  static final Color _cyanFill = GameConfig.neonCyan.withValues(alpha: 0.90);

  static final Color _magentaStroke = GameConfig.neonMagenta.withValues(alpha: 0.55);
  static final Color _magentaGuide = GameConfig.neonMagenta.withValues(alpha: 0.18);
  static final Color _magentaLine = GameConfig.neonMagenta.withValues(alpha: 0.35);
  static final Color _magentaGlowOuter = GameConfig.neonMagenta.withValues(alpha: 0.16);
  static final Color _magentaGlowInner = GameConfig.neonMagenta.withValues(alpha: 0.32);
  static final Color _magentaFill = GameConfig.neonMagenta.withValues(alpha: 0.90);

  @override
  void paint(Canvas canvas, Size size) {
    final center = joystickState.origin;
    if (center == null) return;
    final delta = joystickState.delta;

    final bool isCyan = polarityNotifier.value == Polarity.cyan;
    const double baseR = GameConfig.joystickMaxRadius;
    const double knobR = GameConfig.joystickKnobRadius;

    _baseStrokePaint.color = isCyan ? _cyanStroke : _magentaStroke;
    canvas.drawCircle(center, baseR, _baseFillPaint);
    canvas.drawCircle(center, baseR, _baseStrokePaint);

    _innerGuidePaint.color = isCyan ? _cyanGuide : _magentaGuide;
    canvas.drawCircle(center, baseR * 0.48, _innerGuidePaint);

    final knobCenter = center + delta;
    if (delta.distanceSquared > 9) {
      _linePaint.color = isCyan ? _cyanLine : _magentaLine;
      canvas.drawLine(center, knobCenter, _linePaint);
    }

    // 2-layer translucent knob glow replacing MaskFilter.blur.
    _knobOuterGlowPaint.color = isCyan ? _cyanGlowOuter : _magentaGlowOuter;
    _knobInnerGlowPaint.color = isCyan ? _cyanGlowInner : _magentaGlowInner;
    _knobFillPaint.color = isCyan ? _cyanFill : _magentaFill;

    canvas.drawCircle(knobCenter, knobR * 1.65, _knobOuterGlowPaint);
    canvas.drawCircle(knobCenter, knobR * 1.25, _knobInnerGlowPaint);
    canvas.drawCircle(knobCenter, knobR, _knobFillPaint);
    canvas.drawCircle(knobCenter, knobR - 1, _knobRimPaint);
  }

  @override
  bool shouldRepaint(covariant _FloatingJoystickPainter oldDelegate) {
    return oldDelegate.joystickState != joystickState ||
        oldDelegate.polarityNotifier != polarityNotifier;
  }
}

class _CooldownArcPainter extends CustomPainter {
  _CooldownArcPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  static final Paint _paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3.5
    ..strokeCap = StrokeCap.round;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    _paint.color = color.withValues(alpha: 0.85);
    canvas.drawArc(
      rect.deflate(2),
      -math.pi / 2,
      math.pi * 2 * progress,
      false,
      _paint,
    );
  }

  @override
  bool shouldRepaint(covariant _CooldownArcPainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.color != color;
  }
}
