import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/core/child_name_formatter.dart';
import 'package:your_tiny_syllabus/core/profile_targeting.dart';
import 'package:your_tiny_syllabus/core/transition_timer_engine.dart';
import 'package:your_tiny_syllabus/models/app_settings.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/models/taxonomy.dart';
import 'package:your_tiny_syllabus/models/transition_timer_models.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_models.dart';
import 'package:your_tiny_syllabus/ui/onboarding/onboarding_flow.dart';
import 'package:your_tiny_syllabus/ui/parent/content_controls_tab.dart';
import 'package:your_tiny_syllabus/ui/parent/profiles_tab.dart';
import 'package:your_tiny_syllabus/ui/parent/recently_seen_tab.dart';
import 'package:your_tiny_syllabus/ui/parent/transition_timer_tab.dart';
import 'package:your_tiny_syllabus/ui/studio/recipient_selector.dart';
import 'package:your_tiny_syllabus/ui/theme/storybook_theme.dart';

void main() {
  final geo = KidProfile(
    id: 'kid_geo',
    name: 'Geo',
    avatar: '🦊',
    birthday: DateTime(2022, 4, 10),
    recentlySeen: [
      SeenCardRecord(
        cardId: 'c1',
        title: 'Colors Song',
        languageCode: 'en',
        topic: 'colors',
        seenAt: DateTime(2026, 12, 29, 10, 0),
      ),
    ],
  );
  final mia = KidProfile(
    id: 'kid_mia',
    name: 'Mia',
    avatar: '🐼',
    birthday: DateTime(2020, 8, 22),
    recentlySeen: [
      SeenCardRecord(
        cardId: 'c2',
        title: 'Counting Stars',
        languageCode: 'zh-TW',
        topic: 'numbers',
        seenAt: DateTime(2026, 12, 29, 11, 0),
      ),
    ],
  );
  final leo = KidProfile(
    id: 'kid_leo',
    name: 'Leo',
    avatar: '🦁',
    birthday: DateTime(2021, 1, 5),
  );

  group('ChildNameFormatter & ProfileTargeting helpers', () {
    test('formats 0, 1, 2, and 3+ profile names cleanly', () {
      expect(ChildNameFormatter.joinAnd(const []), 'your child');
      expect(ChildNameFormatter.joinAnd([geo]), 'Geo');
      expect(ChildNameFormatter.joinAnd([geo, mia]), 'Geo and Mia');
      expect(ChildNameFormatter.joinAnd([geo, mia, leo]), 'Geo, Mia, and Leo');
      expect(ChildNameFormatter.joinOr([geo, mia]), 'Geo or Mia');
      expect(ChildNameFormatter.possessive([geo]), "Geo's");
      expect(ChildNameFormatter.subjectKeepsPlaying(const []),
          'your child keeps');
      expect(ChildNameFormatter.subjectKeepsPlaying([geo]), 'Geo keeps');
      expect(ChildNameFormatter.subjectKeepsPlaying([geo, mia]),
          'Geo and Mia keep');
    });

    test('ProfileTargeting prevents empty selection and prunes stale IDs', () {
      expect(
        ProfileTargeting.normalizeSelection(
          selectedIds: const ['stale'],
          profiles: const [],
        ),
        isEmpty,
      );
      expect(
        ProfileTargeting.normalizeSelection(
          selectedIds: const ['stale'],
          profiles: [geo],
        ),
        [geo.id],
      );
      expect(
        ProfileTargeting.normalizeSelection(
          selectedIds: const ['stale'],
          profiles: [geo, mia],
        ),
        isEmpty,
      );
      expect(
        ProfileTargeting.normalizeSelection(
          selectedIds: [mia.id, 'stale'],
          profiles: [geo, mia],
        ),
        [mia.id],
      );
      // Attempting to uncheck the last selected child keeps it selected.
      expect(
        ProfileTargeting.toggleProfile(
          profileId: mia.id,
          selected: false,
          currentSelectedIds: [mia.id],
          profiles: [geo, mia],
        ),
        [mia.id],
      );
      // Unchecking "All kids" selects the first profile instead of empty.
      expect(
        ProfileTargeting.toggleAll(
          selectAll: false,
          profiles: [geo, mia],
        ),
        [geo.id],
      );
    });
  });

  group('Overlapping multi-child timers & pruning', () {
    test('resolves overlapping timers by sooner clock time and unlocks only active one-off', () {
      final now = DateTime.utc(2026, 12, 29, 18, 0);
      final geoSoon = OneOffTransitionTimer(
        id: 't_geo_soon',
        category: TransitionCategory.mealtime,
        targetAt: now.add(const Duration(minutes: 10)),
        createdAt: now,
        profileIds: [geo.id],
      );
      final geoLater = OneOffTransitionTimer(
        id: 't_geo_later',
        category: TransitionCategory.bedtime,
        targetAt: now.add(const Duration(minutes: 40)),
        createdAt: now,
        profileIds: [geo.id],
      );
      final miaOnly = OneOffTransitionTimer(
        id: 't_mia',
        category: TransitionCategory.homework,
        targetAt: now.add(const Duration(minutes: 25)),
        createdAt: now,
        profileIds: [mia.id],
      );

      final config = const TransitionTimerConfig()
          .addOneOffTimer(geoLater)
          .addOneOffTimer(miaOnly)
          .addOneOffTimer(geoSoon);

      // For Geo: picks sooner mealtime timer.
      final geoStatus = TransitionTimerEngine.evaluate(
        config,
        now: now,
        profileId: geo.id,
      );
      expect(geoStatus.category, TransitionCategory.mealtime);
      expect(geoStatus.occurrenceKey, 'oneoff:t_geo_soon');

      // For Mia: picks her homework timer.
      final miaStatus = TransitionTimerEngine.evaluate(
        config,
        now: now,
        profileId: mia.id,
      );
      expect(miaStatus.category, TransitionCategory.homework);
      expect(miaStatus.occurrenceKey, 'oneoff:t_mia');

      // Unlocking Geo's timer via Parent Gate keeps Mia's timer intact.
      final afterGeoUnlock = TransitionTimerEngine.unlockViaParentGate(
        config,
        now: now,
        profileId: geo.id,
      );
      expect(
        afterGeoUnlock.allOneOffTimers.map((t) => t.id),
        containsAll(['t_mia', 't_geo_later']),
      );
      expect(
        afterGeoUnlock.allOneOffTimers.map((t) => t.id),
        isNot(contains('t_geo_soon')),
      );

      // Round-trips cleanly via JSON.
      final roundTrip = TransitionTimerConfig.fromJson(
        jsonDecode(jsonEncode(config.toJson())),
      );
      expect(roundTrip.allOneOffTimers.length, 3);

      // Removing Geo drops Geo-only timers without leaking onto Mia.
      final settings = AppSettings(
        profiles: [geo, mia],
        activeProfileId: geo.id,
        transitionTimerConfig: config,
      ).removeProfile(geo.id);
      expect(
        settings.transitionTimerConfig.allOneOffTimers.map((t) => t.id).toList(),
        ['t_mia'],
      );
    });
  });

  group('Transition Timer layout, copy & unified Family Cloud card', () {
    testWidgets('0 profiles: generic fallback, collapsed Scheduled Timers, unified button, no separate remote card', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: StorybookTheme.buildTheme(),
          home: Scaffold(
            body: TransitionTimerTab(
              settings: const AppSettings(),
              clock: () => DateTime(2026, 12, 29, 18, 0),
              onSettingsChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Transition Timer'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('timer-intro-subcopy')),
        findsOneWidget,
      );
      expect(find.textContaining('encourage your child to hand'), findsOneWidget);
      expect(find.textContaining('Uses clock time'), findsNothing);
      expect(find.text('Trigger Remotely (Family Cloud)'), findsNothing);
      expect(find.byKey(const ValueKey('timer-add-schedule-btn')), findsNothing);
      expect(find.byKey(const ValueKey('timer-oneoff-all-kids')), findsNothing);
      expect(find.byKey(const ValueKey('timer-activity-helper')), findsOneWidget);

      final triggerBtn = find.byKey(const ValueKey('timer-trigger-btn'));
      expect(
        find.descendant(of: triggerBtn, matching: find.text('Start Timer')),
        findsOneWidget,
      );
      expect(find.textContaining('(until '), findsNothing);
      expect(find.byKey(const ValueKey('remote-timer-warning-banner')),
          findsOneWidget);
    });

    testWidgets('1 profile (Geo): auto-targets Geo, skips checkboxes and All kids, unified remote label when cloud configured', (tester) async {
      tester.view.physicalSize = const Size(1080, 1920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      AppSettings current = AppSettings(
        profiles: [geo],
        activeProfileId: geo.id,
        familyCloudConfig: const FamilyCloudConfig(
          enabled: true,
          providerType: FamilyCloudProviderType.webDav,
          endpointUrl: 'https://example.com/dav',
        ),
        transitionTimerConfig: const TransitionTimerConfig(
          recurringSchedules: [
            RecurringTransitionSchedule(
              id: 'sched_bed',
              category: TransitionCategory.bedtime,
              targetTime: DailyClockTime(hour: 20, minute: 0),
              quietUntilMorningEnabled: true,
              quietUntilTime: DailyClockTime(hour: 7, minute: 0),
            ),
          ],
        ),
      );
      TransitionTimerConfig? published;

      await tester.pumpWidget(
        MaterialApp(
          theme: StorybookTheme.buildTheme(),
          home: Scaffold(
            body: TransitionTimerTab(
              settings: current,
              clock: () => DateTime(2026, 12, 29, 18, 0),
              onSettingsChanged: (u) => current = u,
              onPublishRemoteTimer: (cfg) async {
                published = cfg;
                return null;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('encourage Geo to hand'), findsOneWidget);
      expect(find.textContaining('1 active schedule'), findsOneWidget);
      expect(find.byKey(const ValueKey('timer-oneoff-all-kids')), findsNothing);
      expect(find.text('All kids'), findsNothing);
      expect(find.text('Trigger from this phone'), findsOneWidget);
      expect(find.text('Trigger Remotely (Family Cloud)'), findsNothing);

      // Expand Scheduled Timers to verify bedtime Quiet until 7:00 AM is preserved.
      await tester.tap(find.byKey(const ValueKey('timer-scheduled-section')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Quiet until 7:00 AM'), findsOneWidget);

      // Optionally select Mealtime, then trigger.
      await tester.tap(find.byKey(const ValueKey('timer-cat-mealtime')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('timer-trigger-btn')));
      await tester.pumpAndSettle();

      expect(published, isNotNull);
      expect(published!.allOneOffTimers.single.profileIds, [geo.id]);
      expect(published!.allOneOffTimers.single.category,
          TransitionCategory.mealtime);
    });

    testWidgets('2+ profiles (Geo, Mia): shows All kids + per-child checkboxes and targets selected child', (tester) async {
      tester.view.physicalSize = const Size(1080, 1920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      AppSettings current = AppSettings(
        profiles: [geo, mia],
        activeProfileId: geo.id,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: StorybookTheme.buildTheme(),
          home: Scaffold(
            body: TransitionTimerTab(
              settings: current,
              clock: () => DateTime(2026, 12, 29, 18, 0),
              onSettingsChanged: (u) => current = u,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('encourage Geo and Mia to hand'), findsOneWidget);
      expect(find.byKey(const ValueKey('timer-oneoff-all-kids')), findsOneWidget);
      expect(
        find.byKey(ValueKey('timer-oneoff-kid-${geo.id}')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey('timer-oneoff-kid-${mia.id}')),
        findsOneWidget,
      );

      // Uncheck Geo so only Mia is selected.
      await tester.tap(find.byKey(ValueKey('timer-oneoff-kid-${geo.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('timer-trigger-btn')));
      await tester.pumpAndSettle();

      expect(current.transitionTimerConfig.allOneOffTimers.single.profileIds,
          [mia.id]);
    });
  });

  group('Kid Profiles cleanup & Onboarding preview', () {
    testWidgets('ProfilesTab omits (Band ...) and Level ...', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: StorybookTheme.buildTheme(),
          home: Scaffold(
            body: ProfilesTab(
              settings: AppSettings(profiles: [geo], activeProfileId: geo.id),
              onSettingsChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Age ${geo.ageInYears()} · Born 2022-04-10'),
          findsOneWidget);
      expect(find.textContaining('Band '), findsNothing);
      expect(find.textContaining('Level '), findsNothing);
    });

    testWidgets('Onboarding birthday preview omits Band label', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: StorybookTheme.buildTheme(),
          home: OnboardingFlow(onComplete: (_, _) {}),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('onboarding-parent-setup-btn')));
      await tester.pumpAndSettle();
      expect(find.textContaining('(Band '), findsNothing);
    });
  });

  group('History, Hidden Cards & app-wide "this child" sweep', () {
    testWidgets('1 child: flat Recently Seen and personalized hidden empty state', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: StorybookTheme.buildTheme(),
          home: Scaffold(
            body: RecentlySeenTab(
              profiles: [geo],
              onProfileChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Recently Seen by Geo (Last 30)'), findsOneWidget);
      expect(find.text('Colors Song'), findsOneWidget);
      expect(find.text('No hidden cards for Geo.'), findsOneWidget);
      expect(find.textContaining('this child'), findsNothing);
    });

    testWidgets('2+ children: collapsible per-child Recently Seen sections', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: StorybookTheme.buildTheme(),
          home: Scaffold(
            body: RecentlySeenTab(
              profiles: [geo, mia],
              onProfileChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(ValueKey('history-child-section-${geo.id}')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey('history-child-section-${mia.id}')),
        findsOneWidget,
      );
      // Collapsed by default.
      expect(find.text('Colors Song'), findsNothing);
      expect(find.text('Counting Stars'), findsNothing);

      // Expanding Geo shows Geo's history & hidden empty state.
      await tester.tap(find.byKey(ValueKey('history-child-section-${geo.id}')));
      await tester.pumpAndSettle();
      expect(find.text('Colors Song'), findsOneWidget);
      expect(find.text('No hidden cards for Geo.'), findsOneWidget);
    });

    test('lib/ui contains zero user-facing "this child" strings', () {
      final offenders = <String>[];
      for (final entity in Directory('lib/ui').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final lines = entity.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i];
          if (line.trimLeft().startsWith('//')) continue;
          if (line.toLowerCase().contains('this child')) {
            offenders.add('${entity.path}:${i + 1}: ${line.trim()}');
          }
        }
      }
      expect(offenders, isEmpty);
    });
  });

  group('Controls deduplication, collapsible sections, bulk toggle & per-child tickers', () {
    testWidgets('1 child: no duplicate timer row, sections collapsed, bulk toggle works, zero per-child topic tickers', (tester) async {
      tester.view.physicalSize = const Size(1080, 1920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var profile = geo;
      await tester.pumpWidget(
        MaterialApp(
          theme: StorybookTheme.buildTheme(),
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: ContentControlsTab(
                settings: AppSettings(
                  profiles: [profile],
                  activeProfileId: profile.id,
                ),
                profile: profile,
                onSettingsChanged: (_) {},
                onProfileChanged: (u) => setState(() => profile = u),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('controls-transition-timer-tile')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('lang-child-selector')), findsNothing);
      // Topics, Feed & Parent Zone, and Offline Storage are collapsed by default.
      expect(find.byKey(const ValueKey('topics-select-all-btn')), findsNothing);
      expect(
        find.byKey(const ValueKey('parent-landing-page-selector')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('library-pack-source-switch')),
        findsNothing,
      );

      // Expand Topics & Modules.
      await tester.tap(find.byKey(const ValueKey('controls-section-topics')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('topics-select-all-btn')), findsOneWidget);
      expect(
        find.byKey(ValueKey('topic-child-tick-colors-${geo.id}')),
        findsNothing,
      );
      expect(find.text('Deselect All'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('topics-select-all-btn')));
      await tester.pumpAndSettle();
      expect(profile.enabledTopics, isEmpty);
      expect(find.text('Select All'), findsOneWidget);
      expect(find.textContaining("Geo's feed"), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('topics-select-all-btn')));
      await tester.pumpAndSettle();
      expect(profile.enabledTopics, containsAll(PackTaxonomy.allTopicIds));
    });

    testWidgets('2+ children: shows per-child topic tickers and language selector chips', (tester) async {
      tester.view.physicalSize = const Size(1080, 1920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var settings = AppSettings(
        profiles: [geo, mia],
        activeProfileId: geo.id,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: StorybookTheme.buildTheme(),
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: ContentControlsTab(
                settings: settings,
                profile: settings.activeProfile,
                onSettingsChanged: (u) => setState(() => settings = u),
                onProfileChanged: (p) =>
                    setState(() => settings = settings.updateProfile(p)),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('lang-child-selector')), findsOneWidget);
      expect(find.byKey(ValueKey('lang-child-chip-${mia.id}')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('controls-section-topics')));
      await tester.pumpAndSettle();

      // Untick colors ONLY for Mia -> Geo keeps colors.
      final miaColorsTick =
          find.byKey(ValueKey('topic-child-tick-colors-${mia.id}'));
      expect(miaColorsTick, findsOneWidget);
      await tester.tap(miaColorsTick);
      await tester.pumpAndSettle();

      final updatedGeo = settings.profiles.firstWhere((p) => p.id == geo.id);
      final updatedMia = settings.profiles.firstWhere((p) => p.id == mia.id);
      expect(updatedGeo.enabledTopics.contains('colors'), isTrue);
      expect(updatedMia.enabledTopics.contains('colors'), isFalse);

      // Select All enables colors for Mia too.
      await tester.tap(find.byKey(const ValueKey('topics-select-all-btn')));
      await tester.pumpAndSettle();
      expect(
        settings.profiles
            .every((p) => p.enabledTopics.contains('colors')),
        isTrue,
      );
    });

    testWidgets('RecipientSelector skips All Kids when 1 child and shows it when 2+', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RecipientSelector(
              profiles: [geo],
              selectedRecipientIds: const ['all'],
              onChanged: (_) {},
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('recipient-all-kids')), findsNothing);
      expect(find.text('For Geo'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RecipientSelector(
              profiles: [geo, mia],
              selectedRecipientIds: const ['all'],
              onChanged: (_) {},
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('recipient-all-kids')), findsOneWidget);
    });
  });
}
