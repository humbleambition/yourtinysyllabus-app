import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../models/parent_studio_card.dart';
import '../../storage/offline_storage_manager.dart';
import '../../storage/parent_studio_repository.dart';
import '../../studio/studio_audio_library.dart';
import '../../studio/studio_media_services.dart';
import '../../studio/wipe_coordinate_mapper.dart';
import '../theme/storybook_theme.dart';

enum _PhotoToolTab {
  hotspots,
  stickers,
  filters,
  drawText,
  crop,
}

class _PhotoFilterPreset {
  const _PhotoFilterPreset({
    required this.id,
    required this.label,
    this.matrix,
  });

  final String id;
  final String label;
  final List<double>? matrix;
}

const List<_PhotoFilterPreset> _kPhotoFilters = [
  _PhotoFilterPreset(id: 'none', label: 'Original'),
  _PhotoFilterPreset(
    id: 'warm',
    label: 'Warm',
    matrix: [
      1.12, 0.04, 0.0, 0, 8,
      0.02, 1.04, 0.0, 0, 2,
      0.0, 0.0, 0.88, 0, -4,
      0, 0, 0, 1, 0,
    ],
  ),
  _PhotoFilterPreset(
    id: 'bright',
    label: 'Bright',
    matrix: [
      1.12, 0, 0, 0, 14,
      0, 1.12, 0, 0, 14,
      0, 0, 1.12, 0, 14,
      0, 0, 0, 1, 0,
    ],
  ),
  _PhotoFilterPreset(
    id: 'pastel',
    label: 'Pastel',
    matrix: [
      0.92, 0.06, 0.06, 0, 16,
      0.06, 0.92, 0.06, 0, 16,
      0.06, 0.06, 0.94, 0, 18,
      0, 0, 0, 1, 0,
    ],
  ),
  _PhotoFilterPreset(
    id: 'bw',
    label: 'B&W',
    matrix: [
      0.299, 0.587, 0.114, 0, 0,
      0.299, 0.587, 0.114, 0, 0,
      0.299, 0.587, 0.114, 0, 0,
      0, 0, 0, 1, 0,
    ],
  ),
];

const List<String> _kDoodlePalette = [
  '#FACC15',
  '#FB7185',
  '#38BDF8',
  '#4ADE80',
  '#FFFFFF',
];

Color _parseHexColor(String hex, {Color fallback = Colors.amber}) {
  final clean = hex.replaceAll('#', '').trim();
  if (clean.length == 6) {
    final val = int.tryParse('FF$clean', radix: 16);
    if (val != null) return Color(val);
  }
  return fallback;
}

/// Interactive Photo Studio editor with live visual previews for:
/// - Crop & Rotate (9:16 fill/fit + 90° rotate + 3x3 framing grid)
/// - Live color Filters (Original, Warm, Bright, Pastel, B&W)
/// - Draggable/scalable kid-friendly Stickers
/// - Freehand Doodles & draggable Text overlays
/// - Interactive Tap-Zone Hotspots (voice recording + preview or SFX)
/// - Photo-level Voice Greeting recording & preview
/// - Live translucent Peekaboo cloud preview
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
  late String _photoFilter;
  late List<PhotoDoodleStroke> _doodles;
  late List<PhotoTextOverlay> _textOverlays;
  late bool _peekabooEnabled;
  String? _voiceLabelFile;
  late Map<String, List<int>> _audioFiles;
  final Map<String, String> _audioFilePaths = <String, String>{};

  _PhotoToolTab _activeTool = _PhotoToolTab.hotspots;
  String? _selectedStickerId;
  String? _selectedTextId;
  String _doodleColorHex = _kDoodlePalette.first;
  List<({double x, double y})> _activeDoodlePoints = [];
  bool _recordingPhotoVoice = false;
  bool _recordingBusy = false;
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
    _photoFilter = widget.draftManifest.photoFilter;
    _doodles = List<PhotoDoodleStroke>.from(widget.draftManifest.doodles);
    _textOverlays =
        List<PhotoTextOverlay>.from(widget.draftManifest.textOverlays);
    _peekabooEnabled = widget.draftManifest.peekabooEnabled;
    _voiceLabelFile = widget.draftManifest.voiceLabelFile;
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

  Future<void> _togglePhotoVoiceRecording() async {
    if (_recordingBusy) return;
    _recordingBusy = true;
    try {
      if (_recordingPhotoVoice) {
        final clip = await _recorder.stopRecording();
        if (!mounted) return;
        if (clip != null && clip.bytes.isNotEmpty) {
          setState(() {
            _recordingPhotoVoice = false;
            final prevKey = _voiceLabelFile;
            final key = 'audio/voice_label${clip.extension}';
            if (prevKey != null && prevKey != key) {
              _audioFiles.remove(prevKey);
              _audioFilePaths.remove(prevKey);
            }
            _voiceLabelFile = key;
            _audioFiles[key] = clip.bytes;
            if (clip.filePath != null) {
              _audioFilePaths[key] = clip.filePath!;
            } else {
              _audioFilePaths.remove(key);
            }
          });
        } else {
          setState(() => _recordingPhotoVoice = false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Could not capture audio. Please try recording again.',
              ),
            ),
          );
        }
      } else {
        await _voicePlayer.stop();
        await _recorder.startRecording();
        if (!mounted) return;
        final started = _recorder.isRecording;
        setState(() => _recordingPhotoVoice = started);
        if (!started) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Microphone is unavailable. Please allow microphone access in Settings.',
              ),
            ),
          );
        }
      }
    } catch (err) {
      if (!mounted) return;
      setState(() => _recordingPhotoVoice = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Voice recording failed: $err')),
      );
    } finally {
      _recordingBusy = false;
    }
  }

  Future<void> _playPhotoVoiceGreeting() async {
    final key = _voiceLabelFile;
    if (key == null) return;
    final bytes = _audioFiles[key];
    if (bytes == null || bytes.isEmpty) return;
    if (_voicePlayer.isPlaying) {
      await _voicePlayer.stop();
      return;
    }
    final ext = p.extension(key).isNotEmpty ? p.extension(key) : '.wav';
    await _voicePlayer.playBytes(
      Uint8List.fromList(bytes),
      extension: ext,
      filePath: _audioFilePaths[key],
    );
  }

  Future<void> _onCanvasTapUp(TapUpDetails details, Size canvasSize) async {
    if (_activeTool != _PhotoToolTab.hotspots) {
      setState(() {
        _selectedStickerId = null;
        _selectedTextId = null;
      });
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

  void _onDoodleStart(DragStartDetails details, Size canvasSize) {
    if (_activeTool != _PhotoToolTab.drawText) return;
    final norm = WipeCoordinateMapper.clientToNormalized(
      clientPosition: details.localPosition,
      stageRect: Offset.zero & canvasSize,
    );
    if (norm == null) return;
    setState(() {
      _activeDoodlePoints = [(x: norm.dx, y: norm.dy)];
    });
  }

  void _onDoodleUpdate(DragUpdateDetails details, Size canvasSize) {
    if (_activeTool != _PhotoToolTab.drawText) return;
    final norm = WipeCoordinateMapper.clientToNormalized(
      clientPosition: details.localPosition,
      stageRect: Offset.zero & canvasSize,
    );
    if (norm == null) return;
    setState(() {
      _activeDoodlePoints = [
        ..._activeDoodlePoints,
        (x: norm.dx, y: norm.dy),
      ];
    });
  }

  void _onDoodleEnd(DragEndDetails _) {
    if (_activeTool != _PhotoToolTab.drawText) return;
    if (_activeDoodlePoints.isEmpty) return;
    final stroke = PhotoDoodleStroke(
      id: _nextId('ddl'),
      colorHex: _doodleColorHex,
      strokeWidth: 6.0,
      points: List<({double x, double y})>.from(_activeDoodlePoints),
    );
    setState(() {
      _doodles = [..._doodles, stroke];
      _activeDoodlePoints = [];
    });
  }

  Future<void> _editTextOverlay({PhotoTextOverlay? existing}) async {
    final res = await showDialog<({String action, String text, String colorHex})>(
      context: context,
      builder: (_) => _TextOverlayDialog(
        existing: existing,
        initialColorHex: existing?.colorHex ?? _doodleColorHex,
      ),
    );
    if (!mounted || res == null) return;
    if (res.action == 'delete' && existing != null) {
      setState(() {
        _textOverlays.removeWhere((t) => t.id == existing.id);
        _selectedTextId = null;
      });
    } else if (res.action == 'save' && res.text.isNotEmpty) {
      setState(() {
        if (existing != null) {
          final idx = _textOverlays.indexWhere((t) => t.id == existing.id);
          if (idx >= 0) {
            _textOverlays[idx] = existing.copyWith(
              text: res.text,
              colorHex: res.colorHex,
            );
          }
        } else {
          final created = PhotoTextOverlay(
            id: _nextId('txt'),
            text: res.text,
            colorHex: res.colorHex,
          );
          _textOverlays = [..._textOverlays, created];
          _selectedTextId = created.id;
        }
      });
    }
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
    bool busy = false;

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
                                  if (busy) return;
                                  busy = true;
                                  try {
                                    if (recording) {
                                      final clip =
                                          await _recorder.stopRecording();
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
                                      setSheetState(() =>
                                          recording = _recorder.isRecording);
                                    }
                                  } finally {
                                    busy = false;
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

  void _updateTextPosition(String textId, Offset delta, Size canvasSize) {
    if (canvasSize.width <= 0 || canvasSize.height <= 0) return;
    final idx = _textOverlays.indexWhere((t) => t.id == textId);
    if (idx < 0) return;
    final current = _textOverlays[idx];
    setState(() {
      _textOverlays[idx] = current.copyWith(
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
        photoFilter: _photoFilter,
        doodles: _doodles,
        textOverlays: _textOverlays,
        peekabooEnabled: _peekabooEnabled,
        voiceLabelFile: _voiceLabelFile,
        clearVoiceLabel: _voiceLabelFile == null,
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

  Widget _buildFilteredPhoto() {
    final baseImage = RotatedBox(
      quarterTurns: _crop.normalizedQuarterTurns,
      child: Image.memory(
        widget.media.bytes,
        fit: _crop.fitMode == 'contain' ? BoxFit.contain : BoxFit.cover,
        errorBuilder: (_, _, _) => const Center(
          child: Icon(Icons.photo_rounded, size: 64, color: Colors.white38),
        ),
      ),
    );
    final preset = _kPhotoFilters.firstWhere(
      (f) => f.id == _photoFilter,
      orElse: () => _kPhotoFilters.first,
    );
    if (preset.matrix == null) return baseImage;
    return ColorFiltered(
      colorFilter: ColorFilter.matrix(preset.matrix!),
      child: baseImage,
    );
  }

  @override
  Widget build(BuildContext context) {
    final selectedSticker = _selectedStickerId == null
        ? null
        : _stickers.where((s) => s.id == _selectedStickerId).firstOrNull;
    final hasPhotoVoice = _voiceLabelFile != null &&
        (_audioFiles[_voiceLabelFile!]?.isNotEmpty ?? false);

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
                label: const Text('Post Photo'),
              ),
            ),
          ],
        ),
        body: Column(
          children: [
            // Live 9:16 Photo Preview Canvas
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
                            onPanStart: _activeTool == _PhotoToolTab.drawText
                                ? (d) => _onDoodleStart(d, canvasSize)
                                : null,
                            onPanUpdate: _activeTool == _PhotoToolTab.drawText
                                ? (d) => _onDoodleUpdate(d, canvasSize)
                                : null,
                            onPanEnd: _activeTool == _PhotoToolTab.drawText
                                ? _onDoodleEnd
                                : null,
                            child: Container(
                              color: const Color(0xFF1E293B),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  // 1. Live photo + crop/rotate + color filter
                                  _buildFilteredPhoto(),

                                  // 2. Live 3x3 framing grid during Crop/Rotate
                                  if (_activeTool == _PhotoToolTab.crop)
                                    IgnorePointer(
                                      key: const ValueKey('photo-crop-grid'),
                                      child: CustomPaint(
                                        painter: _CropGridPainter(),
                                      ),
                                    ),

                                  // 3. Live doodles layer
                                  IgnorePointer(
                                    child: CustomPaint(
                                      painter: _DoodleCanvasPainter(
                                        strokes: _doodles,
                                        activePoints: _activeDoodlePoints,
                                        activeColorHex: _doodleColorHex,
                                      ),
                                    ),
                                  ),

                                  // 4. Live Peekaboo clouds preview
                                  if (_peekabooEnabled)
                                    IgnorePointer(
                                      key: const ValueKey(
                                        'photo-peekaboo-preview',
                                      ),
                                      child: CustomPaint(
                                        painter: _PeekabooCloudsPreviewPainter(),
                                        child: Align(
                                          alignment: Alignment.topCenter,
                                          child: Padding(
                                            padding:
                                                const EdgeInsets.only(top: 12),
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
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
                                      ),
                                    ),

                                  // 5. Draggable Stickers (pass-through when Draw & Text is active)
                                  ..._stickers.map((s) {
                                    final isDrawMode =
                                        _activeTool == _PhotoToolTab.drawText;
                                    final isSelected =
                                        !isDrawMode && s.id == _selectedStickerId;
                                    return Positioned(
                                      left: s.x * canvasSize.width - 28,
                                      top: s.y * canvasSize.height - 28,
                                      child: IgnorePointer(
                                        key: ValueKey(
                                          'sticker-pointer-gate-${s.id}',
                                        ),
                                        ignoring: isDrawMode,
                                        child: GestureDetector(
                                          key: ValueKey('sticker-item-${s.id}'),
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
                                                        BorderRadius.circular(
                                                      12,
                                                    ),
                                                  )
                                                : null,
                                            child: Transform.scale(
                                              scale: s.scale,
                                              child: Text(
                                                s.glyph,
                                                style: const TextStyle(
                                                  fontSize: 40,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  }),

                                  // 6. Draggable live Text Overlays
                                  ..._textOverlays.map((t) {
                                    final isSelected = t.id == _selectedTextId;
                                    return Positioned(
                                      left: (t.x * canvasSize.width - 70)
                                          .clamp(4.0, canvasSize.width - 40),
                                      top: (t.y * canvasSize.height - 20)
                                          .clamp(4.0, canvasSize.height - 30),
                                      child: GestureDetector(
                                        onTap: () {
                                          setState(
                                              () => _selectedTextId = t.id);
                                          unawaited(
                                              _editTextOverlay(existing: t));
                                        },
                                        onPanUpdate: (d) => _updateTextPosition(
                                          t.id,
                                          d.delta,
                                          canvasSize,
                                        ),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Colors.black38,
                                            borderRadius:
                                                BorderRadius.circular(8),
                                            border: isSelected
                                                ? Border.all(
                                                    color: Colors.amber,
                                                    width: 2,
                                                  )
                                                : null,
                                          ),
                                          child: Text(
                                            t.text,
                                            style: TextStyle(
                                              color: _parseHexColor(
                                                t.colorHex,
                                                fallback: Colors.white,
                                              ),
                                              fontSize: 18,
                                              fontWeight: FontWeight.w800,
                                              shadows: const [
                                                Shadow(
                                                  color: Colors.black87,
                                                  blurRadius: 4,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  }),

                                  // 7. Glowing Tap-Zone Hotspots
                                  ..._hotspots.map((h) {
                                    final diameter =
                                        (h.radius * 2 * canvasSize.shortestSide)
                                            .clamp(40.0, 96.0);
                                    final sfx =
                                        StudioAudioLibrary.findSfx(h.sfxId);
                                    return Positioned(
                                      left:
                                          h.x * canvasSize.width - diameter / 2,
                                      top: h.y * canvasSize.height -
                                          diameter / 2,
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
                                            style:
                                                const TextStyle(fontSize: 20),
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
                    // Peekaboo Reveal + Photo Voice Greeting row
                    Row(
                      children: [
                        const Text('☁️', style: TextStyle(fontSize: 16)),
                        const SizedBox(width: 6),
                        const Text(
                          'Peekaboo',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Switch(
                          key: const ValueKey('photo-peekaboo-switch'),
                          value: _peekabooEnabled,
                          onChanged: (v) =>
                              setState(() => _peekabooEnabled = v),
                        ),
                        const Spacer(),
                        if (hasPhotoVoice && !_recordingPhotoVoice)
                          ValueListenableBuilder<bool>(
                            valueListenable: _voicePlayer.playingListenable,
                            builder: (context, isPlayingVoice, _) {
                              return IconButton(
                                key: const ValueKey(
                                  'photo-studio-voice-play-btn',
                                ),
                                tooltip: isPlayingVoice
                                    ? 'Stop voice greeting'
                                    : 'Play voice greeting',
                                onPressed: _playPhotoVoiceGreeting,
                                icon: Icon(
                                  isPlayingVoice
                                      ? Icons.stop_circle_rounded
                                      : Icons.play_circle_fill_rounded,
                                  color: Colors.amber,
                                ),
                              );
                            },
                          ),
                        FilledButton.tonalIcon(
                          key: const ValueKey('photo-studio-voice-record-btn'),
                          onPressed: _togglePhotoVoiceRecording,
                          icon: Icon(
                            _recordingPhotoVoice
                                ? Icons.stop_rounded
                                : Icons.mic_rounded,
                            size: 16,
                          ),
                          label: Text(
                            _recordingPhotoVoice
                                ? 'Stop'
                                : (hasPhotoVoice ? 'Re-record' : 'Voice'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    // Compact wrapping tool strip so all 5 tools stay visible
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final tool in [
                          (
                            tab: _PhotoToolTab.hotspots,
                            icon: Icons.touch_app_rounded,
                            label: 'Tap-Zones',
                          ),
                          (
                            tab: _PhotoToolTab.stickers,
                            icon: Icons.emoji_emotions_rounded,
                            label: 'Stickers',
                          ),
                          (
                            tab: _PhotoToolTab.filters,
                            icon: Icons.auto_fix_high_rounded,
                            label: 'Filters',
                          ),
                          (
                            tab: _PhotoToolTab.drawText,
                            icon: Icons.draw_rounded,
                            label: 'Draw & Text',
                          ),
                          (
                            tab: _PhotoToolTab.crop,
                            icon: Icons.crop_rotate_rounded,
                            label: 'Crop/Rotate',
                          ),
                        ])
                          ChoiceChip(
                            avatar: Icon(tool.icon, size: 15),
                            label: Text(tool.label),
                            visualDensity: VisualDensity.compact,
                            selected: _activeTool == tool.tab,
                            onSelected: (_) => setState(() {
                              _activeTool = tool.tab;
                              if (tool.tab == _PhotoToolTab.drawText) {
                                _selectedStickerId = null;
                              }
                            }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    if (_activeTool == _PhotoToolTab.hotspots)
                      Text(
                        _hotspots.isEmpty
                            ? 'Tap anywhere on the photo to drop a glowing sound hotspot!'
                            : '${_hotspots.length} tap-zone(s) placed. Tap photo to add more, or tap a ring to edit.',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 13,
                        ),
                        textAlign: TextAlign.center,
                      )
                    else if (_activeTool == _PhotoToolTab.stickers)
                      Column(
                        children: [
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children:
                                  StudioAudioLibrary.stickers.map((preset) {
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
                                          _stickers[idx] = _stickers[idx]
                                              .copyWith(scale: v);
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
                    else if (_activeTool == _PhotoToolTab.filters)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: _kPhotoFilters.map((preset) {
                            return Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                key: ValueKey('photo-filter-${preset.id}'),
                                label: Text(preset.label),
                                selected: _photoFilter == preset.id,
                                onSelected: (_) =>
                                    setState(() => _photoFilter = preset.id),
                              ),
                            );
                          }).toList(),
                        ),
                      )
                    else if (_activeTool == _PhotoToolTab.drawText)
                      Column(
                        children: [
                          Wrap(
                            alignment: WrapAlignment.center,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              ..._kDoodlePalette.map((hex) {
                                final selected = _doodleColorHex == hex;
                                return InkWell(
                                  onTap: () =>
                                      setState(() => _doodleColorHex = hex),
                                  child: Container(
                                    width: 26,
                                    height: 26,
                                    decoration: BoxDecoration(
                                      color: _parseHexColor(hex),
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: selected
                                            ? Colors.white
                                            : Colors.white24,
                                        width: selected ? 3 : 1,
                                      ),
                                    ),
                                  ),
                                );
                              }),
                              ActionChip(
                                key: const ValueKey('photo-add-text-btn'),
                                avatar: const Icon(Icons.title_rounded, size: 16),
                                label: const Text('Add Text'),
                                onPressed: () => unawaited(_editTextOverlay()),
                              ),
                              IconButton(
                                key: const ValueKey('photo-doodle-undo-btn'),
                                tooltip: 'Undo stroke',
                                onPressed: _doodles.isEmpty
                                    ? null
                                    : () => setState(() => _doodles.removeLast()),
                                icon: const Icon(
                                  Icons.undo_rounded,
                                  color: Colors.white,
                                ),
                              ),
                              IconButton(
                                key: const ValueKey('photo-doodle-clear-btn'),
                                tooltip: 'Clear doodles',
                                onPressed: _doodles.isEmpty
                                    ? null
                                    : () => setState(() => _doodles.clear()),
                                icon: const Icon(
                                  Icons.layers_clear_rounded,
                                  color: Colors.redAccent,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Draw directly on the photo above, or tap Add Text.',
                            style: TextStyle(color: Colors.white70, fontSize: 12),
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
                              _crop.fitMode == 'cover'
                                  ? '9:16 Fill'
                                  : '9:16 Fit',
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

class _CropGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white54
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(size.width / 3, 0),
      Offset(size.width / 3, size.height),
      paint,
    );
    canvas.drawLine(
      Offset(size.width * 2 / 3, 0),
      Offset(size.width * 2 / 3, size.height),
      paint,
    );
    canvas.drawLine(
      Offset(0, size.height / 3),
      Offset(size.width, size.height / 3),
      paint,
    );
    canvas.drawLine(
      Offset(0, size.height * 2 / 3),
      Offset(size.width, size.height * 2 / 3),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _DoodleCanvasPainter extends CustomPainter {
  _DoodleCanvasPainter({
    required this.strokes,
    required this.activePoints,
    required this.activeColorHex,
  });

  final List<PhotoDoodleStroke> strokes;
  final List<({double x, double y})> activePoints;
  final String activeColorHex;

  void _drawStroke(
    Canvas canvas,
    Size size,
    List<({double x, double y})> pts,
    Color color,
    double width,
  ) {
    if (pts.isEmpty) return;
    final paint = Paint()
      ..color = color
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    if (pts.length == 1) {
      canvas.drawCircle(
        Offset(pts.first.x * size.width, pts.first.y * size.height),
        width / 2,
        paint..style = PaintingStyle.fill,
      );
      return;
    }
    final path = Path()
      ..moveTo(pts.first.x * size.width, pts.first.y * size.height);
    for (var i = 1; i < pts.length; i++) {
      path.lineTo(pts[i].x * size.width, pts[i].y * size.height);
    }
    canvas.drawPath(path, paint);
  }

  @override
  void paint(Canvas canvas, Size size) {
    for (final s in strokes) {
      _drawStroke(
        canvas,
        size,
        s.points,
        _parseHexColor(s.colorHex),
        s.strokeWidth,
      );
    }
    if (activePoints.isNotEmpty) {
      _drawStroke(
        canvas,
        size,
        activePoints,
        _parseHexColor(activeColorHex),
        6.0,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _DoodleCanvasPainter oldDelegate) => true;
}

class _PeekabooCloudsPreviewPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()..color = const Color(0x66BAE6FD);
    canvas.drawRect(Offset.zero & size, bgPaint);
    final cloudPaint = Paint()..color = const Color(0xB8FFFFFF);
    for (var i = 0; i < 10; i++) {
      final cx = (((i * 37) % 100) / 100.0) * size.width;
      final cy = (((i * 29 + 12) % 100) / 100.0) * size.height;
      final r = 24.0 + (i % 3) * 14.0;
      canvas.drawCircle(Offset(cx, cy), r, cloudPaint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _TextOverlayDialog extends StatefulWidget {
  const _TextOverlayDialog({
    required this.existing,
    required this.initialColorHex,
  });

  final PhotoTextOverlay? existing;
  final String initialColorHex;

  @override
  State<_TextOverlayDialog> createState() => _TextOverlayDialogState();
}

class _TextOverlayDialogState extends State<_TextOverlayDialog> {
  late final TextEditingController _ctrl;
  late String _colorHex;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.existing?.text ?? '');
    _colorHex = widget.initialColorHex;
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? 'Add Text Label' : 'Edit Text Label'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const ValueKey('photo-text-input'),
            controller: _ctrl,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Caption text',
              hintText: 'e.g. Grandma’s Garden!',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: _kDoodlePalette.map((hex) {
              final selected = _colorHex == hex;
              return InkWell(
                onTap: () => setState(() => _colorHex = hex),
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: _parseHexColor(hex),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selected ? Colors.black : Colors.black26,
                      width: selected ? 3 : 1,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
      actions: [
        if (widget.existing != null)
          TextButton(
            onPressed: () => Navigator.of(context).pop(
              (action: 'delete', text: '', colorHex: _colorHex),
            ),
            child: const Text(
              'Delete',
              style: TextStyle(color: Color(0xFFDC2626)),
            ),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('photo-text-save-btn'),
          onPressed: () => Navigator.of(context).pop(
            (action: 'save', text: _ctrl.text.trim(), colorHex: _colorHex),
          ),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
