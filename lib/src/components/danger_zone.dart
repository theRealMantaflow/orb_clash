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

  bool isActive = true;
  double _duration = GameConfig.matchDuration;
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
  final ui.Path _dashPath = ui.Path();
  final ui.Paint _tintPaint = ui.Paint()..style = ui.PaintingStyle.fill;
  final ui.Paint _edgeOuterGlowPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 22.0;
  final ui.Paint _edgeMidGlowPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 10.0;
  final ui.Paint _edgeCorePaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 3.5
    ..color = GameConfig.zoneEdgeColor;
  final ui.Paint _dashPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 2.0
    ..strokeCap = ui.StrokeCap.round
    ..color = GameConfig.zoneEdgeColor.withValues(alpha: 0.32);

  // Precomputed quantized pulse palettes (zero per-frame Color allocations).
  static const int _pulseSteps = 16;
  static final List<ui.Color> _tintPulseColors = List<ui.Color>.generate(
    _pulseSteps,
    (i) {
      final double pulse = 0.85 + 0.15 * (i / (_pulseSteps - 1));
      return GameConfig.zoneTintColor.withValues(alpha: 0.25 + 0.06 * pulse);
    },
  );
  static final List<ui.Color> _outerGlowColors = List<ui.Color>.generate(
    _pulseSteps,
    (i) {
      final double pulse = 0.85 + 0.15 * (i / (_pulseSteps - 1));
      return GameConfig.zoneEdgeColor.withValues(alpha: 0.16 * pulse);
    },
  );
  static final List<ui.Color> _midGlowColors = List<ui.Color>.generate(
    _pulseSteps,
    (i) {
      final double pulse = 0.85 + 0.15 * (i / (_pulseSteps - 1));
      return GameConfig.zoneEdgeColor.withValues(alpha: 0.32 * pulse);
    },
  );

  /// Progress from 0.0 (start) to 1.0 (fully shrunk).
  double get shrinkProgress =>
      _duration <= 0.0 ? 0.0 : (_elapsed / _duration).clamp(0.0, 1.0);

  /// Resets the danger zone back to full arena size using [duration] (or
  /// [GameConfig.matchDuration] when omitted).
  void reset({double? duration}) {
    _duration = duration ?? GameConfig.matchDuration;
    _elapsed = 0.0;
    currentRadius = GameConfig.zoneStartRadius;
  }

  /// Returns true if the world coordinate lies outside the safe circle.
  bool isOutside(double x, double y) {
    if (!isActive) return false;
    final double dx = x - _centerX;
    final double dy = y - _centerY;
    return (dx * dx + dy * dy) > (currentRadius * currentRadius);
  }

  /// Allocation-light, sqrt-free check for whether `(x, y)` is outside the
  /// safe circle shrunk by [innerMargin] (positive margin pulls boundary inward).
  bool isOutsideWithMargin(double x, double y, double innerMargin) {
    if (!isActive) return false;
    final double r = math.max(0.0, currentRadius - innerMargin);
    final double dx = x - _centerX;
    final double dy = y - _centerY;
    return (dx * dx + dy * dy) > (r * r);
  }

  /// Signed distance from the safe circle edge (negative inside, positive outside).
  double signedDistanceFromEdge(double x, double y) {
    final double dx = x - _centerX;
    final double dy = y - _centerY;
    return math.sqrt(dx * dx + dy * dy) - currentRadius;
  }

  @override
  void update(double dt) {
    if (!isActive || _duration <= 0.0) return;
    _pulseTime += dt;
    _elapsed = math.min(_duration, _elapsed + dt);
    final double t = shrinkProgress;
    currentRadius =
        GameConfig.zoneStartRadius +
        (GameConfig.zoneEndRadius - GameConfig.zoneStartRadius) * t;
  }

  @override
  void render(ui.Canvas canvas) {
    if (!isActive) return;
    // Re-build even-odd path with zero extra Paint allocations.
    _overlayPath.reset();
    _overlayPath.addRect(_outerBounds);
    _overlayPath.addOval(
      ui.Rect.fromCircle(center: _center, radius: currentRadius),
    );

    final int idx =
        (((0.5 + 0.5 * math.sin(_pulseTime * 3.8)) * (_pulseSteps - 1)).round())
            .clamp(0, _pulseSteps - 1);
    _tintPaint.color = _tintPulseColors[idx];
    canvas.drawPath(_overlayPath, _tintPaint);

    // Layered translucent crimson safe boundary (no MaskFilter.blur).
    _edgeOuterGlowPaint.color = _outerGlowColors[idx];
    _edgeMidGlowPaint.color = _midGlowColors[idx];
    canvas.drawCircle(_center, currentRadius, _edgeOuterGlowPaint);
    canvas.drawCircle(_center, currentRadius, _edgeMidGlowPaint);
    canvas.drawCircle(_center, currentRadius, _edgeCorePaint);

    // Batch all 48 inner warning dashes into a single Path (1 draw call).
    const int dashCount = 48;
    const double arcStep = (math.pi * 2.0) / dashCount;
    final double innerR = math.max(12.0, currentRadius - 12.0);
    final rect = ui.Rect.fromCircle(center: _center, radius: innerR);
    final double rot = _pulseTime * 0.08;
    _dashPath.reset();
    for (int i = 0; i < dashCount; i++) {
      _dashPath.addArc(rect, rot + i * arcStep, arcStep * 0.42);
    }
    canvas.drawPath(_dashPath, _dashPaint);
  }
}
