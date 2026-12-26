import 'dart:ui';

/// The two opposing polarities in Orbit Clash.
enum Polarity {
  cyan,
  magenta;

  Polarity get opposite =>
      this == Polarity.cyan ? Polarity.magenta : Polarity.cyan;

  Color get color =>
      this == Polarity.cyan ? GameConfig.neonCyan : GameConfig.neonMagenta;

  Color get glowColor => this == Polarity.cyan
      ? GameConfig.neonCyanGlow
      : GameConfig.neonMagentaGlow;

  Color get coreDarkColor =>
      this == Polarity.cyan ? GameConfig.cyanCoreDark : GameConfig.magentaCoreDark;

  String get label => this == Polarity.cyan ? 'CYAN' : 'MAGENTA';
}

/// Central constants and tuning knobs for Orbit Clash.
abstract final class GameConfig {
  // Arena dimensions (world units)
  static const double arenaWidth = 2400.0;
  static const double arenaHeight = 2400.0;
  static const double arenaCenterX = arenaWidth / 2;
  static const double arenaCenterY = arenaHeight / 2;
  static const double arenaBorderPadding = 12.0;

  // Color palette
  static const Color backgroundColor = Color(0xFF0B0E1A);
  static const Color voidColor = Color(0xFF060811);
  static const Color hexLineColor = Color(0xFF1A2340);
  static const Color hexHighlightColor = Color(0xFF233058);

  static const Color neonCyan = Color(0xFF00F0FF);
  static const Color neonCyanGlow = Color(0x6600F0FF);
  static const Color cyanCoreDark = Color(0xFF004B59);

  static const Color neonMagenta = Color(0xFFFF00AA);
  static const Color neonMagentaGlow = Color(0x66FF00AA);
  static const Color magentaCoreDark = Color(0xFF5A003E);

  static const Color borderGlowPrimary = Color(0xFF00F0FF);
  static const Color borderGlowSecondary = Color(0xFFFF00AA);

  // Hex grid geometry
  static const double hexRadius = 64.0;
  static const double hexStrokeWidth = 1.25;

  // Player core
  static const double playerRadius = 34.0;
  static const double baseMoveSpeed = 360.0;
  static const double moveAcceleration = 11.0;
  static const double moveDeceleration = 8.5;
  static const double shotgunMoveSpeedFactor = 0.65; // -35% speed while holding

  // Orbital ring
  static const int playerStartingOrbs = 5;
  static const int dummyStartingOrbs = 6;
  static const int maxOrbitOrbs = 24;
  static const double baseOrbitRadius = 66.0;
  static const double orbitOrbRadius = 9.5;
  static const double orbitAngularSpeed = 2.6;
  static const double shotgunOrbitMultiplier = 2.0;
  static const double orbitLerpSpeed = 10.0;
  static const double shotgunOrbitSpeedMultiplier = 1.65;

  // Loose floor orbs
  static const int maxLooseOrbs = 70;
  static const double looseOrbRadius = 8.5;
  static const double looseOrbSpawnMargin = 95.0;
  static const double looseOrbReplenishInterval = 0.7;
  static const double looseOrbFriction = 3.2;
  static const double orbMagnetRadius = 155.0;
  static const double orbMagnetSpeed = 520.0;
  static const double orbCollectRadius = 48.0;
  static const double orbNudgeRadius = 60.0;
  static const double orbNudgeForce = 180.0;

  // Shotgun projectiles
  static const double shotgunProjectileRadius = 10.0;
  static const double shotgunProjectileSpeed = 880.0;
  static const double shotgunMaxDistance = 650.0;
  static const double shotgunFadeStartRatio = 0.70;
  static const int shotgunTrailLength = 9;
  static const double shotgunRecoilImpulse = 150.0;

  // Match loop & bots (Milestone 3)
  static const double matchDuration = 90.0;
  static const int scavengerBotCount = 7;
  static const int hunterBotCount = 5;
  static const int bossBotCount = 3;
  static const int totalCompetitors =
      1 + scavengerBotCount + hunterBotCount + bossBotCount;

  // Boss Giants & Crown buff
  static const double bossRadius = 46.0;
  static const int bossStartingOrbs = 10;
  static const double bossSpeedMultiplier = 0.84;
  static const double bossTurnAcceleration = 4.2;
  static const double bossTurnDeceleration = 3.8;
  static const int bossKnockoutLooseOrbCount = 14;
  static const double crownSpeedBonus = 1.15; // +15% speed

  // Shrinking circular Danger Zone
  static const double zoneStartRadius = 1200.0;
  static const double zoneEndRadius = 220.0;
  static const double zoneDamageInterval = 1.0;
  static const Color zoneTintColor = Color(0x47FF1844);
  static const Color zoneEdgeColor = Color(0xFFFF2E55);

  // Combat & match timing
  static const double stealCooldown = 0.35;
  static const double bounceCooldown = 0.22;
  static const double knockbackImpulse = 340.0;
  static const double matchEndDelay = 0.45;
  static const int knockoutLooseOrbCount = 8;
  static const double knockoutScatterMinSpeed = 170.0;
  static const double knockoutScatterMaxSpeed = 410.0;

  // Cooldowns & animation timings
  static const double flipCooldown = 0.6;
  static const double spawnImmunityDuration = 1.5;
  static const double flipFlashDuration = 0.22;
  static const double eyeLookLerpSpeed = 14.0;

  // Camera
  static const double targetVisibleWorldHeight = 760.0;
  static const double cameraFollowLerp = 7.5;
  static const double cameraMaxZoom = 1.25;
  static const double cameraMinZoom = 0.65;

  // Controls overlay
  static const double joystickZoneFraction = 0.65;
  static const double joystickMaxRadius = 60.0;
  static const double joystickKnobRadius = 24.0;
  static const double joystickDeadZone = 0.08;

  // Overlay IDs
  static const String mainMenuOverlayId = 'main_menu';
  static const String controlsOverlayId = 'controls';
  static const String matchHudOverlayId = 'match_hud';
  static const String pauseOverlayId = 'pause';
  static const String matchEndOverlayId = 'match_end';
  static const String reviveOverlayId = 'revive';
  static const String helpOverlayId = 'help';
  static const String settingsOverlayId = 'settings';
  static const String shopOverlayId = 'shop';
  static const String supportOverlayId = 'support';

  // Rewarded revive tuning (Milestone 5B)
  static const int reviveBrMaxRemaining = 5;
  static const int reviveSurvivalMinWave = 2;
  static const int reviveStartingOrbs = 6;
  static const double reviveImmunityDuration = 2.5;
  static const double reviveCountdownSeconds = 5.0;

  // Economy & progression (Milestone 4A)
  static const int coinsPerKo = 15;
  static const int maxUpgradeLevel = 4;
  static const int maxPlayerNameLength = 12;

  static const List<int> upgradeCosts = [100, 250, 500, 900];
  static const List<int> startingOrbsTiers = [5, 6, 7, 8, 9];
  static const List<double> spinSpeedTiers = [1.00, 1.08, 1.16, 1.24, 1.32];
  static const List<double> magnetRadiusTiers = [1.00, 1.12, 1.24, 1.36, 1.48];

  static int placementCoinReward(int rank) {
    if (rank == 1) return 100;
    if (rank <= 3) return 60;
    if (rank <= 5) return 35;
    return 15;
  }

  // Ambient menu background
  static const int menuAmbientOrbCount = 34;
}

/// Metadata for a procedural core skin rendered identically in-game and in UI.
class CoreSkinDef {
  const CoreSkinDef({
    required this.id,
    required this.name,
    required this.price,
    required this.tagline,
  });

  final String id;
  final String name;
  final int price;
  final String tagline;
}

/// All 6 procedural core skins in display order.
const List<CoreSkinDef> kCoreSkins = [
  CoreSkinDef(
    id: 'classic_neon',
    name: 'Classic Neon',
    price: 0,
    tagline: 'Clean core & ring',
  ),
  CoreSkinDef(
    id: 'cute_slime',
    name: 'Cute Slime',
    price: 150,
    tagline: 'Glossy & bouncy eyes',
  ),
  CoreSkinDef(
    id: 'cosmic_planet',
    name: 'Cosmic Planet',
    price: 300,
    tagline: 'Tilted orbital belt',
  ),
  CoreSkinDef(
    id: 'cyber_hex',
    name: 'Cyber Hex',
    price: 450,
    tagline: 'Circuit hexagon core',
  ),
  CoreSkinDef(
    id: 'ninja_star',
    name: 'Ninja Star',
    price: 600,
    tagline: 'Spinning shuriken',
  ),
  CoreSkinDef(
    id: 'lava_core',
    name: 'Lava Core',
    price: 800,
    tagline: 'Cracked obsidian rim',
  ),
];

/// Returns the [CoreSkinDef] matching [skinId], falling back to Classic Neon.
CoreSkinDef coreSkinById(String skinId) {
  for (final skin in kCoreSkins) {
    if (skin.id == skinId) return skin;
  }
  return kCoreSkins.first;
}

/// Metadata for a discrete bot AI difficulty tier (`0..4`).
class BotDifficultyDef {
  const BotDifficultyDef({
    required this.level,
    required this.label,
    required this.description,
    required this.color,
  });

  final int level;
  final String label;
  final String description;
  final Color color;
}

/// All 5 discrete bot difficulty tiers (index `0..4`, default `2` / Normal).
const List<BotDifficultyDef> kBotDifficulties = [
  BotDifficultyDef(
    level: 0,
    label: 'CHILL',
    description: 'Relaxed bots, slow reactions',
    color: Color(0xFF4FC3F7),
  ),
  BotDifficultyDef(
    level: 1,
    label: 'EASY',
    description: 'Light pressure, occasional flips',
    color: Color(0xFF00E676),
  ),
  BotDifficultyDef(
    level: 2,
    label: 'NORMAL',
    description: 'Balanced tactical arena bots',
    color: Color(0xFF00F0FF),
  ),
  BotDifficultyDef(
    level: 3,
    label: 'SMART',
    description: 'Fast flips, sharp shotgun timing',
    color: Color(0xFFFFD54F),
  ),
  BotDifficultyDef(
    level: 4,
    label: 'RUTHLESS',
    description: 'Relentless hunters, near-instant reactions',
    color: Color(0xFFFF00AA),
  ),
];

/// Default bot difficulty tier index (`2` = Normal).
const int kDefaultBotDifficulty = 2;

/// Returns the [BotDifficultyDef] for [level], clamped to `0..4`.
BotDifficultyDef botDifficultyByLevel(int level) {
  return kBotDifficulties[level.clamp(0, kBotDifficulties.length - 1)];
}
