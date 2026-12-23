import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../models/learning_card.dart';
import '../../storage/offline_storage_manager.dart';

/// Why a card was recalled. The recall list is only for these three; a card
/// that is simply retired loses `library` instead and keeps playing from the
/// offline bank (A-REVOKE-1).
enum RecallReason {
  safety('Safety recall'),
  legal('Legal recall'),
  coppa('Children\'s privacy recall (COPPA)');

  const RecallReason(this.parentLabel);

  /// Shown to a grown-up in the Parent Zone, never in the kid feed.
  final String parentLabel;

  static RecallReason? parse(Object? raw) {
    final name = raw?.toString().trim().toLowerCase();
    for (final reason in values) {
      if (reason.name == name) return reason;
    }
    return null;
  }
}

/// One entry of the `recalls` list in the top-level pack `index.json`.
class CardRecall {
  const CardRecall({
    required this.cardId,
    this.reason,
    this.note = '',
    this.recalledAt,
    this.lifted = false,
  });

  /// The longest parent note kept; the rest is cut off.
  static const maxNoteLength = 240;

  static final RegExp _safeId = RegExp(r'^[A-Za-z0-9_-]+$');

  /// A card id names a folder, so only plain ids are ever acted on.
  static bool isSafeCardId(String id) => _safeId.hasMatch(id);

  final String cardId;

  /// Null when the entry gave no reason or one outside [RecallReason]. The
  /// card is still hidden (hiding is the safe side); the pack check refuses to
  /// publish such an entry.
  final RecallReason? reason;
  final String note;
  final DateTime? recalledAt;

  /// The recall was taken back: the card may be shown and downloaded again.
  final bool lifted;

  /// Plain text on one line, cut to [maxNoteLength].
  static String cleanNote(Object? raw) {
    final text = (raw ?? '').toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    return text.length <= maxNoteLength
        ? text
        : '${text.substring(0, maxNoteLength - 1)}…';
  }

  /// Reads the list leniently: an entry that cannot be understood is skipped
  /// and changes nothing on the device, because a recall already applied stays
  /// until an entry lifts it by name. Never throws.
  static List<CardRecall> parseList(Object? raw) {
    if (raw is! List) return const [];
    final byId = <String, CardRecall>{};
    for (final entry in raw) {
      if (entry is! Map) continue;
      final id = (entry['card_id'] ?? entry['id'] ?? '').toString().trim();
      if (!isSafeCardId(id)) continue;
      final recall = CardRecall(
        cardId: id,
        reason: RecallReason.parse(entry['reason']),
        note: cleanNote(entry['note']),
        recalledAt: DateTime.tryParse((entry['recalled_at'] ?? '').toString()),
        lifted: entry['lifted'] == true,
      );
      // Listed twice: the recall wins over the lift.
      final earlier = byId[id];
      if (earlier == null || earlier.lifted) byId[id] = recall;
    }
    return byId.values.toList();
  }
}

/// What a grown-up is told about one recalled card that was on this device.
class RecalledCardNote {
  const RecalledCardNote({
    required this.cardId,
    required this.title,
    required this.reason,
    required this.note,
    required this.hiddenAt,
    required this.hasSavedCopy,
    required this.seen,
  });

  final String cardId;
  final String title;
  final RecallReason? reason;
  final String note;
  final DateTime hiddenAt;

  /// The card's files are still on this device, set aside where nothing can
  /// play them.
  final bool hasSavedCopy;

  /// A grown-up has opened the note.
  final bool seen;

  String get reasonLabel => reason?.parentLabel ?? 'Recalled';

  String get message => note.isNotEmpty
      ? note
      : 'This card was pulled back and is no longer shown.';
}

/// What one pass over the recall list changed on this device.
class RecallChange {
  const RecallChange({
    this.hidden = const [],
    this.restored = const [],
    this.feedChanged = false,
  });

  /// Cards taken out of the feed on this pass.
  final List<String> hidden;

  /// Cards whose recall was lifted and whose saved copy is back in the bank.
  final List<LearningCard> restored;

  /// The cards the feed may show are not the same as before this pass.
  final bool feedChanged;
}

/// The recalls this device knows about (A-RECALL-1).
///
/// A recalled card is hidden from the feed, never downloaded or installed
/// again, and its saved copy is moved out of the offline bank into a
/// quarantine folder that the card server does not serve. Nothing is deleted
/// unless a grown-up asks. A recall stays until the list lifts it by name, so
/// a broken, shortened or missing list never brings a card back.
class CardRecallLedger {
  CardRecallLedger({required this.storage, required this.stateDir});

  final OfflineStorageManager storage;
  final Directory stateDir;

  /// Called by the pack manager, once its own card list is up to date, when
  /// a recall changed which cards the feed may show.
  void Function()? onFeedChanged;

  final Map<String, _RecallRecord> _records = {};

  File get _file => File(p.join(stateDir.path, 'recalls.json'));

  bool isRecalled(String cardId) => _records.containsKey(cardId);

  Set<String> get recalledIds => _records.keys.toSet();

  /// Notes for cards that were on this device, newest first. A card recalled
  /// before this device ever had it is blocked without a note.
  List<RecalledCardNote> get notes {
    final shown = _records.values.where((r) => r.wasOnDevice).toList()
      ..sort((a, b) => b.hiddenAt.compareTo(a.hiddenAt));
    return [
      for (final r in shown)
        RecalledCardNote(
          cardId: r.cardId,
          title: r.title.isEmpty ? r.cardId : r.title,
          reason: r.reason,
          note: r.note,
          hiddenAt: r.hiddenAt,
          hasSavedCopy: storage.hasQuarantinedLibraryCard(r.cardId),
          seen: r.seen,
        ),
    ];
  }

  int get unseenNoteCount =>
      _records.values.where((r) => r.wasOnDevice && !r.seen).length;

  Future<void> load() async {
    _records.clear();
    try {
      if (await _file.exists()) {
        final decoded = jsonDecode(await _file.readAsString());
        final raw = decoded is Map ? decoded['recalls'] : null;
        if (raw is List) {
          for (final item in raw.whereType<Map>()) {
            final record = _RecallRecord.fromJson(item);
            if (record != null) _records[record.cardId] = record;
          }
        }
      }
    } catch (_) {}
    storage.recalledLibraryIds = recalledIds;
    // A copy that is somehow back in the bank is set aside again.
    for (final id in _records.keys) {
      await storage.quarantineLibraryCard(id);
    }
  }

  /// Applies the list read from the pack index. [cardFor] gives what the app
  /// knows about a card (its title, and the entry to put back if the recall is
  /// lifted), or null for a card this device never had.
  Future<RecallChange> apply(
    List<CardRecall> recalls, {
    required LearningCard? Function(String cardId) cardFor,
    DateTime? now,
  }) async {
    final hidden = <String>[];
    final restored = <LearningCard>[];
    var feedChanged = false;
    var dirty = false;

    for (final recall in recalls) {
      final id = recall.cardId;
      final known = _records[id];

      if (recall.lifted) {
        if (known == null) continue;
        _records.remove(id);
        storage.recalledLibraryIds = recalledIds;
        dirty = true;
        final card = known.card;
        if (await storage.releaseLibraryCard(id) && card != null) {
          restored.add(card);
        }
        if (known.wasOnDevice) feedChanged = true;
        continue;
      }

      final card = cardFor(id);
      // Blocked before the files move, so nothing can install it meanwhile.
      storage.recalledLibraryIds = {...recalledIds, id};
      final movedCopy = await storage.quarantineLibraryCard(id);
      if (known == null) {
        final wasOnDevice = movedCopy || card != null;
        _records[id] = _RecallRecord(
          cardId: id,
          reason: recall.reason,
          note: recall.note,
          hiddenAt: recall.recalledAt ?? now ?? DateTime.now(),
          title: card?.title ?? '',
          wasOnDevice: wasOnDevice,
          seen: false,
          card: card?.source == CardSourceBucket.library ? card : null,
        );
        dirty = true;
        if (wasOnDevice) {
          hidden.add(id);
          feedChanged = true;
        }
      } else if (known.reason != recall.reason || known.note != recall.note) {
        _records[id] = known.copyWith(reason: recall.reason, note: recall.note);
        dirty = true;
      }
    }

    storage.recalledLibraryIds = recalledIds;
    if (dirty) await _save();
    return RecallChange(
      hidden: hidden,
      restored: restored,
      feedChanged: feedChanged,
    );
  }

  /// A grown-up opened the notes.
  Future<void> markNotesSeen() async {
    var dirty = false;
    for (final entry in _records.entries.toList()) {
      if (entry.value.wasOnDevice && !entry.value.seen) {
        _records[entry.key] = entry.value.copyWith(seen: true);
        dirty = true;
      }
    }
    if (dirty) await _save();
  }

  /// A grown-up asked to delete the set-aside files. The recall itself stays.
  Future<void> removeSavedCopy(String cardId) async {
    if (!isRecalled(cardId)) return;
    await storage.deleteQuarantinedLibraryCard(cardId);
  }

  Future<void> _save() async {
    await stateDir.create(recursive: true);
    final encoded = jsonEncode({
      'schemaVersion': 1,
      'recalls': [for (final r in _records.values) r.toJson()],
    });
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(encoded, flush: true);
    if (await _file.exists()) {
      await _file.delete();
    }
    await tmp.rename(_file.path);
  }
}

class _RecallRecord {
  const _RecallRecord({
    required this.cardId,
    required this.reason,
    required this.note,
    required this.hiddenAt,
    required this.title,
    required this.wasOnDevice,
    required this.seen,
    this.card,
  });

  final String cardId;
  final RecallReason? reason;
  final String note;
  final DateTime hiddenAt;
  final String title;
  final bool wasOnDevice;
  final bool seen;

  /// The library catalog entry, kept so a lifted recall can put it back.
  final LearningCard? card;

  _RecallRecord copyWith({
    RecallReason? reason,
    String? note,
    bool? seen,
  }) =>
      _RecallRecord(
        cardId: cardId,
        reason: reason ?? this.reason,
        note: note ?? this.note,
        hiddenAt: hiddenAt,
        title: title,
        wasOnDevice: wasOnDevice,
        seen: seen ?? this.seen,
        card: card,
      );

  Map<String, dynamic> toJson() => {
        'cardId': cardId,
        'reason': reason?.name,
        'note': note,
        'hiddenAt': hiddenAt.toIso8601String(),
        'title': title,
        'wasOnDevice': wasOnDevice,
        'seen': seen,
        if (card != null) 'card': card!.toJson(),
      };

  static _RecallRecord? fromJson(Map<dynamic, dynamic> json) {
    final id = (json['cardId'] ?? '').toString();
    if (!CardRecall.isSafeCardId(id)) return null;
    LearningCard? card;
    final rawCard = json['card'];
    if (rawCard is Map) {
      try {
        card = LearningCard.fromJson(Map<String, dynamic>.from(rawCard));
      } catch (_) {
        card = null;
      }
    }
    return _RecallRecord(
      cardId: id,
      reason: RecallReason.parse(json['reason']),
      note: CardRecall.cleanNote(json['note']),
      hiddenAt: DateTime.tryParse((json['hiddenAt'] ?? '').toString()) ??
          DateTime.now(),
      title: (json['title'] ?? '').toString(),
      wasOnDevice: json['wasOnDevice'] != false,
      seen: json['seen'] == true,
      card: card,
    );
  }
}
