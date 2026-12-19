enum CardReviewStatus { draft, reviewed, archived }

enum CardSourceBucket { library, parentStudio, bundledSample }

enum FamilyCardApprovalStatus { approved, pendingReview, archived }

/// Metadata for a single interactive HTML5 learning card.
class LearningCard {
  const LearningCard({
    required this.id,
    required this.title,
    required this.topic,
    required this.languages,
    required this.minAge,
    required this.maxAge,
    this.status = CardReviewStatus.reviewed,
    this.source = CardSourceBucket.library,
    this.seriesId,
    this.seriesOrder,
    this.seriesTotal,
    this.estimatedSeconds = 60,
    this.packId,
    this.sha256,
    this.bundleFolder,
    this.minAppVersion = '1.0.0',
    this.localizedTitles = const {},
    this.recipientProfileIds = const [],
    this.familyApprovalStatus = FamilyCardApprovalStatus.approved,
    this.receivedAt,
    this.playedCount = 0,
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
  final String title;
  final String topic;
  final List<String> languages;
  final int minAge;
  final int maxAge;
  final CardReviewStatus status;
  final CardSourceBucket source;

  /// Optional ordered series grouping (e.g. `counting_1_to_5`, order 1, 2, 3).
  final String? seriesId;
  final int? seriesOrder;
  final int? seriesTotal;
  final int estimatedSeconds;
  final String? packId;
  final String? sha256;

  /// Asset folder name when [source] is [CardSourceBucket.bundledSample].
  final String? bundleFolder;

  final String minAppVersion;
  final Map<String, String> localizedTitles;

  /// Recipient Kid Profile IDs for [CardSourceBucket.parentStudio] cards.
  /// Empty or containing `'all'` means visible to all kids.
  final List<String> recipientProfileIds;

  final FamilyCardApprovalStatus familyApprovalStatus;
  final DateTime? receivedAt;
  final int playedCount;

  /// Library difficulty 1–4 from the content ledger (`difficulty_level`,
  /// G-LEVEL-1): 1 first taps, 2 one choice/action, 3 memory/order/counting,
  /// 4 reading and route puzzles. Null when the card does not say.
  final int? difficultyLevel;

  /// Stable ladder rung id (`ladder.id`, e.g. `cow-milk`).
  final String? ladderRungId;

  /// Rung level 2–8: the age the rung suits (`ladder.level`).
  final int? ladderLevel;

  /// Rung ids that must be seen first (`ladder.needs`, T-LADDER-1).
  final List<String> ladderNeeds;

  /// Exported age set (`age_set`, content G-AGESET-1): the whole years this
  /// card suits, ascending and next to each other, e.g. `[3, 4, 5]`. Null on
  /// a legacy card that only says `min_age` / `max_age` / `age_range`; use
  /// [ages], which covers both.
  final List<int>? ageSet;

  /// Who set [ageSet] (`age_source`: baseline, prereq_floor, learned, jen).
  final String? ageSource;

  /// Main interaction (`mechanic`: tap, drag, trace, ...). Library cards only.
  final String? mechanic;

  /// Format family (`family`: math, nature, read-en, ...). Library cards only.
  final String? family;

  /// Template the repeat cap counts by (`graduation_key`, the card's format).
  final String? graduationKey;

  /// Template version (`format_version`); a new one restarts the repeat count.
  final int? formatVersion;

  bool get hasLadderRung => ladderRungId != null && ladderRungId!.isNotEmpty;

  /// The ages this card suits, ascending: [ageSet] when the card carries one,
  /// otherwise every year from [minAge] to [maxAge].
  List<int> get ages => ageSet ?? [for (var a = minAge; a <= maxAge; a++) a];

  /// Whether a child of [age] whole years is inside this card's ages.
  bool suitsAge(int age) =>
      ageSet != null ? ageSet!.contains(age) : age >= minAge && age <= maxAge;

  /// Reads an exported age set: a list of whole years. Returns them ascending
  /// without repeats, or null when [raw] is not a list of whole numbers or is
  /// empty. It does not judge gaps; see [isContiguous].
  static List<int>? parseAgeSet(Object? raw) {
    if (raw is! List || raw.isEmpty) return null;
    final out = <int>{};
    for (final v in raw) {
      if (v is! num || v != v.roundToDouble() || v < 0) return null;
      out.add(v.toInt());
    }
    return out.toList()..sort();
  }

  /// True when [ascending] has no gap (`[3, 4, 5]`, not `[2, 5]`).
  static bool isContiguous(List<int> ascending) {
    for (var i = 1; i < ascending.length; i++) {
      if (ascending[i] != ascending[i - 1] + 1) return false;
    }
    return ascending.isNotEmpty;
  }

  /// Works out a card's ages from its JSON, newest contract first:
  /// 1. `age_set` (also `ageSet`, `age_tuple`, `ages`): used when it is a
  ///    list of whole years with no gap. The legacy fields then follow from it.
  /// 2. `min_age` / `max_age` (also `minAge` / `maxAge`), then `age_range`.
  /// 3. A set with a gap and no legacy fields: its lowest to highest year.
  /// 4. Nothing readable: 2 to 8.
  /// `ageSet` in the result is null unless rule 1 applied.
  static ({int min, int max, List<int>? ageSet}) parseAges(
    Map<String, dynamic> json,
  ) {
    final rawSet = parseAgeSet(
      json['age_set'] ?? json['ageSet'] ?? json['age_tuple'] ?? json['ages'],
    );
    if (rawSet != null && isContiguous(rawSet)) {
      return (min: rawSet.first, max: rawSet.last, ageSet: rawSet);
    }
    final range = parseAgeRange(json['age_range'] ?? json['ageRange']);
    final lo =
        (json['minAge'] as num?)?.toInt() ??
        (json['min_age'] as num?)?.toInt() ??
        range?.$1 ??
        rawSet?.first ??
        2;
    final hi =
        (json['maxAge'] as num?)?.toInt() ??
        (json['max_age'] as num?)?.toInt() ??
        range?.$2 ??
        rawSet?.last ??
        8;
    return (min: lo, max: hi, ageSet: null);
  }

  /// Parses an `age_range` string such as `3-5`, `5–8` or `5+` into
  /// `(min, max)`. Returns null when it cannot be read.
  static (int, int)? parseAgeRange(Object? raw) {
    if (raw == null) return null;
    final text = raw.toString().trim();
    final plus = RegExp(r'^(\d+)\s*\+$').firstMatch(text);
    if (plus != null) {
      return (int.parse(plus.group(1)!), 8);
    }
    final range = RegExp(r'^(\d+)\s*[-–]\s*(\d+)$').firstMatch(text);
    if (range == null) return null;
    final lo = int.parse(range.group(1)!);
    final hi = int.parse(range.group(2)!);
    return lo <= hi ? (lo, hi) : null;
  }

  /// Reads a `ladder` object `{id, level, needs}` (the content format).
  static ({String? id, int? level, List<String> needs}) parseLadder(
    Object? raw,
  ) {
    if (raw is! Map) return (id: null, level: null, needs: const []);
    final id = raw['id']?.toString().trim();
    final level = (raw['level'] as num?)?.toInt();
    final needs = ((raw['needs'] as List?) ?? const [])
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toList();
    return (
      id: (id == null || id.isEmpty) ? null : id,
      level: level,
      needs: needs,
    );
  }

  bool isVisibleToProfile(String profileId) {
    if (source != CardSourceBucket.parentStudio) return true;
    if (recipientProfileIds.isEmpty || recipientProfileIds.contains('all')) {
      return true;
    }
    return recipientProfileIds.contains(profileId);
  }

  bool get isEligibleForFeed {
    if (source == CardSourceBucket.parentStudio) {
      return familyApprovalStatus == FamilyCardApprovalStatus.approved;
    }
    return status == CardReviewStatus.reviewed;
  }

  String titleForLanguage(String lang) => localizedTitles[lang] ?? title;

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'topic': topic,
    'languages': languages,
    'minAge': minAge,
    'maxAge': maxAge,
    'status': status.name,
    'source': source.name,
    if (seriesId != null) 'seriesId': seriesId,
    if (seriesOrder != null) 'seriesOrder': seriesOrder,
    if (seriesTotal != null) 'seriesTotal': seriesTotal,
    'estimatedSeconds': estimatedSeconds,
    if (packId != null) 'packId': packId,
    if (sha256 != null) 'sha256': sha256,
    if (bundleFolder != null) 'bundleFolder': bundleFolder,
    'minAppVersion': minAppVersion,
    if (localizedTitles.isNotEmpty) 'localizedTitles': localizedTitles,
    if (recipientProfileIds.isNotEmpty)
      'recipientProfileIds': recipientProfileIds,
    'familyApprovalStatus': familyApprovalStatus.name,
    if (receivedAt != null) 'receivedAt': receivedAt!.toIso8601String(),
    'playedCount': playedCount,
    if (difficultyLevel != null) 'difficultyLevel': difficultyLevel,
    if (hasLadderRung)
      'ladder': {
        'id': ladderRungId,
        if (ladderLevel != null) 'level': ladderLevel,
        'needs': ladderNeeds,
      },
    if (ageSet != null) 'ageSet': ageSet,
    if (ageSource != null) 'ageSource': ageSource,
    if (mechanic != null) 'mechanic': mechanic,
    if (family != null) 'family': family,
    if (graduationKey != null) 'graduationKey': graduationKey,
    if (formatVersion != null) 'formatVersion': formatVersion,
  };

  factory LearningCard.fromJson(Map<String, dynamic> json) {
    final rawSource = (json['source'] ?? 'library').toString();
    final source = CardSourceBucket.values.firstWhere(
      (e) => e.name == rawSource,
      orElse: () => CardSourceBucket.library,
    );
    final CardReviewStatus status;
    if (json.containsKey('state')) {
      final rawState = json['state']?.toString().trim() ?? '';
      status = switch (rawState) {
        'library' => CardReviewStatus.reviewed,
        'archived' || 'trashed' || 'replaced' => CardReviewStatus.archived,
        _ => CardReviewStatus.draft,
      };
    } else if (json.containsKey('status')) {
      final rawStatus = json['status']?.toString().trim() ?? '';
      status = CardReviewStatus.values.firstWhere(
        (e) => e.name == rawStatus,
        orElse: () => CardReviewStatus.draft,
      );
    } else {
      // Fail closed (A-APPROVE-1): a card with neither `state` nor `status`
      // is a draft. Only the core samples built into the app may omit both;
      // they are compiled in as [bundledSamples] and checked by tests.
      status = source == CardSourceBucket.bundledSample
          ? CardReviewStatus.reviewed
          : CardReviewStatus.draft;
    }
    final FamilyCardApprovalStatus approval;
    if (json.containsKey('familyApprovalStatus')) {
      final rawApproval = json['familyApprovalStatus']?.toString().trim() ?? '';
      approval = FamilyCardApprovalStatus.values.firstWhere(
        (e) => e.name == rawApproval,
        orElse: () => FamilyCardApprovalStatus.pendingReview,
      );
    } else {
      approval = FamilyCardApprovalStatus.approved;
    }

    final rawTitles =
        (json['localizedTitles'] as Map?) ??
        (json['localized_titles'] as Map?) ??
        const {};
    final localizedTitles = <String, String>{
      for (final e in rawTitles.entries) e.key.toString(): e.value.toString(),
    };

    final ladder = parseLadder(json['ladder']);
    final ages = parseAges(json);
    final rawSeries = json['series'];
    final series = rawSeries is Map ? rawSeries : const {};

    return LearningCard(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      topic: (json['topic'] ?? 'general').toString(),
      languages: ((json['languages'] as List?) ?? const ['en'])
          .map((e) => e.toString())
          .toList(),
      minAge: ages.min,
      maxAge: ages.max,
      ageSet: ages.ageSet,
      ageSource: (json['ageSource'] ?? json['age_source'])?.toString(),
      mechanic: _cleanString(json['mechanic']),
      family: _cleanString(json['family']),
      graduationKey: _cleanString(
        json['graduationKey'] ?? json['graduation_key'] ?? json['format'],
      ),
      formatVersion:
          (json['formatVersion'] as num?)?.toInt() ??
          (json['format_version'] as num?)?.toInt(),
      status: status,
      source: source,
      seriesId: _cleanString(
        json['seriesId'] ?? json['series_id'] ?? series['id'],
      ),
      seriesOrder:
          (json['seriesOrder'] as num?)?.toInt() ??
          (json['series_index'] as num?)?.toInt() ??
          (series['order'] as num?)?.toInt() ??
          (series['index'] as num?)?.toInt(),
      seriesTotal:
          (json['seriesTotal'] as num?)?.toInt() ??
          (json['series_total'] as num?)?.toInt() ??
          (series['total'] as num?)?.toInt(),
      estimatedSeconds:
          (json['estimatedSeconds'] as num?)?.toInt() ??
          (json['estimated_seconds'] as num?)?.toInt() ??
          60,
      packId: (json['packId'] ?? json['pack_id'])?.toString(),
      sha256: json['sha256']?.toString(),
      bundleFolder: json['bundleFolder']?.toString(),
      minAppVersion:
          (json['minAppVersion'] ?? json['min_app_version'] ?? '1.0.0')
              .toString(),
      localizedTitles: localizedTitles,
      recipientProfileIds: ((json['recipientProfileIds'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      familyApprovalStatus: approval,
      receivedAt: json['receivedAt'] != null
          ? DateTime.tryParse(json['receivedAt'].toString())
          : null,
      playedCount: (json['playedCount'] as num?)?.toInt() ?? 0,
      difficultyLevel:
          (json['difficultyLevel'] as num?)?.toInt() ??
          (json['difficulty_level'] as num?)?.toInt(),
      ladderRungId: ladder.id,
      ladderLevel: ladder.level,
      ladderNeeds: ladder.needs,
    );
  }

  static String? _cleanString(Object? raw) {
    final text = raw?.toString().trim();
    return (text == null || text.isEmpty) ? null : text;
  }

  /// Built-in 4 playable sample cards bundled in `assets/sample_cards/`.
  static const List<LearningCard> bundledSamples = [
    LearningCard(
      id: 'card_en_colors',
      title: 'Tap the Blue Circle',
      topic: 'colors',
      languages: ['en'],
      minAge: 2,
      maxAge: 8,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      bundleFolder: 'card_en_colors',
    ),
    LearningCard(
      id: 'card_zhtw_animals',
      title: '哪一隻是貓咪？',
      topic: 'animals',
      languages: ['zh-TW'],
      minAge: 2,
      maxAge: 8,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      bundleFolder: 'card_zhtw_animals',
    ),
    LearningCard(
      id: 'card_es_numbers',
      title: '¿Cuántas manzanas hay?',
      topic: 'numbers',
      languages: ['es'],
      minAge: 2,
      maxAge: 8,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      bundleFolder: 'card_es_numbers',
    ),
    LearningCard(
      id: 'card_drag_star',
      title: 'Drag the Star to the Moon',
      topic: 'motor_skills',
      languages: ['en', 'zh-TW', 'es'],
      minAge: 2,
      maxAge: 8,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      bundleFolder: 'card_drag_star',
      localizedTitles: {
        'en': 'Drag the Star to the Moon',
        'zh-TW': '把星星拖到月亮旁邊',
        'es': 'Arrastra la estrella a la luna',
      },
    ),
  ];
}
