import 'dart:math' as math;

import '../config.dart';
import 'danger_zone.dart';
import 'loose_orb.dart';
import 'orb_entity.dart';

/// AI personality archetype for bots in Orbit Clash.
enum BotArchetype {
  scavenger,
  hunter,
  boss,
}

/// Fun arcade name pool for AI bots.
const List<String> kScavengerHunterNames = [
  'NovaBot',
  'Zappy',
  'PulseX',
  'Drift',
  'NeonFox',
  'OrbitKid',
  'Blip',
  'Vector9',
  'Comet',
  'Glitch',
  'Cosmo',
  'Quark',
  'Astro',
  'Vortex',
  'Sparky',
  'Hyper',
  'Prism',
  'Kinetix',
  'Zephyr',
  'IonRush',
  'Luma',
  'Pixie',
];

const List<String> kBossNames = [
  'TitanCore',
  'RexPrime',
  'GoliathX',
  'Solaris',
  'ApexOrb',
  'Kronos',
];

/// Lightweight AI driver controlling a single bot [OrbEntity] each frame.
///
/// Archetypes:
/// - **Scavenger**: farms matching loose orbs, flips toward opposite-color
///   clusters, and flees larger rings.
/// - **Hunter**: chases weaker cores; when approaching same-polarity rivals,
///   steals 1-2 orbs before flipping to opposite polarity and firing Shotgun
///   or ramming.
/// - **Boss Giant**: patrols near center with 10 starting orbs, slower turn
///   speed, larger core, golden Crown buff, and heavy opportunistic Shotguns.
class BotController {
  BotController({
    required this.entity,
    required this.archetype,
    required math.Random random,
  }) : _rng = random,
       _wanderAngle = random.nextDouble() * math.pi * 2.0,
       _thinkTimer = random.nextDouble() * 0.14,
       _orbScanTimer = random.nextDouble() * 0.15;

  final OrbEntity entity;
  final BotArchetype archetype;
  final math.Random _rng;

  double _thinkTimer;
  double _orbScanTimer;
  double _elapsedSinceThink = 0.0;
  double _wanderTimer = 0.0;
  double _wanderAngle;

  // Cached loose-orb farming target so non-urgent 70-orb scans run at ~6-8 Hz
  // without stalling urgent danger-zone or flee decisions.
  LooseOrb? _cachedTargetOrb;
  bool _cachedTargetFlipNeeded = false;

  // Steering intent updated on think ticks, smoothly applied every frame.
  double _moveX = 0.0;
  double _moveY = 0.0;

  // Hunter combo & shotgun timers.
  double _shotgunChargeTimer = 0.0;
  double _hunterSameColorTimer = 0.0;
  int _lastKnownOrbCount = 0;
  int _stealsSinceFlip = 0;
  double _bossFlipCooldown = 2.5;
  double _scavengerFlipCooldown = 0.0;
  double _shotgunCooldown = 1.2;

  /// Advances bot decision making and writes controls into [entity].
  void update(
    double dt, {
    required List<OrbEntity> allEntities,
    required List<LooseOrb> looseOrbs,
    required DangerZone zone,
  }) {
    if (!entity.isAlive) {
      if (entity.isChargingShotgun) {
        entity.cancelShotgunCharge();
      }
      return;
    }

    // Track steals earned since last flip for Hunters.
    if (entity.orbCount > _lastKnownOrbCount) {
      _stealsSinceFlip += (entity.orbCount - _lastKnownOrbCount);
    }
    _lastKnownOrbCount = entity.orbCount;

    if (_bossFlipCooldown > 0) _bossFlipCooldown -= dt;
    if (_scavengerFlipCooldown > 0) _scavengerFlipCooldown -= dt;
    if (_shotgunCooldown > 0) _shotgunCooldown -= dt;

    // Handle active shotgun charge countdown.
    if (entity.isChargingShotgun) {
      _shotgunChargeTimer -= dt;
      if (_shotgunChargeTimer <= 0 || entity.orbCount == 0) {
        entity.setShotgunCharging(false);
        _shotgunCooldown = archetype == BotArchetype.boss ? 3.2 : 2.1;
      }
    }

    _wanderTimer -= dt;
    if (_wanderTimer <= 0) {
      _wanderTimer = 1.4 + _rng.nextDouble() * 1.6;
      _wanderAngle += (_rng.nextDouble() - 0.5) * 1.8;
    }

    _orbScanTimer -= dt;
    _elapsedSinceThink += dt;
    _thinkTimer -= dt;
    if (_thinkTimer <= 0) {
      final double thinkDt = _elapsedSinceThink;
      _elapsedSinceThink = 0.0;
      _thinkTimer = 0.10 + _rng.nextDouble() * 0.05;
      _think(thinkDt, allEntities, looseOrbs, zone);
    }

    // Blend a gentle wall-avoidance vector every frame so bots never pin on walls.
    double sx = _moveX;
    double sy = _moveY;
    const double wallPad = 120.0;
    if (entity.position.x < wallPad) {
      sx += (wallPad - entity.position.x) / wallPad * 1.3;
    } else if (entity.position.x > GameConfig.arenaWidth - wallPad) {
      sx -=
          (entity.position.x - (GameConfig.arenaWidth - wallPad)) /
          wallPad *
          1.3;
    }
    if (entity.position.y < wallPad) {
      sy += (wallPad - entity.position.y) / wallPad * 1.3;
    } else if (entity.position.y > GameConfig.arenaHeight - wallPad) {
      sy -=
          (entity.position.y - (GameConfig.arenaHeight - wallPad)) /
          wallPad *
          1.3;
    }

    final double lenSq = sx * sx + sy * sy;
    if (lenSq > 1.0) {
      final double inv = 1.0 / math.sqrt(lenSq);
      sx *= inv;
      sy *= inv;
    }
    entity.setMoveInput(sx, sy);
  }

  void _think(
    double thinkDt,
    List<OrbEntity> allEntities,
    List<LooseOrb> looseOrbs,
    DangerZone zone,
  ) {
    final double ex = entity.position.x;
    final double ey = entity.position.y;

    // 1. Highest priority: stay inside the shrinking safe zone (sqrt-free).
    if (zone.isActive && zone.isOutsideWithMargin(ex, ey, 85.0)) {
      final double toCenterX = GameConfig.arenaCenterX - ex;
      final double toCenterY = GameConfig.arenaCenterY - ey;
      final double distSq = toCenterX * toCenterX + toCenterY * toCenterY;
      if (distSq > 1.0) {
        final double inv = 1.0 / math.sqrt(distSq);
        _moveX = toCenterX * inv;
        _moveY = toCenterY * inv;
        return;
      }
    }

    switch (archetype) {
      case BotArchetype.scavenger:
        _thinkScavenger(ex, ey, allEntities, looseOrbs, zone);
      case BotArchetype.hunter:
        _thinkHunter(thinkDt, ex, ey, allEntities, looseOrbs, zone);
      case BotArchetype.boss:
        _thinkBoss(ex, ey, allEntities, looseOrbs, zone);
    }
  }

  void _thinkScavenger(
    double ex,
    double ey,
    List<OrbEntity> allEntities,
    List<LooseOrb> looseOrbs,
    DangerZone zone,
  ) {
    // Flee any rival with a larger ring within 280 units.
    OrbEntity? threat;
    double threatDistSq = 280.0 * 280.0;
    for (final other in allEntities) {
      if (identical(other, entity) ||
          !other.isAlive ||
          entity.isTeammateOf(other)) {
        continue;
      }
      final bool isLarger =
          other.orbCount > entity.orbCount + 1 ||
          (other.isBoss && entity.orbCount < 12);
      if (!isLarger) continue;
      final double dx = other.position.x - ex;
      final double dy = other.position.y - ey;
      final double dSq = dx * dx + dy * dy;
      if (dSq < threatDistSq) {
        threatDistSq = dSq;
        threat = other;
      }
    }

    if (threat != null) {
      final double dx = ex - threat.position.x;
      final double dy = ey - threat.position.y;
      final double d = math.sqrt(dx * dx + dy * dy);
      if (d > 1.0) {
        _moveX = dx / d;
        _moveY = dy / d;
        // Blend slightly inward toward safe center when fleeing (sqrt-free edge check).
        if (zone.isActive && zone.isOutsideWithMargin(ex, ey, 180.0)) {
          final double cx = GameConfig.arenaCenterX - ex;
          final double cy = GameConfig.arenaCenterY - ey;
          final double cdSq = cx * cx + cy * cy;
          if (cdSq > 1.0) {
            final double invCd = 1.0 / math.sqrt(cdSq);
            _moveX += cx * invCd * 0.55;
            _moveY += cy * invCd * 0.55;
          }
        }
        return;
      }
    }

    if (entity.orbCount >= GameConfig.maxOrbitOrbs) {
      _cachedTargetOrb = null;
      _moveX = math.cos(_wanderAngle) * 0.72;
      _moveY = math.sin(_wanderAngle) * 0.72;
      return;
    }

    // Throttle non-urgent 70-orb cluster scanning to ~0.12-0.16s intervals.
    final cached = _cachedTargetOrb;
    final bool cacheValid =
        cached != null && !cached.isCollected && !cached.isRemoved;
    if (_orbScanTimer <= 0 || !cacheValid) {
      _orbScanTimer = 0.12 + _rng.nextDouble() * 0.04;
      _scanScavengerOrbCluster(ex, ey, looseOrbs, zone);
    }

    final targetOrb = _cachedTargetOrb;
    if (targetOrb != null && !targetOrb.isCollected && !targetOrb.isRemoved) {
      if (_cachedTargetFlipNeeded && _scavengerFlipCooldown <= 0) {
        if (entity.tryFlipPolarity()) {
          _scavengerFlipCooldown = 1.4;
          _cachedTargetFlipNeeded = false;
        }
      } else if (targetOrb.polarity != entity.polarity &&
          _scavengerFlipCooldown <= 0) {
        entity.tryFlipPolarity();
        _scavengerFlipCooldown = 1.4;
      }
      _steerToward(targetOrb.position.x, targetOrb.position.y, ex, ey);
      return;
    }

    // Wander peacefully inside safe area.
    _moveX = math.cos(_wanderAngle) * 0.72;
    _moveY = math.sin(_wanderAngle) * 0.72;
  }

  void _scanScavengerOrbCluster(
    double ex,
    double ey,
    List<LooseOrb> looseOrbs,
    DangerZone zone,
  ) {
    LooseOrb? bestMatch;
    double bestMatchDistSq = 560.0 * 560.0;
    LooseOrb? bestOpp;
    double bestOppDistSq = 360.0 * 360.0;
    int matchCluster = 0;
    int oppCluster = 0;
    const double clusterRadSq = 270.0 * 270.0;

    for (final orb in looseOrbs) {
      if (orb.isCollected || orb.isRemoved) continue;
      final double dx = orb.position.x - ex;
      final double dy = orb.position.y - ey;
      final double dSq = dx * dx + dy * dy;
      if (dSq > 560.0 * 560.0) continue;
      if (zone.isActive && zone.isOutside(orb.position.x, orb.position.y)) {
        continue;
      }
      if (orb.polarity == entity.polarity) {
        if (dSq < clusterRadSq) matchCluster++;
        if (dSq < bestMatchDistSq) {
          bestMatchDistSq = dSq;
          bestMatch = orb;
        }
      } else {
        if (dSq < clusterRadSq) oppCluster++;
        if (dSq < bestOppDistSq) {
          bestOppDistSq = dSq;
          bestOpp = orb;
        }
      }
    }

    if (oppCluster >= matchCluster + 2 && oppCluster >= 3 && bestOpp != null) {
      _cachedTargetOrb = bestOpp;
      _cachedTargetFlipNeeded = true;
    } else {
      _cachedTargetOrb = bestMatch ?? bestOpp;
      _cachedTargetFlipNeeded =
          _cachedTargetOrb != null &&
          _cachedTargetOrb!.polarity != entity.polarity;
    }
  }

  void _thinkHunter(
    double thinkDt,
    double ex,
    double ey,
    List<OrbEntity> allEntities,
    List<LooseOrb> looseOrbs,
    DangerZone zone,
  ) {
    // Farm quickly if nearly empty.
    if (entity.orbCount < 3) {
      _stealsSinceFlip = 0;
      _hunterSameColorTimer = 0.0;
      _farmNearestOrb(ex, ey, looseOrbs, zone, allowFlip: true);
      return;
    }

    // Pick best weaker/reachable target within 620 units (distSq broad check).
    const double maxRangeSq = 620.0 * 620.0;
    OrbEntity? target;
    double bestTargetDistSq = double.infinity;
    double bestScore = double.infinity;
    for (final other in allEntities) {
      if (identical(other, entity) ||
          !other.isAlive ||
          entity.isTeammateOf(other)) {
        continue;
      }
      final double dx = other.position.x - ex;
      final double dy = other.position.y - ey;
      final double distSq = dx * dx + dy * dy;
      if (distSq > maxRangeSq) continue;

      final double dist = math.sqrt(distSq);
      double score = dist;
      if (other.orbCount <= entity.orbCount) {
        score -= 180.0;
      } else {
        score += (other.orbCount - entity.orbCount) * 45.0;
      }
      if (other.isBoss && entity.orbCount < 9) {
        score += 320.0;
      }
      if (score < bestScore) {
        bestScore = score;
        bestTargetDistSq = distSq;
        target = other;
      }
    }

    if (target == null) {
      _hunterSameColorTimer = 0.0;
      _farmNearestOrb(ex, ey, looseOrbs, zone, allowFlip: true);
      return;
    }

    if (target.polarity == entity.polarity) {
      // Same color: close in to steal 1-2 orbs, then flip to finish them!
      if (bestTargetDistSq < 220.0 * 220.0) {
        _hunterSameColorTimer += thinkDt;
      }
      final bool readyToFinish =
          _stealsSinceFlip >= 1 ||
          (_hunterSameColorTimer >= 0.9 && target.orbCount <= entity.orbCount);
      if (readyToFinish && entity.flipCooldownRemaining <= 0) {
        entity.tryFlipPolarity();
        _stealsSinceFlip = 0;
        _hunterSameColorTimer = 0.0;
      }
      _steerToward(target.position.x, target.position.y, ex, ey);
      return;
    }

    // Opposite color: fire Ring Shotgun at medium range or ram in close!
    _hunterSameColorTimer = 0.0;
    if (!entity.isChargingShotgun &&
        _shotgunCooldown <= 0 &&
        entity.orbCount >= 4 &&
        bestTargetDistSq >= 155.0 * 155.0 &&
        bestTargetDistSq <= 320.0 * 320.0) {
      entity.setShotgunCharging(true);
      _shotgunChargeTimer = 0.42 + _rng.nextDouble() * 0.24;
    }

    _steerToward(target.position.x, target.position.y, ex, ey);
  }

  void _thinkBoss(
    double ex,
    double ey,
    List<OrbEntity> allEntities,
    List<LooseOrb> looseOrbs,
    DangerZone zone,
  ) {
    // Stay fairly close to center while chasing nearby intruders (distSq).
    OrbEntity? closest;
    double closestDistSq = 480.0 * 480.0;
    for (final other in allEntities) {
      if (identical(other, entity) ||
          !other.isAlive ||
          entity.isTeammateOf(other)) {
        continue;
      }
      final double dx = other.position.x - ex;
      final double dy = other.position.y - ey;
      final double dSq = dx * dx + dy * dy;
      if (dSq < closestDistSq) {
        closestDistSq = dSq;
        closest = other;
      }
    }

    if (closest != null) {
      if (closest.polarity == entity.polarity &&
          closestDistSq < 280.0 * 280.0 &&
          _bossFlipCooldown <= 0) {
        if (entity.tryFlipPolarity()) {
          _bossFlipCooldown = 3.2 + _rng.nextDouble() * 1.4;
        }
      }

      if (closest.polarity != entity.polarity &&
          !entity.isChargingShotgun &&
          _shotgunCooldown <= 0 &&
          entity.orbCount >= 6 &&
          closestDistSq >= 170.0 * 170.0 &&
          closestDistSq <= 340.0 * 340.0) {
        entity.setShotgunCharging(true);
        _shotgunChargeTimer = 0.55 + _rng.nextDouble() * 0.25;
      }

      _steerToward(closest.position.x, closest.position.y, ex, ey);
      return;
    }

    if (zone.isActive) {
      final double cx = ex - GameConfig.arenaCenterX;
      final double cy = ey - GameConfig.arenaCenterY;
      final double distFromCenterSq = cx * cx + cy * cy;
      final double safeCenterR = zone.currentRadius * 0.65;
      if (distFromCenterSq > 420.0 * 420.0 &&
          distFromCenterSq > safeCenterR * safeCenterR) {
        _steerToward(GameConfig.arenaCenterX, GameConfig.arenaCenterY, ex, ey);
        return;
      }
    }

    if (entity.orbCount < 14) {
      _farmNearestOrb(ex, ey, looseOrbs, zone, allowFlip: false);
      return;
    }

    _moveX = math.cos(_wanderAngle) * 0.65;
    _moveY = math.sin(_wanderAngle) * 0.65;
  }

  void _farmNearestOrb(
    double ex,
    double ey,
    List<LooseOrb> looseOrbs,
    DangerZone zone, {
    required bool allowFlip,
  }) {
    final cached = _cachedTargetOrb;
    final bool cacheValid =
        cached != null && !cached.isCollected && !cached.isRemoved;
    if (_orbScanTimer <= 0 || !cacheValid) {
      _orbScanTimer = 0.12 + _rng.nextDouble() * 0.04;
      LooseOrb? bestMatch;
      double bestMatchDistSq = 560.0 * 560.0;
      LooseOrb? bestAny;
      double bestAnyDistSq = 400.0 * 400.0;

      for (final orb in looseOrbs) {
        if (orb.isCollected || orb.isRemoved) continue;
        final double dx = orb.position.x - ex;
        final double dy = orb.position.y - ey;
        final double dSq = dx * dx + dy * dy;
        if (dSq >= bestMatchDistSq) continue;
        if (zone.isActive && zone.isOutside(orb.position.x, orb.position.y)) {
          continue;
        }
        if (orb.polarity == entity.polarity) {
          bestMatchDistSq = dSq;
          bestMatch = orb;
        }
        if (dSq < bestAnyDistSq) {
          bestAnyDistSq = dSq;
          bestAny = orb;
        }
      }
      _cachedTargetOrb = bestMatch ?? bestAny;
      _cachedTargetFlipNeeded =
          allowFlip &&
          _cachedTargetOrb != null &&
          _cachedTargetOrb!.polarity != entity.polarity;
    }

    final target = _cachedTargetOrb;
    if (target != null && !target.isCollected && !target.isRemoved) {
      if (_cachedTargetFlipNeeded && _scavengerFlipCooldown <= 0) {
        if (entity.tryFlipPolarity()) {
          _scavengerFlipCooldown = 1.2;
          _cachedTargetFlipNeeded = false;
        }
      }
      _steerToward(target.position.x, target.position.y, ex, ey);
    } else {
      _moveX = math.cos(_wanderAngle) * 0.7;
      _moveY = math.sin(_wanderAngle) * 0.7;
    }
  }

  void _steerToward(double tx, double ty, double ex, double ey) {
    final double dx = tx - ex;
    final double dy = ty - ey;
    final double dist = math.sqrt(dx * dx + dy * dy);
    if (dist > 1.0) {
      _moveX = dx / dist;
      _moveY = dy / dist;
    } else {
      _moveX = 0.0;
      _moveY = 0.0;
    }
  }
}
