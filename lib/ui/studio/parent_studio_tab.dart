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
import '../theme/storybook_theme.dart';

/// Parent Studio ("Made by You") Hub inside Parent Zone.
/// Shows the "+ Add Photo / Video" CTA, pending parent reviews, and a grid of
/// existing Parent Studio cards with Preview, Edit Recipients, Export `.ytscard`,
/// and Delete actions. Storage meters, Family Cloud Sync, and Invite Contributors
/// live under the Controls tab.
class ParentStudioTab extends StatefulWidget {
  const ParentStudioTab({
    super.key,
    required this.settings,
    required this.repository,
    this.mediaPicker,
    this.shareService,
    this.voiceRecorder,
    this.voicePlayer,
    this.audioMixer,
    this.onCardsChanged,
    this.onPreviewCard,
    this.onOpenStudioEditor,
  });

  final AppSettings settings;
  final ParentStudioRepository repository;
  final StudioMediaPicker? mediaPicker;
  final StudioCardShareService? shareService;
  final StudioVoiceRecorder? voiceRecorder;
  final StudioVoicePlayer? voicePlayer;
  final StudioAudioMixer? audioMixer;
  final VoidCallback? onCardsChanged;
  final void Function(ParentStudioCardManifest card)? onPreviewCard;
  final Future<ParentStudioCardManifest?> Function(
    BuildContext context,
    ParentStudioCardManifest draftManifest,
    PickedStudioMedia media,
    Map<String, List<int>> extraAudioFiles,
  )? onOpenStudioEditor;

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

  String _recipientSummary(ParentStudioCardManifest card) {
    if (card.isForAllKids) {
      if (widget.settings.profiles.length == 1) {
        return widget.settings.profiles.first.name;
      }
      return 'All Kids';
    }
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
    final choice =
        await showModalBottomSheet<({StudioCardType type, ImageSource source})>(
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
                  backgroundColor: StorybookColors.paperCoralTint,
                  child: Icon(Icons.photo_library_rounded,
                      color: StorybookColors.accentCoralBtn),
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
                  child: Icon(Icons.video_library_rounded,
                      color: Color(0xFFD97706)),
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
                  child:
                      Icon(Icons.camera_alt_rounded, color: Color(0xFF15803D)),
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
          profiles: widget.settings.profiles,
          repository: widget.repository,
          voiceRecorder: widget.voiceRecorder,
          voicePlayer: widget.voicePlayer,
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
            voicePlayer: widget.voicePlayer,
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
            audioMixer: widget.audioMixer,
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
        playedCount:
            status == FamilyCardApprovalStatus.approved ? 0 : card.playedCount,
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
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
            ),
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
    final pendingCards = _cards
        .where((c) => c.approvalStatus == FamilyCardApprovalStatus.pendingReview)
        .toList();
    final feedAndArchivedCards = _cards
        .where((c) => c.approvalStatus != FamilyCardApprovalStatus.pendingReview)
        .toList();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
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
                    color: StorybookColors.accentCoralBtn,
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
                    style: TextStyle(color: StorybookColors.inkSecondary),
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
                                  color: StorybookColors.inkSecondary,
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
                          else if (card.peekabooEnabled ||
                              card.hotspots.isNotEmpty)
                            Positioned(
                              top: 8,
                              right: 8,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: StorybookColors.accentCoralBtn,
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
                              color: StorybookColors.accentCoralBtn,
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
                            icon:
                                const Icon(Icons.play_circle_outline, size: 20),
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
                            icon:
                                const Icon(Icons.ios_share_rounded, size: 20),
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
