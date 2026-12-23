import 'dart:async';
import 'dart:io';

import 'entitlement_models.dart';
import 'store_billing_adapter.dart';

/// Pluggable billing backend used by the entitlement service.
/// Strictly zero PII, zero advertising or device IDs, and only invoked
/// from the Parent Zone, never from the Kids Zone.
///
/// [purchasePackage] and [restorePurchases] throw a [BillingException] when a
/// request does not end in a plan (cancelled, pending, store unreachable).
abstract class BillingProvider {
  bool get isLiveConfigured;
  StoreKind get storeKind;

  /// Fires when the store changes the plan by itself (renewal, approval of a
  /// pending purchase, refund).
  Stream<void> get entitlementChanges;

  Future<List<OfferingPackage>> fetchOfferings();
  Future<EntitlementSnapshot> fetchCurrentEntitlement();
  Future<EntitlementSnapshot> purchasePackage(OfferingPackage package);
  Future<EntitlementSnapshot> restorePurchases();

  /// Shows the store's own in-app subscription sheet; `false` when the store
  /// has none.
  Future<bool> showManageSubscriptions();
}

/// The StoreKit / Google Play Billing wrapper: turns what a
/// [StoreBillingAdapter] reports into the app's two plans (Core, Family Pro).
///
/// It knows nothing about either store. The App Store and Google Play
/// adapters, and the fake one used in tests, all plug in here.
class StoreBillingProvider implements BillingProvider {
  StoreBillingProvider({
    required this.adapter,
    this.catalog = OfferingPackage.defaultOfferings,
    this.unknownExpiryLease = const Duration(days: 1),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final StoreBillingAdapter adapter;
  final List<OfferingPackage> catalog;

  /// Google Play does not tell the app when a paid period ends. Each time it
  /// confirms a plan the plan is trusted for this long; after that the
  /// offline grace period counts down from the last confirmation.
  final Duration unknownExpiryLease;
  final DateTime Function() _clock;
  bool _started = false;

  @override
  bool get isLiveConfigured => adapter.kind != StoreKind.none;

  @override
  StoreKind get storeKind => adapter.kind;

  @override
  Stream<void> get entitlementChanges => adapter.changes;

  Future<void> _ensureStarted() async {
    if (_started) return;
    _started = true;
    try {
      await adapter.start();
    } catch (_) {
      _started = false;
    }
  }

  Future<void> _requireStore() async {
    await _ensureStarted();
    bool ok;
    try {
      ok = await adapter.isAvailable();
    } catch (_) {
      ok = false;
    }
    if (!ok) {
      throw const BillingException(
        BillingErrorKind.storeUnavailable,
        code: 'store_unavailable',
      );
    }
  }

  OfferingPackage? _packageFor(String productId) {
    for (final pkg in catalog) {
      if (pkg.productId == productId) return pkg;
    }
    return null;
  }

  /// The catalog with the store's own prices and trial lengths. A product the
  /// store did not confirm is marked not available, so it cannot be sold at
  /// a guessed price.
  @override
  Future<List<OfferingPackage>> fetchOfferings() async {
    List<StoreProduct> products;
    try {
      await _requireStore();
      products =
          await adapter.loadProducts(catalog.map((p) => p.productId).toSet());
    } catch (_) {
      return [for (final pkg in catalog) pkg.copyWith(available: false)];
    }
    final byId = {for (final p in products) p.id: p};
    return [
      for (final pkg in catalog)
        if (byId[pkg.productId] case final product?)
          pkg.copyWith(
            priceString: product.priceLabel,
            freeTrialDays: product.freeTrialDays,
            available: true,
          )
        else
          pkg.copyWith(available: false),
    ];
  }

  @override
  Future<EntitlementSnapshot> fetchCurrentEntitlement() async {
    await _requireStore();
    return _snapshotFrom(await _ask(adapter.currentTransactions));
  }

  @override
  Future<EntitlementSnapshot> purchasePackage(OfferingPackage package) async {
    if (_packageFor(package.productId) == null) {
      throw const BillingException(
        BillingErrorKind.productUnavailable,
        code: 'unknown_product',
      );
    }
    await _requireStore();
    final StorePurchaseResult result;
    try {
      result = await adapter.purchase(package.productId);
    } on StoreBillingException catch (e) {
      throw BillingException(BillingErrorKind.storeUnavailable, code: e.code);
    } catch (_) {
      throw const BillingException(BillingErrorKind.failed, code: 'unknown');
    }
    switch (result.status) {
      case StorePurchaseStatus.purchased:
        final bought = result.transaction;
        var owned = <StoreTransaction>[];
        try {
          owned = await adapter.currentTransactions();
        } catch (_) {
          // The purchase itself went through; the receipt is enough.
        }
        return _snapshotFrom([
          for (final t in owned)
            if (bought == null || t.productId != bought.productId)
              t
            else
              t.copyWith(trialEndsAt: bought.trialEndsAt),
          if (bought != null &&
              !owned.any((t) => t.productId == bought.productId))
            bought,
        ]);
      case StorePurchaseStatus.pending:
        throw const BillingException(BillingErrorKind.pending);
      case StorePurchaseStatus.cancelled:
        throw const BillingException(BillingErrorKind.cancelled);
      case StorePurchaseStatus.unavailable:
        throw BillingException(
          BillingErrorKind.storeUnavailable,
          code: result.errorCode,
        );
      case StorePurchaseStatus.failed:
        final code = result.errorCode;
        throw BillingException(
          code == 'product_not_found'
              ? BillingErrorKind.productUnavailable
              : BillingErrorKind.failed,
          code: code,
        );
    }
  }

  @override
  Future<EntitlementSnapshot> restorePurchases() async {
    await _requireStore();
    return _snapshotFrom(await _ask(adapter.restore));
  }

  @override
  Future<bool> showManageSubscriptions() async {
    await _ensureStarted();
    try {
      return await adapter.showManageSubscriptions();
    } catch (_) {
      return false;
    }
  }

  Future<List<StoreTransaction>> _ask(
    Future<List<StoreTransaction>> Function() question,
  ) async {
    try {
      return await question();
    } on StoreBillingException catch (e) {
      throw BillingException(BillingErrorKind.storeUnavailable, code: e.code);
    } catch (_) {
      throw const BillingException(
        BillingErrorKind.storeUnavailable,
        code: 'unknown',
      );
    }
  }

  /// The best plan among what the store reports. Unknown products, pending
  /// purchases and periods that have already ended unlock nothing.
  EntitlementSnapshot _snapshotFrom(List<StoreTransaction> transactions) {
    final now = _clock();
    StoreTransaction? best;
    OfferingPackage? bestPackage;
    StoreTransaction? pending;

    for (final t in transactions) {
      final pkg = _packageFor(t.productId);
      if (pkg == null) continue;
      if (t.state == StoreTransactionState.pending) {
        pending ??= t;
        continue;
      }
      final exp = t.expiresAt;
      if (exp != null && now.isAfter(exp)) continue;
      final better = best == null ||
          pkg.tier.index > bestPackage!.tier.index ||
          (pkg.tier == bestPackage.tier &&
              (exp ?? now).isAfter(best.expiresAt ?? now));
      if (better) {
        best = t;
        bestPackage = pkg;
      }
    }

    if (best == null || bestPackage == null) {
      return EntitlementSnapshot(
        tier: SubscriptionTier.free,
        lastVerifiedAt: now,
        pendingProductId: pending?.productId,
        pendingSince: pending?.purchasedAt,
      );
    }
    return EntitlementSnapshot(
      tier: bestPackage.tier,
      productId: best.productId,
      expiresAt: best.expiresAt ?? now.add(unknownExpiryLease),
      trialEndsAt: best.trialEndsAt,
      lastVerifiedAt: now,
    );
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

  /// When set, the next purchase ends this way instead of succeeding.
  BillingException? nextPurchaseError;

  @override
  bool get isLiveConfigured => true;

  @override
  StoreKind get storeKind => StoreKind.fake;

  @override
  Stream<void> get entitlementChanges => const Stream<void>.empty();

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
    final scripted = nextPurchaseError;
    if (scripted != null) {
      nextPurchaseError = null;
      throw scripted;
    }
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

  @override
  Future<bool> showManageSubscriptions() async => false;
}
