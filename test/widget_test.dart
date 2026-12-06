import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/core/orientation_manager.dart';
import 'package:your_tiny_syllabus/core/wake_lock_controller.dart';
import 'package:your_tiny_syllabus/ui/shell/kid_viewport_shell.dart';

class _FakeWakeLockAdapter implements WakeLockAdapter {
  int enableCount = 0;
  int disableCount = 0;

  @override
  Future<void> enable() async => enableCount++;

  @override
  Future<void> disable() async => disableCount++;
}

void main() {
  group('OrientationManager', () {
    test('locks phones to portrait only', () {
      const phoneSize = Size(390, 844);
      expect(OrientationManager.isTabletSize(phoneSize), isFalse);
      expect(
        OrientationManager.preferredOrientationsForSize(phoneSize),
        equals(const [DeviceOrientation.portraitUp]),
      );
    });

    test('allows tablets in all orientations', () {
      const ipadLandscape = Size(1024, 768);
      expect(OrientationManager.isTabletSize(ipadLandscape), isTrue);
      expect(
        OrientationManager.preferredOrientationsForSize(ipadLandscape),
        containsAll(const [
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]),
      );
    });
  });

  group('SmartWakeLockController', () {
    test('acquires wake lock on active card and releases after idle timeout', () async {
      final adapter = _FakeWakeLockAdapter();
      final controller = SmartWakeLockController(
        adapter: adapter,
        idleTimeout: const Duration(milliseconds: 50),
      );

      await controller.markCardActive();
      expect(controller.isLocked, isTrue);
      expect(adapter.enableCount, 1);

      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(controller.isLocked, isFalse);
      expect(adapter.disableCount, 1);

      await controller.dispose();
    });

    test('releases immediately on background and re-acquires on resume', () async {
      final adapter = _FakeWakeLockAdapter();
      final controller = SmartWakeLockController(
        adapter: adapter,
        idleTimeout: const Duration(seconds: 60),
      );

      await controller.markCardActive();
      expect(controller.isLocked, isTrue);

      await controller.onAppBackgrounded();
      expect(controller.isLocked, isFalse);
      expect(adapter.disableCount, 1);

      await controller.onAppResumed();
      expect(controller.isLocked, isTrue);
      expect(adapter.enableCount, 2);

      await controller.dispose();
    });
  });

  testWidgets('KidViewportShell pillarboxes 9:16 card on landscape tablet', (tester) async {
    tester.view.physicalSize = const Size(1024, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: KidViewportShell(
            child: ColoredBox(
              key: Key('card-surface'),
              color: Colors.indigo,
            ),
          ),
        ),
      ),
    );

    final cardBox = tester.getSize(find.byKey(const Key('card-surface')));
    expect(cardBox.width / cardBox.height, closeTo(9 / 16, 0.02));
    expect(cardBox.width, lessThan(1024));
  });
}
