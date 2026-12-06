import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import 'card_bridge.dart';

/// Descriptor for a single playable item in the vertical swipe feed.
class FeedCardItem {
  const FeedCardItem({
    required this.cardId,
    required this.title,
    required this.languageCode,
    required this.url,
    this.topic = 'general',
  });

  final String cardId;
  final String title;
  final String languageCode;
  final Uri url;
  final String topic;

  String get cacheKey => '${url.toString()}::$cardId::$languageCode';
}

typedef CardBridgeCallback = void Function(int pageIndex, CardBridgeMessage message);

/// Pre-warmed recycling pool of 3 WebViewControllers (previous, current, next)
/// mapped by `pageIndex % slotCount` for near-instant swipe transitions.
class WebViewCardPool {
  WebViewCardPool({
    required this.onBridgeMessage,
    this.slotCount = 3,
  }) : assert(slotCount >= 2 && slotCount <= 3) {
    _slots = List<_PooledSlot>.generate(slotCount, _createSlot);
  }

  final CardBridgeCallback onBridgeMessage;
  final int slotCount;

  late final List<_PooledSlot> _slots;
  int _activeIndex = 0;

  _PooledSlot _createSlot(int slotIndex) {
    late final PlatformWebViewControllerCreationParams params;
    if (WebViewPlatform.instance is WebKitWebViewPlatform) {
      params = WebKitWebViewControllerCreationParams(
        allowsInlineMediaPlayback: true,
        mediaTypesRequiringUserAction: const <PlaybackMediaTypes>{},
      );
    } else {
      params = const PlatformWebViewControllerCreationParams();
    }

    final controller = WebViewController.fromPlatformCreationParams(params);
    final slot = _PooledSlot(slotIndex: slotIndex, controller: controller);

    controller
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF0B0D12))
      ..addJavaScriptChannel(
        'YtsBridge',
        onMessageReceived: (JavaScriptMessage msg) {
          final parsed = CardBridgeMessage.parse(msg.message);
          onBridgeMessage(slot.boundPageIndex ?? _activeIndex, parsed);
        },
      );

    final platformController = controller.platform;
    if (platformController is AndroidWebViewController) {
      unawaited(platformController.setMediaPlaybackRequiresUserGesture(false));
    }

    return slot;
  }

  WebViewController controllerForPage(int pageIndex) {
    return _slots[pageIndex % slotCount].controller;
  }

  /// Pre-warms previous, current, and next slots around [activeIndex].
  Future<void> syncWindow(int activeIndex, List<FeedCardItem> items) async {
    if (items.isEmpty) return;
    _activeIndex = activeIndex;

    final indicesToWarm = <int>[
      activeIndex,
      if (activeIndex + 1 < items.length) activeIndex + 1,
      if (activeIndex - 1 >= 0) activeIndex - 1,
    ];

    for (final pageIndex in indicesToWarm) {
      final item = items[pageIndex];
      final slot = _slots[pageIndex % slotCount];
      if (slot.loadedCacheKey != item.cacheKey || slot.boundPageIndex != pageIndex) {
        slot.boundPageIndex = pageIndex;
        slot.loadedCacheKey = item.cacheKey;
        try {
          await slot.controller.loadRequest(item.url);
        } catch (err) {
          if (kDebugMode) {
            debugPrint('YTS WebView load error for ${item.cardId}: $err');
          }
        }
      }
    }

    await notifyActivePage(activeIndex);
  }

  /// Notifies the active card to resume and off-screen pooled cards to pause.
  Future<void> notifyActivePage(int activeIndex) async {
    _activeIndex = activeIndex;
    for (final slot in _slots) {
      final isCurrent = slot.boundPageIndex == activeIndex;
      final js = isCurrent
          ? 'if (window.ytsOnActive) { window.ytsOnActive(); }'
          : 'if (window.ytsOnInactive) { window.ytsOnInactive(); }';
      try {
        await slot.controller.runJavaScript(js);
      } catch (_) {
        // Ignore if page is still loading.
      }
    }
  }

  /// Pauses all HTML5 audio / WebAudio across pooled cards when app backgrounds.
  Future<void> pauseAllAudio() async {
    const pauseJs = '''
      (function() {
        window.dispatchEvent(new CustomEvent('yts:pause'));
        if (window.ytsOnInactive) { window.ytsOnInactive(); }
        document.querySelectorAll('audio, video').forEach(function(m) {
          try { m.pause(); } catch (_) {}
        });
      })();
    ''';
    for (final slot in _slots) {
      try {
        await slot.controller.runJavaScript(pauseJs);
      } catch (_) {}
    }
  }
}

class _PooledSlot {
  _PooledSlot({required this.slotIndex, required this.controller});

  final int slotIndex;
  final WebViewController controller;
  int? boundPageIndex;
  String? loadedCacheKey;
}
