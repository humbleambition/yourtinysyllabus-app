import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/models/app_settings.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/models/parent_studio_card.dart';
import 'package:your_tiny_syllabus/player/local_card_server.dart';
import 'package:your_tiny_syllabus/services/family_cloud/cloud_drive_providers.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_models.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';
import 'package:your_tiny_syllabus/storage/parent_studio_repository.dart';
import 'package:your_tiny_syllabus/studio/studio_media_services.dart';
import 'package:your_tiny_syllabus/ui/parent/family_cloud_screen.dart';
import 'package:your_tiny_syllabus/ui/studio/photo_studio_screen.dart';
import 'package:your_tiny_syllabus/ui/studio/quick_save_sheet.dart';

class _RecordingVoiceMock implements StudioVoiceRecorder {
  _RecordingVoiceMock({required this.clips});

  final List<RecordedVoiceClip> clips;
  int _idx = 0;
  bool _recording = false;

  @override
  bool get isRecording => _recording;

  @override
  Future<void> startRecording() async {
    _recording = true;
  }

  @override
  Future<RecordedVoiceClip?> stopRecording() async {
    if (!_recording) return null;
    _recording = false;
    final clip = clips[_idx < clips.length ? _idx : clips.length - 1];
    _idx++;
    return clip;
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

class _ToggleVoicePlayerMock implements StudioVoicePlayer {
  final ValueNotifier<bool> _playing = ValueNotifier<bool>(false);
  final List<Uint8List> playedBytes = [];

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
    playedBytes.add(bytes);
    _playing.value = true;
  }

  @override
  Future<void> stop() async {
    _playing.value = false;
  }

  @override
  Future<void> dispose() async {
    _playing.value = false;
    _playing.dispose();
  }
}

void main() {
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

  group('Family Cloud Sync Share / Contributor audit', () {
    testWidgets(
      'unlinked 2-child Managing Parent sees Share + Share All Folders, auto-provisions on Share, and hides all stale controls',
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
        );

        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) => FamilyCloudScreen(
                settings: settings,
                providerFactory: (_) => cloud,
                onSettingsChanged: (updated) =>
                    setState(() => settings = updated),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Stale controls & forbidden copy must not appear.
        expect(find.text('Find Shared'), findsNothing);
        expect(find.text('Create Folder'), findsNothing);
        expect(
          find.byKey(const ValueKey('cloud-discover-shared-btn')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('link-child-folder-kid_leo')),
          findsNothing,
        );
        expect(find.textContaining('Zero server middleman'), findsNothing);
        expect(find.textContaining('Zero Server Middleman'), findsNothing);
        expect(find.textContaining('OAuth'), findsNothing);
        expect(find.textContaining('Copy Fallback Link'), findsNothing);
        expect(find.textContaining('Invite by Email'), findsNothing);

        // Both per-child Share buttons and Share All Folders are visible.
        expect(
          find.byKey(const ValueKey('email-share-child-kid_leo')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('email-share-child-kid_mia')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('share-all-folders-btn')),
          findsOneWidget,
        );

        // Tapping Share on unlinked Leo auto-provisions and shares by email.
        final leoShareBtn =
            find.byKey(const ValueKey('email-share-child-kid_leo'));
        await tester.scrollUntilVisible(
          leoShareBtn,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(leoShareBtn);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('email-share-input')),
          'grandma@gmail.com',
        );
        await tester.tap(find.byKey(const ValueKey('email-share-submit-btn')));
        await tester.pumpAndSettle();

        expect(
          settings.familyCloudConfig.childFolders['kid_leo']!.sharedWithEmails,
          contains('grandma@gmail.com'),
        );
        expect(
          settings.familyCloudConfig.childFolders.keys,
          containsAll(['kid_leo', 'kid_mia']),
        );

        // Share All Folders adds grandpa@gmail.com to both children.
        final shareAllBtn =
            find.byKey(const ValueKey('share-all-folders-btn'));
        await tester.scrollUntilVisible(
          shareAllBtn,
          -200,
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
          containsAll(['grandma@gmail.com', 'grandpa@gmail.com']),
        );
        expect(
          settings.familyCloudConfig.childFolders['kid_mia']!.sharedWithEmails,
          contains('grandpa@gmail.com'),
        );

        // Contributor hides all Share, Share All Folders, and Unlink buttons.
        final roleSelector = find.byKey(const ValueKey('cloud-role-selector'));
        await tester.scrollUntilVisible(
          roleSelector,
          -300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(roleSelector);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Contributor'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('child-folder-card-kid_leo')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('email-share-child-kid_leo')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('email-share-child-kid_mia')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('share-all-folders-btn')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('unlink-child-folder-kid_leo')),
          findsNothing,
        );
      },
    );

    testWidgets(
      '1-child Managing Parent shows per-child Share and hides Share All Folders',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 1920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: FamilyCloudScreen(
              settings: AppSettings(
                profiles: [kidLeo],
                activeProfileId: kidLeo.id,
                onboardingCompleted: true,
              ),
              onSettingsChanged: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('email-share-child-kid_leo')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('share-all-folders-btn')),
          findsNothing,
        );
        expect(find.text('Find Shared'), findsNothing);
        expect(find.text('Create Folder'), findsNothing);
      },
    );
  });

  group('LocalCardServer HTTP Range (206) safety', () {
    late Directory tmp;
    late LocalCardServer server;
    late Uint8List payload;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('yts_range_test_');
      final bucket = Directory('${tmp.path}/parent_studio/card_rng');
      await bucket.create(recursive: true);
      payload = Uint8List.fromList(List<int>.generate(100, (i) => i));
      await File('${bucket.path}/video.mp4').writeAsBytes(payload);
      server = LocalCardServer(
        localBuckets: {'parent_studio': Directory('${tmp.path}/parent_studio')},
      );
      await server.start();
    });

    tearDown(() async {
      await server.stop();
      try {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      } catch (_) {}
    });

    Future<({int status, String? contentRange, int? contentLength, List<int> body})>
        sendRange(String method, String? rangeHeader) async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      final client = HttpClient();
      try {
        final uri = server.urlForLocalCard(
          'parent_studio',
          'card_rng',
          entryFile: 'video.mp4',
        );
        final req = await client.openUrl(method, uri);
        if (rangeHeader != null) {
          req.headers.set(HttpHeaders.rangeHeader, rangeHeader);
        }
        final res = await req.close();
        final chunks = <int>[];
        await for (final c in res) {
          chunks.addAll(c);
        }
        return (
          status: res.statusCode,
          contentRange: res.headers.value(HttpHeaders.contentRangeHeader),
          contentLength: res.contentLength,
          body: chunks,
        );
      } finally {
        client.close(force: true);
        HttpOverrides.global = prevOverrides;
      }
    }

    test('handles standard, open-ended, suffix, HEAD, and invalid ranges per RFC 9110', () async {
      // Standard range
      final r1 = await sendRange('GET', 'bytes=0-9');
      expect(r1.status, HttpStatus.partialContent);
      expect(r1.contentRange, 'bytes 0-9/100');
      expect(r1.body, payload.sublist(0, 10));

      // Open-ended range
      final r2 = await sendRange('GET', 'bytes=90-');
      expect(r2.status, HttpStatus.partialContent);
      expect(r2.contentRange, 'bytes 90-99/100');
      expect(r2.body, payload.sublist(90, 100));

      // Suffix range (last 10 bytes)
      final r3 = await sendRange('GET', 'bytes=-10');
      expect(r3.status, HttpStatus.partialContent);
      expect(r3.contentRange, 'bytes 90-99/100');
      expect(r3.body, payload.sublist(90, 100));

      // HEAD with range
      final r4 = await sendRange('HEAD', 'bytes=0-9');
      expect(r4.status, HttpStatus.partialContent);
      expect(r4.contentRange, 'bytes 0-9/100');
      expect(r4.contentLength, 10);
      expect(r4.body, isEmpty);

      // Invalid / out-of-range
      for (final bad in ['bytes=500-600', 'bytes=abc-def', 'bytes=-0', 'bytes=-']) {
        final rBad = await sendRange('GET', bad);
        expect(
          rBad.status,
          HttpStatus.requestedRangeNotSatisfiable,
          reason: 'Expected 416 for Range: $bad',
        );
        expect(rBad.contentRange, 'bytes */100');
      }
    });
  });

  group('Parent Studio voice auto-reset, .ytscard round-trip & 1-child recipient UX', () {
    late Directory tmp;
    late OfflineStorageManager storage;
    late ParentStudioRepository repo;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('yts_audit_studio_');
      storage = OfflineStorageManager(
        rootDir: tmp,
        parentStudioCapBytes: 50 * 1024 * 1024,
      );
      await storage.initialize();
      repo = ParentStudioRepository(storage: storage);
    });

    tearDown(() async {
      try {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      } catch (_) {}
    });

    test('PlatformStudioVoicePlayer estimates WAV duration and auto-resets isPlaying', () async {
      const channel = MethodChannel('test.yts.voice_autoreset');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => null);
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final wav = LocalFallbackVoiceRecorder.synthesizeGentleChimeWav(
        durationMs: 250,
      );
      final estMs = PlatformStudioVoicePlayer.estimateWavDurationMs(wav);
      expect(estMs, inInclusiveRange(220, 280));
      expect(
        PlatformStudioVoicePlayer.estimateWavDurationMs(Uint8List.fromList([1, 2, 3])),
        isNull,
      );

      final player = PlatformStudioVoicePlayer(
        channel: channel,
        tempDirProvider: () async => tmp,
      );
      addTearDown(player.dispose);

      await player.playBytes(wav, extension: '.wav', durationMs: 60);
      expect(player.isPlaying, isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 280));
      expect(player.isPlaying, isFalse);

      await player.playBytes(wav, extension: '.wav', durationMs: 2000);
      expect(player.isPlaying, isTrue);
      await player.stop();
      expect(player.isPlaying, isFalse);
    });

    testWidgets(
      'PhotoStudioScreen updates voice play icon live, replaces old voice key on re-record, and round-trips full .ytscard',
      (tester) async {
        final wav1 = LocalFallbackVoiceRecorder.synthesizeGentleChimeWav(
          durationMs: 300,
        );
        final wav2 = LocalFallbackVoiceRecorder.synthesizeGentleChimeWav(
          durationMs: 420,
        );
        final recorder = _RecordingVoiceMock(
          clips: [
            RecordedVoiceClip(bytes: wav1, extension: '.m4a', durationMs: 300),
            RecordedVoiceClip(bytes: wav2, extension: '.wav', durationMs: 420),
          ],
        );
        final player = _ToggleVoicePlayerMock();
        addTearDown(player.dispose);

        final draft = ParentStudioCardManifest(
          id: 'photo_roundtrip_1',
          type: StudioCardType.photo,
          title: 'Backyard Fun',
          createdAt: DateTime.utc(2026, 12, 30),
          recipientProfileIds: const ['all'],
          mediaFile: 'media.jpg',
        );
        final media = PickedStudioMedia(
          type: StudioCardType.photo,
          filename: 'yard.jpg',
          bytes: Uint8List.fromList(List<int>.filled(512, 0xEE)),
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
                            voiceRecorder: recorder,
                            voicePlayer: player,
                          ),
                        ),
                      );
                    },
                    child: const Text('Open Studio'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Studio'));
        await tester.pumpAndSettle();

        // Record first clip (.m4a), then re-record (.wav) -> old .m4a key dropped.
        final recordBtn =
            find.byKey(const ValueKey('photo-studio-voice-record-btn'));
        await tester.tap(recordBtn);
        await tester.pumpAndSettle();
        await tester.tap(recordBtn);
        await tester.pumpAndSettle();

        await tester.tap(recordBtn);
        await tester.pumpAndSettle();
        await tester.tap(recordBtn);
        await tester.pumpAndSettle();

        // Play button flips icon from play to stop while playing.
        final playBtn =
            find.byKey(const ValueKey('photo-studio-voice-play-btn'));
        expect(find.byIcon(Icons.play_circle_fill_rounded), findsOneWidget);
        await tester.tap(playBtn);
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.stop_circle_rounded), findsOneWidget);
        await tester.tap(playBtn);
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.play_circle_fill_rounded), findsOneWidget);

        // Draw & Text before placing centered sticker at (0.5, 0.5).
        await tester.tap(find.text('Draw & Text'));
        await tester.pumpAndSettle();
        await tester.drag(
          find.byKey(const ValueKey('photo-studio-canvas')),
          const Offset(70, 35),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('photo-add-text-btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('photo-text-input')),
          'Yay!',
        );
        await tester.tap(find.byKey(const ValueKey('photo-text-save-btn')));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Filters'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('photo-filter-bright')));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Stickers'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('add-sticker-crown')));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Crop/Rotate'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('photo-rotate-90-btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('photo-peekaboo-switch')));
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
        final zipBytes = await tester.runAsync(
          () => repo.exportYtsCardBytes(saved!.id),
        );
        final archive = ZipDecoder().decodeBytes(zipBytes!);
        final fileNames = archive.files.map((f) => f.name).toSet();
        expect(fileNames, contains('audio/voice_label.wav'));
        expect(fileNames, isNot(contains('audio/voice_label.m4a')));

        final manifestJson = jsonDecode(
          utf8.decode(
            archive.files
                .firstWhere((f) => f.name == 'manifest.json')
                .content as List<int>,
          ),
        ) as Map<String, dynamic>;
        final rt = ParentStudioCardManifest.fromJson(manifestJson);
        expect(rt.photoFilter, 'bright');
        expect(rt.crop.rotationQuarterTurns, 1);
        expect(rt.stickers.single.stickerKey, 'crown');
        expect(rt.doodles, isNotEmpty);
        expect(rt.textOverlays.single.text, 'Yay!');
        expect(rt.peekabooEnabled, isTrue);
        expect(rt.voiceLabelFile, 'audio/voice_label.wav');
      },
    );

    testWidgets(
      'QuickSaveStudioScreen skips recipient heading/checkboxes for 1 child and shows them for 2+ children',
      (tester) async {
        final media = PickedStudioMedia(
          type: StudioCardType.photo,
          filename: 'smile.jpg',
          bytes: Uint8List.fromList(List<int>.filled(256, 0xAA)),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: QuickSaveStudioScreen(
              media: media,
              profiles: [kidLeo],
              repository: repo,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Who should see this card?'), findsNothing);
        expect(find.byKey(const ValueKey('recipient-all-kids')), findsNothing);
        expect(find.text('For Leo'), findsOneWidget);

        await tester.pumpWidget(
          MaterialApp(
            home: QuickSaveStudioScreen(
              media: media,
              profiles: [kidLeo, kidMia],
              repository: repo,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Who should see this card?'), findsOneWidget);
        expect(find.byKey(const ValueKey('recipient-all-kids')), findsOneWidget);
      },
    );
  });
}
