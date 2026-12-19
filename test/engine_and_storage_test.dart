import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/engine/presentation_engine.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/models/learning_card.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';

List<int> _makeCardZip({
  required String htmlContent,
  String? minAppVersion,
  int paddingBytes = 0,
}) {
  final archive = Archive();
  final htmlBytes = utf8.encode(htmlContent);
  archive.addFile(ArchiveFile('index.html', htmlBytes.length, htmlBytes));

  final manifestBytes = utf8.encode(
    jsonEncode({
      'state': 'library',
      'min_app_version': ?minAppVersion,
    }),
  );
  archive.addFile(
    ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
  );
  if (paddingBytes > 0) {
    final pad = List<int>.filled(paddingBytes, 65);
    archive.addFile(ArchiveFile('asset.bin', pad.length, pad));
  }
  return ZipEncoder().encode(archive);
}

void main() {
  group('KidProfile birthday-to-age calculation', () {
    test('computes exact age before, on, and after birthday', () {
      final profile = KidProfile(
        id: 'kid_test_1',
        name: 'Test Kid A',
        avatar: '🦊',
        birthday: DateTime(2022, 6, 15),
      );

      // Day before 4th birthday -> still 3
      expect(profile.ageInYears(DateTime(2026, 6, 14)), 3);
      expect(profile.learningLevel(DateTime(2026, 6, 14)), 1);
      expect(profile.ageBand(DateTime(2026, 6, 14)), '2–3');

      // On 4th birthday -> 4
      expect(profile.ageInYears(DateTime(2026, 6, 15)), 4);
      expect(profile.learningLevel(DateTime(2026, 6, 15)), 2);
      expect(profile.ageBand(DateTime(2026, 6, 15)), '4–5');

      // At 6 years old -> level 3
      expect(profile.ageInYears(DateTime(2028, 7, 1)), 6);
      expect(profile.learningLevel(DateTime(2028, 7, 1)), 3);
      expect(profile.ageBand(DateTime(2028, 7, 1)), '6–8');
    });

    test('caps recentlySeen history at 30 entries newest first', () {
      var profile = KidProfile(
        id: 'kid_test_2',
        name: 'Test Kid B',
        avatar: '🐼',
        birthday: DateTime(2021, 3, 1),
      );

      for (var i = 0; i < 35; i++) {
        profile = profile.recordSeen(
          SeenCardRecord(
            cardId: 'card_$i',
            title: 'Card $i',
            languageCode: 'en',
            topic: 'colors',
            seenAt: DateTime(2026, 1, 1).add(Duration(minutes: i)),
          ),
        );
      }

      expect(profile.recentlySeen.length, 30);
      expect(profile.recentlySeen.first.cardId, 'card_34');
      expect(profile.recentlySeen.last.cardId, 'card_5');
    });
  });

  group('PresentationEngine', () {
    test('enforces 15-20 card same-card cooldown across all languages', () {
      final profile = KidProfile(
        id: 'kid_multi',
        name: 'Test Kid Multi',
        avatar: '🦁',
        birthday: DateTime(2022, 1, 1),
        languageWeights: const {'en': 40, 'zh-TW': 40, 'es': 20},
      );

      final catalog = [
        for (var i = 0; i < 24; i++)
          LearningCard(
            id: 'card_$i',
            title: 'Card $i',
            topic: 'colors',
            languages: const ['en', 'zh-TW', 'es'],
            minAge: 2,
            maxAge: 8,
            status: CardReviewStatus.reviewed,
          ),
      ];

      final engine = PresentationEngine(
        sameCardCooldown: 18,
        random: Random(42),
      );
      final queue = engine.buildQueue(
        profile: profile,
        catalog: catalog,
        count: 60,
        now: DateTime(2026, 6, 1),
      );

      expect(queue.length, 60);

      // Verify NO cardId appears again within 18 cards in ANY language
      final lastSeenAt = <String, int>{};
      for (var idx = 0; idx < queue.length; idx++) {
        final item = queue[idx];
        expect(const {'en', 'zh-TW', 'es'}, contains(item.languageCode));
        if (lastSeenAt.containsKey(item.card.id)) {
          final distance = idx - lastSeenAt[item.card.id]!;
          expect(
            distance,
            greaterThan(18),
            reason:
                'Card ${item.card.id} repeated too soon at distance $distance',
          );
        }
        lastSeenAt[item.card.id] = idx;
      }
    });

    test('serves only reviewed library cards, respects age/topics, and orders series clusters', () {
      final profile = KidProfile(
        id: 'kid_series',
        name: 'Test Kid Series',
        avatar: '🐰',
        birthday: DateTime(2022, 1, 1), // age 4 in 2026
        languageWeights: const {'en': 100, 'zh-TW': 0, 'es': 0},
        enabledTopics: const {'numbers', 'colors'},
      );

      const catalog = [
        LearningCard(
          id: 'draft_card',
          title: 'Draft Should Not Show',
          topic: 'colors',
          languages: ['en'],
          minAge: 2,
          maxAge: 8,
          status: CardReviewStatus.draft,
        ),
        LearningCard(
          id: 'too_old_card',
          title: 'Ages 6-8 Only',
          topic: 'colors',
          languages: ['en'],
          minAge: 6,
          maxAge: 8,
          status: CardReviewStatus.reviewed,
        ),
        LearningCard(
          id: 'disabled_topic_card',
          title: 'Music Disabled',
          topic: 'music',
          languages: ['en'],
          minAge: 2,
          maxAge: 8,
          status: CardReviewStatus.reviewed,
        ),
        LearningCard(
          id: 'series_step_3',
          title: 'Count 3',
          topic: 'numbers',
          languages: ['en'],
          minAge: 2,
          maxAge: 6,
          seriesId: 'counting_123',
          seriesOrder: 3,
        ),
        LearningCard(
          id: 'series_step_1',
          title: 'Count 1',
          topic: 'numbers',
          languages: ['en'],
          minAge: 2,
          maxAge: 6,
          seriesId: 'counting_123',
          seriesOrder: 1,
        ),
        LearningCard(
          id: 'series_step_2',
          title: 'Count 2',
          topic: 'numbers',
          languages: ['en'],
          minAge: 2,
          maxAge: 6,
          seriesId: 'counting_123',
          seriesOrder: 2,
        ),
        LearningCard(
          id: 'parent_custom',
          title: 'Parent Studio Card',
          topic: 'colors',
          languages: ['en'],
          minAge: 2,
          maxAge: 8,
          status: CardReviewStatus.draft,
          source: CardSourceBucket.parentStudio,
        ),
      ];

      final engine = PresentationEngine(
        sameCardCooldown: 15,
        random: Random(7),
      );
      final queue = engine.buildQueue(
        profile: profile,
        catalog: catalog,
        count: 4,
        now: DateTime(2026, 6, 1),
        libraryOrder: LibraryOrder.catalog,
      );

      final ids = queue.map((q) => q.card.id).toList();
      expect(ids, isNot(contains('draft_card')));
      expect(ids, isNot(contains('too_old_card')));
      expect(ids, isNot(contains('disabled_topic_card')));
      expect(ids, contains('parent_custom'));

      // Series cards must appear consecutively in ascending order 1 -> 2 -> 3
      final s1 = ids.indexOf('series_step_1');
      expect(s1, greaterThanOrEqualTo(0));
      expect(ids[s1 + 1], 'series_step_2');
      expect(ids[s1 + 2], 'series_step_3');
    });
  });

  group('OfflineStorageManager two-bucket isolation', () {
    test('enforces min_app_version, LRU eviction in Bucket 1, and isolation from Bucket 2', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'yts_storage_test_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final storage = OfflineStorageManager(
        rootDir: tempDir,
        currentAppVersion: '1.0.0',
        libraryBudgetBytesOverride: 10 * 1024,
        libraryMaxCardsOverride: 2,
        parentStudioCapBytes: 2048,
      );
      await storage.initialize();

      // 1. min_app_version manifest check rejects future app version
      final incompatibleZip = _makeCardZip(
        htmlContent: '<html>future</html>',
        minAppVersion: '2.0.0',
      );
      await expectLater(
        storage.installLibraryBundleZip(
          cardId: 'future_card',
          zipBytes: incompatibleZip,
        ),
        throwsA(isA<IncompatibleAppVersionException>()),
      );
      expect(await storage.hasLibraryCard('future_card'), isFalse);

      // 2. Save a Parent Studio card in Bucket 2
      await storage.saveParentStudioCard(
        cardId: 'studio_1',
        files: {'index.html': utf8.encode('<html>Parent Card</html>')},
      );
      expect(await storage.hasParentStudioCard('studio_1'), isTrue);

      // 3. Bucket 2 cap enforcement does NOT touch Bucket 1
      await expectLater(
        storage.saveParentStudioCard(
          cardId: 'studio_huge',
          files: {'big.bin': List<int>.filled(4096, 1)},
        ),
        throwsA(isA<StorageCapExceededException>()),
      );

      // 4. Install 3 library cards into Bucket 1 (max 2 cards) -> LRU evicts oldest viewed
      final t1 = DateTime(2026, 1, 1, 10, 0);
      final t2 = DateTime(2026, 1, 1, 10, 5);
      final t3 = DateTime(2026, 1, 1, 10, 10);
      final t4 = DateTime(2026, 1, 1, 10, 15);

      await storage.installLibraryBundleZip(
        cardId: 'lib_a',
        zipBytes: _makeCardZip(htmlContent: '<html>A</html>'),
        now: t1,
      );
      await storage.installLibraryBundleZip(
        cardId: 'lib_b',
        zipBytes: _makeCardZip(htmlContent: '<html>B</html>'),
        now: t2,
      );
      // Mark lib_a as viewed MORE recently than lib_b, so lib_b is LRU
      await storage.markLibraryCardViewed('lib_a', now: t3);

      final evicted = await storage.installLibraryBundleZip(
        cardId: 'lib_c',
        zipBytes: _makeCardZip(htmlContent: '<html>C</html>'),
        now: t4,
      );

      expect(evicted, equals(['lib_b']));
      expect(await storage.hasLibraryCard('lib_a'), isTrue);
      expect(await storage.hasLibraryCard('lib_b'), isFalse);
      expect(await storage.hasLibraryCard('lib_c'), isTrue);

      // Bucket 2 must be completely untouched by Bucket 1 LRU eviction!
      expect(await storage.hasParentStudioCard('studio_1'), isTrue);
    });
  });
}
