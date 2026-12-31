import '../../models/learning_card.dart';
import '../../models/taxonomy.dart';
import 'card_recalls.dart';

/// Allowed topics and `family -> topic` parity table matching
/// `yourtinysyllabus-v2/content/pack-export.json`.
const Set<String> v2AllowedTopics = {
  'colors',
  'animals',
  'numbers',
  'motor_skills',
  'nature',
  'music',
  'safety',
};

const Map<String, String> v2FamilyToTopic = {
  'math': 'numbers',
  'nature': 'nature',
  'machines': 'nature',
  'play': 'motor_skills',
  'care': 'motor_skills',
  'social': 'motor_skills',
  'safety': 'safety',
  'read-en': 'music',
  'read-es': 'music',
  'read-zh': 'music',
  'transition': 'motor_skills',
};

const Set<String> v2TransitionModes = {
  'bedtime',
  'mealtime',
  'time_to_go',
  'homework',
  'general_break',
  'any',
};

const Set<String> v2TransitionRoles = {'wind_down', 'goodbye'};

final RegExp _hexColorRe = RegExp(r'^#[0-9A-Fa-f]{6}$');
final RegExp _hex64Re = RegExp(r'^[0-9a-fA-F]{64}$');

/// Checks `-v2` index-level metadata (`graduation_policy.enabled == false`,
/// `ladder_map.card_to_rung` safety, and optional two-axis `taxonomy` block).
List<PackCheckProblem> checkIndexMetadata(Map<String, dynamic> indexJson) {
  final problems = <PackCheckProblem>[];
  final grad = indexJson['graduation_policy'];
  if (grad != null) {
    if (grad is! Map) {
      problems.add(const PackCheckProblem(
          'index.json', 'graduation_policy', 'must be an object'));
    } else if (grad['enabled'] != false) {
      problems.add(PackCheckProblem(
        'index.json',
        'graduation_policy',
        'enabled must be false until calibrated (got ${grad['enabled']})',
      ));
    }
  }
  final ladderMap = indexJson['ladder_map'];
  if (ladderMap != null) {
    if (ladderMap is! Map || ladderMap['card_to_rung'] is! Map) {
      problems.add(const PackCheckProblem(
        'index.json',
        'ladder_map',
        'must be an object with a card_to_rung map',
      ));
    } else {
      final safeId = RegExp(r'^[A-Za-z0-9_-]+$');
      for (final entry in (ladderMap['card_to_rung'] as Map).entries) {
        final cid = entry.key.toString().trim();
        final rung = entry.value.toString().trim();
        if (!safeId.hasMatch(cid) || !safeId.hasMatch(rung)) {
          problems.add(PackCheckProblem(
            'index.json',
            'ladder_map',
            'invalid mapping "$cid" -> "$rung"',
          ));
        }
      }
    }
  }
  final taxonomy = indexJson['taxonomy'];
  if (taxonomy != null) {
    if (taxonomy is! Map) {
      problems.add(const PackCheckProblem(
        'index.json',
        'taxonomy',
        'must be an object',
      ));
    } else {
      final ver = taxonomy['schema_version'];
      if (ver != null && ver != 1) {
        problems.add(PackCheckProblem(
          'index.json',
          'taxonomy',
          'unsupported schema_version "$ver" (expected 1)',
        ));
      }
      void checkAxis(String axisName, Object? rawItems) {
        if (rawItems is! List || rawItems.isEmpty) {
          problems.add(PackCheckProblem(
            'index.json',
            'taxonomy.$axisName',
            'must be a non-empty list',
          ));
          return;
        }
        final seen = <String>{};
        for (final entry in rawItems) {
          if (entry is! Map) {
            problems.add(PackCheckProblem(
              'index.json',
              'taxonomy.$axisName',
              'entry must be an object',
            ));
            continue;
          }
          final id = (entry['id'] ?? '').toString().trim();
          if (!TaxonomyItem.isValidId(id)) {
            problems.add(PackCheckProblem(
              'index.json',
              'taxonomy.$axisName',
              'invalid id "$id"',
            ));
            continue;
          }
          if (!seen.add(id)) {
            problems.add(PackCheckProblem(
              'index.json',
              'taxonomy.$axisName:$id',
              'duplicate id',
            ));
          }
          final labels = entry['labels'];
          if (labels is! Map) {
            problems.add(PackCheckProblem(
              'index.json',
              'taxonomy.$axisName:$id',
              'missing labels map',
            ));
          } else {
            for (final lang in const ['en', 'zh-TW', 'es']) {
              final text = labels[lang]?.toString().trim() ?? '';
              if (text.isEmpty) {
                problems.add(PackCheckProblem(
                  'index.json',
                  'taxonomy.$axisName:$id',
                  'missing labels.$lang',
                ));
              }
            }
          }
          for (final colorKey in const ['bg_color', 'accent_color']) {
            final colorVal = (entry[colorKey] ?? '').toString().trim();
            if (colorVal.isNotEmpty && !_hexColorRe.hasMatch(colorVal)) {
              problems.add(PackCheckProblem(
                'index.json',
                'taxonomy.$axisName:$id',
                'invalid $colorKey "$colorVal"',
              ));
            }
          }
          for (final pathKey in const ['tile_animated', 'tile_poster']) {
            final rawPath = entry[pathKey];
            if (rawPath != null && rawPath.toString().trim().isNotEmpty) {
              if (!TaxonomyItem.isSafeTileRelativePath(rawPath.toString())) {
                problems.add(PackCheckProblem(
                  'index.json',
                  'taxonomy.$axisName:$id',
                  'unsafe $pathKey "${rawPath.toString()}"',
                ));
              }
            }
          }
          for (final byteKey in const ['bytes', 'poster_bytes']) {
            final rawBytes = entry[byteKey];
            if (rawBytes != null && (rawBytes is! num || rawBytes < 0)) {
              problems.add(PackCheckProblem(
                'index.json',
                'taxonomy.$axisName:$id',
                'invalid $byteKey "$rawBytes"',
              ));
            }
          }
          for (final shaKey in const ['sha256', 'poster_sha256']) {
            final rawSha = entry[shaKey];
            if (rawSha != null && rawSha.toString().trim().isNotEmpty) {
              if (!_hex64Re.hasMatch(rawSha.toString().trim())) {
                problems.add(PackCheckProblem(
                  'index.json',
                  'taxonomy.$axisName:$id',
                  'invalid $shaKey format',
                ));
              }
            }
          }
        }
      }

      checkAxis('topics', taxonomy['topics']);
      checkAxis('game_types', taxonomy['game_types']);
    }
  }
  return problems;
}

/// Checks `-v2` parity on a card: backward-compatible `family -> topic` mapping,
/// optional two-axis `topics[]` / `game_types[]` / `primary_topic`, and
/// transition metadata (`transition_modes`, `transition_role`,
/// `exclude_from_normal_feed`).
List<PackCheckProblem> checkV2PackParity(
  String packId,
  Map<String, dynamic> card,
) {
  final problems = <PackCheckProblem>[];
  final id = (card['id'] ?? '?').toString();
  final family = card['family']?.toString().trim();
  final topic = card['topic']?.toString().trim();

  if (family != null && family.isNotEmpty) {
    final expectedTopic = v2FamilyToTopic[family];
    if (expectedTopic == null) {
      problems.add(
          PackCheckProblem(packId, id, 'unmapped v2 family "$family"'));
    } else if (topic != null && topic.isNotEmpty && topic != expectedTopic) {
      problems.add(PackCheckProblem(
        packId,
        id,
        'topic "$topic" disagrees with v2 family "$family" (expected "$expectedTopic")',
      ));
    }
  }

  final rawTopics = card['topics'];
  if (rawTopics != null) {
    if (rawTopics is! List || rawTopics.isEmpty) {
      problems.add(PackCheckProblem(
        packId,
        id,
        'topics must be a non-empty list',
      ));
    } else {
      for (final t in rawTopics) {
        if (t is! String || !PackTaxonomy.allTopicIds.contains(t)) {
          problems.add(PackCheckProblem(
            packId,
            id,
            'unknown taxonomy topic "$t" in topics[]',
          ));
        }
      }
      final primaryTopic = card['primary_topic']?.toString().trim();
      if (primaryTopic != null &&
          primaryTopic.isNotEmpty &&
          rawTopics.first != primaryTopic) {
        problems.add(PackCheckProblem(
          packId,
          id,
          'primary_topic "$primaryTopic" differs from topics[0] "${rawTopics.first}"',
        ));
      }
    }
  }

  final rawGameTypes = card['game_types'];
  if (rawGameTypes != null) {
    if (rawGameTypes is! List || rawGameTypes.isEmpty) {
      problems.add(PackCheckProblem(
        packId,
        id,
        'game_types must be a non-empty list',
      ));
    } else {
      for (final g in rawGameTypes) {
        if (g is! String || !PackTaxonomy.allGameTypeIds.contains(g)) {
          problems.add(PackCheckProblem(
            packId,
            id,
            'unknown taxonomy game_type "$g" in game_types[]',
          ));
        }
      }
    }
  }

  final hasModes = card['transition_modes'] != null;
  final hasRole = card['transition_role'] != null;
  if (hasModes || hasRole) {
    final modes = card['transition_modes'];
    if (modes is! List || modes.isEmpty) {
      problems.add(PackCheckProblem(
        packId,
        id,
        'transition_modes must be a non-empty list',
      ));
    } else {
      for (final m in modes) {
        if (m is! String || !v2TransitionModes.contains(m)) {
          problems.add(PackCheckProblem(
            packId,
            id,
            'invalid transition_modes entry "$m"',
          ));
        }
      }
    }
    final role = card['transition_role'];
    if (role is! String || !v2TransitionRoles.contains(role)) {
      problems.add(PackCheckProblem(
        packId,
        id,
        'invalid transition_role "$role"',
      ));
    }
    if (card['exclude_from_normal_feed'] != true) {
      problems.add(PackCheckProblem(
        packId,
        id,
        'transition card must set exclude_from_normal_feed: true',
      ));
    }
  }
  return problems;
}

/// Checks a set of exported library packs against the export rules the app
/// relies on (`docs/vps-packs-and-family-sync.md` 1.5 and 1.5b):
///
/// - every series episode carries `series_total` (or `series.total`), and the
///   episodes of one series agree on it and fit inside it;
/// - every rung a card `needs` is carried by a card in the same pack or in a
///   pack listed earlier in `index.json`;
/// - ages ([checkAgeSets]): an `age_set` is whole years 2 to 8 with no gap,
///   the legacy `age_range` / `min_age` / `max_age` agree with it, every card
///   says its ages one way or the other, and every episode of one series
///   carries the same ages (content G-AGESET-1, G-AGESET-2, G-LEVEL-1).
///
/// Works on the raw manifest JSON, so a missing field is seen as missing
/// (the app's own parser fills a missing `series_total` in as a defence).
/// Used by `dart run tool/level_counts.dart <packs root>` and by tests; the
/// pack exporter should run the same checks before it publishes.
class PackCheckProblem {
  const PackCheckProblem(this.packId, this.cardId, this.message);

  final String packId;
  final String cardId;
  final String message;

  @override
  String toString() => '$packId/$cardId: $message';
}

/// [packsInIndexOrder] is each pack's id with its manifest `cards` list, in the
/// order `index.json` lists them. Only approved (`state == "library"`) cards
/// count, as only those reach a child.
List<PackCheckProblem> checkPacks(
  List<({String packId, List<Map<String, dynamic>> cards})> packsInIndexOrder,
) {
  final problems = <PackCheckProblem>[
    ...checkAgeSets([
      for (final pack in packsInIndexOrder)
        for (final card in pack.cards)
          if (_approved(card)) (packId: pack.packId, card: card),
    ]),
  ];
  final rungsSoFar = <String>{};
  final seriesTotals = <String, int>{};
  final allRungs = <String>{
    for (final pack in packsInIndexOrder)
      for (final card in pack.cards)
        if (_approved(card) && _rungId(card) != null) _rungId(card)!,
  };

  for (final pack in packsInIndexOrder) {
    final approved = pack.cards.where(_approved).toList();
    for (final card in approved) {
      final rung = _rungId(card);
      if (rung != null) rungsSoFar.add(rung);
    }
    for (final card in approved) {
      final id = (card['id'] ?? '?').toString();

      final series = _series(card);
      if (series.id != null) {
        if (series.total == null) {
          problems.add(PackCheckProblem(pack.packId, id,
              'series "${series.id}" episode has no series_total'));
        } else {
          final seen = seriesTotals[series.id!];
          if (seen != null && seen != series.total) {
            problems.add(PackCheckProblem(pack.packId, id,
                'series "${series.id}" series_total ${series.total} differs from $seen'));
          }
          seriesTotals[series.id!] ??= series.total!;
          if (series.index != null &&
              (series.index! < 1 || series.index! > series.total!)) {
            problems.add(PackCheckProblem(pack.packId, id,
                'series_index ${series.index} is outside 1..${series.total}'));
          }
        }
      }

      for (final need in _needs(card)) {
        if (rungsSoFar.contains(need)) continue;
        problems.add(PackCheckProblem(
          pack.packId,
          id,
          allRungs.contains(need)
              ? 'needs rung "$need", which only ships in a later pack'
              : 'needs rung "$need", which no pack ships',
        ));
      }
      problems.addAll(checkV2PackParity(pack.packId, card));
    }
  }
  return problems;
}

/// Checks the `recalls` list of a pack `index.json` before it is published
/// (A-RECALL-1). The list is only for a serious safety, legal or COPPA pull,
/// and every entry is read by a parent, so each one must give a known reason
/// and a short plain note. [rawRecalls] is the raw JSON value (null when the
/// index has no list); [packsInIndexOrder] is as for [checkPacks].
///
/// The app is more forgiving on purpose: it hides a card for any entry with a
/// usable id, because hiding is the safe side. These checks are what keeps the
/// list from being used for an ordinary retirement.
List<PackCheckProblem> checkRecallList(
  Object? rawRecalls,
  List<({String packId, List<Map<String, dynamic>> cards})> packsInIndexOrder,
) {
  const where = 'recalls';
  if (rawRecalls == null) return const [];
  if (rawRecalls is! List) {
    return const [PackCheckProblem(where, '?', 'recalls is not a list')];
  }
  final problems = <PackCheckProblem>[];
  final stillApproved = <String, String>{
    for (final pack in packsInIndexOrder)
      for (final card in pack.cards)
        if (_approved(card)) (card['id'] ?? '').toString(): pack.packId,
  };
  final seen = <String>{};
  final reasons = RecallReason.values.map((r) => r.name).join(', ');

  for (final entry in rawRecalls) {
    if (entry is! Map) {
      problems.add(
          const PackCheckProblem(where, '?', 'recall entry is not an object'));
      continue;
    }
    final id = (entry['card_id'] ?? entry['id'] ?? '').toString().trim();
    void problem(String message) =>
        problems.add(PackCheckProblem(where, id.isEmpty ? '?' : id, message));

    if (!CardRecall.isSafeCardId(id)) {
      problem('card_id is missing or not a plain id (the app would skip it)');
      continue;
    }
    if (!seen.add(id)) problem('listed more than once');
    if (entry['lifted'] != null && entry['lifted'] is! bool) {
      problem('lifted is not true or false');
    }
    final lifted = entry['lifted'] == true;

    if (RecallReason.parse(entry['reason']) == null) {
      problem('reason "${entry['reason'] ?? ''}" is not one of: $reasons '
          '(to retire a card, take away its "library" state instead)');
    }
    if (lifted) continue;

    final note = (entry['note'] ?? '').toString().trim();
    if (note.isEmpty) {
      problem('has no note for the parent');
    } else if (note.length > CardRecall.maxNoteLength) {
      problem('note is longer than ${CardRecall.maxNoteLength} characters');
    }
    if (RegExp(r'https?://|www\.', caseSensitive: false).hasMatch(note)) {
      problem('note holds a link (the app shows plain text only)');
    }
    if (DateTime.tryParse((entry['recalled_at'] ?? '').toString()) == null) {
      problem('has no valid recalled_at date');
    }
    final pack = stillApproved[id];
    if (pack != null) {
      problem('is recalled but pack "$pack" still lists it as "library"');
    }
  }
  return problems;
}

/// Age checks for any list of approved cards (a pack manifest, a ledger
/// folder, `library.json`); [packId] only labels the problem.
///
/// The app itself never fails on these: a set with a gap is ignored in favour
/// of the legacy fields, a card with no ages is offered from 2 to 8, and a
/// series with mixed ages plays only at the ages all its episodes share. Each
/// of those is a quiet loss, so the exporter should stop on them.
List<PackCheckProblem> checkAgeSets(
  List<({String packId, Map<String, dynamic> card})> cards, {
  int minAge = 2,
  int maxAge = 8,
}) {
  final problems = <PackCheckProblem>[];
  final seriesAges = <String, ({String ages, String cardId})>{};

  for (final entry in cards) {
    final card = entry.card;
    final id = (card['id'] ?? '?').toString();
    void problem(String message) =>
        problems.add(PackCheckProblem(entry.packId, id, message));

    final rawSet = card['age_set'] ?? card['ageSet'];
    final hasLegacy = card['age_range'] != null ||
        card['min_age'] != null ||
        card['max_age'] != null ||
        card['minAge'] != null ||
        card['maxAge'] != null;
    List<int>? goodSet;
    if (rawSet != null) {
      final parsed = LearningCard.parseAgeSet(rawSet);
      if (parsed == null) {
        problem('age_set $rawSet is not a list of whole years');
      } else if (parsed.first < minAge || parsed.last > maxAge) {
        problem('age_set $parsed goes outside $minAge to $maxAge');
      } else if (!LearningCard.isContiguous(parsed)) {
        problem('age_set $parsed has a gap');
      } else {
        goodSet = parsed;
      }
    } else if (!hasLegacy) {
      problem('has no age_set, age_range or min_age/max_age '
          '(the app would offer it to every age $minAge to $maxAge)');
    }

    if (goodSet != null) {
      final range = LearningCard.parseAgeRange(card['age_range']);
      if (card['age_range'] != null &&
          (range == null ||
              range.$1 != goodSet.first ||
              range.$2 != goodSet.last)) {
        problem('age_range "${card['age_range']}" does not match '
            'age_set $goodSet');
      }
      final lo = card['min_age'] ?? card['minAge'];
      final hi = card['max_age'] ?? card['maxAge'];
      if ((lo is num && lo.toInt() != goodSet.first) ||
          (hi is num && hi.toInt() != goodSet.last)) {
        problem('min_age/max_age $lo-$hi do not match age_set $goodSet');
      }
    }

    final series = _series(card);
    if (series.id != null) {
      final ages = LearningCard.parseAges(card);
      final text = [for (var a = ages.min; a <= ages.max; a++) a].join('-');
      final first = seriesAges[series.id!];
      if (first == null) {
        seriesAges[series.id!] = (ages: text, cardId: id);
      } else if (first.ages != text) {
        problem('series "${series.id}" ages $text differ from '
            '${first.ages} on ${first.cardId} (one series, one age set)');
      }
    }
  }
  return problems;
}

/// What is wrong with one card's own ages and series fields, or null.
///
/// Used where a card enters the app (pack manifests, card ZIPs). An `age_set`
/// that is sent must be good; leaving it out is fine, the older age fields
/// apply. [requireSeriesTotal] is for a ZIP that no pack manifest vouches for.
String? packCardFault(
  Map<String, dynamic> card, {
  bool requireSeriesTotal = false,
}) {
  // The same names `LearningCard.parseAges` reads.
  final rawSet =
      card['age_set'] ?? card['ageSet'] ?? card['age_tuple'] ?? card['ages'];
  if (rawSet != null) {
    final ages = LearningCard.parseAgeSet(rawSet);
    if (ages == null || !LearningCard.isContiguous(ages)) {
      return 'age_set is not whole years with no gap';
    }
    if (ages.first < 2 || ages.last > 8) return 'age_set goes outside 2 to 8';
  }

  for (final key in ['series_index', 'series_total']) {
    if (card[key] != null && card[key] is! int) {
      return '$key is not a whole number';
    }
  }
  final raw = card['series'];
  if (raw is Map &&
      ['order', 'index', 'total'].any((k) => raw[k] != null && raw[k] is! int)) {
    return 'series fields are not whole numbers';
  }
  final series = _series(card);
  if (series.id == null) return null;
  final index = series.index;
  final total = series.total;
  if (index == null || index < 1) return 'series episode has no valid index';
  if (total == null) {
    return requireSeriesTotal ? 'series episode has no series_total' : null;
  }
  return index > total ? 'series_index $index is outside 1..$total' : null;
}

/// Approved cards of one manifest that must not be installed: id to reason.
/// A series is one unit, so one bad episode, or episodes that disagree on
/// `series_total`, refuses every episode. A total nobody sent is not a
/// disagreement (`LibraryPackManifest.fillMissingSeriesTotals` fills it in).
Map<String, String> refusedPackCards(List<Map<String, dynamic>> cards) {
  final refused = <String, String>{};
  final badSeries = <String, String>{};
  final totals = <String, int>{};
  final approved = cards.where(_approved).toList();

  for (final card in approved) {
    final fault = packCardFault(card);
    if (fault != null) refused[card['id'].toString()] = fault;
    final id = _seriesId(card);
    if (id == null) continue;
    if (fault != null) {
      badSeries[id] ??= 'series "$id" has a bad episode';
      continue;
    }
    final total = _series(card).total;
    if (total != null && (totals[id] ??= total) != total) {
      badSeries[id] ??= 'series "$id" episodes disagree on series_total';
    }
  }
  // An episode that left its total out must still fit the one the others gave.
  for (final card in approved) {
    final id = _seriesId(card);
    if (id == null || badSeries.containsKey(id) || totals[id] == null) continue;
    if (_series(card).index! > totals[id]!) {
      badSeries[id] = 'series "$id" has an episode past its series_total';
    }
  }
  for (final card in approved) {
    final reason = badSeries[_seriesId(card)];
    if (reason != null) refused[card['id'].toString()] ??= reason;
  }
  return refused;
}

String? _seriesId(Map<String, dynamic> card) {
  final raw = card['series'];
  final id =
      (card['series_id'] ?? (raw is Map ? raw['id'] : null))?.toString().trim();
  return (id == null || id.isEmpty) ? null : id;
}

bool _approved(Map<String, dynamic> card) => card['state'] == 'library';

String? _rungId(Map<String, dynamic> card) {
  final ladder = card['ladder'];
  final id = ladder is Map ? ladder['id']?.toString().trim() : null;
  return (id == null || id.isEmpty) ? null : id;
}

List<String> _needs(Map<String, dynamic> card) {
  final ladder = card['ladder'];
  final needs = ladder is Map ? ladder['needs'] : null;
  if (needs is! List) return const [];
  return [
    for (final n in needs)
      if (n.toString().trim().isNotEmpty) n.toString().trim(),
  ];
}

({String? id, int? index, int? total}) _series(Map<String, dynamic> card) {
  String? id = card['series_id']?.toString();
  int? index = (card['series_index'] as num?)?.toInt();
  int? total = (card['series_total'] as num?)?.toInt();
  final raw = card['series'];
  if (raw is Map) {
    id ??= raw['id']?.toString();
    index ??= (raw['order'] as num?)?.toInt() ?? (raw['index'] as num?)?.toInt();
    total ??= (raw['total'] as num?)?.toInt();
  }
  if (id != null && id.trim().isEmpty) id = null;
  return (id: id?.trim(), index: index, total: total);
}
