import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flame/components.dart';
import 'package:flame/game.dart';
import 'package:flutter/painting.dart' as painting;

import '../config.dart';
import '../game_mode.dart';
import 'orbiting_orb.dart';
import 'skin_renderer.dart';

/// Callback fired when an entity releases its charged SHOTGUN ring.
typedef ShotgunFireCallback = void Function(
  OrbEntity shooter,
  Polarity polarity,
  List<double> angles,
  double spawnRadius,
);

/// The circular Player or Bot core with glowing polarity aura, spinning
/// orbital ring, expressive cartoon eyes, optional golden Crown, and shotgun.
class OrbEntity extends PositionComponent with HasGameReference<FlameGame> {
  static int _nextId = 1;

  OrbEntity({
    int? id,
    required Vector2 startPosition,
    required this.name,
    Polarity initialPolarity = Polarity.cyan,
    this.radius = GameConfig.playerRadius,
    this.isBot = false,
    this.isBoss = false,
    this.hasCrown = false,
    this.team,
    this.baseSpeedMultiplier = 1.0,
    this.turnAcceleration = GameConfig.moveAcceleration,
    this.turnDeceleration = GameConfig.moveDeceleration,
    int initialOrbCount = GameConfig.playerStartingOrbs,
    this.skinId = 'classic_neon',
    this.spinSpeedMultiplier = 1.0,
    this.magnetRadiusMultiplier = 1.0,
    this.immunityTimer = GameConfig.spawnImmunityDuration,
    this.onFireShotgun,
    this.onOrbCountChanged,
  }) : id = id ?? _nextId++,
       _polarity = initialPolarity,
       spawnPosition = startPosition.clone(),
       _baseOrbitRadius = radius + 32.0,
       _localCenter = ui.Offset(radius, radius),
       _shadowCenter = ui.Offset(radius, radius + 6.0),
       _specularRect = ui.Rect.fromCenter(
         center: ui.Offset(radius - radius * 0.28, radius - radius * 0.36),
         width: radius * 0.58,
         height: radius * 0.30,
       ),
       _cyanBodyShader = ui.Gradient.radial(
         ui.Offset(radius - radius * 0.28, radius - radius * 0.30),
         radius * 1.25,
         [
           _cyanHighlightColor,
           GameConfig.neonCyan,
           GameConfig.cyanCoreDark,
         ],
         const [0.0, 0.55, 1.0],
       ),
       _magentaBodyShader = ui.Gradient.radial(
         ui.Offset(radius - radius * 0.28, radius - radius * 0.30),
         radius * 1.25,
         [
           _magentaHighlightColor,
           GameConfig.neonMagenta,
           GameConfig.magentaCoreDark,
         ],
         const [0.0, 0.55, 1.0],
       ),
       super(
         position: startPosition,
         size: Vector2.all(radius * 2),
         anchor: Anchor.center,
         priority: isBoss ? 11 : 10,
       ) {
    _currentOrbitRadius = _baseOrbitRadius;
    _rimPaint.strokeWidth = isBoss ? 3.8 : 2.8;
    seedOrbs(initialOrbCount, notify: false);
    if (isBot) {
      _buildNamePainter();
    }
  }

  final int id;
  final String name;
  final double radius;
  final bool isBot;
  final bool isBoss;
  final TeamSide? team;
  final double baseSpeedMultiplier;

  /// Returns true when both entities belong to the same non-null team.
  bool isTeammateOf(OrbEntity other) => team != null && team == other.team;
  final double turnAcceleration;
  final double turnDeceleration;
  final String skinId;
  final double spinSpeedMultiplier;
  final double magnetRadiusMultiplier;
  final Vector2 spawnPosition;
  final ShotgunFireCallback? onFireShotgun;
  final void Function(int count)? onOrbCountChanged;

  final double _baseOrbitRadius;
  double get baseOrbitRadius => _baseOrbitRadius;

  /// Conservative outer collision reach used by broad-phase pair checks.
  double get maxCollisionRadius =>
      orbitingOrbs.isEmpty ? radius : (_currentOrbitRadius + GameConfig.orbitOrbRadius + 4.0);

  // Precomputed immutable geometry & shaders (zero per-frame allocations).
  final ui.Offset _localCenter;
  final ui.Offset _shadowCenter;
  final ui.Rect _specularRect;
  final ui.Shader _cyanBodyShader;
  final ui.Shader _magentaBodyShader;
  final ui.Path _crownPath = ui.Path();

  bool hasCrown;
  int knockouts = 0;
  int bonusScore = 0;
  int peakScore = 0;
  double survivalTime = 0.0;
  int? finalRank;
  double respawnTimer = 0.0;
  double zoneDamageTimer = 0.0;
  double zoneHurtFlash = 0.0;

  /// Last rival entity to interact offensively with this entity (for fair KOs).
  OrbEntity? lastHitBy;
  double lastHitTimer = 0.0;

  /// Remaining spawn immunity time in seconds.
  double immunityTimer;
  bool get isImmune => immunityTimer > 0.0;

  /// Leaderboard ranking value (orb count + knockouts + optional mode bonus).
  int get score => orbCount + knockouts + bonusScore;

  /// Updates [peakScore] if the current score is higher.
  void syncPeakScore() {
    final int currentScore = score;
    if (currentScore > peakScore) {
      peakScore = currentScore;
    }
  }

  /// Records an offensive interaction from [attacker] for last-hit KO credit.
  void recordHitBy(OrbEntity attacker, {double duration = 5.0}) {
    if (attacker.id == id) return;
    lastHitBy = attacker;
    lastHitTimer = duration;
  }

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
  double _happyEyeTimer = 0.0;
  double _flinchEyeTimer = 0.0;

  /// Shows joyful/smug `^ ^` eyes briefly after scoring a knockout.
  void triggerHappyEyes({double duration = 1.2}) {
    if (duration > _happyEyeTimer) {
      _happyEyeTimer = duration;
    }
  }

  /// Shows brief `> <` flinch eyes when an orb is stolen or shattered.
  void triggerFlinchEyes({double duration = 0.34}) {
    if (duration > _flinchEyeTimer) {
      _flinchEyeTimer = duration;
    }
  }

  painting.TextPainter? _namePainter;

  // Precomputed color constants (zero per-frame Color.lerp / withValues).
  static final ui.Color _cyanHighlightColor = ui.Color.lerp(
    GameConfig.neonCyan,
    const ui.Color(0xFFFFFFFF),
    0.38,
  )!;
  static final ui.Color _magentaHighlightColor = ui.Color.lerp(
    GameConfig.neonMagenta,
    const ui.Color(0xFFFFFFFF),
    0.38,
  )!;
  static final ui.Color _cyanRimColor = ui.Color.lerp(
    GameConfig.neonCyan,
    const ui.Color(0xFFFFFFFF),
    0.55,
  )!;
  static final ui.Color _magentaRimColor = ui.Color.lerp(
    GameConfig.neonMagenta,
    const ui.Color(0xFFFFFFFF),
    0.55,
  )!;
  static final ui.Color _cyanAuraOuter = GameConfig.neonCyan.withValues(alpha: 0.07);
  static final ui.Color _cyanAuraInner = GameConfig.neonCyan.withValues(alpha: 0.16);
  static final ui.Color _cyanAuraChargeOuter = GameConfig.neonCyan.withValues(alpha: 0.12);
  static final ui.Color _cyanAuraChargeInner = GameConfig.neonCyan.withValues(alpha: 0.24);
  static final ui.Color _magentaAuraOuter = GameConfig.neonMagenta.withValues(alpha: 0.07);
  static final ui.Color _magentaAuraInner = GameConfig.neonMagenta.withValues(alpha: 0.16);
  static final ui.Color _magentaAuraChargeOuter = GameConfig.neonMagenta.withValues(alpha: 0.12);
  static final ui.Color _magentaAuraChargeInner = GameConfig.neonMagenta.withValues(alpha: 0.24);
  static final ui.Color _crownAuraOuter = const ui.Color(0x16FFD54F);
  static final ui.Color _cyanRingTrack = GameConfig.neonCyan.withValues(alpha: 0.28);
  static final ui.Color _cyanRingTrackCharge = GameConfig.neonCyan.withValues(alpha: 0.82);
  static final ui.Color _magentaRingTrack = GameConfig.neonMagenta.withValues(alpha: 0.28);
  static final ui.Color _magentaRingTrackCharge = GameConfig.neonMagenta.withValues(alpha: 0.82);
  static final ui.Color _cyanRingGlow = GameConfig.neonCyan.withValues(alpha: 0.11);
  static final ui.Color _cyanRingGlowCharge = GameConfig.neonCyan.withValues(alpha: 0.26);
  static final ui.Color _magentaRingGlow = GameConfig.neonMagenta.withValues(alpha: 0.11);
  static final ui.Color _magentaRingGlowCharge = GameConfig.neonMagenta.withValues(alpha: 0.26);
  static final ui.Color _cyanRimGlow = GameConfig.neonCyan.withValues(alpha: 0.34);
  static final ui.Color _magentaRimGlow = GameConfig.neonMagenta.withValues(alpha: 0.34);
  static const ui.Color _crownRimGlow = ui.Color(0x55FFD54F);
  static const ui.Color _crownRimColor = ui.Color(0xFFFFE082);
  static const ui.Color _teamGoldGlow = ui.Color(0x42FFD54F);
  static const ui.Color _teamGoldRing = ui.Color(0xEBFFD54F);
  static const ui.Color _teamGoldName = ui.Color(0xFFFFE57F);
  static const ui.Color _teamEmeraldGlow = ui.Color(0x4200E676);
  static const ui.Color _teamEmeraldRing = ui.Color(0xEB00E676);
  static const ui.Color _teamEmeraldName = ui.Color(0xFF69F0AE);

  // Pre-allocated paints: zero MaskFilter.blur passes.
  final ui.Paint _auraOuterPaint = ui.Paint()..style = ui.PaintingStyle.fill;
  final ui.Paint _auraInnerPaint = ui.Paint()..style = ui.PaintingStyle.fill;
  final ui.Paint _ringGuidePaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 2.0;
  final ui.Paint _ringGlowPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 7.0;
  final ui.Paint _bodyPaint = ui.Paint()..style = ui.PaintingStyle.fill;
  final ui.Paint _rimGlowPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 6.5;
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
  final ui.Paint _exprStrokePaint = ui.Paint()
    ..color = const ui.Color(0xFF070A14)
    ..style = ui.PaintingStyle.stroke
    ..strokeCap = ui.StrokeCap.round
    ..strokeJoin = ui.StrokeJoin.round;
  final ui.Path _exprPath = ui.Path();
  final ui.Paint _specularPaint = ui.Paint()
    ..color = const ui.Color(0x48FFFFFF)
    ..style = ui.PaintingStyle.fill;
  final ui.Paint _shadowOuterPaint = ui.Paint()
    ..color = const ui.Color(0x22000000)
    ..style = ui.PaintingStyle.fill;
  final ui.Paint _shadowInnerPaint = ui.Paint()
    ..color = const ui.Color(0x36000000)
    ..style = ui.PaintingStyle.fill;
  final ui.Paint _crownGlowPaint = ui.Paint()
    ..color = const ui.Color(0x44FFD54F)
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 7.0
    ..strokeJoin = ui.StrokeJoin.round;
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
  final ui.Paint _shieldFillPaint = ui.Paint()
    ..style = ui.PaintingStyle.fill;
  final ui.Paint _shieldOuterPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 10.0;
  final ui.Paint _shieldInnerPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 3.5;
  final ui.Paint _shieldArcPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 5.0
    ..strokeCap = ui.StrokeCap.round;
  final ui.Paint _shieldOrbPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 2.5;
  final ui.Paint _teamRingGlowPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 6.5;
  final ui.Paint _teamRingPaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 2.4;
  final ui.Paint _teamDotPaint = ui.Paint()..style = ui.PaintingStyle.fill;
  final ui.Paint _teamDotBorderPaint = ui.Paint()
    ..color = const ui.Color(0xCC060811)
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 1.4;

  void _buildNamePainter() {
    final ui.Color nameColor = isBoss
        ? const ui.Color(0xFFFFE082)
        : (team == TeamSide.gold
              ? _teamGoldName
              : (team == TeamSide.emerald
                    ? _teamEmeraldName
                    : const ui.Color(0xFFE0ECFF)));
    final textSpan = painting.TextSpan(
      text: name,
      style: painting.TextStyle(
        color: nameColor,
        fontSize: isBoss ? 12.5 : 10.5,
        fontWeight: isBoss ? ui.FontWeight.w800 : ui.FontWeight.w600,
        letterSpacing: 0.4,
        // Crisp 1px shadow (blurRadius 0 avoids GPU glyph blur passes).
        shadows: const [
          ui.Shadow(
            color: ui.Color(0xEE000000),
            offset: ui.Offset(0, 1.2),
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
      final double ox = math.cos(angle) * _currentOrbitRadius;
      final double oy = math.sin(angle) * _currentOrbitRadius;
      orb.localOffsetX = ox;
      orb.localOffsetY = oy;
      orb.worldX = position.x + ox;
      orb.worldY = position.y + oy;
      orbitingOrbs.add(orb);
    }
    syncPeakScore();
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
    final double ox = math.cos(insertAngle) * _currentOrbitRadius;
    final double oy = math.sin(insertAngle) * _currentOrbitRadius;
    orb.localOffsetX = ox;
    orb.localOffsetY = oy;
    orb.worldX = position.x + ox;
    orb.worldY = position.y + oy;
    orbitingOrbs.add(orb);
    syncPeakScore();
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
    lastHitBy = null;
    lastHitTimer = 0.0;
    _isChargingShotgun = false;
    _velocity.setZero();
    _moveInput.setZero();
    orbitingOrbs.clear();
    onOrbCountChanged?.call(0);
  }

  /// Respawns the entity cleanly at [pos] with fresh orbs and spawn immunity.
  void reviveAt(
    Vector2 pos, {
    required int startingOrbs,
    required double immunity,
  }) {
    isAlive = true;
    finalRank = null;
    hasCrown = false;
    position.setFrom(pos);
    _velocity.setZero();
    _moveInput.setZero();
    respawnTimer = 0.0;
    zoneDamageTimer = 0.0;
    zoneHurtFlash = 0.0;
    lastHitBy = null;
    lastHitTimer = 0.0;
    _isChargingShotgun = false;
    _currentOrbitRadius = _baseOrbitRadius;
    _flipCooldownRemaining = 0.0;
    stealCooldownRemaining = 0.0;
    bounceCooldownRemaining = 0.0;
    _flipFlashTimer = 0.0;
    _shotgunReleaseFlash = 0.0;
    _happyEyeTimer = 0.0;
    _flinchEyeTimer = 0.0;
    immunityTimer = immunity;
    seedOrbs(startingOrbs, notify: true);
  }

  @override
  void update(double dt) {
    super.update(dt);

    _pulseTime += dt;
    if (!isAlive) return;

    survivalTime += dt;

    if (immunityTimer > 0.0) {
      immunityTimer = math.max(0.0, immunityTimer - dt);
    }

    if (lastHitTimer > 0) {
      lastHitTimer = math.max(0.0, lastHitTimer - dt);
      if (lastHitTimer == 0.0) {
        lastHitBy = null;
      }
    }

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
    if (_happyEyeTimer > 0) {
      _happyEyeTimer = math.max(0.0, _happyEyeTimer - dt);
    }
    if (_flinchEyeTimer > 0) {
      _flinchEyeTimer = math.max(0.0, _flinchEyeTimer - dt);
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
    final double baseSpin = GameConfig.orbitAngularSpeed * spinSpeedMultiplier;
    final double spinSpeed = _isChargingShotgun
        ? baseSpin * GameConfig.shotgunOrbitSpeedMultiplier
        : baseSpin;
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
        final double ox = math.cos(orb.angle) * _currentOrbitRadius;
        final double oy = math.sin(orb.angle) * _currentOrbitRadius;
        orb.localOffsetX = ox;
        orb.localOffsetY = oy;
        orb.worldX = position.x + ox;
        orb.worldY = position.y + oy;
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

    // Viewport culling: skip entire entity (aura + ring orbs + eyes + label)
    // when completely outside the camera viewport.
    final ui.Rect vis = game.camera.visibleWorldRect;
    final double cullPad = _currentOrbitRadius + 64.0;
    if (position.x + cullPad < vis.left ||
        position.x - cullPad > vis.right ||
        position.y + cullPad < vis.top ||
        position.y - cullPad > vis.bottom) {
      return;
    }

    final ui.Offset center = _localCenter;
    final bool isCyan = _polarity == Polarity.cyan;
    final ui.Color color = _polarity.color;
    final double breath = 1.0 + 0.07 * math.sin(_pulseTime * 4.0);
    final double chargePulse = 0.5 + 0.5 * math.sin(_pulseTime * 14.0);

    // 1. Soft 2-layer grounding shadow below core (no MaskFilter.blur).
    canvas.drawCircle(_shadowCenter, radius * 1.18, _shadowOuterPaint);
    canvas.drawCircle(_shadowCenter, radius * 0.98, _shadowInnerPaint);

    // 1b. Subtle team affiliation halo/ring (Gold/Emerald) cleanly separated
    //     from Cyan/Magenta polarity (zero MaskFilter.blur).
    final entityTeam = team;
    if (entityTeam != null) {
      final bool isGold = entityTeam == TeamSide.gold;
      final double teamRingR = radius + 9.0;
      _teamRingGlowPaint.color = isGold ? _teamGoldGlow : _teamEmeraldGlow;
      _teamRingPaint.color = isGold ? _teamGoldRing : _teamEmeraldRing;
      canvas.drawCircle(center, teamRingR, _teamRingGlowPaint);
      canvas.drawCircle(center, teamRingR, _teamRingPaint);
    }

    // 2. Layered translucent polarity aura halo (zero shader allocations).
    final double auraRadius =
        radius * (_isChargingShotgun ? 2.45 : (isBoss ? 2.25 : 2.05)) * breath;
    _auraOuterPaint.color = hasCrown
        ? _crownAuraOuter
        : (isCyan
              ? (_isChargingShotgun ? _cyanAuraChargeOuter : _cyanAuraOuter)
              : (_isChargingShotgun
                    ? _magentaAuraChargeOuter
                    : _magentaAuraOuter));
    _auraInnerPaint.color = isCyan
        ? (_isChargingShotgun ? _cyanAuraChargeInner : _cyanAuraInner)
        : (_isChargingShotgun ? _magentaAuraChargeInner : _magentaAuraInner);
    canvas.drawCircle(center, auraRadius, _auraOuterPaint);
    canvas.drawCircle(center, auraRadius * 0.72, _auraInnerPaint);

    // 3. Orbital ring track (layered stroke, no blur).
    _ringGlowPaint.color = isCyan
        ? (_isChargingShotgun ? _cyanRingGlowCharge : _cyanRingGlow)
        : (_isChargingShotgun ? _magentaRingGlowCharge : _magentaRingGlow);
    _ringGuidePaint.color = isCyan
        ? (_isChargingShotgun ? _cyanRingTrackCharge : _cyanRingTrack)
        : (_isChargingShotgun ? _magentaRingTrackCharge : _magentaRingTrack);
    _ringGuidePaint.strokeWidth = _isChargingShotgun ? 3.2 : 1.8;
    canvas.drawCircle(center, _currentOrbitRadius, _ringGlowPaint);
    canvas.drawCircle(center, _currentOrbitRadius, _ringGuidePaint);

    // Precompute full-entity spawn immunity forcefield state once per frame.
    double shieldRadius = 0.0;
    if (isImmune) {
      shieldRadius = math.max(radius + 24.0, _currentOrbitRadius + 18.0);
      final bool expiring = immunityTimer <= 0.5;
      final double alphaScale = expiring
          ? ((((_pulseTime * 28.0).floor() & 1) == 0) ? 1.0 : 0.22)
          : (0.90 + 0.10 * math.sin(_pulseTime * 5.0));

      _shieldFillPaint.color = const ui.Color(0xFFFFE066).withValues(
        alpha: 0.16 * alphaScale,
      );
      _shieldOuterPaint.color = const ui.Color(0xFFFFD700).withValues(
        alpha: 0.38 * alphaScale,
      );
      _shieldInnerPaint.color = const ui.Color(0xFFFFFFFF).withValues(
        alpha: 0.95 * alphaScale,
      );
      _shieldArcPaint.color = const ui.Color(0xFFFFF3B0).withValues(
        alpha: 0.95 * alphaScale,
      );
      _shieldOrbPaint.color = const ui.Color(0xFFFFFFFF).withValues(
        alpha: 0.92 * alphaScale,
      );

      // Tinted forcefield barrier fill behind orbs & core.
      canvas.drawCircle(center, shieldRadius, _shieldFillPaint);
    }

    // 4. Orbiting orbs around the ring (reuses cached local offsets from update).
    final double orbChargeScale = _isChargingShotgun
        ? (1.0 + 0.18 * chargePulse)
        : 1.0;
    for (int i = 0; i < orbitingOrbs.length; i++) {
      final orb = orbitingOrbs[i];
      final double ox = center.dx + orb.localOffsetX;
      final double oy = center.dy + orb.localOffsetY;
      orb.renderLocal(
        canvas,
        coreCenter: center,
        localX: ox,
        localY: oy,
        isCyan: isCyan,
        isCharging: _isChargingShotgun,
        chargePulse: chargePulse,
      );
      if (isImmune) {
        final double orbShieldR =
            orb.radius * orb.popScale * orbChargeScale + 4.0;
        if (orbShieldR > 4.0) {
          canvas.drawCircle(ui.Offset(ox, oy), orbShieldR, _shieldOrbPaint);
        }
      }
    }

    // 5. Back skin layer (e.g., Cosmic Planet rear ring) + main body.
    SkinRenderer.renderBackLayer(
      canvas,
      skinId: skinId,
      center: center,
      radius: radius,
      polarity: _polarity,
      time: _pulseTime,
    );

    _bodyPaint.shader = isCyan ? _cyanBodyShader : _magentaBodyShader;
    canvas.drawCircle(center, radius, _bodyPaint);

    // Generic glossy highlight (Cute Slime draws its own animated highlight).
    if (skinId != 'cute_slime') {
      canvas.drawOval(_specularRect, _specularPaint);
    }

    // Procedural skin details inside/over the body (zero blur, zero saveLayer).
    SkinRenderer.renderBodyOverlay(
      canvas,
      skinId: skinId,
      center: center,
      radius: radius,
      polarity: _polarity,
      time: _pulseTime,
    );

    // 6. Crisp glowing polarity rim (layered stroke, no blur).
    _rimGlowPaint.color = hasCrown
        ? _crownRimGlow
        : (isCyan ? _cyanRimGlow : _magentaRimGlow);
    _rimPaint.color = hasCrown
        ? _crownRimColor
        : (isCyan ? _cyanRimColor : _magentaRimColor);
    canvas.drawCircle(center, radius + 1.0, _rimGlowPaint);
    canvas.drawCircle(center, radius - 1.0, _rimPaint);

    // 7. Full-entity spawn immunity outer rim + 3 spinning energy arcs.
    if (isImmune) {
      canvas.drawCircle(center, shieldRadius, _shieldOuterPaint);
      canvas.drawCircle(center, shieldRadius, _shieldInnerPaint);

      const double sweepRad = 50.0 * math.pi / 180.0;
      const double stepRad = (math.pi * 2.0) / 3.0;
      final double baseAngle = _pulseTime * 2.8;
      final arcRect = ui.Rect.fromCircle(
        center: center,
        radius: shieldRadius + 4.0,
      );
      for (int i = 0; i < 3; i++) {
        canvas.drawArc(
          arcRect,
          baseAngle + stepRad * i,
          sweepRad,
          false,
          _shieldArcPaint,
        );
      }
    }

    // 8. Danger-zone tick red flash.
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

    // 12. Subtle cached bot nameplate below core (+ team dot when in team mode).
    final painter = _namePainter;
    if (painter != null) {
      final entityTeam = team;
      final double labelY = center.dy + radius + (entityTeam != null ? 13.0 : 8.0);
      if (entityTeam != null) {
        const double dotR = 3.2;
        const double dotGap = 5.0;
        final double totalW = dotR * 2.0 + dotGap + painter.width;
        final double startX = center.dx - totalW * 0.5;
        final ui.Offset dotCenter = ui.Offset(
          startX + dotR,
          labelY + painter.height * 0.5,
        );
        _teamDotPaint.color = entityTeam == TeamSide.gold
            ? _teamGoldRing
            : _teamEmeraldRing;
        canvas.drawCircle(dotCenter, dotR, _teamDotPaint);
        canvas.drawCircle(dotCenter, dotR, _teamDotBorderPaint);
        painter.paint(canvas, ui.Offset(startX + dotR * 2.0 + dotGap, labelY));
      } else {
        painter.paint(canvas, ui.Offset(center.dx - painter.width * 0.5, labelY));
      }
    }
  }

  void _renderCrown(ui.Canvas canvas, ui.Offset center) {
    final double bob = math.sin(_pulseTime * 4.5) * 3.0;
    final double cx = center.dx;
    final double cy = center.dy - radius - 14.0 + bob;
    final double w = isBoss ? 19.0 : 15.0;
    final double h = isBoss ? 15.0 : 12.0;

    _crownPath
      ..reset()
      ..moveTo(cx - w, cy + h * 0.45)
      ..lineTo(cx - w * 1.08, cy - h * 0.45)
      ..lineTo(cx - w * 0.45, cy + h * 0.05)
      ..lineTo(cx, cy - h * 0.75)
      ..lineTo(cx + w * 0.45, cy + h * 0.05)
      ..lineTo(cx + w * 1.08, cy - h * 0.45)
      ..lineTo(cx + w, cy + h * 0.45)
      ..close();

    canvas.drawPath(_crownPath, _crownGlowPaint);
    canvas.drawPath(_crownPath, _crownFillPaint);
    canvas.drawPath(_crownPath, _crownStrokePaint);

    // Tiny royal gem dot.
    canvas.drawCircle(ui.Offset(cx, cy - h * 0.02), 2.3, _crownGemPaint);
  }

  void _renderEyes(ui.Canvas canvas, ui.Offset center) {
    final double lx = _lookDir.x;
    final double ly = _lookDir.y;
    final double px = -ly;
    final double py = lx;

    final bool isSlime = skinId == 'cute_slime';
    final double forwardOffset = radius * 0.30;
    final double eyeSeparation = radius * (isSlime ? 0.31 : 0.28);
    final double eyeRadius = radius * (isSlime ? 0.265 : 0.23);

    // 1. Brief flinch eyes (`> <`) when an orb is stolen or shattered.
    if (_flinchEyeTimer > 0.0) {
      _exprStrokePaint
        ..color = const ui.Color(0xFF070A14)
        ..strokeWidth = math.max(2.6, radius * 0.11);
      final double ew = eyeRadius * 0.95;
      final double eh = eyeRadius * 0.68;

      for (int s = -1; s <= 1; s += 2) {
        final double ex = center.dx + lx * forwardOffset + px * eyeSeparation * s;
        final double ey = center.dy + ly * forwardOffset + py * eyeSeparation * s;
        // Point inward toward nose bridge (`>` on left eye, `<` on right eye).
        final double outerX = ex + px * ew * s * 0.72;
        final double innerX = ex - px * ew * s * 0.55;
        final double outerY = ey + py * ew * s * 0.72;
        final double innerY = ey - py * ew * s * 0.55;
        final double upX = lx * eh;
        final double upY = ly * eh;

        _exprPath
          ..reset()
          ..moveTo(outerX + upX, outerY + upY)
          ..lineTo(innerX, innerY)
          ..lineTo(outerX - upX, outerY - upY);
        canvas.drawPath(_exprPath, _exprStrokePaint);
      }
      return;
    }

    // 2. Happy/smug eyes (`^ ^`) for 1.2s after scoring a KO.
    if (_happyEyeTimer > 0.0) {
      _exprStrokePaint
        ..color = const ui.Color(0xFF070A14)
        ..strokeWidth = math.max(2.8, radius * 0.12);
      final double archW = eyeRadius * 1.12;
      final double archH = eyeRadius * 0.85;

      for (int s = -1; s <= 1; s += 2) {
        final double ex = center.dx + lx * forwardOffset + px * eyeSeparation * s;
        final double ey = center.dy + ly * forwardOffset + py * eyeSeparation * s;
        final double leftX = ex - px * archW * 0.68;
        final double leftY = ey - py * archW * 0.68;
        final double rightX = ex + px * archW * 0.68;
        final double rightY = ey + py * archW * 0.68;
        final double peakX = ex + lx * archH;
        final double peakY = ey + ly * archH;

        _exprPath
          ..reset()
          ..moveTo(leftX, leftY)
          ..quadraticBezierTo(peakX, peakY, rightX, rightY);
        canvas.drawPath(_exprPath, _exprStrokePaint);
      }
      return;
    }

    final double slimeBounce = isSlime
        ? (1.0 + 0.08 * math.sin(_pulseTime * 7.5))
        : 1.0;

    final double blinkAmount = _blinkProgress <= 1.0
        ? _blinkProgress
        : (2.0 - _blinkProgress);
    final double eyeScaleY = _isChargingShotgun
        ? 1.18
        : (1.0 - blinkAmount * 0.88).clamp(0.12, 1.0);
    final double eyeWidthMult = _isChargingShotgun ? 1.12 : 1.0;

    final double eyeH =
        eyeRadius * (isSlime ? 2.15 : 2.0) * eyeScaleY * slimeBounce;
    final double eyeW = eyeRadius * (isSlime ? 1.88 : 1.78) * eyeWidthMult;
    final double pupilRadius =
        eyeRadius * (_isChargingShotgun ? 0.42 : (isSlime ? 0.54 : 0.48));
    final double pupilOffsetX = lx * eyeRadius * (_isChargingShotgun ? 0.34 : 0.28);
    final double pupilOffsetY = ly * eyeRadius * (_isChargingShotgun ? 0.28 : 0.22);
    final double glintOffset = pupilRadius * 0.32;
    final double glintRadius = pupilRadius * (isSlime ? 0.42 : 0.34);

    // Draw both eyes directly in local space without save/translate/restore.
    for (int s = -1; s <= 1; s += 2) {
      final double ex = center.dx + lx * forwardOffset + px * eyeSeparation * s;
      final double ey = center.dy + ly * forwardOffset + py * eyeSeparation * s;

      final eyeRect = ui.Rect.fromCenter(
        center: ui.Offset(ex, ey),
        width: eyeW,
        height: eyeH,
      );

      canvas.drawOval(eyeRect, _eyeWhitePaint);
      canvas.drawOval(eyeRect, _eyeOutlinePaint);

      if (eyeScaleY > 0.25) {
        final double pcx = ex + pupilOffsetX;
        final double pcy = ey + pupilOffsetY;
        canvas.drawCircle(ui.Offset(pcx, pcy), pupilRadius, _pupilPaint);
        canvas.drawCircle(
          ui.Offset(pcx - glintOffset, pcy - glintOffset),
          glintRadius,
          _eyeGlintPaint,
        );
        if (isSlime) {
          canvas.drawCircle(
            ui.Offset(pcx + glintOffset * 0.75, pcy + glintOffset * 0.75),
            glintRadius * 0.52,
            _eyeGlintPaint,
          );
        }
      }

      // Focused determined brow ticks while charging Shotgun.
      if (_isChargingShotgun) {
        _exprStrokePaint
          ..color = const ui.Color(0xFF070A14)
          ..strokeWidth = math.max(2.2, radius * 0.085);
        final double browY = eyeRadius * 1.15;
        final double bxOuter = ex + lx * browY * 1.05 + px * eyeW * 0.48 * s;
        final double byOuter = ey + ly * browY * 1.05 + py * eyeW * 0.48 * s;
        final double bxInner = ex + lx * browY * 0.62 - px * eyeW * 0.34 * s;
        final double byInner = ey + ly * browY * 0.62 - py * eyeW * 0.34 * s;
        canvas.drawLine(
          ui.Offset(bxOuter, byOuter),
          ui.Offset(bxInner, byInner),
          _exprStrokePaint,
        );
      }
    }
  }
}
