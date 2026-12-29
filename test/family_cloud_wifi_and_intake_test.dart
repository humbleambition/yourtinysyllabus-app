import 'dart:io';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:your_tiny_syllabus/app.dart';
import 'package:your_tiny_syllabus/core/wake_lock_controller.dart';
import 'package:your_tiny_syllabus/models/app_settings.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/models/parent_studio_card.dart';
import 'package:your_tiny_syllabus/services/billing/billing_provider.dart';
import 'package:your_tiny_syllabus/services/billing/fake_store_billing_adapter.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_models.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_sync_service.dart';
import 'package:your_tiny_syllabus/services/family_cloud/in_memory_family_cloud_provider.dart';
import 'package:your_tiny_syllabus/services/library_packs/device_wifi_checker.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_source.dart';
import 'package:your_tiny_syllabus/storage/app_state_store.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';
import 'package:your_tiny_syllabus/storage/parent_studio_repository.dart';
import 'package:your_tiny_syllabus/studio/studio_media_services.dart';
import 'package:your_tiny_syllabus/studio/ytscard_bundler.dart';
import 'package:your_tiny_syllabus/ui/parent/content_controls_tab.dart';
import 'package:your_tiny_syllabus/ui/parent/family_cloud_screen.dart';
import 'package:your_tiny_syllabus/ui/parent/parent_zone_screen.dart';
import 'package:your_tiny_syllabus/ui/parent/transition_timer_tab.dart';
import 'package:your_tiny_syllabus/ui/studio/contributor_studio_screen.dart';
import 'package:your_tiny_syllabus/ui/studio/join_contributor_screen.dart';
import 'package:your_tiny_syllabus/ui/studio/parent_studio_tab.dart';

/// The phone's answer, read through the real [DeviceWifiChecker].
class _Phone {
  List<ConnectivityResult> links = [ConnectivityResult.mobile];
  late final checker = DeviceWifiChecker(check: () async => links);
}

/// Family folder that writes down every call that would use the network.
class _Cloud extends InMemoryFamilyCloudProvider {
  final calls = <String>[];

  @override
  Future<List<RemoteCardEntry>> listCards() {
    calls.add('list');
    return super.listCards();
  }

  @override
  Future<String> uploadCard({
    required String cardId,
    required Uint8List zipBytes,
  }) {
    calls.add('upload');
    return super.uploadCard(cardId: cardId, zipBytes: zipBytes);
  }

  @override
  Future<Uint8List> downloadCard(String cardId) {
    calls.add('download');
    return super.downloadCard(cardId);
  }

  @override
  Future<void> uploadRoster(List<FamilyKidRosterEntry> kids) {
    calls.add('roster');
    return super.uploadRoster(kids);
  }
}

class _NoWakeLock implements WakeLockAdapter {
  @override
  Future<void> enable() async {}
  @override
  Future<void> disable() async {}
}

class _Picker implements StudioMediaPicker {
  final _photo = PickedStudioMedia(
    type: StudioCardType.photo,
    filename: 'park.jpg',
    bytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1]),
  );
  @override
  Future<PickedStudioMedia?> pickPhoto({
    ImageSource source = ImageSource.gallery,
  }) async => _photo;
  @override
  Future<PickedStudioMedia?> pickVideo({
    ImageSource source = ImageSource.gallery,
  }) async => null;
}

ParentStudioCardManifest _manifest(String id) => ParentStudioCardManifest(
      id: id,
      type: StudioCardType.photo,
      title: id,
      recipientProfileIds: const ['all'],
      mediaFile: 'media.jpg',
      createdAt: DateTime(2026, 12, 6),
    );

Uint8List _bundle(String id) => YtsCardBundler.packToZipBytes(
      YtsCardBundler.buildBundleFiles(
        manifest: _manifest(id),
        mediaBytes: const [1, 2, 3],
      ).files,
    );

void main() {
  group('Family Cloud uses Wi-Fi only (A-CLOUD-1)', () {
    late Directory tmp;
    late OfflineStorageManager storage;
    late ParentStudioRepository repo;
    late _Cloud cloud;
    late _Phone phone;

    FamilyCloudSyncService service({bool wifiOnly = true}) =>
        FamilyCloudSyncService(
          provider: cloud,
          repository: repo,
          stateDir: Directory('${tmp.path}/sync'),
          connectivityChecker: phone.checker,
          wifiOnly: wifiOnly,
        );

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('yts_cloud_wifi_');
      storage = OfflineStorageManager(rootDir: Directory('${tmp.path}/b'));
      await storage.initialize();
      repo = ParentStudioRepository(storage: storage);
      cloud = _Cloud();
      phone = _Phone();
    });

    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test('off by default for mobile data, also in older saved settings', () {
      expect(const FamilyCloudConfig().wifiOnly, isTrue);
      expect(FamilyCloudConfig.fromJson(const {}).wifiOnly, isTrue);
    });

    test('on mobile data or offline, no transfer reaches the family folder; uploads wait and go out on Wi-Fi',
        () async {
      cloud.seedRawCard('from_grandma', _bundle('from_grandma'));
      await repo.saveCard(manifest: _manifest('mine'), mediaBytes: [1, 2]);

      for (final links in [
        [ConnectivityResult.mobile],
        [ConnectivityResult.mobile, ConnectivityResult.vpn],
        [ConnectivityResult.none],
      ]) {
        phone.links = links;
        final sync = service();
        final result = await sync.syncNow();
        expect(result.skippedDueToOffline, isTrue, reason: '$links');
        expect(result.hasErrors, isFalse, reason: '$links');
        expect(await sync.publishLocalCard('mine'), isFalse);
        await expectLater(sync.publishBundleBytesDirectly(_bundle('direct')),
            throwsA(isA<WifiRequiredException>()));
        await expectLater(sync.restoreOffloadedCard('from_grandma'),
            throwsA(isA<WifiRequiredException>()));
      }
      expect(cloud.calls, isEmpty);
      expect(await storage.hasParentStudioCard('mine'), isTrue);

      // The queue survives a restart and empties on Wi-Fi.
      phone.links = [ConnectivityResult.wifi];
      final later = service();
      await later.initialize();
      expect(later.pendingUploadIds, {'mine'});
      final result = await later.syncNow();
      expect(result.uploadedIds, ['mine']);
      expect(result.downloadedIds, ['from_grandma']);
      expect(later.pendingUploadIds, isEmpty);
    });

    test('mobile data is used when a parent allows it', () async {
      await repo.saveCard(manifest: _manifest('mine'), mediaBytes: [1, 2]);
      expect(await service(wifiOnly: false).publishLocalCard('mine'), isTrue);
      expect(cloud.containsCard('mine'), isTrue);
    });

    test('a family bundle whose id is a path cannot touch library cards or leave its folder',
        () async {
      phone.links = [ConnectivityResult.wifi];
      final libraryCard = File('${storage.libraryBucketDir.path}/cat/index.html');
      await libraryCard.create(recursive: true);
      await libraryCard.writeAsString('approved');

      const bad = ['../library_bank/cat', '..', 'a/b', r'..\library_bank\cat'];
      for (final (i, id) in bad.indexed) {
        cloud.seedRawCard('bad$i', _bundle(id));
      }
      cloud.seedRawCard('good', _bundle('good'));

      final result = await service().syncNow();
      expect(result.downloadedIds, ['good']);
      expect(result.failedIds.keys, {'bad0', 'bad1', 'bad2', 'bad3'});
      expect(await libraryCard.readAsString(), 'approved');
      expect((await repo.listCards()).map((c) => c.id), ['good']);
    });
  });

  group('The app itself', () {
    /// Lets real file work and frames both move on until [done].
    Future<void> settle(WidgetTester tester, bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(done(), isTrue, reason: 'timed out');
    }

    Future<Directory> tempDir(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 1920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final dir = (await tester
          .runAsync(() => Directory.systemTemp.createTemp('yts_app_')))!;
      addTearDown(() {
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });
      return dir;
    }

    Future<void> pumpApp(
      WidgetTester tester, {
      required _Cloud cloud,
      required _Phone phone,
      bool parentDevice = false,
      bool perChildFolder = false,
      String? deepLink,
    }) async {
      final dir = await tempDir(tester);
      final store = AppStateStore(directory: dir);
      final kid = KidProfile(
        id: 'kid',
        name: 'Kid',
        avatar: '🦊',
        birthday: DateTime(2022, 6, 1),
      );
      await tester.runAsync(() => store.save(AppSettings(
            onboardingCompleted: true,
            deviceStartZone: parentDevice
                ? DeviceStartZone.parentZone
                : DeviceStartZone.kidsZone,
            // The topic picker is a kid screen that needs no web view.
            startOnMode: StartOnMode.topicPicker,
            libraryPackMode: LibraryPackMode.bundled,
            profiles: [kid],
            activeProfileId: 'kid',
            familyCloudConfig: FamilyCloudConfig(
              enabled: true,
              endpointUrl: 'https://cloud.example.com/dav/yts/',
              childFolders: {
                if (perChildFolder)
                  'kid': const ChildCloudFolderLink(
                    profileId: 'kid',
                    childName: 'Kid',
                    provider: FamilyCloudProviderType.webDav,
                    folderId: 'f1',
                    folderName: 'YourTinySyllabus - Kid',
                    folderShareUrl: 'https://cloud.example.com/dav/kid/',
                  ),
              },
            ),
          )));
      await tester.pumpWidget(YourTinySyllabusApp(
        stateStore: store,
        wakeLockController: SmartWakeLockController(adapter: _NoWakeLock()),
        offlineStorageManager:
            OfflineStorageManager(rootDir: Directory('${dir.path}/b')),
        billingProvider:
            StoreBillingProvider(adapter: FakeStoreBillingAdapter()),
        familyCloudProviderFactory: (_) => cloud,
        connectivityChecker: phone.checker,
        initialDeepLink: deepLink,
      ));
      await settle(tester,
          () => find.byType(CircularProgressIndicator).evaluate().isEmpty);
    }

    /// Takes the app down and lets its last file work finish.
    Future<void> closeApp(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(minutes: 5));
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
    }

    test('asks the phone for Wi-Fi in every place it builds a sync', () {
      final app = File('lib/app.dart').readAsStringSync();
      expect(app, isNot(contains('DefaultNetworkConnectivityChecker')));
      expect('widget.connectivityChecker ?? DeviceWifiChecker()'
          .allMatches(app).length, 3);
    });

    for (final perChild in [false, true]) {
      testWidgets(
          'on mobile data it sends nothing, not even the kids list, then syncs on Wi-Fi (${perChild ? 'child folders' : 'one folder'})',
          (tester) async {
        final cloud = _Cloud();
        final phone = _Phone();
        await pumpApp(tester,
            cloud: cloud,
            phone: phone,
            parentDevice: true,
            perChildFolder: perChild);
        expect(find.byType(TransitionTimerTab), findsOneWidget);

        final zone =
            tester.widget<ParentZoneScreen>(find.byType(ParentZoneScreen));
        final waiting = await tester.runAsync(zone.onSyncFamilyCloud!);
        expect(waiting!.skippedDueToOffline, isTrue);
        expect(cloud.calls, isEmpty);

        phone.links = [ConnectivityResult.wifi];
        final done = await tester.runAsync(zone.onSyncFamilyCloud!);
        expect(done!.skippedDueToOffline, isFalse);
        expect(cloud.calls, ['roster', 'list']);
        await closeApp(tester);
      });
    }

    testWidgets('Parents Studio and Family Cloud open only after the Parent Gate',
        (tester) async {
      await pumpApp(tester, cloud: _Cloud(), phone: _Phone());

      Future<void> holdCorner() async {
        final hold = await tester.startGesture(const Offset(1060, 20));
        await tester.pump(const Duration(milliseconds: 150));
        await tester.pump(const Duration(milliseconds: 3050));
        await hold.up();
        await settle(tester,
            () => find.text('Ask a grown-up!').evaluate().isNotEmpty);
        await tester.pump(const Duration(seconds: 1));
      }

      void expectLocked() {
        expect(find.byType(ParentZoneScreen), findsNothing);
        expect(find.byType(ParentStudioTab), findsNothing);
        expect(find.byType(FamilyCloudScreen), findsNothing);
      }

      expectLocked();
      await holdCorner();
      expectLocked();
      await tester.tap(find.text('Back to Play'));
      await settle(
          tester, () => find.text('Ask a grown-up!').evaluate().isEmpty);
      expectLocked();

      await holdCorner();
      await answerGate(tester);
      await settle(
        tester,
        () => find.byType(ParentZoneScreen).evaluate().isNotEmpty,
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Controls'));
      await settle(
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
      await settle(tester,
          () => find.byType(FamilyCloudScreen).evaluate().isNotEmpty);
      await closeApp(tester);
    });

    testWidgets('an invite link on a kid device meets the Parent Gate first',
        (tester) async {
      await pumpApp(
        tester,
        cloud: _Cloud(),
        phone: _Phone(),
        deepLink: const FamilyInvitePayload(
          endpointUrl: 'https://cloud.example.com/dav/yts/',
          familyName: 'Family',
        ).encode(),
      );
      await settle(tester,
          () => find.text('Ask a grown-up!').evaluate().isNotEmpty);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(JoinContributorScreen), findsNothing);
      await answerGate(tester);
      await settle(tester,
          () => find.byType(JoinContributorScreen).evaluate().isNotEmpty);
      await closeApp(tester);
    });

    testWidgets('a relative on mobile data is asked before it is used',
        (tester) async {
      final dir = await tempDir(tester);
      final storage = OfflineStorageManager(rootDir: Directory('${dir.path}/b'));
      await tester.runAsync(storage.initialize);
      final repo = ParentStudioRepository(storage: storage);
      final cloud = _Cloud();
      final sync = FamilyCloudSyncService(
        provider: cloud,
        repository: repo,
        stateDir: Directory('${dir.path}/sync'),
        connectivityChecker: _Phone().checker,
      );
      await tester.pumpWidget(MaterialApp(
        home: ContributorStudioScreen(
          settings: const AppSettings(contributorMode: true),
          repository: repo,
          syncService: sync,
          mediaPicker: _Picker(),
          onExitContributorMode: () {},
        ),
      ));
      await tester.tap(find.byKey(const ValueKey('contributor-send-media-btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byKey(const ValueKey('contributor-pick-photo')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byKey(const ValueKey('quick-save-submit')));

      final mobile =
          find.byKey(const ValueKey('contributor-use-mobile-data-btn'));
      await settle(tester, () => mobile.evaluate().isNotEmpty);
      await tester.pump(const Duration(seconds: 1));

      // Retry alone still waits for Wi-Fi.
      await tester.tap(find.text('Retry (1)'));
      await tester.pump();
      await settle(
          tester,
          () =>
              mobile.evaluate().isNotEmpty &&
              tester.widget<TextButton>(mobile).onPressed != null);
      expect(cloud.calls, isEmpty);

      await tester.tap(mobile);
      await settle(tester,
          () => find.text('Synced to Family Cloud').evaluate().isNotEmpty);
      expect(cloud.calls, contains('upload'));
      expect(mobile, findsNothing);
    });
  });
}
