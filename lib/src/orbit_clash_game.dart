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
import 'services/audio_service.dart';
import 'services/haptic_service.dart';
import 'services/storage_service.dart';

/// Top-level app/game state machine (matches AGENTS.md spec).
enum GameState { menu, playing, paused, results }

/// Internal sub-phase used during active match ending delay.
enum MatchPhase { playing, ending, finished }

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
  });

  final String name;
  final int score;
  final int orbCount;
  final int knockouts;
  final Polarity polarity;
  final bool isPlayer;
  final bool hasCrown;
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
}

/// Main Flame game coordinating the menu backdrop, 16-player (1 player + 15
/// bots) arena, shrinking danger zone, 90-second match loop, leaderboard,
/// persistence, and HUD overlays.
class OrbitClashGame extends FlameGame {
  OrbitClashGame({
    required this.storage,
    required this.audio,
    required this.haptics,
  }) : super(
         world: World(),
         camera: CameraComponent(),
       ) {
    storage.addListener(_onStorageChanged);
  }

  final StorageService storage;
  final AudioService audio;
  final HapticService haptics;
  final math.Random _rng = math.Random();

  DangerZone? _dangerZone;
  OrbEntity? _player;
  OrbEntity? get player => _player;

  final List<OrbEntity> _entities = [];
  final List<OrbEntity> _aliveScratch = [];
  final List<BotController> _botControllers = [];
  final List<LooseOrb> _looseOrbs = [];
  final List<ShotgunProjectile> _projectiles = [];

  GameState _gameState = GameState.menu;
  GameState get gameState => _gameState;

  MatchPhase _phase = MatchPhase.finished;
  double _matchTimeRemaining = GameConfig.matchDuration;
  double _matchEndDelayTimer = 0.0;
  MatchResult? _pendingResult;

  double _menuTime = 0.0;
  double _hitStopTimer = 0.0;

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
  final ValueNotifier<bool> hasCrownNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<double> flipCooldownProgressNotifier =
      ValueNotifier<double>(0.0);
  final ValueNotifier<double> matchTimeRemainingNotifier =
      ValueNotifier<double>(GameConfig.matchDuration);
  final ValueNotifier<int> aliveCountNotifier = ValueNotifier<int>(
    GameConfig.totalCompetitors,
  );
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
    _hitStopTimer = 0.0;
    _clearCameraShake();
    gameStateNotifier.value = GameState.menu;
    _dangerZone?.isActive = false;
    _dangerZone?.reset();
    _pendingResult = null;
    killFeedNotifier.value = null;
    matchResultNotifier.value = null;
    shotgunHeldNotifier.value = false;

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

  void _setupMatchEntities() {
    _phase = MatchPhase.playing;
    _matchTimeRemaining = GameConfig.matchDuration;
    _matchEndDelayTimer = 0.0;
    _pendingResult = null;
    _replenishTimer = 0.0;
    _leaderboardTimer = 0.0;
    _killFeedTimer = 0.0;
    _lastReportedSeconds = GameConfig.matchDuration.ceil();
    _lastReportedCooldown = 0.0;

    _dangerZone?.reset();

    // Pick shuffled bot names for fresh matches.
    final botNames = List<String>.from(kScavengerHunterNames)..shuffle(_rng);
    final bossNames = List<String>.from(kBossNames)..shuffle(_rng);
    int nameIdx = 0;

    // 1. Player spawns safely on a mid-ring inside the arena with persisted
    //    name, upgrade bonuses, and equipped procedural skin.
    final double playerAngle = _rng.nextDouble() * math.pi * 2.0;
    const double playerRingR = 660.0;
    final int startingOrbs = storage.startingOrbs;
    late final OrbEntity newPlayer;
    newPlayer = OrbEntity(
      name: storage.playerName,
      startPosition: Vector2(
        GameConfig.arenaCenterX + math.cos(playerAngle) * playerRingR,
        GameConfig.arenaCenterY + math.sin(playerAngle) * playerRingR,
      ),
      initialPolarity: Polarity.cyan,
      initialOrbCount: startingOrbs,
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

    // 2. Spawn 3 Boss Giants near the arena center with golden Crowns & 10 orbs.
    final double bossBaseAngle = _rng.nextDouble() * math.pi * 2.0;
    for (int i = 0; i < GameConfig.bossBotCount; i++) {
      final double a = bossBaseAngle + (math.pi * 2.0 * i) / GameConfig.bossBotCount;
      final double dist = 250.0 + _rng.nextDouble() * 140.0;
      final boss = OrbEntity(
        name: bossNames[i % bossNames.length],
        startPosition: Vector2(
          GameConfig.arenaCenterX + math.cos(a) * dist,
          GameConfig.arenaCenterY + math.sin(a) * dist,
        ),
        initialPolarity: i.isEven ? Polarity.magenta : Polarity.cyan,
        radius: GameConfig.bossRadius,
        isBot: true,
        isBoss: true,
        hasCrown: true,
        skinId: _randomBotSkin(),
        baseSpeedMultiplier: GameConfig.bossSpeedMultiplier,
        turnAcceleration: GameConfig.bossTurnAcceleration,
        turnDeceleration: GameConfig.bossTurnDeceleration,
        initialOrbCount: GameConfig.bossStartingOrbs,
        immunityTimer: GameConfig.spawnImmunityDuration,
        onFireShotgun: _handleShotgunFire,
      );
      world.add(boss);
      _entities.add(boss);
      _botControllers.add(
        BotController(
          entity: boss,
          archetype: BotArchetype.boss,
          random: _rng,
        ),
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

      final bot = OrbEntity(
        name: botNames[nameIdx++ % botNames.length],
        startPosition: Vector2(x, y),
        initialPolarity: _rng.nextBool() ? Polarity.cyan : Polarity.magenta,
        isBot: true,
        skinId: _randomBotSkin(),
        initialOrbCount: GameConfig.playerStartingOrbs,
        immunityTimer: GameConfig.spawnImmunityDuration,
        onFireShotgun: _handleShotgunFire,
      );
      world.add(bot);
      _entities.add(bot);
      _botControllers.add(
        BotController(
          entity: bot,
          archetype: archetypes[i],
          random: _rng,
        ),
      );
    }

    // 4. Spawn 70 loose orbs across the arena (50% Cyan, 50% Magenta).
    for (int i = 0; i < GameConfig.maxLooseOrbs; i++) {
      _spawnLooseOrbAtRandom(i.isEven ? Polarity.cyan : Polarity.magenta);
    }

    // Sync HUD notifiers immediately after assigning _player.
    polarityNotifier.value = newPlayer.polarity;
    shotgunHeldNotifier.value = false;
    orbCountNotifier.value = newPlayer.orbCount;
    hasCrownNotifier.value = newPlayer.hasCrown;
    flipCooldownProgressNotifier.value = 0.0;
    matchTimeRemainingNotifier.value = _matchTimeRemaining;
    aliveCountNotifier.value = _countAlive();
    killFeedNotifier.value = null;
    matchResultNotifier.value = null;
    _refreshLeaderboard();
  }

  /// Starts a fresh match from the menu, pause modal, or results screen.
  void startMatch() {
    playUiTap();
    resumeEngine();
    _clearWorldObjects();
    _hitStopTimer = 0.0;
    _clearCameraShake();

    _dangerZone?.isActive = true;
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
    overlays.remove(GameConfig.helpOverlayId);
    overlays.remove(GameConfig.settingsOverlayId);
    overlays.remove(GameConfig.shopOverlayId);
    overlays.remove(GameConfig.storeOverlayId);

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
    overlays.remove(GameConfig.helpOverlayId);
    overlays.remove(GameConfig.settingsOverlayId);
    overlays.remove(GameConfig.shopOverlayId);
    overlays.remove(GameConfig.storeOverlayId);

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

  void openStore() {
    playUiTap();
    if (!overlays.isActive(GameConfig.storeOverlayId)) {
      overlays.add(GameConfig.storeOverlayId);
    }
  }

  void closeStore() {
    playUiTap();
    overlays.remove(GameConfig.storeOverlayId);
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
    // Undo previously applied tremor before FollowBehavior or hit-stop runs so
    // the base camera position never drifts or cancels the shake offset.
    _removeAppliedShake();

    // Brief 45ms hit-stop freeze on knockouts involving the player.
    if (_hitStopTimer > 0.0) {
      _hitStopTimer = math.max(0.0, _hitStopTimer - dt);
      _applyCameraShake(dt);
      return;
    }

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

    if (_phase == MatchPhase.ending) {
      _matchEndDelayTimer -= dt;
      _applyCameraShake(dt);
      if (_matchEndDelayTimer <= 0) {
        _phase = MatchPhase.finished;
        _gameState = GameState.results;
        gameStateNotifier.value = GameState.results;
        matchResultNotifier.value = _pendingResult;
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

    // 1. Update match countdown timer (notify UI only when displayed second changes).
    _matchTimeRemaining = math.max(0.0, _matchTimeRemaining - dt);
    final int displaySeconds = _matchTimeRemaining.ceil();
    if (displaySeconds != _lastReportedSeconds) {
      _lastReportedSeconds = displaySeconds;
      matchTimeRemainingNotifier.value = _matchTimeRemaining;
    }

    // 2. Drive all 15 AI bots.
    for (final bot in _botControllers) {
      bot.update(
        dt,
        allEntities: _entities,
        looseOrbs: _looseOrbs,
        zone: zone,
      );
    }

    // 3. Apply shrinking Danger Zone drain (1 orb/s; eliminated at 0 orbs).
    _updateDangerZoneDamage(dt);

    // 4. Replenish loose orbs up to 70 (keeping them inside the safe zone).
    _updateLooseOrbReplenish(dt);

    // 5. Resolve collisions.
    _resolveLooseOrbInteractions(dt);
    _resolveEntityPairInteractions();
    _resolveProjectileCollisions();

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

    final double progress = currentPlayer.flipCooldownRemaining / GameConfig.flipCooldown;
    final double clampedProgress = progress.clamp(0.0, 1.0);
    if ((clampedProgress - _lastReportedCooldown).abs() > 0.05 ||
        (clampedProgress == 0.0 && _lastReportedCooldown != 0.0)) {
      _lastReportedCooldown = clampedProgress;
      flipCooldownProgressNotifier.value = clampedProgress;
    }

    // Apply decaying camera shake AFTER FollowBehavior updated viewfinder.
    _applyCameraShake(dt);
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
    if (currentPlayer == null || !currentPlayer.isAlive) {
      // Handled inside _eliminateEntity.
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
  }

  MatchResult _buildFrozenResult({
    required OrbEntity player,
    required int finalRank,
    required bool isVictory,
    required bool wonByLastStanding,
    required bool timerExpired,
  }) {
    player.syncPeakScore();
    final int prevHighScore = storage.highScore;
    final int prevBestRank = storage.bestRank;
    final bool isNewBest = player.peakScore > prevHighScore;
    final int updatedHighScore = isNewBest ? player.peakScore : prevHighScore;
    final bool isNewBestRank =
        finalRank > 0 && (prevBestRank == 0 || finalRank < prevBestRank);
    final int updatedBestRank = isNewBestRank ? finalRank : prevBestRank;

    final int placementCoins = GameConfig.placementCoinReward(finalRank);
    final int koCoins = player.knockouts * GameConfig.coinsPerKo;
    final int totalCoinsEarned = placementCoins + koCoins;

    unawaited(
      storage.recordMatchResult(
        peakScore: player.peakScore,
        finalRank: finalRank,
        coinsEarned: totalCoinsEarned,
      ),
    );

    return MatchResult(
      isVictory: isVictory,
      wonByLastStanding: wonByLastStanding,
      timerExpired: timerExpired,
      finalRank: finalRank,
      peakScore: player.peakScore,
      highScore: updatedHighScore,
      isNewHighScore: isNewBest,
      bestRank: updatedBestRank,
      isNewBestRank: isNewBestRank,
      knockouts: player.knockouts,
      timeSurvived: player.survivalTime,
      placementCoins: placementCoins,
      koCoins: koCoins,
      totalCoinsEarned: totalCoinsEarned,
    );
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
    _aliveScratch.clear();
    for (int i = 0; i < _entities.length; i++) {
      final e = _entities[i];
      if (e.isAlive) _aliveScratch.add(e);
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
            p.isPlayer != identical(e, _player)) {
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
          isPlayer: identical(e, _player),
          hasCrown: e.hasCrown,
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
    for (final orb in _looseOrbs) {
      if (orb.isCollected || orb.isRemoved) continue;
      if (zone.isOutsideWithMargin(orb.position.x, orb.position.y, -140.0)) {
        orb.isCollected = true;
        orb.removeFromParent();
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
      _spawnLooseOrbAtRandom(spawnPolarity, insideSafeZone: true);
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
        bool knockedOut = false;

        // While either entity has spawn immunity, skip all offensive clashes,
        // steals, knockbacks, and KOs (keep soft core separation below).
        if (!eitherImmune) {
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
    // victim.isAlive is already false, so alive + 1 is victim's exact placement.
    final int rank = _countAlive() + 1;

    final OrbEntity? killer =
        (directKiller != null && directKiller.id != victim.id)
        ? directKiller
        : (victim.lastHitTimer > 0 && victim.lastHitBy?.id != victim.id
              ? victim.lastHitBy
              : null);
    final bool byZoneKnock = directKiller == null && killer != null;

    // Apply killer credit, happy/smug eyes, and peakScore BEFORE freezing MatchResult.
    if (killer != null) {
      killer.knockouts += 1;
      killer.triggerHappyEyes(duration: 1.2);
      killer.syncPeakScore();
    }

    // Freeze the player's MatchResult snapshot BEFORE clearing orbitingOrbs,
    // spawning explosion orbs, or recalculating the live leaderboard.
    final currentPlayer = _player;
    final bool isPlayerEliminated =
        currentPlayer != null && victim.id == currentPlayer.id;
    final MatchResult? frozenPlayerResult = isPlayerEliminated
        ? _buildFrozenResult(
            player: currentPlayer,
            finalRank: rank,
            isVictory: false,
            wonByLastStanding: false,
            timerExpired: false,
          )
        : null;

    victim.eliminate(rank: rank);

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

    // Drop 14 loose orbs for Boss Giants, 8 for regular cores.
    final int dropCount = wasBoss
        ? GameConfig.bossKnockoutLooseOrbCount
        : GameConfig.knockoutLooseOrbCount;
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

    // Knockout juice: audio (proximity gated), heavy double-thump haptics,
    // high-impact world-space shake & 45ms hit-stop.
    final bool playerKill = killer != null && identical(killer, _player);
    if (playerKill || isPlayerEliminated) {
      final bool isBossOrPlayerDeath = wasBoss || isPlayerEliminated;
      audio.playKnockout(volume: 1.0);
      _triggerCameraShake(
        amplitude: isBossOrPlayerDeath ? 44.0 : 30.0,
        duration: isBossOrPlayerDeath ? 0.42 : 0.28,
      );
      _hitStopTimer = 0.045;
      haptics.knockout(isBossOrPlayerDeath: isBossOrPlayerDeath);
    } else if (_isNearPlayer(x, y, maxDist: 720.0)) {
      audio.playKnockout(volume: 0.56);
      _triggerCameraShake(
        amplitude: wasBoss ? 22.0 : 14.0,
        duration: wasBoss ? 0.26 : 0.18,
      );
    }

    if (frozenPlayerResult != null) {
      hasCrownNotifier.value = false;
      shotgunHeldNotifier.value = false;
      _finishWithResult(frozenPlayerResult);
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
        currentPlayer == null) {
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
        currentPlayer == null) {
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
        currentPlayer == null) {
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
    gameStateNotifier.dispose();
    shopTabNotifier.dispose();
    polarityNotifier.dispose();
    shotgunHeldNotifier.dispose();
    orbCountNotifier.dispose();
    hasCrownNotifier.dispose();
    flipCooldownProgressNotifier.dispose();
    matchTimeRemainingNotifier.dispose();
    aliveCountNotifier.dispose();
    leaderboardNotifier.dispose();
    killFeedNotifier.dispose();
    matchResultNotifier.dispose();
    super.onRemove();
  }
}
