import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:your_tiny_syllabus/engine/presentation_engine.dart';
import 'package:your_tiny_syllabus/models/app_settings.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/models/learning_card.dart';
import 'package:your_tiny_syllabus/models/parent_studio_card.dart';
import 'package:your_tiny_syllabus/player/card_bridge.dart';
import 'package:your_tiny_syllabus/player/card_feed_view.dart';
import 'package:your_tiny_syllabus/player/local_card_server.dart';
import 'package:your_tiny_syllabus/player/voice_player.dart';
import 'package:your_tiny_syllabus/player/webview_card_pool.dart';
import 'package:your_tiny_syllabus/services/family_cloud/cloud_drive_providers.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_models.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';
import 'package:your_tiny_syllabus/storage/parent_studio_repository.dart';
import 'package:your_tiny_syllabus/studio/studio_media_services.dart';
import 'package:your_tiny_syllabus/studio/ytscard_html_generator.dart';
import 'package:your_tiny_syllabus/ui/parent/family_cloud_screen.dart';
import 'package:your_tiny_syllabus/ui/studio/photo_studio_screen.dart';
import 'package:your_tiny_syllabus/ui/studio/quick_save_sheet.dart';
import 'package:your_tiny_syllabus/ui/studio/video_studio_screen.dart';

class _TestVoiceRecorder implements StudioVoiceRecorder {
  bool _recording = false;
  int startCalls = 0;
  int stopCalls = 0;
  final Uint8List wav =
      LocalFallbackVoiceRecorder.synthesizeGentleChimeWav(durationMs: 420);

  @override
  bool get isRecording => _recording;

  @override
  Future<void> startRecording() async {
    startCalls++;
    _recording = true;
  }

  @override
  Future<RecordedVoiceClip?> stopRecording() async {
    if (!_recording) return null;
    _recording = false;
    stopCalls++;
    return RecordedVoiceClip(
      bytes: wav,
      extension: '.wav',
      durationMs: 420,
    );
  }

  @override
  Future<void> cancelRecording() async {
    _recording = false;
  }

  @override
  Future<void> dispose() async {
    _recording = false;
  }
}

class _TestVoicePlayer implements StudioVoicePlayer {
  final ValueNotifier<bool> _playing = ValueNotifier<bool>(false);
  int playCalls = 0;
  int stopCalls = 0;

  @override
  bool get isPlaying => _playing.value;

  @override
  ValueListenable<bool> get playingListenable => _playing;

  @override
  Future<void> playClip(RecordedVoiceClip clip) =>
      playBytes(clip.bytes, extension: clip.extension, filePath: clip.filePath);

  @override
  Future<void> playBytes(
    Uint8List bytes, {
    String extension = '.wav',
    String? filePath,
  }) async {
    playCalls++;
    _playing.value = true;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    _playing.value = false;
  }

  @override
  Future<void> dispose() async {
    _playing.value = false;
    _playing.dispose();
  }
}

void main() {
  group('1. Gesture lock fail-safes & interactive card arbitration', () {
    test('InteractiveDragGuard recognizes draw_it, number_drag, and physics cards', () {
      expect(
        InteractiveDragGuard.isInteractiveCard(format: 'draw_it'),
        isTrue,
      );
      expect(
        InteractiveDragGuard.isInteractiveCard(format: 'number_drag'),
        isTrue,
      );
      expect(
        InteractiveDragGuard.isInteractiveCard(mechanic: 'physics'),
        isTrue,
      );
      expect(
        InteractiveDragGuard.isInteractiveCard(mechanic: 'draw_it'),
        isTrue,
      );
      expect(
        InteractiveDragGuard.isInteractiveCard(mechanic: 'tap', format: 'quiz'),
        isFalse,
      );

      // Interior pointer on draw card locks feed scroll; top/bottom edges stay swipeable.
      expect(
        InteractiveDragGuard.shouldLockFeedScrollForPointer(
          hasInteractiveDragSurface: true,
          bridgeSwipeLocked: false,
          localPosition: const Offset(180, 320),
          viewportSize: const Size(360, 640),
        ),
        isTrue,
      );
      expect(
        InteractiveDragGuard.shouldLockFeedScrollForPointer(
          hasInteractiveDragSurface: true,
          bridgeSwipeLocked: false,
          localPosition: const Offset(180, 20),
          viewportSize: const Size(360, 640),
        ),
        isFalse,
      );
    });

    test('Injected gesture/audio hook covers pointercancel, blur, visibilitychange, replay exclusion, fail-safe timeout, and Zhuyin sync', () {
      final js = WebViewCardPool.buildGestureAndAudioHookJs(
        isCurrent: true,
        isInteractiveCard: true,
        showZhuyin: true,
      );
      expect(js, contains('pointerup'));
      expect(js, contains('pointercancel'));
      expect(js, contains('lostpointercapture'));
      expect(js, contains('touchend'));
      expect(js, contains('touchcancel'));
      expect(js, contains("'blur'"));
      expect(js, contains('pagehide'));
      expect(js, contains('visibilitychange'));
      expect(js, contains('4000'));
      expect(js, contains('.yts-replay'));
      expect(js, contains('window.__ytsSyncZhuyin(true)'));
      expect(js, contains('window.__ytsActivateCard'));
      expect(js, contains('number_drag'));
      expect(js, contains('draw_it'));
    });

    testWidgets(
      'CardFeedView clears lock_swipe on unlock_swipe, lifecycle blur, and fail-safe timeout',
      (tester) async {
        final bridge = StreamController<({int pageIndex, CardBridgeMessage message})>.broadcast();
        addTearDown(bridge.close);
        final voice = VoicePlayer();
        addTearDown(voice.dispose);
        CardFeedController? controller;
        final lockStates = <bool>[];

        final items = [
          FeedCardItem(
            cardId: 'draw_1',
            title: 'Draw a Cat',
            languageCode: 'en',
            url: Uri.parse('http://127.0.0.1:9999/assets/draw_1/index.html'),
            mechanic: 'draw_it',
          ),
          FeedCardItem(
            cardId: 'tap_2',
            title: 'Tap Blue',
            languageCode: 'en',
            url: Uri.parse('http://127.0.0.1:9999/assets/tap_2/index.html'),
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: CardFeedView(
                items: items,
                voicePlayer: voice,
                swipeLockFailSafeDuration: const Duration(milliseconds: 250),
                debugBridgeStream: bridge.stream,
                onSwipeLockChanged: lockStates.add,
                onControllerReady: (c) => controller = c,
              ),
            ),
          ),
        );
        await tester.pump();

        // 1. lock_swipe locks -> unlock_swipe releases immediately.
        bridge.add((
          pageIndex: 0,
          message: CardBridgeMessage.parse('{"type":"lock_swipe"}'),
        ));
        await tester.pump();
        expect(controller!.isSwipeLocked, isTrue);

        bridge.add((
          pageIndex: 0,
          message: CardBridgeMessage.parse('{"type":"unlock_swipe"}'),
        ));
        await tester.pump();
        expect(controller!.isSwipeLocked, isFalse);

        // 2. Stale lock from inactive card is ignored.
        bridge.add((
          pageIndex: 1,
          message: CardBridgeMessage.parse('{"type":"lock_swipe"}'),
        ));
        await tester.pump();
        expect(controller!.isSwipeLocked, isFalse);

        // 3. Lifecycle blur / backgrounding clears stuck lock.
        bridge.add((
          pageIndex: 0,
          message: CardBridgeMessage.parse('{"type":"lock_swipe"}'),
        ));
        await tester.pump();
        expect(controller!.isSwipeLocked, isTrue);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pump();
        expect(controller!.isSwipeLocked, isFalse);

        // 4. Fail-safe timeout clears stuck lock even if unlock_swipe never fires.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
        bridge.add((
          pageIndex: 0,
          message: CardBridgeMessage.parse('{"type":"lock_swipe"}'),
        ));
        await tester.pump();
        expect(controller!.isSwipeLocked, isTrue);

        await tester.pump(const Duration(milliseconds: 300));
        expect(controller!.isSwipeLocked, isFalse);
      },
    );
  });

  group('2. Zhuyin injection & replay/audio chrome', () {
    test('LocalCardServer injects WKWebView-safe Zhuyin ruby CSS, hides .yts-langs/.yts-zy/.yts-replay, adds pause freeze & GainNode mute guard without raw AudioContext.suspend', () {
      const sourceHtml =
          '<!doctype html><html><head><title>Card</title></head><body><div class="yts-frame"></div></body></html>';
      final patchedBytes = LocalCardServer.injectLibraryCardChrome(
        Uint8List.fromList(utf8.encode(sourceHtml)),
      );
      final patched = utf8.decode(patchedBytes);

      expect(patched, contains('.yts-langs'));
      expect(patched, contains('.yts-zy'));
      expect(patched, contains('flex-direction:column-reverse'));
      expect(patched, contains('data-yts-zhuyin="1"'));
      expect(patched, contains('data-yts-zhuyin="0"'));
      expect(
        patched,
        contains('.yts-replay,.yts-frame .yts-replay{display:none!important;visibility:hidden!important;'),
      );
      expect(patched, isNot(contains('content:"Replay"')));
      expect(patched, contains('__ytsSetCardPaused'));
      expect(patched, contains('__ytsMasterGain'));
      expect(patched, contains('yts-card-paused'));
      expect(patched, contains('__ytsResumeAllAudio'));
      expect(patched, contains('__ytsSyncZhuyin'));
      expect(patched, contains('__ytsActivateCard'));
      expect(patched, contains('wrapAC("AudioContext")'));
      expect(patched, contains('wrapAC("webkitAudioContext")'));
    });
  });

  group('3. PresentationEngine max-2 consecutive language cap', () {
    List<LearningCard> buildCatalog({bool includeSeries = false}) {
      final cards = <LearningCard>[
        for (var i = 0; i < 30; i++)
          LearningCard(
            id: 'card_$i',
            title: 'Card $i',
            topic: 'nature',
            languages: const ['en', 'zh-TW', 'es'],
            minAge: 2,
            maxAge: 8,
            ageSet: const [2, 3, 4, 5, 6, 7, 8],
          ),
      ];
      if (includeSeries) {
        for (var ep = 1; ep <= 4; ep++) {
          cards.add(
            LearningCard(
              id: 'series_ep_$ep',
              title: 'Episode $ep',
              topic: 'nature',
              languages: const ['en', 'zh-TW', 'es'],
              minAge: 2,
              maxAge: 8,
              ageSet: const [2, 3, 4, 5, 6, 7, 8],
              seriesId: 'demo_series',
              seriesOrder: ep,
              seriesTotal: 4,
            ),
          );
        }
      }
      return cards;
    }

    test('never exceeds 2 consecutive cards of the same language even with skewed 85/10/5 weights', () {
      final profile = KidProfile(
        id: 'kid_lang',
        name: 'Leo',
        avatar: '🦁',
        birthday: DateTime(2022, 6, 1),
        languageWeights: const {'en': 85, 'zh-TW': 10, 'es': 5},
        enabledTopics: const {'nature'},
      );
      final catalog = buildCatalog();

      for (final seed in [1, 7, 42, 99]) {
        final engine = PresentationEngine(random: Random(seed));
        final queue = engine.buildQueue(
          profile: profile,
          catalog: catalog,
          count: 30,
          now: DateTime(2026, 12, 29),
        );
        expect(queue, hasLength(30));

        // Verify >=20 same-card cooldown preserved (all 30 cards unique here).
        expect(queue.map((p) => p.card.id).toSet().length, 30);

        // Verify max 2 consecutive cards in the same language.
        var maxStreak = 1;
        var currentStreak = 1;
        for (var i = 1; i < queue.length; i++) {
          if (queue[i].languageCode == queue[i - 1].languageCode) {
            currentStreak++;
            if (currentStreak > maxStreak) maxStreak = currentStreak;
          } else {
            currentStreak = 1;
          }
        }
        expect(
          maxStreak,
          lessThanOrEqualTo(2),
          reason: 'Seed $seed produced streak of $maxStreak',
        );
      }
    });

    test('exempts sequenced series from breaking mid-series while keeping cap on standalone cards', () {
      final profile = KidProfile(
        id: 'kid_series',
        name: 'Mia',
        avatar: '🐼',
        birthday: DateTime(2022, 6, 1),
        languageWeights: const {'en': 90, 'zh-TW': 10, 'es': 0},
        enabledTopics: const {'nature'},
      );
      final catalog = buildCatalog(includeSeries: true);
      final engine = PresentationEngine(random: Random(11));
      final queue = engine.buildQueue(
        profile: profile,
        catalog: catalog,
        count: 34,
        now: DateTime(2026, 12, 29),
      );

      final seriesItems =
          queue.where((p) => p.card.seriesId == 'demo_series').toList();
      expect(seriesItems, hasLength(4));
      final seriesLangs = seriesItems.map((p) => p.languageCode).toSet();
      expect(
        seriesLangs,
        hasLength(1),
        reason: 'Sequenced series must stay in one language across all episodes',
      );
    });
  });

  group('4. Family Cloud & Contributors copy/role cleanup', () {
    final kidLeo = KidProfile(
      id: 'kid_leo',
      name: 'Leo',
      avatar: '🦁',
      birthday: DateTime(2022, 6, 1),
    );
    final kidMia = KidProfile(
      id: 'kid_mia',
      name: 'Mia',
      avatar: '🐼',
      birthday: DateTime(2024, 3, 15),
    );

    testWidgets(
      'removes stale labels, shows Per-Child Profile Folders on both roles, hides Share for contributors, and supports Share All Folders for 2+ children',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 1920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final cloud = InMemoryMultiFolderCloudProvider(
          providerType: FamilyCloudProviderType.googleDrive,
        );
        var settings = AppSettings(
          profiles: [kidLeo, kidMia],
          activeProfileId: kidLeo.id,
          onboardingCompleted: true,
          familyCloudConfig: const FamilyCloudConfig(
            enabled: true,
            providerType: FamilyCloudProviderType.googleDrive,
            childFolders: {
              'kid_leo': ChildCloudFolderLink(
                profileId: 'kid_leo',
                childName: 'Leo',
                provider: FamilyCloudProviderType.googleDrive,
                folderId: 'f_leo',
                folderName: 'YourTinySyllabus - Leo',
                folderShareUrl: 'https://drive.google.com/drive/folders/f_leo',
              ),
              'kid_mia': ChildCloudFolderLink(
                profileId: 'kid_mia',
                childName: 'Mia',
                provider: FamilyCloudProviderType.googleDrive,
                folderId: 'f_mia',
                folderName: 'YourTinySyllabus - Mia',
                folderShareUrl: 'https://drive.google.com/drive/folders/f_mia',
              ),
            },
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) => FamilyCloudScreen(
                settings: settings,
                providerFactory: (_) => cloud,
                onSettingsChanged: (u) => setState(() => settings = u),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Forbidden copy & removed flows.
        expect(find.textContaining('Zero Server Middleman'), findsNothing);
        expect(find.textContaining('Zero server middleman'), findsNothing);
        expect(find.textContaining('OAuth'), findsNothing);
        expect(find.textContaining('Invited Member Mode'), findsNothing);
        expect(find.textContaining('Copy Fallback Link'), findsNothing);
        expect(find.textContaining('Managing Parent iCloud'), findsNothing);
        expect(
          find.text(
            'Family photos, videos, and voice greetings go strictly between your chosen cloud drive and your devices — never through our servers.',
          ),
          findsOneWidget,
        );

        // Plain provider buttons exist when switching providers.
        expect(find.text('Connect with Google'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('cloud-provider-iCloudDrive')));
        await tester.pumpAndSettle();
        expect(find.text('Connect with iCloud'), findsOneWidget);
        expect(find.textContaining('Managing Parent iCloud'), findsNothing);
        await tester.tap(find.byKey(const ValueKey('cloud-provider-oneDrive')));
        await tester.pumpAndSettle();
        expect(find.text('Connect with OneDrive'), findsOneWidget);

        // Managing parent sees Share + Share All Folders (2+ children).
        final shareAllBtn = find.byKey(const ValueKey('share-all-folders-btn'));
        expect(shareAllBtn, findsOneWidget);
        await tester.scrollUntilVisible(
          shareAllBtn,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(shareAllBtn);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('email-share-input')),
          'grandpa@gmail.com',
        );
        await tester.tap(find.byKey(const ValueKey('email-share-submit-btn')));
        await tester.pumpAndSettle();

        expect(
          settings.familyCloudConfig.childFolders['kid_leo']!.sharedWithEmails,
          contains('grandpa@gmail.com'),
        );
        expect(
          settings.familyCloudConfig.childFolders['kid_mia']!.sharedWithEmails,
          contains('grandpa@gmail.com'),
        );

        // Switch to Contributor role: Per-Child Profile Folders stay visible,
        // Share & Share All Folders are hidden!
        final roleSelector = find.byKey(const ValueKey('cloud-role-selector'));
        await tester.scrollUntilVisible(
          roleSelector,
          -300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Contributor'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('child-folder-card-kid_leo')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('child-folder-card-kid_mia')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('email-share-child-kid_leo')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('share-all-folders-btn')),
          findsNothing,
        );
      },
    );
  });

  group('5. Photo voice recording & Parent Studio live previews / frame-first video', () {
    late Directory tmp;
    late OfflineStorageManager storage;
    late ParentStudioRepository repo;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('yts_overhaul_studio_');
      storage = OfflineStorageManager(
        rootDir: tmp,
        parentStudioCapBytes: 50 * 1024 * 1024,
      );
      await storage.initialize();
      repo = ParentStudioRepository(storage: storage);
    });

    tearDown(() async {
      StudioAudioSessionCoordinator.beforeRecord = null;
      try {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      } catch (_) {}
    });

    test('PlatformStudioVoiceRecorder pauses host playback via coordinator before recording', () async {
      final calls = <String>[];
      const channel = MethodChannel('test.yts.studio_audio.overhaul');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'startVoiceRecording') return true;
        if (call.method == 'stopVoiceRecording') {
          return {'path': '', 'durationMs': 500};
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      var pausedHost = false;
      StudioAudioSessionCoordinator.beforeRecord = () async {
        pausedHost = true;
        calls.add('beforeRecord');
      };

      final recorder = PlatformStudioVoiceRecorder(channel: channel);
      await recorder.startRecording();
      expect(pausedHost, isTrue);
      expect(calls.first, 'beforeRecord');
      expect(recorder.isRecording, isTrue);
      await recorder.stopRecording();
      expect(recorder.isRecording, isFalse);
    });

    test('Photo HTML exposes #voice-pill even when title is blank and renders filters, doodles, and text overlays', () {
      final manifest = ParentStudioCardManifest(
        id: 'photo_voice_blank_title',
        type: StudioCardType.photo,
        title: '',
        createdAt: DateTime.utc(2026, 12, 29),
        recipientProfileIds: const ['all'],
        mediaFile: 'media.jpg',
        voiceLabelFile: 'audio/voice_label.wav',
        photoFilter: 'warm',
        doodles: const [
          PhotoDoodleStroke(
            id: 'd1',
            colorHex: '#38BDF8',
            points: [(x: 0.2, y: 0.2), (x: 0.6, y: 0.5)],
          ),
        ],
        textOverlays: const [
          PhotoTextOverlay(id: 't1', text: 'Yay!', x: 0.5, y: 0.2),
        ],
      );
      final html = YtsCardHtmlGenerator.generate(manifest);
      expect(html, contains('id="voice-pill"'));
      expect(html, contains('"voice_label_file":"audio/voice_label.wav"'));
      expect(html, contains('"photo_filter":"warm"'));
      expect(html, contains('doodles-canvas'));
      expect(html, contains('"text":"Yay!"'));
      expect(html, contains('lostpointercapture'));
    });

    testWidgets(
      'QuickSaveStudioScreen pins Post Photo / Post Whole Video up front and records + plays + persists voice',
      (tester) async {
        final recorder = _TestVoiceRecorder();
        final player = _TestVoicePlayer();
        final media = PickedStudioMedia(
          type: StudioCardType.photo,
          filename: 'smile.jpg',
          bytes: Uint8List.fromList(List<int>.filled(512, 0xAA)),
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
                          builder: (_) => QuickSaveStudioScreen(
                            media: media,
                            profiles: const [],
                            repository: repo,
                            voiceRecorder: recorder,
                            voicePlayer: player,
                          ),
                        ),
                      );
                    },
                    child: const Text('Open Quick Save'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Quick Save'));
        await tester.pumpAndSettle();

        // Pinned Post Photo button visible immediately without scrolling!
        expect(find.text('Post Photo'), findsOneWidget);

        // Record -> Stop -> Play voice label.
        await tester.tap(find.byKey(const ValueKey('quick-save-record-voice-btn')));
        await tester.pumpAndSettle();
        expect(recorder.startCalls, 1);

        await tester.tap(find.byKey(const ValueKey('quick-save-record-voice-btn')));
        await tester.pumpAndSettle();
        expect(recorder.stopCalls, 1);

        await tester.tap(find.byKey(const ValueKey('quick-save-play-voice-btn')));
        await tester.pumpAndSettle();
        expect(player.playCalls, 1);

        // Tap Post Photo up front.
        await tester.tap(find.byKey(const ValueKey('quick-save-submit')));
        for (var i = 0; i < 40 && saved == null; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pumpAndSettle();

        expect(saved, isNotNull);
        expect(saved!.voiceLabelFile, 'audio/voice_label.wav');
        final voiceFile = File(
          p.join(storage.parentStudioCardDir(saved!.id).path, 'audio', 'voice_label.wav'),
        );
        expect(await tester.runAsync(voiceFile.exists), isTrue);
      },
    );

    testWidgets(
      'PhotoStudioScreen renders live filter, doodle, text, peekaboo previews and saves all edits',
      (tester) async {
        final draft = ParentStudioCardManifest(
          id: 'photo_live_preview_1',
          type: StudioCardType.photo,
          title: 'Garden Fun',
          createdAt: DateTime.utc(2026, 12, 29),
          recipientProfileIds: const ['all'],
          mediaFile: 'media.jpg',
        );
        final media = PickedStudioMedia(
          type: StudioCardType.photo,
          filename: 'garden.jpg',
          bytes: Uint8List.fromList(List<int>.filled(512, 0xBB)),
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
                            voiceRecorder: _TestVoiceRecorder(),
                            voicePlayer: _TestVoicePlayer(),
                          ),
                        ),
                      );
                    },
                    child: const Text('Open Photo'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Photo'));
        await tester.pumpAndSettle();

        // Filter
        await tester.tap(find.text('Filters'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('photo-filter-warm')));
        await tester.pumpAndSettle();

        // Draw & Text
        await tester.tap(find.text('Draw & Text'));
        await tester.pumpAndSettle();
        await tester.drag(
          find.byKey(const ValueKey('photo-studio-canvas')),
          const Offset(80, 40),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('photo-add-text-btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('photo-text-input')),
          'Sunny Day!',
        );
        await tester.tap(find.byKey(const ValueKey('photo-text-save-btn')));
        await tester.pumpAndSettle();

        // Peekaboo live preview
        await tester.tap(find.byKey(const ValueKey('photo-peekaboo-switch')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('photo-peekaboo-preview')), findsOneWidget);

        // Save
        await tester.tap(find.byKey(const ValueKey('photo-studio-save-btn')));
        for (var i = 0; i < 40 && saved == null; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pumpAndSettle();

        expect(saved, isNotNull);
        expect(saved!.photoFilter, 'warm');
        expect(saved!.doodles, isNotEmpty);
        expect(saved!.textOverlays.single.text, 'Sunny Day!');
        expect(saved!.peekabooEnabled, isTrue);
      },
    );

    testWidgets(
      'VideoStudioScreen exposes Post Whole Video, filmstrip timeline with draggable handles, and pinned SFX markers',
      (tester) async {
        final draft = ParentStudioCardManifest(
          id: 'video_filmstrip_1',
          type: StudioCardType.video,
          title: 'Jump!',
          createdAt: DateTime.utc(2026, 12, 29),
          recipientProfileIds: const ['all'],
          mediaFile: 'media.mp4',
          videoTrim: const VideoTrimConfig(startMs: 1000, endMs: 9000),
        );
        final media = PickedStudioMedia(
          type: StudioCardType.video,
          filename: 'jump.mp4',
          bytes: Uint8List.fromList(List<int>.filled(512, 0x33)),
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
                          builder: (_) => VideoStudioScreen(
                            draftManifest: draft,
                            media: media,
                            repository: repo,
                            fallbackDurationMs: 10000,
                          ),
                        ),
                      );
                    },
                    child: const Text('Open Video'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Video'));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('video-post-whole-btn')), findsOneWidget);
        expect(find.byKey(const ValueKey('video-filmstrip-timeline')), findsOneWidget);
        expect(find.byKey(const ValueKey('video-trim-handle-start')), findsOneWidget);
        expect(find.byKey(const ValueKey('video-trim-handle-end')), findsOneWidget);
        expect(find.byKey(const ValueKey('video-timeline-markers-track')), findsOneWidget);

        // Drag start handle right to adjust trim start.
        await tester.drag(
          find.byKey(const ValueKey('video-trim-handle-start')),
          const Offset(40, 0),
        );
        await tester.pumpAndSettle();
        final rangeText = tester
            .widget<Text>(find.byKey(const ValueKey('video-trim-range-label')))
            .data!;
        expect(rangeText, isNot(startsWith('0:01.0')));

        // Drop SFX marker and verify pinned badge appears on timeline.
        final dropBoing = find.byKey(const ValueKey('video-drop-sfx-boing'));
        await tester.scrollUntilVisible(
          dropBoing,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(dropBoing);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('timeline-sfx-pin-vsfx_1')), findsOneWidget);

        // Tap Post Whole Video -> saves full 0..10000ms range.
        await tester.tap(find.byKey(const ValueKey('video-post-whole-btn')));
        for (var i = 0; i < 40 && saved == null; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pumpAndSettle();

        expect(saved, isNotNull);
        expect(saved!.videoTrim!.startMs, 0);
        expect(saved!.videoTrim!.endMs, 10000);
        final savedJson = jsonDecode(
          (await tester.runAsync(
            File(p.join(storage.parentStudioCardDir(saved!.id).path, 'manifest.json'))
                .readAsString,
          ))!,
        );
        expect(savedJson['video_trim']['end_ms'], 10000);
      },
    );
  });
}
