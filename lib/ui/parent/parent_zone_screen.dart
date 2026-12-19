import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/app_settings.dart';
import '../../models/parent_studio_card.dart';
import '../../services/billing/entitlement_models.dart';
import '../../services/billing/entitlement_service.dart';
import '../../services/family_cloud/family_cloud_models.dart';
import '../../services/family_cloud/family_cloud_provider.dart';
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
import 'recently_seen_tab.dart';
import 'suggest_and_about_tab.dart';

/// Locked Parent Zone host screen (only reachable after passing Parent Gate,
/// or directly on launch when Parent Device Mode is enabled).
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
    this.onStudioCardsChanged,
    this.onPreviewStudioCard,
    this.onOpenStudioEditor,
    this.isParentDeviceHome = false,
    this.onPreviewKidFeed,
    this.onSyncFamilyCloud,
    this.familyCloudProviderFactory,
    this.onOpenContributorJoin,
    this.entitlementService,
    this.parentGateGuard,
    this.onEntitlementUpdated,
    this.availableTopics = const <String>{},
  });

  final AppSettings initialSettings;
  final AppStateStore stateStore;
  final SuggestionService suggestionService;
  final void Function(AppSettings updated) onSettingsChanged;
  final ParentStudioRepository? studioRepository;
  final StudioMediaPicker? mediaPicker;
  final StudioCardShareService? shareService;
  final StudioVoiceRecorder? voiceRecorder;
  final VoidCallback? onStudioCardsChanged;
  final void Function(ParentStudioCardManifest card)? onPreviewStudioCard;
  final Future<ParentStudioCardManifest?> Function(
    BuildContext context,
    ParentStudioCardManifest draftManifest,
    PickedStudioMedia media,
    Map<String, List<int>> extraAudioFiles,
  )? onOpenStudioEditor;
  final bool isParentDeviceHome;
  final VoidCallback? onPreviewKidFeed;
  final Future<FamilySyncResult?> Function()? onSyncFamilyCloud;
  final FamilyCloudProvider Function(FamilyCloudConfig config)?
      familyCloudProviderFactory;
  final VoidCallback? onOpenContributorJoin;
  final EntitlementService? entitlementService;

  /// Stands in front of the paywall, Restore and subscription management.
  /// Without it those entry points stay closed, also in Parent Device Mode,
  /// where this screen opens with no gate.
  final ParentGateGuard? parentGateGuard;
  final void Function(EntitlementSnapshot snapshot)? onEntitlementUpdated;
  final Set<String> availableTopics;

  @override
  State<ParentZoneScreen> createState() => _ParentZoneScreenState();
}

class _ParentZoneScreenState extends State<ParentZoneScreen> {
  late AppSettings _settings;
  int _tabIndex = 0;

  @override
  void initState() {
    super.initState();
    _settings = widget.initialSettings;
    _tabIndex = widget.isParentDeviceHome ? 0 : 0;
  }

  @override
  void didUpdateWidget(covariant ParentZoneScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialSettings != oldWidget.initialSettings) {
      _settings = widget.initialSettings;
    }
  }

  void _applySettings(AppSettings updated) {
    setState(() => _settings = updated);
    widget.onSettingsChanged(updated);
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

  void _openFamilyCloud() {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => FamilyCloudScreen(
          settings: _settings,
          onSettingsChanged: _applySettings,
          onSyncNow: widget.onSyncFamilyCloud,
          providerFactory: widget.familyCloudProviderFactory,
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

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.isParentDeviceHome ? 'Parent Studio & Zone' : 'Parent Zone',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        automaticallyImplyLeading: false,
        leading: widget.isParentDeviceHome
            ? null
            : IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                tooltip: 'Back to Kid Feed',
                onPressed: () => Navigator.of(context).pop(),
              ),
        actions: [
          if (widget.isParentDeviceHome && widget.onPreviewKidFeed != null)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton.tonalIcon(
                onPressed: widget.onPreviewKidFeed,
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: const Text('Preview Kid Feed'),
              ),
            ),
        ],
      ),
      body: switch (_tabIndex) {
        0 => widget.studioRepository != null
            ? ParentStudioTab(
                settings: _settings,
                repository: widget.studioRepository!,
                mediaPicker: widget.mediaPicker,
                shareService: widget.shareService,
                voiceRecorder: widget.voiceRecorder,
                onCardsChanged: widget.onStudioCardsChanged,
                onPreviewCard: widget.onPreviewStudioCard,
                onOpenStudioEditor: widget.onOpenStudioEditor,
                onOpenFamilyCloud: _openFamilyCloud,
                onSyncFamilyCloud: widget.onSyncFamilyCloud == null
                    ? null
                    : () async {
                        await widget.onSyncFamilyCloud!();
                      },
              )
            : const Center(child: Text('Parent Studio storage initializing…')),
        1 => ProfilesTab(
            settings: _settings,
            onSettingsChanged: _applySettings,
          ),
        2 => activeProfile != null
            ? RecentlySeenTab(
                profile: activeProfile,
                onProfileChanged: (p) =>
                    _applySettings(_settings.updateProfile(p)),
              )
            : const Center(child: Text('Add a child profile first.')),
        3 => activeProfile != null
            ? ContentControlsTab(
                settings: _settings,
                profile: activeProfile,
                availableTopics: widget.availableTopics,
                onSettingsChanged: _applySettings,
                onProfileChanged: (p) =>
                    _applySettings(_settings.updateProfile(p)),
              )
            : const Center(child: Text('Add a child profile first.')),
        _ => SuggestAndAboutTab(
            settings: _settings,
            stateStore: widget.stateStore,
            suggestionService: widget.suggestionService,
            onSettingsChanged: _applySettings,
            entitlementService: widget.entitlementService,
            parentGateGuard: widget.parentGateGuard,
            onEntitlementUpdated: (snap) {
              widget.onEntitlementUpdated?.call(snap);
              if (mounted) setState(() {});
            },
          ),
      },
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
        destinations: const [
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
    );
  }
}
