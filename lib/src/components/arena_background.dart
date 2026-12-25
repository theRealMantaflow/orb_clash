import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flame/components.dart';

import '../config.dart';

/// Procedural 2400x2400 dark hex-grid arena with a glowing neon outer border.
///
/// Pre-bakes the static hex grid and arena floor into a cached [ui.Picture] so
/// each frame renders in just a couple of draw calls with zero allocations.
class ArenaBackground extends Component {
  ArenaBackground() : super(priority: -10);

  ui.Picture? _staticPicture;
  final ui.Rect _arenaRect = const ui.Rect.fromLTWH(
    0,
    0,
    GameConfig.arenaWidth,
    GameConfig.arenaHeight,
  );
  final ui.RRect _arenaRRect = ui.RRect.fromRectAndRadius(
    const ui.Rect.fromLTWH(0, 0, GameConfig.arenaWidth, GameConfig.arenaHeight),
    const ui.Radius.circular(42),
  );

  double _pulseTime = 0.0;

  final ui.Paint _borderOuterGlowPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 22.0
    ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 18.0);

  final ui.Paint _borderMidGlowPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 8.0
    ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 6.0);

  final ui.Paint _borderCorePaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 3.0;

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

  @override
  Future<void> onLoad() async {
    await super.onLoad();
    _borderOuterGlowPaint.shader = _borderShader;
    _borderMidGlowPaint.shader = _borderShader;
    _borderCorePaint.shader = _borderShader;
    _staticPicture = _buildStaticPicture();
  }

  ui.Picture _buildStaticPicture() {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);

    // Outer void background beyond the playable arena.
    const double pad = 900.0;
    final voidPaint = ui.Paint()..color = GameConfig.voidColor;
    canvas.drawRect(
      const ui.Rect.fromLTWH(
        -pad,
        -pad,
        GameConfig.arenaWidth + pad * 2,
        GameConfig.arenaHeight + pad * 2,
      ),
      voidPaint,
    );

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

    // Procedural flat-top hex grid path built once.
    final hexPath = ui.Path();
    final innerDotPath = ui.Path();
    const double r = GameConfig.hexRadius;
    const double hexW = r * 2.0;
    final double hexH = math.sqrt(3.0) * r;
    const double colStep = hexW * 0.75;
    final double rowStep = hexH;

    final int cols = (GameConfig.arenaWidth / colStep).ceil() + 2;
    final int rows = (GameConfig.arenaHeight / rowStep).ceil() + 2;

    // Precompute unit vertex offsets for a flat-top hexagon.
    final List<double> vx = List<double>.filled(6, 0);
    final List<double> vy = List<double>.filled(6, 0);
    for (int i = 0; i < 6; i++) {
      final double angle = (math.pi / 3.0) * i;
      vx[i] = math.cos(angle) * (r - 2.0);
      vy[i] = math.sin(angle) * (r - 2.0);
    }

    for (int col = -1; col < cols; col++) {
      final double cx = col * colStep;
      final double yOffset = col.isOdd ? rowStep * 0.5 : 0.0;
      for (int row = -1; row < rows; row++) {
        final double cy = row * rowStep + yOffset;
        hexPath.moveTo(cx + vx[0], cy + vy[0]);
        for (int i = 1; i < 6; i++) {
          hexPath.lineTo(cx + vx[i], cy + vy[i]);
        }
        hexPath.close();

        // Subtle center anchor dot every other hex for depth cues.
        if ((col + row) % 3 == 0) {
          innerDotPath.addOval(
            ui.Rect.fromCircle(center: ui.Offset(cx, cy), radius: 2.0),
          );
        }
      }
    }

    final gridPaint = ui.Paint()
      ..color = GameConfig.hexLineColor
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = GameConfig.hexStrokeWidth;
    canvas.drawPath(hexPath, gridPaint);

    final dotPaint = ui.Paint()
      ..color = GameConfig.hexHighlightColor.withValues(alpha: 0.7)
      ..style = ui.PaintingStyle.fill;
    canvas.drawPath(innerDotPath, dotPaint);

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

    // Crisp center emblem diamond.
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

  @override
  void update(double dt) {
    _pulseTime += dt;
  }

  @override
  void render(ui.Canvas canvas) {
    final pic = _staticPicture;
    if (pic != null) {
      canvas.drawPicture(pic);
    }

    // Subtle breathing glow on the outer neon arena border.
    final double pulse = 0.78 + 0.22 * math.sin(_pulseTime * 2.2);
    _borderOuterGlowPaint.color = ui.Color.fromRGBO(255, 255, 255, 0.45 * pulse);
    _borderMidGlowPaint.color = ui.Color.fromRGBO(255, 255, 255, 0.85 * pulse);
    _borderCorePaint.color = const ui.Color(0xFFFFFFFF);

    canvas.drawRRect(_arenaRRect, _borderOuterGlowPaint);
    canvas.drawRRect(_arenaRRect, _borderMidGlowPaint);
    canvas.drawRRect(_arenaRRect, _borderCorePaint);
  }

  @override
  void onRemove() {
    _staticPicture?.dispose();
    _staticPicture = null;
    super.onRemove();
  }
}
