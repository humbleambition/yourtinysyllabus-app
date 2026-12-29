import 'package:flutter/material.dart';

import '../../models/kid_profile.dart';
import '../theme/storybook_theme.dart';

/// Parent Zone Tab 2: Recently Seen (last 30 cards) with one-tap Hide or
/// Hide in this language, plus Hidden Cards list with Undo.
class RecentlySeenTab extends StatelessWidget {
  const RecentlySeenTab({
    super.key,
    required this.profile,
    required this.onProfileChanged,
  });

  final KidProfile profile;
  final void Function(KidProfile updated) onProfileChanged;

  @override
  Widget build(BuildContext context) {
    final hasHidden = profile.hiddenCardIds.isNotEmpty ||
        profile.hiddenCardLanguages.isNotEmpty;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Recently Seen by ${profile.name} (Last 30)',
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        if (profile.recentlySeen.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(20),
              child: Text(
                'No cards viewed yet. Swipe through the feed and they will appear here.',
                style: TextStyle(color: StorybookColors.inkSecondary),
              ),
            ),
          )
        else
          for (final seen in profile.recentlySeen)
            Builder(
              builder: (context) {
                final isHiddenAll =
                    profile.hiddenCardIds.contains(seen.cardId);
                final isHiddenLang =
                    profile.isCardHidden(seen.cardId, seen.languageCode);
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
                    subtitle:
                        Text('${seen.topic} · ${seen.languageCode}$statusSuffix'),
                    trailing: Wrap(
                      spacing: 6,
                      children: [
                        OutlinedButton(
                          onPressed: isHiddenLang
                              ? null
                              : () => onProfileChanged(
                                    profile.hideCardInLanguage(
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
                                  profile.hideCard(seen.cardId)),
                          child: const Text('Hide'),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
        const SizedBox(height: 24),
        const Text(
          'Hidden Cards',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        if (!hasHidden)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'No hidden cards for this child.',
                style: TextStyle(color: StorybookColors.inkSecondary),
              ),
            ),
          )
        else ...[
          for (final cardId in profile.hiddenCardIds)
            Card(
              child: ListTile(
                title: Text(cardId),
                subtitle: const Text('Hidden in all languages'),
                trailing: TextButton.icon(
                  onPressed: () =>
                      onProfileChanged(profile.unhideCard(cardId)),
                  icon: const Icon(Icons.undo_rounded),
                  label: const Text('Undo'),
                ),
              ),
            ),
          for (final entry in profile.hiddenCardLanguages.entries)
            if (!profile.hiddenCardIds.contains(entry.key))
              for (final lang in entry.value)
                Card(
                  child: ListTile(
                    title: Text(entry.key),
                    subtitle: Text('Hidden in $lang'),
                    trailing: TextButton.icon(
                      onPressed: () => onProfileChanged(
                        profile.unhideCardInLanguage(entry.key, lang),
                      ),
                      icon: const Icon(Icons.undo_rounded),
                      label: const Text('Undo'),
                    ),
                  ),
                ),
        ],
      ],
    );
  }
}
