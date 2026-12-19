import 'dart:async';

/// Two-stage gentle kid-feed idle state:
/// - [active]: normal interactive playback.
/// - [sleepy]: after [sleepyAfter] (~20s) without interaction, shows a subtle,
///   non-blocking sleepy moon cue (`🌙 zZz`).
/// - [asleep]: after [asleepAfter] (~60s) without interaction, pauses audio/media
///   and shows a calm tap-to-wake overlay (and allows wake lock to release).
enum KidIdleState {
  active,
  sleepy,
  asleep,
}

/// Manages idle transitions for the Kid Feed without any auto-advancing traps.
class KidIdleController {
  KidIdleController({
    this.sleepyAfter = const Duration(seconds: 20),
    this.asleepAfter = const Duration(seconds: 60),
    required this.onStateChanged,
  }) : assert(sleepyAfter < asleepAfter);

  final Duration sleepyAfter;
  final Duration asleepAfter;
  final void Function(KidIdleState state) onStateChanged;

  Timer? _sleepyTimer;
  Timer? _asleepTimer;
  KidIdleState _state = KidIdleState.active;
  bool _running = false;
  bool _disposed = false;

  KidIdleState get state => _state;
  bool get isRunning => _running;

  /// Begins monitoring idle durations from [KidIdleState.active].
  void start() {
    if (_disposed) return;
    _running = true;
    _setState(KidIdleState.active);
    _scheduleTimers();
  }

  /// Resets the idle countdown when the child taps, drags, or swipes.
  /// Once [KidIdleState.asleep], requires an explicit [wake] tap.
  void recordActivity() {
    if (_disposed || !_running) return;
    if (_state == KidIdleState.asleep) return;
    _setState(KidIdleState.active);
    _scheduleTimers();
  }

  /// Explicitly wakes the feed from [KidIdleState.asleep] back to [KidIdleState.active].
  void wake() {
    if (_disposed) return;
    _running = true;
    _setState(KidIdleState.active);
    _scheduleTimers();
  }

  /// Pauses idle monitoring (e.g., when entering Parent Zone or backgrounding).
  void pause() {
    _running = false;
    _cancelTimers();
    if (!_disposed) {
      _setState(KidIdleState.active);
    }
  }

  void _scheduleTimers() {
    _cancelTimers();
    _sleepyTimer = Timer(sleepyAfter, () {
      if (_disposed || !_running) return;
      _setState(KidIdleState.sleepy);
    });
    _asleepTimer = Timer(asleepAfter, () {
      if (_disposed || !_running) return;
      _setState(KidIdleState.asleep);
    });
  }

  void _setState(KidIdleState next) {
    if (_state == next) return;
    _state = next;
    onStateChanged(next);
  }

  void _cancelTimers() {
    _sleepyTimer?.cancel();
    _sleepyTimer = null;
    _asleepTimer?.cancel();
    _asleepTimer = null;
  }

  void dispose() {
    _disposed = true;
    _running = false;
    _cancelTimers();
  }
}
