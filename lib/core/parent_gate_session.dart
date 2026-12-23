/// Proof that the parent side of the app is open on this device.
///
/// The Parent Gate stands in one place: the way from the Kids Zone to the
/// Parent Zone (A-GATE-1). So "a grown-up is here" means the Parent Zone is
/// showing: it was reached through the gate, or a grown-up set this device to
/// open in it. The app grants clearance when the Parent Zone opens and takes
/// it back the moment the Kids Zone shows. It does not run out while the
/// Parent Zone stays open, so nothing in there asks the gate a second time.
///
/// Money actions (buy, restore, manage a subscription) refuse to run without
/// it (A-GATE-2), so the Kids Zone can never reach a store.
class ParentGateSession {
  bool _cleared = false;

  bool get isCleared => _cleared;

  /// Call only when the Parent Zone opens: the Parent Gate was answered
  /// correctly, or this device opens in the Parent Zone.
  void grant() => _cleared = true;

  /// Call when the Parent Zone closes or the Kids Zone opens.
  void revoke() => _cleared = false;
}
