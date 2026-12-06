enum CardReviewStatus {
  draft,
  reviewed,
  archived,
}

enum CardSourceBucket {
  library,
  parentStudio,
  bundledSample,
}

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
    this.bundleFolder,
    this.minAppVersion = '1.0.0',
    this.localizedTitles = const {},
    this.recipientProfileIds = const [],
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

  /// Asset folder name when [source] is [CardSourceBucket.bundledSample].
  final String? bundleFolder;

  final String minAppVersion;
  final Map<String, String> localizedTitles;

  /// Recipient Kid Profile IDs for [CardSourceBucket.parentStudio] cards.
  /// Empty or containing `'all'` means visible to all kids.
  final List<String> recipientProfileIds;

  bool isVisibleToProfile(String profileId) {
    if (source != CardSourceBucket.parentStudio) return true;
    if (recipientProfileIds.isEmpty || recipientProfileIds.contains('all')) {
      return true;
    }
    return recipientProfileIds.contains(profileId);
  }

  bool get isEligibleForFeed {
    if (source == CardSourceBucket.parentStudio) return true;
    return status == CardReviewStatus.reviewed;
  }

  String titleForLanguage(String lang) => localizedTitles[lang] ?? title;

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
