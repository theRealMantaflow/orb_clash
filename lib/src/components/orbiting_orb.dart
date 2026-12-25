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

  /// Cached local-space offset relative to the owning entity's center so
  /// render() avoids recomputing cos/sin every frame.
  double localOffsetX = 0.0;
  double localOffsetY = 0.0;

  /// Visual spawn/collect scale (0 -> 1 with slight overshoot feel).
  double popScale;

  /// Set true when marked shattered in the current collision pass.
  bool isDead = false;

  // Static pre-allocated paints per polarity: zero MaskFilter.blur passes and
  // zero per-frame Color allocations across up to 384 orbiting orbs.
  static final ui.Paint _cyanOuterGlowPaint = ui.Paint()
    ..color = GameConfig.neonCyan.withValues(alpha: 0.14)
    ..style = ui.PaintingStyle.fill;
  static final ui.Paint _cyanInnerGlowPaint = ui.Paint()
    ..color = GameConfig.neonCyan.withValues(alpha: 0.32)
    ..style = ui.PaintingStyle.fill;
  static final ui.Paint _cyanBodyPaint = ui.Paint()
    ..color = GameConfig.neonCyan
    ..style = ui.PaintingStyle.fill;
  static final ui.Paint _cyanRimPaint = ui.Paint()
    ..color = ui.Color.lerp(GameConfig.neonCyan, const ui.Color(0xFFFFFFFF), 0.55)!
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 1.8;
  static final ui.Paint _cyanChargeRimPaint = ui.Paint()
    ..color = ui.Color.lerp(GameConfig.neonCyan, const ui.Color(0xFFFFFFFF), 0.80)!
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 1.8;
  static final ui.Paint _cyanChargeLinkPaint = ui.Paint()
    ..color = GameConfig.neonCyan.withValues(alpha: 0.34)
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 1.6;

  static final ui.Paint _magentaOuterGlowPaint = ui.Paint()
    ..color = GameConfig.neonMagenta.withValues(alpha: 0.14)
    ..style = ui.PaintingStyle.fill;
  static final ui.Paint _magentaInnerGlowPaint = ui.Paint()
    ..color = GameConfig.neonMagenta.withValues(alpha: 0.32)
    ..style = ui.PaintingStyle.fill;
  static final ui.Paint _magentaBodyPaint = ui.Paint()
    ..color = GameConfig.neonMagenta
    ..style = ui.PaintingStyle.fill;
  static final ui.Paint _magentaRimPaint = ui.Paint()
    ..color = ui.Color.lerp(
      GameConfig.neonMagenta,
      const ui.Color(0xFFFFFFFF),
      0.55,
    )!
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 1.8;
  static final ui.Paint _magentaChargeRimPaint = ui.Paint()
    ..color = ui.Color.lerp(
      GameConfig.neonMagenta,
      const ui.Color(0xFFFFFFFF),
      0.80,
    )!
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 1.8;
  static final ui.Paint _magentaChargeLinkPaint = ui.Paint()
    ..color = GameConfig.neonMagenta.withValues(alpha: 0.34)
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 1.6;

  static final ui.Paint _highlightPaint = ui.Paint()
    ..color = const ui.Color(0xEEFFFFFF)
    ..style = ui.PaintingStyle.fill;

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
    required bool isCyan,
    required bool isCharging,
    required double chargePulse,
  }) {
    final double chargeScale = isCharging ? (1.0 + 0.18 * chargePulse) : 1.0;
    final double r = radius * popScale * chargeScale;
    if (r <= 0.4) return;

    final pos = ui.Offset(localX, localY);

    if (isCharging) {
      canvas.drawLine(
        coreCenter,
        pos,
        isCyan ? _cyanChargeLinkPaint : _magentaChargeLinkPaint,
      );
    }

    // 2-layer translucent halo replacing MaskFilter.blur.
    canvas.drawCircle(
      pos,
      r * (isCharging ? 2.45 : 2.1),
      isCyan ? _cyanOuterGlowPaint : _magentaOuterGlowPaint,
    );
    canvas.drawCircle(
      pos,
      r * (isCharging ? 1.8 : 1.48),
      isCyan ? _cyanInnerGlowPaint : _magentaInnerGlowPaint,
    );

    canvas.drawCircle(pos, r, isCyan ? _cyanBodyPaint : _magentaBodyPaint);

    final ui.Paint rimPaint = isCharging
        ? (isCyan ? _cyanChargeRimPaint : _magentaChargeRimPaint)
        : (isCyan ? _cyanRimPaint : _magentaRimPaint);
    canvas.drawCircle(pos, r - 0.8, rimPaint);

    canvas.drawCircle(
      ui.Offset(pos.dx - r * 0.28, pos.dy - r * 0.28),
      r * 0.34,
      _highlightPaint,
    );
  }
}
