import '../models/learning_card.dart';

/// Card counts by difficulty level, age band and ladder level, so we can see
/// how approved library cards are spread across levels.
///
/// Only feed-eligible library / bundled cards are counted; Parent Studio and
/// Family cards are private and have no level.
class LevelCounts {
  LevelCounts._(this.byDifficulty, this.byAgeRange, this.byLadderLevel,
      this.byAge, this.total);

  factory LevelCounts.fromCards(Iterable<LearningCard> cards) {
    final byDifficulty = <int?, int>{};
    final byAgeRange = <String, int>{};
    final byLadderLevel = <int?, int>{};
    final byAge = <int, int>{};
    var total = 0;
    for (final card in cards) {
      if (card.source == CardSourceBucket.parentStudio) continue;
      if (!card.isEligibleForFeed) continue;
      total++;
      byDifficulty.update(card.difficultyLevel, (n) => n + 1,
          ifAbsent: () => 1);
      byAgeRange.update('${card.minAge}-${card.maxAge}', (n) => n + 1,
          ifAbsent: () => 1);
      for (final age in card.ages) {
        byAge.update(age, (n) => n + 1, ifAbsent: () => 1);
      }
      byLadderLevel.update(
          card.hasLadderRung ? card.ladderLevel : null, (n) => n + 1,
          ifAbsent: () => 1);
    }
    return LevelCounts._(
        byDifficulty, byAgeRange, byLadderLevel, byAge, total);
  }

  /// Difficulty 1–4 (null = not set).
  final Map<int?, int> byDifficulty;

  /// `min-max` age range as stored on the card.
  final Map<String, int> byAgeRange;

  /// Ladder rung level 2–8 (null = no ladder rung).
  final Map<int?, int> byLadderLevel;

  /// How many cards suit each single age (a card counts once per age in its
  /// age set), so a thin age shows up at a glance.
  final Map<int, int> byAge;

  final int total;

  /// How many of these cards a child of [age] could be offered by age alone.
  static int countForAge(Iterable<LearningCard> cards, int age) => cards
      .where((c) =>
          c.source != CardSourceBucket.parentStudio &&
          c.isEligibleForFeed &&
          c.suitsAge(age))
      .length;

  static const Map<int, String> difficultyNames = {
    1: 'first taps and watching',
    2: 'one choice or one action',
    3: 'memory, order and counting',
    4: 'reading and route puzzles',
  };

  String toTable() {
    final out = StringBuffer()..writeln('Approved library cards: $total');
    out.writeln('\nBy difficulty level');
    for (final level in [1, 2, 3, 4, null]) {
      final n = byDifficulty[level] ?? 0;
      if (level == null && n == 0) continue;
      final name = level == null ? 'not set' : difficultyNames[level]!;
      out.writeln('  ${level ?? '-'}  ${n.toString().padLeft(4)}  $name');
    }
    out.writeln('\nBy age set (youngest-oldest)');
    final ranges = byAgeRange.keys.toList()..sort();
    for (final r in ranges) {
      out.writeln('  ${r.padRight(5)} ${byAgeRange[r].toString().padLeft(4)}');
    }
    out.writeln('\nBy age (cards that suit each age)');
    final ages = byAge.keys.toList()..sort();
    for (final a in ages) {
      out.writeln('  $a  ${byAge[a].toString().padLeft(4)}');
    }
    final laddered = total - (byLadderLevel[null] ?? 0);
    out.writeln('\nBy ladder level ($laddered on a ladder)');
    final levels = byLadderLevel.keys.whereType<int>().toList()..sort();
    for (final l in levels) {
      out.writeln('  $l  ${byLadderLevel[l].toString().padLeft(4)}');
    }
    return out.toString();
  }
}
