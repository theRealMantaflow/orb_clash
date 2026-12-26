import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:material_ui/material_ui.dart';

import 'cloud_sync_service.dart';
import 'storage_service.dart';

/// Metadata for a one-time non-consumable Supporter tier.
class SupportTierDef {
  const SupportTierDef({
    required this.productId,
    required this.title,
    required this.icon,
    required this.fallbackPrice,
    required this.accent,
    this.isHighlighted = false,
  });

  final String productId;
  final String title;
  final IconData icon;
  final String fallbackPrice;
  final Color accent;
  final bool isHighlighted;
}

/// All 3 one-time Google Play non-consumable Supporter tiers in display order.
const List<SupportTierDef> kSupportTiers = [
  SupportTierDef(
    productId: 'orbit_supporter_tea',
    title: 'Buy a Chai',
    icon: Icons.local_cafe_rounded,
    fallbackPrice: '₹49',
    accent: Color(0xFFFF5E8E),
  ),
  SupportTierDef(
    productId: 'orbit_supporter_coffee',
    title: 'Fuel the Dev',
    icon: Icons.bolt_rounded,
    fallbackPrice: '₹149',
    accent: Color(0xFFFFD54F),
    isHighlighted: true,
  ),
  SupportTierDef(
    productId: 'orbit_supporter_legend',
    title: 'Orbit Legend',
    icon: Icons.auto_awesome_rounded,
    fallbackPrice: '₹399',
    accent: Color(0xFF00F0FF),
  ),
];

/// Returns the [SupportTierDef] matching [productId], or `null` if unknown.
SupportTierDef? supportTierById(String productId) {
  for (final tier in kSupportTiers) {
    if (tier.productId == productId) return tier;
  }
  return null;
}

/// Google Play Billing service for optional one-time Supporter tips.
///
/// Fails safely on web, desktop, offline devices, or before Play Console
/// products are published so the game remains 100% playable.
class SupportService extends ChangeNotifier {
  SupportService({
    required this.storage,
    required this.cloudSync,
  });

  final StorageService storage;
  final CloudSyncService cloudSync;

  static final Set<String> _productIds = {
    for (final tier in kSupportTiers) tier.productId,
  };

  StreamSubscription<List<PurchaseDetails>>? _purchaseSub;
  final Map<String, ProductDetails> _products = <String, ProductDetails>{};

  bool _initialized = false;
  bool _disposed = false;
  bool _isStoreAvailable = false;
  bool _isPurchasePending = false;
  String? _statusMessage;

  // --- Public Reactive State ---
  bool get isStoreAvailable => _isStoreAvailable;
  bool get isPurchasePending => _isPurchasePending;
  String? get statusMessage => _statusMessage;

  bool get _isSupportedPlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// Localized price from Google Play when loaded, else the tier fallback.
  String priceLabelFor(String productId) {
    final loaded = _products[productId]?.price;
    if (loaded != null && loaded.trim().isNotEmpty) {
      return loaded;
    }
    return supportTierById(productId)?.fallbackPrice ?? '₹49';
  }

  /// True when the player owns the given non-consumable Supporter tier.
  bool isTierOwned(String productId) =>
      storage.supporterTiers.contains(productId);

  /// Safe non-blocking startup; no-ops cleanly on web/unsupported platforms.
  Future<void> init() async {
    if (_initialized || _disposed) return;
    _initialized = true;

    if (!_isSupportedPlatform) {
      _isStoreAvailable = false;
      _notify();
      return;
    }

    try {
      final iap = InAppPurchase.instance;
      final available = await iap.isAvailable();
      if (_disposed) return;

      _isStoreAvailable = available;
      if (!available) {
        _notify();
        return;
      }

      await _purchaseSub?.cancel();
      _purchaseSub = iap.purchaseStream.listen(
        _handlePurchaseUpdates,
        onError: (Object error) {
          if (kDebugMode) {
            debugPrint('SupportService purchaseStream error: $error');
          }
          _isPurchasePending = false;
          _statusMessage = 'Store connection interrupted.';
          _notify();
        },
      );

      await _loadProducts();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('SupportService.init fallback (unavailable): $e');
      }
      _isStoreAvailable = false;
      _notify();
    }
  }

  Future<void> _loadProducts() async {
    if (_disposed || !_isStoreAvailable) return;
    try {
      final response =
          await InAppPurchase.instance.queryProductDetails(_productIds);
      if (_disposed) return;
      if (response.error != null && kDebugMode) {
        debugPrint(
          'SupportService queryProductDetails error: ${response.error!.message}',
        );
      }
      _products.clear();
      for (final details in response.productDetails) {
        _products[details.id] = details;
      }
      _notify();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('SupportService._loadProducts error: $e');
      }
    }
  }

  Future<void> _handlePurchaseUpdates(List<PurchaseDetails> updates) async {
    for (final details in updates) {
      try {
        switch (details.status) {
          case PurchaseStatus.pending:
            _isPurchasePending = true;
            _statusMessage = 'Confirming purchase...';
            _notify();

          case PurchaseStatus.purchased:
          case PurchaseStatus.restored:
            await storage.markSupporter(tierId: details.productID);
            unawaited(cloudSync.syncNow());
            _isPurchasePending = false;
            _statusMessage = details.status == PurchaseStatus.restored
                ? 'Supporter status restored!'
                : 'Thank you for supporting Orbit Clash!';
            _notify();

          case PurchaseStatus.error:
            if (kDebugMode) {
              debugPrint(
                'SupportService purchase error: ${details.error?.message}',
              );
            }
            _isPurchasePending = false;
            _statusMessage = 'Purchase failed — please try again.';
            _notify();

          case PurchaseStatus.canceled:
            // Stay quiet on user cancel.
            _isPurchasePending = false;
            _notify();
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('SupportService update handling error: $e');
        }
        _isPurchasePending = false;
        _statusMessage = 'Could not finish purchase — try Restore.';
        _notify();
      } finally {
        // CRITICAL: Always acknowledge pending purchases so Google Play never
        // auto-refunds completed transactions after 3 days.
        if (details.pendingCompletePurchase) {
          try {
            await InAppPurchase.instance.completePurchase(details);
          } catch (e) {
            if (kDebugMode) {
              debugPrint('SupportService completePurchase error: $e');
            }
          }
        }
      }
    }
  }

  /// Launches the Google Play non-consumable purchase flow for [productId].
  Future<void> buyTier(String productId) async {
    if (_disposed || _isPurchasePending) return;
    if (isTierOwned(productId)) {
      _statusMessage = 'You already own this tier — thank you!';
      _notify();
      return;
    }

    if (!_isSupportedPlatform || !_isStoreAvailable) {
      _statusMessage = 'Play Store unavailable — try again online.';
      _notify();
      return;
    }

    ProductDetails? details = _products[productId];
    if (details == null) {
      await _loadProducts();
      details = _products[productId];
    }
    if (details == null) {
      _statusMessage = 'Play Store unavailable — try again online.';
      _notify();
      return;
    }

    _isPurchasePending = true;
    _statusMessage = null;
    _notify();

    try {
      final param = PurchaseParam(productDetails: details);
      final launched =
          await InAppPurchase.instance.buyNonConsumable(purchaseParam: param);
      if (!launched && !_disposed) {
        _isPurchasePending = false;
        _statusMessage = 'Play Store unavailable — try again online.';
        _notify();
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('SupportService.buyTier error: $e');
      }
      _isPurchasePending = false;
      _statusMessage = 'Play Store unavailable — try again online.';
      _notify();
    }
  }

  /// Restores previously purchased Supporter tiers from Google Play.
  Future<void> restorePurchases() async {
    if (_disposed || _isPurchasePending) return;
    if (!_isSupportedPlatform || !_isStoreAvailable) {
      _statusMessage = 'Play Store unavailable — try again online.';
      _notify();
      return;
    }

    _statusMessage = 'Checking previous purchases...';
    _notify();

    try {
      await InAppPurchase.instance.restorePurchases();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('SupportService.restorePurchases error: $e');
      }
      _statusMessage = 'Could not restore — try again online.';
      _notify();
    }
  }

  /// Debug-only toggle to verify Supporter UI, instant interstitial ad removal,
  /// and Firestore cloud sync before Play Console products go live.
  Future<void> debugToggleSupporter() async {
    if (!kDebugMode) return;
    final bool nextState = !storage.isSupporter;
    await storage.debugSetSupporter(
      enabled: nextState,
      tierId: nextState ? kSupportTiers[1].productId : null,
    );
    unawaited(cloudSync.syncNow());
    _statusMessage = nextState
        ? 'DEBUG: Supporter enabled (forced ads off).'
        : 'DEBUG: Supporter cleared (forced ads on).';
    _notify();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_purchaseSub?.cancel());
    _purchaseSub = null;
    super.dispose();
  }
}
