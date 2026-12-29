import 'dart:math';

import '../models/learning_card.dart';
import '../models/transition_timer_models.dart';

enum TransitionPhase {
  inactive,
  budgeting,
  windDown,
  cutoff,
}

enum NextSwipeAction {
  normalCard,
  windDownCard,
  goodbyeCard,
  cutoffScreen,
}

class TransitionTargetStatus {
  const TransitionTargetStatus({
    required this.phase,
    this.category,
    this.targetAt,
    this.remainingSec,
    this.windDownWindowSec = TransitionTimerConfig.defaultWindDownWindowSec,
    this.isQuietUntilMorning = false,
    this.quietUntilTime,
    this.occurrenceKey,
    this.isOneOff = false,
    this.scheduleLabel,
  });

  static const TransitionTargetStatus inactive =
      TransitionTargetStatus(phase: TransitionPhase.inactive);

  final TransitionPhase phase;
  final TransitionCategory? category;
  final DateTime? targetAt;
  final int? remainingSec;
  final int windDownWindowSec;
  final bool isQuietUntilMorning;
  final DailyClockTime? quietUntilTime;
  final String? occurrenceKey;
  final bool isOneOff;
  final String? scheduleLabel;

  /// Remaining seconds available for normal learning cards before the reserved
  /// wind-down window starts.
  int get normalBudgetSec {
    if (phase != TransitionPhase.budgeting) return 0;
    return max(0, (remainingSec ?? 0) - windDownWindowSec);
  }

  /// Adaptive wind-down card count before the goodbye card:
  /// - `>= 90s`: 2 wind-down + 1 goodbye
  /// - `30..89s`: 1 wind-down + 1 goodbye
  /// - `< 30s`: 0 wind-down + 1 goodbye (straight to goodbye)
  /// - `<= 0s` / inactive: 0
  int get targetWindDownCount {
    final rem = remainingSec;
    if (rem == null || rem <= 0) return 0;
    if (rem < 30) return 0;
    if (rem < 90) return 1;
    return 2;
  }

  bool get isCutoff => phase == TransitionPhase.cutoff;
  bool get isActive => phase != TransitionPhase.inactive;
}

class TransitionSwipeDecision {
  const TransitionSwipeDecision({
    required this.action,
    this.card,
    this.category,
    this.windDownStepIndex = 1,
  });

  final NextSwipeAction action;

  /// Null for [NextSwipeAction.windDownCard] / [NextSwipeAction.goodbyeCard]
  /// when no matching `-v2` HTML5 transition card is installed, signaling the
  /// player to render the built-in calm transition card fallback.
  final LearningCard? card;
  final TransitionCategory? category;
  final int windDownStepIndex;
}

/// Pure clock-time budgeting and adaptive wind-down engine.
/// Zero network calls, zero platform dependencies, fully deterministic given `now`.
class TransitionTimerEngine {
  static String _dateKey(DateTime dt) =>
      '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

  /// Evaluates the highest-priority active transition status at [now].
  static TransitionTargetStatus evaluate(
    TransitionTimerConfig config, {
    required DateTime now,
    String? profileId,
  }) {
    final localNow = now.toLocal();
    final windDownWindowSec = config.windDownWindowSec;

    TransitionTargetStatus? activeCutoff;
    TransitionTargetStatus? earliestUpcoming;

    void considerCutoff(TransitionTargetStatus candidate) {
      if (activeCutoff == null) {
        activeCutoff = candidate;
        return;
      }
      // Prefer quiet-until-morning windows over ordinary cutoffs.
      if (candidate.isQuietUntilMorning && !activeCutoff!.isQuietUntilMorning) {
        activeCutoff = candidate;
        return;
      }
      if (!candidate.isQuietUntilMorning && activeCutoff!.isQuietUntilMorning) {
        return;
      }
      // Otherwise resolve overlapping cutoffs by sooner clock time,
      // tie-breaking by one-off then occurrence key for determinism.
      final candTarget = candidate.targetAt;
      final bestTarget = activeCutoff!.targetAt;
      if (candTarget != null && bestTarget != null) {
        if (candTarget.isBefore(bestTarget)) {
          activeCutoff = candidate;
          return;
        }
        if (candTarget.isAfter(bestTarget)) {
          return;
        }
      }
      if (candidate.isOneOff && !activeCutoff!.isOneOff) {
        activeCutoff = candidate;
      } else if (candidate.isOneOff == activeCutoff!.isOneOff) {
        final candKey = candidate.occurrenceKey ?? '';
        final bestKey = activeCutoff!.occurrenceKey ?? '';
        if (candKey.compareTo(bestKey) < 0) {
          activeCutoff = candidate;
        }
      }
    }

    void considerUpcoming(TransitionTargetStatus candidate) {
      if (earliestUpcoming == null) {
        earliestUpcoming = candidate;
        return;
      }
      final candTarget = candidate.targetAt;
      final bestTarget = earliestUpcoming!.targetAt;
      if (candTarget != null && bestTarget != null) {
        if (candTarget.isBefore(bestTarget)) {
          earliestUpcoming = candidate;
        } else if (candTarget.isAtSameMomentAs(bestTarget)) {
          final candKey = candidate.occurrenceKey ?? '';
          final bestKey = earliestUpcoming!.occurrenceKey ?? '';
          if (candKey.compareTo(bestKey) < 0) {
            earliestUpcoming = candidate;
          }
        }
      } else if (candTarget != null && bestTarget == null) {
        earliestUpcoming = candidate;
      }
    }

    // 1. Check active bedtime Quiet-until-morning windows first.
    for (final schedule in config.recurringSchedules) {
      if (!schedule.enabled || !schedule.appliesToProfile(profileId)) continue;
      if (schedule.category != TransitionCategory.bedtime ||
          !schedule.quietUntilMorningEnabled) {
        continue;
      }

      final startMin = schedule.targetTime.minutesSinceMidnight;
      final endMin = schedule.quietUntilTime.minutesSinceMidnight;
      final nowMin = localNow.hour * 60 + localNow.minute;
      final crossesMidnight = endMin <= startMin;

      DateTime? windowStartDate;
      if (crossesMidnight) {
        if (nowMin >= startMin) {
          windowStartDate =
              DateTime(localNow.year, localNow.month, localNow.day);
        } else if (nowMin < endMin) {
          final yesterday = localNow.subtract(const Duration(days: 1));
          windowStartDate =
              DateTime(yesterday.year, yesterday.month, yesterday.day);
        }
      } else {
        if (nowMin >= startMin && nowMin < endMin) {
          windowStartDate =
              DateTime(localNow.year, localNow.month, localNow.day);
        }
      }

      if (windowStartDate != null && schedule.appliesToDate(windowStartDate)) {
        final key = 'quiet:${schedule.id}:${_dateKey(windowStartDate)}';
        if (!config.isOccurrenceUnlocked(key)) {
          final targetAt = schedule.targetTime.onDate(windowStartDate);
          considerCutoff(
            TransitionTargetStatus(
              phase: TransitionPhase.cutoff,
              category: schedule.category,
              targetAt: targetAt,
              remainingSec: 0,
              windDownWindowSec: windDownWindowSec,
              isQuietUntilMorning: true,
              quietUntilTime: schedule.quietUntilTime,
              occurrenceKey: key,
              isOneOff: false,
              scheduleLabel: schedule.label.isNotEmpty
                  ? schedule.label
                  : null,
            ),
          );
        }
      }
    }

    // 2. Check active one-off hand-back timers (overlapping timers resolved by
    // sooner clock time).
    for (final oneOff in config.allOneOffTimers) {
      if (!oneOff.active || !oneOff.appliesToProfile(profileId)) continue;
      final targetLocal = oneOff.targetAt.toLocal();
      final key = 'oneoff:${oneOff.id}';
      if (!localNow.isBefore(targetLocal)) {
        considerCutoff(
          TransitionTargetStatus(
            phase: TransitionPhase.cutoff,
            category: oneOff.category,
            targetAt: targetLocal,
            remainingSec: 0,
            windDownWindowSec: windDownWindowSec,
            occurrenceKey: key,
            isOneOff: true,
          ),
        );
      } else {
        final remSec = targetLocal.difference(localNow).inSeconds;
        final safeRem = max(1, remSec);
        considerUpcoming(
          TransitionTargetStatus(
            phase: safeRem <= windDownWindowSec
                ? TransitionPhase.windDown
                : TransitionPhase.budgeting,
            category: oneOff.category,
            targetAt: targetLocal,
            remainingSec: safeRem,
            windDownWindowSec: windDownWindowSec,
            occurrenceKey: key,
            isOneOff: true,
          ),
        );
      }
    }

    // 3. Check recurring daily schedules (upcoming & recent-past cutoff).
    for (final schedule in config.recurringSchedules) {
      if (!schedule.enabled || !schedule.appliesToProfile(profileId)) continue;

      final todayDate = DateTime(localNow.year, localNow.month, localNow.day);
      final todayTarget = schedule.targetTime.onDate(todayDate);
      final todayKey = schedule.category == TransitionCategory.bedtime &&
              schedule.quietUntilMorningEnabled
          ? 'quiet:${schedule.id}:${_dateKey(todayDate)}'
          : 'rec:${schedule.id}:${_dateKey(todayDate)}';

      // Recent-past cutoff for non-quiet schedules (holds on calm end screen
      // for up to 15 minutes after target time until unlocked via Parent Gate).
      if (!(schedule.category == TransitionCategory.bedtime &&
              schedule.quietUntilMorningEnabled) &&
          schedule.appliesToDate(todayDate) &&
          !localNow.isBefore(todayTarget) &&
          localNow.difference(todayTarget) <= const Duration(minutes: 15) &&
          !config.isOccurrenceUnlocked(todayKey)) {
        considerCutoff(
          TransitionTargetStatus(
            phase: TransitionPhase.cutoff,
            category: schedule.category,
            targetAt: todayTarget,
            remainingSec: 0,
            windDownWindowSec: windDownWindowSec,
            occurrenceKey: todayKey,
            isOneOff: false,
            scheduleLabel: schedule.label.isNotEmpty ? schedule.label : null,
          ),
        );
        continue;
      }

      // Find next matching occurrence (up to 8 days ahead for weekday schedules).
      for (var dayOffset = 0; dayOffset < 8; dayOffset++) {
        final d = todayDate.add(Duration(days: dayOffset));
        if (!schedule.appliesToDate(d)) continue;
        final occTarget = schedule.targetTime.onDate(d);
        if (!occTarget.isAfter(localNow)) continue;

        final occKey = schedule.category == TransitionCategory.bedtime &&
                schedule.quietUntilMorningEnabled
            ? 'quiet:${schedule.id}:${_dateKey(d)}'
            : 'rec:${schedule.id}:${_dateKey(d)}';
        if (config.isOccurrenceUnlocked(occKey)) continue;

        final remSec = max(1, occTarget.difference(localNow).inSeconds);
        considerUpcoming(
          TransitionTargetStatus(
            phase: remSec <= windDownWindowSec
                ? TransitionPhase.windDown
                : TransitionPhase.budgeting,
            category: schedule.category,
            targetAt: occTarget,
            remainingSec: remSec,
            windDownWindowSec: windDownWindowSec,
            quietUntilTime: schedule.category == TransitionCategory.bedtime &&
                    schedule.quietUntilMorningEnabled
                ? schedule.quietUntilTime
                : null,
            occurrenceKey: occKey,
            isOneOff: false,
            scheduleLabel: schedule.label.isNotEmpty ? schedule.label : null,
          ),
        );
        break;
      }
    }

    if (activeCutoff != null) return activeCutoff!;
    if (earliestUpcoming != null) return earliestUpcoming!;
    return TransitionTargetStatus.inactive;
  }

  /// Unlocks the currently active cutoff or quiet-until-morning window after a
  /// grown-up passes the Parent Gate.
  static TransitionTimerConfig unlockViaParentGate(
    TransitionTimerConfig config, {
    required DateTime now,
    String? profileId,
  }) {
    final status = evaluate(config, now: now, profileId: profileId);
    final utcNow = now.toUtc();
    if (status.isOneOff &&
        status.occurrenceKey != null &&
        status.occurrenceKey!.startsWith('oneoff:')) {
      final timerId = status.occurrenceKey!.substring('oneoff:'.length);
      return config.removeOneOffTimer(timerId, updatedAt: utcNow);
    }
    if (status.occurrenceKey != null && status.occurrenceKey!.isNotEmpty) {
      return config.withUnlockedOccurrence(
        status.occurrenceKey!,
        updatedAt: utcNow,
      );
    }
    return config.copyWith(updatedAt: utcNow);
  }

  /// Filters normal (non-transition) cards whose estimated duration fits
  /// strictly inside [normalBudgetSec].
  static List<LearningCard> filterNormalCardsForBudget(
    List<LearningCard> candidates, {
    required int normalBudgetSec,
  }) {
    if (normalBudgetSec <= 0) return const [];
    return [
      for (final card in candidates)
        if (!card.isExcludedFromNormalFeed &&
            card.estimatedDurationSec <= normalBudgetSec)
          card,
    ];
  }

  /// Selects the next card or end screen on swipe based on live remaining
  /// clock time and how many wind-down/goodbye cards have already been shown.
  static TransitionSwipeDecision decideNextOnSwipe({
    required TransitionTargetStatus status,
    required List<LearningCard> upcomingNormalCandidates,
    required List<LearningCard> catalog,
    required int windDownShownCount,
    required bool goodbyeShown,
    Set<String> usedTransitionCardIds = const <String>{},
    List<String> activeLanguages = const <String>['en'],
  }) {
    if (status.phase == TransitionPhase.inactive) {
      return TransitionSwipeDecision(
        action: NextSwipeAction.normalCard,
        card: upcomingNormalCandidates.isNotEmpty
            ? upcomingNormalCandidates.first
            : null,
      );
    }

    final category = status.category ?? TransitionCategory.generalBreak;
    if (status.phase == TransitionPhase.cutoff ||
        goodbyeShown ||
        (status.remainingSec ?? 0) <= 0) {
      return TransitionSwipeDecision(
        action: NextSwipeAction.cutoffScreen,
        category: category,
      );
    }

    if (status.phase == TransitionPhase.budgeting) {
      final fitting = filterNormalCardsForBudget(
        upcomingNormalCandidates,
        normalBudgetSec: status.normalBudgetSec,
      );
      if (fitting.isNotEmpty) {
        return TransitionSwipeDecision(
          action: NextSwipeAction.normalCard,
          card: fitting.first,
          category: category,
        );
      }
      // No normal card fits before the reserved wind-down window -> transition
      // smoothly into adaptive wind-down instead of overshooting target time.
    }

    final targetWindDowns = status.targetWindDownCount;
    if (windDownShownCount < targetWindDowns) {
      final windDownCard = pickTransitionCard(
        catalog: catalog,
        role: TransitionCardRole.windDown,
        category: category,
        usedCardIds: usedTransitionCardIds,
        activeLanguages: activeLanguages,
      );
      return TransitionSwipeDecision(
        action: NextSwipeAction.windDownCard,
        card: windDownCard,
        category: category,
        windDownStepIndex: windDownShownCount + 1,
      );
    }

    final goodbyeCard = pickTransitionCard(
      catalog: catalog,
      role: TransitionCardRole.goodbye,
      category: category,
      usedCardIds: usedTransitionCardIds,
      activeLanguages: activeLanguages,
    );
    return TransitionSwipeDecision(
      action: NextSwipeAction.goodbyeCard,
      card: goodbyeCard,
      category: category,
    );
  }

  /// Picks the best eligible `-v2` transition card matching [role] and
  /// [category], falling back to `generalBreak`/unscoped transition cards.
  static LearningCard? pickTransitionCard({
    required List<LearningCard> catalog,
    required TransitionCardRole role,
    required TransitionCategory category,
    Set<String> usedCardIds = const <String>{},
    List<String> activeLanguages = const <String>['en'],
  }) {
    final matching = catalog.where((c) {
      if (!c.isEligibleForFeed || c.transitionRole != role) return false;
      if (activeLanguages.isNotEmpty &&
          !c.languages.any(activeLanguages.contains)) {
        return false;
      }
      return true;
    }).toList();
    if (matching.isEmpty) return null;

    int score(LearningCard c) {
      var s = 0;
      if (!usedCardIds.contains(c.id)) s += 100;
      if (c.matchesTransitionCategory(category)) {
        s += 20;
      } else if (c.matchesAnyTransitionCategory) {
        s += 10;
      }
      return s;
    }

    matching.sort((a, b) {
      final byScore = score(b).compareTo(score(a));
      if (byScore != 0) return byScore;
      return a.id.compareTo(b.id);
    });
    return matching.first;
  }
}
