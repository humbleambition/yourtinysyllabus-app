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
    this.profileId,
    this.active = true,
    this.source = 'local',
  });

  final String id;
  final TransitionCategory category;
  final DateTime targetAt;
  final DateTime createdAt;
  final String? profileId;
  final bool active;

  /// `'local'` or `'family_cloud'`.
  final String source;

  bool appliesToProfile(String? activeProfileId) {
    if (profileId == null ||
        profileId!.isEmpty ||
        activeProfileId == null ||
        activeProfileId.isEmpty) {
      return true;
    }
    return profileId == activeProfileId;
  }

  OneOffTransitionTimer copyWith({
    String? id,
    TransitionCategory? category,
    DateTime? targetAt,
    DateTime? createdAt,
    String? profileId,
    bool clearProfileId = false,
    bool? active,
    String? source,
  }) {
    return OneOffTransitionTimer(
      id: id ?? this.id,
      category: category ?? this.category,
      targetAt: targetAt ?? this.targetAt,
      createdAt: createdAt ?? this.createdAt,
      profileId: clearProfileId ? null : (profileId ?? this.profileId),
      active: active ?? this.active,
      source: source ?? this.source,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'category': category.wireName,
        'targetAt': targetAt.toUtc().toIso8601String(),
        'createdAt': createdAt.toUtc().toIso8601String(),
        if (profileId != null && profileId!.isNotEmpty) 'profileId': profileId,
        'active': active,
        'source': source,
      };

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
    final rawProfileId = raw['profileId']?.toString().trim();
    return OneOffTransitionTimer(
      id: id,
      category: category,
      targetAt: targetAt.toUtc(),
      createdAt: createdAt.toUtc(),
      profileId:
          (rawProfileId == null || rawProfileId.isEmpty) ? null : rawProfileId,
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
    this.oneOffTimer,
    this.windDownWindowSec = defaultWindDownWindowSec,
    this.unlockedScheduleKey,
    this.updatedAt,
  });

  static const int defaultWindDownWindowSec = 120;

  final List<RecurringTransitionSchedule> recurringSchedules;
  final OneOffTransitionTimer? oneOffTimer;
  final int windDownWindowSec;

  /// Occurrence key of a recurring schedule or quiet-until-morning window that
  /// a grown-up already unlocked early via the Parent Gate.
  final String? unlockedScheduleKey;
  final DateTime? updatedAt;

  bool get hasAnyActiveTimer =>
      (oneOffTimer?.active ?? false) ||
      recurringSchedules.any((s) => s.enabled);

  TransitionTimerConfig copyWith({
    List<RecurringTransitionSchedule>? recurringSchedules,
    OneOffTransitionTimer? oneOffTimer,
    bool clearOneOffTimer = false,
    int? windDownWindowSec,
    String? unlockedScheduleKey,
    bool clearUnlockedScheduleKey = false,
    DateTime? updatedAt,
  }) {
    return TransitionTimerConfig(
      recurringSchedules: recurringSchedules ?? this.recurringSchedules,
      oneOffTimer: clearOneOffTimer ? null : (oneOffTimer ?? this.oneOffTimer),
      windDownWindowSec: windDownWindowSec ?? this.windDownWindowSec,
      unlockedScheduleKey: clearUnlockedScheduleKey
          ? null
          : (unlockedScheduleKey ?? this.unlockedScheduleKey),
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'recurringSchedules':
            recurringSchedules.map((s) => s.toJson()).toList(),
        if (oneOffTimer != null) 'oneOffTimer': oneOffTimer!.toJson(),
        'windDownWindowSec': windDownWindowSec,
        if (unlockedScheduleKey != null && unlockedScheduleKey!.isNotEmpty)
          'unlockedScheduleKey': unlockedScheduleKey,
        if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
      };

  factory TransitionTimerConfig.fromJson(Object? raw) {
    if (raw is! Map) return const TransitionTimerConfig();
    final rawSchedules = (raw['recurringSchedules'] as List?) ?? const [];
    final schedules = rawSchedules
        .map(RecurringTransitionSchedule.tryFromJson)
        .whereType<RecurringTransitionSchedule>()
        .toList();
    final rawWindow = raw['windDownWindowSec'];
    final windowSec = (rawWindow is num && rawWindow.isFinite && rawWindow > 0)
        ? rawWindow.toInt().clamp(30, 600)
        : defaultWindDownWindowSec;
    final rawUnlock = raw['unlockedScheduleKey']?.toString().trim();
    return TransitionTimerConfig(
      recurringSchedules: schedules,
      oneOffTimer: OneOffTransitionTimer.tryFromJson(raw['oneOffTimer']),
      windDownWindowSec: windowSec,
      unlockedScheduleKey:
          (rawUnlock == null || rawUnlock.isEmpty) ? null : rawUnlock,
      updatedAt: raw['updatedAt'] != null
          ? DateTime.tryParse(raw['updatedAt'].toString())?.toUtc()
          : null,
    );
  }
}
