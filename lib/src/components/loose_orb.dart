import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flame/components.dart';
import 'package:flame/game.dart';

import '../config.dart';

/// Collectible polarity orb scattered across the arena floor.
class LooseOrb extends PositionComponent with HasGameReference<FlameGame> {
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

  // Static pre-allocated paints per polarity: zero MaskFilter.blur passes and
  // zero per-frame Color allocations across 70+ loose orbs.
  static final ui.Paint _cyanOuterGlowPaint = ui.Paint()
    ..color = GameConfig.neonCyan.withValues(alpha: 0.14)
    ..style = ui.PaintingStyle.fill;
  static final ui.Paint _cyanInnerGlowPaint = ui.Paint()
    ..color = GameConfig.neonCyan.withValues(alpha: 0.30)
    ..style = ui.PaintingStyle.fill;
  static final ui.Paint _cyanBodyPaint = ui.Paint()
    ..color = GameConfig.neonCyan
    ..style = ui.PaintingStyle.fill;
  static final ui.Paint _cyanRimPaint = ui.Paint()
    ..color = ui.Color.lerp(GameConfig.neonCyan, const ui.Color(0xFFFFFFFF), 0.55)!
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 1.6;

  static final ui.Paint _magentaOuterGlowPaint = ui.Paint()
    ..color = GameConfig.neonMagenta.withValues(alpha: 0.14)
    ..style = ui.PaintingStyle.fill;
  static final ui.Paint _magentaInnerGlowPaint = ui.Paint()
    ..color = GameConfig.neonMagenta.withValues(alpha: 0.30)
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
    ..strokeWidth = 1.6;

  static final ui.Paint _corePaint = ui.Paint()
    ..color = const ui.Color(0xDDFFFFFF)
    ..style = ui.PaintingStyle.fill;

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
    // Lightweight viewport culling so off-screen orbs skip all draw calls.
    final ui.Rect vis = game.camera.visibleWorldRect;
    final double cullPad = radius * 2.4;
    if (position.x + cullPad < vis.left ||
        position.x - cullPad > vis.right ||
        position.y + cullPad < vis.top ||
        position.y - cullPad > vis.bottom) {
      return;
    }

    final double bob = 1.0 + 0.12 * math.sin(phase);
    final double r = radius * _spawnScale * bob;
    if (r <= 0.5) return;

    final center = ui.Offset(radius, radius);
    final bool isCyan = polarity == Polarity.cyan;

    // 2-layer translucent halo replacing MaskFilter.blur.
    canvas.drawCircle(
      center,
      r * 2.1,
      isCyan ? _cyanOuterGlowPaint : _magentaOuterGlowPaint,
    );
    canvas.drawCircle(
      center,
      r * 1.45,
      isCyan ? _cyanInnerGlowPaint : _magentaInnerGlowPaint,
    );

    canvas.drawCircle(center, r, isCyan ? _cyanBodyPaint : _magentaBodyPaint);
    canvas.drawCircle(
      center,
      r - 0.8,
      isCyan ? _cyanRimPaint : _magentaRimPaint,
    );

    canvas.drawCircle(
      ui.Offset(center.dx - r * 0.28, center.dy - r * 0.28),
      r * 0.34,
      _corePaint,
    );
  }
}
