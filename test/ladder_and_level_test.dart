import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/engine/ladder_gate.dart';
import 'package:your_tiny_syllabus/engine/level_counts.dart';
import 'package:your_tiny_syllabus/engine/presentation_engine.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/models/learning_card.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_models.dart';

LearningCard _card(
  String id, {
  String topic = 'animals',
  int minAge = 2,
  int maxAge = 8,
  CardReviewStatus status = CardReviewStatus.reviewed,
  CardSourceBucket source = CardSourceBucket.library,
  FamilyCardApprovalStatus approval = FamilyCardApprovalStatus.approved,
  int? difficulty,
  String? rung,
  int? rungLevel,
  List<String> needs = const [],
}) {
  return LearningCard(
    id: id,
    title: id,
    topic: topic,
    languages: const ['en'],
    minAge: minAge,
    maxAge: maxAge,
    status: status,
    source: source,
    familyApprovalStatus: approval,
    difficultyLevel: difficulty,
    ladderRungId: rung,
    ladderLevel: rungLevel,
    ladderNeeds: needs,
  );
}

final _now = DateTime(2026, 12, 17);

KidProfile _kid({required int age, Set<String> seenRungs = const {}}) {
  return KidProfile(
    id: 'kid_ladder',
    name: 'Ladder Kid',
    avatar: '🐮',
    birthday: DateTime(_now.year - age, 1, 1),
    languageWeights: const {'en': 100, 'zh-TW': 0, 'es': 0},
    enabledTopics: const {'animals'},
    seenLadderRungs: seenRungs,
  );
}

Set<String> _servedIds(
  KidProfile profile,
  List<LearningCard> catalog, {
  Set<String> pendingRungs = const {},
}) {
  return PresentationEngine(random: Random(7))
      .buildQueue(
        profile: profile,
        catalog: catalog,
        count: 20,
        now: _now,
        pendingLadderRungs: pendingRungs,
      )
      .map((p) => p.card.id)
      .toSet();
}

void main() {
  group('Card level metadata parsing', () {
    test('LearningCard reads ladder, difficulty_level and age_range and round-trips', () {
      final card = LearningCard.fromJson({
        'id': 'cow_stands',
        'title': 'Cow stands up',
        'topic': 'animals',
        'age_range': '3-5',
        'difficulty_level': 2,
        'ladder': {
          'id': 'cow-stand',
          'level': 3,
          'needs': ['cow-milk'],
        },
      });
      expect(card.minAge, 3);
      expect(card.maxAge, 5);
      expect(card.difficultyLevel, 2);
      expect(card.ladderRungId, 'cow-stand');
      expect(card.ladderLevel, 3);
      expect(card.ladderNeeds, ['cow-milk']);

      final again = LearningCard.fromJson(card.toJson());
      expect(again.difficultyLevel, 2);
      expect(again.ladderRungId, 'cow-stand');
      expect(again.ladderLevel, 3);
      expect(again.ladderNeeds, ['cow-milk']);
      expect(again.minAge, 3);
    });

    test('explicit min_age/max_age win over age_range; bad ranges are ignored', () {
      expect(LearningCard.parseAgeRange('5+'), (5, 8));
      expect(LearningCard.parseAgeRange('4–6'), (4, 6));
      expect(LearningCard.parseAgeRange('6-4'), isNull);
      expect(LearningCard.parseAgeRange('toddlers'), isNull);
      final card = LearningCard.fromJson({
        'id': 'x',
        'min_age': 2,
        'max_age': 4,
        'age_range': '5-8',
      });
      expect((card.minAge, card.maxAge), (2, 4));
    });

    test('PackCardDescriptor carries level fields into the LearningCard', () {
      final card = PackCardDescriptor.fromJson({
        'id': 'cow_stomach',
        'state': 'library',
        'bundle_path': 'cards/cow_stomach.zip',
        'age_range': '4-6',
        'difficulty_level': 3,
        'ladder': {
          'id': 'cow-stomach',
          'level': 4,
          'needs': ['cow-stand'],
        },
      }).toLearningCard();
      expect((card.minAge, card.maxAge), (4, 6));
      expect(card.difficultyLevel, 3);
      expect(card.ladderRungId, 'cow-stomach');
      expect(card.ladderNeeds, ['cow-stand']);
    });

    test('KidProfile persists seen ladder rungs without the 30-item cap', () {
      var profile = _kid(age: 3);
      for (var i = 0; i < 40; i++) {
        profile = profile.recordLadderRungSeen('rung-$i');
      }
      profile = profile.recordLadderRungSeen('rung-0'); // no duplicate
      final restored = KidProfile.fromJson(profile.toJson());
      expect(restored.seenLadderRungs.length, 40);
      expect(restored.seenLadderRungs, contains('rung-39'));
    });
  });

  group('Ladder prerequisites in the Presentation Engine', () {
    final catalog = [
      _card('cow_moo', rung: 'cow-milk', rungLevel: 3),
      _card('cow_stand', rung: 'cow-stand', rungLevel: 3, needs: ['cow-milk']),
      _card('cow_stomach',
          rung: 'cow-stomach', rungLevel: 4, needs: ['cow-stand']),
      _card('plain_animal'),
    ];

    test('holds back the next rung until the rung under it is seen', () {
      final served = _servedIds(_kid(age: 3), catalog);
      expect(served, containsAll(['cow_moo', 'plain_animal']));
      expect(served, isNot(contains('cow_stand')));
      expect(served, isNot(contains('cow_stomach')));

      final afterMilk = _servedIds(_kid(age: 3, seenRungs: {'cow-milk'}), catalog);
      expect(afterMilk, contains('cow_stand'));
      expect(afterMilk, isNot(contains('cow_stomach')));
    });

    test('a child older than a rung treats it as known (ladders rule 6)', () {
      // Age 4 is above both level-3 rungs, so cow-stand and cow-stomach open.
      final served = _servedIds(_kid(age: 4), catalog);
      expect(served, contains('cow_stand'));
      expect(served, contains('cow_stomach'));

      final gate = LadderGate(catalog);
      expect(gate.unmetNeeds(catalog[2], _kid(age: 3), 3), ['cow-stand']);
    });

    test('a need with no card in the catalog waits only while a pack ships it', () {
      final orphan = [
        _card('needs_missing', rung: 'b', rungLevel: 2, needs: ['not-here']),
        _card('plain_animal'),
      ];
      // A pack still ships the prerequisite: hold the card back until it arrives.
      expect(
        _servedIds(_kid(age: 8), orphan, pendingRungs: {'not-here'}),
        isNot(contains('needs_missing')),
      );
      expect(
        _servedIds(_kid(age: 8, seenRungs: {'not-here'}), orphan,
            pendingRungs: {'not-here'}),
        contains('needs_missing'),
      );
      // No pack ships it: the card must not be wedged forever (deadlock guard).
      expect(_servedIds(_kid(age: 8), orphan), contains('needs_missing'));
    });

    test('Parent Studio / Family cards are never ladder-gated, drafts never served', () {
      final mixed = [
        _card('family_cow',
            source: CardSourceBucket.parentStudio,
            rung: 'x',
            needs: ['never-seen']),
        _card('family_pending',
            source: CardSourceBucket.parentStudio,
            approval: FamilyCardApprovalStatus.pendingReview),
        _card('draft_cow', status: CardReviewStatus.draft),
        _card('plain_animal'),
      ];
      final served = _servedIds(_kid(age: 3), mixed);
      expect(served, containsAll(['family_cow', 'plain_animal']));
      expect(served, isNot(contains('family_pending')));
      expect(served, isNot(contains('draft_cow')));
    });
  });

  group('No-repeat across feed sessions', () {
    test('a new queue never opens with the card the child just saw', () {
      final catalog = [for (var i = 0; i < 4; i++) _card('c$i')];
      for (var seed = 0; seed < 25; seed++) {
        var profile = _kid(age: 4);
        final first = PresentationEngine(random: Random(seed)).buildQueue(
          profile: profile,
          catalog: catalog,
          count: 6,
          now: _now,
        );
        for (final p in first) {
          profile = profile.recordSeen(SeenCardRecord(
            cardId: p.card.id,
            title: p.card.title,
            languageCode: p.languageCode,
            topic: p.card.topic,
            seenAt: _now,
          ));
        }
        final second = PresentationEngine(random: Random(seed + 100))
            .buildQueue(profile: profile, catalog: catalog, count: 6, now: _now);
        expect(second.first.card.id, isNot(first.last.card.id),
            reason: 'seed $seed');
        for (var i = 1; i < second.length; i++) {
          expect(second[i].card.id, isNot(second[i - 1].card.id),
              reason: 'seed $seed back-to-back at $i');
        }
      }
    });
  });

  group('Level-count readout', () {
    test('counts only approved library cards by difficulty, age and ladder level', () {
      final cards = [
        _card('a', difficulty: 1, minAge: 3, maxAge: 4),
        _card('b', difficulty: 2, minAge: 3, maxAge: 5),
        _card('c', difficulty: 2, minAge: 3, maxAge: 5, rung: 'r', rungLevel: 3),
        _card('d', difficulty: 4, minAge: 5, maxAge: 8),
        _card('e'),
        _card('draft', difficulty: 1, status: CardReviewStatus.draft),
        _card('fam', difficulty: 1, source: CardSourceBucket.parentStudio),
      ];
      final counts = LevelCounts.fromCards(cards);
      expect(counts.total, 5);
      expect(counts.byDifficulty, {1: 1, 2: 2, 4: 1, null: 1});
      expect(counts.byAgeRange['3-5'], 2);
      expect(counts.byLadderLevel[3], 1);
      expect(LevelCounts.countForAge(cards, 4), 4);

      final table = counts.toTable();
      // Readout for whoever runs `flutter test` on this file.
      // ignore: avoid_print
      print(table);
      expect(table, contains('Approved library cards: 5'));
      expect(table, contains('one choice or one action'));
    });

    test('bundled sample cards are all reviewed and cover ages 2-8', () {
      final counts = LevelCounts.fromCards(LearningCard.bundledSamples);
      expect(counts.total, 20);
      expect(counts.total, LearningCard.bundledSamples.length);
      for (var age = 2; age <= 8; age++) {
        expect(
          LevelCounts.countForAge(LearningCard.bundledSamples, age),
          greaterThan(0),
          reason: 'No bundled demo card covers age $age',
        );
      }
      for (final card in LearningCard.bundledSamples) {
        expect(card.ageSet, isNotNull, reason: card.id);
        expect(
          LearningCard.isContiguous(card.ageSet!),
          isTrue,
          reason: '${card.id} age_set must be contiguous',
        );
        expect(card.ageSet!.first, greaterThanOrEqualTo(2));
        expect(card.ageSet!.last, lessThanOrEqualTo(8));
      }
      expect(
        PresentationEngine.seriesAgeMismatches(LearningCard.bundledSamples),
        isEmpty,
      );
    });
  });
}
