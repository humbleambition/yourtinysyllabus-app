import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../models/app_settings.dart';
import '../../models/kid_profile.dart';
import '../../models/parent_studio_card.dart';
import '../../services/family_cloud/family_cloud_sync_service.dart';
import '../../storage/parent_studio_repository.dart';
import '../../studio/studio_media_services.dart';
import 'photo_studio_screen.dart';
import 'quick_save_sheet.dart';
import 'video_studio_screen.dart';
import '../theme/storybook_theme.dart';

/// Streamlined Contributor Studio for remote parents or grandparents (iOS & Android).
///
/// 100% Free — reuses Phase 2's Fast 2-Tap Upload, Photo Studio, Video Studio,
/// and Kid Recipient Checkboxes, and pushes `.ytscard` bundles straight into
/// the shared Family Cloud folder with equal publishing rights.
class ContributorStudioScreen extends StatefulWidget {
  const ContributorStudioScreen({
    super.key,
    required this.settings,
    required this.repository,
    required this.syncService,
    required this.onExitContributorMode,
    this.mediaPicker,
    this.voiceRecorder,
    this.voicePlayer,
    this.audioMixer,
  });

  final AppSettings settings;
  final ParentStudioRepository repository;
  final FamilyCloudSyncService syncService;
  final VoidCallback onExitContributorMode;
  final StudioMediaPicker? mediaPicker;
  final StudioVoiceRecorder? voiceRecorder;
  final StudioVoicePlayer? voicePlayer;
  final StudioAudioMixer? audioMixer;

  @override
  State<ContributorStudioScreen> createState() =>
      _ContributorStudioScreenState();
}

class _ContributorStudioScreenState extends State<ContributorStudioScreen> {
  late final StudioMediaPicker _mediaPicker;
  List<ParentStudioCardManifest> _sentCards = const [];
  bool _loading = true;
  bool _syncing = false;
  String? _statusBanner;
  bool _waitingForWifi = false;

  @override
  void initState() {
    super.initState();
    _mediaPicker = widget.mediaPicker ?? ImagePickerStudioMediaPicker();
    _loadSentCards();
  }

  List<KidProfile> get _recipientProfiles {
    if (widget.settings.contributorKidRoster.isNotEmpty) {
      return widget.settings.contributorKidRoster
          .map(
            (k) => KidProfile(
              id: k.id,
              name: k.name,
              avatar: k.avatar,
              birthday: DateTime(2022, 6, 15),
            ),
          )
          .toList();
    }
    return widget.settings.profiles;
  }

  Future<void> _loadSentCards() async {
    await widget.syncService.initialize();
    final cards = await widget.repository.listCards();
    if (!mounted) return;
    setState(() {
      _sentCards = cards;
      _loading = false;
    });
  }

  /// Mobile data is used only when the sender taps "Send with mobile data".
  Future<void> _retryPendingUploads({bool useMobileData = false}) async {
    setState(() => _syncing = true);
    final res = await widget.syncService.syncNow(
      forceCellular: useMobileData,
      uploadLocalCards: true,
    );
    await _loadSentCards();
    if (!mounted) return;
    setState(() {
      _syncing = false;
      _waitingForWifi = res.skippedDueToOffline && !useMobileData;
      _statusBanner = _waitingForWifi
          ? _waitingForWifiText
          : res.uploadedIds.isNotEmpty
          ? 'Sent ${res.uploadedIds.length} card(s) to ${widget.settings.familyCloudConfig.familyName}!'
          : (res.hasErrors
              ? 'Could not reach the family folder. Your cards are saved; tap Retry later.'
              : 'All cards are up to date in Family Cloud.');
    });
  }

  static const _waitingForWifiText =
      'Saved on this phone. Tap Retry when you are on Wi-Fi, or send it now with mobile data.';

  Future<void> _addAndSendCard() async {
    final choice = await showModalBottomSheet<
        ({StudioCardType type, ImageSource source})>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'Send Photo or Video to Family',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
              ),
              ListTile(
                key: const ValueKey('contributor-pick-photo'),
                leading: const CircleAvatar(
                  backgroundColor: StorybookColors.paperCoralTint,
                  child: Icon(Icons.photo_library_rounded,
                      color: StorybookColors.accentCoralBtn),
                ),
                title: const Text('Photo from Library'),
                subtitle: const Text('Quick Send or open Photo Studio'),
                onTap: () => Navigator.of(ctx).pop(
                  (type: StudioCardType.photo, source: ImageSource.gallery),
                ),
              ),
              ListTile(
                key: const ValueKey('contributor-pick-video'),
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFFEF3C7),
                  child: Icon(Icons.video_library_rounded,
                      color: Color(0xFFD97706)),
                ),
                title: const Text('Video from Library'),
                subtitle: const Text('Quick Send or open Video Studio'),
                onTap: () => Navigator.of(ctx).pop(
                  (type: StudioCardType.video, source: ImageSource.gallery),
                ),
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFDCFCE7),
                  child: Icon(Icons.camera_alt_rounded,
                      color: Color(0xFF15803D)),
                ),
                title: const Text('Take a Photo'),
                onTap: () => Navigator.of(ctx).pop(
                  (type: StudioCardType.photo, source: ImageSource.camera),
                ),
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFFCE7F3),
                  child:
                      Icon(Icons.videocam_rounded, color: Color(0xFFBE185D)),
                ),
                title: const Text('Record a Video'),
                onTap: () => Navigator.of(ctx).pop(
                  (type: StudioCardType.video, source: ImageSource.camera),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (choice == null || !mounted) return;
    final picked = choice.type == StudioCardType.photo
        ? await _mediaPicker.pickPhoto(source: choice.source)
        : await _mediaPicker.pickVideo(source: choice.source);
    if (picked == null || !mounted) return;

    final saved = await Navigator.of(context).push<ParentStudioCardManifest>(
      MaterialPageRoute(
        builder: (_) => QuickSaveStudioScreen(
          media: picked,
          profiles: _recipientProfiles,
          repository: widget.repository,
          voiceRecorder: widget.voiceRecorder,
          voicePlayer: widget.voicePlayer,
          onCustomize: _openStudioEditor,
        ),
      ),
    );

    if (saved == null || !mounted) return;

    setState(() => _syncing = true);
    final uploaded = await widget.syncService.publishLocalCard(saved.id);
    final waitingForWifi =
        !uploaded && !await widget.syncService.canUseNetwork();
    await _loadSentCards();
    if (!mounted) return;
    setState(() {
      _syncing = false;
      _waitingForWifi = waitingForWifi;
      _statusBanner = uploaded
          ? 'Sent "${saved.title.isEmpty ? 'Family Card' : saved.title}" straight to ${widget.settings.familyCloudConfig.familyName}!'
          : waitingForWifi
              ? _waitingForWifiText
              : 'Saved on this phone, not sent yet. Tap Retry to try again.';
    });
  }

  Future<ParentStudioCardManifest?> _openStudioEditor(
    BuildContext ctx,
    ParentStudioCardManifest draftManifest,
    PickedStudioMedia media,
    Map<String, List<int>> extraAudioFiles,
  ) {
    if (media.type == StudioCardType.photo) {
      return Navigator.of(ctx).push<ParentStudioCardManifest>(
        MaterialPageRoute(
          builder: (_) => PhotoStudioScreen(
            draftManifest: draftManifest,
            media: media,
            repository: widget.repository,
            initialExtraAudio: extraAudioFiles,
            voiceRecorder: widget.voiceRecorder,
            voicePlayer: widget.voicePlayer,
          ),
        ),
      );
    }
    return Navigator.of(ctx).push<ParentStudioCardManifest>(
      MaterialPageRoute(
        builder: (_) => VideoStudioScreen(
          draftManifest: draftManifest,
          media: media,
          repository: widget.repository,
          initialExtraAudio: extraAudioFiles,
          audioMixer: widget.audioMixer,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final familyName = widget.settings.familyCloudConfig.familyName;
    final pendingCount = widget.syncService.pendingUploadIds.length;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Contributor Studio',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          if (pendingCount > 0)
            TextButton.icon(
              onPressed: _syncing ? null : _retryPendingUploads,
              icon: const Icon(Icons.cloud_upload_rounded, size: 18),
              label: Text('Retry ($pendingCount)'),
            ),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'exit') widget.onExitContributorMode();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'exit',
                child: Text('Switch to Full Parent / Child Setup'),
              ),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            color: StorybookColors.paperSageTint,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.cloud_done_rounded,
                          color: StorybookColors.accentSage),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          familyName,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: StorybookColors.inkPrimary,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFDCFCE7),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'FREE',
                          style: TextStyle(
                            color: Color(0xFF15803D),
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    widget.settings.familyCloudConfig.childFolders.length > 1
                        ? 'Zero server middleman: clips upload straight into ${widget.settings.familyCloudConfig.childFolders.length} shared child folders (${widget.settings.familyCloudConfig.providerType.displayName} · Invite-Only).'
                        : widget.settings.familyCloudConfig.childFolders.isNotEmpty
                            ? 'Zero server middleman: clips upload straight into ${widget.settings.familyCloudConfig.childFolders.values.first.folderName} (${widget.settings.familyCloudConfig.childFolders.values.first.provider.displayName} · Invite-Only).'
                            : 'Every card you create pushes straight to the family folder — zero server middleman.',
                    style: const TextStyle(fontSize: 13, color: Color(0xFF334155)),
                  ),
                  if (_recipientProfiles.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      children: _recipientProfiles
                          .map((p) => Chip(label: Text('${p.avatar} ${p.name}')))
                          .toList(),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const ValueKey('contributor-send-media-btn'),
            onPressed: _syncing ? null : _addAndSendCard,
            icon: const Icon(Icons.send_rounded, size: 22),
            label: Text(
              _syncing
                  ? 'Sending to Family Cloud...'
                  : '+ Send Photo / Video to Family',
            ),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 18),
              textStyle: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          if (_statusBanner != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFDCFCE7),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _statusBanner!,
                style: const TextStyle(
                  color: Color(0xFF14532D),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (_waitingForWifi)
              TextButton.icon(
                key: const ValueKey('contributor-use-mobile-data-btn'),
                onPressed: _syncing
                    ? null
                    : () => _retryPendingUploads(useMobileData: true),
                icon: const Icon(Icons.signal_cellular_alt_rounded, size: 18),
                label: const Text('Send with mobile data'),
              ),
          ],
          const SizedBox(height: 20),
          const Text(
            'Cards You\'ve Sent',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else if (_sentCards.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Tap "+ Send Photo / Video to Family" to send a voice photo, Peekaboo surprise, or short video to the kids!',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Color(0xFF64748B)),
                ),
              ),
            )
          else
            ..._sentCards.map((card) {
              final synced = widget.syncService.isCardSyncedToCloud(card.id);
              return Card(
                child: ListTile(
                  leading: Icon(
                    card.type == StudioCardType.photo
                        ? Icons.photo_rounded
                        : Icons.videocam_rounded,
                    color: StorybookColors.accentCoralBtn,
                  ),
                  title: Text(
                    card.title.isEmpty ? 'Family Card' : card.title,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    synced ? 'Synced to Family Cloud' : 'Queued for Wi-Fi upload',
                  ),
                  trailing: Icon(
                    synced
                        ? Icons.cloud_done_rounded
                        : Icons.schedule_rounded,
                    color: synced
                        ? const Color(0xFF15803D)
                        : const Color(0xFFD97706),
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}
