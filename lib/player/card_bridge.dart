import 'dart:convert';

enum CardBridgeEventType {
  ready,
  playVoice,
  wrongTry,
  complete,
  lockSwipe,
  unlockSwipe,
  interaction,
  unknown,
}

/// Parsed JS-to-Flutter bridge message emitted by HTML5 cards via
/// `window.YtsBridge.postMessage(JSON.stringify({ type, ... }))`.
class CardBridgeMessage {
  const CardBridgeMessage({
    required this.type,
    this.voiceId,
    this.cardId,
    this.text,
    this.lang,
    this.payload = const {},
  });

  final CardBridgeEventType type;
  final String? voiceId;
  final String? cardId;
  final String? text;
  final String? lang;
  final Map<String, dynamic> payload;

  static CardBridgeMessage parse(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return const CardBridgeMessage(type: CardBridgeEventType.unknown);
      }
      final rawType = (decoded['type'] ?? '').toString().trim();
      final type = switch (rawType) {
        'ready' => CardBridgeEventType.ready,
        'play_voice' => CardBridgeEventType.playVoice,
        'wrong_try' => CardBridgeEventType.wrongTry,
        'complete' => CardBridgeEventType.complete,
        'lock_swipe' => CardBridgeEventType.lockSwipe,
        'unlock_swipe' => CardBridgeEventType.unlockSwipe,
        'interaction' => CardBridgeEventType.interaction,
        _ => CardBridgeEventType.unknown,
      };

      return CardBridgeMessage(
        type: type,
        voiceId: decoded['id']?.toString(),
        cardId: decoded['cardId']?.toString(),
        text: decoded['text']?.toString(),
        lang: decoded['lang']?.toString(),
        payload: decoded,
      );
    } catch (_) {
      return const CardBridgeMessage(type: CardBridgeEventType.unknown);
    }
  }
}
