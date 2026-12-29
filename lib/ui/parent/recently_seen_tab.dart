import 'package:flutter/material.dart';

import '../../models/kid_profile.dart';
import '../theme/storybook_theme.dart';

/// Parent Zone History tab: Recently Seen (last 30 cards) with one-tap Hide or
/// Hide in this language, plus Hidden Cards list with Undo.
///
/// - 1 child: single flat `Recently Seen by [Name] (Last 30)` view.
/// - 2+ children: collapsible per-child `Recently Seen` sections.
class RecentlySeenTab extends StatelessWidget {
  const RecentlySeenTab({
    super.key,
    this.profile,
    this.profiles = const <KidProfile>[],
    required this.onProfileChanged,
  });

  final KidProfile? profile;
  final List<KidProfile> profiles;
  final void Function(KidProfile updated) onProfileChanged;

  List<KidProfile> get _effectiveProfiles {
    if (profiles.isNotEmpty) return profiles;
    if (profile != null) return <KidProfile>[profile!];
    return const <KidProfile>[];
  }

  int _hiddenCountFor(KidProfile child) {
    final ids = <String>{...child.hiddenCardIds};
    var count = ids.length;
    for (final entry in child.hiddenCardLanguages.entries) {
      if (!ids.contains(entry.key)) {
        count += entry.value.length;
      }
    }
    return count;
  }

  List<Widget> _buildChildHistoryBody(KidProfile child) {
    final hasHidden = child.hiddenCardIds.isNotEmpty ||
        child.hiddenCardLanguages.isNotEmpty;

    return [
      if (child.recentlySeen.isEmpty)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Text(
              'No cards viewed yet for ${child.name}. Swipe through the feed and they will appear here.',
              style: const TextStyle(color: StorybookColors.inkSecondary),
            ),
          ),
        )
      else
        for (final seen in child.recentlySeen)
          Builder(
            builder: (context) {
              final isHiddenAll = child.hiddenCardIds.contains(seen.cardId);
              final isHiddenLang =
                  child.isCardHidden(seen.cardId, seen.languageCode);
              final statusSuffix = isHiddenAll
                  ? ' · Hidden in all languages'
                  : (isHiddenLang ? ' · Hidden in ${seen.languageCode}' : '');
              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  title: Text(
                    seen.title,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    '${seen.topic} · ${seen.languageCode}$statusSuffix',
                  ),
                  trailing: Wrap(
                    spacing: 6,
                    children: [
                      OutlinedButton(
                        onPressed: isHiddenLang
                            ? null
                            : () => onProfileChanged(
                                  child.hideCardInLanguage(
                                    seen.cardId,
                                    seen.languageCode,
                                  ),
                                ),
                        child: Text('Hide (${seen.languageCode})'),
                      ),
                      FilledButton.tonal(
                        onPressed: isHiddenAll
                            ? null
                            : () => onProfileChanged(
                                  child.hideCard(seen.cardId),
                                ),
                        child: const Text('Hide'),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
      const SizedBox(height: 18),
      const Text(
        'Hidden Cards',
        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 8),
      if (!hasHidden)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              'No hidden cards for ${child.name}.',
              style: const TextStyle(color: StorybookColors.inkSecondary),
            ),
          ),
        )
      else ...[
        for (final cardId in child.hiddenCardIds)
          Card(
            child: ListTile(
              title: Text(cardId),
              subtitle: const Text('Hidden in all languages'),
              trailing: TextButton.icon(
                onPressed: () => onProfileChanged(child.unhideCard(cardId)),
                icon: const Icon(Icons.undo_rounded),
                label: const Text('Undo'),
              ),
            ),
          ),
        for (final entry in child.hiddenCardLanguages.entries)
          if (!child.hiddenCardIds.contains(entry.key))
            for (final lang in entry.value)
              Card(
                child: ListTile(
                  title: Text(entry.key),
                  subtitle: Text('Hidden in $lang'),
                  trailing: TextButton.icon(
                    onPressed: () => onProfileChanged(
                      child.unhideCardInLanguage(entry.key, lang),
                    ),
                    icon: const Icon(Icons.undo_rounded),
                    label: const Text('Undo'),
                  ),
                ),
              ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final list = _effectiveProfiles;
    if (list.isEmpty) {
      return const Center(child: Text('Add a child profile first.'));
    }

    if (list.length == 1) {
      final child = list.first;
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Recently Seen by ${child.name} (Last 30)',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          ..._buildChildHistoryBody(child),
        ],
      );
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Recently Seen',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        for (final child in list) ...[
          Card(
            clipBehavior: Clip.antiAlias,
            margin: const EdgeInsets.only(bottom: 12),
            child: ExpansionTile(
              key: ValueKey('history-child-section-${child.id}'),
              initiallyExpanded: false,
              shape: const Border(),
              collapsedShape: const Border(),
              leading: Text(
                child.avatar,
                style: const TextStyle(fontSize: 28),
              ),
              title: Text(
                'Recently Seen by ${child.name} (Last 30)',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 15.5,
                ),
              ),
              subtitle: Text(
                '${child.recentlySeen.length} seen · ${_hiddenCountFor(child)} hidden',
                style: const TextStyle(
                  fontSize: 12,
                  color: StorybookColors.inkSecondary,
                ),
              ),
              childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
              expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
              children: _buildChildHistoryBody(child),
            ),
          ),
        ],
      ],
    );
  }
}
