import 'package:flutter/material.dart';

/// Optional kid-friendly Topic Picker shown on startup when parents select
/// `StartOnMode.topicPicker` behind the Parent Gate.
class TopicPickerView extends StatelessWidget {
  const TopicPickerView({
    super.key,
    required this.enabledTopics,
    required this.onTopicSelected,
    required this.onPlayAll,
  });

  final Set<String> enabledTopics;
  final void Function(String topic) onTopicSelected;
  final VoidCallback onPlayAll;

  static const Map<String, ({String title, String emoji, Color color})> _meta = {
    'colors': (title: 'Colors', emoji: '🎨', color: Color(0xFFF59E0B)),
    'animals': (title: 'Animals', emoji: '🐱', color: Color(0xFFEC4899)),
    'numbers': (title: 'Numbers', emoji: '🔢', color: Color(0xFF3B82F6)),
    'motor_skills': (title: 'Drag & Play', emoji: '⭐', color: Color(0xFF8B5CF6)),
    'nature': (title: 'Nature', emoji: '🌿', color: Color(0xFF10B981)),
    'music': (title: 'Music', emoji: '🎵', color: Color(0xFFEF4444)),
    'safety': (title: 'Safety', emoji: '🛡️', color: Color(0xFF0EA5E9)),
  };

  static ({String title, String emoji, Color color}) _metaFor(String key) {
    final preset = _meta[key];
    if (preset != null) return preset;
    final formatted = key
        .split(RegExp(r'[_\s-]+'))
        .where((w) => w.isNotEmpty)
        .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
    return (
      title: formatted.isEmpty ? key : formatted,
      emoji: '📚',
      color: const Color(0xFF6366F1),
    );
  }

  @override
  Widget build(BuildContext context) {
    final extraTopics = enabledTopics
        .where((t) => t.trim().isNotEmpty && !_meta.containsKey(t))
        .toList()
      ..sort();
    final topics = [
      ..._meta.keys.where(enabledTopics.contains),
      ...extraTopics,
    ];
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF1E1B4B), Color(0xFF0F172A)],
        ),
      ),
      padding: const EdgeInsets.fromLTRB(20, 40, 20, 24),
      child: Column(
        children: [
          const Text(
            'What shall we play?',
            style: TextStyle(
              color: Colors.white,
              fontSize: 28,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 20),
          Expanded(
            child: GridView.count(
              crossAxisCount: 2,
              mainAxisSpacing: 14,
              crossAxisSpacing: 14,
              children: [
                for (final key in topics)
                  Builder(
                    builder: (context) {
                      final info = _metaFor(key);
                      return InkWell(
                        borderRadius: BorderRadius.circular(24),
                        onTap: () => onTopicSelected(key),
                        child: Container(
                          decoration: BoxDecoration(
                            color: info.color,
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                info.emoji,
                                style: const TextStyle(fontSize: 48),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                info.title,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: onPlayAll,
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF1E1B4B),
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
              child: const Text(
                'Surprise Mix!',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
