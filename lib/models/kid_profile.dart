class SeenCardRecord {
  const SeenCardRecord({
    required this.cardId,
    required this.title,
    required this.languageCode,
    required this.topic,
    required this.seenAt,
  });

  final String cardId;
  final String title;
  final String languageCode;
  final String topic;
  final DateTime seenAt;

  Map<String, dynamic> toJson() => {
        'cardId': cardId,
        'title': title,
        'languageCode': languageCode,
        'topic': topic,
        'seenAt': seenAt.toIso8601String(),
      };

  factory SeenCardRecord.fromJson(Map<String, dynamic> json) {
    return SeenCardRecord(
      cardId: (json['cardId'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      languageCode: (json['languageCode'] ?? 'en').toString(),
      topic: (json['topic'] ?? 'general').toString(),
      seenAt: DateTime.tryParse((json['seenAt'] ?? '').toString()) ?? DateTime.now(),
    );
  }
}

/// Local kid profile stored strictly on-device (COPPA compliant).
/// Automatically derives current age and learning level from [birthday].
class KidProfile {
  const KidProfile({
    required this.id,
    required this.name,
    required this.avatar,
    required this.birthday,
    this.languageWeights = const {'en': 50, 'zh-TW': 35, 'es': 15},
    this.showZhuyin = true,
    this.enabledTopics = defaultTopics,
    this.hiddenCardIds = const <String>{},
    this.hiddenCardLanguages = const <String, Set<String>>{},
    this.recentlySeen = const <SeenCardRecord>[],
  });

  static const int maxRecentlySeen = 30;

  static const Set<String> defaultTopics = {
    'colors',
    'animals',
    'numbers',
    'motor_skills',
    'nature',
    'music',
  };

  final String id;
  final String name;
  final String avatar;
  final DateTime birthday;

  /// Parent language rotation sliders (0–100) for `en`, `zh-TW`, `es`.
  final Map<String, double> languageWeights;

  /// Whether to show Bopomofo Zhuyin on `zh-TW` (Taiwan Mandarin) cards.
  final bool showZhuyin;

  /// Active topic/module toggles.
  final Set<String> enabledTopics;

  /// Cards hidden in all languages for this child.
  final Set<String> hiddenCardIds;

  /// Cards hidden only in specific languages: `cardId -> { 'en', 'zh-TW', ... }`.
  final Map<String, Set<String>> hiddenCardLanguages;

  /// Last 30 seen cards, newest first.
  final List<SeenCardRecord> recentlySeen;

  /// Automatically computes the child's current age in whole years as of [now].
  int ageInYears([DateTime? now]) {
    final today = now ?? DateTime.now();
    var years = today.year - birthday.year;
    final hadBirthdayThisYear = (today.month > birthday.month) ||
        (today.month == birthday.month && today.day >= birthday.day);
    if (!hadBirthdayThisYear) {
      years -= 1;
    }
    return years < 0 ? 0 : years;
  }

  /// Maps computed age to a curriculum level (1: ages 2-3, 2: ages 4-5, 3: ages 6-8).
  int learningLevel([DateTime? now]) {
    final age = ageInYears(now);
    if (age <= 3) return 1;
    if (age <= 5) return 2;
    return 3;
  }

  String ageBand([DateTime? now]) {
    final age = ageInYears(now);
    if (age <= 3) return '2–3';
    if (age <= 5) return '4–5';
    return '6–8';
  }

  List<String> get activeLanguages {
    return languageWeights.entries
        .where((e) => e.value > 0)
        .map((e) => e.key)
        .toList();
  }

  bool isCardHidden(String cardId, String languageCode) {
    if (hiddenCardIds.contains(cardId)) return true;
    final hiddenLangs = hiddenCardLanguages[cardId];
    return hiddenLangs != null && hiddenLangs.contains(languageCode);
  }

  KidProfile recordSeen(SeenCardRecord record) {
    final updated = <SeenCardRecord>[record, ...recentlySeen];
    final trimmed = updated.length > maxRecentlySeen
        ? updated.sublist(0, maxRecentlySeen)
        : updated;
    return copyWith(recentlySeen: trimmed);
  }

  KidProfile hideCard(String cardId) {
    return copyWith(hiddenCardIds: {...hiddenCardIds, cardId});
  }

  KidProfile unhideCard(String cardId) {
    final next = Set<String>.from(hiddenCardIds)..remove(cardId);
    final nextLangs = Map<String, Set<String>>.from(hiddenCardLanguages)
      ..remove(cardId);
    return copyWith(hiddenCardIds: next, hiddenCardLanguages: nextLangs);
  }

  KidProfile hideCardInLanguage(String cardId, String languageCode) {
    final nextLangs = <String, Set<String>>{
      for (final entry in hiddenCardLanguages.entries)
        entry.key: Set<String>.from(entry.value),
    };
    nextLangs.putIfAbsent(cardId, () => <String>{}).add(languageCode);
    return copyWith(hiddenCardLanguages: nextLangs);
  }

  KidProfile unhideCardInLanguage(String cardId, String languageCode) {
    final nextLangs = <String, Set<String>>{
      for (final entry in hiddenCardLanguages.entries)
        entry.key: Set<String>.from(entry.value),
    };
    final set = nextLangs[cardId];
    if (set != null) {
      set.remove(languageCode);
      if (set.isEmpty) {
        nextLangs.remove(cardId);
      }
    }
    return copyWith(hiddenCardLanguages: nextLangs);
  }

  KidProfile copyWith({
    String? id,
    String? name,
    String? avatar,
    DateTime? birthday,
    Map<String, double>? languageWeights,
    bool? showZhuyin,
    Set<String>? enabledTopics,
    Set<String>? hiddenCardIds,
    Map<String, Set<String>>? hiddenCardLanguages,
    List<SeenCardRecord>? recentlySeen,
  }) {
    return KidProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      avatar: avatar ?? this.avatar,
      birthday: birthday ?? this.birthday,
      languageWeights: languageWeights ?? this.languageWeights,
      showZhuyin: showZhuyin ?? this.showZhuyin,
      enabledTopics: enabledTopics ?? this.enabledTopics,
      hiddenCardIds: hiddenCardIds ?? this.hiddenCardIds,
      hiddenCardLanguages: hiddenCardLanguages ?? this.hiddenCardLanguages,
      recentlySeen: recentlySeen ?? this.recentlySeen,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'avatar': avatar,
        'birthday': birthday.toIso8601String(),
        'languageWeights': languageWeights,
        'showZhuyin': showZhuyin,
        'enabledTopics': enabledTopics.toList(),
        'hiddenCardIds': hiddenCardIds.toList(),
        'hiddenCardLanguages': {
          for (final e in hiddenCardLanguages.entries) e.key: e.value.toList(),
        },
        'recentlySeen': recentlySeen.map((r) => r.toJson()).toList(),
      };

  factory KidProfile.fromJson(Map<String, dynamic> json) {
    final rawWeights = (json['languageWeights'] as Map?) ?? const {};
    final weights = <String, double>{
      for (final e in rawWeights.entries)
        e.key.toString(): (e.value as num).toDouble(),
    };
    if (weights.isEmpty) {
      weights.addAll(const {'en': 50, 'zh-TW': 35, 'es': 15});
    }

    final rawHiddenLangs = (json['hiddenCardLanguages'] as Map?) ?? const {};
    final hiddenLangs = <String, Set<String>>{
      for (final e in rawHiddenLangs.entries)
        e.key.toString(): (e.value as List).map((v) => v.toString()).toSet(),
    };

    final rawTopics = json['enabledTopics'] as List?;
    final topics = rawTopics != null
        ? rawTopics.map((e) => e.toString()).toSet()
        : defaultTopics;

    final rawSeen = (json['recentlySeen'] as List?) ?? const [];

    return KidProfile(
      id: (json['id'] ?? 'kid_1').toString(),
      name: (json['name'] ?? 'Little Explorer').toString(),
      avatar: (json['avatar'] ?? '🦊').toString(),
      birthday: DateTime.tryParse((json['birthday'] ?? '').toString()) ??
          DateTime(2022, 6, 15),
      languageWeights: weights,
      showZhuyin: (json['showZhuyin'] as bool?) ?? true,
      enabledTopics: topics,
      hiddenCardIds: ((json['hiddenCardIds'] as List?) ?? const [])
          .map((e) => e.toString())
          .toSet(),
      hiddenCardLanguages: hiddenLangs,
      recentlySeen: rawSeen
          .whereType<Map<String, dynamic>>()
          .map(SeenCardRecord.fromJson)
          .toList(),
    );
  }
}
