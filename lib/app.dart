import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/orientation_manager.dart';
import 'core/wake_lock_controller.dart';
import 'ui/shell/kid_viewport_shell.dart';

class YourTinySyllabusApp extends StatefulWidget {
  const YourTinySyllabusApp({super.key, this.wakeLockController});

  final SmartWakeLockController? wakeLockController;

  @override
  State<YourTinySyllabusApp> createState() => _YourTinySyllabusAppState();
}

class _YourTinySyllabusAppState extends State<YourTinySyllabusApp>
    with WidgetsBindingObserver {
  late final SmartWakeLockController _wakeLock;
  bool _ownsWakeLock = false;
  Size? _lastAppliedOrientationSize;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.wakeLockController != null) {
      _wakeLock = widget.wakeLockController!;
    } else {
      _wakeLock = SmartWakeLockController();
      _ownsWakeLock = true;
    }
    unawaited(_wakeLock.markCardActive());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_ownsWakeLock) {
      unawaited(_wakeLock.dispose());
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      unawaited(_wakeLock.onAppBackgrounded());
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
                child: const _PlaceholderCardView(),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _PlaceholderCardView extends StatelessWidget {
  const _PlaceholderCardView();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF312E81), Color(0xFF1E1B4B)],
        ),
      ),
      child: const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.auto_stories_rounded, size: 72, color: Colors.white),
            SizedBox(height: 16),
            Text(
              'Your Tiny Syllabus',
              style: TextStyle(
                color: Colors.white,
                fontSize: 28,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
