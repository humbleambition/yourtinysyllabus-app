import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/models/app_settings.dart';
import 'package:your_tiny_syllabus/models/parent_studio_card.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';
import 'package:your_tiny_syllabus/storage/parent_studio_repository.dart';
import 'package:your_tiny_syllabus/studio/ytscard_bundler.dart';

List<int> _makeLibraryZip(String html, int padBytes) {
  final archive = Archive();
  final htmlBytes = utf8.encode(html);
  archive.addFile(ArchiveFile('index.html', htmlBytes.length, htmlBytes));
  final manifestBytes = utf8.encode(jsonEncode({'state': 'library'}));
  archive.addFile(
    ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
  );
  if (padBytes > 0) {
    final pad = List<int>.filled(padBytes, 65);
    archive.addFile(ArchiveFile('data.bin', pad.length, pad));
  }
  return ZipEncoder().encode(archive);
}

void main() {
  group('YtsCardBundler pack/unpack and Zip Slip protection', () {
    test('packs and unpacks a self-contained photo .ytscard bundle', () {
      final manifest = ParentStudioCardManifest(
        id: 'studio_photo_1',
        type: StudioCardType.photo,
        title: 'Puppy in the Park',
        createdAt: DateTime.utc(2026, 12, 5, 10, 0),
        recipientProfileIds: const ['kid_a', 'kid_b'],
        mediaFile: 'media.jpg',
        crop: const PhotoCropConfig(
          rotationQuarterTurns: 1,
          fitMode: 'contain',
        ),
        hotspots: const [
          PhotoHotspot(
            id: 'h1',
            x: 0.25,
            y: 0.6,
            radius: 0.1,
            audioFile: 'audio/h1.wav',
            label: 'Woof!',
          ),
          PhotoHotspot(
            id: 'h2',
            x: 0.75,
            y: 0.35,
            radius: 0.08,
            sfxId: 'boing',
            label: 'Boing',
          ),
        ],
        stickers: const [
          PhotoSticker(
            id: 's1',
            stickerKey: 'crown',
            glyph: '👑',
            x: 0.5,
            y: 0.2,
            scale: 1.3,
          ),
        ],
        peekabooEnabled: true,
      );

      final fakeJpeg = List<int>.filled(512, 0xFF);
      final fakeWav = List<int>.filled(256, 0x11);

      final built = YtsCardBundler.buildBundleFiles(
        manifest: manifest,
        mediaBytes: fakeJpeg,
        extraAudioFiles: {'audio/h1.wav': fakeWav},
      );
      final zipBytes = YtsCardBundler.packToZipBytes(built.files);
      final unpacked = YtsCardBundler.unpackFromZipBytes(zipBytes);

      expect(unpacked.manifest.id, 'studio_photo_1');
      expect(unpacked.manifest.schemaVersion, 1);
      expect(unpacked.manifest.type, StudioCardType.photo);
      expect(unpacked.manifest.title, 'Puppy in the Park');
      expect(unpacked.manifest.recipientProfileIds, ['kid_a', 'kid_b']);
      expect(unpacked.manifest.peekabooEnabled, isTrue);
      expect(unpacked.manifest.hotspots.length, 2);
      expect(unpacked.manifest.hotspots.first.x, closeTo(0.25, 0.0001));
      expect(unpacked.manifest.hotspots.first.audioFile, 'audio/h1.wav');
      expect(unpacked.manifest.hotspots.last.sfxId, 'boing');
      expect(unpacked.manifest.stickers.single.glyph, '👑');
      expect(unpacked.manifest.sizeBytes, greaterThan(768));

      expect(unpacked.files.containsKey('manifest.json'), isTrue);
      expect(unpacked.files.containsKey('index.html'), isTrue);
      expect(unpacked.files['media.jpg'], fakeJpeg);
      expect(unpacked.files['audio/h1.wav'], fakeWav);

      final html = utf8.decode(unpacked.files['index.html']!);
      expect(html, contains('window.YtsBridge'));
      expect(html, contains('lock_swipe'));
      expect(html, contains('unlock_swipe'));
      expect(html, contains('audio/h1.wav'));
    });

    test('blocks Zip Slip traversal entries during unpack', () {
      for (final maliciousPath in [
        '../escape.txt',
        'nested/../../escape.txt',
        '/etc/passwd',
        'C:\\Windows\\evil.txt',
      ]) {
        final archive = Archive()
          ..addFile(ArchiveFile('index.html', 4, utf8.encode('test')))
          ..addFile(ArchiveFile(maliciousPath, 4, utf8.encode('evil')));
        final zipBytes = ZipEncoder().encode(archive);

        expect(
          () => YtsCardBundler.unpackFromZipBytes(zipBytes),
          throwsFormatException,
          reason: 'Should block $maliciousPath',
        );
      }
    });
  });

  group('ParentStudioRepository & Bucket 2 isolation', () {
    test('enforces Bucket 2 storage cap without touching Bucket 1', () async {
      final tmp = await Directory.systemTemp.createTemp('yts_studio_test_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final storage = OfflineStorageManager(
        rootDir: tmp,
        libraryBudgetBytesOverride: 50 * 1024,
        libraryMaxCardsOverride: 10,
        parentStudioCapBytes: 32 * 1024, // 32 KB cap for test
      );
      await storage.initialize();

      // Seed Bucket 1 with a library card
      await storage.installLibraryBundleZip(
        cardId: 'lib_card_1',
        zipBytes: _makeLibraryZip('<html>lib</html>', 2048),
      );
      final bucket1UsedBefore = storage.libraryUsedBytes;

      final repo = ParentStudioRepository(storage: storage);

      final card1 = ParentStudioCardManifest(
        id: 'studio_1',
        type: StudioCardType.photo,
        title: 'Small Card',
        createdAt: DateTime.utc(2026, 12, 5, 11, 0),
        recipientProfileIds: const ['all'],
        mediaFile: 'media.jpg',
      );
      final saved1 = await repo.saveCard(
        manifest: card1,
        mediaBytes: List<int>.filled(1024, 1),
      );
      expect(saved1.id, 'studio_1');
      expect(repo.usedBytes, greaterThan(1024));

      // Attempt to save an oversized card that exceeds Bucket 2 cap
      final hugeCard = ParentStudioCardManifest(
        id: 'studio_huge',
        type: StudioCardType.photo,
        title: 'Huge Card',
        createdAt: DateTime.utc(2026, 12, 5, 11, 5),
        recipientProfileIds: const ['kid_a'],
        mediaFile: 'media.jpg',
      );
      expect(repo.wouldExceedCap(30 * 1024), isTrue);

      await expectLater(
        repo.saveCard(
          manifest: hugeCard,
          mediaBytes: List<int>.filled(30 * 1024, 2),
        ),
        throwsA(isA<StorageCapExceededException>()),
      );

      // Bucket 1 must remain 100% untouched
      expect(await storage.hasLibraryCard('lib_card_1'), isTrue);
      expect(storage.libraryUsedBytes, bucket1UsedBefore);

      // Update recipients on card1
      final updated = await repo.updateCardMetadata(
        saved1.copyWith(recipientProfileIds: const ['kid_a']),
      );
      expect(updated.recipientProfileIds, ['kid_a']);

      // Export -> delete -> re-import round-trip
      final exportedZip = await repo.exportYtsCardBytes('studio_1');
      expect(await repo.deleteCard('studio_1'), isTrue);
      expect(await repo.listCards(), isEmpty);

      final reimported = await repo.importYtsCardBytes(exportedZip);
      expect(reimported.id, 'studio_1');
      expect(reimported.recipientProfileIds, ['kid_a']);
      expect((await repo.listCards()).length, 1);
    });
  });

  test('AppSettings serializes the device start zone cleanly', () {
    const settings = AppSettings(
      onboardingCompleted: true,
      deviceStartZone: DeviceStartZone.parentZone,
      parentStudioCapMb: 500,
    );
    final restored = AppSettings.fromJson(settings.toJson());
    expect(restored.deviceStartZone, DeviceStartZone.parentZone);
    expect(restored.parentStudioCapMb, 500);
  });
}
