import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/engine/age_tuple_order.dart';
import 'package:your_tiny_syllabus/engine/graduation_policy.dart';
import 'package:your_tiny_syllabus/engine/level_counts.dart';
import 'package:your_tiny_syllabus/engine/presentation_engine.dart';
import 'package:your_tiny_syllabus/engine/series_units.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/models/learning_card.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_models.dart';
import 'package:your_tiny_syllabus/services/library_packs/pack_checks.dart';

final _now = DateTime(2026, 12, 18);

LearningCard _card(
  String id,
  List<int> ages, {
  String? series,
  int? order,
  int? total,
  String? template,
  String? mechanic,
  CardSourceBucket source = CardSourceBucket.library,
}) {
  return LearningCard(
    id: id,
    title: id,
    topic: 'animals',
    languages: const ['en'],
    minAge: ages.first,
    maxAge: ages.last,
    ageSet: ages,
    source: source,
    seriesId: series,
    seriesOrder: order,
    seriesTotal: total,
    graduationKey: template,
    mechanic: mechanic,
  );
}

/// A card that only has the old fields (no age set).
LearningCard _legacy(String id, int min, int max) => LearningCard(
      id: id,
      title: id,
      topic: 'animals',
      languages: const ['en'],
      minAge: min,
      maxAge: max,
    );

KidProfile _kid({int age = 4, DateTime? birthday}) => KidProfile(
      id: 'kid_age',
      name: 'Age Kid',
      avatar: '🦊',
      birthday: birthday ?? DateTime(_now.year - age, 1, 1),
      languageWeights: const {'en': 100, 'zh-TW': 0, 'es': 0},
      enabledTopics: const {'animals'},
    );

List<String> _ids(
  List<LearningCard> catalog,
  KidProfile profile, {
  int count = 30,
  int seed = 1,
  GraduationPolicy policy = const GraduationPolicy.disabled(),
}) {
  return PresentationEngine(
    sameCardCooldown: 15,
    random: Random(seed),
    graduationPolicy: policy,
  )
      .buildQueue(profile: profile, catalog: catalog, count: count, now: _now)
      .map((p) => p.card.id)
      .toList();
}

void main() {
  group('Age set parsing with legacy fallback (A-AGE-1)', () {
    test('a contiguous age_set is read and the old fields follow from it', () {
      final card = LearningCard.fromJson({
        'id': 'c',
        'age_set': [5, 3, 4],
        'age_range': '2-8',
        'min_age': 2,
        'max_age': 8,
      });
      expect(card.ageSet, [3, 4, 5]);
      expect(card.minAge, 3);
      expect(card.maxAge, 5);
      expect(card.ages, [3, 4, 5]);
      expect(card.suitsAge(2), isFalse);
      expect(card.suitsAge(3), isTrue);
      expect(card.suitsAge(5), isTrue);
      expect(card.suitsAge(6), isFalse);
    });

    test('the other spellings of the set are read too', () {
      for (final key in ['ageSet', 'age_tuple', 'ages']) {
        final card = LearningCard.fromJson({
          'id': 'c',
          key: [4, 5],
        });
        expect(card.ageSet, [4, 5], reason: key);
      }
    });

    test('legacy cards keep working: min/max, then age_range, then 2 to 8', () {
      final minMax = LearningCard.fromJson({'id': 'a', 'min_age': 3, 'max_age': 4});
      expect(minMax.ageSet, isNull);
      expect(minMax.ages, [3, 4]);

      final range = LearningCard.fromJson({'id': 'b', 'age_range': '4-6'});
      expect(range.ageSet, isNull);
      expect(range.ages, [4, 5, 6]);
      expect(range.suitsAge(6), isTrue);
      expect(range.suitsAge(7), isFalse);

      final plus = LearningCard.fromJson({'id': 'p', 'age_range': '5+'});
      expect(plus.ages, [5, 6, 7, 8]);

      final none = LearningCard.fromJson({'id': 'n'});
      expect(none.ageSet, isNull);
      expect(none.ages, [2, 3, 4, 5, 6, 7, 8]);
    });

    test('a set with a gap or bad values is not trusted', () {
      final gapWithLegacy = LearningCard.fromJson({
        'id': 'g',
        'age_set': [2, 5],
        'age_range': '3-4',
      });
      expect(gapWithLegacy.ageSet, isNull);
      expect(gapWithLegacy.ages, [3, 4]);

      final gapAlone = LearningCard.fromJson({
        'id': 'g2',
        'age_set': [2, 5],
      });
      expect(gapAlone.ageSet, isNull);
      expect(gapAlone.ages, [2, 3, 4, 5]);

      for (final bad in [
        <Object>[],
        ['3', '4'],
        [3.5, 4],
        '3-4',
        [-1, 0],
      ]) {
        final card = LearningCard.fromJson({'id': 'x', 'age_set': bad});
        expect(card.ageSet, isNull, reason: '$bad');
        expect(card.ages, [2, 3, 4, 5, 6, 7, 8], reason: '$bad');
      }
    });

    test('age set, mechanic and template survive the cached catalog round trip', () {
      final card = LearningCard.fromJson({
        'id': 'c',
        'age_set': [4, 5, 6],
        'age_source': 'jen',
        'mechanic': 'drag',
        'family': 'math',
        'format': 'mystery_box_balance',
        'format_version': 2,
        'series': {'id': 'lights', 'order': 2, 'total': 4},
      });
      expect(card.graduationKey, 'mystery_box_balance');
      expect(card.seriesId, 'lights');
      expect(card.seriesOrder, 2);
      expect(card.seriesTotal, 4);

      final again = LearningCard.fromJson(card.toJson());
      expect(again.ageSet, [4, 5, 6]);
      expect(again.ageSource, 'jen');
      expect(again.mechanic, 'drag');
      expect(again.family, 'math');
      expect(again.graduationKey, 'mystery_box_balance');
      expect(again.formatVersion, 2);
    });

    test('a pack manifest card carries its age set into the feed card', () {
      final descriptor = PackCardDescriptor.fromJson({
        'id': 'pack_card',
        'state': 'library',
        'title': 'Pack card',
        'topic': 'animals',
        'bundle_path': 'cards/pack_card.zip',
        'age_set': [2, 3, 4],
        'age_range': '2-4',
        'mechanic': 'tap',
        'graduation_key': 'why_chain',
        'format_version': 2,
      });
      expect(descriptor.minAge, 2);
      expect(descriptor.maxAge, 4);
      final card = descriptor.withSeriesTotal(1).toLearningCard();
      expect(card.ageSet, [2, 3, 4]);
      expect(card.mechanic, 'tap');
      expect(card.graduationKey, 'why_chain');
      expect(card.formatVersion, 2);

      final legacy = PackCardDescriptor.fromJson({
        'id': 'old_card',
        'state': 'library',
        'title': 'Old card',
        'topic': 'animals',
        'bundle_path': 'cards/old_card.zip',
        'min_age': 3,
        'max_age': 5,
      });
      expect(legacy.toLearningCard().ageSet, isNull);
      expect(legacy.toLearningCard().ages, [3, 4, 5]);
    });
  });

  group('Age filter from the birthday (A-AGE-1)', () {
    final catalog = [
      _card('two_three', [2, 3]),
      _card('three_four', [3, 4]),
      _card('four_five', [4, 5]),
      _legacy('legacy_five_eight', 5, 8),
    ];

    test('only cards whose ages hold the child\'s age are offered', () {
      expect(_ids(catalog, _kid(age: 3), count: 2).toSet(),
          {'two_three', 'three_four'});
      expect(_ids(catalog, _kid(age: 5), count: 2).toSet(),
          {'four_five', 'legacy_five_eight'});
      expect(_ids(catalog, _kid(age: 9)), isEmpty);
    });

    test('the birthday itself counts: the child is the new age that day', () {
      final turnsFourToday = _kid(birthday: DateTime(2022, 12, 18));
      expect(turnsFourToday.ageInYears(_now), 4);
      expect(_ids(catalog, turnsFourToday, count: 2).toSet(),
          {'three_four', 'four_five'});

      final turnsFourTomorrow = _kid(birthday: DateTime(2022, 12, 19));
      expect(turnsFourTomorrow.ageInYears(_now), 3);
      expect(_ids(catalog, turnsFourTomorrow, count: 2).toSet(),
          {'two_three', 'three_four'});
    });
  });

  group('Fixed age order (A-AGE-2)', () {
    final catalog = [
      _card('f', [4, 5, 6]),
      _card('d', [4, 5]),
      _card('zz', [3, 4]),
      _card('e', [3, 4, 5]),
      _card('c', [4]),
      _card('b', [2, 3, 4]),
      _card('a', [3, 4]),
      _card('too_young', [2, 3]),
      _card('too_old', [5, 6]),
    ];

    test('max age, then min age, then span, age set and card id', () {
      // Child is 4. max 4: b (2-4), a and zz (3-4, id order), c (4).
      // max 5: e (3-5), d (4-5). max 6: f.
      expect(_ids(catalog, _kid(), count: 7),
          ['b', 'a', 'zz', 'c', 'e', 'd', 'f']);
    });

    test('the same data gives the same feed, whatever the random seed or catalog order', () {
      final first = _ids(catalog, _kid(), count: 20, seed: 1);
      final second = _ids(catalog.reversed.toList(), _kid(), count: 20, seed: 99);
      expect(second, first);
    });

    test('the comparator ranks a narrower span and a lower set first on a tie', () {
      expect(AgeTupleOrder.compare([3, 4], 'x', [3, 4], 'y'), lessThan(0));
      expect(AgeTupleOrder.compare([4], 'x', [3, 4], 'a'), greaterThan(0));
      expect(AgeTupleOrder.compare([3, 4, 5], 'x', [4, 5], 'a'), lessThan(0));
      expect(AgeTupleOrder.canonical([3, 4, 5]), '3-4-5');
      expect(
        AgeTupleOrder.eligibleInOrder(catalog, 4).map((c) => c.id).toList(),
        ['b', 'a', 'zz', 'c', 'e', 'd', 'f'],
      );
    });

    test('a thin bucket moves straight on to the next max-age bucket', () {
      final thin = [
        _card('only_at_four', [3, 4]),
        for (var i = 0; i < 6; i++) _card('next_$i', [4, 5]),
        for (var i = 0; i < 6; i++) _card('later_$i', [4, 5, 6]),
      ];
      final queue = _ids(thin, _kid(), count: 13);
      expect(queue.first, 'only_at_four');
      expect(queue.sublist(1, 7), [for (var i = 0; i < 6; i++) 'next_$i']);
      expect(queue.sublist(7), [for (var i = 0; i < 6; i++) 'later_$i']);
      // No card repeats while another one is still unseen.
      expect(queue.toSet().length, queue.length);
    });

    test('an empty first bucket never empties the feed', () {
      final none = [
        _card('older_a', [4, 5, 6]),
        _card('older_b', [4, 5, 6, 7]),
      ];
      expect(_ids(none, _kid(), count: 4),
          ['older_a', 'older_b', 'older_a', 'older_b']);
    });

    test('across sessions the whole library is seen before any card comes back', () {
      final library = [
        for (var i = 0; i < 45; i++)
          _card('card_${i.toString().padLeft(2, '0')}', [4, 5 + (i % 3)]),
      ];
      var profile = _kid();
      final seen = <String>[];
      // Nine short sessions of five cards each; the seen list is trimmed to 30
      // by the profile, the library walk is not.
      for (var session = 0; session < 9; session++) {
        for (final id in _ids(library, profile, count: 5, seed: session)) {
          seen.add(id);
          profile = profile
              .recordSeen(SeenCardRecord(
                cardId: id,
                title: id,
                languageCode: 'en',
                topic: 'animals',
                seenAt: _now,
              ))
              .recordLibraryCardSeen(id);
        }
      }
      expect(seen.length, 45);
      expect(seen.toSet().length, 45);
      expect(seen, AgeTupleOrder.eligibleInOrder(library, 4).map((c) => c.id));

      // The tenth session starts the walk again from the card seen longest ago.
      expect(_ids(library, profile, count: 1).single, seen.first);

      final restored = KidProfile.fromJson(profile.toJson());
      expect(restored.librarySeenOrder, profile.librarySeenOrder);
    });

    test('a new card jumps ahead of cards already seen', () {
      final library = [
        for (var i = 0; i < 20; i++) _card('old_$i', [4, 5]),
      ];
      var profile = _kid();
      for (final c in library) {
        profile = profile.recordLibraryCardSeen(c.id);
      }
      final withNew = [...library, _card('brand_new', [4, 5, 6])];
      expect(_ids(withNew, profile, count: 1).single, 'brand_new');
    });
  });

  group('A series is one unit (A-SERIES-1)', () {
    List<LearningCard> series(String id, List<List<int>> agesPerPart,
            {int? total}) =>
        [
          for (var i = 0; i < agesPerPart.length; i++)
            _card('${id}_${i + 1}', agesPerPart[i],
                series: id, order: i + 1, total: total),
        ];

    test('episodes stay together and in order inside the age order', () {
      final catalog = [
        _card('solo_late', [4, 5, 6]),
        ...series('lights', [
          [3, 4, 5],
          [3, 4, 5],
          [3, 4, 5],
        ], total: 3).reversed,
        _card('solo_early', [3, 4]),
      ];
      expect(_ids(catalog, _kid(), count: 5),
          ['solo_early', 'lights_1', 'lights_2', 'lights_3', 'solo_late']);
    });

    test('a series whose episodes carry different ages is flagged', () {
      final catalog = [
        ...series('mixed', [
          [3, 4],
          [4, 5],
        ], total: 2),
        ...series('fine', [
          [3, 4],
          [3, 4],
        ], total: 2),
        _card('solo', [3, 4]),
      ];
      final mismatches = PresentationEngine.seriesAgeMismatches(catalog);
      expect(mismatches.map((m) => m.seriesId), ['mixed']);
      expect(mismatches.single.agesByCardId,
          {'mixed_1': '3-4', 'mixed_2': '4-5'});
      expect(mismatches.single.toString(), contains('mixed_2=4-5'));
    });

    test('a mismatched series is never split: whole at the shared ages, absent otherwise', () {
      final catalog = [
        ...series('mixed', [
          [3, 4],
          [4, 5],
        ], total: 2),
        _card('solo', [3, 4, 5]),
      ];
      final units = SeriesUnits(catalog);
      expect(units.agesOf('mixed'), [4]);

      expect(_ids(catalog, _kid(age: 3), count: 3).toSet(), {'solo'});
      expect(_ids(catalog, _kid(age: 5), count: 3).toSet(), {'solo'});
      final atFour = _ids(catalog, _kid(age: 4), count: 3);
      expect(atFour, containsAllInOrder(['mixed_1', 'mixed_2']));
      expect(atFour.indexOf('mixed_2') - atFour.indexOf('mixed_1'), 1);
    });

    test('resume and wrap use series_total, or the highest episode when none is given', () {
      final withTotal = series('told', [
        [4, 5],
        [4, 5],
        [4, 5],
      ], total: 3);
      final noTotal = series('untold', [
        [4, 5],
        [4, 5],
        [4, 5],
      ]);
      final units = SeriesUnits([...withTotal, ...noTotal]);
      expect(units.totalOf('told'), 3);
      expect(units.totalOf('untold'), 3);
      expect(units.totalOf('missing'), isNull);

      // Part 1 done: the feed resumes at part 2.
      var profile = _kid().recordSeriesProgress('untold', 1,
          seriesTotal: units.totalOf('untold'));
      expect(_ids(noTotal, profile, count: 2), ['untold_2', 'untold_3']);

      // Last part done: progress resets, so the series starts over.
      profile = profile.recordSeriesProgress('untold', 3,
          seriesTotal: units.totalOf('untold'));
      expect(profile.seriesProgress['untold'], 0);
      expect(_ids(noTotal, profile, count: 3),
          ['untold_1', 'untold_2', 'untold_3']);
    });

    test('the pack check reports mixed ages, gaps, disagreeing legacy fields and missing ages', () {
      Map<String, dynamic> raw(String id, Map<String, dynamic> extra) => {
            'id': id,
            'state': 'library',
            ...extra,
          };
      final problems = checkPacks([
        (
          packId: 'pack_a',
          cards: [
            raw('ok', {
              'age_set': [3, 4, 5],
              'age_range': '3-5',
            }),
            raw('legacy_ok', {'min_age': 3, 'max_age': 5}),
            raw('gap', {
              'age_set': [2, 5],
            }),
            raw('outside', {
              'age_set': [8, 9],
            }),
            raw('not_years', {
              'age_set': ['3', '4'],
            }),
            raw('range_off', {
              'age_set': [3, 4],
              'age_range': '3-5',
            }),
            raw('minmax_off', {
              'age_set': [3, 4],
              'min_age': 2,
              'max_age': 4,
            }),
            raw('no_ages', {}),
            raw('s1', {
              'age_set': [3, 4],
              'series': {'id': 'lights', 'order': 1, 'total': 2},
            }),
            raw('draft_ignored', {'state': 'in_review_1'}),
          ],
        ),
        (
          packId: 'pack_b',
          cards: [
            raw('s2', {
              'age_set': [4, 5],
              'series_id': 'lights',
              'series_index': 2,
              'series_total': 2,
            }),
          ],
        ),
      ]);
      final byCard = {for (final p in problems) p.cardId: p.message};
      expect(byCard.keys.toSet(), {
        'gap',
        'outside',
        'not_years',
        'range_off',
        'minmax_off',
        'no_ages',
        's2',
      });
      expect(byCard['gap'], contains('has a gap'));
      expect(byCard['outside'], contains('outside 2 to 8'));
      expect(byCard['not_years'], contains('whole years'));
      expect(byCard['range_off'], contains('does not match'));
      expect(byCard['minmax_off'], contains('do not match'));
      expect(byCard['no_ages'], contains('no age_set'));
      expect(byCard['s2'], contains('one series, one age set'));
      expect(problems.firstWhere((p) => p.cardId == 's2').packId, 'pack_b');
    });

    test('a clean pack with age sets and a shared series set has no problems', () {
      final problems = checkPacks([
        (
          packId: 'pack_a',
          cards: [
            for (var i = 1; i <= 3; i++)
              {
                'id': 'part_$i',
                'state': 'library',
                'age_set': [3, 4, 5],
                'age_range': '3-5',
                'series': {'id': 'lights', 'order': i, 'total': 3},
              },
          ],
        ),
      ]);
      expect(problems, isEmpty);
    });
  });

  group('Repeat cap hook (A-GRAD-1)', () {
    final catalog = [
      _card('count_a', [4], template: 'tap_to_count', mechanic: 'tap'),
      _card('count_b', [4], template: 'tap_to_count', mechanic: 'tap'),
      _card('draw_a', [4, 5], template: 'draw_it', mechanic: 'draw'),
      _card('draw_b', [4, 5], template: 'draw_it', mechanic: 'draw'),
    ];
    final key = GraduationPolicy.exposureKeyFor(catalog.first, 4)!;
    final capped = _kid().recordExposure(key).recordExposure(key);
    const on = GraduationPolicy(enabled: true, perFormat: {'tap_to_count': 2});

    test('it is off by default: counts change nothing', () {
      expect(const GraduationPolicy.disabled().enabled, isFalse);
      expect(PresentationEngine().graduationPolicy.enabled, isFalse);
      expect(_ids(catalog, capped, count: 4),
          ['count_a', 'count_b', 'draw_a', 'draw_b']);
    });

    test('when on, a template at its cap moves behind the others', () {
      expect(on.isGraduated(catalog[0], capped, 4), isTrue);
      expect(on.isGraduated(catalog[2], capped, 4), isFalse);
      expect(_ids(catalog, capped, count: 4, policy: on),
          ['draw_a', 'draw_b', 'count_a', 'count_b']);
      // One short of the cap: nothing moves.
      expect(_ids(catalog, _kid().recordExposure(key), count: 4, policy: on),
          ['count_a', 'count_b', 'draw_a', 'draw_b']);
    });

    test('a thin library still plays capped cards instead of going empty', () {
      final onlyCapped = catalog.sublist(0, 2);
      expect(_ids(onlyCapped, capped, count: 4, policy: on),
          ['count_a', 'count_b', 'count_a', 'count_b']);
    });

    test('the count is per age and per template version', () {
      expect(key, 'tap_to_count|v1|age4');
      expect(on.isGraduated(catalog[0], capped, 5), isFalse);
      final v2 = LearningCard.fromJson({
        'id': 'count_v2',
        'age_set': [4],
        'graduation_key': 'tap_to_count',
        'format_version': 2,
      });
      expect(on.isGraduated(v2, capped, 4), isFalse);
      expect(KidProfile.fromJson(capped.toJson()).exposureCounts, {key: 2});
    });

    test('a series counts once, on its last part', () {
      LearningCard part(int n) => _card('p$n', [4],
          series: 's', order: n, total: 3, template: 'evolution_spot_diff');
      expect(GraduationPolicy.exposureKeyFor(part(1), 4), isNull);
      expect(GraduationPolicy.exposureKeyFor(part(2), 4), isNull);
      expect(GraduationPolicy.exposureKeyFor(part(3), 4),
          'evolution_spot_diff|v1|age4');
    });

    test('caps are read from the library export: format, then mechanic, then default', () {
      final policy = GraduationPolicy.fromJson({
        'default_repeats': 4,
        'per_mechanic': {'tap': 5, 'order': 3},
        'per_format': {'memory_pairs': 3},
        'caps': {'draw_it': 6},
      });
      expect(policy.enabled, isFalse);
      expect(policy.capFor(_card('a', [4], template: 'memory_pairs', mechanic: 'tap')), 3);
      expect(policy.capFor(_card('b', [4], template: 'draw_it', mechanic: 'draw')), 6);
      expect(policy.capFor(_card('c', [4], template: 'new_one', mechanic: 'order')), 3);
      expect(policy.capFor(_card('d', [4], template: 'new_two', mechanic: 'fling')), 4);
      expect(GraduationPolicy.fromJson(const {}, enabled: true).defaultCap, 4);
    });
  });

  group('Parent Studio and Family cards skip every library rule (A-FAMILY-1)', () {
    // A family card "for ages 7 to 8", same template as the capped library
    // cards, in a series with mixed ages: none of it may hold it back.
    final family = [
      _card('family_photo', [7, 8],
          source: CardSourceBucket.parentStudio,
          template: 'tap_to_count',
          mechanic: 'tap'),
      _card('family_story_1', [7, 8],
          source: CardSourceBucket.parentStudio, series: 'gran', order: 1),
      _card('family_story_2', [2],
          source: CardSourceBucket.parentStudio, series: 'gran', order: 2),
    ];
    final library = [
      _card('count_a', [4], template: 'tap_to_count', mechanic: 'tap'),
      _card('too_old', [7, 8]),
    ];
    const on = GraduationPolicy(enabled: true, defaultCap: 1);

    test('they reach a child of any age and are never counted or capped', () {
      for (final card in family) {
        expect(GraduationPolicy.exposureKeyFor(card, 4), isNull);
        expect(GraduationPolicy.templateOf(card), isNull);
      }
      final capped =
          _kid().recordExposure('tap_to_count|v1|age4').recordExposure('|v1|age4');
      for (final card in family) {
        expect(on.isGraduated(card, capped, 4), isFalse);
      }

      for (final policy in [const GraduationPolicy.disabled(), on]) {
        final queue = _ids([...library, ...family], capped,
            count: 12, policy: policy);
        expect(queue, containsAll(family.map((c) => c.id)));
        expect(queue, isNot(contains('too_old')));
        // A new family card still opens the feed.
        expect(queue.first, 'family_photo');
      }
    });

    test('they are left out of the series age check and the level counts', () {
      expect(PresentationEngine.seriesAgeMismatches(family), isEmpty);
      expect(SeriesUnits(family).seriesIds, isEmpty);
      final counts = LevelCounts.fromCards([...library, ...family]);
      expect(counts.total, 2);
      expect(counts.byAge, {4: 1, 7: 1, 8: 1});
      expect(LevelCounts.countForAge([...library, ...family], 7), 1);
    });
  });
}
