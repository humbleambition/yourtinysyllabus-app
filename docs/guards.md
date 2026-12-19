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

## Kids and store

| Guard | Rule | Checked by |
|---|---|---|
| A-KIDS-1 | No ads, analytics or tracking SDKs; no device or ad IDs; the Android ad ID permission is removed; iOS declares no tracking and no collected data. | `test/store_compliance_test.dart` (pubspec, manifest, privacy file, device-ID scan) |
| A-KIDS-2 | The kid feed, the feed engine and the card runtime hold no external links, make no network calls and open nothing outside the app; the card web view only loads the app's own local server. | `test/store_compliance_test.dart`, `test/feed_karaoke_idle_and_guardrails_test.dart` (web view) |
| A-GATE-1 | Parent Gate (3-second hold, then a two-digit sum) stands in front of settings, the offline bank controls, About and Credits, Family Cloud, the paywall, and an invite link that arrives once a child profile exists. | `test/store_compliance_test.dart` (gate order), `test/feed_karaoke_idle_and_guardrails_test.dart`, `test/gate_and_timer_test.dart` |
| A-LANG-1 | `zh-TW` is Traditional characters, Taiwan Mandarin, with Zhuyin on by default. `es` is neutral Latin American Spanish: the device voice is Latin American, never Spain, and no Spain-only words appear; Spanish words light up by syllable. | `test/store_compliance_test.dart` (language tests), `test/feed_karaoke_idle_and_guardrails_test.dart` (karaoke) |
| A-APPROVE-1 | Only cards Jen approved reach a child: `state == "library"` for library cards, parent approval for family cards. Anything unknown is refused, and so is a missing state: every imported pack card and every single-card ZIP must carry `state == "library"` (a card ZIP from a pack may leave its own state out only because the pack manifest already says `library`; a ZIP that names any other state is still refused). The one exception is the core sample cards built into the app (`LearningCard.bundledSamples`), which may omit `state`; tests check at build time that each is marked as a bundled sample and ships its own `index.html`. | `test/feed_karaoke_idle_and_guardrails_test.dart` (fail-closed group) |
