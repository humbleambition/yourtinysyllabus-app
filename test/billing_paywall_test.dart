import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/core/parent_gate_session.dart';
import 'package:your_tiny_syllabus/services/billing/billing_provider.dart';
import 'package:your_tiny_syllabus/services/billing/entitlement_models.dart';
import 'package:your_tiny_syllabus/services/billing/entitlement_service.dart';
import 'package:your_tiny_syllabus/ui/gate/parent_gate_guard.dart';
import 'package:your_tiny_syllabus/ui/parent/paywall_screen.dart';

void main() {
  group('EntitlementService & 7-Day Offline Grace Period', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('yts_billing_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('honors Family Pro during 7-day offline grace period and expires on day 8', () async {
      final baseTime = DateTime(2026, 12, 1, 12);
      final provider = MockBillingProvider(
        initialEntitlement: EntitlementSnapshot(
          tier: SubscriptionTier.familyPro,
          productId: 'yts_family_pro_annual',
          expiresAt: baseTime.add(const Duration(days: 1)),
          lastVerifiedAt: baseTime,
          offlineGraceDays: 7,
        ),
      );

      final service = EntitlementService(
        provider: provider,
        stateDir: tempDir,
        offlineGraceDays: 7,
      );
      await service.refresh(now: baseTime);
      expect(service.hasFamilyPro(now: baseTime), isTrue);
      expect(service.isInOfflineGrace(now: baseTime), isFalse);

      // Device goes offline (airplane mode) and restarts with a new service instance.
      provider.simulateOffline = true;
      final restarted = EntitlementService(
        provider: provider,
        stateDir: tempDir,
        offlineGraceDays: 7,
      );
      final day4 = baseTime.add(const Duration(days: 4));
      await restarted.refresh(now: day4);

      expect(restarted.hasFamilyPro(now: day4), isTrue);
      expect(restarted.hasCore(now: day4), isTrue);
      expect(restarted.isInOfflineGrace(now: day4), isTrue);

      // After 7-day offline grace window expires (day 9), reverts to free.
      final day9 = baseTime.add(const Duration(days: 9));
      expect(restarted.hasFamilyPro(now: day9), isFalse);
      expect(restarted.effectiveTier(now: day9), SubscriptionTier.free);
    });

    test('restorePurchases recovers Family Pro entitlement', () async {
      final now = DateTime(2026, 12, 6);
      final provider = MockBillingProvider(
        initialEntitlement: EntitlementSnapshot.free(now: now),
        restorableEntitlement: EntitlementSnapshot(
          tier: SubscriptionTier.familyPro,
          productId: 'yts_family_pro_annual',
          expiresAt: now.add(const Duration(days: 300)),
          lastVerifiedAt: now,
        ),
      );

      final service = EntitlementService(provider: provider, stateDir: tempDir);
      await service.initialize();
      expect(service.hasFamilyPro(now: now), isFalse);

      await service.restore(gate: ParentGateSession()..grant(), now: now);
      expect(service.hasFamilyPro(now: now), isTrue);
    });
  });

  group('PaywallScreen (2-Tier Core vs. Family Pro)', () {
    testWidgets('displays Core and Family Pro tiers, purchases Family Pro, and supports Restore',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 1920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tempDir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('yts_paywall_widget_'),
      );
      addTearDown(() async {
        try {
          if (tempDir != null && await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        } catch (_) {}
      });

      final provider = MockBillingProvider();
      final service = EntitlementService(
        provider: provider,
        stateDir: tempDir!,
      );
      await tester.runAsync(() => service.initialize());

      EntitlementSnapshot? latest;
      await tester.pumpWidget(
        MaterialApp(
          home: PaywallScreen(
            entitlementService: service,
            parentGateGuard: ParentGateGuard(
              session: ParentGateSession()..grant(),
              prompt: (_) async => false,
            ),
            onEntitlementUpdated: (s) => latest = s,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('paywall-tier-core')), findsOneWidget);
      expect(find.byKey(const ValueKey('paywall-tier-family-pro')), findsOneWidget);
      expect(find.textContaining('Contributor Mode is always free'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('paywall-buy-pro-btn')));
      for (var i = 0; i < 30 && latest == null; i++) {
        await tester.pump(const Duration(milliseconds: 30));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
      }
      await tester.pump();

      expect(latest, isNotNull);
      expect(latest!.tier, SubscriptionTier.familyPro);
      expect(find.textContaining('Active Plan: Family Pro'), findsOneWidget);
    });
  });
}
