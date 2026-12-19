# 2026 App Store & Google Play Store Readiness Checklist

This document summarizes the privacy, COPPA, Apple Kids Category, and Google Play Families Policy safeguards built into **Your Tiny Syllabus** (`com.striatumos.yourtinysyllabus`), plus the final release steps that require your paid developer accounts and macOS/Xcode signing.

---

## 1. Non-Negotiable Privacy & Zero-Tracking Compliance (Verified Automatically)

- **Zero Company Servers Holding Child Data**: All child profiles, birthdays, viewing history, and Bucket 1/2 cards stay 100% on-device. Optional Family Cloud Sync uses a **"Bring Your Own Family Cloud"** HTTPS/WebDAV folder owned by the family.
- **Zero Ads, Analytics, or Tracking SDKs**: No Firebase Analytics, AdMob, Facebook SDK, AppsFlyer, Adjust, Amplitude, Mixpanel, or crash telemetry SDKs in `pubspec.yaml`.
- **Zero Unapproved Third-Party OAuth SDKs**: No Google Sign-In or Drive OAuth SDKs that trigger Google Play Families Policy rejections.
- **Strict Parent Gate**: All external links, Family Cloud setup, Family Invite generation, Contributor join (when in-app), 2-Tier Paywall, Restore Purchases, and anonymous topic suggestions sit strictly behind the invisible 3-second top-right long-press + randomized math Parent Gate.
- **Taiwan Mandarin (`zh-TW`)**: All Chinese UI copy and cards use Traditional Chinese characters (`繁體中文`) with optional Zhuyin (`注音符號`).

---

## 2. Apple App Store (Kids Category / 2026 Guidelines)

- **`ios/Runner/PrivacyInfo.xcprivacy`** included:
  - `NSPrivacyTracking`: `false`
  - `NSPrivacyTrackingDomains`: empty
  - `NSPrivacyCollectedDataTypes`: empty
  - `NSPrivacyAccessedAPITypes`: FileTimestamp (`C617.1`), UserDefaults (`CA92.1`), DiskSpace (`E174.1`)
- **`ios/Runner/Info.plist`** configured:
  - `ITSAppUsesNonExemptEncryption`: `false` (standard HTTPS/TLS only)
  - `NSCameraUsageDescription`, `NSPhotoLibraryUsageDescription`, `NSMicrophoneUsageDescription` clearly explain that permissions are used strictly inside the locked Parent Studio.
  - `NSAppTransportSecurity` allows `NSAllowsLocalNetworking` (`127.0.0.1` loopback card server only).
  - Portrait-only on iPhone; all 4 orientations on iPad (with 9:16 pillarboxing in landscape).
- **App Store Connect Privacy Nutrition Label**: Select **"Data Not Collected"**.
- **App Review Notes**:
  - Mention how to open the locked Parent Zone: *"Press and hold the top-right corner of the Kid Feed for 3 seconds, then solve the two-digit math challenge."*
  - Mention that Remote Contributor Mode is 100% free and uses no accounts or logins.

---

## 3. Google Play Store (Families Policy / Teacher Approved)

- **`android/app/src/main/AndroidManifest.xml`**:
  - Explicitly strips `com.google.android.gms.permission.AD_ID` via `tools:node="remove"`.
  - Uses `network_security_config.xml` blocking global cleartext traffic and permitting only `127.0.0.1`/`localhost`.
- **Google Play Data Safety Form**:
  - Does your app collect or share any of the required user data types? **No**.
  - Target Audience: **Ages 5 & Under / 6–8** (Designed for Families).
  - Contains ads: **No**.

---

## 4. RevenueCat & StoreKit / Play Billing Release Setup (Waiting on Live Keys)

1. Create four auto-renewable subscription products in **App Store Connect** and **Google Play Console**:
   - `yts_core_monthly` / `yts_core_annual` → RevenueCat entitlement: `core`
   - `yts_family_pro_monthly` / `yts_family_pro_annual` → RevenueCat entitlement: `family_pro`
2. In RevenueCat, disable IDFA/AD_ID collection and use anonymous App User IDs only.
3. Build release binaries with `--dart-define` (never commit keys to Git):
   ```bash
   flutter build ipa --release --dart-define=RC_IOS_API_KEY=<YOUR_IOS_KEY>
   flutter build appbundle --release --dart-define=RC_ANDROID_API_KEY=<YOUR_ANDROID_KEY>
   ```
4. `ios/Runner/PrivacyInfo.xcprivacy` is registered in `ios/Runner.xcodeproj/project.pbxproj` (`Runner` **Copy Bundle Resources** phase) — verify in Xcode before archiving.
