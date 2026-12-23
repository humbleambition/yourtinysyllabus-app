# App guards: the rules the kid app keeps, and what checks each one

These are the app's own guards. The content rules they follow live in the content repo (`yourtinysyllabus-v2/docs/guards.md`, ids starting `G-`); this file never changes that repo. Pack format: [vps-packs-and-family-sync.md](vps-packs-and-family-sync.md). Store checks: [store-readiness-checklist.md](store-readiness-checklist.md).

Run everything: `flutter analyze`, `flutter test`, and before a pack is published `dart run tool/level_counts.dart <packs root>` (exit code 1 on any problem).

## Ages and order

| Guard | Rule | Code | Checked by |
|---|---|---|---|
| A-AGE-1 | A library card is offered only when its ages hold the child's age (whole years from the birthday; the birthday itself counts). The ages come from `age_set` when it is a list of whole years with no gap; otherwise from `min_age` / `max_age`, then `age_range`, then 2 to 8. A set with a gap is never trusted. Follows content `G-AGESET-1`, `G-LEVEL-1`. | `LearningCard.parseAges`, `suitsAge`; `PresentationEngine.buildQueue` | `test/age_tuple_and_series_test.dart` (parsing, birthday) |
| A-AGE-2 | Library cards that are not in a running series play in one fixed order: `max_age` up from the child's age, then `min_age`, span, the age set, the card id. Unseen cards come first, then the one seen longest ago, so the whole library is walked before a card returns. A thin bucket moves straight to the next `max_age` bucket. Same data, same feed. | `AgeTupleOrder`, `KidProfile.librarySeenOrder`, `LibraryOrder.ageTuple` | same file (order, thin bucket, across sessions) |
| A-SERIES-1 | A series is one unit: episodes stay together and in order, resume where the child stopped, and start over after the last part (`series_total`, or the highest episode when none is given). One series, one age set (content `G-AGESET-2`, `G-SERIES-1`): if episodes disagree, the series plays only at ages they all share, never split, and the fault is reported. | `SeriesUnits`, `PresentationEngine.seriesAgeMismatches`, `checkAgeSets` | same file (series group); `test/library_packs_and_series_test.dart` |
| A-GRAD-1 | The repeat cap (content `G-GRAD-1`) is a hook that is **off by default** until calibrated. When on, a template the child has finished `cap` times at their age moves to the back; it is still played when nothing else is ready. Counts are per child, per template version, per age, on the device only. A series counts once, on its last part. | `GraduationPolicy`, `KidProfile.exposureCounts` | same file (repeat cap group) |
| A-FAMILY-1 | Parent Studio and Family cards skip every library rule: no age filter, no ladder, no age order, no series age check, no repeat count or cap. | `PresentationEngine.buildQueue`, `GraduationPolicy.templateOf`, `SeriesUnits`, `LadderGate.isUnlocked` | same file (Parent Studio group); `test/phase2_feed_integration_test.dart` |
| A-LADDER-1 | A card with `ladder.needs` waits for its prerequisites, without ever locking the feed (hidden, missing or not-yet-downloaded rungs). | `LadderGate` | `test/ladder_and_level_test.dart`, `test/ladder_guardrails_test.dart` |

## Pack export checks (`lib/services/library_packs/pack_checks.dart`, run by `tool/level_counts.dart`)

| Check | Problem reported |
|---|---|
| Series total | an episode without `series_total`, episodes that disagree on it, an index outside 1 to total |
| Prerequisites | a `needs` rung that ships only in a later pack, or in no pack |
| Age set shape | `age_set` is not whole years, goes outside 2 to 8, or has a gap |
| Legacy agreement | `age_range` or `min_age` / `max_age` do not match the `age_set` |
| Missing ages | a card with no `age_set`, `age_range` or `min_age` / `max_age` (the app would offer it to every age) |
| One series, one age set | an episode whose ages differ from the first episode of its series |

The tool also prints counts by difficulty, by age set, by single age and by ladder level, and accepts a pack root, a manifest, a ledger folder or the content repo's `factory/library.json`.

## Pack source and downloads

Code: `library_pack_source.dart` (where cards come from), `library_pack_manager.dart` (sync), `library_pack_client.dart` (HTTPS), `pack_checks.dart` (`packCardFault`, `refusedPackCards`), all in `lib/services/library_packs/`; card ZIPs in `lib/storage/offline_storage_manager.dart`. How to set a source: [vps-packs-and-family-sync.md](vps-packs-and-family-sync.md) 1.7.

| Guard | Rule | Checked by |
|---|---|---|
| A-SOURCE-1 | The source is either bundled/local (no network call at all) or a remote manifest with an optional CDN for the ZIPs. Addresses are HTTPS, with no sign-in details, query, fragment or path tricks; one bad address switches downloads off, never to a guess. Packs name files by plain relative path only, so a manifest cannot send the app to another host, and redirects are not followed. | `test/remote_pack_source_test.dart` (source resolution, redirects) |
| A-SOURCE-2 | The offline bank is the fallback. Source switched off, address refused, no Wi-Fi, server down or manifest broken: nothing is installed, nothing already banked is removed, the feed keeps playing. ETags and manifests belong to one source and are never reused for another; a broken answer never replaces the last good one. | same file (remote packs) |
| A-SOURCE-3 | Library downloads use Wi-Fi only until a parent allows mobile data. The phone is asked (`DeviceWifiChecker`); no answer counts as "not on Wi-Fi". | same file (device Wi-Fi check) |
| A-SOURCE-4 | Refused at the door: an index or manifest that is missing, not JSON, another `schema_version`, without its list, or for another pack; a card with an `age_set` that has a gap, is not whole years or leaves 2 to 8, even when its older age fields are good (stricter than the reader in A-AGE-1); a series episode with no valid index or outside `series_total`. One bad episode, or totals that disagree, refuses the whole series in that manifest. A `series_total` no episode sent is still filled in. A ZIP's own top-level `manifest.json` gets the same card checks, and a single-card ZIP must state its `series_total`. | same file (refusals, single-card ZIP) |
| A-REVOKE-1 | A card that loses `library` later (state changed or gone, dropped from the pack, or the whole pack withdrawn) is never downloaded again, on any phone. A copy already in the offline bank is not deleted: it stays in the feed and keeps playing until normal space clean-up (oldest viewed first) removes it. There is no remote recall of a saved card. | same file (a card that loses "library" later) |

## Family Cloud

Code: `lib/services/family_cloud/family_cloud_sync_service.dart`, `_syncFamilyCloud` in `lib/app.dart`, `lib/studio/ytscard_bundler.dart`.

| Guard | Rule | Checked by |
|---|---|---|
| A-CLOUD-1 | Family Cloud sync uses Wi-Fi only until a parent switches "Sync on Wi-Fi Only" off. The phone is asked (`DeviceWifiChecker`, same as A-SOURCE-3); no answer counts as "not on Wi-Fi". Off Wi-Fi nothing is sent or fetched, the kids list included; uploads wait in a queue that survives a restart. In Contributor Studio, Retry also waits for Wi-Fi; mobile data is used only by tapping "Send with mobile data". Not covered: the small one-time set-up calls a grown-up taps (Test Connection, create a child folder, join with an invite). | `test/family_cloud_wifi_and_intake_test.dart` |
| A-CLOUD-2 | A `.ytscard` bundle is refused when it has a path that leaves its folder, or a card id with anything but letters, digits, `_` and `-` (the id names a folder), so a family bundle can never overwrite a library card. | same file (id is a path); `test/parent_studio_bundle_test.dart`, `test/family_cloud_sync_test.dart` (Zip Slip) |

## Kids and store

Billing code: `lib/services/billing/` (`StoreBillingAdapter` is the one seam to a store; `platform_store_adapters.dart` holds the App Store and Google Play adapters; `FakeStoreBillingAdapter` is the fake used by tests and local runs; `StoreBillingProvider` turns store answers into Core / Family Pro; `EntitlementService` holds the gate check, the cache and the grace period).

| Guard | Rule | Checked by |
|---|---|---|
| A-KIDS-1 | No ads, analytics or tracking SDKs; no device or ad IDs; the Android ad ID permission is removed; iOS declares no tracking and no collected data. | `test/store_compliance_test.dart` (pubspec, manifest, privacy file, device-ID scan) |
| A-KIDS-2 | The kid feed, the feed engine and the card runtime hold no external links, make no network calls and open nothing outside the app; the card web view only loads the app's own local server. | `test/store_compliance_test.dart`, `test/feed_karaoke_idle_and_guardrails_test.dart` (web view) |
| A-GATE-1 | Parent Gate (3-second hold, then a two-digit sum) stands in front of settings, the offline bank controls, About and Credits, Family Cloud, the paywall, and an invite link that arrives once a child profile exists. Parent Device Mode opens the Parent Zone, Studio and Family Cloud with no gate; only money actions ask there (A-GATE-2). | `test/store_compliance_test.dart` (gate order), `test/family_cloud_wifi_and_intake_test.dart` (the whole app: hold, gate, Studio, Family Cloud, invite link), `test/feed_karaoke_idle_and_guardrails_test.dart`, `test/gate_and_timer_test.dart` |
| A-GATE-2 | Money needs fresh proof of a grown-up. Opening the paywall, buying, restoring and managing a subscription each ask for a cleared Parent Gate session (`ParentGateSession`, `ParentGateGuard`); with none, the gate is shown first, and a failed or dismissed gate reaches no store. Clearance is given in one place only (the gate was passed), lasts 10 minutes, and is taken back when the Parent Zone closes or the app goes to the background. This also holds in Parent Device Mode, where the Parent Zone itself opens with no gate. The check is made three times: before the paywall opens, on each button, and inside `EntitlementService` before the store is called. | `test/billing_store_and_gate_test.dart` (gate groups, real gate screen, Parent Device Mode), `test/store_compliance_test.dart` (billing test) |
| A-BILL-1 | The only store SDK is Flutter's own `in_app_purchase` (StoreKit 2 and Google Play Billing). No third-party billing or paywall SDK. A purchase carries no account, profile or device id. Billing code and the paywall open no link: "manage subscription" is Apple's own in-app sheet on iOS and written steps on Android. | `test/store_compliance_test.dart` (billing test) |
| A-BILL-2 | Billing fails closed. A plan unlocks only when the store reports a finished purchase of a known product whose period has not ended. Pending (Ask to Buy, slow payment), cancelled, failed, unknown-product and store-unreachable requests unlock nothing, and each ends in a plain message, never a raw error. A product the store did not confirm is shown but cannot be bought, so nothing is sold at a guessed price. Where there is no store (desktop, web) a release build sells nothing; a debug build uses the in-memory fake store. | `test/billing_store_and_gate_test.dart` (store billing group, paywall tests) |
| A-BILL-3 | A plan the store last confirmed keeps working for 7 days without a new confirmation (offline grace), then stops. A refund or a plan the store removes before its period ends is dropped at the next check. Google Play gives no end date, so each confirmation is trusted for one day and the grace period counts from there. | `test/billing_store_and_gate_test.dart`, `test/billing_paywall_test.dart` |
| A-LANG-1 | `zh-TW` is Traditional characters, Taiwan Mandarin, with Zhuyin on by default. `es` is neutral Latin American Spanish: the device voice is Latin American, never Spain, and no Spain-only words appear; Spanish words light up by syllable. | `test/store_compliance_test.dart` (language tests), `test/feed_karaoke_idle_and_guardrails_test.dart` (karaoke) |
| A-APPROVE-1 | Only cards Jen approved reach a child: `state == "library"` for library cards, parent approval for family cards. Anything unknown is refused, and so is a missing state: every imported pack card and every single-card ZIP must carry `state == "library"` (a card ZIP from a pack may leave its own state out only because the pack manifest already says `library`; a ZIP that names any other state is still refused). The one exception is the core sample cards built into the app (`LearningCard.bundledSamples`), which may omit `state`; tests check at build time that each is marked as a bundled sample and ships its own `index.html`. | `test/feed_karaoke_idle_and_guardrails_test.dart` (fail-closed group), `test/remote_pack_source_test.dart` (remote manifests and ZIPs) |
