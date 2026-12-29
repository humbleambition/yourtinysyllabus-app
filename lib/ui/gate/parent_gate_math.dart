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
      // Single-digit times tables (3..9 × 4..9): easy mental math for adults.
      final a = 3 + rng.nextInt(7);
      final b = 4 + rng.nextInt(6);
      return ParentGateChallenge(
        left: a,
        right: b,
        operation: ParentGateOp.multiply,
      );
    } else {
      // No-carry two-digit addition (11..47 + 11..48, ones sum <= 9, total <= 99).
      final tensA = 1 + rng.nextInt(4);
      final onesA = 1 + rng.nextInt(7);
      final tensB = 1 + rng.nextInt(4);
      final onesB = 1 + rng.nextInt(9 - onesA);
      return ParentGateChallenge(
        left: tensA * 10 + onesA,
        right: tensB * 10 + onesB,
        operation: ParentGateOp.add,
      );
    }
  }
}
