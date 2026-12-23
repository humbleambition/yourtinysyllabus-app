# 2026 App Store & Google Play Store Readiness Checklist

This document summarizes the privacy, COPPA, Apple Kids Category, and Google Play Families Policy safeguards built into **Your Tiny Syllabus** (`com.striatumos.yourtinysyllabus`), plus the final release steps that require your paid developer accounts and macOS/Xcode signing.

---

## 1. Non-Negotiable Privacy & Zero-Tracking Compliance (Verified Automatically)

- **Zero Company Servers Holding Child Data**: All child profiles, birthdays, viewing history, and Bucket 1/2 cards stay 100% on-device. Optional Family Cloud Sync uses a **"Bring Your Own Family Cloud"** HTTPS/WebDAV folder owned by the family.
- **Zero Ads, Analytics, or Tracking SDKs**: No Firebase Analytics, AdMob, Facebook SDK, AppsFlyer, Adjust, Amplitude, Mixpanel, or crash telemetry SDKs in `pubspec.yaml`.
- **Zero Unapproved Third-Party OAuth SDKs**: No Google Sign-In or Drive OAuth SDKs that trigger Google Play Families Policy rejections.
- **Strict Parent Gate**: All external links, Family Cloud setup, Family Invite generation, Contributor join (when in-app), 2-Tier Paywall, Restore Purchases, and anonymous topic suggestions sit in the Parent Zone, strictly behind the invisible 3-second top-right long-press + randomized math Parent Gate on every device that opens in the Kids Zone, and whenever the Kids Zone is open. The Kids Zone holds only cards and the optional Topic Picker: no plans, no prices, no locked "get more" teasers. On a phone a grown-up set to open in the Parent Zone, the Parent Zone shows with no gate, and nothing inside it asks the gate again, purchases included (`docs/guards.md`, A-GATE-1 and A-GATE-2).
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
- **App Review Notes** (ready-to-paste text: [store-review-notes.md](store-review-notes.md)):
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

## 4. StoreKit / Play Billing Release Setup (Waiting on Store Products and a Device Test)

The app talks to the App Store and Google Play directly through Flutter's own `in_app_purchase` plugin (StoreKit 2 on iOS, Play Billing on Android). There is no billing server, no third-party billing SDK and no API key to manage, so the "Data Not Collected" answers above stay true. Guards: `docs/guards.md` (A-GATE-2, A-BILL-1 to A-BILL-3).

1. Create four auto-renewable subscription products with exactly these ids in **App Store Connect** and **Google Play Console**:
   - `yts_core_monthly` / `yts_core_annual` → Core
   - `yts_family_pro_monthly` / `yts_family_pro_annual` → Family Pro
2. App Store Connect: put all four in **one subscription group**, Family Pro ranked above Core, so moving between plans replaces the old one. Xcode: add the **In-App Purchase** capability to the Runner target.
3. Google Play Console: one base plan per product. The app replaces the old plan itself when a family moves between plans. A free trial, if wanted, is an offer on the base plan (Play) or an introductory offer (App Store); the paywall shows the trial length when the store reports it (Play today; on iOS the plan shows as a free trial once it has started).
4. Prices on the paywall come from the store. The prices written in the app are only a fallback label and are never sold: if the store does not confirm a product, its button is switched off.
5. Test on real devices before release (cannot be done on Windows): buy, cancel the sheet, Ask to Buy / slow payment (pending), restore on a second device, move Core → Family Pro, refund, and seven days offline. Use a sandbox Apple ID and a Play licence tester.
6. A plan bought on iPhone does not unlock an Android device (and the other way round): each store only knows its own purchases, and the app has no accounts.
7. `ios/Runner/PrivacyInfo.xcprivacy` is registered in `ios/Runner.xcodeproj/project.pbxproj` (`Runner` **Copy Bundle Resources** phase) — verify in Xcode before archiving.

---

## 5. Open Blockers Before Submission (reviewed 2026-12-23 from the code; no device was used)

**In this repo**
1. **Android release signing**: `android/app/build.gradle.kts` still signs release builds with the debug key. Google Play refuses that; it needs an upload key kept outside the repo.
2. **App icon**: the Android launcher icon is still the Flutter logo, and the iOS icon set has not changed since the project was created. Both stores need the real icon.
3. **Privacy policy**: the app shows a summary only. Both stores ask for a public web address of the full policy; none is recorded in this repo.

**In the store accounts (Jen)**
4. App records, the four subscription products (section 4), the Data Safety and privacy label answers, age ratings and target audience, screenshots and review notes.
5. Xcode on a Mac: signing team, the In-App Purchase capability, the check that the privacy file is in the build, and an archive.

**On real devices (none of this has been done)**
6. Library packs and Family Cloud on Wi-Fi, mobile data and airplane mode, with both parent switches. Automated tests use a stand-in for the phone's answer. Steps: section 6.
7. The purchase tests in section 4, step 5.

**Decisions (Jen)**
8. Decided 2026-12-23: Parent Device Mode is replaced by a start zone per device (Kids Zone or Parent Zone) with one Kids Zone switch; Scope narrowed the same day: the Parent Gate stands only between the Kids Zone and the Parent Zone; inside the Parent Zone, Studio, Family Cloud, uploads, sharing and backups open with no gate, on every device. Purchases, Restore and the start-zone switch open with no second gate too (see 12). Built; not yet tried on a device.
9. Decided 2026-12-23: yes, a separate recall list for serious safety, legal or COPPA pulls; recalled cards are hidden and set aside with a parent note, not deleted (A-RECALL-1). Built; the pack exporter in the content repo still has to write the list.
10. Decided 2026-12-23: the recall check stays on Wi-Fi only (mobile data only where the parent already allowed library downloads on it). No separate mobile-data path.
11. Decided 2026-12-23: sharing a card out and the backup dialog open freely inside the Parent Zone (see 8).
12. Decided 2026-12-23: purchases, Restore and managing a subscription live in the Parent Zone with no extra gate once a grown-up is in it. The gate is the way in from the Kids Zone; a phone a grown-up set to open in the Parent Zone starts there with no gate. Money still cannot be reached from the Kids Zone (A-GATE-2). Built; not yet tried on a device. Risk to watch at review: both stores expect purchases in a kids app to sit behind a parental gate. Here they sit in a parent area behind the gate on every device a child uses; on a Parent Zone phone the only barrier left is the store's own purchase confirmation. The review notes say this plainly.
13. Done 2026-12-23: review notes written ([store-review-notes.md](store-review-notes.md)): any device can switch zones (there is no parent-only kind of phone; the start zone only sets where the app opens), the Parent Gate guards Kids Zone to Parent Zone, and in the Kids Zone a child can only play: nothing to buy, no Restore, no account or outside actions. Reworded that way the same day.

---

## 6. Real-Device Check (not done yet)

Needs a build pointed at the 10-card test pack on a public HTTPS folder, set with `--dart-define=YTS_PACKS_URL=...`. The pack is made by `dart run tool/make_test_pack.dart` in three stages; how to upload it and which card does what: pack doc, 1.8. It is not on the VPS yet. Use a phone with a SIM so mobile data can be tested. Run once on a device set to Kids Zone and once on one set to Parent Zone.

1. **Wi-Fi** (stage 1 uploaded): open the app, wait a minute. The ten test cards arrive and play. Family Cloud sync runs.
2. **Mobile data** (Wi-Fi off): on a newly installed phone, or after stage 3 is uploaded, reopen the app. Nothing new arrives and Family Cloud does not sync. Turn on the mobile-data switch for library cards in Controls: the cards arrive. Turn "Sync on Wi-Fi Only" off: Family Cloud syncs. Turn both back.
3. **Airplane mode**: reopen the app. Saved cards play, nothing hangs, no error shows on the kid side.
4. **Normal withdrawal** (Wi-Fi, stage 2 uploaded): cards 8 and 9 are not downloaded again, and their saved copies keep playing. A newly installed phone gets seven cards.
5. **Recall** (Wi-Fi, stage 2): after the next sync card 10 is gone from the feed, the Parent Zone shows the note, Controls lists it. On mobile data with the switch off the recall does not arrive until Wi-Fi is back. Upload stage 3: card 10 plays again. (To try "Remove saved copy", do it at stage 2; the card then comes back by download at stage 3.)
6. **Gate**: on the Kids Zone device, the 3-second hold and the sum are the only way into the Parent Zone; inside, Family Cloud, sharing a card, the backup, the plans screen and Restore all open with no second gate, also after leaving the app and coming back. The Kids Zone shows cards and the Topic Picker only, with nothing to buy. On the Parent Zone device, the app opens in the Parent Zone with no gate and the same screens open freely; tap "Kids Zone", close and reopen the app: it is still the Kids Zone, and only the hold and the sum lead back.
