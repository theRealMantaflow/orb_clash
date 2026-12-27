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
  static const int _sampleRate = 22050;
  static const double _bgmVolumeNormal = 0.34;
  static const double _bgmVolumeDucked = 0.13;
  static const String _bgmCacheVersion = 'v1';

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
        bgmPaths.removeWhere((key, _) => missingKeys.contains(key) && !okSet.contains(key));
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
  // Retro PCM WAV Synthesis Helpers (16-bit mono @ 22,050 Hz, ~0.82 peak gain)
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
// Off-Isolate Seamless Synthwave / Arcade BGM Loop Generator
// =============================================================================
//
// All 4 tracks are rendered into circular float buffers using modular index
// wrap-around (`idx % totalSamples`), so pad tails, arpeggios, and echo repeats
// fold seamlessly from the end of bar 8 straight into beat 1 of bar 1 with ZERO
// click, dip, or discontinuity.

List<String> _synthesizeAndWriteBgmTracks(
  String tempDirPath,
  List<String> keys,
) {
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
    } catch (_) {
      // Skip failing track without blocking others.
    }
  }
  return written;
}

class _BgmSynth {
  static const int _sr = AudioService._sampleRate;
  static const double _twoPi = math.pi * 2.0;

  static double _midiToFreq(int midi) =>
      440.0 * math.pow(2.0, (midi - 69) / 12.0).toDouble();

  static double _softSaw(double phase) {
    // Band-limited feeling 4-harmonic saw (warm, zero harsh aliasing @ 22.05kHz).
    return math.sin(phase) * 0.62 +
        math.sin(phase * 2.0) * 0.30 +
        math.sin(phase * 3.0) * 0.17 +
        math.sin(phase * 4.0) * 0.09;
  }

  static double _triangle(double phase) {
    final double t = phase / _twoPi;
    return 4.0 * (t - (t + 0.5).floor()).abs() - 1.0;
  }

  static double _pulse(double phase, double duty) {
    final double t = (phase / _twoPi) % 1.0;
    return t < duty ? 1.0 : -1.0;
  }

  /// Adds a warm low-passed chord pad circularly so bar 8 decays seamlessly into bar 1.
  static void _addPadChord(
    Float64List buf,
    List<int> midiNotes,
    int startSample,
    int durSamples,
    double gain, {
    double cutoff = 0.11,
    double attackRatio = 0.12,
    double releaseRatio = 0.22,
  }) {
    final int total = buf.length;
    final int attackSamples = math.max(1, (durSamples * attackRatio).round());
    final int tailSamples = (durSamples * releaseRatio).round();
    final int renderLen = durSamples + tailSamples;
    final double perVoiceGain = gain / midiNotes.length;

    final freqs = List<double>.generate(
      midiNotes.length,
      (i) => _midiToFreq(midiNotes[i]),
    );
    final p1 = List<double>.filled(midiNotes.length, 0.0);
    final p2 = List<double>.filled(midiNotes.length, 0.0);
    double lpState = 0.0;

    for (int i = 0; i < renderLen; i++) {
      double env;
      if (i < attackSamples) {
        final double u = i / attackSamples;
        env = u * u * (3.0 - 2.0 * u);
      } else if (i < durSamples) {
        env = 1.0;
      } else {
        final double u = (i - durSamples) / math.max(1, tailSamples);
        env = (1.0 - u);
        env *= env;
      }

      double sum = 0.0;
      for (int v = 0; v < freqs.length; v++) {
        final double detune = v.isEven ? 1.003 : 0.997;
        p1[v] += _twoPi * freqs[v] / _sr;
        p2[v] += _twoPi * freqs[v] * detune / _sr;
        sum += (_softSaw(p1[v]) * 0.55 + _triangle(p2[v]) * 0.45);
      }

      // Gentle 1-pole low-pass sweep for silky synthwave warmth.
      final double lfo = 0.8 + 0.25 * math.sin(_twoPi * (i / durSamples));
      final double alpha = (cutoff * lfo).clamp(0.02, 0.45);
      lpState += alpha * (sum - lpState);

      final int idx = (startSample + i) % total;
      buf[idx] += lpState * env * perVoiceGain;
    }
  }

  /// Adds a tight plucked bass note with 1-pole filter envelope.
  static void _addBassNote(
    Float64List buf,
    int midi,
    int startSample,
    int durSamples,
    double gain, {
    double filterPeak = 0.34,
    double filterFloor = 0.06,
    double decayRate = 4.2,
    double subMix = 0.55,
  }) {
    final int total = buf.length;
    final double freq = _midiToFreq(midi);
    final double inc = _twoPi * freq / _sr;
    final int attackSamples = math.max(1, (_sr * 0.004).round());
    final int releaseSamples = math.max(1, (_sr * 0.012).round());
    final int renderLen = durSamples + releaseSamples;
    double phase = 0.0;
    double lp = 0.0;

    for (int i = 0; i < renderLen; i++) {
      final double u = i / math.max(1, durSamples);
      double env;
      if (i < attackSamples) {
        env = i / attackSamples;
      } else if (i < durSamples) {
        env = math.exp(-u * decayRate) * 0.72 + 0.28 * (1.0 - u);
      } else {
        final double ru = (i - durSamples) / releaseSamples;
        final double tailStart = math.exp(-decayRate) * 0.72;
        env = tailStart * (1.0 - ru);
      }

      phase += inc;
      final double saw = _softSaw(phase);
      final double sub = math.sin(phase);
      final double alpha =
          (filterFloor + (filterPeak - filterFloor) * math.exp(-u * 6.5))
              .clamp(0.02, 0.75);
      lp += alpha * (saw - lp);

      final int idx = (startSample + i) % total;
      buf[idx] += (lp * (1.0 - subMix) + sub * subMix) * env * gain;
    }
  }

  /// Adds a sparkling synth pluck / arpeggio / lead note.
  static void _addPluckNote(
    Float64List buf,
    int midi,
    int startSample,
    int durSamples,
    double gain, {
    double brightness = 0.35,
    double decayRate = 4.6,
    bool glassy = false,
  }) {
    final int total = buf.length;
    final double freq = _midiToFreq(midi);
    final double inc = _twoPi * freq / _sr;
    final int attackSamples = math.max(1, (_sr * 0.005).round());
    final int tailSamples = (_sr * 0.08).round();
    final int renderLen = durSamples + tailSamples;
    double phase = 0.0;
    double lp = 0.0;

    for (int i = 0; i < renderLen; i++) {
      final double u = i / math.max(1, renderLen);
      final double env = (i < attackSamples)
          ? (i / attackSamples)
          : math.exp(-u * decayRate) * (1.0 - u * 0.15);

      phase += inc;
      final double raw = glassy
          ? (math.sin(phase) * 0.62 +
                math.sin(phase * 2.0) * 0.24 * math.exp(-u * 6.0) +
                _triangle(phase * 3.0) * 0.14 * math.exp(-u * 9.0))
          : (_softSaw(phase) * 0.55 + _pulse(phase, 0.28) * 0.25 + math.sin(phase) * 0.20);
      final double alpha =
          (0.08 + brightness * math.exp(-u * 5.0)).clamp(0.04, 0.72);
      lp += alpha * (raw - lp);

      final int idx = (startSample + i) % total;
      buf[idx] += lp * env * gain;
    }
  }

  /// Adds a punchy synthesized chord stab.
  static void _addStabChord(
    Float64List buf,
    List<int> midiNotes,
    int startSample,
    int durSamples,
    double gain,
  ) {
    final double perVoice = gain / midiNotes.length;
    for (int i = 0; i < midiNotes.length; i++) {
      _addPluckNote(
        buf,
        midiNotes[i],
        startSample,
        durSamples,
        perVoice,
        brightness: 0.42,
        decayRate: 5.2,
      );
    }
  }

  /// Synthesized kick drum with exponential pitch drop.
  static void _addKick(
    Float64List buf,
    int startSample,
    double gain, {
    double startFreq = 165.0,
    double endFreq = 46.0,
    double durationSec = 0.22,
  }) {
    final int total = buf.length;
    final int len = (_sr * durationSec).round();
    double phase = 0.0;
    for (int i = 0; i < len; i++) {
      final double u = i / len;
      final double freq = endFreq + (startFreq - endFreq) * math.exp(-u * 10.5);
      phase += _twoPi * freq / _sr;
      final double env =
          math.min(1.0, i / (_sr * 0.003)) * math.exp(-u * 5.8);
      final double click = u < 0.05 ? math.sin(phase * 3.0) * (1.0 - u / 0.05) * 0.22 : 0.0;
      final int idx = (startSample + i) % total;
      buf[idx] += (math.sin(phase) + click) * env * gain;
    }
  }

  /// Crisp filtered snare / clap burst.
  static void _addSnare(
    Float64List buf,
    int startSample,
    double gain,
    math.Random rng,
  ) {
    final int total = buf.length;
    final int len = (_sr * 0.14).round();
    double phase = 0.0;
    double prevNoise = 0.0;
    for (int i = 0; i < len; i++) {
      final double u = i / len;
      phase += _twoPi * (195.0 - 55.0 * u) / _sr;
      final double white = rng.nextDouble() * 2.0 - 1.0;
      // High-pass flavor so snare snaps cleanly above the bass.
      final double hp = white - prevNoise * 0.65;
      prevNoise = white;
      final double bodyEnv = math.exp(-u * 10.0);
      final double noiseEnv = math.exp(-u * 7.2);
      final int idx = (startSample + i) % total;
      buf[idx] += (math.sin(phase) * bodyEnv * 0.36 + hp * noiseEnv * 0.62) * gain;
    }
  }

  /// Tight metallic hi-hat tick.
  static void _addHat(
    Float64List buf,
    int startSample,
    double gain,
    math.Random rng, {
    bool open = false,
  }) {
    final int total = buf.length;
    final int len = (_sr * (open ? 0.11 : 0.042)).round();
    double prev = 0.0;
    for (int i = 0; i < len; i++) {
      final double u = i / len;
      final double n = rng.nextDouble() * 2.0 - 1.0;
      final double hp = n - prev * 0.85;
      prev = n;
      final double env = math.exp(-u * (open ? 5.2 : 10.5));
      final int idx = (startSample + i) % total;
      buf[idx] += hp * env * gain;
    }
  }

  /// Adds a seamless circular ping-pong-style echo (3/8 beat delay).
  static void _applyCircularDelay(
    Float64List dry,
    int delaySamples,
    double feedback,
    double wet,
  ) {
    final int total = dry.length;
    if (delaySamples <= 0 || delaySamples >= total) return;
    final delayBuf = Float64List(total);
    // Two circular passes give smooth tail wrap across the loop boundary.
    for (int pass = 0; pass < 2; pass++) {
      for (int i = 0; i < total; i++) {
        final int prevIdx = (i - delaySamples + total) % total;
        final double inSample = pass == 0 ? dry[i] : 0.0;
        delayBuf[i] = inSample + delayBuf[prevIdx] * feedback;
      }
    }
    for (int i = 0; i < total; i++) {
      final int prevIdx = (i - delaySamples + total) % total;
      dry[i] += delayBuf[prevIdx] * wet;
    }
  }

  /// Applies gentle circular sidechain pumping synced to quarter notes.
  static void _applyBeatPump(
    Float64List buf,
    double samplesPerBeat,
    double depth,
  ) {
    final int total = buf.length;
    for (int i = 0; i < total; i++) {
      final double beatPos = (i % samplesPerBeat) / samplesPerBeat;
      final double duck = 1.0 - depth * math.exp(-beatPos * 6.0);
      buf[i] *= duck;
    }
  }

  /// Mixes buffers, removes DC offset, applies warm soft limiting, and encodes 16-bit mono WAV.
  static Uint8List _finalizeWav(
    List<Float64List> layers,
    List<double> gains,
  ) {
    final int n = layers.first.length;
    final mix = Float64List(n);
    double sum = 0.0;

    for (int i = 0; i < n; i++) {
      double s = 0.0;
      for (int l = 0; l < layers.length; l++) {
        s += layers[l][i] * gains[l];
      }
      mix[i] = s;
      sum += s;
    }

    // Remove tiny DC bias so the loop seam stays centered at zero.
    final double dc = sum / n;
    double maxAbs = 0.0;
    for (int i = 0; i < n; i++) {
      final double x = mix[i] - dc;
      final double sat = x / (1.0 + x.abs() * 0.28);
      mix[i] = sat;
      final double a = sat.abs();
      if (a > maxAbs) maxAbs = a;
    }

    // Normalize peak to ~0.82 for clean headroom alongside SFX.
    final double scale = maxAbs > 0.001 ? (0.82 / maxAbs) : 1.0;
    final int dataSize = n * 2;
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
    byteData.setUint8(12, 0x66); // f
    byteData.setUint8(13, 0x6D); // m
    byteData.setUint8(14, 0x74); // t
    byteData.setUint8(15, 0x20); // space
    byteData.setUint32(16, 16, Endian.little);
    byteData.setUint16(20, 1, Endian.little);
    byteData.setUint16(22, 1, Endian.little);
    byteData.setUint32(24, _sr, Endian.little);
    byteData.setUint32(28, _sr * 2, Endian.little);
    byteData.setUint16(32, 2, Endian.little);
    byteData.setUint16(34, 16, Endian.little);
    byteData.setUint8(36, 0x64); // d
    byteData.setUint8(37, 0x61); // a
    byteData.setUint8(38, 0x74); // t
    byteData.setUint8(39, 0x61); // a
    byteData.setUint32(40, dataSize, Endian.little);

    for (int i = 0; i < n; i++) {
      final double norm = (mix[i] * scale).clamp(-1.0, 1.0);
      byteData.setInt16(44 + i * 2, (norm * 32767.0).round(), Endian.little);
    }
    return byteData.buffer.asUint8List();
  }

  /// Menu (~96 BPM, Am–F–C–G, 8 bars = 20.0s exact): warm dreamy synthwave.
  static Uint8List buildMenu() {
    const double bpm = 96.0;
    const int beats = 32; // 8 bars * 4 beats
    final int total = (beats * 60.0 * _sr / bpm).round(); // 441,000 exact
    final double spb = total / beats;
    final double sp16 = spb / 4.0;

    final pad = Float64List(total);
    final bass = Float64List(total);
    final arp = Float64List(total);
    final drums = Float64List(total);

    // 4 chords × 2 bars each (8 beats each).
    const chords = <List<int>>[
      [57, 60, 64, 67], // Am7
      [53, 57, 60, 64], // Fmaj7
      [55, 60, 64, 67], // C
      [55, 59, 62, 67], // G
    ];
    const roots = <int>[45, 41, 36, 43]; // A2, F2, C2, G2 (phone-speaker audible)
    const arpPatterns = <List<int>>[
      [69, 72, 76, 79, 76, 72, 71, 76], // Am
      [65, 69, 72, 76, 72, 69, 67, 72], // F
      [67, 72, 76, 79, 76, 72, 74, 72], // C
      [67, 71, 74, 79, 74, 71, 69, 71], // G
    ];

    for (int c = 0; c < 4; c++) {
      final int barStart = (c * 8 * spb).round();
      final int chordDur = (8 * spb).round();
      _addPadChord(
        pad,
        chords[c],
        barStart,
        chordDur,
        0.52,
        cutoff: 0.085,
        attackRatio: 0.16,
        releaseRatio: 0.24,
      );

      // Gentle 8th-note sub-bass pulse.
      for (int e = 0; e < 16; e++) {
        final int start = (barStart + e * (spb * 0.5)).round();
        final double accent = (e % 4 == 0) ? 0.56 : 0.36;
        final int note = (c == 2 && e % 2 == 1) ? roots[c] + 12 : roots[c];
        _addBassNote(
          bass,
          note,
          start,
          (spb * 0.44).round(),
          accent,
          filterPeak: 0.16,
          filterFloor: 0.05,
          decayRate: 3.4,
          subMix: 0.72,
        );
      }

      // Sparkling glassy arpeggio (gentle 8th notes with occasional rest).
      final pattern = arpPatterns[c];
      for (int e = 0; e < 16; e++) {
        if (e == 7 || e == 15) continue;
        final int start = (barStart + e * (spb * 0.5)).round();
        final int midi = pattern[e % pattern.length];
        _addPluckNote(
          arp,
          midi,
          start,
          (sp16 * 2.2).round(),
          e % 2 == 0 ? 0.30 : 0.22,
          brightness: 0.38,
          decayRate: 5.0,
          glassy: true,
        );
      }
    }

    // Soft heartbeat pulse on beats 1 and 3.5 of every bar.
    for (int bar = 0; bar < 8; bar++) {
      _addKick(
        drums,
        ((bar * 4) * spb).round(),
        0.34,
        startFreq: 110.0,
        endFreq: 42.0,
        durationSec: 0.28,
      );
      _addKick(
        drums,
        ((bar * 4 + 2.5) * spb).round(),
        0.22,
        startFreq: 98.0,
        endFreq: 42.0,
        durationSec: 0.22,
      );
    }

    _applyCircularDelay(arp, (spb * 0.75).round(), 0.42, 0.38);
    _applyBeatPump(pad, spb * 2.0, 0.18);

    return _finalizeWav([pad, bass, arp, drums], [0.78, 0.68, 0.64, 0.42]);
  }

  /// Battle Royale (126 BPM, Em–C–D–Bm, 8 bars = 15.238s exact): driving neon arcade.
  static Uint8List buildBattleRoyale() {
    const double bpm = 126.0;
    const int beats = 32;
    final int total = (beats * 60.0 * _sr / bpm).round(); // 336,000 exact
    final double spb = total / beats;
    final double sp16 = spb / 4.0;
    final rng = math.Random(101);

    final pad = Float64List(total);
    final bass = Float64List(total);
    final lead = Float64List(total);
    final drums = Float64List(total);

    const chords = <List<int>>[
      [55, 59, 64, 67], // Em
      [55, 60, 64, 67], // C
      [54, 57, 62, 66], // D
      [54, 59, 62, 66], // Bm
    ];
    const roots = <int>[40, 36, 38, 35]; // E2, C2, D2, B1

    // Memorable 8-bar tense neon arcade motif (indices in 16ths per 2-bar chord, -1 = rest).
    const motif = <List<int>>[
      [76, -1, 79, -1, 76, -1, 74, -1, 71, -1, 74, 76, -1, 79, 76, -1],
      [72, -1, 76, -1, 79, -1, 76, -1, 74, -1, 72, -1, 71, -1, 72, -1],
      [74, -1, 78, -1, 81, -1, 78, -1, 74, -1, 76, 78, -1, 76, 74, -1],
      [71, -1, 74, -1, 78, -1, 74, -1, 71, -1, 69, -1, 71, -1, 74, -1],
    ];

    for (int c = 0; c < 4; c++) {
      final int barStart = (c * 8 * spb).round();
      _addPadChord(
        pad,
        chords[c],
        barStart,
        (8 * spb).round(),
        0.38,
        cutoff: 0.11,
        attackRatio: 0.08,
        releaseRatio: 0.16,
      );

      // Driving classic synthwave 8th-note octave bass.
      for (int e = 0; e < 16; e++) {
        final int start = (barStart + e * (spb * 0.5)).round();
        final int octave = (e % 2 == 1) ? 12 : 0;
        final double gain = (e % 4 == 0) ? 0.62 : 0.48;
        _addBassNote(
          bass,
          roots[c] + octave,
          start,
          (spb * 0.42).round(),
          gain,
          filterPeak: 0.36,
          filterFloor: 0.08,
          decayRate: 4.8,
          subMix: 0.48,
        );
      }

      // Lead motif repeats twice with octave lift on second bar.
      final m = motif[c];
      for (int half = 0; half < 2; half++) {
        for (int s = 0; s < 16; s++) {
          final int midi = m[s];
          if (midi < 0) continue;
          final int start = (barStart + (half * 16 + s) * sp16).round();
          _addPluckNote(
            lead,
            half == 1 && s == 14 ? midi + 12 : midi,
            start,
            (sp16 * 2.0).round(),
            0.34,
            brightness: 0.44,
            decayRate: 4.8,
          );
        }
      }
    }

    // Four-on-the-floor kick, tight snare on 2 & 4, crisp off-beat hats.
    for (int beat = 0; beat < beats; beat++) {
      final int bStart = (beat * spb).round();
      _addKick(drums, bStart, 0.72);
      if (beat % 2 == 1) {
        _addSnare(drums, bStart, 0.46, rng);
      }
      _addHat(drums, (bStart + spb * 0.5).round(), 0.24, rng, open: beat % 4 == 3);
      if (beat % 4 == 2 || beat % 4 == 3) {
        _addHat(drums, (bStart + sp16 * 3.0).round(), 0.14, rng);
      }
    }

    _applyCircularDelay(lead, (spb * 0.75).round(), 0.34, 0.28);
    _applyBeatPump(pad, spb, 0.48);
    _applyBeatPump(bass, spb, 0.30);

    return _finalizeWav([pad, bass, lead, drums], [0.46, 0.72, 0.52, 0.78]);
  }

  /// Endless Survival (~138 BPM, Dm–Bb–C–A, 8 bars = 13.913s): relentless dark-synth.
  static Uint8List buildSurvival() {
    const double bpm = 138.0;
    const int beats = 32;
    final int total = (beats * 60.0 * _sr / bpm).round();
    final double spb = total / beats;
    final double sp16 = spb / 4.0;
    final rng = math.Random(202);

    final pad = Float64List(total);
    final bass = Float64List(total);
    final arp = Float64List(total);
    final drums = Float64List(total);

    const chords = <List<int>>[
      [53, 57, 62, 65], // Dm
      [53, 58, 62, 65], // Bb
      [55, 60, 64, 67], // C
      [52, 57, 61, 64], // A (harmonic minor dominant pull!)
    ];
    const roots = <int>[38, 46, 48, 45]; // D2, Bb2, C3, A2
    const arpSeqs = <List<int>>[
      [62, 65, 69, 74, 69, 65, 70, 69],
      [62, 65, 70, 74, 70, 65, 69, 65],
      [64, 67, 72, 76, 72, 67, 70, 67],
      [61, 64, 69, 73, 76, 73, 69, 64],
    ];

    for (int c = 0; c < 4; c++) {
      final int barStart = (c * 8 * spb).round();
      _addPadChord(
        pad,
        chords[c],
        barStart,
        (8 * spb).round(),
        0.34,
        cutoff: 0.095,
        attackRatio: 0.06,
        releaseRatio: 0.14,
      );

      // Relentless 16th-note dark-synth arpeggio & pumping bass ostinato.
      final seq = arpSeqs[c];
      for (int s = 0; s < 32; s++) {
        final int start = (barStart + s * sp16).round();
        final bool accent = s % 4 == 0;
        final int bassMidi = (s % 4 == 3) ? roots[c] + 12 : roots[c];
        // Drop bass note right on kick downbeat? Keep it subtle & pumping.
        if (s % 2 == 0 || s % 4 == 3) {
          _addBassNote(
            bass,
            bassMidi,
            start,
            (sp16 * 1.15).round(),
            accent ? 0.56 : 0.44,
            filterPeak: accent ? 0.44 : 0.30,
            filterFloor: 0.09,
            decayRate: 5.8,
            subMix: 0.42,
          );
        }

        final int arpMidi = seq[s % seq.length] + ((s >= 16 && s % 8 == 4) ? 12 : 0);
        _addPluckNote(
          arp,
          arpMidi,
          start,
          (sp16 * 1.05).round(),
          (s % 4 == 0) ? 0.32 : 0.23,
          brightness: 0.48,
          decayRate: 6.4,
        );
      }
    }

    // Driving dark-synth kit with bar-8 double-kick turnaround.
    for (int beat = 0; beat < beats; beat++) {
      final int bStart = (beat * spb).round();
      _addKick(drums, bStart, 0.76, startFreq: 175.0, endFreq: 48.0, durationSec: 0.20);
      if (beat == 30 || beat == 31) {
        _addKick(drums, (bStart + spb * 0.5).round(), 0.58, startFreq: 165.0, endFreq: 48.0, durationSec: 0.16);
      }
      if (beat % 2 == 1) {
        _addSnare(drums, bStart, 0.50, rng);
      }
      for (int s = 0; s < 4; s++) {
        if (s == 0 && beat % 2 == 0) continue;
        final double hatGain = (s == 2) ? 0.22 : 0.11;
        _addHat(drums, (bStart + s * sp16).round(), hatGain, rng);
      }
    }

    _applyCircularDelay(arp, (sp16 * 3.0).round(), 0.32, 0.22);
    _applyBeatPump(pad, spb, 0.55);
    _applyBeatPump(bass, spb, 0.34);

    return _finalizeWav([pad, bass, arp, drums], [0.42, 0.74, 0.50, 0.80]);
  }

  /// 5v5 Team Clash (~132 BPM, Cm–Ab–Bb–G, 8 bars = 14.545s): competitive groove.
  static Uint8List buildTeam5v5() {
    const double bpm = 132.0;
    const int beats = 32;
    final int total = (beats * 60.0 * _sr / bpm).round();
    final double spb = total / beats;
    final double sp16 = spb / 4.0;
    final rng = math.Random(303);

    final stabs = Float64List(total);
    final bass = Float64List(total);
    final lead = Float64List(total);
    final drums = Float64List(total);

    const chords = <List<int>>[
      [55, 60, 63, 67], // Cm
      [56, 60, 63, 68], // Ab
      [58, 62, 65, 70], // Bb
      [55, 59, 62, 67], // G (dominant lift into Cm)
    ];
    const roots = <int>[36, 44, 46, 43]; // C2, Ab2, Bb2, G2

    // Syncopated 1-bar chord stab positions (in 16th steps).
    const stabSteps = <int>[0, 3, 6, 10, 14];
    const leadLines = <List<int>>[
      [-1, -1, 75, -1, 79, -1, 75, 74, 72, -1, -1, 74, 75, -1, 79, -1],
      [-1, -1, 72, -1, 75, -1, 80, -1, 79, -1, 75, -1, 72, -1, 75, -1],
      [-1, -1, 74, -1, 77, -1, 82, -1, 79, -1, 77, -1, 74, -1, 77, -1],
      [-1, -1, 74, -1, 79, -1, 83, 81, 79, -1, 77, -1, 74, -1, 71, -1],
    ];

    for (int c = 0; c < 4; c++) {
      final int barStart = (c * 8 * spb).round();

      // Syncopated chord stabs over each of the 2 bars.
      for (int bar = 0; bar < 2; bar++) {
        for (final step in stabSteps) {
          final int start = (barStart + (bar * 16 + step) * sp16).round();
          _addStabChord(
            stabs,
            chords[c],
            start,
            (sp16 * 1.65).round(),
            step == 0 ? 0.52 : 0.40,
          );
        }
      }

      // Bouncy competitive octave bassline.
      for (int bar = 0; bar < 2; bar++) {
        const bassHits = <int>[0, 2, 3, 6, 8, 10, 12, 14, 15];
        for (final step in bassHits) {
          final int start = (barStart + (bar * 16 + step) * sp16).round();
          final bool pop = step == 3 || step == 10 || step == 15;
          final int note = roots[c] + (pop ? 12 : 0);
          _addBassNote(
            bass,
            note,
            start,
            (sp16 * (pop ? 1.0 : 1.55)).round(),
            pop ? 0.52 : 0.60,
            filterPeak: 0.40,
            filterFloor: 0.08,
            decayRate: 4.5,
            subMix: 0.50,
          );
        }
      }

      // Energetic arcade lead response.
      final line = leadLines[c];
      for (int bar = 0; bar < 2; bar++) {
        for (int s = 0; s < 16; s++) {
          final int midi = line[s];
          if (midi < 0) continue;
          final int start = (barStart + (bar * 16 + s) * sp16).round();
          _addPluckNote(
            lead,
            bar == 1 && s == 14 ? midi + 12 : midi,
            start,
            (sp16 * 1.8).round(),
            0.31,
            brightness: 0.46,
            decayRate: 5.0,
            glassy: true,
          );
        }
      }
    }

    // Punchy competitive groove drums.
    for (int beat = 0; beat < beats; beat++) {
      final int bStart = (beat * spb).round();
      _addKick(drums, bStart, 0.76, startFreq: 170.0, endFreq: 47.0, durationSec: 0.21);
      if (beat % 4 == 3) {
        _addKick(drums, (bStart + sp16 * 2.0).round(), 0.50, startFreq: 145.0, endFreq: 47.0, durationSec: 0.16);
      }
      if (beat % 2 == 1) {
        _addSnare(drums, bStart, 0.52, rng);
      }
      _addHat(drums, (bStart + sp16 * 2.0).round(), 0.24, rng, open: beat % 4 == 1);
      _addHat(drums, (bStart + sp16 * 3.0).round(), 0.13, rng);
    }

    _applyCircularDelay(lead, (spb * 0.75).round(), 0.30, 0.25);
    _applyCircularDelay(stabs, (sp16 * 3.0).round(), 0.24, 0.18);
    _applyBeatPump(stabs, spb, 0.42);
    _applyBeatPump(bass, spb, 0.28);

    return _finalizeWav([stabs, bass, lead, drums], [0.54, 0.74, 0.48, 0.80]);
  }
}
