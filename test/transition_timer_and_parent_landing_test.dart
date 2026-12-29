import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/core/parent_gate_session.dart';
import 'package:your_tiny_syllabus/core/transition_copy.dart';
import 'package:your_tiny_syllabus/core/transition_timer_controller.dart';
import 'package:your_tiny_syllabus/core/transition_timer_engine.dart';
import 'package:your_tiny_syllabus/engine/presentation_engine.dart';
import 'package:your_tiny_syllabus/models/app_settings.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/models/learning_card.dart';
import 'package:your_tiny_syllabus/models/transition_timer_models.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_models.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_sync_service.dart';
import 'package:your_tiny_syllabus/services/family_cloud/in_memory_family_cloud_provider.dart';
import 'package:your_tiny_syllabus/services/library_packs/device_wifi_checker.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_models.dart';
import 'package:your_tiny_syllabus/services/suggestion_service.dart';
import 'package:your_tiny_syllabus/storage/app_state_store.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';
import 'package:your_tiny_syllabus/storage/parent_studio_repository.dart';
import 'package:your_tiny_syllabus/ui/gate/goodnight_screen.dart';
import 'package:your_tiny_syllabus/ui/gate/parent_gate_guard.dart';
import 'package:your_tiny_syllabus/ui/parent/content_controls_tab.dart';
import 'package:your_tiny_syllabus/ui/parent/parent_zone_screen.dart';
import 'package:your_tiny_syllabus/ui/parent/transition_timer_tab.dart';
import 'package:your_tiny_syllabus/ui/studio/parent_studio_tab.dart';

LearningCard _card(
  String id, {
  int estimatedSeconds = 60,
  TransitionCategory? transitionCategory,
  TransitionCardRole? transitionRole,
  List<String> languages = const ['en', 'zh-TW', 'es'],
}) =>
    LearningCard(
      id: id,
      title: 'Card $id',
      topic: 'colors',
      languages: languages,
      minAge: 2,
      maxAge: 8,
      ageSet: const [2, 3, 4, 5, 6, 7, 8],
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.library,
      estimatedSeconds: estimatedSeconds,
      transitionCategory: transitionCategory,
      transitionRole: transitionRole,
    );

void main() {
  group('Transition card schema adapter (v2 readiness)', () {
    test('parses flat and nested transition metadata with safe duration fallback', () {
      final flat = LearningCard.fromJson({
        'id': 'wd_bed_1',
        'state': 'library',
        'title': 'Sleepy Stars',
        'topic': 'nature',
        'languages': ['en', 'zh-TW', 'es'],
        'age_set': [2, 3, 4],
        'transition': 'bedtime',
        'role': 'wind_down',
        'estimated_duration_sec': 35,
      });
      expect(flat.isTransitionCard, isTrue);
      expect(flat.transitionCategory, TransitionCategory.bedtime);
      expect(flat.transitionRole, TransitionCardRole.windDown);
      expect(flat.estimatedDurationSec, 35);

      final nested = LearningCard.fromJson({
        'id': 'gb_meal_1',
        'state': 'library',
        'title': 'Dinner Time',
        'topic': 'safety',
        'languages': ['en'],
        'age_set': [3, 4, 5],
        'transition': {
          'category': 'mealtime',
          'role': 'goodbye',
          'estimated_duration_sec': 22,
        },
      });
      expect(nested.isTransitionCard, isTrue);
      expect(nested.transitionCategory, TransitionCategory.mealtime);
      expect(nested.transitionRole, TransitionCardRole.goodbye);
      expect(nested.estimatedDurationSec, 22);

      // Invalid/absent duration falls back safely to 60 seconds.
      final badDuration = LearningCard.fromJson({
        'id': 'normal_no_dur',
        'state': 'library',
        'title': 'No Duration',
        'topic': 'colors',
        'languages': ['en'],
        'age_set': [2, 3],
        'estimated_duration_sec': -5,
      });
      expect(badDuration.isTransitionCard, isFalse);
      expect(badDuration.estimatedDurationSec, 60);

      // PackCardDescriptor preserves transition metadata through toLearningCard().
      final descriptor = PackCardDescriptor.fromJson({
        'id': 'wd_go_1',
        'state': 'library',
        'title': 'Shoes Ready',
        'topic': 'motor_skills',
        'languages': ['en'],
        'age_set': [3, 4],
        'transition': 'time_to_go',
        'role': 'wind_down',
        'estimated_duration_sec': 28,
        'bundle_path': 'p1/cards/wd_go_1.zip',
      });
      final converted = descriptor.toLearningCard();
      expect(converted.isTransitionCard, isTrue);
      expect(converted.transitionCategory, TransitionCategory.timeToGo);
      expect(converted.transitionRole, TransitionCardRole.windDown);
      expect(converted.estimatedDurationSec, 28);

      // All 20 bundled demo cards remain normal (non-transition) cards.
      expect(LearningCard.bundledSamples.length, 20);
      for (final sample in LearningCard.bundledSamples) {
        expect(sample.isTransitionCard, isFalse, reason: sample.id);
        expect(sample.estimatedDurationSec, greaterThan(0), reason: sample.id);
      }
    });

    test('PresentationEngine excludes transition cards from regular feed by default', () {
      final profile = KidProfile(
        id: 'kid_1',
        name: 'Sam',
        avatar: '🦊',
        birthday: DateTime(2022, 6, 1),
        languageWeights: const {'en': 100},
        enabledTopics: const {'colors'},
      );
      final catalog = [
        _card('normal_1'),
        _card(
          'wd_1',
          transitionCategory: TransitionCategory.bedtime,
          transitionRole: TransitionCardRole.windDown,
        ),
        _card(
          'gb_1',
          transitionCategory: TransitionCategory.bedtime,
          transitionRole: TransitionCardRole.goodbye,
        ),
      ];
      final engine = PresentationEngine();
      final regularQueue = engine.buildQueue(
        profile: profile,
        catalog: catalog,
        now: DateTime(2026, 12, 28),
        libraryOrder: LibraryOrder.catalog,
      );
      expect(regularQueue.map((p) => p.card.id), everyElement('normal_1'));
    });
  });

  group('Clock-time budgeting & adaptive wind-down tiers', () {
    final catalog = [
      _card('long_card', estimatedSeconds: 95),
      _card('short_card', estimatedSeconds: 40),
      _card(
        'wd_bed_1',
        estimatedSeconds: 30,
        transitionCategory: TransitionCategory.bedtime,
        transitionRole: TransitionCardRole.windDown,
      ),
      _card(
        'wd_bed_2',
        estimatedSeconds: 30,
        transitionCategory: TransitionCategory.bedtime,
        transitionRole: TransitionCardRole.windDown,
      ),
      _card(
        'gb_bed',
        estimatedSeconds: 20,
        transitionCategory: TransitionCategory.bedtime,
        transitionRole: TransitionCardRole.goodbye,
      ),
    ];

    test('skips normal cards that cannot finish before the 2-minute wind-down window', () {
      final now = DateTime(2026, 12, 28, 19, 57, 0);
      final target = DateTime(2026, 12, 28, 20, 0, 0); // 180s left -> 60s normal budget
      final config = TransitionTimerConfig(
        oneOffTimer: OneOffTransitionTimer(
          id: 't1',
          category: TransitionCategory.bedtime,
          targetAt: target,
          createdAt: now.subtract(const Duration(minutes: 10)),
        ),
      );
      final status = TransitionTimerEngine.evaluate(config, now: now);
      expect(status.phase, TransitionPhase.budgeting);
      expect(status.remainingSec, 180);
      expect(status.normalBudgetSec, 60);

      final decision = TransitionTimerEngine.decideNextOnSwipe(
        status: status,
        upcomingNormalCandidates: [catalog[0], catalog[1]],
        catalog: catalog,
        windDownShownCount: 0,
        goodbyeShown: false,
      );
      expect(decision.action, NextSwipeAction.normalCard);
      expect(decision.card?.id, 'short_card');
    });

    test('adaptive wind-down tiers: 90-120s (2+1), 30-60s (1+1), <30s (0+1), <=0s (end)', () {
      final base = DateTime(2026, 12, 28, 19, 58, 0);

      // 110s remaining -> 2 wind-down + 1 goodbye
      final s110 = TransitionTimerEngine.evaluate(
        TransitionTimerConfig(
          oneOffTimer: OneOffTransitionTimer(
            id: 't110',
            category: TransitionCategory.bedtime,
            targetAt: base.add(const Duration(seconds: 110)),
            createdAt: base,
          ),
        ),
        now: base,
      );
      expect(s110.phase, TransitionPhase.windDown);
      expect(s110.targetWindDownCount, 2);

      final d1 = TransitionTimerEngine.decideNextOnSwipe(
        status: s110,
        upcomingNormalCandidates: catalog,
        catalog: catalog,
        windDownShownCount: 0,
        goodbyeShown: false,
      );
      expect(d1.action, NextSwipeAction.windDownCard);
      expect(d1.card?.id, 'wd_bed_1');

      final d2 = TransitionTimerEngine.decideNextOnSwipe(
        status: s110,
        upcomingNormalCandidates: catalog,
        catalog: catalog,
        windDownShownCount: 1,
        goodbyeShown: false,
        usedTransitionCardIds: {'wd_bed_1'},
      );
      expect(d2.action, NextSwipeAction.windDownCard);
      expect(d2.card?.id, 'wd_bed_2');

      final d3 = TransitionTimerEngine.decideNextOnSwipe(
        status: s110,
        upcomingNormalCandidates: catalog,
        catalog: catalog,
        windDownShownCount: 2,
        goodbyeShown: false,
        usedTransitionCardIds: {'wd_bed_1', 'wd_bed_2'},
      );
      expect(d3.action, NextSwipeAction.goodbyeCard);
      expect(d3.card?.id, 'gb_bed');

      // Child lingers until 50s remain -> steps down to 1 wind-down + 1 goodbye
      final s50 = TransitionTimerEngine.evaluate(
        TransitionTimerConfig(
          oneOffTimer: OneOffTransitionTimer(
            id: 't50',
            category: TransitionCategory.bedtime,
            targetAt: base.add(const Duration(seconds: 50)),
            createdAt: base,
          ),
        ),
        now: base,
      );
      expect(s50.targetWindDownCount, 1);
      final afterOne = TransitionTimerEngine.decideNextOnSwipe(
        status: s50,
        upcomingNormalCandidates: catalog,
        catalog: catalog,
        windDownShownCount: 1,
        goodbyeShown: false,
      );
      expect(afterOne.action, NextSwipeAction.goodbyeCard);

      // 20s remain -> straight to goodbye
      final s20 = TransitionTimerEngine.evaluate(
        TransitionTimerConfig(
          oneOffTimer: OneOffTransitionTimer(
            id: 't20',
            category: TransitionCategory.bedtime,
            targetAt: base.add(const Duration(seconds: 20)),
            createdAt: base,
          ),
        ),
        now: base,
      );
      expect(s20.targetWindDownCount, 0);
      final straight = TransitionTimerEngine.decideNextOnSwipe(
        status: s20,
        upcomingNormalCandidates: catalog,
        catalog: catalog,
        windDownShownCount: 0,
        goodbyeShown: false,
      );
      expect(straight.action, NextSwipeAction.goodbyeCard);

      // At/past cutoff -> calm end screen
      final s0 = TransitionTimerEngine.evaluate(
        TransitionTimerConfig(
          oneOffTimer: OneOffTransitionTimer(
            id: 't0',
            category: TransitionCategory.bedtime,
            targetAt: base,
            createdAt: base.subtract(const Duration(minutes: 5)),
          ),
        ),
        now: base,
      );
      expect(s0.phase, TransitionPhase.cutoff);
      final end = TransitionTimerEngine.decideNextOnSwipe(
        status: s0,
        upcomingNormalCandidates: catalog,
        catalog: catalog,
        windDownShownCount: 0,
        goodbyeShown: false,
      );
      expect(end.action, NextSwipeAction.cutoffScreen);
    });
  });

  group('Quiet-until-morning, daytime one-offs, and controller lifecycle', () {
    test('cross-midnight quiet window holds until morning and unlocks early via Parent Gate', () {
      const bedtime = RecurringTransitionSchedule(
        id: 'bed_1',
        category: TransitionCategory.bedtime,
        targetTime: DailyClockTime(hour: 20, minute: 0),
        quietUntilMorningEnabled: true,
        quietUntilTime: DailyClockTime(hour: 7, minute: 0),
      );
      const config = TransitionTimerConfig(recurringSchedules: [bedtime]);

      // 11:30 PM -> quiet until 7:00 AM
      final lateNight = DateTime(2026, 12, 28, 23, 30);
      final nightStatus = TransitionTimerEngine.evaluate(config, now: lateNight);
      expect(nightStatus.phase, TransitionPhase.cutoff);
      expect(nightStatus.isQuietUntilMorning, isTrue);
      expect(nightStatus.quietUntilTime, const DailyClockTime(hour: 7, minute: 0));

      // 6:15 AM next morning -> still quiet until 7:00 AM
      final earlyMorning = DateTime(2026, 12, 29, 6, 15);
      final morningStatus =
          TransitionTimerEngine.evaluate(config, now: earlyMorning);
      expect(morningStatus.phase, TransitionPhase.cutoff);
      expect(morningStatus.isQuietUntilMorning, isTrue);
      expect(morningStatus.occurrenceKey, nightStatus.occurrenceKey);

      // Early unlock via Parent Gate clears that occurrence only
      final unlocked = TransitionTimerEngine.unlockViaParentGate(
        config,
        now: earlyMorning,
      );
      final afterUnlock =
          TransitionTimerEngine.evaluate(unlocked, now: earlyMorning);
      expect(afterUnlock.isCutoff, isFalse);

      // Next night's bedtime still activates cleanly
      final nextNight = DateTime(2026, 12, 29, 20, 5);
      final nextNightStatus =
          TransitionTimerEngine.evaluate(unlocked, now: nextNight);
      expect(nextNightStatus.phase, TransitionPhase.cutoff);
      expect(nextNightStatus.isQuietUntilMorning, isTrue);

      // Controller resets and fires cutoff deterministically
      var cutoffs = 0;
      final ctrl = TransitionTimerController(
        config: config,
        clock: () => lateNight,
        onCutoffReached: (_) => cutoffs++,
      );
      addTearDown(ctrl.dispose);
      ctrl.checkNow();
      expect(cutoffs, 1);
      ctrl.checkNow();
      expect(cutoffs, 1);
    });

    test('daytime one-off holds on calm end screen until Parent Gate unlock', () {
      final now = DateTime(2026, 12, 28, 12, 30);
      final config = TransitionTimerConfig(
        oneOffTimer: OneOffTransitionTimer(
          id: 'meal_1',
          category: TransitionCategory.mealtime,
          targetAt: now.subtract(const Duration(minutes: 2)),
          createdAt: now.subtract(const Duration(minutes: 17)),
        ),
      );
      final status = TransitionTimerEngine.evaluate(config, now: now);
      expect(status.phase, TransitionPhase.cutoff);
      expect(status.isOneOff, isTrue);
      expect(status.isQuietUntilMorning, isFalse);

      final unlocked =
          TransitionTimerEngine.unlockViaParentGate(config, now: now);
      expect(unlocked.oneOffTimer, isNull);
      expect(TransitionTimerEngine.evaluate(unlocked, now: now).isActive, isFalse);
    });
  });

  group('Inclusive localized copy across all 5 categories', () {
    test('uses "your grown-up" / 大人 / tu adulto and never assumes Mom/Dad', () {
      final bannedEn = RegExp(r'\b(mom|mommy|dad|daddy|mother|father)\b',
          caseSensitive: false);
      final bannedEs = RegExp(r'\b(mam[aá]|pap[aá]|madre|padre)\b',
          caseSensitive: false);
      const bannedZh = ['媽媽', '爸爸', '媽咪', '爸比'];

      for (final category in TransitionCategory.values) {
        final en = TransitionCopySet.forCategory(
          category,
          languageCode: 'en',
          childName: 'Ada',
          quietUntilTime: const DailyClockTime(hour: 7, minute: 0),
        );
        final enAll =
            '${en.windDownBody} ${en.endSubtitle} ${en.grownUpButtonLabel}';
        expect(enAll.toLowerCase(), contains('your grown-up'));
        expect(bannedEn.hasMatch(enAll), isFalse, reason: 'en/$category');
        expect(en.quietUntilNote, 'Quiet until 7:00 AM');

        final zh = TransitionCopySet.forCategory(
          category,
          languageCode: 'zh-TW',
          childName: 'Ada',
          quietUntilTime: const DailyClockTime(hour: 7, minute: 0),
        );
        final zhAll =
            '${zh.windDownBody} ${zh.endSubtitle} ${zh.grownUpButtonLabel}';
        expect(zhAll, contains('大人'));
        for (final w in bannedZh) {
          expect(zhAll.contains(w), isFalse, reason: 'zh-TW/$category: $w');
        }
        expect(zh.quietUntilNote, contains('安靜休息到'));

        final es = TransitionCopySet.forCategory(
          category,
          languageCode: 'es',
          childName: 'Ada',
          quietUntilTime: const DailyClockTime(hour: 7, minute: 0),
        );
        final esAll =
            '${es.windDownBody} ${es.endSubtitle} ${es.grownUpButtonLabel}';
        expect(esAll.toLowerCase(), contains('tu adulto'));
        expect(bannedEs.hasMatch(esAll), isFalse, reason: 'es/$category');
        expect(es.quietUntilNote, 'Descanso hasta las 7:00 AM');
      }
    });

    testWidgets('GoodnightScreen shows Quiet-until-morning badge and inclusive label',
        (tester) async {
      var tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GoodnightScreen(
              childName: 'Ada',
              category: TransitionCategory.bedtime,
              languageCode: 'en',
              quietUntilTime: const DailyClockTime(hour: 7, minute: 0),
              onGrownUpContinue: () => tapped = true,
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('transition-quiet-until-badge')),
          findsOneWidget);
      expect(find.text('Quiet until 7:00 AM'), findsOneWidget);
      expect(find.textContaining('your grown-up'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('transition-end-grownup-btn')));
      expect(tapped, isTrue);
    });
  });

  group('Unified Parent Zone landing, Controls override, and safe fallbacks', () {
    late Directory tmp;

    final kid = KidProfile(
      id: 'kid_1',
      name: 'Ada',
      avatar: '🦊',
      birthday: DateTime(2022, 6, 1),
    );

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('yts_tz_landing_');
    });

    tearDown(() async {
      if (await tmp.exists()) {
        await tmp.delete(recursive: true);
      }
    });

    test('unset or unreadable settings fall back to Kids Zone + Transition Timer + Standard density', () {
      final parsed = AppSettings.fromJson({
        'deviceStartZone': 'not_a_real_zone',
        'parentZoneLandingPage': 'corrupted_value',
        'lastVisitedParentTab': 'unknown_tab',
        'parentZoneLayoutDensity': 42,
      });
      expect(parsed.deviceStartZone, DeviceStartZone.kidsZone);
      expect(parsed.parentZoneLandingPage, ParentZoneLandingPage.transitionTimer);
      expect(parsed.lastVisitedParentTab, 'timer');
      expect(parsed.parentZoneLayoutDensity, ParentZoneLayoutDensity.standard);
    });

    testWidgets('ParentZoneScreen defaults to Transition Timer and honors Controls landing override',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 1920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final store = AppStateStore(directory: tmp);
      final storage = OfflineStorageManager(rootDir: Directory('${tmp.path}/b'));
      await tester.runAsync(storage.initialize);
      final repo = ParentStudioRepository(storage: storage);

      AppSettings current = AppSettings(
        profiles: [kid],
        activeProfileId: kid.id,
        onboardingCompleted: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: ParentZoneScreen(
            key: const ValueKey('pz-default'),
            initialSettings: current,
            stateStore: store,
            suggestionService: SuggestionService(queueDir: tmp),
            studioRepository: repo,
            onSettingsChanged: (u) => current = u,
            parentGateGuard: ParentGateGuard(
              session: ParentGateSession()..grant(),
              prompt: (_) async => true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default landing is Transition Timer with unified 'Parent Zone' title.
      expect(find.text('Parent Zone'), findsOneWidget);
      expect(find.byType(TransitionTimerTab), findsOneWidget);
      expect(find.byKey(const ValueKey('remote-timer-warning-banner')),
          findsOneWidget);
      expect(find.textContaining('Wi-Fi'), findsWidgets);
      expect(find.textContaining('1 minute'), findsWidgets);

      // Override landing page to Parent Studio & compact density.
      await tester.tap(find.text('Controls'));
      await tester.pumpAndSettle();
      expect(find.byType(ContentControlsTab), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('controls-section-feed-parent')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('landing-opt-parentStudio')));
      await tester.pumpAndSettle();
      expect(current.parentZoneLandingPage, ParentZoneLandingPage.parentStudio);

      final compactSeg = find.descendant(
        of: find.byKey(const ValueKey('parent-layout-density-selector')),
        matching: find.text('Compact'),
      );
      await tester.tap(compactSeg);
      await tester.pumpAndSettle();
      expect(current.parentZoneLayoutDensity, ParentZoneLayoutDensity.compact);

      // Reopen ParentZoneScreen -> lands on Parent Studio.
      await tester.pumpWidget(
        MaterialApp(
          home: ParentZoneScreen(
            key: const ValueKey('pz-studio'),
            initialSettings: current,
            stateStore: store,
            suggestionService: SuggestionService(queueDir: tmp),
            studioRepository: repo,
            onSettingsChanged: (u) => current = u,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ParentStudioTab), findsOneWidget);

      // Reset to Default restores Transition Timer landing.
      await tester.tap(find.text('Controls'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('controls-section-feed-parent')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('landing-reset-default-btn')));
      await tester.pumpAndSettle();
      expect(current.parentZoneLandingPage, ParentZoneLandingPage.transitionTimer);
      expect(current.lastVisitedParentTab, 'timer');
    });
  });

  group('Family Cloud remote timer payload & Wi-Fi guard', () {
    test('round-trips JSON payload and respects Wi-Fi-only rule (A-CLOUD-1)', () async {
      final tmp = await Directory.systemTemp.createTemp('yts_remote_timer_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      final storage = OfflineStorageManager(rootDir: Directory('${tmp.path}/b'));
      await storage.initialize();
      final repo = ParentStudioRepository(storage: storage);
      final provider = InMemoryFamilyCloudProvider();
      var links = [ConnectivityResult.mobile];
      final checker = DeviceWifiChecker(check: () async => links);
      final sync = FamilyCloudSyncService(
        provider: provider,
        repository: repo,
        stateDir: Directory('${tmp.path}/sync'),
        connectivityChecker: checker,
        wifiOnly: true,
      );

      final now = DateTime.utc(2026, 12, 28, 22, 0);
      final payload = RemoteTransitionTimerPayload(
        updatedAt: now,
        profileId: 'kid_1',
        timerConfig: TransitionTimerConfig(
          oneOffTimer: OneOffTransitionTimer(
            id: 'rem_1',
            category: TransitionCategory.homework,
            targetAt: now.add(const Duration(minutes: 15)),
            createdAt: now,
            profileId: 'kid_1',
            source: 'family_cloud',
          ),
          updatedAt: now,
        ),
      );

      // Off Wi-Fi: zero upload or download.
      expect(await sync.publishTimerState(payload), isFalse);
      expect(await sync.fetchTimerState(), isNull);

      // On Wi-Fi: uploads and round-trips cleanly.
      links = [ConnectivityResult.wifi];
      expect(await sync.publishTimerState(payload), isTrue);
      final fetched = await sync.fetchTimerState();
      expect(fetched, isNotNull);
      expect(fetched!.profileId, 'kid_1');
      expect(fetched.timerConfig.oneOffTimer?.category,
          TransitionCategory.homework);
      expect(fetched.timerConfig.oneOffTimer?.source, 'family_cloud');

      final rawRoundTrip = RemoteTransitionTimerPayload.tryFromJson(
        jsonDecode(jsonEncode(fetched.toJson())),
      );
      expect(rawRoundTrip?.updatedAt, now);
      expect(RemoteTransitionTimerPayload.tryFromJson({'bad': true}), isNull);
    });
  });
}
