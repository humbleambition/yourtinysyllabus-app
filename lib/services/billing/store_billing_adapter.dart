import 'dart:async';

/// Which store a [StoreBillingAdapter] talks to.
enum StoreKind { appStore, googlePlay, fake, none }

/// A subscription product as the store describes it to this family.
class StoreProduct {
  const StoreProduct({
    required this.id,
    required this.priceLabel,
    this.title = '',
    this.freeTrialDays,
  });

  final String id;

  /// The recurring price, already formatted by the store for the family's
  /// country and currency.
  final String priceLabel;
  final String title;

  /// Free trial length, when the store offers one to this family.
  final int? freeTrialDays;
}

enum StoreTransactionState { purchased, pending }

/// One subscription the store says this family owns or is waiting on.
class StoreTransaction {
  const StoreTransaction({
    required this.productId,
    required this.state,
    required this.purchasedAt,
    this.expiresAt,
    this.trialEndsAt,
  });

  final String productId;
  final StoreTransactionState state;
  final DateTime purchasedAt;

  /// When the paid period ends. Google Play does not tell the app, so there
  /// it is `null` and the billing provider applies a short lease instead.
  final DateTime? expiresAt;
  final DateTime? trialEndsAt;

  StoreTransaction copyWith({DateTime? trialEndsAt}) {
    return StoreTransaction(
      productId: productId,
      state: state,
      purchasedAt: purchasedAt,
      expiresAt: expiresAt,
      trialEndsAt: trialEndsAt ?? this.trialEndsAt,
    );
  }
}

enum StorePurchaseStatus { purchased, pending, cancelled, failed, unavailable }

class StorePurchaseResult {
  const StorePurchaseResult(this.status, {this.transaction, this.errorCode});

  const StorePurchaseResult.purchased(StoreTransaction this.transaction)
      : status = StorePurchaseStatus.purchased,
        errorCode = null;

  const StorePurchaseResult.pending()
      : status = StorePurchaseStatus.pending,
        transaction = null,
        errorCode = null;

  const StorePurchaseResult.cancelled()
      : status = StorePurchaseStatus.cancelled,
        transaction = null,
        errorCode = null;

  const StorePurchaseResult.failed(String this.errorCode)
      : status = StorePurchaseStatus.failed,
        transaction = null;

  const StorePurchaseResult.unavailable([this.errorCode])
      : status = StorePurchaseStatus.unavailable,
        transaction = null;

  final StorePurchaseStatus status;
  final StoreTransaction? transaction;
  final String? errorCode;
}

/// Raised when the store cannot answer at all (offline, signed out, billing
/// switched off on the device).
class StoreBillingException implements Exception {
  const StoreBillingException(this.code);

  final String code;

  @override
  String toString() => 'StoreBillingException($code)';
}

/// The one seam between the app and a real store. The App Store and Google
/// Play each get an adapter; tests and local development use the fake one.
///
/// An adapter never shows store UI unless a method says so, never sends
/// anything about the child, and holds no account or device identifier.
abstract class StoreBillingAdapter {
  StoreKind get kind;

  /// Fires when the store changes something by itself: a renewal, an Ask to
  /// Buy approval, a refund.
  Stream<void> get changes;

  /// Starts listening to the store. Safe to call more than once.
  Future<void> start();

  Future<bool> isAvailable();

  Future<List<StoreProduct>> loadProducts(Set<String> productIds);

  /// Opens the store's own purchase sheet. Parent Gate must already be
  /// cleared by the caller.
  Future<StorePurchaseResult> purchase(String productId);

  /// What the family owns right now. Silent: never shows a sign-in prompt,
  /// so it is safe while a child is using the app.
  Future<List<StoreTransaction>> currentTransactions();

  /// A grown-up asked to restore. May show the store's sign-in prompt.
  Future<List<StoreTransaction>> restore();

  /// Shows the store's own in-app subscription sheet when it has one and
  /// returns `true`. Returns `false` when it has none; the app then shows
  /// written steps instead of a link out of the app.
  Future<bool> showManageSubscriptions();

  Future<void> dispose();
}

/// Stands in where there is no store (desktop, web, a release build on an
/// unknown platform). Everything is refused, so nothing can be sold by
/// mistake.
class UnavailableStoreBillingAdapter implements StoreBillingAdapter {
  const UnavailableStoreBillingAdapter();

  @override
  StoreKind get kind => StoreKind.none;

  @override
  Stream<void> get changes => const Stream<void>.empty();

  @override
  Future<void> start() async {}

  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<List<StoreProduct>> loadProducts(Set<String> productIds) async =>
      throw const StoreBillingException('store_unavailable');

  @override
  Future<StorePurchaseResult> purchase(String productId) async =>
      const StorePurchaseResult.unavailable('store_unavailable');

  @override
  Future<List<StoreTransaction>> currentTransactions() async =>
      throw const StoreBillingException('store_unavailable');

  @override
  Future<List<StoreTransaction>> restore() async =>
      throw const StoreBillingException('store_unavailable');

  @override
  Future<bool> showManageSubscriptions() async => false;

  @override
  Future<void> dispose() async {}
}

/// Days in a store billing period written the ISO 8601 way (`P7D`, `P1W`,
/// `P1M`, `P1Y`). Returns `null` for anything it cannot read.
int? daysInIsoPeriod(String period) {
  final match = RegExp(r'^P(?:(\d+)Y)?(?:(\d+)M)?(?:(\d+)W)?(?:(\d+)D)?$')
      .firstMatch(period.trim().toUpperCase());
  if (match == null) return null;
  int part(int group) => int.tryParse(match.group(group) ?? '') ?? 0;
  final days = part(1) * 365 + part(2) * 30 + part(3) * 7 + part(4);
  return days > 0 ? days : null;
}
