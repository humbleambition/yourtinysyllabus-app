import '../models/kid_profile.dart';
import '../models/learning_card.dart';

/// Applies the content ladders (`docs/content/ladders.md` in the content repo)
/// to library cards.
///
/// A card with `ladder.needs` is offered only when every needed rung is met.
/// A rung is met when:
/// 1. the child has completed a card on that rung ([KidProfile.seenLadderRungs]);
/// 2. the child is older than the rung's level (ladders rule 6: a child who
///    joins above a rung treats the lower rungs as known);
/// 3. every card carrying the rung is out of this child's reach because of a
///    parent choice: hidden (in every language), its topic switched off, or
///    only in languages the parent switched off. A parent hiding the cow-milk
///    card must not strand every cow card above it;
/// 4. no card in the catalog carries the rung and it is not [pendingRungs]
///    (a rung a library pack still ships, so the bank will fetch it). A rung
///    that was never shipped, or was retired, cannot be seen, so waiting for it
///    would lock the cards above it forever. Pass the shipped rungs from the
///    pack manager so a not-yet-downloaded prerequisite still holds its
///    dependants back.
///
/// Cards without a ladder, and Parent Studio / Family cards, are never gated.
class LadderGate {
  LadderGate(
    Iterable<LearningCard> catalog, {
    this.pendingRungs = const <String>{},
  }) {
    for (final card in catalog) {
      if (!card.hasLadderRung) continue;
      final rungId = card.ladderRungId!;
      _carriers.putIfAbsent(rungId, () => []).add(card);
      if (card.ladderLevel == null) continue;
      final existing = _rungLevels[rungId];
      if (existing == null || card.ladderLevel! < existing) {
        _rungLevels[rungId] = card.ladderLevel!;
      }
    }
  }

  final Map<String, int> _rungLevels = {};
  final Map<String, List<LearningCard>> _carriers = {};
  /// Rungs a library pack still ships for this child (see rule 4).
  final Set<String> pendingRungs;

  /// Known level of [rungId] in this catalog, or null.
  int? levelOf(String rungId) => _rungLevels[rungId];

  bool isRungMet(String rungId, KidProfile profile, int childAge) {
    if (profile.seenLadderRungs.contains(rungId)) return true;
    final level = _rungLevels[rungId];
    if (level != null && childAge > level) return true;
    final carriers = _carriers[rungId];
    if (carriers == null || carriers.isEmpty) {
      // Missing prerequisite: hold back only while a pack still ships it.
      return !pendingRungs.contains(rungId);
    }
    // Hidden / switched-off prerequisite: met when no carrier is reachable.
    return !carriers.any((c) => isReachable(c, profile));
  }

  bool isUnlocked(LearningCard card, KidProfile profile, int childAge) {
    if (card.source == CardSourceBucket.parentStudio) return true;
    if (card.ladderNeeds.isEmpty) return true;
    for (final need in card.ladderNeeds) {
      if (!isRungMet(need, profile, childAge)) return false;
    }
    return true;
  }

  /// Needed rungs of [card] that are not yet met, for parent-facing readouts.
  List<String> unmetNeeds(LearningCard card, KidProfile profile, int childAge) {
    return [
      for (final need in card.ladderNeeds)
        if (!isRungMet(need, profile, childAge)) need,
    ];
  }

  /// Whether the parent's settings let [card] reach this child at all:
  /// not hidden in every language, topic switched on, and at least one of its
  /// languages switched on and not hidden. Age is left out on purpose: a child
  /// too young for a prerequisite grows into it, and rule 2 covers older ones.
  static bool isReachable(LearningCard card, KidProfile profile) {
    if (profile.hiddenCardIds.contains(card.id)) return false;
    if (card.source != CardSourceBucket.parentStudio &&
        !card.isEnabledForTopics(profile.enabledTopics)) {
      return false;
    }
    for (final lang in card.languages) {
      if (profile.isCardHidden(card.id, lang)) continue;
      if ((profile.languageWeights[lang] ?? 0) > 0) return true;
    }
    return false;
  }
}
