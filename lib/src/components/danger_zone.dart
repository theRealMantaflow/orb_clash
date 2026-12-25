import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flame/components.dart';

import '../config.dart';

/// Circular shrinking safe boundary for the 90-second match.
///
/// Renders a translucent red danger tint outside the safe circle using an
/// even-odd path and a glowing pulsing crimson edge ring.
class DangerZone extends Component {
  DangerZone() : super(priority: 20);

  double _elapsed = 0.0;
  double _pulseTime = 0.0;
  double currentRadius = GameConfig.zoneStartRadius;

  static const double _centerX = GameConfig.arenaCenterX;
  static const double _centerY = GameConfig.arenaCenterY;
  static const ui.Offset _center = ui.Offset(_centerX, _centerY);
  static const ui.Rect _outerBounds = ui.Rect.fromLTWH(
    -1200,
    -1200,
    GameConfig.arenaWidth + 2400,
    GameConfig.arenaHeight + 2400,
  );

  final ui.Path _overlayPath = ui.Path()..fillType = ui.PathFillType.evenOdd;
  final ui.Paint _tintPaint = ui.Paint()..style = ui.PaintingStyle.fill;
  final ui.Paint _edgeGlowPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 14.0
    ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 12.0);
  final ui.Paint _edgeCorePaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 3.5;
  final ui.Paint _dashPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 2.0
    ..strokeCap = ui.StrokeCap.round;

  /// Progress from 0.0 (start) to 1.0 (fully shrunk).
  double get shrinkProgress =>
      (_elapsed / GameConfig.matchDuration).clamp(0.0, 1.0);

  /// Resets the danger zone back to full arena size.
  void reset() {
    _elapsed = 0.0;
    currentRadius = GameConfig.zoneStartRadius;
  }

  /// Returns true if the world coordinate lies outside the safe circle.
  bool isOutside(double x, double y) {
    final double dx = x - _centerX;
    final double dy = y - _centerY;
    return (dx * dx + dy * dy) > (currentRadius * currentRadius);
  }

  /// Signed distance from the safe circle edge (negative inside, positive outside).
  double signedDistanceFromEdge(double x, double y) {
    final double dx = x - _centerX;
    final double dy = y - _centerY;
    return math.sqrt(dx * dx + dy * dy) - currentRadius;
  }

  @override
  void update(double dt) {
    _pulseTime += dt;
    _elapsed = math.min(GameConfig.matchDuration, _elapsed + dt);
    final double t = shrinkProgress;
    currentRadius =
        GameConfig.zoneStartRadius +
        (GameConfig.zoneEndRadius - GameConfig.zoneStartRadius) * t;
  }

  @override
  void render(ui.Canvas canvas) {
    // Re-build even-odd path with zero extra Paint allocations.
    _overlayPath.reset();
    _overlayPath.addRect(_outerBounds);
    _overlayPath.addOval(
      ui.Rect.fromCircle(center: _center, radius: currentRadius),
    );

    final double pulse = 0.85 + 0.15 * math.sin(_pulseTime * 3.8);
    _tintPaint.color = GameConfig.zoneTintColor.withValues(
      alpha: 0.25 + 0.06 * pulse,
    );
    canvas.drawPath(_overlayPath, _tintPaint);

    // Glowing crimson safe boundary.
    _edgeGlowPaint.color = GameConfig.zoneEdgeColor.withValues(
      alpha: 0.55 * pulse,
    );
    canvas.drawCircle(_center, currentRadius, _edgeGlowPaint);

    _edgeCorePaint.color = GameConfig.zoneEdgeColor.withValues(alpha: 0.95);
    canvas.drawCircle(_center, currentRadius, _edgeCorePaint);

    // Subtle inner warning dashes just inside the edge.
    const int dashCount = 48;
    const double arcStep = (math.pi * 2.0) / dashCount;
    final double innerR = math.max(12.0, currentRadius - 12.0);
    final rect = ui.Rect.fromCircle(center: _center, radius: innerR);
    final double rot = _pulseTime * 0.08;
    _dashPaint.color = GameConfig.zoneEdgeColor.withValues(alpha: 0.32);
    for (int i = 0; i < dashCount; i++) {
      canvas.drawArc(
        rect,
        rot + i * arcStep,
        arcStep * 0.42,
        false,
        _dashPaint,
      );
    }
  }
}
