import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:your_tiny_syllabus/core/transition_timer_engine.dart';
import 'package:your_tiny_syllabus/engine/presentation_engine.dart';
import 'package:your_tiny_syllabus/models/app_settings.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/models/learning_card.dart';
import 'package:your_tiny_syllabus/models/transition_timer_models.dart';
import 'package:your_tiny_syllabus/player/card_bridge.dart';
import 'package:your_tiny_syllabus/player/card_feed_view.dart';
import 'package:your_tiny_syllabus/player/local_card_server.dart';
import 'package:your_tiny_syllabus/player/voice_player.dart';
import 'package:your_tiny_syllabus/player/webview_card_pool.dart';
import 'package:your_tiny_syllabus/services/family_cloud/cloud_drive_providers.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_models.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_provider.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_client.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_manager.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_models.dart';
import 'package:your_tiny_syllabus/services/library_packs/pack_checks.dart';
import 'package:your_tiny_syllabus/services/suggestion_service.dart';
import 'package:your_tiny_syllabus/storage/app_state_store.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';
import 'package:your_tiny_syllabus/ui/gate/parent_gate.dart';
import 'package:your_tiny_syllabus/ui/onboarding/onboarding_flow.dart';
import 'package:your_tiny_syllabus/ui/parent/content_controls_tab.dart';
import 'package:your_tiny_syllabus/ui/parent/parent_zone_screen.dart';
import 'package:your_tiny_syllabus/ui/parent/transition_timer_tab.dart';
import 'package:your_tiny_syllabus/ui/theme/storybook_theme.dart';

class _TestAssetBundle extends CachingAssetBundle {
  _TestAssetBundle(this.assets);
  final Map<String, String> assets;

  @override
  Future<ByteData> load(String key) async {
    final text = assets[key];
    if (text == null) {
      throw FlutterError('Asset not found: $key');
    }
    final bytes = Uint8List.fromList(utf8.encode(text));
    return ByteData.view(bytes.buffer);
  }
}

class _DummyPackClient implements LibraryPackHttpClient {
  @override
  Future<Uint8List> getBytes(Uri uri) => throw UnimplementedError();

  @override
  Future<PackHttpResponse> getJson(Uri uri, {String? ifNoneMatch}) =>
      throw UnimplementedError();
}

void main() {
  group('Fix 1: Support contact address', () {
    testWidgets('Controls/About displays jen@striatumos.consulting', (tester) async {
      final profile = KidProfile(
        id: 'k1',
        name: 'Leo',
        avatar: '🦊',
        birthday: DateTime(2022, 6, 1),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: StorybookTheme.buildTheme(),
          home: Scaffold(
            body: ContentControlsTab(
              settings: AppSettings(
                onboardingCompleted: true,
                profiles: [profile],
              ),
              profile: profile,
              onSettingsChanged: (_) {},
            ),
          ),
        ),
      );
      final supportTile = find.text('jen@striatumos.consulting');
      await tester.scrollUntilVisible(
        supportTile,
        350,
        scrollable: find.byType(Scrollable).first,
      );
      expect(supportTile, findsOneWidget);
      expect(find.text('support@yourtinysyllabus.com'), findsNothing);
    });

    test('lib/ contains zero occurrences of support@yourtinysyllabus.com', () {
      for (final file in Directory('lib').listSync(recursive: true)) {
        if (file is! File || !file.path.endsWith('.dart')) continue;
        expect(
          file.readAsStringSync().contains('support@yourtinysyllabus.com'),
          isFalse,
          reason: file.path,
        );
      }
    });
  });

  group('Fix 2: Onboarding start-zone labels & inclusive tone', () {
    testWidgets('Step 3 uses Kids Zone / Parent Zone and your grown-up tone',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: StorybookTheme.buildTheme(),
          home: OnboardingFlow(onComplete: (_, _) {}),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('onboarding-parent-setup-btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();

      expect(find.text('Where should this device open?'), findsOneWidget);
      expect(find.text('Kids Zone'), findsOneWidget);
      expect(find.text('Parent Zone'), findsOneWidget);
      expect(find.textContaining('your grown-up'), findsWidgets);
      expect(find.text('Only grown-ups'), findsNothing);
      expect(find.text('My child'), findsNothing);
    });
  });

  group('Fix 3: Save / Restore Profiles & Settings snapshots', () {
    test('AppStateStore retains at most 2 dated snapshots and preserves device zone',
        () async {
      final dir = await Directory.systemTemp.createTemp('yts_snaps_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final store = AppStateStore(directory: dir);
      final k1 = KidProfile(
        id: 'k1',
        name: 'Ada',
        avatar: '🦊',
        birthday: DateTime(2022, 1, 1),
      );
      final k2 = KidProfile(
        id: 'k2',
        name: 'Ben',
        avatar: '🐼',
        birthday: DateTime(2021, 5, 1),
      );

      final s1 = await store.saveBackupSnapshot(
        AppSettings(onboardingCompleted: true, profiles: [k1]),
        now: DateTime.utc(2026, 12, 27, 10, 0),
      );
      final s2 = await store.saveBackupSnapshot(
        AppSettings(
          onboardingCompleted: true,
          deviceStartZone: DeviceStartZone.parentZone,
          profiles: [k1, k2],
        ),
        now: DateTime.utc(2026, 12, 28, 10, 0),
      );
      final s3 = await store.saveBackupSnapshot(
        AppSettings(onboardingCompleted: true, profiles: [k2]),
        now: DateTime.utc(2026, 12, 29, 10, 0),
      );

      final list = await store.listBackupSnapshots();
      expect(list.length, AppStateStore.maxBackupSnapshots);
      expect(list.map((e) => e.id).toList(), [s3.id, s2.id]);
      expect(list.any((e) => e.id == s1.id), isFalse);

      final restored = await store.restoreBackupSnapshot(
        s2.id,
        currentDeviceSettings: AppSettings(
          onboardingCompleted: true,
          deviceStartZone: DeviceStartZone.kidsZone,
          profiles: [k1],
        ),
      );
      expect(restored?.profiles.length, 2);
      expect(restored?.deviceStartZone, DeviceStartZone.kidsZone);
    });

    testWidgets('modal has Save and Restore buttons with zero raw JSON textarea',
        (tester) async {
      final dir = (await tester
          .runAsync(() => Directory.systemTemp.createTemp('yts_modal_')))!;
      addTearDown(() {
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });
      final store = AppStateStore(directory: dir);
      final k1 = KidProfile(
        id: 'k1',
        name: 'Ada',
        avatar: '🦊',
        birthday: DateTime(2022, 1, 1),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: StorybookTheme.buildTheme(),
          home: Scaffold(
            body: ContentControlsTab(
              settings: AppSettings(onboardingCompleted: true, profiles: [k1]),
              profile: k1,
              stateStore: store,
              onSettingsChanged: (_) {},
            ),
          ),
        ),
      );
      final tile = find.byKey(const ValueKey('about-backup-tile'));
      await tester.scrollUntilVisible(
        tile,
        350,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(tile);
      await tester.pump();
      await tester.tap(tile);
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        if (find.byKey(const ValueKey('backup-save-btn')).evaluate().isNotEmpty &&
            find.byType(CircularProgressIndicator).evaluate().isEmpty) {
          break;
        }
      }

      expect(find.byType(TextField), findsNothing);
      expect(find.textContaining('JSON'), findsNothing);
      expect(find.textContaining('not cards'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('backup-save-btn')));
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        if (find
            .byKey(const ValueKey('backup-save-confirmation'))
            .evaluate()
            .isNotEmpty) {
          break;
        }
      }
      expect(
        find.byKey(const ValueKey('backup-save-confirmation')),
        findsOneWidget,
      );
      expect(find.text('1 profile'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Restore'), findsOneWidget);
    });
  });

  group('Fix 4: RemoteTransitionTimerPayload collision safety', () {
    test('includes type marker and rejects colliding sync/roster/pack payloads',
        () {
      final now = DateTime.utc(2026, 12, 29, 12, 0);
      final payload = RemoteTransitionTimerPayload(
        updatedAt: now,
        profileId: 'kid_1',
        timerConfig: TransitionTimerConfig(updatedAt: now),
      );
      final json = payload.toJson();
      expect(json['type'], RemoteTransitionTimerPayload.payloadType);
      expect(RemoteTransitionTimerPayload.tryFromJson(json), isNotNull);

      // Rejects roster, pack manifests, sync state, missing timerConfig, wrong type/version.
      expect(
        RemoteTransitionTimerPayload.tryFromJson({
          'schemaVersion': 1,
          'updatedAt': now.toIso8601String(),
          'kids': [],
        }),
        isNull,
      );
      expect(
        RemoteTransitionTimerPayload.tryFromJson({
          'schemaVersion': 1,
          'updatedAt': now.toIso8601String(),
          'syncedCards': {},
        }),
        isNull,
      );
      expect(
        RemoteTransitionTimerPayload.tryFromJson({
          'schemaVersion': 1,
          'type': 'other_manifest',
          'updatedAt': now.toIso8601String(),
          'timerConfig': {},
        }),
        isNull,
      );
      expect(
        RemoteTransitionTimerPayload.tryFromJson({
          'schemaVersion': 2,
          'type': RemoteTransitionTimerPayload.payloadType,
          'updatedAt': now.toIso8601String(),
          'timerConfig': {},
        }),
        isNull,
      );
      expect(
        RemoteTransitionTimerPayload.tryFromJson({
          'schemaVersion': 1,
          'type': RemoteTransitionTimerPayload.payloadType,
          'updatedAt': now.toIso8601String(),
        }),
        isNull,
      );
      expect(
        FamilyCloudProvider.reservedControlFileNames,
        contains(RemoteTransitionTimerPayload.fileName),
      );
    });

    test('GoogleDriveFamilyCloudProvider ignores timer calls without folderId',
        () async {
      var requests = 0;
      final client = MockClient((_) async {
        requests++;
        return http.Response('{}', 200);
      });
      final provider = GoogleDriveFamilyCloudProvider(
        bearerToken: 'token',
        folderId: '',
        client: client,
      );
      addTearDown(provider.dispose);

      await provider.uploadTimerState(
        RemoteTransitionTimerPayload(
          updatedAt: DateTime.utc(2026, 12, 29, 12, 0),
          timerConfig: const TransitionTimerConfig(),
        ),
      );
      expect(await provider.downloadTimerState(), isNull);
      expect(requests, 0);
    });
  });

  group('Fix 5: Gesture / scroll lock on interactive cards', () {
    test('InteractiveDragGuard locks interior canvas drags and keeps edge/karaoke swipes free',
        () {
      expect(
        InteractiveDragGuard.isInteractiveCard(mechanic: 'draw'),
        isTrue,
      );
      expect(
        InteractiveDragGuard.isInteractiveCard(format: 'number_drag'),
        isTrue,
      );
      expect(
        InteractiveDragGuard.isInteractiveCard(format: 'physics_balance'),
        isTrue,
      );
      expect(
        InteractiveDragGuard.isInteractiveCard(mechanic: 'tap', format: 'quiz'),
        isFalse,
      );

      const viewport = Size(360, 640);
      // Center of interactive card locks feed scroll.
      expect(
        InteractiveDragGuard.shouldLockFeedScrollForPointer(
          hasInteractiveDragSurface: true,
          bridgeSwipeLocked: false,
          localPosition: const Offset(180, 320),
          viewportSize: viewport,
        ),
        isTrue,
      );
      // Bottom karaoke bar remains swipeable.
      expect(
        InteractiveDragGuard.shouldLockFeedScrollForPointer(
          hasInteractiveDragSurface: true,
          bridgeSwipeLocked: false,
          localPosition: const Offset(180, 590),
          viewportSize: viewport,
        ),
        isFalse,
      );
      // Bridge lock always locks regardless of location.
      expect(
        InteractiveDragGuard.shouldLockFeedScrollForPointer(
          hasInteractiveDragSurface: false,
          bridgeSwipeLocked: true,
          localPosition: const Offset(10, 620),
          viewportSize: viewport,
        ),
        isTrue,
      );
    });

    testWidgets('CardFeedView locks PageView physics on interactive pointerdown',
        (tester) async {
      final voice = VoicePlayer();
      addTearDown(voice.dispose);
      final items = [
        FeedCardItem(
          cardId: 'draw_1',
          title: 'Draw 1',
          languageCode: 'en',
          url: Uri.parse('http://127.0.0.1:1234/draw_1/index.html'),
          mechanic: 'draw',
          format: 'draw_it',
        ),
        FeedCardItem(
          cardId: 'draw_2',
          title: 'Draw 2',
          languageCode: 'en',
          url: Uri.parse('http://127.0.0.1:1234/draw_2/index.html'),
          mechanic: 'tap',
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CardFeedView(items: items, voicePlayer: voice),
          ),
        ),
      );
      PageView pageView() => tester.widget<PageView>(find.byType(PageView));
      expect(pageView().physics, isA<PageScrollPhysics>());

      final center = tester.getCenter(find.byType(CardFeedView));
      final drag = await tester.startGesture(center);
      await tester.pump();
      expect(pageView().physics, isA<NeverScrollableScrollPhysics>());
      await drag.up();
      await tester.pump();
      expect(pageView().physics, isA<PageScrollPhysics>());

      // Verify bridge message enum still parses lock_swipe/unlock_swipe.
      expect(
        CardBridgeMessage.parse('{"type":"lock_swipe"}').type,
        CardBridgeEventType.lockSwipe,
      );
      expect(
        CardBridgeMessage.parse('{"type":"unlock_swipe"}').type,
        CardBridgeEventType.unlockSwipe,
      );
    });
  });

  group('Fix 6: Hide language switcher & 20-card multi-language repeat gap', () {
    test('LocalCardServer hides .yts-langs on library cards only, leaving studio HTML intact',
        () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);
      final studioDir = await Directory.systemTemp.createTemp('yts_studio_srv_');
      final libDir = await Directory.systemTemp.createTemp('yts_lib_srv_');
      addTearDown(() async {
        if (await studioDir.exists()) await studioDir.delete(recursive: true);
        if (await libDir.exists()) await libDir.delete(recursive: true);
      });
      await Directory('${studioDir.path}/s1').create(recursive: true);
      await File('${studioDir.path}/s1/index.html')
          .writeAsString('<html><head></head><body><div class="yts-langs"></div></body></html>');
      await Directory('${libDir.path}/l1').create(recursive: true);
      await File('${libDir.path}/l1/index.html')
          .writeAsString('<html><head></head><body><div class="yts-langs"></div></body></html>');

      final bundle = _TestAssetBundle({
        'assets/sample_cards/demo/index.html':
            '<html><head></head><body><div class="yts-langs"></div></body></html>',
      });
      final server = LocalCardServer(
        assetBundle: bundle,
        localBuckets: {'parent_studio': studioDir, 'library_bank': libDir},
      );
      await server.start();
      addTearDown(server.stop);

      final client = HttpClient();
      addTearDown(client.close);

      Future<String> fetch(Uri uri) async {
        final req = await client.getUrl(uri);
        final res = await req.close();
        expect(res.statusCode, HttpStatus.ok);
        return utf8.decoder.bind(res).join();
      }

      final bundledHtml = await fetch(server.urlForBundledCard('demo'));
      expect(bundledHtml, contains('data-yts-app-chrome="hide-lang-switcher"'));

      final libHtml = await fetch(server.urlForLocalCard('library_bank', 'l1'));
      expect(libHtml, contains('data-yts-app-chrome="hide-lang-switcher"'));

      final studioHtml =
          await fetch(server.urlForLocalCard('parent_studio', 's1'));
      expect(studioHtml, isNot(contains('hide-lang-switcher')));
    });

    test('PresentationEngine defaults to 20-card gap across languages in shuffled order',
        () {
      final engine = PresentationEngine(random: Random(99));
      expect(engine.sameCardCooldown, 20);

      final profile = KidProfile(
        id: 'k_multi',
        name: 'Leo',
        avatar: '🦁',
        birthday: DateTime(2022, 1, 1),
        languageWeights: const {'en': 40, 'zh-TW': 40, 'es': 20},
      );
      final catalog = [
        for (var i = 0; i < 28; i++)
          LearningCard(
            id: 'c_$i',
            title: 'Card $i',
            topic: 'colors',
            languages: const ['en', 'zh-TW', 'es'],
            minAge: 2,
            maxAge: 8,
          ),
      ];
      final queue = engine.buildQueue(
        profile: profile,
        catalog: catalog,
        count: 75,
        now: DateTime(2026, 12, 29),
        libraryOrder: LibraryOrder.shuffled,
      );
      final lastSeen = <String, int>{};
      for (var i = 0; i < queue.length; i++) {
        final id = queue[i].card.id;
        if (lastSeen.containsKey(id)) {
          expect(i - lastSeen[id]!, greaterThan(20),
              reason: '$id repeated with fewer than 20 cards in between');
        }
        lastSeen[id] = i;
      }
    });
  });

  group('Fix 7: Parent Gate hold ring', () {
    testWidgets('shows circular progress ring during 3s hold and hides on brief tap',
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

      final hold = await tester.startGesture(const Offset(780, 20));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const ValueKey('parent-gate-hold-ring')), findsNothing);

      await tester.pump(const Duration(milliseconds: 800));
      expect(
        find.byKey(const ValueKey('parent-gate-hold-ring')),
        findsOneWidget,
      );

      await tester.pump(const Duration(milliseconds: 2350));
      await hold.up();
      await tester.pump();
      expect(unlocked, 1);
    });
  });

  group('Fix 8: Storybook editorial theme in Parent Zone', () {
    testWidgets('ParentZoneScreen uses warm cream/linen/coral/sage palette and keeps Controls override',
        (tester) async {
      final dir = (await tester
          .runAsync(() => Directory.systemTemp.createTemp('yts_theme_')))!;
      addTearDown(() {
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });
      final store = AppStateStore(directory: dir);
      final profile = KidProfile(
        id: 'k1',
        name: 'Ada',
        avatar: '🦊',
        birthday: DateTime(2022, 6, 1),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ParentZoneScreen(
            initialSettings: AppSettings(
              onboardingCompleted: true,
              profiles: [profile],
            ),
            stateStore: store,
            suggestionService: SuggestionService(queueDir: dir),
            onSettingsChanged: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final theme = Theme.of(tester.element(find.byType(TransitionTimerTab)));
      expect(theme.scaffoldBackgroundColor, StorybookColors.paperCream);
      expect(theme.colorScheme.primary, StorybookColors.accentCoralBtn);
      expect(theme.colorScheme.secondary, StorybookColors.accentSage);
      expect(theme.colorScheme.onSurface, StorybookColors.inkPrimary);
      expect(theme.navigationBarTheme.backgroundColor, StorybookColors.paperLinen);
      expect(find.byType(TransitionTimerTab), findsOneWidget);

      await tester.tap(find.text('Controls'));
      await tester.pumpAndSettle();
      final feedHeader =
          find.byKey(const ValueKey('controls-section-feed-parent'));
      final controlsScroll = find.descendant(
        of: find.byType(ContentControlsTab),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        feedHeader,
        300,
        scrollable: controlsScroll,
      );
      await tester.ensureVisible(feedHeader);
      await tester.pumpAndSettle();
      await tester.tap(feedHeader);
      await tester.pumpAndSettle();

      final landingSelector =
          find.byKey(const ValueKey('parent-landing-page-selector'));
      await tester.scrollUntilVisible(
        landingSelector,
        300,
        scrollable: controlsScroll,
      );
      expect(landingSelector, findsOneWidget);
    });
  });

  group('Fix 9: -v2 transition metadata & pack-export parity', () {
    test('parses transition_modes, transition_role, exclude_from_normal_feed, graduation_policy, and ladder_map',
        () async {
      final index = LibraryPackIndex.fromJson({
        'schema_version': 1,
        'generated_at': '2026-12-26T00:00:00Z',
        'base_url': 'https://yourtinysyllabus.app/packs',
        'graduation_policy': {'enabled': false, 'default_repeats': 4},
        'ladder_map': {
          'version': 1,
          'card_to_rung': {'54-bus-hop': 'math-bus-hop-combine'},
        },
        'packs': [
          {
            'pack_id': 'lib_transition_v1',
            'version': 1,
            'title': 'Transition & Wind-Down',
            'topic': 'motor_skills',
            'family': 'transition',
            'exclude_from_normal_feed': true,
            'manifest_path': 'lib_transition_v1/manifest.json',
          },
        ],
      });
      expect(index.graduationPolicy?.enabled, isFalse);
      expect(index.ladderMap?.cardToRung['54-bus-hop'], 'math-bus-hop-combine');
      expect(index.packs.single.excludeFromNormalFeed, isTrue);

      final manifest = LibraryPackManifest.fromJson({
        'schema_version': 1,
        'pack_id': 'lib_transition_v1',
        'version': 1,
        'generated_at': '2026-12-26T00:00:00Z',
        'exclude_from_normal_feed': true,
        'cards': [
          {
            'id': 'tr_bed_bye',
            'state': 'library',
            'title': 'Sleepy Goodbye',
            'topic': 'motor_skills',
            'family': 'transition',
            'languages': ['en', 'zh-TW', 'es'],
            'age_set': [2, 3, 4, 5],
            'min_age': 2,
            'max_age': 5,
            'age_range': '2-5',
            'estimated_duration_sec': 28,
            'transition_modes': ['bedtime', 'general_break'],
            'transition_role': 'goodbye',
            'exclude_from_normal_feed': true,
            'bundle_path': 'lib_transition_v1/cards/tr_bed_bye_12345678.zip',
          },
        ],
      });
      expect(manifest.excludeFromNormalFeed, isTrue);
      final card = manifest.cards.single.toLearningCard();
      expect(card.isTransitionCard, isTrue);
      expect(card.isExcludedFromNormalFeed, isTrue);
      expect(card.estimatedDurationSec, 28);
      expect(card.transitionModes,
          [TransitionCategory.bedtime, TransitionCategory.generalBreak]);
      expect(card.transitionRole, TransitionCardRole.goodbye);

      // Excluded from normal feed, selected for bedtime goodbye.
      final profile = KidProfile(
        id: 'k1',
        name: 'Ada',
        avatar: '🦊',
        birthday: DateTime(2022, 6, 1),
      );
      final normalCard = LearningCard(
        id: 'normal_1',
        title: 'Normal',
        topic: 'motor_skills',
        languages: const ['en'],
        minAge: 2,
        maxAge: 6,
      );
      final engine = PresentationEngine(random: Random(1));
      final queue = engine.buildQueue(
        profile: profile,
        catalog: [card, normalCard],
        now: DateTime(2026, 12, 29),
      );
      expect(queue, isNotEmpty);
      expect(queue.every((e) => e.card.id == 'normal_1'), isTrue);
      expect(queue.any((e) => e.card.id == 'tr_bed_bye'), isFalse);

      final picked = TransitionTimerEngine.pickTransitionCard(
        catalog: [card, normalCard],
        role: TransitionCardRole.goodbye,
        category: TransitionCategory.bedtime,
      );
      expect(picked?.id, 'tr_bed_bye');

      // Also excluded from unplayedCachedSeconds in LibraryPackManager.
      final tmp = await Directory.systemTemp.createTemp('yts_mgr_tr_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      final storage = OfflineStorageManager(rootDir: tmp);
      await storage.initialize();
      final manager = LibraryPackManager(
        storage: storage,
        httpClient: _DummyPackClient(),
        stateDir: Directory('${tmp.path}/state'),
      );
      expect(manager.unplayedCachedSeconds(profile), 0);

      // Parity checks catch family/topic mismatch and enabled graduation_policy.
      expect(
        checkV2PackParity('lib_math_v1', {
          'id': 'bad_topic',
          'family': 'math',
          'topic': 'animals',
        }),
        isNotEmpty,
      );
      expect(
        checkIndexMetadata({
          'graduation_policy': {'enabled': true},
        }),
        isNotEmpty,
      );
      expect(
        checkV2PackParity('lib_transition_v1', {
          'id': 'tr_bad',
          'family': 'transition',
          'topic': 'motor_skills',
          'transition_modes': ['bedtime'],
          'transition_role': 'goodbye',
          'exclude_from_normal_feed': false,
        }),
        isNotEmpty,
      );
    });
  });
}
