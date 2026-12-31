# Your Tiny Syllabus — VPS Library Packs & Private Family Cloud Sync Spec

**Status:** Live on `striatum` VPS (`https://yourtinysyllabus.app/packs/`) & implemented in `yourtinysyllabus-app`  
**Audience:** Claude Code (`yourtinysyllabus-v2` pack exporter) & App Engineering  

---

## Architecture Overview: Two Cleanly Separated Content Pipelines

Your Tiny Syllabus enforces strict separation between public curated curriculum packs and private family memories:

| Property | Pipeline 1: Public Approved Library Packs | Pipeline 2: Private Family Cloud Sync |
| --- | --- | --- |
| **Content** | Curated interactive HTML5 cards approved by Jen (`state == "library"`) | Family photos, videos, and voice greetings |
| **Transport** | Plain HTTPS `GET` from our VPS (`https://yourtinysyllabus.app/packs/`) | Direct device <-> family's own cloud drive (Google Drive, iCloud Drive, OneDrive, or private WebDAV) |
| **Company Server Involvement** | Read-only static file serving via Caddy 2; **zero cookies, zero tracking, zero access logs** | **Zero server middleman** — never touches our VPS, never reviewed by us |
| **Local Storage Bucket** | **Bucket 1** (`library_bank`, rolling `15 / 30 / 60 / 120 min` LRU cache) | **Bucket 2** (`parent_studio`, isolated storage cap + optional cloud-verified auto-offload) |
| **Network Policy** | Prefetches on **Wi-Fi only** by default (`allowCellularLibraryDownloads = false`); cycles locally off Wi-Fi | Syncs on **Wi-Fi only** by default (`wifiOnly = true`); queued uploads retry when Wi-Fi returns |

---

## Pipeline 1: Public Approved Library Packs (VPS + Caddy 2)

### 1.1 Exact VPS Paths & Deployment Target for Claude Code

On host **`striatum`**:
- **Host directory (write target for exporter):** `/home/jen/striatum/yourtinysyllabus/packs/`
- **Caddy 2 container mount (read-only):** `/srv/yourtinysyllabus/packs/` (bind-mounted `:ro` in `/home/jen/striatum/docker-compose.yml`)
- **Public HTTPS base URL:** `https://yourtinysyllabus.app/packs/`
- **Top-level index URL:** `https://yourtinysyllabus.app/packs/index.json`

#### Caddy 2 Configuration (`/home/jen/striatum/Caddyfile`)

```caddy
yourtinysyllabus.app {
	root * /srv/yourtinysyllabus
	encode zstd gzip

	handle /packs {
		respond 404
	}

	handle /packs/* {
		@packs_hidden path /packs/.* /packs/*/.*
		respond @packs_hidden 404

		@packs_bad_method not method GET HEAD OPTIONS
		respond @packs_bad_method 405

		header {
			-Set-Cookie
			Access-Control-Allow-Origin "*"
			Access-Control-Allow-Methods "GET, HEAD, OPTIONS"
			Access-Control-Allow-Headers "If-None-Match, If-Modified-Since, Range"
			Access-Control-Expose-Headers "ETag, Content-Length, Content-Range, Accept-Ranges"
			X-Content-Type-Options "nosniff"
			Referrer-Policy "no-referrer"
			X-Robots-Tag "noindex, nofollow"
			Permissions-Policy "camera=(), microphone=(), geolocation=()"
		}

		@packs_preflight method OPTIONS
		respond @packs_preflight 204

		@packs_mutable path /packs/index.json /packs/*/manifest.json
		header @packs_mutable Cache-Control "public, max-age=300, must-revalidate"

		@packs_immutable path /packs/*.zip /packs/*/*.zip /packs/*/*.ytscard /packs/*/cards/*
		header @packs_immutable Cache-Control "public, max-age=31536000, immutable"

		file_server
	}

	handle {
		header {
			X-Content-Type-Options "nosniff"
			Referrer-Policy "strict-origin-when-cross-origin"
			X-Frame-Options "SAMEORIGIN"
			Permissions-Policy "camera=(), microphone=(), geolocation=()"
		}
		file_server
	}
}
```

Security & privacy guarantees enforced by Caddy 2:
- Only `GET`, `HEAD`, and `OPTIONS` are permitted (`405 Method Not Allowed` for `POST`/`PUT`/`DELETE`).
- Directory listings are disabled and `/packs` + hidden dotfiles return `404`.
- `-Set-Cookie` strips any cookies; `Referrer-Policy: no-referrer`; zero `log` directive on `yourtinysyllabus.app` so pack downloads leave zero user/IP tracking logs.

---

### 1.2 Directory Layout on VPS

```text
/home/jen/striatum/yourtinysyllabus/packs/
├── index.json
├── tiles/
│   ├── topic-<topic_id>.webp
│   ├── topic-<topic_id>-poster.webp
│   ├── game-<game_type_id>.webp
│   └── game-<game_type_id>-poster.webp
└── <pack_id>/
    ├── manifest.json
    └── cards/
        ├── <card_id>_<checksum8>.zip
        └── ...
```

---

### 1.3 `packs/index.json` Schema (`schema_version: 1`)

```json
{
  "schema_version": 1,
  "generated_at": "2026-12-06T23:30:00Z",
  "base_url": "https://yourtinysyllabus.app/packs",
  "packs": [
    {
      "pack_id": "safety_wildfire_v1",
      "version": 1,
      "title": "Wildfire Car Safety",
      "topic": "safety",
      "languages": ["en", "zh-TW", "es"],
      "min_age": 2,
      "max_age": 8,
      "min_app_version": "1.0.0",
      "manifest_path": "safety_wildfire_v1/manifest.json",
      "card_count": 4,
      "estimated_minutes": 4,
      "total_bytes": 1843200,
      "sha256": "e3b0c44298fc1c149afbf4c8996fb924...",
      "updated_at": "2026-12-06T23:30:00Z"
    }
  ],
  "recalls": [
    {
      "card_id": "wildfire_ep2",
      "reason": "safety",
      "note": "One step in this card was wrong. A corrected card is on its way.",
      "recalled_at": "2026-12-23"
    }
  ]
}
```

| Field | Type | Required | Description |
| --- | --- | --- | --- |
| `schema_version` | integer | Yes | Must be `1`. |
| `generated_at` | ISO-8601 UTC | Yes | Exporter timestamp. |
| `base_url` | string | Yes | Canonical base URL (`https://yourtinysyllabus.app/packs`). |
| `packs` | array | Yes | List of pack summaries. |
| `packs[].pack_id` | string | Yes | Safe slug (`^[A-Za-z0-9_-]+$`). |
| `packs[].version` | integer | Yes | Monotonically increasing pack version. |
| `packs[].topic` | string | Yes | Topic key matching `KidProfile.enabledTopics`. |
| `packs[].languages` | string[] | Yes | Supported BCP-47 tags (`en`, `zh-TW`, `es`). |
| `packs[].min_age` / `max_age` | integer | Yes | Target child age range (years). |
| `packs[].min_app_version` | string | Yes | SemVer floor (`1.0.0`). |
| `packs[].manifest_path` | string | Yes | Relative path (`<pack_id>/manifest.json`, no `..` or leading `/`). |
| `taxonomy` | object | No | Two-axis taxonomy catalog (`schema_version: 1`, `legacy_topic_map`, `topics[]` [10 canonical topics], `game_types[]` [14 game types]) with localized `labels` (`en`, `zh-TW`, `es`), `zy` Zhuyin, `bg_color`, `accent_color`, `allow_empty`, `tile_animated`, `sha256`, `bytes`, `tile_poster`, `poster_sha256`, and `poster_bytes`. |
| `packs[].exclude_from_normal_feed` | boolean | No | Set `true` for `lib_transition_v1` so transition cards stay isolated from the daytime feed while remaining available to the Transition Timer bank. |
| `recalls` | array | No | The recall list; see 1.6b. Leave it out when nothing is recalled. |
| `recalls[].card_id` | string | Yes | The card's id (`^[A-Za-z0-9_-]+$`). |
| `recalls[].reason` | string | Yes | `safety`, `legal` or `coppa`. Nothing else. |
| `recalls[].note` | string | Yes | One or two plain sentences for the parent, at most 240 characters, no links. |
| `recalls[].recalled_at` | date | Yes | The day of the recall. |
| `recalls[].lifted` | boolean | No | `true` takes the recall back; the saved copy plays again. |

---

### 1.4 Per-Pack `manifest.json` Schema (`<pack_id>/manifest.json`)

```json
{
  "schema_version": 1,
  "pack_id": "safety_wildfire_v1",
  "version": 1,
  "min_app_version": "1.0.0",
  "generated_at": "2026-12-06T23:30:00Z",
  "cards": [
    {
      "id": "34-fire-stay-in-car",
      "state": "library",
      "title": "Stay in the Car",
      "localized_titles": {
        "en": "Stay in the Car",
        "zh-TW": "待在車裡",
        "es": "Quédate en el auto"
      },
      "topic": "safety",
      "languages": ["en", "zh-TW", "es"],
      "min_age": 3,
      "max_age": 8,
      "estimated_seconds": 60,
      "min_app_version": "1.0.0",
      "series_id": "wildfire_road_shield",
      "series_index": 1,
      "series_total": 4,
      "bundle_path": "safety_wildfire_v1/cards/34-fire-stay-in-car_a1b2c3d4.zip",
      "size_bytes": 420100,
      "sha256": "9f86d081884c7d659a2feaa0c55ad015...",
      "checksum": "a1b2c3d4"
    }
  ]
}
```

#### Exporter Rules for Claude Code (`yourtinysyllabus-v2`)

1. **Strict Approval Gate (`state == "library"`):**
   - Read `factory/ledger.json` and export **only** cards whose entry has `"state": "library"`.
   - Never export `rnd_draft`, `prod_draft`, `in_review_1`, `in_review_2`, `returned_1`, `replaced`, or `trashed` cards.
   - As defense-in-depth, the Flutter app's `LibraryPackManager` rejects any card descriptor whose `state != "library"`.
2. **Self-Contained Offline Card ZIPs:**
   - In `yourtinysyllabus-v2`, cards reference `../_shared/yts.css`, `../_shared/yts-core.js`, etc.
   - Because each cached card is served from `http://127.0.0.1:<port>/local/library_bank/<card_id>/index.html`, the exporter **must** bundle any referenced `_shared/` files inside the card ZIP (either under `_shared/` inside the card folder with rewritten `./_shared/...` relative paths, or inline) so `index.html` runs 100% offline with zero broken parent-directory (`../`) requests.
   - `OfflineStorageManager.installLibraryBundleZip` enforces Zip Slip traversal checks, checks `min_app_version`, verifies `index.html` exists, and performs an atomic swap into Bucket 1 (`library_bank`).
3. **Immutable Asset Naming & Atomic Publishing Order:**
   - Name card ZIPs with a content hash suffix (`<card_id>_<checksum8>.zip`) so Caddy's `Cache-Control: public, max-age=31536000, immutable` is safe across updates.
   - Publish in strict order:
     1. Upload card `.zip` files into `<pack_id>/cards/` (via temp file + `mv`).
     2. Upload `<pack_id>/manifest.json` (via temp file + `mv`).
     3. Atomically replace `/home/jen/striatum/yourtinysyllabus/packs/index.json` **last** so clients never read a manifest pointer before its card bundles exist.

---

### 1.5 Series Integrity & Resume Rules

1. **Fields:**
   - `series_id` (string): Stable identifier shared by all parts of the series (e.g., `"wildfire_road_shield"`).
   - `series_index` (integer, 1-based): Strict playback position (`1, 2, 3, ..., series_total`).
   - `series_total` (integer): Total number of cards in the series.
2. **Download Queueing (`LibraryPackManager`):**
   - Uncached episodes of a series are ordered strictly ascending by `series_index`, prioritizing indices `> profile.seriesProgress[series_id]` so the next episode the child needs is always prefetched before later episodes.
3. **Feed Playback & Resume (`PresentationEngine` + `KidProfile.seriesProgress`):**
   - Cards belonging to a `series_id` are grouped into one indivisible ordered cluster (`seriesOrder` ascending) and played in one consistent language whenever all episodes support that language.
   - As each episode is viewed/completed, `KidProfile.recordSeriesProgress(seriesId, seriesIndex, seriesTotal: seriesTotal)` persists the child's progress locally.
   - On subsequent queue builds or app relaunches, `PresentationEngine` resumes strictly at `series_index > lastCompleted` (e.g., after finishing parts 1 and 2 of 4, the child resumes at part 3 -> 4). Completing `series_index >= series_total` resets `seriesProgress[series_id]` to `0` so the next cooldown cycle restarts from part 1.
   - **Always send `series_total`** on every episode, with the same value across the series and `1 <= series_index <= series_total`. Without it, progress never resets after the last episode, and the offline bank counts every episode as already played. As a defence the app fills a missing `series_total` with the highest `series_index` of that series in the same manifest, and the pack check in `tool/level_counts.dart` reports any episode without it.

---

### 1.5b Difficulty Level & Ladder Fields (optional, per card)

- `difficulty_level` (integer 1–4, from the content ledger, G-LEVEL-1) and `age_range` (string such as `"3-5"` or `"5+"`). `age_range` is used for the age filter only when `min_age` / `max_age` are missing.
- `ladder`: `{"id": "cow-stand", "level": 3, "needs": ["cow-milk"]}` (content `docs/content/ladders.md`).
  - The app offers a card only once every rung in `needs` is met (`LadderGate`). A rung is met when:
    1. the child has **completed** a card on that rung (stored on-device in `KidProfile.seenLadderRungs`);
    2. the child is older than that rung's `level` (ladders rule 6);
    3. every card on that rung is out of the child's reach by a parent choice: hidden (in every language the child hears), its topic switched off, or only in languages switched off. Hiding one card never strands the rungs above it; another visible card on the same rung keeps the gate;
    4. no downloaded card carries the rung **and** no pack manifest the app last read ships it for this child. A rung that is still shipped holds its dependants back until the bank downloads it; a rung no pack ships (never exported, retired, or filtered out for this child) is treated as met, so the feed and the offline bank can never deadlock on it. Manifests of packs dropped from `index.json` are forgotten on the next sync.
  - **Export rule: prerequisites ship in the same pack or an earlier pack** (earlier = listed before it in `index.json`), and every `needs` rung must be shipped by some pack. Run `dart run tool/level_counts.dart <packs root>` before publishing: it runs these checks (`lib/services/library_packs/pack_checks.dart`) and exits 1 on any problem.
  - The pack manager downloads standalone cards lowest ladder level and difficulty first, and locked cards do not count toward the offline-bank minutes.
- **Ages (`age_set`, optional but preferred; app guards A-AGE-1, A-AGE-2 in [guards.md](guards.md)):**
  - `age_set`: the whole years the card suits, 2 to 8, next to each other, e.g. `[3, 4, 5]` (content `G-AGESET-1`). When present and without a gap it decides the age filter; `age_range` / `min_age` / `max_age` are still read for packs that do not send it, and must agree with it when both are sent. A set with a gap is ignored by the app and reported by the pack check.
  - A card is offered when the set holds the child's age (whole years from the birthday).
  - Cards outside a running series play in a fixed order: `max_age` up from the child's age, `min_age`, span, the age set, the card id; unseen cards first, then the card seen longest ago.
  - Every episode of one series must carry the same `age_set` (content `G-AGESET-2`). If they differ the app plays the series only at the ages all episodes share and the pack check reports it.
  - Optional, for the repeat cap (content `G-GRAD-1`; **off in the app until calibrated**): `graduation_key` (or `format`), `format_version`, `mechanic`, `family`, `age_source`. The caps themselves (`graduation` in the content repo's `factory/library.json`) are not yet delivered to the app; see "Waiting on the content repo" below.
- Count cards by level with `dart run tool/level_counts.dart <packs root | manifest.json | ledger folder> [--age N]`.

#### Waiting on the content repo (`yourtinysyllabus-v2`)

1. **The pack exporter** does not exist yet. It must write the manifest fields above from `factory/library.json` (version 3): `state: "library"` on every card (the library file has no `state`, and Box 1 cards are `approved` in the ledger, which the app refuses), `topic`, `bundle_path`, `sha256`, `estimated_seconds`, and the series fields.
2. **Prerequisites.** The library file gives `ladder_prereqs` as card ids; the app's ladder reads `ladder: {id, level, needs}` by rung id. One of the two has to be mapped (exporter side is simplest: a rung id per card, `needs` from `ladder_prereqs`).
3. **Repeat caps.** Where the app reads the `graduation` block from (suggested: a `graduation` object in `index.json`), and Jen's go-ahead to switch the cap on. The move-on order (harder template in the same family, then the next age set, then a rest of `cooldown_days`) is not built; today a capped template only moves to the back.
4. **Topic.** The library file has `family` (math, nature, read-en ...) but the app filters by `topic` (colors, animals, numbers ...). The exporter needs a mapping, or the app's topic list changes.

---

### 1.6 Offline Bank & Wi-Fi Queueing Rules

- Parent selects Bucket 1 target duration in **Parent Zone -> Controls**: **15 / 30 / 60 / 120 minutes**.
- **On Wi-Fi:**
  - On bootstrap, app resume, and each card viewed/completed (`LibraryPackManager.onCardPlayed`), the app checks unplayed cached seconds in Bucket 1 and fetches the next unplayed approved card(s) from the back of the queue via plain HTTPS `GET` until the target minute buffer is met.
  - Bucket 1 enforces LRU eviction (`lastViewedAt`) within its byte/card cap without ever touching Bucket 2 (`parent_studio`).
- **Off Wi-Fi (Offline or Cellular with Mobile Data Disabled by Default):**
  - `AppSettings.allowCellularLibraryDownloads` defaults to `false`.
  - When not on Wi-Fi (and cellular downloads are off), `LibraryPackManager` makes **zero network calls** and `CardFeedView` smoothly cycles through locally cached Bucket 1 cards (plus Bucket 2 and bundled fallback cards).
- **A card sent back after release** (state no longer `library`, or gone from the pack) is not downloaded again, but phones that already saved it keep playing it: A-REVOKE-1 in [guards.md](guards.md).

### 1.5c Two-Axis Taxonomy, Animated Tiles & Transition Pack (`lib_transition_v1`)

- **Card-level fields:** manifests may include `topics[]`, `game_types[]`, `primary_topic`, and `interactive_gestures[]` alongside the legacy `topic` and `family` fields (retained for backward compatibility in `pack_checks.dart`).
- **Animated WebP + static poster tiles (`/packs/tiles/`):** `TaxonomyTileCache` downloads referenced `tile_poster` and `tile_animated` WebPs over the same Wi-Fi-only HTTPS pack sync, verifies RIFF/WEBP headers (`ANIM` chunk for animated tiles), exact byte count, and SHA-256 digest before atomic local caching, and refuses unsafe paths or mismatched hashes. `TopicPickerView` renders static posters first for instant paint and strictly static posters when reduced motion (`MediaQuery.disableAnimationsOf`) is enabled — zero per-tile WebViews.
- **Empty future-ready slots (`allow_empty: true`):** slots such as `safety`, `dinosaurs`, `early_words`, and `play_instrument` render calmly with a localized "Soon" pill when 0 cards match instead of crashing.
- **Transition Timer pack (`lib_transition_v1`):** packs/cards carrying `exclude_from_normal_feed: true` (or `transition_modes` / `transition_role`, with `transition` / `role` aliases and `estimated_duration_sec`) are excluded from the normal daytime feed and `unplayedCachedSeconds`, while remaining synced into the offline bank for `TransitionTimerEngine`.

### 1.6b Recall List (serious pulls only)

Retiring a card is done by taking away its `library` state (above); saved copies keep playing. The recall list is the separate, rare case: a card that must stop playing on phones for a serious **safety, legal or COPPA** reason.

- Add the card to `recalls` in `index.json` **and** take away its `library` state in the same export. `dart run tool/level_counts.dart <packs root>` refuses a list with an unknown reason, a missing or long note, a link in the note, a missing date, or a recalled card still listed as `library`.
- On each phone, at its next sync: the card leaves the feed, is never downloaded again, and its saved copy is moved to a quarantine folder (not deleted). The parent sees a short note in the Parent Zone and can remove the saved copy there. The child sees nothing.
- **Safety-swapped card ZIPs (e.g. `11-feathers-fur` / `12-animal-homes`):** when a recalled card is later republished with a new ZIP and SHA-256 (with `lifted: true`), the next Wi-Fi sync lifts the recall and performs an in-place SHA-256 replacement into Bucket 1 even when the offline bank minute/card quota is already full. While on recall (or off Wi-Fi with mobile data disabled), no download occurs and no recalled copy can be served.
- Keep the entry in the list. A phone that has applied a recall keeps it even if the entry later disappears or the list breaks; the only way to end a recall is to republish the entry with `"lifted": true`.
- A recall reaches a phone only when it next syncs: on Wi-Fi (or mobile data, if the parent allowed it), with downloads switched on, from this pack source. A phone that stays offline is not reached. There is no separate mobile-data path for the recall check (decided 2026-12-23).
- To recall a whole series, list every episode.
- Rules and tests: A-RECALL-1 in [guards.md](guards.md).

---

### 1.7 Choosing the Pack Source

| Setting (`AppSettings`) | Build default | Meaning |
| --- | --- | --- |
| `libraryPackMode` | `remote` | `bundled` = no downloads; built-in samples plus the offline bank. Parents switch it with **Download New Library Cards** in Parent Zone -> Controls. |
| `libraryPacksBaseUrl` | `--dart-define=YTS_PACKS_URL=...`, else `https://yourtinysyllabus.app/packs` | The pack folder, or the full address of the top-level manifest (`.../index.json`). |
| `libraryPacksCdnBaseUrl` | `--dart-define=YTS_PACKS_CDN_URL=...`, else empty | Optional CDN / object-storage folder that mirrors the pack folder. Used for card ZIPs only; if a ZIP fails there, the app takes it from beside the manifest. |

- The two addresses have no field in the app: whoever controls the manifest decides what counts as `library`, so they are set by the build.
- For production/device builds pointing directly at the live index, pass `--dart-define=YTS_PACKS_URL=https://yourtinysyllabus.app/packs/index.json` (the default `https://yourtinysyllabus.app/packs` also resolves automatically to `https://yourtinysyllabus.app/packs/index.json`).
- Addresses must be public HTTPS, with no user name, query (so no signed URLs), fragment, `%` or `..`. Never put a key in them. Redirects are not followed.
- `base_url` inside `index.json` is information only; the app never follows it.
- Rules and tests: A-SOURCE-1 to 4 in [guards.md](guards.md).

### 1.8 Test Pack for Device Checks (10 cards)

`dart run tool/make_test_pack.dart` makes a small pack of ten plain test cards (made by the tool itself: nothing from the content repo, no links, no network calls). It writes the same pack folder three times, one per stage, under `build/test_pack/` (not committed):

| Folder | What it holds | What to look for on a phone |
| --- | --- | --- |
| `stage-1/test-10/` | All ten cards are `library`. Cards 1 to 3 are one series. | All ten arrive on Wi-Fi and play; the series plays 1, 2, 3 in order. |
| `stage-2/test-10/` | `test_card_08` is dropped from the pack, `test_card_09` is listed but no longer `library`, `test_card_10` is on the recall list. | A phone that saved 8 and 9 keeps playing them; a newly installed phone never gets them (A-REVOKE-1). Card 10 leaves the feed, and the Parent Zone shows the recall note (A-RECALL-1). |
| `stage-3/test-10/` | The recall of `test_card_10` is lifted and the card is `library` again. 8 and 9 stay withdrawn. | Card 10 plays again from its saved copy; a new phone downloads it. |

Each card says on screen what should happen to it. The tool runs the publish checks on every stage and writes nothing if one fails. `test/test_pack_maker_test.dart` plays the three stages through the app's real pack manager.

**Where it goes on the VPS.** Beside the live packs, in its own folder, so the live `index.json` never lists it:

- Host folder: `/home/jen/striatum/yourtinysyllabus/packs/test-10/`
- Public address: `https://yourtinysyllabus.app/packs/test-10/` (index: `.../packs/test-10/index.json`)

Upload one stage at a time, each over the last, from the app repo folder (use your usual SSH name for the VPS in place of `striatum`):

```text
dart run tool/make_test_pack.dart
scp -r build/test_pack/stage-1/test-10 striatum:/home/jen/striatum/yourtinysyllabus/packs/
```

Then the same `scp` line with `stage-2`, and later `stage-3`. Check with `curl -I https://yourtinysyllabus.app/packs/test-10/index.json` (expect `200`). If files are copied by hand instead, copy `index.json` last.

**Pointing a test build at it** (the address is set by the build, 1.7):

```text
flutter run --dart-define=YTS_PACKS_URL=https://yourtinysyllabus.app/packs/test-10
```

Notes:
- The app accepts HTTPS only, so a plain local web server will not do; any public HTTPS folder works. For another address, pass `--base-url` to the tool (it only fills the information-only `base_url` field) and use that address in `YTS_PACKS_URL`.
- All ten cards have topic `colors`, ages 2 to 8, and all three languages, so every child profile gets them unless Colors is switched off. Ten cards are five minutes, under the smallest offline bank, so all ten download.
- Never point a release build at the test folder. Delete `packs/test-10/` from the VPS when the check is done.
- Not yet tried against the VPS (2026-12-23).

---

## Pipeline 2: Private Family Cloud Drive Linking & Invited Member Mode

### 2.1 Zero-Server-Middleman Guarantee

- Family photos, videos, and voice greetings **never** pass through `yourtinysyllabus.app` or any company VPS, and are never reviewed by us.
- All uploads and downloads happen directly between the family's devices and their chosen cloud provider:
  - **Google Drive** (`GoogleDriveFamilyCloudProvider` via `googleapis.com/drive/v3`)
  - **Apple iCloud Drive** (`ICloudDriveFamilyCloudProvider` via local/synced container directory)
  - **Microsoft OneDrive** (`OneDriveFamilyCloudProvider` via `graph.microsoft.com/v1.0/me/drive`)
  - **Private WebDAV** (`WebDavFamilyCloudProvider` for Nextcloud / pCloud / Synology / OwnCloud)

### 2.2 Per-Child Profile Folders & Access Control (Behind Parent Gate)

In **Parent Zone -> Studio -> Family Cloud Sync**:
1. The managing parent chooses their cloud drive provider and signs in / links their account.
2. Under **Per-Child Profile Folders**, the parent creates or links a dedicated folder **per child profile**, named:
   `YourTinySyllabus - [ChildName]`
3. **Invite-Only Collaborator Access Control:**
   - `ChildCloudFolderLink.validateInviteOnlyFolderUrl` enforces HTTPS (or local iCloud container) and blocks unauthenticated public-write query flags (`public_write=1`, `anonymous=true`, `anyone_can_edit=true`, `edit=anyone`, `usp=public_write`).
   - Only relatives explicitly invited as collaborators via their own Google, Apple, or Microsoft account can upload `.ytscard` clips into that child's folder.
4. **One-Tap "Invite Family Contributor":**
   - Copies a share message containing both the child-specific cloud folder link and the app deep link:
     `yourtinysyllabus://invite?folder=<urlEncodedFolderUrl>&provider=<provider>&child=<childName>&childId=<profileId>&folderId=<folderId>&folderName=<folderName>`
   - Includes a Share action for WhatsApp / iMessage / email.

### 2.3 Invited Member Onboarding & Contributor Studio Flow

- First-run onboarding (`OnboardingFlow`) presents two explicit paths:
  - **Parent / Child Setup**
  - **I Was Invited to Share Family Moments**
- Also reachable via deep link (`yourtinysyllabus://invite?folder=...`, registered in both `AndroidManifest.xml` and `Info.plist`) or from the Parent Zone setup switcher.
- Selecting **Invited Member** bypasses the kid feed and opens `JoinContributorScreen` -> `ContributorStudioScreen`:
  1. Pre-fills or accepts the pasted child folder link / deep link.
  2. Authenticates once with the relative's invited cloud account if needed.
  3. Lets the relative capture or pick a photo/video, trim or add voice/stickers (`QuickSaveStudioScreen` / `PhotoStudioScreen` / `VideoStudioScreen`), and upload `.ytscard` bundles straight into `YourTinySyllabus - [ChildName]`.

### 2.4 Child-Device Pull & Playback Cadence Settings (Behind Parent Gate)

- Off Wi-Fi (unless a parent switched **Sync on Wi-Fi Only** off) the app makes no Family Cloud sync call at all and queued uploads wait: A-CLOUD-1 in [guards.md](guards.md).
- On Wi-Fi (bootstrap, app resume, and manual Sync Now), the child device polls each linked per-child cloud folder and pulls new `.ytscard` clips incrementally (by ETag) into Bucket 2 (`parent_studio`), scoped to that child (`recipientProfileIds`).
- Parents configure three playback controls in **Parent Zone -> Studio -> Family Cloud Sync** (`FamilyPlaybackSettings`):
  1. **Delivery timing:**
     - `sameDayInterspersed` *(default)*: Play on the same day received, interspersed among library cards.
     - `newFamilyBatch`: Play all new family cards together as a batch at the front of the feed.
     - `manualParentStudioOnly`: Keep family cards out of the automatic kid feed (play only manually from Parent Studio).
  2. **Repeat behavior:**
     - `keepInRotation` *(default)*: Keep in rotation interspersed with library cards.
     - `playOnceThenArchive`: Play once then mark `approvalStatus = archived` (removed from kid feed, preserved in Parent Studio with one-tap "Put Back in Feed").
  3. **Optional safety toggle:**
     - `autoApproveFamilyUploads` (`true` by default): When `true`, invited family uploads appear immediately; when `false`, new uploads land in `pendingReview` under **Parent Studio -> Needs Parent Review** until a parent approves them.

---

## Compliance Checklist (COPPA & Apple Kids Category)

- Kid-zone screens (`KidViewportShell`, `CardFeedView`, `TopicPickerView`, `GoodnightScreen`, `LocalCardServer`) contain **zero** external `https://` links, **zero** sign-in prompts, **zero** ads, and **zero** analytics/tracking SDKs.
- All cloud linking, invites, paywalls, and playback settings sit behind `ParentGateScreen` on every device that opens in the Kids Zone, or on the explicit adult-only **Invited Member** setup path. A phone a grown-up set to open in the Parent Zone shows those screens, the plans included, with no gate (A-GATE-1, A-GATE-2 in [guards.md](guards.md)). The Kids Zone holds cards and the optional Topic Picker only.
- `AndroidManifest.xml` strips `AD_ID` (`tools:node="remove"`), `PrivacyInfo.xcprivacy` declares `NSPrivacyTracking = false` and empty `NSPrivacyCollectedDataTypes`, and `pubspec.yaml` contains zero OAuth tracking or analytics dependencies.
