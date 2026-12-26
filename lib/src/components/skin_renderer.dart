import 'dart:math' as math;
import 'dart:ui' as ui;

import '../config.dart';

/// Shared allocation-free procedural skin renderer used by both in-game
/// `OrbEntity.render()` and Flutter UI skin previews (`MainMenuOverlay` and
/// `ShopOverlay`).
///
/// Strictly avoids `MaskFilter.blur`, `saveLayer`, and per-frame allocations
/// by reusing caller-supplied or hoisted static [ui.Paint] and [ui.Path] objects.
class SkinRenderer {
  SkinRenderer._();

  // Precomputed unit hexagon vertices (pointy-top feels crisp for Cyber Hex).
  static final List<double> _hexCos = List<double>.generate(
    6,
    (i) => math.cos((math.pi / 3.0) * i - math.pi / 6.0),
  );
  static final List<double> _hexSin = List<double>.generate(
    6,
    (i) => math.sin((math.pi / 3.0) * i - math.pi / 6.0),
  );

  // Precomputed fissure direction table for Lava Core (angles in radians).
  static const List<double> _crackAngles = [0.35, 1.48, 2.52, 3.72, 4.95, 5.75];

  // Shared static reusable Path & Paint objects (single-threaded Dart UI isolate).
  static final ui.Path _path = ui.Path();
  static final ui.Path _subPath = ui.Path();

  static final ui.Paint _fillPaint = ui.Paint()..style = ui.PaintingStyle.fill;
  static final ui.Paint _strokePaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeJoin = ui.StrokeJoin.round
    ..strokeCap = ui.StrokeCap.round;

  static const ui.Color _whiteSoft = ui.Color(0x55FFFFFF);
  static const ui.Color _whiteMid = ui.Color(0x88FFFFFF);
  static const ui.Color _whiteBright = ui.Color(0xEEFFFFFF);
  static const ui.Color _obsidianFill = ui.Color(0xFF1A141C);
  static const ui.Color _obsidianRim = ui.Color(0xFF2B202E);
  static const ui.Color _lavaGlow = ui.Color(0xFFFF6D00);
  static const ui.Color _lavaCore = ui.Color(0xFFFFD166);
  static const ui.Color _slimeBlushCyan = ui.Color(0x66FF8EC7);
  static const ui.Color _slimeBlushMagenta = ui.Color(0x66FFD1DC);
  static const ui.Color _shurikenDark = ui.Color(0xCC0D1322);
  static const ui.Color _planetBandBack = ui.Color(0x44FFFFFF);
  static const ui.Color _planetBandFront = ui.Color(0xCCFFFFFF);

  /// Renders the back layer of a skin (behind the main body circle),
  /// such as Cosmic Planet's rear tilted ring band.
  static void renderBackLayer(
    ui.Canvas canvas, {
    required String skinId,
    required ui.Offset center,
    required double radius,
    required Polarity polarity,
    required double time,
  }) {
    if (skinId != 'cosmic_planet') return;
    _drawPlanetRingHalf(
      canvas,
      center: center,
      radius: radius,
      polarity: polarity,
      isFront: false,
      time: time,
    );
  }

  /// Renders the main body silhouette for [skinId].
  /// For `cyber_hex` and `lava_core`, draws stylized geometry inside/over
  /// the body; most skins use the caller's radial-shaded circle body.
  static void renderBodyOverlay(
    ui.Canvas canvas, {
    required String skinId,
    required ui.Offset center,
    required double radius,
    required Polarity polarity,
    required double time,
  }) {
    final bool isCyan = polarity == Polarity.cyan;
    final ui.Color color = polarity.color;

    switch (skinId) {
      case 'classic_neon':
        // Clean glowing inner ring accentuating the classic neon core.
        _strokePaint
          ..color = _whiteSoft
          ..strokeWidth = math.max(1.2, radius * 0.065);
        canvas.drawCircle(center, radius * 0.66, _strokePaint);
        _strokePaint
          ..color = color.withValues(alpha: 0.45)
          ..strokeWidth = math.max(1.0, radius * 0.045);
        canvas.drawCircle(center, radius * 0.82, _strokePaint);

      case 'cute_slime':
        // Soft glossy inner wobble halo + sweet cheek blushes.
        final double wobble = 1.0 + 0.04 * math.sin(time * 5.2);
        _fillPaint.color = const ui.Color(0x36FFFFFF);
        canvas.drawOval(
          ui.Rect.fromCenter(
            center: ui.Offset(
              center.dx - radius * 0.24,
              center.dy - radius * 0.34,
            ),
            width: radius * 0.72 * wobble,
            height: radius * 0.34,
          ),
          _fillPaint,
        );
        _fillPaint.color = const ui.Color(0x55FFFFFF);
        canvas.drawCircle(
          ui.Offset(center.dx + radius * 0.24, center.dy - radius * 0.40),
          radius * 0.11,
          _fillPaint,
        );
        // Cute cheek blush ovals positioned on the lower flanks.
        _fillPaint.color = isCyan ? _slimeBlushCyan : _slimeBlushMagenta;
        final double cheekY = center.dy + radius * 0.20;
        canvas.drawOval(
          ui.Rect.fromCenter(
            center: ui.Offset(center.dx - radius * 0.46, cheekY),
            width: radius * 0.30,
            height: radius * 0.16,
          ),
          _fillPaint,
        );
        canvas.drawOval(
          ui.Rect.fromCenter(
            center: ui.Offset(center.dx + radius * 0.46, cheekY),
            width: radius * 0.30,
            height: radius * 0.16,
          ),
          _fillPaint,
        );

      case 'cosmic_planet':
        // Subtle atmospheric latitude stripes on the planet body + front ring.
        _strokePaint
          ..color = const ui.Color(0x28FFFFFF)
          ..strokeWidth = math.max(1.2, radius * 0.10);
        canvas.drawArc(
          ui.Rect.fromCenter(
            center: ui.Offset(center.dx, center.dy + radius * 0.12),
            width: radius * 1.55,
            height: radius * 0.42,
          ),
          0.18,
          math.pi - 0.36,
          false,
          _strokePaint,
        );
        // Tiny star speckles inside the atmosphere.
        _fillPaint.color = _whiteBright;
        canvas.drawCircle(
          ui.Offset(center.dx - radius * 0.38, center.dy + radius * 0.32),
          math.max(1.0, radius * 0.045),
          _fillPaint,
        );
        canvas.drawCircle(
          ui.Offset(center.dx + radius * 0.42, center.dy - radius * 0.26),
          math.max(0.9, radius * 0.04),
          _fillPaint,
        );
        _drawPlanetRingHalf(
          canvas,
          center: center,
          radius: radius,
          polarity: polarity,
          isFront: true,
          time: time,
        );

      case 'cyber_hex':
        // Crisp inner hexagon frame + radial circuit trace lines & corner nodes.
        final double outerR = radius * 0.90;
        final double innerR = radius * 0.54;
        _buildHexPath(_path, center, outerR);
        _strokePaint
          ..color = _whiteMid
          ..strokeWidth = math.max(1.4, radius * 0.075);
        canvas.drawPath(_path, _strokePaint);

        _buildHexPath(_subPath, center, innerR);
        _strokePaint
          ..color = color.withValues(alpha: 0.72)
          ..strokeWidth = math.max(1.0, radius * 0.045);
        canvas.drawPath(_subPath, _strokePaint);

        // Circuit spokes + glowing vertex dots.
        _fillPaint.color = _whiteBright;
        final double nodeR = math.max(1.2, radius * 0.06);
        _strokePaint
          ..color = const ui.Color(0x99FFFFFF)
          ..strokeWidth = math.max(1.0, radius * 0.04);
        for (int i = 0; i < 6; i++) {
          final double ox = center.dx + _hexCos[i] * outerR;
          final double oy = center.dy + _hexSin[i] * outerR;
          if (i.isEven) {
            final double ix = center.dx + _hexCos[i] * innerR;
            final double iy = center.dy + _hexSin[i] * innerR;
            canvas.drawLine(ui.Offset(ix, iy), ui.Offset(ox, oy), _strokePaint);
            canvas.drawCircle(ui.Offset(ox, oy), nodeR, _fillPaint);
          }
        }

      case 'ninja_star':
        // Rotating 4-point shuriken emblem inside the core.
        final double angle = time * 3.1;
        final double tipR = radius * 0.84;
        final double waistR = radius * 0.28;

        _path.reset();
        for (int i = 0; i < 4; i++) {
          final double aTip = angle + i * (math.pi / 2.0);
          final double aWaist = aTip + (math.pi / 4.0);
          final double tx = center.dx + math.cos(aTip) * tipR;
          final double ty = center.dy + math.sin(aTip) * tipR;
          final double wx = center.dx + math.cos(aWaist) * waistR;
          final double wy = center.dy + math.sin(aWaist) * waistR;
          if (i == 0) {
            _path.moveTo(tx, ty);
          } else {
            _path.lineTo(tx, ty);
          }
          _path.lineTo(wx, wy);
        }
        _path.close();

        // Dark metal blades with crisp neon polarity edge.
        _fillPaint.color = _shurikenDark;
        canvas.drawPath(_path, _fillPaint);
        _strokePaint
          ..color = _whiteMid
          ..strokeWidth = math.max(1.2, radius * 0.055);
        canvas.drawPath(_path, _strokePaint);

        // Center hub ring.
        _fillPaint.color = color;
        canvas.drawCircle(center, radius * 0.20, _fillPaint);
        _fillPaint.color = const ui.Color(0xFF0B0E1A);
        canvas.drawCircle(center, radius * 0.09, _fillPaint);

      case 'lava_core':
        // Cracked obsidian outer crust rim with bright glowing magma fissures.
        final double pulse = 0.72 + 0.28 * math.sin(time * 5.0);
        _strokePaint
          ..color = _obsidianRim
          ..strokeWidth = math.max(3.0, radius * 0.24);
        canvas.drawCircle(center, radius * 0.88, _strokePaint);

        _strokePaint
          ..color = _obsidianFill
          ..strokeWidth = math.max(2.0, radius * 0.14);
        canvas.drawCircle(center, radius * 0.90, _strokePaint);

        // Magma fissure lines radiating across the obsidian crust.
        _path.reset();
        for (int i = 0; i < _crackAngles.length; i++) {
          final double a = _crackAngles[i];
          final double r0 = radius * (i.isEven ? 0.56 : 0.66);
          final double rMid = radius * 0.80;
          final double r1 = radius * 0.99;
          final double bend = i.isEven ? 0.14 : -0.16;

          _path.moveTo(
            center.dx + math.cos(a) * r0,
            center.dy + math.sin(a) * r0,
          );
          _path.lineTo(
            center.dx + math.cos(a + bend) * rMid,
            center.dy + math.sin(a + bend) * rMid,
          );
          _path.lineTo(
            center.dx + math.cos(a - bend * 0.4) * r1,
            center.dy + math.sin(a - bend * 0.4) * r1,
          );
        }

        // Wide molten orange halo + bright yellow-white core crack.
        _strokePaint
          ..color = _lavaGlow.withValues(alpha: 0.78 * pulse)
          ..strokeWidth = math.max(2.4, radius * 0.13);
        canvas.drawPath(_path, _strokePaint);

        _strokePaint
          ..color = _lavaCore.withValues(alpha: 0.92 * pulse)
          ..strokeWidth = math.max(1.1, radius * 0.055);
        canvas.drawPath(_path, _strokePaint);

      default:
        break;
    }
  }

  static void _drawPlanetRingHalf(
    ui.Canvas canvas, {
    required ui.Offset center,
    required double radius,
    required Polarity polarity,
    required bool isFront,
    required double time,
  }) {
    final double tilt = -0.36 + 0.04 * math.sin(time * 1.4);
    final double rx = radius * 1.48;
    final double ry = radius * 0.42;

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(tilt);

    final rect = ui.Rect.fromCenter(
      center: ui.Offset.zero,
      width: rx * 2.0,
      height: ry * 2.0,
    );
    final double startAngle = isFront ? 0.0 : math.pi;

    // Outer translucent glow stroke (no blur).
    _strokePaint
      ..color = polarity.color.withValues(alpha: isFront ? 0.42 : 0.22)
      ..strokeWidth = math.max(3.5, radius * 0.22);
    canvas.drawArc(rect, startAngle, math.pi, false, _strokePaint);

    // Crisp icy ring core.
    _strokePaint
      ..color = isFront ? _planetBandFront : _planetBandBack
      ..strokeWidth = math.max(1.5, radius * 0.09);
    canvas.drawArc(rect, startAngle, math.pi, false, _strokePaint);

    canvas.restore();
  }

  static void _buildHexPath(ui.Path target, ui.Offset center, double r) {
    target.reset();
    target.moveTo(center.dx + _hexCos[0] * r, center.dy + _hexSin[0] * r);
    for (int i = 1; i < 6; i++) {
      target.lineTo(center.dx + _hexCos[i] * r, center.dy + _hexSin[i] * r);
    }
    target.close();
  }
}
