import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/core/transition_timer_engine.dart';
import 'package:your_tiny_syllabus/engine/presentation_engine.dart';
import 'package:your_tiny_syllabus/models/app_settings.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/models/learning_card.dart';
import 'package:your_tiny_syllabus/models/parent_studio_card.dart';
import 'package:your_tiny_syllabus/models/taxonomy.dart';
import 'package:your_tiny_syllabus/models/transition_timer_models.dart';
import 'package:your_tiny_syllabus/player/card_bridge.dart';
import 'package:your_tiny_syllabus/player/card_feed_view.dart';
import 'package:your_tiny_syllabus/player/voice_player.dart';
import 'package:your_tiny_syllabus/player/webview_card_pool.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_provider.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_client.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_manager.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_models.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_source.dart';
import 'package:your_tiny_syllabus/services/library_packs/pack_checks.dart';
import 'package:your_tiny_syllabus/services/library_packs/taxonomy_tile_cache.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';
import 'package:your_tiny_syllabus/storage/parent_studio_repository.dart';
import 'package:your_tiny_syllabus/studio/studio_media_services.dart';
import 'package:your_tiny_syllabus/ui/gate/parent_gate.dart';
import 'package:your_tiny_syllabus/ui/shell/topic_picker_view.dart';
import 'package:your_tiny_syllabus/ui/studio/photo_studio_screen.dart';

class _ToggleWifiChecker implements NetworkConnectivityChecker {
  _ToggleWifiChecker({required this.online});
  bool online;

  @override
  Future<bool> isOnWifi() async => online;
}

/// Minimal valid 1x1 WebP binary header (RIFF....WEBP + VP8L) with optional
/// ANIM chunk for animated WebP container validation tests.
Uint8List _syntheticWebp({required bool animated, int padByte = 0x00}) {
  final payload = animated
      ? <int>[
          ...ascii.encode('VP8X'),
          10, 0, 0, 0, 0x02, 0, 0, 0, 0, 0, 0, 0, 0, 0,
          ...ascii.encode('ANIM'),
          6, 0, 0, 0, 0, 0, 0, 0, 0, 0,
          padByte,
        ]
      : <int>[
          ...ascii.encode('VP8L'),
          8, 0, 0, 0, 0x2F, 0, 0, 0, 0, 0, 0, padByte,
        ];
  final riffSize = 4 + payload.length;
  return Uint8List.fromList([
    ...ascii.encode('RIFF'),
    riffSize & 0xFF,
    (riffSize >> 8) & 0xFF,
    (riffSize >> 16) & 0xFF,
    (riffSize >> 24) & 0xFF,
    ...ascii.encode('WEBP'),
    ...payload,
  ]);
}

List<int> _makeLibraryZip({
  required String cardId,
  required String versionTag,
  String state = 'library',
  List<int> ageSet = const [2, 3, 4, 5],
}) {
  final html = utf8.encode('<!doctype html><html><body>$cardId-$versionTag</body></html>');
  final manifest = utf8.encode(jsonEncode({
    'id': cardId,
    'state': state,
    'age_set': ageSet,
    'min_age': ageSet.first,
    'max_age': ageSet.last,
    'age_range': '${ageSet.first}-${ageSet.last}',
  }));
  final archive = Archive()
    ..addFile(ArchiveFile('index.html', html.length, html))
    ..addFile(ArchiveFile('manifest.json', manifest.length, manifest));
  return ZipEncoder().encode(archive);
}

void main() {
  group('1. Two-axis taxonomy parsing, backward compatibility & pack checks', () {
    test('PackTaxonomy.defaults defines all 10 topics and 14 game types with trilingual labels and Zhuyin', () {
      expect(PackTaxonomy.defaults.topics.length, 10);
      expect(
        PackTaxonomy.defaults.topics.map((t) => t.id).toList(),
        PackTaxonomy.allTopicIds,
      );
      expect(PackTaxonomy.defaults.gameTypes.length, 14);
      expect(
        PackTaxonomy.defaults.gameTypes.map((g) => g.id).toList(),
        PackTaxonomy.allGameTypeIds,
      );

      for (final item in [
        ...PackTaxonomy.defaults.topics,
        ...PackTaxonomy.defaults.gameTypes,
      ]) {
        expect(item.labels['en'], isNotEmpty, reason: item.id);
        expect(item.labels['zh-TW'], isNotEmpty, reason: item.id);
        expect(item.labels['es'], isNotEmpty, reason: item.id);
        expect(item.zhuyin, isNotEmpty, reason: item.id);
        expect(item.bgColorHex, matches(RegExp(r'^#[0-9A-Fa-f]{6}$')));
        expect(item.accentColorHex, matches(RegExp(r'^#[0-9A-Fa-f]{6}$')));
        expect(item.tileAnimated, startsWith('tiles/'));
        expect(item.tilePoster, startsWith('tiles/'));
      }

      // allow_empty slots match -v2/content/taxonomy.json.
      expect(PackTaxonomy.defaults.topicById('safety')!.allowEmpty, isTrue);
      expect(PackTaxonomy.defaults.topicById('dinosaurs')!.allowEmpty, isTrue);
      expect(PackTaxonomy.defaults.topicById('early_words')!.allowEmpty, isTrue);
      expect(
        PackTaxonomy.defaults.gameTypeById('play_instrument')!.allowEmpty,
        isTrue,
      );
    });

    test('LibraryPackIndex & LearningCard parse topics[], game_types[], primary_topic, and taxonomy block while preserving legacy family/topic checks', () {
      final validSha = 'a' * 64;
      final validPosterSha = 'b' * 64;
      final indexJson = <String, dynamic>{
        'schema_version': 1,
        'generated_at': '2026-12-31T00:00:00Z',
        'base_url': 'https://yourtinysyllabus.app/packs',
        'graduation_policy': {'enabled': false},
        'taxonomy': {
          'schema_version': 1,
          'legacy_topic_map': PackTaxonomy.defaultLegacyTopicMap,
          'topics': [
            {
              'id': 'how_things_work',
              'labels': {
                'en': 'How Things Work',
                'zh-TW': '萬物原理',
                'es': 'Cómo funciona',
              },
              'zy': 'ㄨㄢˋ ㄨˋ ㄩㄢˊ ㄌㄧˇ',
              'bg_color': '#E3EFFB',
              'accent_color': '#2B6CB0',
              'allow_empty': false,
              'tile_animated': 'tiles/topic-how_things_work.webp',
              'sha256': validSha,
              'bytes': 1234,
              'tile_poster': 'tiles/topic-how_things_work-poster.webp',
              'poster_sha256': validPosterSha,
              'poster_bytes': 456,
            },
          ],
          'game_types': [
            {
              'id': 'memory',
              'labels': {
                'en': 'Memory Flip',
                'zh-TW': '翻牌記憶',
                'es': 'Memoria',
              },
              'zy': 'ㄈㄢ ㄆㄞˊ ㄐㄧˋ ㄧˋ',
              'bg_color': '#E8ECFF',
              'accent_color': '#4F46E5',
              'allow_empty': false,
              'tile_animated': 'tiles/game-memory.webp',
              'sha256': validSha,
              'bytes': 2345,
              'tile_poster': 'tiles/game-memory-poster.webp',
              'poster_sha256': validPosterSha,
              'poster_bytes': 567,
            },
          ],
        },
        'packs': [],
      };

      expect(checkIndexMetadata(indexJson), isEmpty);
      final parsedIndex = LibraryPackIndex.fromJson(indexJson);
      expect(parsedIndex.taxonomy, isNotNull);
      final htw = parsedIndex.taxonomy!.topicById('how_things_work')!;
      expect(htw.labelFor('zh-TW'), '萬物原理');
      expect(htw.labelFor('es'), 'Cómo funciona');
      expect(htw.sha256, validSha);
      expect(htw.bytes, 1234);
      expect(htw.posterSha256, validPosterSha);
      expect(htw.posterBytes, 456);

      // Unsafe tile path & bad sha256 rejected by checkIndexMetadata.
      final badIndex = {
        'taxonomy': {
          'schema_version': 1,
          'topics': [
            {
              'id': 'nature',
              'labels': {'en': 'Nature', 'zh-TW': '自然', 'es': 'Naturaleza'},
              'tile_animated': '../evil.webp',
              'sha256': 'not-a-hash',
            },
          ],
          'game_types': [
            {
              'id': 'memory',
              'labels': {'en': 'Memory', 'zh-TW': '記憶', 'es': 'Memoria'},
            },
          ],
        },
      };
      expect(checkIndexMetadata(badIndex).length, greaterThanOrEqualTo(2));

      // Card parity accepts valid legacy + two-axis fields and flags mismatches.
      expect(
        checkV2PackParity('lib_machines_v1', {
          'id': '67-gear-train',
          'family': 'machines',
          'topic': 'nature',
          'topics': ['how_things_work'],
          'primary_topic': 'how_things_work',
          'game_types': ['puzzle_action'],
        }),
        isEmpty,
      );
      expect(
        checkV2PackParity('lib_machines_v1', {
          'id': '67-gear-train',
          'family': 'machines',
          'topic': 'nature',
          'topics': ['how_things_work'],
          'primary_topic': 'nature',
          'game_types': ['not_a_game'],
        }),
        hasLength(2),
      );

      // Round-trip through PackCardDescriptor & LearningCard.
      final desc = PackCardDescriptor.fromJson({
        'id': '67-gear-train',
        'state': 'library',
        'title': 'The Missing Gear',
        'topic': 'nature',
        'family': 'machines',
        'topics': ['how_things_work'],
        'primary_topic': 'how_things_work',
        'game_types': ['puzzle_action'],
        'interactive_gestures': ['crank'],
        'age_set': [3, 4, 5],
        'bundle_path': 'lib_machines_v1/cards/67-gear-train_12345678.zip',
      });
      final card = desc.toLearningCard();
      expect(card.topics, ['how_things_work']);
      expect(card.primaryTopic, 'how_things_work');
      expect(card.gameTypes, ['puzzle_action']);
      expect(card.interactiveGestures, ['crank']);
      // Mechanical card in how_things_work must NOT match nature topic filter.
      expect(card.matchesTopic('how_things_work'), isTrue);
      expect(card.matchesTopic('nature'), isFalse);
      expect(card.matchesGameType('puzzle_action'), isTrue);
      expect(card.matchesGameType('memory'), isFalse);
    });

    test('PresentationEngine filters by canonical topic and game type without leaking mechanical cards into nature', () {
      final profile = KidProfile(
        id: 'kid_1',
        name: 'Leo',
        avatar: '🦁',
        birthday: DateTime(2022, 6, 1),
      );
      final engine = PresentationEngine(random: Random(4));
      final now = DateTime(2026, 12, 31);

      final natureQueue = engine.buildQueue(
        profile: profile,
        catalog: LearningCard.bundledSamples,
        topicFilter: 'nature',
        now: now,
      );
      expect(natureQueue, isNotEmpty);
      expect(
        natureQueue.any((e) => e.card.id == '67-gear-train'),
        isFalse,
      );

      final machinesQueue = engine.buildQueue(
        profile: profile,
        catalog: LearningCard.bundledSamples,
        topicFilter: 'how_things_work',
        now: now,
      );
      expect(machinesQueue, isNotEmpty);
      expect(
        machinesQueue.any((e) => e.card.id == '67-gear-train'),
        isTrue,
      );

      final memoryQueue = engine.buildQueue(
        profile: profile,
        catalog: LearningCard.bundledSamples,
        gameTypeFilter: 'memory',
        now: now,
      );
      expect(memoryQueue, isNotEmpty);
      expect(
        memoryQueue.every((e) => e.card.gameTypes.contains('memory')),
        isTrue,
      );
    });
  });

  group('2. TaxonomyTileCache SHA-256 verification & TopicPickerView', () {
    test('verifies WebP magic, ANIM chunk, byte length, and SHA-256; rejects bad bytes/hash/paths', () async {
      final tmp = await Directory.systemTemp.createTemp('yts_tile_cache_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final goodAnim = _syntheticWebp(animated: true, padByte: 1);
      final goodPoster = _syntheticWebp(animated: false, padByte: 2);
      final goodAnimSha = sha256.convert(goodAnim).toString();
      final goodPosterSha = sha256.convert(goodPoster).toString();

      expect(
        TaxonomyTileCache.verifyTileBytes(
          goodAnim,
          expectedSha256: goodAnimSha,
          expectedBytes: goodAnim.length,
          requireAnimated: true,
        ),
        isNull,
      );
      // Static WebP fails requireAnimated check.
      expect(
        TaxonomyTileCache.verifyTileBytes(
          goodPoster,
          expectedSha256: goodPosterSha,
          expectedBytes: goodPoster.length,
          requireAnimated: true,
        ),
        isNotNull,
      );
      // Bad SHA-256 rejected.
      expect(
        TaxonomyTileCache.verifyTileBytes(
          goodAnim,
          expectedSha256: '0' * 64,
          expectedBytes: goodAnim.length,
        ),
        isNotNull,
      );
      // Bad byte length rejected.
      expect(
        TaxonomyTileCache.verifyTileBytes(
          goodAnim,
          expectedSha256: goodAnimSha,
          expectedBytes: goodAnim.length + 5,
        ),
        isNotNull,
      );

      final client = InMemoryLibraryPackClient()
        ..seedBytes('/packs/tiles/topic-nature.webp', goodAnim)
        ..seedBytes('/packs/tiles/topic-nature-poster.webp', goodPoster)
        ..seedBytes('/packs/tiles/topic-math.webp', _syntheticWebp(animated: true, padByte: 9));
      final tax = PackTaxonomy(
        topics: [
          TaxonomyItem(
            id: 'nature',
            labels: const {'en': 'Nature & Animals', 'zh-TW': '自然動物', 'es': 'Naturaleza y animales'},
            zhuyin: 'ㄗˋ ㄖㄢˊ ㄉㄨㄥˋ ㄨˋ',
            tileAnimated: 'tiles/topic-nature.webp',
            sha256: goodAnimSha,
            bytes: goodAnim.length,
            tilePoster: 'tiles/topic-nature-poster.webp',
            posterSha256: goodPosterSha,
            posterBytes: goodPoster.length,
          ),
          TaxonomyItem(
            id: 'math',
            labels: const {'en': 'Math', 'zh-TW': '趣味數學', 'es': 'Matemáticas'},
            tileAnimated: 'tiles/topic-math.webp',
            sha256: 'f' * 64,
            bytes: 100,
          ),
        ],
      );

      final cache = TaxonomyTileCache(stateDir: tmp);
      final source = const LibraryPackSourceConfig(
        manifestUrl: 'https://yourtinysyllabus.app/packs/index.json',
      ).resolve();
      final failures = await cache.syncTiles(
        tax,
        source: source,
        httpClient: client,
      );
      expect(failures.keys, contains('tiles/topic-math.webp'));
      expect(failures.keys, isNot(contains('tiles/topic-nature.webp')));

      final natureFiles = cache.resolveTileFiles(tax.topicById('nature')!);
      expect(natureFiles.animatedFile, isNotNull);
      expect(natureFiles.posterFile, isNotNull);
      expect(cache.resolveTileFiles(tax.topicById('math')!).animatedFile, isNull);
    });

    testWidgets('TopicPickerView renders 10 topics, 14 game types, Zhuyin, reduced-motion poster fallback, and allow_empty slots', (tester) async {
      final tmp = (await tester
          .runAsync(() => Directory.systemTemp.createTemp('yts_picker_tiles_')))!;
      addTearDown(() async {
        try {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        } catch (_) {}
      });
      final animFile = File('${tmp.path}/topic-nature.webp')
        ..writeAsBytesSync(_syntheticWebp(animated: true));
      final posterFile = File('${tmp.path}/topic-nature-poster.webp')
        ..writeAsBytesSync(_syntheticWebp(animated: false));

      String? pickedTopic;
      String? pickedGame;

      Widget buildPicker({
        required bool disableAnimations,
        required String lang,
      }) {
        return MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: disableAnimations),
            child: Scaffold(
              body: TopicPickerView(
                enabledTopics: PackTaxonomy.allTopicIds.toSet(),
                languageCode: lang,
                showZhuyin: true,
                topicCardCounts: const {'dinosaurs': 0, 'nature': 5},
                gameTypeCardCounts: const {'play_instrument': 0, 'memory': 4},
                resolveTileFiles: (item) => item.id == 'nature'
                    ? TaxonomyTileFiles(
                        animatedFile: animFile,
                        posterFile: posterFile,
                      )
                    : null,
                onTopicSelected: (t) => pickedTopic = t,
                onGameTypeSelected: (g) => pickedGame = g,
                onPlayAll: () {},
              ),
            ),
          ),
        );
      }

      // 1. Animated mode in zh-TW with Zhuyin + Soon badge on empty allow_empty slot.
      await tester.pumpWidget(buildPicker(disableAnimations: false, lang: 'zh-TW'));
      await tester.pump();
      expect(find.byKey(const ValueKey('tile-animated-nature')), findsOneWidget);
      expect(find.byKey(const ValueKey('tile-poster-nature')), findsOneWidget);
      expect(find.text('自然動物'), findsOneWidget);
      expect(find.text('ㄗˋ ㄖㄢˊ ㄉㄨㄥˋ ㄨˋ'), findsOneWidget);

      // Scroll to dinosaurs allow_empty=true slot and confirm no crash + localized Soon label.
      final dinoTile = find.byKey(const ValueKey('picker-topic-dinosaurs'));
      await tester.scrollUntilVisible(
        dinoTile,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(dinoTile, findsOneWidget);
      expect(find.text('敬請期待'), findsOneWidget);
      await tester.tap(dinoTile);
      expect(pickedTopic, 'dinosaurs');

      // Switch to Games tab and verify 14 game types browsable.
      await tester.tap(find.byKey(const ValueKey('picker-axis-games')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('picker-game-memory')));
      expect(pickedGame, 'memory');

      // 2. Reduced motion mode strictly paints static poster (no animated WebP widget).
      await tester.tap(find.byKey(const ValueKey('picker-axis-topics')));
      await tester.pumpAndSettle();
      await tester.pumpWidget(buildPicker(disableAnimations: true, lang: 'en'));
      await tester.pump();
      expect(find.byKey(const ValueKey('tile-animated-nature')), findsNothing);
      expect(find.byKey(const ValueKey('tile-poster-nature')), findsOneWidget);
    });
  });

  group('3. lib_transition_v1 isolation & transition/role alias round-trip', () {
    test('transition/role aliases and estimated_duration_sec round-trip while staying excluded from normal feed', () {
      final card = LearningCard.fromJson({
        'id': 'ag-lights-out-room',
        'state': 'library',
        'title': 'Lights Out',
        'topic': 'motor_skills',
        'family': 'transition',
        'pack_id': 'lib_transition_v1',
        'transition': 'bedtime',
        'role': 'wind_down',
        'estimated_duration_sec': 25,
        'age_set': [2, 3, 4, 5],
      });
      final roundTrip = LearningCard.fromJson(card.toJson());
      expect(roundTrip.transitionCategory, TransitionCategory.bedtime);
      expect(roundTrip.transitionModes, [TransitionCategory.bedtime]);
      expect(roundTrip.transitionRole, TransitionCardRole.windDown);
      expect(roundTrip.estimatedDurationSec, 25);
      expect(roundTrip.isExcludedFromNormalFeed, isTrue);

      final picked = TransitionTimerEngine.pickTransitionCard(
        catalog: [roundTrip],
        role: TransitionCardRole.windDown,
        category: TransitionCategory.bedtime,
      );
      expect(picked?.id, 'ag-lights-out-room');
    });
  });

  group('4. Kids Zone Next Card, top-left Play/Pause & hidden Replay button', () {
    testWidgets('Next Card clears InteractiveDragGuard locks & advances; Play/Pause is top-left clear of Parent Gate and freezes touches per card', (tester) async {
      final bridge =
          StreamController<({int pageIndex, CardBridgeMessage message})>.broadcast();
      addTearDown(bridge.close);
      final voice = VoicePlayer();
      addTearDown(voice.dispose);
      CardFeedController? controller;
      final pauseEvents = <bool>[];

      final items = [
        FeedCardItem(
          cardId: 'drag_card_1',
          title: 'Drag Card 1',
          languageCode: 'en',
          url: Uri.parse('http://127.0.0.1:9999/drag_1/index.html'),
          interactiveGestures: const ['drag'],
        ),
        FeedCardItem(
          cardId: 'tap_card_2',
          title: 'Tap Card 2',
          languageCode: 'en',
          url: Uri.parse('http://127.0.0.1:9999/tap_2/index.html'),
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              fit: StackFit.expand,
              children: [
                CardFeedView(
                  items: items,
                  voicePlayer: voice,
                  debugBridgeStream: bridge.stream,
                  onPauseChanged: pauseEvents.add,
                  onControllerReady: (c) => controller = c,
                ),
                ParentGateHoldCorner(onHoldComplete: () {}),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      final playPauseBtn = find.byKey(const ValueKey('kid-feed-play-pause-btn'));
      final nextCardBtn = find.byKey(const ValueKey('kid-feed-next-card-btn'));
      final gateRect = tester.getRect(find.byType(ParentGateHoldCorner));
      final playPauseRect = tester.getRect(playPauseBtn);

      // Play/Pause sits top-left, completely clear of top-right Parent Gate.
      expect(playPauseRect.left, lessThan(80));
      expect(playPauseRect.top, lessThan(80));
      expect(playPauseRect.overlaps(gateRect), isFalse);

      // Tapping Play/Pause freezes active card touches and keeps page swipeable.
      await tester.tap(playPauseBtn);
      await tester.pump();
      expect(controller!.isPaused, isTrue);
      expect(pauseEvents.last, isTrue);
      expect(
        tester
            .widget<IgnorePointer>(
              find.byKey(const ValueKey('kid-feed-card-touch-gate-0')),
            )
            .ignoring,
        isTrue,
      );

      // Trigger a bridge swipe lock, then verify Next Card clears it and advances cleanly.
      bridge.add((
        pageIndex: 0,
        message: CardBridgeMessage.parse('{"type":"lock_swipe"}'),
      ));
      await tester.pump();
      expect(controller!.isSwipeLocked, isTrue);

      await tester.tap(nextCardBtn);
      await tester.pumpAndSettle();

      expect(controller!.isSwipeLocked, isFalse);
      expect(controller!.isPaused, isFalse);
      expect(find.text('Tap Card 2'), findsOneWidget);
    });

    test('WebViewCardPool hook keeps .yts-replay hidden while preserving completion bridge', () {
      final js = WebViewCardPool.buildGestureAndAudioHookJs(
        isCurrent: true,
        isInteractiveCard: false,
        showZhuyin: true,
      );
      expect(js, contains("type: 'complete'"));
      expect(js, contains("el.style.display = 'none'"));
      expect(js, contains("el.style.visibility = 'hidden'"));
    });
  });

  group('5. PhotoStudioScreen sticker pass-through during Draw & Text', () {
    testWidgets('drags at (0.5, 0.5) draw a doodle instead of grabbing a centered sticker when Draw & Text is active', (tester) async {
      final tmp = (await tester
          .runAsync(() => Directory.systemTemp.createTemp('yts_sticker_pass_')))!;
      addTearDown(() async {
        try {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        } catch (_) {}
      });
      final storage = OfflineStorageManager(
        rootDir: tmp,
        parentStudioCapBytes: 50 * 1024 * 1024,
      );
      await tester.runAsync(storage.initialize);
      final repo = ParentStudioRepository(storage: storage);

      final draft = ParentStudioCardManifest(
        id: 'photo_sticker_passthrough',
        type: StudioCardType.photo,
        title: 'Sticker Test',
        createdAt: DateTime.utc(2026, 12, 31),
        recipientProfileIds: const ['all'],
        mediaFile: 'media.jpg',
      );
      final media = PickedStudioMedia(
        type: StudioCardType.photo,
        filename: 'test.jpg',
        bytes: Uint8List.fromList(List<int>.filled(256, 0xAA)),
      );
      ParentStudioCardManifest? saved;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () async {
                    saved = await Navigator.of(context)
                        .push<ParentStudioCardManifest>(
                      MaterialPageRoute(
                        builder: (_) => PhotoStudioScreen(
                          draftManifest: draft,
                          media: media,
                          repository: repo,
                        ),
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Add a centered sticker at (0.5, 0.5).
      await tester.tap(find.text('Stickers'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('add-sticker-crown')));
      await tester.pumpAndSettle();

      final stickerGateInStickerMode = tester.widget<IgnorePointer>(
        find.byKey(const ValueKey('sticker-pointer-gate-stk_1')),
      );
      expect(stickerGateInStickerMode.ignoring, isFalse);

      // Switch to Draw & Text: sticker must become non-interactive / pass-through.
      await tester.tap(find.text('Draw & Text'));
      await tester.pumpAndSettle();
      final stickerGateInDrawMode = tester.widget<IgnorePointer>(
        find.byKey(const ValueKey('sticker-pointer-gate-stk_1')),
      );
      expect(stickerGateInDrawMode.ignoring, isTrue);

      // Drag right across the centered sticker at (0.5, 0.5).
      final canvasCenter =
          tester.getCenter(find.byKey(const ValueKey('photo-studio-canvas')));
      await tester.dragFrom(canvasCenter, const Offset(60, 45));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('photo-studio-save-btn')));
      for (var i = 0; i < 40 && saved == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      expect(saved!.stickers.single.x, closeTo(0.5, 0.001));
      expect(saved!.stickers.single.y, closeTo(0.5, 0.001));
      expect(saved!.doodles, hasLength(1));
    });
  });

  group('6. Build-time packs URL & Wi-Fi-only recall / safety swap', () {
    test('default VPS packs URL resolves cleanly to https://yourtinysyllabus.app/packs/index.json', () {
      final resolved = const LibraryPackSourceConfig(
        manifestUrl: 'https://yourtinysyllabus.app/packs/index.json',
      ).resolve();
      expect(resolved.isRemote, isTrue);
      expect(
        resolved.indexUri.toString(),
        'https://yourtinysyllabus.app/packs/index.json',
      );
      expect(
        const LibraryPackSourceConfig().resolve().indexUri.toString(),
        'https://yourtinysyllabus.app/packs/index.json',
      );
    });

    test('safety-swapped 11-feathers-fur & 12-animal-homes honor Wi-Fi-only recall and replace ZIP in place when lifted even at bank cap', () async {
      final tmp = await Directory.systemTemp.createTemp('yts_safety_swap_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final storage = OfflineStorageManager(
        rootDir: tmp,
        libraryMaxCardsOverride: 2,
      );
      await storage.initialize();
      final client = InMemoryLibraryPackClient();
      final wifi = _ToggleWifiChecker(online: true);
      final manager = LibraryPackManager(
        storage: storage,
        httpClient: client,
        stateDir: Directory('${tmp.path}/state'),
        connectivityChecker: wifi,
        baseUrl: 'https://yourtinysyllabus.app/packs/index.json',
      );

      final profile = KidProfile(
        id: 'kid_swap',
        name: 'Ada',
        avatar: '🦊',
        birthday: DateTime(2022, 6, 1),
      );

      final old11 = _makeLibraryZip(cardId: '11-feathers-fur', versionTag: 'v1');
      final old12 = _makeLibraryZip(cardId: '12-animal-homes', versionTag: 'v1');
      final new11 = _makeLibraryZip(cardId: '11-feathers-fur', versionTag: 'v2');
      final new12 = _makeLibraryZip(cardId: '12-animal-homes', versionTag: 'v2');
      final old11Sha = sha256.convert(old11).toString();
      final old12Sha = sha256.convert(old12).toString();
      final new11Sha = sha256.convert(new11).toString();
      final new12Sha = sha256.convert(new12).toString();

      client.seedBytes('/packs/lib_nature_v1/cards/11_v1.zip', old11);
      client.seedBytes('/packs/lib_nature_v1/cards/12_v1.zip', old12);
      client.seedBytes('/packs/lib_nature_v1/cards/11_v2.zip', new11);
      client.seedBytes('/packs/lib_nature_v1/cards/12_v2.zip', new12);

      Map<String, dynamic> buildIndex({
        required List<Map<String, dynamic>> recalls,
      }) =>
          {
            'schema_version': 1,
            'generated_at': '2026-12-31T00:00:00Z',
            'base_url': 'https://yourtinysyllabus.app/packs',
            'packs': [
              {
                'pack_id': 'lib_nature_v1',
                'version': 1,
                'title': 'Nature & Animals',
                'topic': 'nature',
                'languages': ['en', 'zh-TW', 'es'],
                'min_age': 2,
                'max_age': 8,
                'manifest_path': 'lib_nature_v1/manifest.json',
              },
            ],
            'recalls': recalls,
          };

      Map<String, dynamic> buildManifest({
        required String path11,
        required String sha11,
        required String state11,
        required String path12,
        required String sha12,
        required String state12,
      }) =>
          {
            'schema_version': 1,
            'pack_id': 'lib_nature_v1',
            'version': 1,
            'generated_at': '2026-12-31T00:00:00Z',
            'cards': [
              {
                'id': '11-feathers-fur',
                'state': state11,
                'title': 'Feathers & Fur',
                'topic': 'nature',
                'topics': ['nature'],
                'game_types': ['sorting'],
                'age_set': [2, 3, 4, 5],
                'bundle_path': path11,
                'sha256': sha11,
              },
              {
                'id': '12-animal-homes',
                'state': state12,
                'title': 'Animal Homes',
                'topic': 'nature',
                'topics': ['nature'],
                'game_types': ['matching'],
                'age_set': [2, 3, 4, 5],
                'bundle_path': path12,
                'sha256': sha12,
              },
            ],
          };

      // Stage 1: download v1 of both cards (bank is now full at 2/2).
      client
        ..seedJson('/packs/index.json', buildIndex(recalls: const []), etag: 'e1')
        ..seedJson(
          '/packs/lib_nature_v1/manifest.json',
          buildManifest(
            path11: 'lib_nature_v1/cards/11_v1.zip',
            sha11: old11Sha,
            state11: 'library',
            path12: 'lib_nature_v1/cards/12_v1.zip',
            sha12: old12Sha,
            state12: 'library',
          ),
          etag: 'm1',
        );
      final r1 = await manager.syncAndRefillBuffer(
        profile: profile,
        targetDuration: OfflineBankDuration.min15,
      );
      expect(r1.downloadedCardIds, containsAll(['11-feathers-fur', '12-animal-homes']));

      // Stage 2: recall both off Wi-Fi -> ZERO network requests.
      client
        ..seedJson(
          '/packs/index.json',
          buildIndex(recalls: [
            {
              'card_id': '11-feathers-fur',
              'reason': 'safety',
              'note': 'Swapping for updated card.',
              'recalled_at': '2026-12-31',
            },
            {
              'card_id': '12-animal-homes',
              'reason': 'safety',
              'note': 'Swapping for updated card.',
              'recalled_at': '2026-12-31',
            },
          ]),
          etag: 'e2',
        )
        ..seedJson(
          '/packs/lib_nature_v1/manifest.json',
          buildManifest(
            path11: 'lib_nature_v1/cards/11_v1.zip',
            sha11: old11Sha,
            state11: 'returned_1',
            path12: 'lib_nature_v1/cards/12_v1.zip',
            sha12: old12Sha,
            state12: 'returned_1',
          ),
          etag: 'm2',
        );
      final requestsBeforeOffline = client.requestCount;
      wifi.online = false;
      final rOffline = await manager.syncAndRefillBuffer(
        profile: profile,
        targetDuration: OfflineBankDuration.min15,
      );
      expect(rOffline.skippedDueToOffline, isTrue);
      expect(client.requestCount, requestsBeforeOffline);

      // Reconnect Wi-Fi -> both recalled & quarantined.
      wifi.online = true;
      final rRecall = await manager.syncAndRefillBuffer(
        profile: profile,
        targetDuration: OfflineBankDuration.min15,
      );
      expect(rRecall.recalledCardIds, containsAll(['11-feathers-fur', '12-animal-homes']));
      expect(await storage.hasLibraryCard('11-feathers-fur'), isFalse);
      expect(storage.hasQuarantinedLibraryCard('11-feathers-fur'), isTrue);

      // Stage 3: lift recalls and publish swapped v2 ZIPs -> replaced in place at bank cap!
      client
        ..seedJson(
          '/packs/index.json',
          buildIndex(recalls: [
            {'card_id': '11-feathers-fur', 'reason': 'safety', 'lifted': true},
            {'card_id': '12-animal-homes', 'reason': 'safety', 'lifted': true},
          ]),
          etag: 'e3',
        )
        ..seedJson(
          '/packs/lib_nature_v1/manifest.json',
          buildManifest(
            path11: 'lib_nature_v1/cards/11_v2.zip',
            sha11: new11Sha,
            state11: 'library',
            path12: 'lib_nature_v1/cards/12_v2.zip',
            sha12: new12Sha,
            state12: 'library',
          ),
          etag: 'm3',
        );
      final rSwap = await manager.syncAndRefillBuffer(
        profile: profile,
        targetDuration: OfflineBankDuration.min15,
      );
      expect(rSwap.restoredCardIds, containsAll(['11-feathers-fur', '12-animal-homes']));
      expect(rSwap.downloadedCardIds, containsAll(['11-feathers-fur', '12-animal-homes']));
      final html11 = await File('${storage.libraryBucketDir.path}/11-feathers-fur/index.html').readAsString();
      final html12 = await File('${storage.libraryBucketDir.path}/12-animal-homes/index.html').readAsString();
      expect(html11, contains('11-feathers-fur-v2'));
      expect(html12, contains('12-animal-homes-v2'));
    });
  });
}
