import '../../models/learning_card.dart';

/// Top-level `/packs/index.json` served read-only from our VPS.
class LibraryPackIndex {
  const LibraryPackIndex({
    this.schemaVersion = 1,
    required this.generatedAt,
    required this.baseUrl,
    this.packs = const [],
  });

  final int schemaVersion;
  final DateTime generatedAt;
  final String baseUrl;
  final List<LibraryPackSummary> packs;

  factory LibraryPackIndex.fromJson(Map<String, dynamic> json) {
    final rawPacks = (json['packs'] as List?) ?? const [];
    return LibraryPackIndex(
      schemaVersion: (json['schema_version'] as num?)?.toInt() ?? 1,
      generatedAt: DateTime.tryParse((json['generated_at'] ?? '').toString()) ??
          DateTime.now().toUtc(),
      baseUrl: (json['base_url'] ?? 'https://yourtinysyllabus.app/packs')
          .toString(),
      packs: rawPacks
          .whereType<Map<String, dynamic>>()
          .map(LibraryPackSummary.fromJson)
          .toList(),
    );
  }
}

/// Entry inside `/packs/index.json` describing one versioned pack manifest.
class LibraryPackSummary {
  const LibraryPackSummary({
    required this.packId,
    required this.version,
    required this.title,
    required this.topic,
    this.languages = const ['en'],
    this.minAge = 2,
    this.maxAge = 8,
    this.minAppVersion = '1.0.0',
    required this.manifestPath,
    this.cardCount = 0,
    this.estimatedMinutes = 0,
    this.totalBytes = 0,
    this.sha256 = '',
    this.updatedAt,
  });

  final String packId;
  final int version;
  final String title;
  final String topic;
  final List<String> languages;
  final int minAge;
  final int maxAge;
  final String minAppVersion;
  final String manifestPath;
  final int cardCount;
  final int estimatedMinutes;
  final int totalBytes;
  final String sha256;
  final DateTime? updatedAt;

  static void validateSafeRelativePath(String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty ||
        trimmed.startsWith('/') ||
        trimmed.contains('..') ||
        trimmed.contains('\\')) {
      throw FormatException('Invalid pack relative path: $path');
    }
  }

  factory LibraryPackSummary.fromJson(Map<String, dynamic> json) {
    final manifestPath = (json['manifest_path'] ?? '').toString();
    validateSafeRelativePath(manifestPath);
    return LibraryPackSummary(
      packId: (json['pack_id'] ?? '').toString(),
      version: (json['version'] as num?)?.toInt() ?? 1,
      title: (json['title'] ?? '').toString(),
      topic: (json['topic'] ?? 'general').toString(),
      languages: ((json['languages'] as List?) ?? const ['en'])
          .map((e) => e.toString())
          .toList(),
      minAge: (json['min_age'] as num?)?.toInt() ?? 2,
      maxAge: (json['max_age'] as num?)?.toInt() ?? 8,
      minAppVersion: (json['min_app_version'] ?? '1.0.0').toString(),
      manifestPath: manifestPath,
      cardCount: (json['card_count'] as num?)?.toInt() ?? 0,
      estimatedMinutes: (json['estimated_minutes'] as num?)?.toInt() ?? 0,
      totalBytes: (json['total_bytes'] as num?)?.toInt() ?? 0,
      sha256: (json['sha256'] ?? '').toString(),
      updatedAt: json['updated_at'] != null
          ? DateTime.tryParse(json['updated_at'].toString())
          : null,
    );
  }
}

/// Per-pack `manifest.json` containing Jen-approved library cards (`state == "library"`).
class LibraryPackManifest {
  const LibraryPackManifest({
    this.schemaVersion = 1,
    required this.packId,
    required this.version,
    this.minAppVersion = '1.0.0',
    required this.generatedAt,
    this.cards = const [],
  });

  final int schemaVersion;
  final String packId;
  final int version;
  final String minAppVersion;
  final DateTime generatedAt;
  final List<PackCardDescriptor> cards;

  factory LibraryPackManifest.fromJson(Map<String, dynamic> json) {
    final packId = (json['pack_id'] ?? '').toString();
    final rawCards = (json['cards'] as List?) ?? const [];
    return LibraryPackManifest(
      schemaVersion: (json['schema_version'] as num?)?.toInt() ?? 1,
      packId: packId,
      version: (json['version'] as num?)?.toInt() ?? 1,
      minAppVersion: (json['min_app_version'] ?? '1.0.0').toString(),
      generatedAt: DateTime.tryParse((json['generated_at'] ?? '').toString()) ??
          DateTime.now().toUtc(),
      cards: fillMissingSeriesTotals(rawCards
          .whereType<Map<String, dynamic>>()
          .map((c) => PackCardDescriptor.fromJson(c, defaultPackId: packId))
          .toList()),
    );
  }

  /// Defence for a manifest that left out `series_total` (the exporter must
  /// always send it): an episode without one takes the highest `series_index`
  /// of its series in this manifest. Without a total, progress never resets
  /// after the last episode and the offline bank counts every episode as
  /// played, so the series would never come round again.
  static List<PackCardDescriptor> fillMissingSeriesTotals(
    List<PackCardDescriptor> cards,
  ) {
    final highest = <String, int>{};
    for (final c in cards) {
      final sid = c.seriesId;
      if (sid == null) continue;
      final known = c.seriesTotal ?? c.seriesIndex ?? 0;
      if (known > (highest[sid] ?? 0)) highest[sid] = known;
    }
    return [
      for (final c in cards)
        if (c.seriesId != null &&
            c.seriesTotal == null &&
            (highest[c.seriesId!] ?? 0) > 0)
          c.withSeriesTotal(highest[c.seriesId!]!)
        else
          c,
    ];
  }
}

/// Descriptor for one card inside a pack manifest.
/// Strictly requires `state == "library"` before the app will download or play it.
class PackCardDescriptor {
  const PackCardDescriptor({
    required this.id,
    required this.state,
    required this.title,
    this.localizedTitles = const {},
    required this.topic,
    this.languages = const ['en'],
    this.minAge = 2,
    this.maxAge = 8,
    this.estimatedSeconds = 60,
    this.minAppVersion = '1.0.0',
    this.seriesId,
    this.seriesIndex,
    this.seriesTotal,
    required this.bundlePath,
    this.sizeBytes = 0,
    this.sha256 = '',
    this.checksum = '',
    this.packId = '',
    this.difficultyLevel,
    this.ladderRungId,
    this.ladderLevel,
    this.ladderNeeds = const [],
    this.ageSet,
    this.ageSource,
    this.mechanic,
    this.family,
    this.graduationKey,
    this.formatVersion,
  });

  final String id;
  final String state;
  final String title;
  final Map<String, String> localizedTitles;
  final String topic;
  final List<String> languages;
  final int minAge;
  final int maxAge;
  final int estimatedSeconds;
  final String minAppVersion;
  final String? seriesId;
  final int? seriesIndex;
  final int? seriesTotal;
  final String bundlePath;
  final int sizeBytes;
  final String sha256;
  final String checksum;
  final String packId;
  final int? difficultyLevel;
  final String? ladderRungId;
  final int? ladderLevel;
  final List<String> ladderNeeds;

  /// Exported `age_set` (null on a legacy card); see [LearningCard.ageSet].
  final List<int>? ageSet;
  final String? ageSource;
  final String? mechanic;
  final String? family;
  final String? graduationKey;
  final int? formatVersion;

  bool get isApprovedLibraryCard => state == 'library';

  PackCardDescriptor withSeriesTotal(int total) => PackCardDescriptor(
        id: id,
        state: state,
        title: title,
        localizedTitles: localizedTitles,
        topic: topic,
        languages: languages,
        minAge: minAge,
        maxAge: maxAge,
        estimatedSeconds: estimatedSeconds,
        minAppVersion: minAppVersion,
        seriesId: seriesId,
        seriesIndex: seriesIndex,
        seriesTotal: total,
        bundlePath: bundlePath,
        sizeBytes: sizeBytes,
        sha256: sha256,
        checksum: checksum,
        packId: packId,
        difficultyLevel: difficultyLevel,
        ladderRungId: ladderRungId,
        ladderLevel: ladderLevel,
        ladderNeeds: ladderNeeds,
        ageSet: ageSet,
        ageSource: ageSource,
        mechanic: mechanic,
        family: family,
        graduationKey: graduationKey,
        formatVersion: formatVersion,
      );

  static String validateSafeCardId(String id) {
    final clean = id.trim();
    if (clean.isEmpty || !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(clean)) {
      throw FormatException('Invalid pack card id: $id');
    }
    return clean;
  }

  LearningCard toLearningCard() {
    return LearningCard(
      id: id,
      title: title,
      topic: topic,
      languages: languages,
      minAge: minAge,
      maxAge: maxAge,
      status: isApprovedLibraryCard
          ? CardReviewStatus.reviewed
          : CardReviewStatus.draft,
      source: CardSourceBucket.library,
      seriesId: seriesId,
      seriesOrder: seriesIndex,
      seriesTotal: seriesTotal,
      estimatedSeconds: estimatedSeconds,
      packId: packId,
      sha256: sha256.isNotEmpty ? sha256 : null,
      minAppVersion: minAppVersion,
      localizedTitles: localizedTitles,
      difficultyLevel: difficultyLevel,
      ladderRungId: ladderRungId,
      ladderLevel: ladderLevel,
      ladderNeeds: ladderNeeds,
      ageSet: ageSet,
      ageSource: ageSource,
      mechanic: mechanic,
      family: family,
      graduationKey: graduationKey,
      formatVersion: formatVersion,
    );
  }

  factory PackCardDescriptor.fromJson(
    Map<String, dynamic> json, {
    String defaultPackId = '',
  }) {
    final id = validateSafeCardId((json['id'] ?? '').toString());
    final bundlePath = (json['bundle_path'] ?? '').toString();
    LibraryPackSummary.validateSafeRelativePath(bundlePath);

    final rawTitles = (json['localized_titles'] as Map?) ?? const {};
    final localizedTitles = <String, String>{
      for (final e in rawTitles.entries) e.key.toString(): e.value.toString(),
    };

    String? seriesId = json['series_id']?.toString();
    int? seriesIndex = (json['series_index'] as num?)?.toInt();
    int? seriesTotal = (json['series_total'] as num?)?.toInt();

    final rawSeries = json['series'];
    if (rawSeries is Map) {
      seriesId ??= rawSeries['id']?.toString();
      seriesIndex ??= (rawSeries['order'] as num?)?.toInt() ??
          (rawSeries['index'] as num?)?.toInt();
      seriesTotal ??= (rawSeries['total'] as num?)?.toInt();
    }

    final ladder = LearningCard.parseLadder(json['ladder']);
    final ages = LearningCard.parseAges(json);
    String? clean(Object? raw) {
      final text = raw?.toString().trim();
      return (text == null || text.isEmpty) ? null : text;
    }

    return PackCardDescriptor(
      id: id,
      state: (json['state'] ?? '').toString(),
      title: (json['title'] ?? id).toString(),
      localizedTitles: localizedTitles,
      topic: (json['topic'] ?? 'general').toString(),
      languages: ((json['languages'] as List?) ?? const ['en'])
          .map((e) => e.toString())
          .toList(),
      minAge: ages.min,
      maxAge: ages.max,
      ageSet: ages.ageSet,
      ageSource: clean(json['age_source']),
      mechanic: clean(json['mechanic']),
      family: clean(json['family']),
      graduationKey: clean(json['graduation_key'] ?? json['format']),
      formatVersion: (json['format_version'] as num?)?.toInt(),
      estimatedSeconds: (json['estimated_seconds'] as num?)?.toInt() ?? 60,
      minAppVersion: (json['min_app_version'] ?? '1.0.0').toString(),
      seriesId: (seriesId != null && seriesId.trim().isNotEmpty)
          ? seriesId.trim()
          : null,
      seriesIndex: seriesIndex,
      seriesTotal: seriesTotal,
      bundlePath: bundlePath,
      sizeBytes: (json['size_bytes'] as num?)?.toInt() ?? 0,
      sha256: (json['sha256'] ?? '').toString(),
      checksum: (json['checksum'] ?? '').toString(),
      packId: (json['pack_id'] ?? defaultPackId).toString(),
      difficultyLevel: (json['difficulty_level'] as num?)?.toInt(),
      ladderRungId: ladder.id,
      ladderLevel: ladder.level,
      ladderNeeds: ladder.needs,
    );
  }
}

/// Summary returned after a Bucket 1 library pack sync/buffer refill pass.
class PackSyncReport {
  const PackSyncReport({
    this.fetchedIndex = false,
    this.downloadedCardIds = const [],
    this.skippedDueToOffline = false,
    this.rejectedUnapprovedIds = const [],
    this.failedIds = const {},
    this.cachedUnplayedMinutes = 0,
    this.targetMinutes = 30,
  });

  final bool fetchedIndex;
  final List<String> downloadedCardIds;
  final bool skippedDueToOffline;
  final List<String> rejectedUnapprovedIds;
  final Map<String, String> failedIds;
  final int cachedUnplayedMinutes;
  final int targetMinutes;

  bool get hasErrors => failedIds.isNotEmpty;
}
