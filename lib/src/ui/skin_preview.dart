import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

import '../components/skin_renderer.dart';
import '../config.dart';

/// Shared crisp coin badge widget used across Menu, Shop, and Results.
class CoinBadge extends StatelessWidget {
  const CoinBadge({
    super.key,
    required this.coins,
    this.compact = false,
    this.fillOpacity = 0.90,
  });

  final int coins;
  final bool compact;
  final double fillOpacity;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: compact ? null : 36.0,
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 9 : 12,
        vertical: compact ? 4 : 0,
      ),
      alignment: compact ? null : Alignment.center,
      decoration: BoxDecoration(
        color: GameConfig.backgroundColor.withValues(alpha: fillOpacity),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color(0xFFFFD54F).withValues(alpha: 0.85),
          width: 1.4,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.monetization_on_rounded,
            color: const Color(0xFFFFD54F),
            size: compact ? 14 : 16,
          ),
          const SizedBox(width: 5),
          Text(
            '$coins',
            style: GoogleFonts.orbitron(
              color: const Color(0xFFFFE58A),
              fontSize: compact ? 11 : 12,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
            ),
          ),
        ],
      ),
    );
  }
}

/// Shared crisp dark translucent modal shell (zero BackdropFilter / blur).
class NeonModalShell extends StatelessWidget {
  const NeonModalShell({
    super.key,
    required this.title,
    required this.accent,
    required this.onClose,
    required this.child,
    this.headerTrailing,
    this.maxWidth = 620,
    this.maxHeight = 326,
    this.icon,
  });

  final String title;
  final Color accent;
  final VoidCallback onClose;
  final Widget child;
  final Widget? headerTrailing;
  final double maxWidth;
  final double maxHeight;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xB3060811),
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: maxWidth,
                maxHeight: maxHeight,
              ),
              child: Container(
                decoration: BoxDecoration(
                  color: GameConfig.backgroundColor.withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: accent.withValues(alpha: 0.85),
                    width: 1.8,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Header row
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 10, 8),
                      child: Row(
                        children: [
                          if (icon != null) ...[
                            Icon(icon, color: accent, size: 18),
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.orbitron(
                                color: Colors.white,
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.6,
                              ),
                            ),
                          ),
                          if (headerTrailing != null) ...[
                            headerTrailing!,
                            const SizedBox(width: 8),
                          ],
                          Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: onClose,
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: Colors.white24,
                                    width: 1.0,
                                  ),
                                ),
                                child: const Icon(
                                  Icons.close_rounded,
                                  color: Colors.white70,
                                  size: 18,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Divider(
                      height: 1,
                      thickness: 1,
                      color: accent.withValues(alpha: 0.25),
                    ),
                    Flexible(child: child),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Lightweight procedural preview of any core skin using the shared
/// [SkinRenderer]. Optionally animates a mini spinning ring around the core.
class SkinPreview extends StatefulWidget {
  const SkinPreview({
    super.key,
    required this.skinId,
    this.size = 96,
    this.polarity = Polarity.cyan,
    this.showRing = true,
    this.animate = true,
    this.orbCount = 6,
  });

  final String skinId;
  final double size;
  final Polarity polarity;
  final bool showRing;
  final bool animate;
  final int orbCount;

  @override
  State<SkinPreview> createState() => _SkinPreviewState();
}

class _SkinPreviewState extends State<SkinPreview>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  @override
  void initState() {
    super.initState();
    if (widget.animate) {
      _controller = AnimationController(
        vsync: this,
        duration: const Duration(seconds: 6),
      )..repeat();
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return RepaintBoundary(
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: controller == null
            ? CustomPaint(
                painter: _SkinPreviewPainter(
                  skinId: widget.skinId,
                  polarity: widget.polarity,
                  showRing: widget.showRing,
                  orbCount: widget.orbCount,
                  animation: null,
                ),
              )
            : CustomPaint(
                painter: _SkinPreviewPainter(
                  skinId: widget.skinId,
                  polarity: widget.polarity,
                  showRing: widget.showRing,
                  orbCount: widget.orbCount,
                  animation: controller,
                ),
              ),
      ),
    );
  }
}

class _SkinPreviewPainter extends CustomPainter {
  _SkinPreviewPainter({
    required this.skinId,
    required this.polarity,
    required this.showRing,
    required this.orbCount,
    required this.animation,
  }) : super(repaint: animation);

  final String skinId;
  final Polarity polarity;
  final bool showRing;
  final int orbCount;
  final Animation<double>? animation;

  static final Paint _auraOuterPaint = Paint()..style = PaintingStyle.fill;
  static final Paint _auraInnerPaint = Paint()..style = PaintingStyle.fill;
  static final Paint _ringTrackPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.6;
  static final Paint _bodyPaint = Paint()..style = PaintingStyle.fill;
  static final Paint _rimPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.0;
  static final Paint _orbGlowPaint = Paint()..style = PaintingStyle.fill;
  static final Paint _orbPaint = Paint()..style = PaintingStyle.fill;
  static final Paint _highlightPaint = Paint()
    ..color = const Color(0xCCFFFFFF)
    ..style = PaintingStyle.fill;
  static final Paint _eyeWhitePaint = Paint()
    ..color = const Color(0xFFF6FAFF)
    ..style = PaintingStyle.fill;
  static final Paint _eyeOutlinePaint = Paint()
    ..color = const Color(0xFF0A0D18)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.4;
  static final Paint _pupilPaint = Paint()
    ..color = const Color(0xFF070A14)
    ..style = PaintingStyle.fill;
  static final Paint _glintPaint = Paint()
    ..color = const Color(0xFFFFFFFF)
    ..style = PaintingStyle.fill;

  @override
  void paint(Canvas canvas, Size size) {
    final double t = (animation?.value ?? 0.25) * 6.0;
    final double minDim = math.min(size.width, size.height);
    final Offset center = Offset(size.width / 2, size.height / 2);
    final double radius = showRing ? minDim * 0.24 : minDim * 0.36;
    final double orbitR = minDim * 0.41;
    final Color color = polarity.color;
    final bool isCyan = polarity == Polarity.cyan;

    // 1. Soft layered aura (no blur).
    _auraOuterPaint.color = color.withValues(alpha: 0.09);
    _auraInnerPaint.color = color.withValues(alpha: 0.18);
    canvas.drawCircle(center, radius * (showRing ? 2.1 : 1.38), _auraOuterPaint);
    canvas.drawCircle(center, radius * (showRing ? 1.5 : 1.18), _auraInnerPaint);

    // 2. Mini spinning ring track & orbiting orbs.
    if (showRing) {
      _ringTrackPaint.color = color.withValues(alpha: 0.32);
      canvas.drawCircle(center, orbitR, _ringTrackPaint);

      final double orbR = math.max(3.2, minDim * 0.052);
      final double baseAngle = t * (math.pi * 2.0 / 6.0) * 1.4;
      _orbGlowPaint.color = color.withValues(alpha: 0.28);
      _orbPaint.color = color;

      for (int i = 0; i < orbCount; i++) {
        final double a = baseAngle + (math.pi * 2.0 * i) / orbCount;
        final ox = center.dx + math.cos(a) * orbitR;
        final oy = center.dy + math.sin(a) * orbitR;
        final oPos = Offset(ox, oy);
        canvas.drawCircle(oPos, orbR * 1.65, _orbGlowPaint);
        canvas.drawCircle(oPos, orbR, _orbPaint);
        canvas.drawCircle(
          Offset(ox - orbR * 0.26, oy - orbR * 0.26),
          orbR * 0.34,
          _highlightPaint,
        );
      }
    }

    // 3. Skin back layer (Cosmic Planet rear ring).
    SkinRenderer.renderBackLayer(
      canvas,
      skinId: skinId,
      center: center,
      radius: radius,
      polarity: polarity,
      time: t,
    );

    // 4. Radial core body.
    _bodyPaint.shader = ui.Gradient.radial(
      Offset(center.dx - radius * 0.28, center.dy - radius * 0.30),
      radius * 1.25,
      [
        isCyan ? const Color(0xFF75F8FF) : const Color(0xFFFF75D0),
        color,
        polarity.coreDarkColor,
      ],
      const [0.0, 0.55, 1.0],
    );
    canvas.drawCircle(center, radius, _bodyPaint);

    if (skinId != 'cute_slime') {
      _highlightPaint.color = const Color(0x48FFFFFF);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(center.dx - radius * 0.28, center.dy - radius * 0.36),
          width: radius * 0.58,
          height: radius * 0.30,
        ),
        _highlightPaint,
      );
      _highlightPaint.color = const Color(0xCCFFFFFF);
    }

    // 5. Procedural skin overlay details.
    SkinRenderer.renderBodyOverlay(
      canvas,
      skinId: skinId,
      center: center,
      radius: radius,
      polarity: polarity,
      time: t,
    );

    // 6. Crisp glowing rim.
    _rimPaint.color = isCyan ? const Color(0xFF9EFAFF) : const Color(0xFFFF9EDE);
    canvas.drawCircle(center, radius - 0.8, _rimPaint);

    // 7. Cute expressive preview eyes looking forward-right.
    final bool isSlime = skinId == 'cute_slime';
    final double eyeR = radius * (isSlime ? 0.26 : 0.22);
    final double sep = radius * (isSlime ? 0.31 : 0.28);
    final double eyeY = center.dy + radius * 0.04;
    final double lookX = math.cos(t * 0.9) * eyeR * 0.22;
    final double lookY = math.sin(t * 0.9) * eyeR * 0.14;

    for (int s = -1; s <= 1; s += 2) {
      final double ex = center.dx + sep * s;
      final rect = Rect.fromCenter(
        center: Offset(ex, eyeY),
        width: eyeR * 1.82,
        height: eyeR * (isSlime ? 2.15 : 2.0),
      );
      canvas.drawOval(rect, _eyeWhitePaint);
      canvas.drawOval(rect, _eyeOutlinePaint);

      final double px = ex + lookX;
      final double py = eyeY + lookY;
      final double pR = eyeR * (isSlime ? 0.54 : 0.48);
      canvas.drawCircle(Offset(px, py), pR, _pupilPaint);
      canvas.drawCircle(
        Offset(px - pR * 0.32, py - pR * 0.32),
        pR * (isSlime ? 0.42 : 0.34),
        _glintPaint,
      );
      if (isSlime) {
        canvas.drawCircle(
          Offset(px + pR * 0.25, py + pR * 0.25),
          pR * 0.22,
          _glintPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SkinPreviewPainter oldDelegate) {
    return oldDelegate.skinId != skinId ||
        oldDelegate.polarity != polarity ||
        oldDelegate.showRing != showRing ||
        oldDelegate.orbCount != orbCount;
  }
}
