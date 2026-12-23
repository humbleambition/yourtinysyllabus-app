// Makes a small 10-card test pack for trying downloads, withdrawals and the
// recall list on a real device, against a public HTTPS folder.
//
//   dart run tool/make_test_pack.dart [--out <folder>] [--base-url <https address>]
//
// It writes three complete copies of the same pack folder, one per stage:
//
//   <out>/stage-1/test-10/   all ten cards are "library"
//   <out>/stage-2/test-10/   one card dropped from the pack, one no longer
//                            "library" (both: saved copies keep playing,
//                            A-REVOKE-1), one on the recall list (taken out of
//                            the feed and set aside, A-RECALL-1)
//   <out>/stage-3/test-10/   the recall is lifted: the recalled card is
//                            "library" again and its saved copy plays again
//
// Each `test-10` folder is ready to copy, as it is, into the pack folder on
// the VPS (docs/vps-packs-and-family-sync.md, 1.8). Upload stage 1, sync a
// device, then upload stage 2 over it, sync again, then stage 3.
//
// The cards are plain, self-contained HTML made here: no content from the
// content repo, no links, no network calls, no secrets. Every stage is run
// through the publish checks (lib/services/library_packs/pack_checks.dart)
// before anything is written; a problem stops the tool with exit code 1.
// Defaults: --out build/test_pack, --base-url
// https://yourtinysyllabus.app/packs/test-10 (information only: the app
// never follows it).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:your_tiny_syllabus/services/library_packs/pack_checks.dart';

/// Folder name every stage is written under, and the last part of the
/// address the test build points at.
const testPackFolder = 'test-10';
const testPackId = 'yts_test_pack_10';
const testPackTopic = 'colors';
const testPackDefaultBaseUrl = 'https://yourtinysyllabus.app/packs/$testPackFolder';
const testPackStageCount = 3;

/// Dropped from the pack manifest from stage 2 on (withdrawn by removal).
const testCardDropped = 'test_card_08';

/// Still listed from stage 2 on, but no longer `library` (withdrawn by state).
const testCardUnapproved = 'test_card_09';

/// On the recall list in stage 2; the recall is lifted in stage 3.
const testCardRecalled = 'test_card_10';

/// The three-part series inside the pack.
const testSeriesId = 'test_series_abc';

const _ages = [2, 3, 4, 5, 6, 7, 8];
const _languages = ['en', 'zh-TW', 'es'];
const _secondsPerCard = 30;

/// Fixed times, so the same stage always comes out as the same bytes.
final _stageTimes = [
  DateTime.utc(2026, 12, 23, 9),
  DateTime.utc(2026, 12, 23, 10),
  DateTime.utc(2026, 12, 23, 11),
];

const _colors = [
  ('#EF4444', 'Red', '紅色', 'Rojo'),
  ('#F97316', 'Orange', '橘色', 'Naranja'),
  ('#EAB308', 'Yellow', '黃色', 'Amarillo'),
  ('#22C55E', 'Green', '綠色', 'Verde'),
  ('#14B8A6', 'Teal', '藍綠色', 'Verde azulado'),
  ('#3B82F6', 'Blue', '藍色', 'Azul'),
  ('#6366F1', 'Indigo', '靛色', 'Índigo'),
  ('#A855F7', 'Purple', '紫色', 'Morado'),
  ('#EC4899', 'Pink', '粉紅色', 'Rosa'),
  ('#78716C', 'Gray', '灰色', 'Gris'),
];

/// One stage of the test pack: every file of its `test-10` folder, by path
/// relative to that folder.
class TestPackStage {
  TestPackStage({
    required this.number,
    required this.summary,
    required this.index,
    required this.manifest,
    required this.files,
  });

  final int number;

  /// What this stage is for, in one line.
  final String summary;
  final Map<String, dynamic> index;
  final Map<String, dynamic> manifest;

  /// `index.json`, the pack manifest and the card ZIPs, by relative path.
  final Map<String, Uint8List> files;

  List<Map<String, dynamic>> get cards =>
      (manifest['cards'] as List).cast<Map<String, dynamic>>();

  Set<String> get libraryCardIds => {
        for (final c in cards)
          if (c['state'] == 'library') c['id'] as String,
      };

  /// The publish checks: the same ones `tool/level_counts.dart` runs.
  List<PackCheckProblem> problems() {
    final packs = [(packId: testPackId, cards: cards)];
    return [...checkPacks(packs), ...checkRecallList(index['recalls'], packs)];
  }
}

String testCardId(int n) => 'test_card_${n.toString().padLeft(2, '0')}';

/// Builds stage [number] (1, 2 or 3) in memory.
TestPackStage buildTestPackStage(
  int number, {
  String baseUrl = testPackDefaultBaseUrl,
}) {
  if (number < 1 || number > testPackStageCount) {
    throw ArgumentError.value(number, 'number', 'stage must be 1, 2 or 3');
  }
  final time = _stageTimes[number - 1];
  final stamp = time.toIso8601String();
  final files = <String, Uint8List>{};
  final cards = <Map<String, dynamic>>[];

  for (var n = 1; n <= 10; n++) {
    final id = testCardId(n);
    final dropped = number >= 2 && id == testCardDropped;
    final unapproved = number >= 2 && id == testCardUnapproved;
    final recalled = number == 2 && id == testCardRecalled;
    if (dropped || recalled) continue;

    final card = _cardFields(n);
    final zip = _cardZip(n, card);
    final digest = sha256.convert(zip).toString();
    final checksum = digest.substring(0, 8);
    final bundlePath = '$testPackId/cards/${id}_$checksum.zip';
    cards.add({
      ...card,
      'state': unapproved ? 'trashed' : 'library',
      'bundle_path': bundlePath,
      'size_bytes': zip.length,
      'sha256': digest,
      'checksum': checksum,
    });
    // Only cards a phone may download are put on the server.
    if (!unapproved) files[bundlePath] = zip;
  }

  final manifest = <String, dynamic>{
    'schema_version': 1,
    'pack_id': testPackId,
    'version': number,
    'min_app_version': '1.0.0',
    'generated_at': stamp,
    'cards': cards,
  };
  final manifestBytes = _json(manifest);
  final library = cards.where((c) => c['state'] == 'library').toList();

  final index = <String, dynamic>{
    'schema_version': 1,
    'generated_at': stamp,
    'base_url': baseUrl,
    'packs': [
      {
        'pack_id': testPackId,
        'version': number,
        'title': 'Test pack: ten cards',
        'topic': testPackTopic,
        'languages': _languages,
        'min_age': _ages.first,
        'max_age': _ages.last,
        'min_app_version': '1.0.0',
        'manifest_path': '$testPackId/manifest.json',
        'card_count': library.length,
        'estimated_minutes': (library.length * _secondsPerCard / 60).ceil(),
        'total_bytes': library.fold<int>(
          0,
          (sum, c) => sum + (c['size_bytes'] as int),
        ),
        'sha256': sha256.convert(manifestBytes).toString(),
        'updated_at': stamp,
      },
    ],
    if (number >= 2)
      'recalls': [
        {
          'card_id': testCardRecalled,
          'reason': 'safety',
          'note': 'Test recall only. Nothing is wrong with this card; it is '
              'here to try the recall list.',
          'recalled_at': '2026-12-23',
          if (number >= 3) 'lifted': true,
        },
      ],
  };

  files['$testPackId/manifest.json'] = manifestBytes;
  files['index.json'] = _json(index);

  return TestPackStage(
    number: number,
    summary: switch (number) {
      1 => 'all ten cards are "library"',
      2 => '$testCardDropped dropped, $testCardUnapproved no longer '
          '"library", $testCardRecalled recalled',
      _ => 'recall of $testCardRecalled lifted; $testCardDropped and '
          '$testCardUnapproved stay withdrawn',
    },
    index: index,
    manifest: manifest,
    files: files,
  );
}

/// Upload order for one stage: card ZIPs, then the manifest, then `index.json`
/// last, so a phone never reads a pointer before its files exist.
List<String> testPackUploadOrder(TestPackStage stage) {
  int rank(String path) => path == 'index.json'
      ? 2
      : path.endsWith('manifest.json')
          ? 1
          : 0;
  return stage.files.keys.toList()
    ..sort((a, b) {
      final byRank = rank(a).compareTo(rank(b));
      return byRank != 0 ? byRank : a.compareTo(b);
    });
}

/// Writes [stage] under `<out>/stage-<n>/test-10/`, in upload order, and
/// returns that folder.
Directory writeTestPackStage(TestPackStage stage, Directory out) {
  final root = Directory('${out.path}/stage-${stage.number}/$testPackFolder');
  if (root.existsSync()) root.deleteSync(recursive: true);
  for (final path in testPackUploadOrder(stage)) {
    final file = File('${root.path}/$path');
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(stage.files[path]!, flush: true);
  }
  return root;
}

Map<String, dynamic> _cardFields(int n) {
  final id = testCardId(n);
  final (_, en, zh, es) = _colors[n - 1];
  return {
    'id': id,
    'title': 'Test card $n: $en',
    'localized_titles': {
      'en': 'Test card $n: $en',
      'zh-TW': '測試卡 $n：$zh',
      'es': 'Tarjeta de prueba $n: $es',
    },
    'topic': testPackTopic,
    'languages': _languages,
    'age_set': _ages,
    'min_age': _ages.first,
    'max_age': _ages.last,
    'age_range': '${_ages.first}-${_ages.last}',
    'difficulty_level': 1,
    'estimated_seconds': _secondsPerCard,
    'min_app_version': '1.0.0',
    if (n <= 3) ...{
      'series_id': testSeriesId,
      'series_index': n,
      'series_total': 3,
    },
  };
}

/// What the tester should see happen to card [n], printed on the card.
String _roleLine(int n) {
  final id = testCardId(n);
  if (n <= 3) return 'Series part $n of 3. Parts 1, 2 and 3 play in order.';
  if (id == testCardDropped) {
    return 'Stage 2 drops this card from the pack. A phone that saved it '
        'keeps playing it; a new phone never gets it.';
  }
  if (id == testCardUnapproved) {
    return 'Stage 2 takes away this card\'s "library" state. A phone that '
        'saved it keeps playing it; a new phone never gets it.';
  }
  if (id == testCardRecalled) {
    return 'Stage 2 recalls this card: it leaves the feed and the Parent '
        'Zone shows a note. Stage 3 lifts the recall and it plays again.';
  }
  return 'Stays in the pack in every stage.';
}

Uint8List _cardZip(int n, Map<String, dynamic> fields) {
  final archive = Archive();
  void add(String name, List<int> data) {
    archive.addFile(
      ArchiveFile.bytes(name, data)
        ..lastModTime = _stageTimes.first.millisecondsSinceEpoch ~/ 1000,
    );
  }

  add('index.html', utf8.encode(_cardHtml(n)));
  // The card's own manifest carries the approved state too (A-APPROVE-1).
  add('manifest.json', _json({...fields, 'state': 'library'}));
  return ZipEncoder().encodeBytes(archive, modified: _stageTimes.first);
}

Uint8List _json(Object value) => Uint8List.fromList(
      utf8.encode('${const JsonEncoder.withIndent('  ').convert(value)}\n'),
    );

String _cardHtml(int n) {
  final id = testCardId(n);
  final (color, en, zh, es) = _colors[n - 1];
  return '''<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no" />
  <title>Test card $n</title>
  <style>
    * { box-sizing: border-box; user-select: none; -webkit-user-select: none; -webkit-tap-highlight-color: transparent; }
    html, body { margin: 0; padding: 0; width: 100%; height: 100%; overflow: hidden; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; }
    body { background: $color; color: #FFFFFF; display: flex; flex-direction: column; align-items: center; justify-content: space-between; padding: 40px 24px 48px; text-align: center; }
    .badge { background: rgba(0,0,0,0.28); padding: 8px 18px; border-radius: 999px; font-weight: 700; font-size: 16px; }
    .num { font-size: 150px; font-weight: 900; line-height: 1; text-shadow: 0 6px 18px rgba(0,0,0,0.25); }
    .names { font-size: 26px; font-weight: 800; line-height: 1.6; }
    rt { font-size: 12px; font-weight: 600; }
    button { font: inherit; font-size: 26px; font-weight: 800; color: #1E293B; background: #FFFFFF; border: 0; border-radius: 999px; padding: 18px 40px; box-shadow: 0 10px 24px rgba(0,0,0,0.22); }
    button:active { transform: scale(0.94); }
    button.done { background: #1E293B; color: #FFFFFF; }
    .role { font-size: 13px; line-height: 1.4; background: rgba(0,0,0,0.28); border-radius: 12px; padding: 10px 14px; max-width: 340px; }
  </style>
</head>
<body>
  <div class="badge">Test card $n of 10</div>
  <div>
    <div class="num">$n</div>
    <div class="names">
      <div lang="en">$en</div>
      <div lang="zh-TW">${_withZhuyin(zh)}</div>
      <div lang="es">$es</div>
    </div>
  </div>
  <button id="star" aria-label="Tap the star">★</button>
  <div class="role">${const HtmlEscape().convert(_roleLine(n))}</div>

  <script>
    function send(type, payload) {
      var msg = JSON.stringify(Object.assign({ type: type }, payload || {}));
      if (window.YtsBridge && typeof window.YtsBridge.postMessage === 'function') {
        window.YtsBridge.postMessage(msg);
      }
    }
    var star = document.getElementById('star');
    star.addEventListener('click', function () {
      send('interaction');
      if (star.classList.contains('done')) return;
      star.classList.add('done');
      star.textContent = '★ ★ ★';
      send('complete', { cardId: '$id' });
    });
    window.ytsOnActive = function () {};
    window.ytsOnInactive = function () {};
    send('ready', { cardId: '$id', lang: 'en' });
  </script>
</body>
</html>
''';
}

/// Zhuyin for the few Traditional characters the test cards use.
const _zhuyin = {
  '紅': 'ㄏㄨㄥˊ',
  '橘': 'ㄐㄩˊ',
  '黃': 'ㄏㄨㄤˊ',
  '綠': 'ㄌㄩˋ',
  '藍': 'ㄌㄢˊ',
  '靛': 'ㄉㄧㄢˋ',
  '紫': 'ㄗˇ',
  '粉': 'ㄈㄣˇ',
  '灰': 'ㄏㄨㄟ',
  '色': 'ㄙㄜˋ',
};

String _withZhuyin(String text) => [
      for (final ch in text.split(''))
        _zhuyin.containsKey(ch) ? '<ruby>$ch<rt>${_zhuyin[ch]}</rt></ruby>' : ch,
    ].join();

void main(List<String> args) {
  var out = 'build/test_pack';
  var baseUrl = testPackDefaultBaseUrl;
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--out' && i + 1 < args.length) {
      out = args[++i];
    } else if (args[i] == '--base-url' && i + 1 < args.length) {
      baseUrl = args[++i];
    } else {
      stderr.writeln(
        'usage: dart run tool/make_test_pack.dart '
        '[--out <folder>] [--base-url <https address>]',
      );
      exitCode = 64;
      return;
    }
  }
  final base = Uri.tryParse(baseUrl);
  if (base == null ||
      base.scheme != 'https' ||
      base.host.isEmpty ||
      base.userInfo.isNotEmpty ||
      base.hasQuery ||
      base.hasFragment) {
    stderr.writeln(
      'The base address must be plain public HTTPS, with no sign-in details, '
      'query or fragment: $baseUrl',
    );
    exitCode = 64;
    return;
  }

  final stages = [
    for (var n = 1; n <= testPackStageCount; n++)
      buildTestPackStage(n, baseUrl: baseUrl),
  ];
  final problems = [
    for (final s in stages)
      for (final p in s.problems()) 'stage ${s.number}: $p',
  ];
  if (problems.isNotEmpty) {
    stderr.writeln('Nothing written. Pack check problems:');
    problems.forEach(stderr.writeln);
    exitCode = 1;
    return;
  }

  for (final stage in stages) {
    final root = writeTestPackStage(stage, Directory(out));
    final zips = stage.files.keys.where((f) => f.endsWith('.zip')).length;
    final bytes = stage.files.values.fold<int>(0, (sum, b) => sum + b.length);
    stdout.writeln(
      'stage ${stage.number}: ${stage.summary}\n'
      '  ${stage.libraryCardIds.length} library cards, $zips card files, '
      '${(bytes / 1024).ceil()} KB\n'
      '  ${root.path.replaceAll('\\', '/')}',
    );
  }
  stdout.writeln(
    '\nPack checks: no problems. Upload one stage at a time; steps are in '
    'docs/vps-packs-and-family-sync.md, 1.8.',
  );
}
