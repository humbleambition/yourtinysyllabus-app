import '../../models/learning_card.dart';
import '../../models/taxonomy.dart';
import '../../models/transition_timer_models.dart';
import 'card_recalls.dart';
import 'pack_checks.dart';

/// Optional `graduation_policy` block from `/packs/index.json` (kept disabled
/// until calibrated in `-v2`).
class PackGraduationPolicy {
  const PackGraduationPolicy({
    this.enabled = false,
    this.defaultRepeats = 4,
  });

  final bool enabled;
  final int defaultRepeats;

  static PackGraduationPolicy? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final rawRepeats = raw['default_repeats'];
    return PackGraduationPolicy(
      enabled: raw['enabled'] == true,
      defaultRepeats: rawRepeats is num ? rawRepeats.toInt() : 4,
    );
  }
}

/// Optional `ladder_map` block from `/packs/index.json`.
class PackLadderMap {
  const PackLadderMap({
    this.version = 1,
    this.cardToRung = const {},
  });

  final int version;
  final Map<String, String> cardToRung;

  static PackLadderMap? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final rawMap = raw['card_to_rung'];
    final mapped = <String, String>{};
    if (rawMap is Map) {
      for (final e in rawMap.entries) {
        final k = e.key.toString().trim();
        final v = e.value.toString().trim();
        if (k.isNotEmpty && v.isNotEmpty) {
          mapped[k] = v;
        }
      }
    }
    return PackLadderMap(
      version: (raw['version'] as num?)?.toInt() ?? 1,
      cardToRung: mapped,
    );
  }
}

/// Top-level `/packs/index.json` served read-only from our VPS.
class LibraryPackIndex {
  const LibraryPackIndex({
    this.schemaVersion = 1,
    required this.generatedAt,
    required this.baseUrl,
    this.packs = const [],
    this.recalls = const [],
    this.graduationPolicy,
    this.ladderMap,
    this.taxonomy,
  });

  final int schemaVersion;
  final DateTime generatedAt;
  final String baseUrl;
  final List<LibraryPackSummary> packs;

  /// The recall list (A-RECALL-1): cards pulled for a serious safety, legal or
  /// COPPA reason. Not the way to retire a card; that is losing `library`.
  final List<CardRecall> recalls;

  /// Optional `-v2` graduation policy metadata (`enabled: false` by default).
  final PackGraduationPolicy? graduationPolicy;

  /// Optional `-v2` versioned `ladder_map` (`card_id -> rung_id`).
  final PackLadderMap? ladderMap;

  /// Optional `-v2` two-axis taxonomy block (`topics[]` + `game_types[]` and
  /// `/packs/tiles/` animated WebP / static poster metadata).
  final PackTaxonomy? taxonomy;

  /// Refuses (throws) an index that is not a version 1 pack list, so an error
  /// page or a wrong file is never read as "no packs".
  factory LibraryPackIndex.fromJson(Map<String, dynamic> json) {
    final rawPacks = _requiredObjects(json, 'packs');
    return LibraryPackIndex(
      schemaVersion: (json['schema_version'] as num?)?.toInt() ?? 1,
      generatedAt: DateTime.tryParse((json['generated_at'] ?? '').toString()) ??
          DateTime.now().toUtc(),
      baseUrl: (json['base_url'] ?? 'https://yourtinysyllabus.app/packs')
          .toString(),
      packs: rawPacks.map(LibraryPackSummary.fromJson).toList(),
      recalls: CardRecall.parseList(json['recalls']),
      graduationPolicy:
          PackGraduationPolicy.tryFromJson(json['graduation_policy']),
      ladderMap: PackLadderMap.tryFromJson(json['ladder_map']),
      taxonomy: PackTaxonomy.tryFromJson(json['taxonomy']),
    );
  }
}

/// The list of objects under [key] in a version 1 pack file; throws when the
/// file is another version or the list is missing or malformed.
List<Map<String, dynamic>> _requiredObjects(
  Map<String, dynamic> json,
  String key,
) {
  final version = json['schema_version'];
  if (version != null && version != 1) {
    throw FormatException('Unsupported pack schema_version: $version');
  }
  final raw = json[key];
  if (raw is! List || raw.any((e) => e is! Map<String, dynamic>)) {
    throw FormatException('Pack file has no valid "$key" list');
  }
  return raw.cast<Map<String, dynamic>>();
}

/// Entry inside `/packs/index.json` describing one versioned pack manifest.
class LibraryPackSummary {
  const LibraryPackSummary({
    required this.packId,
    required this.version,
    required this.title,
    required this.topic,
    this.family,
    this.excludeFromNormalFeed = false,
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
  final String? family;
  final bool excludeFromNormalFeed;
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
        // No scheme, query, escape or `//`: a pack may only name files inside
        // its own source, never another host.
        trimmed.contains('//') ||
        trimmed.contains(RegExp(r'[\\:?#%\s]'))) {
      throw FormatException('Invalid pack relative path: $path');
    }
  }

  factory LibraryPackSummary.fromJson(Map<String, dynamic> json) {
    final manifestPath = (json['manifest_path'] ?? '').toString();
    validateSafeRelativePath(manifestPath);
    final packId = (json['pack_id'] ?? '').toString();
    final rawFamily = json['family']?.toString().trim();
    return LibraryPackSummary(
      packId: packId,
      version: (json['version'] as num?)?.toInt() ?? 1,
      title: (json['title'] ?? '').toString(),
      topic: (json['topic'] ?? 'general').toString(),
      family: (rawFamily == null || rawFamily.isEmpty) ? null : rawFamily,
      excludeFromNormalFeed: json['exclude_from_normal_feed'] == true ||
          packId == 'lib_transition_v1',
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
    this.excludeFromNormalFeed = false,
    this.cards = const [],
    this.refused = const {},
  });

  final int schemaVersion;
  final String packId;
  final int version;
  final String minAppVersion;
  final DateTime generatedAt;
  final bool excludeFromNormalFeed;
  final List<PackCardDescriptor> cards;

  /// Approved cards left out of [cards] because their ages or series fields are
  /// wrong: card id to reason (see [refusedPackCards]).
  final Map<String, String> refused;

  factory LibraryPackManifest.fromJson(Map<String, dynamic> json) {
    final packId = (json['pack_id'] ?? '').toString();
    if (packId.isEmpty) {
      throw const FormatException('Pack manifest has no pack_id');
    }
    final excludePack = json['exclude_from_normal_feed'] == true ||
        packId == 'lib_transition_v1';
    final rawCards = _requiredObjects(json, 'cards');
    final refused = refusedPackCards(rawCards);
    return LibraryPackManifest(
      schemaVersion: (json['schema_version'] as num?)?.toInt() ?? 1,
      packId: packId,
      version: (json['version'] as num?)?.toInt() ?? 1,
      minAppVersion: (json['min_app_version'] ?? '1.0.0').toString(),
      generatedAt: DateTime.tryParse((json['generated_at'] ?? '').toString()) ??
          DateTime.now().toUtc(),
      excludeFromNormalFeed: excludePack,
      refused: refused,
      cards: fillMissingSeriesTotals(rawCards
          .where((c) => !refused.containsKey(c['id'].toString()))
          .map((c) => PackCardDescriptor.fromJson(
                c,
                defaultPackId: packId,
                packExcludeFromNormalFeed: excludePack,
              ))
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
    this.topics = const [],
    this.gameTypes = const [],
    this.primaryTopic,
    this.interactiveGestures = const [],
    this.graduationKey,
    this.formatVersion,
    this.transitionCategory,
    this.transitionModes = const [],
    this.transitionRole,
    this.excludeFromNormalFeed = false,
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
  final List<String> topics;
  final List<String> gameTypes;
  final String? primaryTopic;
  final List<String> interactiveGestures;
  final String? graduationKey;
  final int? formatVersion;
  final TransitionCategory? transitionCategory;
  final List<TransitionCategory> transitionModes;
  final TransitionCardRole? transitionRole;
  final bool excludeFromNormalFeed;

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
        topics: topics,
        gameTypes: gameTypes,
        primaryTopic: primaryTopic,
        interactiveGestures: interactiveGestures,
        graduationKey: graduationKey,
        formatVersion: formatVersion,
        transitionCategory: transitionCategory,
        transitionModes: transitionModes,
        transitionRole: transitionRole,
        excludeFromNormalFeed: excludeFromNormalFeed,
      );

  static List<String> _parseStringList(Object? raw) {
    if (raw is! List) return const [];
    final out = <String>[];
    for (final entry in raw) {
      final value = entry?.toString().trim() ?? '';
      if (value.isNotEmpty && !out.contains(value)) {
        out.add(value);
      }
    }
    return out;
  }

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
      topics: topics,
      gameTypes: gameTypes,
      primaryTopic: primaryTopic,
      interactiveGestures: interactiveGestures,
      graduationKey: graduationKey,
      formatVersion: formatVersion,
      transitionCategory: transitionCategory,
      transitionModes: transitionModes,
      transitionRole: transitionRole,
      excludeFromNormalFeed: excludeFromNormalFeed,
    );
  }

  factory PackCardDescriptor.fromJson(
    Map<String, dynamic> json, {
    String defaultPackId = '',
    bool packExcludeFromNormalFeed = false,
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
    final transitionMeta = TransitionCardMetadata.parseFromJson(json);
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
      topics: _parseStringList(json['topics']),
      gameTypes: _parseStringList(json['game_types'] ?? json['gameTypes']),
      primaryTopic: clean(json['primary_topic'] ?? json['primaryTopic']) ??
          _parseStringList(json['topics']).firstOrNull,
      interactiveGestures: _parseStringList(
        json['interactive_gestures'] ?? json['interactiveGestures'],
      ),
      graduationKey: clean(json['graduation_key'] ?? json['format']),
      formatVersion: (json['format_version'] as num?)?.toInt(),
      estimatedSeconds: transitionMeta.estimatedDurationSec ??
          LearningCard.defaultEstimatedDurationSec,
      transitionCategory: transitionMeta.transition,
      transitionModes: transitionMeta.transitionModes,
      transitionRole: transitionMeta.role,
      excludeFromNormalFeed: transitionMeta.excludeFromNormalFeed ||
          packExcludeFromNormalFeed ||
          ((json['pack_id'] ?? defaultPackId).toString() ==
              'lib_transition_v1'),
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
    this.skippedLocalOnly = false,
    this.rejectedUnapprovedIds = const [],
    this.refusedCards = const {},
    this.failedIds = const {},
    this.cachedUnplayedMinutes = 0,
    this.targetMinutes = 30,
    this.recalledCardIds = const [],
    this.restoredCardIds = const [],
  });

  final bool fetchedIndex;
  final List<String> downloadedCardIds;
  final bool skippedDueToOffline;

  /// The source is set to bundled/local, or its address was refused (then
  /// [failedIds] says why under `source`). No network call was made.
  final bool skippedLocalOnly;
  final List<String> rejectedUnapprovedIds;

  /// Approved cards refused for bad ages or series fields: id to reason.
  final Map<String, String> refusedCards;
  final Map<String, String> failedIds;
  final int cachedUnplayedMinutes;
  final int targetMinutes;

  /// Cards this pass took out of the feed because the recall list names them.
  final List<String> recalledCardIds;

  /// Cards whose recall was lifted and whose saved copy is playing again.
  final List<String> restoredCardIds;

  bool get hasErrors => failedIds.isNotEmpty;
}
