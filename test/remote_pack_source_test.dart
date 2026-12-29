import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/engine/presentation_engine.dart';
import 'package:your_tiny_syllabus/models/app_settings.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_provider.dart';
import 'package:your_tiny_syllabus/services/library_packs/device_wifi_checker.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_client.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_manager.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_models.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_source.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';
import 'package:your_tiny_syllabus/ui/parent/content_controls_tab.dart';

class _Wifi implements NetworkConnectivityChecker {
  bool on = true;
  @override
  Future<bool> isOnWifi() async => on;
}

/// Fake host keyed by the full address, so the wrong host is a miss.
class _Hosts implements LibraryPackHttpClient {
  final files = <String, Object>{};
  final etags = <String, String>{};
  final requests = <String>[];
  final sentEtags = <String?>[];
  void Function(String url)? onRequest;

  @override
  Future<PackHttpResponse> getJson(Uri uri, {String? ifNoneMatch}) async {
    requests.add('$uri');
    sentEtags.add(ifNoneMatch);
    onRequest?.call('$uri');
    final body = files['$uri'];
    if (body == null) throw HttpException('404', uri: uri);
    final etag = etags['$uri'];
    if (etag != null && etag == ifNoneMatch) {
      return PackHttpResponse(
          statusCode: 304, body: '', etag: etag, notModified: true);
    }
    return PackHttpResponse(
      statusCode: 200,
      body: body is String ? body : jsonEncode(body),
      etag: etag,
    );
  }

  @override
  Future<Uint8List> getBytes(Uri uri) async {
    requests.add('$uri');
    onRequest?.call('$uri');
    final body = files['$uri'];
    if (body == null) throw HttpException('404', uri: uri);
    return body as Uint8List;
  }
}

Uint8List _zip(Map<String, Object?> files) {
  final archive = Archive();
  for (final e in {'index.html': '<html></html>', ...files}.entries) {
    final v = e.value;
    final data = utf8.encode(v is String ? v : jsonEncode(v));
    archive.addFile(ArchiveFile(e.key, data.length, data));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Map<String, dynamic> _card(String id, [Map<String, dynamic> extra = const {}]) =>
    {
      'id': id,
      'state': 'library',
      'title': id,
      'topic': 'animals',
      'languages': ['en'],
      'age_set': [3, 4, 5],
      'estimated_seconds': 60,
      'bundle_path': 'p1/cards/$id.zip',
      ...extra,
    };

const _vps = 'https://packs.example.com/packs';
const _cdn = 'https://cdn.example.net/yts';

void main() {
  group('Pack source resolution', () {
    test('a folder or a full manifest address both give the index address', () {
      for (final url in [_vps, '$_vps/', ' $_vps ', '$_vps/index.json']) {
        final s = LibraryPackSourceConfig(manifestUrl: url).resolve();
        expect('${s.indexUri}', '$_vps/index.json', reason: url);
        expect('${s.manifestUri('p1/manifest.json')}', '$_vps/p1/manifest.json');
      }
      final named =
          const LibraryPackSourceConfig(manifestUrl: '$_vps/v2.json').resolve();
      expect('${named.indexUri}', '$_vps/v2.json');
      expect('${const LibraryPackSourceConfig(manifestUrl: ' ').resolve().indexUri}',
          'https://yourtinysyllabus.app/packs/index.json');
    });

    test('a CDN is tried first for ZIPs and never used for manifests', () {
      final s = const LibraryPackSourceConfig(manifestUrl: _vps, cdnBaseUrl: _cdn)
          .resolve();
      expect(s.manifestUri('p1/manifest.json').host, 'packs.example.com');
      expect(s.bundleUris('p1/a.zip').map((u) => '$u'),
          ['$_cdn/p1/a.zip', '$_vps/p1/a.zip']);
    });

    test('unsafe addresses resolve to local only and are not repeated back', () {
      for (final url in [
        'http://packs.example.com/packs',
        'ftp://packs.example.com/packs',
        'file:///sdcard/packs',
        'packs.example.com/packs',
        'https://',
        'https://user:hunter2@packs.example.com/packs',
        'https://packs.example.com/packs?sig=hunter2',
        'https://packs.example.com/packs#hunter2',
        'https://packs.example.com/packs/../private',
        'https://packs.example.com/%2e%2e/private',
        'https://packs.example.com/my packs',
      ]) {
        for (final config in [
          LibraryPackSourceConfig(manifestUrl: url),
          LibraryPackSourceConfig(manifestUrl: _vps, cdnBaseUrl: url),
        ]) {
          final s = config.resolve();
          expect(s.isRemote, isFalse, reason: url);
          expect(s.problem, isNotNull, reason: url);
          expect(s.problem, isNot(contains('hunter2')));
        }
      }
    });

    test('settings save the source; old saves stay remote, unknown modes do not',
        () {
      const custom = AppSettings(
        libraryPackMode: LibraryPackMode.bundled,
        libraryPacksBaseUrl: _vps,
        libraryPacksCdnBaseUrl: _cdn,
      );
      final back = AppSettings.fromJson(
          jsonDecode(jsonEncode(custom.toJson())) as Map<String, dynamic>);
      expect(back.libraryPackMode, LibraryPackMode.bundled);
      expect(back.libraryPacksBaseUrl, _vps);
      expect(back.libraryPacksCdnBaseUrl, _cdn);

      expect(AppSettings.fromJson(const {}).libraryPackSource.resolve().isRemote,
          isTrue);
      expect(const AppSettings().toJson(), isNot(contains('libraryPacksBaseUrl')));
      expect(
          AppSettings.fromJson(const {'libraryPackMode': 'torrent'})
              .libraryPackMode,
          LibraryPackMode.bundled);
    });

    test('pack paths cannot point at another host', () {
      for (final path in [
        'https://evil.example/a.zip',
        '//evil.example/a.zip',
        'p1//a.zip',
        'p1/%2e%2e/a.zip',
        'p1/a.zip?id=1',
        '../a.zip',
      ]) {
        expect(() => PackCardDescriptor.fromJson(_card('a', {'bundle_path': path})),
            throwsFormatException,
            reason: path);
      }
    });
  });

  group('Device Wi-Fi check', () {
    test('only Wi-Fi or cable counts; no answer means no', () async {
      Future<bool> on(List<ConnectivityResult> r) =>
          DeviceWifiChecker(check: () async => r).isOnWifi();
      expect(await on([ConnectivityResult.wifi]), isTrue);
      expect(await on([ConnectivityResult.ethernet]), isTrue);
      expect(await on([ConnectivityResult.mobile]), isFalse);
      expect(await on([ConnectivityResult.mobile, ConnectivityResult.vpn]), isFalse);
      expect(await on([ConnectivityResult.none]), isFalse);
      expect(
          await DeviceWifiChecker(check: () async => throw StateError('x'))
              .isOnWifi(),
          isFalse);
    });

    test('the app uses it for library packs', () {
      expect(File('lib/app.dart').readAsStringSync(),
          contains('widget.connectivityChecker ?? DeviceWifiChecker()'));
    });
  });

  group('Remote packs', () {
    late Directory tmp;
    late OfflineStorageManager storage;
    late _Hosts hosts;
    late _Wifi wifi;
    late LibraryPackManager manager;
    final now = DateTime(2026, 12, 22);
    final kid = KidProfile(
      id: 'kid',
      name: 'Kid',
      avatar: '🦊',
      birthday: DateTime(2022, 6, 1),
      languageWeights: const {'en': 100},
      enabledTopics: const {'animals'},
    );

    LibraryPackManager newManager() => LibraryPackManager(
          storage: storage,
          httpClient: hosts,
          stateDir: Directory('${tmp.path}/state'),
          connectivityChecker: wifi,
          source: const LibraryPackSourceConfig(manifestUrl: _vps),
        );

    void seed(String base, List<Map<String, dynamic>> cards) {
      hosts.files['$base/index.json'] = {
        'schema_version': 1,
        'packs': [
          {'pack_id': 'p1', 'topic': 'animals', 'manifest_path': 'p1/manifest.json'},
        ],
      };
      hosts.files['$base/p1/manifest.json'] = {
        'schema_version': 1,
        'pack_id': 'p1',
        'cards': cards,
      };
      for (final c in cards) {
        hosts.files['$base/${c['bundle_path']}'] = _zip({
          'manifest.json': {'id': c['id']},
        });
      }
    }

    Future<PackSyncReport> sync({bool cellular = false}) =>
        manager.syncAndRefillBuffer(
          profile: kid,
          targetDuration: OfflineBankDuration.min15,
          allowCellular: cellular,
          now: now,
        );

    Set<String> banked() => {for (final c in manager.cachedLibraryCards) c.id};

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('yts_source_');
      storage = OfflineStorageManager(rootDir: Directory('${tmp.path}/b'));
      await storage.initialize();
      hosts = _Hosts();
      wifi = _Wifi();
      manager = newManager();
    });

    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test('switching to bundled, or to a bad address, keeps the bank and makes no calls',
        () async {
      seed(_vps, [_card('a')]);
      expect((await sync()).downloadedCardIds, ['a']);
      hosts.requests.clear();

      manager.source =
          const LibraryPackSourceConfig(mode: LibraryPackMode.bundled);
      final local = await sync(cellular: true);
      expect(local.skippedLocalOnly, isTrue);
      expect(local.hasErrors, isFalse);

      manager.source =
          const LibraryPackSourceConfig(manifestUrl: 'http://bad.example/packs');
      final bad = await sync();
      expect(bad.skippedLocalOnly, isTrue);
      expect(bad.failedIds, contains('source'));

      expect(hosts.requests, isEmpty);
      expect(banked(), {'a'});
      expect(await storage.hasLibraryCard('a'), isTrue);
    });

    test('off Wi-Fi nothing is fetched unless mobile data is allowed', () async {
      seed(_vps, [_card('a')]);
      wifi.on = false;
      expect((await sync()).skippedDueToOffline, isTrue);
      expect(hosts.requests, isEmpty);
      expect((await sync(cellular: true)).downloadedCardIds, ['a']);
    });

    test('ETags of one source are never sent to another, also after a restart',
        () async {
      const other = 'https://other.example.org/packs';
      seed(_vps, [_card('a')]);
      seed(other, [_card('b')]);
      for (final base in [_vps, other]) {
        hosts.etags['$base/index.json'] = 'same';
        hosts.etags['$base/p1/manifest.json'] = 'same';
      }
      await sync();
      hosts.sentEtags.clear();
      await sync();
      expect(hosts.sentEtags, ['same', 'same']);

      manager = newManager()
        ..source = const LibraryPackSourceConfig(manifestUrl: other);
      hosts.sentEtags.clear();
      expect((await sync()).downloadedCardIds, ['b']);
      expect(hosts.sentEtags, [null, null]);
      expect(banked(), {'a', 'b'});
    });

    test('a sync stops when the source is switched off under it', () async {
      seed(_vps, [_card('a'), _card('b')]);
      hosts.onRequest = (url) {
        if (url.endsWith('.zip')) {
          manager.source =
              const LibraryPackSourceConfig(mode: LibraryPackMode.bundled);
        }
      };
      expect((await sync()).downloadedCardIds, isEmpty);
      expect(hosts.requests.where((u) => u.endsWith('.zip')).length, 1);
      expect(banked(), isEmpty);
    });

    test('ZIPs come from the CDN, or from beside the manifest when it fails',
        () async {
      seed(_vps, [_card('a'), _card('b')]);
      hosts.files['$_cdn/p1/cards/a.zip'] =
          hosts.files.remove('$_vps/p1/cards/a.zip')!;
      manager.source =
          const LibraryPackSourceConfig(manifestUrl: _vps, cdnBaseUrl: _cdn);
      expect((await sync()).downloadedCardIds, ['a', 'b']);
      expect(hosts.requests, isNot(contains('$_cdn/index.json')));
    });

    test('only state "library" installs; every other or missing state is refused',
        () async {
      seed(_vps, [
        _card('ok'),
        for (final (i, s)
            in ['approved', 'in_review_2', 'Library', '', null, true].indexed)
          _card('no$i', {'state': s}),
      ]);
      final report = await sync();
      expect(report.downloadedCardIds, ['ok']);
      expect(report.rejectedUnapprovedIds,
          ['no0', 'no1', 'no2', 'no3', 'no4', 'no5']);
      expect(hosts.requests.where((u) => u.contains('/no')), isEmpty);
    });

    test('a ZIP that names another state is refused although the manifest says library',
        () async {
      seed(_vps, [_card('a')]);
      hosts.files['$_vps/p1/cards/a.zip'] = _zip({
        'manifest.json': {'state': 'returned_1'},
      });
      final report = await sync();
      expect(report.failedIds, contains('a'));
      expect(banked(), isEmpty);
      expect(await storage.hasLibraryCard('a'), isFalse);
    });

    test('bad ages refuse the card; one bad episode or total refuses the series',
        () async {
      Map<String, dynamic> ep(String id, String series, Object? i, Object? total,
              [Map<String, dynamic> extra = const {}]) =>
          _card(id, {
            'series_id': series,
            'series_index': i,
            'series_total': total,
            ...extra,
          });
      seed(_vps, [
        _card('gap', {'age_set': [3, 5], 'min_age': 3, 'max_age': 5}),
        _card('outside', {'age_set': [1, 2, 3, 4]}),
        ep('m1', 'mixed', 1, 2),
        ep('m2', 'mixed', 2, 3),
        ep('r1', 'range', 1, 2),
        ep('r2', 'range', 3, 2),
        ep('g1', 'gappy', 1, 2),
        ep('g2', 'gappy', 2, 2, {'age_set': [3, 5]}),
        ep('t1', 'text', 1, '2'),
        ep('n1', 'noindex', null, 2),
        ep('p1', 'past', 1, 2),
        ep('p3', 'past', 3, null),
        ep('ok1', 'good', 1, 2),
        ep('ok2', 'good', 2, 2),
      ]);
      final report = await sync();
      expect(report.downloadedCardIds, ['ok1', 'ok2']);
      expect(report.refusedCards.keys.toSet(), {
        'gap', 'outside', 'm1', 'm2', 'r1', 'r2', 'g1', 'g2', 't1', 'n1', 'p1', 'p3',
      });
    });

    test('a missing or invalid index or manifest installs nothing, keeps the bank and recovers',
        () async {
      seed(_vps, [_card('a')]);
      hosts.etags['$_vps/index.json'] = 'good';
      await sync();
      final goodIndex = hosts.files['$_vps/index.json']!;
      final goodManifest = hosts.files['$_vps/p1/manifest.json']!;

      final broken = <Object?>[
        null,
        '<html>Not found</html>',
        '[]',
        '',
        {'schema_version': 1},
        {'schema_version': 2, 'packs': [], 'cards': []},
        {'schema_version': 1, 'packs': 'x', 'pack_id': 'p1', 'cards': 'x'},
        {'schema_version': 1, 'packs': [1], 'pack_id': 'p1', 'cards': [1]},
      ];
      for (final target in ['index.json', 'p1/manifest.json']) {
        for (final bad in [
          ...broken,
          if (target != 'index.json') ...[
            {'pack_id': 'other', 'cards': [_card('b')]},
            {'cards': [_card('b')]},
          ],
        ]) {
          seed(_vps, [_card('a'), _card('b')]);
          hosts.etags['$_vps/index.json'] = 'bad';
          if (bad == null) {
            hosts.files.remove('$_vps/$target');
          } else {
            hosts.files['$_vps/$target'] = bad;
          }
          final report = await sync();
          expect(report.downloadedCardIds, isEmpty, reason: '$target $bad');
          expect(report.failedIds, contains(target), reason: '$target $bad');
          expect(banked(), {'a'});
        }
        // The broken answer was not remembered with its ETag.
        hosts.files['$_vps/index.json'] = goodIndex;
        hosts.files['$_vps/p1/manifest.json'] = goodManifest;
        expect((await sync()).hasErrors, isFalse);
      }
    });

    test('a card that loses "library" later is not deleted: it keeps playing here and is never downloaded again (A-REVOKE-1)',
        () async {
      Map<String, dynamic> ep(int i, [Map<String, dynamic> extra = const {}]) =>
          _card('ep$i', {
            'series_id': 's',
            'series_index': i,
            'series_total': 2,
            ...extra,
          });
      final all = {'a', 'b', 'c', 'ep1', 'ep2'};
      Set<String> feed() => {
            for (final p in PresentationEngine().buildQueue(
              profile: kid,
              catalog: manager.cachedLibraryCards,
              count: 30,
              pendingLadderRungs: manager.shippedLadderRungsFor(kid),
            ))
              p.card.id,
          };
      Future<void> expectAllStillPlay(String why) async {
        expect(banked(), all, reason: why);
        expect(feed(), all, reason: why);
        for (final id in all) {
          expect(
              await File('${storage.libraryBucketDir.path}/$id/index.html')
                  .exists(),
              isTrue,
              reason: '$why $id');
        }
      }

      seed(_vps, [_card('a'), _card('b'), _card('c'), ep(1), ep(2)]);
      expect((await sync()).downloadedCardIds.toSet(), all);

      // One card sent back (with new files), one with its state gone, one
      // dropped from the pack, one episode of a series sent back.
      final revoked = [
        _card('a', {'state': 'returned_1', 'sha256': 'new'}),
        _card('b', {'state': null}),
        ep(1),
        ep(2, {'state': 'returned_1'}),
      ];
      seed(_vps, revoked);
      hosts.requests.clear();
      final report = await sync();
      expect(report.downloadedCardIds, isEmpty);
      expect(report.rejectedUnapprovedIds.toSet(), {'a', 'b', 'ep2'});
      expect(hosts.requests.where((u) => u.endsWith('.zip')), isEmpty);
      await expectAllStillPlay('after the revoking sync');

      storage = OfflineStorageManager(rootDir: Directory('${tmp.path}/b'));
      await storage.initialize();
      manager = newManager();
      await sync();
      await expectAllStillPlay('after a restart and another sync');

      hosts.files['$_vps/index.json'] = {'schema_version': 1, 'packs': []};
      await sync();
      await expectAllStillPlay('after the whole pack is withdrawn');

      // A phone that never had them does not get them.
      seed(_vps, revoked);
      storage = OfflineStorageManager(rootDir: Directory('${tmp.path}/new'));
      await storage.initialize();
      manager = LibraryPackManager(
        storage: storage,
        httpClient: hosts,
        stateDir: Directory('${tmp.path}/new_state'),
        connectivityChecker: wifi,
        source: const LibraryPackSourceConfig(manifestUrl: _vps),
      );
      expect((await sync()).downloadedCardIds, ['ep1']);
    });

    test('single-card ZIP import checks state, ages and series_total', () async {
      Future<void> import(Object? manifest, [Map<String, Object?> more = const {}]) =>
          storage.installLibraryBundleZip(
            cardId: 'z',
            zipBytes: _zip({'manifest.json': ?manifest, ...more}),
          );
      for (final bad in <Object?>[
        null,
        '{broken',
        '["library"]',
        {'id': 'z'},
        {'state': 'draft'},
        {'state': 'library', 'age_set': [2, 4]},
        {'state': 'library', 'age_set': [8, 9]},
        {'state': 'library', 'series_id': 's', 'series_index': 1},
        {'state': 'library', 'series_id': 's', 'series_index': 3, 'series_total': 2},
        {'state': 'library', 'series': {'id': 's', 'order': '1', 'total': 2}},
      ]) {
        await expectLater(import(bad), throwsFormatException, reason: '$bad');
      }
      // A manifest deeper in the ZIP cannot approve the card.
      await expectLater(
          import(null, {'assets/manifest.json': {'state': 'library'}}),
          throwsFormatException);
      expect(await storage.hasLibraryCard('z'), isFalse);

      await import({
        'state': 'library',
        'age_set': [3, 4],
        'series_id': 's',
        'series_index': 2,
        'series_total': 2,
      });
      expect(await storage.hasLibraryCard('z'), isTrue);
    });
  });

  test('redirects are not followed and text is read as UTF-8', () async {
    // The widget test below makes Flutter fake all HTTP in this file; this
    // test talks to its own loopback server.
    final fake = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = fake);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final seen = <String>[];
    server.listen((req) async {
      seen.add(req.uri.path);
      if (req.uri.path == '/moved') {
        req.response
          ..statusCode = HttpStatus.found
          ..headers.set('location', '/target');
      } else {
        req.response.headers.set('content-type', 'text/plain');
        req.response.add(utf8.encode('{"t":"待在車裡"}'));
      }
      await req.response.close();
    });
    final client = HttpLibraryPackClient();
    addTearDown(client.dispose);
    final base = 'http://127.0.0.1:${server.port}';
    await expectLater(
        client.getJson(Uri.parse('$base/moved')), throwsA(isA<HttpException>()));
    await expectLater(
        client.getBytes(Uri.parse('$base/moved')), throwsA(isA<HttpException>()));
    expect(seen, ['/moved', '/moved']);
    expect((await client.getJson(Uri.parse('$base/x'))).body, contains('待在車裡'));
  });

  testWidgets('parent can switch between downloads and bundled/local only',
      (tester) async {
    var settings = const AppSettings();
    final profile = KidProfile(
      id: 'kid',
      name: 'Kid',
      avatar: '🦊',
      birthday: DateTime(2022, 6, 1),
    );
    await tester.pumpWidget(MaterialApp(
      home: StatefulBuilder(
        builder: (context, setState) => Scaffold(
          body: ContentControlsTab(
            settings: settings,
            profile: profile,
            onSettingsChanged: (s) => setState(() => settings = s),
            onProfileChanged: (_) {},
          ),
        ),
      ),
    ));
    final storageHeader =
        find.byKey(const ValueKey('controls-section-offline-storage'));
    await tester.scrollUntilVisible(storageHeader, 250);
    await tester.ensureVisible(storageHeader);
    await tester.pumpAndSettle();
    await tester.tap(storageHeader);
    await tester.pumpAndSettle();

    final toggle = find.byKey(const ValueKey('library-pack-source-switch'));
    await tester.scrollUntilVisible(toggle, 250);
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(settings.libraryPackSource.resolve().isRemote, isFalse);
    expect(settings.allowCellularLibraryDownloads, isFalse);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(settings.libraryPackSource.resolve().isRemote, isTrue);
  });
}
