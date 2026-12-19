import '../models/kid_profile.dart';
import '../models/learning_card.dart';

/// The repeat cap ("graduation", content G-GRAD-1; app guard A-GRAD-1): once
/// a child has finished `cap` library cards of one template at their current
/// age, more cards of that template are moved to the back of the feed.
///
/// It is **off by default** until the caps are calibrated. When on it only
/// ever down-ranks: a capped card is still played when nothing else is ready,
/// so a small library never runs dry. Parent Studio and Family cards are never
/// counted and never capped.
///
/// The numbers mirror `graduation` in the content repo's
/// `factory/library.json` (version 3): [resolvedCaps] is its `caps`,
/// [perFormat] its `per_format`, [perMechanic] its `per_mechanic` and
/// [defaultCap] its `default_repeats`.
class GraduationPolicy {
  const GraduationPolicy({
    this.enabled = false,
    this.defaultCap = 4,
    this.perMechanic = const <String, int>{},
    this.perFormat = const <String, int>{},
    this.resolvedCaps = const <String, int>{},
  });

  /// The default: nothing is counted against a cap.
  const GraduationPolicy.disabled() : this();

  /// Reads the `graduation` block of `library.json`. [enabled] stays a
  /// deliberate app-side switch; the block alone never turns the cap on.
  factory GraduationPolicy.fromJson(
    Map<String, dynamic> json, {
    bool enabled = false,
  }) {
    Map<String, int> caps(Object? raw) => {
          if (raw is Map)
            for (final e in raw.entries)
              if (e.value is num && (e.value as num) > 0)
                e.key.toString(): (e.value as num).toInt(),
        };
    final fallback = (json['default_repeats'] as num?)?.toInt() ?? 4;
    return GraduationPolicy(
      enabled: enabled,
      defaultCap: fallback > 0 ? fallback : 4,
      perMechanic: caps(json['per_mechanic']),
      perFormat: caps(json['per_format']),
      resolvedCaps: caps(json['caps']),
    );
  }

  final bool enabled;
  final int defaultCap;
  final Map<String, int> perMechanic;
  final Map<String, int> perFormat;
  final Map<String, int> resolvedCaps;

  /// What a card is counted by: its template (`graduation_key`), or its
  /// mechanic when it names no template. Null: the card is never capped.
  static String? templateOf(LearningCard card) {
    if (card.source == CardSourceBucket.parentStudio) return null;
    return card.graduationKey ?? card.mechanic;
  }

  /// The key to count a finished [card] under for a child of [childAge], or
  /// null when it must not be counted: a Parent Studio / Family card, a card
  /// with no template or mechanic, or an episode of a series other than its
  /// last (a series counts once, when it is finished; [seriesTotal] is its
  /// episode count). A new `format_version` gives a new key, so the count
  /// starts again when the template gets new cards.
  static String? exposureKeyFor(
    LearningCard card,
    int childAge, {
    int? seriesTotal,
  }) {
    final template = templateOf(card);
    if (template == null) return null;
    final sid = card.seriesId;
    if (sid != null && sid.isNotEmpty) {
      final total = seriesTotal ?? card.seriesTotal;
      final order = card.seriesOrder;
      if (total == null || order == null || order < total) return null;
    }
    return '$template|v${card.formatVersion ?? 1}|age$childAge';
  }

  /// The cap for [card]: per format, then per mechanic, then the default.
  int capFor(LearningCard card) {
    final key = card.graduationKey;
    if (key != null) {
      final byFormat = perFormat[key] ?? resolvedCaps[key];
      if (byFormat != null) return byFormat;
    }
    final mechanic = card.mechanic;
    if (mechanic != null && perMechanic[mechanic] != null) {
      return perMechanic[mechanic]!;
    }
    return defaultCap;
  }

  /// How many cards of [card]'s template this child has finished at
  /// [childAge].
  int finishedCount(LearningCard card, KidProfile profile, int childAge) {
    final template = templateOf(card);
    if (template == null) return 0;
    return profile.exposureCounts[
            '$template|v${card.formatVersion ?? 1}|age$childAge'] ??
        0;
  }

  /// Whether [card] has reached its cap for this child. Always false while
  /// the policy is off.
  bool isGraduated(LearningCard card, KidProfile profile, int childAge) {
    if (!enabled) return false;
    if (templateOf(card) == null) return false;
    return finishedCount(card, profile, childAge) >= capFor(card);
  }
}
