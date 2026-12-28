import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/app_settings.dart';
import '../../models/kid_profile.dart';
import '../../models/parent_studio_card.dart';
import '../../models/transition_timer_models.dart';
import '../../services/billing/entitlement_models.dart';
import '../../services/billing/entitlement_service.dart';
import '../../services/family_cloud/family_cloud_models.dart';
import '../../services/family_cloud/family_cloud_provider.dart';
import '../../services/family_cloud/google_drive_oauth_service.dart';
import '../../services/library_packs/card_recalls.dart';
import '../../services/suggestion_service.dart';
import '../../storage/app_state_store.dart';
import '../../storage/parent_studio_repository.dart';
import '../../studio/studio_media_services.dart';
import '../gate/parent_gate_guard.dart';
import '../studio/parent_studio_tab.dart';
import 'content_controls_tab.dart';
import 'family_cloud_screen.dart';
import 'paywall_screen.dart';
import 'profiles_tab.dart';
import 'recalled_cards_notice.dart';
import 'recently_seen_tab.dart';
import 'suggest_and_about_tab.dart';
import 'transition_timer_tab.dart';

/// Parent Zone host screen. On a kid device it is reachable only after the
/// Parent Gate. On a device set to open in the Parent Zone
/// ([DeviceStartZone.parentZone]) it is the home screen. The gate stands at
/// the way in from the Kids Zone, not inside: Studio, Family Cloud, uploads,
/// sharing, backups, plans and Restore all open freely here (A-GATE-1).
/// Money and the start-zone switch still check that the Parent Zone really is
/// open ([ParentGateGuard], A-GATE-2); in here that check passes without
/// asking anything.
class ParentZoneScreen extends StatefulWidget {
  const ParentZoneScreen({
    super.key,
    required this.initialSettings,
    required this.stateStore,
    required this.suggestionService,
    required this.onSettingsChanged,
    this.studioRepository,
    this.mediaPicker,
    this.shareService,
    this.voiceRecorder,
    this.voicePlayer,
    this.audioMixer,
    this.onStudioCardsChanged,
    this.onPreviewStudioCard,
    this.onOpenStudioEditor,
    this.isDeviceHome = false,
    this.onEnterKidsZone,
    this.recallLedger,
    this.onSyncFamilyCloud,
    this.familyCloudProviderFactory,
    this.googleOAuthService,
    this.onOpenContributorJoin,
    this.entitlementService,
    this.parentGateGuard,
    this.onEntitlementUpdated,
    this.availableTopics = const <String>{},
    this.onPublishRemoteTimer,
    this.clock,
  });

  final AppSettings initialSettings;
  final AppStateStore stateStore;
  final SuggestionService suggestionService;
  final void Function(AppSettings updated) onSettingsChanged;
  final ParentStudioRepository? studioRepository;
  final StudioMediaPicker? mediaPicker;
  final StudioCardShareService? shareService;
  final StudioVoiceRecorder? voiceRecorder;
  final StudioVoicePlayer? voicePlayer;
  final StudioAudioMixer? audioMixer;
  final VoidCallback? onStudioCardsChanged;
  final void Function(ParentStudioCardManifest card)? onPreviewStudioCard;
  final Future<ParentStudioCardManifest?> Function(
    BuildContext context,
    ParentStudioCardManifest draftManifest,
    PickedStudioMedia media,
    Map<String, List<int>> extraAudioFiles,
  )? onOpenStudioEditor;

  /// This screen is the device's home screen, not one pushed over the feed.
  final bool isDeviceHome;

  /// The one "Kids Zone" switch: called with the child who is playing.
  final void Function(String profileId)? onEnterKidsZone;

  /// Recalled cards and their notes (A-RECALL-1).
  final CardRecallLedger? recallLedger;
  final Future<FamilySyncResult?> Function()? onSyncFamilyCloud;
  final FamilyCloudProvider Function(FamilyCloudConfig config)?
      familyCloudProviderFactory;
  final GoogleDriveOAuthService? googleOAuthService;
  final VoidCallback? onOpenContributorJoin;
  final EntitlementService? entitlementService;

  /// Stands in front of the paywall, Restore and subscription management,
  /// and in front of setting a kid device to open in the Parent Zone. Without
  /// it those entry points stay closed.
  final ParentGateGuard? parentGateGuard;
  final void Function(EntitlementSnapshot snapshot)? onEntitlementUpdated;
  final Set<String> availableTopics;
  final Future<String?> Function(TransitionTimerConfig config)?
      onPublishRemoteTimer;
  final DateTime Function()? clock;

  @override
  State<ParentZoneScreen> createState() => _ParentZoneScreenState();
}

class _ParentZoneScreenState extends State<ParentZoneScreen> {
  late AppSettings _settings;
  late int _tabIndex;

  static int resolveInitialTabIndex(AppSettings settings) {
    return switch (settings.parentZoneLandingPage) {
      ParentZoneLandingPage.transitionTimer => 0,
      ParentZoneLandingPage.parentStudio => 1,
      ParentZoneLandingPage.controls => 4,
      ParentZoneLandingPage.lastVisited =>
        _indexForTabKey(settings.lastVisitedParentTab),
    };
  }

  static int _indexForTabKey(String rawKey) => switch (rawKey) {
        'timer' => 0,
        'studio' => 1,
        'profiles' => 2,
        'history' => 3,
        'controls' => 4,
        'suggest' => 5,
        _ => 0,
      };

  static String _tabKeyForIndex(int index) => switch (index) {
        0 => 'timer',
        1 => 'studio',
        2 => 'profiles',
        3 => 'history',
        4 => 'controls',
        5 => 'suggest',
        _ => 'timer',
      };

  @override
  void initState() {
    super.initState();
    _settings = widget.initialSettings;
    _tabIndex = resolveInitialTabIndex(_settings);
  }

  @override
  void didUpdateWidget(covariant ParentZoneScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialSettings != oldWidget.initialSettings) {
      _settings = widget.initialSettings;
    }
  }

  void _applySettings(AppSettings updated) {
    final next = updated.parentZoneLandingPage ==
                ParentZoneLandingPage.lastVisited &&
            _settings.parentZoneLandingPage !=
                ParentZoneLandingPage.lastVisited
        ? updated.copyWith(lastVisitedParentTab: _tabKeyForIndex(_tabIndex))
        : updated;
    setState(() => _settings = next);
    widget.onSettingsChanged(next);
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

  Future<void> _switchToKidsZone() async {
    final enter = widget.onEnterKidsZone;
    final profiles = _settings.profiles;
    if (enter == null || profiles.isEmpty) return;
    var profileId = (_settings.activeProfile ?? profiles.first).id;
    if (profiles.length > 1) {
      final picked = await showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          key: const ValueKey('kids-zone-child-picker'),
          title: const Text('Who is playing?'),
          children: [
            for (final child in profiles)
              SimpleDialogOption(
                key: ValueKey('kids-zone-child-${child.id}'),
                onPressed: () => Navigator.of(ctx).pop(child.id),
                child: Row(
                  children: [
                    Text(child.avatar, style: const TextStyle(fontSize: 28)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        child.name,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
      if (picked == null || !mounted) return;
      profileId = picked;
    }
    enter(profileId);
  }

  Future<void> _changeStartZone(DeviceStartZone zone) async {
    if (zone == _settings.deviceStartZone) return;
    if (zone == DeviceStartZone.parentZone) {
      // Only from inside the Parent Zone: there the check passes without
      // asking again. Reached any other way, the gate comes first.
      final guard = widget.parentGateGuard;
      if (guard == null) return;
      if (!await guard.ensureCleared(context) || !mounted) return;
    }
    _applySettings(
      _settings.copyWith(deviceStartZone: zone, kidsZoneOpen: false),
    );
  }

  Future<void> _openRecalledCards() async {
    final ledger = widget.recallLedger;
    if (ledger == null) return;
    await showRecalledCardsDialog(context, ledger);
    if (mounted) setState(() {});
  }

  Future<void> _openFamilyCloud() async {
    // No gate of its own: being in the Parent Zone is enough (A-GATE-1).
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => FamilyCloudScreen(
          settings: _settings,
          onSettingsChanged: _applySettings,
          onSyncNow: widget.onSyncFamilyCloud,
          providerFactory: widget.familyCloudProviderFactory,
          googleOAuthService: widget.googleOAuthService,
          onOpenContributorJoin: widget.onOpenContributorJoin,
          isFamilyPro: widget.entitlementService?.hasFamilyPro() ?? true,
          isFamilyProResolver: widget.entitlementService != null
              ? () => widget.entitlementService!.hasFamilyPro()
              : null,
          onOpenPaywall: widget.entitlementService != null &&
                  widget.parentGateGuard != null
              ? () => unawaited(_openPaywall())
              : null,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final activeProfile = _settings.activeProfile;
    final hasKidsZoneSwitch =
        widget.onEnterKidsZone != null && _settings.profiles.isNotEmpty;
    final recallLedger = widget.recallLedger;
    final unseenRecalls = recallLedger?.unseenNoteCount ?? 0;
    final isCompact =
        _settings.parentZoneLayoutDensity == ParentZoneLayoutDensity.compact;

    final baseTheme = Theme.of(context);
    final zonedTheme = baseTheme.copyWith(
      visualDensity:
          isCompact ? VisualDensity.compact : VisualDensity.standard,
    );

    return Theme(
      data: zonedTheme,
      child: Scaffold(
        appBar: AppBar(
          title: const Text(
            'Parent Zone',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          automaticallyImplyLeading: false,
          leading: widget.isDeviceHome || hasKidsZoneSwitch
              ? null
              : IconButton(
                  icon: const Icon(Icons.arrow_back_rounded),
                  tooltip: 'Back to Kid Feed',
                  onPressed: () => Navigator.of(context).pop(),
                ),
          actions: [
            if (hasKidsZoneSwitch)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: FilledButton.tonalIcon(
                  key: const ValueKey('parent-zone-kids-zone-btn'),
                  onPressed: _switchToKidsZone,
                  icon: const Icon(Icons.child_care_rounded, size: 18),
                  label: const Text('Kids Zone'),
                ),
              ),
          ],
        ),
        body: Column(
          children: [
            if (recallLedger != null && unseenRecalls > 0)
              RecallNoticeBanner(
                unseenCount: unseenRecalls,
                onOpen: _openRecalledCards,
              ),
            Expanded(child: _buildTab(activeProfile)),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          height: isCompact ? 62 : null,
          selectedIndex: _tabIndex,
          onDestinationSelected: (idx) {
            setState(() => _tabIndex = idx);
            final key = _tabKeyForIndex(idx);
            if (_settings.parentZoneLandingPage ==
                    ParentZoneLandingPage.lastVisited &&
                _settings.lastVisitedParentTab != key) {
              _applySettings(_settings.copyWith(lastVisitedParentTab: key));
            }
          },
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.timer_rounded),
              label: 'Timer',
            ),
            NavigationDestination(
              icon: Icon(Icons.auto_awesome_rounded),
              label: 'Studio',
            ),
            NavigationDestination(
              icon: Icon(Icons.child_care_rounded),
              label: 'Profiles',
            ),
            NavigationDestination(
              icon: Icon(Icons.history_rounded),
              label: 'History',
            ),
            NavigationDestination(
              icon: Icon(Icons.tune_rounded),
              label: 'Controls',
            ),
            NavigationDestination(
              icon: Icon(Icons.lightbulb_outline_rounded),
              label: 'Suggest',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTab(KidProfile? activeProfile) {
    return switch (_tabIndex) {
      0 => TransitionTimerTab(
          settings: _settings,
          onSettingsChanged: _applySettings,
          clock: widget.clock,
          onPublishRemoteTimer: widget.onPublishRemoteTimer,
          onOpenFamilyCloud: () => unawaited(_openFamilyCloud()),
        ),
      1 => widget.studioRepository != null
          ? ParentStudioTab(
              settings: _settings,
              repository: widget.studioRepository!,
              mediaPicker: widget.mediaPicker,
              shareService: widget.shareService,
              voiceRecorder: widget.voiceRecorder,
              voicePlayer: widget.voicePlayer,
              audioMixer: widget.audioMixer,
              onCardsChanged: widget.onStudioCardsChanged,
              onPreviewCard: widget.onPreviewStudioCard,
              onOpenStudioEditor: widget.onOpenStudioEditor,
            )
          : const Center(child: Text('Parent Studio storage initializing…')),
      2 => ProfilesTab(
          settings: _settings,
          onSettingsChanged: _applySettings,
        ),
      3 => activeProfile != null
          ? RecentlySeenTab(
              profile: activeProfile,
              onProfileChanged: (p) =>
                  _applySettings(_settings.updateProfile(p)),
            )
          : const Center(child: Text('Add a child profile first.')),
      4 => ContentControlsTab(
          settings: _settings,
          profile: activeProfile,
          stateStore: widget.stateStore,
          studioRepository: widget.studioRepository,
          availableTopics: widget.availableTopics,
          onSettingsChanged: _applySettings,
          onProfileChanged: activeProfile == null
              ? null
              : (p) => _applySettings(_settings.updateProfile(p)),
          onDeviceStartZoneChanged: widget.parentGateGuard == null
              ? null
              : (zone) => unawaited(_changeStartZone(zone)),
          onOpenTransitionTimer: () {
            setState(() => _tabIndex = 0);
            if (_settings.lastVisitedParentTab != 'timer') {
              _applySettings(_settings.copyWith(lastVisitedParentTab: 'timer'));
            }
          },
          recalledCardCount: widget.recallLedger?.notes.length ?? 0,
          onOpenRecalledCards: () => unawaited(_openRecalledCards()),
          onOpenFamilyCloud: () => unawaited(_openFamilyCloud()),
          onSyncFamilyCloud: widget.onSyncFamilyCloud == null
              ? null
              : () async {
                  await widget.onSyncFamilyCloud!();
                },
          onOpenContributorJoin: widget.onOpenContributorJoin,
          entitlementService: widget.entitlementService,
          parentGateGuard: widget.parentGateGuard,
          onEntitlementUpdated: (snap) {
            widget.onEntitlementUpdated?.call(snap);
            if (mounted) setState(() {});
          },
        ),
      _ => SuggestAndAboutTab(
          settings: _settings,
          suggestionService: widget.suggestionService,
        ),
    };
  }
}
