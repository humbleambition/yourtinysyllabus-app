import '../services/family_cloud/family_cloud_models.dart';
import '../services/library_packs/library_pack_source.dart';
import 'kid_profile.dart';
import 'transition_timer_models.dart';

enum StartOnMode {
  randomFeed,
  topicPicker,
}

/// Which tab opens by default after entering Parent Zone.
/// Always falls back safely to [transitionTimer] when unset or unreadable.
enum ParentZoneLandingPage {
  transitionTimer('Default (Transition Timer)'),
  parentStudio('Parent Studio'),
  controls('Controls'),
  lastVisited('Last Visited');

  const ParentZoneLandingPage(this.label);
  final String label;

  static ParentZoneLandingPage parse(Object? raw) {
    final name = raw?.toString().trim();
    for (final value in values) {
      if (value.name == name) return value;
    }
    return transitionTimer;
  }
}

/// Optional layout density preference inside the shared Parent Zone shell.
enum ParentZoneLayoutDensity {
  standard('Standard'),
  compact('Compact');

  const ParentZoneLayoutDensity(this.label);
  final String label;

  static ParentZoneLayoutDensity parse(Object? raw) {
    final name = raw?.toString().trim();
    return name == compact.name ? compact : standard;
  }
}

/// Which zone this device opens in. Chosen per device, kept on the device, and
/// changed only from inside the Parent Zone.
enum DeviceStartZone {
  /// A shared or kid device: opens in the Kids Zone (Card Reel or Topic
  /// Picker); everything else needs the 3-second hold and the Parent Gate.
  kidsZone,

  /// A grown-up's own, unshared phone: opens in the Parent Zone.
  parentZone;

  /// Anything not understood opens in the Kids Zone. [legacyParentDeviceMode]
  /// is the older "Parent Device Mode" switch, read only when no zone is saved.
  static DeviceStartZone parse(Object? raw, {Object? legacyParentDeviceMode}) {
    if (raw == null) {
      return legacyParentDeviceMode == true ? parentZone : kidsZone;
    }
    return raw == parentZone.name ? parentZone : kidsZone;
  }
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
    this.transitionTimerConfig = const TransitionTimerConfig(),
    this.parentZoneLandingPage = ParentZoneLandingPage.transitionTimer,
    this.lastVisitedParentTab = 'timer',
    this.parentZoneLayoutDensity = ParentZoneLayoutDensity.standard,
    this.offlineBankDuration = OfflineBankDuration.min30,
    this.parentStudioCapMb = 250,
    this.deviceStartZone = DeviceStartZone.kidsZone,
    this.kidsZoneOpen = false,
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
  final TransitionTimerConfig transitionTimerConfig;
  final ParentZoneLandingPage parentZoneLandingPage;
  final String lastVisitedParentTab;
  final ParentZoneLayoutDensity parentZoneLayoutDensity;
  final OfflineBankDuration offlineBankDuration;

  static const Set<String> validParentTabKeys = {
    'timer',
    'studio',
    'profiles',
    'history',
    'controls',
    'suggest',
  };

  static String normalizeParentTabKey(Object? raw) {
    final key = raw?.toString().trim();
    if (key != null && validParentTabKeys.contains(key)) return key;
    return 'timer';
  }
  final int parentStudioCapMb;

  /// Where this device opens; see [DeviceStartZone].
  final DeviceStartZone deviceStartZone;

  /// On a device that opens in the Parent Zone: a grown-up switched to the
  /// Kids Zone. Saved, so closing and reopening the app is not a way back; it
  /// is cleared only after the 3-second hold and the Parent Gate.
  final bool kidsZoneOpen;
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

  /// The Parent Zone is this device's home screen right now. False on every
  /// kid device, and while the Kids Zone is open on a grown-up's device.
  bool get showsParentZoneHome =>
      deviceStartZone == DeviceStartZone.parentZone && !kidsZoneOpen;

  /// A backup carries profiles and settings, never another device's zone: the
  /// device it is restored on keeps its own.
  AppSettings keepingDeviceZoneOf(AppSettings device) => copyWith(
        deviceStartZone: device.deviceStartZone,
        kidsZoneOpen: device.kidsZoneOpen,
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
    final nextTimerConfig = transitionTimerConfig.pruneStaleProfileIds(
      next.map((p) => p.id),
    );
    return copyWith(
      profiles: next,
      activeProfileId: nextActive,
      transitionTimerConfig: nextTimerConfig,
    );
  }

  AppSettings copyWith({
    List<KidProfile>? profiles,
    String? activeProfileId,
    bool? onboardingCompleted,
    StartOnMode? startOnMode,
    GoodnightTimerMode? goodnightTimerMode,
    TransitionTimerConfig? transitionTimerConfig,
    ParentZoneLandingPage? parentZoneLandingPage,
    String? lastVisitedParentTab,
    ParentZoneLayoutDensity? parentZoneLayoutDensity,
    OfflineBankDuration? offlineBankDuration,
    int? parentStudioCapMb,
    DeviceStartZone? deviceStartZone,
    bool? kidsZoneOpen,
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
      transitionTimerConfig:
          transitionTimerConfig ?? this.transitionTimerConfig,
      parentZoneLandingPage:
          parentZoneLandingPage ?? this.parentZoneLandingPage,
      lastVisitedParentTab: lastVisitedParentTab ?? this.lastVisitedParentTab,
      parentZoneLayoutDensity:
          parentZoneLayoutDensity ?? this.parentZoneLayoutDensity,
      offlineBankDuration: offlineBankDuration ?? this.offlineBankDuration,
      parentStudioCapMb: parentStudioCapMb ?? this.parentStudioCapMb,
      deviceStartZone: deviceStartZone ?? this.deviceStartZone,
      kidsZoneOpen: kidsZoneOpen ?? this.kidsZoneOpen,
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
        'transitionTimerConfig': transitionTimerConfig.toJson(),
        'parentZoneLandingPage': parentZoneLandingPage.name,
        'lastVisitedParentTab': normalizeParentTabKey(lastVisitedParentTab),
        'parentZoneLayoutDensity': parentZoneLayoutDensity.name,
        'offlineBankDuration': offlineBankDuration.name,
        'parentStudioCapMb': parentStudioCapMb,
        'deviceStartZone': deviceStartZone.name,
        'kidsZoneOpen': kidsZoneOpen,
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
      transitionTimerConfig: profiles.isEmpty
          ? TransitionTimerConfig.fromJson(json['transitionTimerConfig'])
          : TransitionTimerConfig.fromJson(json['transitionTimerConfig'])
              .pruneStaleProfileIds(profiles.map((p) => p.id)),
      parentZoneLandingPage:
          ParentZoneLandingPage.parse(json['parentZoneLandingPage']),
      lastVisitedParentTab:
          normalizeParentTabKey(json['lastVisitedParentTab']),
      parentZoneLayoutDensity:
          ParentZoneLayoutDensity.parse(json['parentZoneLayoutDensity']),
      offlineBankDuration: parseBank(json['offlineBankDuration']?.toString()),
      parentStudioCapMb: (json['parentStudioCapMb'] as num?)?.toInt() ?? 250,
      deviceStartZone: DeviceStartZone.parse(
        json['deviceStartZone'],
        legacyParentDeviceMode: json['parentDeviceMode'],
      ),
      // Anything but a plain "false" keeps the Kids Zone open.
      kidsZoneOpen:
          json['kidsZoneOpen'] != null && json['kidsZoneOpen'] != false,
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
