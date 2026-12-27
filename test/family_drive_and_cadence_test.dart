import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:your_tiny_syllabus/engine/presentation_engine.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/models/learning_card.dart';
import 'package:your_tiny_syllabus/models/parent_studio_card.dart';
import 'package:your_tiny_syllabus/services/family_cloud/cloud_drive_providers.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_models.dart';
import 'package:your_tiny_syllabus/services/family_cloud/family_cloud_sync_service.dart';
import 'package:your_tiny_syllabus/services/family_cloud/google_drive_oauth_service.dart';
import 'package:your_tiny_syllabus/storage/offline_storage_manager.dart';
import 'package:your_tiny_syllabus/storage/parent_studio_repository.dart';
import 'package:your_tiny_syllabus/studio/ytscard_bundler.dart';
import 'package:your_tiny_syllabus/ui/onboarding/onboarding_flow.dart';
import 'package:your_tiny_syllabus/ui/studio/join_contributor_screen.dart';

class _FakeGoogleAuthorizer implements GoogleDriveOAuthAuthorizer {
  @override
  Future<GoogleOAuthAuthCodeResult> authorize(
    Uri authorizationUri, {
    required String callbackScheme,
  }) async {
    return GoogleOAuthAuthCodeResult(
      authorizationCode: 'test_auth_code',
      state: authorizationUri.queryParameters['state'] ?? '',
    );
  }
}

Uint8List _makeFamilyCardZip({
  required String id,
  required String title,
  List<String> recipients = const ['all'],
}) {
  final manifest = ParentStudioCardManifest(
    id: id,
    type: StudioCardType.photo,
    title: title,
    recipientProfileIds: recipients,
    mediaFile: 'media.jpg',
    createdAt: DateTime(2026, 12, 6, 9),
  );
  final built = YtsCardBundler.buildBundleFiles(
    manifest: manifest,
    mediaBytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4]),
  );
  return YtsCardBundler.packToZipBytes(built.files);
}

void main() {
  group('Pipeline 2: Per-Child Cloud Folders, Deep Links & Zero Public-Write Policy', () {
    test('creates per-child folder links, deep links, and rejects public-write URLs', () async {
      final multiCloud = InMemoryMultiFolderCloudProvider(
        providerType: FamilyCloudProviderType.googleDrive,
      );

      final link = await multiCloud.createOrLinkChildFolder(
        profileId: 'kid_leo',
        childName: 'Leo',
        accountEmailHint: 'parent@gmail.com',
      );

      expect(link.folderName, 'YourTinySyllabus - Leo');
      expect(link.accessMode, CloudFolderAccessMode.inviteOnlyCollaborators);
      expect(link.folderShareUrl, startsWith('https://drive.google.com/drive/folders/'));

      final deepLink = link.buildDeepLink();
      expect(deepLink, startsWith('yourtinysyllabus://invite?'));
      expect(deepLink, contains('child=Leo'));

      final parsed = ChildFolderInviteLink.parse(deepLink);
      expect(parsed.provider, FamilyCloudProviderType.googleDrive);
      expect(parsed.childId, 'kid_leo');
      expect(parsed.childName, 'Leo');
      expect(parsed.folderUrl, link.folderShareUrl);

      // Unauthenticated public-write links must be blocked.
      expect(
        () => ChildCloudFolderLink.validateInviteOnlyFolderUrl(
          'https://drive.google.com/drive/folders/abc123?public_write=1',
          FamilyCloudProviderType.googleDrive,
        ),
        throwsFormatException,
      );
      expect(
        () => ChildFolderInviteLink.parse(
          'https://onedrive.live.com/?id=abc&anyone_can_edit=true',
        ),
        throwsFormatException,
      );
    });

    test('iCloud Drive directory provider writes and lists .ytscard directly without any server', () async {
      final tempDir = await Directory.systemTemp.createTemp('yts_icloud_test_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final icloud = ICloudDriveFamilyCloudProvider(rootDirectory: tempDir);
      final link = await icloud.createOrLinkChildFolder(
        profileId: 'kid_mia',
        childName: 'Mia',
      );
      expect(link.folderName, 'YourTinySyllabus - Mia');

      final childDirProvider = ICloudDriveFamilyCloudProvider(
        rootDirectory: Directory('${tempDir.path}/${link.folderName}'),
      );
      expect(await childDirProvider.testConnection(), isTrue);

      final zip = _makeFamilyCardZip(
        id: 'birthday_wish_1',
        title: 'Happy Birthday Mia!',
        recipients: const ['kid_mia'],
      );
      await childDirProvider.uploadCard(
        cardId: 'birthday_wish_1',
        zipBytes: zip,
      );
      final listed = await childDirProvider.listCards();
      expect(listed.map((e) => e.cardId), ['birthday_wish_1']);
    });

    test('autoApproveFamilyUploads toggle controls immediate visibility vs Parent Studio review', () async {
      final tempDir = await Directory.systemTemp.createTemp('yts_approve_test_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final storage = OfflineStorageManager(rootDir: Directory('${tempDir.path}/b'));
      await storage.initialize();
      final repo = ParentStudioRepository(storage: storage);

      final multiCloud = InMemoryMultiFolderCloudProvider(
        providerType: FamilyCloudProviderType.googleDrive,
      );
      final leoLink = await multiCloud.createOrLinkChildFolder(
        profileId: 'kid_leo',
        childName: 'Leo',
      );
      final leoProvider = multiCloud.scopedToFolder(leoLink.folderId);

      // Relative uploads birthday greeting into Leo's folder.
      await leoProvider.uploadCard(
        cardId: 'grandma_bday',
        zipBytes: _makeFamilyCardZip(id: 'grandma_bday', title: 'Happy Birthday!'),
      );

      final sync = FamilyCloudSyncService(
        provider: leoProvider,
        repository: repo,
        stateDir: Directory('${tempDir.path}/sync'),
      );

      // With autoApproveFamilyUploads = false, card is stored as pendingReview.
      final res = await sync.syncNow(
        targetProfileId: 'kid_leo',
        sourceFolderId: leoLink.folderId,
        autoApproveFamilyUploads: false,
        now: DateTime(2026, 12, 6, 12),
      );
      expect(res.downloadedIds, ['grandma_bday']);

      final loaded = await repo.getCard('grandma_bday');
      expect(loaded, isNotNull);
      expect(loaded!.approvalStatus, FamilyCardApprovalStatus.pendingReview);
      expect(loaded.recipientProfileIds, ['kid_leo']);
      expect(loaded.toLearningCard().isEligibleForFeed, isFalse);

      // Parent approves -> immediately eligible for Leo's feed.
      await repo.updateCardMetadata(
        loaded.copyWith(approvalStatus: FamilyCardApprovalStatus.approved),
      );
      final approved = await repo.getCard('grandma_bday');
      expect(approved!.toLearningCard().isEligibleForFeed, isTrue);
    });
  });

  group('Family Card Playback Cadence Settings', () {
    final profile = KidProfile(
      id: 'kid_leo',
      name: 'Leo',
      avatar: '🦊',
      birthday: DateTime(2022, 6, 1),
      languageWeights: const {'en': 100},
      enabledTopics: const {'colors'},
    );

    final now = DateTime(2026, 12, 6, 15);
    final libraryCards = [
      for (var i = 1; i <= 5; i++)
        LearningCard(
          id: 'lib_$i',
          title: 'Lib $i',
          topic: 'colors',
          languages: const ['en'],
          minAge: 2,
          maxAge: 8,
        ),
    ];

    final familyCards = [
      LearningCard(
        id: 'fam_new_1',
        title: 'Auntie Greeting 1',
        topic: 'parent_studio',
        languages: const ['en'],
        minAge: 0,
        maxAge: 99,
        source: CardSourceBucket.parentStudio,
        recipientProfileIds: const ['kid_leo'],
        receivedAt: DateTime(2026, 12, 6, 14),
        playedCount: 0,
      ),
      LearningCard(
        id: 'fam_new_2',
        title: 'Grandpa Greeting 2',
        topic: 'parent_studio',
        languages: const ['en'],
        minAge: 0,
        maxAge: 99,
        source: CardSourceBucket.parentStudio,
        recipientProfileIds: const ['kid_leo'],
        receivedAt: DateTime(2026, 12, 6, 13),
        playedCount: 0,
      ),
      LearningCard(
        id: 'fam_old_played',
        title: 'Old Played Clip',
        topic: 'parent_studio',
        languages: const ['en'],
        minAge: 0,
        maxAge: 99,
        source: CardSourceBucket.parentStudio,
        recipientProfileIds: const ['kid_leo'],
        receivedAt: DateTime(2026, 11, 1),
        playedCount: 1,
      ),
    ];

    test('supports sameDayInterspersed, newFamilyBatch, manualParentStudioOnly, and playOnceThenArchive', () {
      final engine = PresentationEngine(sameCardCooldown: 15, random: Random(3));
      final catalog = [...libraryCards, ...familyCards];

      // 1. newFamilyBatch puts all new family cards together at the front.
      final batchQueue = engine.buildQueue(
        profile: profile,
        catalog: catalog,
        count: 6,
        now: now,
        libraryOrder: LibraryOrder.catalog,
        familyPlaybackSettings: const FamilyPlaybackSettings(
          deliveryTiming: FamilyCardDeliveryTiming.newFamilyBatch,
          repeatBehavior: FamilyCardRepeatBehavior.keepInRotation,
        ),
      );
      expect(batchQueue[0].card.id, 'fam_new_1');
      expect(batchQueue[1].card.id, 'fam_new_2');
      expect(batchQueue[2].card.source, CardSourceBucket.library);

      // 2. sameDayInterspersed mixes new family cards among library cards.
      final interspersedQueue = engine.buildQueue(
        profile: profile,
        catalog: catalog,
        count: 6,
        now: now,
        libraryOrder: LibraryOrder.catalog,
        familyPlaybackSettings: const FamilyPlaybackSettings(
          deliveryTiming: FamilyCardDeliveryTiming.sameDayInterspersed,
          repeatBehavior: FamilyCardRepeatBehavior.keepInRotation,
        ),
      );
      final idsInterspersed = interspersedQueue.map((e) => e.card.id).toList();
      expect(idsInterspersed, containsAll(['fam_new_1', 'fam_new_2']));
      // Second new family card appears after library cards, not back-to-back with fam_new_1.
      expect(idsInterspersed.indexOf('fam_new_2'), greaterThan(1));

      // 3. manualParentStudioOnly excludes all family cards from kid feed.
      final manualQueue = engine.buildQueue(
        profile: profile,
        catalog: catalog,
        count: 6,
        now: now,
        libraryOrder: LibraryOrder.catalog,
        familyPlaybackSettings: const FamilyPlaybackSettings(
          deliveryTiming: FamilyCardDeliveryTiming.manualParentStudioOnly,
        ),
      );
      expect(
        manualQueue.every((e) => e.card.source != CardSourceBucket.parentStudio),
        isTrue,
      );

      // 4. playOnceThenArchive excludes already-played family cards (playedCount >= 1).
      final onceQueue = engine.buildQueue(
        profile: profile,
        catalog: catalog,
        count: 8,
        now: now,
        libraryOrder: LibraryOrder.catalog,
        familyPlaybackSettings: const FamilyPlaybackSettings(
          deliveryTiming: FamilyCardDeliveryTiming.sameDayInterspersed,
          repeatBehavior: FamilyCardRepeatBehavior.playOnceThenArchive,
        ),
      );
      expect(onceQueue.map((e) => e.card.id), isNot(contains('fam_old_played')));
    });
  });

  group('Invited Member Onboarding & Deep Link UI', () {
    testWidgets('OnboardingFlow offers Invited Member option alongside Parent / Child Setup', (tester) async {
      var joinedTapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: OnboardingFlow(
            onComplete: (_, _) {},
            onJoinContributor: () => joinedTapped = true,
          ),
        ),
      );

      expect(find.text('Parent / Child Setup'), findsOneWidget);
      expect(
        find.text('I Was Invited to Share Family Moments'),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('onboarding-join-contributor-btn')),
      );
      await tester.pump();
      expect(joinedTapped, isTrue);
    });

    testWidgets('JoinContributorScreen auto-populates yourtinysyllabus://invite deep link and requires invited account', (tester) async {
      tester.view.physicalSize = const Size(1080, 1920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final link = const ChildCloudFolderLink(
        profileId: 'kid_leo',
        childName: 'Leo',
        provider: FamilyCloudProviderType.googleDrive,
        folderId: 'folder_xyz',
        folderName: 'YourTinySyllabus - Leo',
        folderShareUrl: 'https://drive.google.com/drive/folders/folder_xyz',
      ).buildDeepLink();

      final fakeOAuth = GoogleDriveOAuthService(
        config: const GoogleDriveOAuthConfig(clientId: 'test-client-id'),
        authorizer: _FakeGoogleAuthorizer(),
        httpClient: MockClient((req) async {
          if (req.url.toString().contains('token')) {
            return http.Response(
              jsonEncode({
                'access_token': 'oauth_access_123',
                'refresh_token': 'oauth_refresh_456',
                'expires_in': 3600,
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({'email': 'grandma@gmail.com'}),
            200,
          );
        }),
      );
      addTearDown(fakeOAuth.dispose);

      ChildCloudFolderLink? joinedFolder;
      String? capturedToken;
      await tester.pumpWidget(
        MaterialApp(
          home: JoinContributorScreen(
            initialInviteLink: link,
            googleOAuthService: fakeOAuth,
            providerFactory: (_) => InMemoryMultiFolderCloudProvider(
              providerType: FamilyCloudProviderType.googleDrive,
            ),
            onJoined: (_) {},
            onJoinedChildFolder: (f, {required bearerToken}) {
              joinedFolder = f;
              capturedToken = bearerToken;
            },
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('Invite-Only Collaborator Folder'), findsOneWidget);
      expect(find.textContaining('YourTinySyllabus - Leo'), findsOneWidget);

      // Submitting Google Drive deep link without signing in with Google shows error.
      final submitFinder = find.byKey(
        const ValueKey('contributor-join-submit-btn'),
      );
      await tester.scrollUntilVisible(
        submitFinder,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(submitFinder);
      await tester.pump();
      expect(find.byKey(const ValueKey('contributor-join-error')), findsOneWidget);

      // Sign in with Google OAuth instead of manual token/email stub.
      final signInFinder = find.byKey(
        const ValueKey('contributor-google-signin-btn'),
      );
      await tester.scrollUntilVisible(
        signInFinder,
        -250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(signInFinder);
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        submitFinder,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(submitFinder);
      await tester.pump();

      expect(joinedFolder, isNotNull);
      expect(joinedFolder!.profileId, 'kid_leo');
      expect(joinedFolder!.accountEmailHint, 'grandma@gmail.com');
      expect(capturedToken, 'oauth_access_123');
    });
  });
}
