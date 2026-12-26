import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flame/components.dart';
import 'package:flame/game.dart';

import '../config.dart';
import '../game_mode.dart';
import 'orb_entity.dart';

/// Fast radial projectile fired when releasing the SHOTGUN button.
/// Travels [maxDistance] units leaving a glowing neon trail before fading out.
class ShotgunProjectile extends PositionComponent
    with HasGameReference<FlameGame> {
  ShotgunProjectile({
    required this.owner,
    required this.polarity,
    required Vector2 startPosition,
    required this.dirX,
    required this.dirY,
    this.speed = GameConfig.shotgunProjectileSpeed,
    this.maxDistance = GameConfig.shotgunMaxDistance,
    this.radius = GameConfig.shotgunProjectileRadius,
  }) : ownerId = owner.id,
       ownerTeam = owner.team,
       _trailX = List<double>.filled(
         GameConfig.shotgunTrailLength,
         startPosition.x,
       ),
       _trailY = List<double>.filled(
         GameConfig.shotgunTrailLength,
         startPosition.y,
       ),
       super(
         position: startPosition,
         size: Vector2.all(radius * 2),
         anchor: Anchor.center,
         priority: 12,
       );

  final OrbEntity owner;
  final int ownerId;
  final TeamSide? ownerTeam;
  final Polarity polarity;
  final double dirX;
  final double dirY;
  final double speed;
  final double maxDistance;
  final double radius;

  double distanceTraveled = 0.0;
  bool isActive = true;

  final List<double> _trailX;
  final List<double> _trailY;
  int _trailHead = 0;

  // Layered translucent paints replacing MaskFilter.blur.
  static final ui.Paint _trailPaint = ui.Paint()..style = ui.PaintingStyle.fill;
  static final ui.Paint _outerGlowPaint = ui.Paint()
    ..style = ui.PaintingStyle.fill;
  static final ui.Paint _innerGlowPaint = ui.Paint()
    ..style = ui.PaintingStyle.fill;
  static final ui.Paint _bodyPaint = ui.Paint()..style = ui.PaintingStyle.fill;
  static final ui.Paint _corePaint = ui.Paint()..style = ui.PaintingStyle.fill;

  // Quantized precomputed alpha palettes when fully opaque (avoid per-frame
  // Color allocations during flight; fade phase only runs on last 30%).
  static final List<ui.Color> _cyanTrailColors = List<ui.Color>.generate(
    GameConfig.shotgunTrailLength,
    (i) => GameConfig.neonCyan.withValues(
      alpha: ((i + 1) / GameConfig.shotgunTrailLength) * 0.55,
    ),
  );
  static final List<ui.Color> _magentaTrailColors = List<ui.Color>.generate(
    GameConfig.shotgunTrailLength,
    (i) => GameConfig.neonMagenta.withValues(
      alpha: ((i + 1) / GameConfig.shotgunTrailLength) * 0.55,
    ),
  );
  static final ui.Color _cyanOuterGlow = GameConfig.neonCyan.withValues(alpha: 0.16);
  static final ui.Color _cyanInnerGlow = GameConfig.neonCyan.withValues(alpha: 0.36);
  static final ui.Color _magentaOuterGlow = GameConfig.neonMagenta.withValues(alpha: 0.16);
  static final ui.Color _magentaInnerGlow = GameConfig.neonMagenta.withValues(alpha: 0.36);
  static const ui.Color _coreFullColor = ui.Color(0xEBFFFFFF);

  @override
  void update(double dt) {
    super.update(dt);
    if (!isActive) return;

    // Record previous position in the ring buffer before advancing.
    _trailX[_trailHead] = position.x;
    _trailY[_trailHead] = position.y;
    _trailHead = (_trailHead + 1) % _trailX.length;

    final double step = speed * dt;
    position.x += dirX * step;
    position.y += dirY * step;
    distanceTraveled += step;

    // End projectile cleanly at max range or arena boundary.
    if (distanceTraveled >= maxDistance ||
        position.x < GameConfig.arenaBorderPadding ||
        position.x > GameConfig.arenaWidth - GameConfig.arenaBorderPadding ||
        position.y < GameConfig.arenaBorderPadding ||
        position.y > GameConfig.arenaHeight - GameConfig.arenaBorderPadding) {
      isActive = false;
      removeFromParent();
    }
  }

  @override
  void render(ui.Canvas canvas) {
    if (!isActive) return;

    // Lightweight viewport culling including trail margin.
    final ui.Rect vis = game.camera.visibleWorldRect;
    const double cullPad = 160.0;
    if (position.x + cullPad < vis.left ||
        position.x - cullPad > vis.right ||
        position.y + cullPad < vis.top ||
        position.y - cullPad > vis.bottom) {
      return;
    }

    final double ratio = (distanceTraveled / maxDistance).clamp(0.0, 1.0);
    double alpha = 1.0;
    if (ratio > GameConfig.shotgunFadeStartRatio) {
      final double fadeT =
          (ratio - GameConfig.shotgunFadeStartRatio) /
          (1.0 - GameConfig.shotgunFadeStartRatio);
      alpha = (1.0 - fadeT).clamp(0.0, 1.0);
    }

    final bool isCyan = polarity == Polarity.cyan;
    final color = polarity.color;
    final bool fading = alpha < 0.999;
    final double localCenterX = radius;
    final double localCenterY = radius;

    // Glowing trail dots behind the projectile head (converted to local coords).
    final int len = _trailX.length;
    final trailPalette = isCyan ? _cyanTrailColors : _magentaTrailColors;
    for (int i = 0; i < len; i++) {
      final int idx = (_trailHead + i) % len;
      final double age = (i + 1) / len; // older = smaller, newer = larger
      final double dx = _trailX[idx] - position.x + localCenterX;
      final double dy = _trailY[idx] - position.y + localCenterY;
      _trailPaint.color = fading
          ? color.withValues(alpha: alpha * age * 0.55)
          : trailPalette[i];
      canvas.drawCircle(
        ui.Offset(dx, dy),
        radius * (0.28 + 0.56 * age),
        _trailPaint,
      );
    }

    final center = ui.Offset(localCenterX, localCenterY);
    final double pulse = 1.0 + 0.08 * math.sin(distanceTraveled * 0.05);

    // 2-layer translucent glow replacing MaskFilter.blur.
    _outerGlowPaint.color = fading
        ? color.withValues(alpha: alpha * 0.16)
        : (isCyan ? _cyanOuterGlow : _magentaOuterGlow);
    _innerGlowPaint.color = fading
        ? color.withValues(alpha: alpha * 0.36)
        : (isCyan ? _cyanInnerGlow : _magentaInnerGlow);
    _bodyPaint.color = fading ? color.withValues(alpha: alpha) : color;
    _corePaint.color = fading
        ? const ui.Color(0xFFFFFFFF).withValues(alpha: alpha * 0.92)
        : _coreFullColor;

    canvas.drawCircle(center, radius * 2.4 * pulse, _outerGlowPaint);
    canvas.drawCircle(center, radius * 1.65 * pulse, _innerGlowPaint);
    canvas.drawCircle(center, radius, _bodyPaint);
    canvas.drawCircle(center, radius * 0.45, _corePaint);
  }
}
