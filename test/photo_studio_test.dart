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
import 'package:your_tiny_syllabus/ui/studio/photo_studio_screen.dart';

void main() {
  late Directory tmp;
  late OfflineStorageManager storage;
  late ParentStudioRepository repo;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('yts_photo_studio_test_');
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
    'PhotoStudioScreen serializes tap-zone hotspots, stickers, crop/rotate, and peekaboo into .ytscard HTML',
    (WidgetTester tester) async {
      final draft = ParentStudioCardManifest(
        id: 'photo_studio_card_1',
        type: StudioCardType.photo,
        title: 'Silly Puppy',
        createdAt: DateTime.utc(2026, 12, 5, 14, 0),
        recipientProfileIds: const ['kid_a'],
        mediaFile: 'media.jpg',
      );
      final media = PickedStudioMedia(
        type: StudioCardType.photo,
        filename: 'puppy.jpg',
        bytes: Uint8List.fromList(List<int>.filled(1024, 0xCC)),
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
                        builder: (_) => PhotoStudioScreen(
                          draftManifest: draft,
                          media: media,
                          repository: repo,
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

      // 1. Tap center of photo canvas to drop a glowing tap-zone hotspot
      await tester.tap(find.byKey(const ValueKey('photo-studio-canvas')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('hotspot-label-input')),
        'Nose!',
      );
      await tester.tap(find.byKey(const ValueKey('hotspot-sfx-giggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('hotspot-save-btn')));
      await tester.pumpAndSettle();

      // 2. Switch to Stickers tool and add a crown sticker
      await tester.tap(find.text('Stickers'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('add-sticker-crown')));
      await tester.pumpAndSettle();

      // 3. Switch to Crop/Rotate and rotate 90° + toggle Fit
      await tester.tap(find.text('Crop/Rotate'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('photo-rotate-90-btn')));
      await tester.tap(find.byKey(const ValueKey('photo-fit-toggle-btn')));
      await tester.pumpAndSettle();

      // 4. Enable Peekaboo Reveal
      await tester.tap(find.byKey(const ValueKey('photo-peekaboo-switch')));
      await tester.pumpAndSettle();

      // 5. Save Card
      await tester.tap(find.byKey(const ValueKey('photo-studio-save-btn')));
      for (var i = 0; i < 40 && savedResult == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();

      expect(savedResult, isNotNull);
      expect(savedResult!.peekabooEnabled, isTrue);
      expect(savedResult!.crop.rotationQuarterTurns, 1);
      expect(savedResult!.crop.fitMode, 'contain');
      expect(savedResult!.stickers.length, 1);
      expect(savedResult!.stickers.single.stickerKey, 'crown');
      expect(savedResult!.hotspots.length, 1);
      expect(savedResult!.hotspots.single.label, 'Nose!');
      expect(savedResult!.hotspots.single.sfxId, 'giggle');
      expect(savedResult!.hotspots.single.x, inInclusiveRange(0.05, 0.95));
      expect(savedResult!.hotspots.single.y, inInclusiveRange(0.05, 0.95));

      // Verify compiled HTML in Bucket 2
      final htmlFile = File(
        p.join(storage.parentStudioCardDir(draft.id).path, 'index.html'),
      );
      final html = await tester.runAsync(htmlFile.readAsString);
      expect(html, contains('"peekaboo_enabled":true'));
      expect(html, contains('"sfx_id":"giggle"'));
      expect(html, contains('lock_swipe'));
      expect(html, contains('unlock_swipe'));
      expect(html, contains('👑'));

      // Also verify JSON manifest on disk matches
      final manifestFile = File(
        p.join(storage.parentStudioCardDir(draft.id).path, 'manifest.json'),
      );
      final manifestJson = jsonDecode((await tester.runAsync(manifestFile.readAsString))!);
      expect(manifestJson['hotspots'], hasLength(1));
    },
  );
}
