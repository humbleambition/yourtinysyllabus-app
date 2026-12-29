import 'package:flutter/material.dart';

import '../../models/app_settings.dart';
import '../../services/suggestion_service.dart';
import '../theme/storybook_theme.dart';

/// Parent Zone Suggest tab: strictly "Suggest a Topic or Game" (anonymous
/// parent feedback). About & Compliance lives under the Controls tab.
class SuggestAndAboutTab extends StatefulWidget {
  const SuggestAndAboutTab({
    super.key,
    required this.settings,
    required this.suggestionService,
  });

  final AppSettings settings;
  final SuggestionService suggestionService;

  @override
  State<SuggestAndAboutTab> createState() => _SuggestAndAboutTabState();
}

class _SuggestAndAboutTabState extends State<SuggestAndAboutTab> {
  final TextEditingController _ideaController = TextEditingController();
  String? _selectedAgeBand;
  bool _sending = false;
  String? _feedbackBanner;

  @override
  void dispose() {
    _ideaController.dispose();
    super.dispose();
  }

  Future<void> _sendSuggestion() async {
    final text = _ideaController.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _sending = true;
      _feedbackBanner = null;
    });
    final res = await widget.suggestionService.submit(
      ideaText: text,
      ageBand: _selectedAgeBand,
      webhookUrl: widget.settings.suggestionWebhookUrl,
    );
    if (!mounted) return;
    setState(() {
      _sending = false;
      _feedbackBanner = res.message;
      _ideaController.clear();
      _selectedAgeBand = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Suggest a Topic or Game',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        const Text(
          'Anonymous feedback: sends only your idea text and optional age band — zero child names, profiles, or device IDs.',
          style: TextStyle(fontSize: 13, color: StorybookColors.inkSecondary),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const ValueKey('suggest-idea-input'),
                  controller: _ideaController,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    hintText:
                        'e.g. Dinosaur counting game or Taiwan train sounds...',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: const ['2–3', '4–5', '6–8'].map((band) {
                    return ChoiceChip(
                      label: Text('Ages $band'),
                      selected: _selectedAgeBand == band,
                      onSelected: (selected) {
                        setState(
                          () => _selectedAgeBand = selected ? band : null,
                        );
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  key: const ValueKey('suggest-send-btn'),
                  onPressed: _sending ? null : _sendSuggestion,
                  icon: const Icon(Icons.send_rounded),
                  label: Text(_sending ? 'Sending...' : 'Send'),
                ),
                if (_feedbackBanner != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _feedbackBanner!,
                    style: const TextStyle(
                      color: StorybookColors.accentSage,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
