import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/engine/presentation_engine.dart';
import 'package:your_tiny_syllabus/models/app_settings.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_provider.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_client.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_manager.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_models.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_source.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';

import '../tool/make_test_pack.dart';

class _Wifi implements NetworkConnectivityChecker {
  @override
  Future<bool> isOnWifi() async => true;
}

const _base = 'https://packs.example.com/packs/$testPackFolder';

/// A fake public HTTPS folder holding one stage of the test pack at a time.
class _Folder implements LibraryPackHttpClient {
  final files = <String, Uint8List>{};
  final requests = <String>[];

  /// Replaces the folder's contents, as an upload of [stage] would.
  void upload(TestPackStage stage) {
    files
      ..clear()
      ..addAll({
        for (final e in stage.files.entries) '$_base/${e.key}': e.value,
      });
    requests.clear();
  }

  @override
  Future<PackHttpResponse> getJson(Uri uri, {String? ifNoneMatch}) async {
    requests.add('$uri');
    final body = files['$uri'];
    if (body == null) throw HttpException('404', uri: uri);
    return PackHttpResponse(statusCode: 200, body: utf8.decode(body));
  }

  @override
  Future<Uint8List> getBytes(Uri uri) async {
    requests.add('$uri');
    final body = files['$uri'];
    if (body == null) throw HttpException('404', uri: uri);
    return body;
  }
}

/// One phone: its own storage and pack state, all pointed at [_Folder].
class _Phone {
  _Phone(this.storage, this.manager);

  final OfflineStorageManager storage;
  final LibraryPackManager manager;

  static Future<_Phone> start(Directory tmp, String name, _Folder folder) async {
    final storage = OfflineStorageManager(rootDir: Directory('${tmp.path}/$name'));
    await storage.initialize();
    return _Phone(
      storage,
      LibraryPackManager(
        storage: storage,
        httpClient: folder,
        stateDir: Directory('${tmp.path}/${name}_state'),
        connectivityChecker: _Wifi(),
        source: const LibraryPackSourceConfig(manifestUrl: _base),
      ),
    );
  }

  Set<String> get banked => {for (final c in manager.cachedLibraryCards) c.id};

  Future<bool> saved(String id) =>
      File('${storage.libraryBucketDir.path}/$id/index.html').exists();

  Future<bool> setAside(String id) =>
      File('${storage.libraryQuarantineDir.path}/$id/index.html').exists();
}

void main() {
  final allTen = {for (var n = 1; n <= 10; n++) testCardId(n)};
  final firstSeven = {for (var n = 1; n <= 7; n++) testCardId(n)};
  final stages = [for (var n = 1; n <= 3; n++) buildTestPackStage(n)];

  group('Test pack maker (tool/make_test_pack.dart)', () {
    test('three stages: ten cards, then one dropped, one unapproved and one recalled, then the recall lifted',
        () {
      expect(stages[0].libraryCardIds, allTen);
      expect(stages[0].index.containsKey('recalls'), isFalse);

      expect(stages[1].libraryCardIds, firstSeven);
      final listed = {for (final c in stages[1].cards) c['id']: c['state']};
      expect(listed.containsKey(testCardDropped), isFalse);
      expect(listed[testCardUnapproved], isNot('library'));
      expect(listed.containsKey(testCardRecalled), isFalse);
      final recall = (stages[1].index['recalls'] as List).single as Map;
      expect(recall['card_id'], testCardRecalled);
      expect(recall['reason'], 'safety');
      expect(recall.containsKey('lifted'), isFalse);

      expect(stages[2].libraryCardIds, {...firstSeven, testCardRecalled});
      final lifted = (stages[2].index['recalls'] as List).single as Map;
      expect(lifted['card_id'], testCardRecalled);
      expect(lifted['lifted'], isTrue);
    });

    test('every stage passes the publish checks and reads as a version 1 pack',
        () {
      for (final stage in stages) {
        expect(stage.problems(), isEmpty, reason: 'stage ${stage.number}');

        final index = LibraryPackIndex.fromJson(
          jsonDecode(utf8.decode(stage.files['index.json']!))
              as Map<String, dynamic>,
        );
        final summary = index.packs.single;
        expect(summary.packId, testPackId);
        expect(summary.cardCount, stage.libraryCardIds.length);
        expect(KidProfile.defaultTopics, contains(summary.topic));

        final manifest = LibraryPackManifest.fromJson(
          jsonDecode(utf8.decode(stage.files[summary.manifestPath]!))
              as Map<String, dynamic>,
        );
        expect(manifest.refused, isEmpty);
        expect(manifest.version, stage.number);
        // The series is whole and carries its total in every stage.
        final series = manifest.cards.where((c) => c.seriesId == testSeriesId);
        expect(series.map((c) => c.seriesIndex), [1, 2, 3]);
        expect(series.every((c) => c.seriesTotal == 3), isTrue);
        for (final card in manifest.cards) {
          expect(card.ageSet, [2, 3, 4, 5, 6, 7, 8]);
          expect(card.languages, ['en', 'zh-TW', 'es']);
        }
      }
    });

    test('card files: named by their hash, sized and hashed as the manifest says, and only for cards a phone may download',
        () {
      for (final stage in stages) {
        final zips = stage.files.keys.where((f) => f.endsWith('.zip')).toSet();
        final expected = <String>{};
        for (final card in stage.cards) {
          if (card['state'] != 'library') continue;
          final path = card['bundle_path'] as String;
          expected.add(path);
          final bytes = stage.files[path]!;
          final digest = sha256.convert(bytes).toString();
          expect(card['sha256'], digest);
          expect(card['size_bytes'], bytes.length);
          expect(path,
              '$testPackId/cards/${card['id']}_${digest.substring(0, 8)}.zip');
        }
        expect(zips, expected, reason: 'stage ${stage.number}');
        expect(testPackUploadOrder(stage).last, 'index.json');
        expect(
          testPackUploadOrder(stage)[stage.files.length - 2],
          '$testPackId/manifest.json',
        );
      }
    });

    test('the same stage always comes out as the same bytes, and a card keeps its file across stages',
        () {
      for (final stage in stages) {
        final again = buildTestPackStage(stage.number);
        expect(again.files.keys.toList(), stage.files.keys.toList());
        for (final e in stage.files.entries) {
          expect(again.files[e.key], e.value, reason: e.key);
        }
      }
      for (final path in stages[1].files.keys.where((f) => f.endsWith('.zip'))) {
        expect(stages[1].files[path], stages[0].files[path]);
      }
    });

    test('the cards are self-contained: approved state inside, no link, no network call, Traditional characters with Zhuyin',
        () {
      for (final e in stages[0].files.entries) {
        if (!e.key.endsWith('.zip')) continue;
        final archive = ZipDecoder().decodeBytes(e.value);
        final names = archive.files.map((f) => f.name).toSet();
        expect(names, {'index.html', 'manifest.json'});
        final html =
            utf8.decode(archive.findFile('index.html')!.content as List<int>);
        final own = jsonDecode(
          utf8.decode(archive.findFile('manifest.json')!.content as List<int>),
        ) as Map<String, dynamic>;
        expect(own['state'], 'library');
        for (final word in [
          'http://',
          'https://',
          'fetch(',
          'XMLHttpRequest',
          'WebSocket',
          'href=',
          'src=',
          'window.open',
          'location.',
        ]) {
          expect(html.contains(word), isFalse, reason: '$word in ${e.key}');
        }
        expect(html, contains('<rt>'));
        // Simplified forms of the characters these cards use.
        expect(html.contains(RegExp('[红黄绿蓝测试]')), isFalse, reason: e.key);
      }
    });

    test('all three stages are written to disk as they were built, and there is no fourth stage',
        () async {
      final tmp = await Directory.systemTemp.createTemp('yts_test_pack_');
      addTearDown(() => tmp.delete(recursive: true));
      for (final stage in stages) {
        final root = writeTestPackStage(stage, tmp);
        expect(root.path.replaceAll('\\', '/'),
            endsWith('stage-${stage.number}/$testPackFolder'));
        for (final e in stage.files.entries) {
          expect(File('${root.path}/${e.key}').readAsBytesSync(), e.value);
        }
      }
      expect(() => buildTestPackStage(4), throwsArgumentError);
    });
  });

  group('Test pack on a phone (A-REVOKE-1, A-RECALL-1)', () {
    late Directory tmp;
    late _Folder folder;
    final now = DateTime(2026, 12, 23, 12);
    // A child with the settings a new profile gets.
    final kid = KidProfile(
      id: 'kid',
      name: 'Kid',
      avatar: '🦊',
      birthday: DateTime(2022, 6, 1),
    );

    Future<PackSyncReport> sync(_Phone phone) =>
        phone.manager.syncAndRefillBuffer(
          profile: kid,
          targetDuration: OfflineBankDuration.min15,
          now: now,
        );

    Set<String> feed(_Phone phone) => {
          for (final p in PresentationEngine().buildQueue(
            profile: kid,
            catalog: phone.manager.cachedLibraryCards,
            count: 40,
            pendingLadderRungs: phone.manager.shippedLadderRungsFor(kid),
          ))
            p.card.id,
        };

    Iterable<String> zipRequests() =>
        folder.requests.where((u) => u.endsWith('.zip'));

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('yts_test_pack_phone_');
      folder = _Folder();
    });

    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test('stage 1 to 3 on a phone that has the cards, and on a new phone at each stage',
        () async {
      // Stage 1: all ten arrive on the smallest offline bank, and play.
      folder.upload(stages[0]);
      final phone = await _Phone.start(tmp, 'a', folder);
      final first = await sync(phone);
      expect(first.failedIds, isEmpty);
      expect(first.refusedCards, isEmpty);
      expect(first.downloadedCardIds.toSet(), allTen);
      expect(phone.banked, allTen);
      expect(feed(phone), allTen);

      // Stage 2: two withdrawn, one recalled.
      folder.upload(stages[1]);
      final second = await sync(phone);
      expect(second.failedIds, isEmpty);
      expect(second.rejectedUnapprovedIds, [testCardUnapproved]);
      expect(second.recalledCardIds, [testCardRecalled]);
      expect(second.downloadedCardIds, isEmpty);
      expect(zipRequests(), isEmpty);
      // Withdrawn cards keep playing from the saved copy.
      final withoutRecalled = {...allTen}..remove(testCardRecalled);
      expect(phone.banked, withoutRecalled);
      expect(feed(phone), withoutRecalled);
      expect(await phone.saved(testCardDropped), isTrue);
      expect(await phone.saved(testCardUnapproved), isTrue);
      // The recalled card is set aside, not deleted, and a parent is told.
      expect(await phone.saved(testCardRecalled), isFalse);
      expect(await phone.setAside(testCardRecalled), isTrue);
      final note = phone.manager.recalls.notes.single;
      expect(note.cardId, testCardRecalled);
      expect(note.note, contains('Test recall only'));

      // A new phone at stage 2 gets only the seven that are still "library".
      final newPhone = await _Phone.start(tmp, 'b', folder);
      folder.requests.clear();
      final fresh = await sync(newPhone);
      expect(fresh.failedIds, isEmpty);
      expect(fresh.downloadedCardIds.toSet(), firstSeven);
      expect(newPhone.banked, firstSeven);
      expect(zipRequests().length, 7);
      expect(newPhone.manager.recalls.notes, isEmpty);

      // Stage 3: the recall is lifted.
      folder.upload(stages[2]);
      final third = await sync(phone);
      expect(third.failedIds, isEmpty);
      expect(third.restoredCardIds, [testCardRecalled]);
      expect(phone.banked, allTen);
      expect(feed(phone), allTen);
      expect(await phone.saved(testCardRecalled), isTrue);
      expect(await phone.setAside(testCardRecalled), isFalse);

      // The new phone now gets the card back in the pack, and still never
      // the two withdrawn ones.
      folder.requests.clear();
      final late = await sync(newPhone);
      expect(late.failedIds, isEmpty);
      expect(late.downloadedCardIds, [testCardRecalled]);
      expect(newPhone.banked, {...firstSeven, testCardRecalled});
      expect(
        zipRequests().where((u) =>
            u.contains(testCardDropped) || u.contains(testCardUnapproved)),
        isEmpty,
      );
    });

    test('"Remove saved copy" at stage 2: the card comes back by download once stage 3 lifts the recall',
        () async {
      folder.upload(stages[0]);
      final phone = await _Phone.start(tmp, 'c', folder);
      await sync(phone);
      folder.upload(stages[1]);
      await sync(phone);
      expect(await phone.setAside(testCardRecalled), isTrue);

      await phone.manager.recalls.removeSavedCopy(testCardRecalled);
      expect(await phone.setAside(testCardRecalled), isFalse);
      expect(await phone.saved(testCardRecalled), isFalse);

      folder.upload(stages[2]);
      final report = await sync(phone);
      expect(report.failedIds, isEmpty);
      expect(report.downloadedCardIds, [testCardRecalled]);
      expect(await phone.saved(testCardRecalled), isTrue);
      expect(phone.banked, allTen);
    });
  });
}
