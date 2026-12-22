import '../services/family_cloud/family_cloud_models.dart';
import '../services/library_packs/library_pack_source.dart';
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
    this.contributorMode = false,
    this.autoOffloadBucket2 = true,
    this.familyCloudConfig = const FamilyCloudConfig(),
    this.familyPlaybackSettings = const FamilyPlaybackSettings(),
    this.contributorKidRoster = const [],
    this.suggestionWebhookUrl = '',
    this.allowCellularLibraryDownloads = false,
    this.libraryPackMode = LibraryPackMode.remote,
    this.libraryPacksBaseUrl = LibraryPackSourceConfig.defaultManifestUrl,
    this.libraryPacksCdnBaseUrl = LibraryPackSourceConfig.defaultCdnBaseUrl,
  });

  final List<KidProfile> profiles;
  final String? activeProfileId;
  final bool onboardingCompleted;
  final StartOnMode startOnMode;
  final GoodnightTimerMode goodnightTimerMode;
  final OfflineBankDuration offlineBankDuration;
  final int parentStudioCapMb;
  final bool parentDeviceMode;
  final bool contributorMode;
  final bool autoOffloadBucket2;
  final FamilyCloudConfig familyCloudConfig;
  final FamilyPlaybackSettings familyPlaybackSettings;
  final List<FamilyKidRosterEntry> contributorKidRoster;
  final String suggestionWebhookUrl;
  final bool allowCellularLibraryDownloads;
  final LibraryPackMode libraryPackMode;

  /// Pack folder, or the full manifest address; see [LibraryPackSourceConfig].
  final String libraryPacksBaseUrl;
  final String libraryPacksCdnBaseUrl;

  LibraryPackSourceConfig get libraryPackSource => LibraryPackSourceConfig(
        mode: libraryPackMode,
        manifestUrl: libraryPacksBaseUrl,
        cdnBaseUrl: libraryPacksCdnBaseUrl,
      );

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
    bool? contributorMode,
    bool? autoOffloadBucket2,
    FamilyCloudConfig? familyCloudConfig,
    FamilyPlaybackSettings? familyPlaybackSettings,
    List<FamilyKidRosterEntry>? contributorKidRoster,
    String? suggestionWebhookUrl,
    bool? allowCellularLibraryDownloads,
    LibraryPackMode? libraryPackMode,
    String? libraryPacksBaseUrl,
    String? libraryPacksCdnBaseUrl,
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
      contributorMode: contributorMode ?? this.contributorMode,
      autoOffloadBucket2: autoOffloadBucket2 ?? this.autoOffloadBucket2,
      familyCloudConfig: familyCloudConfig ?? this.familyCloudConfig,
      familyPlaybackSettings:
          familyPlaybackSettings ?? this.familyPlaybackSettings,
      contributorKidRoster: contributorKidRoster ?? this.contributorKidRoster,
      suggestionWebhookUrl: suggestionWebhookUrl ?? this.suggestionWebhookUrl,
      allowCellularLibraryDownloads:
          allowCellularLibraryDownloads ?? this.allowCellularLibraryDownloads,
      libraryPackMode: libraryPackMode ?? this.libraryPackMode,
      libraryPacksBaseUrl: libraryPacksBaseUrl ?? this.libraryPacksBaseUrl,
      libraryPacksCdnBaseUrl:
          libraryPacksCdnBaseUrl ?? this.libraryPacksCdnBaseUrl,
    );
  }

  Map<String, dynamic> toJson() => {
        'schemaVersion': 3,
        'profiles': profiles.map((p) => p.toJson()).toList(),
        'activeProfileId': activeProfileId,
        'onboardingCompleted': onboardingCompleted,
        'startOnMode': startOnMode.name,
        'goodnightTimerMode': goodnightTimerMode.name,
        'offlineBankDuration': offlineBankDuration.name,
        'parentStudioCapMb': parentStudioCapMb,
        'parentDeviceMode': parentDeviceMode,
        'contributorMode': contributorMode,
        'autoOffloadBucket2': autoOffloadBucket2,
        'familyCloudConfig': familyCloudConfig.toJson(),
        'familyPlaybackSettings': familyPlaybackSettings.toJson(),
        'contributorKidRoster':
            contributorKidRoster.map((k) => k.toJson()).toList(),
        'suggestionWebhookUrl': suggestionWebhookUrl,
        'allowCellularLibraryDownloads': allowCellularLibraryDownloads,
        'libraryPackMode': libraryPackMode.name,
        // Saved only when changed, so a new build's default address applies.
        if (libraryPacksBaseUrl != LibraryPackSourceConfig.defaultManifestUrl)
          'libraryPacksBaseUrl': libraryPacksBaseUrl,
        if (libraryPacksCdnBaseUrl != LibraryPackSourceConfig.defaultCdnBaseUrl)
          'libraryPacksCdnBaseUrl': libraryPacksCdnBaseUrl,
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final rawProfiles = (json['profiles'] as List?) ?? const [];
    final profiles = rawProfiles
        .whereType<Map<String, dynamic>>()
        .map(KidProfile.fromJson)
        .toList();

    final rawRoster = (json['contributorKidRoster'] as List?) ?? const [];
    final roster = rawRoster
        .whereType<Map<String, dynamic>>()
        .map(FamilyKidRosterEntry.fromJson)
        .toList();

    final rawCloud = json['familyCloudConfig'];
    final cloudConfig = rawCloud is Map<String, dynamic>
        ? FamilyCloudConfig.fromJson(rawCloud)
        : const FamilyCloudConfig();

    final rawPlayback = json['familyPlaybackSettings'];
    final playbackSettings = rawPlayback is Map<String, dynamic>
        ? FamilyPlaybackSettings.fromJson(rawPlayback)
        : const FamilyPlaybackSettings();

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
      contributorMode: (json['contributorMode'] as bool?) ?? false,
      autoOffloadBucket2: (json['autoOffloadBucket2'] as bool?) ?? true,
      familyCloudConfig: cloudConfig,
      familyPlaybackSettings: playbackSettings,
      contributorKidRoster: roster,
      suggestionWebhookUrl: (json['suggestionWebhookUrl'] ?? '').toString(),
      allowCellularLibraryDownloads:
          (json['allowCellularLibraryDownloads'] as bool?) ?? false,
      libraryPackMode: LibraryPackMode.parse(json['libraryPackMode']),
      libraryPacksBaseUrl: (json['libraryPacksBaseUrl'] ??
              LibraryPackSourceConfig.defaultManifestUrl)
          .toString(),
      libraryPacksCdnBaseUrl: (json['libraryPacksCdnBaseUrl'] ??
              LibraryPackSourceConfig.defaultCdnBaseUrl)
          .toString(),
    );
  }
}
