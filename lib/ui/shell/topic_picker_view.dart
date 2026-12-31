import 'dart:io';

import 'package:flutter/material.dart';

import '../../models/taxonomy.dart';
import '../../services/library_packs/taxonomy_tile_cache.dart';

enum _PickerAxis { topics, games }

/// Optional kid-friendly Topic & Game Type Picker shown on startup when parents
/// select `StartOnMode.topicPicker` behind the Parent Gate.
///
/// Renders native animated WebP tiles (with static poster fallback for instant
/// paint and reduced motion) from the local verified cache — zero per-tile
/// WebViews, zero external links, zero network calls.
class TopicPickerView extends StatefulWidget {
  const TopicPickerView({
    super.key,
    required this.enabledTopics,
    required this.onTopicSelected,
    required this.onPlayAll,
    this.onGameTypeSelected,
    this.taxonomy = PackTaxonomy.defaults,
    this.languageCode = 'en',
    this.showZhuyin = true,
    this.resolveTileFiles,
    this.topicCardCounts,
    this.gameTypeCardCounts,
  });

  final Set<String> enabledTopics;
  final void Function(String topic) onTopicSelected;
  final VoidCallback onPlayAll;
  final void Function(String gameType)? onGameTypeSelected;
  final PackTaxonomy taxonomy;
  final String languageCode;
  final bool showZhuyin;
  final TaxonomyTileFiles? Function(TaxonomyItem item)? resolveTileFiles;
  final Map<String, int>? topicCardCounts;
  final Map<String, int>? gameTypeCardCounts;

  @override
  State<TopicPickerView> createState() => _TopicPickerViewState();
}

class _TopicPickerViewState extends State<TopicPickerView> {
  _PickerAxis _axis = _PickerAxis.topics;
  final ScrollController _gridScrollController = ScrollController();

  @override
  void dispose() {
    _gridScrollController.dispose();
    super.dispose();
  }

  void _setAxis(_PickerAxis next) {
    if (_axis == next) return;
    setState(() => _axis = next);
    if (_gridScrollController.hasClients) {
      _gridScrollController.jumpTo(0);
    }
  }

  static const Map<String, String> _topicEmojis = {
    'nature': '🌿',
    'how_things_work': '⚙️',
    'everyday_life': '👟',
    'safety': '🛡️',
    'math': '🔢',
    'reading_language': '📖',
    'social_feelings': '💛',
    'music_art': '🎨',
    'dinosaurs': '🦕',
    'early_words': '💬',
    // Legacy fallbacks
    'colors': '🎨',
    'animals': '🐱',
    'numbers': '🔢',
    'motor_skills': '⭐',
    'music': '🎵',
  };

  static const Map<String, String> _gameTypeEmojis = {
    'memory': '🃏',
    'sorting': '🧺',
    'matching': '🔗',
    'counting': '🔢',
    'basic_arithmetic': '➕',
    'basic_algebra': '⚖️',
    'tap_for_sounds': '🔊',
    'facts_explainer': '💡',
    'reading_wordplay': '🔤',
    'drawing_tracing': '✏️',
    'life_choices': '🧭',
    'puzzle_action': '🧩',
    'play_instrument': '🥁',
    'watch_reel': '🎬',
  };

  static Color _parseHex(String hex, Color fallback) {
    final clean = hex.replaceAll('#', '').trim();
    if (clean.length != 6) return fallback;
    final parsed = int.tryParse('FF$clean', radix: 16);
    return parsed != null ? Color(parsed) : fallback;
  }

  static String _formatFallbackTitle(String key) {
    final parts = key
        .split(RegExp(r'[_\s-]+'))
        .where((w) => w.isNotEmpty)
        .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
    return parts.isEmpty ? key : parts;
  }

  bool _isTopicEnabled(TaxonomyItem item) {
    if (widget.enabledTopics.contains(item.id)) return true;
    final hasAnyCanonicalToggle =
        widget.enabledTopics.any(PackTaxonomy.v2OnlyTopicIds.contains);
    if (!hasAnyCanonicalToggle) {
      return item.legacyTopics.any(widget.enabledTopics.contains);
    }
    return false;
  }

  List<TaxonomyItem> _visibleTopicItems() {
    final canonicalIds = {for (final t in widget.taxonomy.topics) t.id};
    final items = <TaxonomyItem>[
      for (final item in widget.taxonomy.topics)
        if (_isTopicEnabled(item)) item,
    ];
    // Keep any extra custom non-canonical topic keys without crashing.
    final extras = widget.enabledTopics
        .where(
          (k) =>
              k.trim().isNotEmpty &&
              !canonicalIds.contains(k) &&
              !PackTaxonomy.legacyOnlyTopicIds.contains(k),
        )
        .toList()
      ..sort();
    for (final extra in extras) {
      items.add(
        TaxonomyItem(
          id: extra,
          labels: {'en': _formatFallbackTitle(extra)},
          bgColorHex: '#E0E7FF',
          accentColorHex: '#4F46E5',
          allowEmpty: true,
        ),
      );
    }
    return items;
  }

  String _headingText() => switch (widget.languageCode) {
        'zh-TW' => _axis == _PickerAxis.topics ? '今天想玩什麼？' : '想玩哪一種？',
        'es' => _axis == _PickerAxis.topics
            ? '¿Qué quieres jugar?'
            : '¿Cómo quieres jugar?',
        _ => _axis == _PickerAxis.topics
            ? 'What shall we play?'
            : 'Pick a way to play!',
      };

  String _soonText() => switch (widget.languageCode) {
        'zh-TW' => '敬請期待',
        'es' => 'Pronto',
        _ => 'Soon',
      };

  String _mixText() => switch (widget.languageCode) {
        'zh-TW' => '驚喜大集合！',
        'es' => '¡Mezcla sorpresa!',
        _ => 'Surprise Mix!',
      };

  String _topicsTabLabel() => switch (widget.languageCode) {
        'zh-TW' => '主題',
        'es' => 'Temas',
        _ => 'Topics',
      };

  String _gamesTabLabel() => switch (widget.languageCode) {
        'zh-TW' => '玩法',
        'es' => 'Juegos',
        _ => 'Games',
      };

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final isTopics = _axis == _PickerAxis.topics;
    final items =
        isTopics ? _visibleTopicItems() : widget.taxonomy.gameTypes;
    final counts =
        isTopics ? widget.topicCardCounts : widget.gameTypeCardCounts;

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF1E1B4B), Color(0xFF0F172A)],
        ),
      ),
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 20),
      child: Column(
        children: [
          Text(
            _headingText(),
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 26,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 14),
          _AxisToggleBar(
            selected: _axis,
            topicsLabel: _topicsTabLabel(),
            gamesLabel: _gamesTabLabel(),
            onChanged: _setAxis,
          ),
          const SizedBox(height: 14),
          Expanded(
            child: items.isEmpty
                ? Center(
                    child: Text(
                      _soonText(),
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  )
                : GridView.builder(
                    controller: _gridScrollController,
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 14,
                      crossAxisSpacing: 14,
                      childAspectRatio: 0.96,
                    ),
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final item = items[index];
                      final count = counts?[item.id];
                      final isEmptySlot = item.allowEmpty && count == 0;
                      final files = widget.resolveTileFiles?.call(item);
                      final emoji = (isTopics
                              ? _topicEmojis[item.id]
                              : _gameTypeEmojis[item.id]) ??
                          '📚';

                      return _TaxonomyTileCard(
                        key: ValueKey(
                          isTopics
                              ? 'picker-topic-${item.id}'
                              : 'picker-game-${item.id}',
                        ),
                        item: item,
                        emoji: emoji,
                        languageCode: widget.languageCode,
                        showZhuyin: widget.showZhuyin,
                        files: files,
                        disableAnimations: disableAnimations,
                        isEmptySlot: isEmptySlot,
                        soonLabel: _soonText(),
                        onTap: () {
                          if (isTopics) {
                            widget.onTopicSelected(item.id);
                          } else {
                            widget.onGameTypeSelected?.call(item.id);
                          }
                        },
                      );
                    },
                  ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: widget.onPlayAll,
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF1E1B4B),
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
              child: Text(
                _mixText(),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AxisToggleBar extends StatelessWidget {
  const _AxisToggleBar({
    required this.selected,
    required this.topicsLabel,
    required this.gamesLabel,
    required this.onChanged,
  });

  final _PickerAxis selected;
  final String topicsLabel;
  final String gamesLabel;
  final void Function(_PickerAxis axis) onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildSegment(
            key: const ValueKey('picker-axis-topics'),
            label: topicsLabel,
            active: selected == _PickerAxis.topics,
            onTap: () => onChanged(_PickerAxis.topics),
          ),
          _buildSegment(
            key: const ValueKey('picker-axis-games'),
            label: gamesLabel,
            active: selected == _PickerAxis.games,
            onTap: () => onChanged(_PickerAxis.games),
          ),
        ],
      ),
    );
  }

  Widget _buildSegment({
    required Key key,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      key: key,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        decoration: BoxDecoration(
          color: active ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? const Color(0xFF1E1B4B) : Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }
}

class _TaxonomyTileCard extends StatelessWidget {
  const _TaxonomyTileCard({
    super.key,
    required this.item,
    required this.emoji,
    required this.languageCode,
    required this.showZhuyin,
    required this.files,
    required this.disableAnimations,
    required this.isEmptySlot,
    required this.soonLabel,
    required this.onTap,
  });

  final TaxonomyItem item;
  final String emoji;
  final String languageCode;
  final bool showZhuyin;
  final TaxonomyTileFiles? files;
  final bool disableAnimations;
  final bool isEmptySlot;
  final String soonLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bgColor = _TopicPickerViewState._parseHex(
      item.bgColorHex,
      const Color(0xFFE8ECFF),
    );
    final accentColor = _TopicPickerViewState._parseHex(
      item.accentColorHex,
      const Color(0xFF4F46E5),
    );
    final label = item.labelFor(languageCode);
    final displayZhuyin =
        languageCode.startsWith('zh') && showZhuyin && item.zhuyin.isNotEmpty;

    return Material(
      color: bgColor,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: accentColor.withValues(alpha: 0.45),
              width: 2.5,
            ),
          ),
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
          child: Stack(
            children: [
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Center(
                      child: _TileArtwork(
                        tileId: item.id,
                        emoji: emoji,
                        files: files,
                        disableAnimations: disableAnimations,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: accentColor,
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                      height: 1.15,
                    ),
                  ),
                  if (displayZhuyin)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        item.zhuyin,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: accentColor.withValues(alpha: 0.85),
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          height: 1.1,
                        ),
                      ),
                    ),
                ],
              ),
              if (isEmptySlot)
                Positioned(
                  top: 0,
                  right: 0,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      soonLabel,
                      style: TextStyle(
                        color: accentColor,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TileArtwork extends StatelessWidget {
  const _TileArtwork({
    required this.tileId,
    required this.emoji,
    required this.files,
    required this.disableAnimations,
  });

  final String tileId;
  final String emoji;
  final TaxonomyTileFiles? files;
  final bool disableAnimations;

  Widget _emojiFallback() => Text(
        emoji,
        style: const TextStyle(fontSize: 44),
      );

  Widget _posterImage(File file) {
    return Image.file(
      file,
      key: ValueKey('tile-poster-$tileId'),
      fit: BoxFit.contain,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => _emojiFallback(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final poster = files?.posterFile;
    final animated = files?.animatedFile;

    // Respect reduced motion: paint static poster only.
    if (disableAnimations) {
      if (poster != null) return _posterImage(poster);
      return _emojiFallback();
    }

    if (animated != null) {
      return Stack(
        alignment: Alignment.center,
        children: [
          if (poster != null) _posterImage(poster),
          Image.file(
            animated,
            key: ValueKey('tile-animated-$tileId'),
            fit: BoxFit.contain,
            gaplessPlayback: true,
            frameBuilder: (context, child, frame, wasSync) {
              if (wasSync || frame != null) return child;
              return poster != null ? const SizedBox.shrink() : _emojiFallback();
            },
            errorBuilder: (_, _, _) =>
                poster != null ? _posterImage(poster) : _emojiFallback(),
          ),
        ],
      );
    }

    if (poster != null) return _posterImage(poster);
    return _emojiFallback();
  }
}
