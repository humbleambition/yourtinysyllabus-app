import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/models/parent_studio_card.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';
import 'package:your_tiny_syllabus/storage/parent_studio_repository.dart';
import 'package:your_tiny_syllabus/studio/studio_audio_synthesizer.dart';
import 'package:your_tiny_syllabus/studio/studio_media_services.dart';
import 'package:your_tiny_syllabus/studio/wipe_coordinate_mapper.dart';
import 'package:your_tiny_syllabus/studio/ytscard_html_generator.dart';
import 'package:your_tiny_syllabus/ui/studio/photo_studio_screen.dart';
import 'package:your_tiny_syllabus/ui/studio/video_studio_screen.dart';

class _SpyVoiceRecorder implements StudioVoiceRecorder {
  bool _recording = false;
  int startCount = 0;
  int stopCount = 0;
  int cancelCount = 0;
  int disposeCount = 0;
  final Uint8List clipBytes =
      LocalFallbackVoiceRecorder.synthesizeGentleChimeWav(durationMs: 420);

  @override
  bool get isRecording => _recording;

  @override
  Future<void> startRecording() async {
    startCount++;
    _recording = true;
  }

  @override
  Future<RecordedVoiceClip?> stopRecording() async {
    if (!_recording) return null;
    _recording = false;
    stopCount++;
    return RecordedVoiceClip(
      bytes: clipBytes,
      extension: '.wav',
      durationMs: 420,
      filePath: '/tmp/recorded_hotspot.wav',
    );
  }

  @override
  Future<void> cancelRecording() async {
    _recording = false;
    cancelCount++;
  }

  @override
  Future<void> dispose() async {
    _recording = false;
    disposeCount++;
  }
}

class _SpyVoicePlayer implements StudioVoicePlayer {
  final ValueNotifier<bool> _playing = ValueNotifier<bool>(false);
  final List<({int byteLength, String extension, String? filePath})> playCalls =
      [];
  int stopCalls = 0;
  int disposeCalls = 0;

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
    playCalls.add((
      byteLength: bytes.length,
      extension: extension,
      filePath: filePath,
    ));
    _playing.value = true;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    _playing.value = false;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    _playing.value = false;
    _playing.dispose();
  }
}

class _SpyAudioMixer implements StudioAudioMixer {
  String? _activeMusicTrackId;
  double _musicVolume = 0.35;
  bool _disposed = false;

  final List<String> musicStarts = [];
  final List<({String sfxId, String? musicActiveDuringSfx})> sfxCalls = [];
  int stopMusicCalls = 0;
  int stopAllCalls = 0;
  int disposeCalls = 0;

  @override
  String? get activeMusicTrackId => _activeMusicTrackId;

  @override
  double get musicVolume => _musicVolume;

  @override
  bool get isDisposed => _disposed;

  @override
  Future<void> startMusic(String trackId, {double volume = 0.35}) async {
    _activeMusicTrackId = trackId;
    _musicVolume = volume;
    musicStarts.add(trackId);
  }

  @override
  Future<void> setMusicVolume(double volume) async {
    _musicVolume = volume;
  }

  @override
  Future<void> stopMusic() async {
    stopMusicCalls++;
    _activeMusicTrackId = null;
  }

  @override
  Future<void> playSfx(String sfxId) async {
    // Record whether background music remained active when SFX played.
    sfxCalls.add((
      sfxId: sfxId,
      musicActiveDuringSfx: _activeMusicTrackId,
    ));
  }

  @override
  Future<void> stopAll() async {
    stopAllCalls++;
    _activeMusicTrackId = null;
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    disposeCalls++;
    _activeMusicTrackId = null;
  }
}

void main() {
  group('Hide-and-Find Wipe Coordinate Alignment', () {
    test('maps coordinates accurately across portrait safe areas, landscape tablet pillarboxing, and HiDPI scaling', () {
      // 1. Portrait phone with top notch (59px) and bottom home bar (34px).
      final portraitStage = WipeCoordinateMapper.computeStageRect(
        viewportSize: const Size(390, 844),
        safeArea: const EdgeInsets.only(top: 59, bottom: 34),
        targetAspectRatio: 9 / 16,
      );
      expect(portraitStage.top, greaterThanOrEqualTo(59));
      expect(portraitStage.bottom, lessThanOrEqualTo(844 - 34));

      final centerNorm = WipeCoordinateMapper.clientToNormalized(
        clientPosition: portraitStage.center,
        stageRect: portraitStage,
      );
      expect(centerNorm, isNotNull);
      expect(centerNorm!.dx, closeTo(0.5, 1e-6));
      expect(centerNorm.dy, closeTo(0.5, 1e-6));

      // 2. Landscape tablet (1180x820) with safe area -> horizontally pillarboxed 9:16 stage.
      final tabletStage = WipeCoordinateMapper.computeStageRect(
        viewportSize: const Size(1180, 820),
        safeArea: const EdgeInsets.all(20),
        targetAspectRatio: 9 / 16,
      );
      expect(tabletStage.left, greaterThan(300));
      expect(tabletStage.width / tabletStage.height, closeTo(9 / 16, 1e-6));

      // Pointer in left pillarbox returns null when clampToStage is false.
      expect(
        WipeCoordinateMapper.clientToNormalized(
          clientPosition: const Offset(50, 410),
          stageRect: tabletStage,
          clampToStage: false,
        ),
        isNull,
      );

      // HiDPI 3x canvas backing store maps top-left of stage to (0,0) and bottom-right to (W*3, H*3).
      final canvasPxSize = Size(tabletStage.width * 3, tabletStage.height * 3);
      final topLeftPx = WipeCoordinateMapper.clientToCanvas(
        clientPosition: tabletStage.topLeft,
        stageRect: tabletStage,
        canvasPixelSize: canvasPxSize,
      )!;
      final centerPx = WipeCoordinateMapper.clientToCanvas(
        clientPosition: tabletStage.center,
        stageRect: tabletStage,
        canvasPixelSize: canvasPxSize,
      )!;
      expect(topLeftPx.dx, closeTo(0, 1e-6));
      expect(topLeftPx.dy, closeTo(0, 1e-6));
      expect(centerPx.dx, closeTo(canvasPxSize.width * 0.5, 1e-6));
      expect(centerPx.dy, closeTo(canvasPxSize.height * 0.5, 1e-6));

      // Brush radius scales proportionally with DPR.
      final brush1x = WipeCoordinateMapper.wipeBrushRadiusPx(
        stageCssSize: tabletStage.size,
        canvasPixelSize: tabletStage.size,
      );
      final brush3x = WipeCoordinateMapper.wipeBrushRadiusPx(
        stageCssSize: tabletStage.size,
        canvasPixelSize: canvasPxSize,
      );
      expect(brush3x, closeTo(brush1x * 3, 1e-6));
    });

    test('hit-tests wipe targets with aspect-ratio correction and rotates normalized points cleanly', () {
      const stageSize = Size(360, 640);
      expect(
        WipeCoordinateMapper.doesWipeHitTarget(
          wipeNormalized: const Offset(0.5, 0.5),
          wipeRadiusCss: 44,
          targetNormalized: const Offset(0.55, 0.52),
          targetRadiusNorm: 0.12,
          stageCssSize: stageSize,
        ),
        isTrue,
      );
      expect(
        WipeCoordinateMapper.doesWipeHitTarget(
          wipeNormalized: const Offset(0.1, 0.1),
          wipeRadiusCss: 44,
          targetNormalized: const Offset(0.85, 0.85),
          targetRadiusNorm: 0.12,
          stageCssSize: stageSize,
        ),
        isFalse,
      );

      const original = Offset(0.2, 0.3);
      var rotated = original;
      for (var i = 0; i < 4; i++) {
        rotated = WipeCoordinateMapper.rotateNormalized(rotated, 1);
      }
      expect(rotated.dx, closeTo(original.dx, 1e-6));
      expect(rotated.dy, closeTo(original.dy, 1e-6));
    });

    test('generated Peekaboo photo HTML handles safe areas, DPR canvas rect mapping, orientation replay, and WebAudio voice fallback', () {
      final manifest = ParentStudioCardManifest(
        id: 'peekaboo_1',
        type: StudioCardType.photo,
        title: 'Peekaboo Puppy',
        recipientProfileIds: const ['all'],
        mediaFile: 'media.jpg',
        createdAt: DateTime(2026, 12, 26),
        peekabooEnabled: true,
        hotspots: const [
          PhotoHotspot(
            id: 'hs_1',
            x: 0.5,
            y: 0.5,
            label: 'Woof!',
            audioFile: 'audio/hs_1.wav',
          ),
        ],
      );

      final html = YtsCardHtmlGenerator.generate(manifest);
      expect(html, contains('viewport-fit=cover'));
      expect(html, contains('env(safe-area-inset-top'));
      expect(html, contains('canvas.getBoundingClientRect()'));
      expect(html, contains('devicePixelRatio'));
      expect(html, contains('wipeStrokes'));
      expect(html, contains('orientationchange'));
      expect(html, contains('visualViewport'));
      expect(html, contains('ResizeObserver'));
      expect(html, contains('playViaWebAudio'));
      expect(html, contains('decodeAudioData'));
      expect(html, contains('pagehide'));
      expect(html, contains('beforeunload'));
      expect(html, contains('visibilitychange'));
    });
  });

  group('Photo Tap-Action Voice Note Playback & Native Channel', () {
    late Directory tmp;
    late OfflineStorageManager storage;
    late ParentStudioRepository repo;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('yts_photo_voice_');
      storage = OfflineStorageManager(rootDir: Directory('${tmp.path}/b'));
      await storage.initialize();
      repo = ParentStudioRepository(storage: storage);
    });

    tearDown(() async {
      try {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      } catch (_) {}
    });

    testWidgets(
      'PhotoStudioScreen records hotspot voice note, plays/stops voice preview, bundles WAV, and tears down cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 1920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final recorder = _SpyVoiceRecorder();
        final voicePlayer = _SpyVoicePlayer();
        addTearDown(voicePlayer.dispose);

        final draft = ParentStudioCardManifest(
          id: 'photo_voice_card',
          type: StudioCardType.photo,
          title: 'Puppy',
          recipientProfileIds: const ['all'],
          mediaFile: 'media.jpg',
          createdAt: DateTime(2026, 12, 26),
        );
        final media = PickedStudioMedia(
          type: StudioCardType.photo,
          filename: 'puppy.jpg',
          bytes: Uint8List.fromList(List<int>.filled(512, 0xAB)),
        );

        ParentStudioCardManifest? savedManifest;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () async {
                      savedManifest = await Navigator.of(context)
                          .push<ParentStudioCardManifest>(
                        MaterialPageRoute(
                          builder: (_) => PhotoStudioScreen(
                            draftManifest: draft,
                            media: media,
                            repository: repo,
                            voiceRecorder: recorder,
                            voicePlayer: voicePlayer,
                          ),
                        ),
                      );
                    },
                    child: const Text('Open Photo Studio'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Photo Studio'));
        await tester.pumpAndSettle();

        // Tap canvas to place a tap-zone hotspot.
        await tester.tap(find.byKey(const ValueKey('photo-studio-canvas')));
        await tester.pumpAndSettle();

        // Record voice clip (start -> stop).
        final recordBtn = find.byKey(const ValueKey('hotspot-record-btn'));
        expect(recordBtn, findsOneWidget);
        await tester.tap(recordBtn);
        await tester.pumpAndSettle();
        expect(recorder.startCount, 1);

        await tester.tap(recordBtn);
        await tester.pumpAndSettle();
        expect(recorder.stopCount, 1);

        // Play voice preview button appears and plays the recorded bytes/path.
        final playBtn = find.byKey(const ValueKey('hotspot-play-voice-btn'));
        expect(playBtn, findsOneWidget);
        await tester.tap(playBtn);
        await tester.pumpAndSettle();
        expect(voicePlayer.playCalls.length, 1);
        expect(voicePlayer.playCalls.single.byteLength, recorder.clipBytes.length);
        expect(
          voicePlayer.playCalls.single.filePath,
          '/tmp/recorded_hotspot.wav',
        );
        expect(voicePlayer.isPlaying, isTrue);

        // Tapping Play/Stop again stops playback cleanly.
        await tester.tap(playBtn);
        await tester.pumpAndSettle();
        expect(voicePlayer.isPlaying, isFalse);
        expect(voicePlayer.stopCalls, greaterThanOrEqualTo(1));

        // Save hotspot, then save photo card -> bundles audio/hs_1.wav.
        await tester.tap(find.byKey(const ValueKey('hotspot-save-btn')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('photo-studio-save-btn')));
        for (var i = 0; i < 60 && savedManifest == null; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 30));
        }

        expect(savedManifest, isNotNull);
        expect(savedManifest!.hotspots.length, 1);
        expect(savedManifest!.hotspots.single.audioFile, 'audio/hs_1.wav');

        final zipBytes = await tester.runAsync(
          () => repo.exportYtsCardBytes(savedManifest!.id),
        );
        final archive = ZipDecoder().decodeBytes(zipBytes!);
        expect(
          archive.files.any((f) => f.name == 'audio/hs_1.wav'),
          isTrue,
        );
      },
    );

    test('PlatformStudioVoicePlayer materializes temp file, invokes play/stop/dispose, and cleans up temp file', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final channel = const MethodChannel('test/studio_audio_voice');
      final calls = <MethodCall>[];
      String? playedPath;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'playVoiceClip') {
          final args = call.arguments as Map<Object?, Object?>;
          playedPath = args['path'] as String?;
          expect(playedPath, isNotNull);
          expect(File(playedPath!).existsSync(), isTrue);
          expect(File(playedPath!).lengthSync(), greaterThan(44));
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final player = PlatformStudioVoicePlayer(
        channel: channel,
        tempDirProvider: () async => tmp,
      );
      final wav = LocalFallbackVoiceRecorder.synthesizeGentleChimeWav();
      await player.playBytes(wav, extension: '.wav');
      expect(player.isPlaying, isTrue);

      await player.stop();
      expect(player.isPlaying, isFalse);

      await player.dispose();
      expect(
        calls.map((c) => c.method).toList(),
        containsAllInOrder(['playVoiceClip', 'stopVoiceClip', 'disposeAudio']),
      );
      expect(playedPath, isNotNull);
      expect(File(playedPath!).existsSync(), isFalse);
    });
  });

  group('Video Studio Concurrent SFX + Background Music & Teardown', () {
    late Directory tmp;
    late OfflineStorageManager storage;
    late ParentStudioRepository repo;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('yts_video_audio_');
      storage = OfflineStorageManager(rootDir: Directory('${tmp.path}/b'));
      await storage.initialize();
      repo = ParentStudioRepository(storage: storage);
    });

    tearDown(() async {
      try {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      } catch (_) {}
    });

    ParentStudioCardManifest makeDraft(String id) => ParentStudioCardManifest(
          id: id,
          type: StudioCardType.video,
          title: 'Dancing',
          recipientProfileIds: const ['all'],
          mediaFile: 'media.mp4',
          createdAt: DateTime(2026, 12, 26),
          videoTrim: const VideoTrimConfig(startMs: 0, endMs: 12000),
        );

    final dummyVideo = PickedStudioMedia(
      type: StudioCardType.video,
      filename: 'dance.mp4',
      bytes: Uint8List.fromList(List<int>.filled(1024, 0x42)),
    );

    testWidgets(
      'Video SFX plays alongside active background music, and Save immediately stops all audio',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 1920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final mixer = _SpyAudioMixer();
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
                            draftManifest: makeDraft('vid_sfx_music'),
                            media: dummyVideo,
                            repository: repo,
                            audioMixer: mixer,
                          ),
                        ),
                      );
                    },
                    child: const Text('Open Video Studio'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Video Studio'));
        await tester.pumpAndSettle();

        // Select background music track.
        final upbeatChip = find.byKey(const ValueKey('music-track-upbeat'));
        await tester.scrollUntilVisible(
          upbeatChip,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(upbeatChip);
        await tester.pumpAndSettle();
        expect(mixer.activeMusicTrackId, 'upbeat');
        expect(mixer.musicStarts, ['upbeat']);

        // Drop SFX -> plays concurrently while background music stays active!
        final boingChip = find.byKey(const ValueKey('video-drop-sfx-boing'));
        await tester.scrollUntilVisible(
          boingChip,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(boingChip);
        await tester.pumpAndSettle();

        expect(mixer.sfxCalls.length, 1);
        expect(mixer.sfxCalls.single.sfxId, 'boing');
        expect(mixer.sfxCalls.single.musicActiveDuringSfx, 'upbeat');
        expect(mixer.activeMusicTrackId, 'upbeat');

        // Tap Save Card -> background music & SFX stop immediately (no leak!).
        await tester.tap(find.byKey(const ValueKey('video-studio-save-btn')));
        for (var i = 0; i < 60 && saved == null; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 30));
        }

        expect(saved, isNotNull);
        expect(mixer.stopAllCalls, greaterThanOrEqualTo(1));
        expect(mixer.activeMusicTrackId, isNull);
        expect(saved!.videoTrim!.musicTrackId, 'upbeat');
        expect(saved!.videoTrim!.sfxEvents.map((e) => e.sfxId), ['boing']);
      },
    );

    testWidgets(
      'VideoStudioScreen stops background music immediately on back-navigation, app backgrounding, and unmount',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 1920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        // 1. Back-navigation & lifecycle pause teardown.
        final mixer1 = _SpyAudioMixer();
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () {
                      Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => VideoStudioScreen(
                            draftManifest: makeDraft('vid_back'),
                            media: dummyVideo,
                            repository: repo,
                            audioMixer: mixer1,
                          ),
                        ),
                      );
                    },
                    child: const Text('Push'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Push'));
        await tester.pumpAndSettle();

        final calmChip = find.byKey(const ValueKey('music-track-calm'));
        await tester.scrollUntilVisible(
          calmChip,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(calmChip);
        await tester.pumpAndSettle();
        expect(mixer1.activeMusicTrackId, 'calm');

        // App lifecycle backgrounding immediately stops music.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        expect(mixer1.activeMusicTrackId, isNull);
        expect(mixer1.stopAllCalls, greaterThanOrEqualTo(1));

        // Resume app, restart music, then pop route (back-navigation).
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
        await tester.tap(calmChip);
        await tester.pumpAndSettle();
        expect(mixer1.activeMusicTrackId, 'calm');

        final callsBeforePop = mixer1.stopAllCalls;
        Navigator.of(tester.element(find.byType(VideoStudioScreen))).pop();
        await tester.pumpAndSettle();
        expect(mixer1.activeMusicTrackId, isNull);
        expect(mixer1.stopAllCalls, greaterThan(callsBeforePop));

        // 2. Direct unmount teardown.
        final mixer2 = _SpyAudioMixer();
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            home: VideoStudioScreen(
              draftManifest: makeDraft('vid_unmount'),
              media: dummyVideo,
              repository: repo,
              audioMixer: mixer2,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final sillyChip = find.byKey(const ValueKey('music-track-silly'));
        await tester.scrollUntilVisible(
          sillyChip,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(sillyChip);
        await tester.pumpAndSettle();
        await tester.tap(sillyChip);
        await tester.pumpAndSettle();
        expect(mixer2.activeMusicTrackId, 'silly');

        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        expect(mixer2.activeMusicTrackId, isNull);
        expect(mixer2.stopAllCalls, greaterThanOrEqualTo(1));
      },
    );

    test('generated Video HTML uses dual musicGain/sfxGain buses, rAF SFX timing, and full pagehide/visibility teardown', () {
      final manifest = ParentStudioCardManifest(
        id: 'vid_html_1',
        type: StudioCardType.video,
        title: 'Dance Clip',
        recipientProfileIds: const ['all'],
        mediaFile: 'media.mp4',
        createdAt: DateTime(2026, 12, 26),
        videoTrim: const VideoTrimConfig(
          startMs: 1000,
          endMs: 9000,
          musicTrackId: 'upbeat',
          musicVolume: 0.4,
          sfxEvents: [
            VideoSfxEvent(id: 's1', timestampMs: 2500, sfxId: 'boing'),
          ],
        ),
      );

      final html = YtsCardHtmlGenerator.generate(manifest);
      expect(html, contains('musicGain'));
      expect(html, contains('sfxGain'));
      expect(html, contains('requestAnimationFrame'));
      expect(html, contains('triggerSfxUpTo'));
      expect(html, contains('pagehide'));
      expect(html, contains('beforeunload'));
      expect(html, contains('visibilitychange'));
      expect(html, contains('AudioEngine.dispose()'));
    });

    test('PlatformStudioAudioMixer synthesizes valid WAVs, plays SFX alongside music, and cleans up on dispose', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final channel = const MethodChannel('test/studio_audio_mixer');
      final calls = <MethodCall>[];
      final createdPaths = <String>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.arguments is Map<Object?, Object?>) {
          final path = (call.arguments as Map<Object?, Object?>)['path'] as String?;
          if (path != null) {
            expect(File(path).existsSync(), isTrue);
            createdPaths.add(path);
          }
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      // Synthesizer produces valid RIFF WAVE headers for music & SFX.
      final boingWav = StudioAudioSynthesizer.synthesizeSfxWav('boing');
      final upbeatWav = StudioAudioSynthesizer.synthesizeMusicLoopWav('upbeat');
      expect(String.fromCharCodes(boingWav.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(upbeatWav.sublist(0, 4)), 'RIFF');

      final mixer = PlatformStudioAudioMixer(
        channel: channel,
        tempDirProvider: () async => tmp,
      );
      await mixer.startMusic('upbeat', volume: 0.4);
      await mixer.playSfx('boing');
      expect(mixer.activeMusicTrackId, 'upbeat');

      await mixer.stopAll();
      expect(mixer.activeMusicTrackId, isNull);

      await mixer.dispose();
      expect(
        calls.map((c) => c.method).toList(),
        containsAllInOrder([
          'playStudioMusic',
          'playStudioSfx',
          'stopAllStudioAudio',
          'disposeAudio',
        ]),
      );
      for (final path in createdPaths) {
        expect(File(path).existsSync(), isFalse);
      }
    });

    test('WebViewCardPool and CardFeedView tear down pooled WebViews and audio on dispose', () {
      final poolSrc = File('lib/player/webview_card_pool.dart').readAsStringSync();
      final feedSrc = File('lib/player/card_feed_view.dart').readAsStringSync();
      expect(poolSrc, contains('Future<void> dispose()'));
      expect(poolSrc, contains('about:blank'));
      expect(poolSrc, contains('pauseAllAudio()'));
      expect(feedSrc, contains('widget.voicePlayer.stop()'));
      expect(feedSrc, contains('_pool?.dispose()'));
    });
  });
}
