/// Catalog of built-in zero-dependency sound effects, background music loops,
/// and playful stickers used by Photo Studio and Video Studio.
///
/// Audio effects and mood loops are synthesized client-side via the Web Audio
/// API inside each `.ytscard`'s self-contained `index.html`, ensuring 100%
/// offline playback, tiny bundle size, and zero copyright/licensing risk.
class StudioSfxItem {
  const StudioSfxItem({
    required this.id,
    required this.label,
    required this.emoji,
  });

  final String id;
  final String label;
  final String emoji;
}

class StudioMusicTrack {
  const StudioMusicTrack({
    required this.id,
    required this.label,
    required this.emoji,
    required this.moodDescription,
  });

  final String id;
  final String label;
  final String emoji;
  final String moodDescription;
}

class StudioStickerPreset {
  const StudioStickerPreset({
    required this.key,
    required this.label,
    required this.glyph,
  });

  final String key;
  final String label;
  final String glyph;
}

class StudioAudioLibrary {
  const StudioAudioLibrary._();

  static const List<StudioSfxItem> photoSfx = [
    StudioSfxItem(id: 'boing', label: 'Boing', emoji: '🌀'),
    StudioSfxItem(id: 'giggle', label: 'Giggle', emoji: '😄'),
    StudioSfxItem(id: 'bark', label: 'Bark', emoji: '🐶'),
    StudioSfxItem(id: 'trumpet', label: 'Trumpet', emoji: '🎺'),
    StudioSfxItem(id: 'pop', label: 'Pop', emoji: '🫧'),
    StudioSfxItem(id: 'applause', label: 'Applause', emoji: '👏'),
  ];

  static const List<StudioSfxItem> videoSfx = [
    StudioSfxItem(id: 'boing', label: 'Boing', emoji: '🌀'),
    StudioSfxItem(id: 'giggle', label: 'Giggle', emoji: '😄'),
    StudioSfxItem(id: 'applause', label: 'Applause', emoji: '👏'),
    StudioSfxItem(id: 'whoosh', label: 'Whoosh', emoji: '💨'),
  ];

  static const List<StudioMusicTrack> musicTracks = [
    StudioMusicTrack(
      id: 'upbeat',
      label: 'Upbeat',
      emoji: '☀️',
      moodDescription: 'Bright marimba & happy bounce',
    ),
    StudioMusicTrack(
      id: 'silly',
      label: 'Silly',
      emoji: '🤪',
      moodDescription: 'Playful pizzicato & bouncy bass',
    ),
    StudioMusicTrack(
      id: 'calm',
      label: 'Calm',
      emoji: '🌙',
      moodDescription: 'Gentle lullaby bells',
    ),
    StudioMusicTrack(
      id: 'adventure',
      label: 'Adventure',
      emoji: '🚀',
      moodDescription: 'Curious march & sparkle chimes',
    ),
  ];

  static const List<StudioStickerPreset> stickers = [
    StudioStickerPreset(key: 'star', label: 'Star', glyph: '⭐'),
    StudioStickerPreset(key: 'heart', label: 'Heart', glyph: '💖'),
    StudioStickerPreset(key: 'glasses', label: 'Glasses', glyph: '🕶️'),
    StudioStickerPreset(key: 'crown', label: 'Crown', glyph: '👑'),
    StudioStickerPreset(key: 'speech', label: 'Bubble', glyph: '💬'),
    StudioStickerPreset(key: 'sparkles', label: 'Sparkles', glyph: '✨'),
    StudioStickerPreset(key: 'rainbow', label: 'Rainbow', glyph: '🌈'),
    StudioStickerPreset(key: 'balloon', label: 'Balloon', glyph: '🎈'),
  ];

  static StudioSfxItem? findSfx(String? id) {
    if (id == null) return null;
    for (final s in [...photoSfx, ...videoSfx]) {
      if (s.id == id) return s;
    }
    return null;
  }

  static StudioMusicTrack? findMusic(String? id) {
    if (id == null) return null;
    for (final m in musicTracks) {
      if (m.id == id) return m;
    }
    return null;
  }
}
