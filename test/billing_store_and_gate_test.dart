import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/core/parent_gate_session.dart';
import 'package:your_tiny_syllabus/models/app_settings.dart';
import 'package:your_tiny_syllabus/player/voice_player.dart';
import 'package:your_tiny_syllabus/services/billing/billing_provider.dart';
import 'package:your_tiny_syllabus/services/billing/entitlement_models.dart';
import 'package:your_tiny_syllabus/services/billing/entitlement_service.dart';
import 'package:your_tiny_syllabus/services/billing/fake_store_billing_adapter.dart';
import 'package:your_tiny_syllabus/services/billing/store_billing_adapter.dart';
import 'package:your_tiny_syllabus/services/suggestion_service.dart';
import 'package:your_tiny_syllabus/storage/app_state_store.dart';
import 'package:your_tiny_syllabus/ui/gate/parent_gate.dart';
import 'package:your_tiny_syllabus/ui/gate/parent_gate_guard.dart';
import 'package:your_tiny_syllabus/ui/gate/parent_gate_math.dart';
import 'package:your_tiny_syllabus/ui/parent/content_controls_tab.dart';
import 'package:your_tiny_syllabus/ui/parent/parent_zone_screen.dart';
import 'package:your_tiny_syllabus/ui/parent/paywall_screen.dart';

const _coreMonthly = 'yts_core_monthly';
const _coreAnnual = 'yts_core_annual';
const _proMonthly = 'yts_family_pro_monthly';
const _proAnnual = 'yts_family_pro_annual';

OfferingPackage _pkg(String productId) =>
    OfferingPackage.forProductId(productId)!;

/// Calls that would open store UI or spend money.
List<String> _moneyCalls(FakeStoreBillingAdapter store) => store.calls
    .where((c) =>
        c.startsWith('purchase') ||
        c == 'restore' ||
        c == 'showManageSubscriptions')
    .toList();

void main() {
  group('ParentGateSession', () {
    test('is closed until the Parent Zone opens, stays cleared while it is open, and closes with it',
        () {
      final session = ParentGateSession();
      expect(session.isCleared, isFalse);

      session.grant();
      expect(session.isCleared, isTrue);
      // No timer: nothing inside the Parent Zone asks the gate a second time.
      session.grant();
      expect(session.isCleared, isTrue);

      session.revoke();
      expect(session.isCleared, isFalse);
      // A new one always starts closed (a fresh start of the app).
      expect(ParentGateSession().isCleared, isFalse);
    });
  });

  group('Store billing wrapper and entitlement states', () {
    late Directory tempDir;
    late DateTime now;
    late FakeStoreBillingAdapter store;
    late EntitlementService service;
    late ParentGateSession gate;

    EntitlementService buildService({Future<bool> Function()? isOnline}) {
      return EntitlementService(
        provider: StoreBillingProvider(adapter: store, clock: () => now),
        stateDir: tempDir,
        clock: () => now,
        isOnline: isOnline,
      );
    }

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('yts_store_billing_');
      now = DateTime(2026, 12, 1, 12);
      store = FakeStoreBillingAdapter(clock: () => now);
      service = buildService();
      gate = ParentGateSession()..grant();
    });

    tearDown(() async {
      await service.dispose();
      try {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      } catch (_) {}
    });

    test('reads billing periods written the store way', () {
      expect(daysInIsoPeriod('P7D'), 7);
      expect(daysInIsoPeriod('P1W'), 7);
      expect(daysInIsoPeriod('P2W'), 14);
      expect(daysInIsoPeriod('P1M'), 30);
      expect(daysInIsoPeriod('P1Y'), 365);
      expect(daysInIsoPeriod('P1M3D'), 33);
      expect(daysInIsoPeriod(''), isNull);
      expect(daysInIsoPeriod('P'), isNull);
      expect(daysInIsoPeriod('seven days'), isNull);
    });

    test('offerings carry the store price and trial, and nothing is sold when the store is unreachable',
        () async {
      store = FakeStoreBillingAdapter(
        clock: () => now,
        prices: const {_proAnnual: 'NT\$1,290'},
        freeTrialDays: const {_proAnnual: 7},
      );
      service = buildService();

      final offerings = await service.fetchOfferings();
      expect(offerings.length, 4);
      expect(offerings.every((o) => o.available), isTrue);
      final pro = offerings.firstWhere((o) => o.productId == _proAnnual);
      expect(pro.priceString, 'NT\$1,290');
      expect(pro.freeTrialDays, 7);
      expect(
        offerings.firstWhere((o) => o.productId == _coreMonthly).freeTrialDays,
        isNull,
      );

      store.offline = true;
      final offline = await service.fetchOfferings();
      expect(offline.length, 4);
      expect(offline.any((o) => o.available), isFalse);
    });

    test('free, then trial, then active, then offline grace, then expired',
        () async {
      store = FakeStoreBillingAdapter(
        clock: () => now,
        freeTrialDays: const {_coreMonthly: 7},
      );
      service = buildService();
      expect(service.status(), EntitlementStatus.free);
      expect(service.hasCore(), isFalse);

      // Trial.
      final bought = await service.purchase(_pkg(_coreMonthly), gate: gate);
      expect(bought.status, BillingOutcomeStatus.purchased);
      expect(bought.message, contains('free trial'));
      expect(service.status(), EntitlementStatus.trial);
      expect(service.isInTrial(), isTrue);
      expect(service.hasCore(), isTrue);
      expect(service.hasFamilyPro(), isFalse);

      // The store turns the trial into a paid month.
      now = now.add(const Duration(days: 7, hours: 1));
      store.renew(_coreMonthly);
      await service.refresh();
      expect(service.status(), EntitlementStatus.active);
      expect(service.isInTrial(), isFalse);
      final paidFrom = now;

      // Checked online shortly before the month ends, then the tablet goes
      // offline: the plan keeps working through the grace period.
      now = paidFrom.add(const Duration(days: 29));
      await service.refresh();
      store.offline = true;
      now = paidFrom.add(const Duration(days: 32));
      await service.refresh();
      expect(service.status(), EntitlementStatus.offlineGrace);
      expect(service.isInOfflineGrace(), isTrue);
      expect(service.hasCore(), isTrue);

      // Seven days without the store confirming it: the plan is over.
      now = paidFrom.add(const Duration(days: 40));
      await service.refresh();
      expect(service.status(), EntitlementStatus.expired);
      expect(service.effectiveTier(), SubscriptionTier.free);
      expect(service.hasCore(), isFalse);

      // Back online and the store renewed in the meantime.
      store.offline = false;
      store.renew(_coreMonthly);
      await service.refresh();
      expect(service.status(), EntitlementStatus.active);
    });

    test('moving from Core to Family Pro leaves one plan, the higher one',
        () async {
      await service.purchase(_pkg(_coreAnnual), gate: gate);
      expect(service.effectiveTier(), SubscriptionTier.core);

      final upgraded = await service.purchase(_pkg(_proAnnual), gate: gate);
      expect(upgraded.status, BillingOutcomeStatus.purchased);
      expect(service.effectiveTier(), SubscriptionTier.familyPro);
      expect(service.snapshot.productId, _proAnnual);
      expect((await store.currentTransactions()).length, 1);
    });

    test('a cancelled purchase changes nothing and says so plainly', () async {
      store.nextPurchase = FakePurchaseBehavior.cancel;
      final outcome = await service.purchase(_pkg(_proMonthly), gate: gate);

      expect(outcome.status, BillingOutcomeStatus.cancelled);
      expect(outcome.isProblem, isFalse);
      expect(outcome.message, contains('cancelled'));
      expect(service.effectiveTier(), SubscriptionTier.free);
      expect(service.hasPendingPurchase(), isFalse);
      expect(File('${tempDir.path}/entitlement_cache.json').existsSync(),
          isFalse);
    });

    test('a failed purchase unlocks nothing and never shows a raw error',
        () async {
      store
        ..nextPurchase = FakePurchaseBehavior.fail
        ..failCode = 'BillingResponse.developerError: java.lang.Exception';
      final outcome = await service.purchase(_pkg(_coreMonthly), gate: gate);

      expect(outcome.status, BillingOutcomeStatus.failed);
      expect(outcome.isProblem, isTrue);
      expect(outcome.errorCode, contains('developerError'));
      expect(outcome.message, isNot(contains('developerError')));
      expect(outcome.message, isNot(contains('Exception')));
      expect(service.effectiveTier(), SubscriptionTier.free);

      // The next try is not poisoned by the failure.
      store.nextPurchase = FakePurchaseBehavior.succeed;
      final retry = await service.purchase(_pkg(_coreMonthly), gate: gate);
      expect(retry.status, BillingOutcomeStatus.purchased);
      expect(service.hasCore(), isTrue);
    });

    test('an already-owned plan points the grown-up to Restore', () async {
      store
        ..nextPurchase = FakePurchaseBehavior.fail
        ..failCode = 'already_owned';
      final outcome = await service.purchase(_pkg(_coreMonthly), gate: gate);
      expect(outcome.status, BillingOutcomeStatus.failed);
      expect(outcome.message, contains('Restore'));
    });

    test('a product the store does not know is refused', () async {
      const stranger = OfferingPackage(
        packageId: 'x',
        productId: 'yts_not_a_real_product',
        tier: SubscriptionTier.familyPro,
        period: BillingPeriod.annual,
        title: 'X',
        priceString: r'$0.01',
        periodLabel: '/ year',
      );
      final outcome = await service.purchase(stranger, gate: gate);
      expect(outcome.status, BillingOutcomeStatus.storeUnavailable);
      expect(service.effectiveTier(), SubscriptionTier.free);
      expect(_moneyCalls(store), isEmpty);
    });

    test('a pending purchase unlocks nothing until the store approves it',
        () async {
      store.nextPurchase = FakePurchaseBehavior.pending;
      final outcome = await service.purchase(_pkg(_proAnnual), gate: gate);

      expect(outcome.status, BillingOutcomeStatus.pending);
      expect(outcome.isProblem, isFalse);
      expect(service.effectiveTier(), SubscriptionTier.free);
      expect(service.hasFamilyPro(), isFalse);
      expect(service.hasPendingPurchase(), isTrue);
      expect(service.snapshot.pendingProductId, _proAnnual);

      // A refresh while still pending keeps it pending and still locked.
      await service.refresh();
      expect(service.hasPendingPurchase(), isTrue);
      expect(service.hasFamilyPro(), isFalse);

      // The store approves it later, with no one touching the app.
      final changed = Completer<EntitlementSnapshot>();
      service.onSnapshotChanged = (snap) {
        if (!changed.isCompleted) changed.complete(snap);
      };
      store.approvePending(_proAnnual);
      final snap = await changed.future.timeout(const Duration(seconds: 5));

      expect(snap.tier, SubscriptionTier.familyPro);
      expect(service.hasFamilyPro(), isTrue);
      expect(service.hasPendingPurchase(), isFalse);
    });

    test('a pending purchase the store declines is dropped, and an old one is forgotten',
        () async {
      store.nextPurchase = FakePurchaseBehavior.pending;
      await service.purchase(_pkg(_coreMonthly), gate: gate);
      expect(service.hasPendingPurchase(), isTrue);

      // Declined: the store stops reporting it; the note fades after a week.
      store.declinePending(_coreMonthly);
      await service.refresh();
      expect(service.hasCore(), isFalse);
      now = now.add(const Duration(days: 8));
      expect(service.hasPendingPurchase(), isFalse);
    });

    test('store switched off or unreachable ends in "store unavailable"',
        () async {
      store.available = false;
      final off = await service.purchase(_pkg(_coreMonthly), gate: gate);
      expect(off.status, BillingOutcomeStatus.storeUnavailable);
      expect(off.isProblem, isTrue);

      store
        ..available = true
        ..offline = true;
      final offline = await service.restore(gate: gate);
      expect(offline.status, BillingOutcomeStatus.storeUnavailable);
      expect(service.effectiveTier(), SubscriptionTier.free);
    });

    test('restore brings a plan back on a new device', () async {
      store = FakeStoreBillingAdapter(
        clock: () => now,
        restorable: [
          StoreTransaction(
            productId: _proAnnual,
            state: StoreTransactionState.purchased,
            purchasedAt: now.subtract(const Duration(days: 20)),
            expiresAt: now.add(const Duration(days: 345)),
          ),
        ],
      );
      service = buildService();
      expect(service.hasFamilyPro(), isFalse);

      final outcome = await service.restore(gate: gate);
      expect(outcome.status, BillingOutcomeStatus.restored);
      expect(outcome.message, contains('Family Pro'));
      expect(service.hasFamilyPro(), isTrue);

      // The restored plan survives an app restart with the store offline.
      await service.dispose();
      store.offline = true;
      service = buildService();
      await service.refresh();
      expect(service.hasFamilyPro(), isTrue);
    });

    test('restore with nothing to restore says so and stays free', () async {
      final outcome = await service.restore(gate: gate);
      expect(outcome.status, BillingOutcomeStatus.nothingToRestore);
      expect(outcome.isProblem, isFalse);
      expect(service.effectiveTier(), SubscriptionTier.free);
    });

    test('a plan that ended is not restored', () async {
      store = FakeStoreBillingAdapter(
        clock: () => now,
        restorable: [
          StoreTransaction(
            productId: _coreMonthly,
            state: StoreTransactionState.purchased,
            purchasedAt: now.subtract(const Duration(days: 60)),
            expiresAt: now.subtract(const Duration(days: 30)),
          ),
        ],
      );
      service = buildService();
      final outcome = await service.restore(gate: gate);
      expect(outcome.status, BillingOutcomeStatus.nothingToRestore);
      expect(service.hasCore(), isFalse);
    });

    test('a refund takes the plan away at the next check', () async {
      await service.purchase(_pkg(_proMonthly), gate: gate);
      expect(service.hasFamilyPro(), isTrue);

      store.revoke(_proMonthly);
      await service.refresh();
      expect(service.effectiveTier(), SubscriptionTier.free);
      expect(service.status(), EntitlementStatus.free);
    });

    test('a plan that ran out ends at once when the device is known to be online',
        () async {
      service = buildService(isOnline: () async => true);
      await service.purchase(_pkg(_coreMonthly), gate: gate);
      now = now.add(const Duration(days: 29));
      await service.refresh();
      expect(service.hasCore(), isTrue);

      // Two days past the paid month, still inside what would be the grace
      // window, but the store was reachable and reports no plan.
      now = now.add(const Duration(days: 3));
      await service.refresh();
      expect(service.effectiveTier(), SubscriptionTier.free);
      expect(service.status(), EntitlementStatus.free);
    });

    test('a plan that ran out keeps its grace when the store cannot be sure',
        () async {
      await service.purchase(_pkg(_coreMonthly), gate: gate);
      now = now.add(const Duration(days: 29));
      await service.refresh();

      // Past the paid month; the store's own cache no longer lists the plan.
      now = now.add(const Duration(days: 3));
      await service.refresh();
      expect(service.status(), EntitlementStatus.offlineGrace);
      expect(service.hasCore(), isTrue);

      now = now.add(const Duration(days: 7));
      await service.refresh();
      expect(service.hasCore(), isFalse);
    });

    test('a store that gives no end date is trusted for a short lease, then grace',
        () async {
      store = FakeStoreBillingAdapter(
        clock: () => now,
        owned: [
          StoreTransaction(
            productId: _proMonthly,
            state: StoreTransactionState.purchased,
            purchasedAt: now,
          ),
        ],
      );
      service = buildService();
      await service.refresh();
      expect(service.status(), EntitlementStatus.active);
      expect(service.snapshot.expiresAt, now.add(const Duration(days: 1)));

      store.offline = true;
      now = now.add(const Duration(days: 3));
      expect(service.status(), EntitlementStatus.offlineGrace);
      now = now.add(const Duration(days: 5));
      expect(service.status(), EntitlementStatus.expired);
    });

    test('unknown products and pending purchases never unlock a plan',
        () async {
      store = FakeStoreBillingAdapter(
        clock: () => now,
        owned: [
          StoreTransaction(
            productId: 'someone_elses_product',
            state: StoreTransactionState.purchased,
            purchasedAt: now,
          ),
          StoreTransaction(
            productId: _proAnnual,
            state: StoreTransactionState.pending,
            purchasedAt: now,
          ),
        ],
      );
      service = buildService();
      await service.refresh();
      expect(service.effectiveTier(), SubscriptionTier.free);
      expect(service.hasPendingPurchase(), isTrue);
    });

    test('trial and pending details survive the cache file', () {
      final snap = EntitlementSnapshot(
        tier: SubscriptionTier.core,
        productId: _coreMonthly,
        expiresAt: now.add(const Duration(days: 7)),
        trialEndsAt: now.add(const Duration(days: 7)),
        lastVerifiedAt: now,
        pendingProductId: _proAnnual,
        pendingSince: now,
      );
      final back = EntitlementSnapshot.fromJson(snap.toJson());
      expect(back.tier, SubscriptionTier.core);
      expect(back.trialEndsAt, snap.trialEndsAt);
      expect(back.pendingProductId, _proAnnual);
      expect(back.statusAt(now), EntitlementStatus.trial);
      expect(back.hasPendingPurchaseAt(now), isTrue);

      // A cache written before trials existed still loads.
      final old = EntitlementSnapshot.fromJson({
        'tier': 'familyPro',
        'lastVerifiedAt': now.toIso8601String(),
      });
      expect(old.trialEndsAt, isNull);
      expect(old.hasPendingPurchaseAt(now), isFalse);
      expect(old.statusAt(now), EntitlementStatus.active);
    });

    test('where there is no store, everything is refused', () async {
      service = EntitlementService(
        provider: StoreBillingProvider(
          adapter: const UnavailableStoreBillingAdapter(),
          clock: () => now,
        ),
        stateDir: tempDir,
        clock: () => now,
      );
      expect((await service.fetchOfferings()).any((o) => o.available), isFalse);
      expect(
        (await service.purchase(_pkg(_coreMonthly), gate: gate)).status,
        BillingOutcomeStatus.storeUnavailable,
      );
      expect(
        (await service.restore(gate: gate)).status,
        BillingOutcomeStatus.storeUnavailable,
      );
      expect(service.effectiveTier(), SubscriptionTier.free);
    });

    test('the provider-level mock can script a cancelled purchase too',
        () async {
      final mock = MockBillingProvider()
        ..nextPurchaseError =
            const BillingException(BillingErrorKind.cancelled);
      service = EntitlementService(provider: mock, stateDir: tempDir);
      final cancelled = await service.purchase(_pkg(_coreMonthly), gate: gate);
      expect(cancelled.status, BillingOutcomeStatus.cancelled);

      mock.simulateOffline = true;
      final offline = await service.purchase(_pkg(_coreMonthly), gate: gate);
      expect(offline.status, BillingOutcomeStatus.storeUnavailable);
    });

    group('Parent Gate in front of the store', () {
      test('buy, restore and manage are refused without clearance, and the store is never reached',
          () async {
        final closed = ParentGateSession();

        final buy = await service.purchase(_pkg(_proAnnual), gate: closed);
        final restore = await service.restore(gate: closed);
        final manage = await service.manageSubscription(gate: closed);

        expect(buy.status, BillingOutcomeStatus.gateRequired);
        expect(restore.status, BillingOutcomeStatus.gateRequired);
        expect(manage.status, BillingOutcomeStatus.gateRequired);
        expect(buy.isProblem, isTrue);
        expect(buy.message, contains('grown-up'));
        expect(_moneyCalls(store), isEmpty);
        expect(service.effectiveTier(), SubscriptionTier.free);
      });

      test('time alone never ends clearance; closing the Parent Zone does',
          () async {
        // Long after the Parent Zone opened, with it still open.
        now = now.add(const Duration(hours: 3));
        expect(
          (await service.manageSubscription(gate: gate)).status,
          isNot(BillingOutcomeStatus.gateRequired),
        );
        store.calls.clear();

        // The Kids Zone opened: clearance was taken back.
        gate.revoke();
        expect(
          (await service.restore(gate: gate)).status,
          BillingOutcomeStatus.gateRequired,
        );
        expect(_moneyCalls(store), isEmpty);

        gate.grant();
        expect(
          (await service.purchase(_pkg(_coreMonthly), gate: gate)).status,
          BillingOutcomeStatus.purchased,
        );
      });

      test('manage opens the store sheet when there is one, else gives written steps and no link',
          () async {
        store.hasManageSheet = true;
        final opened = await service.manageSubscription(gate: gate);
        expect(opened.status, BillingOutcomeStatus.manageOpened);
        expect(store.manageSheetsShown, 1);

        store.hasManageSheet = false;
        final steps = await service.manageSubscription(gate: gate);
        expect(steps.status, BillingOutcomeStatus.manageInstructions);
        expect(steps.message, contains('subscriptions'));
        expect(steps.message, isNot(contains('http')));
        expect(store.manageSheetsShown, 1);
      });
    });
  });

  group('Paywall and Parent Zone behind the Parent Gate', () {
    Future<Directory> tempDirFor(WidgetTester tester) async {
      final dir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('yts_paywall_gate_'),
      );
      addTearDown(() async {
        try {
          if (await dir!.exists()) await dir.delete(recursive: true);
        } catch (_) {}
      });
      return dir!;
    }

    void bigScreen(WidgetTester tester) {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
    }

    /// Lets real file writes finish between frames.
    Future<void> settle(WidgetTester tester, bool Function() done) async {
      for (var i = 0; i < 60 && !done(); i++) {
        await tester.pump(const Duration(milliseconds: 30));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      await tester.pump();
    }

    Future<EntitlementService> serviceFor(
      WidgetTester tester,
      FakeStoreBillingAdapter store,
    ) async {
      final dir = await tempDirFor(tester);
      // The screen reads the wall clock, so the store does too.
      final service = EntitlementService(
        provider: StoreBillingProvider(adapter: store),
        stateDir: dir,
      );
      await tester.runAsync(service.initialize);
      addTearDown(service.dispose);
      return service;
    }

    String statusText(WidgetTester tester) => tester
        .widget<Text>(find.byKey(const ValueKey('paywall-status-text')))
        .data!;

    testWidgets('a child who cannot pass the gate cannot buy, restore or manage',
        (tester) async {
      bigScreen(tester);
      final realNow = DateTime.now();
      final store = FakeStoreBillingAdapter(
        owned: [
          StoreTransaction(
            productId: _coreAnnual,
            state: StoreTransactionState.purchased,
            purchasedAt: realNow,
            expiresAt: realNow.add(const Duration(days: 300)),
          ),
        ],
      );
      final service = await serviceFor(tester, store);
      await tester.runAsync(service.refresh);

      var prompts = 0;
      EntitlementSnapshot? updated;
      await tester.pumpWidget(
        MaterialApp(
          home: PaywallScreen(
            entitlementService: service,
            parentGateGuard: ParentGateGuard(
              session: ParentGateSession(),
              prompt: (_) async {
                prompts++;
                return false;
              },
            ),
            onEntitlementUpdated: (s) => updated = s,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Active Plan: Core'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('paywall-buy-pro-btn')));
      await tester.pumpAndSettle();
      expect(prompts, 1);
      expect(statusText(tester), contains('grown-up'));

      await tester.tap(find.byKey(const ValueKey('paywall-restore-btn')));
      await tester.pumpAndSettle();
      expect(prompts, 2);

      await tester.tap(find.byKey(const ValueKey('paywall-manage-btn')));
      await tester.pumpAndSettle();
      expect(prompts, 3);

      expect(_moneyCalls(store), isEmpty);
      expect(updated, isNull);
      expect(service.effectiveTier(), SubscriptionTier.core);
    });

    testWidgets('the real Parent Gate: backing out blocks the purchase, the right answer lets it through',
        (tester) async {
      bigScreen(tester);
      final store = FakeStoreBillingAdapter();
      final service = await serviceFor(tester, store);
      final voicePlayer = VoicePlayer();
      addTearDown(voicePlayer.dispose);

      EntitlementSnapshot? updated;
      await tester.pumpWidget(
        MaterialApp(
          home: PaywallScreen(
            entitlementService: service,
            parentGateGuard: ParentGateGuard(
              session: ParentGateSession(),
              prompt: (context) => ParentGateScreen.show(
                context,
                voicePlayer: voicePlayer,
                challenge: const ParentGateChallenge(
                  left: 12,
                  right: 11,
                  operation: ParentGateOp.multiply,
                ),
              ),
            ),
            onEntitlementUpdated: (s) => updated = s,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Child taps Buy, meets the gate, and backs out.
      await tester.tap(find.byKey(const ValueKey('paywall-buy-pro-btn')));
      await tester.pumpAndSettle();
      expect(find.text('Ask a grown-up!'), findsOneWidget);
      expect(_moneyCalls(store), isEmpty);
      await tester.tap(find.text('Back to Play'));
      await tester.pumpAndSettle();
      expect(find.text('Ask a grown-up!'), findsNothing);
      expect(statusText(tester), contains('grown-up'));
      expect(_moneyCalls(store), isEmpty);

      // A wrong answer keeps the gate shut.
      await tester.tap(find.byKey(const ValueKey('paywall-buy-pro-btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('parent-gate-answer-input')),
        '99',
      );
      await tester.tap(find.byKey(const ValueKey('parent-gate-submit-btn')));
      await tester.pumpAndSettle();
      expect(find.text('Ask a grown-up!'), findsOneWidget);
      expect(_moneyCalls(store), isEmpty);
      await tester.tap(find.text('Back to Play'));
      await tester.pumpAndSettle();

      // A grown-up solves it: the purchase goes through.
      await tester.tap(find.byKey(const ValueKey('paywall-buy-pro-btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('parent-gate-answer-input')),
        '132',
      );
      await tester.tap(find.byKey(const ValueKey('parent-gate-submit-btn')));
      await settle(tester, () => updated != null);
      await tester.pumpAndSettle();

      expect(_moneyCalls(store), ['purchase:$_proAnnual']);
      expect(updated!.tier, SubscriptionTier.familyPro);
      expect(find.textContaining('Active Plan: Family Pro'), findsOneWidget);
    });

    testWidgets('cancelled, pending and trial purchases each show their own plain message',
        (tester) async {
      bigScreen(tester);
      final store = FakeStoreBillingAdapter(
        freeTrialDays: const {_coreAnnual: 7},
      );
      final service = await serviceFor(tester, store);
      final guard = ParentGateGuard(
        session: ParentGateSession()..grant(),
        prompt: (_) async => false,
      );

      var updates = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: PaywallScreen(
            entitlementService: service,
            parentGateGuard: guard,
            onEntitlementUpdated: (_) => updates++,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('7-day free trial'), findsOneWidget);

      // Cancelled.
      store.nextPurchase = FakePurchaseBehavior.cancel;
      await tester.tap(find.byKey(const ValueKey('paywall-buy-pro-btn')));
      await settle(tester, () => updates == 1);
      expect(statusText(tester), contains('cancelled'));
      expect(find.textContaining('Active Plan'), findsNothing);

      // Pending.
      store.nextPurchase = FakePurchaseBehavior.pending;
      await tester.tap(find.byKey(const ValueKey('paywall-buy-pro-btn')));
      await settle(tester, () => updates == 2);
      expect(statusText(tester), contains('waiting'));
      expect(find.byKey(const ValueKey('paywall-pending-card')), findsOneWidget);
      expect(find.textContaining('Active Plan'), findsNothing);
      expect(service.hasFamilyPro(), isFalse);

      // Failed.
      store.nextPurchase = FakePurchaseBehavior.fail;
      await tester.tap(find.byKey(const ValueKey('paywall-buy-core-btn')));
      await settle(tester, () => updates == 3);
      expect(statusText(tester), contains('did not go through'));
      expect(statusText(tester), isNot(contains('fake_failure')));

      // Trial.
      store.nextPurchase = FakePurchaseBehavior.succeed;
      await tester.tap(find.byKey(const ValueKey('paywall-buy-core-btn')));
      await settle(tester, () => updates == 4);
      expect(statusText(tester), contains('free trial'));
      expect(
        find.textContaining('Active Plan: Core (free trial)'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('paywall-pending-card')), findsNothing);

      // Manage gives written steps, never a link.
      await tester.tap(find.byKey(const ValueKey('paywall-manage-btn')));
      await settle(tester, () => updates == 5);
      expect(statusText(tester), contains('subscriptions'));
      expect(statusText(tester), isNot(contains('http')));
    });

    testWidgets('with the store unreachable the paywall sells nothing',
        (tester) async {
      bigScreen(tester);
      final store = FakeStoreBillingAdapter(offline: true);
      final service = await serviceFor(tester, store);

      await tester.pumpWidget(
        MaterialApp(
          home: PaywallScreen(
            entitlementService: service,
            parentGateGuard: ParentGateGuard(
              session: ParentGateSession()..grant(),
              prompt: (_) async => true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('paywall-store-unavailable')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('paywall-buy-pro-btn')));
      await tester.tap(find.byKey(const ValueKey('paywall-buy-core-btn')));
      await tester.pumpAndSettle();
      expect(_moneyCalls(store), isEmpty);
    });

    testWidgets('inside the Parent Zone, plans and Restore open with no second gate',
        (tester) async {
      bigScreen(tester);
      final store = FakeStoreBillingAdapter();
      final service = await serviceFor(tester, store);
      final dir = await tempDirFor(tester);

      var prompts = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: ParentZoneScreen(
            initialSettings: const AppSettings(
              onboardingCompleted: true,
              deviceStartZone: DeviceStartZone.parentZone,
            ),
            stateStore: AppStateStore(directory: dir),
            suggestionService: SuggestionService(queueDir: dir),
            onSettingsChanged: (_) {},
            isDeviceHome: true,
            entitlementService: service,
            // Cleared, as the app keeps it for as long as the Parent Zone
            // is open.
            parentGateGuard: ParentGateGuard(
              session: ParentGateSession()..grant(),
              prompt: (_) async {
                prompts++;
                return false;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Controls'));
      await tester.pumpAndSettle();
      final controlsScroll = find.descendant(
        of: find.byType(ContentControlsTab),
        matching: find.byType(Scrollable),
      );
      final restoreTile =
          find.byKey(const ValueKey('about-restore-purchases-tile'));
      final planTile = find.byKey(const ValueKey('about-manage-plan-tile'));
      await tester.scrollUntilVisible(
        restoreTile,
        300,
        scrollable: controlsScroll,
      );
      await tester.tap(restoreTile);
      await settle(tester, () => store.calls.contains('restore'));
      await tester.pumpAndSettle();
      expect(prompts, 0);

      await tester.scrollUntilVisible(
        planTile,
        -200,
        scrollable: controlsScroll,
      );
      await tester.tap(planTile);
      await tester.pumpAndSettle();
      expect(find.byType(PaywallScreen), findsOneWidget);
      expect(prompts, 0);
    });

    testWidgets('reached with the Parent Zone not open (no clearance): the Parent Gate comes first, and a failed gate reaches no store',
        (tester) async {
      bigScreen(tester);
      final store = FakeStoreBillingAdapter();
      final service = await serviceFor(tester, store);
      final dir = await tempDirFor(tester);

      var prompts = 0;
      var allow = false;
      await tester.pumpWidget(
        MaterialApp(
          home: ParentZoneScreen(
            initialSettings: const AppSettings(
              onboardingCompleted: true,
              deviceStartZone: DeviceStartZone.parentZone,
            ),
            stateStore: AppStateStore(directory: dir),
            suggestionService: SuggestionService(queueDir: dir),
            onSettingsChanged: (_) {},
            isDeviceHome: true,
            entitlementService: service,
            parentGateGuard: ParentGateGuard(
              session: ParentGateSession(),
              prompt: (_) async {
                prompts++;
                return allow;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Controls'));
      await tester.pumpAndSettle();
      final controlsScroll = find.descendant(
        of: find.byType(ContentControlsTab),
        matching: find.byType(Scrollable),
      );
      final planTile = find.byKey(const ValueKey('about-manage-plan-tile'));
      final restoreTile =
          find.byKey(const ValueKey('about-restore-purchases-tile'));
      await tester.scrollUntilVisible(
        planTile,
        300,
        scrollable: controlsScroll,
      );
      expect(planTile, findsOneWidget);

      // Gate not passed: no paywall, no restore.
      await tester.tap(planTile);
      await tester.pumpAndSettle();
      expect(prompts, 1);
      expect(find.byType(PaywallScreen), findsNothing);

      await tester.scrollUntilVisible(
        restoreTile,
        200,
        scrollable: controlsScroll,
      );
      await tester.tap(restoreTile);
      await tester.pumpAndSettle();
      expect(prompts, 2);
      expect(_moneyCalls(store), isEmpty);

      // Gate passed: the paywall opens.
      allow = true;
      await tester.scrollUntilVisible(
        planTile,
        -200,
        scrollable: controlsScroll,
      );
      await tester.tap(planTile);
      await tester.pumpAndSettle();
      expect(prompts, 3);
      expect(find.byType(PaywallScreen), findsOneWidget);
    });

    testWidgets('without a gate guard the plan entry is not offered and Restore does nothing',
        (tester) async {
      bigScreen(tester);
      final store = FakeStoreBillingAdapter();
      final service = await serviceFor(tester, store);
      final dir = await tempDirFor(tester);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ContentControlsTab(
              settings: const AppSettings(),
              stateStore: AppStateStore(directory: dir),
              onSettingsChanged: (_) {},
              entitlementService: service,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final restoreTile =
          find.byKey(const ValueKey('about-restore-purchases-tile'));
      await tester.scrollUntilVisible(
        restoreTile,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const ValueKey('about-manage-plan-tile')), findsNothing);
      await tester.tap(restoreTile);
      await tester.pumpAndSettle();
      expect(_moneyCalls(store), isEmpty);
      expect(find.byType(PaywallScreen), findsNothing);
    });
  });
}
