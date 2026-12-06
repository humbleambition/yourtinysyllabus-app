import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/models/parent_studio_card.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_models.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_provider.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_sync_service.dart';
import 'package:your_tiny_syllabus/services/family_cloud/in_memory_family_cloud_provider.dart';
import 'package:your_tiny_syllabus/services/family_cloud/webdav_family_cloud_provider.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';
import 'package:your_tiny_syllabus/storage/parent_studio_repository.dart';
import 'package:your_tiny_syllabus/studio/ytscard_bundler.dart';

class _ToggleableWifiChecker implements NetworkConnectivityChecker {
  _ToggleableWifiChecker({this.wifi = true});
  bool wifi;

  @override
  Future<bool> isOnWifi() async => wifi;
}

Uint8List _makeBundleBytes({
  required String id,
  required String title,
  List<String> recipients = const ['all'],
}) {
  final manifest = ParentStudioCardManifest(
    id: id,
    type: StudioCardType.photo,
    title: title,
    recipientProfileIds: recipients,
    mediaFile: 'media.jpg',
    createdAt: DateTime(2026, 12, 6),
  );
  final built = YtsCardBundler.buildBundleFiles(
    manifest: manifest,
    mediaBytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4]),
  );
  return YtsCardBundler.packToZipBytes(built.files);
}

void main() {
  group('FamilyInvitePayload & WebDAV XML parsing', () {
    test('encodes and decodes compact Family Invite with kid roster', () {
      const invite = FamilyInvitePayload(
        endpointUrl: 'https://cloud.example.com/dav/family_cards/',
        username: 'family_share',
        password: 'app-password-token',
        familyName: 'Test Family',
        kids: [
          FamilyKidRosterEntry(id: 'kid_a', name: 'Kid A', avatar: '🦊'),
          FamilyKidRosterEntry(id: 'kid_b', name: 'Kid B', avatar: '🐼'),
        ],
      );

      final encoded = invite.encode();
      expect(encoded.startsWith('ytsfamily://join?v=1&d='), isTrue);

      final decoded = FamilyInvitePayload.decode(encoded);
      expect(decoded.endpointUrl, invite.endpointUrl);
      expect(decoded.username, invite.username);
      expect(decoded.password, invite.password);
      expect(decoded.familyName, 'Test Family');
      expect(decoded.kids.length, 2);
      expect(decoded.kids.first.id, 'kid_a');
    });

    test('rejects non-HTTPS remote URLs for privacy', () {
      expect(
        () => FamilyInvitePayload.validateEndpointUri(
          'http://insecure.example.com/dav/',
        ),
        throwsFormatException,
      );
      expect(
        () => FamilyInvitePayload.validateEndpointUri(
          'https://secure.example.com/dav/',
        ),
        returnsNormally,
      );
    });

    test('parses WebDAV 207 Multi-Status XML for .ytscard bundles', () {
      const xml = '''
<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response>
    <d:href>/dav/yts_family/</d:href>
    <d:propstat><d:prop><d:getetag>"dir-1"</d:getetag></d:prop></d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/yts_family/studio_card_01.ytscard</d:href>
    <d:propstat>
      <d:prop>
        <d:getetag>"etag-abc-123"</d:getetag>
        <d:getcontentlength>4096</d:getcontentlength>
      </d:prop>
    </d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/yts_family/notes.txt</d:href>
    <d:propstat><d:prop><d:getetag>"ignore"</d:getetag></d:prop></d:propstat>
  </d:response>
</d:multistatus>
''';

      final entries = WebDavFamilyCloudProvider.parsePropfindXml(xml);
      expect(entries.length, 1);
      expect(entries.first.cardId, 'studio_card_01');
      expect(entries.first.etag, 'etag-abc-123');
      expect(entries.first.sizeBytes, 4096);
    });
  });

  group('FamilyCloudSyncService (Equal Publishing, Incremental ETag, Zip Slip, Offline Retry)', () {
    late Directory tempDir;
    late OfflineStorageManager storageA;
    late ParentStudioRepository repoA;
    late OfflineStorageManager storageB;
    late ParentStudioRepository repoB;
    late InMemoryFamilyCloudProvider cloud;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('yts_family_sync_test_');
      storageA = OfflineStorageManager(
        rootDir: Directory('${tempDir.path}/device_a'),
      );
      await storageA.initialize();
      repoA = ParentStudioRepository(storage: storageA);

      storageB = OfflineStorageManager(
        rootDir: Directory('${tempDir.path}/device_b'),
      );
      await storageB.initialize();
      repoB = ParentStudioRepository(storage: storageB);

      cloud = InMemoryFamilyCloudProvider();
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('equal publishing: Device A publishes, Device B pulls incrementally without re-fetching', () async {
      final syncA = FamilyCloudSyncService(
        provider: cloud,
        repository: repoA,
        stateDir: Directory('${tempDir.path}/state_a'),
      );
      final syncB = FamilyCloudSyncService(
        provider: cloud,
        repository: repoB,
        stateDir: Directory('${tempDir.path}/state_b'),
      );

      // Device A saves a card locally and syncs (equal publishing rights).
      await repoA.saveCard(
        manifest: ParentStudioCardManifest(
          id: 'card_grandma_1',
          type: StudioCardType.photo,
          title: 'Hello from Grandma',
          recipientProfileIds: const ['kid_1'],
          mediaFile: 'media.jpg',
          createdAt: DateTime(2026, 12, 6),
        ),
        mediaBytes: Uint8List.fromList([1, 2, 3, 4]),
      );

      final resA = await syncA.syncNow();
      expect(resA.uploadedIds, ['card_grandma_1']);
      expect(cloud.containsCard('card_grandma_1'), isTrue);

      // Device B (with kid_1) pulls the card.
      final resB1 = await syncB.syncNow(deviceProfileIds: const ['kid_1']);
      expect(resB1.downloadedIds, ['card_grandma_1']);
      expect(cloud.downloadCallCount, 1);

      final cardsOnB = await repoB.listCards();
      expect(cardsOnB.map((c) => c.id), ['card_grandma_1']);

      // Second sync on Device B should skip via ETag without re-downloading.
      final resB2 = await syncB.syncNow(deviceProfileIds: const ['kid_1']);
      expect(resB2.downloadedIds, isEmpty);
      expect(resB2.skippedIds, ['card_grandma_1']);
      expect(cloud.downloadCallCount, 1);
    });

    test('respects recipient_profile_ids and blocks malicious Zip Slip bundles', () async {
      final syncB = FamilyCloudSyncService(
        provider: cloud,
        repository: repoB,
        stateDir: Directory('${tempDir.path}/state_b'),
      );

      // Upload a card meant only for kid_2.
      final otherKidZip = _makeBundleBytes(
        id: 'card_for_kid2',
        title: 'Only for Kid 2',
        recipients: const ['kid_2'],
      );
      await cloud.uploadCard(cardId: 'card_for_kid2', zipBytes: otherKidZip);

      // Seed a malicious Zip Slip bundle directly in remote storage.
      final evilArchive = Archive()
        ..addFile(ArchiveFile('../escape.txt', 4, [1, 2, 3, 4]));
      final evilZip = Uint8List.fromList(ZipEncoder().encode(evilArchive));
      cloud.seedRawCard('evil_card', evilZip);

      // Device B only has kid_1.
      final res = await syncB.syncNow(deviceProfileIds: const ['kid_1']);
      expect(res.downloadedIds, isEmpty);
      expect(res.skippedIds, contains('card_for_kid2'));
      expect(res.failedIds.containsKey('evil_card'), isTrue);
      expect(await repoB.listCards(), isEmpty);
    });

    test('queues offline uploads and retries automatically when Wi-Fi returns', () async {
      final wifi = _ToggleableWifiChecker(wifi: false);
      final syncA = FamilyCloudSyncService(
        provider: cloud,
        repository: repoA,
        stateDir: Directory('${tempDir.path}/state_a'),
        connectivityChecker: wifi,
        wifiOnly: true,
      );

      await repoA.saveCard(
        manifest: ParentStudioCardManifest(
          id: 'card_offline_1',
          type: StudioCardType.photo,
          title: 'Created Offline',
          recipientProfileIds: const ['all'],
          mediaFile: 'media.jpg',
          createdAt: DateTime(2026, 12, 6),
        ),
        mediaBytes: Uint8List.fromList([9, 8, 7, 6]),
      );

      // Simulated offline upload queues for retry.
      cloud.simulateOffline = true;
      final published = await syncA.publishLocalCard('card_offline_1');
      expect(published, isFalse);
      expect(syncA.pendingUploadIds, contains('card_offline_1'));

      // Sync skipped when off Wi-Fi.
      final skippedRes = await syncA.syncNow();
      expect(skippedRes.skippedDueToOffline, isTrue);

      // Wi-Fi and cloud return -> pending upload succeeds automatically.
      wifi.wifi = true;
      cloud.simulateOffline = false;
      final retryRes = await syncA.syncNow();
      expect(retryRes.uploadedIds, ['card_offline_1']);
      expect(syncA.pendingUploadIds, isEmpty);
      expect(cloud.containsCard('card_offline_1'), isTrue);
    });
  });
}
