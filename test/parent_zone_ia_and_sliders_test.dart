import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/core/parent_gate_session.dart';
import 'package:your_tiny_syllabus/models/app_settings.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/services/billing/billing_provider.dart';
import 'package:your_tiny_syllabus/services/billing/entitlement_service.dart';
import 'package:your_tiny_syllabus/services/billing/fake_store_billing_adapter.dart';
import 'package:your_tiny_syllabus/services/suggestion_service.dart';
import 'package:your_tiny_syllabus/storage/app_state_store.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';
import 'package:your_tiny_syllabus/storage/parent_studio_repository.dart';
import 'package:your_tiny_syllabus/ui/gate/parent_gate_guard.dart';
import 'package:your_tiny_syllabus/ui/parent/content_controls_tab.dart';
import 'package:your_tiny_syllabus/ui/parent/suggest_and_about_tab.dart';
import 'package:your_tiny_syllabus/ui/studio/parent_studio_tab.dart';

void main() {
  group('Parent Zone IA & Naming Cleanup', () {
    late Directory tmp;
    late OfflineStorageManager storage;
    late ParentStudioRepository repo;
    late EntitlementService entitlements;

    final kidLeo = KidProfile(
      id: 'kid_leo',
      name: 'Leo',
      avatar: '🦁',
      birthday: DateTime(2022, 6, 1),
      languageWeights: const {'en': 62, 'zh-TW': 17, 'es': 21},
    );

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('yts_ia_sliders_');
      storage = OfflineStorageManager(
        rootDir: Directory('${tmp.path}/b'),
        parentStudioCapBytes: 250 * 1024 * 1024,
      );
      await storage.initialize();
      repo = ParentStudioRepository(storage: storage);
      entitlements = EntitlementService(
        provider: StoreBillingProvider(adapter: FakeStoreBillingAdapter()),
        stateDir: Directory('${tmp.path}/ent'),
      );
      await entitlements.initialize();
    });

    tearDown(() async {
      try {
        if (await tmp.exists()) {
          await tmp.delete(recursive: true);
        }
      } catch (_) {}
    });

    testWidgets(
      'ParentStudioTab contains no storage meter, Family Cloud, Invite Contributors, or Bucket labels',
      (tester) async {
        final settings = AppSettings(
          profiles: [kidLeo],
          activeProfileId: kidLeo.id,
          onboardingCompleted: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ParentStudioTab(
                settings: settings,
                repository: repo,
                onCardsChanged: () {},
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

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
        expect(find.textContaining('Bucket 1'), findsNothing);
        expect(find.textContaining('Bucket 2'), findsNothing);
        expect(find.text('Family Cloud Sync'), findsNothing);
        expect(find.text('Invite Contributors'), findsNothing);
      },
    );

    testWidgets(
      'ContentControlsTab hosts YTS Offline Cards, Your Family Offline Cards meter, Family Cloud Sync, Invite Contributors, and About & Compliance',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 1920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var familyCloudOpened = false;
        var contributorJoinOpened = false;
        final settings = AppSettings(
          profiles: [kidLeo],
          activeProfileId: kidLeo.id,
          onboardingCompleted: true,
          parentStudioCapMb: 250,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ContentControlsTab(
                settings: settings,
                profile: kidLeo,
                onSettingsChanged: (_) {},
                onProfileChanged: (_) {},
                stateStore: AppStateStore(directory: tmp),
                studioRepository: repo,
                onOpenFamilyCloud: () => familyCloudOpened = true,
                onOpenContributorJoin: () => contributorJoinOpened = true,
                entitlementService: entitlements,
                parentGateGuard: ParentGateGuard(
                  session: ParentGateSession()..grant(),
                  prompt: (_) async => true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final scroll = find.byType(Scrollable).first;

        // Expand Offline Storage section (collapsed by default).
        final storageHeader =
            find.byKey(const ValueKey('controls-section-offline-storage'));
        await tester.scrollUntilVisible(
          storageHeader,
          300,
          scrollable: scroll,
        );
        await tester.ensureVisible(storageHeader);
        await tester.pumpAndSettle();
        await tester.tap(storageHeader);
        await tester.pumpAndSettle();

        // Renamed storage labels & live meter live in Controls.
        await tester.scrollUntilVisible(
          find.text('YTS Offline Cards (play-time rolling queue)'),
          300,
          scrollable: scroll,
        );
        expect(find.textContaining('YTS Offline Cards'), findsWidgets);

        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('family-offline-storage-meter-text')),
          300,
          scrollable: scroll,
        );
        expect(
          find.textContaining('Your Family Offline Cards'),
          findsWidgets,
        );
        expect(
          find.byKey(const ValueKey('family-offline-storage-meter-text')),
          findsOneWidget,
        );

        // Family Cloud Sync & Invite Contributors live in Controls.
        final cloudTile =
            find.byKey(const ValueKey('controls-family-cloud-tile'));
        await tester.scrollUntilVisible(cloudTile, 300, scrollable: scroll);
        final inviteBtn =
            find.byKey(const ValueKey('controls-invite-contributors-btn'));
        await tester.scrollUntilVisible(inviteBtn, 300, scrollable: scroll);
        await tester.ensureVisible(inviteBtn);
        await tester.pumpAndSettle();
        expect(cloudTile, findsOneWidget);
        expect(inviteBtn, findsOneWidget);
        expect(
          find.byKey(const ValueKey('controls-join-contributor-btn')),
          findsOneWidget,
        );

        await tester.tap(inviteBtn);
        await tester.pump();
        expect(familyCloudOpened, isTrue);

        final joinBtn =
            find.byKey(const ValueKey('controls-join-contributor-btn'));
        await tester.ensureVisible(joinBtn);
        await tester.pumpAndSettle();
        await tester.tap(joinBtn);
        await tester.pump();
        expect(contributorJoinOpened, isTrue);

        // About & Compliance moved into Controls.
        final aboutHeader = find.text('About & Compliance');
        await tester.scrollUntilVisible(aboutHeader, 300, scrollable: scroll);
        expect(aboutHeader, findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('CC BY / CC BY-SA Credits'),
          300,
          scrollable: scroll,
        );
        expect(
          find.byKey(const ValueKey('about-manage-plan-tile')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('about-restore-purchases-tile')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('about-backup-tile')), findsOneWidget);
        expect(find.text('Privacy Policy'), findsOneWidget);
        expect(find.text('CC BY / CC BY-SA Credits'), findsOneWidget);

        // Zero legacy Bucket labels.
        expect(find.textContaining('Bucket 1'), findsNothing);
        expect(find.textContaining('Bucket 2'), findsNothing);
      },
    );

    testWidgets(
      'SuggestAndAboutTab is strictly for parent suggestions (zero About & Compliance entries)',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SuggestAndAboutTab(
                settings: AppSettings(profiles: [kidLeo]),
                suggestionService: SuggestionService(queueDir: tmp),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Suggest a Topic or Game'), findsOneWidget);
        expect(find.byKey(const ValueKey('suggest-idea-input')), findsOneWidget);
        expect(find.byKey(const ValueKey('suggest-send-btn')), findsOneWidget);

        expect(find.text('About & Compliance'), findsNothing);
        expect(
          find.byKey(const ValueKey('about-manage-plan-tile')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('about-restore-purchases-tile')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('about-backup-tile')), findsNothing);
        expect(find.text('Privacy Policy'), findsNothing);
        expect(find.text('CC BY / CC BY-SA Credits'), findsNothing);
      },
    );

    test('zero parent-facing UI files contain "Bucket 1" or "Bucket 2" copy', () {
      final uiDir = Directory('lib/ui');
      expect(uiDir.existsSync(), isTrue);
      final bucketLabelPattern = RegExp(
        r'''(['"])[^'"\n]*\bBucket\s+[12]\b[^'"\n]*\1''',
        caseSensitive: false,
      );
      final offenders = <String>[];
      for (final entity in uiDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final src = entity.readAsStringSync();
        for (final match in bucketLabelPattern.allMatches(src)) {
          offenders.add('${entity.path}: ${match.group(0)}');
        }
      }
      expect(offenders, isEmpty);
    });
  });

  group('Language Rotation Sliders (1% increments + Equal Split 33/33/34)', () {
    testWidgets(
      'sliders use 1% increments (divisions == 100) and Equal Split resets to 33/33/34',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 1920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var currentProfile = KidProfile(
          id: 'kid_leo',
          name: 'Leo',
          avatar: '🦁',
          birthday: DateTime(2022, 6, 1),
          languageWeights: const {'en': 62, 'zh-TW': 17, 'es': 21},
        );

        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                return Scaffold(
                  body: ContentControlsTab(
                    settings: AppSettings(
                      profiles: [currentProfile],
                      activeProfileId: currentProfile.id,
                    ),
                    profile: currentProfile,
                    onSettingsChanged: (_) {},
                    onProfileChanged: (updated) {
                      setState(() => currentProfile = updated);
                    },
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final enSlider = tester.widget<Slider>(
          find.byKey(const ValueKey('lang-slider-en')),
        );
        final zhSlider = tester.widget<Slider>(
          find.byKey(const ValueKey('lang-slider-zh-TW')),
        );
        final esSlider = tester.widget<Slider>(
          find.byKey(const ValueKey('lang-slider-es')),
        );

        expect(enSlider.divisions, 100);
        expect(zhSlider.divisions, 100);
        expect(esSlider.divisions, 100);
        expect(enSlider.min, 0);
        expect(enSlider.max, 100);

        // Non-5% 1% increment updates accurately without snapping to multiples of 5.
        enSlider.onChanged!(37);
        await tester.pumpAndSettle();
        expect(currentProfile.languageWeights['en'], 37.0);
        expect(find.text('37%'), findsOneWidget);

        zhSlider.onChanged!(29);
        await tester.pumpAndSettle();
        expect(currentProfile.languageWeights['zh-TW'], 29.0);
        expect(find.text('29%'), findsOneWidget);

        // Tap Equal Split (33/33/34) to recover cleanly.
        await tester.tap(find.byKey(const ValueKey('lang-equal-split-btn')));
        await tester.pumpAndSettle();

        expect(currentProfile.languageWeights['en'], 33.0);
        expect(currentProfile.languageWeights['zh-TW'], 33.0);
        expect(currentProfile.languageWeights['es'], 34.0);
        expect(find.text('33%'), findsNWidgets(2));
        expect(find.text('34%'), findsOneWidget);
      },
    );
  });
}
