import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../player/voice_player.dart';
import '../theme/storybook_theme.dart';
import 'parent_gate_math.dart';

/// Invisible top-corner 3-second long-press trigger for the Parent Gate.
/// No visible button or clickable affordance is rendered in the Kid Feed.
class ParentGateHoldCorner extends StatefulWidget {
  const ParentGateHoldCorner({
    super.key,
    required this.onHoldComplete,
    this.holdDuration = const Duration(seconds: 3),
  });

  final VoidCallback onHoldComplete;
  final Duration holdDuration;

  @override
  State<ParentGateHoldCorner> createState() => _ParentGateHoldCornerState();
}

class _ParentGateHoldCornerState extends State<ParentGateHoldCorner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _holding = false;
  int? _activePointerId;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.holdDuration,
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _holding = false;
          _activePointerId = null;
          _controller.reset();
          HapticFeedback.mediumImpact();
          widget.onHoldComplete();
        }
      });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _startHold(int pointerId) {
    _activePointerId = pointerId;
    setState(() => _holding = true);
    _controller.forward(from: 0);
  }

  void _cancelHold() {
    _activePointerId = null;
    if (!_holding) return;
    setState(() => _holding = false);
    _controller.stop();
    _controller.reset();
  }

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 0,
      right: 0,
      width: 72,
      height: 72,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) => _startHold(event.pointer),
        onPointerMove: (event) {
          if (event.pointer != _activePointerId) return;
          final p = event.localPosition;
          if (p.dx < -32 || p.dy > 104 || p.dx > 104 || p.dy < -32) {
            _cancelHold();
          }
        },
        onPointerUp: (event) {
          if (event.pointer == _activePointerId) _cancelHold();
        },
        onPointerCancel: (event) {
          if (event.pointer == _activePointerId) _cancelHold();
        },
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            // Stay completely invisible during brief/accidental child taps (< 0.5s)
            if (!_holding || _controller.value < 0.16) {
              return const SizedBox.expand();
            }
            return Center(
              child: Container(
                width: 48,
                height: 48,
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: const Color(0xB81F2421),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: StorybookColors.paperCream.withValues(alpha: 0.45),
                  ),
                ),
                child: CircularProgressIndicator(
                  key: const ValueKey('parent-gate-hold-ring'),
                  value: _controller.value,
                  strokeWidth: 4.5,
                  color: StorybookColors.paperCream,
                  backgroundColor: Colors.white24,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Full-screen Parent Gate dialog with:
/// - Big, obvious Back arrow so a child never gets stuck
/// - Spoken cue ("Ask a grown-up!")
/// - Randomized two-digit addition/multiplication prompt
class ParentGateScreen extends StatefulWidget {
  const ParentGateScreen({
    super.key,
    required this.voicePlayer,
    this.challenge,
  });

  final VoicePlayer voicePlayer;
  final ParentGateChallenge? challenge;

  static Future<bool> show(
    BuildContext context, {
    required VoicePlayer voicePlayer,
    ParentGateChallenge? challenge,
  }) async {
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ParentGateScreen(
          voicePlayer: voicePlayer,
          challenge: challenge,
        ),
      ),
    );
    return result ?? false;
  }

  @override
  State<ParentGateScreen> createState() => _ParentGateScreenState();
}

class _ParentGateScreenState extends State<ParentGateScreen> {
  late ParentGateChallenge _challenge;
  final TextEditingController _answerController = TextEditingController();
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _challenge = widget.challenge ?? ParentGateChallenge.generate();
    unawaited(widget.voicePlayer.playVoiceId('parent_gate_cue'));
  }

  @override
  void dispose() {
    _answerController.dispose();
    super.dispose();
  }

  void _submit() {
    if (_challenge.verify(_answerController.text)) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _errorText = 'Not quite — try this one instead.';
        _answerController.clear();
        // "Try this one instead" must be a different sum: a random draw can
        // land on the same one again (about 1 time in 90 for a times sum).
        final previous = _challenge;
        var next = ParentGateChallenge.generate();
        while (next.left == previous.left &&
            next.right == previous.right &&
            next.operation == previous.operation) {
          next = ParentGateChallenge.generate();
        }
        _challenge = next;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: StorybookColors.paperCream,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight:
                      (constraints.maxHeight - 48).clamp(0.0, double.infinity),
                ),
                child: IntrinsicHeight(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Big, obvious Back arrow so a child never gets stuck
                      Align(
                        alignment: Alignment.centerLeft,
                        child: FilledButton.tonalIcon(
                          onPressed: () => Navigator.of(context).pop(false),
                          icon: const Icon(Icons.arrow_back_rounded, size: 32),
                          label: const Text(
                            'Back to Play',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 14,
                            ),
                          ),
                        ),
                      ),
                      const Spacer(),
                      const SizedBox(height: 16),
                      const Icon(
                        Icons.lock_outline_rounded,
                        size: 56,
                        color: StorybookColors.accentCoralBtn,
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Ask a grown-up!',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          color: StorybookColors.inkPrimary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Solve this to enter the Parent Zone:',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 16, color: StorybookColors.inkSecondary),
                      ),
                      const SizedBox(height: 24),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          vertical: 20,
                          horizontal: 24,
                        ),
                        decoration: BoxDecoration(
                          color: StorybookColors.paperCard,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: StorybookColors.hairlineStrong,
                            width: 2,
                          ),
                        ),
                        child: Text(
                          _challenge.promptText,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 36,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 2,
                            color: StorybookColors.inkPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      TextField(
                        key: const ValueKey('parent-gate-answer-input'),
                        controller: _answerController,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.bold,
                        ),
                        decoration: InputDecoration(
                          hintText: 'Enter answer',
                          errorText: _errorText,
                          filled: true,
                          fillColor: Colors.white,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        onSubmitted: (_) => _submit(),
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        key: const ValueKey('parent-gate-submit-btn'),
                        onPressed: _submit,
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        child: const Text(
                          'Unlock Parent Zone',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const Spacer(flex: 2),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
