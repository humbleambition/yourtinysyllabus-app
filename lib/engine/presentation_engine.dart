import 'dart:math';

import '../models/kid_profile.dart';
import '../models/learning_card.dart';
import '../services/family_cloud/family_cloud_models.dart';
import 'age_tuple_order.dart';
import 'graduation_policy.dart';
import 'ladder_gate.dart';
import 'series_units.dart';

/// How library clusters (a standalone card, or a whole series) are picked.
enum LibraryOrder {
  /// The fixed age order ([AgeTupleOrder]): cards the child has not seen
  /// first, then the one seen longest ago. The default.
  ageTuple,

  /// A random ready cluster (the order before age sets).
  shuffled,

  /// The order the catalog lists them in. For tests and debugging.
  catalog,
}

class PresentedCard {
  const PresentedCard({
    required this.card,
    required this.languageCode,
  });

  final LearningCard card;
  final String languageCode;
}

/// Pure, deterministic-when-seeded Presentation Engine that builds the
/// swipe feed queue for a [KidProfile].
///
/// Rules enforced:
/// - Serves ONLY `reviewed` library cards (plus approved `parentStudio` cards).
/// - Matches active child's computed age from [KidProfile.birthday]: a library
///   card is offered only when its ages hold the child's age ([LearningCard.
///   suitsAge]); a series is offered as a whole or not at all ([SeriesUnits]).
/// - Orders library cards by the fixed age order ([AgeTupleOrder]) and, when
///   the repeat cap is on, moves capped templates to the back
///   ([GraduationPolicy]). Parent Studio and Family cards skip all of this.
/// - Offers a ladder rung only once the rungs it `needs` are met ([LadderGate]).
/// - Respects active topic toggles and hidden cards / hidden languages.
/// - Preserves ordered `series` clusters consecutively by `seriesOrder` and
///   resumes from [KidProfile.seriesProgress] where the child left off.
/// - Respects parent-configured [FamilyPlaybackSettings] (delivery timing,
///   repeat behavior, approval status).
/// - Picks ONE language per card using parent language sliders, capped at
///   [maxConsecutiveSameLanguage] consecutive non-series cards (exempting
///   sequenced series so episodes keep one language).
/// - Enforces a >= 20 card same-card cooldown across ALL languages when >1
///   language is enabled.
/// - Never auto-advances (UI always requires swipe).
class PresentationEngine {
  PresentationEngine({
    this.sameCardCooldown = 20,
    this.maxConsecutiveSameLanguage = 2,
    this.graduationPolicy = const GraduationPolicy.disabled(),
    Random? random,
  })  : assert(sameCardCooldown >= 15),
        assert(maxConsecutiveSameLanguage >= 1),
        _random = random ?? Random();

  final int sameCardCooldown;

  /// Maximum consecutive non-series cards allowed in the same language when
  /// another eligible language is available for the card.
  final int maxConsecutiveSameLanguage;

  /// The repeat cap. Off unless the app passes an enabled policy.
  final GraduationPolicy graduationPolicy;
  final Random _random;

  /// Series in [catalog] whose episodes carry different ages (a content
  /// export fault). The engine still plays such a series as one unit, at the
  /// ages every episode shares.
  static List<SeriesAgeMismatch> seriesAgeMismatches(
    Iterable<LearningCard> catalog,
  ) =>
      SeriesUnits(catalog).ageMismatches();

  List<PresentedCard> buildQueue({
    required KidProfile profile,
    required List<LearningCard> catalog,
    int count = 30,
    String? topicFilter,
    String? gameTypeFilter,
    DateTime? now,
    LibraryOrder libraryOrder = LibraryOrder.ageTuple,
    FamilyPlaybackSettings familyPlaybackSettings =
        const FamilyPlaybackSettings(),
    Set<String> pendingLadderRungs = const <String>{},
    bool includeTransitionCards = false,
  }) {
    final referenceNow = now ?? DateTime.now();
    final childAge = profile.ageInYears(referenceNow);
    final activeLangs = profile.activeLanguages;
    final multiLangEnabled = activeLangs.length > 1;
    final ladderGate = LadderGate(catalog, pendingRungs: pendingLadderRungs);

    // 1. Deduplicate catalog by card ID (preferring downloaded library over bundled samples)
    // and filter eligible cards.
    final dedupedById = <String, LearningCard>{};
    for (final card in catalog) {
      final existing = dedupedById[card.id];
      if (existing == null ||
          (existing.source == CardSourceBucket.bundledSample &&
              card.source == CardSourceBucket.library)) {
        dedupedById[card.id] = card;
      }
    }

    final seriesUnits = SeriesUnits(
      dedupedById.values.where((c) => c.isEligibleForFeed),
    );

    final seenIds = profile.recentlySeen.map((r) => r.cardId).toSet();
    final eligible = <LearningCard>[];
    final priorityNewFamilyCards = <LearningCard>[];

    for (final card in dedupedById.values) {
      if (!card.isEligibleForFeed) continue;
      if (!includeTransitionCards && card.isExcludedFromNormalFeed) continue;
      if (card.source == CardSourceBucket.parentStudio) {
        if (!card.isVisibleToProfile(profile.id)) continue;
        if (familyPlaybackSettings.deliveryTiming ==
            FamilyCardDeliveryTiming.manualParentStudioOnly) {
          continue;
        }
        if (familyPlaybackSettings.repeatBehavior ==
                FamilyCardRepeatBehavior.playOnceThenArchive &&
            card.playedCount >= 1) {
          continue;
        }
      } else {
        final sid = card.seriesId;
        final suits = (sid != null && sid.isNotEmpty)
            ? seriesUnits.suitsAge(sid, childAge)
            : card.suitsAge(childAge);
        if (!suits) continue;
        if (!ladderGate.isUnlocked(card, profile, childAge)) continue;
      }

      if (gameTypeFilter != null && gameTypeFilter.isNotEmpty) {
        if (!card.matchesGameType(gameTypeFilter)) continue;
      }
      if (topicFilter != null && topicFilter.isNotEmpty) {
        if (!card.matchesTopic(topicFilter)) continue;
      } else if (gameTypeFilter == null || gameTypeFilter.isEmpty) {
        if (card.source != CardSourceBucket.parentStudio &&
            !card.isEnabledForTopics(profile.enabledTopics)) {
          continue;
        }
      } else if (card.source != CardSourceBucket.parentStudio &&
          !card.isEnabledForTopics(profile.enabledTopics)) {
        continue;
      }
      if (_eligibleLanguagesForCard(card, profile).isEmpty) continue;

      if (card.source == CardSourceBucket.parentStudio &&
          card.playedCount == 0 &&
          !seenIds.contains(card.id)) {
        priorityNewFamilyCards.add(card);
      } else {
        eligible.add(card);
      }
    }

    if (eligible.isEmpty && priorityNewFamilyCards.isEmpty) return const [];

    // 2. Group into ordered series clusters (with resume point) + standalone singletons
    final seriesMap = <String, List<LearningCard>>{};
    final inProgressSeriesClusters = <List<LearningCard>>[];
    final clusters = <List<LearningCard>>[];

    for (final card in eligible) {
      if (card.seriesId != null && card.seriesId!.isNotEmpty) {
        seriesMap.putIfAbsent(card.seriesId!, () => []).add(card);
      } else {
        clusters.add([card]);
      }
    }

    for (final entry in seriesMap.entries) {
      final ordered = List<LearningCard>.from(entry.value)
        ..sort((a, b) => (a.seriesOrder ?? 0).compareTo(b.seriesOrder ?? 0));
      final lastCompleted = profile.seriesProgress[entry.key] ?? 0;
      if (lastCompleted > 0) {
        final remaining = ordered
            .where((c) => (c.seriesOrder ?? 0) > lastCompleted)
            .toList();
        if (remaining.isNotEmpty) {
          inProgressSeriesClusters.add(remaining);
          continue;
        }
      }
      clusters.add(ordered);
    }

    // 3. Seed cooldown history from profile.recentlySeen (oldest -> newest)
    final recentIds = <String>[
      for (final r in profile.recentlySeen.reversed) r.cardId,
    ];

    final totalEligibleCount = eligible.length + priorityNewFamilyCards.length;
    final effectiveCooldown = multiLangEnabled
        ? sameCardCooldown
        : min(sameCardCooldown, max(1, totalEligibleCount - 1));

    // Fixed age order: when each cluster was last seen (0 = never), and the
    // key that settles everything else.
    final seenTurn = Map<String, int>.from(profile.librarySeenOrder);
    var turn = 0;
    for (final t in seenTurn.values) {
      if (t > turn) turn = t;
    }
    int lastSeenTurn(List<LearningCard> cluster) {
      var latest = 0;
      for (final c in cluster) {
        final t = seenTurn[c.id] ?? 0;
        if (t > latest) latest = t;
      }
      return latest;
    }

    List<int> clusterAges(List<LearningCard> cluster) {
      final sid = cluster.first.seriesId;
      return (sid != null && sid.isNotEmpty)
          ? seriesUnits.agesOf(sid)
          : cluster.first.ages;
    }

    String clusterId(List<LearningCard> cluster) {
      final sid = cluster.first.seriesId;
      return (sid != null && sid.isNotEmpty) ? sid : cluster.first.id;
    }

    bool isGraduated(List<LearningCard> cluster) =>
        graduationPolicy.isGraduated(cluster.last, profile, childAge);

    int byAgeOrder(List<LearningCard> a, List<LearningCard> b) {
      final byTurn = lastSeenTurn(a).compareTo(lastSeenTurn(b));
      if (byTurn != 0) return byTurn;
      return AgeTupleOrder.compare(
        clusterAges(a),
        clusterId(a),
        clusterAges(b),
        clusterId(b),
      );
    }

    /// Clusters under their repeat cap, or all of [pool] when every one is
    /// capped (a capped card is better than an empty feed).
    List<List<LearningCard>> preferUncapped(List<List<LearningCard>> pool) {
      if (!graduationPolicy.enabled) return pool;
      final open = pool.where((c) => !isGraduated(c)).toList();
      return open.isEmpty ? pool : open;
    }

    final result = <PresentedCard>[];
    String? lastEmittedCardId = recentIds.isNotEmpty ? recentIds.last : null;

    // Seed trailing language streak from profile.recentlySeen (newest -> oldest)
    // so paginated queue appends also respect the max consecutive language cap.
    String? streakLang;
    var streakCount = 0;
    if (multiLangEnabled && profile.recentlySeen.isNotEmpty) {
      streakLang = profile.recentlySeen.first.languageCode;
      for (final r in profile.recentlySeen) {
        if (r.languageCode == streakLang) {
          streakCount++;
          if (streakCount >= maxConsecutiveSameLanguage) break;
        } else {
          break;
        }
      }
    }

    void recordEmittedLanguage(String lang) {
      if (lang == streakLang) {
        streakCount++;
      } else {
        streakLang = lang;
        streakCount = 1;
      }
    }

    // Sort priority new family cards newest-first
    priorityNewFamilyCards.sort((a, b) {
      final at = a.receivedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      final bt = b.receivedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      return bt.compareTo(at);
    });

    // Delivery mode: "Play all new family cards together as a batch"
    var pendingFamilyIdx = 0;
    if (familyPlaybackSettings.deliveryTiming ==
            FamilyCardDeliveryTiming.newFamilyBatch &&
        priorityNewFamilyCards.isNotEmpty) {
      for (final card in priorityNewFamilyCards) {
        if (result.length >= count) break;
        final lang = _pickLanguage(
          card,
          profile,
          streakLang: streakLang,
          streakCount: streakCount,
        );
        result.add(PresentedCard(card: card, languageCode: lang));
        recentIds.add(card.id);
        recordEmittedLanguage(lang);
        lastEmittedCardId = card.id;
        pendingFamilyIdx++;
      }
    }

    // Resume any in-progress series right where the child left off.
    final pendingResume = List<List<LearningCard>>.from(inProgressSeriesClusters);
    var librarySinceFamily = 0;

    while (result.length < count) {
      // Delivery mode: "Play on the same day received (interspersed among library cards)"
      if (familyPlaybackSettings.deliveryTiming ==
              FamilyCardDeliveryTiming.sameDayInterspersed &&
          pendingFamilyIdx < priorityNewFamilyCards.length &&
          (clusters.isEmpty && pendingResume.isEmpty ||
              librarySinceFamily >= 2 ||
              result.isEmpty)) {
        final familyCard = priorityNewFamilyCards[pendingFamilyIdx++];
        final lang = _pickLanguage(
          familyCard,
          profile,
          streakLang: streakLang,
          streakCount: streakCount,
        );
        result.add(PresentedCard(card: familyCard, languageCode: lang));
        recentIds.add(familyCard.id);
        recordEmittedLanguage(lang);
        lastEmittedCardId = familyCard.id;
        librarySinceFamily = 0;
        continue;
      }

      if (clusters.isEmpty && pendingResume.isEmpty) {
        if (pendingFamilyIdx < priorityNewFamilyCards.length) {
          final familyCard = priorityNewFamilyCards[pendingFamilyIdx++];
          final lang = _pickLanguage(
            familyCard,
            profile,
            streakLang: streakLang,
            streakCount: streakCount,
          );
          result.add(PresentedCard(card: familyCard, languageCode: lang));
          recentIds.add(familyCard.id);
          recordEmittedLanguage(lang);
          lastEmittedCardId = familyCard.id;
          continue;
        }
        break;
      }

      final List<LearningCard> chosenCluster;
      if (pendingResume.isNotEmpty) {
        chosenCluster = pendingResume.removeAt(0);
        // Also keep full cluster available for later cooldown cycles.
        final sid = chosenCluster.first.seriesId;
        if (sid != null && seriesMap.containsKey(sid)) {
          final fullOrdered = List<LearningCard>.from(seriesMap[sid]!)
            ..sort((a, b) => (a.seriesOrder ?? 0).compareTo(b.seriesOrder ?? 0));
          clusters.add(fullOrdered);
        }
      } else {
        final windowStart = recentIds.length > effectiveCooldown
            ? recentIds.length - effectiveCooldown
            : 0;
        final cooldownWindow = recentIds.sublist(windowStart).toSet();

        // Clusters whose cards are completely outside the cooldown window
        final readyClusters = clusters.where((cluster) {
          return cluster.every((c) => !cooldownWindow.contains(c.id));
        }).toList();

        if (readyClusters.isNotEmpty) {
          final pool = preferUncapped(readyClusters);
          switch (libraryOrder) {
            case LibraryOrder.ageTuple:
              chosenCluster = pool.reduce(
                (best, c) => byAgeOrder(c, best) < 0 ? c : best,
              );
            case LibraryOrder.shuffled:
              chosenCluster = pool.length > 1
                  ? pool[_random.nextInt(pool.length)]
                  : pool.first;
            case LibraryOrder.catalog:
              chosenCluster = pool.first;
          }
        } else {
          // Catalog is smaller than cooldown window: pick the least-recently-seen
          // cluster (avoiding immediate back-to-back repeat whenever possible).
          var candidates = clusters.length > 1
              ? clusters.where((c) => c.first.id != lastEmittedCardId).toList()
              : List<List<LearningCard>>.from(clusters);
          if (candidates.isEmpty) {
            candidates = List<List<LearningCard>>.from(clusters);
          }
          candidates.sort((a, b) {
            final aIdx = _mostRecentIndex(recentIds, a);
            final bIdx = _mostRecentIndex(recentIds, b);
            if (aIdx != bIdx) return aIdx.compareTo(bIdx);
            return libraryOrder == LibraryOrder.ageTuple ? byAgeOrder(a, b) : 0;
          });
          chosenCluster = candidates.first;
        }
      }

      // Sequenced series stay in one common language (exempt from breaking
      // mid-series under the consecutive language cap).
      final clusterLang = _pickLanguageForCluster(
        chosenCluster,
        profile,
        streakLang: streakLang,
        streakCount: streakCount,
      );
      for (final card in chosenCluster) {
        if (result.length >= count) break;
        final lang = (clusterLang != null &&
                _eligibleLanguagesForCard(card, profile).contains(clusterLang))
            ? clusterLang
            : _pickLanguage(
                card,
                profile,
                streakLang: streakLang,
                streakCount: streakCount,
              );
        result.add(PresentedCard(card: card, languageCode: lang));
        recentIds.add(card.id);
        seenTurn[card.id] = ++turn;
        recordEmittedLanguage(lang);
        lastEmittedCardId = card.id;
        librarySinceFamily++;
      }
    }

    return result;
  }

  int _mostRecentIndex(List<String> history, List<LearningCard> cluster) {
    var maxIdx = -1;
    for (final c in cluster) {
      final idx = history.lastIndexOf(c.id);
      if (idx > maxIdx) maxIdx = idx;
    }
    return maxIdx;
  }

  List<String> _eligibleLanguagesForCard(LearningCard card, KidProfile profile) {
    final weighted = <String>[];
    for (final lang in card.languages) {
      if (profile.isCardHidden(card.id, lang)) continue;
      if ((profile.languageWeights[lang] ?? 0) > 0) {
        weighted.add(lang);
      }
    }
    return weighted;
  }

  String? _pickLanguageForCluster(
    List<LearningCard> cluster,
    KidProfile profile, {
    required String? streakLang,
    required int streakCount,
  }) {
    if (cluster.length <= 1) return null;
    Set<String>? common;
    for (final card in cluster) {
      final langs = _eligibleLanguagesForCard(card, profile).toSet();
      common = common == null ? langs : common.intersection(langs);
      if (common.isEmpty) return null;
    }
    if (common == null || common.isEmpty) return null;
    return _pickLanguageWithCap(
      common.toList(),
      profile,
      streakLang: streakLang,
      streakCount: streakCount,
    );
  }

  String _pickLanguage(
    LearningCard card,
    KidProfile profile, {
    required String? streakLang,
    required int streakCount,
  }) {
    final eligibleLangs = _eligibleLanguagesForCard(card, profile);
    return _pickLanguageWithCap(
      eligibleLangs,
      profile,
      streakLang: streakLang,
      streakCount: streakCount,
    );
  }

  String _pickLanguageWithCap(
    List<String> eligibleLangs,
    KidProfile profile, {
    required String? streakLang,
    required int streakCount,
  }) {
    if (eligibleLangs.length <= 1) return eligibleLangs.first;
    if (streakLang != null && streakCount >= maxConsecutiveSameLanguage) {
      final uncapped = eligibleLangs.where((l) => l != streakLang).toList();
      if (uncapped.isNotEmpty) {
        return _pickLanguageFromList(uncapped, profile);
      }
    }
    return _pickLanguageFromList(eligibleLangs, profile);
  }

  String _pickLanguageFromList(
    List<String> eligibleLangs,
    KidProfile profile,
  ) {
    if (eligibleLangs.length == 1) return eligibleLangs.first;

    var totalWeight = 0.0;
    for (final lang in eligibleLangs) {
      totalWeight += (profile.languageWeights[lang] ?? 0);
    }
    if (totalWeight <= 0) return eligibleLangs.first;

    var roll = _random.nextDouble() * totalWeight;
    for (final lang in eligibleLangs) {
      roll -= (profile.languageWeights[lang] ?? 0);
      if (roll <= 0) return lang;
    }
    return eligibleLangs.last;
  }
}
