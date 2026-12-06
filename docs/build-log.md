# Build Log — Your Tiny Syllabus (Phase 1 Core Shell)

## Assumptions & Architecture Decisions
- **Bundle / Application ID**: `com.striatumos.yourtinysyllabus` on both Android (`applicationId`) and iOS (`PRODUCT_BUNDLE_IDENTIFIER`).
- **COPPA / 2026 Store Compliance**: Zero third-party analytics, ads, crash reporters, or device IDs. `com.google.android.gms.permission.AD_ID` is explicitly stripped via `tools:node="remove"` in `android/app/src/main/AndroidManifest.xml`. Cleartext traffic is blocked globally and permitted only for `127.0.0.1` / `localhost` (`network_security_config.xml` on Android, `NSAllowsLocalNetworking` on iOS).
- **Tablet Detection**: Standard Material breakpoint `shortestSide >= 600` dp. Phones lock strictly to `DeviceOrientation.portraitUp`; tablets allow all four orientations with 9:16 dark pillarboxing in Landscape.
- **Smart Wake Lock**: Defaults to 75 seconds idle timeout (within 60–90s requirement); resets on pointer interaction and releases immediately when the app backgrounds.
- **Chinese Localization**: Strictly Taiwan Mandarin (`zh-TW`, Traditional Chinese characters only).

---

## Milestone 1 — Project Scaffold, Orientation & Safe-Area Shell
- **Date**: 2026-12-05
- **Completed**:
  - Initialized Flutter project (`your_tiny_syllabus`) targeting Android and iOS/iPadOS.
  - Configured COPPA-compliant AndroidManifest (`AD_ID` removed, loopback-only `network_security_config.xml`) and iOS `Info.plist` (portrait-only iPhone, all-orientations iPad, `NSAllowsLocalNetworking`).
  - Implemented `OrientationManager`, `SmartWakeLockController`, and `KidViewportShell` (safe-area bottom buffer + 9:16 tablet landscape pillarboxing).
  - Verified with `flutter analyze` and `flutter test`.

## Milestone 2 — Local Loopback Server & Pre-Warmed WebView Card Player
- **Date**: 2026-12-05
- **Completed**:
  - Added `webview_flutter`, `webview_flutter_wkwebview`, `webview_flutter_android`, `path`, and `flutter_tts`.
  - Built `LocalCardServer` (`http://127.0.0.1:<port>/`) serving bundled sample cards and local storage buckets with MIME types, CORS headers, and path-traversal protection.
  - Configured iOS `AppDelegate.swift` with `AVAudioSession` `.playback` category (plays with physical mute switch on) and automatic deactivation on background.
  - Built 3-slot pre-warmed `WebViewCardPool` (`allowsInlineMediaPlayback`, no user gesture required for media, `YtsBridge` JS channel) and `CardFeedView` vertical `PageView` with `lock_swipe`/`unlock_swipe` gesture arbitration.
  - Bundled 4 interactive HTML5 test cards in `assets/sample_cards/` (`en`, `zh-TW` Traditional Chinese + Zhuyin, `es`, and interactive Canvas drag with `lock_swipe`).
  - Added unit tests for `CardBridgeMessage` and `LocalCardServer`.

## Milestone 3 — Profiles, Birthdays, Presentation Engine & Two-Bucket Offline Bank
- **Date**: 2026-12-05
- **Completed**:
  - Added `path_provider`, `archive`, and `http`.
  - Created `KidProfile` (birthday-driven auto age/level/band, multi-profile support, language weights, `zh-TW` Zhuyin toggle, hidden cards & per-language hides, 30-item recently seen history), `LearningCard`, and `AppSettings` models.
  - Built `PresentationEngine`: serves only `reviewed` library cards (plus `parentStudio`), matches computed age and active topics, groups ordered `series` clusters consecutively, picks one language per card via weighted sliders, and enforces an 18-card (15–20 range) same-card cooldown across all languages.
  - Built `OfflineStorageManager` with isolated Bucket 1 (`library_bank`, atomic temp-folder unzip swap, Zip Slip guard, `min_app_version` manifest check, LRU eviction) and Bucket 2 (`parent_studio`, separate cap), plus JSON-backed `AppStateStore` with backup export/import.
  - Added unit tests covering birthday-to-age, 18-card same-card cooldown, series ordering, and two-bucket storage isolation.

## Milestone 4 — 60-Second Onboarding, Gentle "Goodnight" Timer & Parent Gate
- **Date**: 2026-12-05
- **Completed**:
  - Built 3-step `OnboardingFlow` (1: child name/avatar/birthday with live computed age, 2: language selection including `zh-TW` Taiwan Mandarin + Zhuyin toggle, 3: launch into feed).
  - Built `GoodnightTimerController` (`Off / 15 min / 30 min / 10 cards`) and calm, sleepy `GoodnightScreen` ("Tap a grown-up to continue").
  - Built strict `ParentGateHoldCorner` (invisible 3-second top-right long-press; zero clickable buttons in Kid Feed), `ParentGateChallenge` (randomized two-digit addition/multiplication), and `ParentGateScreen` (spoken *"Ask a grown-up!"* cue + big obvious Back arrow).
  - Added unit tests for Parent Gate math validation and Goodnight session timer.

## Milestone 5 — Parent Zone UI & "Suggest a Topic or Game"
- **Date**: 2026-12-05
- **Completed**:
  - Built full locked `ParentZoneScreen` (only reachable behind the 3-second hold + math Parent Gate) with 4 tabs:
    1. `ProfilesTab`: Kid Profile Switcher & Manager (add/edit/remove profiles + birthdays with automatic age/band).
    2. `RecentlySeenTab`: Last 30 seen cards with one-tap **Hide** or **Hide in this language**, plus Hidden Cards list with **Undo**.
    3. `ContentControlsTab`: Language rotation sliders (`en`, `zh-TW`, `es`), Zhuyin toggle, topic/module switches, Start-on setting (`Random Feed` vs. `Topic Picker`), Goodnight timer selector, Bucket 1 offline bank play-time selector (`15 / 30 / 60 / 120 min`), and Bucket 2 Parent Studio cap selector (`100 / 250 / 500 / 1000 MB`).
    4. `SuggestAndAboutTab`: Anonymous **"Suggest a Topic or Game"** form (`idea` + optional age band `2–3` / `4–5` / `6–8` ONLY, via `SuggestionService` with configurable webhook + offline queue fallback) plus Restore Purchases placeholder (Phase 3), Export/Import local JSON backup, Privacy Policy, Support email, and CC BY / CC BY-SA Credits.
  - Wired full end-to-end app lifecycle in `lib/app.dart` (onboarding -> Kid Feed / Topic Picker -> Goodnight screen -> Parent Gate -> Parent Zone) and added `TopicPickerView`.
  - Added unit tests for anonymous suggestion payloads and local backup export/import.

---

# Phase 2 — Parent Studio ("Made by You")

## Phase 2 Assumptions & Architecture Decisions
- **`.ytscard` Format**: Standard ZIP archive containing `manifest.json`, generated self-contained HTML5 `index.html` (wired to Phase 1's `window.YtsBridge` + `ytsOnActive`/`ytsOnInactive`/`yts:pause`), `media.<ext>`, and optional `audio/<clip>.<ext>` voice recordings.
- **Zero-Bloat Audio & Video**: Built-in SFX (`boing`, `giggle`, `bark`, `trumpet`, `pop`, `applause`, `whoosh`) and mood music loops (`upbeat`, `silly`, `calm`, `adventure`) are synthesized offline via Web Audio API inside each `.ytscard`'s `index.html` (zero copyright risk, tiny bundle footprint). Video Studio trims/mutes/adds music & SFX via HTML5 `<video>` + Web Audio parameters instead of bundling native FFmpeg.
- **100% On-Device**: All Parent Studio bundles live in isolated Bucket 2 (`parent_studio`), strictly respecting the parent's storage cap without ever touching Bucket 1 (`library_bank`).

## Phase 2 / Milestone 1 — `.ytscard` Bundle Format, Bucket 2 Integration & Parent Device Mode
- **Date**: 2026-12-05
- **Completed**:
  - Created `ParentStudioCardManifest`, `PhotoCropConfig`, `PhotoHotspot`, `PhotoSticker`, `VideoTrimConfig`, `VideoSfxEvent`, and `StudioAudioLibrary`.
  - Built `YtsCardHtmlGenerator` (self-contained HTML5 player for Photo Studio and Video Studio cards) and `YtsCardBundler` (ZIP pack/unpack with strict Zip Slip protection).
  - Extended `OfflineStorageManager` with Bucket 2 delete/dir helpers and built `ParentStudioRepository` (save, list, update metadata/recipients, delete, cap warning check, `.ytscard` export/import).
  - Added `parentDeviceMode` to `AppSettings`, toggle in `ContentControlsTab`, and direct launch into `ParentZoneScreen` with one-tap **Preview Kid Feed** button in `app.dart`.
  - Added `test/parent_studio_bundle_test.dart` (21/21 tests passing, `flutter analyze` clean).

## Phase 2 / Milestone 2 — Parent Studio Hub, Fast 2-Tap Upload & Multi-Kid Recipient Checkboxes
- **Date**: 2026-12-05
- **Completed**:
  - Added `image_picker`, `video_player`, and `share_plus` dependencies behind clean testable service abstractions (`StudioMediaPicker`, `StudioCardShareService`, `StudioVoiceRecorder`).
  - Built `RecipientSelector` (individual Kid Profile checkboxes + one-tap **All Kids** toggle).
  - Built `QuickSaveStudioScreen` (Fast 2-Tap Upload with optional title, optional voice label, recipient checkboxes, pre-save Bucket 2 cap warning, **Save to Feed**, and **Customize / Make It Fun** handoff).
  - Built `ParentStudioTab` (Bucket 2 storage meter, big **+ Add Photo / Video** button, card grid with thumbnail, recipient badges, Preview, Edit Recipients, Export `.ytscard`, and Delete) and wired it into `ParentZoneScreen` as the **Studio** tab.
  - Added widget test `test/parent_studio_hub_test.dart` (22/22 tests passing, `flutter analyze` clean).

## Phase 2 / Milestone 3 — Fun Photo Studio (Crop/Rotate, Stickers, Tap-Zone Hotspots & Peekaboo)
- **Date**: 2026-12-05
- **Completed**:
  - Built `PhotoStudioScreen` with an interactive 9:16 photo canvas supporting:
    - **Crop & Rotate**: 9:16 Fill/Fit toggle and 90° rotation.
    - **Stickers**: Kid-friendly sticker palette (`⭐ 💖 🕶️ 👑 💬 ✨ 🌈 🎈`) with drag-to-reposition and size slider.
    - **Tap-Zone Sound Hotspots**: Tap anywhere on the photo to drop a glowing ring at normalized `(x, y)` coordinates, attach either a recorded voice clip or a built-in SFX (`boing`, `giggle`, `bark`, `trumpet`, `pop`, `applause`), and tap rings to edit or remove.
    - **Peekaboo Reveal**: Toggle switch with live cloud-overlay preview; compiles into rub/tap-to-reveal HTML5 canvas firing `lock_swipe`/`unlock_swipe`.
  - Wired `PhotoStudioScreen` into `ParentStudioTab`'s **Customize / Make It Fun** flow.
  - Added widget & HTML verification test `test/photo_studio_test.dart` (23/23 tests passing, `flutter analyze` clean).

## Phase 2 / Milestone 4 — Fun Video Studio (Trim, Mute, Music & Sound Effects)
- **Date**: 2026-12-05
- **Completed**:
  - Built `VideoStudioScreen` with `video_player` preview (plus graceful headless timeline fallback), draggable Start/End trim handles, **Mute Original Audio** switch, **Loop Trimmed Clip** toggle (never auto-advances), 4 background music mood loops (`upbeat`, `silly`, `calm`, `adventure`) with volume balance slider, and timestamped SFX drops (`boing`, `giggle`, `applause`, `whoosh`).
  - Wired `VideoStudioScreen` into `ParentStudioTab`'s **Customize / Make It Fun** flow.
  - Added widget & HTML verification test `test/video_studio_test.dart` (24/24 tests passing, `flutter analyze` clean).

## Phase 2 / Milestone 5 — Seamless Kid Feed Playback & Presentation Engine Integration
- **Date**: 2026-12-05
- **Completed**:
  - Updated `PresentationEngine` to strictly filter `CardSourceBucket.parentStudio` cards by `recipientProfileIds` (`["all"]` or active child's `profile.id`) and serve them alongside library cards.
  - Enhanced `LocalCardServer` with video/audio MIME types (`.mp4`, `.mov`, `.webm`, `.m4a`, `.aac`) and HTTP `Range` (`206 Partial Content`, `Accept-Ranges: bytes`, `Content-Range`) support so trimmed HTML5 `<video>` seeking works cleanly on iOS WKWebView and Android WebView.
  - Wired `YourTinySyllabusApp` to merge Bucket 2 Parent Studio cards into the Kid Feed queue, reload automatically on Studio edits, and provide full-screen single-card preview inside Parent Studio.
  - Added integration tests `test/phase2_feed_integration_test.dart` (26/26 tests passing, `flutter analyze` clean).

---

# Phase 3 — Family Cloud Sync, Contributor Mode, RevenueCat Paywall & 2026 Store Readiness

## Phase 3 Assumptions & Architecture Decisions
- **Bring Your Own Family Cloud**: Uses a pluggable `FamilyCloudProvider` abstraction with a production-ready WebDAV / Private HTTPS Folder provider (`WebDavFamilyCloudProvider`) using standard HTTPS `PROPFIND`/`GET`/`PUT`/`DELETE` via `package:http` — zero company servers, zero unapproved third-party OAuth SDKs.
- **Compact Family Invite**: Encoded as `ytsfamily://join?v=1&d=<base64url(gzip(json))>` carrying the HTTPS folder endpoint, optional credentials/token, family name, and lightweight kid nickname/avatar roster (`FamilyKidRosterEntry`) so remote relatives can connect in one paste without accounts or logins.
- **Auto-Offload Safety**: Bucket 2 Auto-Offload only ever evicts oldest local cards that are verified as synced in Family Cloud (`isCardSyncedToCloud`), never touches Bucket 1, and never evicts unsynced local-only cards.
- **2-Tier Paywall & Offline Grace**: RevenueCat adapter reads platform API keys via `--dart-define=RC_IOS_API_KEY` / `RC_ANDROID_API_KEY` (never hardcoded), uses anonymous IDs with zero PII/AD_ID, and enforces a 7-day offline grace period backed by cached `EntitlementSnapshot`. Remote Contributor Mode remains 100% free.

## Phase 3 / Milestone 1 — Cross-Platform Family Cloud Sync Engine
- **Date**: 2026-12-06
- **Completed**:
  - Created `FamilyCloudConfig`, `FamilyKidRosterEntry`, `FamilyInvitePayload` (`ytsfamily://join?v=1&d=...` with HTTPS enforcement), `RemoteCardEntry`, `SyncedCardMeta`, and `FamilySyncResult` in `lib/services/family_cloud/family_cloud_models.dart`.
  - Built pluggable `FamilyCloudProvider` interface, production `WebDavFamilyCloudProvider` (HTTPS `PROPFIND`/`GET`/`PUT`/`DELETE` + namespace-agnostic 207 XML parser), and deterministic `InMemoryFamilyCloudProvider`.
  - Built `FamilyCloudSyncService` with equal publishing rights (no gatekeeper), incremental ETag tracking (`family_sync_state.json`), Zip Slip validation via `YtsCardBundler`, `recipient_profile_ids` filtering, Wi-Fi-only guard, and automatic offline retry queue.
  - Built locked Parent Gate `FamilyCloudScreen` for configuring WebDAV, testing connection, triggering sync, and generating/copying/sharing Family Invite Links.
  - Extended `AppSettings` (`schemaVersion: 2`) with `familyCloudConfig`, `contributorMode`, `autoOffloadBucket2`, and `contributorKidRoster`.
  - Added unit tests `test/family_cloud_sync_test.dart` (32/32 tests passing, `flutter analyze` clean).

## Phase 3 / Milestone 2 — Contributor Mode & Bucket 2 Auto-Offload
- **Date**: 2026-12-06
- **Completed**:
  - Added Bucket 2 LRU tracking (`markParentStudioCardViewed`) and safe cloud-verified eviction (`offloadOldestParentStudioCards`) in `OfflineStorageManager` + `autoOffloadBucket2IfNeeded` in `FamilyCloudSyncService` (only offloads oldest-viewed cards confirmed in Family Cloud, never touches Bucket 1 or unsynced local-only cards, and avoids re-downloading offloaded cards on subsequent incremental syncs).
  - Built free **Contributor Mode** for remote parents/grandparents: `JoinContributorScreen` (paste Family Invite Link, preview family name & kid roster, refresh remote `family_roster.json` when online) and `ContributorStudioScreen` (reusing Phase 2's Fast 2-Tap Upload, Photo Studio, Video Studio, and Kid Recipient Checkboxes, pushing `.ytscard` bundles straight to the shared Family Cloud folder).
  - Wired **"Join as Family Contributor (Free)"** into `OnboardingFlow` (Step 1) and behind the Parent Gate (`FamilyCloudScreen`), wired Family Cloud Sync bar into `ParentStudioTab`, and wired auto-sync + Contributor Mode routing into `YourTinySyllabusApp`.
  - Added unit & widget tests `test/contributor_and_offload_test.dart` (35/35 tests passing, `flutter analyze` clean).

## Phase 3 / Milestone 3 — 2-Tier RevenueCat Paywall & 7-Day Offline Grace Period
- **Date**: 2026-12-06
- **Completed**:
  - Built `lib/services/billing/entitlement_models.dart` (`SubscriptionTier` free/core/familyPro, `BillingPeriod`, `OfferingPackage` defaults, and `EntitlementSnapshot` with 7-day offline grace period logic).
  - Built pluggable `BillingProvider` interface, `RevenueCatBillingProvider` adapter (reads `--dart-define=RC_IOS_API_KEY` and `RC_ANDROID_API_KEY`, zero hardcoded secrets, anonymous IDs only, zero AD_ID/IDFA), and deterministic `MockBillingProvider`.
  - Built `EntitlementService` with atomic `entitlement_cache.json` persistence so offline devices continue honoring active Core/Family Pro tiers throughout the 7-day offline grace window.
  - Built locked Parent Gate `PaywallScreen` (Core vs. Family Pro comparison, Monthly/Annual toggle, Restore Purchases button, "Remote Contributor Mode is always FREE" banner, and 2026 App Store / Google Play auto-renewal disclosure).
  - Replaced Phase 1's Restore Purchases placeholder in `SuggestAndAboutTab` with live Subscription Plans & Restore Purchases, and wired `EntitlementService` through `ParentZoneScreen`, `FamilyCloudScreen`, and `YourTinySyllabusApp`.
  - Added unit & widget tests `test/billing_paywall_test.dart` (38/38 tests passing, `flutter analyze` clean).

## Phase 3 / Milestone 4 — 2026 App Store & Google Play Store Readiness Polish
- **Date**: 2026-12-06
- **Completed**:
  - Added Apple 2026 Privacy Manifest `ios/Runner/PrivacyInfo.xcprivacy` (`NSPrivacyTracking = false`, empty `NSPrivacyCollectedDataTypes`, approved reason codes `C617.1`, `CA92.1`, `E174.1`).
  - Added `ITSAppUsesNonExemptEncryption = false` and parent-friendly Kids-Category permission usage descriptions (`NSCameraUsageDescription`, `NSPhotoLibraryUsageDescription`, `NSMicrophoneUsageDescription`) to `ios/Runner/Info.plist`.
  - Updated `android/app/src/main/AndroidManifest.xml` with `ACCESS_NETWORK_STATE` while preserving explicit `AD_ID` removal (`tools:node="remove"`) and loopback-only `network_security_config.xml`.
  - Added `docs/store-readiness-checklist.md` with Apple Kids Category, Google Play Families Policy, Privacy Nutrition Label / Data Safety answers, and RevenueCat `--dart-define` release build instructions.
  - Added automated compliance audit test suite `test/store_compliance_test.dart` verifying manifest/plist/privacy manifest, zero tracking/OAuth SDKs in `pubspec.yaml`, and strict Traditional Chinese (`zh-TW`) across `lib/` (43/43 tests passing, `flutter analyze` clean).
