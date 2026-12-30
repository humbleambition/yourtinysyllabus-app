import 'dart:async';

import 'package:flutter_tts/flutter_tts.dart';

import 'karaoke_highlighter.dart';

/// Offline native speech synthesizer used for `play_voice(id)` cues on bundled
/// sample cards, dynamic library card speech, karaoke synchronization, and the
/// Parent Gate spoken cue ("Ask a grown-up!").
class VoicePlayer {
  VoicePlayer({
    FlutterTts? tts,
    this.onKaraokeProgress,
  }) : _tts = tts ?? FlutterTts();

  final FlutterTts _tts;
  final void Function(KaraokeHighlightEvent event)? onKaraokeProgress;
  final StreamController<KaraokeHighlightEvent> _karaokeController =
      StreamController<KaraokeHighlightEvent>.broadcast();

  bool _initialized = false;
  bool _disposed = false;
  String _activeVoiceId = '';
  String _activeText = '';
  String _activeLang = 'en-US';
  List<KaraokeToken> _activeTokens = const [];

  Stream<KaraokeHighlightEvent> get karaokeStream => _karaokeController.stream;

  static const Map<String, ({String text, String locale})> _voiceCatalog = {
    'en_color_blue_prompt': (text: 'Tap the blue circle!', locale: 'en-US'),
    'en_color_blue_correct': (text: 'Great job! Blue!', locale: 'en-US'),
    'zhtw_cat_prompt': (text: '哪一隻是貓咪？', locale: 'zh-TW'),
    'zhtw_cat_correct': (text: '答對了！是貓咪！', locale: 'zh-TW'),
    'es_three_prompt': (text: '¿Cuántas manzanas hay?', locale: 'es-MX'),
    'es_three_correct': (text: '¡Muy bien! Tres!', locale: 'es-MX'),
    'star_moon_complete': (
      text: 'You reached the moon! Great job!',
      locale: 'en-US',
    ),
    'star_moon_prompt_en': (
      text: 'Drag the star to the moon!',
      locale: 'en-US',
    ),
    'star_moon_complete_en': (
      text: 'You reached the moon! Great job!',
      locale: 'en-US',
    ),
    'star_moon_prompt_zh-TW': (
      text: '把星星拖到月亮旁邊！',
      locale: 'zh-TW',
    ),
    'star_moon_complete_zh-TW': (
      text: '太棒了！你到達月亮了！',
      locale: 'zh-TW',
    ),
    'star_moon_prompt_es': (
      text: '¡Arrastra la estrella a la luna!',
      locale: 'es-MX',
    ),
    'star_moon_complete_es': (
      text: '¡Llegaste a la luna! ¡Muy bien!',
      locale: 'es-MX',
    ),
    'parent_gate_cue': (text: 'Ask a grown-up!', locale: 'en-US'),
  };

  /// The device voice used for `es`: Latin American, not `es-ES` (Spain).
  static const String latinAmericanSpanishLocale = 'es-MX';

  /// Normalizes short language codes (`en`, `zh-TW`, `es`) to TTS locales.
  static String normalizeLocale(String? languageCode) {
    final code = (languageCode ?? '').trim();
    if (code.isEmpty) return 'en-US';
    final lower = code.toLowerCase();
    if (lower == 'en' || lower == 'en-us') return 'en-US';
    if (lower == 'zh-tw' || lower == 'zh_tw' || lower == 'zh') return 'zh-TW';
    // `es` is neutral Latin American Spanish (content languages.md rule 16),
    // never the Spain voice, whatever regional tag a card or caller sends.
    if (lower == 'es' || lower.startsWith('es-') || lower.startsWith('es_')) {
      return latinAmericanSpanishLocale;
    }
    return code;
  }

  Future<void> _ensureInit() async {
    if (_initialized) return;
    _initialized = true;
    try {
      await _tts.setSharedInstance(true);
      await _tts.setIosAudioCategory(
        IosTextToSpeechAudioCategory.playback,
        const [
          IosTextToSpeechAudioCategoryOptions.mixWithOthers,
          IosTextToSpeechAudioCategoryOptions.defaultToSpeaker,
        ],
      );
    } catch (_) {
      // Safe no-op on non-iOS platforms and unit tests.
    }
    try {
      _tts.setProgressHandler(handleTtsProgress);
      _tts.setCompletionHandler(handleTtsComplete);
      _tts.setCancelHandler(handleTtsComplete);
      await _tts.setSpeechRate(0.46);
      await _tts.setPitch(1.05);
    } catch (_) {
      // Safe no-op in unit tests / unsupported platforms.
    }
  }

  void _emitKaraoke(KaraokeHighlightEvent event) {
    if (_disposed || _karaokeController.isClosed) return;
    _karaokeController.add(event);
    onKaraokeProgress?.call(event);
  }

  /// Handles native TTS word/character boundary updates and emits a synchronized
  /// [KaraokeHighlightEvent]. Exposed for deterministic testing.
  void handleTtsProgress(String text, int start, int end, String word) {
    if (_disposed) return;
    if (_activeText.isEmpty && text.isNotEmpty) {
      _activeText = text;
      _activeTokens = KaraokeTokenizer.tokenize(
        text,
        languageCode: _activeLang,
      );
    }
    if (_activeTokens.isEmpty) return;

    final tokenIdx = KaraokeTokenizer.tokenIndexForOffset(_activeTokens, start);
    final token = _activeTokens[tokenIdx];
    _emitKaraoke(
      KaraokeHighlightEvent(
        voiceId: _activeVoiceId,
        text: _activeText,
        languageCode: _activeLang,
        tokenIndex: tokenIdx,
        totalTokens: _activeTokens.length,
        startOffset: token.startOffset,
        endOffset: token.endOffset,
        activeToken: token.text,
        isDone: false,
      ),
    );
  }

  /// Marks the active utterance complete and emits a final done event so
  /// card karaoke highlights clear cleanly.
  void handleTtsComplete() {
    if (_disposed || _activeText.isEmpty) return;
    final lastToken = _activeTokens.isNotEmpty ? _activeTokens.last : null;
    _emitKaraoke(
      KaraokeHighlightEvent(
        voiceId: _activeVoiceId,
        text: _activeText,
        languageCode: _activeLang,
        tokenIndex: lastToken?.index ?? 0,
        totalTokens: _activeTokens.length,
        startOffset: lastToken?.startOffset ?? 0,
        endOffset: lastToken?.endOffset ?? _activeText.length,
        activeToken: lastToken?.text ?? '',
        isDone: true,
      ),
    );
    _activeVoiceId = '';
    _activeText = '';
    _activeTokens = const [];
  }

  Future<void> playVoiceId(
    String voiceId, {
    String? fallbackText,
    String? languageCode,
  }) async {
    final entry = _voiceCatalog[voiceId];
    if (entry != null) {
      await speakText(
        entry.text,
        locale: entry.locale,
        voiceId: voiceId,
      );
      return;
    }
    if (fallbackText != null && fallbackText.trim().isNotEmpty) {
      await speakText(
        fallbackText,
        locale: normalizeLocale(languageCode),
        voiceId: voiceId,
      );
    }
  }

  Future<void> speakText(
    String text, {
    String locale = 'en-US',
    String voiceId = '',
  }) async {
    if (_disposed || text.trim().isEmpty) return;
    await _ensureInit();
    try {
      await _tts.stop();
    } catch (_) {}

    final normalizedLocale = normalizeLocale(locale);
    _activeVoiceId = voiceId;
    _activeText = text;
    _activeLang = normalizedLocale;
    _activeTokens = KaraokeTokenizer.tokenize(
      text,
      languageCode: normalizedLocale,
    );

    if (_activeTokens.isNotEmpty) {
      final first = _activeTokens.first;
      _emitKaraoke(
        KaraokeHighlightEvent(
          voiceId: _activeVoiceId,
          text: _activeText,
          languageCode: _activeLang,
          tokenIndex: 0,
          totalTokens: _activeTokens.length,
          startOffset: first.startOffset,
          endOffset: first.endOffset,
          activeToken: first.text,
          isDone: false,
        ),
      );
    }

    try {
      await _tts.setLanguage(normalizedLocale);
      await _tts.speak(text);
    } catch (_) {
      // Safe no-op in unit tests / unsupported platforms.
    }
  }

  Future<void> stop() async {
    if (_activeText.isNotEmpty) {
      handleTtsComplete();
    }
    try {
      await _tts.stop();
    } catch (_) {}
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _activeVoiceId = '';
    _activeText = '';
    _activeTokens = const [];
    try {
      await _tts.stop();
    } catch (_) {}
    await _karaokeController.close();
  }
}
