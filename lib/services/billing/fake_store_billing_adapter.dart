import 'dart:async';

import 'entitlement_models.dart';
import 'store_billing_adapter.dart';

/// What the fake store does with the next purchase.
enum FakePurchaseBehavior { succeed, pending, cancel, fail, unavailable }

/// A store that lives in memory. Same script, same clock, same result: used
/// by tests and by local development where no real store exists. It never
/// touches the network.
class FakeStoreBillingAdapter implements StoreBillingAdapter {
  FakeStoreBillingAdapter({
    DateTime Function()? clock,
    this.available = true,
    this.offline = false,
    this.hasManageSheet = false,
    this.nextPurchase = FakePurchaseBehavior.succeed,
    this.failCode = 'fake_failure',
    Map<String, int> freeTrialDays = const {},
    Map<String, String> prices = const {},
    Iterable<StoreTransaction> owned = const [],
    Iterable<StoreTransaction> restorable = const [],
  })  : _clock = clock ?? DateTime.now,
        _freeTrialDays = Map.of(freeTrialDays),
        _prices = Map.of(prices) {
    for (final t in owned) {
      _owned[t.productId] = t;
    }
    for (final t in restorable) {
      _restorable[t.productId] = t;
    }
  }

  final DateTime Function() _clock;
  final Map<String, int> _freeTrialDays;
  final Map<String, String> _prices;
  final Map<String, StoreTransaction> _owned = {};
  final Map<String, StoreTransaction> _restorable = {};
  final StreamController<void> _changes = StreamController<void>.broadcast();

  /// Billing switched off on the device.
  bool available;

  /// No connection: every question to the store fails.
  bool offline;
  bool hasManageSheet;
  FakePurchaseBehavior nextPurchase;
  String failCode;

  /// Every call that reached the store, in order. Tests read this to prove
  /// a blocked action never got this far.
  final List<String> calls = <String>[];
  int manageSheetsShown = 0;

  @override
  StoreKind get kind => StoreKind.fake;

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<void> start() async {}

  @override
  Future<bool> isAvailable() async => available && !offline;

  void _requireOnline() {
    if (offline) throw const StoreBillingException('network');
    if (!available) throw const StoreBillingException('store_unavailable');
  }

  Duration _periodOf(String productId) {
    final pkg = OfferingPackage.forProductId(productId);
    return pkg?.period == BillingPeriod.annual
        ? const Duration(days: 365)
        : const Duration(days: 30);
  }

  StoreTransaction _newPurchase(String productId, {bool withTrial = true}) {
    final now = _clock();
    final trialDays = withTrial ? _freeTrialDays[productId] : null;
    final trialEnd =
        trialDays == null ? null : now.add(Duration(days: trialDays));
    return StoreTransaction(
      productId: productId,
      state: StoreTransactionState.purchased,
      purchasedAt: now,
      expiresAt: trialEnd ?? now.add(_periodOf(productId)),
      trialEndsAt: trialEnd,
    );
  }

  @override
  Future<List<StoreProduct>> loadProducts(Set<String> productIds) async {
    calls.add('loadProducts');
    _requireOnline();
    return [
      for (final id in productIds)
        if (OfferingPackage.forProductId(id) case final pkg?)
          StoreProduct(
            id: id,
            title: pkg.title,
            priceLabel: _prices[id] ?? pkg.priceString,
            freeTrialDays: _freeTrialDays[id],
          ),
    ];
  }

  @override
  Future<StorePurchaseResult> purchase(String productId) async {
    calls.add('purchase:$productId');
    if (offline || !available) {
      return const StorePurchaseResult.unavailable('store_unavailable');
    }
    if (OfferingPackage.forProductId(productId) == null) {
      return const StorePurchaseResult.failed('product_not_found');
    }
    switch (nextPurchase) {
      case FakePurchaseBehavior.succeed:
        final tx = _newPurchase(productId);
        // One plan at a time, as in a real subscription group.
        _owned
          ..clear()
          ..[productId] = tx;
        _restorable[productId] = tx;
        return StorePurchaseResult.purchased(tx);
      case FakePurchaseBehavior.pending:
        _owned[productId] = StoreTransaction(
          productId: productId,
          state: StoreTransactionState.pending,
          purchasedAt: _clock(),
        );
        return const StorePurchaseResult.pending();
      case FakePurchaseBehavior.cancel:
        return const StorePurchaseResult.cancelled();
      case FakePurchaseBehavior.fail:
        return StorePurchaseResult.failed(failCode);
      case FakePurchaseBehavior.unavailable:
        return const StorePurchaseResult.unavailable('store_unavailable');
    }
  }

  bool _isLive(StoreTransaction t) {
    final exp = t.expiresAt;
    return exp == null || !_clock().isAfter(exp);
  }

  @override
  Future<List<StoreTransaction>> currentTransactions() async {
    calls.add('currentTransactions');
    _requireOnline();
    return _owned.values.where(_isLive).toList();
  }

  @override
  Future<List<StoreTransaction>> restore() async {
    calls.add('restore');
    _requireOnline();
    for (final t in _restorable.values.where(_isLive)) {
      _owned[t.productId] = t;
    }
    return _owned.values
        .where((t) => t.state == StoreTransactionState.purchased)
        .where(_isLive)
        .toList();
  }

  @override
  Future<bool> showManageSubscriptions() async {
    calls.add('showManageSubscriptions');
    if (!hasManageSheet) return false;
    manageSheetsShown++;
    return true;
  }

  /// The store finishes a pending purchase (a parent approved Ask to Buy).
  void approvePending(String productId) {
    final pending = _owned[productId];
    if (pending == null || pending.state != StoreTransactionState.pending) {
      return;
    }
    final tx = _newPurchase(productId);
    _owned[productId] = tx;
    _restorable[productId] = tx;
    _changes.add(null);
  }

  /// The store declines a pending purchase.
  void declinePending(String productId) {
    final pending = _owned[productId];
    if (pending?.state == StoreTransactionState.pending) {
      _owned.remove(productId);
      _changes.add(null);
    }
  }

  /// The store renews a plan for one more period.
  void renew(String productId) {
    if (_owned[productId] == null) return;
    final tx = _newPurchase(productId, withTrial: false);
    _owned[productId] = tx;
    _restorable[productId] = tx;
    _changes.add(null);
  }

  /// The store takes a plan away (refund, cancellation that has run out).
  void revoke(String productId) {
    _owned.remove(productId);
    _restorable.remove(productId);
    _changes.add(null);
  }

  @override
  Future<void> dispose() async {
    await _changes.close();
  }
}
