import 'dart:async';

import '../models/app_settings.dart';

/// Optional Gentle "Goodnight" Session Timer supporting:
/// - Off
/// - 15 minutes
/// - 30 minutes
/// - 10 cards
class GoodnightTimerController {
  GoodnightTimerController({
    this.mode = GoodnightTimerMode.off,
    required this.onGoodnightTriggered,
  });

  GoodnightTimerMode mode;
  final void Function() onGoodnightTriggered;

  Timer? _clockTimer;
  int _cardsViewedInSession = 0;
  bool _triggered = false;

  int get cardsViewedInSession => _cardsViewedInSession;
  bool get isTriggered => _triggered;

  void configure(GoodnightTimerMode newMode) {
    mode = newMode;
    resetSession();
  }

  void resetSession() {
    _clockTimer?.cancel();
    _clockTimer = null;
    _cardsViewedInSession = 0;
    _triggered = false;

    if (mode == GoodnightTimerMode.minutes15) {
      _clockTimer = Timer(const Duration(minutes: 15), _trigger);
    } else if (mode == GoodnightTimerMode.minutes30) {
      _clockTimer = Timer(const Duration(minutes: 30), _trigger);
    }
  }

  void recordCardViewed() {
    if (_triggered) return;
    _cardsViewedInSession += 1;
    if (mode == GoodnightTimerMode.cards10 && _cardsViewedInSession >= 10) {
      _trigger();
    }
  }

  void _trigger() {
    if (_triggered) return;
    _triggered = true;
    _clockTimer?.cancel();
    _clockTimer = null;
    onGoodnightTriggered();
  }

  void dispose() {
    _clockTimer?.cancel();
    _clockTimer = null;
  }
}
