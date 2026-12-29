/// Pure, zero-network data models for the clock-time Transition Timer and
/// upcoming `-v2` transition-card metadata (`transition`, `role`,
/// `estimated_duration_sec`).
enum TransitionCategory {
  bedtime('bedtime'),
  mealtime('mealtime'),
  timeToGo('time_to_go'),
  homework('homework'),
  generalBreak('general_break');

  const TransitionCategory(this.wireName);
  final String wireName;

  /// Parses wire strings flexibly across current and upcoming `-v2` schemas.
  /// Returns null when [raw] is absent or unrecognized.
  static TransitionCategory? parse(Object? raw) {
    if (raw == null) return null;
    final clean = raw.toString().trim().toLowerCase();
    if (clean.isEmpty) return null;
    return switch (clean) {
      'bedtime' || 'naptime' || 'sleep' || 'goodnight' || 'bed' || 'nap' =>
        TransitionCategory.bedtime,
      'mealtime' || 'meal' || 'dinner' || 'lunch' || 'breakfast' || 'eat' =>
        TransitionCategory.mealtime,
      'time_to_go' || 'timetogo' || 'leave' || 'go' || 'departure' =>
        TransitionCategory.timeToGo,
      'homework' || 'focus' || 'study' || 'homework_focus' =>
        TransitionCategory.homework,
      'general_break' ||
      'generalbreak' ||
      'break' ||
      'handback' ||
      'hand_back' ||
      'all' ||
      'any' ||
      'general' =>
        TransitionCategory.generalBreak,
      _ => null,
    };
  }
}

enum TransitionCardRole {
  windDown('wind_down'),
  goodbye('goodbye');

  const TransitionCardRole(this.wireName);
  final String wireName;

  static TransitionCardRole? parse(Object? raw) {
    if (raw == null) return null;
    final clean = raw.toString().trim().toLowerCase();
    if (clean.isEmpty) return null;
    return switch (clean) {
      'wind_down' || 'winddown' || 'wind-down' => TransitionCardRole.windDown,
      'goodbye' || 'good_bye' || 'farewell' => TransitionCardRole.goodbye,
      _ => null,
    };
  }
}

/// Clean adapter/parser boundary for optional `-v2` transition-card metadata.
///
/// Accepts flat fields:
/// - `transition_modes` / `transitionModes`: list of category strings
/// - `transition`: category string (e.g. `"bedtime"`, `"mealtime"`)
/// - `role` / `transition_role` / `transitionRole`: `"wind_down"` | `"goodbye"`
/// - `exclude_from_normal_feed` / `excludeFromNormalFeed`: bool
/// - `estimated_duration_sec` / `estimatedDurationSec` / `estimated_seconds` /
///   `estimatedSeconds`
///
/// Also accepts a nested `transition` object:
/// `{ "type"|"category"|"kind": ..., "role": ..., "estimated_duration_sec": ... }`.
class TransitionCardMetadata {
  const TransitionCardMetadata({
    this.transition,
    this.transitionModes = const [],
    this.role,
    this.estimatedDurationSec,
    this.excludeFromNormalFeed = false,
  });

  final TransitionCategory? transition;
  final List<TransitionCategory> transitionModes;
  final TransitionCardRole? role;
  final int? estimatedDurationSec;
  final bool excludeFromNormalFeed;

  bool get isTransitionCard => role != null || transitionModes.isNotEmpty;

  static int? parsePositiveDurationSec(Object? raw) {
    if (raw == null) return null;
    final num? parsed;
    if (raw is num) {
      parsed = raw;
    } else if (raw is String) {
      parsed = num.tryParse(raw.trim());
    } else {
      return null;
    }
    if (parsed == null || !parsed.isFinite) return null;
    final rounded = parsed.round();
    return rounded > 0 ? rounded : null;
  }

  static List<TransitionCategory> parseModes(Object? raw) {
    if (raw is! List) return const [];
    final out = <TransitionCategory>[];
    for (final entry in raw) {
      final parsed = TransitionCategory.parse(entry);
      if (parsed != null && !out.contains(parsed)) {
        out.add(parsed);
      }
    }
    return out;
  }

  static TransitionCardMetadata parseFromJson(Map<String, dynamic> json) {
    final rawTransition = json['transition'];
    TransitionCategory? transition;
    TransitionCardRole? role;
    int? durationSec;
    var modes = parseModes(json['transition_modes'] ?? json['transitionModes']);

    if (rawTransition is Map) {
      transition = TransitionCategory.parse(
        rawTransition['category'] ??
            rawTransition['type'] ??
            rawTransition['kind'],
      );
      if (modes.isEmpty) {
        modes = parseModes(
          rawTransition['transition_modes'] ?? rawTransition['transitionModes'],
        );
      }
      role = TransitionCardRole.parse(
        rawTransition['role'] ??
            rawTransition['transition_role'] ??
            rawTransition['transitionRole'],
      );
      durationSec = parsePositiveDurationSec(
        rawTransition['estimated_duration_sec'] ??
            rawTransition['estimatedDurationSec'] ??
            rawTransition['estimated_seconds'] ??
            rawTransition['estimatedSeconds'],
      );
    } else {
      transition = TransitionCategory.parse(
        rawTransition ?? json['transitionCategory'] ?? json['transition_category'],
      );
    }

    role ??= TransitionCardRole.parse(
      json['role'] ?? json['transition_role'] ?? json['transitionRole'],
    );

    if (transition == null && modes.isNotEmpty) {
      transition = modes.first;
    } else if (modes.isEmpty && transition != null) {
      modes = [transition];
    }

    final rawExclude =
        json['exclude_from_normal_feed'] ?? json['excludeFromNormalFeed'];
    final excludeFromNormalFeed =
        rawExclude == true || role != null || modes.isNotEmpty;

    durationSec ??= parsePositiveDurationSec(
      json['estimated_duration_sec'] ??
          json['estimatedDurationSec'] ??
          json['estimated_seconds'] ??
          json['estimatedSeconds'],
    );

    return TransitionCardMetadata(
      transition: transition,
      transitionModes: modes,
      role: role,
      estimatedDurationSec: durationSec,
      excludeFromNormalFeed: excludeFromNormalFeed,
    );
  }
}

/// Wall-clock time of day (hour 0–23, minute 0–59) independent of timezone.
class DailyClockTime {
  const DailyClockTime({
    required this.hour,
    required this.minute,
  });

  final int hour;
  final int minute;

  int get minutesSinceMidnight => hour * 60 + minute;

  DateTime onDate(DateTime date) =>
      DateTime(date.year, date.month, date.day, hour, minute);

  String format24h() =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

  String format12h() {
    final period = hour >= 12 ? 'PM' : 'AM';
    final displayHour = hour % 12 == 0 ? 12 : hour % 12;
    return '$displayHour:${minute.toString().padLeft(2, '0')} $period';
  }

  Map<String, dynamic> toJson() => {
        'hour': hour,
        'minute': minute,
      };

  static DailyClockTime? tryFromJson(Object? raw) {
    if (raw is Map) {
      final h = raw['hour'];
      final m = raw['minute'];
      if (h is num && m is num && h.isFinite && m.isFinite) {
        return DailyClockTime(
          hour: h.toInt().clamp(0, 23),
          minute: m.toInt().clamp(0, 59),
        );
      }
      return null;
    }
    if (raw is String) {
      final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(raw.trim());
      if (match == null) return null;
      final h = int.tryParse(match.group(1)!);
      final m = int.tryParse(match.group(2)!);
      if (h == null || m == null) return null;
      return DailyClockTime(hour: h.clamp(0, 23), minute: m.clamp(0, 59));
    }
    return null;
  }

  factory DailyClockTime.fromJson(
    Object? raw, {
    DailyClockTime fallback = const DailyClockTime(hour: 20, minute: 0),
  }) =>
      tryFromJson(raw) ?? fallback;

  @override
  bool operator ==(Object other) =>
      other is DailyClockTime && other.hour == hour && other.minute == minute;

  @override
  int get hashCode => Object.hash(hour, minute);

  @override
  String toString() => format24h();
}

/// Recurring daily transition schedule (e.g. bedtime at 8:00 PM quiet until
/// 7:00 AM, or mealtime at 6:00 PM).
class RecurringTransitionSchedule {
  const RecurringTransitionSchedule({
    required this.id,
    this.label = '',
    required this.category,
    required this.targetTime,
    this.enabled = true,
    this.daysOfWeek = const <int>[],
    this.quietUntilMorningEnabled = false,
    this.quietUntilTime = defaultQuietUntilTime,
    this.profileIds = const <String>[],
  });

  static const DailyClockTime defaultQuietUntilTime =
      DailyClockTime(hour: 7, minute: 0);

  final String id;
  final String label;
  final TransitionCategory category;
  final DailyClockTime targetTime;
  final bool enabled;

  /// ISO weekdays `1` (Mon) through `7` (Sun). Empty means every day.
  final List<int> daysOfWeek;

  /// When true on a [TransitionCategory.bedtime] schedule, the app stays on
  /// the calm end screen until [quietUntilTime] (still unlockable early via
  /// the Parent Gate).
  final bool quietUntilMorningEnabled;
  final DailyClockTime quietUntilTime;

  /// Target child profile IDs. Empty means all children on the device.
  final List<String> profileIds;

  bool appliesToDate(DateTime date) {
    if (daysOfWeek.isEmpty) return true;
    return daysOfWeek.contains(date.weekday);
  }

  bool appliesToProfile(String? profileId) {
    if (profileIds.isEmpty || profileId == null || profileId.isEmpty) {
      return true;
    }
    return profileIds.contains(profileId);
  }

  RecurringTransitionSchedule copyWith({
    String? id,
    String? label,
    TransitionCategory? category,
    DailyClockTime? targetTime,
    bool? enabled,
    List<int>? daysOfWeek,
    bool? quietUntilMorningEnabled,
    DailyClockTime? quietUntilTime,
    List<String>? profileIds,
  }) {
    return RecurringTransitionSchedule(
      id: id ?? this.id,
      label: label ?? this.label,
      category: category ?? this.category,
      targetTime: targetTime ?? this.targetTime,
      enabled: enabled ?? this.enabled,
      daysOfWeek: daysOfWeek ?? this.daysOfWeek,
      quietUntilMorningEnabled:
          quietUntilMorningEnabled ?? this.quietUntilMorningEnabled,
      quietUntilTime: quietUntilTime ?? this.quietUntilTime,
      profileIds: profileIds ?? this.profileIds,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'category': category.wireName,
        'targetTime': targetTime.toJson(),
        'enabled': enabled,
        if (daysOfWeek.isNotEmpty) 'daysOfWeek': daysOfWeek,
        'quietUntilMorningEnabled': quietUntilMorningEnabled,
        'quietUntilTime': quietUntilTime.toJson(),
        if (profileIds.isNotEmpty) 'profileIds': profileIds,
      };

  static RecurringTransitionSchedule? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = (raw['id'] ?? '').toString().trim();
    if (id.isEmpty) return null;
    final category =
        TransitionCategory.parse(raw['category']) ?? TransitionCategory.bedtime;
    final targetTime = DailyClockTime.tryFromJson(raw['targetTime']) ??
        const DailyClockTime(hour: 20, minute: 0);
    final rawDays = (raw['daysOfWeek'] as List?) ?? const [];
    final days = rawDays
        .whereType<num>()
        .map((d) => d.toInt())
        .where((d) => d >= 1 && d <= 7)
        .toSet()
        .toList()
      ..sort();
    final rawProfiles = (raw['profileIds'] as List?) ?? const [];
    final profileIds = rawProfiles
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    final defaultQuiet = category == TransitionCategory.bedtime;
    return RecurringTransitionSchedule(
      id: id,
      label: (raw['label'] ?? '').toString(),
      category: category,
      targetTime: targetTime,
      enabled: (raw['enabled'] as bool?) ?? true,
      daysOfWeek: days,
      quietUntilMorningEnabled:
          (raw['quietUntilMorningEnabled'] as bool?) ?? defaultQuiet,
      quietUntilTime: DailyClockTime.fromJson(
        raw['quietUntilTime'],
        fallback: defaultQuietUntilTime,
      ),
      profileIds: profileIds,
    );
  }
}

/// One-off clock-time hand-back timer triggered locally or via Family Cloud.
class OneOffTransitionTimer {
  const OneOffTransitionTimer({
    required this.id,
    required this.category,
    required this.targetAt,
    required this.createdAt,
    String? profileId,
    List<String> profileIds = const <String>[],
    this.active = true,
    this.source = 'local',
  })  : _legacyProfileId = profileId,
        // ignore: prefer_initializing_formals
        _profileIds = profileIds;

  final String id;
  final TransitionCategory category;
  final DateTime targetAt;
  final DateTime createdAt;
  final String? _legacyProfileId;
  final List<String> _profileIds;
  final bool active;

  /// `'local'` or `'family_cloud'`.
  final String source;

  /// Target child profile IDs. Empty means all children on the device.
  List<String> get profileIds {
    if (_profileIds.isNotEmpty) return _profileIds;
    final legacy = _legacyProfileId?.trim();
    if (legacy != null && legacy.isNotEmpty) return [legacy];
    return const <String>[];
  }

  /// Single target profile ID when targeted to exactly one child; null when
  /// targeting all kids or multiple children.
  String? get profileId {
    final ids = profileIds;
    return ids.length == 1 ? ids.first : null;
  }

  bool appliesToProfile(String? activeProfileId) {
    final ids = profileIds;
    if (ids.isEmpty || activeProfileId == null || activeProfileId.isEmpty) {
      return true;
    }
    return ids.contains(activeProfileId);
  }

  OneOffTransitionTimer copyWith({
    String? id,
    TransitionCategory? category,
    DateTime? targetAt,
    DateTime? createdAt,
    String? profileId,
    List<String>? profileIds,
    bool clearProfileId = false,
    bool? active,
    String? source,
  }) {
    final List<String> nextIds;
    if (clearProfileId) {
      nextIds = const <String>[];
    } else if (profileIds != null) {
      nextIds = profileIds
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toSet()
          .toList();
    } else if (profileId != null) {
      final clean = profileId.trim();
      nextIds = clean.isEmpty ? const <String>[] : <String>[clean];
    } else {
      nextIds = this.profileIds;
    }
    return OneOffTransitionTimer(
      id: id ?? this.id,
      category: category ?? this.category,
      targetAt: targetAt ?? this.targetAt,
      createdAt: createdAt ?? this.createdAt,
      profileIds: nextIds,
      active: active ?? this.active,
      source: source ?? this.source,
    );
  }

  Map<String, dynamic> toJson() {
    final ids = profileIds;
    return {
      'id': id,
      'category': category.wireName,
      'targetAt': targetAt.toUtc().toIso8601String(),
      'createdAt': createdAt.toUtc().toIso8601String(),
      if (ids.length == 1) 'profileId': ids.first,
      if (ids.isNotEmpty) 'profileIds': ids,
      'active': active,
      'source': source,
    };
  }

  static OneOffTransitionTimer? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = (raw['id'] ?? '').toString().trim();
    final targetAt = DateTime.tryParse((raw['targetAt'] ?? '').toString());
    if (id.isEmpty || targetAt == null) return null;
    final createdAt =
        DateTime.tryParse((raw['createdAt'] ?? '').toString()) ?? targetAt;
    final category = TransitionCategory.parse(raw['category']) ??
        TransitionCategory.generalBreak;
    final rawSource = (raw['source'] ?? 'local').toString();
    final rawProfileIds = (raw['profileIds'] as List?) ?? const [];
    var parsedIds = rawProfileIds
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    if (parsedIds.isEmpty) {
      final rawProfileId = raw['profileId']?.toString().trim();
      if (rawProfileId != null && rawProfileId.isNotEmpty) {
        parsedIds = [rawProfileId];
      }
    }
    return OneOffTransitionTimer(
      id: id,
      category: category,
      targetAt: targetAt.toUtc(),
      createdAt: createdAt.toUtc(),
      profileIds: parsedIds,
      active: (raw['active'] as bool?) ?? true,
      source: rawSource == 'family_cloud' ? 'family_cloud' : 'local',
    );
  }
}

/// Complete Transition Timer configuration persisted locally in [AppSettings]
/// and optionally synced via Family Cloud (`transition_timer_state.json`).
class TransitionTimerConfig {
  const TransitionTimerConfig({
    this.recurringSchedules = const <RecurringTransitionSchedule>[],
    OneOffTransitionTimer? oneOffTimer,
    List<OneOffTransitionTimer> oneOffTimers = const <OneOffTransitionTimer>[],
    this.windDownWindowSec = defaultWindDownWindowSec,
    String? unlockedScheduleKey,
    List<String> unlockedScheduleKeys = const <String>[],
    this.updatedAt,
  })  : _singleOneOffTimer = oneOffTimer,
        // ignore: prefer_initializing_formals
        _oneOffTimers = oneOffTimers,
        _singleUnlockedScheduleKey = unlockedScheduleKey,
        // ignore: prefer_initializing_formals
        _unlockedScheduleKeys = unlockedScheduleKeys;

  static const int defaultWindDownWindowSec = 120;
  static const int maxUnlockedOccurrenceKeys = 30;

  final List<RecurringTransitionSchedule> recurringSchedules;
  final OneOffTransitionTimer? _singleOneOffTimer;
  final List<OneOffTransitionTimer> _oneOffTimers;
  final int windDownWindowSec;

  /// Occurrence keys of recurring schedules or quiet-until-morning windows that
  /// a grown-up already unlocked early via the Parent Gate.
  final String? _singleUnlockedScheduleKey;
  final List<String> _unlockedScheduleKeys;
  final DateTime? updatedAt;

  /// All configured one-off timers (deduplicated by `id`), combining the
  /// multi-timer list and backward-compatible single `oneOffTimer` slot.
  List<OneOffTransitionTimer> get allOneOffTimers {
    if (_oneOffTimers.isEmpty && _singleOneOffTimer == null) {
      return const <OneOffTransitionTimer>[];
    }
    final byId = <String, OneOffTransitionTimer>{};
    for (final timer in _oneOffTimers) {
      byId[timer.id] = timer;
    }
    final single = _singleOneOffTimer;
    if (single != null) {
      byId.putIfAbsent(single.id, () => single);
    }
    final list = byId.values.toList()
      ..sort((a, b) {
        final byTarget = a.targetAt.compareTo(b.targetAt);
        if (byTarget != 0) return byTarget;
        return a.id.compareTo(b.id);
      });
    return list;
  }

  /// Backward-compatible single accessor returning the earliest active one-off
  /// timer (or the first timer if none are active).
  OneOffTransitionTimer? get oneOffTimer {
    final all = allOneOffTimers;
    if (all.isEmpty) return null;
    for (final timer in all) {
      if (timer.active) return timer;
    }
    return all.first;
  }

  Set<String> get allUnlockedScheduleKeys {
    final keys = <String>{
      for (final k in _unlockedScheduleKeys)
        if (k.trim().isNotEmpty) k.trim(),
    };
    final single = _singleUnlockedScheduleKey?.trim();
    if (single != null && single.isNotEmpty) {
      keys.add(single);
    }
    return keys;
  }

  String? get unlockedScheduleKey {
    final single = _singleUnlockedScheduleKey?.trim();
    if (single != null && single.isNotEmpty) return single;
    return _unlockedScheduleKeys.isNotEmpty ? _unlockedScheduleKeys.last : null;
  }

  bool isOccurrenceUnlocked(String key) => allUnlockedScheduleKeys.contains(key);

  bool get hasAnyActiveTimer =>
      allOneOffTimers.any((t) => t.active) ||
      recurringSchedules.any((s) => s.enabled);

  /// Adds (or replaces by `id`) a one-off timer while keeping overlapping
  /// timers for other children or times active.
  TransitionTimerConfig addOneOffTimer(
    OneOffTransitionTimer timer, {
    DateTime? updatedAt,
  }) {
    final next = [
      for (final existing in allOneOffTimers)
        if (existing.id != timer.id) existing,
      timer,
    ];
    return TransitionTimerConfig(
      recurringSchedules: recurringSchedules,
      oneOffTimers: next,
      windDownWindowSec: windDownWindowSec,
      unlockedScheduleKey: unlockedScheduleKey,
      unlockedScheduleKeys: _unlockedScheduleKeys,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  /// Removes only the one-off timer identified by [id].
  TransitionTimerConfig removeOneOffTimer(
    String id, {
    DateTime? updatedAt,
  }) {
    final next = [
      for (final existing in allOneOffTimers)
        if (existing.id != id) existing,
    ];
    return TransitionTimerConfig(
      recurringSchedules: recurringSchedules,
      oneOffTimers: next,
      windDownWindowSec: windDownWindowSec,
      unlockedScheduleKey: unlockedScheduleKey,
      unlockedScheduleKeys: _unlockedScheduleKeys,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  /// Records an occurrence key as unlocked early via Parent Gate, keeping up
  /// to [maxUnlockedOccurrenceKeys] recent keys.
  TransitionTimerConfig withUnlockedOccurrence(
    String key, {
    DateTime? updatedAt,
  }) {
    final clean = key.trim();
    if (clean.isEmpty) {
      return copyWith(updatedAt: updatedAt ?? this.updatedAt);
    }
    final nextKeys = [
      for (final existing in allUnlockedScheduleKeys)
        if (existing != clean) existing,
      clean,
    ];
    final trimmed = nextKeys.length > maxUnlockedOccurrenceKeys
        ? nextKeys.sublist(nextKeys.length - maxUnlockedOccurrenceKeys)
        : nextKeys;
    return TransitionTimerConfig(
      recurringSchedules: recurringSchedules,
      oneOffTimers: allOneOffTimers,
      windDownWindowSec: windDownWindowSec,
      unlockedScheduleKey: clean,
      unlockedScheduleKeys: trimmed,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  /// Prunes stale profile IDs from recurring schedules and one-off timers.
  ///
  /// - When [validProfileIds] is empty (0 profiles), resets targeting to empty
  ///   (generic fallback).
  /// - Otherwise, removes stale IDs; timers that targeted only deleted
  ///   profile(s) are dropped so they do not leak onto remaining siblings.
  TransitionTimerConfig pruneStaleProfileIds(
    Iterable<String> validProfileIds, {
    DateTime? updatedAt,
  }) {
    final validSet = {
      for (final id in validProfileIds)
        if (id.trim().isNotEmpty) id.trim(),
    };

    var changed = false;
    final nextSchedules = <RecurringTransitionSchedule>[];
    for (final schedule in recurringSchedules) {
      if (schedule.profileIds.isEmpty) {
        nextSchedules.add(schedule);
        continue;
      }
      if (validSet.isEmpty) {
        changed = true;
        nextSchedules.add(schedule.copyWith(profileIds: const <String>[]));
        continue;
      }
      final kept = [
        for (final id in schedule.profileIds)
          if (validSet.contains(id)) id,
      ];
      if (kept.isEmpty) {
        changed = true;
        continue;
      }
      if (kept.length != schedule.profileIds.length) {
        changed = true;
        nextSchedules.add(schedule.copyWith(profileIds: kept));
      } else {
        nextSchedules.add(schedule);
      }
    }

    final nextOneOffs = <OneOffTransitionTimer>[];
    for (final timer in allOneOffTimers) {
      final ids = timer.profileIds;
      if (ids.isEmpty) {
        nextOneOffs.add(timer);
        continue;
      }
      if (validSet.isEmpty) {
        changed = true;
        nextOneOffs.add(timer.copyWith(profileIds: const <String>[]));
        continue;
      }
      final kept = [
        for (final id in ids)
          if (validSet.contains(id)) id,
      ];
      if (kept.isEmpty) {
        changed = true;
        continue;
      }
      if (kept.length != ids.length) {
        changed = true;
        nextOneOffs.add(timer.copyWith(profileIds: kept));
      } else {
        nextOneOffs.add(timer);
      }
    }

    if (!changed) return this;
    return TransitionTimerConfig(
      recurringSchedules: nextSchedules,
      oneOffTimers: nextOneOffs,
      windDownWindowSec: windDownWindowSec,
      unlockedScheduleKey: unlockedScheduleKey,
      unlockedScheduleKeys: _unlockedScheduleKeys,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  TransitionTimerConfig copyWith({
    List<RecurringTransitionSchedule>? recurringSchedules,
    OneOffTransitionTimer? oneOffTimer,
    List<OneOffTransitionTimer>? oneOffTimers,
    bool clearOneOffTimer = false,
    int? windDownWindowSec,
    String? unlockedScheduleKey,
    List<String>? unlockedScheduleKeys,
    bool clearUnlockedScheduleKey = false,
    DateTime? updatedAt,
  }) {
    final OneOffTransitionTimer? nextSingle;
    final List<OneOffTransitionTimer> nextList;
    if (clearOneOffTimer) {
      nextSingle = null;
      nextList = const <OneOffTransitionTimer>[];
    } else if (oneOffTimers != null) {
      nextSingle = null;
      nextList = oneOffTimers;
    } else if (oneOffTimer != null) {
      nextSingle = oneOffTimer;
      nextList = const <OneOffTransitionTimer>[];
    } else {
      nextSingle = _singleOneOffTimer;
      nextList = _oneOffTimers;
    }

    final String? nextUnlockedSingle;
    final List<String> nextUnlockedList;
    if (clearUnlockedScheduleKey) {
      nextUnlockedSingle = null;
      nextUnlockedList = const <String>[];
    } else if (unlockedScheduleKeys != null) {
      nextUnlockedSingle = unlockedScheduleKey;
      nextUnlockedList = unlockedScheduleKeys;
    } else if (unlockedScheduleKey != null) {
      nextUnlockedSingle = unlockedScheduleKey;
      nextUnlockedList = _unlockedScheduleKeys;
    } else {
      nextUnlockedSingle = _singleUnlockedScheduleKey;
      nextUnlockedList = _unlockedScheduleKeys;
    }

    return TransitionTimerConfig(
      recurringSchedules: recurringSchedules ?? this.recurringSchedules,
      oneOffTimer: nextSingle,
      oneOffTimers: nextList,
      windDownWindowSec: windDownWindowSec ?? this.windDownWindowSec,
      unlockedScheduleKey: nextUnlockedSingle,
      unlockedScheduleKeys: nextUnlockedList,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() {
    final allTimers = allOneOffTimers;
    final primaryTimer = oneOffTimer;
    final allUnlocked = allUnlockedScheduleKeys.toList();
    final primaryUnlocked = unlockedScheduleKey;
    return {
      'recurringSchedules':
          recurringSchedules.map((s) => s.toJson()).toList(),
      if (primaryTimer != null) 'oneOffTimer': primaryTimer.toJson(),
      if (allTimers.isNotEmpty)
        'oneOffTimers': allTimers.map((t) => t.toJson()).toList(),
      'windDownWindowSec': windDownWindowSec,
      if (primaryUnlocked != null && primaryUnlocked.isNotEmpty)
        'unlockedScheduleKey': primaryUnlocked,
      if (allUnlocked.isNotEmpty) 'unlockedScheduleKeys': allUnlocked,
      if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
    };
  }

  factory TransitionTimerConfig.fromJson(Object? raw) {
    if (raw is! Map) return const TransitionTimerConfig();
    final rawSchedules = (raw['recurringSchedules'] as List?) ?? const [];
    final schedules = rawSchedules
        .map(RecurringTransitionSchedule.tryFromJson)
        .whereType<RecurringTransitionSchedule>()
        .toList();
    final rawTimers = (raw['oneOffTimers'] as List?) ?? const [];
    final timers = rawTimers
        .map(OneOffTransitionTimer.tryFromJson)
        .whereType<OneOffTransitionTimer>()
        .toList();
    final singleTimer = OneOffTransitionTimer.tryFromJson(raw['oneOffTimer']);
    final rawWindow = raw['windDownWindowSec'];
    final windowSec = (rawWindow is num && rawWindow.isFinite && rawWindow > 0)
        ? rawWindow.toInt().clamp(30, 600)
        : defaultWindDownWindowSec;
    final rawUnlock = raw['unlockedScheduleKey']?.toString().trim();
    final rawUnlocks = (raw['unlockedScheduleKeys'] as List?) ?? const [];
    final unlocks = rawUnlocks
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    return TransitionTimerConfig(
      recurringSchedules: schedules,
      oneOffTimer: singleTimer,
      oneOffTimers: timers,
      windDownWindowSec: windowSec,
      unlockedScheduleKey:
          (rawUnlock == null || rawUnlock.isEmpty) ? null : rawUnlock,
      unlockedScheduleKeys: unlocks,
      updatedAt: raw['updatedAt'] != null
          ? DateTime.tryParse(raw['updatedAt'].toString())?.toUtc()
          : null,
    );
  }
}
