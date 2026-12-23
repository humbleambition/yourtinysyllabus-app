import 'package:flutter/widgets.dart';

import '../../core/parent_gate_session.dart';

/// Shows the Parent Gate and reports whether the grown-up passed it.
typedef ParentGatePrompt = Future<bool> Function(BuildContext context);

/// Stands in front of every money screen and action, and the start-zone
/// switch. It lets a caller through when the [session] is cleared, which it
/// is for as long as the Parent Zone is open, so nothing in the Parent Zone is
/// asked twice. Reached with no clearance (not from the Parent Zone), it
/// shows the Parent Gate first. A failed or dismissed gate grants nothing.
class ParentGateGuard {
  const ParentGateGuard({required this.session, required this.prompt});

  final ParentGateSession session;
  final ParentGatePrompt prompt;

  Future<bool> ensureCleared(BuildContext context) async {
    if (session.isCleared) return true;
    final passed = await prompt(context);
    if (!passed) return false;
    session.grant();
    return session.isCleared;
  }
}
