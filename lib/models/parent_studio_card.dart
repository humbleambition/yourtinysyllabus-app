import 'learning_card.dart';

export 'learning_card.dart' show FamilyCardApprovalStatus;

enum StudioCardType {
  photo,
  video,
}

/// Crop and rotation transform applied to a Photo Studio card.
class PhotoCropConfig {
  const PhotoCropConfig({
    this.rotationQuarterTurns = 0,
    this.fitMode = 'cover',
  });

  /// 0, 1, 2, or 3 (corresponding to 0°, 90°, 180°, 270° clockwise).
  final int rotationQuarterTurns;

  /// `'cover'` (9:16 fill) or `'contain'` (9:16 fit).
  final String fitMode;

  int get normalizedQuarterTurns => ((rotationQuarterTurns % 4) + 4) % 4;
  int get rotationDegrees => normalizedQuarterTurns * 90;

  PhotoCropConfig copyWith({
    int? rotationQuarterTurns,
    String? fitMode,
  }) {
    return PhotoCropConfig(
      rotationQuarterTurns: rotationQuarterTurns ?? this.rotationQuarterTurns,
      fitMode: fitMode ?? this.fitMode,
    );
  }

  Map<String, dynamic> toJson() => {
        'rotation_quarter_turns': normalizedQuarterTurns,
        'fit_mode': fitMode,
      };

  factory PhotoCropConfig.fromJson(Map<String, dynamic> json) {
    return PhotoCropConfig(
      rotationQuarterTurns:
          (json['rotation_quarter_turns'] as num?)?.toInt() ?? 0,
      fitMode: (json['fit_mode'] ?? 'cover').toString(),
    );
  }
}

/// Interactive tap-zone hotspot placed on a Photo Studio card.
/// Coordinates [x] and [y] are normalized to `[0.0, 1.0]` relative to the
/// 9:16 card viewport. [radius] is normalized to `[0.04, 0.25]`.
class PhotoHotspot {
  const PhotoHotspot({
    required this.id,
    required this.x,
    required this.y,
    this.radius = 0.09,
    this.audioFile,
    this.sfxId,
    this.label = '',
  });

  final String id;
  final double x;
  final double y;
  final double radius;

  /// Relative filename inside the `.ytscard` bundle (e.g. `audio/hotspot_1.wav`).
  final String? audioFile;

  /// Built-in sound effect ID (e.g. `boing`, `giggle`, `bark`, `trumpet`, `pop`, `applause`).
  final String? sfxId;
  final String label;

  PhotoHotspot copyWith({
    String? id,
    double? x,
    double? y,
    double? radius,
    String? audioFile,
    bool clearAudioFile = false,
    String? sfxId,
    bool clearSfxId = false,
    String? label,
  }) {
    return PhotoHotspot(
      id: id ?? this.id,
      x: (x ?? this.x).clamp(0.0, 1.0),
      y: (y ?? this.y).clamp(0.0, 1.0),
      radius: (radius ?? this.radius).clamp(0.04, 0.25),
      audioFile: clearAudioFile ? null : (audioFile ?? this.audioFile),
      sfxId: clearSfxId ? null : (sfxId ?? this.sfxId),
      label: label ?? this.label,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'x': double.parse(x.clamp(0.0, 1.0).toStringAsFixed(4)),
        'y': double.parse(y.clamp(0.0, 1.0).toStringAsFixed(4)),
        'radius': double.parse(radius.clamp(0.04, 0.25).toStringAsFixed(4)),
        if (audioFile != null && audioFile!.isNotEmpty) 'audio_file': audioFile,
        if (sfxId != null && sfxId!.isNotEmpty) 'sfx_id': sfxId,
        'label': label,
      };

  factory PhotoHotspot.fromJson(Map<String, dynamic> json) {
    return PhotoHotspot(
      id: (json['id'] ?? '').toString(),
      x: ((json['x'] as num?)?.toDouble() ?? 0.5).clamp(0.0, 1.0),
      y: ((json['y'] as num?)?.toDouble() ?? 0.5).clamp(0.0, 1.0),
      radius: ((json['radius'] as num?)?.toDouble() ?? 0.09).clamp(0.04, 0.25),
      audioFile: json['audio_file']?.toString(),
      sfxId: json['sfx_id']?.toString(),
      label: (json['label'] ?? '').toString(),
    );
  }
}

/// Draggable, scalable sticker placed on a Photo Studio card.
class PhotoSticker {
  const PhotoSticker({
    required this.id,
    required this.stickerKey,
    required this.glyph,
    required this.x,
    required this.y,
    this.scale = 1.0,
    this.rotationDeg = 0.0,
  });

  final String id;
  final String stickerKey;
  final String glyph;
  final double x;
  final double y;
  final double scale;
  final double rotationDeg;

  PhotoSticker copyWith({
    String? id,
    String? stickerKey,
    String? glyph,
    double? x,
    double? y,
    double? scale,
    double? rotationDeg,
  }) {
    return PhotoSticker(
      id: id ?? this.id,
      stickerKey: stickerKey ?? this.stickerKey,
      glyph: glyph ?? this.glyph,
      x: (x ?? this.x).clamp(0.0, 1.0),
      y: (y ?? this.y).clamp(0.0, 1.0),
      scale: (scale ?? this.scale).clamp(0.4, 3.0),
      rotationDeg: rotationDeg ?? this.rotationDeg,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'sticker_key': stickerKey,
        'glyph': glyph,
        'x': double.parse(x.clamp(0.0, 1.0).toStringAsFixed(4)),
        'y': double.parse(y.clamp(0.0, 1.0).toStringAsFixed(4)),
        'scale': double.parse(scale.clamp(0.4, 3.0).toStringAsFixed(3)),
        'rotation_deg': double.parse(rotationDeg.toStringAsFixed(1)),
      };

  factory PhotoSticker.fromJson(Map<String, dynamic> json) {
    return PhotoSticker(
      id: (json['id'] ?? '').toString(),
      stickerKey: (json['sticker_key'] ?? 'star').toString(),
      glyph: (json['glyph'] ?? '⭐').toString(),
      x: ((json['x'] as num?)?.toDouble() ?? 0.5).clamp(0.0, 1.0),
      y: ((json['y'] as num?)?.toDouble() ?? 0.5).clamp(0.0, 1.0),
      scale: ((json['scale'] as num?)?.toDouble() ?? 1.0).clamp(0.4, 3.0),
      rotationDeg: (json['rotation_deg'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

/// Freehand doodle stroke placed on a Photo Studio card using normalized
/// `[0.0, 1.0]` viewport coordinates.
class PhotoDoodleStroke {
  const PhotoDoodleStroke({
    required this.id,
    this.colorHex = '#FACC15',
    this.strokeWidth = 6.0,
    this.points = const [],
  });

  final String id;
  final String colorHex;
  final double strokeWidth;
  final List<({double x, double y})> points;

  Map<String, dynamic> toJson() => {
        'id': id,
        'color_hex': colorHex,
        'stroke_width': strokeWidth,
        'points': [
          for (final pt in points)
            {
              'x': double.parse(pt.x.clamp(0.0, 1.0).toStringAsFixed(4)),
              'y': double.parse(pt.y.clamp(0.0, 1.0).toStringAsFixed(4)),
            },
        ],
      };

  factory PhotoDoodleStroke.fromJson(Map<String, dynamic> json) {
    final rawPts = (json['points'] as List?) ?? const [];
    final pts = <({double x, double y})>[];
    for (final item in rawPts) {
      if (item is Map) {
        pts.add((
          x: ((item['x'] as num?)?.toDouble() ?? 0.5).clamp(0.0, 1.0),
          y: ((item['y'] as num?)?.toDouble() ?? 0.5).clamp(0.0, 1.0),
        ));
      }
    }
    return PhotoDoodleStroke(
      id: (json['id'] ?? '').toString(),
      colorHex: (json['color_hex'] ?? '#FACC15').toString(),
      strokeWidth: ((json['stroke_width'] as num?)?.toDouble() ?? 6.0)
          .clamp(1.0, 28.0),
      points: pts,
    );
  }
}

/// Draggable text caption overlay placed on a Photo Studio card using
/// normalized `[0.0, 1.0]` viewport coordinates.
class PhotoTextOverlay {
  const PhotoTextOverlay({
    required this.id,
    required this.text,
    this.x = 0.5,
    this.y = 0.25,
    this.colorHex = '#FFFFFF',
    this.fontSize = 24.0,
  });

  final String id;
  final String text;
  final double x;
  final double y;
  final String colorHex;
  final double fontSize;

  PhotoTextOverlay copyWith({
    String? id,
    String? text,
    double? x,
    double? y,
    String? colorHex,
    double? fontSize,
  }) {
    return PhotoTextOverlay(
      id: id ?? this.id,
      text: text ?? this.text,
      x: (x ?? this.x).clamp(0.0, 1.0),
      y: (y ?? this.y).clamp(0.0, 1.0),
      colorHex: colorHex ?? this.colorHex,
      fontSize: (fontSize ?? this.fontSize).clamp(12.0, 56.0),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'x': double.parse(x.clamp(0.0, 1.0).toStringAsFixed(4)),
        'y': double.parse(y.clamp(0.0, 1.0).toStringAsFixed(4)),
        'color_hex': colorHex,
        'font_size': fontSize,
      };

  factory PhotoTextOverlay.fromJson(Map<String, dynamic> json) {
    return PhotoTextOverlay(
      id: (json['id'] ?? '').toString(),
      text: (json['text'] ?? '').toString(),
      x: ((json['x'] as num?)?.toDouble() ?? 0.5).clamp(0.0, 1.0),
      y: ((json['y'] as num?)?.toDouble() ?? 0.25).clamp(0.0, 1.0),
      colorHex: (json['color_hex'] ?? '#FFFFFF').toString(),
      fontSize: ((json['font_size'] as num?)?.toDouble() ?? 24.0)
          .clamp(12.0, 56.0),
    );
  }
}

/// Timestamped sound-effect drop on a Video Studio timeline.
class VideoSfxEvent {
  const VideoSfxEvent({
    required this.id,
    required this.timestampMs,
    required this.sfxId,
  });

  final String id;
  final int timestampMs;
  final String sfxId;

  Map<String, dynamic> toJson() => {
        'id': id,
        'timestamp_ms': timestampMs < 0 ? 0 : timestampMs,
        'sfx_id': sfxId,
      };

  factory VideoSfxEvent.fromJson(Map<String, dynamic> json) {
    return VideoSfxEvent(
      id: (json['id'] ?? '').toString(),
      timestampMs: (json['timestamp_ms'] as num?)?.toInt() ?? 0,
      sfxId: (json['sfx_id'] ?? 'boing').toString(),
    );
  }
}

/// Playback parameters for a Video Studio card.
class VideoTrimConfig {
  const VideoTrimConfig({
    this.startMs = 0,
    this.endMs,
    this.muted = false,
    this.musicTrackId,
    this.musicVolume = 0.35,
    this.loopClip = true,
    this.sfxEvents = const [],
  });

  final int startMs;
  final int? endMs;
  final bool muted;
  final String? musicTrackId;
  final double musicVolume;
  final bool loopClip;
  final List<VideoSfxEvent> sfxEvents;

  VideoTrimConfig copyWith({
    int? startMs,
    int? endMs,
    bool clearEndMs = false,
    bool? muted,
    String? musicTrackId,
    bool clearMusicTrack = false,
    double? musicVolume,
    bool? loopClip,
    List<VideoSfxEvent>? sfxEvents,
  }) {
    return VideoTrimConfig(
      startMs: startMs ?? this.startMs,
      endMs: clearEndMs ? null : (endMs ?? this.endMs),
      muted: muted ?? this.muted,
      musicTrackId:
          clearMusicTrack ? null : (musicTrackId ?? this.musicTrackId),
      musicVolume: (musicVolume ?? this.musicVolume).clamp(0.0, 1.0),
      loopClip: loopClip ?? this.loopClip,
      sfxEvents: sfxEvents ?? this.sfxEvents,
    );
  }

  Map<String, dynamic> toJson() => {
        'start_ms': startMs < 0 ? 0 : startMs,
        'end_ms': endMs,
        'muted': muted,
        'music_track_id': musicTrackId,
        'music_volume': double.parse(musicVolume.clamp(0.0, 1.0).toStringAsFixed(2)),
        'loop_clip': loopClip,
        'sfx_events': sfxEvents.map((e) => e.toJson()).toList(),
      };

  factory VideoTrimConfig.fromJson(Map<String, dynamic> json) {
    final rawSfx = (json['sfx_events'] as List?) ?? const [];
    return VideoTrimConfig(
      startMs: (json['start_ms'] as num?)?.toInt() ?? 0,
      endMs: (json['end_ms'] as num?)?.toInt(),
      muted: (json['muted'] as bool?) ?? false,
      musicTrackId: json['music_track_id']?.toString(),
      musicVolume: ((json['music_volume'] as num?)?.toDouble() ?? 0.35).clamp(0.0, 1.0),
      loopClip: (json['loop_clip'] as bool?) ?? true,
      sfxEvents: rawSfx
          .whereType<Map<String, dynamic>>()
          .map(VideoSfxEvent.fromJson)
          .toList(),
    );
  }
}

/// Self-contained `.ytscard` manifest stored as `manifest.json` inside Bucket 2
/// and inside exported `.ytscard` ZIP archives.
class ParentStudioCardManifest {
  const ParentStudioCardManifest({
    required this.id,
    this.schemaVersion = 1,
    required this.type,
    required this.title,
    required this.createdAt,
    required this.recipientProfileIds,
    required this.mediaFile,
    this.voiceLabelFile,
    this.crop = const PhotoCropConfig(),
    this.hotspots = const [],
    this.stickers = const [],
    this.photoFilter = 'none',
    this.doodles = const [],
    this.textOverlays = const [],
    this.peekabooEnabled = false,
    this.videoTrim,
    this.sizeBytes = 0,
    this.minAppVersion = '1.0.0',
    this.approvalStatus = FamilyCardApprovalStatus.approved,
    this.receivedAt,
    this.playedCount = 0,
    this.uploadedByContributor = false,
    this.contributorName,
    this.sourceFolderId,
  });

  static const String allKidsRecipient = 'all';

  final String id;
  final int schemaVersion;
  final StudioCardType type;
  final String title;
  final DateTime createdAt;

  /// List of Kid Profile IDs or `["all"]`.
  final List<String> recipientProfileIds;
  final String mediaFile;
  final String? voiceLabelFile;
  final PhotoCropConfig crop;
  final List<PhotoHotspot> hotspots;
  final List<PhotoSticker> stickers;
  final String photoFilter;
  final List<PhotoDoodleStroke> doodles;
  final List<PhotoTextOverlay> textOverlays;
  final bool peekabooEnabled;
  final VideoTrimConfig? videoTrim;
  final int sizeBytes;
  final String minAppVersion;
  final FamilyCardApprovalStatus approvalStatus;
  final DateTime? receivedAt;
  final int playedCount;
  final bool uploadedByContributor;
  final String? contributorName;
  final String? sourceFolderId;

  bool get isForAllKids => recipientProfileIds.contains(allKidsRecipient);

  bool isVisibleToProfile(String profileId) {
    if (isForAllKids) return true;
    return recipientProfileIds.contains(profileId);
  }

  ParentStudioCardManifest copyWith({
    String? id,
    int? schemaVersion,
    StudioCardType? type,
    String? title,
    DateTime? createdAt,
    List<String>? recipientProfileIds,
    String? mediaFile,
    String? voiceLabelFile,
    bool clearVoiceLabel = false,
    PhotoCropConfig? crop,
    List<PhotoHotspot>? hotspots,
    List<PhotoSticker>? stickers,
    String? photoFilter,
    List<PhotoDoodleStroke>? doodles,
    List<PhotoTextOverlay>? textOverlays,
    bool? peekabooEnabled,
    VideoTrimConfig? videoTrim,
    int? sizeBytes,
    String? minAppVersion,
    FamilyCardApprovalStatus? approvalStatus,
    DateTime? receivedAt,
    int? playedCount,
    bool? uploadedByContributor,
    String? contributorName,
    String? sourceFolderId,
  }) {
    return ParentStudioCardManifest(
      id: id ?? this.id,
      schemaVersion: schemaVersion ?? this.schemaVersion,
      type: type ?? this.type,
      title: title ?? this.title,
      createdAt: createdAt ?? this.createdAt,
      recipientProfileIds: recipientProfileIds ?? this.recipientProfileIds,
      mediaFile: mediaFile ?? this.mediaFile,
      voiceLabelFile:
          clearVoiceLabel ? null : (voiceLabelFile ?? this.voiceLabelFile),
      crop: crop ?? this.crop,
      hotspots: hotspots ?? this.hotspots,
      stickers: stickers ?? this.stickers,
      photoFilter: photoFilter ?? this.photoFilter,
      doodles: doodles ?? this.doodles,
      textOverlays: textOverlays ?? this.textOverlays,
      peekabooEnabled: peekabooEnabled ?? this.peekabooEnabled,
      videoTrim: videoTrim ?? this.videoTrim,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      minAppVersion: minAppVersion ?? this.minAppVersion,
      approvalStatus: approvalStatus ?? this.approvalStatus,
      receivedAt: receivedAt ?? this.receivedAt,
      playedCount: playedCount ?? this.playedCount,
      uploadedByContributor:
          uploadedByContributor ?? this.uploadedByContributor,
      contributorName: contributorName ?? this.contributorName,
      sourceFolderId: sourceFolderId ?? this.sourceFolderId,
    );
  }

  /// Converts this Parent Studio manifest into a [LearningCard] playable by
  /// [PresentationEngine] and [CardFeedView].
  LearningCard toLearningCard() {
    return LearningCard(
      id: id,
      title: title.isEmpty ? 'Made by You' : title,
      topic: 'parent_studio',
      languages: const ['en', 'zh-TW', 'es'],
      minAge: 0,
      maxAge: 99,
      status: CardReviewStatus.reviewed,
      source: CardSourceBucket.parentStudio,
      minAppVersion: minAppVersion,
      recipientProfileIds: List<String>.from(recipientProfileIds),
      familyApprovalStatus: approvalStatus,
      receivedAt: receivedAt ?? createdAt,
      playedCount: playedCount,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'schema_version': schemaVersion,
        'type': type.name,
        'title': title,
        'created_at': createdAt.toUtc().toIso8601String(),
        'recipient_profile_ids': recipientProfileIds,
        'media_file': mediaFile,
        if (voiceLabelFile != null && voiceLabelFile!.isNotEmpty)
          'voice_label_file': voiceLabelFile,
        'crop': crop.toJson(),
        'hotspots': hotspots.map((h) => h.toJson()).toList(),
        'stickers': stickers.map((s) => s.toJson()).toList(),
        if (photoFilter != 'none') 'photo_filter': photoFilter,
        if (doodles.isNotEmpty)
          'doodles': doodles.map((d) => d.toJson()).toList(),
        if (textOverlays.isNotEmpty)
          'text_overlays': textOverlays.map((t) => t.toJson()).toList(),
        'peekaboo_enabled': peekabooEnabled,
        'video_trim': videoTrim?.toJson(),
        'size_bytes': sizeBytes,
        'min_app_version': minAppVersion,
        'approval_status': approvalStatus.name,
        if (receivedAt != null)
          'received_at': receivedAt!.toUtc().toIso8601String(),
        'played_count': playedCount,
        'uploaded_by_contributor': uploadedByContributor,
        if (contributorName != null && contributorName!.isNotEmpty)
          'contributor_name': contributorName,
        if (sourceFolderId != null && sourceFolderId!.isNotEmpty)
          'source_folder_id': sourceFolderId,
      };

  factory ParentStudioCardManifest.fromJson(Map<String, dynamic> json) {
    final rawType = (json['type'] ?? 'photo').toString();
    final type = StudioCardType.values.firstWhere(
      (e) => e.name == rawType,
      orElse: () => StudioCardType.photo,
    );

    final rawRecipients = (json['recipient_profile_ids'] as List?) ?? const [];
    final recipients = rawRecipients.map((e) => e.toString()).toList();

    final rawHotspots = (json['hotspots'] as List?) ?? const [];
    final rawStickers = (json['stickers'] as List?) ?? const [];
    final rawDoodles = (json['doodles'] as List?) ?? const [];
    final rawTextOverlays = (json['text_overlays'] as List?) ?? const [];
    final FamilyCardApprovalStatus approvalStatus;
    if (json.containsKey('approval_status')) {
      final rawApproval = json['approval_status']?.toString().trim() ?? '';
      approvalStatus = FamilyCardApprovalStatus.values.firstWhere(
        (e) => e.name == rawApproval,
        orElse: () => FamilyCardApprovalStatus.pendingReview,
      );
    } else {
      approvalStatus = FamilyCardApprovalStatus.approved;
    }

    return ParentStudioCardManifest(
      id: (json['id'] ?? '').toString(),
      schemaVersion: (json['schema_version'] as num?)?.toInt() ?? 1,
      type: type,
      title: (json['title'] ?? '').toString(),
      createdAt:
          DateTime.tryParse((json['created_at'] ?? '').toString()) ??
              DateTime.now().toUtc(),
      recipientProfileIds:
          recipients.isEmpty ? const [allKidsRecipient] : recipients,
      mediaFile: (json['media_file'] ?? '').toString(),
      voiceLabelFile: json['voice_label_file']?.toString(),
      crop: json['crop'] is Map<String, dynamic>
          ? PhotoCropConfig.fromJson(json['crop'] as Map<String, dynamic>)
          : const PhotoCropConfig(),
      hotspots: rawHotspots
          .whereType<Map<String, dynamic>>()
          .map(PhotoHotspot.fromJson)
          .toList(),
      stickers: rawStickers
          .whereType<Map<String, dynamic>>()
          .map(PhotoSticker.fromJson)
          .toList(),
      photoFilter: (json['photo_filter'] ?? 'none').toString(),
      doodles: rawDoodles
          .whereType<Map<String, dynamic>>()
          .map(PhotoDoodleStroke.fromJson)
          .toList(),
      textOverlays: rawTextOverlays
          .whereType<Map<String, dynamic>>()
          .map(PhotoTextOverlay.fromJson)
          .toList(),
      peekabooEnabled: (json['peekaboo_enabled'] as bool?) ?? false,
      videoTrim: json['video_trim'] is Map<String, dynamic>
          ? VideoTrimConfig.fromJson(
              json['video_trim'] as Map<String, dynamic>,
            )
          : null,
      sizeBytes: (json['size_bytes'] as num?)?.toInt() ?? 0,
      minAppVersion: (json['min_app_version'] ?? '1.0.0').toString(),
      approvalStatus: approvalStatus,
      receivedAt: json['received_at'] != null
          ? DateTime.tryParse(json['received_at'].toString())
          : null,
      playedCount: (json['played_count'] as num?)?.toInt() ?? 0,
      uploadedByContributor:
          (json['uploaded_by_contributor'] as bool?) ?? false,
      contributorName: json['contributor_name']?.toString(),
      sourceFolderId: json['source_folder_id']?.toString(),
    );
  }
}
