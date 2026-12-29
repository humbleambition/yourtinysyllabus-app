import 'package:flutter/material.dart';

import '../../models/app_settings.dart';
import '../../models/kid_profile.dart';
import '../theme/storybook_theme.dart';

/// 60-Second First-Run Onboarding (3 quick steps):
/// 1. Add first child's name, avatar & birthday
/// 2. Pick languages (English, 臺灣華語 + Zhuyin toggle, Español)
/// 3. Launch straight into the swipe feed
class OnboardingFlow extends StatefulWidget {
  const OnboardingFlow({
    super.key,
    required this.onComplete,
    this.onJoinContributor,
  });

  /// The first child, and where this device opens from now on.
  final void Function(KidProfile profile, DeviceStartZone startZone) onComplete;
  final VoidCallback? onJoinContributor;

  @override
  State<OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends State<OnboardingFlow> {
  static const List<String> _avatars = ['🦊', '🐼', '🦁', '🐰', '🐻', '🦉'];

  // -1 = Setup Mode Chooser ("Parent / Child Setup" vs "I Was Invited to Share Family Moments")
  int _step = -1;
  final TextEditingController _nameController = TextEditingController();
  String _selectedAvatar = '🦊';
  DateTime _birthday = DateTime(DateTime.now().year - 4, 6, 15);

  bool _enEnabled = true;
  bool _zhTwEnabled = true;
  bool _esEnabled = false;
  bool _showZhuyin = true;
  DeviceStartZone _startZone = DeviceStartZone.kidsZone;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  KidProfile _buildProfile() {
    final trimmedName = _nameController.text.trim();
    final name = trimmedName.isEmpty ? 'Little Explorer' : trimmedName;

    final enabledCount =
        (_enEnabled ? 1 : 0) + (_zhTwEnabled ? 1 : 0) + (_esEnabled ? 1 : 0);
    final weight = enabledCount > 0 ? (100.0 / enabledCount) : 100.0;

    return KidProfile(
      id: 'kid_${DateTime.now().millisecondsSinceEpoch}',
      name: name,
      avatar: _selectedAvatar,
      birthday: _birthday,
      languageWeights: {
        'en': _enEnabled || enabledCount == 0 ? weight : 0,
        'zh-TW': _zhTwEnabled ? weight : 0,
        'es': _esEnabled ? weight : 0,
      },
      showZhuyin: _showZhuyin,
    );
  }

  Future<void> _pickBirthday() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _birthday,
      firstDate: DateTime(now.year - 10, 1, 1),
      lastDate: now,
    );
    if (picked != null) {
      setState(() => _birthday = picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_step < 0) {
      return _buildModeChooserScreen();
    }

    return Scaffold(
      backgroundColor: StorybookColors.paperCream,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Progress indicator
              Row(
                children: List.generate(3, (idx) {
                  final active = idx <= _step;
                  return Expanded(
                    child: Container(
                      height: 6,
                      margin: EdgeInsets.only(right: idx < 2 ? 8 : 0),
                      decoration: BoxDecoration(
                        color: active
                            ? StorybookColors.accentCoralBtn
                            : StorybookColors.paperLinen,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  );
                }),
              ),
              const SizedBox(height: 24),
              Expanded(
                child: switch (_step) {
                  0 => _buildStep1ChildProfile(),
                  1 => _buildStep2Languages(),
                  _ => _buildStep3Launch(),
                },
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => setState(() => _step -= 1),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                      ),
                      child: const Text('Back'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      onPressed: () {
                        if (_step < 2) {
                          setState(() => _step += 1);
                        } else {
                          widget.onComplete(_buildProfile(), _startZone);
                        }
                      },
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                      ),
                      child: Text(
                        _step < 2
                            ? 'Next'
                            : _startZone == DeviceStartZone.kidsZone
                                ? 'Start Swiping!'
                                : 'Open Parent Zone',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildModeChooserScreen() {
    return Scaffold(
      backgroundColor: StorybookColors.paperCream,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 12),
              const Text(
                'Welcome to\nYour Tiny Syllabus',
                style: TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w900,
                  height: 1.2,
                  color: StorybookColors.inkPrimary,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                '100% offline-first, ad-free, and private. Choose how you are using this device:',
                style: TextStyle(fontSize: 15, color: StorybookColors.inkSecondary),
              ),
              const SizedBox(height: 24),
              Card(
                elevation: 0,
                color: StorybookColors.paperCard,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: const BorderSide(color: StorybookColors.accentCoralBtn, width: 2),
                ),
                child: InkWell(
                  key: const ValueKey('onboarding-parent-setup-btn'),
                  borderRadius: BorderRadius.circular(18),
                  onTap: () => setState(() => _step = 0),
                  child: const Padding(
                    padding: EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            CircleAvatar(
                              backgroundColor: StorybookColors.paperCoralTint,
                              child: Icon(
                                Icons.child_care_rounded,
                                color: StorybookColors.accentCoralBtn,
                              ),
                            ),
                            SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'Parent / Child Setup',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                  color: StorybookColors.inkPrimary,
                                ),
                              ),
                            ),
                            Icon(Icons.arrow_forward_rounded,
                                color: StorybookColors.accentCoralBtn),
                          ],
                        ),
                        SizedBox(height: 10),
                        Text(
                          'Set up a child profile, offline learning packs, languages, and optional private family cloud sync.',
                          style: TextStyle(
                            fontSize: 13,
                            color: StorybookColors.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (widget.onJoinContributor != null)
                Card(
                  elevation: 0,
                  color: StorybookColors.paperSageTint,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                    side: const BorderSide(color: StorybookColors.accentSage, width: 1.5),
                  ),
                  child: InkWell(
                    key: const ValueKey('onboarding-join-contributor-btn'),
                    borderRadius: BorderRadius.circular(18),
                    onTap: widget.onJoinContributor,
                    child: const Padding(
                      padding: EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              CircleAvatar(
                                backgroundColor: Color(0xFFDCFCE7),
                                child: Icon(
                                  Icons.volunteer_activism_rounded,
                                  color: Color(0xFF15803D),
                                ),
                              ),
                              SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  'I Was Invited to Share Family Moments',
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF14532D),
                                  ),
                                ),
                              ),
                              Icon(Icons.arrow_forward_rounded,
                                  color: Color(0xFF15803D)),
                            ],
                          ),
                          SizedBox(height: 10),
                          Text(
                            'Skip the kid feed and open Contributor Studio. Paste your family folder invite link to send birthday wishes, photos, or short clips straight to their private cloud drive.',
                            style: TextStyle(
                              fontSize: 13,
                              color: Color(0xFF166534),
                            ),
                          ),
                        ],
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

  Widget _buildStep1ChildProfile() {
    final preview = _buildProfile();
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Welcome to\nYour Tiny Syllabus',
            style: TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w900,
              height: 1.2,
              color: StorybookColors.inkPrimary,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            '100% offline-first, ad-free, and private. Set up your child in 60 seconds.',
            style: TextStyle(fontSize: 15, color: StorybookColors.inkSecondary),
          ),
          const SizedBox(height: 24),
          const Text(
            'Choose an avatar',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: _avatars.map((emoji) {
              final selected = emoji == _selectedAvatar;
              return GestureDetector(
                onTap: () => setState(() => _selectedAvatar = emoji),
                child: Container(
                  width: 56,
                  height: 56,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected ? StorybookColors.paperCoralTint : StorybookColors.paperCard,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: selected
                          ? StorybookColors.accentCoralBtn
                          : StorybookColors.hairlineStrong,
                      width: selected ? 3 : 1.5,
                    ),
                  ),
                  child: Text(emoji, style: const TextStyle(fontSize: 28)),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _nameController,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(
              labelText: 'Child\'s first name or nickname',
              hintText: 'e.g. Leo',
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
          const SizedBox(height: 16),
          ListTile(
            tileColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            leading: const Icon(Icons.cake_rounded, color: StorybookColors.accentCoralBtn),
            title: const Text('Birthday'),
            subtitle: Text(
              '${_birthday.year}-${_birthday.month.toString().padLeft(2, '0')}-${_birthday.day.toString().padLeft(2, '0')} · Age ${preview.ageInYears()} (Band ${preview.ageBand()})',
            ),
            trailing: const Icon(Icons.edit_calendar_rounded),
            onTap: _pickBirthday,
          ),
          if (widget.onJoinContributor != null) ...[
            const SizedBox(height: 18),
            OutlinedButton.icon(
              key: const ValueKey('onboarding-join-contributor-btn'),
              onPressed: widget.onJoinContributor,
              icon: const Icon(Icons.group_add_rounded),
              label: const Text(
                'Invited by family? Join as Family Contributor (Free)',
              ),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  vertical: 14,
                  horizontal: 16,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStep2Languages() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Pick Languages',
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w900,
              color: StorybookColors.inkPrimary,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Each card plays in one language at a time. You can fine-tune sliders anytime in the Parent Zone.',
            style: TextStyle(fontSize: 15, color: StorybookColors.inkSecondary),
          ),
          const SizedBox(height: 20),
          SwitchListTile(
            tileColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            title: const Text('English (en)'),
            value: _enEnabled,
            onChanged: (v) => setState(() => _enEnabled = v),
          ),
          const SizedBox(height: 10),
          SwitchListTile(
            tileColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            title: const Text('臺灣華語 — Taiwan Mandarin (zh-TW)'),
            subtitle: const Text('繁體中文 · Traditional Chinese'),
            value: _zhTwEnabled,
            onChanged: (v) => setState(() => _zhTwEnabled = v),
          ),
          if (_zhTwEnabled) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(left: 16),
              child: SwitchListTile(
                tileColor: StorybookColors.paperSageTint,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                title: const Text('Show Zhuyin (顯示注音符號)'),
                value: _showZhuyin,
                onChanged: (v) => setState(() => _showZhuyin = v),
              ),
            ),
          ],
          const SizedBox(height: 10),
          SwitchListTile(
            tileColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            title: const Text('Español (es)'),
            value: _esEnabled,
            onChanged: (v) => setState(() => _esEnabled = v),
          ),
        ],
      ),
    );
  }

  Widget _buildStep3Launch() {
    final profile = _buildProfile();
    return Center(
      child: SingleChildScrollView(
        child: _buildStep3Body(profile),
      ),
    );
  }

  Widget _buildStep3Body(KidProfile profile) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(profile.avatar, style: const TextStyle(fontSize: 72)),
        const SizedBox(height: 16),
        Text(
          'All set for ${profile.name}!',
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w900,
            color: StorybookColors.inkPrimary,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'Age ${profile.ageInYears()} · Languages: ${profile.activeLanguages.join(', ')}',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16, color: StorybookColors.inkSecondary),
        ),
        const SizedBox(height: 24),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: StorybookColors.paperSageTint,
            borderRadius: BorderRadius.circular(16),
          ),
          child: const Row(
            children: [
              Icon(Icons.touch_app_rounded, color: StorybookColors.accentSage),
              SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Tip for your grown-up: Press and hold the top-right corner for 3 seconds anytime to open the Parent Zone.',
                  style: TextStyle(fontSize: 14, color: StorybookColors.inkPrimary),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        const Text(
          'Where should this device open?',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: StorybookColors.inkPrimary,
          ),
        ),
        const SizedBox(height: 8),
        SegmentedButton<DeviceStartZone>(
          key: const ValueKey('onboarding-start-zone'),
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
          selected: {_startZone},
          onSelectionChanged: (s) => setState(() => _startZone = s.first),
        ),
        const SizedBox(height: 8),
        Text(
          _startZone == DeviceStartZone.kidsZone
              ? 'Opens in the Kids Zone for your child. Your grown-up can hold the top-right corner for 3 seconds to open the Parent Zone.'
              : 'Opens in the Parent Zone for your grown-up. Tap Kids Zone anytime to hand this device to a child.',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13, color: StorybookColors.inkSecondary),
        ),
      ],
    );
  }
}
