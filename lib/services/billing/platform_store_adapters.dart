import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';
import 'package:in_app_purchase_storekit/store_kit_2_wrappers.dart';

import 'fake_store_billing_adapter.dart';
import 'store_billing_adapter.dart';

/// The store adapter for the device the app is running on.
///
/// iPhone and iPad talk to the App Store, Android talks to Google Play.
/// Anywhere else there is no store: a debug build gets the in-memory fake so
/// the paywall can be tried offline, and a release build sells nothing.
StoreBillingAdapter createPlatformStoreAdapter() {
  if (!kIsWeb) {
    if (Platform.isIOS) return AppStoreBillingAdapter();
    if (Platform.isAndroid) return GooglePlayBillingAdapter();
  }
  return kDebugMode
      ? FakeStoreBillingAdapter()
      : const UnavailableStoreBillingAdapter();
}

DateTime? _fromEpochMs(String? value) {
  final ms = int.tryParse(value ?? '');
  return ms == null || ms <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(ms);
}

/// Shared plumbing: listens to the store's update stream, tells the store
/// each finished purchase was delivered, and reports that something changed.
abstract class _StreamingStoreAdapter implements StoreBillingAdapter {
  _StreamingStoreAdapter(InAppPurchase? iap) : _injected = iap;

  final InAppPurchase? _injected;
  InAppPurchase get iap => _injected ?? InAppPurchase.instance;

  final StreamController<void> _changes = StreamController<void>.broadcast();
  StreamSubscription<List<PurchaseDetails>>? _subscription;

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<void> start() async {
    _subscription ??= iap.purchaseStream.listen(
      (updates) => unawaited(_handleUpdates(updates)),
      onError: (Object _) {},
    );
  }

  @override
  Future<bool> isAvailable() async {
    try {
      return await iap.isAvailable();
    } catch (_) {
      return false;
    }
  }

  Future<void> _handleUpdates(List<PurchaseDetails> updates) async {
    var ownedChanged = false;
    for (final details in updates) {
      final finished = details.status == PurchaseStatus.purchased ||
          details.status == PurchaseStatus.restored;
      if (!finished) continue;
      ownedChanged = true;
      await _deliver(details);
    }
    onUpdates(updates);
    if (ownedChanged && !_changes.isClosed) _changes.add(null);
  }

  /// Tells the store the plan was delivered. Google Play refunds a purchase
  /// that is not acknowledged within three days.
  Future<void> _deliver(PurchaseDetails details) async {
    if (!details.pendingCompletePurchase) return;
    try {
      await iap.completePurchase(details);
    } catch (_) {
      // Tried again the next time the store reports this purchase.
    }
  }

  void onUpdates(List<PurchaseDetails> updates) {}

  @override
  Future<void> dispose() async {
    await _subscription?.cancel();
    _subscription = null;
    await _changes.close();
  }
}

/// App Store adapter (StoreKit 2).
///
/// Sends nothing about the family anywhere but Apple, sets no account token,
/// and reads only what StoreKit has already verified on the device.
class AppStoreBillingAdapter extends _StreamingStoreAdapter {
  AppStoreBillingAdapter({InAppPurchase? iap}) : super(iap);

  @override
  StoreKind get kind => StoreKind.appStore;

  @override
  Future<void> start() async {
    await super.start();
    // Anything bought while the app was closed is delivered through
    // currentEntitlements, so leftovers can be marked finished.
    try {
      for (final t in await SK2Transaction.unfinishedTransactions()) {
        final id = int.tryParse(t.id);
        if (id != null) await SK2Transaction.finish(id);
      }
    } catch (_) {}
  }

  @override
  Future<List<StoreProduct>> loadProducts(Set<String> productIds) async {
    final response = await iap.queryProductDetails(productIds);
    if (response.error != null && response.productDetails.isEmpty) {
      throw StoreBillingException(response.error!.code);
    }
    return [
      for (final d in response.productDetails)
        StoreProduct(id: d.id, title: d.title, priceLabel: d.price),
    ];
  }

  @override
  Future<StorePurchaseResult> purchase(String productId) async {
    await start();
    final SK2ProductPurchaseResult result;
    try {
      result = await SK2Product.purchase(productId);
    } on PlatformException catch (e) {
      if (e.code == 'storekit2_failed_to_fetch_product') {
        return const StorePurchaseResult.failed('product_not_found');
      }
      return StorePurchaseResult.failed(e.code);
    } catch (_) {
      return const StorePurchaseResult.failed('unknown');
    }
    switch (result) {
      case SK2ProductPurchaseResult.success:
        StoreTransaction? bought;
        try {
          for (final t in await currentTransactions()) {
            if (t.productId == productId) bought = t;
          }
        } catch (_) {}
        return StorePurchaseResult.purchased(
          bought ??
              StoreTransaction(
                productId: productId,
                state: StoreTransactionState.purchased,
                purchasedAt: DateTime.now(),
              ),
        );
      case SK2ProductPurchaseResult.pending:
        return const StorePurchaseResult.pending();
      case SK2ProductPurchaseResult.userCancelled:
        return const StorePurchaseResult.cancelled();
      case SK2ProductPurchaseResult.unverified:
        return const StorePurchaseResult.failed('unverified');
    }
  }

  @override
  Future<List<StoreTransaction>> currentTransactions() async {
    try {
      final entitlements = await SK2Transaction.currentEntitlements();
      return entitlements.map(_toTransaction).toList();
    } on PlatformException catch (e) {
      throw StoreBillingException(e.code);
    }
  }

  @override
  Future<List<StoreTransaction>> restore() async {
    await start();
    var synced = true;
    try {
      // Apple's own restore step; it may ask the grown-up to sign in.
      await iap
          .getPlatformAddition<InAppPurchaseStoreKitPlatformAddition>()
          .sync();
    } catch (_) {
      synced = false;
    }
    final owned = await currentTransactions();
    if (owned.isEmpty && !synced) {
      throw const StoreBillingException('restore_sync_failed');
    }
    return owned;
  }

  @override
  Future<bool> showManageSubscriptions() async {
    try {
      await iap
          .getPlatformAddition<InAppPurchaseStoreKitPlatformAddition>()
          .showManageSubscriptions();
      return true;
    } catch (_) {
      return false;
    }
  }

  StoreTransaction _toTransaction(SK2Transaction t) {
    final expiresAt = _fromEpochMs(t.expirationDate);
    var inTrial = false;
    final raw = t.jsonRepresentation;
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          inTrial = decoded['offerDiscountType'] == 'FREE_TRIAL';
        }
      } catch (_) {}
    }
    return StoreTransaction(
      productId: t.productId,
      state: StoreTransactionState.purchased,
      purchasedAt: _fromEpochMs(t.purchaseDate) ?? DateTime.now(),
      expiresAt: expiresAt,
      trialEndsAt: inTrial ? expiresAt : null,
    );
  }
}

/// Google Play adapter (Play Billing).
///
/// Sets no account or profile id on a purchase, so Play receives nothing
/// that could point at the child.
class GooglePlayBillingAdapter extends _StreamingStoreAdapter {
  GooglePlayBillingAdapter({InAppPurchase? iap}) : super(iap);

  final Map<String, GooglePlayProductDetails> _offers = {};
  final Map<String, int> _trialDays = {};
  Completer<StorePurchaseResult>? _inFlight;
  String? _inFlightProductId;

  @override
  StoreKind get kind => StoreKind.googlePlay;

  InAppPurchaseAndroidPlatformAddition get _play =>
      iap.getPlatformAddition<InAppPurchaseAndroidPlatformAddition>();

  @override
  Future<List<StoreProduct>> loadProducts(Set<String> productIds) async {
    final response = await iap.queryProductDetails(productIds);
    if (response.error != null && response.productDetails.isEmpty) {
      throw StoreBillingException(response.error!.code);
    }
    final products = <StoreProduct>[];
    for (final id in productIds) {
      // Play returns one entry per offer this family may take.
      final offers = response.productDetails
          .whereType<GooglePlayProductDetails>()
          .where((d) => d.id == id)
          .toList();
      if (offers.isEmpty) continue;
      final chosen = _pickOffer(offers);
      final phases = _phasesOf(chosen);
      final trialDays = _trialDaysOf(phases);
      _offers[id] = chosen;
      if (trialDays != null) {
        _trialDays[id] = trialDays;
      } else {
        _trialDays.remove(id);
      }
      products.add(
        StoreProduct(
          id: id,
          title: chosen.title,
          // The recurring price is the last phase; the first may be a trial.
          priceLabel:
              phases.isEmpty ? chosen.price : phases.last.formattedPrice,
          freeTrialDays: trialDays,
        ),
      );
    }
    return products;
  }

  List<PricingPhaseWrapper> _phasesOf(GooglePlayProductDetails d) {
    final index = d.subscriptionIndex;
    final offers = d.productDetails.subscriptionOfferDetails;
    if (index == null || offers == null || index >= offers.length) {
      return const [];
    }
    return offers[index].pricingPhases;
  }

  int? _trialDaysOf(List<PricingPhaseWrapper> phases) {
    for (final phase in phases) {
      if (phase.priceAmountMicros == 0) {
        final days = daysInIsoPeriod(phase.billingPeriod);
        if (days != null) return days * phase.billingCycleCount.clamp(1, 1000);
      }
    }
    return null;
  }

  /// A free-trial offer when Play gives this family one, otherwise the plain
  /// base plan.
  GooglePlayProductDetails _pickOffer(List<GooglePlayProductDetails> offers) {
    for (final offer in offers) {
      if (_trialDaysOf(_phasesOf(offer)) != null) return offer;
    }
    for (final offer in offers) {
      final index = offer.subscriptionIndex;
      final details = offer.productDetails.subscriptionOfferDetails;
      if (index != null &&
          details != null &&
          index < details.length &&
          details[index].offerId == null) {
        return offer;
      }
    }
    return offers.first;
  }

  @override
  Future<StorePurchaseResult> purchase(String productId) async {
    await start();
    final running = _inFlight;
    if (running != null && !running.isCompleted) {
      return const StorePurchaseResult.failed('busy');
    }
    if (_offers[productId] == null) {
      try {
        await loadProducts({productId});
      } on StoreBillingException catch (e) {
        return StorePurchaseResult.unavailable(e.code);
      } catch (_) {
        return const StorePurchaseResult.unavailable('unknown');
      }
    }
    final offer = _offers[productId];
    if (offer == null) {
      return const StorePurchaseResult.failed('product_not_found');
    }

    // Moving between plans replaces the old one instead of adding a second.
    GooglePlayPurchaseDetails? replaced;
    try {
      final owned = await _play.queryPastPurchases();
      for (final p in owned.pastPurchases) {
        if (p.productID != productId &&
            p.billingClientPurchase.purchaseState ==
                PurchaseStateWrapper.purchased) {
          replaced = p;
        }
      }
    } catch (_) {}

    final completer = Completer<StorePurchaseResult>();
    _inFlight = completer;
    _inFlightProductId = productId;
    try {
      final launched = await iap.buyNonConsumable(
        purchaseParam: GooglePlayPurchaseParam(
          productDetails: offer,
          changeSubscriptionParam: replaced == null
              ? null
              : ChangeSubscriptionParam(
                  oldPurchaseDetails: replaced,
                  replacementMode: ReplacementMode.withTimeProration,
                ),
        ),
      );
      if (!launched && !completer.isCompleted) {
        completer.complete(const StorePurchaseResult.failed('launch_failed'));
      }
    } on PlatformException catch (e) {
      if (!completer.isCompleted) {
        completer.complete(StorePurchaseResult.failed(e.code));
      }
    } catch (_) {
      if (!completer.isCompleted) {
        completer.complete(const StorePurchaseResult.failed('unknown'));
      }
    }
    try {
      return await completer.future;
    } finally {
      _inFlight = null;
      _inFlightProductId = null;
    }
  }

  /// Play reports how a purchase ended on the update stream.
  @override
  void onUpdates(List<PurchaseDetails> updates) {
    final completer = _inFlight;
    final productId = _inFlightProductId;
    if (completer == null || completer.isCompleted || productId == null) {
      return;
    }
    PurchaseDetails? ofStatus(PurchaseStatus status, {bool mine = false}) {
      for (final d in updates) {
        if (d.status == status && (!mine || d.productID == productId)) {
          return d;
        }
      }
      return null;
    }

    final bought = ofStatus(PurchaseStatus.purchased, mine: true);
    if (bought != null) {
      completer.complete(
        StorePurchaseResult.purchased(_toTransaction(bought, justBought: true)),
      );
      return;
    }
    if (ofStatus(PurchaseStatus.pending, mine: true) != null) {
      completer.complete(const StorePurchaseResult.pending());
      return;
    }
    if (ofStatus(PurchaseStatus.canceled) != null) {
      completer.complete(const StorePurchaseResult.cancelled());
      return;
    }
    final failed = ofStatus(PurchaseStatus.error);
    if (failed != null) {
      final reason = failed.error?.message ?? '';
      completer.complete(
        StorePurchaseResult.failed(
          reason.contains('itemAlreadyOwned')
              ? 'already_owned'
              : (reason.isEmpty ? 'purchase_error' : reason),
        ),
      );
    }
  }

  StoreTransaction _toTransaction(
    PurchaseDetails details, {
    bool justBought = false,
  }) {
    final purchasedAt = _fromEpochMs(details.transactionDate) ?? DateTime.now();
    final pending = details is GooglePlayPurchaseDetails
        ? details.billingClientPurchase.purchaseState ==
            PurchaseStateWrapper.pending
        : details.status == PurchaseStatus.pending;
    final trialDays = justBought ? _trialDays[details.productID] : null;
    return StoreTransaction(
      productId: details.productID,
      state: pending
          ? StoreTransactionState.pending
          : StoreTransactionState.purchased,
      purchasedAt: purchasedAt,
      trialEndsAt: trialDays == null
          ? null
          : purchasedAt.add(Duration(days: trialDays)),
    );
  }

  @override
  Future<List<StoreTransaction>> currentTransactions() async {
    await start();
    final QueryPurchaseDetailsResponse response;
    try {
      response = await _play.queryPastPurchases();
    } on PlatformException catch (e) {
      throw StoreBillingException(e.code);
    }
    final error = response.error;
    if (error != null) throw StoreBillingException(error.code);
    final owned = <StoreTransaction>[];
    for (final p in response.pastPurchases) {
      final state = p.billingClientPurchase.purchaseState;
      if (state == PurchaseStateWrapper.purchased) {
        await _deliver(p);
      } else if (state != PurchaseStateWrapper.pending) {
        continue;
      }
      owned.add(_toTransaction(p));
    }
    return owned;
  }

  /// Play keeps purchases with the Google account, so restoring is the same
  /// question as asking what is owned now.
  @override
  Future<List<StoreTransaction>> restore() async {
    final owned = await currentTransactions();
    return owned
        .where((t) => t.state == StoreTransactionState.purchased)
        .toList();
  }

  /// Play has no in-app subscription sheet, and the app opens no links, so
  /// the grown-up is shown written steps instead.
  @override
  Future<bool> showManageSubscriptions() async => false;
}
