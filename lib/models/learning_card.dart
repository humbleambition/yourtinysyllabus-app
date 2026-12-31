import 'taxonomy.dart';
import 'transition_timer_models.dart';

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
    this.estimatedSeconds = defaultEstimatedDurationSec,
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

  static const int defaultEstimatedDurationSec = 60;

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

  /// Two-axis `-v2` canonical topics (`topics[]`), e.g. `['how_things_work']`.
  final List<String> topics;

  /// Two-axis `-v2` canonical game types (`game_types[]`), e.g. `['memory']`.
  final List<String> gameTypes;

  /// Primary canonical topic (`primary_topic`, normally `topics.first`).
  final String? primaryTopic;

  /// Declared interactive gestures from `-v2` (`interactive_gestures[]`).
  final List<String> interactiveGestures;

  /// Template the repeat cap counts by (`graduation_key`, the card's format).
  final String? graduationKey;

  /// Template version (`format_version`); a new one restarts the repeat count.
  final int? formatVersion;

  /// Optional `-v2` transition category (`transition`: bedtime, mealtime, etc.).
  final TransitionCategory? transitionCategory;

  /// Optional `-v2` transition mode list (`transition_modes`).
  final List<TransitionCategory> transitionModes;

  /// Optional `-v2` transition role (`role` / `transition_role`: `wind_down` | `goodbye`).
  final TransitionCardRole? transitionRole;

  /// Explicitly marks a card as excluded from the normal feed (e.g. transition
  /// bank cards in `lib_transition_v1`).
  final bool excludeFromNormalFeed;

  bool get isTransitionCard =>
      transitionRole != null || transitionModes.isNotEmpty;

  bool get isExcludedFromNormalFeed =>
      excludeFromNormalFeed ||
      isTransitionCard ||
      packId == 'lib_transition_v1';

  bool matchesTransitionCategory(TransitionCategory category) =>
      transitionModes.contains(category) || transitionCategory == category;

  bool get matchesAnyTransitionCategory =>
      transitionModes.contains(TransitionCategory.generalBreak) ||
      transitionCategory == TransitionCategory.generalBreak ||
      (transitionModes.isEmpty && transitionCategory == null);

  /// Safe positive duration estimate in seconds for clock-time budgeting.
  int get estimatedDurationSec =>
      estimatedSeconds > 0 ? estimatedSeconds : defaultEstimatedDurationSec;

  bool get hasLadderRung => ladderRungId != null && ladderRungId!.isNotEmpty;

  /// Whether this card matches a single topic filter key (either canonical
  /// `-v2` topic ID or legacy topic ID). When [topics] is populated, canonical
  /// filters check ONLY [topics] so mechanical cards in `how_things_work` never
  /// leak into `nature`.
  bool matchesTopic(String filter) {
    final clean = filter.trim();
    if (clean.isEmpty) return true;
    if (topics.isNotEmpty) {
      if (PackTaxonomy.allTopicIds.contains(clean)) {
        return topics.contains(clean);
      }
      if (topic == clean) return true;
      final mapped = PackTaxonomy.defaultLegacyTopicMap[clean];
      if (mapped != null) return topics.any(mapped.contains);
      return false;
    }
    if (topic == clean || primaryTopic == clean) return true;
    if (PackTaxonomy.allTopicIds.contains(clean)) {
      if (family == 'machines') return clean == 'how_things_work';
      final mapped = PackTaxonomy.defaultLegacyTopicMap[topic];
      return mapped != null && mapped.contains(clean);
    }
    return false;
  }

  /// Whether this card matches a canonical `-v2` game type filter key.
  bool matchesGameType(String gameTypeFilter) {
    final clean = gameTypeFilter.trim();
    if (clean.isEmpty) return true;
    return gameTypes.contains(clean);
  }

  /// Whether the parent's [enabledTopics] set allows this card to play.
  bool isEnabledForTopics(Set<String> enabledTopics) {
    if (topics.isNotEmpty) {
      if (topics.any(enabledTopics.contains)) return true;
      // Backward compatibility for saved profiles that only contain legacy keys.
      final hasAnyCanonicalToggle =
          enabledTopics.any(PackTaxonomy.v2OnlyTopicIds.contains);
      if (!hasAnyCanonicalToggle) {
        if (enabledTopics.contains(topic)) return true;
        final mappedLegacy = PackTaxonomy.defaultLegacyTopicMap[topic];
        if (mappedLegacy != null && mappedLegacy.any(topics.contains)) {
          return enabledTopics.contains(topic);
        }
      }
      return false;
    }
    if (enabledTopics.contains(topic)) return true;
    if (primaryTopic != null && enabledTopics.contains(primaryTopic)) {
      return true;
    }
    if (family == 'machines' && enabledTopics.contains('how_things_work')) {
      return true;
    }
    final mapped = PackTaxonomy.defaultLegacyTopicMap[topic];
    if (mapped != null && mapped.any(enabledTopics.contains)) {
      return true;
    }
    return false;
  }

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
    if (topics.isNotEmpty) 'topics': topics,
    if (gameTypes.isNotEmpty) 'game_types': gameTypes,
    if (primaryTopic != null) 'primary_topic': primaryTopic,
    if (interactiveGestures.isNotEmpty)
      'interactive_gestures': interactiveGestures,
    if (graduationKey != null) 'graduationKey': graduationKey,
    if (formatVersion != null) 'formatVersion': formatVersion,
    if (transitionCategory != null) 'transition': transitionCategory!.wireName,
    if (transitionModes.isNotEmpty)
      'transition_modes': [for (final m in transitionModes) m.wireName],
    if (transitionRole != null) ...{
      'role': transitionRole!.wireName,
      'transition_role': transitionRole!.wireName,
    },
    if (isExcludedFromNormalFeed) 'exclude_from_normal_feed': true,
    'estimated_duration_sec': estimatedDurationSec,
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
    final transitionMeta = TransitionCardMetadata.parseFromJson(json);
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
      topics: _cleanStringList(json['topics']),
      gameTypes: _cleanStringList(json['game_types'] ?? json['gameTypes']),
      primaryTopic:
          _cleanString(json['primary_topic'] ?? json['primaryTopic']) ??
              _cleanStringList(json['topics']).firstOrNull,
      interactiveGestures: _cleanStringList(
        json['interactive_gestures'] ?? json['interactiveGestures'],
      ),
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
          transitionMeta.estimatedDurationSec ?? defaultEstimatedDurationSec,
      transitionCategory: transitionMeta.transition,
      transitionModes: transitionMeta.transitionModes,
      transitionRole: transitionMeta.role,
      excludeFromNormalFeed: transitionMeta.excludeFromNormalFeed ||
          ((json['packId'] ?? json['pack_id'])?.toString() ==
              'lib_transition_v1'),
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

  static List<String> _cleanStringList(Object? raw) {
    if (raw is! List) return const [];
    final out = <String>[];
    for (final item in raw) {
      final cleaned = _cleanString(item);
      if (cleaned != null && !out.contains(cleaned)) {
        out.add(cleaned);
      }
    }
    return out;
  }

  /// Built-in 20 curated approved-library demo cards bundled in
  /// `assets/sample_cards/manifest.json` and `assets/sample_cards/cards/*.zip`.
  static const List<LearningCard> bundledSamples = [
    LearningCard(
      id: '72-balloon-liftoff',
      title: 'Balloon Lift-off!',
      topic: 'motor_skills',
      languages: ['en', 'zh-TW', 'es'],
      minAge: 3,
      maxAge: 5,
      ageSet: [3, 4, 5],
      ageSource: 'baseline',
      difficultyLevel: 2,
      estimatedSeconds: 39,
      mechanic: 'tap',
      family: 'play',
      topics: ['everyday_life', 'math'],
      gameTypes: ['puzzle_action', 'counting'],
      primaryTopic: 'everyday_life',
      graduationKey: 'launch',
      formatVersion: 2,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      packId: 'bundled_demo_v1',
      sha256: '9907a1d2b8a4bec733f05895e5cc61e5e288d78d2801ea4c941a6dba07db23c9',
      bundleFolder: '72-balloon-liftoff',
      localizedTitles: {'en': 'Balloon Lift-off!'},
    ),
    LearningCard(
      id: 'ag-yawn-chain',
      title: 'Why Yawns Spread',
      topic: 'nature',
      languages: ['en', 'zh-TW', 'es'],
      minAge: 2,
      maxAge: 4,
      ageSet: [2, 3, 4],
      ageSource: 'baseline',
      difficultyLevel: 1,
      estimatedSeconds: 44,
      mechanic: 'tap',
      family: 'nature',
      topics: ['social_feelings', 'nature'],
      gameTypes: ['facts_explainer'],
      primaryTopic: 'social_feelings',
      graduationKey: 'why_chain',
      formatVersion: 2,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      packId: 'bundled_demo_v1',
      sha256: 'd2bf2a851dcdb25c3889325814d6650c28e762f4789866765bb411e2fdffe7c7',
      bundleFolder: 'ag-yawn-chain',
      localizedTitles: {'en': 'Why Yawns Spread'},
    ),
    LearningCard(
      id: '13-which-one-is',
      title: 'Which One Is It?',
      topic: 'nature',
      languages: ['en', 'zh-TW', 'es'],
      minAge: 2,
      maxAge: 4,
      ageSet: [2, 3, 4],
      ageSource: 'baseline',
      difficultyLevel: 1,
      estimatedSeconds: 60,
      mechanic: 'choose',
      family: 'nature',
      topics: ['everyday_life', 'social_feelings'],
      gameTypes: ['puzzle_action'],
      primaryTopic: 'everyday_life',
      graduationKey: 'which_one_is',
      formatVersion: 4,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      packId: 'bundled_demo_v1',
      sha256: 'da6e7c84fa4d352ecabc30187a60abdbaa4b230cee51d48e498524d0a2e59182',
      bundleFolder: '13-which-one-is',
      localizedTitles: {'en': 'Which One Is It?'},
    ),
    LearningCard(
      id: '77-find-the-mom',
      title: 'Who Is My Mommy?',
      topic: 'nature',
      languages: ['en', 'zh-TW', 'es'],
      minAge: 3,
      maxAge: 5,
      ageSet: [3, 4, 5],
      ageSource: 'baseline',
      difficultyLevel: 2,
      estimatedSeconds: 40,
      mechanic: 'drag',
      family: 'nature',
      topics: ['nature'],
      gameTypes: ['matching'],
      primaryTopic: 'nature',
      graduationKey: 'drag_match',
      formatVersion: 3,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      packId: 'bundled_demo_v1',
      sha256: '2b4f036c0da24da579cc2d797f4b6cea07d81a40fea112d830b4da6cf7afa93e',
      bundleFolder: '77-find-the-mom',
      localizedTitles: {'en': 'Who Is My Mommy?'},
    ),
    LearningCard(
      id: '16-shoes-on',
      title: 'Shoes On!',
      topic: 'motor_skills',
      languages: ['en', 'zh-TW', 'es'],
      minAge: 3,
      maxAge: 5,
      ageSet: [3, 4, 5],
      ageSource: 'baseline',
      difficultyLevel: 2,
      estimatedSeconds: 42,
      mechanic: 'swipe',
      family: 'care',
      topics: ['everyday_life'],
      gameTypes: ['puzzle_action'],
      primaryTopic: 'everyday_life',
      graduationKey: 'dress_steps',
      formatVersion: 3,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      packId: 'bundled_demo_v1',
      sha256: '80b4267613c89a6a340f126f3204026735c3de33f14dccd6ace2a8fd49764117',
      bundleFolder: '16-shoes-on',
      localizedTitles: {'en': 'Shoes On!'},
    ),
    LearningCard(
      id: '67-gear-train',
      title: 'The Missing Gear',
      topic: 'nature',
      languages: ['en', 'zh-TW', 'es'],
      minAge: 3,
      maxAge: 5,
      ageSet: [3, 4, 5],
      ageSource: 'baseline',
      difficultyLevel: 2,
      estimatedSeconds: 42,
      mechanic: 'crank',
      family: 'machines',
      topics: ['how_things_work'],
      gameTypes: ['puzzle_action'],
      primaryTopic: 'how_things_work',
      graduationKey: 'gear_train_crank',
      formatVersion: 1,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      packId: 'bundled_demo_v1',
      sha256: '35d55811f8392fd22bf7020a98d3208fd9739edd0e54f70b9b0860fe5bf02542',
      bundleFolder: '67-gear-train',
      localizedTitles: {'en': 'The Missing Gear'},
    ),
    LearningCard(
      id: '54-bus-hop',
      title: 'The Bus Hop',
      topic: 'numbers',
      languages: ['en', 'zh-TW', 'es'],
      minAge: 3,
      maxAge: 5,
      ageSet: [3, 4, 5],
      ageSource: 'baseline',
      difficultyLevel: 2,
      estimatedSeconds: 60,
      mechanic: 'tap',
      family: 'math',
      topics: ['math'],
      gameTypes: ['basic_arithmetic'],
      primaryTopic: 'math',
      graduationKey: 'bus_hop_combine',
      formatVersion: 1,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      packId: 'bundled_demo_v1',
      sha256: '7df0559de5ecfa7daea93604a8e1b08804f2dfe1ce336755397328c7af4aa93d',
      bundleFolder: '54-bus-hop',
      ladderRungId: 'math-bus-hop-combine',
      ladderLevel: 5,
      ladderNeeds: [],
      localizedTitles: {'en': 'The Bus Hop'},
    ),
    LearningCard(
      id: '29-light-candle',
      title: 'A Candle in the Dark',
      topic: 'nature',
      languages: ['en', 'zh-TW', 'es'],
      minAge: 3,
      maxAge: 5,
      ageSet: [3, 4, 5],
      ageSource: 'baseline',
      difficultyLevel: 2,
      estimatedSeconds: 41,
      mechanic: 'tap',
      family: 'machines',
      topics: ['how_things_work'],
      gameTypes: ['facts_explainer'],
      primaryTopic: 'how_things_work',
      graduationKey: 'evolution_spot_diff',
      formatVersion: 1,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      packId: 'bundled_demo_v1',
      sha256: 'd711e942c94a8331856d3c23274e819e6d21337e8a6d9dcdc014111a727f51c7',
      bundleFolder: '29-light-candle',
      seriesId: 'how_lights_changed',
      seriesOrder: 1,
      seriesTotal: 4,
      localizedTitles: {'en': 'A Candle in the Dark'},
    ),
    LearningCard(
      id: '30-light-lantern',
      title: 'What Changed? The Lantern',
      topic: 'nature',
      languages: ['en', 'zh-TW', 'es'],
      minAge: 3,
      maxAge: 5,
      ageSet: [3, 4, 5],
      ageSource: 'baseline',
      difficultyLevel: 2,
      estimatedSeconds: 51,
      mechanic: 'tap',
      family: 'machines',
      topics: ['how_things_work'],
      gameTypes: ['facts_explainer'],
      primaryTopic: 'how_things_work',
      graduationKey: 'evolution_spot_diff',
      formatVersion: 1,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      packId: 'bundled_demo_v1',
      sha256: 'b5380f8ba33a672af5db273d678c56f5022ef4c2fa9f4d39f6ea937331f0d0a4',
      bundleFolder: '30-light-lantern',
      seriesId: 'how_lights_changed',
      seriesOrder: 2,
      seriesTotal: 4,
      localizedTitles: {'en': 'What Changed? The Lantern'},
    ),
    LearningCard(
      id: '31-light-switch',
      title: 'What Changed? The Light Switch',
      topic: 'nature',
      languages: ['en', 'zh-TW', 'es'],
      minAge: 3,
      maxAge: 5,
      ageSet: [3, 4, 5],
      ageSource: 'baseline',
      difficultyLevel: 2,
      estimatedSeconds: 42,
      mechanic: 'tap',
      family: 'machines',
      topics: ['how_things_work'],
      gameTypes: ['facts_explainer'],
      primaryTopic: 'how_things_work',
      graduationKey: 'evolution_spot_diff',
      formatVersion: 1,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      packId: 'bundled_demo_v1',
      sha256: 'e0e9e94fec3a369b823f390677ac281c02fba11d81315dd5620bc5c4a7f7bc80',
      bundleFolder: '31-light-switch',
      seriesId: 'how_lights_changed',
      seriesOrder: 3,
      seriesTotal: 4,
      localizedTitles: {'en': 'What Changed? The Light Switch'},
    ),
    LearningCard(
      id: '32-light-voice',
      title: 'What Changed? A Lamp That Listens',
      topic: 'nature',
      languages: ['en', 'zh-TW', 'es'],
      minAge: 3,
      maxAge: 5,
      ageSet: [3, 4, 5],
      ageSource: 'baseline',
      difficultyLevel: 2,
      estimatedSeconds: 59,
      mechanic: 'tap',
      family: 'machines',
      topics: ['how_things_work'],
      gameTypes: ['facts_explainer'],
      primaryTopic: 'how_things_work',
      graduationKey: 'evolution_spot_diff',
      formatVersion: 1,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      packId: 'bundled_demo_v1',
      sha256: 'd6375ad85ed126d4b6d1643445ccb11d6efb22349d347444e21ef96465409026',
      bundleFolder: '32-light-voice',
      seriesId: 'how_lights_changed',
      seriesOrder: 4,
      seriesTotal: 4,
      localizedTitles: {'en': 'What Changed? A Lamp That Listens'},
    ),
    LearningCard(
      id: '69-count-sheep',
      title: 'The Great Sheep Escape',
      topic: 'numbers',
      languages: ['en', 'zh-TW', 'es'],
      minAge: 4,
      maxAge: 6,
      ageSet: [4, 5, 6],
      ageSource: 'baseline',
      difficultyLevel: 3,
      estimatedSeconds: 58,
      mechanic: 'tap',
      family: 'math',
      topics: ['math', 'nature'],
      gameTypes: ['counting'],
      primaryTopic: 'math',
      graduationKey: 'tap_to_count',
      formatVersion: 3,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      packId: 'bundled_demo_v1',
      sha256: '24aef9950d409d17e6ed75a9afcea4cb6fb9c25b5c9cbaca282e5e33960e900b',
      bundleFolder: '69-count-sheep',
      localizedTitles: {'en': 'The Great Sheep Escape'},
    ),
    LearningCard(
      id: 'ag-doubling-dots',
      title: 'Doubling Fireflies',
      topic: 'numbers',
      languages: ['en', 'zh-TW', 'es'],
      minAge: 4,
      maxAge: 6,
      ageSet: [4, 5, 6],
      ageSource: 'baseline',
      difficultyLevel: 3,
      estimatedSeconds: 41,
      mechanic: 'tap',
      family: 'math',
      topics: ['math', 'nature'],
      gameTypes: ['counting'],
      primaryTopic: 'math',
      graduationKey: 'tap_to_count',
      formatVersion: 3,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      packId: 'bundled_demo_v1',
      sha256: '865315c67d65bf7da15010e7340738326565436e459a8f475c597eeb0f3a6f99',
      bundleFolder: 'ag-doubling-dots',
      localizedTitles: {'en': 'Doubling Fireflies'},
    ),
    LearningCard(
      id: '76-pairs-silly-hats',
      title: 'Who Stole My Hat?',
      topic: 'motor_skills',
      languages: ['en', 'zh-TW', 'es'],
      minAge: 4,
      maxAge: 6,
      ageSet: [4, 5, 6],
      ageSource: 'baseline',
      difficultyLevel: 3,
      estimatedSeconds: 42,
      mechanic: 'tap',
      family: 'play',
      topics: ['everyday_life'],
      gameTypes: ['memory'],
      primaryTopic: 'everyday_life',
      graduationKey: 'memory_pairs',
      formatVersion: 2,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      packId: 'bundled_demo_v1',
      sha256: '9543dbc04160679bf87c7c0e074b422d3ce6d4f51a9e82fe644252410a88f8fb',
      bundleFolder: '76-pairs-silly-hats',
      localizedTitles: {'en': 'Who Stole My Hat?'},
    ),
    LearningCard(
      id: '84-trace-six',
      title: 'Duck Down the Six',
      topic: 'numbers',
      languages: ['en', 'zh-TW', 'es'],
      minAge: 4,
      maxAge: 6,
      ageSet: [4, 5, 6],
      ageSource: 'baseline',
      difficultyLevel: 3,
      estimatedSeconds: 43,
      mechanic: 'trace',
      family: 'math',
      topics: ['math'],
      gameTypes: ['drawing_tracing', 'counting'],
      primaryTopic: 'math',
      graduationKey: 'trace_it',
      formatVersion: 2,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      packId: 'bundled_demo_v1',
      sha256: 'b669bf3bcf27a16e358ff4ec3a7e0b4259637b406b1bc8b130f8644ea55fb01f',
      bundleFolder: '84-trace-six',
      localizedTitles: {'en': 'Duck Down the Six'},
    ),
    LearningCard(
      id: '41-silent-sign-machine',
      title: 'The Silent Sign Machine',
      topic: 'music',
      languages: ['en', 'es'],
      minAge: 4,
      maxAge: 6,
      ageSet: [4, 5, 6],
      ageSource: 'baseline',
      difficultyLevel: 3,
      estimatedSeconds: 46,
      mechanic: 'choose',
      family: 'read-en',
      topics: ['reading_language'],
      gameTypes: ['reading_wordplay'],
      primaryTopic: 'reading_language',
      graduationKey: 'silent_sign_machine',
      formatVersion: 1,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      packId: 'bundled_demo_v1',
      sha256: '2d9960d8f3d9ab0e263b5a3df5b9bf72e1a31354cd6e6014ff0a9bcd812daa28',
      bundleFolder: '41-silent-sign-machine',
      localizedTitles: {'en': 'The Silent Sign Machine'},
    ),
    LearningCard(
      id: '55-reverse-machine',
      title: 'The Backwards Machine',
      topic: 'numbers',
      languages: ['en', 'zh-TW', 'es'],
      minAge: 5,
      maxAge: 6,
      ageSet: [5, 6],
      ageSource: 'prereq_floor',
      difficultyLevel: 4,
      estimatedSeconds: 50,
      mechanic: 'choose',
      family: 'math',
      topics: ['math'],
      gameTypes: ['basic_algebra'],
      primaryTopic: 'math',
      graduationKey: 'function_machine_reverse',
      formatVersion: 1,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      packId: 'bundled_demo_v1',
      sha256: 'bcaf2db6a4a36316b4cc68269411fdb44d554af6a0154a0ac0fade10b3dd959f',
      bundleFolder: '55-reverse-machine',
      ladderRungId: 'math-function-reverse',
      ladderLevel: 6,
      ladderNeeds: ['math-bus-hop-combine'],
      localizedTitles: {'en': 'The Backwards Machine'},
    ),
    LearningCard(
      id: '27-maze-pup-home',
      title: 'Help Pup Find Mom',
      topic: 'motor_skills',
      languages: ['en', 'zh-TW', 'es'],
      minAge: 5,
      maxAge: 8,
      ageSet: [5, 6, 7, 8],
      ageSource: 'baseline',
      difficultyLevel: 4,
      estimatedSeconds: 40,
      mechanic: 'drag',
      family: 'play',
      topics: ['nature'],
      gameTypes: ['puzzle_action'],
      primaryTopic: 'nature',
      graduationKey: 'route_puzzle',
      formatVersion: 2,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      packId: 'bundled_demo_v1',
      sha256: '8a08d7cd743ca788c029d1137dac825c0287bea57b2db59c5d3807564de0cd17',
      bundleFolder: '27-maze-pup-home',
      localizedTitles: {'en': 'Help Pup Find Mom'},
    ),
    LearningCard(
      id: '88-camino-casa',
      title: 'El camino a casa',
      topic: 'music',
      languages: ['es'],
      minAge: 5,
      maxAge: 8,
      ageSet: [5, 6, 7, 8],
      ageSource: 'baseline',
      difficultyLevel: 4,
      estimatedSeconds: 55,
      mechanic: 'tap',
      family: 'read-es',
      topics: ['reading_language'],
      gameTypes: ['reading_wordplay'],
      primaryTopic: 'reading_language',
      graduationKey: 'syllable_bridge_hopper',
      formatVersion: 1,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      packId: 'bundled_demo_v1',
      sha256: '84ecbd639abb7cfd74f600eadb3997eacbbc63be13cd7e64f07263dd2a016242',
      bundleFolder: '88-camino-casa',
      localizedTitles: {'en': 'El camino a casa'},
    ),
    LearningCard(
      id: '85-door-dog',
      title: 'Who Is Knocking at the Door?',
      topic: 'music',
      languages: ['zh-TW'],
      minAge: 5,
      maxAge: 8,
      ageSet: [5, 6, 7, 8],
      ageSource: 'baseline',
      difficultyLevel: 4,
      estimatedSeconds: 60,
      mechanic: 'watch',
      family: 'read-zh',
      topics: ['reading_language'],
      gameTypes: ['reading_wordplay'],
      primaryTopic: 'reading_language',
      graduationKey: 'hanzi_pictograph_morph',
      formatVersion: 1,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.bundledSample,
      packId: 'bundled_demo_v1',
      sha256: 'e425181296b6e03e59817d993dbfa08cdd0cd127bccd392006255528fbb735a3',
      bundleFolder: '85-door-dog',
      localizedTitles: {'en': 'Who Is Knocking at the Door?'},
    ),
  ];
}
