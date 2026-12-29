import 'package:flutter/material.dart';

import '../../core/profile_targeting.dart';
import '../../models/kid_profile.dart';
import '../theme/storybook_theme.dart';

/// Reusable multi-child profile target checkboxes (`All kids` + per-child ticks).
///
/// Automatically renders nothing when [profiles] has `<= 1` entries so
/// single-child and zero-profile families see zero unnecessary clutter.
class ProfileTargetCheckboxes extends StatelessWidget {
  const ProfileTargetCheckboxes({
    super.key,
    required this.profiles,
    required this.selectedProfileIds,
    required this.onChanged,
    required this.keyPrefix,
    this.label = 'For',
  });

  final List<KidProfile> profiles;
  final List<String> selectedProfileIds;
  final ValueChanged<List<String>> onChanged;
  final String keyPrefix;
  final String label;

  @override
  Widget build(BuildContext context) {
    if (profiles.length <= 1) return const SizedBox.shrink();

    final normalized = ProfileTargeting.normalizeSelection(
      selectedIds: selectedProfileIds,
      profiles: profiles,
    );
    final allSelected = ProfileTargeting.isAllSelected(normalized, profiles);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: StorybookColors.inkPrimary,
          ),
        ),
        const SizedBox(height: 4),
        Material(
          color: StorybookColors.paperLinen,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: StorybookColors.hairline),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              CheckboxListTile(
                key: ValueKey('$keyPrefix-all-kids'),
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                controlAffinity: ListTileControlAffinity.leading,
                value: allSelected,
                title: const Text(
                  'All kids',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                ),
                onChanged: (checked) => onChanged(
                  ProfileTargeting.toggleAll(
                    selectAll: checked == true,
                    profiles: profiles,
                  ),
                ),
              ),
              const Divider(height: 1),
              for (final profile in profiles)
                CheckboxListTile(
                  key: ValueKey('$keyPrefix-kid-${profile.id}'),
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                  controlAffinity: ListTileControlAffinity.leading,
                  value: allSelected || normalized.contains(profile.id),
                  title: Text(
                    '${profile.avatar} ${profile.name}',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onChanged: (checked) => onChanged(
                    ProfileTargeting.toggleProfile(
                      profileId: profile.id,
                      selected: checked == true,
                      currentSelectedIds: normalized,
                      profiles: profiles,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
