import 'dart:ui';

/// Supported game modes in Orbit Clash.
enum GameMode {
  battleRoyale,
  survival,
  team5v5;

  /// Stable persistence key for storage.
  String get id => switch (this) {
    GameMode.battleRoyale => 'battle_royale',
    GameMode.survival => 'survival',
    GameMode.team5v5 => 'team_5v5',
  };

  /// Full display title.
  String get title => switch (this) {
    GameMode.battleRoyale => 'Battle Royale',
    GameMode.survival => 'Endless Survival',
    GameMode.team5v5 => '5v5 Team Clash',
  };

  /// Compact badge label for chips and HUD.
  String get shortLabel => switch (this) {
    GameMode.battleRoyale => 'BR',
    GameMode.survival => 'SURVIVAL',
    GameMode.team5v5 => '5v5',
  };

  /// Short one-line description for mode selection cards.
  String get tagline => switch (this) {
    GameMode.battleRoyale => '16 Competitors • 90s Shrinking Zone',
    GameMode.survival => 'Endless Waves • Boss Every 45s',
    GameMode.team5v5 => 'Gold vs Emerald • First to 25 KOs',
  };

  /// Mode accent color (distinct from Cyan/Magenta polarity where needed).
  Color get accentColor => switch (this) {
    GameMode.battleRoyale => const Color(0xFF00F0FF),
    GameMode.survival => const Color(0xFFFF00AA),
    GameMode.team5v5 => const Color(0xFFFFD54F),
  };

  /// Restores a [GameMode] from its stored [id], defaulting to Battle Royale.
  static GameMode fromId(String? id) {
    for (final mode in GameMode.values) {
      if (mode.id == id) return mode;
    }
    return GameMode.battleRoyale;
  }
}

/// Team affiliation used in team-based modes.
///
/// Colors are intentionally distinct from Polarity (Cyan `#00F0FF` /
/// Magenta `#FF00AA`) so team identity never conflicts with combat color.
enum TeamSide {
  gold,
  emerald;

  Color get color => this == TeamSide.gold
      ? const Color(0xFFFFD54F)
      : const Color(0xFF00E676);

  String get label => this == TeamSide.gold ? 'GOLD' : 'EMERALD';

  TeamSide get opposite =>
      this == TeamSide.gold ? TeamSide.emerald : TeamSide.gold;
}

/// Immutable rule set for a [GameMode].
class GameModeConfig {
  const GameModeConfig({
    required this.usesDangerZone,
    required this.hasCountdownTimer,
    required this.matchDuration,
    required this.allowRespawn,
    required this.respawnDelay,
    required this.isTeamMode,
    required this.targetTeamKos,
    required this.maxActiveBots,
  });

  final bool usesDangerZone;
  final bool hasCountdownTimer;
  final double matchDuration;
  final bool allowRespawn;
  final double respawnDelay;
  final bool isTeamMode;
  final int targetTeamKos;
  final int maxActiveBots;
}

const GameModeConfig _kBattleRoyaleConfig = GameModeConfig(
  usesDangerZone: true,
  hasCountdownTimer: true,
  matchDuration: 90.0,
  allowRespawn: false,
  respawnDelay: 0.0,
  isTeamMode: false,
  targetTeamKos: 0,
  maxActiveBots: 15,
);

const GameModeConfig _kSurvivalConfig = GameModeConfig(
  usesDangerZone: false,
  hasCountdownTimer: false,
  matchDuration: 0.0,
  allowRespawn: false,
  respawnDelay: 0.0,
  isTeamMode: false,
  targetTeamKos: 0,
  maxActiveBots: 12,
);

const GameModeConfig _kTeam5v5Config = GameModeConfig(
  usesDangerZone: false,
  hasCountdownTimer: true,
  matchDuration: 90.0,
  allowRespawn: true,
  respawnDelay: 3.0,
  isTeamMode: true,
  targetTeamKos: 25,
  maxActiveBots: 9,
);

/// Returns the static [GameModeConfig] for [mode].
GameModeConfig gameModeConfig(GameMode mode) => switch (mode) {
  GameMode.battleRoyale => _kBattleRoyaleConfig,
  GameMode.survival => _kSurvivalConfig,
  GameMode.team5v5 => _kTeam5v5Config,
};
