import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flame/components.dart';

import '../config.dart';
import 'orb_entity.dart';

/// Fast radial projectile fired when releasing the SHOTGUN button.
/// Travels [maxDistance] units leaving a glowing neon trail before fading out.
class ShotgunProjectile extends PositionComponent {
  ShotgunProjectile({
    required this.owner,
    required this.polarity,
    required Vector2 startPosition,
    required this.dirX,
    required this.dirY,
    this.speed = GameConfig.shotgunProjectileSpeed,
    this.maxDistance = GameConfig.shotgunMaxDistance,
    this.radius = GameConfig.shotgunProjectileRadius,
  }) : _trailX = List<double>.filled(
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

  static final ui.Paint _trailPaint = ui.Paint()..style = ui.PaintingStyle.fill;
  static final ui.Paint _glowPaint = ui.Paint()
    ..style = ui.PaintingStyle.fill
    ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 9.0);
  static final ui.Paint _bodyPaint = ui.Paint()..style = ui.PaintingStyle.fill;
  static final ui.Paint _corePaint = ui.Paint()..style = ui.PaintingStyle.fill;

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

    final double ratio = (distanceTraveled / maxDistance).clamp(0.0, 1.0);
    double alpha = 1.0;
    if (ratio > GameConfig.shotgunFadeStartRatio) {
      final double fadeT =
          (ratio - GameConfig.shotgunFadeStartRatio) /
          (1.0 - GameConfig.shotgunFadeStartRatio);
      alpha = (1.0 - fadeT).clamp(0.0, 1.0);
    }

    final color = polarity.color;
    final double localCenterX = radius;
    final double localCenterY = radius;

    // Glowing trail dots behind the projectile head (converted to local coords).
    final int len = _trailX.length;
    for (int i = 0; i < len; i++) {
      final int idx = (_trailHead + i) % len;
      final double age = (i + 1) / len; // older = smaller, newer = larger
      final double dx = _trailX[idx] - position.x + localCenterX;
      final double dy = _trailY[idx] - position.y + localCenterY;
      _trailPaint.color = color.withValues(alpha: alpha * age * 0.55);
      canvas.drawCircle(ui.Offset(dx, dy), radius * (0.28 + 0.56 * age), _trailPaint);
    }

    final center = ui.Offset(localCenterX, localCenterY);
    final double pulse = 1.0 + 0.08 * math.sin(distanceTraveled * 0.05);

    _glowPaint.color = color.withValues(alpha: alpha * 0.72);
    canvas.drawCircle(center, radius * 1.75 * pulse, _glowPaint);

    _bodyPaint.color = color.withValues(alpha: alpha);
    canvas.drawCircle(center, radius, _bodyPaint);

    _corePaint.color = const ui.Color(0xFFFFFFFF).withValues(alpha: alpha * 0.92);
    canvas.drawCircle(center, radius * 0.45, _corePaint);
  }
}
