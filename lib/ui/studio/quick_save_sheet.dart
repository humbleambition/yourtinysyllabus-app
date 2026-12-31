import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/kid_profile.dart';
import '../../models/parent_studio_card.dart';
import '../../storage/offline_storage_manager.dart';
import '../../storage/parent_studio_repository.dart';
import '../../studio/studio_media_services.dart';
import 'recipient_selector.dart';
import '../theme/storybook_theme.dart';

/// Fast 2-Tap Upload ("Quick Save") screen:
/// Pick photo/video -> optional title/voice label + Recipient Checkboxes ->
/// Save to Feed in 1 tap, or tap "Customize / Make It Fun" to open Photo or
/// Video Studio.
class QuickSaveStudioScreen extends StatefulWidget {
  const QuickSaveStudioScreen({
    super.key,
    required this.media,
    required this.profiles,
    required this.repository,
    this.voiceRecorder,
    this.voicePlayer,
    this.onCustomize,
  });

  final PickedStudioMedia media;
  final List<KidProfile> profiles;
  final ParentStudioRepository repository;
  final StudioVoiceRecorder? voiceRecorder;
  final StudioVoicePlayer? voicePlayer;
  final Future<ParentStudioCardManifest?> Function(
    BuildContext context,
    ParentStudioCardManifest draftManifest,
    PickedStudioMedia media,
    Map<String, List<int>> extraAudioFiles,
  )? onCustomize;

  @override
  State<QuickSaveStudioScreen> createState() => _QuickSaveStudioScreenState();
}

class _QuickSaveStudioScreenState extends State<QuickSaveStudioScreen> {
  final TextEditingController _titleController = TextEditingController();
  late final StudioVoiceRecorder _recorder;
  late final bool _ownsRecorder;
  late final StudioVoicePlayer _voicePlayer;
  late final bool _ownsVoicePlayer;

  List<String> _recipients = const [ParentStudioCardManifest.allKidsRecipient];
  RecordedVoiceClip? _voiceLabel;
  bool _recording = false;
  bool _recordingBusy = false;
  bool _saving = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _ownsRecorder = widget.voiceRecorder == null;
    _recorder = widget.voiceRecorder ?? PlatformStudioVoiceRecorder();
    _ownsVoicePlayer = widget.voicePlayer == null;
    _voicePlayer = widget.voicePlayer ?? PlatformStudioVoicePlayer();
  }

  @override
  void deactivate() {
    unawaited(_voicePlayer.stop());
    super.deactivate();
  }

  @override
  void dispose() {
    unawaited(_voicePlayer.stop());
    if (_ownsVoicePlayer) {
      unawaited(_voicePlayer.dispose());
    }
    if (_ownsRecorder) {
      unawaited(_recorder.dispose());
    }
    _titleController.dispose();
    super.dispose();
  }

  int get _estimatedBundleBytes =>
      widget.media.bytes.length +
      (_voiceLabel?.bytes.length ?? 0) +
      20 * 1024; // ~20 KB overhead for HTML5 player & manifest

  bool get _exceedsCap => widget.repository.wouldExceedCap(_estimatedBundleBytes);

  ParentStudioCardManifest _buildDraftManifest() {
    final now = DateTime.now().toUtc();
    final id = 'studio_${now.microsecondsSinceEpoch}';
    final mediaFile = 'media${widget.media.extension}';
    final voiceFile = _voiceLabel != null
        ? 'audio/voice_label${_voiceLabel!.extension}'
        : null;

    return ParentStudioCardManifest(
      id: id,
      type: widget.media.type,
      title: _titleController.text.trim(),
      createdAt: now,
      recipientProfileIds: List<String>.from(_recipients),
      mediaFile: mediaFile,
      voiceLabelFile: voiceFile,
      videoTrim: widget.media.type == StudioCardType.video
          ? const VideoTrimConfig()
          : null,
    );
  }

  Map<String, List<int>> _buildExtraAudio() {
    if (_voiceLabel == null) return const {};
    return {'audio/voice_label${_voiceLabel!.extension}': _voiceLabel!.bytes};
  }

  Future<void> _toggleVoiceRecording() async {
    if (_recordingBusy) return;
    _recordingBusy = true;
    try {
      if (_recording) {
        final clip = await _recorder.stopRecording();
        if (!mounted) return;
        setState(() {
          _recording = false;
          if (clip != null && clip.bytes.isNotEmpty) {
            _voiceLabel = clip;
            _errorText = null;
          } else {
            _errorText = 'Could not capture audio. Please try recording again.';
          }
        });
      } else {
        await _voicePlayer.stop();
        await _recorder.startRecording();
        if (!mounted) return;
        setState(() {
          _recording = _recorder.isRecording;
          _errorText = _recording
              ? null
              : 'Microphone is unavailable. Please allow microphone access in Settings.';
        });
      }
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _recording = false;
        _errorText = 'Voice recording failed: $err';
      });
    } finally {
      _recordingBusy = false;
    }
  }

  Future<void> _toggleVoicePlayback() async {
    final clip = _voiceLabel;
    if (clip == null) return;
    if (_voicePlayer.isPlaying) {
      await _voicePlayer.stop();
      return;
    }
    await _voicePlayer.playClip(clip);
  }

  Future<void> _saveQuick() async {
    if (_saving || _exceedsCap) return;
    await _voicePlayer.stop();
    if (_recorder.isRecording) {
      await _recorder.cancelRecording();
    }
    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      final manifest = _buildDraftManifest();
      final saved = await widget.repository.saveCard(
        manifest: manifest,
        mediaBytes: widget.media.bytes,
        extraAudioFiles: _buildExtraAudio(),
      );
      if (!mounted) return;
      Navigator.of(context).pop<ParentStudioCardManifest>(saved);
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
        _errorText = 'Could not save card: $err';
      });
    }
  }

  Future<void> _openStudioEditor() async {
    final handler = widget.onCustomize;
    if (handler == null) return;
    await _voicePlayer.stop();
    if (!mounted) return;
    final draft = _buildDraftManifest();
    final saved = await handler(
      context,
      draft,
      widget.media,
      _buildExtraAudio(),
    );
    if (saved != null && mounted) {
      Navigator.of(context).pop<ParentStudioCardManifest>(saved);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isPhoto = widget.media.type == StudioCardType.photo;
    final sizeMb =
        (widget.media.bytes.length / (1024 * 1024)).toStringAsFixed(2);

    return PopScope(
      onPopInvokedWithResult: (_, _) {
        unawaited(_voicePlayer.stop());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            isPhoto ? 'Quick Save Photo' : 'Quick Save Video',
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
        body: Column(
          children: [
            // Prominent one-tap quick-post escape hatch right up front.
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              decoration: BoxDecoration(
                color: StorybookColors.paperCream,
                border: Border(
                  bottom: BorderSide(color: Colors.black.withValues(alpha: 0.08)),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: FilledButton.icon(
                      key: const ValueKey('quick-save-submit'),
                      onPressed: (_saving || _exceedsCap) ? null : _saveQuick,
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
                            ? 'Posting…'
                            : (isPhoto ? 'Post Photo' : 'Post Whole Video'),
                      ),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        textStyle: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                  if (widget.onCustomize != null) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: OutlinedButton.icon(
                        key: const ValueKey('quick-save-customize'),
                        onPressed: _saving ? null : _openStudioEditor,
                        icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                        label: const Text('Customize'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          textStyle: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
            // Media preview header
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: Container(
                height: 200,
                color: const Color(0xFF111827),
                alignment: Alignment.center,
                child: isPhoto
                    ? Image.memory(
                        widget.media.bytes,
                        fit: BoxFit.cover,
                        width: double.infinity,
                        height: double.infinity,
                        errorBuilder: (_, _, _) => const Icon(
                          Icons.photo_rounded,
                          size: 56,
                          color: Colors.white54,
                        ),
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.videocam_rounded,
                            size: 56,
                            color: Colors.white,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            widget.media.filename,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            '$sizeMb MB',
                            style: const TextStyle(color: Colors.white70),
                          ),
                        ],
                      ),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('quick-save-title'),
              controller: _titleController,
              decoration: const InputDecoration(
                labelText: 'Short title (optional)',
                hintText: 'e.g. Grandma’s Puppy or Park Slide',
                border: OutlineInputBorder(),
              ),
              textCapitalization: TextCapitalization.sentences,
            ),
            const SizedBox(height: 12),
            Card(
              margin: EdgeInsets.zero,
              child: ValueListenableBuilder<bool>(
                valueListenable: _voicePlayer.playingListenable,
                builder: (context, isPlayingVoice, _) {
                  return ListTile(
                    leading: Icon(
                      _recording
                          ? Icons.stop_circle_rounded
                          : Icons.mic_rounded,
                      color:
                          _recording ? StorybookColors.danger : StorybookColors.accentCoralBtn,
                    ),
                    title: Text(
                      _recording
                          ? 'Recording voice label…'
                          : _voiceLabel != null
                              ? 'Voice label recorded (${(_voiceLabel!.durationMs / 1000).toStringAsFixed(1)}s)'
                              : 'Optional voice label',
                    ),
                    subtitle: const Text('Tap to record a short greeting'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_voiceLabel != null && !_recording) ...[
                          IconButton(
                            key: const ValueKey('quick-save-play-voice-btn'),
                            tooltip: isPlayingVoice
                                ? 'Stop voice label'
                                : 'Play voice label',
                            icon: Icon(
                              isPlayingVoice
                                  ? Icons.stop_rounded
                                  : Icons.play_arrow_rounded,
                              color: StorybookColors.accentCoralBtn,
                            ),
                            onPressed: _toggleVoicePlayback,
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline),
                            tooltip: 'Remove voice label',
                            onPressed: () async {
                              await _voicePlayer.stop();
                              if (!mounted) return;
                              setState(() => _voiceLabel = null);
                            },
                          ),
                        ],
                        FilledButton.tonal(
                          key: const ValueKey('quick-save-record-voice-btn'),
                          onPressed: _toggleVoiceRecording,
                          child: Text(_recording ? 'Stop' : 'Record'),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 20),
            if (widget.profiles.length != 1) ...[
              const Text(
                'Who should see this card?',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
            ],
            RecipientSelector(
              profiles: widget.profiles,
              selectedRecipientIds: _recipients,
              onChanged: (next) => setState(() => _recipients = next),
            ),
            if (_exceedsCap || _errorText != null) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFFCA5A5)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.warning_amber_rounded,
                        color: Color(0xFFB91C1C)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _errorText ??
                            'This card would exceed your Your Family Offline Cards cap. Raise the cap in Controls or remove an older card.',
                        style: const TextStyle(
                          color: Color(0xFF991B1B),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
          ],
        ),
            ),
          ],
        ),
      ),
    );
  }
}
