import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../game_mode.dart';

/// Identifiers for the three permanent upgrades.
enum UpgradeType {
  startingOrbs,
  spinSpeed,
  magnetRadius,
}

/// Persistent local storage for Orbit Clash economy, stats, upgrades, skins,
/// and user preferences backed by [SharedPreferences].
class StorageService extends ChangeNotifier {
  StorageService._(this._prefs) {
    _load();
  }

  final SharedPreferences _prefs;

  // Keys
  static const String _kCoins = 'coins';
  static const String _kHighScore = 'high_score';
  static const String _kBestRank = 'best_rank';
  static const String _kMatchesPlayed = 'matches_played';

  static const String _kSelectedMode = 'selected_mode';
  static const String _kSurvivalHighScore = 'survival_high_score';
  static const String _kSurvivalBestTime = 'survival_best_time';
  static const String _kSurvivalBestWave = 'survival_best_wave';
  static const String _kTeam5v5Wins = 'team_5v5_wins';
  static const String _kTeam5v5HighScore = 'team_5v5_high_score';

  static const String _kStartingOrbsLevel = 'upgrade_starting_orbs_level';
  static const String _kSpinSpeedLevel = 'upgrade_spin_speed_level';
  static const String _kMagnetRadiusLevel = 'upgrade_magnet_radius_level';

  static const String _kUnlockedSkins = 'unlocked_skins';
  static const String _kEquippedSkin = 'equipped_skin';

  static const String _kPlayerName = 'setting_player_name';
  static const String _kSfxEnabled = 'setting_sfx_enabled';
  static const String _kScreenShakeEnabled = 'setting_screen_shake_enabled';
  static const String _kHapticsEnabled = 'setting_haptics_enabled';
  static const String _kLeftHandedMode = 'setting_left_handed_mode';
  static const String _kBotDifficulty = 'setting_bot_difficulty';

  static const String defaultSkinId = 'classic_neon';
  static const String defaultPlayerName = 'You';

  // Cached in-memory state (instant reads in game loop / UI).
  int _coins = 0;
  int _highScore = 0;
  int _bestRank = 0;
  int _matchesPlayed = 0;

  GameMode _selectedMode = GameMode.battleRoyale;
  int _survivalHighScore = 0;
  double _survivalBestTime = 0.0;
  int _survivalBestWave = 0;
  int _team5v5Wins = 0;
  int _team5v5HighScore = 0;

  int _startingOrbsLevel = 0;
  int _spinSpeedLevel = 0;
  int _magnetRadiusLevel = 0;

  final Set<String> _unlockedSkins = {defaultSkinId};
  String _equippedSkin = defaultSkinId;

  String _playerName = defaultPlayerName;
  bool _sfxEnabled = true;
  bool _screenShakeEnabled = true;
  bool _hapticsEnabled = true;
  bool _leftHandedMode = false;
  int _botDifficulty = kDefaultBotDifficulty;

  /// Initializes [StorageService] before `GameWidget` mounts.
  static Future<StorageService> init() async {
    final prefs = await SharedPreferences.getInstance();
    return StorageService._(prefs);
  }

  void _load() {
    _coins = (_prefs.getInt(_kCoins) ?? 0).clamp(0, 99999999);
    _highScore = (_prefs.getInt(_kHighScore) ?? 0).clamp(0, 99999999);
    _bestRank = (_prefs.getInt(_kBestRank) ?? 0).clamp(0, GameConfig.totalCompetitors);
    _matchesPlayed = (_prefs.getInt(_kMatchesPlayed) ?? 0).clamp(0, 99999999);

    _selectedMode = GameMode.fromId(_prefs.getString(_kSelectedMode));
    _survivalHighScore = (_prefs.getInt(_kSurvivalHighScore) ?? 0).clamp(0, 99999999);
    _survivalBestTime = (_prefs.getDouble(_kSurvivalBestTime) ?? 0.0).clamp(0.0, 9999999.0);
    _survivalBestWave = (_prefs.getInt(_kSurvivalBestWave) ?? 0).clamp(0, 999999);
    _team5v5Wins = (_prefs.getInt(_kTeam5v5Wins) ?? 0).clamp(0, 99999999);
    _team5v5HighScore = (_prefs.getInt(_kTeam5v5HighScore) ?? 0).clamp(0, 99999999);

    _startingOrbsLevel = (_prefs.getInt(_kStartingOrbsLevel) ?? 0).clamp(
      0,
      GameConfig.maxUpgradeLevel,
    );
    _spinSpeedLevel = (_prefs.getInt(_kSpinSpeedLevel) ?? 0).clamp(
      0,
      GameConfig.maxUpgradeLevel,
    );
    _magnetRadiusLevel = (_prefs.getInt(_kMagnetRadiusLevel) ?? 0).clamp(
      0,
      GameConfig.maxUpgradeLevel,
    );

    final savedSkins = _prefs.getStringList(_kUnlockedSkins);
    _unlockedSkins
      ..clear()
      ..add(defaultSkinId);
    if (savedSkins != null) {
      for (final id in savedSkins) {
        if (kCoreSkins.any((s) => s.id == id)) {
          _unlockedSkins.add(id);
        }
      }
    }

    final savedEquipped = _prefs.getString(_kEquippedSkin) ?? defaultSkinId;
    _equippedSkin = _unlockedSkins.contains(savedEquipped)
        ? savedEquipped
        : defaultSkinId;

    final rawName = (_prefs.getString(_kPlayerName) ?? defaultPlayerName).trim();
    _playerName = _sanitizeName(rawName);
    _sfxEnabled = _prefs.getBool(_kSfxEnabled) ?? true;
    _screenShakeEnabled = _prefs.getBool(_kScreenShakeEnabled) ?? true;
    _hapticsEnabled = _prefs.getBool(_kHapticsEnabled) ?? true;
    _leftHandedMode = _prefs.getBool(_kLeftHandedMode) ?? false;
    _botDifficulty = (_prefs.getInt(_kBotDifficulty) ?? kDefaultBotDifficulty)
        .clamp(0, kBotDifficulties.length - 1);
  }

  static String _sanitizeName(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return defaultPlayerName;
    if (trimmed.length > GameConfig.maxPlayerNameLength) {
      return trimmed.substring(0, GameConfig.maxPlayerNameLength);
    }
    return trimmed;
  }

  // --- Economy & Stats Getters ---
  int get coins => _coins;
  int get highScore => _highScore;
  int get bestRank => _bestRank;
  int get matchesPlayed => _matchesPlayed;

  // --- Mode Selection & Per-Mode Stats ---
  GameMode get selectedMode => _selectedMode;
  int get survivalHighScore => _survivalHighScore;
  double get survivalBestTime => _survivalBestTime;
  int get survivalBestWave => _survivalBestWave;
  int get team5v5Wins => _team5v5Wins;
  int get team5v5HighScore => _team5v5HighScore;

  Future<void> setSelectedMode(GameMode mode) async {
    if (mode == _selectedMode) return;
    _selectedMode = mode;
    await _prefs.setString(_kSelectedMode, _selectedMode.id);
    notifyListeners();
  }

  // --- Upgrade Getters ---
  int get startingOrbsLevel => _startingOrbsLevel;
  int get spinSpeedLevel => _spinSpeedLevel;
  int get magnetRadiusLevel => _magnetRadiusLevel;

  int get startingOrbs => GameConfig.startingOrbsTiers[_startingOrbsLevel];
  double get spinSpeedMultiplier => GameConfig.spinSpeedTiers[_spinSpeedLevel];
  double get magnetRadiusMultiplier =>
      GameConfig.magnetRadiusTiers[_magnetRadiusLevel];

  int upgradeLevel(UpgradeType type) => switch (type) {
    UpgradeType.startingOrbs => _startingOrbsLevel,
    UpgradeType.spinSpeed => _spinSpeedLevel,
    UpgradeType.magnetRadius => _magnetRadiusLevel,
  };

  /// Cost to buy the next tier, or `null` if already maxed out.
  int? upgradeCost(UpgradeType type) {
    final level = upgradeLevel(type);
    if (level >= GameConfig.maxUpgradeLevel) return null;
    return GameConfig.upgradeCosts[level];
  }

  // --- Skin Getters ---
  Set<String> get unlockedSkins => Set<String>.unmodifiable(_unlockedSkins);
  String get equippedSkin => _equippedSkin;
  bool isSkinUnlocked(String skinId) => _unlockedSkins.contains(skinId);

  // --- Settings Getters ---
  String get playerName => _playerName;
  bool get sfxEnabled => _sfxEnabled;
  bool get screenShakeEnabled => _screenShakeEnabled;
  bool get hapticsEnabled => _hapticsEnabled;
  bool get leftHandedMode => _leftHandedMode;
  int get botDifficulty => _botDifficulty;
  double get botDifficultyNormalized => _botDifficulty / 4.0;

  // --- Match Result Persistence ---
  Future<({bool isNewHighScore, bool isNewBestRank})> recordMatchResult({
    GameMode mode = GameMode.battleRoyale,
    required int peakScore,
    required int finalRank,
    required int coinsEarned,
    int? waveReached,
    double? timeSurvived,
    bool isVictory = false,
  }) async {
    bool isNewHighScore = false;
    bool isNewBestRank = false;
    final List<Future<bool>> writes = [];

    switch (mode) {
      case GameMode.battleRoyale:
        isNewHighScore = peakScore > _highScore;
        if (isNewHighScore) {
          _highScore = peakScore;
          writes.add(_prefs.setInt(_kHighScore, _highScore));
        }

        isNewBestRank =
            finalRank > 0 && (_bestRank == 0 || finalRank < _bestRank);
        if (isNewBestRank) {
          _bestRank = finalRank;
          writes.add(_prefs.setInt(_kBestRank, _bestRank));
        }

      case GameMode.survival:
        isNewHighScore = peakScore > _survivalHighScore;
        if (isNewHighScore) {
          _survivalHighScore = peakScore;
          writes.add(_prefs.setInt(_kSurvivalHighScore, _survivalHighScore));
        }
        if (timeSurvived != null && timeSurvived > _survivalBestTime) {
          _survivalBestTime = timeSurvived;
          writes.add(_prefs.setDouble(_kSurvivalBestTime, _survivalBestTime));
        }
        if (waveReached != null && waveReached > _survivalBestWave) {
          _survivalBestWave = waveReached;
          writes.add(_prefs.setInt(_kSurvivalBestWave, _survivalBestWave));
        }

      case GameMode.team5v5:
        isNewHighScore = peakScore > _team5v5HighScore;
        if (isNewHighScore) {
          _team5v5HighScore = peakScore;
          writes.add(_prefs.setInt(_kTeam5v5HighScore, _team5v5HighScore));
        }
        if (isVictory) {
          _team5v5Wins += 1;
          writes.add(_prefs.setInt(_kTeam5v5Wins, _team5v5Wins));
        }
    }

    _coins += coinsEarned;
    _matchesPlayed += 1;
    writes.add(_prefs.setInt(_kCoins, _coins));
    writes.add(_prefs.setInt(_kMatchesPlayed, _matchesPlayed));

    await Future.wait(writes);
    notifyListeners();
    return (isNewHighScore: isNewHighScore, isNewBestRank: isNewBestRank);
  }

  // --- Upgrades ---
  Future<bool> purchaseUpgrade(UpgradeType type) async {
    final cost = upgradeCost(type);
    if (cost == null || _coins < cost) return false;

    _coins -= cost;
    switch (type) {
      case UpgradeType.startingOrbs:
        _startingOrbsLevel += 1;
        await _prefs.setInt(_kStartingOrbsLevel, _startingOrbsLevel);
      case UpgradeType.spinSpeed:
        _spinSpeedLevel += 1;
        await _prefs.setInt(_kSpinSpeedLevel, _spinSpeedLevel);
      case UpgradeType.magnetRadius:
        _magnetRadiusLevel += 1;
        await _prefs.setInt(_kMagnetRadiusLevel, _magnetRadiusLevel);
    }
    await _prefs.setInt(_kCoins, _coins);
    notifyListeners();
    return true;
  }

  // --- Skins ---
  Future<bool> purchaseSkin(String skinId) async {
    if (_unlockedSkins.contains(skinId)) return false;
    final def = coreSkinById(skinId);
    if (def.id != skinId || _coins < def.price) return false;

    _coins -= def.price;
    _unlockedSkins.add(skinId);
    _equippedSkin = skinId;

    await Future.wait([
      _prefs.setInt(_kCoins, _coins),
      _prefs.setStringList(_kUnlockedSkins, _unlockedSkins.toList()),
      _prefs.setString(_kEquippedSkin, _equippedSkin),
    ]);
    notifyListeners();
    return true;
  }

  Future<void> equipSkin(String skinId) async {
    if (!_unlockedSkins.contains(skinId) || _equippedSkin == skinId) return;
    _equippedSkin = skinId;
    await _prefs.setString(_kEquippedSkin, _equippedSkin);
    notifyListeners();
  }

  // --- Settings ---
  Future<void> setPlayerName(String name) async {
    final sanitized = _sanitizeName(name);
    if (sanitized == _playerName) return;
    _playerName = sanitized;
    await _prefs.setString(_kPlayerName, _playerName);
    notifyListeners();
  }

  Future<void> setSfxEnabled(bool value) async {
    if (value == _sfxEnabled) return;
    _sfxEnabled = value;
    await _prefs.setBool(_kSfxEnabled, _sfxEnabled);
    notifyListeners();
  }

  Future<void> setScreenShakeEnabled(bool value) async {
    if (value == _screenShakeEnabled) return;
    _screenShakeEnabled = value;
    await _prefs.setBool(_kScreenShakeEnabled, _screenShakeEnabled);
    notifyListeners();
  }

  Future<void> setHapticsEnabled(bool value) async {
    if (value == _hapticsEnabled) return;
    _hapticsEnabled = value;
    await _prefs.setBool(_kHapticsEnabled, _hapticsEnabled);
    notifyListeners();
  }

  Future<void> setLeftHandedMode(bool value) async {
    if (value == _leftHandedMode) return;
    _leftHandedMode = value;
    await _prefs.setBool(_kLeftHandedMode, _leftHandedMode);
    notifyListeners();
  }

  Future<void> setBotDifficulty(int level) async {
    final clamped = level.clamp(0, kBotDifficulties.length - 1);
    if (clamped == _botDifficulty) return;
    _botDifficulty = clamped;
    await _prefs.setInt(_kBotDifficulty, _botDifficulty);
    notifyListeners();
  }

  /// Resets coins, stats, per-mode records, upgrades, and unlocked skins back
  /// to defaults while keeping user settings intact.
  Future<void> resetProgress() async {
    _coins = 0;
    _highScore = 0;
    _bestRank = 0;
    _matchesPlayed = 0;

    _survivalHighScore = 0;
    _survivalBestTime = 0.0;
    _survivalBestWave = 0;
    _team5v5Wins = 0;
    _team5v5HighScore = 0;

    _startingOrbsLevel = 0;
    _spinSpeedLevel = 0;
    _magnetRadiusLevel = 0;

    _unlockedSkins
      ..clear()
      ..add(defaultSkinId);
    _equippedSkin = defaultSkinId;

    await Future.wait([
      _prefs.setInt(_kCoins, _coins),
      _prefs.setInt(_kHighScore, _highScore),
      _prefs.setInt(_kBestRank, _bestRank),
      _prefs.setInt(_kMatchesPlayed, _matchesPlayed),
      _prefs.setInt(_kSurvivalHighScore, _survivalHighScore),
      _prefs.setDouble(_kSurvivalBestTime, _survivalBestTime),
      _prefs.setInt(_kSurvivalBestWave, _survivalBestWave),
      _prefs.setInt(_kTeam5v5Wins, _team5v5Wins),
      _prefs.setInt(_kTeam5v5HighScore, _team5v5HighScore),
      _prefs.setInt(_kStartingOrbsLevel, _startingOrbsLevel),
      _prefs.setInt(_kSpinSpeedLevel, _spinSpeedLevel),
      _prefs.setInt(_kMagnetRadiusLevel, _magnetRadiusLevel),
      _prefs.setStringList(_kUnlockedSkins, _unlockedSkins.toList()),
      _prefs.setString(_kEquippedSkin, _equippedSkin),
    ]);
    notifyListeners();
  }
}
