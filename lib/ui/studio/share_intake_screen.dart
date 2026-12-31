import 'package:flutter/material.dart';

import '../../models/kid_profile.dart';
import '../../models/parent_studio_card.dart';
import '../../services/share_intake/share_intake_service.dart';
import '../../storage/offline_storage_manager.dart';
import '../../storage/parent_studio_repository.dart';
import '../../studio/studio_media_services.dart';
import 'photo_studio_screen.dart';
import 'recipient_selector.dart';
import 'video_studio_screen.dart';

/// Intake screen opened when a parent or family contributor shares one or more
/// photos/videos into Your Tiny Syllabus from the Android or iOS Share Sheet.
///
/// Allows targeting one or more child profiles (or All Kids), saving straight
/// into Your Family Offline Cards, or customizing a single shared photo/video
/// in Photo Studio / Video Studio.
class ShareIntakeScreen extends StatefulWidget {
  const ShareIntakeScreen({
    super.key,
    required this.payload,
    required this.profiles,
    required this.repository,
    this.voiceRecorder,
    this.voicePlayer,
    this.audioMixer,
  });

  final ShareIntakePayload payload;
  final List<KidProfile> profiles;
  final ParentStudioRepository repository;
  final StudioVoiceRecorder? voiceRecorder;
  final StudioVoicePlayer? voicePlayer;
  final StudioAudioMixer? audioMixer;

  @override
  State<ShareIntakeScreen> createState() => _ShareIntakeScreenState();
}

class _ShareIntakeScreenState extends State<ShareIntakeScreen> {
  late final TextEditingController _titleController;
  List<PickedStudioMedia> _loadedMedia = const <PickedStudioMedia>[];
  List<String> _recipients = const [ParentStudioCardManifest.allKidsRecipient];
  bool _loading = true;
  bool _saving = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(
      text: widget.payload.sharedText ?? '',
    );
    _loadMediaItems();
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _loadMediaItems() async {
    final loaded = <PickedStudioMedia>[];
    for (final item in widget.payload.items) {
      final media = await item.toPickedStudioMedia();
      if (media != null) {
        loaded.add(media);
      }
    }
    if (!mounted) return;
    setState(() {
      _loadedMedia = loaded;
      _loading = false;
      if (loaded.isEmpty) {
        _errorText =
            'Could not read the shared photo or video. Try sharing again.';
      }
    });
  }

  int get _estimatedTotalBytes => _loadedMedia.fold<int>(
        0,
        (sum, m) => sum + m.bytes.length + 20 * 1024,
      );

  bool get _exceedsCap =>
      _loadedMedia.isNotEmpty &&
      widget.repository.wouldExceedCap(_estimatedTotalBytes);

  ParentStudioCardManifest _buildDraft(PickedStudioMedia media, int index) {
    final now = DateTime.now().toUtc();
    final id = 'shared_${now.microsecondsSinceEpoch}_$index';
    final baseTitle = _titleController.text.trim();
    final title = _loadedMedia.length > 1 && baseTitle.isNotEmpty
        ? '$baseTitle (${index + 1})'
        : baseTitle;

    return ParentStudioCardManifest(
      id: id,
      type: media.type,
      title: title,
      createdAt: now,
      recipientProfileIds: List<String>.from(_recipients),
      mediaFile: 'media${media.extension}',
      videoTrim: media.type == StudioCardType.video
          ? const VideoTrimConfig()
          : null,
    );
  }

  Future<void> _saveAllToFeed() async {
    if (_saving || _loadedMedia.isEmpty || _exceedsCap) return;
    setState(() {
      _saving = true;
      _errorText = null;
    });

    final savedCards = <ParentStudioCardManifest>[];
    try {
      for (var i = 0; i < _loadedMedia.length; i++) {
        final media = _loadedMedia[i];
        final manifest = _buildDraft(media, i);
        final saved = await widget.repository.saveCard(
          manifest: manifest,
          mediaBytes: media.bytes,
        );
        savedCards.add(saved);
      }
      if (!mounted) return;
      Navigator.of(context).pop<List<ParentStudioCardManifest>>(savedCards);
    } on StorageCapExceededException {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorText =
            'Your Family Offline Cards storage cap reached. Increase your cap in Controls or delete older cards.';
      });
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorText = 'Could not save shared media: $err';
      });
    }
  }

  Future<void> _customizeSingle() async {
    if (_loadedMedia.length != 1) return;
    final media = _loadedMedia.single;
    final draft = _buildDraft(media, 0);

    final saved = await Navigator.of(context).push<ParentStudioCardManifest>(
      MaterialPageRoute(
        builder: (_) => media.type == StudioCardType.photo
            ? PhotoStudioScreen(
                draftManifest: draft,
                media: media,
                repository: widget.repository,
                voiceRecorder: widget.voiceRecorder,
                voicePlayer: widget.voicePlayer,
              )
            : VideoStudioScreen(
                draftManifest: draft,
                media: media,
                repository: widget.repository,
                audioMixer: widget.audioMixer,
              ),
      ),
    );
    if (saved != null && mounted) {
      Navigator.of(context).pop<List<ParentStudioCardManifest>>([saved]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final count = _loadedMedia.length;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          count > 1 ? 'Add $count Shared Items' : 'Add Shared Moment',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_loadedMedia.isNotEmpty) ...[
                  SizedBox(
                    height: 170,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _loadedMedia.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 10),
                      itemBuilder: (context, index) {
                        final item = _loadedMedia[index];
                        final isPhoto = item.type == StudioCardType.photo;
                        return ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: Container(
                            width: _loadedMedia.length == 1 ? 280 : 140,
                            color: const Color(0xFF111827),
                            alignment: Alignment.center,
                            child: isPhoto
                                ? Image.memory(
                                    item.bytes,
                                    fit: BoxFit.cover,
                                    width: double.infinity,
                                    height: double.infinity,
                                    errorBuilder: (_, _, _) => const Icon(
                                      Icons.photo_rounded,
                                      size: 48,
                                      color: Colors.white54,
                                    ),
                                  )
                                : Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.videocam_rounded,
                                        size: 44,
                                        color: Colors.white,
                                      ),
                                      const SizedBox(height: 6),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                        ),
                                        child: Text(
                                          item.filename,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    key: const ValueKey('share-intake-title'),
                    controller: _titleController,
                    decoration: const InputDecoration(
                      labelText: 'Short title (optional)',
                      hintText: 'e.g. Zoo Trip or Grandma Hello',
                      border: OutlineInputBorder(),
                    ),
                    textCapitalization: TextCapitalization.sentences,
                  ),
                  const SizedBox(height: 20),
                  if (widget.profiles.length != 1) ...[
                    const Text(
                      'Who should see this?',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 8),
                  ],
                  RecipientSelector(
                    profiles: widget.profiles,
                    selectedRecipientIds: _recipients,
                    onChanged: (next) => setState(() => _recipients = next),
                  ),
                ],
                if (_exceedsCap || _errorText != null) ...[
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFFCA5A5)),
                    ),
                    child: Text(
                      _errorText ??
                          'Shared items exceed your Your Family Offline Cards storage cap. Raise the cap in Controls or delete older cards.',
                      style: const TextStyle(
                        color: Color(0xFF991B1B),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                FilledButton.icon(
                  key: const ValueKey('share-intake-save-btn'),
                  onPressed: (_saving || _loadedMedia.isEmpty || _exceedsCap)
                      ? null
                      : _saveAllToFeed,
                  icon: _saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.check_circle_rounded),
                  label: Text(
                    _saving
                        ? 'Saving…'
                        : count > 1
                            ? 'Save $count Cards to Feed'
                            : 'Save to Feed',
                  ),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    textStyle: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (_loadedMedia.length == 1) ...[
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const ValueKey('share-intake-customize-btn'),
                    onPressed: _saving ? null : _customizeSingle,
                    icon: const Icon(Icons.auto_awesome_rounded),
                    label: Text(
                      _loadedMedia.single.type == StudioCardType.photo
                          ? 'Customize in Photo Studio'
                          : 'Customize in Video Studio',
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      textStyle: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}
