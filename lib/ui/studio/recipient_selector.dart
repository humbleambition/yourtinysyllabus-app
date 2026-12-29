import 'package:flutter/material.dart';

import '../../core/child_name_formatter.dart';
import '../../models/kid_profile.dart';
import '../../models/parent_studio_card.dart';
import '../theme/storybook_theme.dart';

/// Multi-kid recipient checkboxes with a one-tap "All Kids" toggle.
class RecipientSelector extends StatelessWidget {
  const RecipientSelector({
    super.key,
    required this.profiles,
    required this.selectedRecipientIds,
    required this.onChanged,
  });

  final List<KidProfile> profiles;
  final List<String> selectedRecipientIds;
  final ValueChanged<List<String>> onChanged;

  bool get _isAllSelected =>
      selectedRecipientIds.contains(ParentStudioCardManifest.allKidsRecipient);

  void _toggleAll(bool? checked) {
    if (checked == true) {
      onChanged(const [ParentStudioCardManifest.allKidsRecipient]);
    } else if (profiles.isNotEmpty) {
      onChanged([profiles.first.id]);
    }
  }

  void _toggleKid(String profileId, bool? checked) {
    final validIds = {for (final p in profiles) p.id};
    final current = _isAllSelected
        ? Set<String>.from(validIds)
        : selectedRecipientIds.where(validIds.contains).toSet();
    if (checked == true) {
      current.add(profileId);
    } else {
      current.remove(profileId);
    }

    if (current.isEmpty) {
      // Keep at least one recipient selected so a card is never orphaned.
      return;
    }
    if (profiles.isNotEmpty && current.length == profiles.length) {
      onChanged(const [ParentStudioCardManifest.allKidsRecipient]);
    } else {
      onChanged(current.toList());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (profiles.length == 1) {
      final only = profiles.first;
      return Card(
        margin: EdgeInsets.zero,
        child: ListTile(
          key: ValueKey('recipient-kid-${only.id}'),
          leading: CircleAvatar(child: Text(only.avatar)),
          title: Text(
            'For ${only.name}',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: Text('Age ${only.ageInYears()}'),
        ),
      );
    }

    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CheckboxListTile(
            key: const ValueKey('recipient-all-kids'),
            value: _isAllSelected,
            onChanged: _toggleAll,
            title: const Text(
              'All Kids',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: Text(
              profiles.isEmpty
                  ? 'Show for every profile'
                  : 'Show for ${ChildNameFormatter.joinAnd(profiles)}',
            ),
            secondary: const CircleAvatar(
              backgroundColor: StorybookColors.paperCoralTint,
              child: Text('👨‍👩‍👧‍👦'),
            ),
          ),
          if (profiles.isNotEmpty) const Divider(height: 1),
          ...profiles.map((profile) {
            final checked = _isAllSelected ||
                selectedRecipientIds.contains(profile.id);
            return CheckboxListTile(
              key: ValueKey('recipient-kid-${profile.id}'),
              value: checked,
              onChanged: (v) => _toggleKid(profile.id, v),
              title: Text(
                profile.name,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text('Age ${profile.ageInYears()}'),
              secondary: CircleAvatar(
                child: Text(profile.avatar),
              ),
            );
          }),
        ],
      ),
    );
  }
}
