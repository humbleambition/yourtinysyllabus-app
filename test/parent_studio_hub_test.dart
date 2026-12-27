import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:your_tiny_syllabus/models/app_settings.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/models/parent_studio_card.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';
import 'package:your_tiny_syllabus/storage/parent_studio_repository.dart';
import 'package:your_tiny_syllabus/studio/studio_media_services.dart';
import 'package:your_tiny_syllabus/ui/studio/parent_studio_tab.dart';

class _FakeMediaPicker implements StudioMediaPicker {
  _FakeMediaPicker(this.media);
  final PickedStudioMedia media;

  @override
  Future<PickedStudioMedia?> pickPhoto({
    ImageSource source = ImageSource.gallery,
  }) async =>
      media;

  @override
  Future<PickedStudioMedia?> pickVideo({
    ImageSource source = ImageSource.gallery,
  }) async =>
      media;
}

class _FakeShareService implements StudioCardShareService {
  String? lastSharedCardId;
  int lastSharedByteLength = 0;

  @override
  Future<void> shareYtsCard({
    required String cardId,
    required String title,
    required Uint8List zipBytes,
  }) async {
    lastSharedCardId = cardId;
    lastSharedByteLength = zipBytes.length;
  }
}

Future<void> _settleIo(
  WidgetTester tester, {
  bool Function()? until,
  int maxSteps = 50,
}) async {
  for (var i = 0; i < maxSteps; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
    if (until != null && until()) break;
  }
}

void main() {
  late Directory tmp;
  late OfflineStorageManager storage;
  late ParentStudioRepository repo;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('yts_hub_test_');
    storage = OfflineStorageManager(
      rootDir: tmp,
      parentStudioCapBytes: 100 * 1024 * 1024,
    );
    await storage.initialize();
    repo = ParentStudioRepository(storage: storage);
  });

  tearDown(() async {
    try {
      if (await tmp.exists()) {
        await tmp.delete(recursive: true);
      }
    } catch (_) {
      // Ignore transient Windows file handle lock during test teardown.
    }
  });

  testWidgets(
    'Parent Studio Hub Quick Save saves photo with recipient checkboxes, exports, and deletes',
    (WidgetTester tester) async {

      final kidA = KidProfile(
        id: 'kid_a',
        name: 'Leo',
        birthday: DateTime(2022, 6, 1),
        avatar: '🦁',
      );
      final kidB = KidProfile(
        id: 'kid_b',
        name: 'Mia',
        birthday: DateTime(2024, 3, 15),
        avatar: '🐼',
      );
      final settings = AppSettings(
        profiles: [kidA, kidB],
        activeProfileId: kidA.id,
        onboardingCompleted: true,
        parentStudioCapMb: 100,
      );

      final fakeMedia = PickedStudioMedia(
        type: StudioCardType.photo,
        filename: 'park.jpg',
        bytes: Uint8List.fromList(List<int>.filled(2048, 0xAB)),
      );
      final fakeShare = _FakeShareService();
      var changeNotifications = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ParentStudioTab(
              settings: settings,
              repository: repo,
              mediaPicker: _FakeMediaPicker(fakeMedia),
              shareService: fakeShare,
              onCardsChanged: () => changeNotifications++,
            ),
          ),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pumpAndSettle();

      // Storage meter and Family Cloud moved out of Parent Studio into Controls.
      expect(
        find.byKey(const ValueKey('bucket2-storage-meter-text')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('family-offline-storage-meter-text')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('studio-family-cloud-tile')),
        findsNothing,
      );

      // Tap "+ Add Photo / Video"
      await tester.tap(find.byKey(const ValueKey('studio-add-media-btn')));
      await tester.pumpAndSettle();

      // Choose Photo from Library
      await tester.tap(find.byKey(const ValueKey('pick-photo-gallery')));
      await tester.pumpAndSettle();

      // Quick Save screen opens
      expect(find.text('Quick Save Photo'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('quick-save-title')),
        'Park Duck',
      );

      // Uncheck All Kids -> switches to kidA only (Leo)
      await tester.tap(find.byKey(const ValueKey('recipient-all-kids')));
      await tester.pumpAndSettle();

      // Scroll down to Save to Feed and tap it
      await tester.drag(find.byType(ListView).last, const Offset(0, -450));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('quick-save-submit')));
      await _settleIo(tester, until: () => changeNotifications == 1);
      await tester.pumpAndSettle();

      // Card appears in grid with title and Leo recipient badge
      expect(find.text('Park Duck'), findsOneWidget);
      expect(find.text('Leo'), findsOneWidget);
      expect(changeNotifications, 1);

      final cards = await tester.runAsync(repo.listCards);
      expect(cards!.length, 1);
      expect(cards.single.recipientProfileIds, ['kid_a']);

      // Export .ytscard
      await tester.tap(find.byTooltip('Export .ytscard'));
      await _settleIo(tester, until: () => fakeShare.lastSharedCardId != null);
      expect(fakeShare.lastSharedCardId, cards.single.id);
      expect(fakeShare.lastSharedByteLength, greaterThan(1000));

      // Delete card
      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await _settleIo(tester, until: () => changeNotifications == 2);

      expect(await tester.runAsync(repo.listCards), isEmpty);
      expect(changeNotifications, 2);
    },
  );
}
