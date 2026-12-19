import '../models/learning_card.dart';

/// The fixed order for library cards that are not part of a running series
/// (content G-AGESET-1, app guard A-AGE-2).
///
/// Cards are compared by, in turn:
/// 1. `max_age` ascending. Every card offered to a child already holds the
///    child's age, so the first bucket is the cards whose oldest age is the
///    child's own: the ones the child grows out of soonest;
/// 2. `min_age` ascending;
/// 3. span (how many ages the card suits), narrower first;
/// 4. the canonical age set (`3-4-5`), compared year by year;
/// 5. the card id (for a series: the series id).
///
/// The order is total, so two builds from the same data give the same feed.
/// A bucket with few cards is not a dead end: the engine simply takes the next
/// card in this order, which is the first one of the next `max_age` bucket.
class AgeTupleOrder {
  const AgeTupleOrder._();

  /// The canonical text form of an age set: `[3, 4, 5]` -> `3-4-5`.
  static String canonical(List<int> ages) => ages.join('-');

  static int compare(
    List<int> agesA,
    String idA,
    List<int> agesB,
    String idB,
  ) {
    final maxA = agesA.isEmpty ? 0 : agesA.last;
    final maxB = agesB.isEmpty ? 0 : agesB.last;
    if (maxA != maxB) return maxA.compareTo(maxB);
    final minA = agesA.isEmpty ? 0 : agesA.first;
    final minB = agesB.isEmpty ? 0 : agesB.first;
    if (minA != minB) return minA.compareTo(minB);
    if (agesA.length != agesB.length) {
      return agesA.length.compareTo(agesB.length);
    }
    for (var i = 0; i < agesA.length; i++) {
      if (agesA[i] != agesB[i]) return agesA[i].compareTo(agesB[i]);
    }
    return idA.compareTo(idB);
  }

  static int compareCards(LearningCard a, LearningCard b) =>
      compare(a.ages, a.id, b.ages, b.id);

  /// [cards] that suit a child of [childAge], in the fixed order.
  static List<LearningCard> eligibleInOrder(
    Iterable<LearningCard> cards,
    int childAge,
  ) =>
      cards.where((c) => c.suitsAge(childAge)).toList()..sort(compareCards);
}
