import 'package:flutter/material.dart';

/// Subtle, non-blocking dim veil & sleepy moon pill displayed after ~20s of
/// inactivity in the Kid Feed. Never intercepts child taps or swipes.
class SleepyHintVeil extends StatelessWidget {
  const SleepyHintVeil({super.key});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: true,
      child: ColoredBox(
        key: const ValueKey('sleepy-hint-veil'),
        color: Colors.black.withValues(alpha: 0.16),
        child: Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: const EdgeInsets.only(top: 14, left: 14),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF0F172A).withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.18),
                ),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('🌙', style: TextStyle(fontSize: 16)),
                  SizedBox(width: 6),
                  Text(
                    'zZz',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Calm tap-to-wake overlay displayed after ~60s of inactivity so a dropped
/// phone/tablet rests cleanly without draining battery or auto-advancing.
class TapToWakeOverlay extends StatelessWidget {
  const TapToWakeOverlay({
    super.key,
    required this.onWake,
    this.childName = '',
  });

  final VoidCallback onWake;
  final String childName;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const ValueKey('tap-to-wake-overlay'),
      behavior: HitTestBehavior.opaque,
      onTap: onWake,
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xE60F172A),
              Color(0xF01E1B4B),
            ],
          ),
        ),
        padding: const EdgeInsets.all(32),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('🌙', style: TextStyle(fontSize: 72)),
              const SizedBox(height: 16),
              Text(
                childName.trim().isNotEmpty
                    ? 'Taking a little rest, $childName'
                    : 'Taking a little rest',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Tap anywhere to wake up',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(0xFFCBD5E1),
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
