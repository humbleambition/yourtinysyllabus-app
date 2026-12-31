import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import '../models/transition_timer_models.dart';
import 'card_bridge.dart';
import 'karaoke_highlighter.dart';

const MethodChannel _kPlaybackAudioSessionChannel =
    MethodChannel('com.striatumos.yourtinysyllabus/studio_audio');

/// Determines whether drags starting on a card's play surface belong to the
/// card's interactive canvas (drawing, tracing, number-drag, crank, physics,
/// wipe) instead of the outer vertical feed `PageView`.
class InteractiveDragGuard {
  InteractiveDragGuard._();

  static const Set<String> interactiveMechanics = {
    'draw',
    'draw_it',
    'trace',
    'trace_it',
    'drag',
    'number_drag',
    'crank',
    'swipe',
    'physics',
    'slide',
    'paint',
    'sketch',
    'wipe',
    'rub',
    'tilt',
    'pull',
    'spin',
    'pour',
  };

  static const List<String> _interactiveFormatTokens = [
    'draw',
    'draw_it',
    'trace',
    'trace_it',
    'drag',
    'drag_match',
    'match_drag',
    'crank',
    'gear_train',
    'dress_steps',
    'maze',
    'physics',
    'balance',
    'slide',
    'paint',
    'sketch',
    'ramp',
    'pulley',
    'wipe',
    'peekaboo',
    'number_drag',
    'number-drag',
  ];

  static bool isInteractiveCard({
    String? mechanic,
    String? format,
    String? topic,
    List<String> interactiveGestures = const [],
  }) {
    if (interactiveGestures.isNotEmpty) {
      if (interactiveGestures.any(
        (g) => g.trim().isNotEmpty && g.trim().toLowerCase() != 'tap_only',
      )) {
        return true;
      }
    }
    final m = mechanic?.trim().toLowerCase() ?? '';
    if (m.isNotEmpty && interactiveMechanics.contains(m)) {
      return true;
    }
    final f = format?.trim().toLowerCase() ?? '';
    if (f.isNotEmpty) {
      for (final token in _interactiveFormatTokens) {
        if (f.contains(token)) return true;
      }
    }
    return false;
  }

  /// Locks feed scrolling when the card bridge requested it or when a pointer
  /// starts inside the interior canvas area of an interactive/drag card,
  /// leaving top/side edge rails and the bottom karaoke bar available to swipe.
  static bool shouldLockFeedScrollForPointer({
    required bool hasInteractiveDragSurface,
    required bool bridgeSwipeLocked,
    required Offset localPosition,
    required Size viewportSize,
  }) {
    if (bridgeSwipeLocked) return true;
    if (!hasInteractiveDragSurface) return false;
    if (viewportSize.width <= 0 || viewportSize.height <= 0) return true;
    final nx = localPosition.dx / viewportSize.width;
    final ny = localPosition.dy / viewportSize.height;
    return nx >= 0.03 && nx <= 0.97 && ny >= 0.08 && ny <= 0.84;
  }
}

/// Descriptor for a single playable item in the vertical swipe feed.
class FeedCardItem {
  const FeedCardItem({
    required this.cardId,
    required this.title,
    required this.languageCode,
    required this.url,
    this.topic = 'general',
    this.mechanic,
    this.format,
    this.interactiveGestures = const [],
    this.estimatedDurationSec = 60,
    this.showZhuyin = true,
    this.transitionRole,
    this.transitionCategory,
    this.transitionStepIndex = 1,
    this.isBuiltInTransitionFallback = false,
    this.isTransitionEndSentinel = false,
  });

  final String cardId;
  final String title;
  final String languageCode;
  final Uri url;
  final String topic;
  final String? mechanic;
  final String? format;
  final List<String> interactiveGestures;
  final int estimatedDurationSec;
  final bool showZhuyin;
  final TransitionCardRole? transitionRole;
  final TransitionCategory? transitionCategory;
  final int transitionStepIndex;
  final bool isBuiltInTransitionFallback;
  final bool isTransitionEndSentinel;

  bool get isTransitionCard =>
      transitionRole != null || isBuiltInTransitionFallback;

  bool get hasInteractiveDragSurface => InteractiveDragGuard.isInteractiveCard(
        mechanic: mechanic,
        format: format,
        topic: topic,
        interactiveGestures: interactiveGestures,
      );

  String get cacheKey => isBuiltInTransitionFallback
      ? 'builtin::${transitionCategory?.wireName}::${transitionRole?.wireName}::$transitionStepIndex::$languageCode'
      : isTransitionEndSentinel
          ? 'sentinel::${transitionCategory?.wireName}::$languageCode'
          : '${url.toString()}::$cardId::$languageCode';
}

typedef CardBridgeCallback = void Function(int pageIndex, CardBridgeMessage message);

/// Pre-warmed recycling pool of 3 WebViewControllers (previous, current, next)
/// mapped by `pageIndex % slotCount` for near-instant swipe transitions.
class WebViewCardPool {
  WebViewCardPool({
    required this.onBridgeMessage,
    this.slotCount = 3,
    this.allowedPort,
  }) : assert(slotCount >= 2 && slotCount <= 3) {
    _slots = List<_PooledSlot>.generate(slotCount, _createSlot);
  }

  final CardBridgeCallback onBridgeMessage;
  final int slotCount;
  final int? allowedPort;

  late final List<_PooledSlot> _slots;
  int _activeIndex = 0;

  /// Restricts WebView navigations strictly to the in-app loopback server
  /// (`127.0.0.1` / `localhost` on [allowedPort] if supplied) or `about:blank`.
  /// Blocks all external links, mailto/tel schemes, and ads in the kid view.
  static bool isAllowedCardNavigationUri(Uri? uri, {int? allowedPort}) {
    if (uri == null) return false;
    if (uri.scheme == 'about' && uri.path == 'blank') return true;
    if (uri.scheme != 'http') return false;
    if (uri.host != '127.0.0.1' && uri.host != 'localhost') return false;
    if (allowedPort != null && allowedPort > 0 && uri.port != allowedPort) {
      return false;
    }
    return true;
  }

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
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (NavigationRequest request) {
            final uri = Uri.tryParse(request.url);
            if (isAllowedCardNavigationUri(uri, allowedPort: allowedPort)) {
              return NavigationDecision.navigate;
            }
            return NavigationDecision.prevent;
          },
          onPageFinished: (_) {
            unawaited(_injectInteractionHook(controller, slot));
          },
        ),
      )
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

  /// Builds the injected JavaScript hook for interaction reporting, replay
  /// completion bridging, `.yts-langs` cleanup, Zhuyin sync, fail-safe gesture
  /// unlocking (`pointerup`, `pointercancel`, `lostpointercapture`, `touchend`,
  /// `blur`, `pagehide`, `visibilitychange`, and 4000ms fail-safe timer), and
  /// clean audio/active-state coordination.
  static String buildGestureAndAudioHookJs({
    required bool isCurrent,
    required bool isInteractiveCard,
    required bool showZhuyin,
  }) {
    return '''
      (function() {
        document.documentElement.dataset.ytsInteractiveCard = ${isInteractiveCard ? "'1'" : "'0'"};
        if (!window.__ytsInteractionHooked) {
          window.__ytsInteractionHooked = true;
          var lastSent = 0;
          window.addEventListener('pointerdown', function() {
            var now = Date.now();
            if (now - lastSent < 750) return;
            lastSent = now;
            if (window.YtsBridge && window.YtsBridge.postMessage) {
              window.YtsBridge.postMessage('{"type":"interaction"}');
            }
          }, { passive: true, capture: true });
        }
        if (window.YTS && typeof window.YTS.showReplay === 'function' && !window.__ytsReplayHooked) {
          window.__ytsReplayHooked = true;
          var origShowReplay = window.YTS.showReplay;
          window.YTS.showReplay = function(on, o) {
            var res = origShowReplay.apply(this, arguments);
            document.querySelectorAll('.yts-replay').forEach(function(el) {
              el.hidden = true;
              el.style.display = 'none';
              el.style.visibility = 'hidden';
            });
            if (on === true && window.YtsBridge && window.YtsBridge.postMessage) {
              var cid = (typeof window.YTS.cardId === 'function' && window.YTS.cardId()) || '';
              window.YtsBridge.postMessage(JSON.stringify({ type: 'complete', cardId: cid }));
            }
            return res;
          };
        }
        document.querySelectorAll('.yts-replay').forEach(function(el) {
          el.hidden = true;
          el.style.display = 'none';
          el.style.visibility = 'hidden';
        });
        if (!window.__ytsLangSwitcherRemoved) {
          window.__ytsLangSwitcherRemoved = true;
          document.querySelectorAll('.yts-langs').forEach(function(el) {
            el.hidden = true;
            el.style.display = 'none';
            if (el.parentNode) { el.parentNode.removeChild(el); }
          });
        }
        if (window.__ytsSyncZhuyin) {
          window.__ytsSyncZhuyin(${showZhuyin ? 'true' : 'false'});
        }
        if (!window.__ytsGestureLockHooked) {
          window.__ytsGestureLockHooked = true;
          var activeDragPointers = new Set();
          var isLocked = false;
          var failSafeTimer = null;
          var dragKinds = {
            drag: 1, draw: 1, draw_it: 1, trace: 1, trace_it: 1,
            swipe: 1, crank: 1, slide: 1, slider: 1, paint: 1,
            physics: 1, number_drag: 1, wipe: 1, rub: 1, sketch: 1,
            knob: 1, lever: 1, pull: 1, piece: 1, canvas: 1
          };
          function clearFailSafe() {
            if (failSafeTimer !== null) {
              clearTimeout(failSafeTimer);
              failSafeTimer = null;
            }
          }
          function armFailSafe() {
            clearFailSafe();
            failSafeTimer = setTimeout(forceUnlockAll, 4000);
          }
          function forceUnlockAll() {
            clearFailSafe();
            var hadLock = isLocked || activeDragPointers.size > 0;
            activeDragPointers.clear();
            isLocked = false;
            if (hadLock && window.YtsBridge && window.YtsBridge.postMessage) {
              window.YtsBridge.postMessage('{"type":"unlock_swipe"}');
            }
          }
          window.__ytsForceUnlock = forceUnlockAll;
          function isInteractiveTarget(target) {
            if (!target || typeof target.closest !== 'function') return false;
            if (target.closest('.yts-replay, .yts-karaoke, .yts-top')) return false;
            if (target.closest('[data-yts-interactive],[data-yts-drag],[data-yts-draw]')) return true;
            if (!target.closest('canvas,.yts-canvas')) return false;
            if (document.documentElement.dataset.ytsInteractiveCard === '1') return true;
            try {
              if (window.YTS && typeof window.YTS.targetsNow === 'function') {
                var list = window.YTS.targetsNow();
                if (Array.isArray(list)) {
                  for (var i = 0; i < list.length; i++) {
                    var k = String((list[i] && list[i].kind) || '').toLowerCase();
                    if (dragKinds[k]) return true;
                  }
                }
              }
            } catch (_) {}
            return false;
          }
          function releasePointer(e) {
            if (e && typeof e.pointerId === 'number') {
              activeDragPointers.delete(e.pointerId);
            }
            if (activeDragPointers.size === 0) {
              forceUnlockAll();
            }
          }
          window.addEventListener('pointerdown', function(e) {
            if (isInteractiveTarget(e.target)) {
              activeDragPointers.add(e.pointerId);
              isLocked = true;
              armFailSafe();
              if (activeDragPointers.size === 1 && window.YtsBridge && window.YtsBridge.postMessage) {
                window.YtsBridge.postMessage('{"type":"lock_swipe"}');
              }
            }
          }, { passive: true, capture: true });
          window.addEventListener('pointermove', function() {
            if (isLocked || activeDragPointers.size > 0) {
              armFailSafe();
            }
          }, { passive: true, capture: true });
          window.addEventListener('pointerup', releasePointer, { passive: true, capture: true });
          window.addEventListener('pointercancel', releasePointer, { passive: true, capture: true });
          window.addEventListener('lostpointercapture', releasePointer, { passive: true, capture: true });
          window.addEventListener('touchend', function(e) {
            if (!e.touches || e.touches.length === 0) forceUnlockAll();
          }, { passive: true, capture: true });
          window.addEventListener('touchcancel', function(e) {
            if (!e.touches || e.touches.length === 0) forceUnlockAll();
          }, { passive: true, capture: true });
          window.addEventListener('blur', forceUnlockAll);
          window.addEventListener('pagehide', forceUnlockAll);
          window.addEventListener('yts:pause', forceUnlockAll);
          document.addEventListener('visibilitychange', function() {
            if (document.hidden) forceUnlockAll();
          });
        }
        if (${isCurrent ? 'false' : 'true'}) {
          window.__ytsStartedInactive = true;
          if (window.__ytsForceUnlock) { window.__ytsForceUnlock(); }
          var origin = (location.origin && location.origin !== 'null') ? location.origin : '*';
          window.postMessage({ __ytsCmd: true, cmd: 'pause' }, origin);
          if (window.ytsOnInactive) { window.ytsOnInactive(); }
        } else {
          if (window.__ytsActivateCard) {
            window.__ytsActivateCard({ freshEntry: false });
          }
        }
      })();
    ''';
  }

  Future<void> _ensureNativePlaybackSession() async {
    try {
      await _kPlaybackAudioSessionChannel.invokeMethod<void>(
        'ensurePlaybackSession',
      );
    } on MissingPluginException {
      // Safe no-op on desktop/headless tests.
    } catch (_) {}
  }

  Future<void> _injectInteractionHook(
    WebViewController controller,
    _PooledSlot slot,
  ) async {
    final isCurrent = slot.boundPageIndex == _activeIndex;
    final hookJs = buildGestureAndAudioHookJs(
      isCurrent: isCurrent,
      isInteractiveCard: slot.isInteractiveCard,
      showZhuyin: slot.showZhuyin,
    );
    try {
      await controller.runJavaScript(hookJs);
    } catch (_) {}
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
      if (item.isBuiltInTransitionFallback || item.isTransitionEndSentinel) {
        continue;
      }
      final slot = _slots[pageIndex % slotCount];
      slot.isInteractiveCard = item.hasInteractiveDragSurface;
      slot.showZhuyin = item.showZhuyin;
      if (slot.loadedCacheKey != item.cacheKey || slot.boundPageIndex != pageIndex) {
        slot.boundPageIndex = pageIndex;
        slot.loadedCacheKey = item.cacheKey;
        slot.wasPrewarmedInactive = pageIndex != activeIndex;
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
    await _ensureNativePlaybackSession();
    for (final slot in _slots) {
      final isCurrent = slot.boundPageIndex == activeIndex;
      final String js;
      if (isCurrent) {
        final freshEntry = slot.wasPrewarmedInactive;
        slot.wasPrewarmedInactive = false;
        js = '''
          (function() {
            if (window.__ytsSyncZhuyin) {
              window.__ytsSyncZhuyin(${slot.showZhuyin ? 'true' : 'false'});
            }
            if (window.__ytsActivateCard) {
              window.__ytsActivateCard({ freshEntry: ${freshEntry ? 'true' : 'false'}, reenter: true });
            } else {
              if (window.ytsOnActive) { window.ytsOnActive(); }
              var origin = (location.origin && location.origin !== 'null') ? location.origin : '*';
              window.postMessage({ __ytsCmd: true, cmd: 'play' }, origin);
            }
          })();
        ''';
      } else {
        js = '''
          (function() {
            if (window.__ytsForceUnlock) { window.__ytsForceUnlock(); }
            if (window.ytsOnInactive) { window.ytsOnInactive(); }
            var origin = (location.origin && location.origin !== 'null') ? location.origin : '*';
            window.postMessage({ __ytsCmd: true, cmd: 'pause' }, origin);
          })();
        ''';
      }
      try {
        await slot.controller.runJavaScript(js);
      } catch (_) {
        // Ignore if page is still loading.
      }
    }
  }

  /// Re-activates the currently visible page (e.g., on wake from idle or resume
  /// from background / Parent Zone) after ensuring the native playback session.
  Future<void> resumeActivePage() async {
    await _ensureNativePlaybackSession();
    final slot = _slots[_activeIndex % slotCount];
    if (slot.boundPageIndex != _activeIndex) return;
    const js = '''
      (function() {
        if (window.__ytsResumeCard) {
          window.__ytsResumeCard();
        } else {
          if (window.__ytsResumeAllAudio) { window.__ytsResumeAllAudio(); }
          if (window.ytsOnActive) { window.ytsOnActive(); }
          var origin = (location.origin && location.origin !== 'null') ? location.origin : '*';
          window.postMessage({ __ytsCmd: true, cmd: 'play' }, origin);
        }
      })();
    ''';
    try {
      await slot.controller.runJavaScript(js);
    } catch (_) {}
  }

  /// Forwards real-time TTS karaoke progress to the active HTML5 card.
  Future<void> notifyKaraokeProgress(
    int pageIndex,
    KaraokeHighlightEvent event,
  ) async {
    if (pageIndex != _activeIndex) return;
    final slot = _slots[pageIndex % slotCount];
    if (slot.boundPageIndex != pageIndex) return;
    final encoded = jsonEncode(event.toJson());
    final js = '''
      (function() {
        var detail = $encoded;
        if (window.ytsOnKaraokeProgress) { window.ytsOnKaraokeProgress(detail); }
        window.dispatchEvent(new CustomEvent('yts:karaoke', { detail: detail }));
      })();
    ''';
    try {
      await slot.controller.runJavaScript(js);
    } catch (_) {}
  }

  /// Broadcasts idle state (`active`, `sleepy`, `asleep`) to pooled cards.
  Future<void> notifyIdleState(String state) async {
    final encodedState = jsonEncode(state);
    final js = '''
      (function() {
        var st = $encodedState;
        if (window.ytsOnIdle) { window.ytsOnIdle(st); }
        window.dispatchEvent(new CustomEvent('yts:idle', { detail: { state: st } }));
      })();
    ''';
    for (final slot in _slots) {
      try {
        await slot.controller.runJavaScript(js);
      } catch (_) {}
    }
    if (state == 'asleep') {
      await pauseAllAudio();
    }
  }

  /// Pauses or resumes audio, motion, and card interactions on the active
  /// slot only, using our GainNode mute guard (no raw `AudioContext.suspend`).
  Future<void> setActiveCardPaused(bool paused) async {
    if (!paused) {
      await _ensureNativePlaybackSession();
    }
    final slot = _slots[_activeIndex % slotCount];
    if (slot.boundPageIndex != _activeIndex) return;
    final flag = paused ? 'true' : 'false';
    final js = '''
      (function() {
        if (window.__ytsSetCardPaused) {
          window.__ytsSetCardPaused($flag);
        } else {
          window.dispatchEvent(new CustomEvent($paused ? 'yts:pause' : 'yts:resume'));
          if ($flag) {
            if (window.ytsOnInactive) { window.ytsOnInactive(); }
            document.querySelectorAll('audio, video').forEach(function(m) {
              try { m.pause(); } catch (_) {}
            });
          } else {
            if (window.ytsOnActive) { window.ytsOnActive(); }
          }
          var origin = (location.origin && location.origin !== 'null') ? location.origin : '*';
          window.postMessage({ __ytsCmd: true, cmd: ${paused ? "'pause'" : "'play'"} }, origin);
        }
      })();
    ''';
    try {
      await slot.controller.runJavaScript(js);
    } catch (_) {}
  }

  /// Force-clears any in-card JS pointer/drag swipe hold on the active slot.
  Future<void> forceUnlockActiveCard() async {
    final slot = _slots[_activeIndex % slotCount];
    if (slot.boundPageIndex != _activeIndex) return;
    const js = '''
      (function() {
        if (window.__ytsForceUnlock) { window.__ytsForceUnlock(); }
      })();
    ''';
    try {
      await slot.controller.runJavaScript(js);
    } catch (_) {}
  }

  /// Pauses all HTML5 audio / WebAudio across pooled cards when app backgrounds.
  Future<void> pauseAllAudio() async {
    const pauseJs = '''
      (function() {
        if (window.__ytsSetCardPaused) {
          window.__ytsSetCardPaused(true);
          return;
        }
        window.dispatchEvent(new CustomEvent('yts:pause'));
        if (window.ytsOnInactive) { window.ytsOnInactive(); }
        var origin = (location.origin && location.origin !== 'null') ? location.origin : '*';
        window.postMessage({ __ytsCmd: true, cmd: 'pause' }, origin);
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

  /// Stops all HTML5 audio/video timers across pooled slots and blanks every
  /// controller so no WebView background music lingers after route unmount.
  Future<void> dispose() async {
    await pauseAllAudio();
    final blankUri = Uri.parse('about:blank');
    for (final slot in _slots) {
      slot.boundPageIndex = null;
      slot.loadedCacheKey = null;
      try {
        await slot.controller.loadRequest(blankUri);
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
  bool wasPrewarmedInactive = false;
  bool isInteractiveCard = false;
  bool showZhuyin = true;
}
