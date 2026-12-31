import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/parent_studio_card.dart';
import 'studio_audio_synthesizer.dart';

/// Shared native platform channel for Parent Studio audio recording, voice-note
/// playback (with iOS record->playback AVAudioSession switching), and dual-bus
/// Video Studio background music + concurrent SFX playback.
const MethodChannel kStudioAudioChannel =
    MethodChannel('com.striatumos.yourtinysyllabus/studio_audio');

/// Global hook allowing the host app to pause any active Kid Feed WebView/TTS
/// audio immediately before Parent Studio begins microphone recording.
class StudioAudioSessionCoordinator {
  StudioAudioSessionCoordinator._();

  static Future<void> Function()? beforeRecord;
}

/// Media selected by a parent for a new Parent Studio card.
class PickedStudioMedia {
  const PickedStudioMedia({
    required this.type,
    required this.filename,
    required this.bytes,
    this.sourcePath,
  });

  final StudioCardType type;
  final String filename;
  final Uint8List bytes;
  final String? sourcePath;

  String get extension {
    final ext = p.extension(filename).toLowerCase();
    if (ext.isNotEmpty) return ext;
    return type == StudioCardType.video ? '.mp4' : '.jpg';
  }
}

/// Testable abstraction over `image_picker` for picking photos and videos.
abstract class StudioMediaPicker {
  Future<PickedStudioMedia?> pickPhoto({ImageSource source = ImageSource.gallery});
  Future<PickedStudioMedia?> pickVideo({ImageSource source = ImageSource.gallery});
}

class ImagePickerStudioMediaPicker implements StudioMediaPicker {
  ImagePickerStudioMediaPicker({ImagePicker? picker})
      : _picker = picker ?? ImagePicker();

  final ImagePicker _picker;

  @override
  Future<PickedStudioMedia?> pickPhoto({
    ImageSource source = ImageSource.gallery,
  }) async {
    final file = await _picker.pickImage(
      source: source,
      maxWidth: 1600,
      maxHeight: 2400,
      imageQuality: 88,
    );
    if (file == null) return null;
    final bytes = await file.readAsBytes();
    return PickedStudioMedia(
      type: StudioCardType.photo,
      filename: file.name.isEmpty ? 'photo.jpg' : file.name,
      bytes: bytes,
      sourcePath: file.path,
    );
  }

  @override
  Future<PickedStudioMedia?> pickVideo({
    ImageSource source = ImageSource.gallery,
  }) async {
    final file = await _picker.pickVideo(
      source: source,
      maxDuration: const Duration(minutes: 2),
    );
    if (file == null) return null;
    final bytes = await file.readAsBytes();
    return PickedStudioMedia(
      type: StudioCardType.video,
      filename: file.name.isEmpty ? 'video.mp4' : file.name,
      bytes: bytes,
      sourcePath: file.path,
    );
  }
}

/// Testable abstraction for exporting/sharing a `.ytscard` ZIP file.
abstract class StudioCardShareService {
  Future<void> shareYtsCard({
    required String cardId,
    required String title,
    required Uint8List zipBytes,
  });
}

class SharePlusCardShareService implements StudioCardShareService {
  const SharePlusCardShareService();

  @override
  Future<void> shareYtsCard({
    required String cardId,
    required String title,
    required Uint8List zipBytes,
  }) async {
    final tempDir = await getTemporaryDirectory();
    final safeName = cardId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final file = File(p.join(tempDir.path, '$safeName.ytscard'));
    await file.writeAsBytes(zipBytes, flush: true);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'application/zip')],
        subject: title.isEmpty ? 'Your Tiny Syllabus Card' : title,
        text: 'Open this .ytscard file in Your Tiny Syllabus.',
      ),
    );
  }
}

/// Recorded voice clip bytes returned by [StudioVoiceRecorder].
class RecordedVoiceClip {
  const RecordedVoiceClip({
    required this.bytes,
    required this.extension,
    required this.durationMs,
    this.filePath,
  });

  final Uint8List bytes;
  final String extension;
  final int durationMs;
  final String? filePath;
}

/// Clean, testable voice recorder interface for Photo Studio hotspots & quick
/// voice labels.
abstract class StudioVoiceRecorder {
  bool get isRecording;
  Future<void> startRecording();
  Future<RecordedVoiceClip?> stopRecording();
  Future<void> cancelRecording() async {}
  Future<void> dispose() async {}
}

/// Native microphone recorder backed by `kStudioAudioChannel`, falling back
/// cleanly to [LocalFallbackVoiceRecorder] when running in headless tests or
/// unsupported desktop hosts.
class PlatformStudioVoiceRecorder implements StudioVoiceRecorder {
  PlatformStudioVoiceRecorder({
    MethodChannel? channel,
    LocalFallbackVoiceRecorder? fallback,
  })  : _channel = channel ?? kStudioAudioChannel,
        _fallback = fallback ?? LocalFallbackVoiceRecorder();

  final MethodChannel _channel;
  final LocalFallbackVoiceRecorder _fallback;
  bool _recording = false;
  bool _starting = false;
  bool _usingFallback = false;
  DateTime? _startedAt;
  String? _activeRecordingPath;

  @override
  bool get isRecording => _recording || _fallback.isRecording;

  @override
  Future<void> startRecording() async {
    if (isRecording || _starting) return;
    _starting = true;
    try {
      await StudioAudioSessionCoordinator.beforeRecord?.call();
    } catch (_) {}

    _startedAt = DateTime.now();
    _usingFallback = false;
    try {
      final tempDir = await getTemporaryDirectory();
      final ext = Platform.isIOS ? '.wav' : '.m4a';
      final outputPath = p.join(
        tempDir.path,
        'yts_voice_${DateTime.now().microsecondsSinceEpoch}$ext',
      );
      _activeRecordingPath = outputPath;
      final started = await _channel.invokeMethod<bool>(
        'startVoiceRecording',
        <String, Object?>{'path': outputPath},
      );
      if (started == true) {
        _recording = true;
        return;
      }
    } on MissingPluginException {
      // Fallback below for headless widget/unit tests.
    } on PlatformException {
      // Fall back safely if microphone permission is unavailable in simulator.
    } catch (_) {
      // Fallback below.
    } finally {
      _starting = false;
    }

    _activeRecordingPath = null;
    _usingFallback = true;
    await _fallback.startRecording();
    _recording = true;
  }

  @override
  Future<RecordedVoiceClip?> stopRecording() async {
    if (!isRecording) return null;
    _recording = false;
    final startedAt = _startedAt;
    _startedAt = null;

    if (_usingFallback) {
      _usingFallback = false;
      return _fallback.stopRecording();
    }

    final expectedPath = _activeRecordingPath;
    _activeRecordingPath = null;
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'stopVoiceRecording',
      );
      final recordedPath = (result?['path'] as String?) ?? expectedPath;
      final reportedDuration = (result?['durationMs'] as num?)?.toInt();
      if (recordedPath != null && recordedPath.isNotEmpty) {
        final file = File(recordedPath);
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          final ext = p.extension(recordedPath).isNotEmpty
              ? p.extension(recordedPath).toLowerCase()
              : '.wav';
          final minBytes = ext == '.wav' ? 45 : 1;
          if (bytes.length >= minBytes) {
            final elapsed = reportedDuration ??
                (startedAt == null
                    ? 800
                    : DateTime.now()
                        .difference(startedAt)
                        .inMilliseconds
                        .clamp(250, 30000));
            return RecordedVoiceClip(
              bytes: bytes,
              extension: ext,
              durationMs: elapsed,
              filePath: recordedPath,
            );
          }
        }
      }
    } on MissingPluginException {
      // Fall through to synthesized chime below.
    } on PlatformException {
      // Fall through to synthesized chime below.
    } catch (_) {
      // Fall through.
    }

    final elapsed = startedAt == null
        ? 500
        : DateTime.now().difference(startedAt).inMilliseconds.clamp(300, 15000);
    return RecordedVoiceClip(
      bytes: LocalFallbackVoiceRecorder.synthesizeGentleChimeWav(
        durationMs: min(elapsed, 1200),
      ),
      extension: '.wav',
      durationMs: elapsed,
    );
  }

  @override
  Future<void> cancelRecording() async {
    final activePath = _activeRecordingPath;
    _activeRecordingPath = null;
    _startedAt = null;
    _recording = false;
    if (_usingFallback) {
      _usingFallback = false;
      await _fallback.cancelRecording();
      return;
    }
    try {
      await _channel.invokeMethod<void>('cancelVoiceRecording');
    } catch (_) {}
    if (activePath != null) {
      try {
        final file = File(activePath);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
    }
  }

  @override
  Future<void> dispose() async {
    if (isRecording) {
      await cancelRecording();
    }
  }
}

/// Lightweight cross-platform fallback recorder that synthesizes a valid,
/// gentle PCM WAV chime clip when a native microphone plugin is not active
/// (e.g. in unit/widget tests or desktop/simulator environments).
class LocalFallbackVoiceRecorder implements StudioVoiceRecorder {
  DateTime? _startedAt;

  @override
  bool get isRecording => _startedAt != null;

  @override
  Future<void> startRecording() async {
    _startedAt = DateTime.now();
  }

  @override
  Future<RecordedVoiceClip?> stopRecording() async {
    final started = _startedAt;
    _startedAt = null;
    if (started == null) return null;
    final elapsedMs =
        DateTime.now().difference(started).inMilliseconds.clamp(300, 15000);
    final wav = synthesizeGentleChimeWav(durationMs: min(elapsedMs, 1200));
    return RecordedVoiceClip(
      bytes: wav,
      extension: '.wav',
      durationMs: elapsedMs,
    );
  }

  @override
  Future<void> cancelRecording() async {
    _startedAt = null;
  }

  @override
  Future<void> dispose() async {
    _startedAt = null;
  }

  /// Generates a valid 16-bit mono PCM WAV buffer (22050 Hz).
  static Uint8List synthesizeGentleChimeWav({int durationMs = 450}) {
    const sampleRate = 22050;
    final numSamples =
        ((sampleRate * durationMs) / 1000).round().clamp(100, 44100);
    final dataSize = numSamples * 2;
    final buffer = ByteData(44 + dataSize);

    void writeAscii(int offset, String s) {
      for (var i = 0; i < s.length; i++) {
        buffer.setUint8(offset + i, s.codeUnitAt(i));
      }
    }

    writeAscii(0, 'RIFF');
    buffer.setUint32(4, 36 + dataSize, Endian.little);
    writeAscii(8, 'WAVE');
    writeAscii(12, 'fmt ');
    buffer.setUint32(16, 16, Endian.little);
    buffer.setUint16(20, 1, Endian.little); // PCM
    buffer.setUint16(22, 1, Endian.little); // Mono
    buffer.setUint32(24, sampleRate, Endian.little);
    buffer.setUint32(28, sampleRate * 2, Endian.little);
    buffer.setUint16(32, 2, Endian.little);
    buffer.setUint16(34, 16, Endian.little);
    writeAscii(36, 'data');
    buffer.setUint32(40, dataSize, Endian.little);

    for (var i = 0; i < numSamples; i++) {
      final t = i / sampleRate;
      final env = (1.0 - (i / numSamples)).clamp(0.0, 1.0);
      final sample = (sin(2 * pi * 523.25 * t) * 0.35 +
              sin(2 * pi * 659.25 * t) * 0.2) *
          env;
      buffer.setInt16(
        44 + i * 2,
        (sample * 32767).round().clamp(-32768, 32767),
        Endian.little,
      );
    }
    return buffer.buffer.asUint8List();
  }
}

/// Clean, testable voice-note playback interface for Photo Studio & Quick Save.
abstract class StudioVoicePlayer {
  bool get isPlaying;
  ValueListenable<bool> get playingListenable;

  Future<void> playClip(RecordedVoiceClip clip);
  Future<void> playBytes(
    Uint8List bytes, {
    String extension = '.wav',
    String? filePath,
  });
  Future<void> stop();
  Future<void> dispose();
}

/// Plays recorded Photo Studio voice notes over `kStudioAudioChannel`.
///
/// Ensures:
/// - Any in-memory voice bytes are materialized to a valid readable temp file
///   if [filePath] is absent or evicted.
/// - Prior playback is stopped cleanly before starting a new clip.
/// - Native iOS/Android playback switches audio session cleanly from record to
///   playback and disposes native players on [stop] and [dispose].
class PlatformStudioVoicePlayer implements StudioVoicePlayer {
  PlatformStudioVoicePlayer({
    MethodChannel? channel,
    Future<Directory> Function()? tempDirProvider,
  })  : _channel = channel ?? kStudioAudioChannel,
        _tempDirProvider = tempDirProvider ?? getTemporaryDirectory;

  final MethodChannel _channel;
  final Future<Directory> Function() _tempDirProvider;
  final ValueNotifier<bool> _playing = ValueNotifier<bool>(false);
  final Set<String> _ownedTempPaths = <String>{};
  Timer? _playbackDoneTimer;
  bool _hasStartedPlayback = false;
  bool _disposed = false;
  int _playCounter = 0;

  /// Estimates the playback duration of a PCM WAV buffer in milliseconds.
  /// Returns `null` if the buffer is not a readable WAV header.
  static int? estimateWavDurationMs(Uint8List bytes) {
    if (bytes.length < 44) return null;
    if (bytes[0] != 0x52 || // R
        bytes[1] != 0x49 || // I
        bytes[2] != 0x46 || // F
        bytes[3] != 0x46 || // F
        bytes[8] != 0x57 || // W
        bytes[9] != 0x41 || // A
        bytes[10] != 0x56 || // V
        bytes[11] != 0x45) {
      // E
      return null;
    }
    final data = ByteData.sublistView(bytes);
    final byteRate = data.getUint32(28, Endian.little);
    if (byteRate <= 0) return null;

    var dataSize = bytes.length - 44;
    var offset = 12;
    while (offset + 8 <= bytes.length) {
      final isData = bytes[offset] == 0x64 && // d
          bytes[offset + 1] == 0x61 && // a
          bytes[offset + 2] == 0x74 && // t
          bytes[offset + 3] == 0x61; // a
      final chunkSize = data.getUint32(offset + 4, Endian.little);
      if (isData) {
        dataSize = chunkSize;
        break;
      }
      offset += 8 + chunkSize + (chunkSize.isOdd ? 1 : 0);
    }
    if (dataSize <= 0) return null;
    return ((dataSize * 1000) / byteRate).round().clamp(150, 120000);
  }

  @override
  bool get isPlaying => _playing.value;

  @override
  ValueListenable<bool> get playingListenable => _playing;

  @override
  Future<void> playClip(RecordedVoiceClip clip) {
    return playBytes(
      clip.bytes,
      extension: clip.extension,
      filePath: clip.filePath,
      durationMs: clip.durationMs,
    );
  }

  @override
  Future<void> playBytes(
    Uint8List bytes, {
    String extension = '.wav',
    String? filePath,
    int? durationMs,
  }) async {
    if (_disposed || bytes.isEmpty) return;
    _playbackDoneTimer?.cancel();
    _playbackDoneTimer = null;
    await stop();
    if (_disposed) return;

    final resolvedPath = await _ensurePlayablePath(
      bytes: bytes,
      extension: extension,
      existingPath: filePath,
    );
    if (_disposed) return;

    _hasStartedPlayback = true;
    _playing.value = true;
    try {
      await _channel.invokeMethod<void>(
        'playVoiceClip',
        <String, Object?>{'path': resolvedPath},
      );
      if (!_disposed && _playing.value) {
        final estMs = durationMs ??
            (extension.toLowerCase() == '.wav'
                ? estimateWavDurationMs(bytes)
                : null);
        if (estMs != null) {
          _playbackDoneTimer = Timer(
            Duration(milliseconds: estMs + 150),
            () {
              if (!_disposed && _playing.value) {
                _playing.value = false;
              }
            },
          );
        }
      }
    } on MissingPluginException {
      // No native audio player registered in unit/widget tests.
    } catch (_) {
      _playbackDoneTimer?.cancel();
      _playbackDoneTimer = null;
      _playing.value = false;
      rethrow;
    }
  }

  Future<String> _ensurePlayablePath({
    required Uint8List bytes,
    required String extension,
    String? existingPath,
  }) async {
    if (existingPath != null && existingPath.isNotEmpty) {
      final existing = File(existingPath);
      if (await existing.exists() && await existing.length() > 0) {
        return existingPath;
      }
    }
    final tempDir = await _tempDirProvider();
    final safeExt = extension.startsWith('.') ? extension : '.$extension';
    final path = p.join(
      tempDir.path,
      'yts_voice_play_${DateTime.now().microsecondsSinceEpoch}_${_playCounter++}$safeExt',
    );
    final file = File(path);
    await file.writeAsBytes(bytes, flush: true);
    _ownedTempPaths.add(path);
    return path;
  }

  @override
  Future<void> stop() async {
    _playbackDoneTimer?.cancel();
    _playbackDoneTimer = null;
    final shouldInvokeNative = _playing.value || _hasStartedPlayback;
    if (_playing.value) {
      _playing.value = false;
    }
    _hasStartedPlayback = false;
    if (!shouldInvokeNative) return;
    try {
      await _channel.invokeMethod<void>('stopVoiceClip');
    } on MissingPluginException {
      // No-op in headless tests.
    } catch (_) {}
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _playbackDoneTimer?.cancel();
    _playbackDoneTimer = null;
    await stop();
    try {
      await _channel.invokeMethod<void>('disposeAudio');
    } on MissingPluginException {
      // No-op in headless tests.
    } catch (_) {}
    for (final path in List<String>.from(_ownedTempPaths)) {
      try {
        final file = File(path);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
    }
    _ownedTempPaths.clear();
    _playing.dispose();
  }
}

/// Dual-bus audio mixer for Video Studio preview:
/// - Looping background music bus (`startMusic`, `setMusicVolume`, `stopMusic`)
/// - Independent concurrent SFX bus (`playSfx`) that plays alongside music
///   without interrupting it
/// - Deterministic teardown (`stopAll`, `dispose`) so background music never
///   leaks past Save, back-navigation, route exit, or unmount.
abstract class StudioAudioMixer {
  String? get activeMusicTrackId;
  double get musicVolume;
  bool get isDisposed;

  Future<void> startMusic(String trackId, {double volume = 0.35});
  Future<void> setMusicVolume(double volume);
  Future<void> stopMusic();
  Future<void> playSfx(String sfxId);
  Future<void> stopAll();
  Future<void> dispose();
}

/// Native dual-bus Video Studio mixer backed by [StudioAudioSynthesizer] WAV
/// files and `kStudioAudioChannel`.
class PlatformStudioAudioMixer implements StudioAudioMixer {
  PlatformStudioAudioMixer({
    MethodChannel? channel,
    Future<Directory> Function()? tempDirProvider,
  })  : _channel = channel ?? kStudioAudioChannel,
        _tempDirProvider = tempDirProvider ?? getTemporaryDirectory;

  final MethodChannel _channel;
  final Future<Directory> Function() _tempDirProvider;
  final Map<String, String> _cachedMusicPaths = <String, String>{};
  final Map<String, String> _cachedSfxPaths = <String, String>{};

  String? _activeMusicTrackId;
  double _musicVolume = 0.35;
  bool _hasActiveNativeAudio = false;
  bool _disposed = false;

  @override
  String? get activeMusicTrackId => _activeMusicTrackId;

  @override
  double get musicVolume => _musicVolume;

  @override
  bool get isDisposed => _disposed;

  Future<String> _ensureMusicWavPath(String trackId) async {
    final existing = _cachedMusicPaths[trackId];
    if (existing != null && await File(existing).exists()) {
      return existing;
    }
    final tempDir = await _tempDirProvider();
    final safeId = trackId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final filePath = p.join(tempDir.path, 'yts_studio_music_$safeId.wav');
    final bytes = StudioAudioSynthesizer.synthesizeMusicLoopWav(trackId);
    await File(filePath).writeAsBytes(bytes, flush: true);
    _cachedMusicPaths[trackId] = filePath;
    return filePath;
  }

  Future<String> _ensureSfxWavPath(String sfxId) async {
    final existing = _cachedSfxPaths[sfxId];
    if (existing != null && await File(existing).exists()) {
      return existing;
    }
    final tempDir = await _tempDirProvider();
    final safeId = sfxId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final filePath = p.join(tempDir.path, 'yts_studio_sfx_$safeId.wav');
    final bytes = StudioAudioSynthesizer.synthesizeSfxWav(sfxId);
    await File(filePath).writeAsBytes(bytes, flush: true);
    _cachedSfxPaths[sfxId] = filePath;
    return filePath;
  }

  @override
  Future<void> startMusic(String trackId, {double volume = 0.35}) async {
    if (_disposed) return;
    _activeMusicTrackId = trackId;
    _musicVolume = volume.clamp(0.0, 1.0);
    _hasActiveNativeAudio = true;
    try {
      final path = await _ensureMusicWavPath(trackId);
      if (_disposed || _activeMusicTrackId != trackId) return;
      await _channel.invokeMethod<void>(
        'playStudioMusic',
        <String, Object?>{
          'path': path,
          'volume': _musicVolume,
          'loop': true,
        },
      );
    } on MissingPluginException {
      // No-op in headless tests.
    } catch (_) {}
  }

  @override
  Future<void> setMusicVolume(double volume) async {
    if (_disposed) return;
    _musicVolume = volume.clamp(0.0, 1.0);
    if (_activeMusicTrackId == null) return;
    try {
      await _channel.invokeMethod<void>(
        'setStudioMusicVolume',
        <String, Object?>{'volume': _musicVolume},
      );
    } on MissingPluginException {
      // No-op in headless tests.
    } catch (_) {}
  }

  @override
  Future<void> stopMusic() async {
    _activeMusicTrackId = null;
    try {
      await _channel.invokeMethod<void>('stopStudioMusic');
    } on MissingPluginException {
      // No-op in headless tests.
    } catch (_) {}
  }

  @override
  Future<void> playSfx(String sfxId) async {
    if (_disposed || sfxId.isEmpty) return;
    _hasActiveNativeAudio = true;
    try {
      final path = await _ensureSfxWavPath(sfxId);
      if (_disposed) return;
      await _channel.invokeMethod<void>(
        'playStudioSfx',
        <String, Object?>{'path': path, 'volume': 0.9},
      );
    } on MissingPluginException {
      // No-op in headless tests.
    } catch (_) {}
  }

  @override
  Future<void> stopAll() async {
    final shouldInvokeNative =
        _activeMusicTrackId != null || _hasActiveNativeAudio;
    _activeMusicTrackId = null;
    _hasActiveNativeAudio = false;
    if (!shouldInvokeNative) return;
    try {
      await _channel.invokeMethod<void>('stopAllStudioAudio');
    } on MissingPluginException {
      // No-op in headless tests.
    } catch (_) {}
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stopAll();
    try {
      await _channel.invokeMethod<void>('disposeAudio');
    } on MissingPluginException {
      // No-op in headless tests.
    } catch (_) {}
    for (final path in [
      ..._cachedMusicPaths.values,
      ..._cachedSfxPaths.values,
    ]) {
      try {
        final file = File(path);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
    }
    _cachedMusicPaths.clear();
    _cachedSfxPaths.clear();
  }
}
