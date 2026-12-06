import 'package:flutter/material.dart';

import '../../models/app_settings.dart';
import '../../services/suggestion_service.dart';
import '../../storage/app_state_store.dart';
import '../../storage/parent_studio_repository.dart';
import 'content_controls_tab.dart';
import 'profiles_tab.dart';
import 'recently_seen_tab.dart';
import 'suggest_and_about_tab.dart';

/// Locked Parent Zone host screen (only reachable after passing Parent Gate).
class ParentZoneScreen extends StatefulWidget {
  const ParentZoneScreen({
    super.key,
    required this.initialSettings,
    required this.stateStore,
    required this.suggestionService,
    required this.onSettingsChanged,
    this.studioRepository,
    this.isParentDeviceHome = false,
    this.onPreviewKidFeed,
  });

  final AppSettings initialSettings;
  final AppStateStore stateStore;
  final SuggestionService suggestionService;
  final void Function(AppSettings updated) onSettingsChanged;
  final ParentStudioRepository? studioRepository;
  final bool isParentDeviceHome;
  final VoidCallback? onPreviewKidFeed;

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
  }

  void _applySettings(AppSettings updated) {
    setState(() => _settings = updated);
    widget.onSettingsChanged(updated);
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
        0 => ProfilesTab(
            settings: _settings,
            onSettingsChanged: _applySettings,
          ),
        1 => activeProfile != null
            ? RecentlySeenTab(
                profile: activeProfile,
                onProfileChanged: (p) =>
                    _applySettings(_settings.updateProfile(p)),
              )
            : const Center(child: Text('Add a child profile first.')),
        2 => activeProfile != null
            ? ContentControlsTab(
                settings: _settings,
                profile: activeProfile,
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
          ),
      },
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
        destinations: const [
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
