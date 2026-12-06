import 'package:flutter_tts/flutter_tts.dart';

/// Offline native speech synthesizer used for `play_voice(id)` cues on bundled
/// sample cards and the Parent Gate spoken cue ("Ask a grown-up!").
class VoicePlayer {
  VoicePlayer() : _tts = FlutterTts();

  final FlutterTts _tts;
  bool _initialized = false;

  static const Map<String, ({String text, String locale})> _voiceCatalog = {
    'en_color_blue_prompt': (text: 'Tap the blue circle!', locale: 'en-US'),
    'en_color_blue_correct': (text: 'Great job! Blue!', locale: 'en-US'),
    'zhtw_cat_prompt': (text: '哪一隻是貓咪？', locale: 'zh-TW'),
    'zhtw_cat_correct': (text: '答對了！是貓咪！', locale: 'zh-TW'),
    'es_three_prompt': (text: '¿Cuántas manzanas hay?', locale: 'es-ES'),
    'es_three_correct': (text: '¡Muy bien! Tres!', locale: 'es-ES'),
    'star_moon_complete': (text: 'You reached the moon! Great job!', locale: 'en-US'),
    'parent_gate_cue': (text: 'Ask a grown-up!', locale: 'en-US'),
  };

  Future<void> _ensureInit() async {
    if (_initialized) return;
    _initialized = true;
    try {
      await _tts.setSpeechRate(0.46);
      await _tts.setPitch(1.05);
    } catch (_) {
      // Safe no-op in unit tests / unsupported platforms.
    }
  }

  Future<void> playVoiceId(String voiceId) async {
    final entry = _voiceCatalog[voiceId];
    if (entry == null) return;
    await speakText(entry.text, locale: entry.locale);
  }

  Future<void> speakText(String text, {String locale = 'en-US'}) async {
    await _ensureInit();
    try {
      await _tts.stop();
      await _tts.setLanguage(locale);
      await _tts.speak(text);
    } catch (_) {
      // Safe no-op in unit tests / unsupported platforms.
    }
  }

  Future<void> stop() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }
}
