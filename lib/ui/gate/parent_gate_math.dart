import 'dart:math';

enum ParentGateOp { add, multiply }

/// Randomized two-digit addition or multiplication challenge for the Parent Gate.
class ParentGateChallenge {
  const ParentGateChallenge({
    required this.left,
    required this.right,
    required this.operation,
  });

  final int left;
  final int right;
  final ParentGateOp operation;

  int get answer => operation == ParentGateOp.add ? left + right : left * right;

  String get promptText {
    final symbol = operation == ParentGateOp.add ? '+' : '×';
    return '$left $symbol $right = ?';
  }

  bool verify(String input) {
    final parsed = int.tryParse(input.trim());
    return parsed != null && parsed == answer;
  }

  static ParentGateChallenge generate([Random? random]) {
    final rng = random ?? Random();
    final isMultiply = rng.nextBool();
    if (isMultiply) {
      // Two-digit multiplication (11..19 × 11..15) — adult-solvable, child-proof.
      final a = 11 + rng.nextInt(9);
      final b = 11 + rng.nextInt(5);
      return ParentGateChallenge(
        left: a,
        right: b,
        operation: ParentGateOp.multiply,
      );
    } else {
      // Two-digit addition (15..49 + 14..48)
      final a = 15 + rng.nextInt(35);
      final b = 14 + rng.nextInt(35);
      return ParentGateChallenge(
        left: a,
        right: b,
        operation: ParentGateOp.add,
      );
    }
  }
}
