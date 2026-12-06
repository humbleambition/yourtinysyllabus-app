import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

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
  });
}
