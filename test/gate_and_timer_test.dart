import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/core/goodnight_timer.dart';
import 'package:your_tiny_syllabus/models/app_settings.dart';
import 'package:your_tiny_syllabus/ui/gate/parent_gate_math.dart';

void main() {
  group('ParentGateChallenge math validation', () {
    test('validates two-digit addition and multiplication accurately', () {
      const addChallenge = ParentGateChallenge(
        left: 27,
        right: 18,
        operation: ParentGateOp.add,
      );
      expect(addChallenge.promptText, '27 + 18 = ?');
      expect(addChallenge.answer, 45);
      expect(addChallenge.verify('45'), isTrue);
      expect(addChallenge.verify(' 45 '), isTrue);
      expect(addChallenge.verify('44'), isFalse);
      expect(addChallenge.verify('abc'), isFalse);
      expect(addChallenge.verify(''), isFalse);

      const mulChallenge = ParentGateChallenge(
        left: 14,
        right: 12,
        operation: ParentGateOp.multiply,
      );
      expect(mulChallenge.promptText, '14 × 12 = ?');
      expect(mulChallenge.answer, 168);
      expect(mulChallenge.verify('168'), isTrue);
      expect(mulChallenge.verify('160'), isFalse);
    });

    test('generator creates easy mental-math addition and times-table sums', () {
      final rng = Random(123);
      var sawAdd = false;
      var sawMultiply = false;
      for (var i = 0; i < 80; i++) {
        final challenge = ParentGateChallenge.generate(rng);
        if (challenge.operation == ParentGateOp.add) {
          sawAdd = true;
          expect(challenge.left, inInclusiveRange(11, 47));
          expect(challenge.right, inInclusiveRange(11, 48));
          expect((challenge.left % 10) + (challenge.right % 10),
              lessThanOrEqualTo(9));
          expect(challenge.answer, lessThanOrEqualTo(99));
        } else {
          sawMultiply = true;
          expect(challenge.left, inInclusiveRange(3, 9));
          expect(challenge.right, inInclusiveRange(4, 9));
          expect(challenge.answer, lessThanOrEqualTo(81));
        }
        expect(challenge.verify('${challenge.answer}'), isTrue);
      }
      expect(sawAdd, isTrue);
      expect(sawMultiply, isTrue);
    });
  });

  group('GoodnightTimerController', () {
    test('triggers after 10 cards in cards10 mode and resets cleanly', () {
      var triggers = 0;
      final controller = GoodnightTimerController(
        mode: GoodnightTimerMode.cards10,
        onGoodnightTriggered: () => triggers++,
      );
      addTearDown(controller.dispose);

      for (var i = 0; i < 9; i++) {
        controller.recordCardViewed();
      }
      expect(controller.isTriggered, isFalse);
      expect(triggers, 0);

      controller.recordCardViewed();
      expect(controller.isTriggered, isTrue);
      expect(triggers, 1);

      controller.resetSession();
      expect(controller.isTriggered, isFalse);
      expect(controller.cardsViewedInSession, 0);
    });
  });
}
