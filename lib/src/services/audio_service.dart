import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'storage_service.dart';

/// Looping procedural neon background music tracks matched to each screen/mode.
enum BgmTrack {
  menu('menu'),
  battleRoyale('battle_royale'),
  survival('survival'),
  team5v5('team_5v5');

  const BgmTrack(this.key);
  final String key;
}

enum _SfxId {
  orbPickup('orb_pickup', highPriority: false),
  polarityFlip('polarity_flip', highPriority: true),
  orbClash('orb_clash', highPriority: false),
  orbSteal('orb_steal', highPriority: false),
  shotgunFire('shotgun_fire', highPriority: true),
  knockout('knockout', highPriority: true),
  uiTap('ui_tap', highPriority: false);

  const _SfxId(this.fileKey, {required this.highPriority});
  final String fileKey;
  final bool highPriority;
}

/// Zero-asset synthesized retro arcade audio engine.
///
/// Synthesizes all 7 crisp 16-bit mono PCM WAV buffers once during [init],
/// writes them once to `Directory.systemTemp`, and delegates playback on
/// Android to a native `SoundPool` running on a dedicated background
/// `HandlerThread` (`orbit_clash/feedback`) — zero `audioplayers` churn and
/// zero UI-thread audio stalls.
class AudioService {
  AudioService({required this.storage}) {
    _lastMusicEnabled = storage.musicEnabled;
    storage.addListener(_onStorageChanged);
  }

  final StorageService storage;

  static const MethodChannel _channel = MethodChannel('orbit_clash/feedback');
  static const int _sampleRate = 44100;
  static const double _bgmVolumeNormal = 0.36;
  static const double _bgmVolumeDucked = 0.13;
  static const String _bgmCacheVersion = 'v3';

  // Per-sound throttles (ms).
  static const int _pickupThrottleMs = 60;
  static const int _clashThrottleMs = 45;
  static const int _stealThrottleMs = 80;
  static const int _uiTapThrottleMs = 30;

  // Global burst coalescing: max 2 low-priority SFX inside any 20ms window.
  // High-priority events (knockout, shotgunFire, polarityFlip) always preempt.
  static const int _burstWindowMs = 20;
  static const int _maxBurstCount = 2;

  bool _initialized = false;
  bool _disposed = false;
  bool _nativeReady = false;
  bool _bgmInitStarted = false;
  bool _bgmReady = false;
  bool _adPaused = false;
  bool _appBackgrounded = false;
  bool _lastMusicEnabled = true;

  BgmTrack? _activeBgmTrack;
  bool _bgmDucked = false;

  bool get _isSystemPaused => _adPaused || _appBackgrounded;

  int _lastPickupMs = 0;
  int _lastClashMs = 0;
  int _lastStealMs = 0;
  int _lastUiTapMs = 0;
  int _burstWindowStartMs = 0;
  int _burstCount = 0;

  bool get _isAndroidNative => !kIsWeb && Platform.isAndroid;

  /// Synthesizes all 7 PCM WAV files once and preloads them into Android's
  /// background `SoundPool`.
  Future<void> init() async {
    if (_initialized || _disposed) return;
    _initialized = true;

    if (!_isAndroidNative) {
      // Non-Android / web platforms no-op cleanly without crashing.
      return;
    }

    final Map<_SfxId, Uint8List> buffers = {
      _SfxId.orbPickup: _buildOrbPickup(),
      _SfxId.polarityFlip: _buildPolarityFlip(),
      _SfxId.orbClash: _buildOrbClash(),
      _SfxId.orbSteal: _buildOrbSteal(),
      _SfxId.shotgunFire: _buildShotgunFire(),
      _SfxId.knockout: _buildKnockout(),
      _SfxId.uiTap: _buildUiTap(),
    };

    final String tempDirPath = Directory.systemTemp.path;
    final Map<String, String> soundPaths = {};

    for (final entry in buffers.entries) {
      final id = entry.key;
      final String filePath = '$tempDirPath/orbit_clash_sfx_${id.fileKey}.wav';
      try {
        await File(filePath).writeAsBytes(entry.value, flush: true);
        soundPaths[id.fileKey] = filePath;
      } catch (e) {
        if (kDebugMode) {
          debugPrint('AudioService failed writing ${id.fileKey}: $e');
        }
      }
    }

    if (soundPaths.isEmpty) return;

    try {
      await _channel.invokeMethod<void>('initAudio', soundPaths);
      _nativeReady = true;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('AudioService initAudio failed: $e');
      }
    }

    // Synthesize / load BGM loops completely off the UI isolate after SFX init returns.
    unawaited(_initBgmAsync());
  }

  Future<void> _initBgmAsync() async {
    if (_bgmInitStarted || _disposed || !_isAndroidNative) return;
    _bgmInitStarted = true;

    final String tempDirPath = Directory.systemTemp.path;
    final Map<String, String> bgmPaths = <String, String>{};
    final List<String> missingKeys = <String>[];

    for (final track in BgmTrack.values) {
      final String path = _bgmFilePath(tempDirPath, track.key);
      bgmPaths[track.key] = path;
      try {
        final file = File(path);
        if (!await file.exists() || await file.length() <= 44) {
          missingKeys.add(track.key);
        }
      } catch (_) {
        missingKeys.add(track.key);
      }
    }

    if (missingKeys.isNotEmpty) {
      try {
        final List<String> okKeys = await Isolate.run<List<String>>(
          () => _synthesizeAndWriteBgmTracks(tempDirPath, missingKeys),
        );
        final okSet = okKeys.toSet();
        bgmPaths.removeWhere(
          (key, _) => missingKeys.contains(key) && !okSet.contains(key),
        );
      } catch (e) {
        if (kDebugMode) {
          debugPrint('AudioService BGM isolate synthesis failed: $e');
        }
        return;
      }
    }

    if (_disposed || bgmPaths.isEmpty) return;

    try {
      await _channel.invokeMethod<void>('initBgm', bgmPaths);
      _bgmReady = true;
      final track = _activeBgmTrack;
      if (track != null && storage.musicEnabled && !_isSystemPaused) {
        _sendPlayBgm(track, ducked: _bgmDucked);
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('AudioService initBgm failed: $e');
      }
    }
  }

  static String _bgmFilePath(String dirPath, String key) =>
      '$dirPath/orbit_clash_bgm_${_bgmCacheVersion}_$key.wav';

  void _onStorageChanged() {
    if (_disposed) return;
    if (storage.musicEnabled != _lastMusicEnabled) {
      _lastMusicEnabled = storage.musicEnabled;
      syncMusicPreference();
    }
  }

  /// Immediately applies the current [StorageService.musicEnabled] preference.
  void syncMusicPreference() {
    if (_disposed) return;
    _lastMusicEnabled = storage.musicEnabled;
    if (!_bgmReady) return;
    if (!storage.musicEnabled) {
      _sendStopBgm();
      return;
    }
    final track = _activeBgmTrack;
    if (track != null && !_isSystemPaused) {
      _sendPlayBgm(track, ducked: _bgmDucked);
    }
  }

  /// Starts (or smoothly crossfades to) [track]. Safe to call before BGM init finishes.
  void playBgm(BgmTrack track, {bool ducked = false}) {
    _activeBgmTrack = track;
    _bgmDucked = ducked;
    if (_disposed || !_bgmReady || !storage.musicEnabled || _isSystemPaused) {
      return;
    }
    _sendPlayBgm(track, ducked: ducked);
  }

  /// Smoothly ducks BGM during Pause / Results / Revive overlays so SFX stand out.
  void setBgmDucked(bool ducked) {
    if (_bgmDucked == ducked) return;
    _bgmDucked = ducked;
    if (_disposed || !_bgmReady || !storage.musicEnabled || _isSystemPaused) {
      return;
    }
    final double vol = ducked ? _bgmVolumeDucked : _bgmVolumeNormal;
    unawaited(
      _channel
          .invokeMethod<void>('setBgmVolume', <String, Object>{'volume': vol})
          .catchError((Object e) {
            if (kDebugMode) {
              debugPrint('AudioService setBgmVolume failed: $e');
            }
          }),
    );
  }

  /// Smoothly fades out and stops active background music.
  void stopBgm() {
    _activeBgmTrack = null;
    if (_disposed || !_bgmReady) return;
    _sendStopBgm();
  }

  void _sendPlayBgm(BgmTrack track, {required bool ducked}) {
    final double vol = ducked ? _bgmVolumeDucked : _bgmVolumeNormal;
    unawaited(
      _channel
          .invokeMethod<void>('playBgm', <String, Object>{
            'id': track.key,
            'volume': vol,
          })
          .catchError((Object e) {
            if (kDebugMode) {
              debugPrint('AudioService playBgm failed for ${track.key}: $e');
            }
          }),
    );
  }

  void _sendStopBgm() {
    unawaited(
      _channel.invokeMethod<void>('stopBgm').catchError((Object e) {
        if (kDebugMode) {
          debugPrint('AudioService stopBgm failed: $e');
        }
      }),
    );
  }

  /// Short bright rising blip (throttled to at most once every 60ms).
  void playOrbPickup() {
    if (!_canPlay()) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastPickupMs < _pickupThrottleMs) return;
    if (!_allowBurst(_SfxId.orbPickup, now)) return;
    _lastPickupMs = now;
    _fire(_SfxId.orbPickup, volume: 0.65);
  }

  /// Snappy frequency sweep for Cyan <-> Magenta polarity flip.
  void playPolarityFlip() {
    if (!_canPlay()) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    _allowBurst(_SfxId.polarityFlip, now);
    _fire(_SfxId.polarityFlip, volume: 0.78);
  }

  /// Metallic spark ping for opposite-polarity ring orb clash.
  void playOrbClash() {
    if (!_canPlay()) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastClashMs < _clashThrottleMs) return;
    if (!_allowBurst(_SfxId.orbClash, now)) return;
    _lastClashMs = now;
    _fire(_SfxId.orbClash, volume: 0.72);
  }

  /// Quick two-note chime for same-polarity orb steal.
  void playOrbSteal() {
    if (!_canPlay()) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastStealMs < _stealThrottleMs) return;
    if (!_allowBurst(_SfxId.orbSteal, now)) return;
    _lastStealMs = now;
    _fire(_SfxId.orbSteal, volume: 0.78);
  }

  /// Punchy low-to-high burst for Ring Shotgun release.
  void playShotgunFire({double volume = 0.92}) {
    if (!_canPlay()) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    _allowBurst(_SfxId.shotgunFire, now);
    _fire(_SfxId.shotgunFire, volume: volume);
  }

  /// Satisfying bass pop + sparkle chime for entity knockouts.
  void playKnockout({double volume = 1.0}) {
    if (!_canPlay()) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    _allowBurst(_SfxId.knockout, now);
    _fire(_SfxId.knockout, volume: volume);
  }

  /// Subtle crisp menu/button click.
  void playUiTap() {
    if (!_canPlay()) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastUiTapMs < _uiTapThrottleMs) return;
    if (!_allowBurst(_SfxId.uiTap, now)) return;
    _lastUiTapMs = now;
    _fire(_SfxId.uiTap, volume: 0.60);
  }

  bool _canPlay() =>
      !_disposed && !_isSystemPaused && _nativeReady && storage.sfxEnabled;

  /// Pauses active SFX & BGM when the app leaves the foreground; resumes when returning
  /// (unless a fullscreen ad is still active or music is disabled).
  void setAppBackgrounded(bool backgrounded) {
    if (_appBackgrounded == backgrounded) return;
    final bool wasPaused = _isSystemPaused;
    _appBackgrounded = backgrounded;
    final bool nowPaused = _isSystemPaused;
    _applySystemPauseTransition(wasPaused: wasPaused, nowPaused: nowPaused);
  }

  /// Pauses active SoundPool streams & BGM and gates new SFX while a fullscreen ad is open.
  void pauseForAd() {
    if (_adPaused) return;
    final bool wasPaused = _isSystemPaused;
    _adPaused = true;
    final bool nowPaused = _isSystemPaused;
    _applySystemPauseTransition(wasPaused: wasPaused, nowPaused: nowPaused);
  }

  /// Resumes SoundPool streams & BGM after a fullscreen ad closes (if app is foregrounded).
  void resumeAfterAd() {
    if (!_adPaused) return;
    final bool wasPaused = _isSystemPaused;
    _adPaused = false;
    final bool nowPaused = _isSystemPaused;
    _applySystemPauseTransition(wasPaused: wasPaused, nowPaused: nowPaused);
  }

  void _applySystemPauseTransition({
    required bool wasPaused,
    required bool nowPaused,
  }) {
    if (_disposed || (!_nativeReady && !_bgmReady) || wasPaused == nowPaused) {
      return;
    }
    if (nowPaused) {
      unawaited(
        _channel.invokeMethod<void>('pauseAudio').catchError((Object e) {
          if (kDebugMode) {
            debugPrint('AudioService pauseAudio failed: $e');
          }
        }),
      );
    } else {
      unawaited(
        _channel.invokeMethod<void>('resumeAudio').catchError((Object e) {
          if (kDebugMode) {
            debugPrint('AudioService resumeAudio failed: $e');
          }
        }),
      );
      if (storage.musicEnabled && _bgmReady && _activeBgmTrack != null) {
        _sendPlayBgm(_activeBgmTrack!, ducked: _bgmDucked);
      }
    }
  }

  /// Allows up to 2 SFX per 20ms window; high-priority sounds always preempt.
  bool _allowBurst(_SfxId id, int nowMs) {
    if (nowMs - _burstWindowStartMs >= _burstWindowMs) {
      _burstWindowStartMs = nowMs;
      _burstCount = 0;
    }
    if (!id.highPriority && _burstCount >= _maxBurstCount) {
      return false;
    }
    _burstCount += 1;
    return true;
  }

  void _fire(_SfxId id, {required double volume}) {
    final double clampedVol = volume.clamp(0.0, 1.0);
    unawaited(
      _channel
          .invokeMethod<void>('playSfx', <String, Object>{
            'id': id.fileKey,
            'volume': clampedVol,
          })
          .catchError((Object e) {
            if (kDebugMode) {
              debugPrint('AudioService playSfx failed for ${id.fileKey}: $e');
            }
          }),
    );
  }

  /// Releases the native background `SoundPool` and `MediaPlayer`.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    storage.removeListener(_onStorageChanged);
    final bool shouldDisposeNative = _nativeReady || _bgmReady;
    _nativeReady = false;
    _bgmReady = false;
    if (!shouldDisposeNative) return;
    try {
      await _channel.invokeMethod<void>('disposeAudio');
    } catch (e) {
      if (kDebugMode) {
        debugPrint('AudioService disposeAudio failed: $e');
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Retro PCM WAV Synthesis Helpers (16-bit mono @ 44,100 Hz, ~0.82 peak gain)
  // ---------------------------------------------------------------------------

  static Uint8List _encodeWav(Float64List samples) {
    final int numSamples = samples.length;
    final int dataSize = numSamples * 2;
    final byteData = ByteData(44 + dataSize);

    // RIFF header
    byteData.setUint8(0, 0x52); // R
    byteData.setUint8(1, 0x49); // I
    byteData.setUint8(2, 0x46); // F
    byteData.setUint8(3, 0x46); // F
    byteData.setUint32(4, 36 + dataSize, Endian.little);
    byteData.setUint8(8, 0x57); // W
    byteData.setUint8(9, 0x41); // A
    byteData.setUint8(10, 0x56); // V
    byteData.setUint8(11, 0x45); // E

    // fmt chunk
    byteData.setUint8(12, 0x66); // f
    byteData.setUint8(13, 0x6D); // m
    byteData.setUint8(14, 0x74); // t
    byteData.setUint8(15, 0x20); // space
    byteData.setUint32(16, 16, Endian.little); // PCM chunk size
    byteData.setUint16(20, 1, Endian.little); // AudioFormat = PCM
    byteData.setUint16(22, 1, Endian.little); // Mono
    byteData.setUint32(24, _sampleRate, Endian.little);
    byteData.setUint32(28, _sampleRate * 2, Endian.little); // ByteRate
    byteData.setUint16(32, 2, Endian.little); // BlockAlign
    byteData.setUint16(34, 16, Endian.little); // BitsPerSample

    // data chunk
    byteData.setUint8(36, 0x64); // d
    byteData.setUint8(37, 0x61); // a
    byteData.setUint8(38, 0x74); // t
    byteData.setUint8(39, 0x61); // a
    byteData.setUint32(40, dataSize, Endian.little);

    double maxAbs = 0.0;
    for (int i = 0; i < numSamples; i++) {
      final a = samples[i].abs();
      if (a > maxAbs) maxAbs = a;
    }
    final double scale = maxAbs > 0.001 ? (0.82 / maxAbs) : 1.0;

    for (int i = 0; i < numSamples; i++) {
      final double normalized = (samples[i] * scale).clamp(-1.0, 1.0);
      byteData.setInt16(
        44 + i * 2,
        (normalized * 32767.0).round(),
        Endian.little,
      );
    }
    return byteData.buffer.asUint8List();
  }

  static double _triangle(double phase) {
    final double t = phase / (math.pi * 2.0);
    return 4.0 * (t - (t + 0.5).floor()).abs() - 1.0;
  }

  /// Short bright rising blip (~72ms).
  static Uint8List _buildOrbPickup() {
    const double duration = 0.072;
    final int count = (_sampleRate * duration).round();
    final samples = Float64List(count);
    double phase = 0.0;

    for (int i = 0; i < count; i++) {
      final double u = i / count;
      final double freq = 620.0 + 720.0 * math.pow(u, 0.72);
      phase += (math.pi * 2.0 * freq) / _sampleRate;
      final double attack = math.min(1.0, u / 0.06);
      final double decay = math.exp(-u * 3.8);
      final double s = math.sin(phase) * 0.70 + _triangle(phase * 2.0) * 0.25;
      samples[i] = s * attack * decay;
    }
    return _encodeWav(samples);
  }

  /// Snappy upward-snap sweep with crisp harmonic edge (~115ms).
  static Uint8List _buildPolarityFlip() {
    const double duration = 0.115;
    final int count = (_sampleRate * duration).round();
    final samples = Float64List(count);
    double phase = 0.0;
    double subPhase = 0.0;

    for (int i = 0; i < count; i++) {
      final double u = i / count;
      final double freq =
          360.0 + 780.0 * (u < 0.65 ? u / 0.65 : 1.0 - (u - 0.65) * 0.40);
      phase += (math.pi * 2.0 * freq) / _sampleRate;
      subPhase += (math.pi * 2.0 * (freq * 0.5)) / _sampleRate;
      final double attack = math.min(1.0, u / 0.04);
      final double env = attack * math.exp(-u * 3.2);
      final double wave =
          _triangle(phase) * 0.56 +
          math.sin(subPhase) * 0.30 +
          math.sin(phase * 2.0) * 0.18;
      samples[i] = wave * env;
    }
    return _encodeWav(samples);
  }

  /// Metallic spark ping (~98ms).
  static Uint8List _buildOrbClash() {
    const double duration = 0.098;
    final int count = (_sampleRate * duration).round();
    final samples = Float64List(count);
    final rng = math.Random(42);
    double p1 = 0.0;
    double p2 = 0.0;

    for (int i = 0; i < count; i++) {
      final double u = i / count;
      final double f1 = 1320.0 - 240.0 * u;
      final double f2 = 2110.0 - 360.0 * u;
      p1 += (math.pi * 2.0 * f1) / _sampleRate;
      p2 += (math.pi * 2.0 * f2) / _sampleRate;
      final double ringEnv = math.exp(-u * 5.6);
      final double noiseEnv = math.exp(-u * 18.0);
      final double noise = (rng.nextDouble() * 2.0 - 1.0) * noiseEnv * 0.55;
      samples[i] =
          (math.sin(p1) * 0.48 + _triangle(p2) * 0.38) * ringEnv + noise * 0.52;
    }
    return _encodeWav(samples);
  }

  /// Quick ascending two-note chime (~150ms).
  static Uint8List _buildOrbSteal() {
    const double duration = 0.150;
    final int count = (_sampleRate * duration).round();
    final samples = Float64List(count);
    double phase = 0.0;

    for (int i = 0; i < count; i++) {
      final double u = i / count;
      final bool secondNote = u >= 0.42;
      final double localU = secondNote ? (u - 0.42) / 0.58 : u / 0.42;
      final double freq = secondNote ? 988.0 : 659.25; // B5 after E5
      phase += (math.pi * 2.0 * freq) / _sampleRate;
      final double attack = math.min(1.0, localU / 0.05);
      final double decay = math.exp(-localU * 3.2);
      final double s = math.sin(phase) * 0.65 + _triangle(phase * 2.0) * 0.28;
      samples[i] = s * attack * decay;
    }
    return _encodeWav(samples);
  }

  /// Punchy low-to-high shotgun blast (~195ms).
  static Uint8List _buildShotgunFire() {
    const double duration = 0.195;
    final int count = (_sampleRate * duration).round();
    final samples = Float64List(count);
    final rng = math.Random(7);
    double bassPhase = 0.0;
    double sweepPhase = 0.0;

    for (int i = 0; i < count; i++) {
      final double u = i / count;
      final double bassFreq = 240.0 * math.exp(-u * 4.0) + 58.0;
      final double sweepFreq = 360.0 + 1220.0 * math.pow(u, 0.52);
      bassPhase += (math.pi * 2.0 * bassFreq) / _sampleRate;
      sweepPhase += (math.pi * 2.0 * sweepFreq) / _sampleRate;

      final double attack = math.min(1.0, u / 0.025);
      final double bassEnv = attack * math.exp(-u * 4.6);
      final double burstEnv = attack * math.exp(-u * 7.0);
      final double noise = (rng.nextDouble() * 2.0 - 1.0) * burstEnv * 0.45;
      final double bass = math.sin(bassPhase) * bassEnv * 0.72;
      final double sweep = _triangle(sweepPhase) * burstEnv * 0.40;
      final double raw = (bass + sweep + noise) * 1.25;
      samples[i] = raw / (1.0 + raw.abs() * 0.45);
    }
    return _encodeWav(samples);
  }

  /// Satisfying bass pop + ascending sparkle arpeggio (~320ms).
  static Uint8List _buildKnockout() {
    const double duration = 0.320;
    final int count = (_sampleRate * duration).round();
    final samples = Float64List(count);
    final rng = math.Random(99);
    double popPhase = 0.0;
    double sparklePhase = 0.0;

    for (int i = 0; i < count; i++) {
      final double u = i / count;
      final double popFreq = 210.0 * math.exp(-u * 5.2) + 46.0;
      popPhase += (math.pi * 2.0 * popFreq) / _sampleRate;
      final double popEnv = math.min(1.0, u / 0.015) * math.exp(-u * 4.0);
      final double pop = math.sin(popPhase) * popEnv * 0.80;

      final double crunch =
          (rng.nextDouble() * 2.0 - 1.0) * math.exp(-u * 13.0) * 0.32;

      double sparkle = 0.0;
      if (u > 0.13) {
        final double su = (u - 0.13) / 0.87;
        final double freq = su < 0.28
            ? 880.0
            : (su < 0.56 ? 1108.73 : (su < 0.80 ? 1318.51 : 1760.0));
        sparklePhase += (math.pi * 2.0 * freq) / _sampleRate;
        final double env = math.exp(-su * 2.8);
        sparkle =
            (math.sin(sparklePhase) * 0.58 + _triangle(sparklePhase) * 0.28) *
            env *
            0.55;
      }

      final double raw = (pop + crunch + sparkle) * 1.15;
      samples[i] = raw / (1.0 + raw.abs() * 0.35);
    }
    return _encodeWav(samples);
  }

  /// Subtle crisp menu/button click (~45ms).
  static Uint8List _buildUiTap() {
    const double duration = 0.045;
    final int count = (_sampleRate * duration).round();
    final samples = Float64List(count);
    double phase = 0.0;

    for (int i = 0; i < count; i++) {
      final double u = i / count;
      final double freq = 820.0 - 280.0 * u;
      phase += (math.pi * 2.0 * freq) / _sampleRate;
      final double attack = math.min(1.0, u / 0.07);
      final double env = attack * math.exp(-u * 6.5);
      samples[i] = (math.sin(phase) * 0.72 + _triangle(phase) * 0.22) * env;
    }
    return _encodeWav(samples);
  }
}

// =============================================================================
// Off-Isolate Seamless Circular Stereo Synthwave / Arcade BGM Engine (44.1kHz)
// =============================================================================
//
// All 4 tracks render 16-bar evolving arrangements into exact integer-sample
// circular buffers. Every pad crossfade, note tail, noise sweep, high-pass
// filter, stereo chorus, ping-pong delay, Freeverb-style hall reverb, and
// click-free sidechain pump is computed in periodic steady state so bar 16
// flows seamlessly into bar 1 with zero click, dip, or audible loop point.

List<String> _synthesizeAndWriteBgmTracks(
  String tempDirPath,
  List<String> keys,
) {
  // Clean up stale v1 & v2 cache files if present.
  for (final oldVer in const ['v1', 'v2']) {
    for (final oldKey in const [
      'menu',
      'battle_royale',
      'survival',
      'team_5v5',
    ]) {
      try {
        final oldFile = File(
          '$tempDirPath/orbit_clash_bgm_${oldVer}_$oldKey.wav',
        );
        if (oldFile.existsSync()) oldFile.deleteSync();
      } catch (_) {}
    }
  }

  final List<String> written = <String>[];
  for (final key in keys) {
    final Uint8List? wav = switch (key) {
      'menu' => _BgmSynth.buildMenu(),
      'battle_royale' => _BgmSynth.buildBattleRoyale(),
      'survival' => _BgmSynth.buildSurvival(),
      'team_5v5' => _BgmSynth.buildTeam5v5(),
      _ => null,
    };
    if (wav == null) continue;
    final String filePath =
        '$tempDirPath/orbit_clash_bgm_${AudioService._bgmCacheVersion}_$key.wav';
    try {
      File(filePath).writeAsBytesSync(wav, flush: true);
      written.add(key);
    } catch (_) {}
  }
  return written;
}

class _StereoBuf {
  _StereoBuf(this.length)
    : l = Float32List(length),
      r = Float32List(length);

  final int length;
  final Float32List l;
  final Float32List r;
}

class _BgmSynth {
  static const int _sr = 44100;
  static const double _twoPi = math.pi * 2.0;
  static const double _halfPi = math.pi * 0.5;

  static int _wrap(int idx, int total) {
    final int m = idx % total;
    return m < 0 ? m + total : m;
  }

  static double _midiToFreq(double midi) =>
      440.0 * math.pow(2.0, (midi - 69.0) / 12.0).toDouble();

  /// Polynomial Band-Limited Step (PolyBLEP) residual to eliminate aliasing.
  static double _polyBlep(double t, double dt) {
    if (t < dt) {
      final double x = t / dt;
      return x + x - x * x - 1.0;
    } else if (t > 1.0 - dt) {
      final double x = (t - 1.0) / dt;
      return x * x + x + x + 1.0;
    }
    return 0.0;
  }

  static double _blepSaw(double t, double dt) =>
      2.0 * t - 1.0 - _polyBlep(t, dt);

  static double _blepPulse(double t, double dt, double duty) {
    double v = t < duty ? 1.0 : -1.0;
    v += _polyBlep(t, dt);
    double shifted = t - duty;
    if (shifted < 0.0) shifted += 1.0;
    v -= _polyBlep(shifted, dt);
    return v;
  }

  static double _svfCoeff(double hz) {
    final double clamped = hz.clamp(45.0, 10500.0);
    final double f = 2.0 * math.sin(math.pi * clamped / _sr);
    return f.clamp(0.005, 0.84);
  }

  static (double, double) _panGains(double pan) {
    final double angle = (pan.clamp(-1.0, 1.0) + 1.0) * 0.5 * _halfPi;
    return (math.cos(angle), math.sin(angle));
  }

  static double _tanh(double x) {
    if (x > 4.5) return 1.0;
    if (x < -4.5) return -1.0;
    final double e2 = math.exp(2.0 * x);
    return (e2 - 1.0) / (e2 + 1.0);
  }

  // ---------------------------------------------------------------------------
  // Instrument Synthesizers (all wrap circularly into `_StereoBuf`)
  // ---------------------------------------------------------------------------

  /// Lush wide-stereo detuned supersaw pad with symmetric constant-power
  /// crossfades across chord boundaries (including bar 16 -> bar 1) and a
  /// periodic global macro filter arc so brightness never jumps at the seam.
  static void _addStereoPad(
    _StereoBuf buf,
    List<int> notes,
    int startSample,
    int durSamples,
    double gain, {
    double minCutoff = 520.0,
    double maxCutoff = 1850.0,
    double q = 0.86,
    double xfadeSec = 0.24,
    double detuneCents = 12.0,
    double macroDepth = 0.28,
  }) {
    final int total = buf.length;
    final int halfFade = math.min(
      durSamples ~/ 3,
      math.max(1, (_sr * xfadeSec * 0.5).round()),
    );
    final int fadeLen = halfFade * 2;
    final int renderStart = startSample - halfFade;
    final int renderLen = durSamples + fadeLen;
    final double voiceGain = gain / math.sqrt(notes.length);
    final double detUp = math.pow(2.0, detuneCents / 1200.0).toDouble();
    final double detDn = 1.0 / detUp;

    for (int v = 0; v < notes.length; v++) {
      final double baseFreq = _midiToFreq(notes[v].toDouble());
      final double dt1 = (baseFreq * detUp) / _sr;
      final double dt2 = (baseFreq * detDn) / _sr;
      final double dtMid = baseFreq / _sr;
      final double pan = notes.length <= 1
          ? 0.0
          : -0.70 + (1.40 * v) / (notes.length - 1);
      final (panL, panR) = _panGains(pan);

      double t1 = (v * 0.17 + startSample * 0.000013) % 1.0;
      double t2 = (v * 0.41 + startSample * 0.000019) % 1.0;
      double tMid = (v * 0.29) % 1.0;
      double lpL = 0.0, bpL = 0.0;
      double lpR = 0.0, bpR = 0.0;

      for (int i = 0; i < renderLen; i++) {
        // Symmetric constant-power crossfade centered on start & end barlines.
        double env;
        if (i < fadeLen) {
          env = math.sin((i / fadeLen) * _halfPi);
        } else if (i >= durSamples) {
          env = math.cos(((i - durSamples) / fadeLen) * _halfPi);
        } else {
          env = 1.0;
        }

        t1 += dt1;
        if (t1 >= 1.0) t1 -= 1.0;
        t2 += dt2;
        if (t2 >= 1.0) t2 -= 1.0;
        tMid += dtMid;
        if (tMid >= 1.0) tMid -= 1.0;

        final double s1 = _blepSaw(t1, dt1);
        final double s2 = _blepSaw(t2, dt2);
        final double warmBody = math.sin(tMid * _twoPi) * 0.24;

        final int idx = _wrap(renderStart + i, total);
        // Periodic 1-cycle macro brightness arc across the full 16-bar loop.
        final double macro = 0.5 - 0.5 * math.cos(_twoPi * (idx / total));
        final double localBreath =
            0.5 - 0.5 * math.cos(_twoPi * (i / renderLen));
        final double sweep =
            localBreath * (1.0 - macroDepth) + macro * macroDepth;
        final double f = _svfCoeff(minCutoff + (maxCutoff - minCutoff) * sweep);

        final double inL = s1 * 0.58 + s2 * 0.36 + warmBody;
        final double inR = s2 * 0.58 + s1 * 0.36 + warmBody;

        final double hpL = inL - lpL - q * bpL;
        bpL += f * hpL;
        lpL += f * bpL;

        final double hpR = inR - lpR - q * bpR;
        bpR += f * hpR;
        lpR += f * bpR;

        final double w = env * voiceGain;
        buf.l[idx] += lpL * w * panL;
        buf.r[idx] += lpR * w * panR;
      }
    }
  }

  /// Punchy Moog/Acid resonant bass with tight mono sub-fundamental and subtle
  /// stereo width on the upper harmonics for crisp mobile & headphone translation.
  static void _addBassNote(
    _StereoBuf buf,
    double midi,
    int startSample,
    int durSamples,
    double gain, {
    double peakHz = 2200.0,
    double floorHz = 220.0,
    double q = 0.68,
    double envDecay = 5.5,
    double subMix = 0.46,
    double drive = 1.18,
    double slideFromMidi = -1.0,
  }) {
    final int total = buf.length;
    final int atk = math.max(1, (_sr * 0.003).round());
    final int rel = math.max(1, (_sr * 0.020).round());
    final int renderLen = durSamples + rel;
    final double targetFreq = _midiToFreq(midi);
    final double startFreq =
        slideFromMidi > 0.0 ? _midiToFreq(slideFromMidi) : targetFreq;

    double t = 0.0;
    double t2 = 0.13;
    double lp = 0.0;
    double bp = 0.0;

    for (int i = 0; i < renderLen; i++) {
      final double u = i / math.max(1, durSamples);
      double env;
      if (i < atk) {
        env = i / atk;
      } else if (i < durSamples) {
        env = 0.32 + 0.68 * math.exp(-u * 2.7);
      } else {
        final double ru = (i - durSamples) / rel;
        env = (0.32 + 0.68 * math.exp(-2.7)) * (1.0 - ru);
      }

      final double freq = slideFromMidi > 0.0
          ? targetFreq + (startFreq - targetFreq) * math.exp(-u * 15.0)
          : targetFreq;
      final double dt = freq / _sr;
      t += dt;
      if (t >= 1.0) t -= 1.0;
      t2 += dt * 1.003;
      if (t2 >= 1.0) t2 -= 1.0;

      final double saw = _blepSaw(t, dt);
      final double pulse = _blepPulse(t2, dt, 0.35);
      final double osc = saw * 0.60 + pulse * 0.40;
      final double cutoff =
          floorHz + (peakHz - floorHz) * math.exp(-u * envDecay);
      final double f = _svfCoeff(cutoff);

      final double hp = osc - lp - q * bp;
      bp += f * hp;
      lp += f * bp;

      // Mono clean sub + slightly warmed mid-bass with subtle upper stereo sheen.
      final double sub = math.sin(t * _twoPi);
      final double mid = _tanh(lp * drive);
      final double core = mid * (1.0 - subMix) + sub * subMix;
      final double side = (pulse - saw) * 0.04 * math.exp(-u * 4.0);

      final int idx = _wrap(startSample + i, total);
      final double w = env * gain;
      buf.l[idx] += (core + side) * w;
      buf.r[idx] += (core - side) * w;
    }
  }

  /// Shimmering FM electric-bell / glassy cosmic pluck.
  static void _addFmBell(
    _StereoBuf buf,
    double midi,
    int startSample,
    int durSamples,
    double gain, {
    double pan = 0.0,
    double modRatio = 2.0,
    double modIndex = 1.5,
    double decayRate = 4.0,
    double tailSec = 0.22,
  }) {
    final int total = buf.length;
    final double freq = _midiToFreq(midi);
    final double incC = _twoPi * freq / _sr;
    final double incM = _twoPi * (freq * modRatio) / _sr;
    final double incH = _twoPi * (freq * 3.0) / _sr;
    final int atk = math.max(1, (_sr * 0.005).round());
    final int tail = (_sr * tailSec).round();
    final int renderLen = durSamples + tail;
    final (panL, panR) = _panGains(pan);

    double pc = 0.0;
    double pm = 0.0;
    double ph = 0.0;

    for (int i = 0; i < renderLen; i++) {
      final double u = i / math.max(1, renderLen);
      final double env = i < atk
          ? math.sin((i / atk) * _halfPi)
          : math.exp(-u * decayRate) * (1.0 - u * 0.14);
      final double modEnv = math.exp(-u * (decayRate * 1.85));

      pc += incC;
      pm += incM;
      ph += incH;
      final double s =
          math.sin(pc + math.sin(pm) * modIndex * modEnv) * 0.74 +
          math.sin(pc * 0.5) * 0.18 +
          math.sin(ph) * 0.08 * modEnv;

      final int idx = _wrap(startSample + i, total);
      final double out = s * env * gain;
      buf.l[idx] += out * panL;
      buf.r[idx] += out * panR;
    }
  }

  /// Warm glassy FM electric piano chord for dreamy menu/funk grooves.
  static void _addEpChord(
    _StereoBuf buf,
    List<int> notes,
    int startSample,
    int durSamples,
    double gain,
  ) {
    final double perVoice = gain / math.sqrt(notes.length);
    for (int i = 0; i < notes.length; i++) {
      final double pan = notes.length <= 1
          ? 0.0
          : -0.46 + (0.92 * i) / (notes.length - 1);
      // Slight 9ms strum across chord tones for organic feel.
      final int strumOffset = i * (_sr * 0.009).round();
      _addFmBell(
        buf,
        notes[i].toDouble(),
        startSample + strumOffset,
        durSamples,
        perVoice,
        pan: pan,
        modRatio: 1.0,
        modIndex: 0.95,
        decayRate: 3.1,
        tailSec: 0.28,
      );
    }
  }

  /// Expressive resonant synth lead / pluck with portamento & delayed vibrato.
  static void _addSynthLead(
    _StereoBuf buf,
    double midi,
    int startSample,
    int durSamples,
    double gain, {
    double pan = 0.0,
    double peakHz = 4800.0,
    double floorHz = 680.0,
    double q = 0.72,
    double decayRate = 4.2,
    double pulseDuty = 0.30,
    double slideFromMidi = -1.0,
    double vibratoDepth = 0.0024,
  }) {
    final int total = buf.length;
    final int atk = math.max(1, (_sr * 0.005).round());
    final int tail = (_sr * 0.14).round();
    final int renderLen = durSamples + tail;
    final double targetFreq = _midiToFreq(midi);
    final double startFreq =
        slideFromMidi > 0.0 ? _midiToFreq(slideFromMidi) : targetFreq;
    final (panL, panR) = _panGains(pan);

    double t1 = 0.0;
    double t2 = 0.23;
    double lp = 0.0;
    double bp = 0.0;

    for (int i = 0; i < renderLen; i++) {
      final double u = i / math.max(1, renderLen);
      final double env = i < atk
          ? math.sin((i / atk) * _halfPi)
          : math.exp(-u * decayRate) * (1.0 - u * 0.10);

      final double freq = slideFromMidi > 0.0
          ? targetFreq + (startFreq - targetFreq) * math.exp(-u * 18.0)
          : targetFreq;
      final double vibGate = math.min(1.0, math.max(0.0, (u - 0.12) * 3.2));
      final double vib =
          1.0 + vibratoDepth * math.sin(_twoPi * 5.5 * (i / _sr)) * vibGate;
      final double dt = (freq * vib) / _sr;
      t1 += dt;
      if (t1 >= 1.0) t1 -= 1.0;
      t2 += dt * 1.0045;
      if (t2 >= 1.0) t2 -= 1.0;

      final double osc =
          _blepSaw(t1, dt) * 0.56 + _blepPulse(t2, dt, pulseDuty) * 0.44;
      final double f =
          _svfCoeff(floorHz + (peakHz - floorHz) * math.exp(-u * 4.8));
      final double hp = osc - lp - q * bp;
      bp += f * hp;
      lp += f * bp;

      final int idx = _wrap(startSample + i, total);
      final double out = lp * env * gain;
      buf.l[idx] += out * panL;
      buf.r[idx] += out * panR;
    }
  }

  /// Punchy brassy chord stab across the stereo field.
  static void _addStereoStab(
    _StereoBuf buf,
    List<int> notes,
    int startSample,
    int durSamples,
    double gain, {
    double peakHz = 4400.0,
    double floorHz = 500.0,
  }) {
    final double perVoice = gain / math.sqrt(notes.length);
    for (int i = 0; i < notes.length; i++) {
      final double pan = notes.length <= 1
          ? 0.0
          : -0.60 + (1.20 * i) / (notes.length - 1);
      _addSynthLead(
        buf,
        notes[i].toDouble(),
        startSample,
        durSamples,
        perVoice,
        pan: pan,
        peakHz: peakHz,
        floorHz: floorHz,
        q: 0.78,
        decayRate: 5.8,
        pulseDuty: 0.42,
        vibratoDepth: 0.0,
      );
    }
  }

  /// Two-stage punchy EDM / Synthwave Kick (tight transient click + warm sub).
  static void _addKick(
    _StereoBuf buf,
    int startSample,
    double gain, {
    double startHz = 195.0,
    double endHz = 47.0,
    double durationSec = 0.24,
    double drive = 1.42,
  }) {
    final int total = buf.length;
    final int len = (_sr * durationSec).round();
    double phase = 0.0;
    double clickPhase = 0.0;
    for (int i = 0; i < len; i++) {
      final double u = i / len;
      final double freq = endHz + (startHz - endHz) * math.exp(-u * 14.5);
      phase += _twoPi * freq / _sr;
      clickPhase += _twoPi * (980.0 - 650.0 * math.min(1.0, u * 16.0)) / _sr;

      final double env =
          math.min(1.0, i / (_sr * 0.0022)) * math.exp(-u * 5.4);
      final double click = u < 0.045
          ? math.sin(clickPhase) * (1.0 - u / 0.045) * 0.26
          : 0.0;
      final double body = _tanh((math.sin(phase) + click) * drive);
      final double out = body * env * gain;
      final int idx = _wrap(startSample + i, total);
      buf.l[idx] += out;
      buf.r[idx] += out;
    }
  }

  /// Layered synthwave snare + staggered stereo handclap snap.
  static void _addSnare(
    _StereoBuf buf,
    int startSample,
    double gain,
    math.Random rng, {
    bool rimshot = false,
  }) {
    final int total = buf.length;
    final int len = (_sr * (rimshot ? 0.095 : 0.21)).round();
    double phase = 0.0;
    double lp = 0.0, bp = 0.0;
    final double fNoise = _svfCoeff(rimshot ? 2700.0 : 2100.0);

    for (int i = 0; i < len; i++) {
      final double u = i / len;
      final double tSec = i / _sr;
      final double bodyFreq =
          rimshot ? (425.0 - 115.0 * u) : (210.0 - 68.0 * u);
      phase += _twoPi * bodyFreq / _sr;
      final double white = rng.nextDouble() * 2.0 - 1.0;

      final double hp = white - lp - 0.72 * bp;
      bp += fNoise * hp;
      lp += fNoise * bp;

      final double bodyEnv = math.exp(-u * (rimshot ? 14.0 : 11.5));
      double clapTap = 1.0;
      if (!rimshot && tSec < 0.028) {
        final double mod = (tSec / 0.009) % 1.0;
        clapTap = 0.42 + 0.58 * math.exp(-mod * 4.8);
      }
      final double noiseEnv =
          math.exp(-u * (rimshot ? 12.0 : 6.0)) * clapTap;

      final double body = math.sin(phase) * bodyEnv * (rimshot ? 0.50 : 0.38);
      final double snap =
          (bp * 0.72 + hp * 0.28) * noiseEnv * (rimshot ? 0.46 : 0.70);
      final double wideL = (body + snap) * gain;
      final double wideR =
          (body + snap * 0.92 + (rng.nextDouble() - 0.5) * 0.12 * noiseEnv) *
          gain;

      final int idx = _wrap(startSample + i, total);
      buf.l[idx] += wideL;
      buf.r[idx] += wideR;
    }
  }

  /// 808-style metallic hi-hat using 6 inharmonic square partials + airy HPF.
  static void _addHat(
    _StereoBuf buf,
    int startSample,
    double gain,
    math.Random rng, {
    bool open = false,
    double pan = 0.20,
  }) {
    final int total = buf.length;
    final int len = (_sr * (open ? 0.17 : 0.048)).round();
    final (panL, panR) = _panGains(pan);
    const List<double> freqs = [296.0, 418.0, 563.0, 742.0, 991.0, 1280.0];
    final List<double> ph = List<double>.filled(6, 0.0);
    double prev1 = 0.0, prev2 = 0.0;

    for (int i = 0; i < len; i++) {
      final double u = i / len;
      double metal = 0.0;
      for (int k = 0; k < 6; k++) {
        ph[k] += freqs[k] / _sr;
        if (ph[k] >= 1.0) ph[k] -= 1.0;
        metal += ph[k] < 0.5 ? 1.0 : -1.0;
      }
      metal *= 0.11;
      final double noise = (rng.nextDouble() * 2.0 - 1.0) * 0.68;
      final double raw = metal + noise;
      final double hp1 = raw - prev1 * 0.88;
      prev1 = raw;
      final double hp2 = hp1 - prev2 * 0.82;
      prev2 = hp1;

      final double env = math.exp(-u * (open ? 4.6 : 11.5));
      final double out = hp2 * env * gain;
      final int idx = _wrap(startSample + i, total);
      buf.l[idx] += out * panL;
      buf.r[idx] += out * panR;
    }
  }

  /// Soft stereo 16th-note shaker for lively organic forward momentum.
  static void _addShaker(
    _StereoBuf buf,
    int startSample,
    double gain,
    math.Random rng, {
    double pan = 0.0,
  }) {
    final int total = buf.length;
    final int len = (_sr * 0.042).round();
    final (panL, panR) = _panGains(pan);
    double lp = 0.0, bp = 0.0;
    final double f = _svfCoeff(5800.0);

    for (int i = 0; i < len; i++) {
      final double u = i / len;
      final double white = rng.nextDouble() * 2.0 - 1.0;
      final double hp = white - lp - 0.65 * bp;
      bp += f * hp;
      lp += f * bp;

      // Soft bell-shaped shaker puff (no harsh click).
      final double env = math.sin(u * math.pi) * math.exp(-u * 2.4);
      final double out = bp * env * gain;
      final int idx = _wrap(startSample + i, total);
      buf.l[idx] += out * panL;
      buf.r[idx] += out * panR;
    }
  }

  /// Tuned synth tom for crisp phrase-end turnaround fills.
  static void _addTom(
    _StereoBuf buf,
    int startSample,
    double startHz,
    double endHz,
    double gain, {
    double pan = 0.0,
  }) {
    final int total = buf.length;
    final int len = (_sr * 0.18).round();
    final (panL, panR) = _panGains(pan);
    double phase = 0.0;
    for (int i = 0; i < len; i++) {
      final double u = i / len;
      final double freq = endHz + (startHz - endHz) * math.exp(-u * 7.5);
      phase += _twoPi * freq / _sr;
      final double env =
          math.min(1.0, i / (_sr * 0.003)) * math.exp(-u * 6.0);
      final double out = _tanh(math.sin(phase) * 1.35) * env * gain;
      final int idx = _wrap(startSample + i, total);
      buf.l[idx] += out * panL;
      buf.r[idx] += out * panR;
    }
  }

  /// Smooth stereo breathy riser leading into [hitSample] + soft airy release
  /// after [hitSample]. Wraps cleanly across bar 16 -> bar 1 when hitSample == 0.
  static void _addNoiseSweep(
    _StereoBuf buf,
    int hitSample,
    int riseSamples,
    int fallSamples,
    double gain,
    math.Random rng,
  ) {
    final int total = buf.length;
    double lpL = 0.0, bpL = 0.0;
    double lpR = 0.0, bpR = 0.0;

    // Gentle rising swell ending right on hitSample.
    for (int i = 0; i < riseSamples; i++) {
      final double u = i / math.max(1, riseSamples);
      final double env = u * u * math.sin(math.min(1.0, (1.0 - u) * 28.0) * _halfPi);
      final double f = _svfCoeff(420.0 + 4800.0 * u * u);
      final double wL = rng.nextDouble() * 2.0 - 1.0;
      final double wR = rng.nextDouble() * 2.0 - 1.0;

      final double hpL = wL - lpL - 0.55 * bpL;
      bpL += f * hpL;
      lpL += f * bpL;

      final double hpR = wR - lpR - 0.55 * bpR;
      bpR += f * hpR;
      lpR += f * bpR;

      final int idx = _wrap(hitSample - riseSamples + i, total);
      buf.l[idx] += bpL * env * gain;
      buf.r[idx] += bpR * env * gain;
    }

    // Airy shimmer release decaying smoothly after hitSample.
    for (int i = 0; i < fallSamples; i++) {
      final double u = i / math.max(1, fallSamples);
      final double env =
          math.min(1.0, i / (_sr * 0.015)) * math.exp(-u * 4.4);
      final double f = _svfCoeff(5200.0 * math.exp(-u * 2.2) + 550.0);
      final double wL = rng.nextDouble() * 2.0 - 1.0;
      final double wR = rng.nextDouble() * 2.0 - 1.0;

      final double hpL = wL - lpL - 0.65 * bpL;
      bpL += f * hpL;
      lpL += f * bpL;

      final double hpR = wR - lpR - 0.65 * bpR;
      bpR += f * hpR;
      lpR += f * bpR;

      final int idx = _wrap(hitSample + i, total);
      buf.l[idx] += (bpL * 0.7 + hpL * 0.25) * env * gain * 0.72;
      buf.r[idx] += (bpR * 0.7 + hpR * 0.25) * env * gain * 0.72;
    }
  }

  // ---------------------------------------------------------------------------
  // True Periodic Steady-State Circular Effects (zero seam, L1-cache friendly)
  // ---------------------------------------------------------------------------

  /// Circular 1-pole high-pass filter to clear low-end mud from non-bass stems.
  static void _applyHighPass(_StereoBuf buf, double cutoffHz) {
    final int n = buf.length;
    final double rc = 1.0 / (_twoPi * cutoffHz);
    final double dt = 1.0 / _sr;
    final double alpha = rc / (rc + dt);
    final int warmup = math.min(n, _sr ~/ 2);
    final int startWarm = n - warmup;

    double yL = 0.0, prevXL = buf.l[startWarm];
    double yR = 0.0, prevXR = buf.r[startWarm];
    for (int k = 0; k < warmup; k++) {
      final int i = startWarm + k;
      final double xL = buf.l[i];
      final double xR = buf.r[i];
      yL = alpha * (yL + xL - prevXL);
      yR = alpha * (yR + xR - prevXR);
      prevXL = xL;
      prevXR = xR;
    }
    for (int i = 0; i < n; i++) {
      final double xL = buf.l[i];
      final double xR = buf.r[i];
      yL = alpha * (yL + xL - prevXL);
      yR = alpha * (yR + xR - prevXR);
      prevXL = xL;
      prevXR = xR;
      buf.l[i] = yL;
      buf.r[i] = yR;
    }
  }

  /// Exact-cycle circular quadrature stereo chorus for warm analog sheen.
  static void _applyStereoChorus(
    _StereoBuf buf, {
    double rateHz = 0.42,
    double depthMs = 4.2,
    double baseDelayMs = 11.0,
    double wet = 0.28,
  }) {
    final int n = buf.length;
    final int cycles = math.max(1, ((n / _sr) * rateHz).round());
    final double baseSamp = (_sr * baseDelayMs) / 1000.0;
    final double depthSamp = (_sr * depthMs) / 1000.0;
    final srcL = Float32List.fromList(buf.l);
    final srcR = Float32List.fromList(buf.r);

    for (int i = 0; i < n; i++) {
      final double ph = _twoPi * cycles * (i / n);
      final double dL = baseSamp + depthSamp * math.sin(ph);
      final double dR = baseSamp + depthSamp * math.cos(ph);

      final double posL = i - dL;
      final int i0L = _wrap(posL.floor(), n);
      final int i1L = (i0L + 1) % n;
      final double fracL = posL - posL.floor();
      final double chL = srcL[i0L] * (1.0 - fracL) + srcL[i1L] * fracL;

      final double posR = i - dR;
      final int i0R = _wrap(posR.floor(), n);
      final int i1R = (i0R + 1) % n;
      final double fracR = posR - posR.floor();
      final double chR = srcR[i0R] * (1.0 - fracR) + srcR[i1R] * fracR;

      buf.l[i] = srcL[i] * (1.0 - wet * 0.45) + chR * wet;
      buf.r[i] = srcR[i] * (1.0 - wet * 0.45) + chL * wet;
    }
  }

  /// True steady-state circular stereo ping-pong delay (tape-damped, zero seam).
  static void _applyPingPongDelay(
    _StereoBuf buf,
    int delaySamples,
    double feedback,
    double wet,
  ) {
    final int n = buf.length;
    if (delaySamples <= 0 || delaySamples >= n) return;

    final ringL = Float32List(delaySamples);
    final ringR = Float32List(delaySamples);
    int ptr = 0;
    double lpL = 0.0, lpR = 0.0;

    final int warmup = math.min(n, _sr * 5);
    final int startWarm = n - warmup;

    // Warmup pass: build steady-state tail from the final seconds of the loop.
    for (int k = 0; k < warmup; k++) {
      final int i = startWarm + k;
      final double delL = ringL[ptr];
      final double delR = ringR[ptr];
      lpL += 0.34 * (delR - lpL);
      lpR += 0.34 * (delL - lpR);
      ringL[ptr] = buf.l[i] * 0.85 + buf.r[i] * 0.15 + lpL * feedback;
      ringR[ptr] = buf.r[i] * 0.32 + lpR * feedback;
      ptr++;
      if (ptr == delaySamples) ptr = 0;
    }

    // Steady-state pass: wraps seamlessly across bar 16 -> bar 1.
    for (int i = 0; i < n; i++) {
      final double delL = ringL[ptr];
      final double delR = ringR[ptr];
      lpL += 0.34 * (delR - lpL);
      lpR += 0.34 * (delL - lpR);
      final double inL = buf.l[i];
      final double inR = buf.r[i];
      ringL[ptr] = inL * 0.85 + inR * 0.15 + lpL * feedback;
      ringR[ptr] = inR * 0.32 + lpR * feedback;
      buf.l[i] = inL + delL * wet;
      buf.r[i] = inR + delR * wet;
      ptr++;
      if (ptr == delaySamples) ptr = 0;
    }
  }

  /// True steady-state circular Freeverb-style stereo hall reverb
  /// (4 damped parallel combs + 2 series allpass diffusers per channel).
  static void _applyStereoReverb(
    _StereoBuf buf, {
    double wet = 0.24,
    double decay = 0.72,
    double damp = 0.38,
  }) {
    final int n = buf.length;
    const List<int> combDelaysL = [1559, 1747, 1933, 2131];
    const List<int> combDelaysR = [1583, 1777, 1951, 2153];
    const List<int> apDelaysL = [227, 557];
    const List<int> apDelaysR = [241, 571];

    final wetL = Float32List(n);
    final wetR = Float32List(n);
    final int combWarmup = math.min(n, _sr * 3);
    final int combStart = n - combWarmup;

    // 4 parallel damped combs per channel.
    for (int c = 0; c < 4; c++) {
      final int dL = combDelaysL[c];
      final int dR = combDelaysR[c];
      final ringL = Float32List(dL);
      final ringR = Float32List(dR);
      int ptrL = 0, ptrR = 0;
      double lpL = 0.0, lpR = 0.0;

      for (int k = 0; k < combWarmup; k++) {
        final int i = combStart + k;
        final double srcL = buf.l[i] * 0.74 + buf.r[i] * 0.26;
        final double srcR = buf.r[i] * 0.74 + buf.l[i] * 0.26;

        final double delL = ringL[ptrL];
        lpL += damp * (delL - lpL);
        ringL[ptrL] = srcL + lpL * decay;
        ptrL++;
        if (ptrL == dL) ptrL = 0;

        final double delR = ringR[ptrR];
        lpR += damp * (delR - lpR);
        ringR[ptrR] = srcR + lpR * decay;
        ptrR++;
        if (ptrR == dR) ptrR = 0;
      }

      for (int i = 0; i < n; i++) {
        final double srcL = buf.l[i] * 0.74 + buf.r[i] * 0.26;
        final double srcR = buf.r[i] * 0.74 + buf.l[i] * 0.26;

        final double delL = ringL[ptrL];
        lpL += damp * (delL - lpL);
        ringL[ptrL] = srcL + lpL * decay;
        wetL[i] += delL * 0.25;
        ptrL++;
        if (ptrL == dL) ptrL = 0;

        final double delR = ringR[ptrR];
        lpR += damp * (delR - lpR);
        ringR[ptrR] = srcR + lpR * decay;
        wetR[i] += delR * 0.25;
        ptrR++;
        if (ptrR == dR) ptrR = 0;
      }
    }

    // 2 series Schroeder allpass diffusers per channel to remove metallic ring.
    const double g = 0.5;
    final int apWarmup = math.min(n, _sr ~/ 2);
    final int apStart = n - apWarmup;

    for (int a = 0; a < 2; a++) {
      final int dL = apDelaysL[a];
      final int dR = apDelaysR[a];
      final ringL = Float32List(dL);
      final ringR = Float32List(dR);
      int ptrL = 0, ptrR = 0;

      for (int k = 0; k < apWarmup; k++) {
        final int i = apStart + k;
        final double vL = ringL[ptrL];
        ringL[ptrL] = wetL[i] + g * vL;
        ptrL++;
        if (ptrL == dL) ptrL = 0;

        final double vR = ringR[ptrR];
        ringR[ptrR] = wetR[i] + g * vR;
        ptrR++;
        if (ptrR == dR) ptrR = 0;
      }

      for (int i = 0; i < n; i++) {
        final double xL = wetL[i];
        final double vL = ringL[ptrL];
        wetL[i] = vL - g * xL;
        ringL[ptrL] = xL + g * vL;
        ptrL++;
        if (ptrL == dL) ptrL = 0;

        final double xR = wetR[i];
        final double vR = ringR[ptrR];
        wetR[i] = vR - g * xR;
        ringR[ptrR] = xR + g * vR;
        ptrR++;
        if (ptrR == dR) ptrR = 0;
      }
    }

    for (int i = 0; i < n; i++) {
      buf.l[i] += wetL[i] * wet;
      buf.r[i] += wetR[i] * wet;
    }
  }

  /// Click-free smooth circular sidechain ducking locked to the beat grid.
  static void _applyBeatPump(
    _StereoBuf buf,
    int samplesPerCycle,
    double depth, {
    double releaseRate = 6.2,
  }) {
    final int n = buf.length;
    final double attackFrac = (_sr * 0.006) / samplesPerCycle;
    final double tailAtEnd = math.exp(-(1.0 - attackFrac) * releaseRate);

    for (int i = 0; i < n; i++) {
      final double pos = (i % samplesPerCycle) / samplesPerCycle;
      double env;
      if (pos < attackFrac) {
        final double u = pos / attackFrac;
        final double smooth = u * u * (3.0 - 2.0 * u);
        env = tailAtEnd + (1.0 - tailAtEnd) * smooth;
      } else {
        env = math.exp(-(pos - attackFrac) * releaseRate);
      }
      final double duck = 1.0 - depth * env;
      buf.l[i] *= duck;
      buf.r[i] *= duck;
    }
  }

  /// Master bus: stereo sum, DC removal, RMS-matched warm `tanh` glue limiter,
  /// 44.1kHz 16-bit Stereo WAV. Fully memoryless so circular continuity holds.
  static Uint8List _finalizeStereoWav(
    List<_StereoBuf> layers,
    List<double> gains, {
    double targetRms = 0.21,
  }) {
    final int n = layers.first.length;
    final mixL = Float32List(n);
    final mixR = Float32List(n);
    double sumL = 0.0, sumR = 0.0;

    for (int i = 0; i < n; i++) {
      double sl = 0.0, sr = 0.0;
      for (int k = 0; k < layers.length; k++) {
        final double g = gains[k];
        sl += layers[k].l[i] * g;
        sr += layers[k].r[i] * g;
      }
      mixL[i] = sl;
      mixR[i] = sr;
      sumL += sl;
      sumR += sr;
    }

    final double dcL = sumL / n;
    final double dcR = sumR / n;
    double sqSum = 0.0;

    for (int i = 0; i < n; i++) {
      final double xl = mixL[i] - dcL;
      final double xr = mixR[i] - dcR;
      mixL[i] = xl;
      mixR[i] = xr;
      sqSum += xl * xl + xr * xr;
    }

    // Drive gently into analog tanh bus glue to match perceived loudness.
    final double rms = math.sqrt(sqSum / (2.0 * n));
    final double preDrive =
        rms > 0.0005 ? (targetRms / rms).clamp(0.65, 2.2) : 1.0;

    double maxAbs = 0.0;
    for (int i = 0; i < n; i++) {
      final double xl = _tanh(mixL[i] * preDrive * 1.12);
      final double xr = _tanh(mixR[i] * preDrive * 1.12);
      mixL[i] = xl;
      mixR[i] = xr;
      final double al = xl.abs();
      final double ar = xr.abs();
      if (al > maxAbs) maxAbs = al;
      if (ar > maxAbs) maxAbs = ar;
    }

    final double ceiling = maxAbs > 0.89 ? (0.89 / maxAbs) : 1.0;
    final int dataSize = n * 4; // 2 channels * 2 bytes/sample
    final byteData = ByteData(44 + dataSize);

    // RIFF header
    byteData.setUint8(0, 0x52); // R
    byteData.setUint8(1, 0x49); // I
    byteData.setUint8(2, 0x46); // F
    byteData.setUint8(3, 0x46); // F
    byteData.setUint32(4, 36 + dataSize, Endian.little);
    byteData.setUint8(8, 0x57); // W
    byteData.setUint8(9, 0x41); // A
    byteData.setUint8(10, 0x56); // V
    byteData.setUint8(11, 0x45); // E

    // fmt chunk (16-bit Stereo PCM @ 44,100 Hz)
    byteData.setUint8(12, 0x66); // f
    byteData.setUint8(13, 0x6D); // m
    byteData.setUint8(14, 0x74); // t
    byteData.setUint8(15, 0x20); // space
    byteData.setUint32(16, 16, Endian.little);
    byteData.setUint16(20, 1, Endian.little); // PCM
    byteData.setUint16(22, 2, Endian.little); // Stereo
    byteData.setUint32(24, _sr, Endian.little);
    byteData.setUint32(28, _sr * 4, Endian.little); // ByteRate
    byteData.setUint16(32, 4, Endian.little); // BlockAlign
    byteData.setUint16(34, 16, Endian.little); // BitsPerSample

    // data chunk
    byteData.setUint8(36, 0x64); // d
    byteData.setUint8(37, 0x61); // a
    byteData.setUint8(38, 0x74); // t
    byteData.setUint8(39, 0x61); // a
    byteData.setUint32(40, dataSize, Endian.little);

    for (int i = 0; i < n; i++) {
      final int offset = 44 + i * 4;
      final double nl = (mixL[i] * ceiling).clamp(-1.0, 1.0);
      final double nr = (mixR[i] * ceiling).clamp(-1.0, 1.0);
      byteData.setInt16(offset, (nl * 32767.0).round(), Endian.little);
      byteData.setInt16(offset + 2, (nr * 32767.0).round(), Endian.little);
    }
    return byteData.buffer.asUint8List();
  }

  // ===========================================================================
  // TRACK 1: MENU — "Neon Orbit" (98 BPM, 16 bars = 39.184s exact)
  // Dreamy cosmic chillwave:
  //   A: Fmaj9 – G6 – Am9 – Em7   |   B: Dm9 – Fmaj9 – Am9 – G6sus4 -> Fmaj9
  // ===========================================================================
  static Uint8List buildMenu() {
    const int spb = 27000; // Exact @ 98 BPM, 44.1 kHz
    const int sp16 = 6750;
    const int beats = 64; // 16 bars
    const int total = beats * spb; // 1,728,000 exact
    final rng = math.Random(17);

    final pad = _StereoBuf(total);
    final ep = _StereoBuf(total);
    final bass = _StereoBuf(total);
    final bells = _StereoBuf(total);
    final drums = _StereoBuf(total);

    // 8 smooth voice-led 2-bar chords (16 bars total).
    const chords = <List<int>>[
      [53, 57, 60, 64, 67], // 0: Fmaj9
      [55, 59, 62, 64, 67], // 1: G6
      [57, 60, 64, 67, 71], // 2: Am9
      [52, 55, 59, 62, 67], // 3: Em7
      [50, 53, 57, 60, 64], // 4: Dm9
      [53, 57, 60, 64, 67], // 5: Fmaj9
      [57, 60, 64, 67, 71], // 6: Am9
      [55, 60, 62, 64, 67], // 7: G6sus4 -> glides effortlessly into Fmaj9
    ];
    const roots = <int>[41, 43, 45, 40, 38, 41, 45, 43];
    const nextLeadIn = <int>[43, 45, 43, 38, 40, 43, 43, 40];

    // 16-bar evolving FM bell hook (bar 15 steps 12 & 14 lead directly into bar 0 step 0).
    const bellBars = <List<int>>[
      [76, -1, -1, 79, -1, -1, 76, -1, 72, -1, 74, -1, 76, -1, -1, -1], // 0 (Fmaj9)
      [-1, -1, 72, -1, 76, -1, 79, -1, 81, -1, -1, 79, 76, -1, -1, -1], // 1
      [74, -1, -1, 79, -1, -1, 76, -1, 74, -1, 71, -1, 72, -1, -1, -1], // 2 (G6)
      [-1, -1, 71, -1, 74, -1, 79, -1, 76, -1, -1, 74, 71, -1, 74, -1], // 3
      [79, -1, -1, 76, -1, -1, 74, -1, 72, -1, -1, 71, 72, -1, -1, -1], // 4 (Am9)
      [-1, -1, 76, -1, 79, -1, 83, -1, 79, -1, -1, 76, 74, -1, -1, -1], // 5
      [71, -1, -1, 74, -1, -1, 76, -1, 79, -1, -1, 76, 74, -1, 71, -1], // 6 (Em7)
      [-1, -1, 74, -1, 76, -1, 79, -1, 76, -1, 74, -1, 72, -1, 74, -1], // 7 -> into Dm9
      [76, -1, -1, 77, -1, -1, 76, -1, 72, -1, -1, 74, 76, -1, -1, -1], // 8 (Dm9)
      [-1, -1, 77, -1, 81, -1, 79, -1, 76, -1, -1, 74, 72, -1, -1, -1], // 9
      [76, -1, -1, 79, -1, -1, 81, -1, 79, -1, 76, -1, 72, -1, -1, -1], // 10 (Fmaj9)
      [-1, -1, 76, -1, 79, -1, 84, -1, 83, -1, -1, 79, 76, -1, -1, -1], // 11
      [79, -1, -1, 83, -1, -1, 79, -1, 76, -1, 74, -1, 76, -1, -1, -1], // 12 (Am9)
      [-1, -1, 76, -1, 79, -1, 81, -1, 79, -1, -1, 76, 74, -1, -1, -1], // 13
      [74, -1, -1, 76, -1, -1, 79, -1, 76, -1, 74, -1, 72, -1, -1, -1], // 14 (G6sus4)
      [-1, -1, 72, -1, 74, -1, 76, -1, 79, -1, 76, -1, 72, -1, 74, -1], // 15 -> E5 (bar 0!)
    ];

    for (int c = 0; c < 8; c++) {
      final int blockStart = c * 8 * spb;
      final chord = chords[c];

      // Lush continuous chorused pad bed across all 16 bars.
      _addStereoPad(
        pad,
        chord,
        blockStart,
        8 * spb,
        0.44,
        minCutoff: 390.0,
        maxCutoff: 1480.0,
        q: 0.88,
        xfadeSec: 0.42,
        detuneCents: 13.0,
        macroDepth: 0.34,
      );

      // Warm strummed electric piano chords on beat 1 and syncopated bar-2 lift.
      _addEpChord(ep, chord, blockStart, spb * 3, 0.34);
      _addEpChord(ep, chord, blockStart + sp16 * 14, spb * 2, 0.24);
      if (c >= 2 && c <= 6) {
        // Gentle orbital sparkle arp woven through the middle phrases.
        for (int s = 0; s < 32; s += 2) {
          final int note = chord[(s ~/ 2) % chord.length] + 12;
          _addFmBell(
            ep,
            note.toDouble(),
            blockStart + s * sp16,
            sp16 * 2,
            0.085,
            pan: (s % 4 == 0) ? -0.58 : 0.58,
            modRatio: 3.0,
            modIndex: 0.75,
            decayRate: 5.5,
            tailSec: 0.14,
          );
        }
      }

      // Warm pulsing Moog bass with smooth passing notes into each next chord.
      for (int e = 0; e < 16; e++) {
        final int start = blockStart + e * (sp16 * 2);
        final bool octaveLift = e == 7 || e == 13;
        final bool passing = e == 15;
        final int note = passing
            ? nextLeadIn[c]
            : (roots[c] + (octaveLift ? 12 : 0));
        final double vel = (e % 4 == 0) ? 0.54 : (octaveLift ? 0.42 : 0.35);
        _addBassNote(
          bass,
          note.toDouble(),
          start,
          (sp16 * 1.85).round(),
          vel,
          peakHz: octaveLift ? 1050.0 : 740.0,
          floorHz: 175.0,
          q: 0.78,
          envDecay: 3.6,
          subMix: 0.68,
          drive: 1.04,
        );
      }

      // 2 bars of shimmering FM bell melody per chord.
      for (int half = 0; half < 2; half++) {
        final int barIdx = c * 2 + half;
        final line = bellBars[barIdx];
        for (int s = 0; s < 16; s++) {
          final int midi = line[s];
          if (midi < 0) continue;
          final int start = blockStart + (half * 16 + s) * sp16;
          final double pan = ((s + half) % 2 == 0) ? -0.34 : 0.34;
          _addFmBell(
            bells,
            midi.toDouble(),
            start,
            sp16 * 3,
            (s % 4 == 0) ? 0.33 : 0.24,
            pan: pan,
            modRatio: 2.0,
            modIndex: 1.32,
            decayRate: 3.6,
          );
        }
      }
    }

    // Laid-back neon chillwave groove with subtle micro-variations every 4 bars.
    for (int bar = 0; bar < 16; bar++) {
      final int b = bar * 4 * spb;
      _addKick(
        drums,
        b,
        0.58,
        startHz: 132.0,
        endHz: 46.0,
        durationSec: 0.28,
        drive: 1.18,
      );
      _addKick(
        drums,
        b + sp16 * 10,
        0.38,
        startHz: 118.0,
        endHz: 46.0,
        durationSec: 0.22,
        drive: 1.10,
      );
      if (bar % 4 == 3) {
        _addKick(
          drums,
          b + sp16 * 14,
          0.32,
          startHz: 112.0,
          endHz: 46.0,
          durationSec: 0.18,
          drive: 1.08,
        );
      }
      _addSnare(drums, b + spb, 0.30, rng, rimshot: true);
      _addSnare(drums, b + spb * 3, 0.34, rng, rimshot: true);
      if (bar % 4 == 3) {
        _addSnare(drums, b + sp16 * 15, 0.18, rng, rimshot: true);
      }

      for (int s = 0; s < 16; s++) {
        final int swing = (s % 2 == 1) ? (sp16 * 0.12).round() : 0;
        if (s.isEven) {
          _addHat(
            drums,
            b + s * sp16 + swing,
            (s % 4 == 2) ? 0.13 : 0.075,
            rng,
            open: s == 14 && bar.isOdd,
            pan: (s % 4 == 2) ? 0.28 : -0.20,
          );
        } else {
          _addShaker(
            drums,
            b + s * sp16 + swing,
            0.075,
            rng,
            pan: (s % 4 == 1) ? -0.36 : 0.36,
          );
        }
      }
    }

    // Matching subtle cosmic air swells at bar 8 and bar 0 (seam!).
    _addNoiseSweep(pad, 0, spb * 3, spb * 3, 0.08, rng);
    _addNoiseSweep(pad, 32 * spb, spb * 3, spb * 3, 0.08, rng);

    _applyHighPass(pad, 130.0);
    _applyHighPass(ep, 170.0);
    _applyHighPass(bells, 220.0);
    _applyStereoChorus(pad, rateHz: 0.32, depthMs: 4.5, wet: 0.32);
    _applyPingPongDelay(bells, sp16 * 3, 0.42, 0.34);
    _applyStereoReverb(bells, wet: 0.30, decay: 0.74, damp: 0.42);
    _applyStereoReverb(ep, wet: 0.24, decay: 0.70, damp: 0.44);
    _applyStereoReverb(pad, wet: 0.22, decay: 0.74, damp: 0.46);
    _applyBeatPump(pad, spb * 2, 0.20);

    return _finalizeStereoWav(
      [pad, ep, bass, bells, drums],
      [0.64, 0.56, 0.68, 0.58, 0.54],
      targetRms: 0.19,
    );
  }

  // ===========================================================================
  // TRACK 2: BATTLE ROYALE — "Horizon Rush" (126 BPM, 16 bars = 30.476s exact)
  // Euphoric cyber-outrun:
  //   A (0-7):  Em9–Cmaj7–D6–Bm7 | Em9–Cmaj7–Am9–B7
  //   B (8-15): Cmaj7–D6–Em9–G/B | Cmaj7–Am9–D–B7 -> resolves D#5 -> E5!
  // ===========================================================================
  static Uint8List buildBattleRoyale() {
    const int spb = 21000; // Exact @ 126 BPM, 44.1 kHz
    const int sp16 = 5250;
    const int beats = 64; // 16 bars
    const int total = beats * spb; // 1,344,000 exact
    final rng = math.Random(101);

    final pad = _StereoBuf(total);
    final bass = _StereoBuf(total);
    final arp = _StereoBuf(total);
    final lead = _StereoBuf(total);
    final drums = _StereoBuf(total);

    const chords = <List<int>>[
      [52, 59, 62, 66, 67], // 0: Em9
      [48, 55, 59, 64], // 1: Cmaj7
      [50, 57, 62, 66], // 2: D6
      [47, 54, 57, 62], // 3: Bm7
      [52, 59, 62, 66, 67], // 4: Em9
      [48, 55, 59, 64], // 5: Cmaj7
      [45, 52, 55, 60], // 6: Am7
      [47, 54, 57, 63], // 7: B7
      [48, 55, 59, 64], // 8: Cmaj7 (chorus lift)
      [50, 57, 62, 66], // 9: D
      [52, 59, 62, 67], // 10: Em7
      [47, 55, 59, 62], // 11: G/B
      [48, 55, 59, 64], // 12: Cmaj7
      [45, 52, 55, 60], // 13: Am7
      [50, 57, 62, 66], // 14: D
      [47, 54, 57, 63], // 15: B7 -> magnetic pull into Em9!
    ];
    const roots = <int>[
      40, 36, 38, 35, 40, 36, 33, 35,
      36, 38, 40, 35, 36, 33, 38, 35,
    ];

    // 16-bar catchy outrun hook; bar 15 ends on D#5 (75) resolving to E5 (76) on bar 0!
    const leadBars = <List<int>>[
      [76, -1, 79, -1, 76, -1, 74, -1, 71, -1, -1, 74, 76, -1, -1, -1], // 0
      [72, -1, 76, -1, 79, -1, 76, -1, 74, -1, 72, -1, 71, -1, -1, -1], // 1
      [74, -1, 78, -1, 81, -1, 78, -1, 74, -1, -1, 76, 78, -1, 76, -1], // 2
      [71, -1, -1, 74, 78, -1, 74, -1, 71, -1, 69, -1, 71, -1, 74, -1], // 3
      [76, -1, 79, -1, 83, -1, 79, -1, 76, -1, -1, 79, 83, -1, -1, -1], // 4
      [84, -1, -1, 83, 79, -1, 76, -1, 74, -1, 72, -1, 76, -1, -1, -1], // 5
      [81, -1, 79, -1, 76, -1, 72, -1, 74, -1, 76, -1, 79, -1, 81, -1], // 6
      [78, -1, -1, 75, 78, -1, 83, -1, 81, -1, 78, -1, 75, -1, 76, -1], // 7 -> Cmaj7
      [79, -1, -1, 76, 79, -1, 84, -1, 83, -1, 79, -1, 76, -1, -1, -1], // 8 (chorus)
      [81, -1, -1, 78, 81, -1, 86, -1, 83, -1, 81, -1, 78, -1, -1, -1], // 9
      [83, -1, 79, -1, 76, -1, 79, -1, 83, -1, 86, -1, 83, -1, 79, -1], // 10
      [79, -1, -1, 78, 74, -1, 71, -1, 74, -1, 78, -1, 79, -1, -1, -1], // 11
      [76, -1, 79, -1, 84, -1, 83, -1, 79, -1, 76, -1, 79, -1, -1, -1], // 12
      [81, -1, -1, 79, 76, -1, 72, -1, 76, -1, 79, -1, 81, -1, -1, -1], // 13
      [81, -1, 78, -1, 74, -1, 78, -1, 81, -1, 83, -1, 81, -1, 78, -1], // 14
      [78, -1, -1, 75, 78, -1, 83, -1, 78, -1, 75, -1, 71, -1, 75, -1], // 15 -> E5 (bar 0!)
    ];

    for (int bar = 0; bar < 16; bar++) {
      final int barStart = bar * 4 * spb;
      final bool isChorus = bar >= 8 && bar <= 13;

      _addStereoPad(
        pad,
        chords[bar],
        barStart,
        4 * spb,
        isChorus ? 0.38 : 0.32,
        minCutoff: 540.0,
        maxCutoff: isChorus ? 2450.0 : 1950.0,
        q: 0.78,
        xfadeSec: 0.22,
        detuneCents: 13.0,
      );

      // Rolling 16th-note outrun Moog bass with octave pops and passing approach.
      final int nextRoot = roots[(bar + 1) % 16];
      for (int s = 0; s < 16; s++) {
        final int start = barStart + s * sp16;
        final bool oct = s == 2 || s == 6 || s == 10 || s == 14;
        final bool approach = s == 15 && bar.isOdd;
        final int midi = approach
            ? (nextRoot > roots[bar] ? nextRoot - 1 : nextRoot + 1)
            : (roots[bar] + (oct ? 12 : 0));
        final bool accent = s % 4 == 0 || s == 14;
        _addBassNote(
          bass,
          midi.toDouble(),
          start,
          (sp16 * 0.92).round(),
          accent ? 0.62 : 0.46,
          peakHz: accent ? 2550.0 : 1550.0,
          floorHz: 230.0,
          q: 0.66,
          envDecay: 6.2,
          subMix: 0.48,
        );
      }

      // Sparkling stereo arp (8ths in A-section, denser 16ths in chorus lift).
      final chord = chords[bar];
      final int arpStep = isChorus ? 1 : 2;
      for (int s = 0; s < 16; s += arpStep) {
        final int idx = (s ~/ arpStep) % chord.length;
        final int midi = chord[idx] + (isChorus && s % 4 == 3 ? 24 : 12);
        _addFmBell(
          arp,
          midi.toDouble(),
          barStart + s * sp16,
          sp16 * arpStep,
          isChorus ? 0.17 : 0.19,
          pan: (s % 2 == 0) ? -0.64 : 0.64,
          modRatio: 3.0,
          modIndex: 1.05,
          decayRate: 6.4,
          tailSec: 0.14,
        );
      }

      // Main neon lead with portamento slides + subtle octave shimmer in chorus.
      final line = leadBars[bar];
      int prevMidi = -1;
      for (int s = 0; s < 16; s++) {
        final int midi = line[s];
        if (midi < 0) continue;
        final bool slide =
            prevMidi > 0 && (midi - prevMidi).abs() <= 5 && (s == 6 || s == 12);
        final int start = barStart + s * sp16;
        _addSynthLead(
          lead,
          midi.toDouble(),
          start,
          (sp16 * 1.95).round(),
          isChorus ? 0.36 : 0.31,
          pan: (s % 4 == 0) ? -0.15 : 0.15,
          peakHz: isChorus ? 5600.0 : 4400.0,
          floorHz: 720.0,
          q: 0.72,
          decayRate: 4.3,
          slideFromMidi: slide ? prevMidi.toDouble() : -1.0,
        );
        if (isChorus && s % 4 == 0) {
          _addFmBell(
            lead,
            (midi + 12).toDouble(),
            start,
            sp16 * 2,
            0.12,
            pan: (s % 8 == 0) ? 0.35 : -0.35,
            modRatio: 2.0,
            modIndex: 0.9,
            decayRate: 5.5,
            tailSec: 0.12,
          );
        }
        prevMidi = midi;
      }
    }

    // Punchy 4-on-the-floor kit + balanced phrase micro-fills at bars 3, 7, 11, 15.
    for (int beat = 0; beat < beats; beat++) {
      final int bStart = beat * spb;
      _addKick(drums, bStart, 0.78);
      if (beat % 2 == 1) {
        _addSnare(drums, bStart, 0.56, rng);
      }
      _addHat(
        drums,
        bStart + sp16 * 2,
        0.24,
        rng,
        open: beat % 4 == 3,
        pan: 0.24,
      );
      _addShaker(drums, bStart + sp16, 0.085, rng, pan: -0.32);
      _addShaker(drums, bStart + sp16 * 3, 0.10, rng, pan: 0.32);
    }

    // Subtle balanced fills at bars 3, 7, 11, and 15 so bar 15 blends naturally.
    for (final fillBar in const [3, 7, 11, 15]) {
      final int fillBeat = fillBar * 4 + 3;
      final int fStart = fillBeat * spb;
      if (fillBar == 7 || fillBar == 15) {
        _addTom(drums, fStart - sp16 * 2, 235.0, 142.0, 0.48, pan: -0.42);
        _addTom(drums, fStart, 190.0, 112.0, 0.50, pan: -0.10);
        _addTom(drums, fStart + sp16 * 2, 148.0, 86.0, 0.54, pan: 0.38);
      } else {
        _addSnare(drums, fStart + sp16 * 2, 0.34, rng);
        _addTom(drums, fStart + sp16 * 3, 175.0, 102.0, 0.44, pan: 0.28);
      }
    }

    // Matching smooth noise risers/downlifters on bar 8 and bar 0 (seam!).
    _addNoiseSweep(pad, 0, spb * 4, spb * 2, 0.12, rng);
    _addNoiseSweep(pad, 32 * spb, spb * 4, spb * 2, 0.12, rng);

    _applyHighPass(pad, 140.0);
    _applyHighPass(arp, 240.0);
    _applyHighPass(lead, 200.0);
    _applyStereoChorus(pad, rateHz: 0.45, depthMs: 3.8, wet: 0.28);
    _applyPingPongDelay(lead, sp16 * 3, 0.36, 0.28);
    _applyStereoReverb(lead, wet: 0.22, decay: 0.66, damp: 0.40);
    _applyStereoReverb(pad, wet: 0.22, decay: 0.68, damp: 0.44);
    _applyStereoReverb(drums, wet: 0.08, decay: 0.45, damp: 0.52);
    _applyBeatPump(pad, spb, 0.46);
    _applyBeatPump(bass, spb, 0.28);

    return _finalizeStereoWav(
      [pad, bass, arp, lead, drums],
      [0.44, 0.72, 0.36, 0.56, 0.78],
      targetRms: 0.22,
    );
  }

  // ===========================================================================
  // TRACK 3: ENDLESS SURVIVAL — "Overdrive Swarm" (140 BPM, 16 bars = 27.429s)
  // High-adrenaline darksynth:
  //   A (0-7):  Dm–Dm/C–Bbmaj7–A7 | Dm–Gm7–Bbmaj7–A7
  //   B (8-15): Bb–C–Dm–F/A       | Gm7–Bbmaj7–C–A7 -> C#5 resolves to D5!
  // ===========================================================================
  static Uint8List buildSurvival() {
    const int spb = 18900; // Exact @ 140 BPM, 44.1 kHz
    const int sp16 = 4725;
    const int beats = 64; // 16 bars
    const int total = beats * spb; // 1,209,600 exact
    final rng = math.Random(202);

    final pad = _StereoBuf(total);
    final bass = _StereoBuf(total);
    final arp = _StereoBuf(total);
    final lead = _StereoBuf(total);
    final stabs = _StereoBuf(total);
    final drums = _StereoBuf(total);

    const chords = <List<int>>[
      [50, 57, 62, 65], // 0: Dm
      [48, 57, 62, 65], // 1: Dm/C
      [46, 53, 57, 62], // 2: Bbmaj7
      [45, 52, 55, 61], // 3: A7
      [50, 57, 62, 65], // 4: Dm
      [43, 50, 53, 58], // 5: Gm7
      [46, 53, 57, 62], // 6: Bbmaj7
      [45, 52, 57, 61], // 7: A7
      [46, 53, 58, 62], // 8: Bb (heroic surge)
      [48, 55, 60, 64], // 9: C
      [50, 57, 62, 65], // 10: Dm
      [45, 53, 57, 60], // 11: F/A
      [43, 50, 53, 58], // 12: Gm7
      [46, 53, 57, 62], // 13: Bbmaj7
      [48, 55, 60, 64], // 14: C
      [45, 52, 57, 61], // 15: A7 -> harmonic minor pull into Dm!
    ];
    const roots = <int>[
      38, 36, 34, 33, 38, 43, 34, 33,
      34, 36, 38, 33, 43, 34, 36, 33,
    ];

    const arpGroups = <List<int>>[
      [62, 65, 69, 74, 70, 69, 65, 69], // Dm
      [60, 65, 69, 74, 72, 69, 65, 69], // Dm/C
      [58, 62, 65, 70, 69, 65, 62, 65], // Bb
      [61, 64, 69, 73, 76, 73, 69, 64], // A7
      [62, 67, 70, 74, 72, 70, 67, 62], // Gm7
      [60, 64, 67, 72, 74, 72, 67, 64], // C
      [60, 65, 69, 72, 74, 72, 69, 65], // F/A
    ];
    const barArpIdx = <int>[
      0, 1, 2, 3, 0, 4, 2, 3,
      2, 5, 0, 6, 4, 2, 5, 3,
    ];

    // Urgent darksynth lead weaving across bar 15 -> bar 0 (C#5 -> D5).
    const leadBars = <List<int>>[
      [74, -1, -1, 77, 74, -1, -1, -1, 72, -1, 74, -1, 77, -1, -1, -1], // 0
      [76, -1, -1, 74, 72, -1, -1, -1, 69, -1, 72, -1, 74, -1, -1, -1], // 1
      [70, -1, -1, 74, 77, -1, 74, -1, 70, -1, -1, 72, 74, -1, -1, -1], // 2
      [73, -1, -1, 76, 79, -1, 76, -1, 73, -1, 69, -1, 73, -1, -1, -1], // 3
      [74, -1, 77, -1, 81, -1, 77, -1, 74, -1, -1, 77, 81, -1, -1, -1], // 4
      [82, -1, -1, 81, 79, -1, 77, -1, 74, -1, 70, -1, 74, -1, -1, -1], // 5
      [77, -1, 74, -1, 70, -1, 74, -1, 77, -1, 81, -1, 77, -1, -1, -1], // 6
      [76, -1, -1, 73, 76, -1, 81, -1, 79, -1, 76, -1, 73, -1, 74, -1], // 7 -> Bb
      [77, -1, -1, 74, 77, -1, 82, -1, 81, -1, 77, -1, 74, -1, -1, -1], // 8 (surge)
      [79, -1, -1, 76, 79, -1, 84, -1, 81, -1, 79, -1, 76, -1, -1, -1], // 9
      [81, -1, 77, -1, 74, -1, 77, -1, 81, -1, 86, -1, 81, -1, 77, -1], // 10
      [81, -1, -1, 79, 77, -1, 72, -1, 74, -1, 77, -1, 79, -1, -1, -1], // 11
      [79, -1, 77, -1, 74, -1, 70, -1, 74, -1, 77, -1, 79, -1, -1, -1], // 12
      [81, -1, -1, 77, 74, -1, 70, -1, 74, -1, 77, -1, 81, -1, -1, -1], // 13
      [79, -1, 76, -1, 72, -1, 76, -1, 79, -1, 84, -1, 79, -1, 76, -1], // 14
      [76, -1, -1, 73, 76, -1, 81, -1, 79, -1, 76, -1, 73, -1, 73, -1], // 15 -> D5 (bar 0!)
    ];

    for (int bar = 0; bar < 16; bar++) {
      final int barStart = bar * 4 * spb;
      // Smooth periodic intensity wave (identical at bar 0 and bar 16!).
      final double macro = 0.5 - 0.5 * math.cos(_twoPi * (bar / 16.0));
      final double intensity = 0.72 + 0.28 * macro;

      _addStereoPad(
        pad,
        chords[bar],
        barStart,
        4 * spb,
        0.30,
        minCutoff: 420.0,
        maxCutoff: 1550.0 + macro * 550.0,
        q: 0.72,
        xfadeSec: 0.20,
        detuneCents: 15.0,
      );

      final seq = arpGroups[barArpIdx[bar]];
      for (int s = 0; s < 16; s++) {
        final int start = barStart + s * sp16;
        final bool isAccent = s % 4 == 0 || s % 4 == 3;
        final int bMidi = roots[bar] + (s % 4 == 3 ? 12 : 0);

        // Gritty darksynth acid bassline with smooth periodic filter motion.
        _addBassNote(
          bass,
          bMidi.toDouble(),
          start,
          (sp16 * 0.90).round(),
          isAccent ? 0.62 : 0.45,
          peakHz: (2000.0 + (s % 8) * 70.0) * intensity,
          floorHz: 250.0,
          q: 0.58,
          envDecay: 6.4,
          subMix: 0.40,
          drive: 1.36,
        );

        // Relentless stereo 16th-note darksynth arpeggio.
        final int lift = (bar >= 8 && s % 4 == 2) ? 12 : 0;
        _addSynthLead(
          arp,
          (seq[s % seq.length] + lift).toDouble(),
          start,
          (sp16 * 0.92).round(),
          (s % 4 == 0) ? 0.28 : 0.19,
          pan: (s % 2 == 0) ? -0.54 : 0.54,
          peakHz: 4600.0 * intensity,
          floorHz: 680.0,
          q: 0.66,
          decayRate: 7.2,
          pulseDuty: 0.24,
          vibratoDepth: 0.0,
        );
      }

      // Dramatic dark brass stabs on odd bars.
      if (bar.isOdd) {
        _addStereoStab(stabs, chords[bar], barStart, sp16 * 3, 0.42);
        _addStereoStab(stabs, chords[bar], barStart + sp16 * 6, sp16 * 2, 0.36);
        _addStereoStab(
          stabs,
          chords[bar],
          barStart + sp16 * 12,
          sp16 * 2,
          0.40,
        );
      }

      // Cutting neon lead melody.
      final line = leadBars[bar];
      int prev = -1;
      for (int s = 0; s < 16; s++) {
        final int midi = line[s];
        if (midi < 0) continue;
        final bool slide =
            prev > 0 && (midi - prev).abs() <= 5 && (s == 3 || s == 12);
        _addSynthLead(
          lead,
          midi.toDouble(),
          barStart + s * sp16,
          (sp16 * 1.85).round(),
          (bar >= 8 && bar <= 13) ? 0.34 : 0.29,
          pan: (s % 4 == 0) ? -0.18 : 0.18,
          peakHz: 5200.0 * intensity,
          floorHz: 740.0,
          q: 0.70,
          decayRate: 4.5,
          pulseDuty: 0.28,
          slideFromMidi: slide ? prev.toDouble() : -1.0,
        );
        prev = midi;
      }
    }

    // Relentless darksynth kit with balanced double-kick fills every 4 bars.
    for (int beat = 0; beat < beats; beat++) {
      final int bStart = beat * spb;
      _addKick(
        drums,
        bStart,
        0.80,
        startHz: 198.0,
        endHz: 48.0,
        durationSec: 0.20,
        drive: 1.52,
      );
      if (beat % 2 == 1) {
        _addSnare(drums, bStart, 0.56, rng);
      }
      // Subtle push fills at the end of every 4-bar block (bars 3, 7, 11, 15).
      if (beat % 16 == 15) {
        _addKick(
          drums,
          bStart + sp16 * 2,
          0.56,
          startHz: 178.0,
          endHz: 48.0,
          durationSec: 0.16,
        );
        _addSnare(drums, bStart + sp16 * 3, 0.42, rng);
      } else if (beat % 32 == 30) {
        _addKick(
          drums,
          bStart + sp16 * 2,
          0.52,
          startHz: 175.0,
          endHz: 48.0,
          durationSec: 0.16,
        );
      }

      for (int s = 0; s < 4; s++) {
        if (s == 0 && beat % 2 == 0) continue;
        _addHat(
          drums,
          bStart + s * sp16,
          s == 2 ? 0.23 : 0.10,
          rng,
          open: s == 2 && beat % 4 == 3,
          pan: s.isEven ? 0.28 : -0.28,
        );
      }
    }

    _addNoiseSweep(pad, 0, spb * 4, spb * 2, 0.13, rng);
    _addNoiseSweep(pad, 32 * spb, spb * 4, spb * 2, 0.13, rng);

    _applyHighPass(pad, 150.0);
    _applyHighPass(arp, 260.0);
    _applyHighPass(lead, 220.0);
    _applyHighPass(stabs, 180.0);
    _applyStereoChorus(pad, rateHz: 0.52, depthMs: 3.6, wet: 0.26);
    _applyPingPongDelay(arp, sp16 * 3, 0.28, 0.20);
    _applyPingPongDelay(lead, sp16 * 3, 0.34, 0.26);
    _applyStereoReverb(stabs, wet: 0.24, decay: 0.62, damp: 0.42);
    _applyStereoReverb(lead, wet: 0.20, decay: 0.60, damp: 0.42);
    _applyStereoReverb(drums, wet: 0.08, decay: 0.44, damp: 0.50);
    _applyBeatPump(pad, spb, 0.54);
    _applyBeatPump(bass, spb, 0.30);

    return _finalizeStereoWav(
      [pad, bass, arp, lead, stabs, drums],
      [0.36, 0.72, 0.42, 0.50, 0.44, 0.78],
      targetRms: 0.23,
    );
  }

  // ===========================================================================
  // TRACK 4: 5v5 TEAM CLASH — "Prism Clash" (135 BPM, 16 bars = 28.444s exact)
  // Competitive future-funk / electro-arcade:
  //   A (0-7):  Cm9–Abmaj7–Bb6–Gm7   | Cm9–Fm9–Abmaj7–G7
  //   B (8-15): Abmaj7–Bb6–Cm9–Eb/G  | Fm9–Gm7–Abmaj7–G7 -> B4 resolves to C5!
  // ===========================================================================
  static Uint8List buildTeam5v5() {
    const int spb = 19600; // Exact @ 135 BPM, 44.1 kHz
    const int sp16 = 4900;
    const int beats = 64; // 16 bars
    const int total = beats * spb; // 1,254,400 exact
    final rng = math.Random(303);

    final pad = _StereoBuf(total);
    final stabs = _StereoBuf(total);
    final arp = _StereoBuf(total);
    final bass = _StereoBuf(total);
    final lead = _StereoBuf(total);
    final drums = _StereoBuf(total);

    const chords = <List<int>>[
      [55, 60, 62, 63, 67], // 0: Cm9
      [56, 60, 63, 67], // 1: Abmaj7
      [58, 62, 65, 67], // 2: Bb6
      [55, 58, 62, 65], // 3: Gm7
      [55, 60, 62, 63, 67], // 4: Cm9
      [53, 56, 60, 63, 67], // 5: Fm9
      [56, 60, 63, 67], // 6: Abmaj7
      [55, 59, 62, 65], // 7: G7
      [56, 60, 63, 67], // 8: Abmaj7 (competitive push)
      [58, 62, 65, 67], // 9: Bb6
      [55, 60, 62, 63, 67], // 10: Cm9
      [55, 58, 63, 67], // 11: Eb/G
      [53, 56, 60, 63, 67], // 12: Fm9
      [55, 58, 62, 65], // 13: Gm7
      [56, 60, 63, 67], // 14: Abmaj7
      [55, 59, 62, 65], // 15: G7 -> snappy turnaround into Cm9!
    ];
    const roots = <int>[
      36, 44, 46, 43, 36, 41, 44, 43,
      44, 46, 36, 43, 41, 43, 44, 43,
    ];

    const stabStepsA = <int>[0, 3, 6, 10, 14];
    const stabStepsB = <int>[0, 3, 6, 8, 11, 14];
    const bassSteps = <int>[0, 2, 3, 6, 8, 10, 11, 14, 15];

    // Heroic future-funk melody; bar 15 ends on B4 (71) -> C5 (72) / Eb5 (75) into bar 0!
    const leadBars = <List<int>>[
      [72, -1, 75, -1, 79, -1, 75, 74, 72, -1, -1, 74, 75, -1, 79, -1], // 0
      [-1, -1, 72, -1, 75, -1, 80, -1, 79, -1, 75, -1, 72, -1, -1, -1], // 1
      [-1, -1, 74, -1, 77, -1, 82, -1, 79, -1, 77, -1, 74, -1, 77, -1], // 2
      [-1, -1, 74, -1, 77, -1, 79, -1, 77, -1, 74, -1, 70, -1, -1, -1], // 3
      [72, -1, 75, -1, 79, -1, 84, -1, 82, -1, 79, -1, 75, -1, 79, -1], // 4
      [-1, -1, 77, -1, 80, -1, 84, -1, 80, -1, 77, -1, 75, -1, -1, -1], // 5
      [-1, -1, 75, -1, 79, -1, 80, -1, 84, -1, 80, -1, 79, -1, 75, -1], // 6
      [-1, -1, 74, -1, 79, -1, 83, 81, 79, -1, 77, -1, 74, -1, 71, -1], // 7 -> Abmaj7
      [75, -1, -1, 79, 80, -1, 84, -1, 82, -1, 80, -1, 79, -1, 75, -1], // 8 (push)
      [77, -1, -1, 79, 82, -1, 86, -1, 84, -1, 82, -1, 79, -1, -1, -1], // 9
      [84, -1, 82, -1, 79, -1, 75, -1, 79, -1, 82, -1, 84, -1, -1, -1], // 10
      [82, -1, -1, 79, 75, -1, 79, -1, 82, -1, 79, -1, 75, -1, -1, -1], // 11
      [77, -1, 80, -1, 84, -1, 80, -1, 77, -1, 75, -1, 77, -1, 80, -1], // 12
      [79, -1, -1, 77, 74, -1, 77, -1, 79, -1, 82, -1, 79, -1, -1, -1], // 13
      [80, -1, 79, -1, 75, -1, 79, -1, 80, -1, 84, -1, 80, -1, 79, -1], // 14
      [79, -1, -1, 77, 74, -1, 79, 81, 83, -1, 79, -1, 74, -1, 71, -1], // 15 -> C5 (bar 0!)
    ];

    for (int bar = 0; bar < 16; bar++) {
      final int barStart = bar * 4 * spb;
      final bool isPush = bar >= 8 && bar <= 13;

      // Subtle continuous stereo pad glue so future-funk stabs never feel hollow.
      _addStereoPad(
        pad,
        chords[bar],
        barStart,
        4 * spb,
        isPush ? 0.28 : 0.22,
        minCutoff: 520.0,
        maxCutoff: 1900.0,
        q: 0.80,
        xfadeSec: 0.20,
        detuneCents: 11.0,
      );

      // Bright future-funk stereo chord stabs.
      final steps = isPush ? stabStepsB : stabStepsA;
      for (final step in steps) {
        _addStereoStab(
          stabs,
          chords[bar],
          barStart + step * sp16,
          (sp16 * 1.65).round(),
          step == 0 ? 0.48 : 0.36,
          peakHz: step == 0 ? 4900.0 : 3700.0,
        );
      }

      // Shimmering high stereo funk pluck during the B-section push.
      if (bar >= 8) {
        final chord = chords[bar];
        for (int e = 0; e < 8; e++) {
          _addFmBell(
            arp,
            (chord[e % chord.length] + 12).toDouble(),
            barStart + e * (sp16 * 2),
            sp16 * 2,
            0.15,
            pan: e.isEven ? -0.58 : 0.58,
            modRatio: 2.0,
            modIndex: 1.15,
            decayRate: 6.2,
            tailSec: 0.12,
          );
        }
      }

      // Bouncy slap/FM-style octave bass with snappy syncopated pops & slides.
      for (final step in bassSteps) {
        final bool pop = step == 3 || step == 10 || step == 15;
        final double note = (roots[bar] + (pop ? 12 : 0)).toDouble();
        _addBassNote(
          bass,
          note,
          barStart + step * sp16,
          (sp16 * (pop ? 0.85 : 1.35)).round(),
          pop ? 0.54 : 0.62,
          peakHz: pop ? 3100.0 : 1900.0,
          floorHz: 245.0,
          q: 0.62,
          envDecay: pop ? 7.4 : 4.8,
          subMix: 0.44,
          slideFromMidi: step == 11 ? (roots[bar] + 10).toDouble() : -1.0,
        );
      }

      // Heroic competitive lead with expressive slides.
      final line = leadBars[bar];
      int prev = -1;
      for (int s = 0; s < 16; s++) {
        final int midi = line[s];
        if (midi < 0) continue;
        final bool slide =
            prev > 0 && (midi - prev).abs() <= 5 && (s == 6 || s == 14);
        _addSynthLead(
          lead,
          midi.toDouble(),
          barStart + s * sp16,
          (sp16 * 1.75).round(),
          isPush ? 0.36 : 0.32,
          pan: (s % 4 == 2) ? -0.22 : 0.22,
          peakHz: isPush ? 5500.0 : 5000.0,
          floorHz: 780.0,
          q: 0.68,
          decayRate: 4.6,
          pulseDuty: 0.35,
          slideFromMidi: slide ? prev.toDouble() : -1.0,
        );
        prev = midi;
      }
    }

    // Energetic breakbeat-flavored groove + balanced fills at bars 3, 7, 11, 15.
    for (int beat = 0; beat < beats; beat++) {
      final int bStart = beat * spb;
      _addKick(
        drums,
        bStart,
        0.78,
        startHz: 185.0,
        endHz: 48.0,
        durationSec: 0.21,
      );
      if (beat % 4 == 3) {
        _addKick(
          drums,
          bStart + sp16 * 2,
          0.52,
          startHz: 158.0,
          endHz: 48.0,
          durationSec: 0.16,
        );
      }
      if (beat % 2 == 1) {
        _addSnare(drums, bStart, 0.56, rng);
      }
      _addHat(
        drums,
        bStart + sp16 * 2,
        0.24,
        rng,
        open: beat % 4 == 1,
        pan: 0.28,
      );
      _addHat(drums, bStart + sp16 * 3, 0.13, rng, pan: -0.24);
      _addShaker(drums, bStart + sp16, 0.09, rng, pan: 0.34);
    }

    for (final fillBar in const [3, 7, 11, 15]) {
      final int fill = (fillBar * 4 + 3) * spb;
      _addTom(drums, fill, 220.0, 130.0, 0.48, pan: -0.35);
      _addTom(drums, fill + sp16 * 2, 165.0, 96.0, 0.52, pan: 0.35);
    }

    _addNoiseSweep(pad, 0, spb * 4, spb * 2, 0.11, rng);
    _addNoiseSweep(pad, 32 * spb, spb * 4, spb * 2, 0.11, rng);

    _applyHighPass(pad, 150.0);
    _applyHighPass(stabs, 170.0);
    _applyHighPass(arp, 260.0);
    _applyHighPass(lead, 210.0);
    _applyStereoChorus(pad, rateHz: 0.48, depthMs: 3.5, wet: 0.26);
    _applyPingPongDelay(lead, sp16 * 3, 0.32, 0.25);
    _applyStereoReverb(stabs, wet: 0.22, decay: 0.58, damp: 0.42);
    _applyStereoReverb(lead, wet: 0.20, decay: 0.56, damp: 0.42);
    _applyStereoReverb(drums, wet: 0.08, decay: 0.42, damp: 0.52);
    _applyBeatPump(pad, spb, 0.44);
    _applyBeatPump(stabs, spb, 0.38);
    _applyBeatPump(bass, spb, 0.26);

    return _finalizeStereoWav(
      [pad, stabs, arp, bass, lead, drums],
      [0.42, 0.50, 0.32, 0.72, 0.52, 0.78],
      targetRms: 0.22,
    );
  }
}