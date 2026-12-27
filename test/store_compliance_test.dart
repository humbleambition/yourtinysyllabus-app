import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/player/karaoke_highlighter.dart';
import 'package:your_tiny_syllabus/player/voice_player.dart';

void main() {
  group('2026 App Store & Google Play Families Policy Automated Compliance Audit', () {
    test('AndroidManifest strips AD_ID and enforces loopback network security config', () {
      final manifest =
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(
        manifest,
        contains('com.google.android.gms.permission.AD_ID'),
      );
      expect(manifest, contains('tools:node="remove"'));
      expect(manifest, contains('android:networkSecurityConfig="@xml/network_security_config"'));
    });

    test('iOS Info.plist declares Parent Studio permission descriptions and non-exempt encryption flag', () {
      final plist = File('ios/Runner/Info.plist').readAsStringSync();
      expect(plist, contains('<key>ITSAppUsesNonExemptEncryption</key>'));
      expect(plist, contains('<key>NSCameraUsageDescription</key>'));
      expect(plist, contains('<key>NSPhotoLibraryUsageDescription</key>'));
      expect(plist, contains('<key>NSMicrophoneUsageDescription</key>'));
      expect(plist, contains('<key>NSAllowsLocalNetworking</key>'));
    });

    test('iOS PrivacyInfo.xcprivacy declares zero tracking and zero collected data', () {
      final privacyFile = File('ios/Runner/PrivacyInfo.xcprivacy');
      expect(privacyFile.existsSync(), isTrue);
      final content = privacyFile.readAsStringSync();
      expect(content, contains('<key>NSPrivacyTracking</key>'));
      expect(content, contains('<false/>'));
      expect(content, contains('<key>NSPrivacyCollectedDataTypes</key>'));
      expect(content, contains('<array/>'));
    });

    test('pubspec.yaml contains zero ads, analytics, or unapproved OAuth tracking SDKs', () {
      final pubspec = File('pubspec.yaml').readAsStringSync().toLowerCase();
      const forbiddenPackages = [
        'firebase_analytics',
        'firebase_crashlytics',
        'google_mobile_ads',
        'google_sign_in',
        'googleapis_auth',
        'facebook_app_events',
        'appsflyer_sdk',
        'adjust_sdk',
        'amplitude_flutter',
        'mixpanel_flutter',
      ];
      for (final pkg in forbiddenPackages) {
        expect(
          pubspec.contains(pkg),
          isFalse,
          reason: 'Forbidden tracking/OAuth package found in pubspec.yaml: $pkg',
        );
      }
    });

    test('kid-zone screens contain zero external https links, sign-in prompts, or family_cloud imports', () {
      const kidZonePaths = [
        'lib/ui/shell/kid_viewport_shell.dart',
        'lib/ui/shell/sleepy_idle_overlay.dart',
        'lib/ui/shell/topic_picker_view.dart',
        'lib/player/card_feed_view.dart',
        'lib/player/local_card_server.dart',
        'lib/ui/gate/goodnight_screen.dart',
      ];
      for (final path in kidZonePaths) {
        final content = File(path).readAsStringSync();
        expect(
          content.contains('https://'),
          isFalse,
          reason: 'External https URL found in kid-zone file $path',
        );
        expect(
          content.contains('family_cloud'),
          isFalse,
          reason: 'family_cloud import found in kid-zone file $path',
        );
        expect(
          content.toLowerCase().contains('sign in'),
          isFalse,
          reason: 'Sign-in prompt found in kid-zone file $path',
        );
      }
    });

    test('app code and platform files use no device IDs, ad IDs or tracking APIs', () {
      const forbidden = [
        'device_info',
        'androidId',
        'identifierForVendor',
        'advertisingId',
        'AdvertisingIdClient',
        'AppTrackingTransparency',
        'ASIdentifierManager',
        'getImei',
        'firebase',
        'google-analytics',
        'googletagmanager',
        'doubleclick',
      ];
      final sources = <File>[
        ...Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart')),
        ...Directory('assets/sample_cards')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.html') || f.path.endsWith('.js')),
        File('pubspec.yaml'),
        File('android/app/build.gradle.kts'),
      ].where((f) => f.existsSync());
      final sampleFiles = Directory('assets/sample_cards')
          .listSync(recursive: true)
          .whereType<File>()
          .toList();
      final textContents = <(String label, String text)>[
        for (final file in sources)
          (file.path, file.readAsStringSync()),
        for (final file in sampleFiles)
          if (file.path.endsWith('.zip'))
            for (final entry in ZipDecoder().decodeBytes(file.readAsBytesSync()))
              if (entry.isFile &&
                  (entry.name.endsWith('.html') || entry.name.endsWith('.js')))
                (
                  '${file.path}::${entry.name}',
                  utf8.decode(entry.content as List<int>, allowMalformed: true),
                ),
      ];
      for (final (label, raw) in textContents) {
        // Comments and the About text may name what the app does NOT do.
        final code = raw
            .split('\n')
            .where((l) {
              final t = l.trimLeft();
              return !t.startsWith('//') && !t.startsWith("'•") && !t.startsWith('#');
            })
            .join('\n');
        for (final word in forbidden) {
          expect(code.contains(word), isFalse,
              reason: '$word found in $label');
        }
      }
      final plist = File('ios/Runner/Info.plist').readAsStringSync();
      expect(plist.contains('NSUserTrackingUsageDescription'), isFalse);
    });

    test('the feed engine and card runtime make no network calls and open no links', () {
      const runtimePaths = [
        'lib/engine/presentation_engine.dart',
        'lib/engine/age_tuple_order.dart',
        'lib/engine/series_units.dart',
        'lib/engine/graduation_policy.dart',
        'lib/engine/ladder_gate.dart',
        'lib/models/kid_profile.dart',
        'lib/models/learning_card.dart',
        'lib/player/card_bridge.dart',
        'lib/player/card_feed_view.dart',
        'lib/player/karaoke_highlighter.dart',
        'lib/player/voice_player.dart',
      ];
      for (final path in runtimePaths) {
        final content = File(path).readAsStringSync();
        for (final word in [
          'https://',
          'package:http',
          'HttpClient',
          'url_launcher',
          'launchUrl',
          'share_plus',
          'family_cloud_sync',
        ]) {
          expect(content.contains(word), isFalse,
              reason: '$word found in kid runtime file $path');
        }
      }
      expect(File('pubspec.yaml').readAsStringSync().contains('url_launcher'),
          isFalse);
    });

    test('Parent Gate stands in front of settings, offline bank, Credits, Family Cloud and invites', () {
      final app = File('lib/app.dart').readAsStringSync();

      // The Parent Zone route (settings, offline bank controls, About and
      // Credits, Family Cloud) is pushed in one place, after the gate passed.
      final zone = app.substring(app.indexOf('Future<void> _openParentGateAndZone'));
      final gateAt = zone.indexOf('ParentGateScreen.show(');
      final passAt = zone.indexOf('if (!passed || !mounted) return;');
      final pushAt = zone.indexOf('ParentZoneScreen(');
      expect(gateAt, greaterThan(0));
      expect(passAt, greaterThan(gateAt));
      expect(pushAt, greaterThan(passAt));
      expect('Navigator.of(parentContext).push'.allMatches(app).length, 1);

      // An invite link that arrives once a child profile exists goes through
      // the gate before the join screen opens.
      final join = app.substring(
        app.indexOf('Future<void> _openProtectedDeepLinkJoin'),
        app.indexOf('Future<void> _openJoinContributor'),
      );
      expect(join.indexOf('ParentGateScreen.show('), greaterThan(0));
      expect(join.indexOf('_openJoinContributor('),
          greaterThan(join.indexOf('if (!passed || !mounted) return;')));
      expect(app, contains('_openProtectedDeepLinkJoin(widget.initialDeepLink!)'));

      // Those screens are only ever built from parent-side code.
      const parentOnly = {
        'FamilyCloudScreen(': ['lib/ui/parent/'],
        'PaywallScreen(': ['lib/ui/parent/'],
        'ContentControlsTab(': ['lib/ui/parent/'],
        'SuggestAndAboutTab(': ['lib/ui/parent/'],
        'Credits': ['lib/ui/parent/'],
        'offlineBankDuration:': ['lib/ui/parent/', 'lib/models/', 'lib/app.dart'],
      };
      final dartFiles = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));
      for (final file in dartFiles) {
        final path = file.path.replaceAll('\\', '/');
        final content = file.readAsStringSync();
        for (final entry in parentOnly.entries) {
          if (!content.contains(entry.key)) continue;
          expect(entry.value.any(path.contains), isTrue,
              reason: '${entry.key} used outside the parent side: $path');
        }
      }

      // The kid feed and its overlays never import a parent screen.
      for (final path in [
        'lib/ui/shell/kid_viewport_shell.dart',
        'lib/ui/shell/sleepy_idle_overlay.dart',
        'lib/ui/shell/topic_picker_view.dart',
        'lib/player/card_feed_view.dart',
        'lib/ui/gate/goodnight_screen.dart',
      ]) {
        final content = File(path).readAsStringSync();
        expect(content.contains('ui/parent/'), isFalse, reason: path);
        expect(content.contains('ui/studio/'), isFalse, reason: path);
      }
    });

    test('the Kids Zone holds cards and the topic picker only: no plans, prices or locked "get more" teasers', () {
      // Everything a child can reach without the gate.
      const kidZonePaths = [
        'lib/ui/shell/kid_viewport_shell.dart',
        'lib/ui/shell/sleepy_idle_overlay.dart',
        'lib/ui/shell/topic_picker_view.dart',
        'lib/player/card_feed_view.dart',
        'lib/player/card_bridge.dart',
        'lib/player/webview_card_pool.dart',
        'lib/ui/gate/goodnight_screen.dart',
      ];
      final sellingWords = RegExp(
        r'billing|entitlement|paywall|purchase|subscribe|subscription plan|'
        r'upgrade|premium|family pro|\bbuy\b|\bprice|free trial|'
        r'unlock more|get more|more games|more cards|'
        r'🔒|Icons\.lock\b|Icons\.lock_outline|Icons\.shopping|'
        r'Icons\.workspace_premium',
        caseSensitive: false,
      );
      for (final path in kidZonePaths) {
        final content = File(path).readAsStringSync();
        final hit = sellingWords.firstMatch(content);
        expect(hit, isNull,
            reason: '"${hit?.group(0)}" in Kids Zone file $path');
      }

      // The app root shows exactly these in the Kids Zone, and hands none of
      // them the billing service or the gate guard.
      final app = File('lib/app.dart').readAsStringSync();
      // The last one is the Kids Zone itself, at the end of build(); the
      // earlier one is the parent's card preview.
      final kidsZone =
          app.substring(app.lastIndexOf('body: KidViewportShell('));
      for (final widgetName in [
        'GoodnightScreen(',
        'TopicPickerView(',
        'CardFeedView(',
        'SleepyHintVeil(',
        'TapToWakeOverlay(',
        'ParentGateHoldCorner(',
      ]) {
        expect(kidsZone, contains(widgetName));
      }
      expect(kidsZone.contains('_entitlementService'), isFalse);
      expect(kidsZone.contains('_parentGateGuard'), isFalse);
      expect(kidsZone.contains('ParentZoneScreen('), isFalse);
    });

    test('billing: only the stores\' own purchase plugin, no links out, no ids sent, and every money path takes the gate', () {
      // The one store SDK is Flutter's own in_app_purchase (StoreKit and Play
      // Billing). Third-party billing or paywall SDKs would send purchase
      // data to another company.
      final pubspec = File('pubspec.yaml').readAsStringSync().toLowerCase();
      for (final pkg in [
        'purchases_flutter',
        'purchases_ui_flutter',
        'adapty',
        'qonversion',
        'glassfy',
        'superwall',
        'flutter_stripe',
        'flutter_inapp_purchase',
      ]) {
        expect(pubspec.contains(pkg), isFalse, reason: '$pkg in pubspec.yaml');
      }
      expect(pubspec, contains('in_app_purchase:'));

      // Billing code and the paywall open no link, and attach no account,
      // profile or device id to a purchase.
      final billingFiles = <File>[
        ...Directory('lib/services/billing')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart')),
        File('lib/ui/parent/paywall_screen.dart'),
        File('lib/core/parent_gate_session.dart'),
        File('lib/ui/gate/parent_gate_guard.dart'),
      ];
      expect(billingFiles.length, greaterThan(6));
      for (final file in billingFiles) {
        final content = file.readAsStringSync();
        for (final word in [
          'http://',
          'https://',
          'url_launcher',
          'launchUrl',
          'share_plus',
          'applicationUserName:',
          'appAccountToken:',
          'obfuscatedProfileId:',
          'obfuscatedAccountId:',
          'package:http',
          'HttpClient',
        ]) {
          expect(content.contains(word), isFalse,
              reason: '$word found in ${file.path}');
        }
      }

      // The paywall cannot be built without a gate guard, and is only ever
      // pushed after the guard said yes.
      final paywall =
          File('lib/ui/parent/paywall_screen.dart').readAsStringSync();
      expect(paywall, contains('required this.parentGateGuard'));
      final dartFiles = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList();
      var paywallPushes = 0;
      for (final file in dartFiles) {
        final content = file.readAsStringSync();
        final path = file.path.replaceAll('\\', '/');
        for (final match in RegExp(r'=> PaywallScreen\(').allMatches(content)) {
          paywallPushes++;
          final before = content.substring(0, match.start);
          final method = before.substring(before.lastIndexOf('_openPaywall()'));
          expect(method, contains('guard.ensureCleared(context)'),
              reason: 'paywall pushed without the gate in $path');
          final after = content.substring(match.start, match.start + 200);
          expect(after, contains('parentGateGuard: guard'), reason: path);
        }

        // The entitlement service's money calls live only on the parent side
        // and always hand over the gate session.
        for (final call in [
          'entitlementService.purchase(',
          'entitlementService.restore(',
          'entitlementService.manageSubscription(',
          'service.restore(',
        ]) {
          for (final match in call.allMatches(content)) {
            expect(path.contains('lib/ui/parent/'), isTrue,
                reason: '$call outside the parent side: $path');
            final args = content.substring(match.start, match.start + 160);
            expect(args, contains('gate:'), reason: '$call without gate: $path');
          }
        }
      }
      expect(paywallPushes, 2);

      // In the service every money method checks the gate before the store.
      final service = File('lib/services/billing/entitlement_service.dart')
          .readAsStringSync();
      for (final method in [
        'Future<BillingOutcome> purchase(',
        'Future<BillingOutcome> restore(',
        'Future<BillingOutcome> manageSubscription(',
      ]) {
        final body = service.substring(service.indexOf(method));
        final gateAt = body.indexOf('if (!gate.isCleared)');
        final storeAt = body.indexOf('provider.');
        expect(gateAt, greaterThan(0), reason: method);
        expect(storeAt, greaterThan(gateAt), reason: method);
      }

      // Clearance follows the zone on screen and nothing else. The app sets
      // it in one place: cleared while the Parent Zone is open (the home
      // screen of a Parent Zone device, or opened through the gate), closed
      // otherwise. No timer and no other grant.
      final app = File('lib/app.dart').readAsStringSync();
      expect('_parentGateSession.grant()'.allMatches(app).length, 1);
      expect('_parentGateSession.revoke()'.allMatches(app).length, 1);
      final sync = app.substring(
        app.indexOf('void _syncParentZoneClearance()'),
        app.indexOf('Future<bool> _promptParentGateForPurchase'),
      );
      final ifAt =
          sync.indexOf('if (_parentZoneIsHome || _pushedParentZoneOpen) {');
      final grantAt = sync.indexOf('_parentGateSession.grant()');
      final elseAt = sync.indexOf('} else {');
      final revokeAt = sync.indexOf('_parentGateSession.revoke()');
      expect(ifAt, greaterThan(0));
      expect(grantAt, greaterThan(ifAt));
      expect(elseAt, greaterThan(grantAt));
      expect(revokeAt, greaterThan(elseAt));

      // "The Parent Zone is the home screen" needs the device to be set that
      // way with the Kids Zone closed.
      final home = app.substring(
        app.indexOf('bool get _parentZoneIsHome'),
        app.indexOf('void _syncParentZoneClearance()'),
      );
      expect(home, contains('_settings.showsParentZoneHome'));
      expect(home, contains('!_settings.contributorMode'));

      // "Opened through the gate" is set in one place only: after the gate
      // was passed, right before the Parent Zone is pushed. Every other
      // mention closes it.
      expect('_pushedParentZoneOpen = true'.allMatches(app).length, 1);
      final zone =
          app.substring(app.indexOf('Future<void> _openParentGateAndZone'));
      expect(zone.indexOf('_pushedParentZoneOpen = true'),
          greaterThan(zone.indexOf('if (!passed || !mounted) return;')));
      expect(zone.indexOf('_pushedParentZoneOpen = true'),
          lessThan(zone.indexOf('ParentZoneScreen(')));
      expect(
          '_pushedParentZoneOpen = false'.allMatches(app).length,
          greaterThanOrEqualTo(3),
          reason: 'declared closed, closed by the Kids Zone switch, and '
              'closed when the Parent Zone route ends');
      expect('parentGateGuard: _parentGateGuard'.allMatches(app).length, 2);
      expect('ParentZoneScreen('.allMatches(app).length, 2);

      // Android asks for no extra permission by hand; the billing permission
      // comes from the plugin and the ad id stays stripped.
      final manifest =
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest.contains('READ_PHONE_STATE'), isFalse);
      expect(manifest, contains('com.google.android.gms.permission.AD_ID'));
    });

    test('es is neutral Latin American Spanish and zh-TW is Taiwan Mandarin with Zhuyin', () {
      expect(VoicePlayer.normalizeLocale('es'), 'es-MX');
      expect(VoicePlayer.normalizeLocale('es-ES'), 'es-MX');
      expect(VoicePlayer.normalizeLocale('es-419'), 'es-MX');
      expect(VoicePlayer.normalizeLocale('zh-TW'), 'zh-TW');
      expect(VoicePlayer.normalizeLocale('zh'), 'zh-TW');
      expect(File('lib/player/voice_player.dart').readAsStringSync(),
          isNot(contains("locale: 'es-ES'")));

      // Spain-only forms never appear in app text or bundled cards.
      final spainOnly = RegExp(
        r'\b(vosotr[oa]s|vuestr[oa]s?|os\s+gusta|ordenador|zumo|vale\b)',
        caseSensitive: false,
      );
      final textFiles = <File>[
        ...Directory('lib').listSync(recursive: true).whereType<File>(),
        ...Directory('assets/sample_cards')
            .listSync(recursive: true)
            .whereType<File>(),
      ].where((f) =>
          f.path.endsWith('.dart') ||
          f.path.endsWith('.html') ||
          f.path.endsWith('.js'));
      final textEntries = <(String label, String text)>[
        for (final file in textFiles) (file.path, file.readAsStringSync()),
        for (final zip in Directory('assets/sample_cards')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.zip')))
          for (final entry in ZipDecoder().decodeBytes(zip.readAsBytesSync()))
            if (entry.isFile &&
                (entry.name.endsWith('.html') || entry.name.endsWith('.js')))
              (
                '${zip.path}::${entry.name}',
                utf8.decode(entry.content as List<int>, allowMalformed: true),
              ),
      ];
      for (final (label, text) in textEntries) {
        final match = spainOnly.firstMatch(text);
        expect(match, isNull,
            reason: 'Spain-only Spanish "${match?.group(0)}" in $label');
      }

      // Spanish words light up by syllable; zh-TW by character with Zhuyin.
      expect(KaraokeTokenizer.syllabify('pelota', languageCode: 'es'),
          ['pe', 'lo', 'ta']);
      final zh = KaraokeTokenizer.tokenize(
        '貓咪',
        languageCode: 'zh-TW',
        zhuyinPerToken: const ['ㄇㄠ', 'ㄇㄧ'],
      );
      expect(zh.map((t) => t.zhuyin), ['ㄇㄠ', 'ㄇㄧ']);

      // Zhuyin is on by default and the feed passes the choice to zh-TW cards.
      final kid = KidProfile(
        id: 'k',
        name: 'K',
        avatar: '🦊',
        birthday: DateTime(2022, 1, 1),
      );
      expect(kid.showZhuyin, isTrue);
      expect(kid.languageWeights.keys.toSet(), {'en', 'zh-TW', 'es'});
      expect(File('lib/app.dart').readAsStringSync(),
          contains("'zhuyin': profile.showZhuyin ? '1' : '0'"));
    });

    test('AndroidManifest and Info.plist declare yourtinysyllabus invite deep link scheme', () {
      final manifest =
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest, contains('android:scheme="yourtinysyllabus"'));
      expect(manifest, contains('android:host="invite"'));

      final plist = File('ios/Runner/Info.plist').readAsStringSync();
      expect(plist, contains('<string>yourtinysyllabus</string>'));
    });

    test('all Chinese UI strings in lib/ strictly use Traditional Chinese (zh-TW)', () {
      // Common Simplified-only characters that must never appear in Taiwan Mandarin UI.
      const simplifiedOnlyChars = [
        '体',
        '简',
        '语',
        '国',
        '学',
        '画',
        '声',
        '猫',
        '鸟',
        '车',
        '门',
        '关',
        '开',
        '说',
        '话',
        '云',
        '设',
        '置',
        '录',
      ];

      final libDir = Directory('lib');
      for (final entity in libDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final text = entity.readAsStringSync();
        for (final ch in simplifiedOnlyChars) {
          expect(
            text.contains(ch),
            isFalse,
            reason:
                'Simplified Chinese character "$ch" found in ${entity.path} (must be zh-TW Traditional)',
          );
        }
      }
    });

    test('bundled sample HTML5 cards have zero external URLs, zero auto-advance traps, zero Simplified Chinese, and support karaoke + Zhuyin', () {
      const simplifiedOnlyChars = [
        '体',
        '简',
        '语',
        '国',
        '学',
        '画',
        '声',
        '猫',
        '鸟',
        '车',
        '门',
        '关',
        '开',
        '说',
        '话',
        '云',
        '设',
        '置',
        '录',
      ];

      final cardsDir = Directory('assets/sample_cards/cards');
      for (final oldFolder in const [
        'card_en_colors',
        'card_zhtw_animals',
        'card_es_numbers',
        'card_drag_star',
      ]) {
        expect(
          Directory('assets/sample_cards/$oldFolder').existsSync(),
          isFalse,
          reason: 'Removed starter folder $oldFolder must not remain',
        );
      }

      final zipFiles = cardsDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.zip'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      expect(zipFiles.length, 20);

      final spainOnly = RegExp(
        r'\b(vosotr[oa]s|vuestr[oa]s?|os\s+gusta|ordenador|zumo|vale\b)',
        caseSensitive: false,
      );
      final refPattern = RegExp(r'''(?:src|href)="([^"]+)"''');

      for (final zipFile in zipFiles) {
        final archive = ZipDecoder().decodeBytes(zipFile.readAsBytesSync());
        final byName = <String, ArchiveFile>{
          for (final entry in archive)
            if (entry.isFile) entry.name: entry,
        };
        expect(byName.containsKey('index.html'), isTrue, reason: zipFile.path);
        expect(
          byName.containsKey('_shared/yts-core.js'),
          isTrue,
          reason: zipFile.path,
        );

        final html = utf8.decode(byName['index.html']!.content as List<int>);
        for (final match in refPattern.allMatches(html)) {
          final rawRef = match.group(1)!;
          final normRef =
              rawRef.startsWith('./') ? rawRef.substring(2) : rawRef;
          expect(
            byName.containsKey(normRef),
            isTrue,
            reason: 'Unresolved ref "$rawRef" in ${zipFile.path}/index.html',
          );
        }

        final core =
            utf8.decode(byName['_shared/yts-core.js']!.content as List<int>);
        expect(core, contains('yts-karaoke'), reason: zipFile.path);
        expect(core, contains('yts-zy'), reason: zipFile.path);
        expect(core, contains("qs.get('zhuyin')"), reason: zipFile.path);
        expect(core, contains('zh-TW'), reason: zipFile.path);
        expect(core, contains('es-MX'), reason: zipFile.path);
        expect(core.contains('es-ES'), isFalse, reason: zipFile.path);

        for (final entry in byName.entries) {
          if (!entry.key.endsWith('.html') && !entry.key.endsWith('.js')) {
            continue;
          }
          final text = utf8.decode(entry.value.content as List<int>);
          if (entry.key.endsWith('.html')) {
            expect(text.contains('http://'), isFalse,
                reason: '${zipFile.path}::${entry.key}');
            expect(text.contains('https://'), isFalse,
                reason: '${zipFile.path}::${entry.key}');
            expect(text.contains('meta http-equiv="refresh"'), isFalse,
                reason: '${zipFile.path}::${entry.key}');
            expect(text.contains('window.open'), isFalse,
                reason: '${zipFile.path}::${entry.key}');
            expect(text.contains('location.href'), isFalse,
                reason: '${zipFile.path}::${entry.key}');
          }
          final spainMatch = spainOnly.firstMatch(text);
          expect(
            spainMatch,
            isNull,
            reason:
                'Spain-only Spanish "${spainMatch?.group(0)}" in ${zipFile.path}::${entry.key}',
          );
          for (final ch in simplifiedOnlyChars) {
            expect(
              text.contains(ch),
              isFalse,
              reason:
                  'Simplified char "$ch" found in ${zipFile.path}::${entry.key}',
            );
          }
        }
      }
    });

    test('iOS Xcode project registers PrivacyInfo.xcprivacy and WebView/Server enforce offline containment', () {
      final pbxproj =
          File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
      expect(pbxproj, contains('PrivacyInfo.xcprivacy'));
      expect(pbxproj, contains('PrivacyInfo.xcprivacy in Resources'));

      final pool = File('lib/player/webview_card_pool.dart').readAsStringSync();
      expect(pool, contains('NavigationDelegate'));
      expect(pool, contains('NavigationDecision.prevent'));

      final server = File('lib/player/local_card_server.dart').readAsStringSync();
      expect(server, contains('Content-Security-Policy'));
      expect(server, contains("frame-src 'none'"));
    });
  });
}
