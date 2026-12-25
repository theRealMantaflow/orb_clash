import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flame/components.dart';
import 'package:flutter/painting.dart' as painting;

import '../config.dart';
import 'orbiting_orb.dart';

/// Callback fired when an entity releases its charged SHOTGUN ring.
typedef ShotgunFireCallback = void Function(
  OrbEntity shooter,
  Polarity polarity,
  List<double> angles,
  double spawnRadius,
);

/// The circular Player or Bot core with glowing polarity aura, spinning
/// orbital ring, expressive cartoon eyes, optional golden Crown, and shotgun.
class OrbEntity extends PositionComponent {
  OrbEntity({
    required Vector2 startPosition,
    required this.name,
    Polarity initialPolarity = Polarity.cyan,
    this.radius = GameConfig.playerRadius,
    this.isBot = false,
    this.isBoss = false,
    this.hasCrown = false,
    this.baseSpeedMultiplier = 1.0,
    this.turnAcceleration = GameConfig.moveAcceleration,
    this.turnDeceleration = GameConfig.moveDeceleration,
    int initialOrbCount = GameConfig.playerStartingOrbs,
    this.onFireShotgun,
    this.onOrbCountChanged,
  }) : _polarity = initialPolarity,
       spawnPosition = startPosition.clone(),
       _baseOrbitRadius = radius + 32.0,
       super(
         position: startPosition,
         size: Vector2.all(radius * 2),
         anchor: Anchor.center,
         priority: isBoss ? 11 : 10,
       ) {
    _currentOrbitRadius = _baseOrbitRadius;
    seedOrbs(initialOrbCount, notify: false);
    if (isBot) {
      _buildNamePainter();
    }
  }

  final String name;
  final double radius;
  final bool isBot;
  final bool isBoss;
  final double baseSpeedMultiplier;
  final double turnAcceleration;
  final double turnDeceleration;
  final Vector2 spawnPosition;
  final ShotgunFireCallback? onFireShotgun;
  final void Function(int count)? onOrbCountChanged;

  final double _baseOrbitRadius;
  double get baseOrbitRadius => _baseOrbitRadius;

  bool hasCrown;
  int knockouts = 0;
  double survivalTime = 0.0;
  int? finalRank;
  double zoneDamageTimer = 0.0;
  double zoneHurtFlash = 0.0;

  /// Leaderboard ranking value (orb count + knockouts).
  int get score => orbCount + knockouts;

  Polarity _polarity;
  Polarity get polarity => _polarity;

  final List<OrbitingOrb> orbitingOrbs = [];
  int get orbCount => orbitingOrbs.length;

  final Vector2 _velocity = Vector2.zero();
  Vector2 get velocity => _velocity;

  final Vector2 _moveInput = Vector2.zero();
  final Vector2 _lookDir = Vector2(1, 0);
  final Vector2 _targetLookDir = Vector2(1, 0);

  bool isAlive = true;

  bool _isChargingShotgun = false;
  bool get isChargingShotgun => _isChargingShotgun;

  double _currentOrbitRadius = GameConfig.baseOrbitRadius;
  double get currentOrbitRadius => _currentOrbitRadius;

  double _ringRotation = 0.0;
  double _flipCooldownRemaining = 0.0;
  double get flipCooldownRemaining => _flipCooldownRemaining;

  double stealCooldownRemaining = 0.0;
  double bounceCooldownRemaining = 0.0;

  double _flipFlashTimer = 0.0;
  double _shotgunReleaseFlash = 0.0;
  double _pulseTime = 0.0;
  double _blinkTimer = 3.2;
  double _blinkProgress = 0.0;

  painting.TextPainter? _namePainter;

  // Pre-allocated paints to keep update/render loops allocation-light.
  final ui.Paint _auraPaint = ui.Paint()..style = ui.PaintingStyle.fill;
  final ui.Paint _ringGuidePaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 2.0;
  final ui.Paint _ringGlowPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 6.0
    ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 8.0);
  final ui.Paint _bodyPaint = ui.Paint()..style = ui.PaintingStyle.fill;
  final ui.Paint _rimGlowPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 5.0
    ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 6.0);
  final ui.Paint _rimPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 2.8;
  final ui.Paint _flashPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 4.0;
  final ui.Paint _eyeWhitePaint = ui.Paint()
    ..color = const ui.Color(0xFFF6FAFF)
    ..style = ui.PaintingStyle.fill;
  final ui.Paint _eyeOutlinePaint = ui.Paint()
    ..color = const ui.Color(0xFF0A0D18)
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 2.0;
  final ui.Paint _pupilPaint = ui.Paint()
    ..color = const ui.Color(0xFF070A14)
    ..style = ui.PaintingStyle.fill;
  final ui.Paint _eyeGlintPaint = ui.Paint()
    ..color = const ui.Color(0xFFFFFFFF)
    ..style = ui.PaintingStyle.fill;
  final ui.Paint _specularPaint = ui.Paint()
    ..color = const ui.Color(0x48FFFFFF)
    ..style = ui.PaintingStyle.fill;
  final ui.Paint _shadowPaint = ui.Paint()
    ..color = const ui.Color(0x55000000)
    ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 10.0);
  final ui.Paint _crownGlowPaint = ui.Paint()
    ..color = const ui.Color(0x88FFD54F)
    ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 8.0);
  final ui.Paint _crownFillPaint = ui.Paint()
    ..color = const ui.Color(0xFFFFD54F)
    ..style = ui.PaintingStyle.fill;
  final ui.Paint _crownStrokePaint = ui.Paint()
    ..color = const ui.Color(0xFF6B4200)
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 1.8
    ..strokeJoin = ui.StrokeJoin.round;
  final ui.Paint _crownGemPaint = ui.Paint()
    ..color = const ui.Color(0xFFFF3366)
    ..style = ui.PaintingStyle.fill;
  final ui.Paint _zoneHurtPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 5.0;

  void _buildNamePainter() {
    final textSpan = painting.TextSpan(
      text: name,
      style: painting.TextStyle(
        color: isBoss ? const ui.Color(0xFFFFE082) : const ui.Color(0xFFE0ECFF),
        fontSize: isBoss ? 12.5 : 10.5,
        fontWeight: isBoss ? ui.FontWeight.w800 : ui.FontWeight.w600,
        letterSpacing: 0.4,
        shadows: const [
          ui.Shadow(
            color: ui.Color(0xEE000000),
            blurRadius: 4,
            offset: ui.Offset(0, 1),
          ),
        ],
      ),
    );
    _namePainter = painting.TextPainter(
      text: textSpan,
      textDirection: ui.TextDirection.ltr,
    )..layout();
  }

  /// Replaces the orbital ring with [count] evenly spaced orbs.
  void seedOrbs(int count, {bool notify = true}) {
    orbitingOrbs.clear();
    final int clamped = count.clamp(0, GameConfig.maxOrbitOrbs);
    for (int i = 0; i < clamped; i++) {
      final double angle =
          _ringRotation + (math.pi * 2.0 * i) / math.max(1, clamped);
      final orb = OrbitingOrb(angle: angle, initialPop: 1.0);
      orb.worldX = position.x + math.cos(angle) * _currentOrbitRadius;
      orb.worldY = position.y + math.sin(angle) * _currentOrbitRadius;
      orbitingOrbs.add(orb);
    }
    if (notify) {
      onOrbCountChanged?.call(orbitingOrbs.length);
    }
  }

  /// Adds one orb to the ring if below [GameConfig.maxOrbitOrbs].
  bool tryAddOrb({double initialPop = 0.2}) {
    if (!isAlive || orbitingOrbs.length >= GameConfig.maxOrbitOrbs) {
      return false;
    }
    final double insertAngle = orbitingOrbs.isEmpty
        ? _ringRotation
        : orbitingOrbs.last.angle +
              (math.pi * 2.0 / (orbitingOrbs.length + 1));
    final orb = OrbitingOrb(angle: insertAngle, initialPop: initialPop);
    orb.worldX = position.x + math.cos(insertAngle) * _currentOrbitRadius;
    orb.worldY = position.y + math.sin(insertAngle) * _currentOrbitRadius;
    orbitingOrbs.add(orb);
    onOrbCountChanged?.call(orbitingOrbs.length);
    return true;
  }

  /// Removes a single orb from the ring (used by danger zone drain).
  bool removeLastOrb() {
    if (orbitingOrbs.isEmpty) return false;
    orbitingOrbs.removeLast();
    onOrbCountChanged?.call(orbitingOrbs.length);
    return true;
  }

  /// Purges any orbs marked [OrbitingOrb.isDead] during a collision pass.
  void pruneDeadOrbs() {
    final int before = orbitingOrbs.length;
    orbitingOrbs.removeWhere((orb) => orb.isDead);
    if (orbitingOrbs.length != before) {
      onOrbCountChanged?.call(orbitingOrbs.length);
    }
  }

  /// Updates the normalized movement input vector (expected magnitude <= 1).
  void setMoveInput(double x, double y) {
    _moveInput.setValues(x, y);
    final double lenSq = _moveInput.length2;
    if (lenSq > 1.0) {
      _moveInput.scale(1.0 / math.sqrt(lenSq));
    }
  }

  /// Attempts to flip polarity between Cyan and Magenta, respecting cooldown.
  bool tryFlipPolarity({bool bypassCooldown = false}) {
    if (!isAlive) return false;
    if (!bypassCooldown && _flipCooldownRemaining > 0) return false;
    _polarity = _polarity.opposite;
    _flipCooldownRemaining = bypassCooldown ? 0.0 : GameConfig.flipCooldown;
    _flipFlashTimer = GameConfig.flipFlashDuration;

    for (final orb in orbitingOrbs) {
      orb.popScale = 1.38;
    }
    return true;
  }

  /// Applies an instant velocity impulse (used for harmless bounce knockback).
  void applyKnockback(double dirX, double dirY, double impulse) {
    _velocity.x += dirX * impulse;
    _velocity.y += dirY * impulse;
    bounceCooldownRemaining = GameConfig.bounceCooldown;
  }

  /// Cancels any active shotgun charge without firing projectiles.
  void cancelShotgunCharge() {
    _isChargingShotgun = false;
  }

  /// Starts or releases the Shotgun charge state.
  void setShotgunCharging(bool charging) {
    if (!isAlive) {
      _isChargingShotgun = false;
      return;
    }
    if (_isChargingShotgun == charging) return;

    if (!charging && _isChargingShotgun) {
      _isChargingShotgun = false;
      _fireShotgun();
    } else {
      _isChargingShotgun = charging;
    }
  }

  void _fireShotgun() {
    if (orbitingOrbs.isEmpty) return;

    final List<double> angles = List<double>.generate(
      orbitingOrbs.length,
      (i) => orbitingOrbs[i].angle,
    );
    final double launchRadius = _currentOrbitRadius;

    orbitingOrbs.clear();
    onOrbCountChanged?.call(0);
    _shotgunReleaseFlash = 0.28;

    _velocity.x -= _lookDir.x * GameConfig.shotgunRecoilImpulse;
    _velocity.y -= _lookDir.y * GameConfig.shotgunRecoilImpulse;

    onFireShotgun?.call(this, _polarity, angles, launchRadius);
  }

  /// Eliminates the entity from the match.
  void eliminate({required int rank}) {
    isAlive = false;
    finalRank = rank;
    hasCrown = false;
    _isChargingShotgun = false;
    _velocity.setZero();
    _moveInput.setZero();
    orbitingOrbs.clear();
    onOrbCountChanged?.call(0);
  }

  @override
  void update(double dt) {
    super.update(dt);

    _pulseTime += dt;
    if (!isAlive) return;

    survivalTime += dt;

    if (_flipCooldownRemaining > 0) {
      _flipCooldownRemaining = math.max(0.0, _flipCooldownRemaining - dt);
    }
    if (stealCooldownRemaining > 0) {
      stealCooldownRemaining = math.max(0.0, stealCooldownRemaining - dt);
    }
    if (bounceCooldownRemaining > 0) {
      bounceCooldownRemaining = math.max(0.0, bounceCooldownRemaining - dt);
    }
    if (_flipFlashTimer > 0) {
      _flipFlashTimer = math.max(0.0, _flipFlashTimer - dt);
    }
    if (_shotgunReleaseFlash > 0) {
      _shotgunReleaseFlash = math.max(0.0, _shotgunReleaseFlash - dt);
    }
    if (zoneHurtFlash > 0) {
      zoneHurtFlash = math.max(0.0, zoneHurtFlash - dt);
    }

    // Update occasional cartoon eye blink.
    _blinkTimer -= dt;
    if (_blinkTimer <= 0) {
      _blinkProgress += dt * 9.0;
      if (_blinkProgress >= 2.0) {
        _blinkProgress = 0.0;
        _blinkTimer = 2.8 + (math.sin(_pulseTime * 1.7) * 0.9 + 0.9);
      }
    }

    // Smooth target velocity with Crown +15%, Boss weight, and Shotgun penalty.
    final bool hasInput = _moveInput.length2 > 0.001;
    final double crownMult = hasCrown ? GameConfig.crownSpeedBonus : 1.0;
    final double shotgunMult = _isChargingShotgun
        ? GameConfig.shotgunMoveSpeedFactor
        : 1.0;
    final double maxSpeed =
        GameConfig.baseMoveSpeed *
        baseSpeedMultiplier *
        crownMult *
        shotgunMult;

    final double targetVx = _moveInput.x * maxSpeed;
    final double targetVy = _moveInput.y * maxSpeed;

    final double lerpRate = hasInput ? turnAcceleration : turnDeceleration;
    final double t = 1.0 - math.exp(-lerpRate * dt);

    _velocity.x += (targetVx - _velocity.x) * t;
    _velocity.y += (targetVy - _velocity.y) * t;

    if (!hasInput && _velocity.length2 < 1.0) {
      _velocity.setZero();
    }

    position.x += _velocity.x * dt;
    position.y += _velocity.y * dt;

    // Clamp cleanly inside the arena border.
    final double minBound = radius + GameConfig.arenaBorderPadding;
    final double maxX =
        GameConfig.arenaWidth - radius - GameConfig.arenaBorderPadding;
    final double maxY =
        GameConfig.arenaHeight - radius - GameConfig.arenaBorderPadding;

    if (position.x < minBound) {
      position.x = minBound;
      if (_velocity.x < 0) _velocity.x = 0;
    } else if (position.x > maxX) {
      position.x = maxX;
      if (_velocity.x > 0) _velocity.x = 0;
    }

    if (position.y < minBound) {
      position.y = minBound;
      if (_velocity.y < 0) _velocity.y = 0;
    } else if (position.y > maxY) {
      position.y = maxY;
      if (_velocity.y > 0) _velocity.y = 0;
    }

    // Smooth eye look direction toward velocity or input.
    final double speedSq = _velocity.length2;
    if (speedSq > 25.0) {
      final double invLen = 1.0 / math.sqrt(speedSq);
      _targetLookDir.setValues(_velocity.x * invLen, _velocity.y * invLen);
    } else if (hasInput) {
      _targetLookDir.setFrom(_moveInput);
    }

    final double lookT = 1.0 - math.exp(-GameConfig.eyeLookLerpSpeed * dt);
    _lookDir.x += (_targetLookDir.x - _lookDir.x) * lookT;
    _lookDir.y += (_targetLookDir.y - _lookDir.y) * lookT;
    final double lookLenSq = _lookDir.length2;
    if (lookLenSq > 0.0001) {
      _lookDir.scale(1.0 / math.sqrt(lookLenSq));
    }

    // Smooth orbital ring expansion when charging shotgun.
    final double targetOrbit = _isChargingShotgun
        ? _baseOrbitRadius * GameConfig.shotgunOrbitMultiplier
        : _baseOrbitRadius;
    final double orbitT = 1.0 - math.exp(-GameConfig.orbitLerpSpeed * dt);
    _currentOrbitRadius += (targetOrbit - _currentOrbitRadius) * orbitT;

    // Spin the orbital ring and smoothly glide orbs into even spacing.
    final double spinSpeed = _isChargingShotgun
        ? GameConfig.orbitAngularSpeed * GameConfig.shotgunOrbitSpeedMultiplier
        : GameConfig.orbitAngularSpeed;
    _ringRotation = (_ringRotation + spinSpeed * dt) % (math.pi * 2.0);

    final int count = orbitingOrbs.length;
    if (count > 0) {
      final double slotStep = (math.pi * 2.0) / count;
      final double slotLerp = 1.0 - math.exp(-12.0 * dt);
      for (int i = 0; i < count; i++) {
        final orb = orbitingOrbs[i];
        final double targetAngle = _ringRotation + slotStep * i;
        final double delta = _wrapAngle(targetAngle - orb.angle);
        orb.angle += delta * slotLerp;
        orb.advancePop(dt);
        orb.worldX = position.x + math.cos(orb.angle) * _currentOrbitRadius;
        orb.worldY = position.y + math.sin(orb.angle) * _currentOrbitRadius;
      }
    }
  }

  static double _wrapAngle(double angle) {
    double a = angle % (math.pi * 2.0);
    if (a > math.pi) a -= math.pi * 2.0;
    if (a < -math.pi) a += math.pi * 2.0;
    return a;
  }

  @override
  void render(ui.Canvas canvas) {
    if (!isAlive) return;

    final center = ui.Offset(radius, radius);
    final color = _polarity.color;
    final darkColor = _polarity.coreDarkColor;
    final double breath = 1.0 + 0.07 * math.sin(_pulseTime * 4.0);
    final double chargePulse = 0.5 + 0.5 * math.sin(_pulseTime * 14.0);

    // 1. Soft grounding shadow below core.
    canvas.drawCircle(
      ui.Offset(center.dx, center.dy + 6),
      radius * 1.02,
      _shadowPaint,
    );

    // 2. Polarity aura halo (golden outer sheen if holding Crown).
    final double auraRadius =
        radius * (_isChargingShotgun ? 2.55 : (isBoss ? 2.35 : 2.15)) * breath;
    _auraPaint.shader = ui.Gradient.radial(
      center,
      auraRadius,
      [
        color.withValues(alpha: _isChargingShotgun ? 0.36 : 0.24),
        (hasCrown ? const ui.Color(0xFFFFD54F) : color).withValues(alpha: 0.08),
        const ui.Color(0x00000000),
      ],
      const [0.0, 0.55, 1.0],
    );
    canvas.drawCircle(center, auraRadius, _auraPaint);

    // 3. Orbital ring track.
    final double ringAlpha = _isChargingShotgun ? 0.85 : 0.28;
    _ringGlowPaint.color = color.withValues(
      alpha: _isChargingShotgun ? 0.45 : 0.14,
    );
    _ringGuidePaint.color = color.withValues(alpha: ringAlpha);
    _ringGuidePaint.strokeWidth = _isChargingShotgun ? 3.2 : 1.8;
    canvas.drawCircle(center, _currentOrbitRadius, _ringGlowPaint);
    canvas.drawCircle(center, _currentOrbitRadius, _ringGuidePaint);

    // 4. Orbiting orbs around the ring.
    for (int i = 0; i < orbitingOrbs.length; i++) {
      final orb = orbitingOrbs[i];
      final double localX =
          center.dx + math.cos(orb.angle) * _currentOrbitRadius;
      final double localY =
          center.dy + math.sin(orb.angle) * _currentOrbitRadius;
      orb.renderLocal(
        canvas,
        coreCenter: center,
        localX: localX,
        localY: localY,
        color: color,
        isCharging: _isChargingShotgun,
        chargePulse: chargePulse,
      );
    }

    // 5. Main spherical body gradient.
    _bodyPaint.shader = ui.Gradient.radial(
      ui.Offset(center.dx - radius * 0.28, center.dy - radius * 0.30),
      radius * 1.25,
      [
        ui.Color.lerp(color, const ui.Color(0xFFFFFFFF), 0.38)!,
        color,
        darkColor,
      ],
      const [0.0, 0.55, 1.0],
    );
    canvas.drawCircle(center, radius, _bodyPaint);

    // Glossy highlight.
    canvas.drawOval(
      ui.Rect.fromCenter(
        center: ui.Offset(center.dx - radius * 0.28, center.dy - radius * 0.36),
        width: radius * 0.58,
        height: radius * 0.30,
      ),
      _specularPaint,
    );

    // 6. Crisp glowing polarity rim (slightly thicker for Boss Giants).
    _rimGlowPaint.color = hasCrown
        ? const ui.Color(0xAAFFD54F)
        : color.withValues(alpha: 0.78);
    _rimPaint.color = hasCrown
        ? const ui.Color(0xFFFFE082)
        : ui.Color.lerp(color, const ui.Color(0xFFFFFFFF), 0.55)!;
    _rimPaint.strokeWidth = isBoss ? 3.8 : 2.8;
    canvas.drawCircle(center, radius, _rimGlowPaint);
    canvas.drawCircle(center, radius - 1.0, _rimPaint);

    // 7. Danger-zone tick red flash.
    if (zoneHurtFlash > 0) {
      final double alpha = (zoneHurtFlash / 0.3).clamp(0.0, 1.0) * 0.85;
      _zoneHurtPaint.color = GameConfig.zoneEdgeColor.withValues(alpha: alpha);
      canvas.drawCircle(center, radius + 6.0, _zoneHurtPaint);
    }

    // 8. Flip polarity burst ripple.
    if (_flipFlashTimer > 0) {
      final double progress =
          1.0 - (_flipFlashTimer / GameConfig.flipFlashDuration);
      final double flashR = radius * (1.0 + progress * 2.2);
      _flashPaint.color = color.withValues(alpha: (1.0 - progress) * 0.92);
      _flashPaint.strokeWidth = 6.0 * (1.0 - progress * 0.65);
      canvas.drawCircle(center, flashR, _flashPaint);
    }

    // 9. Shotgun release ripple indicator.
    if (_shotgunReleaseFlash > 0) {
      final double progress = 1.0 - (_shotgunReleaseFlash / 0.28);
      final double releaseR = _baseOrbitRadius * (1.8 + progress * 1.45);
      _flashPaint.color = const ui.Color(0xFFFFFFFF).withValues(
        alpha: (1.0 - progress) * 0.78,
      );
      _flashPaint.strokeWidth = 4.0 * (1.0 - progress);
      canvas.drawCircle(center, releaseR, _flashPaint);
    }

    // 10. Expressive cartoon eyes facing movement direction.
    _renderEyes(canvas, center);

    // 11. Floating golden Crown icon (Boss Giants + whoever takes their Crown!).
    if (hasCrown) {
      _renderCrown(canvas, center);
    }

    // 12. Subtle cached bot nameplate below core.
    final painter = _namePainter;
    if (painter != null) {
      painter.paint(
        canvas,
        ui.Offset(center.dx - painter.width * 0.5, center.dy + radius + 8.0),
      );
    }
  }

  void _renderCrown(ui.Canvas canvas, ui.Offset center) {
    final double bob = math.sin(_pulseTime * 4.5) * 3.0;
    final double cx = center.dx;
    final double cy = center.dy - radius - 14.0 + bob;
    final double w = isBoss ? 19.0 : 15.0;
    final double h = isBoss ? 15.0 : 12.0;

    final path = ui.Path()
      ..moveTo(cx - w, cy + h * 0.45)
      ..lineTo(cx - w * 1.08, cy - h * 0.45)
      ..lineTo(cx - w * 0.45, cy + h * 0.05)
      ..lineTo(cx, cy - h * 0.75)
      ..lineTo(cx + w * 0.45, cy + h * 0.05)
      ..lineTo(cx + w * 1.08, cy - h * 0.45)
      ..lineTo(cx + w, cy + h * 0.45)
      ..close();

    canvas.drawPath(path, _crownGlowPaint);
    canvas.drawPath(path, _crownFillPaint);
    canvas.drawPath(path, _crownStrokePaint);

    // Tiny royal gem dots.
    canvas.drawCircle(ui.Offset(cx, cy - h * 0.02), 2.3, _crownGemPaint);
  }

  void _renderEyes(ui.Canvas canvas, ui.Offset center) {
    final double lx = _lookDir.x;
    final double ly = _lookDir.y;
    final double px = -ly;
    final double py = lx;

    final double forwardOffset = radius * 0.30;
    final double eyeSeparation = radius * 0.28;
    final double eyeRadius = radius * 0.23;

    final double blinkAmount = _blinkProgress <= 1.0
        ? _blinkProgress
        : (2.0 - _blinkProgress);
    final double eyeScaleY = (1.0 - blinkAmount * 0.88).clamp(0.12, 1.0);
    final double chargeScaleY = _isChargingShotgun ? 0.80 : 1.0;

    for (final double side in const [-1.0, 1.0]) {
      final double ex =
          center.dx + lx * forwardOffset + px * eyeSeparation * side;
      final double ey =
          center.dy + ly * forwardOffset + py * eyeSeparation * side;

      canvas.save();
      canvas.translate(ex, ey);
      final double eyeH = eyeRadius * 2.0 * eyeScaleY * chargeScaleY;
      final double eyeW = eyeRadius * 1.78;
      final eyeRect = ui.Rect.fromCenter(
        center: ui.Offset.zero,
        width: eyeW,
        height: eyeH,
      );

      canvas.drawOval(eyeRect, _eyeWhitePaint);
      canvas.drawOval(eyeRect, _eyeOutlinePaint);

      if (eyeScaleY > 0.25) {
        final double pupilRadius =
            eyeRadius * (_isChargingShotgun ? 0.56 : 0.48);
        final ui.Offset pupilCenter = ui.Offset(
          lx * eyeRadius * 0.28,
          ly * eyeRadius * 0.22,
        );
        canvas.drawCircle(pupilCenter, pupilRadius, _pupilPaint);
        canvas.drawCircle(
          ui.Offset(
            pupilCenter.dx - pupilRadius * 0.32,
            pupilCenter.dy - pupilRadius * 0.32,
          ),
          pupilRadius * 0.34,
          _eyeGlintPaint,
        );
      }

      canvas.restore();
    }
  }
}
