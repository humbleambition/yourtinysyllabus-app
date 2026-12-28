import 'dart:async';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../models/transition_timer_models.dart';
import '../ui/gate/goodnight_screen.dart';
import 'card_bridge.dart';
import 'karaoke_highlighter.dart';
import 'voice_player.dart';
import 'webview_card_pool.dart';

/// Vertical TikTok-style swipe feed backed by a 3-slot pre-warmed WebView pool.
/// Supports JS-to-Flutter `lock_swipe` / `unlock_swipe` gesture arbitration so
/// in-card canvas drags never accidentally swipe the feed.
class CardFeedView extends StatefulWidget {
  const CardFeedView({
    super.key,
    required this.items,
    required this.voicePlayer,
    this.allowedServerPort,
    this.childName = '',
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

  Future<void> pauseAllAudio() => _state._pauseAllAudio();
  Future<void> notifyIdleState(String state) => _state._notifyIdleState(state);
  Future<void> resumeActiveCard() => _state._resumeActiveCard();
  void jumpToStart() => _state._jumpToStart();
}

class _CardFeedViewState extends State<CardFeedView> {
  late final PageController _pageController;
  WebViewCardPool? _pool;
  StreamSubscription<KaraokeHighlightEvent>? _karaokeSub;
  int _currentIndex = 0;
  bool _swipeLocked = false;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    _initPoolIfAvailable();
    _karaokeSub = widget.voicePlayer.karaokeStream.listen((event) {
      if (!mounted) return;
      unawaited(_pool?.notifyKaraokeProgress(_currentIndex, event));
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
    if (oldWidget.items != widget.items && widget.items.isNotEmpty) {
      final oldItem =
          (_currentIndex >= 0 && _currentIndex < oldWidget.items.length)
              ? oldWidget.items[_currentIndex]
              : null;
      final safeIndex = _currentIndex.clamp(0, widget.items.length - 1);
      final newItem = widget.items[safeIndex];
      if (oldItem?.cacheKey != newItem.cacheKey) {
        _swipeLocked = false;
      }
      if (safeIndex != _currentIndex && _pageController.hasClients) {
        _pageController.jumpToPage(safeIndex);
      }
      _currentIndex = safeIndex;
      unawaited(_pool?.syncWindow(safeIndex, widget.items));
    }
  }

  @override
  void dispose() {
    unawaited(_karaokeSub?.cancel());
    unawaited(widget.voicePlayer.stop());
    unawaited(_pool?.dispose());
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _pauseAllAudio() async {
    await widget.voicePlayer.stop();
    await _pool?.pauseAllAudio();
  }

  Future<void> _notifyIdleState(String state) async {
    if (state == 'asleep') {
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
    if (_pageController.hasClients) {
      _pageController.jumpToPage(0);
    }
    setState(() {
      _currentIndex = 0;
      _swipeLocked = false;
    });
    if (widget.items.isNotEmpty) {
      unawaited(_pool?.syncWindow(0, widget.items));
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
        if (!_swipeLocked) {
          setState(() => _swipeLocked = true);
        }
        break;
      case CardBridgeEventType.unlockSwipe:
        widget.onUserActivity?.call();
        if (_swipeLocked) {
          setState(() => _swipeLocked = false);
        }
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
    setState(() {
      _currentIndex = index;
      _swipeLocked = false; // Always unlock swipe on page transition safety net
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

    return PageView.builder(
      controller: _pageController,
      scrollDirection: Axis.vertical,
      physics: _swipeLocked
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
        );
      },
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
