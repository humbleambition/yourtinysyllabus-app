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
