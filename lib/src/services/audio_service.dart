import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'storage_service.dart';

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
  AudioService({required this.storage});

  final StorageService storage;

  static const MethodChannel _channel = MethodChannel('orbit_clash/feedback');
  static const int _sampleRate = 22050;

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
  bool _adPaused = false;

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

  bool _canPlay() => !_disposed && !_adPaused && _nativeReady && storage.sfxEnabled;

  /// Pauses active SoundPool streams and gates new SFX while a fullscreen ad is open.
  void pauseForAd() {
    if (_adPaused) return;
    _adPaused = true;
    if (!_nativeReady || _disposed) return;
    unawaited(
      _channel.invokeMethod<void>('pauseAudio').catchError((Object e) {
        if (kDebugMode) {
          debugPrint('AudioService pauseAudio failed: $e');
        }
      }),
    );
  }

  /// Resumes SoundPool streams and SFX playback after a fullscreen ad closes.
  void resumeAfterAd() {
    if (!_adPaused) return;
    _adPaused = false;
    if (!_nativeReady || _disposed) return;
    unawaited(
      _channel.invokeMethod<void>('resumeAudio').catchError((Object e) {
        if (kDebugMode) {
          debugPrint('AudioService resumeAudio failed: $e');
        }
      }),
    );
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

  /// Releases the native background `SoundPool`.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    if (!_nativeReady) return;
    _nativeReady = false;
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
