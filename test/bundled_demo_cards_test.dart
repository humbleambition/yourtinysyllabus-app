import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/app.dart';
import 'package:your_tiny_syllabus/core/wake_lock_controller.dart';
import 'package:your_tiny_syllabus/models/app_settings.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/models/learning_card.dart';
import 'package:your_tiny_syllabus/player/card_feed_view.dart';
import 'package:your_tiny_syllabus/player/local_card_server.dart';
import 'package:your_tiny_syllabus/services/billing/billing_provider.dart';
import 'package:your_tiny_syllabus/services/billing/fake_store_billing_adapter.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_source.dart';
import 'package:your_tiny_syllabus/services/library_packs/pack_checks.dart';
import 'package:your_tiny_syllabus/storage/app_state_store.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';
import 'package:your_tiny_syllabus/ui/gate/parent_gate.dart';

class _RealHttpOverrides extends HttpOverrides {}

class _NoWakeLock implements WakeLockAdapter {
  @override
  Future<void> enable() async {}

  @override
  Future<void> disable() async {}
}

class _DiskAssetBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async {
    final file = File(key);
    if (!await file.exists()) {
      throw FlutterError('Asset not found: $key');
    }
    final bytes = await file.readAsBytes();
    return ByteData.sublistView(bytes);
  }
}

class _MemoryAssetBundle extends CachingAssetBundle {
  _MemoryAssetBundle(this.assets);

  final Map<String, Uint8List> assets;

  @override
  Future<ByteData> load(String key) async {
    final bytes = assets[key];
    if (bytes == null) {
      throw FlutterError('Asset not found: $key');
    }
    return ByteData.sublistView(bytes);
  }
}

Uint8List _encodeZip(Map<String, List<int>> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Future<void> _settle(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 60 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
  }
}

void main() {
  const removedStarterIds = {
    'card_en_colors',
    'card_zhtw_animals',
    'card_es_numbers',
    'card_drag_star',
  };
  const excludedV2Ids = {
    '05-frog-discovery',
    '12-animal-homes',
    '73-mountain-fire',
    '74-peekaboo-owl',
    '46-mystery-packets',
    '58-star-box-1',
    '59-star-box-2',
    '60-star-box-3',
    '61-star-box-4',
  };

  group('Bundled 20-card demo set integrity & fail-closed checks', () {
    test('manifest matches LearningCard.bundledSamples 1:1, passes pack checks, and ships working audio', () {
      final manifestFile = File('assets/sample_cards/manifest.json');
      expect(manifestFile.existsSync(), isTrue);
      final manifest =
          jsonDecode(manifestFile.readAsStringSync()) as Map<String, dynamic>;
      expect(manifest['schema_version'], 1);
      expect(manifest['pack_id'], 'bundled_demo_v1');

      final rawCards = [
        for (final entry in (manifest['cards'] as List).whereType<Map>())
          Map<String, dynamic>.from(entry),
      ];
      expect(rawCards.length, 20);
      expect(LearningCard.bundledSamples.length, 20);
      expect(
        checkPacks([(packId: 'bundled_demo_v1', cards: rawCards)]),
        isEmpty,
      );

      final ageCoverage = {for (var a = 2; a <= 8; a++) a: 0};
      final seriesEpisodes = <int>[];

      for (var i = 0; i < rawCards.length; i++) {
        final raw = rawCards[i];
        final card = LearningCard.bundledSamples[i];
        expect(raw['id'], card.id);
        expect(raw['state'], 'library');
        expect(removedStarterIds.contains(card.id), isFalse, reason: card.id);
        expect(excludedV2Ids.contains(card.id), isFalse, reason: card.id);

        expect(raw['topic'], card.topic, reason: card.id);
        expect(raw['languages'], card.languages, reason: card.id);
        expect(raw['age_set'], card.ageSet, reason: card.id);
        expect(raw['min_age'], card.minAge, reason: card.id);
        expect(raw['max_age'], card.maxAge, reason: card.id);
        expect(raw['series_id'], card.seriesId, reason: card.id);
        expect(raw['series_index'], card.seriesOrder, reason: card.id);
        expect(raw['series_total'], card.seriesTotal, reason: card.id);
        expect(raw['sha256'], card.sha256, reason: card.id);

        final rawLadder = raw['ladder'] as Map?;
        expect(rawLadder?['id'], card.ladderRungId, reason: card.id);
        expect(rawLadder?['level'], card.ladderLevel, reason: card.id);
        expect(
          rawLadder?['needs'] ?? const <String>[],
          card.ladderNeeds,
          reason: card.id,
        );

        for (final age in card.ageSet!) {
          ageCoverage[age] = ageCoverage[age]! + 1;
        }
        if (card.seriesId == 'how_lights_changed') {
          expect(card.seriesTotal, 4);
          expect(card.ageSet, [3, 4, 5]);
          seriesEpisodes.add(card.seriesOrder!);
        }

        final zipFile = File('assets/sample_cards/${raw['bundle_path']}');
        expect(zipFile.existsSync(), isTrue, reason: card.id);
        final zipBytes = zipFile.readAsBytesSync();
        expect(zipBytes.length, raw['size_bytes'], reason: card.id);
        expect(
          sha256.convert(zipBytes).toString(),
          raw['sha256'],
          reason: card.id,
        );

        final archive = ZipDecoder().decodeBytes(zipBytes);
        final files = <String, List<int>>{};
        for (final entry in archive) {
          if (!entry.isFile) continue;
          expect(entry.name.startsWith('/'), isFalse, reason: entry.name);
          expect(entry.name.contains('..'), isFalse, reason: entry.name);
          files[entry.name] = entry.content as List<int>;
        }
        expect(files.containsKey('index.html'), isTrue, reason: card.id);
        expect(files.containsKey('manifest.json'), isTrue, reason: card.id);

        final zipManifest = jsonDecode(
          utf8.decode(files['manifest.json']!),
        ) as Map<String, dynamic>;
        expect(zipManifest['state'], 'library', reason: card.id);
        expect(
          packCardFault(zipManifest, requireSeriesTotal: true),
          isNull,
          reason: card.id,
        );

        for (final lang in card.languages) {
          final clips = files.entries.where(
            (e) =>
                e.key.startsWith('voice/$lang/') &&
                e.key.endsWith('.mp3') &&
                e.value.isNotEmpty,
          );
          expect(
            clips,
            isNotEmpty,
            reason: '${card.id} missing non-empty MP3 clips for $lang',
          );
        }
      }

      for (var age = 2; age <= 8; age++) {
        expect(ageCoverage[age], greaterThan(0), reason: 'age $age');
      }
      expect(seriesEpisodes, [1, 2, 3, 4]);

      final busHop = LearningCard.bundledSamples
          .firstWhere((c) => c.id == '54-bus-hop');
      final reverse = LearningCard.bundledSamples
          .firstWhere((c) => c.id == '55-reverse-machine');
      expect(busHop.ladderRungId, 'math-bus-hop-combine');
      expect(reverse.ladderNeeds, contains('math-bus-hop-combine'));
    });
  });

  group('LocalCardServer bundled ZIP serving & fail-closed gate', () {
    test('serves bundled ZIP HTML with CSP, shared JS, and MP3 byte ranges', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = LocalCardServer(assetBundle: _DiskAssetBundle());
        await server.start();
        addTearDown(server.stop);

        final client = HttpClient();
        addTearDown(client.close);

        final htmlReq = await client.getUrl(
          server.urlForBundledCard('72-balloon-liftoff'),
        );
        final htmlRes = await htmlReq.close();
        final htmlBody = await utf8.decoder.bind(htmlRes).join();
        expect(htmlRes.statusCode, HttpStatus.ok);
        expect(htmlRes.headers.contentType?.mimeType, 'text/html');
        expect(htmlRes.headers.value('content-security-policy'), isNotNull);
        expect(htmlBody, contains('yts-core.js'));

        final jsReq = await client.getUrl(
          server.urlForBundledCard(
            '72-balloon-liftoff',
            entryFile: '_shared/yts-core.js',
          ),
        );
        final jsRes = await jsReq.close();
        await jsRes.drain<void>();
        expect(jsRes.statusCode, HttpStatus.ok);

        final rangeReq = await client.getUrl(
          server.urlForBundledCard(
            '72-balloon-liftoff',
            entryFile: 'voice/en/hook.mp3',
          ),
        );
        rangeReq.headers.set(HttpHeaders.rangeHeader, 'bytes=0-63');
        final rangeRes = await rangeReq.close();
        final bytes = await rangeRes.fold<List<int>>(
          [],
          (acc, chunk) => acc..addAll(chunk),
        );
        expect(rangeRes.statusCode, HttpStatus.partialContent);
        expect(rangeRes.headers.value('accept-ranges'), 'bytes');
        expect(rangeRes.headers.value('content-range'), startsWith('bytes 0-63/'));
        expect(bytes.length, 64);

        final traversalReq = await client.getUrl(
          Uri.parse(
            '${server.baseUrl}/assets/sample_cards/72-balloon-liftoff/../../pubspec.yaml',
          ),
        );
        final traversalRes = await traversalReq.close();
        await traversalRes.drain<void>();
        expect(traversalRes.statusCode, isNot(HttpStatus.ok));
      }, _RealHttpOverrides());
    });

    test('fails closed on non-library manifest state, bad ZIP state, missing ZIP state, and Zip Slip', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final goodHtml = utf8.encode('<!doctype html><html><body>OK</body></html>');
        final draftManifest = utf8.encode(
          jsonEncode({'id': 'zip_draft', 'state': 'prod_draft'}),
        );
        final missingStateManifest =
            utf8.encode(jsonEncode({'id': 'zip_no_state'}));
        final libraryManifest = utf8.encode(
          jsonEncode({'id': 'zip_slip', 'state': 'library'}),
        );

        final bundle = _MemoryAssetBundle({
          'assets/sample_cards/manifest.json': Uint8List.fromList(
            utf8.encode(
              jsonEncode({
                'schema_version': 1,
                'cards': [
                  {
                    'id': 'manifest_draft',
                    'state': 'prod_draft',
                    'bundle_path': 'cards/manifest_draft.zip',
                  },
                  {
                    'id': 'zip_draft',
                    'state': 'library',
                    'bundle_path': 'cards/zip_draft.zip',
                  },
                  {
                    'id': 'zip_no_state',
                    'state': 'library',
                    'bundle_path': 'cards/zip_no_state.zip',
                  },
                  {
                    'id': 'zip_slip',
                    'state': 'library',
                    'bundle_path': 'cards/zip_slip.zip',
                  },
                ],
              }),
            ),
          ),
          'assets/sample_cards/cards/manifest_draft.zip': _encodeZip({
            'index.html': goodHtml,
            'manifest.json': utf8.encode(
              jsonEncode({'id': 'manifest_draft', 'state': 'library'}),
            ),
          }),
          'assets/sample_cards/manifest_draft/index.html':
              Uint8List.fromList(goodHtml),
          'assets/sample_cards/cards/zip_draft.zip': _encodeZip({
            'index.html': goodHtml,
            'manifest.json': draftManifest,
          }),
          'assets/sample_cards/cards/zip_no_state.zip': _encodeZip({
            'index.html': goodHtml,
            'manifest.json': missingStateManifest,
          }),
          'assets/sample_cards/cards/zip_slip.zip': _encodeZip({
            'index.html': goodHtml,
            'manifest.json': libraryManifest,
            '../evil.txt': utf8.encode('nope'),
          }),
        });

        final server = LocalCardServer(assetBundle: bundle);
        await server.start();
        addTearDown(server.stop);

        final client = HttpClient();
        addTearDown(client.close);

        for (final cardId in const [
          'manifest_draft',
          'zip_draft',
          'zip_no_state',
          'zip_slip',
        ]) {
          final req = await client.getUrl(server.urlForBundledCard(cardId));
          final res = await req.close();
          await res.drain<void>();
          expect(
            res.statusCode,
            HttpStatus.notFound,
            reason: '$cardId should be refused fail-closed',
          );
        }
      }, _RealHttpOverrides());
    });
  });

  group('Kids Zone demo feed widget check', () {
    testWidgets('shows curated demo cards with zh-TW Zhuyin flag and keeps Parent Gate intact', (tester) async {
      final dir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('yts_demo_widget_'),
      );
      addTearDown(() async {
        await tester.runAsync(() async {
          if (dir != null && await dir.exists()) {
            await dir.delete(recursive: true);
          }
        });
      });

      final store = AppStateStore(directory: dir!);
      await tester.runAsync(
        () => store.save(
          AppSettings(
            onboardingCompleted: true,
            libraryPackMode: LibraryPackMode.bundled,
            profiles: [
              KidProfile(
                id: 'kid_zh',
                name: 'Momo',
                avatar: '🦊',
                birthday: DateTime(2022, 6, 1),
                showZhuyin: true,
                languageWeights: const {'en': 0, 'zh-TW': 100, 'es': 0},
              ),
            ],
            activeProfileId: 'kid_zh',
          ),
        ),
      );

      await tester.pumpWidget(
        YourTinySyllabusApp(
          stateStore: store,
          wakeLockController: SmartWakeLockController(adapter: _NoWakeLock()),
          offlineStorageManager:
              OfflineStorageManager(rootDir: Directory('${dir.path}/buckets')),
          billingProvider:
              StoreBillingProvider(adapter: FakeStoreBillingAdapter()),
        ),
      );

      await _settle(
        tester,
        () => find.byType(CardFeedView).evaluate().isNotEmpty,
      );

      final feed = tester.widget<CardFeedView>(find.byType(CardFeedView));
      expect(feed.items, isNotEmpty);
      final ids = {for (final item in feed.items) item.cardId};
      expect(ids, contains('72-balloon-liftoff'));
      for (final oldId in removedStarterIds) {
        expect(ids.contains(oldId), isFalse, reason: oldId);
      }
      final zhItems =
          feed.items.where((item) => item.languageCode == 'zh-TW').toList();
      expect(zhItems, isNotEmpty);
      expect(zhItems.first.url.queryParameters['lang'], 'zh-TW');
      expect(zhItems.first.url.queryParameters['zhuyin'], '1');
      expect(find.byType(ParentGateHoldCorner), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(minutes: 5));
    });
  });
}
