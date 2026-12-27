import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../models/parent_studio_card.dart';
import '../../studio/studio_media_services.dart';

/// Single photo or video delivered via the Android or iOS Share Sheet.
class SharedMediaItem {
  const SharedMediaItem({
    required this.type,
    required this.filename,
    this.filePath,
    this.mimeType = '',
    this.inlineBytes,
  });

  final StudioCardType type;
  final String filename;
  final String? filePath;
  final String mimeType;
  final Uint8List? inlineBytes;

  static StudioCardType? inferType({
    String? mimeType,
    String? filename,
    String? filePath,
  }) {
    final mime = (mimeType ?? '').trim().toLowerCase();
    if (mime.startsWith('image/')) return StudioCardType.photo;
    if (mime.startsWith('video/')) return StudioCardType.video;

    final candidate =
        (filename != null && filename.isNotEmpty) ? filename : (filePath ?? '');
    final ext = p.extension(candidate).toLowerCase();
    const photoExts = {'.jpg', '.jpeg', '.png', '.webp', '.heic', '.heif', '.gif'};
    const videoExts = {'.mp4', '.mov', '.m4v', '.webm', '.3gp', '.mkv'};
    if (photoExts.contains(ext)) return StudioCardType.photo;
    if (videoExts.contains(ext)) return StudioCardType.video;
    return null;
  }

  /// Parses a native platform channel map (`{path, filename, mimeType}`).
  /// Returns `null` for unsupported non-media payloads.
  static SharedMediaItem? fromPlatformMap(Map<Object?, Object?> raw) {
    final path = (raw['path'] ?? '').toString().trim();
    final mime = (raw['mimeType'] ?? '').toString().trim();
    var filename = (raw['filename'] ?? '').toString().trim();
    if (filename.isEmpty && path.isNotEmpty) {
      filename = p.basename(path);
    }
    final type = inferType(
      mimeType: mime,
      filename: filename,
      filePath: path,
    );
    if (type == null || (path.isEmpty && raw['bytes'] == null)) return null;
    final defaultName = type == StudioCardType.video ? 'shared_video.mp4' : 'shared_photo.jpg';
    return SharedMediaItem(
      type: type,
      filename: filename.isEmpty ? defaultName : filename,
      filePath: path.isEmpty ? null : path,
      mimeType: mime,
      inlineBytes: raw['bytes'] is Uint8List ? raw['bytes'] as Uint8List : null,
    );
  }

  /// Reads this shared item into a [PickedStudioMedia] ready for Parent Studio
  /// saving or customization.
  Future<PickedStudioMedia?> toPickedStudioMedia() async {
    if (inlineBytes != null && inlineBytes!.isNotEmpty) {
      return PickedStudioMedia(
        type: type,
        filename: filename,
        bytes: inlineBytes!,
        sourcePath: filePath,
      );
    }
    final path = filePath;
    if (path == null || path.isEmpty) return null;
    final file = File(path);
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) return null;
    return PickedStudioMedia(
      type: type,
      filename: filename,
      bytes: bytes,
      sourcePath: path,
    );
  }
}

/// Batch of photos/videos shared into Your Tiny Syllabus from Android or iOS.
class ShareIntakePayload {
  const ShareIntakePayload({
    required this.items,
    this.sharedText,
    required this.receivedAt,
  });

  final List<SharedMediaItem> items;
  final String? sharedText;
  final DateTime receivedAt;

  bool get isEmpty => items.isEmpty;
  bool get isNotEmpty => items.isNotEmpty;

  static ShareIntakePayload? fromPlatformMap(
    Map<Object?, Object?> raw, {
    DateTime? now,
  }) {
    final rawItems = raw['items'];
    if (rawItems is! List) return null;
    final items = <SharedMediaItem>[];
    for (final entry in rawItems) {
      if (entry is Map<Object?, Object?>) {
        final parsed = SharedMediaItem.fromPlatformMap(entry);
        if (parsed != null) items.add(parsed);
      }
    }
    if (items.isEmpty) return null;
    final text = (raw['text'] ?? '').toString().trim();
    return ShareIntakePayload(
      items: items,
      sharedText: text.isEmpty ? null : text,
      receivedAt: now ?? DateTime.now().toUtc(),
    );
  }
}

/// Seam for receiving Android & iOS Share Sheet media payloads.
abstract class ShareIntakeService {
  /// Returns any media payload that launched the app from the OS Share Sheet.
  Future<ShareIntakePayload?> consumeInitialPayload();

  /// Live stream of Share Sheet payloads received while the app is running.
  Stream<ShareIntakePayload> get incomingPayloads;

  void dispose();
}

/// Native platform Share Sheet bridge backed by
/// `com.striatumos.yourtinysyllabus/share_intake`.
class PlatformShareIntakeService implements ShareIntakeService {
  PlatformShareIntakeService({MethodChannel? channel})
      : _channel = channel ?? defaultChannel {
    _channel.setMethodCallHandler(_handlePlatformCall);
  }

  static const MethodChannel defaultChannel = MethodChannel(
    'com.striatumos.yourtinysyllabus/share_intake',
  );

  final MethodChannel _channel;
  final StreamController<ShareIntakePayload> _controller =
      StreamController<ShareIntakePayload>.broadcast();
  bool _disposed = false;

  Future<void> _handlePlatformCall(MethodCall call) async {
    if (_disposed) return;
    if (call.method == 'onSharedMediaReceived' &&
        call.arguments is Map<Object?, Object?>) {
      final payload = ShareIntakePayload.fromPlatformMap(
        call.arguments as Map<Object?, Object?>,
      );
      if (payload != null && payload.isNotEmpty) {
        _controller.add(payload);
      }
    }
  }

  @override
  Future<ShareIntakePayload?> consumeInitialPayload() async {
    try {
      final raw = await _channel.invokeMethod<Object?>('getInitialSharedMedia');
      if (raw is Map<Object?, Object?>) {
        return ShareIntakePayload.fromPlatformMap(raw);
      }
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
    return null;
  }

  @override
  Stream<ShareIntakePayload> get incomingPayloads => _controller.stream;

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _channel.setMethodCallHandler(null);
    unawaited(_controller.close());
  }
}

/// Deterministic in-memory Share Sheet service for widget & integration tests.
class InMemoryShareIntakeService implements ShareIntakeService {
  InMemoryShareIntakeService({ShareIntakePayload? initialPayload})
      : _pendingInitialPayload = initialPayload;

  ShareIntakePayload? _pendingInitialPayload;
  final StreamController<ShareIntakePayload> _controller =
      StreamController<ShareIntakePayload>.broadcast();

  void emitPayload(ShareIntakePayload payload) {
    if (!_controller.isClosed) {
      _controller.add(payload);
    }
  }

  @override
  Future<ShareIntakePayload?> consumeInitialPayload() async {
    final next = _pendingInitialPayload;
    _pendingInitialPayload = null;
    return next;
  }

  @override
  Stream<ShareIntakePayload> get incomingPayloads => _controller.stream;

  @override
  void dispose() {
    unawaited(_controller.close());
  }
}
