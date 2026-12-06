import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/engine/presentation_engine.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/models/learning_card.dart';
import 'package:your_tiny_syllabus/models/parent_studio_card.dart';
import 'package:your_tiny_syllabus/player/local_card_server.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';
import 'package:your_tiny_syllabus/storage/parent_studio_repository.dart';

void main() {
  group('PresentationEngine multi-kid recipient filtering for Parent Studio', () {
    test('Child A only sees Child A or All Kids studio cards, never Child B cards', () {
      final kidA = KidProfile(
        id: 'kid_a',
        name: 'Kid A',
        birthday: DateTime(2022, 1, 1),
        avatar: '🦁',
        enabledTopics: const {'colors'},
      );
      final kidB = KidProfile(
        id: 'kid_b',
        name: 'Kid B',
        birthday: DateTime(2024, 1, 1),
        avatar: '🐼',
        enabledTopics: const {'colors'},
      );

      final cardForA = ParentStudioCardManifest(
        id: 'studio_for_a',
        type: StudioCardType.photo,
        title: 'Only Kid A',
        createdAt: DateTime.utc(2026, 12, 5),
        recipientProfileIds: const ['kid_a'],
        mediaFile: 'media.jpg',
      ).toLearningCard();

      final cardForB = ParentStudioCardManifest(
        id: 'studio_for_b',
        type: StudioCardType.photo,
        title: 'Only Kid B',
        createdAt: DateTime.utc(2026, 12, 5),
        recipientProfileIds: const ['kid_b'],
        mediaFile: 'media.jpg',
      ).toLearningCard();

      final cardForAll = ParentStudioCardManifest(
        id: 'studio_for_all',
        type: StudioCardType.video,
        title: 'Family Video',
        createdAt: DateTime.utc(2026, 12, 5),
        recipientProfileIds: const ['all'],
        mediaFile: 'media.mp4',
      ).toLearningCard();

      final catalog = [
        ...LearningCard.bundledSamples,
        cardForA,
        cardForB,
        cardForAll,
      ];

      final engine = PresentationEngine(random: Random(42));
      final queueA = engine.buildQueue(
        profile: kidA,
        catalog: catalog,
        count: 20,
        now: DateTime(2026, 12, 5),
      );
      final idsA = queueA.map((p) => p.card.id).toSet();
      expect(idsA, contains('studio_for_a'));
      expect(idsA, contains('studio_for_all'));
      expect(idsA, isNot(contains('studio_for_b')));

      final queueB = engine.buildQueue(
        profile: kidB,
        catalog: catalog,
        count: 20,
        now: DateTime(2026, 12, 5),
      );
      final idsB = queueB.map((p) => p.card.id).toSet();
      expect(idsB, contains('studio_for_b'));
      expect(idsB, contains('studio_for_all'));
      expect(idsB, isNot(contains('studio_for_a')));
    });
  });

  group('LocalCardServer Bucket 2 serving & HTTP Range support', () {
    test('serves Bucket 2 .ytscard HTML and video with 206 Partial Content Range headers', () async {
      final tmp = await Directory.systemTemp.createTemp('yts_range_test_');
      final storage = OfflineStorageManager(
        rootDir: tmp,
        parentStudioCapBytes: 10 * 1024 * 1024,
      );
      await storage.initialize();
      final repo = ParentStudioRepository(storage: storage);

      final videoBytes = List<int>.generate(1000, (i) => i % 256);
      await repo.saveCard(
        manifest: ParentStudioCardManifest(
          id: 'vid_range_1',
          type: StudioCardType.video,
          title: 'Range Test Video',
          createdAt: DateTime.utc(2026, 12, 5),
          recipientProfileIds: const ['all'],
          mediaFile: 'media.mp4',
          videoTrim: const VideoTrimConfig(
            startMs: 1000,
            endMs: 5000,
            muted: true,
            musicTrackId: 'calm',
          ),
        ),
        mediaBytes: videoBytes,
      );

      final server = LocalCardServer(
        localBuckets: {'parent_studio': storage.parentStudioBucketDir},
      );
      await server.start();
      addTearDown(() async {
        await server.stop();
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final client = HttpClient();
      addTearDown(client.close);

      // 1. Fetch index.html
      final htmlUrl = server.urlForLocalCard('parent_studio', 'vid_range_1');
      final htmlReq = await client.getUrl(htmlUrl);
      final htmlRes = await htmlReq.close();
      expect(htmlRes.statusCode, HttpStatus.ok);
      expect(htmlRes.headers.contentType?.mimeType, 'text/html');
      final htmlBody = await htmlRes.transform(const SystemEncoding().decoder).join();
      expect(htmlBody, contains('Range Test Video'));
      expect(htmlBody, contains('"music_track_id":"calm"'));

      // 2. Fetch media.mp4 with Range header (required by iOS WKWebView video seeking)
      final mp4Url = server.urlForLocalCard(
        'parent_studio',
        'vid_range_1',
        entryFile: 'media.mp4',
      );
      final rangeReq = await client.getUrl(mp4Url);
      rangeReq.headers.set(HttpHeaders.rangeHeader, 'bytes=100-199');
      final rangeRes = await rangeReq.close();

      expect(rangeRes.statusCode, HttpStatus.partialContent);
      expect(rangeRes.headers.contentType?.mimeType, 'video/mp4');
      expect(rangeRes.headers.value('accept-ranges'), 'bytes');
      expect(rangeRes.headers.value('content-range'), 'bytes 100-199/1000');

      final bodyBytes = <int>[];
      await for (final chunk in rangeRes) {
        bodyBytes.addAll(chunk);
      }
      expect(bodyBytes.length, 100);
      expect(bodyBytes, videoBytes.sublist(100, 200));
    });
  });
}
