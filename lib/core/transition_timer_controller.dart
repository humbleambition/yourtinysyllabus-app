import 'dart:async';

import '../models/transition_timer_models.dart';
import 'transition_timer_engine.dart';

/// Stateful runtime wrapper around [TransitionTimerEngine].
///
/// Tracks wind-down card progress per occurrence key and runs a 1-second
/// foreground clock ticker only when at least one schedule or one-off timer is
/// enabled (zero pending timers when inactive).
class TransitionTimerController {
  TransitionTimerController({
    this._config = const TransitionTimerConfig(),
    DateTime Function()? clock,
    this._profileId,
    required this.onCutoffReached,
    this.onTick,
  }) : _clock = clock ?? DateTime.now;

  TransitionTimerConfig _config;
  final DateTime Function() _clock;
  String? _profileId;
  final void Function(TransitionTargetStatus status) onCutoffReached;
  final void Function(TransitionTargetStatus status)? onTick;

  Timer? _ticker;
  String? _activeOccurrenceKey;
  int _windDownShownCount = 0;
  bool _goodbyeShown = false;
  final Set<String> _usedTransitionCardIds = <String>{};
  bool _cutoffNotifiedForOccurrence = false;
  bool _disposed = false;

  TransitionTimerConfig get config => _config;
  int get windDownShownCount => _windDownShownCount;
  bool get goodbyeShown => _goodbyeShown;
  Set<String> get usedTransitionCardIds =>
      Set.unmodifiable(_usedTransitionCardIds);

  TransitionTargetStatus evaluate({DateTime? now}) {
    final status = TransitionTimerEngine.evaluate(
      _config,
      now: now ?? _clock(),
      profileId: _profileId,
    );
    if (status.occurrenceKey != _activeOccurrenceKey) {
      _activeOccurrenceKey = status.occurrenceKey;
      _windDownShownCount = 0;
      _goodbyeShown = false;
      _usedTransitionCardIds.clear();
      _cutoffNotifiedForOccurrence = false;
    }
    return status;
  }

  void configure(
    TransitionTimerConfig newConfig, {
    String? profileId,
    bool restartTicker = true,
  }) {
    final prevOcc = _activeOccurrenceKey;
    _config = newConfig;
    _profileId = profileId;
    final status = evaluate();
    if (status.occurrenceKey != prevOcc) {
      _cutoffNotifiedForOccurrence = false;
    }
    _syncTicker(restartTicker: restartTicker);
  }

  void recordTransitionCardShown(TransitionCardRole role, String cardId) {
    if (cardId.isNotEmpty) {
      _usedTransitionCardIds.add(cardId);
    }
    if (role == TransitionCardRole.windDown) {
      _windDownShownCount += 1;
    } else if (role == TransitionCardRole.goodbye) {
      _goodbyeShown = true;
    }
  }

  void resetWindDownProgress() {
    _windDownShownCount = 0;
    _goodbyeShown = false;
    _usedTransitionCardIds.clear();
    _cutoffNotifiedForOccurrence = false;
  }

  void checkNow() {
    if (_disposed) return;
    final status = evaluate();
    onTick?.call(status);
    if (status.isCutoff && !_cutoffNotifiedForOccurrence) {
      _cutoffNotifiedForOccurrence = true;
      onCutoffReached(status);
    }
  }

  void pause() {
    _ticker?.cancel();
    _ticker = null;
  }

  void resume() {
    _syncTicker(restartTicker: true);
    checkNow();
  }

  void _syncTicker({required bool restartTicker}) {
    _ticker?.cancel();
    _ticker = null;
    if (_disposed || !restartTicker || !_config.hasAnyActiveTimer) return;
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => checkNow());
  }

  void dispose() {
    _disposed = true;
    _ticker?.cancel();
    _ticker = null;
  }
}
