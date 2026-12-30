import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../models/transition_timer_models.dart';
import '../ui/gate/goodnight_screen.dart';
import 'card_bridge.dart';
import 'karaoke_highlighter.dart';
import 'voice_player.dart';
import 'webview_card_pool.dart';

/// Claims a pointer immediately for the WebView only when it starts inside an
/// interactive canvas/drag surface (or when the card requested a swipe lock).
class _ConditionalInteractiveGestureRecognizer extends EagerGestureRecognizer {
  _ConditionalInteractiveGestureRecognizer({
    required this.shouldClaimPointer,
  });

  final bool Function(PointerDownEvent event) shouldClaimPointer;

  @override
  bool isPointerAllowed(PointerDownEvent event) {
    return shouldClaimPointer(event) && super.isPointerAllowed(event);
  }
}

/// Vertical TikTok-style swipe feed backed by a 3-slot pre-warmed WebView pool.
/// Supports JS-to-Flutter `lock_swipe` / `unlock_swipe` gesture arbitration and
/// synchronous pointer-region locking so in-card canvas drags never accidentally
/// swipe the feed.
class CardFeedView extends StatefulWidget {
  const CardFeedView({
    super.key,
    required this.items,
    required this.voicePlayer,
    this.allowedServerPort,
    this.childName = '',
    this.swipeLockFailSafeDuration = const Duration(seconds: 5),
    this.onSwipeLockChanged,
    this.debugBridgeStream,
    this.onCardViewed,
    this.onCardCompleted,
    this.onCardEvent,
    this.onUserActivity,
    this.onNearEnd,
    this.onControllerReady,
  });

  final List<FeedCardItem> items;
  final VoicePlayer voicePlayer;
  final int? allowedServerPort;
  final String childName;
  final Duration swipeLockFailSafeDuration;
  final void Function(bool locked)? onSwipeLockChanged;
  final Stream<({int pageIndex, CardBridgeMessage message})>? debugBridgeStream;
  final void Function(FeedCardItem item, int index)? onCardViewed;
  final void Function(FeedCardItem item)? onCardCompleted;
  final void Function(FeedCardItem item, CardBridgeMessage message)? onCardEvent;
  final VoidCallback? onUserActivity;
  final VoidCallback? onNearEnd;
  final void Function(CardFeedController controller)? onControllerReady;

  @override
  State<CardFeedView> createState() => _CardFeedViewState();
}

class CardFeedController {
  CardFeedController._(this._state);
  final _CardFeedViewState _state;

  bool get isSwipeLocked => _state._effectiveSwipeLocked;
  void forceUnlockSwipe() => _state._forceUnlockSwipe();
  Future<void> pauseAllAudio() => _state._pauseAllAudio();
  Future<void> notifyIdleState(String state) => _state._notifyIdleState(state);
  Future<void> resumeActiveCard() => _state._resumeActiveCard();
  void jumpToStart() => _state._jumpToStart();
}

class _CardFeedViewState extends State<CardFeedView>
    with WidgetsBindingObserver {
  final GlobalKey _feedBoxKey = GlobalKey();
  late final PageController _pageController;
  WebViewCardPool? _pool;
  StreamSubscription<KaraokeHighlightEvent>? _karaokeSub;
  StreamSubscription<({int pageIndex, CardBridgeMessage message})>?
      _debugBridgeSub;
  final Set<int> _activePointers = <int>{};
  Timer? _swipeLockFailSafeTimer;
  Timer? _postPointerUnlockTimer;
  int _currentIndex = 0;
  bool _bridgeSwipeLocked = false;
  bool _pointerSwipeLocked = false;

  bool get _effectiveSwipeLocked => _bridgeSwipeLocked || _pointerSwipeLocked;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pageController = PageController();
    _initPoolIfAvailable();
    _karaokeSub = widget.voicePlayer.karaokeStream.listen((event) {
      if (!mounted) return;
      unawaited(_pool?.notifyKaraokeProgress(_currentIndex, event));
    });
    _debugBridgeSub = widget.debugBridgeStream?.listen((ev) {
      _handleBridgeMessage(ev.pageIndex, ev.message);
    });
    widget.onControllerReady?.call(CardFeedController._(this));
    if (widget.items.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || widget.items.isEmpty) return;
        widget.onCardViewed?.call(widget.items.first, 0);
      });
    }
  }

  void _initPoolIfAvailable() {
    if (WebViewPlatform.instance == null) return;
    _pool = WebViewCardPool(
      onBridgeMessage: _handleBridgeMessage,
      allowedPort: widget.allowedServerPort,
    );
    if (widget.items.isNotEmpty) {
      unawaited(_pool!.syncWindow(0, widget.items));
    }
  }

  @override
  void didUpdateWidget(covariant CardFeedView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.debugBridgeStream != widget.debugBridgeStream) {
      unawaited(_debugBridgeSub?.cancel());
      _debugBridgeSub = widget.debugBridgeStream?.listen((ev) {
        _handleBridgeMessage(ev.pageIndex, ev.message);
      });
    }
    if (oldWidget.items != widget.items && widget.items.isNotEmpty) {
      final oldItem =
          (_currentIndex >= 0 && _currentIndex < oldWidget.items.length)
              ? oldWidget.items[_currentIndex]
              : null;
      final safeIndex = _currentIndex.clamp(0, widget.items.length - 1);
      final newItem = widget.items[safeIndex];
      if (oldItem?.cacheKey != newItem.cacheKey) {
        _forceUnlockSwipe(notify: false);
      }
      if (safeIndex != _currentIndex && _pageController.hasClients) {
        _pageController.jumpToPage(safeIndex);
      }
      _currentIndex = safeIndex;
      unawaited(_pool?.syncWindow(safeIndex, widget.items));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      _forceUnlockSwipe();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelSwipeTimers();
    unawaited(_debugBridgeSub?.cancel());
    unawaited(_karaokeSub?.cancel());
    unawaited(widget.voicePlayer.stop());
    unawaited(_pool?.dispose());
    _pageController.dispose();
    super.dispose();
  }

  void _cancelSwipeTimers() {
    _swipeLockFailSafeTimer?.cancel();
    _swipeLockFailSafeTimer = null;
    _postPointerUnlockTimer?.cancel();
    _postPointerUnlockTimer = null;
  }

  void _armSwipeLockFailSafe() {
    _swipeLockFailSafeTimer?.cancel();
    _swipeLockFailSafeTimer = Timer(
      widget.swipeLockFailSafeDuration,
      () {
        if (!mounted) return;
        _forceUnlockSwipe();
      },
    );
  }

  void _setSwipeLocks({
    bool? bridge,
    bool? pointer,
    bool notify = true,
  }) {
    final prevEffective = _effectiveSwipeLocked;
    final nextBridge = bridge ?? _bridgeSwipeLocked;
    final nextPointer = pointer ?? _pointerSwipeLocked;
    if (nextBridge == _bridgeSwipeLocked && nextPointer == _pointerSwipeLocked) {
      return;
    }
    if (mounted) {
      setState(() {
        _bridgeSwipeLocked = nextBridge;
        _pointerSwipeLocked = nextPointer;
      });
    } else {
      _bridgeSwipeLocked = nextBridge;
      _pointerSwipeLocked = nextPointer;
    }
    final nextEffective = _effectiveSwipeLocked;
    if (nextEffective) {
      _armSwipeLockFailSafe();
    } else {
      _cancelSwipeTimers();
    }
    if (notify && prevEffective != nextEffective) {
      widget.onSwipeLockChanged?.call(nextEffective);
    }
  }

  void _forceUnlockSwipe({bool notify = true}) {
    _cancelSwipeTimers();
    _activePointers.clear();
    _setSwipeLocks(bridge: false, pointer: false, notify: notify);
  }

  Future<void> _pauseAllAudio() async {
    _forceUnlockSwipe();
    await widget.voicePlayer.stop();
    await _pool?.pauseAllAudio();
  }

  Future<void> _notifyIdleState(String state) async {
    if (state == 'asleep') {
      _forceUnlockSwipe();
      await widget.voicePlayer.stop();
    }
    await _pool?.notifyIdleState(state);
  }

  Future<void> _resumeActiveCard() async {
    await _pool?.resumeActivePage();
  }

  void _jumpToStart() {
    // The app may still hold this controller after the feed left the screen.
    if (!mounted) return;
    _forceUnlockSwipe();
    if (_pageController.hasClients) {
      _pageController.jumpToPage(0);
    }
    setState(() {
      _currentIndex = 0;
    });
    if (widget.items.isNotEmpty) {
      unawaited(_pool?.syncWindow(0, widget.items));
    }
  }

  bool _shouldClaimPointerAt(int pageIndex, Offset globalPosition) {
    if (pageIndex < 0 || pageIndex >= widget.items.length) return false;
    final item = widget.items[pageIndex];
    final box = _feedBoxKey.currentContext?.findRenderObject() as RenderBox?;
    final size = box?.size ?? Size.zero;
    final local = box != null ? box.globalToLocal(globalPosition) : Offset.zero;
    return InteractiveDragGuard.shouldLockFeedScrollForPointer(
      hasInteractiveDragSurface: item.hasInteractiveDragSurface,
      bridgeSwipeLocked: _bridgeSwipeLocked,
      localPosition: local,
      viewportSize: size,
    );
  }

  void _onFeedPointerDown(PointerDownEvent event) {
    _postPointerUnlockTimer?.cancel();
    _postPointerUnlockTimer = null;
    _activePointers.add(event.pointer);
    if (_shouldClaimPointerAt(_currentIndex, event.position)) {
      _setSwipeLocks(pointer: true);
    } else if (_pointerSwipeLocked) {
      _setSwipeLocks(pointer: false);
    }
  }

  void _onFeedPointerMove(PointerMoveEvent _) {
    if (_effectiveSwipeLocked) {
      _armSwipeLockFailSafe();
    }
  }

  void _onFeedPointerEnd(PointerEvent event) {
    _activePointers.remove(event.pointer);
    if (_activePointers.isNotEmpty) return;
    if (_pointerSwipeLocked) {
      _setSwipeLocks(pointer: false);
    }
    if (_bridgeSwipeLocked) {
      _postPointerUnlockTimer?.cancel();
      _postPointerUnlockTimer = Timer(
        const Duration(milliseconds: 350),
        () {
          if (!mounted || _activePointers.isNotEmpty) return;
          _forceUnlockSwipe();
        },
      );
    }
  }

  void _handleBridgeMessage(int pageIndex, CardBridgeMessage message) {
    if (!mounted) return;
    final item = (pageIndex >= 0 && pageIndex < widget.items.length)
        ? widget.items[pageIndex]
        : null;

    switch (message.type) {
      case CardBridgeEventType.lockSwipe:
        widget.onUserActivity?.call();
        if (pageIndex != _currentIndex) break;
        _postPointerUnlockTimer?.cancel();
        _postPointerUnlockTimer = null;
        _setSwipeLocks(bridge: true);
        break;
      case CardBridgeEventType.unlockSwipe:
        widget.onUserActivity?.call();
        _setSwipeLocks(bridge: false);
        break;
      case CardBridgeEventType.playVoice:
        if (pageIndex == _currentIndex &&
            (message.voiceId != null ||
                (message.text != null && message.text!.isNotEmpty))) {
          unawaited(
            widget.voicePlayer.playVoiceId(
              message.voiceId ?? '',
              fallbackText: message.text,
              languageCode: message.lang ?? item?.languageCode,
            ),
          );
        }
        break;
      case CardBridgeEventType.complete:
        widget.onUserActivity?.call();
        if (item != null) {
          widget.onCardCompleted?.call(item);
        }
        break;
      case CardBridgeEventType.wrongTry:
      case CardBridgeEventType.interaction:
        widget.onUserActivity?.call();
        break;
      case CardBridgeEventType.ready:
      case CardBridgeEventType.unknown:
        break;
    }

    if (item != null) {
      widget.onCardEvent?.call(item, message);
    }
  }

  void _onPageChanged(int index) {
    widget.onUserActivity?.call();
    if (index == _currentIndex) return;
    unawaited(widget.voicePlayer.stop());
    _forceUnlockSwipe();
    setState(() {
      _currentIndex = index;
    });
    if (index >= 0 && index < widget.items.length) {
      widget.onCardViewed?.call(widget.items[index], index);
      unawaited(_pool?.syncWindow(index, widget.items));
      if (index >= widget.items.length - 5) {
        widget.onNearEnd?.call();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) {
      return const ColoredBox(
        color: Color(0xFF111827),
        child: Center(
          child: Text(
            'No cards available',
            style: TextStyle(color: Colors.white70, fontSize: 18),
          ),
        ),
      );
    }

    return Listener(
      key: _feedBoxKey,
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onFeedPointerDown,
      onPointerMove: _onFeedPointerMove,
      onPointerUp: _onFeedPointerEnd,
      onPointerCancel: _onFeedPointerEnd,
      child: PageView.builder(
        controller: _pageController,
        scrollDirection: Axis.vertical,
        physics: _effectiveSwipeLocked
            ? const NeverScrollableScrollPhysics()
            : const PageScrollPhysics(),
        itemCount: widget.items.length,
        onPageChanged: _onPageChanged,
        itemBuilder: (context, index) {
          final item = widget.items[index];
          if (item.isBuiltInTransitionFallback) {
            return BuiltInTransitionCard(
              category:
                  item.transitionCategory ?? TransitionCategory.generalBreak,
              role: item.transitionRole ?? TransitionCardRole.windDown,
              stepIndex: item.transitionStepIndex,
              languageCode: item.languageCode,
              childName: widget.childName,
            );
          }
          final pool = _pool;
          if (pool == null) {
            // Headless test fallback when no WebView platform implementation is registered.
            return _HeadlessCardFallback(item: item);
          }
          final controller = pool.controllerForPage(index);
          return WebViewWidget(
            key: ValueKey('webview-slot-${index % pool.slotCount}-page-$index'),
            controller: controller,
            gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
              Factory<_ConditionalInteractiveGestureRecognizer>(
                () => _ConditionalInteractiveGestureRecognizer(
                  shouldClaimPointer: (event) =>
                      _shouldClaimPointerAt(index, event.position),
                ),
              ),
            },
          );
        },
      ),
    );
  }
}

class _HeadlessCardFallback extends StatelessWidget {
  const _HeadlessCardFallback({required this.item});

  final FeedCardItem item;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF1E1B4B),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            item.title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 24,
              fontWeight: FontWeight.bold,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            item.languageCode,
            style: const TextStyle(color: Colors.white70, fontSize: 16),
          ),
        ],
      ),
    );
  }
}
