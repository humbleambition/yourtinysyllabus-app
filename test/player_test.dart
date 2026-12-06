import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/player/card_bridge.dart';
import 'package:your_tiny_syllabus/player/local_card_server.dart';

void main() {
  group('CardBridgeMessage', () {
    test('parses all supported bridge events', () {
      expect(
        CardBridgeMessage.parse('{"type":"ready","cardId":"c1"}').type,
        CardBridgeEventType.ready,
      );
      final voice = CardBridgeMessage.parse('{"type":"play_voice","id":"v_blue"}');
      expect(voice.type, CardBridgeEventType.playVoice);
      expect(voice.voiceId, 'v_blue');

      expect(
        CardBridgeMessage.parse('{"type":"wrong_try"}').type,
        CardBridgeEventType.wrongTry,
      );
      expect(
        CardBridgeMessage.parse('{"type":"complete","cardId":"c1"}').type,
        CardBridgeEventType.complete,
      );
      expect(
        CardBridgeMessage.parse('{"type":"lock_swipe"}').type,
        CardBridgeEventType.lockSwipe,
      );
      expect(
        CardBridgeMessage.parse('{"type":"unlock_swipe"}').type,
        CardBridgeEventType.unlockSwipe,
      );
      expect(
        CardBridgeMessage.parse('not-json').type,
        CardBridgeEventType.unknown,
      );
    });
  });

  group('LocalCardServer', () {
    test('serves local bucket files over 127.0.0.1 and blocks path traversal', () async {
      final tempDir = await Directory.systemTemp.createTemp('yts_server_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final cardDir = Directory('${tempDir.path}/card_demo');
      await cardDir.create(recursive: true);
      final htmlFile = File('${cardDir.path}/index.html');
      await htmlFile.writeAsString('<h1>Hello Card</h1>');

      final server = LocalCardServer(localBuckets: {'library': tempDir});
      await server.start();
      addTearDown(server.stop);

      final client = HttpClient();
      addTearDown(client.close);

      final okUri = server.urlForLocalCard('library', 'card_demo');
      final req = await client.getUrl(okUri);
      final res = await req.close();
      expect(res.statusCode, HttpStatus.ok);
      expect(res.headers.contentType?.mimeType, 'text/html');
      final body = await utf8.decoder.bind(res).join();
      expect(body, contains('Hello Card'));

      // Path traversal attempt should be rejected
      final badUri = Uri.parse('${server.baseUrl}/local/library/../../etc/passwd');
      final badReq = await client.getUrl(badUri);
      final badRes = await badReq.close();
      expect(badRes.statusCode, isNot(HttpStatus.ok));
    });
  });
}
