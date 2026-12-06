import 'kid_profile.dart';

enum StartOnMode {
  randomFeed,
  topicPicker,
}

enum GoodnightTimerMode {
  off,
  minutes15,
  minutes30,
  cards10,
}

enum OfflineBankDuration {
  min15(15, 30, 60),
  min30(30, 60, 120),
  min60(60, 120, 240),
  min120(120, 240, 480);

  const OfflineBankDuration(this.minutes, this.targetCards, this.budgetMb);

  final int minutes;
  final int targetCards;
  final int budgetMb;

  int get budgetBytes => budgetMb * 1024 * 1024;
}

class AppSettings {
  const AppSettings({
    this.profiles = const [],
    this.activeProfileId,
    this.onboardingCompleted = false,
    this.startOnMode = StartOnMode.randomFeed,
    this.goodnightTimerMode = GoodnightTimerMode.off,
    this.offlineBankDuration = OfflineBankDuration.min30,
    this.parentStudioCapMb = 250,
    this.parentDeviceMode = false,
    this.suggestionWebhookUrl = '',
  });

  final List<KidProfile> profiles;
  final String? activeProfileId;
  final bool onboardingCompleted;
  final StartOnMode startOnMode;
  final GoodnightTimerMode goodnightTimerMode;
  final OfflineBankDuration offlineBankDuration;
  final int parentStudioCapMb;
  final bool parentDeviceMode;
  final String suggestionWebhookUrl;

  int get parentStudioCapBytes => parentStudioCapMb * 1024 * 1024;

  KidProfile? get activeProfile {
    if (profiles.isEmpty) return null;
    if (activeProfileId == null) return profiles.first;
    for (final p in profiles) {
      if (p.id == activeProfileId) return p;
    }
    return profiles.first;
  }

  AppSettings updateProfile(KidProfile updated) {
    final next = [
      for (final p in profiles)
        if (p.id == updated.id) updated else p,
    ];
    return copyWith(profiles: next);
  }

  AppSettings addProfile(KidProfile profile, {bool makeActive = true}) {
    return copyWith(
      profiles: [...profiles, profile],
      activeProfileId: makeActive ? profile.id : activeProfileId,
    );
  }

  AppSettings removeProfile(String profileId) {
    final next = profiles.where((p) => p.id != profileId).toList();
    final nextActive = (activeProfileId == profileId)
        ? (next.isNotEmpty ? next.first.id : null)
        : activeProfileId;
    return copyWith(profiles: next, activeProfileId: nextActive);
  }

  AppSettings copyWith({
    List<KidProfile>? profiles,
    String? activeProfileId,
    bool? onboardingCompleted,
    StartOnMode? startOnMode,
    GoodnightTimerMode? goodnightTimerMode,
    OfflineBankDuration? offlineBankDuration,
    int? parentStudioCapMb,
    bool? parentDeviceMode,
    String? suggestionWebhookUrl,
  }) {
    return AppSettings(
      profiles: profiles ?? this.profiles,
      activeProfileId: activeProfileId ?? this.activeProfileId,
      onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
      startOnMode: startOnMode ?? this.startOnMode,
      goodnightTimerMode: goodnightTimerMode ?? this.goodnightTimerMode,
      offlineBankDuration: offlineBankDuration ?? this.offlineBankDuration,
      parentStudioCapMb: parentStudioCapMb ?? this.parentStudioCapMb,
      parentDeviceMode: parentDeviceMode ?? this.parentDeviceMode,
      suggestionWebhookUrl: suggestionWebhookUrl ?? this.suggestionWebhookUrl,
    );
  }

  Map<String, dynamic> toJson() => {
        'schemaVersion': 1,
        'profiles': profiles.map((p) => p.toJson()).toList(),
        'activeProfileId': activeProfileId,
        'onboardingCompleted': onboardingCompleted,
        'startOnMode': startOnMode.name,
        'goodnightTimerMode': goodnightTimerMode.name,
        'offlineBankDuration': offlineBankDuration.name,
        'parentStudioCapMb': parentStudioCapMb,
        'parentDeviceMode': parentDeviceMode,
        'suggestionWebhookUrl': suggestionWebhookUrl,
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final rawProfiles = (json['profiles'] as List?) ?? const [];
    final profiles = rawProfiles
        .whereType<Map<String, dynamic>>()
        .map(KidProfile.fromJson)
        .toList();

    StartOnMode parseStartMode(String? v) => StartOnMode.values.firstWhere(
          (e) => e.name == v,
          orElse: () => StartOnMode.randomFeed,
        );

    GoodnightTimerMode parseTimer(String? v) =>
        GoodnightTimerMode.values.firstWhere(
          (e) => e.name == v,
          orElse: () => GoodnightTimerMode.off,
        );

    OfflineBankDuration parseBank(String? v) =>
        OfflineBankDuration.values.firstWhere(
          (e) => e.name == v,
          orElse: () => OfflineBankDuration.min30,
        );

    return AppSettings(
      profiles: profiles,
      activeProfileId: json['activeProfileId']?.toString(),
      onboardingCompleted: (json['onboardingCompleted'] as bool?) ?? false,
      startOnMode: parseStartMode(json['startOnMode']?.toString()),
      goodnightTimerMode: parseTimer(json['goodnightTimerMode']?.toString()),
      offlineBankDuration: parseBank(json['offlineBankDuration']?.toString()),
      parentStudioCapMb: (json['parentStudioCapMb'] as num?)?.toInt() ?? 250,
      parentDeviceMode: (json['parentDeviceMode'] as bool?) ?? false,
      suggestionWebhookUrl: (json['suggestionWebhookUrl'] ?? '').toString(),
    );
  }
}
