import 'package:flutter/material.dart';

import '../../core/child_name_formatter.dart';
import '../../models/kid_profile.dart';
import '../../services/library_packs/card_recalls.dart';
import '../theme/storybook_theme.dart';

/// A strip at the top of the Parent Zone while there is a recall note no
/// grown-up has opened yet. Parent side only; the kid feed never mentions a
/// recall, the card is simply gone.
class RecallNoticeBanner extends StatelessWidget {
  const RecallNoticeBanner({
    super.key,
    required this.unseenCount,
    required this.onOpen,
  });

  final int unseenCount;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final text = unseenCount == 1
        ? '1 card was recalled and is hidden from the feed.'
        : '$unseenCount cards were recalled and are hidden from the feed.';
    return Material(
      key: const ValueKey('recall-notice-banner'),
      color: StorybookColors.paperButterTint,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
        child: Row(
          children: [
            const Icon(Icons.report_gmailerrorred_rounded,
                color: StorybookColors.accentButterInk),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: const TextStyle(
                  color: StorybookColors.accentButterInk,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            TextButton(
              key: const ValueKey('recall-notice-open-btn'),
              onPressed: onOpen,
              child: const Text('See why'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Lists every recalled card that was on this device, with its short note,
/// and marks the notes as seen. The notes are plain text: nothing in them can
/// be tapped.
Future<void> showRecalledCardsDialog(
  BuildContext context,
  CardRecallLedger ledger, {
  List<KidProfile> profiles = const <KidProfile>[],
}) async {
  await showDialog<void>(
    context: context,
    builder: (_) => _RecalledCardsDialog(
      ledger: ledger,
      profiles: profiles,
    ),
  );
  await ledger.markNotesSeen();
}

class _RecalledCardsDialog extends StatefulWidget {
  const _RecalledCardsDialog({
    required this.ledger,
    required this.profiles,
  });

  final CardRecallLedger ledger;
  final List<KidProfile> profiles;

  @override
  State<_RecalledCardsDialog> createState() => _RecalledCardsDialogState();
}

class _RecalledCardsDialogState extends State<_RecalledCardsDialog> {
  static String _day(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _removeCopy(String cardId) async {
    await widget.ledger.removeSavedCopy(cardId);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final notes = widget.ledger.notes;
    return AlertDialog(
      key: const ValueKey('recalled-cards-dialog'),
      title: const Text('Recalled cards'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'We pull a card back only for a serious safety, legal or '
                'children\'s privacy reason. A recalled card is hidden from '
                '${ChildNameFormatter.joinAnd(widget.profiles)} and is not downloaded again.',
                style: const TextStyle(fontSize: 13, color: StorybookColors.inkSecondary),
              ),
              const SizedBox(height: 12),
              if (notes.isEmpty)
                const Text('No card on this device has been recalled.'),
              for (final note in notes) ...[
                Text(
                  note.title,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 2),
                Text(
                  '${note.reasonLabel} · ${_day(note.hiddenAt)}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFB45309),
                  ),
                ),
                const SizedBox(height: 4),
                Text(note.message),
                if (note.hasSavedCopy) ...[
                  const SizedBox(height: 4),
                  const Text(
                    'Its saved copy is set aside on this device and cannot '
                    'play.',
                    style: TextStyle(fontSize: 12, color: StorybookColors.inkSecondary),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: ValueKey('recall-remove-copy-${note.cardId}'),
                      onPressed: () => _removeCopy(note.cardId),
                      icon: const Icon(Icons.delete_outline_rounded, size: 18),
                      label: const Text('Remove saved copy'),
                    ),
                  ),
                ],
                const Divider(height: 20),
              ],
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          key: const ValueKey('recalled-cards-ok-btn'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('OK'),
        ),
      ],
    );
  }
}
