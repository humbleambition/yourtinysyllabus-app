import 'package:flutter/material.dart';

/// Calm, sleepy "Goodnight" screen shown when the gentle session timer finishes.
/// Never a harsh lock screen — invites a grown-up to continue via Parent Gate.
class GoodnightScreen extends StatelessWidget {
  const GoodnightScreen({
    super.key,
    required this.childName,
    required this.onGrownUpContinue,
  });

  final String childName;
  final VoidCallback onGrownUpContinue;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF0F172A),
            Color(0xFF1E1B4B),
            Color(0xFF312E81),
          ],
        ),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Spacer(),
              const Text('🌙', style: TextStyle(fontSize: 88)),
              const SizedBox(height: 20),
              Text(
                'Goodnight, $childName!',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'The cards are taking a cozy nap.\nGreat learning today!',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(0xFFCBD5E1),
                  fontSize: 18,
                  height: 1.5,
                ),
              ),
              const Spacer(),
              OutlinedButton.icon(
                onPressed: onGrownUpContinue,
                icon: const Icon(Icons.lock_open_rounded, color: Colors.white70),
                label: const Text(
                  'Tap a grown-up to continue',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.35)),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 16,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}
