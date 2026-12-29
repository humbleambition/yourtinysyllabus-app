// Prints approved library card counts by difficulty level, age range and
// ladder level.
//
//   dart run tool/level_counts.dart <path> [<path> ...] [--age N]
//
// A path may be:
// - a pack root holding `index.json` (every listed manifest is read),
// - a pack `manifest.json` or the app's `library_catalog.json` (`cards` list),
// - the content repo's `factory/library.json` (version 3: every card in it
//   counts as approved),
// - a folder of one-card JSON files, such as the content repo's
//   `factory/ledger/` (the file name is the card id).
// Only approved cards count: `state == "library"` when the entry has a state,
// otherwise `status == "reviewed"`; an entry with neither is skipped.
//
// For a pack root it also runs the export checks (lib/services/library_packs/
// pack_checks.dart): every series card has series_total, and every ladder
// prerequisite ships in the same or an earlier pack. For every path it runs
// the age checks: an age_set has no gap and stays inside 2 to 8, the legacy
// age_range / min_age / max_age agree with it, no card is without ages, and
// every episode of one series carries the same ages. A pack root's recall list
// (`recalls` in `index.json`) is checked too: a known reason (safety, legal,
// coppa), a short plain note, a date, and no recalled card still listed as
// "library". Problems are printed and the exit code is 1.
import 'dart:convert';
import 'dart:io';

import 'package:your_tiny_syllabus/engine/level_counts.dart';
import 'package:your_tiny_syllabus/engine/presentation_engine.dart';
import 'package:your_tiny_syllabus/models/learning_card.dart';
import 'package:your_tiny_syllabus/services/library_packs/pack_checks.dart';

void main(List<String> args) {
  int? age;
  final paths = <String>[];
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--age' && i + 1 < args.length) {
      age = int.tryParse(args[++i]);
    } else {
      paths.add(args[i]);
    }
  }
  if (paths.isEmpty) {
    stderr.writeln('usage: dart run tool/level_counts.dart <path>... [--age N]');
    exitCode = 64;
    return;
  }

  final cards = <String, LearningCard>{};
  for (final path in paths) {
    for (final card in _readPath(path)) {
      cards[card.id] = card;
    }
  }

  final problems = <PackCheckProblem>[];
  for (final path in paths) {
    final packProblems = _checkPackRoot(path);
    problems.addAll(packProblems);
    // A pack root already had its ages checked by the pack checks.
    if (!File('$path/index.json').existsSync()) {
      problems.addAll(checkAgeSets([
        for (final raw in _rawApproved[path] ?? const <Map<String, dynamic>>[])
          (packId: path, card: raw),
      ]));
    }
  }

  final counts = LevelCounts.fromCards(cards.values);
  stdout.write(counts.toTable());
  if (age != null) {
    stdout.writeln(
      '\nOffered to a $age-year-old by age alone: '
      '${LevelCounts.countForAge(cards.values, age)}',
    );
  }
  final mismatches = PresentationEngine.seriesAgeMismatches(cards.values);
  if (mismatches.isEmpty && problems.isEmpty) {
    stdout.writeln('\nAge sets and series: no problems');
  }
  if (problems.isNotEmpty) {
    stdout.writeln('\nPack export problems (${problems.length})');
    for (final p in problems) {
      stdout.writeln('  $p');
    }
    exitCode = 1;
  }
}

/// Export checks for a pack root (a folder holding `index.json`); other paths
/// give no problems.
List<PackCheckProblem> _checkPackRoot(String path) {
  final index = File('$path/index.json');
  if (!index.existsSync()) return const [];
  final decoded = jsonDecode(index.readAsStringSync()) as Map;
  final packs = <({String packId, List<Map<String, dynamic>> cards})>[];
  for (final pack in (decoded['packs'] as List? ?? const [])) {
    final entry = pack as Map;
    final manifestPath = entry['manifest_path']?.toString();
    if (manifestPath == null) continue;
    final file = File('$path/$manifestPath');
    if (!file.existsSync()) continue;
    final manifest = jsonDecode(file.readAsStringSync()) as Map;
    packs.add((
      packId: (entry['pack_id'] ?? manifest['pack_id'] ?? manifestPath)
          .toString(),
      cards: [
        for (final c in (manifest['cards'] as List? ?? const []))
          if (c is Map) Map<String, dynamic>.from(c),
      ],
    ));
  }
  return [
    ...checkIndexMetadata(Map<String, dynamic>.from(decoded)),
    ...checkPacks(packs),
    ...checkRecallList(decoded['recalls'], packs),
  ];
}

/// Raw approved entries per command-line path, for the age checks.
final Map<String, List<Map<String, dynamic>>> _rawApproved = {};
String _currentPath = '';

Iterable<LearningCard> _readPath(String path) sync* {
  _currentPath = path;
  final dir = Directory(path);
  if (dir.existsSync()) {
    final index = File('${dir.path}/index.json');
    if (index.existsSync()) {
      final decoded = jsonDecode(index.readAsStringSync()) as Map;
      for (final pack in (decoded['packs'] as List? ?? const [])) {
        final manifest = (pack as Map)['manifest_path']?.toString();
        if (manifest != null) yield* _readFile(File('${dir.path}/$manifest'));
      }
      return;
    }
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final f in files) {
      yield* _readFile(f);
    }
    return;
  }
  yield* _readFile(File(path));
}

Iterable<LearningCard> _readFile(File file) sync* {
  final Object? decoded;
  try {
    decoded = jsonDecode(file.readAsStringSync());
  } catch (_) {
    stderr.writeln('skipped (not JSON): ${file.path}');
    return;
  }
  if (decoded is! Map) return;
  final list = decoded['cards'];
  if (list is List) {
    // The content repo's `factory/library.json` (version 3+, with `age_sets`)
    // is by definition the list of cards Jen OK'd, and its entries carry no
    // state of their own.
    final isLibraryExport = decoded['age_sets'] is Map &&
        ((decoded['version'] as num?) ?? 0) >= 3;
    for (final entry in list.whereType<Map>()) {
      final json = Map<String, dynamic>.from(entry);
      if (isLibraryExport &&
          !json.containsKey('state') &&
          !json.containsKey('status')) {
        json['status'] = CardReviewStatus.reviewed.name;
      }
      final card = _toApprovedCard(json, null);
      if (card != null) yield card;
    }
    return;
  }
  final fallbackId = file.uri.pathSegments.last.replaceAll('.json', '');
  final card =
      _toApprovedCard(Map<String, dynamic>.from(decoded), fallbackId);
  if (card != null) yield card;
}

LearningCard? _toApprovedCard(Map<String, dynamic> json, String? fallbackId) {
  if (json.containsKey('state')) {
    if (json['state'] != 'library') return null;
    json['status'] = CardReviewStatus.reviewed.name;
  } else if (!json.containsKey('status')) {
    return null; // no approval recorded: not counted as approved
  }
  json['id'] ??= fallbackId;
  final card = LearningCard.fromJson(json);
  if (card.id.isEmpty || !card.isEligibleForFeed) return null;
  _rawApproved.putIfAbsent(_currentPath, () => []).add(json);
  return card;
}
