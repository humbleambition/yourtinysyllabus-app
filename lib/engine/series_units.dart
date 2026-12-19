import '../models/learning_card.dart';

/// One series whose episodes do not all carry the same ages (content
/// G-AGESET-2: one series, one age set).
class SeriesAgeMismatch {
  const SeriesAgeMismatch(this.seriesId, this.agesByCardId);

  final String seriesId;

  /// `cardId -> canonical age set` (`3-4-5`) for every episode, in order.
  final Map<String, String> agesByCardId;

  @override
  String toString() => 'series "$seriesId" episodes carry different ages: '
      '${agesByCardId.entries.map((e) => '${e.key}=${e.value}').join(', ')}';
}

/// Treats a multi-card series as one unit (app guard A-SERIES-1): one age
/// answer for every episode, and one total to wrap on.
///
/// Only library and bundled cards count; Parent Studio and Family cards are
/// never grouped or age-checked here.
class SeriesUnits {
  SeriesUnits(Iterable<LearningCard> catalog) {
    for (final card in catalog) {
      if (card.source == CardSourceBucket.parentStudio) continue;
      final sid = card.seriesId;
      if (sid == null || sid.isEmpty) continue;
      _episodes.putIfAbsent(sid, () => []).add(card);
    }
    for (final list in _episodes.values) {
      list.sort((a, b) {
        final byOrder = (a.seriesOrder ?? 0).compareTo(b.seriesOrder ?? 0);
        return byOrder != 0 ? byOrder : a.id.compareTo(b.id);
      });
    }
  }

  final Map<String, List<LearningCard>> _episodes = {};

  Iterable<String> get seriesIds => _episodes.keys;

  List<LearningCard> episodesOf(String seriesId) =>
      _episodes[seriesId] ?? const [];

  /// The ages every episode of [seriesId] suits. The series is offered as a
  /// whole or not at all, so a child never gets half a story: when the
  /// episodes disagree, only the ages they all share count (possibly none).
  List<int> agesOf(String seriesId) {
    Set<int>? shared;
    for (final card in episodesOf(seriesId)) {
      final ages = card.ages.toSet();
      shared = shared == null ? ages : shared.intersection(ages);
    }
    return (shared ?? const <int>{}).toList()..sort();
  }

  /// Whether the whole of [seriesId] suits a child of [age].
  bool suitsAge(String seriesId, int age) => agesOf(seriesId).contains(age);

  /// The episode count to wrap on: the highest `series_total` any episode
  /// states, and never less than the highest episode number present (the
  /// fallback when no episode states a total).
  int? totalOf(String seriesId) {
    var total = 0;
    for (final card in episodesOf(seriesId)) {
      final stated = card.seriesTotal ?? 0;
      final order = card.seriesOrder ?? 0;
      if (stated > total) total = stated;
      if (order > total) total = order;
    }
    return total > 0 ? total : null;
  }

  /// Every series whose episodes carry different ages.
  List<SeriesAgeMismatch> ageMismatches() {
    final out = <SeriesAgeMismatch>[];
    final ids = _episodes.keys.toList()..sort();
    for (final sid in ids) {
      final byCard = <String, String>{
        for (final card in _episodes[sid]!) card.id: card.ages.join('-'),
      };
      if (byCard.values.toSet().length > 1) {
        out.add(SeriesAgeMismatch(sid, byCard));
      }
    }
    return out;
  }
}
