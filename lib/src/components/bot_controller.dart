import 'dart:math' as math;

import '../config.dart';
import 'danger_zone.dart';
import 'loose_orb.dart';
import 'orb_entity.dart';
import 'shotgun_projectile.dart';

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
/// Intelligence scales smoothly via [getDifficulty] (`0.0` = Chill to
/// `1.0` = Ruthless) while strictly obeying the same legal movement speed,
/// 0.6s flip cooldown, and shotgun rules as the player:
/// - **Chill / Easy**: relaxed reactions, gentle steering wobble, no lead
///   intercept, no dodging/parrying, and no Scavenger promotion.
/// - **Normal**: balanced tactical bots with predictive intercept steering
///   and opportunistic punishes on exposed cores.
/// - **Smart**: perpendicular projectile dodging, defensive core-save flips,
///   orb-spoke aimed shotgun releases, and Scavenger promotion at 8+ orbs.
/// - **Ruthless**: near-instant ambush flips, unavoidable-projectile polarity
///   parries, relentless orb-steal pressure, and Scavenger promotion at 6+ orbs.
class BotController {
  BotController({
    required this.entity,
    required this.archetype,
    required math.Random random,
    required this.getDifficulty,
  }) : _rng = random,
       _wanderAngle = random.nextDouble() * math.pi * 2.0,
       _thinkTimer = random.nextDouble() * 0.14,
       _orbScanTimer = random.nextDouble() * 0.15;

  final OrbEntity entity;
  final BotArchetype archetype;
  final math.Random _rng;
  final double Function() getDifficulty;

  static double _lerp(double a, double b, double t) => a + (b - a) * t;

  static double _wrapAngle(double angle) {
    double a = angle % (math.pi * 2.0);
    if (a > math.pi) a -= math.pi * 2.0;
    if (a < -math.pi) a += math.pi * 2.0;
    return a;
  }

  double _currentDifficulty() => getDifficulty().clamp(0.0, 1.0);

  double _nextThinkInterval(double d) {
    final double minT;
    final double maxT;
    if (d <= 0.5) {
      final double t = d * 2.0;
      minT = _lerp(0.30, 0.11, t);
      maxT = _lerp(0.38, 0.15, t);
    } else {
      final double t = (d - 0.5) * 2.0;
      minT = _lerp(0.11, 0.05, t);
      maxT = _lerp(0.15, 0.08, t);
    }
    return minT + _rng.nextDouble() * (maxT - minT);
  }

  double _nextOrbScanInterval(double d) {
    final double minT;
    final double maxT;
    if (d <= 0.5) {
      final double t = d * 2.0;
      minT = _lerp(0.30, 0.12, t);
      maxT = _lerp(0.40, 0.16, t);
    } else {
      final double t = (d - 0.5) * 2.0;
      minT = _lerp(0.12, 0.06, t);
      maxT = _lerp(0.16, 0.09, t);
    }
    return minT + _rng.nextDouble() * (maxT - minT);
  }

  double _nextShotgunCooldown(double d) => _lerp(3.8, 2.2, d);

  double _leadTime(double d) {
    if (d <= 0.5) {
      return _lerp(0.0, 0.16, d * 2.0);
    }
    return _lerp(0.16, 0.30, (d - 0.5) * 2.0);
  }

  double _steeringNoiseRadius(double d) {
    return d < 0.5 ? 0.24 * (1.0 - d * 2.0) : 0.0;
  }

  double _hunterFinishDelay(double d) {
    if (d <= 0.5) {
      return _lerp(1.70, 0.75, d * 2.0);
    }
    return _lerp(0.75, 0.08, (d - 0.5) * 2.0);
  }

  double _thinkTimer;
  double _orbScanTimer;
  double _elapsedSinceThink = 0.0;
  double _wanderTimer = 0.0;
  double _wanderAngle;

  // Cached loose-orb farming target so non-urgent 70-orb scans run at ~6-8 Hz
  // without stalling urgent danger-zone, dodge, or parry decisions.
  LooseOrb? _cachedTargetOrb;
  bool _cachedTargetFlipNeeded = false;

  // Steering intent updated on think ticks, smoothly applied every frame.
  double _moveX = 0.0;
  double _moveY = 0.0;

  // Per-frame tactical reflex state (dodge & post-parry spacing reset).
  double _dodgeX = 0.0;
  double _dodgeY = 0.0;
  bool _dodgeActive = false;
  double _retreatTimer = 0.0;
  double _retreatDirX = 0.0;
  double _retreatDirY = 0.0;

  // Scratch coordinates for predictive intercept calculations (zero allocations).
  double _interceptX = 0.0;
  double _interceptY = 0.0;

  // Hunter combo & aimed shotgun timers.
  OrbEntity? _shotgunTarget;
  double _shotgunChargeElapsed = 0.0;
  double _shotgunChargeTimer = 0.0;
  double _hunterSameColorTimer = 0.0;
  int _lastKnownOrbCount = 0;
  int _stealsSinceFlip = 0;
  double _bossFlipCooldown = 2.5;
  double _scavengerFlipCooldown = 0.0;
  double _shotgunCooldown = 1.6;

  /// Advances bot decision making and writes controls into [entity].
  void update(
    double dt, {
    required List<OrbEntity> allEntities,
    required List<LooseOrb> looseOrbs,
    required DangerZone zone,
    required List<ShotgunProjectile> projectiles,
  }) {
    if (!entity.isAlive) {
      if (entity.isChargingShotgun) {
        entity.cancelShotgunCharge();
      }
      _shotgunTarget = null;
      _shotgunChargeElapsed = 0.0;
      _retreatTimer = 0.0;
      _dodgeActive = false;
      return;
    }

    final double d = _currentDifficulty();

    // Track steals earned since last flip for Hunters & promoted Scavengers.
    if (entity.orbCount > _lastKnownOrbCount) {
      _stealsSinceFlip += (entity.orbCount - _lastKnownOrbCount);
    }
    _lastKnownOrbCount = entity.orbCount;

    if (_bossFlipCooldown > 0) _bossFlipCooldown -= dt;
    if (_scavengerFlipCooldown > 0) _scavengerFlipCooldown -= dt;
    if (_shotgunCooldown > 0) _shotgunCooldown -= dt;
    if (_retreatTimer > 0) _retreatTimer -= dt;

    // 1. Per-frame aimed shotgun charge handling.
    _updateShotgunCharge(dt, d);

    // 2. Per-frame high-skill reflexes (Smart/Ruthless): projectile dodge,
    //    unavoidable-projectile parry, and defensive core-save parry.
    _dodgeActive = false;
    if (d >= 0.75 && !entity.isImmune) {
      _handleProjectileReflexes(d, projectiles);
      _handleCoreSaveParry(allEntities);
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
      _thinkTimer = _nextThinkInterval(d);
      _think(thinkDt, d, allEntities, looseOrbs, zone);
    }

    // Priority blend: active dodge > post-parry spacing reset > think intent.
    double sx;
    double sy;
    if (_dodgeActive) {
      sx = _dodgeX;
      sy = _dodgeY;
    } else if (_retreatTimer > 0) {
      sx = _retreatDirX;
      sy = _retreatDirY;
    } else {
      sx = _moveX;
      sy = _moveY;
    }

    // Keep retreats & dodges from blindly walking into an active Danger Zone.
    if ((_dodgeActive || _retreatTimer > 0) &&
        zone.isActive &&
        zone.isOutsideWithMargin(entity.position.x, entity.position.y, 75.0)) {
      final double toCX = GameConfig.arenaCenterX - entity.position.x;
      final double toCY = GameConfig.arenaCenterY - entity.position.y;
      final double cDistSq = toCX * toCX + toCY * toCY;
      if (cDistSq > 1.0) {
        final double inv = 1.0 / math.sqrt(cDistSq);
        sx += toCX * inv * 0.9;
        sy += toCY * inv * 0.9;
      }
    }

    // Blend a gentle wall-avoidance vector every frame so bots never pin on walls.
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

  void _updateShotgunCharge(double dt, double d) {
    if (!entity.isChargingShotgun) {
      _shotgunTarget = null;
      _shotgunChargeElapsed = 0.0;
      return;
    }

    _shotgunChargeElapsed += dt;
    if (entity.orbCount == 0) {
      entity.setShotgunCharging(false);
      _shotgunCooldown = _nextShotgunCooldown(d);
      _shotgunTarget = null;
      _shotgunChargeElapsed = 0.0;
      return;
    }

    // Smart/Ruthless: orb-spoke aim release (min 0.18s charge, max 0.65s cap).
    if (d >= 0.75) {
      final target = _shotgunTarget;
      bool releaseNow = _shotgunChargeElapsed >= 0.65;
      if (!releaseNow &&
          _shotgunChargeElapsed >= 0.18 &&
          target != null &&
          target.isAlive) {
        final double ex = entity.position.x;
        final double ey = entity.position.y;
        _predictIntercept(target, ex, ey, _leadTime(d));
        final double aimAngle = math.atan2(_interceptY - ey, _interceptX - ex);
        final orbs = entity.orbitingOrbs;
        for (int i = 0; i < orbs.length; i++) {
          final orb = orbs[i];
          final double spokeAngle = math.atan2(orb.worldY - ey, orb.worldX - ex);
          if (_wrapAngle(spokeAngle - aimAngle).abs() <= 0.22) {
            releaseNow = true;
            break;
          }
        }
      }
      if (releaseNow) {
        entity.setShotgunCharging(false);
        _shotgunCooldown = _nextShotgunCooldown(d);
        _shotgunTarget = null;
        _shotgunChargeElapsed = 0.0;
      }
      return;
    }

    // Chill / Easy / Normal: timer-based release.
    _shotgunChargeTimer -= dt;
    if (_shotgunChargeTimer <= 0 || _shotgunChargeElapsed >= 0.65) {
      entity.setShotgunCharging(false);
      _shotgunCooldown = _nextShotgunCooldown(d);
      _shotgunTarget = null;
      _shotgunChargeElapsed = 0.0;
    }
  }

  void _handleProjectileReflexes(
    double d,
    List<ShotgunProjectile> projectiles,
  ) {
    final double ex = entity.position.x;
    final double ey = entity.position.y;
    const double scanRangeSq = 280.0 * 280.0;
    const double parryRangeSq = 140.0 * 140.0;

    ShotgunProjectile? bestProj;
    double bestDistSq = scanRangeSq;
    double bestPerpSigned = 0.0;

    for (int i = 0; i < projectiles.length; i++) {
      final proj = projectiles[i];
      if (!proj.isActive ||
          proj.ownerId == entity.id ||
          proj.polarity == entity.polarity) {
        continue;
      }
      if (entity.team != null && proj.ownerTeam == entity.team) {
        continue;
      }
      final double toX = ex - proj.position.x;
      final double toY = ey - proj.position.y;
      final double dSq = toX * toX + toY * toY;
      if (dSq > bestDistSq) continue;

      // Ignore projectiles that have already passed behind the bot.
      final double forward = toX * proj.dirX + toY * proj.dirY;
      if (forward <= 0.0) continue;

      final double perpSigned = toX * (-proj.dirY) + toY * proj.dirX;
      final double hitCorridor = entity.radius + proj.radius + 28.0;
      if (perpSigned.abs() > hitCorridor) continue;

      bestDistSq = dSq;
      bestProj = proj;
      bestPerpSigned = perpSigned;
    }

    if (bestProj == null) return;

    // Ruthless: polarity-parry unavoidable lethal projectiles within 140 units
    // so they harmlessly bounce instead of scoring a KO.
    if (d >= 0.95 &&
        bestDistSq <= parryRangeSq &&
        entity.flipCooldownRemaining <= 0.0) {
      entity.tryFlipPolarity();
      return;
    }

    // Smart / Ruthless: dodge perpendicularly away from the projectile line.
    final double sign = bestPerpSigned >= 0.0 ? 1.0 : -1.0;
    _dodgeX = -bestProj.dirY * sign;
    _dodgeY = bestProj.dirX * sign;
    _dodgeActive = true;
  }

  void _handleCoreSaveParry(List<OrbEntity> allEntities) {
    if (entity.flipCooldownRemaining > 0.0) return;

    final double ex = entity.position.x;
    final double ey = entity.position.y;
    for (int i = 0; i < allEntities.length; i++) {
      final other = allEntities[i];
      if (identical(other, entity) ||
          !other.isAlive ||
          other.isImmune ||
          other.orbCount == 0 ||
          entity.isTeammateOf(other) ||
          other.polarity == entity.polarity) {
        continue;
      }

      // Trigger only when outnumbered in orbs or critically exposed (<= 2 orbs).
      if (entity.orbCount > 2 && other.orbCount <= entity.orbCount) {
        continue;
      }

      final double dangerR = other.currentOrbitRadius + entity.radius + 32.0;
      final double dx = ex - other.position.x;
      final double dy = ey - other.position.y;
      final double dSq = dx * dx + dy * dy;
      if (dSq >= dangerR * dangerR) continue;

      if (entity.tryFlipPolarity()) {
        _stealsSinceFlip = 0;
        _hunterSameColorTimer = 0.0;
        if (dSq > 1.0) {
          final double inv = 1.0 / math.sqrt(dSq);
          _retreatDirX = dx * inv;
          _retreatDirY = dy * inv;
        } else {
          _retreatDirX = math.cos(_wanderAngle);
          _retreatDirY = math.sin(_wanderAngle);
        }
        _retreatTimer = 0.50;
        return;
      }
    }
  }

  bool _shouldStartShotgun(OrbEntity target, double distSq, double d) {
    if (entity.isChargingShotgun || _shotgunCooldown > 0.0) return false;
    if (target.polarity == entity.polarity) return false;
    if (d >= 0.5 && target.isImmune) return false;
    if (distSq < 150.0 * 150.0 || distSq > 360.0 * 360.0) return false;
    if (entity.orbCount < 3) return false;

    final bool targetVulnerable =
        target.orbCount <= 3 || target.isChargingShotgun;
    final bool wellArmored =
        entity.orbCount >= (archetype == BotArchetype.boss ? 9 : 7);
    return targetVulnerable || wellArmored;
  }

  void _startShotgunAt(OrbEntity target, double d) {
    entity.setShotgunCharging(true);
    _shotgunTarget = target;
    _shotgunChargeElapsed = 0.0;
    if (d < 0.75) {
      _shotgunChargeTimer = 0.36 + _rng.nextDouble() * 0.24;
    }
  }

  void _think(
    double thinkDt,
    double d,
    List<OrbEntity> allEntities,
    List<LooseOrb> looseOrbs,
    DangerZone zone,
  ) {
    final double ex = entity.position.x;
    final double ey = entity.position.y;
    final double zoneMargin = _lerp(35.0, 110.0, d);

    // 1. Highest priority: stay inside the shrinking safe zone (sqrt-free).
    if (zone.isActive && zone.isOutsideWithMargin(ex, ey, zoneMargin)) {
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

    // 2. Immediate punish on exposed cores (<= 1 orb or charging shotgun)
    //    for all archetypes at Normal+ difficulty when we hold >= 1 orb.
    if (d >= 0.5 && entity.orbCount >= 1) {
      OrbEntity? exposed;
      double exposedDistSq = 360.0 * 360.0;
      for (int i = 0; i < allEntities.length; i++) {
        final other = allEntities[i];
        if (identical(other, entity) ||
            !other.isAlive ||
            other.isImmune ||
            entity.isTeammateOf(other)) {
          continue;
        }
        if (other.orbCount > 1 && !other.isChargingShotgun) continue;
        final double dx = other.position.x - ex;
        final double dy = other.position.y - ey;
        final double dSq = dx * dx + dy * dy;
        if (dSq < exposedDistSq) {
          exposedDistSq = dSq;
          exposed = other;
        }
      }
      if (exposed != null) {
        if (exposed.polarity == entity.polarity &&
            entity.flipCooldownRemaining <= 0.0) {
          entity.tryFlipPolarity();
        }
        if (_shouldStartShotgun(exposed, exposedDistSq, d)) {
          _startShotgunAt(exposed, d);
        }
        _steerIntercept(exposed, ex, ey, d);
        return;
      }
    }

    // 3. Dynamic Scavenger promotion on Smart (8+ orbs) / Ruthless (6+ orbs).
    if (archetype == BotArchetype.scavenger) {
      final bool promoted =
          (d >= 0.95 && entity.orbCount >= 6) ||
          (d >= 0.75 && entity.orbCount >= 8);
      if (promoted) {
        _thinkHunter(thinkDt, ex, ey, d, allEntities, looseOrbs, zone);
        return;
      }
      _thinkScavenger(ex, ey, d, allEntities, looseOrbs, zone);
      return;
    }

    switch (archetype) {
      case BotArchetype.hunter:
        _thinkHunter(thinkDt, ex, ey, d, allEntities, looseOrbs, zone);
      case BotArchetype.boss:
        _thinkBoss(ex, ey, d, allEntities, looseOrbs, zone);
      case BotArchetype.scavenger:
        break;
    }
  }

  void _thinkScavenger(
    double ex,
    double ey,
    double d,
    List<OrbEntity> allEntities,
    List<LooseOrb> looseOrbs,
    DangerZone zone,
  ) {
    // Flee any rival with a larger ring within scaled threat radius.
    final double fleeDist = _lerp(190.0, 340.0, d);
    OrbEntity? threat;
    double threatDistSq = fleeDist * fleeDist;
    for (int i = 0; i < allEntities.length; i++) {
      final other = allEntities[i];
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
      final double dist = math.sqrt(dx * dx + dy * dy);
      if (dist > 1.0) {
        _moveX = dx / dist;
        _moveY = dy / dist;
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

    // Throttle non-urgent 70-orb cluster scanning proportionally to difficulty.
    final cached = _cachedTargetOrb;
    final bool cacheValid =
        cached != null && !cached.isCollected && !cached.isRemoved;
    if (_orbScanTimer <= 0 || !cacheValid) {
      _orbScanTimer = _nextOrbScanInterval(d);
      _scanScavengerOrbCluster(ex, ey, looseOrbs, zone);
    }

    final double scavengerFlipCd = _lerp(2.4, 0.6, d);
    final targetOrb = _cachedTargetOrb;
    if (targetOrb != null && !targetOrb.isCollected && !targetOrb.isRemoved) {
      if (_cachedTargetFlipNeeded && _scavengerFlipCooldown <= 0) {
        if (entity.tryFlipPolarity()) {
          _scavengerFlipCooldown = scavengerFlipCd;
          _cachedTargetFlipNeeded = false;
        }
      } else if (targetOrb.polarity != entity.polarity &&
          _scavengerFlipCooldown <= 0) {
        entity.tryFlipPolarity();
        _scavengerFlipCooldown = scavengerFlipCd;
      }
      _steerToward(targetOrb.position.x, targetOrb.position.y, ex, ey, d);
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

    for (int i = 0; i < looseOrbs.length; i++) {
      final orb = looseOrbs[i];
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
    double d,
    List<OrbEntity> allEntities,
    List<LooseOrb> looseOrbs,
    DangerZone zone,
  ) {
    final bool smartOrHigher = d >= 0.75;
    final bool ruthless = d >= 0.95;

    // Only retreat when critically low (<= 2 orbs) against a heavily armed
    // opposite-color enemy; otherwise quickly farm nearby loose orbs.
    if (entity.orbCount <= 2) {
      _stealsSinceFlip = 0;
      _hunterSameColorTimer = 0.0;
      OrbEntity? bigThreat;
      double threatDistSq = 300.0 * 300.0;
      for (int i = 0; i < allEntities.length; i++) {
        final other = allEntities[i];
        if (identical(other, entity) ||
            !other.isAlive ||
            other.isImmune ||
            entity.isTeammateOf(other)) {
          continue;
        }
        if (other.polarity == entity.polarity ||
            other.orbCount < entity.orbCount + 3) {
          continue;
        }
        final double dx = other.position.x - ex;
        final double dy = other.position.y - ey;
        final double dSq = dx * dx + dy * dy;
        if (dSq < threatDistSq) {
          threatDistSq = dSq;
          bigThreat = other;
        }
      }
      if (bigThreat != null) {
        final double dx = ex - bigThreat.position.x;
        final double dy = ey - bigThreat.position.y;
        final double dist = math.sqrt(dx * dx + dy * dy);
        if (dist > 1.0) {
          _moveX = dx / dist;
          _moveY = dy / dist;
          return;
        }
      }
      _farmNearestOrb(ex, ey, d, looseOrbs, zone, allowFlip: true);
      return;
    }

    // Pick best target within 680 units on Smart/Ruthless (620 on lower tiers).
    // Do NOT flee from rivals holding 5+ more orbs on Smart/Ruthless—engage
    // to steal orbs and pressure the whole lobby.
    final double maxRange = smartOrHigher ? 680.0 : 620.0;
    final double maxRangeSq = maxRange * maxRange;
    OrbEntity? target;
    double bestTargetDistSq = double.infinity;
    double bestScore = double.infinity;
    for (int i = 0; i < allEntities.length; i++) {
      final other = allEntities[i];
      if (identical(other, entity) ||
          !other.isAlive ||
          entity.isTeammateOf(other)) {
        continue;
      }
      if (smartOrHigher && other.isImmune) {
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
        // Smart/Ruthless stay aggressive toward bigger targets too.
        score += (other.orbCount - entity.orbCount) * (smartOrHigher ? 20.0 : 45.0);
      }
      if (other.isBoss && entity.orbCount < 9) {
        score += smartOrHigher ? 120.0 : 320.0;
      }
      if (score < bestScore) {
        bestScore = score;
        bestTargetDistSq = distSq;
        target = other;
      }
    }

    if (target == null) {
      _hunterSameColorTimer = 0.0;
      _farmNearestOrb(ex, ey, d, looseOrbs, zone, allowFlip: true);
      return;
    }

    final double strikeRadius = entity.currentOrbitRadius + target.radius + 55.0;
    final bool inStrikeRange = bestTargetDistSq <= strikeRadius * strikeRadius;

    if (target.polarity == entity.polarity) {
      // Same color: sprint in to steal orbs, then snap-flip right on their core!
      final double engageRange = smartOrHigher ? 260.0 : 220.0;
      if (bestTargetDistSq < engageRange * engageRange) {
        _hunterSameColorTimer += thinkDt;
      }
      final double finishDelay = _hunterFinishDelay(d);
      final bool ambushReady =
          ruthless &&
          inStrikeRange &&
          (target.orbCount <= entity.orbCount ||
              target.orbCount <= 1 ||
              target.isChargingShotgun);
      final bool stealComboReady =
          _stealsSinceFlip >= 1 &&
          (!smartOrHigher ||
              target.orbCount <= entity.orbCount + 2 ||
              inStrikeRange);
      final bool timerReady =
          _hunterSameColorTimer >= finishDelay &&
          target.orbCount <= entity.orbCount + (smartOrHigher ? 2 : 0);

      if ((ambushReady || stealComboReady || timerReady) &&
          entity.flipCooldownRemaining <= 0.0) {
        entity.tryFlipPolarity();
        _stealsSinceFlip = 0;
        _hunterSameColorTimer = 0.0;
      }
      _steerIntercept(target, ex, ey, d);
      return;
    }

    // Opposite color: against a larger rival on Smart/Ruthless, match polarity
    // when closing in so we safely steal orbs instead of suiciding!
    _hunterSameColorTimer = 0.0;
    if (smartOrHigher &&
        target.orbCount > entity.orbCount &&
        inStrikeRange &&
        entity.flipCooldownRemaining <= 0.0 &&
        !target.isChargingShotgun) {
      entity.tryFlipPolarity();
      _stealsSinceFlip = 0;
      _steerIntercept(target, ex, ey, d);
      return;
    }

    // High-value aimed Shotgun snipe check.
    if (_shouldStartShotgun(target, bestTargetDistSq, d)) {
      _startShotgunAt(target, d);
    }

    _steerIntercept(target, ex, ey, d);
  }

  void _thinkBoss(
    double ex,
    double ey,
    double d,
    List<OrbEntity> allEntities,
    List<LooseOrb> looseOrbs,
    DangerZone zone,
  ) {
    final bool smartOrHigher = d >= 0.75;
    OrbEntity? closest;
    double closestDistSq = (smartOrHigher ? 560.0 : 480.0) * (smartOrHigher ? 560.0 : 480.0);
    for (int i = 0; i < allEntities.length; i++) {
      final other = allEntities[i];
      if (identical(other, entity) ||
          !other.isAlive ||
          entity.isTeammateOf(other)) {
        continue;
      }
      if (smartOrHigher && other.isImmune) continue;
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
          _bossFlipCooldown =
              _lerp(4.4, 1.4, d) + _rng.nextDouble() * _lerp(1.6, 0.5, d);
        }
      }

      if (_shouldStartShotgun(closest, closestDistSq, d)) {
        _startShotgunAt(closest, d);
      }

      _steerIntercept(closest, ex, ey, d);
      return;
    }

    if (zone.isActive) {
      final double cx = ex - GameConfig.arenaCenterX;
      final double cy = ey - GameConfig.arenaCenterY;
      final double distFromCenterSq = cx * cx + cy * cy;
      final double safeCenterR = zone.currentRadius * 0.65;
      if (distFromCenterSq > 420.0 * 420.0 &&
          distFromCenterSq > safeCenterR * safeCenterR) {
        _steerToward(GameConfig.arenaCenterX, GameConfig.arenaCenterY, ex, ey, d);
        return;
      }
    }

    if (entity.orbCount < 14) {
      _farmNearestOrb(ex, ey, d, looseOrbs, zone, allowFlip: false);
      return;
    }

    _moveX = math.cos(_wanderAngle) * 0.65;
    _moveY = math.sin(_wanderAngle) * 0.65;
  }

  void _farmNearestOrb(
    double ex,
    double ey,
    double d,
    List<LooseOrb> looseOrbs,
    DangerZone zone, {
    required bool allowFlip,
  }) {
    final cached = _cachedTargetOrb;
    final bool cacheValid =
        cached != null && !cached.isCollected && !cached.isRemoved;
    if (_orbScanTimer <= 0 || !cacheValid) {
      _orbScanTimer = _nextOrbScanInterval(d);
      LooseOrb? bestMatch;
      double bestMatchDistSq = 560.0 * 560.0;
      LooseOrb? bestAny;
      double bestAnyDistSq = 400.0 * 400.0;

      for (int i = 0; i < looseOrbs.length; i++) {
        final orb = looseOrbs[i];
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
          _scavengerFlipCooldown = _lerp(2.2, 0.6, d);
          _cachedTargetFlipNeeded = false;
        }
      }
      _steerToward(target.position.x, target.position.y, ex, ey, d);
    } else {
      _moveX = math.cos(_wanderAngle) * 0.7;
      _moveY = math.sin(_wanderAngle) * 0.7;
    }
  }

  void _predictIntercept(
    OrbEntity target,
    double ex,
    double ey,
    double leadScale,
  ) {
    final double tx = target.position.x;
    final double ty = target.position.y;
    if (leadScale <= 0.0) {
      _interceptX = tx;
      _interceptY = ty;
      return;
    }
    final double dx = tx - ex;
    final double dy = ty - ey;
    final double dist = math.sqrt(dx * dx + dy * dy);
    final double effectiveLead = (dist / 420.0).clamp(0.0, 1.0) * leadScale;
    _interceptX = (tx + target.velocity.x * effectiveLead).clamp(
      100.0,
      GameConfig.arenaWidth - 100.0,
    );
    _interceptY = (ty + target.velocity.y * effectiveLead).clamp(
      100.0,
      GameConfig.arenaHeight - 100.0,
    );
  }

  void _steerIntercept(OrbEntity target, double ex, double ey, double d) {
    _predictIntercept(target, ex, ey, _leadTime(d));
    _steerToward(_interceptX, _interceptY, ex, ey, d);
  }

  void _steerToward(double tx, double ty, double ex, double ey, double d) {
    final double dx = tx - ex;
    final double dy = ty - ey;
    final double dist = math.sqrt(dx * dx + dy * dy);
    if (dist > 1.0) {
      double nx = dx / dist;
      double ny = dy / dist;
      final double maxNoise = _steeringNoiseRadius(d);
      if (maxNoise > 0.0) {
        final double jitter = (_rng.nextDouble() * 2.0 - 1.0) * maxNoise;
        final double c = math.cos(jitter);
        final double s = math.sin(jitter);
        final double rx = nx * c - ny * s;
        final double ry = nx * s + ny * c;
        nx = rx;
        ny = ry;
      }
      _moveX = nx;
      _moveY = ny;
    } else {
      _moveX = 0.0;
      _moveY = 0.0;
    }
  }
}
