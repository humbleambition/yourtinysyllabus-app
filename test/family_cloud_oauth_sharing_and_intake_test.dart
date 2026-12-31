import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:your_tiny_syllabus/app.dart';
import 'package:your_tiny_syllabus/core/wake_lock_controller.dart';
import 'package:your_tiny_syllabus/models/app_settings.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/models/parent_studio_card.dart';
import 'package:your_tiny_syllabus/services/billing/billing_provider.dart';
import 'package:your_tiny_syllabus/services/billing/fake_store_billing_adapter.dart';
import 'package:your_tiny_syllabus/services/family_cloud/cloud_drive_providers.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_models.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_provider.dart';
import 'package:your_tiny_syllabus/services/family_cloud/google_drive_oauth_service.dart';
import 'package:your_tiny_syllabus/services/family_cloud/in_memory_family_cloud_provider.dart';
import 'package:your_tiny_syllabus/services/library_packs/library_pack_source.dart';
import 'package:your_tiny_syllabus/services/share_intake/share_intake_service.dart';
import 'package:your_tiny_syllabus/storage/app_state_store.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';
import 'package:your_tiny_syllabus/storage/parent_studio_repository.dart';
import 'package:your_tiny_syllabus/ui/parent/family_cloud_screen.dart';
import 'package:your_tiny_syllabus/ui/studio/join_contributor_screen.dart';
import 'package:your_tiny_syllabus/ui/studio/share_intake_screen.dart';

class _MockAuthorizer implements GoogleDriveOAuthAuthorizer {
  _MockAuthorizer({
    this.overrideState,
  });

  final String? overrideState;
  Uri? lastAuthUri;
  String? lastCallbackScheme;

  @override
  Future<GoogleOAuthAuthCodeResult> authorize(
    Uri authorizationUri, {
    required String callbackScheme,
  }) async {
    lastAuthUri = authorizationUri;
    lastCallbackScheme = callbackScheme;
    return GoogleOAuthAuthCodeResult(
      authorizationCode: 'auth_code_123',
      state: overrideState ?? (authorizationUri.queryParameters['state'] ?? ''),
    );
  }
}

class _NoWakeLock implements WakeLockAdapter {
  @override
  Future<void> enable() async {}
  @override
  Future<void> disable() async {}
}

class _Wifi implements NetworkConnectivityChecker {
  @override
  Future<bool> isOnWifi() async => true;
}

GoogleDriveOAuthService _createFakeOAuthService({
  String email = 'parent@gmail.com',
  String accessToken = 'fake_access_token_xyz',
  String refreshToken = 'fake_refresh_token_abc',
}) {
  return GoogleDriveOAuthService(
    config: const GoogleDriveOAuthConfig(clientId: 'test-public-client-id'),
    authorizer: _MockAuthorizer(),
    httpClient: MockClient((req) async {
      if (req.url.toString().contains('token')) {
        return http.Response(
          jsonEncode({
            'access_token': accessToken,
            'refresh_token': refreshToken,
            'expires_in': 3600,
            'scope': GoogleDriveOAuthConfig.defaultScopes.join(' '),
          }),
          200,
        );
      }
      if (req.url.toString().contains('userinfo')) {
        return http.Response(jsonEncode({'email': email}), 200);
      }
      if (req.url.toString().contains('revoke')) {
        return http.Response('', 200);
      }
      return http.Response('Not Found', 404);
    }),
  );
}

Future<void> _settle(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 40));
  }
  expect(done(), isTrue, reason: 'timed out waiting for UI condition');
}

void main() {
  group('GoogleDriveOAuthService (PKCE S256)', () {
    test('computes RFC 7636 S256 code_challenge and builds least-privilege auth URI', () {
      // RFC 7636 Appendix B test vector.
      const verifier = 'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk';
      expect(
        GoogleDriveOAuthService.computeCodeChallenge(verifier),
        'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
      );

      final service = GoogleDriveOAuthService(
        config: const GoogleDriveOAuthConfig(clientId: 'public-client-1'),
      );
      addTearDown(service.dispose);

      final uri = service.buildAuthorizationUri(
        codeChallenge: 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
        state: 'state_42',
        loginHint: 'parent@gmail.com',
      );
      expect(uri.queryParameters['client_id'], 'public-client-1');
      expect(uri.queryParameters['code_challenge_method'], 'S256');
      expect(uri.queryParameters['response_type'], 'code');
      expect(uri.queryParameters['access_type'], 'offline');
      expect(
        uri.queryParameters['scope'],
        contains('https://www.googleapis.com/auth/drive.file'),
      );
      expect(uri.queryParameters['scope'], contains('openid'));
      expect(uri.queryParameters['scope'], contains('email'));
      expect(uri.queryParameters['login_hint'], 'parent@gmail.com');
    });

    test('signIn exchanges PKCE verifier, fetches email, refreshes, revokes, and redacts toString', () async {
      final authorizer = _MockAuthorizer();
      String? capturedVerifier;
      var revoked = false;
      final service = GoogleDriveOAuthService(
        config: const GoogleDriveOAuthConfig(clientId: 'public-client-2'),
        authorizer: authorizer,
        httpClient: MockClient((req) async {
          if (req.url.toString().contains('token')) {
            final params = Uri.splitQueryString(req.body);
            if (params['grant_type'] == 'authorization_code') {
              capturedVerifier = params['code_verifier'];
              return http.Response(
                jsonEncode({
                  'access_token': 'secret_access_val_999',
                  'refresh_token': 'secret_refresh_val_888',
                  'expires_in': 3600,
                }),
                200,
              );
            }
            if (params['grant_type'] == 'refresh_token') {
              return http.Response(
                jsonEncode({
                  'access_token': 'refreshed_access_val_777',
                  'expires_in': 3600,
                }),
                200,
              );
            }
          }
          if (req.url.toString().contains('userinfo')) {
            return http.Response(jsonEncode({'email': 'mom@gmail.com'}), 200);
          }
          if (req.url.toString().contains('revoke')) {
            revoked = true;
            return http.Response('', 200);
          }
          return http.Response('', 404);
        }),
      );
      addTearDown(service.dispose);

      final session = await service.signIn();
      expect(session.email, 'mom@gmail.com');
      expect(session.accessToken, 'secret_access_val_999');
      expect(session.refreshToken, 'secret_refresh_val_888');
      expect(capturedVerifier, isNotNull);
      expect(
        GoogleDriveOAuthService.computeCodeChallenge(capturedVerifier!),
        authorizer.lastAuthUri!.queryParameters['code_challenge'],
      );
      expect(session.toString(), isNot(contains('secret_access_val_999')));
      expect(session.toString(), isNot(contains('secret_refresh_val_888')));

      final refreshed = await service.refreshSession(session);
      expect(refreshed.accessToken, 'refreshed_access_val_777');

      await service.revokeToken(session.refreshToken);
      expect(revoked, isTrue);
    });

    test('rejects OAuth callback state mismatch', () async {
      final service = GoogleDriveOAuthService(
        config: const GoogleDriveOAuthConfig(clientId: 'public-client-3'),
        authorizer: _MockAuthorizer(overrideState: 'tampered_state'),
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      );
      addTearDown(service.dispose);

      await expectLater(
        service.signIn(),
        throwsA(isA<GoogleOAuthException>()),
      );
    });
  });

  group('GoogleDriveFamilyCloudProvider provisioning, email sharing & discovery', () {
    test('provisions family root + per-child subfolders, shares strictly as type=user writer, and discovers shared child folders', () async {
      final createdFolders = <Map<String, dynamic>>[];
      Map<String, dynamic>? permissionPayload;
      var nextId = 1;

      final mockHttp = MockClient((req) async {
        final path = req.url.path;
        final query = req.url.queryParameters['q'] ?? '';

        if (req.method == 'GET' && path.endsWith('/files')) {
          if (query.contains('sharedWithMe = true')) {
            return http.Response(
              jsonEncode({
                'files': [
                  {
                    'id': 'shared_leo_id',
                    'name': 'YourTinySyllabus - Leo',
                    'webViewLink': 'https://drive.google.com/drive/folders/shared_leo_id',
                  },
                  {
                    'id': 'unrelated_id',
                    'name': 'Tax Docs 2026',
                    'webViewLink': 'https://drive.google.com/drive/folders/unrelated_id',
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'files': []}), 200);
        }

        if (req.method == 'POST' && path.endsWith('/files')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final id = 'drv_folder_${nextId++}';
          createdFolders.add({...body, 'id': id});
          return http.Response(
            jsonEncode({
              'id': id,
              'name': body['name'],
              'webViewLink': 'https://drive.google.com/drive/folders/$id',
            }),
            200,
          );
        }

        if (req.method == 'POST' && path.contains('/permissions')) {
          permissionPayload = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'id': 'perm_1',
              'type': permissionPayload!['type'],
              'role': permissionPayload!['role'],
              'emailAddress': permissionPayload!['emailAddress'],
            }),
            200,
          );
        }

        return http.Response('{}', 404);
      });

      final provider = GoogleDriveFamilyCloudProvider(
        bearerToken: 'token_abc',
        accountEmailHint: 'parent@gmail.com',
        client: mockHttp,
      );

      final provisioned = await provider.provisionFamilyFolders(
        familyName: 'Chen Family',
        kids: const [
          FamilyKidRosterEntry(id: 'kid_leo', name: 'Leo'),
          FamilyKidRosterEntry(id: 'kid_mia', name: 'Mia'),
        ],
      );
      expect(provisioned.rootFolderName, 'YourTinySyllabus - Chen Family');
      expect(provisioned.childFolders.keys, containsAll(['kid_leo', 'kid_mia']));
      expect(
        provisioned.childFolders['kid_leo']!.folderName,
        'YourTinySyllabus - Leo',
      );
      expect(createdFolders.length, 3);
      expect(createdFolders[1]['parents'], [provisioned.rootFolderId]);
      expect(createdFolders[2]['parents'], [provisioned.rootFolderId]);

      final shareResult = await provider.shareChildFolderWithEmail(
        folder: provisioned.childFolders['kid_leo']!,
        email: 'Grandma@Gmail.com',
      );
      expect(permissionPayload, isNotNull);
      expect(permissionPayload!['type'], 'user');
      expect(permissionPayload!['role'], 'writer');
      expect(permissionPayload!['type'], isNot('anyone'));
      expect(permissionPayload!['emailAddress'], 'grandma@gmail.com');
      expect(shareResult.sharedViaApi, isTrue);
      expect(shareResult.updatedFolder.sharedWithEmails, ['grandma@gmail.com']);

      final discovered = await provider.discoverSharedChildFolders(
        accountEmailHint: 'grandma@gmail.com',
      );
      expect(discovered.length, 1);
      expect(discovered.single.folderId, 'shared_leo_id');
      expect(discovered.single.childName, 'Leo');
      expect(discovered.single.isSharedWithMe, isTrue);
    });
  });

  group('FamilyCloudScreen Google OAuth, Email Sharing & Discovery UI', () {
    final kidLeo = KidProfile(
      id: 'kid_leo',
      name: 'Leo',
      avatar: '🦁',
      birthday: DateTime(2022, 6, 1),
    );
    final kidMia = KidProfile(
      id: 'kid_mia',
      name: 'Mia',
      avatar: '🐼',
      birthday: DateTime(2024, 3, 15),
    );

    testWidgets(
      'removes manual Drive account/token stubs, runs OAuth auto-provisioning, email sharing, and shared folder discovery',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 1920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final fakeOAuth = _createFakeOAuthService();
        addTearDown(fakeOAuth.dispose);
        final multiCloud = InMemoryMultiFolderCloudProvider(
          providerType: FamilyCloudProviderType.googleDrive,
        );

        var latestSettings = AppSettings(
          profiles: [kidLeo, kidMia],
          activeProfileId: kidLeo.id,
          onboardingCompleted: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                return FamilyCloudScreen(
                  settings: latestSettings,
                  googleOAuthService: fakeOAuth,
                  providerFactory: (_) => multiCloud,
                  onSettingsChanged: (updated) {
                    setState(() => latestSettings = updated);
                  },
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Manual stubs, OAuth labels, "Zero server middleman", "Find Shared",
        // and "Create Folder" must be gone.
        expect(
          find.text('Managing Parent Google Drive Account'),
          findsNothing,
        );
        expect(find.textContaining('Google Drive Access Token'), findsNothing);
        expect(find.textContaining('OAuth'), findsNothing);
        expect(
          find.textContaining('Zero Server Middleman'),
          findsNothing,
        );
        expect(
          find.textContaining('Zero server middleman'),
          findsNothing,
        );
        expect(find.text('Find Shared'), findsNothing);
        expect(find.text('Create Folder'), findsNothing);
        expect(
          find.byKey(const ValueKey('cloud-discover-shared-btn')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('link-child-folder-kid_leo')),
          findsNothing,
        );
        // Share buttons + Share All Folders show even before Google sign-in.
        expect(
          find.byKey(const ValueKey('email-share-child-kid_leo')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('email-share-child-kid_mia')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('share-all-folders-btn')),
          findsOneWidget,
        );
        expect(
          find.text(
            'Family photos, videos, and voice greetings go strictly between your chosen cloud drive and your devices — never through our servers.',
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('google-oauth-scope-notes')),
          findsOneWidget,
        );
        expect(find.text('Connect with Google'), findsOneWidget);

        // Sign in with Google OAuth -> auto-provisions root & per-child subfolders.
        await tester.tap(find.byKey(const ValueKey('google-oauth-signin-btn')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('google-root-folder-text')),
          findsOneWidget,
        );
        expect(latestSettings.familyCloudConfig.isGoogleOAuthConnected, isTrue);
        expect(latestSettings.familyCloudConfig.rootFolderId, isNotEmpty);
        expect(
          latestSettings.familyCloudConfig.childFolders.keys,
          containsAll(['kid_leo', 'kid_mia']),
        );

        // Share Leo's folder by email.
        final emailShareBtn =
            find.byKey(const ValueKey('email-share-child-kid_leo'));
        await tester.scrollUntilVisible(
          emailShareBtn,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(emailShareBtn);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('email-share-input')),
          'grandma@gmail.com',
        );
        await tester.tap(find.byKey(const ValueKey('email-share-submit-btn')));
        await tester.pumpAndSettle();

        expect(find.text('grandma@gmail.com'), findsOneWidget);
        expect(
          latestSettings.familyCloudConfig.childFolders['kid_leo']!
              .sharedWithEmails,
          contains('grandma@gmail.com'),
        );

        // Share an externally created child folder with parent@gmail.com and
        // switch to Contributor role to auto-discover shared folders.
        await multiCloud.shareChildFolderWithEmail(
          folder: const ChildCloudFolderLink(
            profileId: 'shared_mia',
            childName: 'Mia',
            provider: FamilyCloudProviderType.googleDrive,
            folderId: 'ext_shared_mia_folder',
            folderName: 'YourTinySyllabus - Mia',
            folderShareUrl:
                'https://drive.google.com/drive/folders/ext_shared_mia_folder',
            isSharedWithMe: true,
          ),
          email: 'parent@gmail.com',
        );
        final roleSelector =
            find.byKey(const ValueKey('cloud-role-selector'));
        await tester.scrollUntilVisible(
          roleSelector,
          -250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(roleSelector);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Contributor'));
        await tester.pumpAndSettle();

        expect(
          latestSettings.familyCloudConfig.childFolders['kid_mia']!.folderId,
          'ext_shared_mia_folder',
        );
        expect(
          latestSettings
              .familyCloudConfig.childFolders['kid_mia']!.isSharedWithMe,
          isTrue,
        );
        expect(
          find.byKey(const ValueKey('google-oauth-refresh-shared-btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('email-share-child-kid_leo')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('share-all-folders-btn')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'JoinContributorScreen auto-discovers multiple shared child folders via Google OAuth',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 1920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final fakeOAuth = _createFakeOAuthService(email: 'aunt@gmail.com');
        addTearDown(fakeOAuth.dispose);

        final multiCloud = InMemoryMultiFolderCloudProvider(
          providerType: FamilyCloudProviderType.googleDrive,
        );
        await multiCloud.shareChildFolderWithEmail(
          folder: const ChildCloudFolderLink(
            profileId: 'shared_leo',
            childName: 'Leo',
            provider: FamilyCloudProviderType.googleDrive,
            folderId: 'f_leo',
            folderName: 'YourTinySyllabus - Leo',
            folderShareUrl: 'https://drive.google.com/drive/folders/f_leo',
          ),
          email: 'aunt@gmail.com',
        );
        await multiCloud.shareChildFolderWithEmail(
          folder: const ChildCloudFolderLink(
            profileId: 'shared_mia',
            childName: 'Mia',
            provider: FamilyCloudProviderType.googleDrive,
            folderId: 'f_mia',
            folderName: 'YourTinySyllabus - Mia',
            folderShareUrl: 'https://drive.google.com/drive/folders/f_mia',
          ),
          email: 'aunt@gmail.com',
        );

        List<ChildCloudFolderLink>? joinedFolders;
        String? joinedEmail;
        await tester.pumpWidget(
          MaterialApp(
            home: JoinContributorScreen(
              googleOAuthService: fakeOAuth,
              providerFactory: (_) => multiCloud,
              onJoined: (_) {},
              onJoinedChildFolders: (
                folders, {
                required bearerToken,
                refreshToken = '',
                tokenExpiresAt,
                accountEmail = '',
              }) {
                joinedFolders = folders;
                joinedEmail = accountEmail;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('contributor-google-signin-btn')),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('discovered-folder-f_leo')), findsOneWidget);
        expect(find.byKey(const ValueKey('discovered-folder-f_mia')), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('contributor-open-discovered-btn')),
        );
        await tester.pumpAndSettle();

        expect(joinedFolders, isNotNull);
        expect(joinedFolders!.length, 2);
        expect(joinedEmail, 'aunt@gmail.com');
      },
    );
  });

  group('Android & iOS Share Sheet Intake', () {
    test('parses single/multiple photo & video Share Sheet payloads and ignores unsupported items', () {
      final payload = ShareIntakePayload.fromPlatformMap({
        'text': 'Zoo Trip',
        'items': [
          {
            'path': '/tmp/lion.jpg',
            'filename': 'lion.jpg',
            'mimeType': 'image/jpeg',
          },
          {
            'path': '/tmp/penguin.mp4',
            'filename': 'penguin.mp4',
            'mimeType': 'video/mp4',
          },
          {
            'path': '/tmp/notes.pdf',
            'filename': 'notes.pdf',
            'mimeType': 'application/pdf',
          },
        ],
      });

      expect(payload, isNotNull);
      expect(payload!.sharedText, 'Zoo Trip');
      expect(payload.items.length, 2);
      expect(payload.items[0].type, StudioCardType.photo);
      expect(payload.items[1].type, StudioCardType.video);
    });

    testWidgets(
      'ShareIntakeScreen saves shared multi-media to specific child profiles or All Kids',
      (tester) async {
        final tmp = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('yts_share_intake_'),
        ))!;
        addTearDown(() {
          try {
            tmp.deleteSync(recursive: true);
          } catch (_) {}
        });

        final storage = OfflineStorageManager(rootDir: tmp);
        await tester.runAsync(storage.initialize);
        final repo = ParentStudioRepository(storage: storage);

        final kidLeo = KidProfile(
          id: 'kid_leo',
          name: 'Leo',
          avatar: '🦁',
          birthday: DateTime(2022, 6, 1),
        );
        final kidMia = KidProfile(
          id: 'kid_mia',
          name: 'Mia',
          avatar: '🐼',
          birthday: DateTime(2024, 3, 15),
        );

        final payload = ShareIntakePayload(
          sharedText: 'Park Walk',
          receivedAt: DateTime(2026, 12, 26),
          items: [
            SharedMediaItem(
              type: StudioCardType.photo,
              filename: 'duck1.jpg',
              mimeType: 'image/jpeg',
              inlineBytes: Uint8List.fromList(List<int>.filled(1024, 0xAB)),
            ),
            SharedMediaItem(
              type: StudioCardType.video,
              filename: 'duck2.mp4',
              mimeType: 'video/mp4',
              inlineBytes: Uint8List.fromList(List<int>.filled(2048, 0xCD)),
            ),
          ],
        );

        List<ParentStudioCardManifest>? returned;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () async {
                      returned = await Navigator.of(context)
                          .push<List<ParentStudioCardManifest>>(
                        MaterialPageRoute(
                          builder: (_) => ShareIntakeScreen(
                            payload: payload,
                            profiles: [kidLeo, kidMia],
                            repository: repo,
                          ),
                        ),
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(find.text('Add 2 Shared Items'), findsOneWidget);

        // Uncheck All Kids -> targets first child (Leo) only.
        await tester.tap(find.byKey(const ValueKey('recipient-all-kids')));
        await tester.pumpAndSettle();

        final saveBtn = find.byKey(const ValueKey('share-intake-save-btn'));
        await tester.scrollUntilVisible(
          saveBtn,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(saveBtn);
        await _settle(tester, () => returned != null);

        expect(returned!.length, 2);
        expect(returned![0].recipientProfileIds, ['kid_leo']);
        expect(returned![1].recipientProfileIds, ['kid_leo']);
        expect(returned![0].title, 'Park Walk (1)');
        expect(returned![1].title, 'Park Walk (2)');
        final stored = await tester.runAsync(repo.listCards);
        expect(stored!.length, 2);
      },
    );

    testWidgets(
      'incoming Share Sheet payload meets Parent Gate in Kids Zone and opens directly in Parent Zone',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 1920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final dir = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('yts_app_share_'),
        ))!;
        addTearDown(() {
          try {
            dir.deleteSync(recursive: true);
          } catch (_) {}
        });

        final kid = KidProfile(
          id: 'kid_leo',
          name: 'Leo',
          avatar: '🦁',
          birthday: DateTime(2022, 6, 1),
        );
        final payload = ShareIntakePayload(
          receivedAt: DateTime(2026, 12, 26),
          items: [
            SharedMediaItem(
              type: StudioCardType.photo,
              filename: 'shared.jpg',
              mimeType: 'image/jpeg',
              inlineBytes: Uint8List.fromList(List<int>.filled(512, 0x11)),
            ),
          ],
        );

        // 1. Kids Zone device: incoming Share Sheet MUST hit Parent Gate first (A-GATE-1).
        final kidsStore = AppStateStore(directory: Directory('${dir.path}/k'));
        await tester.runAsync(
          () => kidsStore.save(
            AppSettings(
              onboardingCompleted: true,
              deviceStartZone: DeviceStartZone.kidsZone,
              startOnMode: StartOnMode.topicPicker,
              libraryPackMode: LibraryPackMode.bundled,
              profiles: [kid],
              activeProfileId: kid.id,
            ),
          ),
        );
        final kidsIntake = InMemoryShareIntakeService(initialPayload: payload);
        await tester.pumpWidget(
          YourTinySyllabusApp(
            key: UniqueKey(),
            stateStore: kidsStore,
            wakeLockController: SmartWakeLockController(adapter: _NoWakeLock()),
            offlineStorageManager:
                OfflineStorageManager(rootDir: Directory('${dir.path}/kb')),
            billingProvider:
                StoreBillingProvider(adapter: FakeStoreBillingAdapter()),
            familyCloudProviderFactory: (_) => InMemoryFamilyCloudProvider(),
            connectivityChecker: _Wifi(),
            shareIntakeService: kidsIntake,
          ),
        );
        await _settle(
          tester,
          () => find.text('Ask a grown-up!').evaluate().isNotEmpty,
        );
        expect(find.byType(ShareIntakeScreen), findsNothing);

        // Solve Parent Gate -> opens ShareIntakeScreen.
        final prompt = tester
            .widgetList<Text>(find.byType(Text))
            .map((t) => t.data ?? '')
            .firstWhere((t) => t.endsWith('= ?'));
        final m = RegExp(r'(\d+) (.) (\d+)').firstMatch(prompt)!;
        final a = int.parse(m[1]!), b = int.parse(m[3]!);
        await tester.enterText(
          find.byKey(const ValueKey('parent-gate-answer-input')),
          '${m[2] == '+' ? a + b : a * b}',
        );
        await tester.tap(find.byKey(const ValueKey('parent-gate-submit-btn')));
        await _settle(
          tester,
          () => find.byType(ShareIntakeScreen).evaluate().isNotEmpty,
        );

        // Close first app cleanly.
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(minutes: 5));

        // 2. Parent Zone device: live Share Sheet opens directly with no second gate.
        final parentStore = AppStateStore(directory: Directory('${dir.path}/p'));
        await tester.runAsync(
          () => parentStore.save(
            AppSettings(
              onboardingCompleted: true,
              deviceStartZone: DeviceStartZone.parentZone,
              startOnMode: StartOnMode.topicPicker,
              libraryPackMode: LibraryPackMode.bundled,
              profiles: [kid],
              activeProfileId: kid.id,
            ),
          ),
        );
        final parentIntake = InMemoryShareIntakeService();
        await tester.pumpWidget(
          YourTinySyllabusApp(
            key: UniqueKey(),
            stateStore: parentStore,
            wakeLockController: SmartWakeLockController(adapter: _NoWakeLock()),
            offlineStorageManager:
                OfflineStorageManager(rootDir: Directory('${dir.path}/pb')),
            billingProvider:
                StoreBillingProvider(adapter: FakeStoreBillingAdapter()),
            familyCloudProviderFactory: (_) => InMemoryFamilyCloudProvider(),
            connectivityChecker: _Wifi(),
            shareIntakeService: parentIntake,
          ),
        );
        await _settle(
          tester,
          () => find.byType(CircularProgressIndicator).evaluate().isEmpty,
        );

        parentIntake.emitPayload(payload);
        await _settle(
          tester,
          () => find.byType(ShareIntakeScreen).evaluate().isNotEmpty,
        );
        expect(find.text('Ask a grown-up!'), findsNothing);

        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(minutes: 5));
      },
    );
  });
}
