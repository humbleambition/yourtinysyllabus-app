import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../models/parent_studio_card.dart';
import '../../storage/offline_storage_manager.dart';
import '../../storage/parent_studio_repository.dart';
import '../theme/storybook_theme.dart';
import '../../studio/studio_audio_library.dart';
import '../../studio/studio_media_services.dart';
import '../../studio/wipe_coordinate_mapper.dart';

enum _PhotoToolTab {
  hotspots,
  stickers,
  crop,
}

/// Interactive Photo Studio editor:
/// - Crop & Rotate (9:16 fill/fit + 90° rotate)
/// - Draggable/scalable kid-friendly stickers
/// - Interactive Tap-Zone Hotspots (normalized x, y with voice recording +
///   voice preview playback or SFX)
/// - Peekaboo Reveal toggle
class PhotoStudioScreen extends StatefulWidget {
  const PhotoStudioScreen({
    super.key,
    required this.draftManifest,
    required this.media,
    required this.repository,
    this.initialExtraAudio = const {},
    this.voiceRecorder,
    this.voicePlayer,
  });

  final ParentStudioCardManifest draftManifest;
  final PickedStudioMedia media;
  final ParentStudioRepository repository;
  final Map<String, List<int>> initialExtraAudio;
  final StudioVoiceRecorder? voiceRecorder;
  final StudioVoicePlayer? voicePlayer;

  @override
  State<PhotoStudioScreen> createState() => _PhotoStudioScreenState();
}

class _PhotoStudioScreenState extends State<PhotoStudioScreen> {
  late final StudioVoiceRecorder _recorder;
  late final bool _ownsRecorder;
  late final StudioVoicePlayer _voicePlayer;
  late final bool _ownsVoicePlayer;

  late PhotoCropConfig _crop;
  late List<PhotoHotspot> _hotspots;
  late List<PhotoSticker> _stickers;
  late bool _peekabooEnabled;
  late Map<String, List<int>> _audioFiles;
  final Map<String, String> _audioFilePaths = <String, String>{};

  _PhotoToolTab _activeTool = _PhotoToolTab.hotspots;
  String? _selectedStickerId;
  bool _saving = false;
  int _idCounter = 1;

  @override
  void initState() {
    super.initState();
    _ownsRecorder = widget.voiceRecorder == null;
    _recorder = widget.voiceRecorder ?? PlatformStudioVoiceRecorder();
    _ownsVoicePlayer = widget.voicePlayer == null;
    _voicePlayer = widget.voicePlayer ?? PlatformStudioVoicePlayer();
    _crop = widget.draftManifest.crop;
    _hotspots = List<PhotoHotspot>.from(widget.draftManifest.hotspots);
    _stickers = List<PhotoSticker>.from(widget.draftManifest.stickers);
    _peekabooEnabled = widget.draftManifest.peekabooEnabled;
    _audioFiles = Map<String, List<int>>.from(widget.initialExtraAudio);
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
    super.dispose();
  }

  String _nextId(String prefix) => '${prefix}_${_idCounter++}';

  Future<void> _onCanvasTapUp(TapUpDetails details, Size canvasSize) async {
    if (_activeTool != _PhotoToolTab.hotspots) {
      setState(() => _selectedStickerId = null);
      return;
    }
    final norm = WipeCoordinateMapper.clientToNormalized(
      clientPosition: details.localPosition,
      stageRect: Offset.zero & canvasSize,
    );
    if (norm == null) return;

    final newHotspot = PhotoHotspot(
      id: _nextId('hs'),
      x: norm.dx.clamp(0.05, 0.95),
      y: norm.dy.clamp(0.05, 0.95),
      sfxId: 'boing',
    );
    await _editHotspotSheet(newHotspot, isNew: true);
  }

  Future<void> _editHotspotSheet(
    PhotoHotspot hotspot, {
    required bool isNew,
  }) async {
    var labelText = hotspot.label;
    String? selectedSfx = hotspot.sfxId;
    String? recordedAudioFile = hotspot.audioFile;
    List<int>? recordedBytes =
        recordedAudioFile != null ? _audioFiles[recordedAudioFile] : null;
    String? recordedLocalPath =
        recordedAudioFile != null ? _audioFilePaths[recordedAudioFile] : null;
    bool recording = false;

    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                16,
                16,
                MediaQuery.of(ctx).viewInsets.bottom + 16,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        isNew ? 'Add Tap-Zone Sound' : 'Edit Tap-Zone Sound',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (!isNew)
                        IconButton(
                          icon: const Icon(
                            Icons.delete_outline,
                            color: Color(0xFFDC2626),
                          ),
                          tooltip: 'Remove Hotspot',
                          onPressed: () {
                            unawaited(_voicePlayer.stop());
                            Navigator.of(ctx).pop('delete');
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const ValueKey('hotspot-label-input'),
                    initialValue: labelText,
                    onChanged: (v) => labelText = v,
                    decoration: const InputDecoration(
                      labelText: 'Optional label (e.g. Doggy!)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  // Record & Play Back Voice option
                  Card(
                    margin: EdgeInsets.zero,
                    color: recordedAudioFile != null
                        ? StorybookColors.paperSageTint
                        : null,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _voicePlayer.playingListenable,
                      builder: (context, isPlayingVoice, _) {
                        return ListTile(
                          leading: Icon(
                            recording
                                ? Icons.stop_circle_rounded
                                : Icons.mic_rounded,
                            color: recording
                                ? Colors.red
                                : StorybookColors.accentCoralBtn,
                          ),
                          title: Text(
                            recording
                                ? 'Recording voice…'
                                : recordedAudioFile != null
                                    ? 'Voice clip attached'
                                    : 'Record a short voice clip',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (recordedBytes != null &&
                                  recordedBytes!.isNotEmpty &&
                                  !recording)
                                IconButton(
                                  key: const ValueKey('hotspot-play-voice-btn'),
                                  tooltip: isPlayingVoice
                                      ? 'Stop voice preview'
                                      : 'Play voice preview',
                                  icon: Icon(
                                    isPlayingVoice
                                        ? Icons.stop_rounded
                                        : Icons.play_arrow_rounded,
                                    color: StorybookColors.accentCoralBtn,
                                  ),
                                  onPressed: () async {
                                    if (isPlayingVoice) {
                                      await _voicePlayer.stop();
                                      return;
                                    }
                                    final ext = recordedAudioFile != null &&
                                            p
                                                .extension(recordedAudioFile!)
                                                .isNotEmpty
                                        ? p.extension(recordedAudioFile!)
                                        : '.wav';
                                    await _voicePlayer.playBytes(
                                      Uint8List.fromList(recordedBytes!),
                                      extension: ext,
                                      filePath: recordedLocalPath,
                                    );
                                  },
                                ),
                              FilledButton.tonal(
                                key: const ValueKey('hotspot-record-btn'),
                                onPressed: () async {
                                  if (recording) {
                                    final clip = await _recorder.stopRecording();
                                    setSheetState(() {
                                      recording = false;
                                      if (clip != null) {
                                        recordedAudioFile =
                                            'audio/${hotspot.id}${clip.extension}';
                                        recordedBytes = clip.bytes;
                                        recordedLocalPath = clip.filePath;
                                        selectedSfx = null;
                                      }
                                    });
                                  } else {
                                    await _voicePlayer.stop();
                                    await _recorder.startRecording();
                                    setSheetState(() => recording = true);
                                  }
                                },
                                child: Text(recording ? 'Stop' : 'Record'),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Or pick a fun sound effect:',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: StudioAudioLibrary.photoSfx.map((sfx) {
                      final isSelected =
                          recordedAudioFile == null && selectedSfx == sfx.id;
                      return ChoiceChip(
                        key: ValueKey('hotspot-sfx-${sfx.id}'),
                        label: Text('${sfx.emoji} ${sfx.label}'),
                        selected: isSelected,
                        onSelected: (_) {
                          unawaited(_voicePlayer.stop());
                          setSheetState(() {
                            selectedSfx = sfx.id;
                            recordedAudioFile = null;
                            recordedBytes = null;
                            recordedLocalPath = null;
                          });
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 18),
                  FilledButton(
                    key: const ValueKey('hotspot-save-btn'),
                    onPressed: recording
                        ? null
                        : () {
                            unawaited(_voicePlayer.stop());
                            Navigator.of(ctx).pop('save');
                          },
                    child: const Text('Save Tap-Zone'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );

    if (recording && _recorder.isRecording) {
      await _recorder.cancelRecording();
    }
    unawaited(_voicePlayer.stop());

    if (!mounted) return;
    if (result == 'delete') {
      setState(() {
        _hotspots.removeWhere((h) => h.id == hotspot.id);
        if (hotspot.audioFile != null) {
          _audioFiles.remove(hotspot.audioFile);
          _audioFilePaths.remove(hotspot.audioFile);
        }
      });
    } else if (result == 'save') {
      final updated = hotspot.copyWith(
        label: labelText.trim(),
        audioFile: recordedAudioFile,
        clearAudioFile: recordedAudioFile == null,
        sfxId: selectedSfx,
        clearSfxId: selectedSfx == null,
      );
      setState(() {
        if (recordedAudioFile != null && recordedBytes != null) {
          _audioFiles[recordedAudioFile!] = recordedBytes!;
          if (recordedLocalPath != null) {
            _audioFilePaths[recordedAudioFile!] = recordedLocalPath!;
          }
        }
        final idx = _hotspots.indexWhere((h) => h.id == updated.id);
        if (idx >= 0) {
          _hotspots[idx] = updated;
        } else {
          _hotspots.add(updated);
        }
      });
    }
  }

  void _addSticker(StudioStickerPreset preset) {
    final sticker = PhotoSticker(
      id: _nextId('stk'),
      stickerKey: preset.key,
      glyph: preset.glyph,
      x: 0.5,
      y: 0.5,
      scale: 1.0,
    );
    setState(() {
      _stickers.add(sticker);
      _selectedStickerId = sticker.id;
      _activeTool = _PhotoToolTab.stickers;
    });
  }

  void _updateStickerPosition(
    String stickerId,
    Offset delta,
    Size canvasSize,
  ) {
    if (canvasSize.width <= 0 || canvasSize.height <= 0) return;
    final idx = _stickers.indexWhere((s) => s.id == stickerId);
    if (idx < 0) return;
    final current = _stickers[idx];
    setState(() {
      _stickers[idx] = current.copyWith(
        x: current.x + delta.dx / canvasSize.width,
        y: current.y + delta.dy / canvasSize.height,
      );
    });
  }

  Future<void> _savePhotoCard() async {
    if (_saving) return;
    await _voicePlayer.stop();
    if (_recorder.isRecording) {
      await _recorder.cancelRecording();
    }
    setState(() => _saving = true);

    try {
      final finalManifest = widget.draftManifest.copyWith(
        crop: _crop,
        hotspots: _hotspots,
        stickers: _stickers,
        peekabooEnabled: _peekabooEnabled,
      );
      final saved = await widget.repository.saveCard(
        manifest: finalManifest,
        mediaBytes: widget.media.bytes,
        extraAudioFiles: _audioFiles,
      );
      if (!mounted) return;
      Navigator.of(context).pop<ParentStudioCardManifest>(saved);
    } on StorageCapExceededException {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Your Family Offline Cards storage cap exceeded. Increase cap in Controls or delete older cards.',
          ),
        ),
      );
    } catch (err) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save photo card: $err')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final selectedSticker = _selectedStickerId == null
        ? null
        : _stickers.where((s) => s.id == _selectedStickerId).firstOrNull;

    return PopScope(
      onPopInvokedWithResult: (_, _) {
        unawaited(_voicePlayer.stop());
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0F172A),
        appBar: AppBar(
          backgroundColor: const Color(0xFF0F172A),
          foregroundColor: Colors.white,
          title: const Text(
            'Photo Studio',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton.icon(
                key: const ValueKey('photo-studio-save-btn'),
                onPressed: _saving ? null : _savePhotoCard,
                icon: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.check_rounded, size: 18),
                label: const Text('Save Card'),
              ),
            ),
          ],
        ),
        body: Column(
          children: [
            // Interactive 9:16 Photo Canvas
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: AspectRatio(
                    aspectRatio: 9 / 16,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final canvasSize = Size(
                          constraints.maxWidth,
                          constraints.maxHeight,
                        );
                        return ClipRRect(
                          borderRadius: BorderRadius.circular(20),
                          child: GestureDetector(
                            key: const ValueKey('photo-studio-canvas'),
                            onTapUp: (d) => _onCanvasTapUp(d, canvasSize),
                            child: Container(
                              color: const Color(0xFF1E293B),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  // Photo with crop/fit & 90° rotation
                                  RotatedBox(
                                    quarterTurns: _crop.normalizedQuarterTurns,
                                    child: Image.memory(
                                      widget.media.bytes,
                                      fit: _crop.fitMode == 'contain'
                                          ? BoxFit.contain
                                          : BoxFit.cover,
                                      errorBuilder: (_, _, _) => const Center(
                                        child: Icon(
                                          Icons.photo_rounded,
                                          size: 64,
                                          color: Colors.white38,
                                        ),
                                      ),
                                    ),
                                  ),

                                  // Peekaboo preview banner when enabled
                                  if (_peekabooEnabled)
                                    IgnorePointer(
                                      child: Container(
                                        color: const Color(0x55BAE6FD),
                                        alignment: Alignment.topCenter,
                                        padding: const EdgeInsets.only(top: 12),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 6,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF0284C7),
                                            borderRadius:
                                                BorderRadius.circular(999),
                                          ),
                                          child: const Text(
                                            '☁️ Peekaboo Clouds ON',
                                            style: TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.w700,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),

                                  // Draggable Stickers
                                  ..._stickers.map((s) {
                                    final isSelected =
                                        s.id == _selectedStickerId;
                                    return Positioned(
                                      left: s.x * canvasSize.width - 28,
                                      top: s.y * canvasSize.height - 28,
                                      child: GestureDetector(
                                        onTap: () => setState(
                                          () => _selectedStickerId = s.id,
                                        ),
                                        onPanUpdate: (d) =>
                                            _updateStickerPosition(
                                          s.id,
                                          d.delta,
                                          canvasSize,
                                        ),
                                        child: Container(
                                          padding: const EdgeInsets.all(4),
                                          decoration: isSelected
                                              ? BoxDecoration(
                                                  border: Border.all(
                                                    color: Colors.amber,
                                                    width: 2,
                                                  ),
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                )
                                              : null,
                                          child: Transform.scale(
                                            scale: s.scale,
                                            child: Text(
                                              s.glyph,
                                              style:
                                                  const TextStyle(fontSize: 40),
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  }),

                                  // Glowing Tap-Zone Hotspots
                                  ..._hotspots.map((h) {
                                    final diameter =
                                        (h.radius * 2 * canvasSize.shortestSide)
                                            .clamp(40.0, 96.0);
                                    final sfx =
                                        StudioAudioLibrary.findSfx(h.sfxId);
                                    return Positioned(
                                      left: h.x * canvasSize.width - diameter / 2,
                                      top: h.y * canvasSize.height - diameter / 2,
                                      child: GestureDetector(
                                        key: ValueKey('hotspot-ring-${h.id}'),
                                        onTap: () =>
                                            _editHotspotSheet(h, isNew: false),
                                        child: Container(
                                          width: diameter,
                                          height: diameter,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: Colors.white,
                                              width: 3,
                                            ),
                                            color: const Color(0x55FACC15),
                                            boxShadow: const [
                                              BoxShadow(
                                                color: Color(0x88FACC15),
                                                blurRadius: 12,
                                              ),
                                            ],
                                          ),
                                          alignment: Alignment.center,
                                          child: Text(
                                            h.audioFile != null
                                                ? '🎙️'
                                                : (sfx?.emoji ?? '🔊'),
                                            style: const TextStyle(fontSize: 20),
                                          ),
                                        ),
                                      ),
                                    );
                                  }),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),

            // Bottom Tool Panel
            Container(
              decoration: const BoxDecoration(
                color: Color(0xFF1E293B),
                borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              ),
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Peekaboo Reveal toggle row
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Row(
                          children: [
                            Text('☁️', style: TextStyle(fontSize: 18)),
                            SizedBox(width: 8),
                            Text(
                              'Peekaboo Reveal',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        Switch(
                          key: const ValueKey('photo-peekaboo-switch'),
                          value: _peekabooEnabled,
                          onChanged: (v) => setState(() => _peekabooEnabled = v),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    // Tool switcher
                    SegmentedButton<_PhotoToolTab>(
                      style: ButtonStyle(
                        foregroundColor: WidgetStateProperty.resolveWith(
                          (states) => states.contains(WidgetState.selected)
                              ? const Color(0xFF0F172A)
                              : Colors.white,
                        ),
                      ),
                      segments: const [
                        ButtonSegment(
                          value: _PhotoToolTab.hotspots,
                          icon: Icon(Icons.touch_app_rounded, size: 18),
                          label: Text('Tap-Zones'),
                        ),
                        ButtonSegment(
                          value: _PhotoToolTab.stickers,
                          icon: Icon(Icons.emoji_emotions_rounded, size: 18),
                          label: Text('Stickers'),
                        ),
                        ButtonSegment(
                          value: _PhotoToolTab.crop,
                          icon: Icon(Icons.crop_rotate_rounded, size: 18),
                          label: Text('Crop/Rotate'),
                        ),
                      ],
                      selected: {_activeTool},
                      onSelectionChanged: (s) =>
                          setState(() => _activeTool = s.first),
                    ),
                    const SizedBox(height: 12),

                    if (_activeTool == _PhotoToolTab.hotspots)
                      Text(
                        _hotspots.isEmpty
                            ? 'Tap anywhere on the photo to drop a glowing sound hotspot!'
                            : '${_hotspots.length} tap-zone(s) placed. Tap photo to add more, or tap a ring to edit.',
                        style: const TextStyle(color: Colors.white70, fontSize: 13),
                        textAlign: TextAlign.center,
                      )
                    else if (_activeTool == _PhotoToolTab.stickers)
                      Column(
                        children: [
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: StudioAudioLibrary.stickers.map((preset) {
                                return Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: ActionChip(
                                    key: ValueKey('add-sticker-${preset.key}'),
                                    label: Text(
                                      '${preset.glyph} ${preset.label}',
                                    ),
                                    onPressed: () => _addSticker(preset),
                                  ),
                                );
                              }).toList(),
                            ),
                          ),
                          if (selectedSticker != null)
                            Row(
                              children: [
                                const Text(
                                  'Size',
                                  style: TextStyle(color: Colors.white70),
                                ),
                                Expanded(
                                  child: Slider(
                                    value: selectedSticker.scale,
                                    min: 0.5,
                                    max: 2.4,
                                    onChanged: (v) {
                                      final idx = _stickers.indexWhere(
                                        (s) => s.id == selectedSticker.id,
                                      );
                                      if (idx >= 0) {
                                        setState(() {
                                          _stickers[idx] =
                                              _stickers[idx].copyWith(scale: v);
                                        });
                                      }
                                    },
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    color: Colors.redAccent,
                                  ),
                                  onPressed: () => setState(() {
                                    _stickers.removeWhere(
                                      (s) => s.id == selectedSticker.id,
                                    );
                                    _selectedStickerId = null;
                                  }),
                                ),
                              ],
                            ),
                        ],
                      )
                    else
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          FilledButton.tonalIcon(
                            key: const ValueKey('photo-rotate-90-btn'),
                            onPressed: () => setState(() {
                              _crop = _crop.copyWith(
                                rotationQuarterTurns:
                                    (_crop.normalizedQuarterTurns + 1) % 4,
                              );
                            }),
                            icon: const Icon(Icons.rotate_right_rounded),
                            label: Text('Rotate (${_crop.rotationDegrees}°)'),
                          ),
                          FilledButton.tonalIcon(
                            key: const ValueKey('photo-fit-toggle-btn'),
                            onPressed: () => setState(() {
                              _crop = _crop.copyWith(
                                fitMode: _crop.fitMode == 'cover'
                                    ? 'contain'
                                    : 'cover',
                              );
                            }),
                            icon: const Icon(Icons.aspect_ratio_rounded),
                            label: Text(
                              _crop.fitMode == 'cover' ? '9:16 Fill' : '9:16 Fit',
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
