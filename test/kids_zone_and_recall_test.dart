import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/app.dart';
import 'package:your_tiny_syllabus/core/parent_gate_session.dart';
import 'package:your_tiny_syllabus/core/wake_lock_controller.dart';
import 'package:your_tiny_syllabus/engine/presentation_engine.dart';
import 'package:your_tiny_syllabus/models/app_settings.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/models/learning_card.dart';
import 'package:your_tiny_syllabus/models/parent_studio_card.dart';
import 'package:your_tiny_syllabus/player/card_feed_view.dart';
import 'package:your_tiny_syllabus/services/billing/billing_provider.dart';
import 'package:your_tiny_syllabus/services/billing/fake_store_billing_adapter.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_models.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_provider.dart';
import 'package:your_tiny_syllabus/services/family_cloud/in_memory_family_cloud_provider.dart';
import 'package:your_tiny_syllabus/services/library_packs/card_recalls.dart';
import 'package:your_tiny_syllabus/services/library_packs/device_wifi_checker.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_client.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_manager.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_models.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_source.dart';
import 'package:your_tiny_syllabus/services/library_packs/pack_checks.dart';
import 'package:your_tiny_syllabus/services/suggestion_service.dart';
import 'package:your_tiny_syllabus/storage/app_state_store.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';
import 'package:your_tiny_syllabus/storage/parent_studio_repository.dart';
import 'package:your_tiny_syllabus/studio/studio_media_services.dart';
import 'package:your_tiny_syllabus/ui/gate/parent_gate_guard.dart';
import 'package:your_tiny_syllabus/ui/parent/content_controls_tab.dart';
import 'package:your_tiny_syllabus/ui/parent/family_cloud_screen.dart';
import 'package:your_tiny_syllabus/ui/parent/parent_zone_screen.dart';
import 'package:your_tiny_syllabus/ui/parent/paywall_screen.dart';
import 'package:your_tiny_syllabus/ui/shell/topic_picker_view.dart';
import 'package:your_tiny_syllabus/ui/studio/join_contributor_screen.dart';

class _NoWakeLock implements WakeLockAdapter {
  @override
  Future<void> enable() async {}
  @override
  Future<void> disable() async {}
}

class _Wifi implements NetworkConnectivityChecker {
  @override
  Future<bool> isOnWifi() async => true;
}

/// Fake pack host keyed by the full address.
class _Hosts implements LibraryPackHttpClient {
  final files = <String, Object>{};
  final requests = <String>[];

  @override
  Future<PackHttpResponse> getJson(Uri uri, {String? ifNoneMatch}) async {
    requests.add('$uri');
    final body = files['$uri'];
    if (body == null) throw HttpException('404', uri: uri);
    return PackHttpResponse(
      statusCode: 200,
      body: body is String ? body : jsonEncode(body),
    );
  }

  @override
  Future<Uint8List> getBytes(Uri uri) async {
    requests.add('$uri');
    final body = files['$uri'];
    if (body == null) throw HttpException('404', uri: uri);
    return body as Uint8List;
  }
}

class _FakeShare implements StudioCardShareService {
  String? sharedCardId;

  @override
  Future<void> shareYtsCard({
    required String cardId,
    required String title,
    required Uint8List zipBytes,
  }) async {
    sharedCardId = cardId;
  }
}

Uint8List _zip(Map<String, Object?> files) {
  final archive = Archive();
  for (final e in {'index.html': '<html></html>', ...files}.entries) {
    final v = e.value;
    final data = utf8.encode(v is String ? v : jsonEncode(v));
    archive.addFile(ArchiveFile(e.key, data.length, data));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Map<String, dynamic> _card(String id, [Map<String, dynamic> extra = const {}]) =>
    {
      'id': id,
      'state': 'library',
      'title': 'Title of $id',
      'topic': 'animals',
      'languages': ['en'],
      'age_set': [3, 4, 5],
      'estimated_seconds': 60,
      'bundle_path': 'p1/cards/$id.zip',
      ...extra,
    };

Map<String, dynamic> _recall(String id, [Map<String, dynamic> extra = const {}]) =>
    {
      'card_id': id,
      'reason': 'safety',
      'note': 'A small part is shown going in the mouth.',
      'recalled_at': '2026-12-23',
      ...extra,
    };

const _vps = 'https://packs.example.com/packs';

/// Lets real file work and frames both move on until [done].
Future<void> _settle(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(done(), isTrue, reason: 'timed out');
}

Future<Directory> _tempDir(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 1920);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final dir =
      (await tester.runAsync(() => Directory.systemTemp.createTemp('yts_kz_')))!;
  addTearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });
  return dir;
}

void main() {
  group('Device start zone (settings)', () {
    test('a new or unreadable setting opens in the Kids Zone; the old Parent Device Mode switch carries over',
        () {
      expect(const AppSettings().deviceStartZone, DeviceStartZone.kidsZone);
      expect(const AppSettings().showsParentZoneHome, isFalse);
      expect(AppSettings.fromJson(const {}).deviceStartZone,
          DeviceStartZone.kidsZone);
      for (final odd in ['parent', 'PARENTZONE', 7, true]) {
        expect(AppSettings.fromJson({'deviceStartZone': odd}).deviceStartZone,
            DeviceStartZone.kidsZone,
            reason: '$odd');
      }
      final migrated = AppSettings.fromJson(const {'parentDeviceMode': true});
      expect(migrated.deviceStartZone, DeviceStartZone.parentZone);
      expect(migrated.showsParentZoneHome, isTrue);
      expect(migrated.toJson().containsKey('parentDeviceMode'), isFalse);
      // A saved zone wins over the old switch.
      expect(
          AppSettings.fromJson(const {
            'deviceStartZone': 'kidsZone',
            'parentDeviceMode': true,
          }).deviceStartZone,
          DeviceStartZone.kidsZone);
    });

    test('an open Kids Zone is saved, and anything but a plain "false" keeps it open',
        () {
      const open = AppSettings(
        deviceStartZone: DeviceStartZone.parentZone,
        kidsZoneOpen: true,
      );
      expect(open.showsParentZoneHome, isFalse);
      final back = AppSettings.fromJson(open.toJson());
      expect(back.kidsZoneOpen, isTrue);
      expect(back.showsParentZoneHome, isFalse);
      for (final odd in ['no', 0, 'false']) {
        expect(
            AppSettings.fromJson({
              'deviceStartZone': 'parentZone',
              'kidsZoneOpen': odd,
            }).showsParentZoneHome,
            isFalse,
            reason: '$odd');
      }
    });

    test('a backup never brings another device\'s zone with it', () {
      const kidTablet = AppSettings(onboardingCompleted: true);
      const fromParentPhone = AppSettings(
        onboardingCompleted: true,
        deviceStartZone: DeviceStartZone.parentZone,
        parentStudioCapMb: 500,
      );
      final restored = fromParentPhone.keepingDeviceZoneOf(kidTablet);
      expect(restored.deviceStartZone, DeviceStartZone.kidsZone);
      expect(restored.parentStudioCapMb, 500);
    });
  });

  group('Kids Zone switch and the Parent Gate (A-GATE-1)', () {
    final kidA = KidProfile(
      id: 'a',
      name: 'Ada',
      avatar: '🦊',
      birthday: DateTime(2022, 6, 1),
    );
    final kidB = KidProfile(
      id: 'b',
      name: 'Ben',
      avatar: '🐼',
      birthday: DateTime(2021, 3, 1),
    );

    Future<void> pumpApp(
      WidgetTester tester,
      Directory dir, {
      AppSettings? seed,
      String? deepLink,
      FakeStoreBillingAdapter? billing,
    }) async {
      final store = AppStateStore(directory: dir);
      if (seed != null) {
        await tester.runAsync(() => store.save(seed));
      }
      await tester.pumpWidget(YourTinySyllabusApp(
        key: UniqueKey(),
        stateStore: store,
        wakeLockController: SmartWakeLockController(adapter: _NoWakeLock()),
        offlineStorageManager:
            OfflineStorageManager(rootDir: Directory('${dir.path}/b')),
        billingProvider: StoreBillingProvider(
            adapter: billing ?? FakeStoreBillingAdapter()),
        familyCloudProviderFactory: (_) => InMemoryFamilyCloudProvider(),
        connectivityChecker: _Wifi(),
        initialDeepLink: deepLink,
      ));
      await _settle(tester,
          () => find.byType(CircularProgressIndicator).evaluate().isEmpty);
    }

    AppSettings settings(DeviceStartZone zone, {bool twoKids = true}) =>
        AppSettings(
          onboardingCompleted: true,
          deviceStartZone: zone,
          // The topic picker is a kid screen that needs no web view.
          startOnMode: StartOnMode.topicPicker,
          libraryPackMode: LibraryPackMode.bundled,
          profiles: [kidA, if (twoKids) kidB],
          activeProfileId: 'a',
        );

    Future<void> closeApp(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(minutes: 5));
    }

    /// The settings file, once it holds what [ok] waits for.
    Future<AppSettings> saved(
      WidgetTester tester,
      Directory dir,
      bool Function(AppSettings s) ok,
    ) async {
      final store = AppStateStore(directory: dir);
      late AppSettings last;
      for (var i = 0; i < 100; i++) {
        last = (await tester.runAsync(store.load))!;
        if (last.onboardingCompleted && ok(last)) return last;
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      fail('settings were never saved as expected');
    }

    Future<void> holdCorner(WidgetTester tester) async {
      final hold = await tester.startGesture(const Offset(1060, 20));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 3050));
      await hold.up();
      await _settle(
          tester, () => find.text('Ask a grown-up!').evaluate().isNotEmpty);
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> gateShown(WidgetTester tester) async {
      await _settle(
          tester, () => find.text('Ask a grown-up!').evaluate().isNotEmpty);
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> dismissGate(WidgetTester tester) async {
      await tester.tap(find.text('Back to Play'));
      await _settle(
          tester, () => find.text('Ask a grown-up!').evaluate().isEmpty);
    }

    Future<void> answerGate(WidgetTester tester) async {
      final prompt = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? '')
          .firstWhere((t) => t.endsWith('= ?'));
      final m = RegExp(r'(\d+) (.) (\d+)').firstMatch(prompt)!;
      final a = int.parse(m[1]!), b = int.parse(m[3]!);
      await tester.enterText(
          find.byKey(const ValueKey('parent-gate-answer-input')),
          '${m[2] == '+' ? a + b : a * b}');
      await tester.tap(find.byKey(const ValueKey('parent-gate-submit-btn')));
      await _settle(
          tester, () => find.text('Ask a grown-up!').evaluate().isEmpty);
    }

    bool inKidsZone() =>
        find.byType(TopicPickerView).evaluate().isNotEmpty &&
        find.byType(ParentZoneScreen).evaluate().isEmpty;

    final kidsZoneButton = find.byKey(const ValueKey('parent-zone-kids-zone-btn'));
    final planTile = find.byKey(const ValueKey('about-manage-plan-tile'));
    final restoreTile =
        find.byKey(const ValueKey('about-restore-purchases-tile'));

    /// The app leaves the screen and comes back, as when a grown-up answers a
    /// message or picks a photo.
    Future<void> awayAndBack(WidgetTester tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(milliseconds: 100));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 100));
    }

    /// Plans, then Restore, from the Parent Zone that is showing. Neither may
    /// show the Parent Gate.
    Future<void> plansAndRestoreAskNoGate(
      WidgetTester tester,
      FakeStoreBillingAdapter billing,
    ) async {
      await tester.tap(find.text('Controls'));
      await _settle(
        tester,
        () => find.byType(ContentControlsTab).evaluate().isNotEmpty,
      );
      final controlsScroll = find.descendant(
        of: find.byType(ContentControlsTab),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        planTile,
        350,
        scrollable: controlsScroll,
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(planTile);
      await _settle(
          tester, () => find.byType(PaywallScreen).evaluate().isNotEmpty);
      expect(find.text('Ask a grown-up!'), findsNothing);

      Navigator.of(tester.element(find.byType(PaywallScreen))).pop();
      await _settle(
          tester, () => find.byType(PaywallScreen).evaluate().isEmpty);

      expect(billing.calls, isNot(contains('restore')));
      await tester.scrollUntilVisible(
        restoreTile,
        250,
        scrollable: controlsScroll,
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(restoreTile);
      await _settle(tester, () => billing.calls.contains('restore'));
      expect(find.text('Ask a grown-up!'), findsNothing);
    }

    testWidgets(
        'the start zone picks the first screen, and a Parent Zone start shows no gate: plans and Restore open at once, also after the app was away',
        (tester) async {
      final dir = await _tempDir(tester);
      final billing = FakeStoreBillingAdapter();
      await pumpApp(tester, dir,
          seed: settings(DeviceStartZone.parentZone), billing: billing);
      expect(find.byType(ParentZoneScreen), findsOneWidget);
      expect(find.byType(TopicPickerView), findsNothing);
      expect(find.text('Ask a grown-up!'), findsNothing);

      await awayAndBack(tester);
      expect(find.byType(ParentZoneScreen), findsOneWidget);
      expect(find.text('Ask a grown-up!'), findsNothing);
      await plansAndRestoreAskNoGate(tester, billing);
      await closeApp(tester);

      // The same family, with the device set to open in the Kids Zone.
      final kidDir = await _tempDir(tester);
      await pumpApp(tester, kidDir, seed: settings(DeviceStartZone.kidsZone));
      expect(inKidsZone(), isTrue);
      expect(find.text('Ask a grown-up!'), findsNothing);
      await closeApp(tester);
    });

    testWidgets(
        'a kid device: one gate on the way in, then plans and Restore ask nothing more, also after the app was away; back in the Kids Zone the gate stands again',
        (tester) async {
      final dir = await _tempDir(tester);
      final billing = FakeStoreBillingAdapter();
      await pumpApp(tester, dir,
          seed: settings(DeviceStartZone.kidsZone, twoKids: false),
          billing: billing);
      expect(inKidsZone(), isTrue);
      // The Kids Zone shows cards and topics, and nothing to buy.
      expect(planTile, findsNothing);
      expect(restoreTile, findsNothing);
      expect(find.byType(PaywallScreen), findsNothing);

      await holdCorner(tester);
      await answerGate(tester);
      await _settle(
          tester, () => find.byType(ParentZoneScreen).evaluate().isNotEmpty);
      await tester.pump(const Duration(seconds: 1));

      await awayAndBack(tester);
      expect(find.byType(ParentZoneScreen), findsOneWidget);
      await plansAndRestoreAskNoGate(tester, billing);

      // Back to the Kids Zone: the parent side is closed again, and the only
      // way in is the hold and the gate.
      await tester.tap(kidsZoneButton);
      await _settle(tester, inKidsZone);
      expect(planTile, findsNothing);
      await holdCorner(tester);
      expect(find.byType(ParentZoneScreen), findsNothing);
      await dismissGate(tester);
      expect(inKidsZone(), isTrue);
      await closeApp(tester);
    });

    testWidgets(
        'a Parent Zone device: the switch asks which child, and the only way back is the hold and the gate, also after a restart',
        (tester) async {
      final dir = await _tempDir(tester);
      await pumpApp(tester, dir, seed: settings(DeviceStartZone.parentZone));
      expect(find.byType(ParentZoneScreen), findsOneWidget);
      expect(find.byType(TopicPickerView), findsNothing);
      // One switch, no second way out.
      expect(kidsZoneButton, findsOneWidget);
      expect(find.byTooltip('Back to Kid Feed'), findsNothing);
      expect(find.text('Preview Kid Feed'), findsNothing);

      await tester.tap(kidsZoneButton);
      await _settle(
          tester,
          () => find
              .byKey(const ValueKey('kids-zone-child-picker'))
              .evaluate()
              .isNotEmpty);
      expect(find.text('Ada'), findsOneWidget);
      expect(find.text('Ben'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('kids-zone-child-b')));
      await _settle(tester, inKidsZone);
      var disk = await saved(tester, dir, (s) => s.kidsZoneOpen);
      expect(disk.activeProfileId, 'b');
      expect(disk.deviceStartZone, DeviceStartZone.parentZone);

      // Closing and reopening the app is not a way back to the Parent Zone.
      await closeApp(tester);
      await pumpApp(tester, dir);
      expect(inKidsZone(), isTrue);

      await holdCorner(tester);
      expect(find.byType(ParentZoneScreen), findsNothing);
      await dismissGate(tester);
      expect(inKidsZone(), isTrue);

      await holdCorner(tester);
      await answerGate(tester);
      await _settle(
          tester, () => find.byType(ParentZoneScreen).evaluate().isNotEmpty);
      expect(find.byType(TopicPickerView), findsNothing);
      disk = await saved(tester, dir, (s) => !s.kidsZoneOpen);
      expect(disk.deviceStartZone, DeviceStartZone.parentZone);
      await closeApp(tester);
    });

    testWidgets('one child: the switch goes straight to the Kids Zone',
        (tester) async {
      final dir = await _tempDir(tester);
      await pumpApp(tester, dir,
          seed: settings(DeviceStartZone.parentZone, twoKids: false));
      await tester.tap(kidsZoneButton);
      await _settle(tester, inKidsZone);
      expect(find.byKey(const ValueKey('kids-zone-child-picker')), findsNothing);
      await closeApp(tester);
    });

    testWidgets('a kid device: the same switch closes the Parent Zone with the chosen child',
        (tester) async {
      final dir = await _tempDir(tester);
      await pumpApp(tester, dir, seed: settings(DeviceStartZone.kidsZone));
      expect(inKidsZone(), isTrue);

      await holdCorner(tester);
      await answerGate(tester);
      await _settle(tester, () => kidsZoneButton.evaluate().isNotEmpty);
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(kidsZoneButton);
      await _settle(
          tester,
          () => find
              .byKey(const ValueKey('kids-zone-child-b'))
              .evaluate()
              .isNotEmpty);
      await tester.tap(find.byKey(const ValueKey('kids-zone-child-b')));
      await _settle(tester, inKidsZone);
      final disk = await saved(tester, dir, (s) => s.activeProfileId == 'b');
      expect(disk.kidsZoneOpen, isFalse);
      expect(disk.deviceStartZone, DeviceStartZone.kidsZone);
      await closeApp(tester);
    });

    testWidgets('a Parent Zone device: Family Cloud opens with no Parent Gate',
        (tester) async {
      final dir = await _tempDir(tester);
      await pumpApp(tester, dir, seed: settings(DeviceStartZone.parentZone));
      await tester.tap(find.text('Controls'));
      await _settle(
        tester,
        () => find.byType(ContentControlsTab).evaluate().isNotEmpty,
      );
      final tile = find.byKey(const ValueKey('controls-family-cloud-tile'));
      await tester.scrollUntilVisible(
        tile,
        350,
        scrollable: find.descendant(
          of: find.byType(ContentControlsTab),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.ensureVisible(tile);
      await tester.pump();

      await tester.tap(tile);
      await _settle(
          tester, () => find.byType(FamilyCloudScreen).evaluate().isNotEmpty);
      expect(find.text('Ask a grown-up!'), findsNothing);
      await closeApp(tester);
    });

    testWidgets('a Parent Zone device: an invite link opens with no gate while the Parent Zone is showing',
        (tester) async {
      final dir = await _tempDir(tester);
      await pumpApp(
        tester,
        dir,
        seed: settings(DeviceStartZone.parentZone),
        deepLink: const FamilyInvitePayload(
          endpointUrl: 'https://cloud.example.com/dav/yts/',
          familyName: 'Family',
        ).encode(),
      );
      await _settle(tester,
          () => find.byType(JoinContributorScreen).evaluate().isNotEmpty);
      expect(find.text('Ask a grown-up!'), findsNothing);
      await closeApp(tester);
    });

    testWidgets('a Parent Zone device with the Kids Zone open: an invite link meets the Parent Gate first',
        (tester) async {
      final dir = await _tempDir(tester);
      await pumpApp(
        tester,
        dir,
        seed: settings(DeviceStartZone.parentZone).copyWith(kidsZoneOpen: true),
        deepLink: const FamilyInvitePayload(
          endpointUrl: 'https://cloud.example.com/dav/yts/',
          familyName: 'Family',
        ).encode(),
      );
      await gateShown(tester);
      expect(find.byType(JoinContributorScreen), findsNothing);
      await answerGate(tester);
      await _settle(tester,
          () => find.byType(JoinContributorScreen).evaluate().isNotEmpty);
      await closeApp(tester);
    });

    testWidgets('a Parent Zone device: setting it to open in the Kids Zone needs no gate',
        (tester) async {
      final dir = await _tempDir(tester);
      await pumpApp(tester, dir, seed: settings(DeviceStartZone.parentZone));
      await tester.tap(find.text('Controls'));
      final feedSection =
          find.byKey(const ValueKey('controls-section-feed-parent'));
      await _settle(tester, () => feedSection.evaluate().isNotEmpty);
      await tester.ensureVisible(feedSection);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(feedSection);
      await tester.pumpAndSettle();
      final toKids = find.descendant(
        of: find.byKey(const ValueKey('device-start-zone')),
        matching: find.text('Kids Zone'),
      );
      await _settle(tester, () => toKids.evaluate().isNotEmpty);
      await tester.ensureVisible(toKids);
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(toKids);
      await _settle(tester, inKidsZone);
      expect(find.text('Ask a grown-up!'), findsNothing);
      final disk = await saved(
          tester, dir, (s) => s.deviceStartZone == DeviceStartZone.kidsZone);
      expect(disk.kidsZoneOpen, isFalse);
      await closeApp(tester);
    });

    testWidgets('setting a kid device to open in the Parent Zone: no question inside the Parent Zone, and the Parent Gate first when reached any other way',
        (tester) async {
      final dir = await _tempDir(tester);
      var prompts = 0;
      AppSettings? applied;
      final session = ParentGateSession();
      await tester.pumpWidget(
        MaterialApp(
          home: ParentZoneScreen(
            initialSettings: settings(DeviceStartZone.kidsZone),
            stateStore: AppStateStore(directory: dir),
            suggestionService: SuggestionService(queueDir: dir),
            onSettingsChanged: (s) => applied = s,
            // Not cleared: as if the switch were reached with the Parent
            // Zone not open. The app never does this; the guard still holds.
            parentGateGuard: ParentGateGuard(
              session: session,
              prompt: (_) async {
                prompts++;
                return false; // the gate is not passed
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('Controls'));
      final feedSection =
          find.byKey(const ValueKey('controls-section-feed-parent'));
      await _settle(tester, () => feedSection.evaluate().isNotEmpty);
      await tester.ensureVisible(feedSection);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(feedSection);
      await tester.pumpAndSettle();
      final toParent = find.descendant(
        of: find.byKey(const ValueKey('device-start-zone')),
        matching: find.text('Parent Zone'),
      );
      await _settle(tester, () => toParent.evaluate().isNotEmpty);
      await tester.ensureVisible(toParent);
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(toParent);
      await tester.pumpAndSettle();
      expect(prompts, 1);
      expect(applied, isNull);

      // The Parent Zone is open (the app keeps the session cleared for as
      // long as it shows): the switch works with no question.
      session.grant();
      await tester.tap(toParent);
      await tester.pumpAndSettle();
      expect(prompts, 1);
      expect(applied!.deviceStartZone, DeviceStartZone.parentZone);
    });

    testWidgets('a backup opens with no gate and keeps this device\'s zone',
        (tester) async {
      final dir = await _tempDir(tester);
      final store = AppStateStore(directory: dir);
      await tester.runAsync(
        () => store.saveBackupSnapshot(
          AppSettings(
            onboardingCompleted: true,
            deviceStartZone: DeviceStartZone.parentZone,
            profiles: [kidA, kidB],
          ),
          now: DateTime.utc(2026, 12, 29, 14, 5),
        ),
      );
      var prompts = 0;
      AppSettings? applied;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ContentControlsTab(
              settings: AppSettings(
                onboardingCompleted: true,
                profiles: [kidA],
              ),
              profile: kidA,
              stateStore: store,
              onSettingsChanged: (s) => applied = s,
              // Not cleared, and never asked.
              parentGateGuard: ParentGateGuard(
                session: ParentGateSession(),
                prompt: (_) async {
                  prompts++;
                  return false;
                },
              ),
            ),
          ),
        ),
      );
      final backupTile = find.byKey(const ValueKey('about-backup-tile'));
      await tester.scrollUntilVisible(
        backupTile,
        350,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(backupTile);
      await tester.pumpAndSettle();
      await tester.tap(backupTile);
      await _settle(
        tester,
        () => find.widgetWithText(FilledButton, 'Restore').evaluate().isNotEmpty,
      );
      expect(find.text('Save / Restore Profiles & Settings'), findsWidgets);
      expect(find.byType(TextField), findsNothing);
      expect(prompts, 0);

      final restoreBtn = find.widgetWithText(FilledButton, 'Restore');
      await tester.tap(restoreBtn);
      await tester.pumpAndSettle();
      expect(applied!.profiles.length, 2);
      expect(applied!.deviceStartZone, DeviceStartZone.kidsZone);
    });

    testWidgets('inside the Parent Zone, sharing a card and Family Cloud never ask the gate, even with clearance run out',
        (tester) async {
      final dir = await _tempDir(tester);
      final storage = OfflineStorageManager(rootDir: Directory('${dir.path}/b'));
      final repo = ParentStudioRepository(storage: storage);
      await tester.runAsync(() async {
        await storage.initialize();
        await repo.saveCard(
          manifest: ParentStudioCardManifest(
            id: 'mine',
            type: StudioCardType.photo,
            title: 'mine',
            recipientProfileIds: const ['all'],
            mediaFile: 'media.jpg',
            createdAt: DateTime(2026, 12, 6),
          ),
          mediaBytes: const [1, 2],
        );
      });
      final share = _FakeShare();
      var prompts = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: ParentZoneScreen(
            initialSettings: settings(DeviceStartZone.kidsZone),
            stateStore: AppStateStore(directory: dir),
            suggestionService: SuggestionService(queueDir: dir),
            onSettingsChanged: (_) {},
            studioRepository: repo,
            shareService: share,
            familyCloudProviderFactory: (_) => InMemoryFamilyCloudProvider(),
            parentGateGuard: ParentGateGuard(
              session: ParentGateSession(),
              prompt: (_) async {
                prompts++;
                return false;
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('Studio'));
      await tester.pump();
      final export = find.byTooltip('Export .ytscard');
      await _settle(tester, () => export.evaluate().isNotEmpty);
      await tester.ensureVisible(export);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(export);
      await _settle(tester, () => share.sharedCardId == 'mine');

      await tester.tap(find.text('Controls'));
      await _settle(
        tester,
        () => find.byType(ContentControlsTab).evaluate().isNotEmpty,
      );
      final tile = find.byKey(const ValueKey('controls-family-cloud-tile'));
      await tester.scrollUntilVisible(
        tile,
        350,
        scrollable: find.descendant(
          of: find.byType(ContentControlsTab),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(tile);
      await _settle(
          tester, () => find.byType(FamilyCloudScreen).evaluate().isNotEmpty);
      expect(prompts, 0);
    });
  });

  group('Recall list (A-RECALL-1)', () {
    late Directory tmp;
    late OfflineStorageManager storage;
    late _Hosts hosts;
    late LibraryPackManager manager;
    final now = DateTime(2026, 12, 23);
    final kid = KidProfile(
      id: 'kid',
      name: 'Kid',
      avatar: '🦊',
      birthday: DateTime(2022, 6, 1),
      languageWeights: const {'en': 100},
      enabledTopics: const {'animals'},
    );

    LibraryPackManager newManager(String name) => LibraryPackManager(
          storage: storage,
          httpClient: hosts,
          stateDir: Directory('${tmp.path}/${name}_state'),
          connectivityChecker: _Wifi(),
          source: const LibraryPackSourceConfig(manifestUrl: _vps),
        );

    Future<void> restart([String name = 'b']) async {
      storage = OfflineStorageManager(rootDir: Directory('${tmp.path}/$name'));
      await storage.initialize();
      manager = newManager(name);
    }

    void seed(List<Map<String, dynamic>> cards, {Object? recalls}) {
      hosts.files['$_vps/index.json'] = {
        'schema_version': 1,
        'packs': [
          {'pack_id': 'p1', 'topic': 'animals', 'manifest_path': 'p1/manifest.json'},
        ],
        'recalls': ?recalls,
      };
      hosts.files['$_vps/p1/manifest.json'] = {
        'schema_version': 1,
        'pack_id': 'p1',
        'cards': cards,
      };
      for (final c in cards) {
        hosts.files['$_vps/${c['bundle_path']}'] = _zip({
          'manifest.json': {'id': c['id']},
        });
      }
    }

    Future<PackSyncReport> sync() => manager.syncAndRefillBuffer(
          profile: kid,
          targetDuration: OfflineBankDuration.min15,
          now: now,
        );

    Set<String> banked() => {for (final c in manager.cachedLibraryCards) c.id};

    Set<String> feed() => {
          for (final p in PresentationEngine().buildQueue(
            profile: kid,
            catalog: manager.cachedLibraryCards,
            count: 30,
            pendingLadderRungs: manager.shippedLadderRungsFor(kid),
          ))
            p.card.id,
        };

    Future<bool> inBank(String id) =>
        File('${storage.libraryBucketDir.path}/$id/index.html').exists();
    Future<bool> inQuarantine(String id) =>
        File('${storage.libraryQuarantineDir.path}/$id/index.html').exists();

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('yts_recall_');
      hosts = _Hosts();
      await restart();
    });

    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    final all = [_card('a'), _card('b'), _card('c')];

    test('a recalled card is hidden and set aside, not deleted; the others keep playing; a parent gets a short note',
        () async {
      seed(all);
      expect((await sync()).downloadedCardIds.toSet(), {'a', 'b', 'c'});
      var feedChanges = 0;
      manager.recalls.onFeedChanged = () => feedChanges++;

      // Worst case: the pack still lists the recalled card as "library".
      seed(all, recalls: [_recall('a')]);
      hosts.requests.clear();
      final report = await sync();
      expect(report.recalledCardIds, ['a']);
      expect(report.refusedCards['a'], 'recalled');
      expect(report.downloadedCardIds, isEmpty);
      expect(hosts.requests.where((u) => u.endsWith('.zip')), isEmpty);
      expect(feedChanges, 1);

      expect(banked(), {'b', 'c'});
      expect(feed(), {'b', 'c'});
      expect(await inBank('a'), isFalse);
      expect(await inQuarantine('a'), isTrue);
      expect(await inBank('b'), isTrue);
      expect(await inBank('c'), isTrue);
      expect(storage.libraryRecords.map((r) => r.cardId).toSet(), {'b', 'c'});

      final note = manager.recalls.notes.single;
      expect(note.title, 'Title of a');
      expect(note.reason, RecallReason.safety);
      expect(note.reasonLabel, 'Safety recall');
      expect(note.message, 'A small part is shown going in the mouth.');
      expect(note.hasSavedCopy, isTrue);
      expect(manager.recalls.unseenNoteCount, 1);

      // The same list again changes nothing more.
      expect((await sync()).recalledCardIds, isEmpty);
      expect(feedChanges, 1);
    });

    test('a recall stays through a restart and through a missing, broken or shortened list; only a lift by name ends it',
        () async {
      seed(all);
      await sync();
      seed(all, recalls: [_recall('a', {'reason': 'coppa'})]);
      await sync();
      await manager.recalls.markNotesSeen();

      for (final Object? list in [
        null,
        'oops',
        <Object>[],
        [42, 'a'],
        [_recall('b', {'lifted': true})],
      ]) {
        await restart();
        seed(all, recalls: list);
        hosts.requests.clear();
        final report = await sync();
        expect(report.downloadedCardIds, isEmpty, reason: '$list');
        expect(hosts.requests.where((u) => u.endsWith('.zip')), isEmpty,
            reason: '$list');
        expect(manager.recalls.isRecalled('a'), isTrue, reason: '$list');
        expect(banked(), {'b', 'c'}, reason: '$list');
        expect(await inBank('a'), isFalse, reason: '$list');
        expect(await inQuarantine('a'), isTrue, reason: '$list');
        expect(manager.recalls.unseenNoteCount, 0, reason: '$list');
        expect(manager.recalls.notes.single.reasonLabel,
            'Children\'s privacy recall (COPPA)');
      }

      // The server is down: nothing changes either.
      await restart();
      hosts.files.clear();
      expect((await sync()).hasErrors, isTrue);
      expect(manager.recalls.isRecalled('a'), isTrue);
      expect(await inQuarantine('a'), isTrue);

      seed(all, recalls: [_recall('a', {'lifted': true})]);
      final lifted = await sync();
      expect(lifted.restoredCardIds, ['a']);
      expect(manager.recalls.isRecalled('a'), isFalse);
      expect(manager.recalls.notes, isEmpty);
      expect(banked(), {'a', 'b', 'c'});
      expect(feed(), {'a', 'b', 'c'});
      expect(await inBank('a'), isTrue);
      expect(await inQuarantine('a'), isFalse);
    });

    test('a phone that never had the card never gets it, by any door, and shows no note',
        () async {
      seed(all, recalls: [_recall('a', {'reason': 'legal'})]);
      final report = await sync();
      expect(report.downloadedCardIds.toSet(), {'b', 'c'});
      expect(report.recalledCardIds, isEmpty);
      expect(manager.recalls.isRecalled('a'), isTrue);
      expect(manager.recalls.notes, isEmpty);
      expect(manager.recalls.unseenNoteCount, 0);

      await expectLater(
        storage.installLibraryBundleZip(
          cardId: 'a',
          zipBytes: _zip({
            'manifest.json': {'id': 'a', 'state': 'library'},
          }),
        ),
        throwsA(isA<FormatException>()),
      );
      expect(await inBank('a'), isFalse);
    });

    test('an entry with no known reason still hides its card; an id that is a path touches nothing',
        () async {
      seed(all);
      await sync();
      final family = File('${storage.parentStudioBucketDir.path}/mine/index.html');
      await family.create(recursive: true);
      await family.writeAsString('ours');

      seed(all, recalls: [
        {'card_id': 'b', 'reason': 'boring'},
        _recall('../parent_studio/mine'),
        _recall('..'),
        _recall(r'..\parent_studio\mine'),
        _recall('p1/cards'),
        {'reason': 'safety'},
      ]);
      final report = await sync();
      expect(report.recalledCardIds, ['b']);
      expect(manager.recalls.recalledIds, {'b'});
      final note = manager.recalls.notes.single;
      expect(note.reason, isNull);
      expect(note.reasonLabel, 'Recalled');
      expect(note.message, isNotEmpty);
      expect(await family.readAsString(), 'ours');
      expect(banked(), {'a', 'c'});
      expect(storage.libraryQuarantineDir.listSync().length, 1);
    });

    test('the saved copy is deleted only when a grown-up asks, and the recall stays',
        () async {
      seed(all);
      await sync();
      seed(all, recalls: [_recall('c')]);
      await sync();
      expect(await inQuarantine('c'), isTrue);

      await manager.recalls.removeSavedCopy('c');
      expect(await inQuarantine('c'), isFalse);
      expect(manager.recalls.isRecalled('c'), isTrue);
      expect(manager.recalls.notes.single.hasSavedCopy, isFalse);
      // Not a way to delete any other card.
      await manager.recalls.removeSavedCopy('a');
      expect(await inBank('a'), isTrue);
    });

    test('a built-in sample card can be recalled too', () async {
      final sample = LearningCard.bundledSamples.first;
      seed(all, recalls: [_recall(sample.id)]);
      final report = await sync();
      expect(report.recalledCardIds, [sample.id]);
      expect(manager.recalls.isRecalled(sample.id), isTrue);
      expect(manager.recalls.notes.single.title, sample.title);
    });

    test('a note is plain, short text', () {
      final long = CardRecall.parseList([
        _recall('a', {'note': '  line one\n\nline   two ${'x' * 400}'}),
      ]).single;
      expect(long.note.length, CardRecall.maxNoteLength);
      expect(long.note, startsWith('line one line two'));
      expect(long.note.contains('\n'), isFalse);
    });

    test('the publish check keeps the list to safety, legal and COPPA pulls',
        () {
      final packs = [
        (packId: 'p1', cards: [_card('a'), _card('z', {'state': 'returned_1'})]),
      ];
      expect(checkRecallList(null, packs), isEmpty);
      expect(
          checkRecallList([
            _recall('z'),
            _recall('gone', {'reason': 'legal'}),
            _recall('old', {'reason': 'coppa'}),
            {'card_id': 'back', 'reason': 'safety', 'lifted': true},
          ], packs),
          isEmpty);

      String problems(Object? list) =>
          checkRecallList(list, packs).map((p) => '$p').join('\n');
      expect(problems('oops'), contains('not a list'));
      expect(problems([7]), contains('not an object'));
      expect(problems([_recall('../x')]), contains('not a plain id'));
      expect(problems([_recall('z', {'reason': 'boring'})]),
          contains('is not one of: safety, legal, coppa'));
      expect(problems([_recall('z')..remove('reason')]),
          contains('is not one of'));
      expect(problems([_recall('z', {'note': ' '})]), contains('has no note'));
      expect(problems([_recall('z', {'note': 'x' * 300})]),
          contains('longer than'));
      expect(problems([_recall('z', {'note': 'See https://example.com'})]),
          contains('holds a link'));
      expect(problems([_recall('z', {'recalled_at': 'soon'})]),
          contains('recalled_at'));
      expect(problems([_recall('z'), _recall('z')]),
          contains('more than once'));
      expect(problems([_recall('a')]), contains('still lists it as "library"'));
    });

    testWidgets('the Parent Zone shows the note until a grown-up has opened it',
        (tester) async {
      final dir = await _tempDir(tester);
      final store = OfflineStorageManager(rootDir: Directory('${dir.path}/b'));
      final ledger = CardRecallLedger(
        storage: store,
        stateDir: Directory('${dir.path}/state'),
      );
      final sample = LearningCard.bundledSamples.first;
      await tester.runAsync(() async {
        await store.initialize();
        await ledger.load();
        await ledger.apply(
          CardRecall.parseList([_recall(sample.id)]),
          cardFor: (_) => sample,
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          home: ParentZoneScreen(
            initialSettings: AppSettings(
              onboardingCompleted: true,
              profiles: [kid],
            ),
            stateStore: AppStateStore(directory: dir),
            suggestionService: SuggestionService(queueDir: dir),
            onSettingsChanged: (_) {},
            recallLedger: ledger,
          ),
        ),
      );
      await tester.pump();
      final banner = find.byKey(const ValueKey('recall-notice-banner'));
      expect(banner, findsOneWidget);
      expect(find.textContaining('1 card was recalled'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('recall-notice-open-btn')));
      await tester.pumpAndSettle();
      expect(find.text(sample.title), findsOneWidget);
      expect(find.textContaining('Safety recall'), findsOneWidget);
      expect(find.text('A small part is shown going in the mouth.'),
          findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('recalled-cards-ok-btn')));
      await _settle(tester, () => banner.evaluate().isEmpty);
      expect(ledger.unseenNoteCount, 0);

      // Still there to read again from Controls.
      await tester.tap(find.text('Controls'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('controls-recalled-cards-tile')),
          findsOneWidget);
    });

    testWidgets('the kid feed drops a recalled card on the next sync, a built-in one included',
        (tester) async {
      final dir = await _tempDir(tester);
      final hosts = _Hosts();
      void publish({Object? recalls}) {
        hosts.files['$_vps/index.json'] = {
          'schema_version': 1,
          'packs': <Object>[],
          'recalls': ?recalls,
        };
      }

      publish();
      final sample = LearningCard.bundledSamples.first;
      final store = AppStateStore(directory: dir);
      await tester.runAsync(() => store.save(AppSettings(
            onboardingCompleted: true,
            libraryPacksBaseUrl: _vps,
            profiles: [
              KidProfile(
                id: 'kid',
                name: 'Kid',
                avatar: '🦊',
                birthday: DateTime(2022, 6, 1),
              ),
            ],
            activeProfileId: 'kid',
          )));
      await tester.pumpWidget(YourTinySyllabusApp(
        stateStore: store,
        wakeLockController: SmartWakeLockController(adapter: _NoWakeLock()),
        offlineStorageManager:
            OfflineStorageManager(rootDir: Directory('${dir.path}/b')),
        billingProvider:
            StoreBillingProvider(adapter: FakeStoreBillingAdapter()),
        libraryPackHttpClient: hosts,
        connectivityChecker: DeviceWifiChecker(
          check: () async => [ConnectivityResult.wifi],
        ),
      ));
      Set<String> feed() => find.byType(CardFeedView).evaluate().isEmpty
          ? const {}
          : {
              for (final item
                  in tester.widget<CardFeedView>(find.byType(CardFeedView)).items)
                item.cardId,
            };
      await _settle(tester, () => feed().contains(sample.id));
      await _settle(tester, () => hosts.requests.isNotEmpty);
      final others = feed().difference({sample.id});
      expect(others, isNotEmpty);

      publish(recalls: [_recall(sample.id)]);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _settle(tester, () => !feed().contains(sample.id));
      expect(feed(), others);
      // Nothing about it on the kid side.
      expect(find.textContaining('recall'), findsNothing);
      expect(find.textContaining('Recall'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(minutes: 5));
    });
  });
}
