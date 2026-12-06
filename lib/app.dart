import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/orientation_manager.dart';
import 'core/wake_lock_controller.dart';
import 'player/card_feed_view.dart';
import 'player/local_card_server.dart';
import 'player/voice_player.dart';
import 'player/webview_card_pool.dart';
import 'ui/shell/kid_viewport_shell.dart';

class YourTinySyllabusApp extends StatefulWidget {
  const YourTinySyllabusApp({
    super.key,
    this.wakeLockController,
    this.cardServer,
  });

  final SmartWakeLockController? wakeLockController;
  final LocalCardServer? cardServer;

  @override
  State<YourTinySyllabusApp> createState() => _YourTinySyllabusAppState();
}

class _YourTinySyllabusAppState extends State<YourTinySyllabusApp>
    with WidgetsBindingObserver {
  late final SmartWakeLockController _wakeLock;
  late final LocalCardServer _cardServer;
  late final VoicePlayer _voicePlayer;

  bool _ownsWakeLock = false;
  bool _ownsServer = false;
  bool _serverReady = false;
  Size? _lastAppliedOrientationSize;
  CardFeedController? _feedController;
  List<FeedCardItem> _feedItems = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _voicePlayer = VoicePlayer();

    if (widget.wakeLockController != null) {
      _wakeLock = widget.wakeLockController!;
    } else {
      _wakeLock = SmartWakeLockController();
      _ownsWakeLock = true;
    }

    if (widget.cardServer != null) {
      _cardServer = widget.cardServer!;
    } else {
      _cardServer = LocalCardServer();
      _ownsServer = true;
    }

    unawaited(_bootServer());
    unawaited(_wakeLock.markCardActive());
  }

  Future<void> _bootServer() async {
    await _cardServer.start();
    if (!mounted) return;
    setState(() {
      _serverReady = true;
      _feedItems = _buildSampleFeed();
    });
  }

  List<FeedCardItem> _buildSampleFeed() {
    return [
      FeedCardItem(
        cardId: 'card_en_colors',
        title: 'Find the Blue Circle',
        languageCode: 'en',
        topic: 'colors',
        url: _cardServer.urlForBundledCard('card_en_colors'),
      ),
      FeedCardItem(
        cardId: 'card_zhtw_animals',
        title: '哪一隻是貓咪？',
        languageCode: 'zh-TW',
        topic: 'animals',
        url: _cardServer.urlForBundledCard(
          'card_zhtw_animals',
          queryParams: const {'zhuyin': '1'},
        ),
      ),
      FeedCardItem(
        cardId: 'card_es_numbers',
        title: '¿Cuántas manzanas hay?',
        languageCode: 'es',
        topic: 'numbers',
        url: _cardServer.urlForBundledCard('card_es_numbers'),
      ),
      FeedCardItem(
        cardId: 'card_drag_star',
        title: 'Drag the Star to the Moon',
        languageCode: 'en',
        topic: 'motor_skills',
        url: _cardServer.urlForBundledCard('card_drag_star'),
      ),
    ];
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_voicePlayer.stop());
    if (_ownsWakeLock) {
      unawaited(_wakeLock.dispose());
    }
    if (_ownsServer) {
      unawaited(_cardServer.stop());
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      unawaited(_wakeLock.onAppBackgrounded());
      unawaited(_feedController?.pauseAllAudio() ?? _voicePlayer.stop());
    } else if (state == AppLifecycleState.resumed) {
      unawaited(_wakeLock.onAppResumed());
    }
  }

  void _syncOrientation(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    if (size.isEmpty) return;
    if (_lastAppliedOrientationSize != size) {
      _lastAppliedOrientationSize = size;
      unawaited(OrientationManager.applyForSize(size));
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Your Tiny Syllabus',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF4F46E5),
          brightness: Brightness.light,
        ),
        useMaterial3: true,
      ),
      home: Builder(
        builder: (context) {
          _syncOrientation(context);
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle.light,
            child: Scaffold(
              backgroundColor: const Color(0xFF0B0D12),
              body: KidViewportShell(
                onUserInteraction: () => unawaited(_wakeLock.registerInteraction()),
                child: _serverReady
                    ? CardFeedView(
                        items: _feedItems,
                        voicePlayer: _voicePlayer,
                        onControllerReady: (c) => _feedController = c,
                      )
                    : const Center(
                        child: CircularProgressIndicator(color: Colors.white),
                      ),
              ),
            ),
          );
        },
      ),
    );
  }
}
