import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flame/components.dart';
import 'package:flame/game.dart';
import 'package:flutter/foundation.dart';

import 'components/arena_background.dart';
import 'components/bot_controller.dart';
import 'components/danger_zone.dart';
import 'components/loose_orb.dart';
import 'components/orb_entity.dart';
import 'components/particle_effects.dart';
import 'components/shotgun_projectile.dart';
import 'config.dart';
import 'game_mode.dart';
import 'services/ad_service.dart';
import 'services/audio_service.dart';
import 'services/cloud_sync_service.dart';
import 'services/haptic_service.dart';
import 'services/storage_service.dart';
import 'services/support_service.dart';

/// Top-level app/game state machine (matches AGENTS.md spec).
enum GameState { menu, playing, paused, results }

/// Internal sub-phase used during active match ending delay or revive offer.
enum MatchPhase { playing, revivePrompt, ending, finished }

class _ReviveSnapshot {
  const _ReviveSnapshot({
    required this.finalRank,
    required this.peakScore,
    required this.knockouts,
    required this.timeSurvived,
    this.waveReached,
  });

  final int finalRank;
  final int peakScore;
  final int knockouts;
  final double timeSurvived;
  final int? waveReached;
}

/// Snapshot of a single row in the Top-5 live leaderboard.
class LeaderboardEntry {
  const LeaderboardEntry({
    required this.name,
    required this.score,
    required this.orbCount,
    required this.knockouts,
    required this.polarity,
    required this.isPlayer,
    required this.hasCrown,
    this.team,
  });

  final String name;
  final int score;
  final int orbCount;
  final int knockouts;
  final Polarity polarity;
  final bool isPlayer;
  final bool hasCrown;
  final TeamSide? team;
}

/// Kill feed toast notification shown at bottom-center.
class KillFeedMessage {
  const KillFeedMessage({
    required this.id,
    required this.text,
    required this.accentColor,
    this.isCrownEvent = false,
  });

  final int id;
  final String text;
  final Color accentColor;
  final bool isCrownEvent;
}

/// Immutable final summary snapshot captured when a match ends.
class MatchResult {
  const MatchResult({
    required this.isVictory,
    required this.wonByLastStanding,
    required this.timerExpired,
    required this.finalRank,
    required this.peakScore,
    required this.highScore,
    required this.isNewHighScore,
    required this.bestRank,
    required this.isNewBestRank,
    required this.knockouts,
    required this.timeSurvived,
    required this.placementCoins,
    required this.koCoins,
    required this.totalCoinsEarned,
    this.mode = GameMode.battleRoyale,
    this.waveReached,
    this.teamGoldKos,
    this.teamEmeraldKos,
  });

  final bool isVictory;
  final bool wonByLastStanding;
  final bool timerExpired;
  final int finalRank;
  final int peakScore;
  final int highScore;
  final bool isNewHighScore;
  final int bestRank;
  final bool isNewBestRank;
  final int knockouts;
  final double timeSurvived;
  final int placementCoins;
  final int koCoins;
  final int totalCoinsEarned;
  final GameMode mode;
  final int? waveReached;
  final int? teamGoldKos;
  final int? teamEmeraldKos;
}

/// Main Flame game coordinating the menu backdrop, 16-player (1 player + 15
/// bots) arena, shrinking danger zone, 90-second match loop, leaderboard,
/// persistence, and HUD overlays.
class OrbitClashGame extends FlameGame {
  OrbitClashGame({
    required this.storage,
    required this.audio,
    required this.haptics,
    this.cloudSync,
    this.adService,
    this.supportService,
  }) : _activeMode = storage.selectedMode,
       activeModeNotifier = ValueNotifier<GameMode>(storage.selectedMode),
       super(
         world: World(),
         camera: CameraComponent(),
       ) {
    storage.addListener(_onStorageChanged);
  }

  final StorageService storage;
  final AudioService audio;
  final HapticService haptics;
  final CloudSyncService? cloudSync;
  final AdService? adService;
  final SupportService? supportService;
  final math.Random _rng = math.Random();

  GameMode _activeMode;
  GameMode get activeMode => _activeMode;

  DangerZone? _dangerZone;
  OrbEntity? _player;
  OrbEntity? get player => _player;

  final List<OrbEntity> _entities = [];
  final List<OrbEntity> _aliveScratch = [];
  final List<OrbEntity> _pendingBotRemovals = [];
  final List<BotController> _botControllers = [];
  final List<LooseOrb> _looseOrbs = [];
  final List<ShotgunProjectile> _projectiles = [];

  List<String> _botNamePool = const [];
  List<String> _bossNamePool = const [];
  int _botNameCursor = 0;
  int _bossNameCursor = 0;

  GameState _gameState = GameState.menu;
  GameState get gameState => _gameState;

  MatchPhase _phase = MatchPhase.finished;
  double _matchTimeRemaining = GameConfig.matchDuration;
  double _matchEndDelayTimer = 0.0;
  MatchResult? _pendingResult;
  bool _reviveUsedThisMatch = false;
  bool _matchCompletedRecorded = false;
  _ReviveSnapshot? _reviveSnapshot;

  // Survival mode runtime state.
  double _survivalElapsed = 0.0;
  int _survivalWave = 1;
  double _survivalSpawnTimer = 0.0;
  double _survivalBossTimer = 0.0;
  int _lastReportedSurvivalSecond = 0;
  int _lastSurvivalBonusTick = 0;

  // 5v5 Team Clash runtime state.
  int _teamGoldKos = 0;
  int _teamEmeraldKos = 0;
  int _lastReportedRespawnTenths = 0;

  double _menuTime = 0.0;

  // Deterministic undo-before-super camera shake state so FollowBehavior
  // never drifts or cancels out the tremor.
  double _shakeAmplitude = 0.0;
  double _shakeDuration = 0.0;
  double _shakeRemaining = 0.0;
  double _appliedShakeX = 0.0;
  double _appliedShakeY = 0.0;
  double _shakeTime = 0.0;

  double _replenishTimer = 0.0;
  double _leaderboardTimer = 0.0;
  double _killFeedTimer = 0.0;
  int _killFeedSeq = 0;
  int _lastReportedSeconds = GameConfig.matchDuration.ceil();
  double _lastReportedCooldown = 0.0;

  void _onStorageChanged() {
    if (!storage.screenShakeEnabled) {
      _clearCameraShake();
    }
    if (_gameState == GameState.menu && _activeMode != storage.selectedMode) {
      _activeMode = storage.selectedMode;
      activeModeNotifier.value = _activeMode;
    }
  }

  /// Updates the active mode and persists it to [StorageService].
  void selectMode(GameMode mode) {
    if (_activeMode == mode && storage.selectedMode == mode) return;
    playUiTap();
    _activeMode = mode;
    activeModeNotifier.value = mode;
    unawaited(storage.setSelectedMode(mode));
  }

  /// Subtle click sound + crisp light tick haptic for menu & modal buttons.
  void playUiTap() {
    audio.playUiTap();
    haptics.uiTap();
  }

  void _triggerCameraShake({
    required double amplitude,
    required double duration,
  }) {
    if (!storage.screenShakeEnabled || duration <= 0.0 || amplitude <= 0.0) {
      return;
    }
    final double currentIntensity = _shakeDuration > 0.0 && _shakeRemaining > 0.0
        ? _shakeAmplitude *
              ((_shakeRemaining / _shakeDuration) *
                  (_shakeRemaining / _shakeDuration))
        : 0.0;
    if (amplitude >= currentIntensity) {
      _shakeAmplitude = amplitude;
      _shakeDuration = duration;
      _shakeRemaining = duration;
    }
  }

  void _removeAppliedShake() {
    if (_appliedShakeX != 0.0 || _appliedShakeY != 0.0) {
      camera.viewfinder.position.x -= _appliedShakeX;
      camera.viewfinder.position.y -= _appliedShakeY;
      _appliedShakeX = 0.0;
      _appliedShakeY = 0.0;
    }
  }

  void _clearCameraShake() {
    _removeAppliedShake();
    _shakeAmplitude = 0.0;
    _shakeDuration = 0.0;
    _shakeRemaining = 0.0;
  }

  void _applyCameraShake(double dt) {
    if (!storage.screenShakeEnabled) {
      _clearCameraShake();
      return;
    }
    if (_shakeRemaining <= 0.0 || _shakeDuration <= 0.0) {
      _shakeAmplitude = 0.0;
      _shakeDuration = 0.0;
      _shakeRemaining = 0.0;
      return;
    }

    _shakeRemaining = math.max(0.0, _shakeRemaining - dt);
    if (_shakeRemaining <= 0.0) {
      _shakeAmplitude = 0.0;
      _shakeDuration = 0.0;
      return;
    }

    _shakeTime += dt;
    final double progress = _shakeRemaining / _shakeDuration;
    final double intensity = _shakeAmplitude * progress * progress;

    // High-frequency mixed sine + jitter so every frame reads clearly on mobile.
    final double dirX =
        math.sin(_shakeTime * 79.0) * 0.65 + (_rng.nextDouble() * 2.0 - 1.0) * 0.35;
    final double dirY =
        math.cos(_shakeTime * 93.0) * 0.65 + (_rng.nextDouble() * 2.0 - 1.0) * 0.35;
    _appliedShakeX = dirX * intensity;
    _appliedShakeY = dirY * intensity;

    camera.viewfinder.position.x += _appliedShakeX;
    camera.viewfinder.position.y += _appliedShakeY;
  }

  bool _isNearPlayer(double x, double y, {double maxDist = 560.0}) {
    final p = _player;
    final double refX = p != null ? p.position.x : camera.viewfinder.position.x;
    final double refY = p != null ? p.position.y : camera.viewfinder.position.y;
    final double dx = x - refX;
    final double dy = y - refY;
    return (dx * dx + dy * dy) <= maxDist * maxDist;
  }

  // All-time high score sourced directly from persistent storage.
  int get highScore => storage.highScore;

  // Reactive state notifiers.
  final ValueNotifier<GameMode> activeModeNotifier;
  final ValueNotifier<GameState> gameStateNotifier = ValueNotifier<GameState>(
    GameState.menu,
  );
  final ValueNotifier<int> shopTabNotifier = ValueNotifier<int>(0);
  final ValueNotifier<Polarity> polarityNotifier = ValueNotifier<Polarity>(
    Polarity.cyan,
  );
  final ValueNotifier<bool> shotgunHeldNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<int> orbCountNotifier = ValueNotifier<int>(
    GameConfig.playerStartingOrbs,
  );
  final ValueNotifier<int> playerScoreNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> playerKnockoutsNotifier = ValueNotifier<int>(0);
  final ValueNotifier<bool> hasCrownNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<double> flipCooldownProgressNotifier =
      ValueNotifier<double>(0.0);
  final ValueNotifier<double> matchTimeRemainingNotifier =
      ValueNotifier<double>(GameConfig.matchDuration);
  final ValueNotifier<int> aliveCountNotifier = ValueNotifier<int>(
    GameConfig.totalCompetitors,
  );
  final ValueNotifier<int> survivalWaveNotifier = ValueNotifier<int>(1);
  final ValueNotifier<double> survivalElapsedNotifier = ValueNotifier<double>(
    0.0,
  );
  final ValueNotifier<int> teamGoldKosNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> teamEmeraldKosNotifier = ValueNotifier<int>(0);
  final ValueNotifier<double> playerRespawnTimerNotifier =
      ValueNotifier<double>(0.0);
  final ValueNotifier<List<LeaderboardEntry>> leaderboardNotifier =
      ValueNotifier<List<LeaderboardEntry>>(const []);
  final ValueNotifier<KillFeedMessage?> killFeedNotifier =
      ValueNotifier<KillFeedMessage?>(null);
  final ValueNotifier<MatchResult?> matchResultNotifier =
      ValueNotifier<MatchResult?>(null);

  @override
  Color backgroundColor() => GameConfig.voidColor;

  @override
  Future<void> onLoad() async {
    await super.onLoad();

    final bg = ArenaBackground();
    final zone = DangerZone()..isActive = false;
    _dangerZone = zone;
    await world.add(bg);
    await world.add(zone);

    camera.viewfinder.anchor = Anchor.center;
    _updateCameraZoom(size);
    _enterMenuScene();
  }

  void _clearWorldObjects() {
    for (final e in _entities) {
      e.removeFromParent();
    }
    for (final orb in _looseOrbs) {
      orb.removeFromParent();
    }
    for (final proj in _projectiles) {
      proj.removeFromParent();
    }
    _entities.clear();
    _pendingBotRemovals.clear();
    _botControllers.clear();
    _looseOrbs.clear();
    _projectiles.clear();

    final toRemove = world.children
        .where((c) => c is RippleEffect || c is SparkBurst)
        .toList();
    for (final c in toRemove) {
      c.removeFromParent();
    }
  }

  void _enterMenuScene() {
    _clearWorldObjects();
    _player = null;
    _phase = MatchPhase.finished;
    _gameState = GameState.menu;
    _clearCameraShake();
    gameStateNotifier.value = GameState.menu;
    audio.playBgm(BgmTrack.menu);
    _dangerZone?.isActive = false;
    _dangerZone?.reset();
    _pendingResult = null;
    _reviveUsedThisMatch = false;
    _matchCompletedRecorded = false;
    _reviveSnapshot = null;
    killFeedNotifier.value = null;
    matchResultNotifier.value = null;
    shotgunHeldNotifier.value = false;
    playerRespawnTimerNotifier.value = 0.0;

    camera.stop();
    camera.viewfinder.position = Vector2(
      GameConfig.arenaCenterX,
      GameConfig.arenaCenterY,
    );

    // Spawn ambient drifting loose orbs around the central arena vista.
    for (int i = 0; i < GameConfig.menuAmbientOrbCount; i++) {
      final double angle = _rng.nextDouble() * math.pi * 2.0;
      final double dist = 70.0 + _rng.nextDouble() * 580.0;
      final double driftAngle = _rng.nextDouble() * math.pi * 2.0;
      final double driftSpeed = 16.0 + _rng.nextDouble() * 26.0;
      final orb = LooseOrb(
        startPosition: Vector2(
          GameConfig.arenaCenterX + math.cos(angle) * dist,
          GameConfig.arenaCenterY + math.sin(angle) * dist,
        ),
        polarity: i.isEven ? Polarity.cyan : Polarity.magenta,
        vx: math.cos(driftAngle) * driftSpeed,
        vy: math.sin(driftAngle) * driftSpeed,
        phase: _rng.nextDouble() * math.pi * 2.0,
      );
      _looseOrbs.add(orb);
      world.add(orb);
    }
  }

  String _randomBotSkin() {
    return kCoreSkins[_rng.nextInt(kCoreSkins.length)].id;
  }

  String _nextBotName() {
    if (_botNamePool.isEmpty) {
      _botNamePool = List<String>.from(kScavengerHunterNames)..shuffle(_rng);
      _botNameCursor = 0;
    }
    return _botNamePool[_botNameCursor++ % _botNamePool.length];
  }

  String _nextBossName() {
    if (_bossNamePool.isEmpty) {
      _bossNamePool = List<String>.from(kBossNames)..shuffle(_rng);
      _bossNameCursor = 0;
    }
    return _bossNamePool[_bossNameCursor++ % _bossNamePool.length];
  }

  void _setupMatchEntities() {
    final cfg = gameModeConfig(_activeMode);
    _phase = MatchPhase.playing;
    _matchTimeRemaining = cfg.matchDuration;
    _matchEndDelayTimer = 0.0;
    _pendingResult = null;
    _reviveUsedThisMatch = false;
    _matchCompletedRecorded = false;
    _reviveSnapshot = null;
    _replenishTimer = 0.0;
    _leaderboardTimer = 0.0;
    _killFeedTimer = 0.0;
    _lastReportedSeconds = cfg.hasCountdownTimer ? cfg.matchDuration.ceil() : 0;
    _lastReportedCooldown = 0.0;

    _survivalElapsed = 0.0;
    _survivalWave = 1;
    _survivalSpawnTimer = 0.0;
    _survivalBossTimer = 0.0;
    _lastReportedSurvivalSecond = 0;
    _lastSurvivalBonusTick = 0;

    _teamGoldKos = 0;
    _teamEmeraldKos = 0;
    _lastReportedRespawnTenths = 0;

    _botNamePool = List<String>.from(kScavengerHunterNames)..shuffle(_rng);
    _bossNamePool = List<String>.from(kBossNames)..shuffle(_rng);
    _botNameCursor = 0;
    _bossNameCursor = 0;

    final zone = _dangerZone;
    if (zone != null) {
      zone.isActive = cfg.usesDangerZone;
      zone.reset(duration: cfg.matchDuration);
    }

    late final OrbEntity newPlayer;
    switch (_activeMode) {
      case GameMode.battleRoyale:
        newPlayer = _setupBattleRoyaleEntities();
      case GameMode.survival:
        newPlayer = _setupSurvivalEntities();
      case GameMode.team5v5:
        newPlayer = _setupTeam5v5Entities();
    }

    // Spawn 70 loose orbs across the arena (50% Cyan, 50% Magenta).
    for (int i = 0; i < GameConfig.maxLooseOrbs; i++) {
      _spawnLooseOrbAtRandom(i.isEven ? Polarity.cyan : Polarity.magenta);
    }

    // Sync HUD notifiers immediately after assigning _player.
    polarityNotifier.value = newPlayer.polarity;
    shotgunHeldNotifier.value = false;
    orbCountNotifier.value = newPlayer.orbCount;
    playerScoreNotifier.value = newPlayer.score;
    playerKnockoutsNotifier.value = newPlayer.knockouts;
    hasCrownNotifier.value = newPlayer.hasCrown;
    flipCooldownProgressNotifier.value = 0.0;
    matchTimeRemainingNotifier.value = _matchTimeRemaining;
    aliveCountNotifier.value = _countAlive();
    survivalWaveNotifier.value = _survivalWave;
    survivalElapsedNotifier.value = _survivalElapsed;
    teamGoldKosNotifier.value = _teamGoldKos;
    teamEmeraldKosNotifier.value = _teamEmeraldKos;
    playerRespawnTimerNotifier.value = 0.0;
    killFeedNotifier.value = null;
    matchResultNotifier.value = null;
    _refreshLeaderboard();
  }

  OrbEntity _createPlayerEntity({
    required Vector2 startPosition,
    TeamSide? team,
  }) {
    late final OrbEntity newPlayer;
    newPlayer = OrbEntity(
      name: storage.playerName,
      startPosition: startPosition,
      initialPolarity: Polarity.cyan,
      team: team,
      initialOrbCount: storage.startingOrbs,
      skinId: storage.equippedSkin,
      spinSpeedMultiplier: storage.spinSpeedMultiplier,
      magnetRadiusMultiplier: storage.magnetRadiusMultiplier,
      immunityTimer: GameConfig.spawnImmunityDuration,
      onFireShotgun: _handleShotgunFire,
      onOrbCountChanged: (count) {
        if (identical(_player, newPlayer)) {
          orbCountNotifier.value = count;
        }
      },
    );
    _player = newPlayer;
    world.add(newPlayer);
    _entities.add(newPlayer);
    return newPlayer;
  }

  OrbEntity _spawnBotEntity({
    required Vector2 position,
    required BotArchetype archetype,
    Polarity? initialPolarity,
    TeamSide? team,
    bool hasCrown = false,
  }) {
    final bool isBoss = archetype == BotArchetype.boss;
    final bot = OrbEntity(
      name: isBoss ? _nextBossName() : _nextBotName(),
      startPosition: position,
      initialPolarity:
          initialPolarity ?? (_rng.nextBool() ? Polarity.cyan : Polarity.magenta),
      radius: isBoss ? GameConfig.bossRadius : GameConfig.playerRadius,
      isBot: true,
      isBoss: isBoss,
      hasCrown: hasCrown || isBoss,
      team: team,
      skinId: _randomBotSkin(),
      baseSpeedMultiplier: isBoss ? GameConfig.bossSpeedMultiplier : 1.0,
      turnAcceleration: isBoss
          ? GameConfig.bossTurnAcceleration
          : GameConfig.moveAcceleration,
      turnDeceleration: isBoss
          ? GameConfig.bossTurnDeceleration
          : GameConfig.moveDeceleration,
      initialOrbCount: isBoss
          ? GameConfig.bossStartingOrbs
          : GameConfig.playerStartingOrbs,
      immunityTimer: GameConfig.spawnImmunityDuration,
      onFireShotgun: _handleShotgunFire,
    );
    world.add(bot);
    _entities.add(bot);
    _botControllers.add(
      BotController(
        entity: bot,
        archetype: archetype,
        random: _rng,
        getDifficulty: () => storage.botDifficultyNormalized,
      ),
    );
    return bot;
  }

  OrbEntity _setupBattleRoyaleEntities() {
    // 1. Player spawns safely on a mid-ring inside the arena.
    final double playerAngle = _rng.nextDouble() * math.pi * 2.0;
    const double playerRingR = 660.0;
    final newPlayer = _createPlayerEntity(
      startPosition: Vector2(
        GameConfig.arenaCenterX + math.cos(playerAngle) * playerRingR,
        GameConfig.arenaCenterY + math.sin(playerAngle) * playerRingR,
      ),
    );

    // 2. Spawn 3 Boss Giants near the arena center with golden Crowns & 10 orbs.
    final double bossBaseAngle = _rng.nextDouble() * math.pi * 2.0;
    for (int i = 0; i < GameConfig.bossBotCount; i++) {
      final double a =
          bossBaseAngle + (math.pi * 2.0 * i) / GameConfig.bossBotCount;
      final double dist = 250.0 + _rng.nextDouble() * 140.0;
      _spawnBotEntity(
        position: Vector2(
          GameConfig.arenaCenterX + math.cos(a) * dist,
          GameConfig.arenaCenterY + math.sin(a) * dist,
        ),
        archetype: BotArchetype.boss,
        initialPolarity: i.isEven ? Polarity.magenta : Polarity.cyan,
        hasCrown: true,
      );
    }

    // 3. Spawn 7 Scavengers and 5 Hunters distributed around the arena.
    final int outerCount =
        GameConfig.scavengerBotCount + GameConfig.hunterBotCount;
    final List<BotArchetype> archetypes = [
      ...List.filled(GameConfig.scavengerBotCount, BotArchetype.scavenger),
      ...List.filled(GameConfig.hunterBotCount, BotArchetype.hunter),
    ]..shuffle(_rng);

    for (int i = 0; i < outerCount; i++) {
      // Offset away from player spawn angle so player isn't instantly ambushed.
      final double angle =
          playerAngle +
          (math.pi * 2.0 * (i + 0.5)) / outerCount +
          (_rng.nextDouble() - 0.5) * 0.22;
      final double ringDist = 520.0 + _rng.nextDouble() * 480.0;
      final double x = (GameConfig.arenaCenterX + math.cos(angle) * ringDist)
          .clamp(140.0, GameConfig.arenaWidth - 140.0);
      final double y = (GameConfig.arenaCenterY + math.sin(angle) * ringDist)
          .clamp(140.0, GameConfig.arenaHeight - 140.0);

      _spawnBotEntity(
        position: Vector2(x, y),
        archetype: archetypes[i],
      );
    }

    return newPlayer;
  }

  OrbEntity _setupSurvivalEntities() {
    // Player spawns at arena center; 6 initial bots (4 Scavengers, 2 Hunters)
    // spawn at safe distance (> 520 units from player).
    final newPlayer = _createPlayerEntity(
      startPosition: Vector2(GameConfig.arenaCenterX, GameConfig.arenaCenterY),
    );

    const List<BotArchetype> initialArchetypes = [
      BotArchetype.scavenger,
      BotArchetype.scavenger,
      BotArchetype.scavenger,
      BotArchetype.scavenger,
      BotArchetype.hunter,
      BotArchetype.hunter,
    ];
    for (int i = 0; i < initialArchetypes.length; i++) {
      final double baseAngle = (math.pi * 2.0 * i) / initialArchetypes.length;
      final double angle = baseAngle + (_rng.nextDouble() - 0.5) * 0.35;
      final double dist = 560.0 + _rng.nextDouble() * 340.0;
      final double x = (GameConfig.arenaCenterX + math.cos(angle) * dist)
          .clamp(140.0, GameConfig.arenaWidth - 140.0);
      final double y = (GameConfig.arenaCenterY + math.sin(angle) * dist)
          .clamp(140.0, GameConfig.arenaHeight - 140.0);
      _spawnBotEntity(
        position: Vector2(x, y),
        archetype: initialArchetypes[i],
      );
    }

    return newPlayer;
  }

  OrbEntity _setupTeam5v5Entities() {
    // Team Gold: Player + 2 Scavengers + 2 Hunters in bottom-left quadrant.
    final newPlayer = _createPlayerEntity(
      startPosition: _randomTeamSpawnPoint(TeamSide.gold),
      team: TeamSide.gold,
    );

    const List<BotArchetype> goldBots = [
      BotArchetype.scavenger,
      BotArchetype.scavenger,
      BotArchetype.hunter,
      BotArchetype.hunter,
    ];
    for (final archetype in goldBots) {
      _spawnBotEntity(
        position: _randomTeamSpawnPoint(TeamSide.gold),
        archetype: archetype,
        team: TeamSide.gold,
      );
    }

    // Team Emerald: 2 Scavengers + 3 Hunters in top-right quadrant.
    const List<BotArchetype> emeraldBots = [
      BotArchetype.scavenger,
      BotArchetype.scavenger,
      BotArchetype.hunter,
      BotArchetype.hunter,
      BotArchetype.hunter,
    ];
    for (final archetype in emeraldBots) {
      _spawnBotEntity(
        position: _randomTeamSpawnPoint(TeamSide.emerald),
        archetype: archetype,
        team: TeamSide.emerald,
      );
    }

    return newPlayer;
  }

  Vector2 _randomTeamSpawnPoint(TeamSide team) {
    final double minX = team == TeamSide.gold ? 320.0 : 1680.0;
    final double minY = team == TeamSide.gold ? 1680.0 : 320.0;
    const double span = 400.0;
    const double minSepSq = 105.0 * 105.0;

    Vector2 candidate = Vector2(
      minX + _rng.nextDouble() * span,
      minY + _rng.nextDouble() * span,
    );
    for (int attempt = 0; attempt < 10; attempt++) {
      final double x = minX + _rng.nextDouble() * span;
      final double y = minY + _rng.nextDouble() * span;
      bool clear = true;
      for (final e in _entities) {
        if (!e.isAlive) continue;
        final double dx = e.position.x - x;
        final double dy = e.position.y - y;
        if (dx * dx + dy * dy < minSepSq) {
          clear = false;
          break;
        }
      }
      candidate.setValues(x, y);
      if (clear) break;
    }
    return candidate;
  }

  Vector2 _pickSurvivalBotSpawn({double minDistFromPlayer = 550.0}) {
    final p = _player;
    final double px = p?.position.x ?? GameConfig.arenaCenterX;
    final double py = p?.position.y ?? GameConfig.arenaCenterY;
    final double minDistSq = minDistFromPlayer * minDistFromPlayer;

    for (int attempt = 0; attempt < 16; attempt++) {
      final double x = 140.0 + _rng.nextDouble() * (GameConfig.arenaWidth - 280.0);
      final double y =
          140.0 + _rng.nextDouble() * (GameConfig.arenaHeight - 280.0);
      final double dx = x - px;
      final double dy = y - py;
      if (dx * dx + dy * dy >= minDistSq) {
        return Vector2(x, y);
      }
    }

    // Fallback: spawn opposite the player relative to arena center.
    final double awayAngle = math.atan2(
      GameConfig.arenaCenterY - py,
      GameConfig.arenaCenterX - px,
    );
    final double jitter = awayAngle + (_rng.nextDouble() - 0.5) * 0.9;
    final double fx = (px + math.cos(jitter) * (minDistFromPlayer + 140.0))
        .clamp(140.0, GameConfig.arenaWidth - 140.0);
    final double fy = (py + math.sin(jitter) * (minDistFromPlayer + 140.0))
        .clamp(140.0, GameConfig.arenaHeight - 140.0);
    return Vector2(fx, fy);
  }

  BgmTrack _bgmTrackForMode(GameMode mode) => switch (mode) {
    GameMode.battleRoyale => BgmTrack.battleRoyale,
    GameMode.survival => BgmTrack.survival,
    GameMode.team5v5 => BgmTrack.team5v5,
  };

  /// Starts a fresh match from the menu, pause modal, or results screen.
  void startMatch() {
    playUiTap();
    resumeEngine();
    _clearWorldObjects();
    _clearCameraShake();

    _activeMode = storage.selectedMode;
    activeModeNotifier.value = _activeMode;
    audio.playBgm(_bgmTrackForMode(_activeMode));
    adService?.onMatchStarted();
    _setupMatchEntities();
    _gameState = GameState.playing;
    gameStateNotifier.value = GameState.playing;

    final currentPlayer = _player;
    camera.viewfinder.anchor = Anchor.center;
    if (currentPlayer != null) {
      camera.follow(currentPlayer, snap: true);
    }

    overlays.remove(GameConfig.mainMenuOverlayId);
    overlays.remove(GameConfig.pauseOverlayId);
    overlays.remove(GameConfig.matchEndOverlayId);
    overlays.remove(GameConfig.reviveOverlayId);
    overlays.remove(GameConfig.helpOverlayId);
    overlays.remove(GameConfig.settingsOverlayId);
    overlays.remove(GameConfig.shopOverlayId);
    overlays.remove(GameConfig.supportOverlayId);

    if (!overlays.isActive(GameConfig.controlsOverlayId)) {
      overlays.add(GameConfig.controlsOverlayId);
    }
    if (!overlays.isActive(GameConfig.matchHudOverlayId)) {
      overlays.add(GameConfig.matchHudOverlayId);
    }
  }

  /// Fully resets the arena and starts a fresh 90-second match.
  void restartMatch() => startMatch();

  /// Pauses the active match and opens the Pause modal.
  void pauseMatch() {
    if (_gameState != GameState.playing || _phase != MatchPhase.playing) return;
    playUiTap();
    _player?.setMoveInput(0, 0);
    _player?.cancelShotgunCharge();
    shotgunHeldNotifier.value = false;
    _clearCameraShake();

    _gameState = GameState.paused;
    gameStateNotifier.value = GameState.paused;
    audio.setBgmDucked(true);
    pauseEngine();

    if (!overlays.isActive(GameConfig.pauseOverlayId)) {
      overlays.add(GameConfig.pauseOverlayId);
    }
  }

  /// Resumes a paused match.
  void resumeMatch() {
    if (_gameState != GameState.paused) return;
    playUiTap();
    overlays.remove(GameConfig.helpOverlayId);
    overlays.remove(GameConfig.settingsOverlayId);
    overlays.remove(GameConfig.pauseOverlayId);

    _gameState = GameState.playing;
    gameStateNotifier.value = GameState.playing;
    audio.setBgmDucked(false);
    resumeEngine();
  }

  /// Abandons the current match/results screen and returns to the animated menu.
  void returnToMenu() {
    playUiTap();
    resumeEngine();
    overlays.remove(GameConfig.controlsOverlayId);
    overlays.remove(GameConfig.matchHudOverlayId);
    overlays.remove(GameConfig.pauseOverlayId);
    overlays.remove(GameConfig.matchEndOverlayId);
    overlays.remove(GameConfig.reviveOverlayId);
    overlays.remove(GameConfig.helpOverlayId);
    overlays.remove(GameConfig.settingsOverlayId);
    overlays.remove(GameConfig.shopOverlayId);
    overlays.remove(GameConfig.supportOverlayId);

    _enterMenuScene();
    if (!overlays.isActive(GameConfig.mainMenuOverlayId)) {
      overlays.add(GameConfig.mainMenuOverlayId);
    }
  }

  // Modal helpers (work identically from Main Menu and Pause Menu).
  void openHelp() {
    playUiTap();
    if (!overlays.isActive(GameConfig.helpOverlayId)) {
      overlays.add(GameConfig.helpOverlayId);
    }
  }

  void closeHelp() {
    playUiTap();
    overlays.remove(GameConfig.helpOverlayId);
  }

  void openSettings() {
    playUiTap();
    if (!overlays.isActive(GameConfig.settingsOverlayId)) {
      overlays.add(GameConfig.settingsOverlayId);
    }
  }

  void closeSettings() {
    playUiTap();
    overlays.remove(GameConfig.settingsOverlayId);
  }

  void openShop({int initialTab = 0}) {
    playUiTap();
    shopTabNotifier.value = initialTab;
    if (!overlays.isActive(GameConfig.shopOverlayId)) {
      overlays.add(GameConfig.shopOverlayId);
    }
  }

  void closeShop() {
    playUiTap();
    overlays.remove(GameConfig.shopOverlayId);
  }

  void openSupport() {
    playUiTap();
    if (!overlays.isActive(GameConfig.supportOverlayId)) {
      overlays.add(GameConfig.supportOverlayId);
    }
  }

  void closeSupport() {
    playUiTap();
    overlays.remove(GameConfig.supportOverlayId);
  }

  @override
  void onGameResize(Vector2 size) {
    super.onGameResize(size);
    if (isLoaded) {
      _updateCameraZoom(size);
    }
  }

  void _updateCameraZoom(Vector2 viewportSize) {
    if (viewportSize.y <= 0) return;
    final double zoom =
        viewportSize.y / GameConfig.targetVisibleWorldHeight;
    camera.viewfinder.zoom = zoom.clamp(
      GameConfig.cameraMinZoom,
      GameConfig.cameraMaxZoom,
    );
  }

  @override
  void update(double dt) {
    // Undo previously applied tremor before FollowBehavior runs so the base
    // camera position never drifts or cancels the shake offset.
    _removeAppliedShake();

    super.update(dt);

    if (_gameState == GameState.menu) {
      _updateMenuBackdrop(dt);
      return;
    }

    if (_gameState == GameState.paused) {
      return;
    }

    if (_killFeedTimer > 0) {
      _killFeedTimer -= dt;
      if (_killFeedTimer <= 0) {
        killFeedNotifier.value = null;
      }
    }

    if (_phase == MatchPhase.finished || _gameState == GameState.results) {
      _applyCameraShake(dt);
      return;
    }

    if (_phase == MatchPhase.revivePrompt) {
      return;
    }

    if (_phase == MatchPhase.ending) {
      _matchEndDelayTimer -= dt;
      _applyCameraShake(dt);
      if (_matchEndDelayTimer <= 0) {
        _phase = MatchPhase.finished;
        _gameState = GameState.results;
        gameStateNotifier.value = GameState.results;
        matchResultNotifier.value = _pendingResult;
        audio.setBgmDucked(true);
        _recordCompletedMatchOnce();
        overlays.remove(GameConfig.controlsOverlayId);
        overlays.add(GameConfig.matchEndOverlayId);
      }
      return;
    }

    final currentPlayer = _player;
    final zone = _dangerZone;
    if (currentPlayer == null || zone == null) {
      return;
    }

    final cfg = gameModeConfig(_activeMode);

    // 1. Update match timer (countdown for BR/5v5; count-up & waves for Survival).
    if (cfg.hasCountdownTimer) {
      _matchTimeRemaining = math.max(0.0, _matchTimeRemaining - dt);
      final int displaySeconds = _matchTimeRemaining.ceil();
      if (displaySeconds != _lastReportedSeconds) {
        _lastReportedSeconds = displaySeconds;
        matchTimeRemainingNotifier.value = _matchTimeRemaining;
      }
    } else if (_activeMode == GameMode.survival) {
      _updateSurvivalDirector(dt);
    }

    // 1b. Update 5v5 respawn timers cleanly before driving bots / collisions.
    if (cfg.allowRespawn) {
      _updateRespawnTimers(dt, cfg);
    }

    // 2. Drive all active AI bots.
    for (final bot in _botControllers) {
      bot.update(
        dt,
        allEntities: _entities,
        looseOrbs: _looseOrbs,
        zone: zone,
        projectiles: _projectiles,
      );
    }

    // 3. Apply shrinking Danger Zone drain (only when zone is active).
    if (zone.isActive) {
      _updateDangerZoneDamage(dt);
      _flushPendingBotRemovals();
    }

    // 4. Replenish loose orbs up to 70 (inside safe zone if active).
    _updateLooseOrbReplenish(dt);

    // 5. Resolve collisions.
    _resolveLooseOrbInteractions(dt);
    _resolveEntityPairInteractions();
    _flushPendingBotRemovals();
    _resolveProjectileCollisions();
    _flushPendingBotRemovals();

    // Remove only orbs/projectiles actually collected, deactivated, or removed
    // from the component tree. Do NOT check `!isMounted`, because Flame mounts
    // queued `world.add(...)` components asynchronously after `update()`.
    _looseOrbs.removeWhere((orb) => orb.isCollected || orb.isRemoved);
    _projectiles.removeWhere((p) => !p.isActive || p.isRemoved);

    // 6. Check victory / time-up conditions.
    _checkMatchEndConditions();

    // 7. Throttled leaderboard refresh (5 Hz) & flip cooldown notifier.
    // Camera tracking is handled directly by Flame's `camera.follow(player)`.
    _leaderboardTimer += dt;
    if (_leaderboardTimer >= 0.20) {
      _leaderboardTimer = 0.0;
      _refreshLeaderboard();
    }

    final double progress = currentPlayer.isAlive
        ? (currentPlayer.flipCooldownRemaining / GameConfig.flipCooldown)
        : 0.0;
    final double clampedProgress = progress.clamp(0.0, 1.0);
    if ((clampedProgress - _lastReportedCooldown).abs() > 0.05 ||
        (clampedProgress == 0.0 && _lastReportedCooldown != 0.0)) {
      _lastReportedCooldown = clampedProgress;
      flipCooldownProgressNotifier.value = clampedProgress;
    }

    // Apply decaying camera shake AFTER FollowBehavior updated viewfinder.
    _applyCameraShake(dt);
  }

  void _updateSurvivalDirector(double dt) {
    _survivalElapsed += dt;
    final int wholeSecond = _survivalElapsed.floor();
    if (wholeSecond != _lastReportedSurvivalSecond) {
      _lastReportedSurvivalSecond = wholeSecond;
      survivalElapsedNotifier.value = _survivalElapsed;
    }

    final int bonusTick = _survivalElapsed ~/ 2;
    if (bonusTick != _lastSurvivalBonusTick) {
      _lastSurvivalBonusTick = bonusTick;
      _syncSurvivalScoreBonuses();
    }

    // Escalate wave every 25s.
    final int newWave = 1 + (_survivalElapsed ~/ 25.0);
    if (newWave > _survivalWave) {
      _survivalWave = newWave;
      survivalWaveNotifier.value = _survivalWave;
      _postKillFeed(
        'WAVE $_survivalWave — ESCALATING!',
        accentColor: GameMode.survival.accentColor,
      );
    }

    // Periodically top up active bots up to min(12, 6 + wave).
    final int targetBots = math.min(
      gameModeConfig(GameMode.survival).maxActiveBots,
      6 + _survivalWave,
    );
    if (_botControllers.length < targetBots) {
      _survivalSpawnTimer += dt;
      if (_survivalSpawnTimer >= 2.0) {
        _survivalSpawnTimer = 0.0;
        final double hunterChance =
            (0.35 + (_survivalWave - 1) * 0.10).clamp(0.35, 0.80);
        final archetype = _rng.nextDouble() < hunterChance
            ? BotArchetype.hunter
            : BotArchetype.scavenger;
        _spawnBotEntity(
          position: _pickSurvivalBotSpawn(minDistFromPlayer: 550.0),
          archetype: archetype,
        );
        aliveCountNotifier.value = _countAlive();
      }
    } else {
      _survivalSpawnTimer = 0.0;
    }

    // Spawn a Crowned Boss Giant every 45s (max 2 bosses alive simultaneously).
    _survivalBossTimer += dt;
    if (_survivalBossTimer >= 45.0) {
      _survivalBossTimer -= 45.0;
      int activeBosses = 0;
      for (final e in _entities) {
        if (e.isAlive && e.isBoss) activeBosses++;
      }
      if (activeBosses < 2) {
        final boss = _spawnBotEntity(
          position: _pickSurvivalBotSpawn(minDistFromPlayer: 560.0),
          archetype: BotArchetype.boss,
          hasCrown: true,
        );
        _postKillFeed(
          'BOSS INCOMING: ${boss.name}!',
          accentColor: const Color(0xFFFFD54F),
          isCrownEvent: true,
        );
        aliveCountNotifier.value = _countAlive();
      }
    }
  }

  void _syncSurvivalScoreBonuses() {
    if (_activeMode != GameMode.survival) return;
    final int timeBonus = _survivalElapsed ~/ 2;
    for (final e in _entities) {
      if (!e.isAlive) continue;
      e.bonusScore = e.knockouts * 9 + timeBonus;
      e.syncPeakScore();
    }
  }

  void _flushPendingBotRemovals() {
    if (_pendingBotRemovals.isEmpty) return;
    for (final bot in _pendingBotRemovals) {
      _entities.remove(bot);
      _botControllers.removeWhere((c) => identical(c.entity, bot));
      bot.removeFromParent();
    }
    _pendingBotRemovals.clear();
  }

  void _updateRespawnTimers(double dt, GameModeConfig cfg) {
    for (final entity in _entities) {
      if (entity.isAlive || entity.respawnTimer <= 0.0) continue;

      entity.respawnTimer = math.max(0.0, entity.respawnTimer - dt);
      final bool isPlayer = identical(entity, _player);

      if (entity.respawnTimer <= 0.0) {
        final team = entity.team ?? TeamSide.gold;
        final pos = _randomTeamSpawnPoint(team);
        final int startOrbs = isPlayer
            ? storage.startingOrbs
            : GameConfig.playerStartingOrbs;
        entity.reviveAt(
          pos,
          startingOrbs: startOrbs,
          immunity: GameConfig.spawnImmunityDuration,
        );
        if (isPlayer) {
          _lastReportedRespawnTenths = 0;
          playerRespawnTimerNotifier.value = 0.0;
          polarityNotifier.value = entity.polarity;
          orbCountNotifier.value = entity.orbCount;
          flipCooldownProgressNotifier.value = 0.0;
          camera.follow(entity, snap: true);
        }
        aliveCountNotifier.value = _countAlive();
      } else if (isPlayer) {
        final int tenths = (entity.respawnTimer * 10.0).ceil();
        if (tenths != _lastReportedRespawnTenths) {
          _lastReportedRespawnTenths = tenths;
          playerRespawnTimerNotifier.value = entity.respawnTimer;
        }
      }
    }
  }

  void _updateMenuBackdrop(double dt) {
    _menuTime += dt;
    // Gentle scrolling pan across the dark hex-grid arena.
    camera.viewfinder.position.setValues(
      GameConfig.arenaCenterX + math.sin(_menuTime * 0.16) * 260.0,
      GameConfig.arenaCenterY + math.cos(_menuTime * 0.12) * 180.0,
    );

    // Keep ambient loose orbs softly drifting without friction decay.
    const double minX = GameConfig.arenaCenterX - 760.0;
    const double maxX = GameConfig.arenaCenterX + 760.0;
    const double minY = GameConfig.arenaCenterY - 560.0;
    const double maxY = GameConfig.arenaCenterY + 560.0;

    for (final orb in _looseOrbs) {
      final double speedSq = orb.velocity.length2;
      if (speedSq < 250.0) {
        final double a = orb.phase * 0.9;
        orb.velocity.setValues(math.cos(a) * 22.0, math.sin(a) * 22.0);
      }
      if (orb.position.x < minX) {
        orb.position.x = minX;
        orb.velocity.x = orb.velocity.x.abs();
      } else if (orb.position.x > maxX) {
        orb.position.x = maxX;
        orb.velocity.x = -orb.velocity.x.abs();
      }
      if (orb.position.y < minY) {
        orb.position.y = minY;
        orb.velocity.y = orb.velocity.y.abs();
      } else if (orb.position.y > maxY) {
        orb.position.y = maxY;
        orb.velocity.y = -orb.velocity.y.abs();
      }
    }
  }

  void _updateDangerZoneDamage(double dt) {
    final zone = _dangerZone;
    if (zone == null) return;

    for (final entity in _entities) {
      if (!entity.isAlive || entity.isImmune) {
        entity.zoneDamageTimer = 0.0;
        continue;
      }

      if (zone.isOutside(entity.position.x, entity.position.y)) {
        entity.zoneDamageTimer += dt;
        if (entity.zoneDamageTimer >= GameConfig.zoneDamageInterval) {
          entity.zoneDamageTimer -= GameConfig.zoneDamageInterval;
          entity.zoneHurtFlash = 0.30;

          if (entity.orbCount > 0) {
            entity.removeLastOrb();
            world.add(
              RippleEffect(
                centerX: entity.position.x,
                centerY: entity.position.y,
                startRadius: entity.radius,
                endRadius: entity.radius * 2.0,
                color: GameConfig.zoneEdgeColor,
                duration: 0.28,
                strokeWidth: 3.5,
              ),
            );
          } else {
            eliminateEntity(entity, directKiller: null);
          }
        }
      } else {
        entity.zoneDamageTimer = 0.0;
      }
    }
  }

  void _checkMatchEndConditions() {
    if (_phase != MatchPhase.playing) return;

    final int alive = _countAlive();
    aliveCountNotifier.value = alive;

    final currentPlayer = _player;
    if (currentPlayer == null) return;

    switch (_activeMode) {
      case GameMode.battleRoyale:
        if (!currentPlayer.isAlive) {
          // Handled inside eliminateEntity.
          return;
        }
        // Last survivor standing!
        if (alive <= 1) {
          _finishWithResult(
            _buildFrozenResult(
              player: currentPlayer,
              finalRank: 1,
              isVictory: true,
              wonByLastStanding: true,
              timerExpired: false,
            ),
          );
          return;
        }
        // Timer expired: rank surviving competitors by score (orbs + knockouts).
        if (_matchTimeRemaining <= 0.0) {
          final ranked = _entities.where((e) => e.isAlive).toList()
            ..sort(_compareEntities);
          final int playerRank = ranked.indexOf(currentPlayer) + 1;
          _finishWithResult(
            _buildFrozenResult(
              player: currentPlayer,
              finalRank: playerRank,
              isVictory: playerRank == 1,
              wonByLastStanding: false,
              timerExpired: true,
            ),
          );
        }

      case GameMode.survival:
        // Ends only when the player is eliminated (handled in eliminateEntity).
        return;

      case GameMode.team5v5:
        final cfg = gameModeConfig(GameMode.team5v5);
        if (_teamGoldKos >= cfg.targetTeamKos) {
          _finishTeamMatch(goldWins: true, timerExpired: false);
          return;
        }
        if (_teamEmeraldKos >= cfg.targetTeamKos) {
          _finishTeamMatch(goldWins: false, timerExpired: false);
          return;
        }
        if (_matchTimeRemaining <= 0.0) {
          final bool goldWins;
          if (_teamGoldKos != _teamEmeraldKos) {
            goldWins = _teamGoldKos > _teamEmeraldKos;
          } else {
            int goldOrbs = 0;
            int emeraldOrbs = 0;
            for (final e in _entities) {
              if (!e.isAlive) continue;
              if (e.team == TeamSide.gold) {
                goldOrbs += e.orbCount;
              } else if (e.team == TeamSide.emerald) {
                emeraldOrbs += e.orbCount;
              }
            }
            goldWins = goldOrbs >= emeraldOrbs;
          }
          _finishTeamMatch(goldWins: goldWins, timerExpired: true);
        }
    }
  }

  void _finishTeamMatch({
    required bool goldWins,
    required bool timerExpired,
  }) {
    final currentPlayer = _player;
    if (currentPlayer == null) return;
    _finishWithResult(
      _buildFrozenResult(
        player: currentPlayer,
        finalRank: goldWins ? 1 : 2,
        isVictory: goldWins,
        wonByLastStanding: false,
        timerExpired: timerExpired,
      ),
    );
  }

  MatchResult _buildFrozenResult({
    required OrbEntity player,
    required int finalRank,
    required bool isVictory,
    required bool wonByLastStanding,
    required bool timerExpired,
    int? overridePeakScore,
    int? overrideKnockouts,
    double? overrideTimeSurvived,
    int? overrideWaveReached,
  }) {
    if (_activeMode == GameMode.survival && overridePeakScore == null) {
      _syncSurvivalScoreBonuses();
    }
    if (overridePeakScore == null) {
      player.syncPeakScore();
    }

    final int peakScore = overridePeakScore ?? player.peakScore;
    final int knockouts = overrideKnockouts ?? player.knockouts;

    final double timeSurvived = overrideTimeSurvived ??
        switch (_activeMode) {
          GameMode.battleRoyale => player.survivalTime,
          GameMode.survival => _survivalElapsed,
          GameMode.team5v5 =>
            (gameModeConfig(GameMode.team5v5).matchDuration - _matchTimeRemaining)
                .clamp(0.0, gameModeConfig(GameMode.team5v5).matchDuration),
        };

    final int prevHighScore = switch (_activeMode) {
      GameMode.battleRoyale => storage.highScore,
      GameMode.survival => storage.survivalHighScore,
      GameMode.team5v5 => storage.team5v5HighScore,
    };
    final bool isNewBest = peakScore > prevHighScore;
    final int updatedHighScore = isNewBest ? peakScore : prevHighScore;

    final int prevBestRank =
        _activeMode == GameMode.battleRoyale ? storage.bestRank : 0;
    final bool isNewBestRank =
        _activeMode == GameMode.battleRoyale &&
        finalRank > 0 &&
        (prevBestRank == 0 || finalRank < prevBestRank);
    final int updatedBestRank = isNewBestRank ? finalRank : prevBestRank;

    final int placementCoins;
    final int koCoins;
    switch (_activeMode) {
      case GameMode.battleRoyale:
        placementCoins = GameConfig.placementCoinReward(finalRank);
        koCoins = knockouts * GameConfig.coinsPerKo;
      case GameMode.survival:
        placementCoins = (timeSurvived ~/ 2).clamp(10, 200);
        koCoins = knockouts * 15;
      case GameMode.team5v5:
        placementCoins = isVictory ? 90 : 30;
        koCoins = knockouts * 12;
    }
    final int totalCoinsEarned = placementCoins + koCoins;

    final int? waveReached = _activeMode == GameMode.survival
        ? (overrideWaveReached ?? _survivalWave)
        : null;
    final int? goldKos =
        _activeMode == GameMode.team5v5 ? _teamGoldKos : null;
    final int? emeraldKos =
        _activeMode == GameMode.team5v5 ? _teamEmeraldKos : null;

    unawaited(
      storage.recordMatchResult(
        mode: _activeMode,
        peakScore: peakScore,
        finalRank: finalRank,
        coinsEarned: totalCoinsEarned,
        waveReached: waveReached,
        timeSurvived: timeSurvived,
        isVictory: isVictory,
      ),
    );

    return MatchResult(
      isVictory: isVictory,
      wonByLastStanding: wonByLastStanding,
      timerExpired: timerExpired,
      finalRank: finalRank,
      peakScore: peakScore,
      highScore: updatedHighScore,
      isNewHighScore: isNewBest,
      bestRank: updatedBestRank,
      isNewBestRank: isNewBestRank,
      knockouts: knockouts,
      timeSurvived: timeSurvived,
      placementCoins: placementCoins,
      koCoins: koCoins,
      totalCoinsEarned: totalCoinsEarned,
      mode: _activeMode,
      waveReached: waveReached,
      teamGoldKos: goldKos,
      teamEmeraldKos: emeraldKos,
    );
  }

  void _recordCompletedMatchOnce() {
    if (_matchCompletedRecorded) return;
    _matchCompletedRecorded = true;
    adService?.recordMatchCompleted();
  }

  Vector2 _pickRevivePosition() {
    final zone = _dangerZone;
    if (zone == null || !zone.isActive) {
      return Vector2(GameConfig.arenaCenterX, GameConfig.arenaCenterY);
    }

    final double maxR = math.max(0.0, zone.currentRadius - 75.0);
    Vector2 bestPos = Vector2(GameConfig.arenaCenterX, GameConfig.arenaCenterY);
    double bestMinDistSq = _nearestEnemyDistSq(bestPos.x, bestPos.y);

    if (maxR > 60.0) {
      final double sampleR = maxR * 0.45;
      for (int i = 0; i < 8; i++) {
        final double angle = (math.pi * 2.0 * i) / 8.0;
        final double cx = (GameConfig.arenaCenterX + math.cos(angle) * sampleR)
            .clamp(120.0, GameConfig.arenaWidth - 120.0);
        final double cy = (GameConfig.arenaCenterY + math.sin(angle) * sampleR)
            .clamp(120.0, GameConfig.arenaHeight - 120.0);
        final double distSq = _nearestEnemyDistSq(cx, cy);
        if (distSq > bestMinDistSq) {
          bestMinDistSq = distSq;
          bestPos.setValues(cx, cy);
        }
      }
    }

    return bestPos;
  }

  double _nearestEnemyDistSq(double x, double y) {
    double minDistSq = double.infinity;
    for (final e in _entities) {
      if (!e.isAlive || identical(e, _player)) continue;
      final double dx = e.position.x - x;
      final double dy = e.position.y - y;
      final double dSq = dx * dx + dy * dy;
      if (dSq < minDistSq) {
        minDistSq = dSq;
      }
    }
    return minDistSq;
  }

  /// Shows the preloaded rewarded ad for the one-time revive offer.
  Future<void> attemptReviveAd() async {
    if (_phase != MatchPhase.revivePrompt) return;
    final ad = adService;
    final currentPlayer = _player;
    if (ad == null || currentPlayer == null) {
      declineRevive();
      return;
    }

    _reviveUsedThisMatch = true;
    final bool earned = await ad.showRewardedAd();
    if (!earned || _phase != MatchPhase.revivePrompt) {
      declineRevive();
      return;
    }

    final Vector2 revivePos = _pickRevivePosition();
    currentPlayer.reviveAt(
      revivePos,
      startingOrbs: GameConfig.reviveStartingOrbs,
      immunity: GameConfig.reviveImmunityDuration,
    );
    _reviveSnapshot = null;

    polarityNotifier.value = currentPlayer.polarity;
    orbCountNotifier.value = currentPlayer.orbCount;
    flipCooldownProgressNotifier.value = 0.0;
    _lastReportedCooldown = 0.0;
    hasCrownNotifier.value = currentPlayer.hasCrown;
    shotgunHeldNotifier.value = false;
    aliveCountNotifier.value = _countAlive();

    camera.follow(currentPlayer, snap: true);
    _clearCameraShake();

    world.add(
      RippleEffect(
        centerX: revivePos.x,
        centerY: revivePos.y,
        startRadius: currentPlayer.radius * 0.6,
        endRadius: currentPlayer.radius * 3.8,
        color: const Color(0xFFFFD54F),
        duration: 0.48,
        strokeWidth: 5.5,
      ),
    );
    world.add(
      SparkBurst(
        x: revivePos.x,
        y: revivePos.y,
        primaryColor: const Color(0xFFFFD54F),
        secondaryColor: currentPlayer.polarity.color,
        count: 18,
        minSpeed: 90,
        maxSpeed: 280,
        duration: 0.42,
        random: _rng,
      ),
    );
    _postKillFeed(
      'SECOND CHANCE! ${GameConfig.reviveImmunityDuration.toStringAsFixed(1)}s SHIELD',
      accentColor: const Color(0xFFFFD54F),
      isCrownEvent: true,
    );
    _refreshLeaderboard();

    overlays.remove(GameConfig.reviveOverlayId);
    if (!overlays.isActive(GameConfig.controlsOverlayId)) {
      overlays.add(GameConfig.controlsOverlayId);
    }
    _phase = MatchPhase.playing;
    _gameState = GameState.playing;
    gameStateNotifier.value = GameState.playing;
    audio.setBgmDucked(false);
    resumeEngine();
  }

  /// Finalizes Game Over when the player declines or misses the revive window.
  void declineRevive() {
    if (_phase != MatchPhase.revivePrompt) return;
    overlays.remove(GameConfig.reviveOverlayId);
    overlays.remove(GameConfig.controlsOverlayId);

    final snap = _reviveSnapshot;
    _reviveSnapshot = null;
    final currentPlayer = _player;
    if (currentPlayer == null) {
      returnToMenu();
      return;
    }

    final result = _buildFrozenResult(
      player: currentPlayer,
      finalRank: snap?.finalRank ?? 1,
      isVictory: false,
      wonByLastStanding: false,
      timerExpired: false,
      overridePeakScore: snap?.peakScore,
      overrideKnockouts: snap?.knockouts,
      overrideTimeSurvived: snap?.timeSurvived,
      overrideWaveReached: snap?.waveReached,
    );

    _pendingResult = result;
    _phase = MatchPhase.finished;
    _gameState = GameState.results;
    gameStateNotifier.value = GameState.results;
    matchResultNotifier.value = result;
    audio.setBgmDucked(true);
    _recordCompletedMatchOnce();
    if (!overlays.isActive(GameConfig.matchEndOverlayId)) {
      overlays.add(GameConfig.matchEndOverlayId);
    }
    resumeEngine();
  }

  /// Shows a rewarded ad to double the match's earned coins on the Results screen.
  Future<bool> claimDoubleCoins(MatchResult result) async {
    final ad = adService;
    if (ad == null || result.totalCoinsEarned <= 0) return false;
    playUiTap();
    final bool earned = await ad.showRewardedAd();
    if (!earned) return false;
    await storage.addBonusCoins(result.totalCoinsEarned);
    unawaited(cloudSync?.syncNow());
    audio.playOrbSteal();
    haptics.steal();
    return true;
  }

  /// Leaves the Results screen for the Main Menu after an eligible interstitial.
  Future<void> leaveResultsToMenu() async {
    playUiTap();
    _recordCompletedMatchOnce();
    await adService?.showInterstitialIfEligible();
    returnToMenu();
  }

  /// Restarts from the Results screen after an eligible interstitial.
  Future<void> leaveResultsAndRestart() async {
    playUiTap();
    _recordCompletedMatchOnce();
    await adService?.showInterstitialIfEligible();
    restartMatch();
  }

  void _finishWithResult(MatchResult result) {
    // Freeze the first captured snapshot for this match so post-death effects
    // can never overwrite it.
    if (_pendingResult != null) return;
    _phase = MatchPhase.ending;
    _pendingResult = result;
    _matchEndDelayTimer = GameConfig.matchEndDelay;
    _player?.cancelShotgunCharge();
    shotgunHeldNotifier.value = false;
    _refreshLeaderboard();
  }

  int _countAlive() {
    int count = 0;
    for (final e in _entities) {
      if (e.isAlive) count++;
    }
    return count;
  }

  int _compareEntities(OrbEntity a, OrbEntity b) {
    final int scoreDiff = b.score.compareTo(a.score);
    if (scoreDiff != 0) return scoreDiff;
    final int koDiff = b.knockouts.compareTo(a.knockouts);
    if (koDiff != 0) return koDiff;
    return b.orbCount.compareTo(a.orbCount);
  }

  void _refreshLeaderboard() {
    final currentPlayer = _player;
    if (currentPlayer != null) {
      if (playerScoreNotifier.value != currentPlayer.score) {
        playerScoreNotifier.value = currentPlayer.score;
      }
      if (playerKnockoutsNotifier.value != currentPlayer.knockouts) {
        playerKnockoutsNotifier.value = currentPlayer.knockouts;
      }
    }

    final bool includeRespawning = gameModeConfig(_activeMode).allowRespawn;
    _aliveScratch.clear();
    for (int i = 0; i < _entities.length; i++) {
      final e = _entities[i];
      if (e.isAlive || includeRespawning) _aliveScratch.add(e);
    }
    _aliveScratch.sort(_compareEntities);

    final int take = math.min(5, _aliveScratch.length);
    final prev = leaderboardNotifier.value;
    bool changed = prev.length != take;
    if (!changed) {
      for (int i = 0; i < take; i++) {
        final e = _aliveScratch[i];
        final p = prev[i];
        if (p.name != e.name ||
            p.score != e.score ||
            p.orbCount != e.orbCount ||
            p.knockouts != e.knockouts ||
            p.polarity != e.polarity ||
            p.hasCrown != e.hasCrown ||
            p.team != e.team ||
            p.isPlayer != identical(e, currentPlayer)) {
          changed = true;
          break;
        }
      }
    }
    if (!changed) return;

    final entries = <LeaderboardEntry>[];
    for (int i = 0; i < take; i++) {
      final e = _aliveScratch[i];
      entries.add(
        LeaderboardEntry(
          name: e.name,
          score: e.score,
          orbCount: e.orbCount,
          knockouts: e.knockouts,
          polarity: e.polarity,
          isPlayer: identical(e, currentPlayer),
          hasCrown: e.hasCrown,
          team: e.team,
        ),
      );
    }
    leaderboardNotifier.value = entries;
  }

  void _postKillFeed(
    String text, {
    required Color accentColor,
    bool isCrownEvent = false,
  }) {
    _killFeedSeq++;
    _killFeedTimer = 3.0;
    killFeedNotifier.value = KillFeedMessage(
      id: _killFeedSeq,
      text: text,
      accentColor: accentColor,
      isCrownEvent: isCrownEvent,
    );
  }

  void _updateLooseOrbReplenish(double dt) {
    final zone = _dangerZone;
    if (zone == null) return;

    // Reclaim loose orbs left far outside the shrinking Danger Zone (sqrt-free).
    if (zone.isActive) {
      for (final orb in _looseOrbs) {
        if (orb.isCollected || orb.isRemoved) continue;
        if (zone.isOutsideWithMargin(orb.position.x, orb.position.y, -140.0)) {
          orb.isCollected = true;
          orb.removeFromParent();
        }
      }
    }

    int activeCount = 0;
    int cyanCount = 0;
    int magentaCount = 0;
    for (final orb in _looseOrbs) {
      if (orb.isCollected || orb.isRemoved) continue;
      activeCount++;
      if (orb.polarity == Polarity.cyan) {
        cyanCount++;
      } else {
        magentaCount++;
      }
    }

    if (activeCount >= GameConfig.maxLooseOrbs) {
      _replenishTimer = 0.0;
      return;
    }
    _replenishTimer += dt;
    if (_replenishTimer >= GameConfig.looseOrbReplenishInterval) {
      _replenishTimer = 0.0;
      final Polarity spawnPolarity = cyanCount < magentaCount
          ? Polarity.cyan
          : (magentaCount < cyanCount
                ? Polarity.magenta
                : (_rng.nextBool() ? Polarity.cyan : Polarity.magenta));
      _spawnLooseOrbAtRandom(spawnPolarity, insideSafeZone: zone.isActive);
    }
  }

  void _spawnLooseOrbAtRandom(Polarity polarity, {bool insideSafeZone = false}) {
    double x;
    double y;
    final zone = _dangerZone;
    if (insideSafeZone && zone != null) {
      final double maxR = math.max(120.0, zone.currentRadius - 60.0);
      final double angle = _rng.nextDouble() * math.pi * 2.0;
      final double dist = math.sqrt(_rng.nextDouble()) * maxR;
      x = (GameConfig.arenaCenterX + math.cos(angle) * dist)
          .clamp(95.0, GameConfig.arenaWidth - 95.0);
      y = (GameConfig.arenaCenterY + math.sin(angle) * dist)
          .clamp(95.0, GameConfig.arenaHeight - 95.0);
    } else {
      const double margin = GameConfig.looseOrbSpawnMargin;
      const double spanX = GameConfig.arenaWidth - margin * 2;
      const double spanY = GameConfig.arenaHeight - margin * 2;
      x = margin + _rng.nextDouble() * spanX;
      y = margin + _rng.nextDouble() * spanY;
    }

    final orb = LooseOrb(
      startPosition: Vector2(x, y),
      polarity: polarity,
      phase: _rng.nextDouble() * math.pi * 2,
    );
    _looseOrbs.add(orb);
    world.add(orb);
  }

  void _spawnBurstLooseOrbs(double x, double y, int count) {
    for (int i = 0; i < count; i++) {
      final polarity = i.isEven ? Polarity.cyan : Polarity.magenta;
      final double angle =
          (math.pi * 2.0 * i) / count + (_rng.nextDouble() - 0.5) * 0.35;
      final double speed =
          GameConfig.knockoutScatterMinSpeed +
          _rng.nextDouble() *
              (GameConfig.knockoutScatterMaxSpeed -
                  GameConfig.knockoutScatterMinSpeed);
      final orb = LooseOrb(
        startPosition: Vector2(
          x + math.cos(angle) * 20.0,
          y + math.sin(angle) * 20.0,
        ),
        polarity: polarity,
        vx: math.cos(angle) * speed,
        vy: math.sin(angle) * speed,
        phase: _rng.nextDouble() * math.pi * 2,
      );
      _looseOrbs.add(orb);
      world.add(orb);
    }
  }

  void _resolveLooseOrbInteractions(double dt) {
    for (final entity in _entities) {
      if (!entity.isAlive) continue;
      final double ex = entity.position.x;
      final double ey = entity.position.y;
      final double magnetRadius =
          GameConfig.orbMagnetRadius * entity.magnetRadiusMultiplier;
      final double magnetRadSq = magnetRadius * magnetRadius;
      final double collectRad = entity.radius + GameConfig.looseOrbRadius + 6.0;
      final double collectRadSq = collectRad * collectRad;
      final double nudgeRad = entity.radius + GameConfig.looseOrbRadius + 18.0;
      final double nudgeRadSq = nudgeRad * nudgeRad;

      for (final orb in _looseOrbs) {
        if (orb.isCollected || orb.isRemoved) continue;
        final double dx = ex - orb.position.x;
        final double dy = ey - orb.position.y;
        final double distSq = dx * dx + dy * dy;

        if (orb.polarity == entity.polarity) {
          if (entity.orbitingOrbs.length >= GameConfig.maxOrbitOrbs) continue;
          if (distSq <= collectRadSq) {
            if (entity.tryAddOrb(initialPop: 0.2)) {
              orb.isCollected = true;
              orb.removeFromParent();
              if (identical(entity, _player)) {
                audio.playOrbPickup();
              }
              world.add(
                SparkBurst(
                  x: orb.position.x,
                  y: orb.position.y,
                  primaryColor: orb.polarity.color,
                  count: 5,
                  minSpeed: 50,
                  maxSpeed: 130,
                  minSize: 2.0,
                  maxSize: 3.5,
                  duration: 0.22,
                  random: _rng,
                ),
              );
            }
          } else if (distSq <= magnetRadSq && distSq > 1.0) {
            final double dist = math.sqrt(distSq);
            final double pullFactor = 1.0 - (dist / magnetRadius);
            final double pullSpeed =
                GameConfig.orbMagnetSpeed * (0.35 + pullFactor * 0.95);
            final double move = math.min(pullSpeed * dt, dist);
            orb.position.x += (dx / dist) * move;
            orb.position.y += (dy / dist) * move;
          }
        } else if (distSq <= nudgeRadSq && distSq > 0.5) {
          final double dist = math.sqrt(distSq);
          final double push = GameConfig.orbNudgeForce * 5.0 * dt;
          orb.velocity.x -= (dx / dist) * push;
          orb.velocity.y -= (dy / dist) * push;
        }
      }
    }
  }

  void _resolveEntityPairInteractions() {
    for (int i = 0; i < _entities.length; i++) {
      final a = _entities[i];
      if (!a.isAlive) continue;
      final double ax = a.position.x;
      final double ay = a.position.y;
      final double reachA = a.maxCollisionRadius;

      for (int j = i + 1; j < _entities.length; j++) {
        final b = _entities[j];
        if (!b.isAlive) continue;

        // Broad-phase distance-squared rejection: skips ~95% of entity pairs
        // before touching any orbiting orb or core collision loops.
        final double pairDx = b.position.x - ax;
        final double pairDy = b.position.y - ay;
        final double pairDistSq = pairDx * pairDx + pairDy * pairDy;
        final double maxReach = reachA + b.maxCollisionRadius + 6.0;
        if (pairDistSq > maxReach * maxReach) continue;

        final bool opposite = a.polarity != b.polarity;
        final bool eitherImmune = a.isImmune || b.isImmune;
        final bool sameTeam = a.isTeammateOf(b);
        bool knockedOut = false;

        // While either entity has spawn immunity or shares a team, skip all
        // offensive clashes, steals, knockbacks, and KOs (keep soft core
        // separation below).
        if (!eitherImmune && !sameTeam) {
          // 1. Ring Orb vs. Enemy Ring Orb.
          for (int oi = 0; oi < a.orbitingOrbs.length; oi++) {
            final orbA = a.orbitingOrbs[oi];
            if (orbA.isDead) continue;

            for (int oj = 0; oj < b.orbitingOrbs.length; oj++) {
              final orbB = b.orbitingOrbs[oj];
              if (orbB.isDead) continue;

              final double dx = orbA.worldX - orbB.worldX;
              final double dy = orbA.worldY - orbB.worldY;
              final double hitDist = orbA.radius + orbB.radius + 4.0;
              if (dx * dx + dy * dy <= hitDist * hitDist) {
                final double mx = (orbA.worldX + orbB.worldX) * 0.5;
                final double my = (orbA.worldY + orbB.worldY) * 0.5;

                if (opposite) {
                  orbA.isDead = true;
                  orbB.isDead = true;
                  a.recordHitBy(b);
                  b.recordHitBy(a);
                  a.triggerFlinchEyes();
                  b.triggerFlinchEyes();
                  final bool involvesPlayer =
                      identical(a, _player) || identical(b, _player);
                  if (involvesPlayer) {
                    audio.playOrbClash();
                    haptics.clash();
                  } else if (_isNearPlayer(mx, my, maxDist: 520.0)) {
                    audio.playOrbClash();
                  }
                  world.add(
                    SparkBurst(
                      x: mx,
                      y: my,
                      primaryColor: a.polarity.color,
                      secondaryColor: b.polarity.color,
                      count: 10,
                      random: _rng,
                    ),
                  );
                  break;
                } else if (a.stealCooldownRemaining <= 0 &&
                    b.stealCooldownRemaining <= 0) {
                  final double speedA = a.velocity.length2;
                  final double speedB = b.velocity.length2;
                  final bool aSteals =
                      speedA >= speedB && a.orbCount < GameConfig.maxOrbitOrbs;
                  final bool bSteals =
                      !aSteals && b.orbCount < GameConfig.maxOrbitOrbs;

                  if (aSteals) {
                    orbB.isDead = true;
                    b.recordHitBy(a);
                    b.triggerFlinchEyes();
                    a.tryAddOrb(initialPop: 1.45);
                    a.stealCooldownRemaining = GameConfig.stealCooldown;
                    b.stealCooldownRemaining = GameConfig.stealCooldown;
                    final bool involvesPlayer =
                        identical(a, _player) || identical(b, _player);
                    if (involvesPlayer) {
                      audio.playOrbSteal();
                      haptics.steal();
                    } else if (_isNearPlayer(mx, my, maxDist: 480.0)) {
                      audio.playOrbSteal();
                    }
                    _spawnStealFeedback(mx, my, a.polarity.color);
                    break;
                  } else if (bSteals) {
                    orbA.isDead = true;
                    a.recordHitBy(b);
                    a.triggerFlinchEyes();
                    b.tryAddOrb(initialPop: 1.45);
                    a.stealCooldownRemaining = GameConfig.stealCooldown;
                    b.stealCooldownRemaining = GameConfig.stealCooldown;
                    final bool involvesPlayer =
                        identical(a, _player) || identical(b, _player);
                    if (involvesPlayer) {
                      audio.playOrbSteal();
                      haptics.steal();
                    } else if (_isNearPlayer(mx, my, maxDist: 480.0)) {
                      audio.playOrbSteal();
                    }
                    _spawnStealFeedback(mx, my, b.polarity.color);
                    break;
                  }
                }
              }
            }
          }

          a.pruneDeadOrbs();
          b.pruneDeadOrbs();

          // 2. Ring Orb vs. Enemy Core.
          if (_checkRingVsCore(a, b, opposite)) {
            knockedOut = true;
          }
          if (!knockedOut && a.isAlive && b.isAlive) {
            if (_checkRingVsCore(b, a, opposite)) {
              knockedOut = true;
            }
          }
        }

        // 3. Soft Core vs. Core separation.
        if (!knockedOut && a.isAlive && b.isAlive) {
          final double minDist = a.radius + b.radius + 4.0;
          if (pairDistSq > 0.001 && pairDistSq < minDist * minDist) {
            final double dist = math.sqrt(pairDistSq);
            final double nx = pairDx / dist;
            final double ny = pairDy / dist;
            final double overlap = (minDist - dist) * 0.5;
            a.position.x -= nx * overlap;
            a.position.y -= ny * overlap;
            b.position.x += nx * overlap;
            b.position.y += ny * overlap;
          }
        }
      }
    }
  }

  bool _checkRingVsCore(OrbEntity attacker, OrbEntity target, bool opposite) {
    for (final orb in attacker.orbitingOrbs) {
      final double dx = target.position.x - orb.worldX;
      final double dy = target.position.y - orb.worldY;
      final double hitDist = orb.radius + target.radius;
      if (dx * dx + dy * dy <= hitDist * hitDist) {
        if (opposite) {
          target.recordHitBy(attacker);
          eliminateEntity(target, directKiller: attacker);
          return true;
        } else {
          target.recordHitBy(attacker);
          attacker.recordHitBy(target);
          _triggerHarmlessBounce(
            attacker: attacker,
            target: target,
            hitX: orb.worldX,
            hitY: orb.worldY,
            color: target.polarity.color,
          );
          return false;
        }
      }
    }
    return false;
  }

  void _resolveProjectileCollisions() {
    for (final proj in _projectiles) {
      if (!proj.isActive || proj.owner.isImmune) continue;
      final double px = proj.position.x;
      final double py = proj.position.y;
      final double pr = proj.radius;

      for (final target in _entities) {
        if (!target.isAlive || target.id == proj.ownerId || target.isImmune) {
          continue;
        }
        // Skip friendly fire using snapshot ownerTeam (works even if owner is respawning).
        if (proj.ownerTeam != null && proj.ownerTeam == target.team) {
          continue;
        }

        // Broad-phase check against target's max ring reach.
        final double tdx = target.position.x - px;
        final double tdy = target.position.y - py;
        final double targetDistSq = tdx * tdx + tdy * tdy;
        final double maxReach = target.maxCollisionRadius + pr + 4.0;
        if (targetDistSq > maxReach * maxReach) continue;

        final bool opposite = proj.polarity != target.polarity;

        // 1. Projectile vs. enemy ring orbs (only opposite polarity interacts).
        if (opposite) {
          for (int i = 0; i < target.orbitingOrbs.length; i++) {
            final orb = target.orbitingOrbs[i];
            if (orb.isDead) continue;
            final double dx = px - orb.worldX;
            final double dy = py - orb.worldY;
            final double hitDist = pr + orb.radius + 3.0;
            if (dx * dx + dy * dy <= hitDist * hitDist) {
              orb.isDead = true;
              proj.isActive = false;
              proj.removeFromParent();
              target.recordHitBy(proj.owner);
              target.triggerFlinchEyes();
              target.pruneDeadOrbs();
              final bool involvesPlayer =
                  identical(target, _player) || identical(proj.owner, _player);
              if (involvesPlayer) {
                audio.playOrbClash();
                haptics.clash();
              } else if (_isNearPlayer(px, py, maxDist: 520.0)) {
                audio.playOrbClash();
              }
              world.add(
                SparkBurst(
                  x: (px + orb.worldX) * 0.5,
                  y: (py + orb.worldY) * 0.5,
                  primaryColor: proj.polarity.color,
                  secondaryColor: target.polarity.color,
                  count: 11,
                  random: _rng,
                ),
              );
              break;
            }
          }
        }

        if (!proj.isActive) break;

        // 2. Projectile vs. enemy core (reuses targetDistSq).
        final double coreHitDist = pr + target.radius;
        if (targetDistSq <= coreHitDist * coreHitDist) {
          proj.isActive = false;
          proj.removeFromParent();

          if (opposite) {
            target.recordHitBy(proj.owner);
            eliminateEntity(target, directKiller: proj.owner);
          } else {
            target.recordHitBy(proj.owner);
            target.applyKnockback(
              proj.dirX,
              proj.dirY,
              GameConfig.knockbackImpulse * 0.55,
            );
            world.add(
              RippleEffect(
                centerX: target.position.x,
                centerY: target.position.y,
                startRadius: target.radius,
                endRadius: target.radius * 2.8,
                color: target.polarity.color,
                duration: 0.30,
                strokeWidth: 4.5,
              ),
            );
            world.add(
              SparkBurst(
                x: px,
                y: py,
                primaryColor: target.polarity.color,
                secondaryColor: const Color(0xFFFFFFFF),
                count: 7,
                minSpeed: 70,
                maxSpeed: 170,
                duration: 0.26,
                random: _rng,
              ),
            );
          }
          break;
        }
      }
    }
  }

  void _spawnStealFeedback(double x, double y, Color color) {
    world.add(
      RippleEffect(
        centerX: x,
        centerY: y,
        startRadius: 6.0,
        endRadius: 42.0,
        color: color,
        duration: 0.28,
        strokeWidth: 3.5,
      ),
    );
    world.add(
      SparkBurst(
        x: x,
        y: y,
        primaryColor: color,
        secondaryColor: const Color(0xFFFFFFFF),
        count: 7,
        minSpeed: 60,
        maxSpeed: 160,
        duration: 0.25,
        random: _rng,
      ),
    );
  }

  void _triggerHarmlessBounce({
    required OrbEntity attacker,
    required OrbEntity target,
    required double hitX,
    required double hitY,
    required Color color,
  }) {
    if (attacker.bounceCooldownRemaining > 0 &&
        target.bounceCooldownRemaining > 0) {
      return;
    }
    final double dx = target.position.x - attacker.position.x;
    final double dy = target.position.y - attacker.position.y;
    final double dist = math.sqrt(dx * dx + dy * dy);
    final double nx = dist > 0.001 ? dx / dist : 1.0;
    final double ny = dist > 0.001 ? dy / dist : 0.0;

    attacker.applyKnockback(-nx, -ny, GameConfig.knockbackImpulse);
    target.applyKnockback(nx, ny, GameConfig.knockbackImpulse * 0.65);

    world.add(
      RippleEffect(
        centerX: hitX,
        centerY: hitY,
        startRadius: 10.0,
        endRadius: 62.0,
        color: color,
        duration: 0.28,
        strokeWidth: 4.0,
      ),
    );
  }

  /// Centralized elimination handler guaranteeing single KO credit, fair
  /// last-hit attribution, Crown transfer, and frozen player [MatchResult].
  void eliminateEntity(OrbEntity victim, {OrbEntity? directKiller}) {
    if (!victim.isAlive || victim.isImmune) return;
    victim.isAlive = false;

    final double x = victim.position.x;
    final double y = victim.position.y;
    final Color primary = victim.polarity.color;
    final Color secondary = victim.polarity.opposite.color;
    final bool hadCrown = victim.hasCrown;
    final bool wasBoss = victim.isBoss;
    final cfg = gameModeConfig(_activeMode);
    // victim.isAlive is already false, so alive + 1 is victim's exact placement.
    final int rank = cfg.allowRespawn ? 0 : (_countAlive() + 1);

    OrbEntity? killer =
        (directKiller != null && directKiller.id != victim.id)
        ? directKiller
        : (victim.lastHitTimer > 0 && victim.lastHitBy?.id != victim.id
              ? victim.lastHitBy
              : null);
    if (killer != null && victim.isTeammateOf(killer)) {
      killer = null;
    }
    final bool byZoneKnock = directKiller == null && killer != null;

    // Apply killer credit, happy/smug eyes, and peakScore BEFORE freezing MatchResult.
    if (killer != null) {
      killer.knockouts += 1;
      if (_activeMode == GameMode.survival) {
        killer.bonusScore = killer.knockouts * 9 + (_survivalElapsed ~/ 2);
      }
      killer.triggerHappyEyes(duration: 1.2);
      killer.syncPeakScore();
      if (identical(killer, _player)) {
        playerKnockoutsNotifier.value = killer.knockouts;
        playerScoreNotifier.value = killer.score;
      }
    }

    // Track team KO counters in 5v5.
    if (cfg.isTeamMode && victim.team != null) {
      final TeamSide scoringTeam = killer?.team ?? victim.team!.opposite;
      if (scoringTeam == TeamSide.gold) {
        _teamGoldKos += 1;
        teamGoldKosNotifier.value = _teamGoldKos;
      } else {
        _teamEmeraldKos += 1;
        teamEmeraldKosNotifier.value = _teamEmeraldKos;
      }
    }

    // Freeze the player's MatchResult snapshot BEFORE clearing orbitingOrbs,
    // spawning explosion orbs, or recalculating the live leaderboard.
    // In 5v5 (allowRespawn), player death triggers a respawn instead of ending the match.
    final currentPlayer = _player;
    final bool isPlayerEliminated =
        currentPlayer != null && victim.id == currentPlayer.id;
    final bool canOfferRevive =
        isPlayerEliminated &&
        !cfg.allowRespawn &&
        !_reviveUsedThisMatch &&
        (adService?.rewardedReadyNotifier.value ?? false) &&
        ((_activeMode == GameMode.battleRoyale &&
                rank <= GameConfig.reviveBrMaxRemaining) ||
            (_activeMode == GameMode.survival &&
                _survivalWave >= GameConfig.reviveSurvivalMinWave));

    if (canOfferRevive) {
      if (_activeMode == GameMode.survival) {
        _syncSurvivalScoreBonuses();
      }
      currentPlayer.syncPeakScore();
      _reviveSnapshot = _ReviveSnapshot(
        finalRank: rank,
        peakScore: currentPlayer.peakScore,
        knockouts: currentPlayer.knockouts,
        timeSurvived: _activeMode == GameMode.survival
            ? _survivalElapsed
            : currentPlayer.survivalTime,
        waveReached: _activeMode == GameMode.survival ? _survivalWave : null,
      );
    }

    final MatchResult? frozenPlayerResult =
        (isPlayerEliminated && !cfg.allowRespawn && !canOfferRevive)
        ? _buildFrozenResult(
            player: currentPlayer,
            finalRank: rank,
            isVictory: false,
            wonByLastStanding: false,
            timerExpired: false,
          )
        : null;

    victim.eliminate(rank: rank);

    if (cfg.allowRespawn) {
      victim.respawnTimer = cfg.respawnDelay;
      if (isPlayerEliminated) {
        _lastReportedRespawnTenths = (cfg.respawnDelay * 10.0).ceil();
        playerRespawnTimerNotifier.value = cfg.respawnDelay;
      }
    } else if (_activeMode == GameMode.survival && victim.isBot) {
      // Queue eliminated Survival bot for immediate removal from _entities,
      // _botControllers, and world right after the active loop completes.
      _pendingBotRemovals.add(victim);
    }

    // Transfer Crown buff (+15% speed) to killer if victim held a Crown.
    bool transferredCrown = false;
    if (hadCrown && killer != null && killer.isAlive) {
      killer.hasCrown = true;
      transferredCrown = true;
      if (identical(killer, _player)) {
        hasCrownNotifier.value = true;
      }
      world.add(
        RippleEffect(
          centerX: killer.position.x,
          centerY: killer.position.y,
          startRadius: killer.radius,
          endRadius: killer.radius * 3.0,
          color: const Color(0xFFFFD54F),
          duration: 0.45,
          strokeWidth: 5.5,
        ),
      );
    }

    // Drop 14 loose orbs for Boss Giants, 5 in 5v5, and 8 for regular BR/Survival cores.
    final int dropCount = cfg.isTeamMode
        ? 5
        : (wasBoss
              ? GameConfig.bossKnockoutLooseOrbCount
              : GameConfig.knockoutLooseOrbCount);
    _spawnBurstLooseOrbs(x, y, dropCount);

    world.add(
      RippleEffect(
        centerX: x,
        centerY: y,
        startRadius: victim.radius * 0.8,
        endRadius: wasBoss ? 195.0 : 155.0,
        color: hadCrown ? const Color(0xFFFFD54F) : primary,
        duration: 0.48,
        strokeWidth: 7.0,
      ),
    );
    world.add(
      RippleEffect(
        centerX: x,
        centerY: y,
        startRadius: victim.radius * 0.4,
        endRadius: 115.0,
        color: const Color(0xFFFFFFFF),
        duration: 0.30,
        strokeWidth: 4.0,
      ),
    );
    world.add(
      SparkBurst(
        x: x,
        y: y,
        primaryColor: hadCrown ? const Color(0xFFFFD54F) : primary,
        secondaryColor: secondary,
        count: wasBoss ? 34 : 24,
        minSpeed: 120,
        maxSpeed: wasBoss ? 440 : 380,
        minSize: 3.5,
        maxSize: 7.5,
        duration: 0.55,
        random: _rng,
      ),
    );

    // Accurate kill feed message.
    if (killer == null) {
      _postKillFeed(
        isPlayerEliminated
            ? 'The zone drained you!'
            : '${victim.name} fell to the zone',
        accentColor: GameConfig.zoneEdgeColor,
      );
    } else {
      final bool playerKill = identical(killer, _player);
      if (transferredCrown) {
        _postKillFeed(
          playerKill
              ? 'You claimed ${victim.name}\'s Crown!'
              : '${killer.name} claimed ${victim.name}\'s Crown!',
          accentColor: const Color(0xFFFFD54F),
          isCrownEvent: true,
        );
      } else if (byZoneKnock) {
        _postKillFeed(
          playerKill
              ? 'You knocked ${victim.name} into the zone!'
              : (isPlayerEliminated
                    ? '${killer.name} knocked you into the zone!'
                    : '${killer.name} knocked ${victim.name} into the zone'),
          accentColor: killer.polarity.color,
        );
      } else if (playerKill) {
        _postKillFeed(
          'You popped ${victim.name}!',
          accentColor: killer.polarity.color,
        );
      } else if (isPlayerEliminated) {
        _postKillFeed(
          '${killer.name} popped you!',
          accentColor: GameConfig.neonMagenta,
        );
      } else {
        _postKillFeed(
          '${killer.name} popped ${victim.name}',
          accentColor: killer.polarity.color,
        );
      }
    }

    aliveCountNotifier.value = _countAlive();
    _refreshLeaderboard();

    // Knockout juice: audio (proximity gated), heavy double-thump haptics &
    // high-impact world-space shake at a locked 60 FPS (no hit-stop hitch).
    final bool playerKill = killer != null && identical(killer, _player);
    if (playerKill || isPlayerEliminated) {
      final bool isBossOrPlayerDeath = wasBoss || isPlayerEliminated;
      audio.playKnockout(volume: 1.0);
      _triggerCameraShake(
        amplitude: isBossOrPlayerDeath ? 44.0 : 30.0,
        duration: isBossOrPlayerDeath ? 0.42 : 0.28,
      );
      haptics.knockout(isBossOrPlayerDeath: isBossOrPlayerDeath);
    } else if (_isNearPlayer(x, y, maxDist: 720.0)) {
      audio.playKnockout(volume: 0.56);
      _triggerCameraShake(
        amplitude: wasBoss ? 22.0 : 14.0,
        duration: wasBoss ? 0.26 : 0.18,
      );
    }

    if (canOfferRevive) {
      hasCrownNotifier.value = false;
      shotgunHeldNotifier.value = false;
      _player?.setMoveInput(0, 0);
      _player?.cancelShotgunCharge();
      _clearCameraShake();
      _phase = MatchPhase.revivePrompt;
      audio.setBgmDucked(true);
      overlays.remove(GameConfig.controlsOverlayId);
      if (!overlays.isActive(GameConfig.reviveOverlayId)) {
        overlays.add(GameConfig.reviveOverlayId);
      }
      pauseEngine();
    } else if (frozenPlayerResult != null) {
      hasCrownNotifier.value = false;
      shotgunHeldNotifier.value = false;
      _finishWithResult(frozenPlayerResult);
    } else if (isPlayerEliminated && cfg.allowRespawn) {
      hasCrownNotifier.value = false;
      shotgunHeldNotifier.value = false;
    } else if (cfg.isTeamMode && _phase == MatchPhase.playing) {
      if (_teamGoldKos >= cfg.targetTeamKos) {
        _finishTeamMatch(goldWins: true, timerExpired: false);
      } else if (_teamEmeraldKos >= cfg.targetTeamKos) {
        _finishTeamMatch(goldWins: false, timerExpired: false);
      }
    }
  }

  void _handleShotgunFire(
    OrbEntity shooter,
    Polarity polarity,
    List<double> angles,
    double spawnRadius,
  ) {
    final double sx = shooter.position.x;
    final double sy = shooter.position.y;

    if (identical(shooter, _player)) {
      final int orbCount = angles.length;
      final double scaledAmp =
          orbCount >= 10
              ? 28.0
              : (18.0 + ((orbCount - 1).clamp(0, 9) / 9.0) * 10.0);
      audio.playShotgunFire(volume: 0.92);
      _triggerCameraShake(amplitude: scaledAmp, duration: 0.20);
      haptics.shotgunFire(orbCount);
    } else if (_isNearPlayer(sx, sy, maxDist: 620.0)) {
      audio.playShotgunFire(volume: 0.48);
      _triggerCameraShake(amplitude: 9.0, duration: 0.14);
    }

    for (final angle in angles) {
      final double dx = math.cos(angle);
      final double dy = math.sin(angle);
      final projectile = ShotgunProjectile(
        owner: shooter,
        polarity: polarity,
        startPosition: Vector2(sx + dx * spawnRadius, sy + dy * spawnRadius),
        dirX: dx,
        dirY: dy,
      );
      _projectiles.add(projectile);
      world.add(projectile);
    }

    world.add(
      SparkBurst(
        x: sx,
        y: sy,
        primaryColor: polarity.color,
        secondaryColor: const Color(0xFFFFFFFF),
        count: math.min(20, 6 + angles.length),
        minSpeed: 120,
        maxSpeed: 320,
        duration: 0.30,
        random: _rng,
      ),
    );
  }

  /// Receives normalized virtual joystick movement vector from the HUD overlay.
  void setMoveInput(double x, double y) {
    final currentPlayer = _player;
    if (!isLoaded ||
        _gameState != GameState.playing ||
        _phase != MatchPhase.playing ||
        currentPlayer == null ||
        !currentPlayer.isAlive) {
      return;
    }
    currentPlayer.setMoveInput(x, y);
  }

  /// Flips the player polarity if the cooldown has elapsed.
  void tryFlipPolarity() {
    final currentPlayer = _player;
    if (!isLoaded ||
        _gameState != GameState.playing ||
        _phase != MatchPhase.playing ||
        currentPlayer == null ||
        !currentPlayer.isAlive) {
      return;
    }
    if (currentPlayer.tryFlipPolarity()) {
      polarityNotifier.value = currentPlayer.polarity;
      flipCooldownProgressNotifier.value = 1.0;
      _lastReportedCooldown = 1.0;
      audio.playPolarityFlip();
      haptics.flip();
    }
  }

  /// Updates the SHOTGUN hold/release state from the HUD button.
  void setShotgunHeld(bool held) {
    final currentPlayer = _player;
    if (!isLoaded ||
        _gameState != GameState.playing ||
        _phase != MatchPhase.playing ||
        currentPlayer == null ||
        !currentPlayer.isAlive) {
      return;
    }
    currentPlayer.setShotgunCharging(held);
    if (shotgunHeldNotifier.value != held) {
      shotgunHeldNotifier.value = held;
    }
  }

  @override
  void onRemove() {
    storage.removeListener(_onStorageChanged);
    activeModeNotifier.dispose();
    gameStateNotifier.dispose();
    shopTabNotifier.dispose();
    polarityNotifier.dispose();
    shotgunHeldNotifier.dispose();
    orbCountNotifier.dispose();
    playerScoreNotifier.dispose();
    playerKnockoutsNotifier.dispose();
    hasCrownNotifier.dispose();
    flipCooldownProgressNotifier.dispose();
    matchTimeRemainingNotifier.dispose();
    aliveCountNotifier.dispose();
    survivalWaveNotifier.dispose();
    survivalElapsedNotifier.dispose();
    teamGoldKosNotifier.dispose();
    teamEmeraldKosNotifier.dispose();
    playerRespawnTimerNotifier.dispose();
    leaderboardNotifier.dispose();
    killFeedNotifier.dispose();
    matchResultNotifier.dispose();
    super.onRemove();
  }
}
