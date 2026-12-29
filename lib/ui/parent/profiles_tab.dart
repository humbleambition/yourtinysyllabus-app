import 'package:flutter/material.dart';

import '../../models/app_settings.dart';
import '../../models/kid_profile.dart';
import '../theme/storybook_theme.dart';

/// Parent Zone Tab 1: Kid Profile Switcher & Manager (add/edit profiles + birthdays).
class ProfilesTab extends StatelessWidget {
  const ProfilesTab({
    super.key,
    required this.settings,
    required this.onSettingsChanged,
  });

  final AppSettings settings;
  final void Function(AppSettings updated) onSettingsChanged;

  static const List<String> _avatars = ['🦊', '🐼', '🦁', '🐰', '🐻', '🦉'];

  Future<void> _openProfileEditor(
    BuildContext context, {
    KidProfile? existing,
  }) async {
    final saved = await showDialog<KidProfile>(
      context: context,
      builder: (_) => _ProfileEditorDialog(
        existing: existing,
        avatars: _avatars,
      ),
    );

    if (saved == null) return;

    if (existing == null) {
      onSettingsChanged(settings.addProfile(saved, makeActive: true));
    } else {
      onSettingsChanged(settings.updateProfile(saved));
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeId = settings.activeProfile?.id;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Kid Profiles',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        const Text(
          'Age and learning level update automatically from each child\'s birthday.',
          style: TextStyle(color: StorybookColors.inkSecondary),
        ),
        const SizedBox(height: 16),
        for (final profile in settings.profiles)
          Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: ListTile(
              leading: Text(profile.avatar, style: const TextStyle(fontSize: 32)),
              title: Row(
                children: [
                  Text(
                    profile.name,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  if (profile.id == activeId) ...[
                    const SizedBox(width: 8),
                    const Chip(
                      label: Text('Active', style: TextStyle(fontSize: 11)),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ],
              ),
              subtitle: Text(
                'Age ${profile.ageInYears()} (Band ${profile.ageBand()}, Level ${profile.learningLevel()}) · Born ${profile.birthday.year}-${profile.birthday.month.toString().padLeft(2, '0')}-${profile.birthday.day.toString().padLeft(2, '0')}',
              ),
              onTap: () => onSettingsChanged(
                settings.copyWith(activeProfileId: profile.id),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Edit',
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () =>
                        _openProfileEditor(context, existing: profile),
                  ),
                  if (settings.profiles.length > 1)
                    IconButton(
                      tooltip: 'Remove',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () =>
                          onSettingsChanged(settings.removeProfile(profile.id)),
                    ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: () => _openProfileEditor(context),
          icon: const Icon(Icons.person_add_alt_1_rounded),
          label: const Text('Add Another Child'),
        ),
      ],
    );
  }
}

/// Modal dialog for adding or editing a child profile.
///
/// Owns its [TextEditingController] so disposal waits until the dialog route
/// finishes animating out.
class _ProfileEditorDialog extends StatefulWidget {
  const _ProfileEditorDialog({
    required this.existing,
    required this.avatars,
  });

  final KidProfile? existing;
  final List<String> avatars;

  @override
  State<_ProfileEditorDialog> createState() => _ProfileEditorDialogState();
}

class _ProfileEditorDialogState extends State<_ProfileEditorDialog> {
  late final TextEditingController _nameController;
  late String _avatar;
  late DateTime _birthday;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.existing?.name ?? '');
    _avatar = widget.existing?.avatar ?? '🦊';
    _birthday =
        widget.existing?.birthday ?? DateTime(DateTime.now().year - 4, 6, 15);
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final existing = widget.existing;
    final preview = KidProfile(
      id: existing?.id ?? 'preview',
      name: _nameController.text.isEmpty ? 'Child' : _nameController.text,
      avatar: _avatar,
      birthday: _birthday,
    );
    return AlertDialog(
      title: Text(existing == null ? 'Add Kid Profile' : 'Edit Profile'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: widget.avatars.map((emoji) {
                final selected = emoji == _avatar;
                return ChoiceChip(
                  label: Text(emoji, style: const TextStyle(fontSize: 22)),
                  selected: selected,
                  onSelected: (_) => setState(() => _avatar = emoji),
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _nameController,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'First name or nickname',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.cake_rounded),
              title: const Text('Birthday'),
              subtitle: Text(
                '${_birthday.year}-${_birthday.month.toString().padLeft(2, '0')}-${_birthday.day.toString().padLeft(2, '0')} · Age ${preview.ageInYears()} (${preview.ageBand()})',
              ),
              trailing: TextButton(
                onPressed: () async {
                  final now = DateTime.now();
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: _birthday,
                    firstDate: DateTime(now.year - 10, 1, 1),
                    lastDate: now,
                  );
                  if (picked != null && mounted) {
                    setState(() => _birthday = picked);
                  }
                },
                child: const Text('Change'),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final name = _nameController.text.trim().isEmpty
                ? 'Little Explorer'
                : _nameController.text.trim();
            final result = existing != null
                ? existing.copyWith(
                    name: name,
                    avatar: _avatar,
                    birthday: _birthday,
                  )
                : KidProfile(
                    id: 'kid_${DateTime.now().millisecondsSinceEpoch}',
                    name: name,
                    avatar: _avatar,
                    birthday: _birthday,
                  );
            Navigator.of(context).pop(result);
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
