import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:your_tiny_syllabus/models/app_settings.dart';
import 'package:your_tiny_syllabus/models/parent_studio_card.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_models.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_sync_service.dart';
import 'package:your_tiny_syllabus/services/family_cloud/in_memory_family_cloud_provider.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';
import 'package:your_tiny_syllabus/storage/parent_studio_repository.dart';
import 'package:your_tiny_syllabus/studio/studio_media_services.dart';
import 'package:your_tiny_syllabus/studio/ytscard_bundler.dart';
import 'package:your_tiny_syllabus/ui/studio/contributor_studio_screen.dart';
import 'package:your_tiny_syllabus/ui/studio/join_contributor_screen.dart';

class _FakeMediaPicker implements StudioMediaPicker {
  _FakeMediaPicker(this.media);
  final PickedStudioMedia media;

  @override
  Future<PickedStudioMedia?> pickPhoto({
    ImageSource source = ImageSource.gallery,
  }) async => media;

  @override
  Future<PickedStudioMedia?> pickVideo({
    ImageSource source = ImageSource.gallery,
  }) async => media;
}

Uint8List _makeSizedBundle(String id, int payloadLen) {
  final manifest = ParentStudioCardManifest(
    id: id,
    type: StudioCardType.photo,
    title: 'Card $id',
    recipientProfileIds: const ['all'],
    mediaFile: 'media.jpg',
    createdAt: DateTime(2026, 12, 6),
  );
  final built = YtsCardBundler.buildBundleFiles(
    manifest: manifest,
    mediaBytes: Uint8List(payloadLen),
  );
  return YtsCardBundler.packToZipBytes(built.files);
}

List<int> _makeLibraryZip() {
  final html = '<html></html>'.codeUnits;
  final manifest = utf8.encode(jsonEncode({'state': 'library'}));
  final archive = Archive()
    ..addFile(ArchiveFile('index.html', html.length, html))
    ..addFile(ArchiveFile('manifest.json', manifest.length, manifest));
  return ZipEncoder().encode(archive);
}

void main() {
  group('Bucket 2 Auto-Offload', () {
    late Directory tempDir;
    late OfflineStorageManager storage;
    late ParentStudioRepository repo;
    late InMemoryFamilyCloudProvider cloud;
    late FamilyCloudSyncService sync;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('yts_offload_test_');
      // Tight Bucket 2 cap (~70 KB) so 2 cards (~60 KB) fit, 3rd triggers auto-offload.
      storage = OfflineStorageManager(
        rootDir: Directory('${tempDir.path}/buckets'),
        parentStudioCapBytes: 70 * 1024,
      );
      await storage.initialize();
      repo = ParentStudioRepository(storage: storage);
      cloud = InMemoryFamilyCloudProvider();
      sync = FamilyCloudSyncService(
        provider: cloud,
        repository: repo,
        stateDir: Directory('${tempDir.path}/sync_state'),
      );
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('offloads oldest synced Bucket 2 card to make room, preserving unsynced cards and Bucket 1', () async {
      // Seed Bucket 1 library card to ensure complete isolation.
      await storage.installLibraryBundleZip(
        cardId: 'lib_card_1',
        zipBytes: _makeLibraryZip(),
      );

      // Card 1: synced to cloud, oldest viewed.
      await repo.saveCard(
        manifest: ParentStudioCardManifest(
          id: 'synced_old',
          type: StudioCardType.photo,
          title: 'Old Synced',
          recipientProfileIds: const ['all'],
          mediaFile: 'media.jpg',
          createdAt: DateTime(2026, 12, 1),
        ),
        mediaBytes: Uint8List(4000),
        now: DateTime(2026, 12, 1, 10),
      );
      expect(await sync.publishLocalCard('synced_old'), isTrue);

      // Card 2: local-only (NOT synced yet), viewed even earlier — MUST NOT be offloaded!
      await repo.saveCard(
        manifest: ParentStudioCardManifest(
          id: 'local_unsynced',
          type: StudioCardType.photo,
          title: 'Local Unsynced',
          recipientProfileIds: const ['all'],
          mediaFile: 'media.jpg',
          createdAt: DateTime(2026, 11, 20),
        ),
        mediaBytes: Uint8List(4000),
        now: DateTime(2026, 11, 20, 8),
      );

      // Remote contributor uploads a brand-new Card 3 that pushes Bucket 2 over cap.
      final card3Zip = _makeSizedBundle('remote_new_3', 5000);
      await cloud.uploadCard(cardId: 'remote_new_3', zipBytes: card3Zip);

      // Run sync without uploading local_unsynced so it stays unsynced during download.
      final res = await sync.syncNow(
        uploadLocalCards: false,
        autoOffloadEnabled: true,
      );

      expect(res.offloadedIds, ['synced_old']);
      expect(res.downloadedIds, ['remote_new_3']);
      expect(await storage.hasParentStudioCard('synced_old'), isFalse);
      expect(await storage.hasParentStudioCard('local_unsynced'), isTrue);
      expect(await storage.hasParentStudioCard('remote_new_3'), isTrue);
      // Bucket 1 untouched.
      expect(await storage.hasLibraryCard('lib_card_1'), isTrue);

      // Subsequent sync does NOT immediately re-download offloaded card.
      final res2 = await sync.syncNow(uploadLocalCards: false);
      expect(res2.downloadedIds, isEmpty);
      expect(res2.skippedIds, contains('synced_old'));
    });
  });

  group('Contributor Mode UI', () {
    testWidgets(
      'JoinContributorScreen decodes invite link and invokes onJoined',
      (tester) async {
        const invite = FamilyInvitePayload(
          endpointUrl: 'https://cloud.example.com/dav/yts/',
          familyName: 'Grandma & Kids',
          kids: [FamilyKidRosterEntry(id: 'k1', name: 'Mina', avatar: '🐰')],
        );
        final encoded = invite.encode();

        FamilyInvitePayload? joined;
        await tester.pumpWidget(
          MaterialApp(
            home: JoinContributorScreen(
              providerFactory: (_) => InMemoryFamilyCloudProvider(),
              onJoined: (i) => joined = i,
            ),
          ),
        );

        final inviteInput = find.byKey(const ValueKey('contributor-invite-input'));
        await tester.scrollUntilVisible(
          inviteInput,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(inviteInput);
        await tester.pumpAndSettle();

        await tester.enterText(inviteInput, encoded);
        await tester.pump();
        expect(find.textContaining('Grandma & Kids'), findsOneWidget);
        expect(find.textContaining('Mina'), findsOneWidget);

        final submitBtn =
            find.byKey(const ValueKey('contributor-join-submit-btn'));
        await tester.scrollUntilVisible(
          submitBtn,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(submitBtn);
        await tester.pumpAndSettle();
        await tester.tap(submitBtn);
        await tester.pumpAndSettle();

        expect(joined, isNotNull);
        expect(joined!.familyName, 'Grandma & Kids');
        expect(joined!.kids.first.id, 'k1');
      },
    );

    testWidgets(
      'ContributorStudioScreen sends photo straight to Family Cloud',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 1920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('yts_contrib_widget_'),
        );
        addTearDown(() async {
          try {
            if (tempDir != null && await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          } catch (_) {}
        });

        final storage = OfflineStorageManager(
          rootDir: Directory('${tempDir!.path}/buckets'),
        );
        await tester.runAsync(() => storage.initialize());
        final repo = ParentStudioRepository(storage: storage);
        final cloud = InMemoryFamilyCloudProvider();
        final sync = FamilyCloudSyncService(
          provider: cloud,
          repository: repo,
          stateDir: Directory('${tempDir.path}/sync'),
        );
        await tester.runAsync(() => sync.initialize());

        final fakePhoto = PickedStudioMedia(
          type: StudioCardType.photo,
          filename: 'park.jpg',
          bytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3]),
        );

        const settings = AppSettings(
          onboardingCompleted: true,
          contributorMode: true,
          familyCloudConfig: FamilyCloudConfig(
            enabled: true,
            endpointUrl: 'https://cloud.example.com/dav/yts/',
            familyName: 'Test Family Cloud',
          ),
          contributorKidRoster: [
            FamilyKidRosterEntry(id: 'kid_1', name: 'Leo', avatar: '🦊'),
          ],
        );

        await tester.pumpWidget(
          MaterialApp(
            home: ContributorStudioScreen(
              settings: settings,
              repository: repo,
              syncService: sync,
              mediaPicker: _FakeMediaPicker(fakePhoto),
              onExitContributorMode: () {},
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();

        // Tap "+ Send Photo / Video to Family" -> Photo from Library -> Save to Feed
        await tester.tap(
          find.byKey(const ValueKey('contributor-send-media-btn')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        await tester.tap(find.byKey(const ValueKey('contributor-pick-photo')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        final saveBtn = find.byKey(const ValueKey('quick-save-submit'));
        expect(saveBtn, findsOneWidget);
        await tester.tap(saveBtn);
        for (
          var i = 0;
          i < 60 &&
              find.textContaining('Synced to Family Cloud').evaluate().isEmpty;
          i++
        ) {
          await tester.pump(const Duration(milliseconds: 30));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)),
          );
        }
        await tester.pump();

        final localCards = await tester.runAsync(repo.listCards);
        expect(
          localCards?.length,
          1,
          reason: 'Local card should be saved first',
        );
        final remoteCards = await cloud.listCards();
        expect(remoteCards.length, 1);
        expect(find.textContaining('Synced to Family Cloud'), findsOneWidget);
      },
    );
  });
}
