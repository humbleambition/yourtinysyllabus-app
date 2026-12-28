import 'package:flutter/material.dart';

import '../../core/transition_copy.dart';
import '../../models/transition_timer_models.dart';

/// Calm transition end screen shown when a recurring schedule, one-off
/// hand-back timer, or Quiet-until-morning window reaches cutoff.
/// Never a harsh error screen — invites a grown-up to continue via Parent Gate.
class GoodnightScreen extends StatelessWidget {
  const GoodnightScreen({
    super.key,
    required this.childName,
    required this.onGrownUpContinue,
    this.category = TransitionCategory.bedtime,
    this.languageCode = 'en',
    this.quietUntilTime,
  });

  final String childName;
  final VoidCallback onGrownUpContinue;
  final TransitionCategory category;
  final String languageCode;
  final DailyClockTime? quietUntilTime;

  @override
  Widget build(BuildContext context) {
    final copy = TransitionCopySet.forCategory(
      category,
      languageCode: languageCode,
      childName: childName,
      quietUntilTime: quietUntilTime,
    );
    final colors = _gradientForCategory(category);

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: colors,
        ),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Spacer(),
              Text(copy.emoji, style: const TextStyle(fontSize: 88)),
              const SizedBox(height: 20),
              Text(
                copy.endHeadline,
                key: const ValueKey('transition-end-headline'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                copy.endSubtitle,
                key: const ValueKey('transition-end-subtitle'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Color(0xFFCBD5E1),
                  fontSize: 18,
                  height: 1.5,
                ),
              ),
              if (copy.quietUntilNote != null) ...[
                const SizedBox(height: 16),
                Container(
                  key: const ValueKey('transition-quiet-until-badge'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Text(
                    copy.quietUntilNote!,
                    style: const TextStyle(
                      color: Color(0xFFE2E8F0),
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              const Spacer(),
              OutlinedButton.icon(
                key: const ValueKey('transition-end-grownup-btn'),
                onPressed: onGrownUpContinue,
                icon:
                    const Icon(Icons.lock_open_rounded, color: Colors.white70),
                label: Text(
                  copy.grownUpButtonLabel,
                  style: const TextStyle(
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

/// Calm built-in wind-down or goodbye card shown natively in the feed when no
/// `-v2` HTML5 transition card is installed for the active `(category, role)`.
class BuiltInTransitionCard extends StatelessWidget {
  const BuiltInTransitionCard({
    super.key,
    required this.category,
    required this.role,
    this.stepIndex = 1,
    this.languageCode = 'en',
    this.childName = '',
  });

  final TransitionCategory category;
  final TransitionCardRole role;
  final int stepIndex;
  final String languageCode;
  final String childName;

  @override
  Widget build(BuildContext context) {
    final copy = TransitionCopySet.forCategory(
      category,
      languageCode: languageCode,
      childName: childName,
    );
    final isGoodbye = role == TransitionCardRole.goodbye;
    final title =
        isGoodbye ? copy.goodbyeTitle : copy.windDownTitleForStep(stepIndex);
    final body = isGoodbye ? copy.goodbyeBody : copy.windDownBody;
    final colors = _gradientForCategory(category);

    return Container(
      key: ValueKey('builtin-transition-${role.wireName}-$stepIndex'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: colors,
        ),
      ),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            copy.emoji,
            style: TextStyle(fontSize: isGoodbye ? 84 : 72),
          ),
          const SizedBox(height: 20),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 30,
              fontWeight: FontWeight.w800,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            body,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Color(0xFFE2E8F0),
              fontSize: 18,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}

List<Color> _gradientForCategory(TransitionCategory category) =>
    switch (category) {
      TransitionCategory.bedtime => const [
          Color(0xFF0F172A),
          Color(0xFF1E1B4B),
          Color(0xFF312E81),
        ],
      TransitionCategory.mealtime => const [
          Color(0xFF1C1917),
          Color(0xFF431407),
          Color(0xFF7C2D12),
        ],
      TransitionCategory.timeToGo => const [
          Color(0xFF0C4A6E),
          Color(0xFF075985),
          Color(0xFF1E3A8A),
        ],
      TransitionCategory.homework => const [
          Color(0xFF14532D),
          Color(0xFF166534),
          Color(0xFF0F766E),
        ],
      TransitionCategory.generalBreak => const [
          Color(0xFF1E293B),
          Color(0xFF334155),
          Color(0xFF3730A3),
        ],
    };
