import 'package:flutter/material.dart';

import '../../core/child_name_formatter.dart';
import '../../models/app_settings.dart';
import '../../models/kid_profile.dart';
import '../../services/billing/entitlement_models.dart';
import '../../services/billing/entitlement_service.dart';
import '../../services/library_packs/library_pack_source.dart';
import '../../storage/app_state_store.dart';
import '../../storage/parent_studio_repository.dart';
import '../gate/parent_gate_guard.dart';
import '../theme/storybook_theme.dart';
import 'paywall_screen.dart';

/// Parent Zone Controls tab:
/// - Language Rotation (1% increments + Equal Split 33/33/34 reset) & Zhuyin
/// - Topics & Modules (collapsed by default, Select All / Deselect All, and
///   per-child checkbox tickers when 2+ profiles exist)
/// - Feed & Parent Zone (collapsed by default)
/// - Offline Storage (YTS Offline Cards + Your Family Offline Cards meter/caps,
///   collapsed by default unless recalled cards exist)
/// - Family Cloud Sync & Invite Contributors
/// - About & Compliance (Subscription Plans, Restore Purchases, Local Backup,
///   Privacy Policy, Support, CC BY / CC BY-SA Credits)
class ContentControlsTab extends StatefulWidget {
  const ContentControlsTab({
    super.key,
    required this.settings,
    this.profile,
    required this.onSettingsChanged,
    this.onProfileChanged,
    this.stateStore,
    this.studioRepository,
    this.availableTopics = const <String>{},
    this.onDeviceStartZoneChanged,
    this.recalledCardCount = 0,
    this.onOpenRecalledCards,
    this.onOpenFamilyCloud,
    this.onSyncFamilyCloud,
    this.onOpenContributorJoin,
    this.entitlementService,
    this.parentGateGuard,
    this.onEntitlementUpdated,
  });

  final AppSettings settings;
  final KidProfile? profile;
  final void Function(AppSettings updated) onSettingsChanged;
  final void Function(KidProfile updated)? onProfileChanged;
  final AppStateStore? stateStore;
  final ParentStudioRepository? studioRepository;
  final Set<String> availableTopics;

  /// Asked to change where this device opens. Only the Parent Zone hands in a
  /// handler; without one the choice cannot be changed.
  final void Function(DeviceStartZone zone)? onDeviceStartZoneChanged;

  /// Recalled cards that were on this device (A-RECALL-1).
  final int recalledCardCount;
  final VoidCallback? onOpenRecalledCards;

  final VoidCallback? onOpenFamilyCloud;
  final Future<void> Function()? onSyncFamilyCloud;
  final VoidCallback? onOpenContributorJoin;

  final EntitlementService? entitlementService;

  /// Stands in front of the paywall and Restore Purchases. Without it neither
  /// opens (A-GATE-2).
  final ParentGateGuard? parentGateGuard;
  final void Function(EntitlementSnapshot snapshot)? onEntitlementUpdated;

  static const Map<String, double> equalLanguageSplit = {
    'en': 33,
    'zh-TW': 33,
    'es': 34,
  };

  @override
  State<ContentControlsTab> createState() => _ContentControlsTabState();
}

class _ContentControlsTabState extends State<ContentControlsTab> {
  bool _syncingCloud = false;
  String? _selectedLanguageProfileId;

  static const Map<String, String> _topicLabels = {
    'colors': 'Colors',
    'animals': 'Animals',
    'numbers': 'Numbers & Counting',
    'motor_skills': 'Fine Motor & Drag Games',
    'nature': 'Nature',
    'music': 'Music & Rhythm',
    'safety': 'Safety & Everyday Skills',
  };

  List<KidProfile> get _effectiveProfiles {
    if (widget.settings.profiles.isNotEmpty) return widget.settings.profiles;
    if (widget.profile != null) return <KidProfile>[widget.profile!];
    return const <KidProfile>[];
  }

  KidProfile? get _selectedLanguageProfile {
    final profiles = _effectiveProfiles;
    if (profiles.isEmpty) return null;
    final selectedId = _selectedLanguageProfileId;
    if (selectedId != null) {
      for (final p in profiles) {
        if (p.id == selectedId) return p;
      }
    }
    return widget.profile ?? profiles.first;
  }

  void _updateSingleProfile(KidProfile updated) {
    if (widget.settings.profiles.length >= 2) {
      widget.onSettingsChanged(widget.settings.updateProfile(updated));
      return;
    }
    final onProfileChanged = widget.onProfileChanged;
    if (onProfileChanged != null) {
      onProfileChanged(updated);
      return;
    }
    if (widget.settings.profiles.any((p) => p.id == updated.id)) {
      widget.onSettingsChanged(widget.settings.updateProfile(updated));
    }
  }

  @override
  void initState() {
    super.initState();
    _syncSelectedLanguageProfile();
  }

  @override
  void didUpdateWidget(covariant ContentControlsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncSelectedLanguageProfile();
  }

  void _syncSelectedLanguageProfile() {
    final profiles = _effectiveProfiles;
    if (profiles.isEmpty) {
      _selectedLanguageProfileId = null;
      return;
    }
    final currentId = _selectedLanguageProfileId;
    if (currentId == null || !profiles.any((p) => p.id == currentId)) {
      _selectedLanguageProfileId = widget.profile?.id ?? profiles.first.id;
    }
  }

  static String _formatTopicTitle(String key) {
    final preset = _topicLabels[key];
    if (preset != null) return preset;
    return key
        .split(RegExp(r'[_\s-]+'))
        .where((w) => w.isNotEmpty)
        .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  List<String> _orderedTopics(List<KidProfile> profiles) {
    final extras = <String>{
      ...widget.availableTopics,
      for (final p in profiles) ...p.enabledTopics,
    }.where((t) => t.trim().isNotEmpty && !_topicLabels.containsKey(t)).toList()
      ..sort();
    return [..._topicLabels.keys, ...extras];
  }

  void _updateWeight(KidProfile profile, String lang, double value) {
    final next = Map<String, double>.from(profile.languageWeights);
    next[lang] = value.round().clamp(0, 100).toDouble();
    _updateSingleProfile(profile.copyWith(languageWeights: next));
  }

  void _applyEqualLanguageSplit(KidProfile profile) {
    _updateSingleProfile(
      profile.copyWith(
        languageWeights: Map<String, double>.from(
          ContentControlsTab.equalLanguageSplit,
        ),
      ),
    );
  }

  void _toggleAllTopicsForProfiles(
    List<KidProfile> profiles,
    List<String> orderedTopics,
    bool enableAll,
  ) {
    final nextTopics = enableAll ? orderedTopics.toSet() : <String>{};
    if (profiles.length == 1) {
      _updateSingleProfile(profiles.first.copyWith(enabledTopics: nextTopics));
      return;
    }
    final updatedProfiles = [
      for (final p in widget.settings.profiles)
        p.copyWith(enabledTopics: Set<String>.from(nextTopics)),
    ];
    widget.onSettingsChanged(
      widget.settings.copyWith(profiles: updatedProfiles),
    );
  }

  void _toggleSingleTopicForAllProfiles(
    List<KidProfile> profiles,
    String topicKey,
    bool enable,
  ) {
    if (profiles.length == 1) {
      final p = profiles.first;
      final next = Set<String>.from(p.enabledTopics);
      if (enable) {
        next.add(topicKey);
      } else {
        next.remove(topicKey);
      }
      _updateSingleProfile(p.copyWith(enabledTopics: next));
      return;
    }
    final updatedProfiles = [
      for (final p in widget.settings.profiles)
        p.copyWith(
          enabledTopics: enable
              ? ({...p.enabledTopics, topicKey})
              : (Set<String>.from(p.enabledTopics)..remove(topicKey)),
        ),
    ];
    widget.onSettingsChanged(
      widget.settings.copyWith(profiles: updatedProfiles),
    );
  }

  void _toggleTopicForChild(
    KidProfile child,
    String topicKey,
    bool enable,
  ) {
    final next = Set<String>.from(child.enabledTopics);
    if (enable) {
      next.add(topicKey);
    } else {
      next.remove(topicKey);
    }
    _updateSingleProfile(child.copyWith(enabledTopics: next));
  }

  String _formatMb(int bytes) {
    final mb = bytes / (1024 * 1024);
    return mb < 0.1 && bytes > 0 ? '<0.1' : mb.toStringAsFixed(1);
  }

  Future<void> _showExportImportDialog() async {
    final store = widget.stateStore;
    if (store == null) return;
    // No gate of its own: this tab only exists inside the Parent Zone
    // (A-GATE-1).
    await showDialog<void>(
      context: context,
      builder: (_) => _LocalBackupSnapshotsDialog(
        currentSettings: widget.settings,
        stateStore: store,
        // Where this device opens is its own choice, never the backup's.
        onRestored: (restored) => widget.onSettingsChanged(
          restored.keepingDeviceZoneOf(widget.settings),
        ),
        parentMessenger: ScaffoldMessenger.maybeOf(context),
      ),
    );
  }

  Future<void> _openPaywall() async {
    final service = widget.entitlementService;
    final guard = widget.parentGateGuard;
    if (service == null || guard == null) return;
    if (!await guard.ensureCleared(context) || !mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PaywallScreen(
          entitlementService: service,
          parentGateGuard: guard,
          onEntitlementUpdated: (snap) {
            widget.onEntitlementUpdated?.call(snap);
            if (mounted) setState(() {});
          },
        ),
      ),
    );
  }

  Future<void> _restorePurchases() async {
    final service = widget.entitlementService;
    final guard = widget.parentGateGuard;
    if (service == null || guard == null) return;
    if (!await guard.ensureCleared(context) || !mounted) return;
    final outcome = await service.restore(gate: guard.session);
    widget.onEntitlementUpdated?.call(outcome.snapshot);
    if (!mounted) return;
    setState(() {});
    if (outcome.isProblem) {
      _showInfoDialog('Restore Purchases', outcome.message);
    } else {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(outcome.message)));
    }
  }

  void _showInfoDialog(String title, String body) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Text(body)),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final profiles = _effectiveProfiles;
    final langProfile = _selectedLanguageProfile;
    final repo = widget.studioRepository;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (langProfile != null) ...[
          _buildLanguageRotationSection(langProfile, profiles),
          const SizedBox(height: 16),
          _buildTopicsSection(profiles),
          const SizedBox(height: 16),
        ] else ...[
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Add a child profile in the Profiles tab to customize language rotation and topics.',
                style: TextStyle(color: StorybookColors.inkSecondary),
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],

        _buildFeedAndParentZoneSection(profiles),
        const SizedBox(height: 16),

        _buildOfflineStorageSection(repo, profiles),
        const SizedBox(height: 16),

        if (widget.onOpenFamilyCloud != null ||
            widget.onOpenContributorJoin != null) ...[
          _buildFamilyCloudAndInvitesSection(),
          const SizedBox(height: 16),
        ],

        _buildAboutAndComplianceSection(),
      ],
    );
  }

  Widget _buildLanguageRotationSection(
    KidProfile profile,
    List<KidProfile> profiles,
  ) {
    final enWeight = (profile.languageWeights['en'] ?? 0).roundToDouble();
    final zhWeight = (profile.languageWeights['zh-TW'] ?? 0).roundToDouble();
    final esWeight = (profile.languageWeights['es'] ?? 0).roundToDouble();
    final allLanguagesOff = profile.activeLanguages.isEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Expanded(
              child: Text(
                'Language Rotation',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
            ),
            TextButton.icon(
              key: const ValueKey('lang-equal-split-btn'),
              onPressed: () => _applyEqualLanguageSplit(profile),
              icon: const Icon(Icons.balance_rounded, size: 18),
              label: const Text('Equal Split (33/33/34)'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        const Text(
          'Adjust in 1% increments. One language per card; same card cools down for 20 cards across all languages.',
          style: TextStyle(fontSize: 13, color: StorybookColors.inkSecondary),
        ),
        if (profiles.length >= 2) ...[
          const SizedBox(height: 10),
          Wrap(
            key: const ValueKey('lang-child-selector'),
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final child in profiles)
                ChoiceChip(
                  key: ValueKey('lang-child-chip-${child.id}'),
                  label: Text('${child.avatar} ${child.name}'),
                  selected: child.id == profile.id,
                  onSelected: (_) =>
                      setState(() => _selectedLanguageProfileId = child.id),
                ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                _LangSliderRow(
                  sliderKey: const ValueKey('lang-slider-en'),
                  label: 'English (en)',
                  value: enWeight,
                  onChanged: (v) => _updateWeight(profile, 'en', v),
                ),
                _LangSliderRow(
                  sliderKey: const ValueKey('lang-slider-zh-TW'),
                  label: '臺灣華語 (zh-TW)',
                  value: zhWeight,
                  onChanged: (v) => _updateWeight(profile, 'zh-TW', v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Show Zhuyin (顯示注音符號)'),
                  subtitle:
                      const Text('Taiwan Mandarin Traditional characters only'),
                  value: profile.showZhuyin,
                  onChanged: (v) => _updateSingleProfile(
                    profile.copyWith(showZhuyin: v),
                  ),
                ),
                _LangSliderRow(
                  sliderKey: const ValueKey('lang-slider-es'),
                  label: 'Español (es)',
                  value: esWeight,
                  onChanged: (v) => _updateWeight(profile, 'es', v),
                ),
                if (allLanguagesOff)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      "Turn on at least one language above so cards can play in ${profile.name}'s feed.",
                      key: const ValueKey('controls-no-language-warning'),
                      style: const TextStyle(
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
      ],
    );
  }

  Widget _buildTopicsSection(List<KidProfile> profiles) {
    final orderedTopics = _orderedTopics(profiles);
    final isMultiChild = profiles.length >= 2;
    final allSelected = profiles.every(
      (p) => orderedTopics.every(p.enabledTopics.contains),
    );
    final emptyTopicProfiles = [
      for (final p in profiles)
        if (p.enabledTopics.isEmpty) p,
    ];

    final String summary;
    if (!isMultiChild) {
      final only = profiles.first;
      final enabledCount =
          orderedTopics.where(only.enabledTopics.contains).length;
      summary =
          '$enabledCount of ${orderedTopics.length} topics on for ${only.name}';
    } else if (emptyTopicProfiles.isNotEmpty) {
      summary =
          '${orderedTopics.length} topics · ${profiles.length} kids (${ChildNameFormatter.joinAnd(emptyTopicProfiles)} paused)';
    } else {
      summary = '${orderedTopics.length} topics · ${profiles.length} kids';
    }

    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: const ValueKey('controls-section-topics'),
        initiallyExpanded: false,
        shape: const Border(),
        collapsedShape: const Border(),
        leading: const Icon(
          Icons.category_outlined,
          color: StorybookColors.accentCoralBtn,
        ),
        title: const Text(
          'Topics & Modules',
          style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
        ),
        subtitle: Text(
          summary,
          style: const TextStyle(
            fontSize: 12,
            color: StorybookColors.inkSecondary,
          ),
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 12, 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  isMultiChild
                      ? 'Toggle per topic or per child'
                      : 'Choose active topics for ${profiles.first.name}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: StorybookColors.inkSecondary,
                  ),
                ),
                TextButton.icon(
                  key: const ValueKey('topics-select-all-btn'),
                  onPressed: () => _toggleAllTopicsForProfiles(
                    profiles,
                    orderedTopics,
                    !allSelected,
                  ),
                  icon: Icon(
                    allSelected
                        ? Icons.deselect_rounded
                        : Icons.select_all_rounded,
                    size: 18,
                  ),
                  label: Text(allSelected ? 'Deselect All' : 'Select All'),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          for (final topicKey in orderedTopics)
            if (!isMultiChild)
              SwitchListTile(
                key: ValueKey('topic-switch-$topicKey'),
                title: Text(_formatTopicTitle(topicKey)),
                value: profiles.first.enabledTopics.contains(topicKey),
                onChanged: (v) => _toggleTopicForChild(
                  profiles.first,
                  topicKey,
                  v,
                ),
              )
            else ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            _formatTopicTitle(topicKey),
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Switch(
                          key: ValueKey('topic-switch-$topicKey'),
                          value: profiles.every(
                            (p) => p.enabledTopics.contains(topicKey),
                          ),
                          onChanged: (v) => _toggleSingleTopicForAllProfiles(
                            profiles,
                            topicKey,
                            v,
                          ),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final child in profiles)
                          FilterChip(
                            key: ValueKey(
                              'topic-child-tick-$topicKey-${child.id}',
                            ),
                            label: Text('${child.avatar} ${child.name}'),
                            selected: child.enabledTopics.contains(topicKey),
                            showCheckmark: true,
                            visualDensity: VisualDensity.compact,
                            onSelected: (v) => _toggleTopicForChild(
                              child,
                              topicKey,
                              v,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
            ],
          if (emptyTopicProfiles.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Text(
                'Turn on at least one topic so cards appear in ${ChildNameFormatter.possessive(emptyTopicProfiles)} feed.',
                key: const ValueKey('controls-no-topic-warning'),
                style: const TextStyle(
                  color: Color(0xFFDC2626),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFeedAndParentZoneSection(List<KidProfile> profiles) {
    final startModeLabel = widget.settings.startOnMode == StartOnMode.randomFeed
        ? 'Random Feed'
        : 'Topic Picker';
    final startZoneLabel =
        widget.settings.deviceStartZone == DeviceStartZone.kidsZone
            ? 'Kids Zone'
            : 'Parent Zone';
    final densityLabel = widget.settings.parentZoneLayoutDensity.label;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: const ValueKey('controls-section-feed-parent'),
        initiallyExpanded: false,
        shape: const Border(),
        collapsedShape: const Border(),
        leading: const Icon(
          Icons.tune_rounded,
          color: StorybookColors.accentCoralBtn,
        ),
        title: const Text(
          'Feed & Parent Zone',
          style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
        ),
        subtitle: Text(
          '$startModeLabel · $startZoneLabel · $densityLabel',
          style: const TextStyle(
            fontSize: 12,
            color: StorybookColors.inkSecondary,
          ),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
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
            selected: {widget.settings.startOnMode},
            onSelectionChanged: (s) => widget.onSettingsChanged(
              widget.settings.copyWith(startOnMode: s.first),
            ),
          ),
          const Divider(height: 24),
          const Text(
            'Parent Zone Landing Page',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Wrap(
            key: const ValueKey('parent-landing-page-selector'),
            spacing: 8,
            runSpacing: 8,
            children: ParentZoneLandingPage.values.map((page) {
              return ChoiceChip(
                key: ValueKey('landing-opt-${page.name}'),
                label: Text(page.label),
                selected: widget.settings.parentZoneLandingPage == page,
                onSelected: (_) => widget.onSettingsChanged(
                  widget.settings.copyWith(parentZoneLandingPage: page),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('landing-reset-default-btn'),
              onPressed: () => widget.onSettingsChanged(
                widget.settings.copyWith(
                  parentZoneLandingPage: ParentZoneLandingPage.transitionTimer,
                  lastVisitedParentTab: 'timer',
                ),
              ),
              icon: const Icon(Icons.restart_alt_rounded, size: 18),
              label: const Text('Reset to Default'),
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Parent Zone Layout Density',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          SegmentedButton<ParentZoneLayoutDensity>(
            key: const ValueKey('parent-layout-density-selector'),
            segments: const [
              ButtonSegment(
                value: ParentZoneLayoutDensity.standard,
                label: Text('Standard'),
              ),
              ButtonSegment(
                value: ParentZoneLayoutDensity.compact,
                label: Text('Compact'),
              ),
            ],
            selected: {widget.settings.parentZoneLayoutDensity},
            onSelectionChanged: (s) => widget.onSettingsChanged(
              widget.settings.copyWith(parentZoneLayoutDensity: s.first),
            ),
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
            selected: {widget.settings.deviceStartZone},
            onSelectionChanged: widget.onDeviceStartZoneChanged == null
                ? null
                : (s) => widget.onDeviceStartZoneChanged!(s.first),
          ),
          const SizedBox(height: 6),
          Text(
            'Kids Zone: for a device ${ChildNameFormatter.subjectUses(profiles)}. It opens on the cards, and everything else needs the 3-second hold and the Parent Gate.\n'
            'Parent Zone: only for a grown-up’s own phone. It opens here; tap Kids Zone to hand it to ${ChildNameFormatter.joinOr(profiles)}, and getting back needs the hold and the Parent Gate.',
            style: const TextStyle(
              fontSize: 12,
              color: StorybookColors.inkSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOfflineStorageSection(
    ParentStudioRepository? repo,
    List<KidProfile> profiles,
  ) {
    final usedMb = repo != null ? _formatMb(repo.usedBytes) : '0.0';
    final capMb = repo != null
        ? (repo.capBytes / (1024 * 1024)).round()
        : widget.settings.parentStudioCapMb;
    final usage = repo?.usageFraction ?? 0.0;
    final nearCap = usage >= 0.85;
    final summaryParts = <String>[
      '${widget.settings.offlineBankDuration.minutes} min YTS',
      '$usedMb / $capMb MB Family',
      if (widget.recalledCardCount > 0) '${widget.recalledCardCount} recalled',
    ];

    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: const ValueKey('controls-section-offline-storage'),
        initiallyExpanded: widget.recalledCardCount > 0,
        shape: const Border(),
        collapsedShape: const Border(),
        leading: const Icon(
          Icons.storage_rounded,
          color: StorybookColors.accentSage,
        ),
        title: const Text(
          'Offline Storage',
          style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
        ),
        subtitle: Text(
          summaryParts.join(' · '),
          style: const TextStyle(
            fontSize: 12,
            color: StorybookColors.inkSecondary,
          ),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'YTS Offline Cards (play-time rolling queue)',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: OfflineBankDuration.values.map((d) {
              return ChoiceChip(
                label: Text('${d.minutes} min (~${d.budgetMb} MB)'),
                selected: widget.settings.offlineBankDuration == d,
                onSelected: (_) => widget.onSettingsChanged(
                  widget.settings.copyWith(offlineBankDuration: d),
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
            subtitle: Text(
              'Off: nothing is downloaded; ${ChildNameFormatter.subjectKeepsPlaying(profiles)} playing the built-in cards and the ones already saved on this device.',
            ),
            value: widget.settings.libraryPackMode == LibraryPackMode.remote,
            onChanged: (v) => widget.onSettingsChanged(
              widget.settings.copyWith(
                libraryPackMode:
                    v ? LibraryPackMode.remote : LibraryPackMode.bundled,
              ),
            ),
          ),
          SwitchListTile(
            key: const ValueKey('allow-cellular-library-switch'),
            contentPadding: EdgeInsets.zero,
            title: const Text(
              'Allow Mobile Data for YTS Offline Cards',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: const Text(
              'Off by default: new library cards only prefetch on Wi-Fi; offline/cellular cycles through cached cards.',
            ),
            value: widget.settings.allowCellularLibraryDownloads,
            onChanged: (v) => widget.onSettingsChanged(
              widget.settings.copyWith(allowCellularLibraryDownloads: v),
            ),
          ),
          if (widget.recalledCardCount > 0 &&
              widget.onOpenRecalledCards != null)
            ListTile(
              key: const ValueKey('controls-recalled-cards-tile'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(
                Icons.report_gmailerrorred_rounded,
                color: Color(0xFFB45309),
              ),
              title: Text(
                widget.recalledCardCount == 1
                    ? '1 recalled card'
                    : '${widget.recalledCardCount} recalled cards',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: const Text(
                'Hidden from the feed. See why, or remove the saved copies.',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: widget.onOpenRecalledCards,
            ),
          const Divider(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Text(
                  'Your Family Offline Cards Storage Cap',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              if (repo != null)
                Text(
                  '$usedMb MB / $capMb MB',
                  key: const ValueKey('family-offline-storage-meter-text'),
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: nearCap
                        ? const Color(0xFFDC2626)
                        : StorybookColors.accentSage,
                  ),
                ),
            ],
          ),
          if (repo != null) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: usage,
                minHeight: 8,
                color: nearCap
                    ? const Color(0xFFDC2626)
                    : StorybookColors.accentSage,
              ),
            ),
          ],
          const SizedBox(height: 6),
          Text(
            widget.settings.familyCloudConfig.isConfigured &&
                    widget.settings.autoOffloadBucket2
                ? 'Auto-Offload enabled: oldest cloud-backed family cards offload automatically when near cap. Isolated from YTS Offline Cards.'
                : '100% on-device. Isolated from YTS Offline Cards.',
            style: const TextStyle(
              fontSize: 12,
              color: Color(0xFF64748B),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: const [100, 250, 500, 1000].map((mb) {
              return ChoiceChip(
                label: Text('$mb MB'),
                selected: widget.settings.parentStudioCapMb == mb,
                onSelected: (_) => widget.onSettingsChanged(
                  widget.settings.copyWith(parentStudioCapMb: mb),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildFamilyCloudAndInvitesSection() {
    final configured = widget.settings.familyCloudConfig.isConfigured;
    final familyName = widget.settings.familyCloudConfig.familyName;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Family Cloud Sync & Contributors',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Card(
          color: StorybookColors.paperSageTint,
          child: Column(
            children: [
              if (widget.onOpenFamilyCloud != null)
                ListTile(
                  key: const ValueKey('controls-family-cloud-tile'),
                  leading: Icon(
                    configured
                        ? Icons.cloud_done_rounded
                        : Icons.cloud_outlined,
                    color: StorybookColors.accentSage,
                  ),
                  title: Text(
                    configured
                        ? 'Family Cloud Sync: $familyName'
                        : 'Family Cloud Sync',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    configured
                        ? 'Connected · Equal publishing across iOS & Android'
                        : 'Connect Google Drive (OAuth), iCloud, OneDrive, or WebDAV',
                    style: const TextStyle(fontSize: 12),
                  ),
                  trailing: configured && widget.onSyncFamilyCloud != null
                      ? IconButton(
                          icon: _syncingCloud
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.sync_rounded),
                          tooltip: 'Sync Now',
                          onPressed: _syncingCloud
                              ? null
                              : () async {
                                  setState(() => _syncingCloud = true);
                                  try {
                                    await widget.onSyncFamilyCloud!();
                                  } finally {
                                    if (mounted) {
                                      setState(() => _syncingCloud = false);
                                    }
                                  }
                                },
                        )
                      : const Icon(Icons.chevron_right_rounded),
                  onTap: widget.onOpenFamilyCloud,
                ),
              if (widget.onOpenFamilyCloud != null) ...[
                const Divider(height: 1),
                ListTile(
                  key: const ValueKey('controls-invite-contributors-btn'),
                  leading: const Icon(
                    Icons.person_add_alt_1_rounded,
                    color: StorybookColors.accentCoralBtn,
                  ),
                  title: const Text(
                    'Invite Contributors',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    'Share per-child folders by email or invite link (always free for grandparents & relatives)',
                    style: TextStyle(fontSize: 12),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: widget.onOpenFamilyCloud,
                ),
              ],
              if (widget.onOpenContributorJoin != null) ...[
                const Divider(height: 1),
                ListTile(
                  key: const ValueKey('controls-join-contributor-btn'),
                  leading: const Icon(
                    Icons.group_add_rounded,
                    color: Color(0xFF15803D),
                  ),
                  title: const Text(
                    'Join as an Invited Contributor',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    'Sign in with Google to auto-discover shared child folders or paste an invite link',
                    style: TextStyle(fontSize: 12),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: widget.onOpenContributorJoin,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAboutAndComplianceSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'About & Compliance',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Card(
          child: Column(
            children: [
              if (widget.entitlementService != null &&
                  widget.parentGateGuard != null) ...[
                ListTile(
                  key: const ValueKey('about-manage-plan-tile'),
                  leading: const Icon(
                    Icons.workspace_premium_rounded,
                    color: StorybookColors.accentCoralBtn,
                  ),
                  title: const Text('Subscription Plans (Core & Family Pro)'),
                  subtitle: Text(
                    switch (widget.entitlementService!.effectiveTier()) {
                      SubscriptionTier.familyPro =>
                        'Active: Family Pro (7-day offline grace enabled)',
                      SubscriptionTier.core => 'Active: Core',
                      SubscriptionTier.free =>
                        'Upgrade for full offline library & Family Cloud Sync',
                    },
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: _openPaywall,
                ),
                const Divider(height: 1),
              ],
              ListTile(
                key: const ValueKey('about-restore-purchases-tile'),
                leading: const Icon(Icons.restore_rounded),
                title: const Text('Restore Purchases'),
                subtitle: const Text(
                  'Restore Core or Family Pro from App Store / Google Play',
                ),
                onTap: _restorePurchases,
              ),
              if (widget.stateStore != null) ...[
                const Divider(height: 1),
                ListTile(
                  key: const ValueKey('about-backup-tile'),
                  leading: const Icon(Icons.backup_outlined),
                  title: const Text('Save / Restore Profiles & Settings'),
                  subtitle: const Text(
                    'Save or restore a dated snapshot on this device',
                  ),
                  onTap: _showExportImportDialog,
                ),
              ],
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.privacy_tip_outlined),
                title: const Text('Privacy Policy'),
                subtitle:
                    const Text('COPPA-compliant · Zero tracking or ads'),
                onTap: () => _showInfoDialog(
                  'Privacy Policy (Summary)',
                  'Your Tiny Syllabus is 100% offline-first and COPPA-compliant.\n\n'
                      '• Zero third-party analytics, ads, crash reporters, or device IDs.\n'
                      '• Android Advertising ID permission (AD_ID) is explicitly stripped.\n'
                      '• Kid profiles, birthdays, and history stay strictly on your device.\n'
                      '• Anonymous topic suggestions send only your typed idea and optional age band.',
                ),
              ),
              const Divider(height: 1),
              const ListTile(
                leading: Icon(Icons.mail_outline_rounded),
                title: Text('Support'),
                subtitle: Text('jen@striatumos.consulting'),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.attribution_rounded),
                title: const Text('CC BY / CC BY-SA Credits'),
                subtitle: const Text('Open educational asset attributions'),
                onTap: () => _showInfoDialog(
                  'CC BY / CC BY-SA Credits',
                  'Your Tiny Syllabus honors all Creative Commons Attribution (CC BY 4.0) and ShareAlike (CC BY-SA 4.0) open educational resources bundled in card packs.\n\n'
                      'Built-in cards include original sample HTML5 cards. Library packs list per-asset creator attributions here.',
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LangSliderRow extends StatelessWidget {
  const _LangSliderRow({
    required this.sliderKey,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final Key sliderKey;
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
          key: sliderKey,
          value: value.clamp(0, 100),
          min: 0,
          max: 100,
          divisions: 100,
          label: '${value.round()}%',
          onChanged: onChanged,
        ),
      ],
    );
  }
}

/// Modal dialog for saving and restoring dated on-device snapshots of
/// profiles and settings.
class _LocalBackupSnapshotsDialog extends StatefulWidget {
  const _LocalBackupSnapshotsDialog({
    required this.currentSettings,
    required this.stateStore,
    required this.onRestored,
    required this.parentMessenger,
  });

  final AppSettings currentSettings;
  final AppStateStore stateStore;
  final void Function(AppSettings updated) onRestored;
  final ScaffoldMessengerState? parentMessenger;

  @override
  State<_LocalBackupSnapshotsDialog> createState() =>
      _LocalBackupSnapshotsDialogState();
}

class _LocalBackupSnapshotsDialogState
    extends State<_LocalBackupSnapshotsDialog> {
  List<LocalBackupSnapshot> _snapshots = const [];
  bool _loading = true;
  bool _saving = false;
  bool _savedConfirmation = false;

  @override
  void initState() {
    super.initState();
    _loadSnapshots();
  }

  Future<void> _loadSnapshots() async {
    final loaded = await widget.stateStore.listBackupSnapshots();
    if (!mounted) return;
    setState(() {
      _snapshots = loaded;
      _loading = false;
    });
  }

  Future<void> _saveSnapshot() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _savedConfirmation = false;
    });
    await widget.stateStore.saveBackupSnapshot(widget.currentSettings);
    final refreshed = await widget.stateStore.listBackupSnapshots();
    if (!mounted) return;
    setState(() {
      _snapshots = refreshed;
      _saving = false;
      _savedConfirmation = true;
    });
    _showSnack('Profiles & settings saved.');
  }

  void _restoreSnapshot(LocalBackupSnapshot snapshot) {
    final restored =
        snapshot.settings.keepingDeviceZoneOf(widget.currentSettings);
    widget.onRestored(restored);
    Navigator.of(context).pop();
    _showSnack('Profiles & settings restored.');
  }

  String _formatSnapshotDate(DateTime utcDate) {
    final local = utcDate.toLocal();
    final date =
        '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
    final period = local.hour >= 12 ? 'PM' : 'AM';
    final hour12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final min = local.minute.toString().padLeft(2, '0');
    return '$date · $hour12:$min $period';
  }

  void _showSnack(String message) {
    final messenger =
        widget.parentMessenger ?? ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Save / Restore Profiles & Settings'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton.icon(
              key: const ValueKey('backup-save-btn'),
              onPressed: _saving ? null : _saveSnapshot,
              icon: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_rounded),
              label: const Text('Save'),
            ),
            if (_savedConfirmation) ...[
              const SizedBox(height: 8),
              const Text(
                'Current profiles & settings saved.',
                key: ValueKey('backup-save-confirmation'),
                style: TextStyle(
                  color: StorybookColors.accentSage,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: 18),
            const Text(
              'Restore',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: StorybookColors.inkPrimary,
              ),
            ),
            const SizedBox(height: 8),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              )
            else if (_snapshots.isEmpty)
              const Text(
                'No saved snapshots yet. Tap Save to create one.',
                style: TextStyle(
                  fontSize: 13,
                  color: StorybookColors.inkSecondary,
                ),
              )
            else
              for (final snap in _snapshots) ...[
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  color: StorybookColors.paperLinen,
                  child: ListTile(
                    dense: true,
                    title: Text(
                      _formatSnapshotDate(snap.savedAt),
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                      ),
                    ),
                    subtitle: Text(
                      snap.profileCount == 1
                          ? '1 profile'
                          : '${snap.profileCount} profiles',
                      style: const TextStyle(
                        fontSize: 12,
                        color: StorybookColors.inkSecondary,
                      ),
                    ),
                    trailing: FilledButton.tonal(
                      key: ValueKey('backup-restore-btn-${snap.id}'),
                      onPressed: () => _restoreSnapshot(snap),
                      child: const Text('Restore'),
                    ),
                  ),
                ),
              ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
