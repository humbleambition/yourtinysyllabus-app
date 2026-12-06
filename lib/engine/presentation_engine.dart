import 'dart:math';

import '../models/kid_profile.dart';
import '../models/learning_card.dart';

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
/// - Serves ONLY `reviewed` library cards (plus `parentStudio` cards).
/// - Matches active child's computed age from [KidProfile.birthday].
/// - Respects active topic toggles and hidden cards / hidden languages.
/// - Preserves ordered `series` clusters consecutively by `seriesOrder`.
/// - Picks ONE language per card using parent language sliders.
/// - Enforces a 15–20 card same-card cooldown across ALL languages when >1
///   language is enabled.
/// - Never auto-advances (UI always requires swipe).
class PresentationEngine {
  PresentationEngine({
    this.sameCardCooldown = 18,
    Random? random,
  })  : assert(sameCardCooldown >= 15 && sameCardCooldown <= 20),
        _random = random ?? Random();

  final int sameCardCooldown;
  final Random _random;

  List<PresentedCard> buildQueue({
    required KidProfile profile,
    required List<LearningCard> catalog,
    int count = 30,
    String? topicFilter,
    DateTime? now,
    bool shuffleClusters = true,
  }) {
    final childAge = profile.ageInYears(now);
    final activeLangs = profile.activeLanguages;
    final multiLangEnabled = activeLangs.length > 1;

    // 1. Filter eligible cards
    final eligible = <LearningCard>[];
    for (final card in catalog) {
      if (!card.isEligibleForFeed) continue;
      if (card.source == CardSourceBucket.parentStudio) {
        if (!card.isVisibleToProfile(profile.id)) continue;
      } else {
        if (childAge < card.minAge || childAge > card.maxAge) continue;
      }
      if (topicFilter != null && topicFilter.isNotEmpty) {
        if (card.topic != topicFilter) continue;
      } else if (card.source != CardSourceBucket.parentStudio &&
          !profile.enabledTopics.contains(card.topic)) {
        continue;
      }
      if (_eligibleLanguagesForCard(card, profile).isEmpty) continue;
      eligible.add(card);
    }

    if (eligible.isEmpty) return const [];

    // 2. Group into ordered series clusters + standalone singletons
    final seriesMap = <String, List<LearningCard>>{};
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
      clusters.add(ordered);
    }

    // 3. Seed cooldown history from profile.recentlySeen (oldest -> newest)
    final recentIds = <String>[
      for (final r in profile.recentlySeen.reversed) r.cardId,
    ];

    final effectiveCooldown = multiLangEnabled
        ? sameCardCooldown
        : min(sameCardCooldown, max(1, eligible.length - 1));

    final result = <PresentedCard>[];
    String? lastEmittedCardId = recentIds.isNotEmpty ? recentIds.last : null;

    while (result.length < count) {
      final windowStart =
          recentIds.length > effectiveCooldown ? recentIds.length - effectiveCooldown : 0;
      final cooldownWindow = recentIds.sublist(windowStart).toSet();

      // Clusters whose cards are completely outside the cooldown window
      final readyClusters = clusters.where((cluster) {
        return cluster.every((c) => !cooldownWindow.contains(c.id));
      }).toList();

      List<LearningCard> chosenCluster;
      if (readyClusters.isNotEmpty) {
        if (shuffleClusters && readyClusters.length > 1) {
          chosenCluster = readyClusters[_random.nextInt(readyClusters.length)];
        } else {
          chosenCluster = readyClusters.first;
        }
      } else {
        // Catalog is smaller than cooldown window: pick the least-recently-seen
        // cluster (avoiding immediate back-to-back repeat whenever possible).
        final candidates = clusters.length > 1
            ? clusters.where((c) => c.first.id != lastEmittedCardId).toList()
            : clusters;
        candidates.sort((a, b) {
          final aIdx = _mostRecentIndex(recentIds, a);
          final bIdx = _mostRecentIndex(recentIds, b);
          return aIdx.compareTo(bIdx);
        });
        chosenCluster = candidates.first;
      }

      for (final card in chosenCluster) {
        if (result.length >= count) break;
        final lang = _pickLanguage(card, profile);
        result.add(PresentedCard(card: card, languageCode: lang));
        recentIds.add(card.id);
        lastEmittedCardId = card.id;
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

  String _pickLanguage(LearningCard card, KidProfile profile) {
    final eligibleLangs = _eligibleLanguagesForCard(card, profile);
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
