import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/engine/ladder_gate.dart';
import 'package:your_tiny_syllabus/engine/presentation_engine.dart';
import 'package:your_tiny_syllabus/models/app_settings.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/models/learning_card.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_provider.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_client.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_manager.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_models.dart';
import 'package:your_tiny_syllabus/services/library_packs/pack_checks.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';

final _now = DateTime(2026, 12, 17);

LearningCard _card(
  String id, {
  String topic = 'animals',
  List<String> languages = const ['en'],
  String? rung,
  int? level,
  List<String> needs = const [],
}) {
  return LearningCard(
    id: id,
    title: id,
    topic: topic,
    languages: languages,
    minAge: 2,
    maxAge: 8,
    status: CardReviewStatus.reviewed,
    source: CardSourceBucket.library,
    ladderRungId: rung,
    ladderLevel: level,
    ladderNeeds: needs,
  );
}

KidProfile _kid({
  int age = 3,
  Set<String> hidden = const {},
  Map<String, Set<String>> hiddenLangs = const {},
  Set<String> topics = const {'animals'},
  Map<String, double> weights = const {'en': 100, 'zh-TW': 0, 'es': 0},
}) {
  return KidProfile(
    id: 'kid_guard',
    name: 'Guard Kid',
    avatar: '🐮',
    birthday: DateTime(_now.year - age, 1, 1),
    languageWeights: weights,
    enabledTopics: topics,
    hiddenCardIds: hidden,
    hiddenCardLanguages: hiddenLangs,
  );
}

Set<String> _served(KidProfile kid, List<LearningCard> catalog,
    {Set<String> pending = const {}}) {
  return PresentationEngine(random: Random(3))
      .buildQueue(
        profile: kid,
        catalog: catalog,
        count: 20,
        now: _now,
        pendingLadderRungs: pending,
      )
      .map((p) => p.card.id)
      .toSet();
}

class _Wifi implements NetworkConnectivityChecker {
  @override
  Future<bool> isOnWifi() async => true;
}

void main() {
  group('Hidden prerequisites count as met', () {
    final catalog = [
      _card('cow_moo', rung: 'cow-milk', level: 3),
      _card('cow_stand', rung: 'cow-stand', level: 3, needs: ['cow-milk']),
      _card('cow_stomach', rung: 'cow-stomach', level: 4, needs: ['cow-stand']),
    ];

    test('a visible prerequisite still holds the next rung back', () {
      expect(_served(_kid(), catalog), isNot(contains('cow_stand')));
    });

    test('hiding the only card on a rung opens the rung above it', () {
      final served = _served(_kid(hidden: {'cow_moo'}), catalog);
      expect(served, isNot(contains('cow_moo')));
      expect(served, contains('cow_stand'));
      // Only the hidden rung is waived; the rung above still needs cow-stand.
      expect(served, isNot(contains('cow_stomach')));
    });

    test('hiding the prerequisite in every language the child hears counts', () {
      final multi = [
        _card('moo_bi', rung: 'cow-milk', level: 3, languages: ['en', 'es']),
        _card('stand', rung: 'cow-stand', level: 3, needs: ['cow-milk']),
      ];
      // English hidden, Spanish switched off: the child can never see it.
      final kid = _kid(hiddenLangs: {
        'moo_bi': {'en'},
      });
      expect(_served(kid, multi), contains('stand'));
      // Spanish switched on: the prerequisite is reachable again, so it gates.
      final bilingual = _kid(
        hiddenLangs: {
          'moo_bi': {'en'},
        },
        weights: const {'en': 50, 'zh-TW': 0, 'es': 50},
      );
      expect(_served(bilingual, multi), isNot(contains('stand')));
    });

    test('another visible card on the same rung keeps the gate', () {
      final twoCarriers = [
        _card('moo_a', rung: 'cow-milk', level: 3),
        _card('moo_b', rung: 'cow-milk', level: 3),
        _card('stand', rung: 'cow-stand', level: 3, needs: ['cow-milk']),
      ];
      expect(_served(_kid(hidden: {'moo_a'}), twoCarriers),
          isNot(contains('stand')));
      expect(_served(_kid(hidden: {'moo_a', 'moo_b'}), twoCarriers),
          contains('stand'));
    });

    test('a prerequisite whose topic is switched off counts as met', () {
      final crossTopic = [
        _card('count_cows', topic: 'numbers', rung: 'count-3', level: 3),
        _card('cow_herd', rung: 'cow-herd', level: 3, needs: ['count-3']),
      ];
      expect(_served(_kid(), crossTopic), contains('cow_herd'));
      expect(_served(_kid(topics: {'animals', 'numbers'}), crossTopic),
          isNot(contains('cow_herd')));
    });

    test('LadderGate.unmetNeeds drops hidden rungs', () {
      final gate = LadderGate(catalog);
      expect(gate.unmetNeeds(catalog[1], _kid(), 3), ['cow-milk']);
      expect(gate.unmetNeeds(catalog[1], _kid(hidden: {'cow_moo'}), 3), isEmpty);
    });
  });

  group('Missing prerequisites never wedge the feed', () {
    final orphan = [
      _card('stand', rung: 'cow-stand', level: 3, needs: ['cow-milk']),
    ];

    test('a rung no pack ships is treated as met', () {
      expect(_served(_kid(), orphan), contains('stand'));
    });

    test('a rung a pack still ships waits for the download', () {
      expect(_served(_kid(), orphan, pending: {'cow-milk'}), isEmpty);
    });
  });

  group('Pack manager: shipped rungs and series_total', () {
    late Directory tempDir;
    late InMemoryLibraryPackClient client;
    late LibraryPackManager manager;

    Map<String, dynamic> index(List<String> packIds) => {
          'schema_version': 1,
          'generated_at': '2026-12-17T00:00:00Z',
          'packs': [
            for (final id in packIds)
              {
                'pack_id': id,
                'version': 1,
                'title': id,
                'topic': 'animals',
                'languages': ['en'],
                'min_age': 2,
                'max_age': 8,
                'manifest_path': '$id/manifest.json',
              },
          ],
        };

    Map<String, dynamic> descriptor(String id, String pack,
            {Map<String, dynamic>? extra}) =>
        {
          'id': id,
          'state': 'library',
          'title': id,
          'topic': 'animals',
          'languages': ['en'],
          'min_age': 2,
          'max_age': 8,
          'estimated_seconds': 60,
          'bundle_path': '$pack/cards/$id.zip',
          ...?extra,
        };

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('yts_ladder_guard_');
      final storage = OfflineStorageManager(
        rootDir: Directory('${tempDir.path}/buckets'),
        currentAppVersion: '1.0.0',
      );
      await storage.initialize();
      client = InMemoryLibraryPackClient();
      manager = LibraryPackManager(
        storage: storage,
        httpClient: client,
        stateDir: Directory('${tempDir.path}/state'),
        connectivityChecker: _Wifi(),
        baseUrl: 'https://yourtinysyllabus.app/packs',
      );
      await manager.initialize();
      client.seedJson('/packs/index.json', index(['cows_v1']));
      client.seedJson('/packs/cows_v1/manifest.json', {
        'pack_id': 'cows_v1',
        'version': 1,
        'generated_at': '2026-12-17T00:00:00Z',
        'cards': [
          descriptor('cow_moo', 'cows_v1', extra: {
            'ladder': {'id': 'cow-milk', 'level': 3, 'needs': []},
          }),
        ],
      });
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('rungs from read manifests are pending until hidden or retired',
        () async {
      // Zero-minute target: reads the index and manifests, downloads nothing.
      await manager.syncAndRefillBuffer(
        profile: _kid(),
        targetDuration: OfflineBankDuration.min15,
        maxDownloadsThisPass: 0,
      );
      expect(manager.shippedLadderRungsFor(_kid()), {'cow-milk'});
      expect(manager.shippedLadderRungsFor(_kid(hidden: {'cow_moo'})), isEmpty);

      client.seedJson('/packs/index.json', index(const []), etag: 'e2');
      await manager.syncAndRefillBuffer(
        profile: _kid(),
        targetDuration: OfflineBankDuration.min15,
        maxDownloadsThisPass: 0,
      );
      expect(manager.shippedLadderRungsFor(_kid()), isEmpty);
    });

    test('a manifest without series_total gets the highest series_index', () {
      final manifest = LibraryPackManifest.fromJson({
        'pack_id': 'p',
        'version': 1,
        'generated_at': '2026-12-17T00:00:00Z',
        'cards': [
          for (var i = 1; i <= 3; i++)
            descriptor('ep$i', 'p',
                extra: {'series_id': 'farm_day', 'series_index': i}),
          descriptor('other', 'p',
              extra: {'series_id': 'kept', 'series_index': 1, 'series_total': 5}),
        ],
      });
      expect(manifest.cards.take(3).map((c) => c.seriesTotal), [3, 3, 3]);
      expect(manifest.cards.last.seriesTotal, 5);
      // And progress resets after the last episode with the filled total.
      final kid = _kid().recordSeriesProgress('farm_day', 3,
          seriesTotal: manifest.cards[2].seriesTotal);
      expect(kid.seriesProgress['farm_day'], 0);
    });
  });

  group('Pack export checks', () {
    Map<String, dynamic> c(String id,
            {String? rung, List<String> needs = const [], Map<String, dynamic>? extra}) =>
        {
          'id': id,
          'state': 'library',
          'age_range': '3-5',
          if (rung != null) 'ladder': {'id': rung, 'level': 3, 'needs': needs},
          ...?extra,
        };

    test('prerequisites in the same or an earlier pack pass', () {
      final problems = checkPacks([
        (packId: 'p1', cards: [c('moo', rung: 'cow-milk')]),
        (
          packId: 'p2',
          cards: [
            c('stand', rung: 'cow-stand', needs: ['cow-milk']),
            c('stomach', rung: 'cow-stomach', needs: ['cow-stand']),
            c('ep1', extra: {'series_id': 's', 'series_index': 1, 'series_total': 2}),
            c('ep2', extra: {'series_id': 's', 'series_index': 2, 'series_total': 2}),
          ]
        ),
      ]);
      expect(problems, isEmpty);
    });

    test('a later-pack or unshipped prerequisite and a missing series_total fail',
        () {
      final problems = checkPacks([
        (
          packId: 'p1',
          cards: [
            c('stand', rung: 'cow-stand', needs: ['cow-milk']),
            c('herd', rung: 'cow-herd', needs: ['count-3']),
            c('ep1', extra: {'series_id': 's', 'series_index': 1}),
            // Unapproved cards neither ship rungs nor get checked.
            {'id': 'draft', 'state': 'in_review_2', 'ladder': {'id': 'count-3'}},
          ]
        ),
        (packId: 'p2', cards: [c('moo', rung: 'cow-milk')]),
      ]).map((p) => p.toString()).toList();
      expect(problems, [
        'p1/stand: needs rung "cow-milk", which only ships in a later pack',
        'p1/herd: needs rung "count-3", which no pack ships',
        'p1/ep1: series "s" episode has no series_total',
      ]);
    });
  });
}
