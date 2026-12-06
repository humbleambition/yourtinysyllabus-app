import 'dart:io';

import 'entitlement_models.dart';

/// Pluggable billing backend interface (RevenueCat / StoreKit / Play Billing).
/// Strictly zero PII, zero Advertising IDs, and only invoked behind Parent Gate.
abstract class BillingProvider {
  bool get isLiveConfigured;
  Future<List<OfferingPackage>> fetchOfferings();
  Future<EntitlementSnapshot> fetchCurrentEntitlement();
  Future<EntitlementSnapshot> purchasePackage(OfferingPackage package);
  Future<EntitlementSnapshot> restorePurchases();
}

/// RevenueCat configuration & adapter.
///
/// API keys are injected at build time via `--dart-define=RC_IOS_API_KEY=...`
/// and `--dart-define=RC_ANDROID_API_KEY=...` (never hardcoded in source).
/// Uses anonymous app user IDs only, with zero IDFA/AD_ID collection for full
/// COPPA / Apple Kids Category / Google Play Families Policy compliance.
class RevenueCatBillingProvider implements BillingProvider {
  const RevenueCatBillingProvider({
    this.iosApiKey = const String.fromEnvironment('RC_IOS_API_KEY'),
    this.androidApiKey = const String.fromEnvironment('RC_ANDROID_API_KEY'),
  });

  static const String coreEntitlementId = 'core';
  static const String familyProEntitlementId = 'family_pro';

  final String iosApiKey;
  final String androidApiKey;

  String get activePlatformApiKey {
    if (Platform.isIOS) return iosApiKey;
    if (Platform.isAndroid) return androidApiKey;
    return '';
  }

  @override
  bool get isLiveConfigured => activePlatformApiKey.trim().isNotEmpty;

  @override
  Future<List<OfferingPackage>> fetchOfferings() async {
    return OfferingPackage.defaultOfferings;
  }

  @override
  Future<EntitlementSnapshot> fetchCurrentEntitlement() async {
    if (!isLiveConfigured) {
      throw StateError(
        'RevenueCat API key not configured (pass --dart-define=RC_IOS_API_KEY or RC_ANDROID_API_KEY)',
      );
    }
    // Live StoreKit/Play Billing SDK call attaches here once store keys are
    // provisioned on App Store Connect & Google Play Console.
    return EntitlementSnapshot.free();
  }

  @override
  Future<EntitlementSnapshot> purchasePackage(OfferingPackage package) async {
    if (!isLiveConfigured) {
      throw StateError(
        'In-app purchases require live RevenueCat store keys in release builds.',
      );
    }
    return EntitlementSnapshot.free();
  }

  @override
  Future<EntitlementSnapshot> restorePurchases() async {
    if (!isLiveConfigured) {
      throw StateError(
        'Restore Purchases requires live RevenueCat store keys in release builds.',
      );
    }
    return EntitlementSnapshot.free();
  }
}

/// Deterministic mock [BillingProvider] for unit tests, widget tests, and
/// offline dev testing.
class MockBillingProvider implements BillingProvider {
  MockBillingProvider({
    EntitlementSnapshot? initialEntitlement,
    this.simulateOffline = false,
    this.restorableEntitlement,
  }) : _current = initialEntitlement ?? EntitlementSnapshot.free();

  EntitlementSnapshot _current;
  EntitlementSnapshot? restorableEntitlement;
  bool simulateOffline;

  @override
  bool get isLiveConfigured => true;

  void _checkOnline() {
    if (simulateOffline) {
      throw const SocketException('Simulated offline billing store');
    }
  }

  @override
  Future<List<OfferingPackage>> fetchOfferings() async {
    return OfferingPackage.defaultOfferings;
  }

  @override
  Future<EntitlementSnapshot> fetchCurrentEntitlement() async {
    _checkOnline();
    return _current;
  }

  @override
  Future<EntitlementSnapshot> purchasePackage(OfferingPackage package) async {
    _checkOnline();
    final now = DateTime.now();
    final duration = package.period == BillingPeriod.annual
        ? const Duration(days: 365)
        : const Duration(days: 30);
    _current = EntitlementSnapshot(
      tier: package.tier,
      productId: package.productId,
      expiresAt: now.add(duration),
      lastVerifiedAt: now,
    );
    restorableEntitlement = _current;
    return _current;
  }

  @override
  Future<EntitlementSnapshot> restorePurchases() async {
    _checkOnline();
    if (restorableEntitlement != null) {
      _current = restorableEntitlement!.copyWith(lastVerifiedAt: DateTime.now());
    }
    return _current;
  }
}
