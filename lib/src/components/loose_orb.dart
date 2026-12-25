import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flame/components.dart';

import '../config.dart';

/// Collectible polarity orb scattered across the arena floor.
class LooseOrb extends PositionComponent {
  LooseOrb({
    required Vector2 startPosition,
    required this.polarity,
    double vx = 0.0,
    double vy = 0.0,
    this.radius = GameConfig.looseOrbRadius,
    this.phase = 0.0,
  }) : velocity = Vector2(vx, vy),
       super(
         position: startPosition,
         size: Vector2.all(radius * 2),
         anchor: Anchor.center,
         priority: 4,
       );

  final Polarity polarity;
  final double radius;
  final Vector2 velocity;

  double phase;
  double _spawnScale = 0.0;
  bool isCollected = false;

  // Shared static paints to minimize per-orb allocations across 70+ orbs.
  static final ui.Paint _glowPaint = ui.Paint()
    ..style = ui.PaintingStyle.fill
    ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 7.0);
  static final ui.Paint _bodyPaint = ui.Paint()..style = ui.PaintingStyle.fill;
  static final ui.Paint _corePaint = ui.Paint()
    ..color = const ui.Color(0xDDFFFFFF)
    ..style = ui.PaintingStyle.fill;
  static final ui.Paint _rimPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 1.6;

  @override
  void update(double dt) {
    super.update(dt);
    phase += dt * 3.4;

    if (_spawnScale < 1.0) {
      _spawnScale = math.min(1.0, _spawnScale + dt * 5.0);
    }

    if (velocity.length2 > 1.0) {
      position.x += velocity.x * dt;
      position.y += velocity.y * dt;

      final double drag = math.exp(-GameConfig.looseOrbFriction * dt);
      velocity.x *= drag;
      velocity.y *= drag;

      // Soft bounce inside the glowing arena wall.
      final double minBound = radius + GameConfig.arenaBorderPadding + 8.0;
      final double maxX =
          GameConfig.arenaWidth - radius - GameConfig.arenaBorderPadding - 8.0;
      final double maxY =
          GameConfig.arenaHeight - radius - GameConfig.arenaBorderPadding - 8.0;

      if (position.x < minBound) {
        position.x = minBound;
        velocity.x = velocity.x.abs() * 0.6;
      } else if (position.x > maxX) {
        position.x = maxX;
        velocity.x = -velocity.x.abs() * 0.6;
      }
      if (position.y < minBound) {
        position.y = minBound;
        velocity.y = velocity.y.abs() * 0.6;
      } else if (position.y > maxY) {
        position.y = maxY;
        velocity.y = -velocity.y.abs() * 0.6;
      }
    } else if (velocity.length2 > 0.0) {
      velocity.setZero();
    }
  }

  @override
  void render(ui.Canvas canvas) {
    final double bob = 1.0 + 0.12 * math.sin(phase);
    final double r = radius * _spawnScale * bob;
    if (r <= 0.5) return;

    final center = ui.Offset(radius, radius);
    final color = polarity.color;

    _glowPaint.color = color.withValues(alpha: 0.42);
    canvas.drawCircle(center, r * 1.45, _glowPaint);

    _bodyPaint.color = color;
    canvas.drawCircle(center, r, _bodyPaint);

    _rimPaint.color = ui.Color.lerp(color, const ui.Color(0xFFFFFFFF), 0.55)!;
    canvas.drawCircle(center, r - 0.8, _rimPaint);

    canvas.drawCircle(
      ui.Offset(center.dx - r * 0.28, center.dy - r * 0.28),
      r * 0.34,
      _corePaint,
    );
  }
}
