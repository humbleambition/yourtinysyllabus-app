/// Short-lived proof that a grown-up has just passed the Parent Gate.
///
/// Money actions (buy, restore, manage a subscription) refuse to run unless
/// the session is cleared. Clearance runs out by itself after [ttl], and the
/// app revokes it when the Parent Zone closes or the app leaves the screen,
/// so a child who picks the device up later meets the gate again.
class ParentGateSession {
  ParentGateSession({
    this.ttl = const Duration(minutes: 10),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Duration ttl;
  final DateTime Function() _clock;
  DateTime? _grantedAt;

  bool get isCleared {
    final at = _grantedAt;
    if (at == null) return false;
    final age = _clock().difference(at);
    return !age.isNegative && age < ttl;
  }

  /// Call only when the Parent Gate challenge was answered correctly.
  void grant() => _grantedAt = _clock();

  void revoke() => _grantedAt = null;
}
