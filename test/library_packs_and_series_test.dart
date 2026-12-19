import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/engine/presentation_engine.dart';
import 'package:your_tiny_syllabus/models/app_settings.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/models/learning_card.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_provider.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_client.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_manager.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';

class _ToggleableWifiChecker implements NetworkConnectivityChecker {
  _ToggleableWifiChecker({this.wifi = true});
  bool wifi;

  @override
  Future<bool> isOnWifi() async => wifi;
}

List<int> _makeCardBundleZip(String cardId, String title) {
  final html = utf8.encode('<!doctype html><html><title>$title</title></html>');
  final manifest = utf8.encode(
    jsonEncode({'id': cardId, 'min_app_version': '1.0.0'}),
  );
  final archive = Archive()
    ..addFile(ArchiveFile('index.html', html.length, html))
    ..addFile(ArchiveFile('manifest.json', manifest.length, manifest));
  return ZipEncoder().encode(archive);
}

void main() {
  group('Pipeline 1: Library Packs, State Filtering, Wi-Fi Queueing & Series Resume', () {
    late Directory tempDir;
    late OfflineStorageManager storage;
    late InMemoryLibraryPackClient client;
    late _ToggleableWifiChecker wifi;
    late LibraryPackManager manager;

    final profile = KidProfile(
      id: 'kid_leo',
      name: 'Leo',
      avatar: '🦊',
      birthday: DateTime(2022, 6, 1), // age 4 in Dec 2026
      languageWeights: const {'en': 100, 'zh-TW': 0, 'es': 0},
      enabledTopics: const {'safety', 'colors'},
    );

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('yts_packs_test_');
      storage = OfflineStorageManager(
        rootDir: Directory('${tempDir.path}/buckets'),
        currentAppVersion: '1.0.0',
      );
      await storage.initialize();
      client = InMemoryLibraryPackClient();
      wifi = _ToggleableWifiChecker(wifi: true);
      manager = LibraryPackManager(
        storage: storage,
        httpClient: client,
        stateDir: Directory('${tempDir.path}/pack_state'),
        connectivityChecker: wifi,
        baseUrl: 'https://yourtinysyllabus.app/packs',
      );

      client.seedJson('/packs/index.json', {
        'schema_version': 1,
        'generated_at': '2026-12-06T23:30:00Z',
        'base_url': 'https://yourtinysyllabus.app/packs',
        'packs': [
          {
            'pack_id': 'safety_wildfire_v1',
            'version': 1,
            'title': 'Wildfire Car Safety',
            'topic': 'safety',
            'languages': ['en', 'zh-TW', 'es'],
            'min_age': 2,
            'max_age': 8,
            'min_app_version': '1.0.0',
            'manifest_path': 'safety_wildfire_v1/manifest.json',
            'card_count': 5,
            'estimated_minutes': 25,
          },
        ],
      });

      client.seedJson('/packs/safety_wildfire_v1/manifest.json', {
        'schema_version': 1,
        'pack_id': 'safety_wildfire_v1',
        'version': 1,
        'min_app_version': '1.0.0',
        'generated_at': '2026-12-06T23:30:00Z',
        'cards': [
          // Unapproved card in manifest MUST be rejected by the app!
          {
            'id': 'draft_unapproved_99',
            'state': 'in_review_2',
            'title': 'Unapproved Card',
            'topic': 'safety',
            'languages': ['en'],
            'min_age': 2,
            'max_age': 8,
            'estimated_seconds': 300,
            'bundle_path': 'safety_wildfire_v1/cards/draft_unapproved_99.zip',
          },
          {
            'id': '35-fire-park-clear',
            'state': 'library',
            'title': 'Park Clear',
            'topic': 'safety',
            'languages': ['en', 'zh-TW', 'es'],
            'min_age': 2,
            'max_age': 8,
            'estimated_seconds': 360,
            'series_id': 'wildfire_road_shield',
            'series_index': 2,
            'series_total': 4,
            'bundle_path': 'safety_wildfire_v1/cards/35-fire-park-clear.zip',
          },
          {
            'id': '34-fire-stay-in-car',
            'state': 'library',
            'title': 'Stay in the Car',
            'topic': 'safety',
            'languages': ['en', 'zh-TW', 'es'],
            'min_age': 2,
            'max_age': 8,
            'estimated_seconds': 360,
            'series_id': 'wildfire_road_shield',
            'series_index': 1,
            'series_total': 4,
            'bundle_path': 'safety_wildfire_v1/cards/34-fire-stay-in-car.zip',
          },
          {
            'id': '36-fire-seal-car',
            'state': 'library',
            'title': 'Seal the Car',
            'topic': 'safety',
            'languages': ['en', 'zh-TW', 'es'],
            'min_age': 2,
            'max_age': 8,
            'estimated_seconds': 360,
            'series_id': 'wildfire_road_shield',
            'series_index': 3,
            'series_total': 4,
            'bundle_path': 'safety_wildfire_v1/cards/36-fire-seal-car.zip',
          },
          {
            'id': '37-fire-get-low',
            'state': 'library',
            'title': 'Get Low',
            'topic': 'safety',
            'languages': ['en', 'zh-TW', 'es'],
            'min_age': 2,
            'max_age': 8,
            'estimated_seconds': 360,
            'series_id': 'wildfire_road_shield',
            'series_index': 4,
            'series_total': 4,
            'bundle_path': 'safety_wildfire_v1/cards/37-fire-get-low.zip',
          },
        ],
      });

      for (final id in [
        'draft_unapproved_99',
        '34-fire-stay-in-car',
        '35-fire-park-clear',
        '36-fire-seal-car',
        '37-fire-get-low',
      ]) {
        client.seedBytes(
          '/packs/safety_wildfire_v1/cards/$id.zip',
          _makeCardBundleZip(id, id),
        );
      }
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('downloads ONLY state == "library" cards in strict series order to meet offline minute buffer', () async {
      // 15-minute buffer -> needs 3 x 360s = 1080s (18 min >= 15 min)
      final report = await manager.syncAndRefillBuffer(
        profile: profile,
        targetDuration: OfflineBankDuration.min15,
        now: DateTime(2026, 12, 6),
      );

      expect(report.fetchedIndex, isTrue);
      expect(report.rejectedUnapprovedIds, ['draft_unapproved_99']);
      expect(await storage.hasLibraryCard('draft_unapproved_99'), isFalse);

      // Must download episodes 1 -> 2 -> 3 in strict ascending order!
      expect(
        report.downloadedCardIds,
        ['34-fire-stay-in-car', '35-fire-park-clear', '36-fire-seal-car'],
      );
      expect(report.cachedUnplayedMinutes, greaterThanOrEqualTo(15));
    });

    test('prefetches next unplayed card on Wi-Fi when a card completes, and makes ZERO network calls off Wi-Fi', () async {
      await manager.syncAndRefillBuffer(
        profile: profile,
        targetDuration: OfflineBankDuration.min15,
        now: DateTime(2026, 12, 6),
      );

      // Mark episode 1 as seen/completed -> unplayed buffer drops from 18 min to 12 min (< 15 min).
      final afterOne = profile
          .recordSeen(
            SeenCardRecord(
              cardId: '34-fire-stay-in-car',
              title: 'Stay in the Car',
              languageCode: 'en',
              topic: 'safety',
              seenAt: DateTime(2026, 12, 6, 10),
            ),
          )
          .recordSeriesProgress('wildfire_road_shield', 1, seriesTotal: 4);

      // Off Wi-Fi (cellular disabled by default): ZERO network calls!
      wifi.wifi = false;
      final callsBeforeOffline = client.requestCount;
      final offlineReport = await manager.onCardPlayed(
        profile: afterOne,
        targetDuration: OfflineBankDuration.min15,
        allowCellular: false,
        now: DateTime(2026, 12, 6, 10, 5),
      );
      expect(offlineReport.skippedDueToOffline, isTrue);
      expect(client.requestCount, callsBeforeOffline);
      expect(await storage.hasLibraryCard('37-fire-get-low'), isFalse);

      // Back on Wi-Fi -> prefetches episode 4 from back of queue!
      wifi.wifi = true;
      final wifiReport = await manager.onCardPlayed(
        profile: afterOne,
        targetDuration: OfflineBankDuration.min15,
        allowCellular: false,
        now: DateTime(2026, 12, 6, 10, 10),
      );
      expect(wifiReport.downloadedCardIds, ['37-fire-get-low']);
      expect(await storage.hasLibraryCard('37-fire-get-low'), isTrue);
    });

    test('PresentationEngine resumes series strictly where the child left off and resets after series_total', () async {
      await manager.syncAndRefillBuffer(
        profile: profile,
        targetDuration: OfflineBankDuration.min30,
        now: DateTime(2026, 12, 6),
      );

      final catalog = [
        ...manager.cachedLibraryCards,
        const LearningCard(
          id: 'standalone_color',
          title: 'Blue Circle',
          topic: 'colors',
          languages: ['en'],
          minAge: 2,
          maxAge: 8,
        ),
      ];
      final engine = PresentationEngine(sameCardCooldown: 15, random: Random(7));

      // Child has completed episodes 1 and 2 of 4.
      final resumedProfile = profile
          .recordSeriesProgress('wildfire_road_shield', 1, seriesTotal: 4)
          .recordSeriesProgress('wildfire_road_shield', 2, seriesTotal: 4);
      expect(resumedProfile.seriesProgress['wildfire_road_shield'], 2);

      final queue = engine.buildQueue(
        profile: resumedProfile,
        catalog: catalog,
        count: 3,
        now: DateTime(2026, 12, 6),
        libraryOrder: LibraryOrder.catalog,
      );

      // Must resume strictly with episode 3 -> episode 4!
      expect(queue[0].card.id, '36-fire-seal-car');
      expect(queue[1].card.id, '37-fire-get-low');

      // After completing episode 4 of 4, seriesProgress resets to 0 so next cycle starts at 1.
      final finished = resumedProfile
          .recordSeriesProgress('wildfire_road_shield', 4, seriesTotal: 4);
      expect(finished.seriesProgress['wildfire_road_shield'], 0);
    });

    test('HttpLibraryPackClient uses plain GET with zero Cookie header and honors 304 Not Modified', () async {
      String? seenCookieHeader;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) async {
        seenCookieHeader = req.headers.value('cookie');
        final inm = req.headers.value('if-none-match');
        if (inm == '"v1"') {
          req.response
            ..statusCode = HttpStatus.notModified
            ..headers.set('etag', '"v1"');
          await req.response.close();
          return;
        }
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.set('etag', '"v1"')
          ..write('{"schema_version":1,"packs":[]}');
        await req.response.close();
      });

      final httpClient = HttpLibraryPackClient();
      addTearDown(httpClient.dispose);

      final uri = Uri.parse('http://127.0.0.1:${server.port}/packs/index.json');
      final first = await httpClient.getJson(uri);
      expect(first.statusCode, 200);
      expect(first.etag, '"v1"');
      expect(seenCookieHeader, isNull);

      final second = await httpClient.getJson(uri, ifNoneMatch: first.etag);
      expect(second.notModified, isTrue);
      expect(second.statusCode, 304);
    });
  });
}
