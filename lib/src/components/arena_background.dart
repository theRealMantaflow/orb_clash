import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flame/components.dart';
import 'package:flame/game.dart';

import '../config.dart';

/// Procedural 2400x2400 dark hex-grid arena with a glowing neon outer border.
///
/// Pre-bakes the static floor, rings, and axes into a lightweight [ui.Picture],
/// computes only the hex cells intersecting [camera.visibleWorldRect] into a
/// single batched [ui.Path] (rebuilt only when the camera crosses a cell edge),
/// and renders the neon outer border with layered translucent strokes (no GPU
/// blur passes).
class ArenaBackground extends Component with HasGameReference<FlameGame> {
  ArenaBackground() : super(priority: -10);

  ui.Picture? _floorPicture;

  static const ui.Rect _arenaRect = ui.Rect.fromLTWH(
    0,
    0,
    GameConfig.arenaWidth,
    GameConfig.arenaHeight,
  );
  static final ui.RRect _arenaRRect = ui.RRect.fromRectAndRadius(
    _arenaRect,
    const ui.Radius.circular(42),
  );

  // Hex grid geometry constants (flat-top).
  static const double _hexR = GameConfig.hexRadius;
  static const double _hexW = _hexR * 2.0;
  static final double _hexH = math.sqrt(3.0) * _hexR;
  static const double _colStep = _hexW * 0.75;
  static final double _rowStep = _hexH;
  static final List<double> _vx = List<double>.generate(
    6,
    (i) => math.cos((math.pi / 3.0) * i) * (_hexR - 2.0),
  );
  static final List<double> _vy = List<double>.generate(
    6,
    (i) => math.sin((math.pi / 3.0) * i) * (_hexR - 2.0),
  );

  // Reusable batched paths and cached visible cell bounds.
  final ui.Path _hexPath = ui.Path();
  final ui.Path _dotPath = ui.Path();
  int _cachedMinCol = 999999;
  int _cachedMaxCol = -999999;
  int _cachedMinRow = 999999;
  int _cachedMaxRow = -999999;

  final ui.Paint _gridPaint = ui.Paint()
    ..color = GameConfig.hexLineColor
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = GameConfig.hexStrokeWidth;

  final ui.Paint _dotPaint = ui.Paint()
    ..color = GameConfig.hexHighlightColor.withValues(alpha: 0.7)
    ..style = ui.PaintingStyle.fill;

  double _pulseTime = 0.0;

  // Layered border strokes replacing MaskFilter.blur passes.
  final ui.Paint _borderOuterGlowPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 28.0;

  final ui.Paint _borderMidGlowPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 12.0;

  final ui.Paint _borderCorePaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 3.2;

  static const ui.Color _borderOuterBase = ui.Color(0xFFFFFFFF);
  static const ui.Color _borderCoreColor = ui.Color(0xFFFFFFFF);

  final ui.Shader _borderShader = ui.Gradient.linear(
    const ui.Offset(0, 0),
    const ui.Offset(GameConfig.arenaWidth, GameConfig.arenaHeight),
    const [
      GameConfig.neonCyan,
      ui.Color(0xFF7B5CFF),
      GameConfig.neonMagenta,
      ui.Color(0xFF7B5CFF),
      GameConfig.neonCyan,
    ],
    const [0.0, 0.25, 0.5, 0.75, 1.0],
  );

  // Precomputed quantized pulse colors to avoid per-frame Color allocations.
  static const int _pulseSteps = 16;
  static final List<ui.Color> _outerPulseColors = List<ui.Color>.generate(
    _pulseSteps,
    (i) {
      final double t = i / (_pulseSteps - 1);
      final double pulse = 0.78 + 0.22 * t;
      return _borderOuterBase.withValues(alpha: 0.14 * pulse);
    },
  );
  static final List<ui.Color> _midPulseColors = List<ui.Color>.generate(
    _pulseSteps,
    (i) {
      final double t = i / (_pulseSteps - 1);
      final double pulse = 0.78 + 0.22 * t;
      return _borderOuterBase.withValues(alpha: 0.34 * pulse);
    },
  );

  @override
  Future<void> onLoad() async {
    await super.onLoad();
    _borderOuterGlowPaint.shader = _borderShader;
    _borderMidGlowPaint.shader = _borderShader;
    _borderCorePaint.shader = _borderShader;
    _borderCorePaint.color = _borderCoreColor;
    _floorPicture = _buildFloorPicture();
  }

  ui.Picture _buildFloorPicture() {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);

    // Subtle deep navy gradient fill clipped to the rounded arena.
    canvas.save();
    canvas.clipRRect(_arenaRRect);

    final floorPaint = ui.Paint()
      ..shader = ui.Gradient.radial(
        const ui.Offset(GameConfig.arenaCenterX, GameConfig.arenaCenterY),
        GameConfig.arenaWidth * 0.72,
        const [
          ui.Color(0xFF12182E),
          GameConfig.backgroundColor,
          ui.Color(0xFF070912),
        ],
        const [0.0, 0.55, 1.0],
      );
    canvas.drawRect(_arenaRect, floorPaint);

    // Subtle spatial landmarks: concentric rings at arena center.
    const center = ui.Offset(GameConfig.arenaCenterX, GameConfig.arenaCenterY);
    final ringPaint = ui.Paint()
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..color = GameConfig.hexHighlightColor.withValues(alpha: 0.8);
    canvas.drawCircle(center, 180, ringPaint);
    canvas.drawCircle(center, 460, ringPaint..strokeWidth = 1.5);
    canvas.drawCircle(
      center,
      780,
      ringPaint..color = GameConfig.hexLineColor.withValues(alpha: 0.85),
    );

    // Subtle cross-axis tick lines for orientation while moving.
    final axisPaint = ui.Paint()
      ..color = GameConfig.hexHighlightColor.withValues(alpha: 0.4)
      ..strokeWidth = 1.5;
    canvas.drawLine(
      const ui.Offset(GameConfig.arenaCenterX, 0),
      const ui.Offset(GameConfig.arenaCenterX, GameConfig.arenaHeight),
      axisPaint,
    );
    canvas.drawLine(
      const ui.Offset(0, GameConfig.arenaCenterY),
      const ui.Offset(GameConfig.arenaWidth, GameConfig.arenaCenterY),
      axisPaint,
    );

    // Crisp center emblem glow.
    final centerGlow = ui.Paint()
      ..shader = ui.Gradient.radial(
        center,
        140,
        [
          GameConfig.neonCyan.withValues(alpha: 0.08),
          GameConfig.neonMagenta.withValues(alpha: 0.03),
          const ui.Color(0x00000000),
        ],
        const [0.0, 0.5, 1.0],
      );
    canvas.drawCircle(center, 140, centerGlow);

    // Inner danger warning band near the wall.
    final warningBandPaint = ui.Paint()
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = 28.0
      ..color = GameConfig.neonMagenta.withValues(alpha: 0.05);
    canvas.drawRRect(_arenaRRect.deflate(14), warningBandPaint);

    canvas.restore();

    return recorder.endRecording();
  }

  void _rebuildVisibleHexes(ui.Rect vis) {
    final int maxValidCol = (GameConfig.arenaWidth / _colStep).ceil() + 1;
    final int maxValidRow = (GameConfig.arenaHeight / _rowStep).ceil() + 1;

    final int minCol = math.max(-1, ((vis.left - _hexR) / _colStep).floor());
    final int maxCol = math.min(
      maxValidCol,
      ((vis.right + _hexR) / _colStep).ceil(),
    );
    final int minRow = math.max(-1, ((vis.top - _hexH) / _rowStep).floor());
    final int maxRow = math.min(
      maxValidRow,
      ((vis.bottom + _hexH) / _rowStep).ceil(),
    );

    if (minCol == _cachedMinCol &&
        maxCol == _cachedMaxCol &&
        minRow == _cachedMinRow &&
        maxRow == _cachedMaxRow) {
      return;
    }

    _cachedMinCol = minCol;
    _cachedMaxCol = maxCol;
    _cachedMinRow = minRow;
    _cachedMaxRow = maxRow;

    _hexPath.reset();
    _dotPath.reset();

    for (int col = minCol; col <= maxCol; col++) {
      final double cx = col * _colStep;
      final double yOffset = col.isOdd ? _rowStep * 0.5 : 0.0;
      for (int row = minRow; row <= maxRow; row++) {
        final double cy = row * _rowStep + yOffset;
        _hexPath.moveTo(cx + _vx[0], cy + _vy[0]);
        for (int i = 1; i < 6; i++) {
          _hexPath.lineTo(cx + _vx[i], cy + _vy[i]);
        }
        _hexPath.close();

        if ((col + row) % 3 == 0) {
          _dotPath.addOval(
            ui.Rect.fromCircle(center: ui.Offset(cx, cy), radius: 2.0),
          );
        }
      }
    }
  }

  @override
  void update(double dt) {
    _pulseTime += dt;
  }

  @override
  void render(ui.Canvas canvas) {
    final pic = _floorPicture;
    if (pic != null) {
      canvas.drawPicture(pic);
    }

    // Draw only hex cells intersecting the active camera viewport, clipped
    // cleanly to the rounded arena border.
    final ui.Rect vis = game.camera.visibleWorldRect;
    _rebuildVisibleHexes(vis);

    canvas.save();
    canvas.clipRRect(_arenaRRect);
    canvas.drawPath(_hexPath, _gridPaint);
    canvas.drawPath(_dotPath, _dotPaint);
    canvas.restore();

    // Subtle breathing glow on the outer neon arena border using layered
    // translucent strokes (zero MaskFilter.blur passes, zero allocations).
    final int idx =
        (((0.5 + 0.5 * math.sin(_pulseTime * 2.2)) * (_pulseSteps - 1)).round())
            .clamp(0, _pulseSteps - 1);
    _borderOuterGlowPaint.color = _outerPulseColors[idx];
    _borderMidGlowPaint.color = _midPulseColors[idx];

    canvas.drawRRect(_arenaRRect, _borderOuterGlowPaint);
    canvas.drawRRect(_arenaRRect, _borderMidGlowPaint);
    canvas.drawRRect(_arenaRRect, _borderCorePaint);
  }

  @override
  void onRemove() {
    _floorPicture?.dispose();
    _floorPicture = null;
    super.onRemove();
  }
}
