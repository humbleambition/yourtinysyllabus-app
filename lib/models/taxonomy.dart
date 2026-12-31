/// Pure, offline two-axis taxonomy models (`topics[]` + `game_types[]`) matching
/// `-v2/content/taxonomy.json` and `/packs/index.json`.
///
/// Zero network imports, zero external links, Traditional Chinese (`zh-TW`)
/// with Zhuyin, and neutral Latin American Spanish (`es`).
class TaxonomyItem {
  const TaxonomyItem({
    required this.id,
    required this.labels,
    this.zhuyin = '',
    this.bgColorHex = '#E8ECFF',
    this.accentColorHex = '#4F46E5',
    this.allowEmpty = false,
    this.legacyTopics = const <String>[],
    this.tileAnimated = '',
    this.sha256 = '',
    this.bytes = 0,
    this.tilePoster = '',
    this.posterSha256 = '',
    this.posterBytes = 0,
  });

  static final RegExp _safeIdPattern = RegExp(r'^[A-Za-z0-9_-]+$');
  static final RegExp _unsafePathChars = RegExp(r'[\\:?#%\s]');

  final String id;
  final Map<String, String> labels;
  final String zhuyin;
  final String bgColorHex;
  final String accentColorHex;
  final bool allowEmpty;
  final List<String> legacyTopics;
  final String tileAnimated;
  final String sha256;
  final int bytes;
  final String tilePoster;
  final String posterSha256;
  final int posterBytes;

  static bool isValidId(String raw) => _safeIdPattern.hasMatch(raw.trim());

  /// Validates a tile relative path (plain relative path only; no scheme,
  /// leading slash, traversal, query, escape, or whitespace).
  static bool isSafeTileRelativePath(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty ||
        trimmed.startsWith('/') ||
        trimmed.contains('..') ||
        trimmed.contains('//') ||
        _unsafePathChars.hasMatch(trimmed)) {
      return false;
    }
    return true;
  }

  static String sanitizeTilePath(Object? raw) {
    final text = raw?.toString().trim() ?? '';
    return isSafeTileRelativePath(text) ? text : '';
  }

  String labelFor(String languageCode) {
    final exact = labels[languageCode];
    if (exact != null && exact.trim().isNotEmpty) return exact.trim();
    if (languageCode.startsWith('es')) {
      final es = labels['es'];
      if (es != null && es.trim().isNotEmpty) return es.trim();
    }
    if (languageCode.startsWith('zh')) {
      final zh = labels['zh-TW'];
      if (zh != null && zh.trim().isNotEmpty) return zh.trim();
    }
    final en = labels['en'];
    if (en != null && en.trim().isNotEmpty) return en.trim();
    return id;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'labels': labels,
        if (zhuyin.isNotEmpty) 'zy': zhuyin,
        'bg_color': bgColorHex,
        'accent_color': accentColorHex,
        'allow_empty': allowEmpty,
        if (legacyTopics.isNotEmpty) 'legacy_topics': legacyTopics,
        if (tileAnimated.isNotEmpty) 'tile_animated': tileAnimated,
        if (sha256.isNotEmpty) 'sha256': sha256,
        if (bytes > 0) 'bytes': bytes,
        if (tilePoster.isNotEmpty) 'tile_poster': tilePoster,
        if (posterSha256.isNotEmpty) 'poster_sha256': posterSha256,
        if (posterBytes > 0) 'poster_bytes': posterBytes,
      };

  static TaxonomyItem? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = (raw['id'] ?? '').toString().trim();
    if (!isValidId(id)) return null;

    final rawLabels = raw['labels'];
    final labels = <String, String>{};
    if (rawLabels is Map) {
      for (final entry in rawLabels.entries) {
        final key = entry.key.toString().trim();
        final value = entry.value?.toString().trim() ?? '';
        if (key.isNotEmpty && value.isNotEmpty) {
          labels[key] = value;
        }
      }
    }
    if (labels.isEmpty) {
      labels['en'] = id;
    }

    final rawLegacy = raw['legacy_topics'];
    final legacyTopics = <String>[
      if (rawLegacy is List)
        for (final entry in rawLegacy)
          if (entry != null && entry.toString().trim().isNotEmpty)
            entry.toString().trim(),
    ];

    final bgRaw = (raw['bg_color'] ?? '#E8ECFF').toString().trim();
    final accentRaw = (raw['accent_color'] ?? '#4F46E5').toString().trim();
    final rawBytes = raw['bytes'];
    final rawPosterBytes = raw['poster_bytes'];

    return TaxonomyItem(
      id: id,
      labels: labels,
      zhuyin: (raw['zy'] ?? raw['zhuyin'] ?? '').toString().trim(),
      bgColorHex:
          RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(bgRaw) ? bgRaw : '#E8ECFF',
      accentColorHex: RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(accentRaw)
          ? accentRaw
          : '#4F46E5',
      allowEmpty: raw['allow_empty'] == true,
      legacyTopics: legacyTopics,
      tileAnimated: sanitizeTilePath(raw['tile_animated']),
      sha256: (raw['sha256'] ?? '').toString().trim().toLowerCase(),
      bytes: rawBytes is num && rawBytes >= 0 ? rawBytes.toInt() : 0,
      tilePoster: sanitizeTilePath(raw['tile_poster']),
      posterSha256:
          (raw['poster_sha256'] ?? '').toString().trim().toLowerCase(),
      posterBytes: rawPosterBytes is num && rawPosterBytes >= 0
          ? rawPosterBytes.toInt()
          : 0,
    );
  }
}

/// Top-level two-axis taxonomy block from `/packs/index.json` (`taxonomy`).
class PackTaxonomy {
  const PackTaxonomy({
    this.schemaVersion = 1,
    this.legacyTopicMap = defaultLegacyTopicMap,
    this.topics = const <TaxonomyItem>[],
    this.gameTypes = const <TaxonomyItem>[],
  });

  final int schemaVersion;
  final Map<String, List<String>> legacyTopicMap;
  final List<TaxonomyItem> topics;
  final List<TaxonomyItem> gameTypes;

  static const List<String> allTopicIds = [
    'nature',
    'how_things_work',
    'everyday_life',
    'safety',
    'math',
    'reading_language',
    'social_feelings',
    'music_art',
    'dinosaurs',
    'early_words',
  ];

  static const List<String> allGameTypeIds = [
    'memory',
    'sorting',
    'matching',
    'counting',
    'basic_arithmetic',
    'basic_algebra',
    'tap_for_sounds',
    'facts_explainer',
    'reading_wordplay',
    'drawing_tracing',
    'life_choices',
    'puzzle_action',
    'play_instrument',
    'watch_reel',
  ];

  static const Set<String> v2OnlyTopicIds = {
    'how_things_work',
    'everyday_life',
    'math',
    'reading_language',
    'social_feelings',
    'music_art',
    'dinosaurs',
    'early_words',
  };

  static const Set<String> legacyOnlyTopicIds = {
    'colors',
    'animals',
    'numbers',
    'motor_skills',
    'music',
  };

  static const Map<String, List<String>> defaultLegacyTopicMap = {
    'numbers': ['math'],
    'nature': ['nature'],
    'animals': ['nature'],
    'motor_skills': ['everyday_life', 'social_feelings'],
    'music': ['music_art', 'reading_language'],
    'safety': ['safety'],
    'colors': ['music_art'],
  };

  static const PackTaxonomy defaults = PackTaxonomy(
    schemaVersion: 1,
    legacyTopicMap: defaultLegacyTopicMap,
    topics: [
      TaxonomyItem(
        id: 'nature',
        labels: {
          'en': 'Nature & Animals',
          'zh-TW': '自然動物',
          'es': 'Naturaleza y animales',
        },
        zhuyin: 'ㄗˋ ㄖㄢˊ ㄉㄨㄥˋ ㄨˋ',
        bgColorHex: '#E4F4E6',
        accentColorHex: '#2E8B57',
        allowEmpty: false,
        legacyTopics: ['nature', 'animals'],
        tileAnimated: 'tiles/topic-nature.webp',
        tilePoster: 'tiles/topic-nature-poster.webp',
      ),
      TaxonomyItem(
        id: 'how_things_work',
        labels: {
          'en': 'How Things Work',
          'zh-TW': '萬物原理',
          'es': 'Cómo funciona',
        },
        zhuyin: 'ㄨㄢˋ ㄨˋ ㄩㄢˊ ㄌㄧˇ',
        bgColorHex: '#E3EFFB',
        accentColorHex: '#2B6CB0',
        allowEmpty: false,
        tileAnimated: 'tiles/topic-how_things_work.webp',
        tilePoster: 'tiles/topic-how_things_work-poster.webp',
      ),
      TaxonomyItem(
        id: 'everyday_life',
        labels: {
          'en': 'Everyday Life',
          'zh-TW': '生活日常',
          'es': 'Vida diaria',
        },
        zhuyin: 'ㄕㄥ ㄏㄨㄛˊ ㄖˋ ㄔㄤˊ',
        bgColorHex: '#FFF2DC',
        accentColorHex: '#D97706',
        allowEmpty: false,
        legacyTopics: ['motor_skills'],
        tileAnimated: 'tiles/topic-everyday_life.webp',
        tilePoster: 'tiles/topic-everyday_life-poster.webp',
      ),
      TaxonomyItem(
        id: 'safety',
        labels: {
          'en': 'Safety',
          'zh-TW': '安全守護',
          'es': 'Seguridad',
        },
        zhuyin: 'ㄢ ㄑㄩㄢˊ ㄕㄡˇ ㄏㄨˋ',
        bgColorHex: '#FDE7E7',
        accentColorHex: '#DC2626',
        allowEmpty: true,
        legacyTopics: ['safety'],
        tileAnimated: 'tiles/topic-safety.webp',
        tilePoster: 'tiles/topic-safety-poster.webp',
      ),
      TaxonomyItem(
        id: 'math',
        labels: {
          'en': 'Math & Numbers',
          'zh-TW': '趣味數學',
          'es': 'Matemáticas',
        },
        zhuyin: 'ㄑㄩˋ ㄨㄟˋ ㄕㄨˋ ㄒㄩㄝˊ',
        bgColorHex: '#FEF6D8',
        accentColorHex: '#CA8A04',
        allowEmpty: false,
        legacyTopics: ['numbers'],
        tileAnimated: 'tiles/topic-math.webp',
        tilePoster: 'tiles/topic-math-poster.webp',
      ),
      TaxonomyItem(
        id: 'reading_language',
        labels: {
          'en': 'Reading & Words',
          'zh-TW': '閱讀語文',
          'es': 'Lectura y palabras',
        },
        zhuyin: 'ㄩㄝˋ ㄉㄨˊ ㄩˇ ㄨㄣˊ',
        bgColorHex: '#EDE9FE',
        accentColorHex: '#6D28D9',
        allowEmpty: false,
        legacyTopics: ['music'],
        tileAnimated: 'tiles/topic-reading_language.webp',
        tilePoster: 'tiles/topic-reading_language-poster.webp',
      ),
      TaxonomyItem(
        id: 'social_feelings',
        labels: {
          'en': 'Feelings & Friends',
          'zh-TW': '情緒與朋友',
          'es': 'Emociones y amigos',
        },
        zhuyin: 'ㄑㄧㄥˊ ㄒㄩˋ ㄩˇ ㄆㄥˊ ㄧㄡˇ',
        bgColorHex: '#FCE7F3',
        accentColorHex: '#DB2777',
        allowEmpty: false,
        legacyTopics: ['motor_skills'],
        tileAnimated: 'tiles/topic-social_feelings.webp',
        tilePoster: 'tiles/topic-social_feelings-poster.webp',
      ),
      TaxonomyItem(
        id: 'music_art',
        labels: {
          'en': 'Music & Art',
          'zh-TW': '音樂美術',
          'es': 'Música y arte',
        },
        zhuyin: 'ㄧㄣ ㄩㄝˋ ㄇㄟˇ ㄕㄨˋ',
        bgColorHex: '#FFECE2',
        accentColorHex: '#EA580C',
        allowEmpty: false,
        legacyTopics: ['music', 'colors'],
        tileAnimated: 'tiles/topic-music_art.webp',
        tilePoster: 'tiles/topic-music_art-poster.webp',
      ),
      TaxonomyItem(
        id: 'dinosaurs',
        labels: {
          'en': 'Dinosaurs',
          'zh-TW': '恐龍世界',
          'es': 'Dinosaurios',
        },
        zhuyin: 'ㄎㄨㄥˇ ㄌㄨㄥˊ ㄕˋ ㄐㄧㄝˋ',
        bgColorHex: '#E6F4EC',
        accentColorHex: '#3F7A4D',
        allowEmpty: true,
        tileAnimated: 'tiles/topic-dinosaurs.webp',
        tilePoster: 'tiles/topic-dinosaurs-poster.webp',
      ),
      TaxonomyItem(
        id: 'early_words',
        labels: {
          'en': 'Early Words',
          'zh-TW': '啟蒙字詞',
          'es': 'Primeras palabras',
        },
        zhuyin: 'ㄑㄧˇ ㄇㄥˊ ㄗˋ ㄘˊ',
        bgColorHex: '#E0F2FE',
        accentColorHex: '#0284C7',
        allowEmpty: true,
        tileAnimated: 'tiles/topic-early_words.webp',
        tilePoster: 'tiles/topic-early_words-poster.webp',
      ),
    ],
    gameTypes: [
      TaxonomyItem(
        id: 'memory',
        labels: {
          'en': 'Memory Flip',
          'zh-TW': '翻牌記憶',
          'es': 'Memoria',
        },
        zhuyin: 'ㄈㄢ ㄆㄞˊ ㄐㄧˋ ㄧˋ',
        bgColorHex: '#E8ECFF',
        accentColorHex: '#4F46E5',
        allowEmpty: false,
        tileAnimated: 'tiles/game-memory.webp',
        tilePoster: 'tiles/game-memory-poster.webp',
      ),
      TaxonomyItem(
        id: 'sorting',
        labels: {
          'en': 'Sorting',
          'zh-TW': '分類遊戲',
          'es': 'Clasificar',
        },
        zhuyin: 'ㄈㄣ ㄌㄟˋ ㄧㄡˊ ㄒㄧˋ',
        bgColorHex: '#FDF0E1',
        accentColorHex: '#C26D1F',
        allowEmpty: false,
        tileAnimated: 'tiles/game-sorting.webp',
        tilePoster: 'tiles/game-sorting-poster.webp',
      ),
      TaxonomyItem(
        id: 'matching',
        labels: {
          'en': 'Matching',
          'zh-TW': '配對連線',
          'es': 'Emparejar',
        },
        zhuyin: 'ㄆㄟˋ ㄉㄨㄟˋ ㄌㄧㄢˊ ㄒㄧㄢˋ',
        bgColorHex: '#E2F5F2',
        accentColorHex: '#0F766E',
        allowEmpty: false,
        tileAnimated: 'tiles/game-matching.webp',
        tilePoster: 'tiles/game-matching-poster.webp',
      ),
      TaxonomyItem(
        id: 'counting',
        labels: {
          'en': 'Counting',
          'zh-TW': '數一數',
          'es': 'Contar',
        },
        zhuyin: 'ㄕㄨˇ ˙ㄧ ㄕㄨˇ',
        bgColorHex: '#FFF6D6',
        accentColorHex: '#D97706',
        allowEmpty: false,
        tileAnimated: 'tiles/game-counting.webp',
        tilePoster: 'tiles/game-counting-poster.webp',
      ),
      TaxonomyItem(
        id: 'basic_arithmetic',
        labels: {
          'en': 'Number Lab',
          'zh-TW': '加減乘除',
          'es': 'Aritmética',
        },
        zhuyin: 'ㄐㄧㄚ ㄐㄧㄢˇ ㄔㄥˊ ㄔㄨˊ',
        bgColorHex: '#E5F3FF',
        accentColorHex: '#1D4ED8',
        allowEmpty: false,
        tileAnimated: 'tiles/game-basic_arithmetic.webp',
        tilePoster: 'tiles/game-basic_arithmetic-poster.webp',
      ),
      TaxonomyItem(
        id: 'basic_algebra',
        labels: {
          'en': 'Mystery Math',
          'zh-TW': '神祕代數',
          'es': 'Álgebra inicial',
        },
        zhuyin: 'ㄕㄣˊ ㄇㄧˋ ㄉㄞˋ ㄕㄨˋ',
        bgColorHex: '#F1E8FF',
        accentColorHex: '#7C3AED',
        allowEmpty: false,
        tileAnimated: 'tiles/game-basic_algebra.webp',
        tilePoster: 'tiles/game-basic_algebra-poster.webp',
      ),
      TaxonomyItem(
        id: 'tap_for_sounds',
        labels: {
          'en': 'Tap for Sounds',
          'zh-TW': '點點聽聲音',
          'es': 'Toca y escucha',
        },
        zhuyin: 'ㄉㄧㄢˇ ㄉㄧㄢˇ ㄊㄧㄥ ㄕㄥ ㄧㄣ',
        bgColorHex: '#E1F6F0',
        accentColorHex: '#0D9488',
        allowEmpty: false,
        tileAnimated: 'tiles/game-tap_for_sounds.webp',
        tilePoster: 'tiles/game-tap_for_sounds-poster.webp',
      ),
      TaxonomyItem(
        id: 'facts_explainer',
        labels: {
          'en': 'How & Why',
          'zh-TW': '原來如此',
          'es': 'Cómo y por qué',
        },
        zhuyin: 'ㄩㄢˊ ㄌㄞˊ ㄖㄨˊ ㄘˇ',
        bgColorHex: '#FFF3D9',
        accentColorHex: '#B45309',
        allowEmpty: false,
        tileAnimated: 'tiles/game-facts_explainer.webp',
        tilePoster: 'tiles/game-facts_explainer-poster.webp',
      ),
      TaxonomyItem(
        id: 'reading_wordplay',
        labels: {
          'en': 'Word Play',
          'zh-TW': '文字遊戲',
          'es': 'Juego de palabras',
        },
        zhuyin: 'ㄨㄣˊ ㄗˋ ㄧㄡˊ ㄒㄧˋ',
        bgColorHex: '#F5E8FF',
        accentColorHex: '#9333EA',
        allowEmpty: false,
        tileAnimated: 'tiles/game-reading_wordplay.webp',
        tilePoster: 'tiles/game-reading_wordplay-poster.webp',
      ),
      TaxonomyItem(
        id: 'drawing_tracing',
        labels: {
          'en': 'Draw & Trace',
          'zh-TW': '畫畫描線',
          'es': 'Dibujar y trazar',
        },
        zhuyin: 'ㄏㄨㄚˋ ㄏㄨㄚˋ ㄇㄧㄠˊ ㄒㄧㄢˋ',
        bgColorHex: '#FFE8EC',
        accentColorHex: '#E11D48',
        allowEmpty: false,
        tileAnimated: 'tiles/game-drawing_tracing.webp',
        tilePoster: 'tiles/game-drawing_tracing-poster.webp',
      ),
      TaxonomyItem(
        id: 'life_choices',
        labels: {
          'en': 'Smart Choices',
          'zh-TW': '生活小選擇',
          'es': 'Buenas decisiones',
        },
        zhuyin: 'ㄕㄥ ㄏㄨㄛˊ ㄒㄧㄠˇ ㄒㄩㄢˇ ㄗㄜˊ',
        bgColorHex: '#E7F4E9',
        accentColorHex: '#15803D',
        allowEmpty: false,
        tileAnimated: 'tiles/game-life_choices.webp',
        tilePoster: 'tiles/game-life_choices-poster.webp',
      ),
      TaxonomyItem(
        id: 'puzzle_action',
        labels: {
          'en': 'Play & Puzzle',
          'zh-TW': '益智冒險',
          'es': 'Rompecabezas',
        },
        zhuyin: 'ㄧˋ ㄓˋ ㄇㄠˋ ㄒㄧㄢˇ',
        bgColorHex: '#E6F0FF',
        accentColorHex: '#2563EB',
        allowEmpty: false,
        tileAnimated: 'tiles/game-puzzle_action.webp',
        tilePoster: 'tiles/game-puzzle_action-poster.webp',
      ),
      TaxonomyItem(
        id: 'play_instrument',
        labels: {
          'en': 'Play Music',
          'zh-TW': '玩樂器',
          'es': 'Tocar música',
        },
        zhuyin: 'ㄨㄢˊ ㄩㄝˋ ㄑㄧˋ',
        bgColorHex: '#FFEDE0',
        accentColorHex: '#EA580C',
        allowEmpty: true,
        tileAnimated: 'tiles/game-play_instrument.webp',
        tilePoster: 'tiles/game-play_instrument-poster.webp',
      ),
      TaxonomyItem(
        id: 'watch_reel',
        labels: {
          'en': 'Watch & Wonder',
          'zh-TW': '看小短片',
          'es': 'Ver y descubrir',
        },
        zhuyin: 'ㄎㄢˋ ㄒㄧㄠˇ ㄉㄨㄢˇ ㄆㄧㄢˋ',
        bgColorHex: '#F0EBFA',
        accentColorHex: '#6B46C1',
        allowEmpty: false,
        tileAnimated: 'tiles/game-watch_reel.webp',
        tilePoster: 'tiles/game-watch_reel-poster.webp',
      ),
    ],
  );

  TaxonomyItem? topicById(String id) {
    for (final item in topics) {
      if (item.id == id) return item;
    }
    return null;
  }

  TaxonomyItem? gameTypeById(String id) {
    for (final item in gameTypes) {
      if (item.id == id) return item;
    }
    return null;
  }

  List<String> mappedTopicsForLegacy(String legacyTopic) {
    return legacyTopicMap[legacyTopic] ??
        defaultLegacyTopicMap[legacyTopic] ??
        const <String>[];
  }

  Map<String, dynamic> toJson() => {
        'schema_version': schemaVersion,
        'legacy_topic_map': legacyTopicMap,
        'topics': [for (final item in topics) item.toJson()],
        'game_types': [for (final item in gameTypes) item.toJson()],
      };

  static PackTaxonomy? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final rawVersion = raw['schema_version'];
    if (rawVersion != null && rawVersion != 1) return null;

    final rawTopics = raw['topics'];
    final rawGames = raw['game_types'];
    if (rawTopics is! List && rawGames is! List) return null;

    final legacyMap = <String, List<String>>{};
    final rawLegacy = raw['legacy_topic_map'];
    if (rawLegacy is Map) {
      for (final entry in rawLegacy.entries) {
        final key = entry.key.toString().trim();
        final values = entry.value;
        if (key.isEmpty || values is! List) continue;
        legacyMap[key] = [
          for (final v in values)
            if (v != null && v.toString().trim().isNotEmpty)
              v.toString().trim(),
        ];
      }
    }

    final parsedTopics = <TaxonomyItem>[];
    if (rawTopics is List) {
      for (final item in rawTopics) {
        final parsed = TaxonomyItem.tryFromJson(item);
        if (parsed != null) parsedTopics.add(parsed);
      }
    }

    final parsedGames = <TaxonomyItem>[];
    if (rawGames is List) {
      for (final item in rawGames) {
        final parsed = TaxonomyItem.tryFromJson(item);
        if (parsed != null) parsedGames.add(parsed);
      }
    }

    return PackTaxonomy(
      schemaVersion: (rawVersion as num?)?.toInt() ?? 1,
      legacyTopicMap:
          legacyMap.isNotEmpty ? legacyMap : defaultLegacyTopicMap,
      topics: parsedTopics.isNotEmpty ? parsedTopics : defaults.topics,
      gameTypes: parsedGames.isNotEmpty ? parsedGames : defaults.gameTypes,
    );
  }
}
