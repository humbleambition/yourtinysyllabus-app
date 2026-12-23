import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../models/app_settings.dart';
import '../../models/parent_studio_card.dart';
import '../../storage/parent_studio_repository.dart';
import '../../studio/studio_media_services.dart';
import 'photo_studio_screen.dart';
import 'quick_save_sheet.dart';
import 'recipient_selector.dart';
import 'video_studio_screen.dart';

/// Parent Studio ("Made by You") Hub inside Parent Zone.
/// Shows Bucket 2 storage usage, a big "+ Add Photo / Video" CTA, and a grid of
/// existing Parent Studio cards with Preview, Edit Recipients, Export `.ytscard`,
/// and Delete actions.
class ParentStudioTab extends StatefulWidget {
  const ParentStudioTab({
    super.key,
    required this.settings,
    required this.repository,
    this.mediaPicker,
    this.shareService,
    this.voiceRecorder,
    this.onCardsChanged,
    this.onPreviewCard,
    this.onOpenStudioEditor,
    this.onOpenFamilyCloud,
    this.onSyncFamilyCloud,
    this.confirmGrownUp,
  });

  final AppSettings settings;
  final ParentStudioRepository repository;
  final StudioMediaPicker? mediaPicker;
  final StudioCardShareService? shareService;
  final StudioVoiceRecorder? voiceRecorder;
  final VoidCallback? onCardsChanged;
  final void Function(ParentStudioCardManifest card)? onPreviewCard;
  final Future<ParentStudioCardManifest?> Function(
    BuildContext context,
    ParentStudioCardManifest draftManifest,
    PickedStudioMedia media,
    Map<String, List<int>> extraAudioFiles,
  )? onOpenStudioEditor;
  final VoidCallback? onOpenFamilyCloud;
  final Future<void> Function()? onSyncFamilyCloud;

  /// Asked before a card is shared out of the app (the system share sheet
  /// leads to other apps). The Parent Zone passes its Parent Gate check.
  final Future<bool> Function()? confirmGrownUp;

  @override
  State<ParentStudioTab> createState() => _ParentStudioTabState();
}

class _ParentStudioTabState extends State<ParentStudioTab> {
  late final StudioMediaPicker _mediaPicker;
  late final StudioCardShareService _shareService;

  List<ParentStudioCardManifest> _cards = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _mediaPicker = widget.mediaPicker ?? ImagePickerStudioMediaPicker();
    _shareService = widget.shareService ?? const SharePlusCardShareService();
    _reloadCards();
  }

  Future<void> _reloadCards() async {
    final cards = await widget.repository.listCards();
    if (!mounted) return;
    setState(() {
      _cards = cards;
      _loading = false;
    });
  }

  String _formatMb(int bytes) {
    final mb = bytes / (1024 * 1024);
    return mb < 0.1 && bytes > 0 ? '<0.1' : mb.toStringAsFixed(1);
  }

  String _recipientSummary(ParentStudioCardManifest card) {
    if (card.isForAllKids) return 'All Kids';
    final names = <String>[];
    for (final id in card.recipientProfileIds) {
      final match = widget.settings.profiles.where((p) => p.id == id);
      if (match.isNotEmpty) {
        names.add(match.first.name);
      }
    }
    return names.isEmpty ? 'Selected Kids' : names.join(', ');
  }

  Future<void> _showAddMediaChooser() async {
    final choice = await showModalBottomSheet<({StudioCardType type, ImageSource source})>(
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
                  'Add Photo or Video',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
              ),
              ListTile(
                key: const ValueKey('pick-photo-gallery'),
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFE0E7FF),
                  child: Icon(Icons.photo_library_rounded, color: Color(0xFF4F46E5)),
                ),
                title: const Text('Photo from Library'),
                subtitle: const Text('Quick Save or open Photo Studio'),
                onTap: () => Navigator.of(ctx).pop(
                  (type: StudioCardType.photo, source: ImageSource.gallery),
                ),
              ),
              ListTile(
                key: const ValueKey('pick-video-gallery'),
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFFEF3C7),
                  child: Icon(Icons.video_library_rounded, color: Color(0xFFD97706)),
                ),
                title: const Text('Video from Library'),
                subtitle: const Text('Quick Save or open Video Studio'),
                onTap: () => Navigator.of(ctx).pop(
                  (type: StudioCardType.video, source: ImageSource.gallery),
                ),
              ),
              ListTile(
                key: const ValueKey('pick-photo-camera'),
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFDCFCE7),
                  child: Icon(Icons.camera_alt_rounded, color: Color(0xFF15803D)),
                ),
                title: const Text('Take a Photo'),
                onTap: () => Navigator.of(ctx).pop(
                  (type: StudioCardType.photo, source: ImageSource.camera),
                ),
              ),
              ListTile(
                key: const ValueKey('pick-video-camera'),
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFFCE7F3),
                  child: Icon(Icons.videocam_rounded, color: Color(0xFFBE185D)),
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
          profiles: widget.settings.profiles,
          repository: widget.repository,
          voiceRecorder: widget.voiceRecorder,
          onCustomize: widget.onOpenStudioEditor ?? _defaultOpenStudioEditor,
        ),
      ),
    );

    if (saved != null && mounted) {
      await _reloadCards();
      widget.onCardsChanged?.call();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Saved "${saved.title.isEmpty ? 'Made by You' : saved.title}" to Feed!',
            ),
          ),
        );
      }
    }
  }

  Future<ParentStudioCardManifest?> _defaultOpenStudioEditor(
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
          ),
        ),
      );
    }
    if (media.type == StudioCardType.video) {
      return Navigator.of(ctx).push<ParentStudioCardManifest>(
        MaterialPageRoute(
          builder: (_) => VideoStudioScreen(
            draftManifest: draftManifest,
            media: media,
            repository: widget.repository,
            initialExtraAudio: extraAudioFiles,
          ),
        ),
      );
    }
    return Future<ParentStudioCardManifest?>.value(null);
  }

  Future<void> _editRecipients(ParentStudioCardManifest card) async {
    var selected = List<String>.from(card.recipientProfileIds);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Edit Recipients'),
          content: SizedBox(
            width: 340,
            child: SingleChildScrollView(
              child: RecipientSelector(
                profiles: widget.settings.profiles,
                selectedRecipientIds: selected,
                onChanged: (next) => setDialogState(() => selected = next),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || !mounted) return;
    await widget.repository.updateCardMetadata(
      card.copyWith(recipientProfileIds: selected),
    );
    await _reloadCards();
    widget.onCardsChanged?.call();
  }

  Future<void> _exportCard(ParentStudioCardManifest card) async {
    final confirm = widget.confirmGrownUp;
    if (confirm != null && (!await confirm() || !mounted)) return;
    try {
      final zipBytes = await widget.repository.exportYtsCardBytes(card.id);
      await _shareService.shareYtsCard(
        cardId: card.id,
        title: card.title,
        zipBytes: zipBytes,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Exported .ytscard bundle.')),
        );
      }
    } catch (err) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Export failed: $err')),
        );
      }
    }
  }

  Future<void> _setApprovalStatus(
    ParentStudioCardManifest card,
    FamilyCardApprovalStatus status,
  ) async {
    await widget.repository.updateCardMetadata(
      card.copyWith(
        approvalStatus: status,
        playedCount: status == FamilyCardApprovalStatus.approved ? 0 : card.playedCount,
      ),
    );
    await _reloadCards();
    widget.onCardsChanged?.call();
  }

  Future<void> _deleteCard(ParentStudioCardManifest card) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Card?'),
        content: Text(
          'Remove "${card.title.isEmpty ? 'Made by You' : card.title}" from this device?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDC2626)),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    await widget.repository.deleteCard(card.id);
    await _reloadCards();
    widget.onCardsChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final usedMb = _formatMb(widget.repository.usedBytes);
    final capMb = (widget.repository.capBytes / (1024 * 1024)).round();
    final usage = widget.repository.usageFraction;
    final nearCap = usage >= 0.85;
    final pendingCards = _cards
        .where((c) => c.approvalStatus == FamilyCardApprovalStatus.pendingReview)
        .toList();
    final feedAndArchivedCards = _cards
        .where((c) => c.approvalStatus != FamilyCardApprovalStatus.pendingReview)
        .toList();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Bucket 2 Storage Meter
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Made by You Storage (Bucket 2)',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    Text(
                      '$usedMb MB / $capMb MB',
                      key: const ValueKey('bucket2-storage-meter-text'),
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: nearCap
                            ? const Color(0xFFDC2626)
                            : const Color(0xFF4F46E5),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: usage,
                    minHeight: 8,
                    color: nearCap
                        ? const Color(0xFFDC2626)
                        : const Color(0xFF4F46E5),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  widget.settings.familyCloudConfig.isConfigured &&
                          widget.settings.autoOffloadBucket2
                      ? 'Auto-Offload enabled: oldest cloud-backed cards offload automatically when near cap. Bucket 1 is isolated.'
                      : '100% on-device. Isolated from your Library Offline Bank (Bucket 1).',
                  style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                ),
              ],
            ),
          ),
        ),
        if (widget.onOpenFamilyCloud != null) ...[
          const SizedBox(height: 10),
          Card(
            color: const Color(0xFFEEF2FF),
            child: ListTile(
              key: const ValueKey('studio-family-cloud-tile'),
              leading: Icon(
                widget.settings.familyCloudConfig.isConfigured
                    ? Icons.cloud_done_rounded
                    : Icons.cloud_outlined,
                color: const Color(0xFF4F46E5),
              ),
              title: Text(
                widget.settings.familyCloudConfig.isConfigured
                    ? 'Family Cloud: ${widget.settings.familyCloudConfig.familyName}'
                    : 'Family Cloud Sync & Invite Grandparents',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                widget.settings.familyCloudConfig.isConfigured
                    ? 'Connected · Equal publishing across iOS & Android'
                    : 'Bring Your Own Cloud (WebDAV) · Free Contributor Mode',
                style: const TextStyle(fontSize: 12),
              ),
              trailing: widget.settings.familyCloudConfig.isConfigured &&
                      widget.onSyncFamilyCloud != null
                  ? IconButton(
                      icon: const Icon(Icons.sync_rounded),
                      tooltip: 'Sync Now',
                      onPressed: () async {
                        await widget.onSyncFamilyCloud!();
                        await _reloadCards();
                      },
                    )
                  : const Icon(Icons.chevron_right_rounded),
              onTap: widget.onOpenFamilyCloud,
            ),
          ),
        ],
        const SizedBox(height: 16),

        // Big + Add Photo / Video button
        FilledButton.icon(
          key: const ValueKey('studio-add-media-btn'),
          onPressed: _showAddMediaChooser,
          icon: const Icon(Icons.add_photo_alternate_rounded, size: 24),
          label: const Text('+ Add Photo / Video'),
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 18),
            textStyle: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        const SizedBox(height: 20),

        if (pendingCards.isNotEmpty) ...[
          const Text(
            'Needs Parent Review',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          ...pendingCards.map((card) {
            return Card(
              color: const Color(0xFFFFFBEB),
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: Icon(
                  card.type == StudioCardType.photo
                      ? Icons.photo_rounded
                      : Icons.videocam_rounded,
                  color: const Color(0xFFD97706),
                ),
                title: Text(
                  card.title.isEmpty ? 'Family Upload' : card.title,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text('For ${_recipientSummary(card)} · Pending review'),
                trailing: Wrap(
                  spacing: 4,
                  children: [
                    if (widget.onPreviewCard != null)
                      IconButton(
                        tooltip: 'Preview',
                        icon: const Icon(Icons.play_circle_outline),
                        onPressed: () => widget.onPreviewCard!(card),
                      ),
                    FilledButton(
                      key: ValueKey('approve-card-${card.id}'),
                      onPressed: () => _setApprovalStatus(
                        card,
                        FamilyCardApprovalStatus.approved,
                      ),
                      child: const Text('Approve'),
                    ),
                    IconButton(
                      tooltip: 'Delete',
                      icon: const Icon(
                        Icons.delete_outline,
                        color: Color(0xFFDC2626),
                      ),
                      onPressed: () => _deleteCard(card),
                    ),
                  ],
                ),
              ),
            );
          }),
          const SizedBox(height: 12),
        ],

        if (_loading)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: CircularProgressIndicator(),
            ),
          )
        else if (feedAndArchivedCards.isEmpty && pendingCards.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                children: const [
                  Icon(
                    Icons.auto_awesome_rounded,
                    size: 48,
                    color: Color(0xFF4F46E5),
                  ),
                  SizedBox(height: 12),
                  Text(
                    'Create your first family card!',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                  SizedBox(height: 6),
                  Text(
                    'Turn a favorite photo or short video into an interactive card with voice hotspots, stickers, peekaboo clouds, or music — saved 100% locally.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Color(0xFF475569)),
                  ),
                ],
              ),
            ),
          )
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: feedAndArchivedCards.length,
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 260,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 0.72,
            ),
            itemBuilder: (context, index) {
              final card = feedAndArchivedCards[index];
              final mediaFile = widget.repository.mediaFileForCard(card);
              final isPhoto = card.type == StudioCardType.photo;
              final isArchived =
                  card.approvalStatus == FamilyCardApprovalStatus.archived;

              return Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (isPhoto && mediaFile.existsSync())
                            Image.file(
                              mediaFile,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => const ColoredBox(
                                color: Color(0xFF1E293B),
                                child: Icon(
                                  Icons.photo_rounded,
                                  color: Colors.white54,
                                  size: 40,
                                ),
                              ),
                            )
                          else
                            const ColoredBox(
                              color: Color(0xFF1E293B),
                              child: Icon(
                                Icons.videocam_rounded,
                                color: Colors.white70,
                                size: 42,
                              ),
                            ),
                          Positioned(
                            top: 8,
                            left: 8,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black54,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                isPhoto ? 'Photo' : 'Video',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                          if (isArchived)
                            Positioned(
                              bottom: 8,
                              left: 8,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF475569),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: const Text(
                                  'Archived',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            )
                          else if (card.peekabooEnabled || card.hotspots.isNotEmpty)
                            Positioned(
                              top: 8,
                              right: 8,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF4F46E5),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  card.peekabooEnabled
                                      ? 'Peekaboo'
                                      : '${card.hotspots.length} taps',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            card.title.isEmpty ? 'Made by You' : card.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _recipientSummary(card),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF4F46E5),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.play_circle_outline, size: 20),
                            tooltip: 'Preview',
                            onPressed: widget.onPreviewCard == null
                                ? null
                                : () => widget.onPreviewCard!(card),
                          ),
                          IconButton(
                            icon: const Icon(Icons.people_outline, size: 20),
                            tooltip: 'Edit Recipients',
                            onPressed: () => _editRecipients(card),
                          ),
                          IconButton(
                            icon: const Icon(Icons.ios_share_rounded, size: 20),
                            tooltip: 'Export .ytscard',
                            onPressed: () => _exportCard(card),
                          ),
                          if (isArchived)
                            IconButton(
                              key: ValueKey('unarchive-card-${card.id}'),
                              icon: const Icon(Icons.replay_rounded, size: 20),
                              tooltip: 'Put Back in Feed',
                              onPressed: () => _setApprovalStatus(
                                card,
                                FamilyCardApprovalStatus.approved,
                              ),
                            ),
                          IconButton(
                            icon: const Icon(
                              Icons.delete_outline,
                              size: 20,
                              color: Color(0xFFDC2626),
                            ),
                            tooltip: 'Delete',
                            onPressed: () => _deleteCard(card),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }
}
