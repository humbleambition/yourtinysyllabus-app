import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/parent_gate_session.dart';
import 'billing_provider.dart';
import 'entitlement_models.dart';
import 'store_billing_adapter.dart';

/// Manages 2-tier subscription entitlements (Core vs. Family Pro) with a
/// persistent local cache (`entitlement_cache.json`) and a 7-day offline grace
/// period so offline devices keep working smoothly.
///
/// Buying, restoring and managing a subscription each need a cleared
/// [ParentGateSession], which is cleared only while the Parent Zone is open;
/// without one the store is never contacted. Each of
/// those requests ends in a [BillingOutcome] and never throws at the screen.
class EntitlementService {
  EntitlementService({
    required this.provider,
    required this.stateDir,
    this.offlineGraceDays = 7,
    this.isOnline,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final BillingProvider provider;
  final Directory stateDir;
  final int offlineGraceDays;
  final DateTime Function() _clock;

  /// Says whether the device has a connection right now. Used only to tell
  /// "the plan really ended" from "the store could not check".
  final Future<bool> Function()? isOnline;

  /// Called after the plan changes without the grown-up asking (a renewal, an
  /// approved pending purchase, a refund).
  void Function(EntitlementSnapshot snapshot)? onSnapshotChanged;

  EntitlementSnapshot _snapshot = EntitlementSnapshot.free();
  bool _initialized = false;
  bool _requestInFlight = false;
  Future<void>? _lastSave;
  StreamSubscription<void>? _storeChanges;

  File get _cacheFile => File(p.join(stateDir.path, 'entitlement_cache.json'));

  EntitlementSnapshot get snapshot => _snapshot;

  StoreKind get storeKind => provider.storeKind;

  SubscriptionTier effectiveTier({DateTime? now}) =>
      _snapshot.effectiveTierAt(now ?? _clock());

  EntitlementStatus status({DateTime? now}) =>
      _snapshot.statusAt(now ?? _clock());

  bool hasCore({DateTime? now}) => _snapshot.hasCoreAt(now ?? _clock());

  bool hasFamilyPro({DateTime? now}) =>
      _snapshot.hasFamilyProAt(now ?? _clock());

  bool isInOfflineGrace({DateTime? now}) =>
      _snapshot.isInOfflineGraceAt(now ?? _clock());

  bool isInTrial({DateTime? now}) =>
      _snapshot.isInTrialAt(now ?? _clock());

  bool hasPendingPurchase({DateTime? now}) =>
      _snapshot.hasPendingPurchaseAt(now ?? _clock());

  Future<void> initialize() async {
    if (_initialized) return;
    await stateDir.create(recursive: true);
    await _loadCache();
    _initialized = true;
    _storeChanges ??= provider.entitlementChanges.listen((_) async {
      final before = _snapshot;
      final after = await refresh();
      if (!identical(before, after)) onSnapshotChanged?.call(after);
    }, onError: (Object _) {});
  }

  Future<void> dispose() async {
    await _storeChanges?.cancel();
    _storeChanges = null;
  }

  /// Refreshes entitlement from the billing store. If offline or unconfigured,
  /// preserves the locally cached [EntitlementSnapshot] so the offline grace
  /// period continues uninterrupted. Silent: shows no store UI, so it needs
  /// no Parent Gate.
  Future<EntitlementSnapshot> refresh({DateTime? now}) async {
    await initialize();
    final timestamp = now ?? _clock();
    try {
      final fresh = await provider.fetchCurrentEntitlement();
      await _acceptStoreAnswer(fresh, timestamp);
    } catch (_) {
      // Offline or store unavailable: keep cached snapshot for grace period.
    }
    return _snapshot;
  }

  Future<List<OfferingPackage>> fetchOfferings() => provider.fetchOfferings();

  /// Buys [package]. The store's own sheet is opened only when [gate] is
  /// cleared.
  Future<BillingOutcome> purchase(
    OfferingPackage package, {
    required ParentGateSession gate,
    DateTime? now,
  }) async {
    await initialize();
    if (!gate.isCleared) return _outcome(BillingOutcomeStatus.gateRequired);
    if (_requestInFlight) {
      return _outcome(BillingOutcomeStatus.failed, errorCode: 'busy');
    }
    final timestamp = now ?? _clock();
    _requestInFlight = true;
    try {
      final updated = await provider.purchasePackage(package);
      await _acceptStoreAnswer(updated, timestamp, forgetPending: true);
      if (_snapshot.effectiveTierAt(timestamp) == SubscriptionTier.free) {
        return _outcome(BillingOutcomeStatus.failed, errorCode: 'not_granted');
      }
      return _outcome(BillingOutcomeStatus.purchased, package: package);
    } on BillingException catch (e) {
      if (e.kind == BillingErrorKind.pending) {
        _snapshot = _snapshot.copyWith(
          pendingProductId: package.productId,
          pendingSince: timestamp,
        );
        await _saveCache();
      }
      return _outcomeForError(e);
    } on SocketException {
      return _outcome(
        BillingOutcomeStatus.storeUnavailable,
        errorCode: 'network',
      );
    } catch (_) {
      return _outcome(BillingOutcomeStatus.failed, errorCode: 'unknown');
    } finally {
      _requestInFlight = false;
    }
  }

  /// Restores what the family already bought. Needs a cleared [gate], since
  /// the store may ask the grown-up to sign in.
  Future<BillingOutcome> restore({
    required ParentGateSession gate,
    DateTime? now,
  }) async {
    await initialize();
    if (!gate.isCleared) return _outcome(BillingOutcomeStatus.gateRequired);
    if (_requestInFlight) {
      return _outcome(BillingOutcomeStatus.failed, errorCode: 'busy');
    }
    final timestamp = now ?? _clock();
    _requestInFlight = true;
    try {
      final restored = await provider.restorePurchases();
      await _acceptStoreAnswer(restored, timestamp);
      return _snapshot.effectiveTierAt(timestamp) == SubscriptionTier.free
          ? _outcome(BillingOutcomeStatus.nothingToRestore)
          : _outcome(BillingOutcomeStatus.restored);
    } on BillingException catch (e) {
      return _outcomeForError(e);
    } on SocketException {
      return _outcome(
        BillingOutcomeStatus.storeUnavailable,
        errorCode: 'network',
      );
    } catch (_) {
      return _outcome(BillingOutcomeStatus.failed, errorCode: 'unknown');
    } finally {
      _requestInFlight = false;
    }
  }

  /// Opens the store's own subscription sheet when it has one; otherwise
  /// answers with written steps. The app never opens a link for this.
  Future<BillingOutcome> manageSubscription({
    required ParentGateSession gate,
  }) async {
    await initialize();
    if (!gate.isCleared) return _outcome(BillingOutcomeStatus.gateRequired);
    var shown = false;
    try {
      shown = await provider.showManageSubscriptions();
    } catch (_) {}
    return _outcome(
      shown
          ? BillingOutcomeStatus.manageOpened
          : BillingOutcomeStatus.manageInstructions,
    );
  }

  /// Takes the store's answer as the new truth, with two cares:
  /// a trial end the store no longer repeats is remembered, and a plan the
  /// store stopped reporting only after its period ran out keeps its offline
  /// grace unless the device is known to be online.
  Future<void> _acceptStoreAnswer(
    EntitlementSnapshot fresh,
    DateTime timestamp, {
    bool forgetPending = false,
  }) async {
    final cached = _snapshot;
    final storeSaysFree = fresh.tier == SubscriptionTier.free;

    if (storeSaysFree && cached.isInOfflineGraceAt(timestamp)) {
      var online = false;
      try {
        online = await isOnline?.call() ?? false;
      } catch (_) {}
      if (!online) return;
    }

    var next = fresh.copyWith(
      lastVerifiedAt: timestamp,
      offlineGraceDays: offlineGraceDays,
    );
    if (!storeSaysFree &&
        next.trialEndsAt == null &&
        cached.trialEndsAt != null &&
        cached.productId == next.productId) {
      next = next.copyWith(trialEndsAt: cached.trialEndsAt);
    }
    // A purchase still waiting on the store is remembered until a plan
    // arrives, unless the store itself reports what is pending.
    if (storeSaysFree &&
        !forgetPending &&
        next.pendingProductId == null &&
        cached.hasPendingPurchaseAt(timestamp)) {
      next = next.copyWith(
        pendingProductId: cached.pendingProductId,
        pendingSince: cached.pendingSince,
      );
    }
    _snapshot = next;
    await _saveCache();
  }

  BillingOutcome _outcomeForError(BillingException e) {
    return switch (e.kind) {
      BillingErrorKind.pending =>
        _outcome(BillingOutcomeStatus.pending, errorCode: e.code),
      BillingErrorKind.cancelled =>
        _outcome(BillingOutcomeStatus.cancelled, errorCode: e.code),
      BillingErrorKind.storeUnavailable => _outcome(
          BillingOutcomeStatus.storeUnavailable,
          errorCode: e.code ?? 'store_unavailable',
        ),
      BillingErrorKind.productUnavailable => _outcome(
          BillingOutcomeStatus.storeUnavailable,
          errorCode: e.code ?? 'product_unavailable',
        ),
      BillingErrorKind.failed =>
        _outcome(BillingOutcomeStatus.failed, errorCode: e.code ?? 'failed'),
    };
  }

  BillingOutcome _outcome(
    BillingOutcomeStatus status, {
    String? errorCode,
    OfferingPackage? package,
  }) {
    return BillingOutcome(
      status: status,
      snapshot: _snapshot,
      errorCode: errorCode,
      message: _messageFor(status, errorCode: errorCode, package: package),
    );
  }

  String _planName(SubscriptionTier tier) => switch (tier) {
        SubscriptionTier.free => 'Free Starter',
        SubscriptionTier.core => 'Core',
        SubscriptionTier.familyPro => 'Family Pro',
      };

  String _messageFor(
    BillingOutcomeStatus status, {
    String? errorCode,
    OfferingPackage? package,
  }) {
    switch (status) {
      case BillingOutcomeStatus.purchased:
        final plan = package?.title ?? _planName(_snapshot.tier);
        return _snapshot.trialEndsAt != null
            ? 'Your $plan free trial has started.'
            : 'You are subscribed to $plan.';
      case BillingOutcomeStatus.restored:
        return 'Purchases restored. Active plan: ${_planName(_snapshot.tier)}.';
      case BillingOutcomeStatus.nothingToRestore:
        return 'No active subscription was found to restore.';
      case BillingOutcomeStatus.pending:
        return 'The store is waiting for approval or payment. '
            'Your plan unlocks by itself once the store confirms it.';
      case BillingOutcomeStatus.cancelled:
        return 'Purchase cancelled. Nothing was charged.';
      case BillingOutcomeStatus.storeUnavailable:
        return 'The store cannot be reached right now. '
            'Check the connection and try again.';
      case BillingOutcomeStatus.gateRequired:
        return 'Ask a grown-up: the Parent Gate must be passed first.';
      case BillingOutcomeStatus.manageOpened:
        return 'Subscription settings opened.';
      case BillingOutcomeStatus.manageInstructions:
        return switch (provider.storeKind) {
          StoreKind.appStore =>
            'To change or cancel: open Settings on this device, tap your '
                'name, then Subscriptions.',
          StoreKind.googlePlay =>
            'To change or cancel: open the Google Play Store app, tap your '
                'profile picture, then Payments & subscriptions, then '
                'Subscriptions.',
          StoreKind.fake || StoreKind.none =>
            'To change or cancel: open the subscriptions page of the App '
                'Store or Google Play account used to buy the plan.',
        };
      case BillingOutcomeStatus.failed:
        return switch (errorCode) {
          'already_owned' =>
            'This plan is already owned. Tap Restore to bring it back.',
          'busy' => 'Another store request is still running.',
          _ => 'The purchase did not go through. '
              'If the store shows a charge, tap Restore.',
        };
    }
  }

  Future<void> _loadCache() async {
    if (!await _cacheFile.exists()) return;
    try {
      final decoded = jsonDecode(await _cacheFile.readAsString());
      if (decoded is Map<String, dynamic>) {
        _snapshot = EntitlementSnapshot.fromJson(decoded);
      }
    } catch (_) {}
  }

  /// Writes happen one after another, so a store update that lands in the
  /// middle of a purchase cannot tear the cache file. A failed write never
  /// fails the purchase; the store is asked again at the next launch.
  Future<void> _saveCache() async {
    final encoded = jsonEncode(_snapshot.toJson());
    final previous = _lastSave;
    final done = Completer<void>();
    _lastSave = done.future;
    try {
      if (previous != null) await previous;
      final tmp = File('${_cacheFile.path}.tmp');
      await tmp.writeAsString(encoded, flush: true);
      if (await _cacheFile.exists()) {
        await _cacheFile.delete();
      }
      await tmp.rename(_cacheFile.path);
    } catch (_) {
    } finally {
      done.complete();
    }
  }
}
