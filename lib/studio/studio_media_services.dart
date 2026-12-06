import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/parent_studio_card.dart';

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
  });

  final Uint8List bytes;
  final String extension;
  final int durationMs;
}

/// Clean, testable voice recorder interface for Photo Studio hotspots & quick
/// voice labels.
abstract class StudioVoiceRecorder {
  bool get isRecording;
  Future<void> startRecording();
  Future<RecordedVoiceClip?> stopRecording();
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

  /// Generates a valid 16-bit mono PCM WAV buffer (22050 Hz).
  static Uint8List synthesizeGentleChimeWav({int durationMs = 450}) {
    const sampleRate = 22050;
    final numSamples = ((sampleRate * durationMs) / 1000).round().clamp(100, 44100);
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
