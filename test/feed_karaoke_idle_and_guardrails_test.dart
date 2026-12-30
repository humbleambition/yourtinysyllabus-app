import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/core/kid_idle_controller.dart';
import 'package:your_tiny_syllabus/engine/presentation_engine.dart';
import 'package:your_tiny_syllabus/models/app_settings.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/models/learning_card.dart';
import 'package:your_tiny_syllabus/models/parent_studio_card.dart';
import 'package:your_tiny_syllabus/player/card_bridge.dart';
import 'package:your_tiny_syllabus/player/karaoke_highlighter.dart';
import 'package:your_tiny_syllabus/player/voice_player.dart';
import 'package:your_tiny_syllabus/player/webview_card_pool.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_models.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_provider.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_client.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_manager.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';
import 'package:your_tiny_syllabus/ui/gate/parent_gate.dart';
import 'package:your_tiny_syllabus/ui/gate/parent_gate_math.dart';
import 'package:your_tiny_syllabus/ui/parent/content_controls_tab.dart';
import 'package:your_tiny_syllabus/ui/parent/family_cloud_screen.dart';
import 'package:your_tiny_syllabus/ui/shell/sleepy_idle_overlay.dart';

List<int> _makeZipWithManifest({
  required Map<String, dynamic> manifestJson,
  String html = '<!doctype html><html><body>OK</body></html>',
}) {
  final htmlBytes = utf8.encode(html);
  final manifestBytes = utf8.encode(jsonEncode(manifestJson));
  final archive = Archive()
    ..addFile(ArchiveFile('index.html', htmlBytes.length, htmlBytes))
    ..addFile(
      ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
    );
  return ZipEncoder().encode(archive);
}

class _AlwaysWifiChecker implements NetworkConnectivityChecker {
  @override
  Future<bool> isOnWifi() async => true;
}

void main() {
  group('Fail-closed library & family approval gates', () {
    test('LearningCard.fromJson fails closed on unapproved state, unknown status, or unknown family approval', () {
      final inReview = LearningCard.fromJson({
        'id': 'c_review',
        'title': 'In Review',
        'topic': 'colors',
        'state': 'in_review_2',
      });
      expect(inReview.status, CardReviewStatus.draft);
      expect(inReview.isEligibleForFeed, isFalse);

      final archived = LearningCard.fromJson({
        'id': 'c_trashed',
        'title': 'Trashed',
        'topic': 'colors',
        'state': 'trashed',
      });
      expect(archived.status, CardReviewStatus.archived);
      expect(archived.isEligibleForFeed, isFalse);

      final unknownStatus = LearningCard.fromJson({
        'id': 'c_unknown_status',
        'title': 'Unknown Status',
        'topic': 'colors',
        'status': 'mystery_state',
      });
      expect(unknownStatus.status, CardReviewStatus.draft);
      expect(unknownStatus.isEligibleForFeed, isFalse);

      final unknownFamily = LearningCard.fromJson({
        'id': 'c_family_unknown',
        'title': 'Family Unknown',
        'topic': 'parent_studio',
        'source': 'parentStudio',
        'familyApprovalStatus': 'unrecognized',
      });
      expect(
        unknownFamily.familyApprovalStatus,
        FamilyCardApprovalStatus.pendingReview,
      );
      expect(unknownFamily.isEligibleForFeed, isFalse);

      final approvedLibrary = LearningCard.fromJson({
        'id': 'c_lib',
        'title': 'Library Ready',
        'topic': 'colors',
        'state': 'library',
      });
      expect(approvedLibrary.status, CardReviewStatus.reviewed);
      expect(approvedLibrary.isEligibleForFeed, isTrue);

      final noState = LearningCard.fromJson({
        'id': 'c_no_state',
        'title': 'No State',
        'topic': 'colors',
      });
      expect(noState.status, CardReviewStatus.draft);
      expect(noState.isEligibleForFeed, isFalse);
    });

    test('only the built-in core samples may omit state, and they are checked at build time', () {
      const removedStarterIds = {
        'card_en_colors',
        'card_zhtw_animals',
        'card_es_numbers',
        'card_drag_star',
      };
      final manifest = jsonDecode(
        File('assets/sample_cards/manifest.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final manifestById = <String, Map<String, dynamic>>{
        for (final entry in (manifest['cards'] as List).whereType<Map>())
          entry['id'].toString(): Map<String, dynamic>.from(entry),
      };

      expect(LearningCard.bundledSamples.length, 20);
      for (final sample in LearningCard.bundledSamples) {
        expect(removedStarterIds.contains(sample.id), isFalse, reason: sample.id);
        expect(sample.source, CardSourceBucket.bundledSample);
        expect(sample.status, CardReviewStatus.reviewed);
        expect(sample.ageSet, isNotNull, reason: sample.id);
        expect(
          LearningCard.isContiguous(sample.ageSet!),
          isTrue,
          reason: '${sample.id} age_set must be contiguous',
        );
        expect(sample.ageSet!.first, greaterThanOrEqualTo(2));
        expect(sample.ageSet!.last, lessThanOrEqualTo(8));

        final entry = manifestById[sample.id];
        expect(entry, isNotNull, reason: '${sample.id} missing from manifest');
        expect(entry!['state'], 'library', reason: sample.id);
        final zipFile = File('assets/sample_cards/${entry['bundle_path']}');
        expect(zipFile.existsSync(), isTrue, reason: '${sample.id} ZIP missing');
        final archive = ZipDecoder().decodeBytes(zipFile.readAsBytesSync());
        final names = {for (final f in archive) if (f.isFile) f.name};
        expect(names, contains('index.html'), reason: sample.id);
        expect(names, contains('manifest.json'), reason: sample.id);
        final zipManifestFile =
            archive.firstWhere((f) => f.isFile && f.name == 'manifest.json');
        final zipManifest = jsonDecode(
          utf8.decode(zipManifestFile.content as List<int>),
        ) as Map<String, dynamic>;
        expect(zipManifest['state'], 'library', reason: sample.id);

        final roundTrip = LearningCard.fromJson(
          sample.toJson()
            ..remove('status')
            ..remove('state'),
        );
        expect(roundTrip.isEligibleForFeed, isTrue, reason: sample.id);
      }
    });

    test('ParentStudioCardManifest.fromJson fails closed on unknown approval_status', () {
      final parsed = ParentStudioCardManifest.fromJson({
        'id': 'fam_1',
        'type': 'photo',
        'title': 'Mystery',
        'created_at': '2026-12-17T00:00:00Z',
        'media_file': 'media.jpg',
        'approval_status': 'something_unexpected',
      });
      expect(parsed.approvalStatus, FamilyCardApprovalStatus.pendingReview);
      expect(parsed.toLearningCard().isEligibleForFeed, isFalse);
    });

    test('OfflineStorageManager rejects card ZIP whose manifest.json state is missing or not "library"', () async {
      final tmp = await Directory.systemTemp.createTemp('yts_zip_gate_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final storage = OfflineStorageManager(rootDir: tmp);
      await storage.initialize();

      final badZip = _makeZipWithManifest(
        manifestJson: {'id': 'draft_zip', 'state': 'prod_draft'},
      );
      await expectLater(
        storage.installLibraryBundleZip(cardId: 'draft_zip', zipBytes: badZip),
        throwsFormatException,
      );
      expect(await storage.hasLibraryCard('draft_zip'), isFalse);

      // A single-card ZIP with no state, or no manifest at all, is refused.
      final noStateZip = _makeZipWithManifest(
        manifestJson: {'id': 'no_state_zip', 'min_app_version': '1.0.0'},
      );
      await expectLater(
        storage.installLibraryBundleZip(
          cardId: 'no_state_zip',
          zipBytes: noStateZip,
        ),
        throwsFormatException,
      );
      expect(await storage.hasLibraryCard('no_state_zip'), isFalse);

      final htmlOnly = utf8.encode('<html></html>');
      final noManifestZip = ZipEncoder().encode(
        Archive()
          ..addFile(ArchiveFile('index.html', htmlOnly.length, htmlOnly)),
      );
      await expectLater(
        storage.installLibraryBundleZip(
          cardId: 'no_manifest_zip',
          zipBytes: noManifestZip,
        ),
        throwsFormatException,
      );
      expect(await storage.hasLibraryCard('no_manifest_zip'), isFalse);

      // A pack-approved card may omit its own state, but a pack state other
      // than "library", or a ZIP naming another state, is still refused.
      await storage.installLibraryBundleZip(
        cardId: 'pack_ok',
        zipBytes: noStateZip,
        packState: 'library',
      );
      expect(await storage.hasLibraryCard('pack_ok'), isTrue);
      await expectLater(
        storage.installLibraryBundleZip(
          cardId: 'pack_draft',
          zipBytes: noStateZip,
          packState: 'approved',
        ),
        throwsFormatException,
      );
      await expectLater(
        storage.installLibraryBundleZip(
          cardId: 'pack_mixed',
          zipBytes: badZip,
          packState: 'library',
        ),
        throwsFormatException,
      );
      expect(await storage.hasLibraryCard('pack_draft'), isFalse);
      expect(await storage.hasLibraryCard('pack_mixed'), isFalse);

      final goodZip = _makeZipWithManifest(
        manifestJson: {'id': 'lib_zip', 'state': 'library'},
      );
      await storage.installLibraryBundleZip(
        cardId: 'lib_zip',
        zipBytes: goodZip,
      );
      expect(await storage.hasLibraryCard('lib_zip'), isTrue);
    });

    test('LibraryPackManager skips network when minute buffer is already full and re-downloads on sha256 update', () async {
      final tmp = await Directory.systemTemp.createTemp('yts_pack_sha_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final storage = OfflineStorageManager(
        rootDir: Directory('${tmp.path}/buckets'),
      );
      await storage.initialize();
      final client = InMemoryLibraryPackClient();
      final manager = LibraryPackManager(
        storage: storage,
        httpClient: client,
        stateDir: Directory('${tmp.path}/state'),
        connectivityChecker: _AlwaysWifiChecker(),
      );

      client.seedJson('/packs/index.json', {
        'schema_version': 1,
        'packs': [
          {
            'pack_id': 'colors_v1',
            'version': 1,
            'title': 'Colors',
            'topic': 'colors',
            'languages': ['en'],
            'min_age': 2,
            'max_age': 8,
            'manifest_path': 'colors_v1/manifest.json',
          },
        ],
      });
      client.seedJson('/packs/colors_v1/manifest.json', {
        'schema_version': 1,
        'pack_id': 'colors_v1',
        'version': 1,
        'cards': [
          {
            'id': 'color_1',
            'state': 'library',
            'title': 'Color 1',
            'topic': 'colors',
            'languages': ['en'],
            'estimated_seconds': 960,
            'sha256': 'hash_v1',
            'bundle_path': 'colors_v1/cards/color_1_v1.zip',
          },
        ],
      });
      client.seedBytes(
        '/packs/colors_v1/cards/color_1_v1.zip',
        _makeZipWithManifest(
          manifestJson: {'id': 'color_1', 'state': 'library'},
        ),
      );

      final profile = KidProfile(
        id: 'kid_1',
        name: 'Leo',
        avatar: '🦊',
        birthday: DateTime(2022, 1, 1),
        languageWeights: const {'en': 100},
        enabledTopics: const {'colors'},
      );

      final initial = await manager.syncAndRefillBuffer(
        profile: profile,
        targetDuration: OfflineBankDuration.min15,
        now: DateTime(2026, 12, 17),
      );
      expect(initial.downloadedCardIds, ['color_1']);

      // Buffer is already >= 15 min, so onCardPlayed makes zero extra requests.
      final callsBefore = client.requestCount;
      final skipReport = await manager.onCardPlayed(
        profile: profile,
        targetDuration: OfflineBankDuration.min15,
        now: DateTime(2026, 12, 17),
      );
      expect(skipReport.downloadedCardIds, isEmpty);
      expect(client.requestCount, callsBefore);

      // Update card sha256 -> full sync refreshes bundle.
      client.seedJson('/packs/colors_v1/manifest.json', {
        'schema_version': 1,
        'pack_id': 'colors_v1',
        'version': 2,
        'cards': [
          {
            'id': 'color_1',
            'state': 'library',
            'title': 'Color 1 v2',
            'topic': 'colors',
            'languages': ['en'],
            'estimated_seconds': 960,
            'sha256': 'hash_v2',
            'bundle_path': 'colors_v1/cards/color_1_v2.zip',
          },
        ],
      }, etag: 'e2');
      client.seedBytes(
        '/packs/colors_v1/cards/color_1_v2.zip',
        _makeZipWithManifest(
          manifestJson: {'id': 'color_1', 'state': 'library'},
        ),
      );

      final updated = await manager.syncAndRefillBuffer(
        profile: profile,
        targetDuration: OfflineBankDuration.min30,
        now: DateTime(2026, 12, 17),
      );
      expect(updated.downloadedCardIds, ['color_1']);
      expect(manager.cachedLibraryCards.single.sha256, 'hash_v2');
    });
  });

  group('PresentationEngine deduplication & family rotation', () {
    test('deduplicates duplicate IDs preferring library over bundledSample and stops pinning seen family cards', () {
      final now = DateTime(2026, 12, 17, 12);
      final profile = KidProfile(
        id: 'kid_dedupe',
        name: 'Mina',
        avatar: '🐰',
        birthday: DateTime(2022, 1, 1),
        languageWeights: const {'en': 100, 'zh-TW': 0, 'es': 0},
        enabledTopics: const {'colors'},
        recentlySeen: [
          SeenCardRecord(
            cardId: 'fam_today',
            title: 'Today Clip',
            languageCode: 'en',
            topic: 'parent_studio',
            seenAt: now.subtract(const Duration(minutes: 5)),
          ),
        ],
      );

      final catalog = [
        const LearningCard(
          id: 'dup_card',
          title: 'Bundled',
          topic: 'colors',
          languages: ['en'],
          minAge: 2,
          maxAge: 8,
          source: CardSourceBucket.bundledSample,
        ),
        const LearningCard(
          id: 'dup_card',
          title: 'Downloaded Library',
          topic: 'colors',
          languages: ['en'],
          minAge: 2,
          maxAge: 8,
          source: CardSourceBucket.library,
        ),
        LearningCard(
          id: 'fam_today',
          title: 'Today Clip',
          topic: 'parent_studio',
          languages: const ['en'],
          minAge: 0,
          maxAge: 99,
          source: CardSourceBucket.parentStudio,
          receivedAt: now,
          playedCount: 0,
        ),
        const LearningCard(
          id: 'lib_other',
          title: 'Other Color',
          topic: 'colors',
          languages: ['en'],
          minAge: 2,
          maxAge: 8,
        ),
      ];

      final engine = PresentationEngine(
        sameCardCooldown: 15,
        random: Random(5),
      );
      final queue = engine.buildQueue(
        profile: profile,
        catalog: catalog,
        count: 3,
        now: now,
        libraryOrder: LibraryOrder.catalog,
      );

      final dupMatches = queue.where((p) => p.card.id == 'dup_card').toList();
      expect(dupMatches.length, 1);
      expect(dupMatches.single.card.source, CardSourceBucket.library);
      expect(queue.first.card.id, isNot('fam_today'));
    });
  });

  group('Karaoke highlighting, VoicePlayer & WebView guardrails', () {
    test('KaraokeTokenizer tokenizes en, es, zh-TW with Zhuyin and syllabifies cleanly', () {
      final enTokens = KaraokeTokenizer.tokenize(
        'Tap the blue circle!',
        languageCode: 'en',
      );
      expect(enTokens.map((t) => t.text), ['Tap', 'the', 'blue', 'circle']);
      expect(KaraokeTokenizer.tokenIndexForOffset(enTokens, 8), 2); // 'blue'

      final esTokens = KaraokeTokenizer.tokenize(
        '¿Cuántas manzanas hay?',
        languageCode: 'es',
      );
      expect(esTokens.map((t) => t.text), ['Cuántas', 'manzanas', 'hay']);
      expect(KaraokeTokenizer.syllabify('manzanas', languageCode: 'es'), [
        'man',
        'za',
        'nas',
      ]);
      expect(KaraokeTokenizer.syllabify('circle', languageCode: 'en'), [
        'cir',
        'cle',
      ]);

      final zhTokens = KaraokeTokenizer.tokenize(
        '哪一隻是貓咪？',
        languageCode: 'zh-TW',
        zhuyinPerToken: const ['ㄋㄚˇ', 'ㄧ', 'ㄓ', 'ㄕˋ', 'ㄇㄠ', 'ㄇㄧ'],
      );
      expect(zhTokens.map((t) => t.text), ['哪', '一', '隻', '是', '貓', '咪']);
      expect(zhTokens.last.zhuyin, 'ㄇㄧ');
      expect(KaraokeTokenizer.tokenIndexForOffset(zhTokens, 4), 4);
      expect(KaraokeTokenizer.syllabify('貓咪', languageCode: 'zh-TW'), [
        '貓',
        '咪',
      ]);
    });

    test('VoicePlayer emits synchronized karaoke progress events and clears on complete/stop', () async {
      final events = <KaraokeHighlightEvent>[];
      final player = VoicePlayer(onKaraokeProgress: events.add);
      addTearDown(player.dispose);

      await player.playVoiceId('zhtw_cat_prompt');
      expect(events, isNotEmpty);
      expect(events.first.tokenIndex, 0);
      expect(events.first.activeToken, '哪');
      expect(events.first.isDone, isFalse);

      player.handleTtsProgress('哪一隻是貓咪？', 4, 5, '貓');
      expect(events.last.tokenIndex, 4);
      expect(events.last.activeToken, '貓');

      player.handleTtsComplete();
      expect(events.last.isDone, isTrue);

      await player.playVoiceId(
        'custom_pack_voice',
        fallbackText: 'Hola amigo',
        languageCode: 'es',
      );
      expect(events.last.languageCode, 'es-MX');
      expect(events.last.activeToken, 'Hola');

      await player.stop();
      expect(events.last.isDone, isTrue);
    });

    test('CardBridgeMessage parses interaction, text, and lang fields', () {
      final interaction = CardBridgeMessage.parse('{"type":"interaction"}');
      expect(interaction.type, CardBridgeEventType.interaction);

      final voice = CardBridgeMessage.parse(
        '{"type":"play_voice","id":"pack_1","text":"Hola","lang":"es"}',
      );
      expect(voice.type, CardBridgeEventType.playVoice);
      expect(voice.text, 'Hola');
      expect(voice.lang, 'es');
    });

    test('WebViewCardPool blocks external navigations and restricts to loopback port', () {
      expect(
        WebViewCardPool.isAllowedCardNavigationUri(
          Uri.parse(
            'http://127.0.0.1:43210/assets/sample_cards/72-balloon-liftoff/index.html',
          ),
          allowedPort: 43210,
        ),
        isTrue,
      );
      expect(
        WebViewCardPool.isAllowedCardNavigationUri(Uri.parse('about:blank')),
        isTrue,
      );
      expect(
        WebViewCardPool.isAllowedCardNavigationUri(
          Uri.parse('https://example.com/ad'),
          allowedPort: 43210,
        ),
        isFalse,
      );
      expect(
        WebViewCardPool.isAllowedCardNavigationUri(
          Uri.parse('http://127.0.0.1:9999/other'),
          allowedPort: 43210,
        ),
        isFalse,
      );
      expect(
        WebViewCardPool.isAllowedCardNavigationUri(
          Uri.parse('mailto:test@example.com'),
          allowedPort: 43210,
        ),
        isFalse,
      );
    });
  });

  group('Idle / Sleepy (20s / 60s) & Tap-to-Wake', () {
    testWidgets(
      'KidIdleController transitions active -> sleepy (20s) -> asleep (60s) and resets on activity/wake',
      (tester) async {
        final observed = <KidIdleState>[];
        final controller = KidIdleController(
          sleepyAfter: const Duration(seconds: 20),
          asleepAfter: const Duration(seconds: 60),
          onStateChanged: observed.add,
        );
        addTearDown(controller.dispose);

        controller.start();
        expect(controller.state, KidIdleState.active);

        await tester.pump(const Duration(seconds: 19));
        expect(controller.state, KidIdleState.active);

        await tester.pump(const Duration(seconds: 1));
        expect(controller.state, KidIdleState.sleepy);

        // Child taps while sleepy -> returns to active and restarts countdown.
        controller.recordActivity();
        expect(controller.state, KidIdleState.active);

        await tester.pump(const Duration(seconds: 20));
        expect(controller.state, KidIdleState.sleepy);

        await tester.pump(const Duration(seconds: 40));
        expect(controller.state, KidIdleState.asleep);

        // Passive recordActivity does not wake from asleep; explicit wake() does.
        controller.recordActivity();
        expect(controller.state, KidIdleState.asleep);

        controller.wake();
        expect(controller.state, KidIdleState.active);
        controller.dispose();
        expect(observed, [
          KidIdleState.sleepy,
          KidIdleState.active,
          KidIdleState.sleepy,
          KidIdleState.asleep,
          KidIdleState.active,
        ]);
      },
    );

    testWidgets(
      'SleepyHintVeil passes taps through while TapToWakeOverlay catches tap to wake',
      (tester) async {
        var underlyingTaps = 0;
        var wakes = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  Center(
                    child: ElevatedButton(
                      onPressed: () => underlyingTaps++,
                      child: const Text('Card Button'),
                    ),
                  ),
                  const SleepyHintVeil(),
                ],
              ),
            ),
          ),
        );

        expect(find.byKey(const ValueKey('sleepy-hint-veil')), findsOneWidget);
        await tester.tap(find.text('Card Button'));
        await tester.pump();
        expect(underlyingTaps, 1);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  Center(
                    child: ElevatedButton(
                      onPressed: () => underlyingTaps++,
                      child: const Text('Card Button'),
                    ),
                  ),
                  TapToWakeOverlay(childName: 'Leo', onWake: () => wakes++),
                ],
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const ValueKey('tap-to-wake-overlay')));
        await tester.pump();
        expect(wakes, 1);
        expect(underlyingTaps, 1);
      },
    );
  });

  group('Parent Gate, Controls & Family Cloud UI Guardrails', () {
    testWidgets(
      'ParentGateHoldCorner ignores brief taps and unlocks only after full 3s hold',
      (tester) async {
        var unlocked = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  ParentGateHoldCorner(onHoldComplete: () => unlocked++),
                ],
              ),
            ),
          ),
        );

        // Brief 400ms tap must stay invisible and not unlock.
        final gesture = await tester.startGesture(const Offset(780, 20));
        await tester.pump(const Duration(milliseconds: 150));
        await tester.pump(const Duration(milliseconds: 250));
        await gesture.up();
        await tester.pump();
        expect(unlocked, 0);

        // Full 3-second hold triggers callback.
        final longHold = await tester.startGesture(const Offset(780, 20));
        await tester.pump(const Duration(milliseconds: 150));
        await tester.pump(const Duration(milliseconds: 3050));
        await longHold.up();
        await tester.pump();
        expect(unlocked, 1);
      },
    );

    testWidgets(
      'ParentGateScreen validates math answer, rotates on error, and handles compact viewports',
      (tester) async {
        tester.view.physicalSize = const Size(320, 480);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final voicePlayer = VoicePlayer();
        addTearDown(voicePlayer.dispose);

        bool? gateResult;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      gateResult = await ParentGateScreen.show(
                        context,
                        voicePlayer: voicePlayer,
                        challenge: const ParentGateChallenge(
                          left: 12,
                          right: 11,
                          operation: ParentGateOp.multiply,
                        ),
                      );
                    },
                    child: const Text('Open Gate'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Gate'));
        await tester.pumpAndSettle();

        expect(find.text('12 × 11 = ?'), findsOneWidget);

        // Wrong answer rotates the challenge and stays locked.
        final inputFinder = find.byKey(
          const ValueKey('parent-gate-answer-input'),
        );
        final submitFinder = find.byKey(
          const ValueKey('parent-gate-submit-btn'),
        );
        await tester.ensureVisible(inputFinder);
        await tester.enterText(inputFinder, '99');
        await tester.ensureVisible(submitFinder);
        await tester.pumpAndSettle();
        await tester.tap(submitFinder);
        await tester.pumpAndSettle();

        expect(find.text('Not quite — try this one instead.'), findsOneWidget);
        expect(find.text('12 × 11 = ?'), findsNothing);
        expect(gateResult, isNull);

        // Solve the rotated challenge displayed on screen.
        final promptWidget = tester
            .widgetList<Text>(find.byType(Text))
            .firstWhere((t) => (t.data ?? '').contains('= ?'));
        final parts = promptWidget.data!.split(' ');
        final a = int.parse(parts[0]);
        final op = parts[1];
        final b = int.parse(parts[2]);
        final answer = op == '+' ? a + b : a * b;

        await tester.ensureVisible(inputFinder);
        await tester.enterText(inputFinder, '$answer');
        await tester.ensureVisible(submitFinder);
        await tester.pumpAndSettle();
        await tester.tap(submitFinder);
        await tester.pumpAndSettle();

        expect(gateResult, isTrue);
      },
    );

    testWidgets(
      'ContentControlsTab enforces 15/30/60/120 min offline bank, mobile data OFF by default, and topic/language controls',
      (tester) async {
        var settings = const AppSettings();
        var profile = KidProfile(
          id: 'kid_1',
          name: 'Leo',
          avatar: '🦊',
          birthday: DateTime(2022, 6, 15),
        );

        expect(settings.allowCellularLibraryDownloads, isFalse);

        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                body: ContentControlsTab(
                  settings: settings,
                  profile: profile,
                  availableTopics: const {'safety', 'space_missions'},
                  onSettingsChanged: (s) => setState(() => settings = s),
                  onProfileChanged: (p) => setState(() => profile = p),
                ),
              ),
            ),
          ),
        );

        // Verify dynamic topic toggle works (`space_missions` starts off by default).
        expect(profile.enabledTopics.contains('space_missions'), isFalse);
        final topicsHeader = find.byKey(const ValueKey('controls-section-topics'));
        await tester.scrollUntilVisible(topicsHeader, 250);
        await tester.ensureVisible(topicsHeader);
        await tester.pumpAndSettle();
        await tester.tap(topicsHeader);
        await tester.pumpAndSettle();

        final spaceTopicFinder = find.byKey(
          const ValueKey('topic-switch-space_missions'),
        );
        await tester.scrollUntilVisible(spaceTopicFinder, 250);
        await tester.ensureVisible(spaceTopicFinder);
        await tester.pumpAndSettle();
        await tester.tap(spaceTopicFinder);
        await tester.pumpAndSettle();
        expect(profile.enabledTopics.contains('space_missions'), isTrue);

        // Expand Offline Storage and verify 15 / 30 / 60 / 120 min chips.
        final storageHeader =
            find.byKey(const ValueKey('controls-section-offline-storage'));
        await tester.scrollUntilVisible(storageHeader, 300);
        await tester.ensureVisible(storageHeader);
        await tester.pumpAndSettle();
        await tester.tap(storageHeader);
        await tester.pumpAndSettle();

        final chip60Finder = find.text('60 min (~240 MB)');
        await tester.scrollUntilVisible(chip60Finder, 300);
        await tester.ensureVisible(chip60Finder);
        await tester.pumpAndSettle();

        expect(find.text('15 min (~60 MB)'), findsOneWidget);
        expect(find.text('30 min (~120 MB)'), findsOneWidget);
        expect(chip60Finder, findsOneWidget);
        expect(find.text('120 min (~480 MB)'), findsOneWidget);

        await tester.tap(chip60Finder);
        await tester.pumpAndSettle();
        expect(settings.offlineBankDuration, OfflineBankDuration.min60);

        final cellularFinder = find.byKey(
          const ValueKey('allow-cellular-library-switch'),
        );
        await tester.scrollUntilVisible(cellularFinder, 200);
        await tester.ensureVisible(cellularFinder);
        await tester.pumpAndSettle();

        final cellularSwitch = tester.widget<SwitchListTile>(cellularFinder);
        expect(cellularSwitch.value, isFalse);

        await tester.tap(cellularFinder);
        await tester.pumpAndSettle();
        expect(settings.allowCellularLibraryDownloads, isTrue);
      },
    );

    test('ChildCloudFolderLink rejects spoofed provider subdomains and public-write links', () {
      expect(
        () => ChildCloudFolderLink.validateInviteOnlyFolderUrl(
          'https://drive.google.com.evil.example/drive/folders/abc123',
          FamilyCloudProviderType.googleDrive,
        ),
        throwsFormatException,
      );
      expect(
        () => ChildCloudFolderLink.validateInviteOnlyFolderUrl(
          'https://drive.google.com/drive/folders/abc123?anyone_can_edit=1',
          FamilyCloudProviderType.googleDrive,
        ),
        throwsFormatException,
      );
      expect(
        () => ChildCloudFolderLink.validateInviteOnlyFolderUrl(
          'https://drive.google.com/drive/folders/abc123?type=anyone&role=writer',
          FamilyCloudProviderType.googleDrive,
        ),
        throwsFormatException,
      );
      expect(
        () => ChildCloudFolderLink.validateInviteOnlyFolderUrl(
          'https://drive.google.com/drive/folders/abc123',
          FamilyCloudProviderType.googleDrive,
        ),
        returnsNormally,
      );
    });

    testWidgets(
      'FamilyCloudScreen supports linking and unlinking per-child invite-only folders',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 1920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var settings = AppSettings(
          profiles: [
            KidProfile(
              id: 'kid_leo',
              name: 'Leo',
              avatar: '🦊',
              birthday: DateTime(2022, 6, 15),
            ),
          ],
          activeProfileId: 'kid_leo',
          onboardingCompleted: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) => FamilyCloudScreen(
                settings: settings.copyWith(
                  familyCloudConfig: settings.familyCloudConfig.copyWith(
                    enabled: true,
                    childFolders: {
                      'kid_leo': const ChildCloudFolderLink(
                        profileId: 'kid_leo',
                        childName: 'Leo',
                        provider: FamilyCloudProviderType.googleDrive,
                        folderId: 'folder_leo_123',
                        folderName: 'YourTinySyllabus - Leo',
                        folderShareUrl:
                            'https://drive.google.com/drive/folders/folder_leo_123',
                      ),
                    },
                  ),
                ),
                onSettingsChanged: (updated) =>
                    setState(() => settings = updated),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Manual Google Drive link-paste flows are removed.
        expect(find.text('Copy Fallback Link'), findsNothing);
        expect(find.text('Invite by Email'), findsNothing);

        // Unlink button removes child folder mapping cleanly.
        final unlinkFinder = find.byKey(
          const ValueKey('unlink-child-folder-kid_leo'),
        );
        await tester.scrollUntilVisible(
          unlinkFinder,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(unlinkFinder);
        await tester.pumpAndSettle();
        await tester.tap(unlinkFinder);
        await tester.pumpAndSettle();
        expect(settings.familyCloudConfig.childFolders['kid_leo'], isNull);
      },
    );
  });
}
