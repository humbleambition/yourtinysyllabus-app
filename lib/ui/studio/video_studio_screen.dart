import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../models/parent_studio_card.dart';
import '../../storage/offline_storage_manager.dart';
import '../../storage/parent_studio_repository.dart';
import '../../studio/studio_audio_library.dart';
import '../../studio/studio_media_services.dart';

/// Frame-first Video Studio editor:
/// - Prominent one-tap "Post Whole Video" escape hatch right up front
/// - Laid-out filmstrip/frame timeline with draggable Start / End trim handles
///   and interactive playhead scrubber
/// - Timeline-pinned background music bar and draggable/removable SFX markers
/// - Mute Original Audio + Loop controls
/// - Strict audio teardown on Save, back-navigation, route exit, lifecycle
///   backgrounding, and widget unmount (zero lingering background music)
class VideoStudioScreen extends StatefulWidget {
  const VideoStudioScreen({
    super.key,
    required this.draftManifest,
    required this.media,
    required this.repository,
    this.initialExtraAudio = const {},
    this.fallbackDurationMs = 15000,
    this.audioMixer,
  });

  final ParentStudioCardManifest draftManifest;
  final PickedStudioMedia media;
  final ParentStudioRepository repository;
  final Map<String, List<int>> initialExtraAudio;
  final int fallbackDurationMs;
  final StudioAudioMixer? audioMixer;

  @override
  State<VideoStudioScreen> createState() => _VideoStudioScreenState();
}

class _VideoStudioScreenState extends State<VideoStudioScreen>
    with WidgetsBindingObserver {
  VideoPlayerController? _controller;
  late final StudioAudioMixer _audioMixer;
  late final bool _ownsAudioMixer;

  bool _playerReady = false;
  bool _saving = false;
  bool _disposed = false;

  late int _durationMs;
  late int _startMs;
  late int _endMs;
  late int _playheadMs;
  late int _lastTickMs;
  late bool _muted;
  late bool _loopClip;
  String? _musicTrackId;
  late double _musicVolume;
  late List<VideoSfxEvent> _sfxEvents;
  final Set<String> _firedPreviewSfxIds = <String>{};
  int _sfxCounter = 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsAudioMixer = widget.audioMixer == null;
    _audioMixer = widget.audioMixer ?? PlatformStudioAudioMixer();

    final initialTrim =
        widget.draftManifest.videoTrim ?? const VideoTrimConfig();
    _durationMs = widget.fallbackDurationMs.clamp(2000, 120000);
    _startMs = initialTrim.startMs.clamp(0, _durationMs - 500);
    _endMs =
        (initialTrim.endMs ?? _durationMs).clamp(_startMs + 500, _durationMs);
    _playheadMs = _startMs;
    _lastTickMs = _startMs;
    _muted = initialTrim.muted;
    _loopClip = initialTrim.loopClip;
    _musicTrackId = initialTrim.musicTrackId;
    _musicVolume = initialTrim.musicVolume;
    _sfxEvents = List<VideoSfxEvent>.from(initialTrim.sfxEvents);

    _initVideoPlayerIfPossible();
  }

  Future<void> _initVideoPlayerIfPossible() async {
    final path = widget.media.sourcePath;
    if (path == null || path.isEmpty || !File(path).existsSync()) return;

    try {
      final controller = VideoPlayerController.file(File(path));
      await controller.initialize();
      if (!mounted || _disposed) {
        await controller.dispose();
        return;
      }
      final dur = controller.value.duration.inMilliseconds;
      if (dur > 1000) {
        _durationMs = dur;
        _startMs = _startMs.clamp(0, _durationMs - 500);
        _endMs = _endMs.clamp(_startMs + 500, _durationMs);
      }
      await controller.setVolume(_muted ? 0.0 : 1.0);
      controller.addListener(_onPlayerTick);
      setState(() {
        _controller = controller;
        _playerReady = true;
      });
    } catch (_) {
      // Headless test or unsupported codec: keep frame-timeline fallback.
    }
  }

  void _onPlayerTick() {
    final c = _controller;
    if (c == null || !mounted || _disposed) return;
    final posMs = c.value.position.inMilliseconds;

    if (c.value.isPlaying) {
      if (posMs < _lastTickMs - 200) {
        _firedPreviewSfxIds.clear();
        _lastTickMs = posMs;
      }
      for (final ev in _sfxEvents) {
        if (!_firedPreviewSfxIds.contains(ev.id) &&
            posMs >= ev.timestampMs &&
            _lastTickMs - 150 <= ev.timestampMs) {
          _firedPreviewSfxIds.add(ev.id);
          unawaited(_audioMixer.playSfx(ev.sfxId));
        }
      }
      _lastTickMs = posMs;
    }

    if (posMs >= _endMs && c.value.isPlaying) {
      if (_loopClip) {
        _firedPreviewSfxIds.clear();
        _lastTickMs = _startMs;
        c.seekTo(Duration(milliseconds: _startMs));
      } else {
        c.pause();
        unawaited(_audioMixer.stopMusic());
      }
    }
    if ((posMs - _playheadMs).abs() >= 100) {
      setState(() => _playheadMs = posMs.clamp(_startMs, _endMs));
    }
  }

  Future<void> _teardownAudioAndPlayback() async {
    _firedPreviewSfxIds.clear();
    try {
      if (_controller != null && _controller!.value.isPlaying) {
        await _controller!.pause();
      }
    } catch (_) {}
    await _audioMixer.stopAll();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_teardownAudioAndPlayback());
    }
  }

  @override
  void deactivate() {
    unawaited(_teardownAudioAndPlayback());
    super.deactivate();
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_audioMixer.stopAll());
    if (_ownsAudioMixer) {
      unawaited(_audioMixer.dispose());
    }
    _controller?.removeListener(_onPlayerTick);
    _controller?.dispose();
    super.dispose();
  }

  String _formatTime(int ms) {
    final totalSec = ms / 1000.0;
    final mins = totalSec ~/ 60;
    final secs = totalSec - mins * 60;
    return '$mins:${secs.toStringAsFixed(1).padLeft(4, '0')}';
  }

  void _togglePlayPause() {
    final c = _controller;
    if (c == null || !_playerReady) return;
    if (c.value.isPlaying) {
      c.pause();
      unawaited(_audioMixer.stopMusic());
    } else {
      _firedPreviewSfxIds.clear();
      if (c.value.position.inMilliseconds < _startMs ||
          c.value.position.inMilliseconds >= _endMs) {
        c.seekTo(Duration(milliseconds: _startMs));
        _lastTickMs = _startMs;
      } else {
        _lastTickMs = c.value.position.inMilliseconds;
      }
      c.play();
      if (_musicTrackId != null) {
        unawaited(_audioMixer.startMusic(_musicTrackId!, volume: _musicVolume));
      }
    }
    setState(() {});
  }

  void _selectMusicTrack(String? trackId) {
    setState(() => _musicTrackId = trackId);
    if (trackId == null) {
      unawaited(_audioMixer.stopMusic());
    } else {
      unawaited(_audioMixer.startMusic(trackId, volume: _musicVolume));
    }
  }

  void _dropSfxAtPlayhead(String sfxId) {
    final event = VideoSfxEvent(
      id: 'vsfx_${_sfxCounter++}',
      timestampMs: _playheadMs.clamp(_startMs, _endMs),
      sfxId: sfxId,
    );
    setState(() {
      _sfxEvents = [..._sfxEvents, event]
        ..sort((a, b) => a.timestampMs.compareTo(b.timestampMs));
    });
    unawaited(_audioMixer.playSfx(sfxId));
  }

  void _moveSfxPin(String id, int nextMs) {
    final clamped = nextMs.clamp(_startMs, _endMs);
    setState(() {
      _sfxEvents = [
        for (final ev in _sfxEvents)
          ev.id == id
              ? VideoSfxEvent(
                  id: ev.id,
                  timestampMs: clamped,
                  sfxId: ev.sfxId,
                )
              : ev,
      ]..sort((a, b) => a.timestampMs.compareTo(b.timestampMs));
    });
  }

  Future<void> _saveVideoCard({bool wholeVideo = false}) async {
    if (_saving) return;
    await _teardownAudioAndPlayback();
    if (!mounted) return;
    setState(() => _saving = true);

    final saveStart = wholeVideo ? 0 : _startMs;
    final saveEnd = wholeVideo ? _durationMs : _endMs;

    try {
      final trimConfig = VideoTrimConfig(
        startMs: saveStart,
        endMs: saveEnd,
        muted: _muted,
        musicTrackId: _musicTrackId,
        musicVolume: _musicVolume,
        loopClip: _loopClip,
        sfxEvents: _sfxEvents
            .where((e) => e.timestampMs >= saveStart && e.timestampMs <= saveEnd)
            .toList(),
      );
      final finalManifest = widget.draftManifest.copyWith(
        videoTrim: trimConfig,
      );
      final saved = await widget.repository.saveCard(
        manifest: finalManifest,
        mediaBytes: widget.media.bytes,
        extraAudioFiles: widget.initialExtraAudio,
      );
      await _teardownAudioAndPlayback();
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
        SnackBar(content: Text('Could not save video card: $err')),
      );
    }
  }

  Widget _buildFilmstripTimeline() {
    const frameCount = 8;
    const timelineHeight = 68.0;
    const handleWidth = 18.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final trackWidth = constraints.maxWidth.clamp(120.0, 2000.0);
        final startFrac = (_startMs / _durationMs).clamp(0.0, 1.0);
        final endFrac = (_endMs / _durationMs).clamp(0.0, 1.0);
        final playFrac = (_playheadMs / _durationMs).clamp(0.0, 1.0);
        final startPx = startFrac * trackWidth;
        final endPx = endFrac * trackWidth;
        final playPx = playFrac * trackWidth;
        final msPerPx = _durationMs / trackWidth;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Filmstrip frame tiles + draggable trim handles + playhead
            GestureDetector(
              key: const ValueKey('video-filmstrip-timeline'),
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) {
                final nextMs =
                    (d.localPosition.dx * msPerPx).round().clamp(_startMs, _endMs);
                setState(() {
                  _playheadMs = nextMs;
                  _lastTickMs = nextMs;
                  _firedPreviewSfxIds.clear();
                });
                _controller?.seekTo(Duration(milliseconds: nextMs));
              },
              onHorizontalDragUpdate: (d) {
                final nextMs =
                    (d.localPosition.dx * msPerPx).round().clamp(_startMs, _endMs);
                setState(() {
                  _playheadMs = nextMs;
                  _lastTickMs = nextMs;
                  _firedPreviewSfxIds.clear();
                });
                _controller?.seekTo(Duration(milliseconds: nextMs));
              },
              child: SizedBox(
                height: timelineHeight,
                width: trackWidth,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // 8 time-labeled filmstrip frame cells
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Row(
                        children: List.generate(frameCount, (i) {
                          final frameMs =
                              ((i / frameCount) * _durationMs).round();
                          final shade = i.isEven
                              ? const Color(0xFF334155)
                              : const Color(0xFF273449);
                          return Expanded(
                            child: Container(
                              height: timelineHeight,
                              decoration: BoxDecoration(
                                color: shade,
                                border: Border(
                                  right: i < frameCount - 1
                                      ? const BorderSide(
                                          color: Colors.white12,
                                          width: 1,
                                        )
                                      : BorderSide.none,
                                ),
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(
                                    Icons.theaters_rounded,
                                    size: 16,
                                    color: Colors.white30,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    _formatTime(frameMs),
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 9,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                      ),
                    ),

                    // Dimmed left & right trimmed-out masks
                    if (startPx > 0)
                      Positioned(
                        left: 0,
                        top: 0,
                        bottom: 0,
                        width: startPx,
                        child: Container(
                          decoration: const BoxDecoration(
                            color: Color(0x990F172A),
                            borderRadius: BorderRadius.horizontal(
                              left: Radius.circular(10),
                            ),
                          ),
                        ),
                      ),
                    if (endPx < trackWidth)
                      Positioned(
                        left: endPx,
                        right: 0,
                        top: 0,
                        bottom: 0,
                        child: Container(
                          decoration: const BoxDecoration(
                            color: Color(0x990F172A),
                            borderRadius: BorderRadius.horizontal(
                              right: Radius.circular(10),
                            ),
                          ),
                        ),
                      ),

                    // Active trim selection border
                    Positioned(
                      left: startPx,
                      width: (endPx - startPx).clamp(4.0, trackWidth),
                      top: 0,
                      bottom: 0,
                      child: IgnorePointer(
                        child: Container(
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: const Color(0xFFFACC15),
                              width: 3,
                            ),
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                    ),

                    // Interactive playhead scrubber line
                    Positioned(
                      key: const ValueKey('video-timeline-playhead'),
                      left: (playPx - 2).clamp(0.0, trackWidth - 4),
                      top: -4,
                      bottom: -4,
                      child: IgnorePointer(
                        child: Container(
                          width: 4,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(2),
                            boxShadow: const [
                              BoxShadow(color: Colors.black54, blurRadius: 4),
                            ],
                          ),
                        ),
                      ),
                    ),

                    // Draggable Left Trim Handle
                    Positioned(
                      left: (startPx - handleWidth / 2)
                          .clamp(0.0, trackWidth - handleWidth),
                      top: 0,
                      bottom: 0,
                      width: handleWidth,
                      child: GestureDetector(
                        key: const ValueKey('video-trim-handle-start'),
                        behavior: HitTestBehavior.opaque,
                        onHorizontalDragUpdate: (d) {
                          final deltaMs = (d.delta.dx * msPerPx).round();
                          final nextStart =
                              (_startMs + deltaMs).clamp(0, _endMs - 500);
                          if (nextStart == _startMs) return;
                          setState(() {
                            _startMs = nextStart;
                            _playheadMs = _playheadMs.clamp(_startMs, _endMs);
                          });
                          _controller
                              ?.seekTo(Duration(milliseconds: _startMs));
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            color: const Color(0xFFFACC15),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Center(
                            child: Icon(
                              Icons.drag_indicator_rounded,
                              size: 14,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                      ),
                    ),

                    // Draggable Right Trim Handle
                    Positioned(
                      left: (endPx - handleWidth / 2)
                          .clamp(0.0, trackWidth - handleWidth),
                      top: 0,
                      bottom: 0,
                      width: handleWidth,
                      child: GestureDetector(
                        key: const ValueKey('video-trim-handle-end'),
                        behavior: HitTestBehavior.opaque,
                        onHorizontalDragUpdate: (d) {
                          final deltaMs = (d.delta.dx * msPerPx).round();
                          final nextEnd = (_endMs + deltaMs)
                              .clamp(_startMs + 500, _durationMs);
                          if (nextEnd == _endMs) return;
                          setState(() {
                            _endMs = nextEnd;
                            _playheadMs = _playheadMs.clamp(_startMs, _endMs);
                          });
                          _controller?.seekTo(Duration(milliseconds: _endMs));
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            color: const Color(0xFFFACC15),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Center(
                            child: Icon(
                              Icons.drag_indicator_rounded,
                              size: 14,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 8),

            // Timeline-pinned Audio & SFX Markers Track
            Container(
              key: const ValueKey('video-timeline-markers-track'),
              height: 44,
              width: trackWidth,
              decoration: BoxDecoration(
                color: const Color(0xFF0F172A),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.white12),
              ),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // Background music duration bar pinned to active trim range
                  if (_musicTrackId != null)
                    Positioned(
                      left: startPx,
                      width: (endPx - startPx).clamp(24.0, trackWidth),
                      bottom: 4,
                      height: 16,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0D9488),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '🎵 $_musicTrackId',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  // Pinned SFX event markers positioned proportionally on timeline
                  for (final ev in _sfxEvents)
                    Positioned(
                      left: ((ev.timestampMs / _durationMs).clamp(0.0, 1.0) *
                                  trackWidth -
                              16)
                          .clamp(0.0, trackWidth - 32),
                      top: 2,
                      child: GestureDetector(
                        key: ValueKey('timeline-sfx-pin-${ev.id}'),
                        onTap: () => unawaited(_audioMixer.playSfx(ev.sfxId)),
                        onHorizontalDragUpdate: (d) {
                          final deltaMs = (d.delta.dx * msPerPx).round();
                          _moveSfxPin(ev.id, ev.timestampMs + deltaMs);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF97316),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: Colors.white, width: 1),
                          ),
                          child: Text(
                            StudioAudioLibrary.findSfx(ev.sfxId)?.emoji ?? '🔊',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ),
                    ),
                  if (_musicTrackId == null && _sfxEvents.isEmpty)
                    const Center(
                      child: Text(
                        'Audio & SFX markers appear pinned here',
                        style: TextStyle(color: Colors.white38, fontSize: 11),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final clipLengthMs = (_endMs - _startMs).clamp(0, _durationMs);

    return PopScope(
      onPopInvokedWithResult: (_, _) {
        unawaited(_teardownAudioAndPlayback());
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0F172A),
        appBar: AppBar(
          backgroundColor: const Color(0xFF0F172A),
          foregroundColor: Colors.white,
          title: const Text(
            'Video Studio',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton.icon(
                key: const ValueKey('video-studio-save-btn'),
                onPressed: _saving ? null : () => _saveVideoCard(),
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
            // Prominent one-tap escape hatch pinned right up front
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  key: const ValueKey('video-post-whole-btn'),
                  onPressed: _saving
                      ? null
                      : () => _saveVideoCard(wholeVideo: true),
                  icon: const Icon(Icons.flash_on_rounded),
                  label: Text(
                    'Post Whole Video (${_formatTime(_durationMs)})',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 13),
                  ),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
                children: [

            // Video Preview Box
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: Container(
                height: 200,
                color: const Color(0xFF1E293B),
                alignment: Alignment.center,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    if (_playerReady && _controller != null)
                      AspectRatio(
                        aspectRatio: _controller!.value.aspectRatio,
                        child: VideoPlayer(_controller!),
                      )
                    else
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.movie_filter_rounded,
                            size: 56,
                            color: Colors.white70,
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
                            'Clip: ${_formatTime(_startMs)} – ${_formatTime(_endMs)} (${_formatTime(clipLengthMs)})',
                            style: const TextStyle(color: Colors.white70),
                          ),
                        ],
                      ),
                    if (_playerReady)
                      IconButton.filled(
                        onPressed: _togglePlayPause,
                        icon: Icon(
                          (_controller?.value.isPlaying ?? false)
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          size: 32,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Frame-first Filmstrip Timeline & Trim Controls
            Card(
              color: const Color(0xFF1E293B),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Frame Timeline & Trim',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          '${_formatTime(_startMs)} → ${_formatTime(_endMs)}',
                          key: const ValueKey('video-trim-range-label'),
                          style: const TextStyle(
                            color: Color(0xFF93C5FD),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _buildFilmstripTimeline(),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      key: const ValueKey('video-mute-switch'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Mute Original Audio',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      subtitle: const Text(
                        'Remove wind or background noise',
                        style: TextStyle(color: Colors.white60),
                      ),
                      value: _muted,
                      onChanged: (v) {
                        setState(() => _muted = v);
                        _controller?.setVolume(v ? 0.0 : 1.0);
                      },
                    ),
                    SwitchListTile(
                      key: const ValueKey('video-loop-switch'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Loop Trimmed Clip',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      subtitle: const Text(
                        'Off rests cleanly at end with a Replay button (never auto-advances)',
                        style: TextStyle(color: Colors.white60),
                      ),
                      value: _loopClip,
                      onChanged: (v) => setState(() => _loopClip = v),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),

            // Background Music Picker
            Card(
              color: const Color(0xFF1E293B),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Background Music',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ChoiceChip(
                          key: const ValueKey('music-track-none'),
                          label: const Text('🔇 None'),
                          selected: _musicTrackId == null,
                          onSelected: (_) => _selectMusicTrack(null),
                        ),
                        ...StudioAudioLibrary.musicTracks.map((track) {
                          return ChoiceChip(
                            key: ValueKey('music-track-${track.id}'),
                            label: Text('${track.emoji} ${track.label}'),
                            selected: _musicTrackId == track.id,
                            onSelected: (_) => _selectMusicTrack(track.id),
                          );
                        }),
                      ],
                    ),
                    if (_musicTrackId != null) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          const Text(
                            'Music Volume',
                            style: TextStyle(color: Colors.white70),
                          ),
                          Expanded(
                            child: Slider(
                              key: const ValueKey('video-music-volume-slider'),
                              value: _musicVolume,
                              min: 0.1,
                              max: 1.0,
                              onChanged: (v) {
                                setState(() => _musicVolume = v);
                                unawaited(_audioMixer.setMusicVolume(v));
                              },
                            ),
                          ),
                          Text(
                            '${(_musicVolume * 100).round()}%',
                            style: const TextStyle(color: Colors.white),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),

            // Sound Effect Drops on Timeline
            Card(
              color: const Color(0xFF1E293B),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Sound Effect Drops',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'At ${_formatTime(_playheadMs)}',
                          style: const TextStyle(
                            color: Color(0xFFFDE047),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: StudioAudioLibrary.videoSfx.map((sfx) {
                        return ActionChip(
                          key: ValueKey('video-drop-sfx-${sfx.id}'),
                          label: Text('+ ${sfx.emoji} ${sfx.label}'),
                          onPressed: () => _dropSfxAtPlayhead(sfx.id),
                        );
                      }).toList(),
                    ),
                    if (_sfxEvents.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: _sfxEvents.map((ev) {
                          final sfx = StudioAudioLibrary.findSfx(ev.sfxId);
                          return InputChip(
                            label: Text(
                              '${sfx?.emoji ?? '🔊'} ${sfx?.label ?? ev.sfxId} @ ${_formatTime(ev.timestampMs)}',
                            ),
                            onPressed: () =>
                                unawaited(_audioMixer.playSfx(ev.sfxId)),
                            onDeleted: () => setState(() {
                              _sfxEvents.removeWhere((e) => e.id == ev.id);
                            }),
                          );
                        }).toList(),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
            ),
          ],
        ),
      ),
    );
  }
}
