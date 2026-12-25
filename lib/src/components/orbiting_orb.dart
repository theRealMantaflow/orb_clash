import 'dart:math' as math;
import 'dart:ui' as ui;

import '../config.dart';

/// Lightweight orbital ring orb managed and rendered directly by [OrbEntity]
/// for frame-locked positioning and allocation-light collision detection.
class OrbitingOrb {
  OrbitingOrb({
    required this.angle,
    this.radius = GameConfig.orbitOrbRadius,
    double initialPop = 0.0,
  }) : popScale = initialPop;

  /// Current angle offset around the owning entity (radians).
  double angle;

  /// Orb collision radius.
  final double radius;

  /// Cached world-space center for fast collision checks.
  double worldX = 0.0;
  double worldY = 0.0;

  /// Visual spawn/collect scale (0 -> 1 with slight overshoot feel).
  double popScale;

  /// Set true when marked shattered in the current collision pass.
  bool isDead = false;

  static final ui.Paint _glowPaint = ui.Paint()
    ..style = ui.PaintingStyle.fill
    ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 7.0);
  static final ui.Paint _bodyPaint = ui.Paint()..style = ui.PaintingStyle.fill;
  static final ui.Paint _rimPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 1.8;
  static final ui.Paint _highlightPaint = ui.Paint()
    ..color = const ui.Color(0xEEFFFFFF)
    ..style = ui.PaintingStyle.fill;
  static final ui.Paint _chargeLinkPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 1.6;

  void advancePop(double dt) {
    if (popScale < 1.0) {
      popScale = math.min(1.0, popScale + dt * 7.5);
    } else if (popScale > 1.0) {
      popScale = math.max(1.0, popScale - dt * 5.0);
    }
  }

  /// Renders the orb in the owning entity's local canvas coordinates.
  void renderLocal(
    ui.Canvas canvas, {
    required ui.Offset coreCenter,
    required double localX,
    required double localY,
    required ui.Color color,
    required bool isCharging,
    required double chargePulse,
  }) {
    final double chargeScale = isCharging ? (1.0 + 0.18 * chargePulse) : 1.0;
    final double r = radius * popScale * chargeScale;
    if (r <= 0.4) return;

    final pos = ui.Offset(localX, localY);

    if (isCharging) {
      _chargeLinkPaint.color = color.withValues(alpha: 0.25 + 0.25 * chargePulse);
      canvas.drawLine(coreCenter, pos, _chargeLinkPaint);
    }

    _glowPaint.color = color.withValues(
      alpha: isCharging ? (0.55 + 0.25 * chargePulse) : 0.45,
    );
    canvas.drawCircle(pos, r * (isCharging ? 1.8 : 1.5), _glowPaint);

    _bodyPaint.color = color;
    canvas.drawCircle(pos, r, _bodyPaint);

    _rimPaint.color = ui.Color.lerp(
      color,
      const ui.Color(0xFFFFFFFF),
      isCharging ? 0.80 : 0.55,
    )!;
    canvas.drawCircle(pos, r - 0.8, _rimPaint);

    canvas.drawCircle(
      ui.Offset(pos.dx - r * 0.28, pos.dy - r * 0.28),
      r * 0.34,
      _highlightPaint,
    );
  }
}
