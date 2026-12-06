import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:your_tiny_syllabus/models/parent_studio_card.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';
import 'package:your_tiny_syllabus/storage/parent_studio_repository.dart';
import 'package:your_tiny_syllabus/studio/studio_media_services.dart';
import 'package:your_tiny_syllabus/ui/studio/video_studio_screen.dart';

void main() {
  late Directory tmp;
  late OfflineStorageManager storage;
  late ParentStudioRepository repo;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('yts_video_studio_test_');
    storage = OfflineStorageManager(
      rootDir: tmp,
      parentStudioCapBytes: 50 * 1024 * 1024,
    );
    await storage.initialize();
    repo = ParentStudioRepository(storage: storage);
  });

  tearDown(() async {
    try {
      if (await tmp.exists()) {
        await tmp.delete(recursive: true);
      }
    } catch (_) {}
  });

  testWidgets(
    'VideoStudioScreen bundles trim, mute, background music, and timestamped SFX into .ytscard HTML',
    (WidgetTester tester) async {
      final draft = ParentStudioCardManifest(
        id: 'video_studio_card_1',
        type: StudioCardType.video,
        title: 'Backyard Slide',
        createdAt: DateTime.utc(2026, 12, 5, 15, 0),
        recipientProfileIds: const ['all'],
        mediaFile: 'media.mp4',
        videoTrim: const VideoTrimConfig(startMs: 1500, endMs: 9500),
      );
      final media = PickedStudioMedia(
        type: StudioCardType.video,
        filename: 'slide.mp4',
        bytes: Uint8List.fromList(List<int>.filled(2048, 0x22)),
      );

      ParentStudioCardManifest? savedResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    savedResult = await Navigator.of(context)
                        .push<ParentStudioCardManifest>(
                      MaterialPageRoute(
                        builder: (_) => VideoStudioScreen(
                          draftManifest: draft,
                          media: media,
                          repository: repo,
                          fallbackDurationMs: 12000,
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

      // 1. Toggle Mute Original Audio ON
      await tester.drag(find.byType(ListView), const Offset(0, -180));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('video-mute-switch')));
      await tester.pumpAndSettle();

      // 2. Pick Upbeat background music
      await tester.drag(find.byType(ListView), const Offset(0, -250));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('music-track-upbeat')));
      await tester.pumpAndSettle();

      // 3. Drop two SFX markers on the timeline
      await tester.drag(find.byType(ListView), const Offset(0, -250));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('video-drop-sfx-boing')));
      await tester.tap(find.byKey(const ValueKey('video-drop-sfx-whoosh')));
      await tester.pumpAndSettle();

      // 4. Save Card
      await tester.tap(find.byKey(const ValueKey('video-studio-save-btn')));
      for (var i = 0; i < 40 && savedResult == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();

      expect(savedResult, isNotNull);
      final trim = savedResult!.videoTrim!;
      expect(trim.startMs, 1500);
      expect(trim.endMs, 9500);
      expect(trim.muted, isTrue);
      expect(trim.musicTrackId, 'upbeat');
      expect(trim.sfxEvents.length, 2);
      expect(trim.sfxEvents.map((e) => e.sfxId), ['boing', 'whoosh']);

      // Verify compiled HTML & manifest in Bucket 2
      final htmlFile = File(
        p.join(storage.parentStudioCardDir(draft.id).path, 'index.html'),
      );
      final html = await tester.runAsync(htmlFile.readAsString);
      expect(html, contains('"start_ms":1500'));
      expect(html, contains('"end_ms":9500'));
      expect(html, contains('"muted":true'));
      expect(html, contains('"music_track_id":"upbeat"'));
      expect(html, contains('"sfx_id":"whoosh"'));

      final manifestFile = File(
        p.join(storage.parentStudioCardDir(draft.id).path, 'manifest.json'),
      );
      final manifestJson =
          jsonDecode((await tester.runAsync(manifestFile.readAsString))!);
      expect(manifestJson['video_trim']['music_track_id'], 'upbeat');
      expect(manifestJson['video_trim']['sfx_events'], hasLength(2));
    },
  );
}
