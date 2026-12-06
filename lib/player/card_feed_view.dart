import 'dart:async';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'card_bridge.dart';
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
    this.onCardViewed,
    this.onCardCompleted,
    this.onCardEvent,
    this.onControllerReady,
  });

  final List<FeedCardItem> items;
  final VoicePlayer voicePlayer;
  final void Function(FeedCardItem item, int index)? onCardViewed;
  final void Function(FeedCardItem item)? onCardCompleted;
  final void Function(FeedCardItem item, CardBridgeMessage message)? onCardEvent;
  final void Function(CardFeedController controller)? onControllerReady;

  @override
  State<CardFeedView> createState() => _CardFeedViewState();
}

class CardFeedController {
  CardFeedController._(this._state);
  final _CardFeedViewState _state;

  Future<void> pauseAllAudio() => _state._pauseAllAudio();
  void jumpToStart() => _state._jumpToStart();
}

class _CardFeedViewState extends State<CardFeedView> {
  late final PageController _pageController;
  WebViewCardPool? _pool;
  int _currentIndex = 0;
  bool _swipeLocked = false;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    _initPoolIfAvailable();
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
    _pool = WebViewCardPool(onBridgeMessage: _handleBridgeMessage);
    if (widget.items.isNotEmpty) {
      unawaited(_pool!.syncWindow(0, widget.items));
    }
  }

  @override
  void didUpdateWidget(covariant CardFeedView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.items != widget.items && widget.items.isNotEmpty) {
      final safeIndex = _currentIndex.clamp(0, widget.items.length - 1);
      _currentIndex = safeIndex;
      unawaited(_pool?.syncWindow(safeIndex, widget.items));
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _pauseAllAudio() async {
    await widget.voicePlayer.stop();
    await _pool?.pauseAllAudio();
  }

  void _jumpToStart() {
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
        if (!_swipeLocked) {
          setState(() => _swipeLocked = true);
        }
        break;
      case CardBridgeEventType.unlockSwipe:
        if (_swipeLocked) {
          setState(() => _swipeLocked = false);
        }
        break;
      case CardBridgeEventType.playVoice:
        if (pageIndex == _currentIndex && message.voiceId != null) {
          unawaited(widget.voicePlayer.playVoiceId(message.voiceId!));
        }
        break;
      case CardBridgeEventType.complete:
        if (item != null) {
          widget.onCardCompleted?.call(item);
        }
        break;
      case CardBridgeEventType.ready:
      case CardBridgeEventType.wrongTry:
      case CardBridgeEventType.unknown:
        break;
    }

    if (item != null) {
      widget.onCardEvent?.call(item, message);
    }
  }

  void _onPageChanged(int index) {
    if (index == _currentIndex) return;
    unawaited(widget.voicePlayer.stop());
    setState(() {
      _currentIndex = index;
      _swipeLocked = false; // Always unlock swipe on page transition safety net
    });
    if (index >= 0 && index < widget.items.length) {
      widget.onCardViewed?.call(widget.items[index], index);
      unawaited(_pool?.syncWindow(index, widget.items));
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
