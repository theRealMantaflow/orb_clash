import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flame/components.dart';
import 'package:flame/game.dart';

/// Lightweight expanding neon ripple ring for bounces, steals, flips, and KOs.
class RippleEffect extends Component with HasGameReference<FlameGame> {
  RippleEffect({
    required this.centerX,
    required this.centerY,
    required this.startRadius,
    required this.endRadius,
    required this.color,
    this.duration = 0.32,
    this.strokeWidth = 4.5,
  }) : super(priority: 15);

  final double centerX;
  final double centerY;
  final double startRadius;
  final double endRadius;
  final ui.Color color;
  final double duration;
  final double strokeWidth;

  double _elapsed = 0.0;
  final ui.Paint _paint = ui.Paint()..style = ui.PaintingStyle.stroke;

  @override
  void update(double dt) {
    _elapsed += dt;
    if (_elapsed >= duration) {
      removeFromParent();
    }
  }

  @override
  void render(ui.Canvas canvas) {
    final double t = (_elapsed / duration).clamp(0.0, 1.0);
    final double eased = 1.0 - (1.0 - t) * (1.0 - t);
    final double radius = startRadius + (endRadius - startRadius) * eased;

    final ui.Rect vis = game.camera.visibleWorldRect;
    final double pad = radius + strokeWidth;
    if (centerX + pad < vis.left ||
        centerX - pad > vis.right ||
        centerY + pad < vis.top ||
        centerY - pad > vis.bottom) {
      return;
    }

    final double alpha = (1.0 - t) * 0.88;

    _paint
      ..color = color.withValues(alpha: alpha)
      ..strokeWidth = strokeWidth * (1.0 - t * 0.65);

    canvas.drawCircle(ui.Offset(centerX, centerY), radius, _paint);
  }
}

/// Allocation-light radial spark burst for orb shatters, steals, and knockouts.
class SparkBurst extends Component with HasGameReference<FlameGame> {
  SparkBurst({
    required double x,
    required double y,
    required this.primaryColor,
    ui.Color? secondaryColor,
    int count = 10,
    double minSpeed = 90.0,
    double maxSpeed = 260.0,
    double minSize = 2.5,
    double maxSize = 5.5,
    this.duration = 0.38,
    math.Random? random,
  }) : _originX = x,
       _originY = y,
       _maxReach = maxSpeed * duration + maxSize,
       secondaryColor = secondaryColor ?? primaryColor,
       _count = count,
       _px = List<double>.filled(count, x),
       _py = List<double>.filled(count, y),
       _vx = List<double>.filled(count, 0),
       _vy = List<double>.filled(count, 0),
       _size = List<double>.filled(count, minSize),
       _isSecondary = List<bool>.filled(count, false),
       super(priority: 16) {
    final rng = random ?? math.Random();
    for (int i = 0; i < count; i++) {
      final double angle =
          (math.pi * 2.0 * i) / count + (rng.nextDouble() - 0.5) * 0.45;
      final double speed = minSpeed + rng.nextDouble() * (maxSpeed - minSpeed);
      _vx[i] = math.cos(angle) * speed;
      _vy[i] = math.sin(angle) * speed;
      _size[i] = minSize + rng.nextDouble() * (maxSize - minSize);
      _isSecondary[i] = rng.nextBool();
    }
  }

  final double _originX;
  final double _originY;
  final double _maxReach;
  final ui.Color primaryColor;
  final ui.Color secondaryColor;
  final int _count;
  final double duration;

  final List<double> _px;
  final List<double> _py;
  final List<double> _vx;
  final List<double> _vy;
  final List<double> _size;
  final List<bool> _isSecondary;

  double _elapsed = 0.0;
  final ui.Paint _paint = ui.Paint()..style = ui.PaintingStyle.fill;

  @override
  void update(double dt) {
    _elapsed += dt;
    if (_elapsed >= duration) {
      removeFromParent();
      return;
    }
    final double drag = math.exp(-4.5 * dt);
    for (int i = 0; i < _count; i++) {
      _px[i] += _vx[i] * dt;
      _py[i] += _vy[i] * dt;
      _vx[i] *= drag;
      _vy[i] *= drag;
    }
  }

  @override
  void render(ui.Canvas canvas) {
    final ui.Rect vis = game.camera.visibleWorldRect;
    if (_originX + _maxReach < vis.left ||
        _originX - _maxReach > vis.right ||
        _originY + _maxReach < vis.top ||
        _originY - _maxReach > vis.bottom) {
      return;
    }

    final double t = (_elapsed / duration).clamp(0.0, 1.0);
    final double alpha = 1.0 - t * t;
    final double shrink = 1.0 - t * 0.65;

    for (int i = 0; i < _count; i++) {
      final ui.Color base = _isSecondary[i] ? secondaryColor : primaryColor;
      _paint.color = base.withValues(alpha: alpha);
      canvas.drawCircle(
        ui.Offset(_px[i], _py[i]),
        _size[i] * shrink,
        _paint,
      );
    }
  }
}
