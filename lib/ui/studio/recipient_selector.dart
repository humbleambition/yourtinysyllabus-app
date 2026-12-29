import 'package:flutter/material.dart';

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
    final current = _isAllSelected
        ? profiles.map((p) => p.id).toSet()
        : selectedRecipientIds.toSet();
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
            subtitle: const Text('Show in every child’s feed'),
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
