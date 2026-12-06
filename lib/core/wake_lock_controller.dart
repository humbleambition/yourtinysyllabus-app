import 'dart:async';

import 'package:wakelock_plus/wakelock_plus.dart';

/// Abstraction over platform wake-lock API for testability.
abstract class WakeLockAdapter {
  Future<void> enable();
  Future<void> disable();
}

class WakelockPlusAdapter implements WakeLockAdapter {
  const WakelockPlusAdapter();

  @override
  Future<void> enable() async {
    try {
      await WakelockPlus.enable();
    } catch (_) {
      // Ignore platform errors on unsupported targets/tests.
    }
  }

  @override
  Future<void> disable() async {
    try {
      await WakelockPlus.disable();
    } catch (_) {
      // Ignore platform errors on unsupported targets/tests.
    }
  }
}

/// Keeps the screen awake while a card is actively playing, and automatically
/// releases the wake lock after [idleTimeout] (default 75s) so a dropped phone
/// does not drain battery.
class SmartWakeLockController {
  SmartWakeLockController({
    WakeLockAdapter? adapter,
    this.idleTimeout = const Duration(seconds: 75),
  }) : _adapter = adapter ?? const WakelockPlusAdapter();

  final WakeLockAdapter _adapter;
  final Duration idleTimeout;

  Timer? _idleTimer;
  bool _isLocked = false;
  bool _isPlaybackActive = false;

  bool get isLocked => _isLocked;
  bool get isPlaybackActive => _isPlaybackActive;

  Future<void> markCardActive() async {
    _isPlaybackActive = true;
    await _acquireAndResetTimer();
  }

  Future<void> registerInteraction() async {
    if (!_isPlaybackActive) return;
    await _acquireAndResetTimer();
  }

  Future<void> pause() async {
    _isPlaybackActive = false;
    await _release();
  }

  Future<void> onAppBackgrounded() async {
    await _release();
  }

  Future<void> onAppResumed() async {
    if (_isPlaybackActive) {
      await _acquireAndResetTimer();
    }
  }

  Future<void> _acquireAndResetTimer() async {
    _idleTimer?.cancel();
    if (!_isLocked) {
      _isLocked = true;
      await _adapter.enable();
    }
    _idleTimer = Timer(idleTimeout, () {
      unawaited(_release());
    });
  }

  Future<void> _release() async {
    _idleTimer?.cancel();
    _idleTimer = null;
    if (_isLocked) {
      _isLocked = false;
      await _adapter.disable();
    }
  }

  Future<void> dispose() async {
    _isPlaybackActive = false;
    await _release();
  }
}
