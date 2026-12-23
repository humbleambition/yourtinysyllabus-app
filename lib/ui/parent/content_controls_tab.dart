import 'package:flutter/material.dart';

import '../../models/app_settings.dart';
import '../../models/kid_profile.dart';
import '../../services/library_packs/library_pack_source.dart';

/// Parent Zone Tab 3: Language sliders, Zhuyin toggle, topic switches,
/// Start-on setting, Goodnight timer, Bucket 1 play-time selector, and
/// Bucket 2 Parent Studio storage cap selector.
class ContentControlsTab extends StatelessWidget {
  const ContentControlsTab({
    super.key,
    required this.settings,
    required this.profile,
    required this.onSettingsChanged,
    required this.onProfileChanged,
    this.availableTopics = const <String>{},
    this.onDeviceStartZoneChanged,
    this.recalledCardCount = 0,
    this.onOpenRecalledCards,
  });

  final AppSettings settings;
  final KidProfile profile;
  final void Function(AppSettings updated) onSettingsChanged;
  final void Function(KidProfile updated) onProfileChanged;
  final Set<String> availableTopics;

  /// Asked to change where this device opens. The Parent Zone puts the Parent
  /// Gate in front of the move to "Parent Zone"; without a handler the choice
  /// cannot be changed.
  final void Function(DeviceStartZone zone)? onDeviceStartZoneChanged;

  /// Recalled cards that were on this device (A-RECALL-1).
  final int recalledCardCount;
  final VoidCallback? onOpenRecalledCards;

  static const Map<String, String> _topicLabels = {
    'colors': 'Colors',
    'animals': 'Animals',
    'numbers': 'Numbers & Counting',
    'motor_skills': 'Fine Motor & Drag Games',
    'nature': 'Nature',
    'music': 'Music & Rhythm',
    'safety': 'Safety & Everyday Skills',
  };

  static String _formatTopicTitle(String key) {
    final preset = _topicLabels[key];
    if (preset != null) return preset;
    return key
        .split(RegExp(r'[_\s-]+'))
        .where((w) => w.isNotEmpty)
        .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  List<String> _orderedTopics() {
    final extras = <String>{
      ...availableTopics,
      ...profile.enabledTopics,
    }.where((t) => t.trim().isNotEmpty && !_topicLabels.containsKey(t)).toList()
      ..sort();
    return [..._topicLabels.keys, ...extras];
  }

  void _updateWeight(String lang, double value) {
    final next = Map<String, double>.from(profile.languageWeights);
    next[lang] = value.roundToDouble();
    onProfileChanged(profile.copyWith(languageWeights: next));
  }

  @override
  Widget build(BuildContext context) {
    final enWeight = profile.languageWeights['en'] ?? 0;
    final zhWeight = profile.languageWeights['zh-TW'] ?? 0;
    final esWeight = profile.languageWeights['es'] ?? 0;
    final allLanguagesOff = profile.activeLanguages.isEmpty;
    final allTopicsOff = profile.enabledTopics.isEmpty;
    final orderedTopics = _orderedTopics();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Language Rotation',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        const Text(
          'One language per card. Same card cools down for 18 cards across all languages.',
          style: TextStyle(fontSize: 13, color: Color(0xFF475569)),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                _LangSliderRow(
                  label: 'English (en)',
                  value: enWeight,
                  onChanged: (v) => _updateWeight('en', v),
                ),
                _LangSliderRow(
                  label: '臺灣華語 (zh-TW)',
                  value: zhWeight,
                  onChanged: (v) => _updateWeight('zh-TW', v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Show Zhuyin (顯示注音符號)'),
                  subtitle: const Text('Taiwan Mandarin Traditional characters only'),
                  value: profile.showZhuyin,
                  onChanged: (v) =>
                      onProfileChanged(profile.copyWith(showZhuyin: v)),
                ),
                _LangSliderRow(
                  label: 'Español (es)',
                  value: esWeight,
                  onChanged: (v) => _updateWeight('es', v),
                ),
                if (allLanguagesOff)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text(
                      'Turn on at least one language above so cards can play in the feed.',
                      key: ValueKey('controls-no-language-warning'),
                      style: TextStyle(
                        color: Color(0xFFDC2626),
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        const Text(
          'Topics & Modules',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Card(
          child: Column(
            children: [
              ...orderedTopics.map((topicKey) {
                final enabled = profile.enabledTopics.contains(topicKey);
                return SwitchListTile(
                  key: ValueKey('topic-switch-$topicKey'),
                  title: Text(_formatTopicTitle(topicKey)),
                  value: enabled,
                  onChanged: (v) {
                    final next = Set<String>.from(profile.enabledTopics);
                    if (v) {
                      next.add(topicKey);
                    } else {
                      next.remove(topicKey);
                    }
                    onProfileChanged(profile.copyWith(enabledTopics: next));
                  },
                );
              }),
              if (allTopicsOff)
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Text(
                    'Turn on at least one topic so cards appear in the feed.',
                    key: ValueKey('controls-no-topic-warning'),
                    style: TextStyle(
                      color: Color(0xFFDC2626),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        const Text(
          'Feed & Goodnight Timer',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Start-on screen',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                SegmentedButton<StartOnMode>(
                  segments: const [
                    ButtonSegment(
                      value: StartOnMode.randomFeed,
                      label: Text('Random Feed'),
                    ),
                    ButtonSegment(
                      value: StartOnMode.topicPicker,
                      label: Text('Topic Picker'),
                    ),
                  ],
                  selected: {settings.startOnMode},
                  onSelectionChanged: (s) => onSettingsChanged(
                    settings.copyWith(startOnMode: s.first),
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Gentle "Goodnight" Session Timer',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: GoodnightTimerMode.values.map((mode) {
                    final label = switch (mode) {
                      GoodnightTimerMode.off => 'Off',
                      GoodnightTimerMode.minutes15 => '15 min',
                      GoodnightTimerMode.minutes30 => '30 min',
                      GoodnightTimerMode.cards10 => '10 cards',
                    };
                    return ChoiceChip(
                      label: Text(label),
                      selected: settings.goodnightTimerMode == mode,
                      onSelected: (_) => onSettingsChanged(
                        settings.copyWith(goodnightTimerMode: mode),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 16),
                const Text(
                  'This device opens in',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                SegmentedButton<DeviceStartZone>(
                  key: const ValueKey('device-start-zone'),
                  segments: const [
                    ButtonSegment(
                      value: DeviceStartZone.kidsZone,
                      label: Text('Kids Zone'),
                    ),
                    ButtonSegment(
                      value: DeviceStartZone.parentZone,
                      label: Text('Parent Zone'),
                    ),
                  ],
                  selected: {settings.deviceStartZone},
                  onSelectionChanged: onDeviceStartZoneChanged == null
                      ? null
                      : (s) => onDeviceStartZoneChanged!(s.first),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Kids Zone: for a device your child uses. It opens on the cards, and everything else needs the 3-second hold and the Parent Gate.\n'
                  'Parent Zone: only for a grown-up’s own phone. It opens here; tap Kids Zone to hand it to a child, and getting back needs the hold and the Parent Gate. '
                  'Setting a child’s device to Parent Zone may ask the Parent Gate again.',
                  style: TextStyle(fontSize: 12, color: Color(0xFF475569)),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        const Text(
          'Offline Storage Buckets',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Bucket 1: Library Offline Bank (play-time rolling queue)',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: OfflineBankDuration.values.map((d) {
                    return ChoiceChip(
                      label: Text('${d.minutes} min (~${d.budgetMb} MB)'),
                      selected: settings.offlineBankDuration == d,
                      onSelected: (_) => onSettingsChanged(
                        settings.copyWith(offlineBankDuration: d),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  key: const ValueKey('library-pack-source-switch'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Download New Library Cards',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    'Off: nothing is downloaded; your child keeps playing the built-in cards and the ones already saved on this device.',
                  ),
                  value: settings.libraryPackMode == LibraryPackMode.remote,
                  onChanged: (v) => onSettingsChanged(
                    settings.copyWith(
                      libraryPackMode:
                          v ? LibraryPackMode.remote : LibraryPackMode.bundled,
                    ),
                  ),
                ),
                SwitchListTile(
                  key: const ValueKey('allow-cellular-library-switch'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Allow Mobile Data for Library Packs',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    'Off by default: new library cards only prefetch on Wi-Fi; offline/cellular cycles through cached cards.',
                  ),
                  value: settings.allowCellularLibraryDownloads,
                  onChanged: (v) => onSettingsChanged(
                    settings.copyWith(allowCellularLibraryDownloads: v),
                  ),
                ),
                if (recalledCardCount > 0 && onOpenRecalledCards != null)
                  ListTile(
                    key: const ValueKey('controls-recalled-cards-tile'),
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.report_gmailerrorred_rounded,
                        color: Color(0xFFB45309)),
                    title: Text(
                      recalledCardCount == 1
                          ? '1 recalled card'
                          : '$recalledCardCount recalled cards',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: const Text(
                      'Hidden from the feed. See why, or remove the saved copies.',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: onOpenRecalledCards,
                  ),
                const SizedBox(height: 16),
                const Text(
                  'Bucket 2: Parent Studio Storage Cap (isolated from Bucket 1)',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: const [100, 250, 500, 1000].map((mb) {
                    return ChoiceChip(
                      label: Text('$mb MB'),
                      selected: settings.parentStudioCapMb == mb,
                      onSelected: (_) => onSettingsChanged(
                        settings.copyWith(parentStudioCapMb: mb),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _LangSliderRow extends StatelessWidget {
  const _LangSliderRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text('${value.round()}%'),
          ],
        ),
        Slider(
          value: value.clamp(0, 100),
          min: 0,
          max: 100,
          divisions: 20,
          onChanged: onChanged,
        ),
      ],
    );
  }
}
