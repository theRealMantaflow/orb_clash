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
       _thinkTimer = random.nextDouble() * 0.14;

  final OrbEntity entity;
  final BotArchetype archetype;
  final math.Random _rng;

  double _thinkTimer;
  double _wanderTimer = 0.0;
  double _wanderAngle;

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

    _thinkTimer -= dt;
    if (_thinkTimer <= 0) {
      _thinkTimer = 0.10 + _rng.nextDouble() * 0.06;
      _think(allEntities, looseOrbs, zone);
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
    List<OrbEntity> allEntities,
    List<LooseOrb> looseOrbs,
    DangerZone zone,
  ) {
    final double ex = entity.position.x;
    final double ey = entity.position.y;

    // 1. Highest priority: stay inside the shrinking safe zone.
    final double edgeDist = zone.signedDistanceFromEdge(ex, ey);
    if (edgeDist > -85.0) {
      final double toCenterX = GameConfig.arenaCenterX - ex;
      final double toCenterY = GameConfig.arenaCenterY - ey;
      final double dist = math.sqrt(toCenterX * toCenterX + toCenterY * toCenterY);
      if (dist > 1.0) {
        _moveX = toCenterX / dist;
        _moveY = toCenterY / dist;
        return;
      }
    }

    switch (archetype) {
      case BotArchetype.scavenger:
        _thinkScavenger(ex, ey, allEntities, looseOrbs, zone);
      case BotArchetype.hunter:
        _thinkHunter(ex, ey, allEntities, looseOrbs, zone);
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
      if (identical(other, entity) || !other.isAlive) continue;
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
        // Blend slightly inward toward safe center when fleeing.
        final double cx = GameConfig.arenaCenterX - ex;
        final double cy = GameConfig.arenaCenterY - ey;
        final double cd = math.sqrt(cx * cx + cy * cy);
        if (cd > 1.0 && zone.signedDistanceFromEdge(ex, ey) > -180.0) {
          _moveX += (cx / cd) * 0.55;
          _moveY += (cy / cd) * 0.55;
        }
        return;
      }
    }

    // Count nearby matching vs opposite loose orbs for cluster flipping.
    LooseOrb? bestMatch;
    double bestMatchDistSq = 560.0 * 560.0;
    LooseOrb? bestOpp;
    double bestOppDistSq = 360.0 * 360.0;
    int matchCluster = 0;
    int oppCluster = 0;
    const double clusterRadSq = 270.0 * 270.0;

    for (final orb in looseOrbs) {
      if (orb.isCollected) continue;
      if (zone.isOutside(orb.position.x, orb.position.y)) continue;
      final double dx = orb.position.x - ex;
      final double dy = orb.position.y - ey;
      final double dSq = dx * dx + dy * dy;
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

    // Flip if near a richer cluster of opposite-color loose orbs.
    if (_scavengerFlipCooldown <= 0 &&
        oppCluster >= matchCluster + 2 &&
        oppCluster >= 3 &&
        entity.orbCount < GameConfig.maxOrbitOrbs) {
      if (entity.tryFlipPolarity()) {
        _scavengerFlipCooldown = 1.6;
        bestMatch = bestOpp;
      }
    }

    final targetOrb = entity.orbCount < GameConfig.maxOrbitOrbs
        ? (bestMatch ?? bestOpp)
        : null;
    if (targetOrb != null) {
      if (targetOrb.polarity != entity.polarity && _scavengerFlipCooldown <= 0) {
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

  void _thinkHunter(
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

    // Pick best weaker/reachable target within 600 units.
    OrbEntity? target;
    double bestScore = double.infinity;
    for (final other in allEntities) {
      if (identical(other, entity) || !other.isAlive) continue;
      final double dx = other.position.x - ex;
      final double dy = other.position.y - ey;
      final double dist = math.sqrt(dx * dx + dy * dy);
      if (dist > 620.0) continue;

      // Prefer weaker cores and avoid diving straight into huge bosses.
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
        target = other;
      }
    }

    if (target == null) {
      _hunterSameColorTimer = 0.0;
      _farmNearestOrb(ex, ey, looseOrbs, zone, allowFlip: true);
      return;
    }

    final double dx = target.position.x - ex;
    final double dy = target.position.y - ey;
    final double dist = math.sqrt(dx * dx + dy * dy);

    if (target.polarity == entity.polarity) {
      // Same color: close in to steal 1-2 orbs, then flip to finish them!
      if (dist < 220.0) {
        _hunterSameColorTimer += 0.12;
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
        dist >= 155.0 &&
        dist <= 320.0) {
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
    // Stay fairly close to center while chasing nearby intruders.
    final double distFromCenter = math.sqrt(
      (ex - GameConfig.arenaCenterX) * (ex - GameConfig.arenaCenterX) +
          (ey - GameConfig.arenaCenterY) * (ey - GameConfig.arenaCenterY),
    );

    OrbEntity? closest;
    double closestDist = 480.0;
    for (final other in allEntities) {
      if (identical(other, entity) || !other.isAlive) continue;
      final double dx = other.position.x - ex;
      final double dy = other.position.y - ey;
      final double d = math.sqrt(dx * dx + dy * dy);
      if (d < closestDist) {
        closestDist = d;
        closest = other;
      }
    }

    if (closest != null) {
      if (closest.polarity == entity.polarity &&
          closestDist < 280.0 &&
          _bossFlipCooldown <= 0) {
        if (entity.tryFlipPolarity()) {
          _bossFlipCooldown = 3.2 + _rng.nextDouble() * 1.4;
        }
      }

      if (closest.polarity != entity.polarity &&
          !entity.isChargingShotgun &&
          _shotgunCooldown <= 0 &&
          entity.orbCount >= 6 &&
          closestDist >= 170.0 &&
          closestDist <= 340.0) {
        entity.setShotgunCharging(true);
        _shotgunChargeTimer = 0.55 + _rng.nextDouble() * 0.25;
      }

      _steerToward(closest.position.x, closest.position.y, ex, ey);
      return;
    }

    if (distFromCenter > 420.0 &&
        distFromCenter > zone.currentRadius * 0.65) {
      _steerToward(GameConfig.arenaCenterX, GameConfig.arenaCenterY, ex, ey);
      return;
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
    LooseOrb? bestMatch;
    double bestMatchDistSq = 560.0 * 560.0;
    LooseOrb? bestAny;
    double bestAnyDistSq = 400.0 * 400.0;

    for (final orb in looseOrbs) {
      if (orb.isCollected) continue;
      if (zone.isOutside(orb.position.x, orb.position.y)) continue;
      final double dx = orb.position.x - ex;
      final double dy = orb.position.y - ey;
      final double dSq = dx * dx + dy * dy;
      if (orb.polarity == entity.polarity && dSq < bestMatchDistSq) {
        bestMatchDistSq = dSq;
        bestMatch = orb;
      }
      if (dSq < bestAnyDistSq) {
        bestAnyDistSq = dSq;
        bestAny = orb;
      }
    }

    if (bestMatch != null) {
      _steerToward(bestMatch.position.x, bestMatch.position.y, ex, ey);
    } else if (bestAny != null) {
      if (allowFlip &&
          bestAny.polarity != entity.polarity &&
          _scavengerFlipCooldown <= 0) {
        entity.tryFlipPolarity();
        _scavengerFlipCooldown = 1.2;
      }
      _steerToward(bestAny.position.x, bestAny.position.y, ex, ey);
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
