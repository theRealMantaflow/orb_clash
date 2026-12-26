import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import 'audio_service.dart';
import 'storage_service.dart';

/// Google Mobile Ads (AdMob) service using official Android TEST ad unit IDs.
///
/// Preloads 1 Rewarded ad and 1 Interstitial ad in the background with
/// exponential backoff on failure (never tight-loops offline), pauses/resumes
/// game audio around fullscreen ads, and strictly enforces AdMob policy:
/// - Never shows an interstitial if `storage.isSupporter == true`.
/// - Never shows an interstitial if the player watched a Rewarded Ad that match.
/// - Shows an interstitial ONLY on every 3rd completed match when leaving Results.
class AdService {
  AdService({
    required this.storage,
    required this.audio,
  }) {
    storage.addListener(_onStorageChanged);
  }

  final StorageService storage;
  final AudioService audio;

  // TODO: Replace with production AdMob Rewarded ad unit ID before Play Store release
  static const String _rewardedAdUnitId =
      'ca-app-pub-3940256099942544/5224354917';

  // TODO: Replace with production AdMob Interstitial ad unit ID before Play Store release
  static const String _interstitialAdUnitId =
      'ca-app-pub-3940256099942544/1033173712';

  static const int _initialBackoffSeconds = 4;
  static const int _maxBackoffSeconds = 120;
  static const int _interstitialEveryNMatches = 3;

  final ValueNotifier<bool> rewardedReadyNotifier = ValueNotifier<bool>(false);

  RewardedAd? _rewardedAd;
  InterstitialAd? _interstitialAd;

  bool _initialized = false;
  bool _disposed = false;
  bool _loadingRewarded = false;
  bool _loadingInterstitial = false;
  bool _isShowingAd = false;

  int _rewardedRetryAttempts = 0;
  int _interstitialRetryAttempts = 0;
  Timer? _rewardedRetryTimer;
  Timer? _interstitialRetryTimer;

  int _completedMatches = 0;
  bool _rewardedWatchedThisMatch = false;

  bool get _isSupportedPlatform => !kIsWeb && Platform.isAndroid;

  /// True when an interstitial is loaded and eligible for non-Supporters.
  bool get isInterstitialReady =>
      _interstitialAd != null && !storage.isSupporter;

  /// Initializes the Google Mobile Ads SDK asynchronously without blocking
  /// app startup or crashing when offline.
  Future<void> init() async {
    if (_initialized || _disposed) return;
    if (!_isSupportedPlatform) {
      _initialized = true;
      return;
    }

    try {
      await MobileAds.instance.initialize();
      if (_disposed) return;
      _initialized = true;
      _preloadRewarded();
      if (!storage.isSupporter) {
        _preloadInterstitial();
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('AdService.init fallback (offline/unavailable): $e');
      }
    }
  }

  void _onStorageChanged() {
    if (storage.isSupporter) {
      _interstitialRetryTimer?.cancel();
      _interstitialRetryTimer = null;
      _disposeInterstitial();
    } else if (_initialized &&
        !_disposed &&
        _interstitialAd == null &&
        !_loadingInterstitial &&
        _interstitialRetryTimer == null) {
      _preloadInterstitial();
    }
  }

  /// Clears per-match rewarded-ad suppression when a fresh match begins.
  void onMatchStarted() {
    _rewardedWatchedThisMatch = false;
  }

  /// Increments the completed-match counter (call once when a match finishes).
  void recordMatchCompleted() {
    _completedMatches += 1;
  }

  void _preloadRewarded() {
    if (_disposed ||
        !_initialized ||
        !_isSupportedPlatform ||
        _loadingRewarded ||
        _rewardedAd != null) {
      return;
    }

    _rewardedRetryTimer?.cancel();
    _rewardedRetryTimer = null;
    _loadingRewarded = true;

    try {
      RewardedAd.load(
        adUnitId: _rewardedAdUnitId,
        request: const AdRequest(),
        rewardedAdLoadCallback: RewardedAdLoadCallback(
          onAdLoaded: (RewardedAd ad) {
            _loadingRewarded = false;
            if (_disposed) {
              ad.dispose();
              return;
            }
            _rewardedRetryAttempts = 0;
            _rewardedAd = ad;
            rewardedReadyNotifier.value = true;
          },
          onAdFailedToLoad: (LoadAdError error) {
            _loadingRewarded = false;
            _rewardedAd = null;
            rewardedReadyNotifier.value = false;
            if (kDebugMode) {
              debugPrint(
                'AdService rewarded failed to load (${error.code}): ${error.message}',
              );
            }
            _scheduleRewardedRetry();
          },
        ),
      );
    } catch (e) {
      _loadingRewarded = false;
      _rewardedAd = null;
      rewardedReadyNotifier.value = false;
      if (kDebugMode) {
        debugPrint('AdService rewarded load exception: $e');
      }
      _scheduleRewardedRetry();
    }
  }

  void _scheduleRewardedRetry() {
    if (_disposed) return;
    _rewardedRetryTimer?.cancel();
    final int seconds = _backoffSeconds(_rewardedRetryAttempts);
    _rewardedRetryAttempts = math.min(_rewardedRetryAttempts + 1, 10);
    _rewardedRetryTimer = Timer(Duration(seconds: seconds), () {
      _rewardedRetryTimer = null;
      _preloadRewarded();
    });
  }

  void _preloadInterstitial() {
    if (_disposed ||
        !_initialized ||
        !_isSupportedPlatform ||
        storage.isSupporter ||
        _loadingInterstitial ||
        _interstitialAd != null) {
      return;
    }

    _interstitialRetryTimer?.cancel();
    _interstitialRetryTimer = null;
    _loadingInterstitial = true;

    try {
      InterstitialAd.load(
        adUnitId: _interstitialAdUnitId,
        request: const AdRequest(),
        adLoadCallback: InterstitialAdLoadCallback(
          onAdLoaded: (InterstitialAd ad) {
            _loadingInterstitial = false;
            if (_disposed || storage.isSupporter) {
              ad.dispose();
              return;
            }
            _interstitialRetryAttempts = 0;
            _interstitialAd = ad;
          },
          onAdFailedToLoad: (LoadAdError error) {
            _loadingInterstitial = false;
            _interstitialAd = null;
            if (kDebugMode) {
              debugPrint(
                'AdService interstitial failed to load (${error.code}): ${error.message}',
              );
            }
            _scheduleInterstitialRetry();
          },
        ),
      );
    } catch (e) {
      _loadingInterstitial = false;
      _interstitialAd = null;
      if (kDebugMode) {
        debugPrint('AdService interstitial load exception: $e');
      }
      _scheduleInterstitialRetry();
    }
  }

  void _scheduleInterstitialRetry() {
    if (_disposed || storage.isSupporter) return;
    _interstitialRetryTimer?.cancel();
    final int seconds = _backoffSeconds(_interstitialRetryAttempts);
    _interstitialRetryAttempts = math.min(_interstitialRetryAttempts + 1, 10);
    _interstitialRetryTimer = Timer(Duration(seconds: seconds), () {
      _interstitialRetryTimer = null;
      _preloadInterstitial();
    });
  }

  static int _backoffSeconds(int attempt) {
    final int exp = _initialBackoffSeconds * (1 << attempt.clamp(0, 6));
    return math.min(exp, _maxBackoffSeconds);
  }

  /// Shows the preloaded Rewarded Ad.
  ///
  /// Returns `true` ONLY when `onUserEarnedReward` fires. Pauses/resumes game
  /// audio cleanly and immediately preloads the next rewarded ad on dismiss.
  Future<bool> showRewardedAd() async {
    final ad = _rewardedAd;
    if (ad == null || _disposed || _isShowingAd) return false;

    _rewardedAd = null;
    rewardedReadyNotifier.value = false;
    _isShowingAd = true;

    final completer = Completer<bool>();
    bool earnedReward = false;

    void finish(bool result) {
      if (!completer.isCompleted) {
        completer.complete(result);
      }
    }

    audio.pauseForAd();

    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (RewardedAd dismissedAd) {
        dismissedAd.dispose();
        _isShowingAd = false;
        audio.resumeAfterAd();
        _preloadRewarded();
        finish(earnedReward);
      },
      onAdFailedToShowFullScreenContent: (RewardedAd failedAd, AdError error) {
        if (kDebugMode) {
          debugPrint(
            'AdService rewarded failed to show (${error.code}): ${error.message}',
          );
        }
        failedAd.dispose();
        _isShowingAd = false;
        audio.resumeAfterAd();
        _preloadRewarded();
        finish(false);
      },
    );

    try {
      await ad.show(
        onUserEarnedReward: (AdWithoutView _, RewardItem _) {
          earnedReward = true;
          _rewardedWatchedThisMatch = true;
        },
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('AdService rewarded show exception: $e');
      }
      ad.dispose();
      _isShowingAd = false;
      audio.resumeAfterAd();
      _preloadRewarded();
      finish(false);
    }

    return completer.future;
  }

  /// Shows the preloaded Interstitial Ad only when leaving Results on every
  /// 3rd completed match, and never for Supporters or after a Rewarded Ad.
  Future<void> showInterstitialIfEligible() async {
    final bool watchedRewarded = _rewardedWatchedThisMatch;
    _rewardedWatchedThisMatch = false;

    if (_disposed || _isShowingAd || storage.isSupporter || watchedRewarded) {
      return;
    }
    if (_completedMatches == 0 ||
        _completedMatches % _interstitialEveryNMatches != 0) {
      return;
    }

    final ad = _interstitialAd;
    if (ad == null) {
      _preloadInterstitial();
      return;
    }

    _interstitialAd = null;
    _isShowingAd = true;

    final completer = Completer<void>();

    void finish() {
      if (!completer.isCompleted) {
        completer.complete();
      }
    }

    audio.pauseForAd();

    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (InterstitialAd dismissedAd) {
        dismissedAd.dispose();
        _isShowingAd = false;
        audio.resumeAfterAd();
        _preloadInterstitial();
        finish();
      },
      onAdFailedToShowFullScreenContent:
          (InterstitialAd failedAd, AdError error) {
        if (kDebugMode) {
          debugPrint(
            'AdService interstitial failed to show (${error.code}): ${error.message}',
          );
        }
        failedAd.dispose();
        _isShowingAd = false;
        audio.resumeAfterAd();
        _preloadInterstitial();
        finish();
      },
    );

    try {
      await ad.show();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('AdService interstitial show exception: $e');
      }
      ad.dispose();
      _isShowingAd = false;
      audio.resumeAfterAd();
      _preloadInterstitial();
      finish();
    }

    await completer.future;
  }

  void _disposeInterstitial() {
    _interstitialAd?.dispose();
    _interstitialAd = null;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    storage.removeListener(_onStorageChanged);
    _rewardedRetryTimer?.cancel();
    _rewardedRetryTimer = null;
    _interstitialRetryTimer?.cancel();
    _interstitialRetryTimer = null;
    _rewardedAd?.dispose();
    _rewardedAd = null;
    _disposeInterstitial();
    rewardedReadyNotifier.dispose();
  }
}
