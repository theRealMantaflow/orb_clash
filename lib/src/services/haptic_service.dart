import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'storage_service.dart';

/// Multi-intensity tactile feedback service.
///
/// On Android, dispatches fire-and-forget `vibratePulse` / `vibratePattern`
/// commands over `MethodChannel('orbit_clash/feedback')` to a dedicated native
/// background `HandlerThread` — eliminating synchronous `Vibrator` Binder IPC
/// stalls on the UI thread. On non-Android platforms, falls back gracefully to
/// Flutter's [HapticFeedback].
class HapticService {
  HapticService({required this.storage});

  final StorageService storage;

  static const MethodChannel _channel = MethodChannel('orbit_clash/feedback');
  static const int _routineCooldownMs = 90;
  static const int _knockoutLockMs = 150;

  bool _initialized = false;
  int _lastRoutineMs = 0;
  int _knockoutLockUntilMs = 0;

  bool get _isAndroidNative => !kIsWeb && Platform.isAndroid;
  bool get _enabled => storage.hapticsEnabled;

  /// No-op async initializer kept for startup contract consistency.
  Future<void> init() async {
    _initialized = true;
  }

  /// Crisp light tick for UI taps and menu controls (16ms @ amp 70).
  void uiTap() {
    if (!_enabled || !_allowRoutine()) return;
    _pulse(
      duration: 16,
      amplitude: 70,
      fallback: HapticFeedback.selectionClick,
    );
  }

  /// Crisp light tick for polarity flip (16ms @ amp 70).
  void flip() {
    if (!_enabled || !_allowRoutine()) return;
    _pulse(
      duration: 16,
      amplitude: 70,
      fallback: HapticFeedback.selectionClick,
    );
  }

  /// Snappy mid-pulse for ring orb clashes (24ms @ amp 135).
  void clash() {
    if (!_enabled || !_allowRoutine()) return;
    _pulse(
      duration: 24,
      amplitude: 135,
      fallback: HapticFeedback.lightImpact,
    );
  }

  /// Snappy mid-pulse for orb steals (24ms @ amp 135).
  void steal() {
    if (!_enabled || !_allowRoutine()) return;
    _pulse(
      duration: 24,
      amplitude: 135,
      fallback: HapticFeedback.lightImpact,
    );
  }

  /// Punchy kick for Shotgun release, preempting routine haptics unless a
  /// knockout double-thump lock is active.
  void shotgunFire(int orbCount) {
    if (!_enabled) return;
    final int now = DateTime.now().millisecondsSinceEpoch;
    if (now < _knockoutLockUntilMs) return;
    _lastRoutineMs = now;

    final bool heavyBlast = orbCount >= 8;
    _pulse(
      duration: heavyBlast ? 56 : 42,
      amplitude: heavyBlast ? 255 : 205,
      fallback: heavyBlast
          ? HapticFeedback.heavyImpact
          : HapticFeedback.mediumImpact,
    );
  }

  /// Unmistakable heavy double-thump pattern for knockouts. Preempts all other
  /// haptics and locks routine pulses for 150ms so clashes never cut it off.
  void knockout({bool isBossOrPlayerDeath = false}) {
    if (!_enabled) return;
    final int now = DateTime.now().millisecondsSinceEpoch;
    _knockoutLockUntilMs = now + _knockoutLockMs;
    _lastRoutineMs = now;

    if (!_isAndroidNative || !_initialized) {
      unawaited(HapticFeedback.heavyImpact());
      return;
    }

    final List<int> pattern = isBossOrPlayerDeath
        ? const [0, 55, 35, 120]
        : const [0, 38, 30, 75];
    final List<int> intensities = isBossOrPlayerDeath
        ? const [0, 230, 0, 255]
        : const [0, 190, 0, 255];

    unawaited(
      _channel
          .invokeMethod<void>('vibratePattern', <String, Object>{
            'pattern': pattern,
            'intensities': intensities,
          })
          .catchError((Object e) {
            if (kDebugMode) {
              debugPrint('HapticService vibratePattern failed: $e');
            }
          }),
    );
  }

  bool _allowRoutine() {
    final int now = DateTime.now().millisecondsSinceEpoch;
    if (now < _knockoutLockUntilMs) return false;
    if (now - _lastRoutineMs < _routineCooldownMs) return false;
    _lastRoutineMs = now;
    return true;
  }

  void _pulse({
    required int duration,
    required int amplitude,
    required Future<void> Function() fallback,
  }) {
    if (!_isAndroidNative || !_initialized) {
      unawaited(fallback());
      return;
    }
    unawaited(
      _channel
          .invokeMethod<void>('vibratePulse', <String, Object>{
            'duration': duration,
            'amplitude': amplitude,
          })
          .catchError((Object e) {
            if (kDebugMode) {
              debugPrint('HapticService vibratePulse failed: $e');
            }
          }),
    );
  }
}
