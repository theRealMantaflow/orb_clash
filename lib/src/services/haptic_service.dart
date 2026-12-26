import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:vibration/vibration.dart';

import 'storage_service.dart';

/// Multi-intensity tactile feedback service backed by `package:vibration`
/// with cached device capabilities so hot gameplay paths never await checks.
///
/// Falls back gracefully to Flutter's [HapticFeedback] on platforms without
/// custom vibration support (e.g. web or simulators) and strictly honors
/// [StorageService.hapticsEnabled].
class HapticService {
  HapticService({required this.storage});

  final StorageService storage;

  static const int _impactThrottleMs = 70;

  bool _hasVibrator = false;
  bool _hasAmplitudeControl = false;
  bool _initialized = false;
  int _lastImpactMs = 0;

  /// Probes device vibration capabilities ONCE at startup.
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    if (kIsWeb) return;
    try {
      _hasVibrator = await Vibration.hasVibrator();
      if (_hasVibrator) {
        _hasAmplitudeControl = await Vibration.hasAmplitudeControl();
      }
    } catch (e) {
      _hasVibrator = false;
      _hasAmplitudeControl = false;
      if (kDebugMode) {
        debugPrint('HapticService init failed: $e');
      }
    }
  }

  bool get _enabled => storage.hapticsEnabled;

  /// Crisp light tick for UI taps and menu controls (16ms @ amp 70).
  void uiTap() {
    if (!_enabled) return;
    _pulse(
      duration: 16,
      amplitude: 70,
      fallback: HapticFeedback.selectionClick,
    );
  }

  /// Crisp light tick for polarity flip (16ms @ amp 70).
  void flip() {
    if (!_enabled) return;
    _pulse(
      duration: 16,
      amplitude: 70,
      fallback: HapticFeedback.selectionClick,
    );
  }

  /// Snappy mid-pulse for ring orb clashes (24ms @ amp 135, throttled 70ms).
  void clash() {
    if (!_enabled || !_allowImpact()) return;
    _pulse(
      duration: 24,
      amplitude: 135,
      fallback: HapticFeedback.lightImpact,
    );
  }

  /// Snappy mid-pulse for orb steals (24ms @ amp 135, throttled 70ms).
  void steal() {
    if (!_enabled || !_allowImpact()) return;
    _pulse(
      duration: 24,
      amplitude: 135,
      fallback: HapticFeedback.lightImpact,
    );
  }

  /// Punchy kick for Shotgun release, scaled up when firing 8+ orbs.
  void shotgunFire(int orbCount) {
    if (!_enabled) return;
    final bool heavyBlast = orbCount >= 8;
    _pulse(
      duration: heavyBlast ? 56 : 42,
      amplitude: heavyBlast ? 255 : 205,
      fallback: heavyBlast
          ? HapticFeedback.heavyImpact
          : HapticFeedback.mediumImpact,
    );
  }

  /// Unmistakable heavy double-thump pattern for knockouts.
  void knockout({bool isBossOrPlayerDeath = false}) {
    if (!_enabled) return;
    if (!_hasVibrator) {
      unawaited(HapticFeedback.heavyImpact());
      return;
    }

    final List<int> pattern = isBossOrPlayerDeath
        ? const [0, 55, 35, 120]
        : const [0, 38, 30, 75];
    final List<int> intensities = isBossOrPlayerDeath
        ? const [0, 230, 0, 255]
        : const [0, 190, 0, 255];

    try {
      if (_hasAmplitudeControl) {
        unawaited(
          Vibration.vibrate(pattern: pattern, intensities: intensities),
        );
      } else {
        unawaited(Vibration.vibrate(pattern: pattern));
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('HapticService knockout error: $e');
      }
      unawaited(HapticFeedback.heavyImpact());
    }
  }

  bool _allowImpact() {
    final int now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastImpactMs < _impactThrottleMs) return false;
    _lastImpactMs = now;
    return true;
  }

  void _pulse({
    required int duration,
    required int amplitude,
    required Future<void> Function() fallback,
  }) {
    if (!_hasVibrator) {
      unawaited(fallback());
      return;
    }
    try {
      if (_hasAmplitudeControl) {
        unawaited(Vibration.vibrate(duration: duration, amplitude: amplitude));
      } else {
        unawaited(Vibration.vibrate(duration: duration));
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('HapticService vibrate error: $e');
      }
      unawaited(fallback());
    }
  }
}
