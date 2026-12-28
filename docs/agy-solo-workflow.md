# Your Tiny Syllabus — `agy`-Only Workflow Cheat Sheet

Quick 1-page reference for running Your Tiny Syllabus solo in Antigravity (`agy`). `CLAUDE.md`, `.claude/`, and Zed configs stay untouched as a 1-week fallback.

## 1. Repo, Folder, Branch & Status Map

| Repo | Folder & Branch | Smoke / Verify | Status File | Merge / Deploy |
| --- | --- | --- | --- | --- |
| `yourtinysyllabus-v2` (HTML5 cards & Review App) | Worktree `C:\StriatumOS\yourtinysyllabus-v2-ag` (`work/antigravity`) | `node tools/smoke.mjs --port 5401` | `STATUS-gemini.md` | Merge into `C:\StriatumOS\yourtinysyllabus-v2` (`master`) via `.\tools\sync-ag.ps1` once `master` is clean (auto-rebuilds `factory/ledger.json`) |
| `yourtinysyllabus-app` (Flutter iOS/Android) | Worktree `C:\StriatumOS\yourtinysyllabus-app-gemini` (feature/docs branch off `main`) | `flutter analyze`, then `flutter test` to a log file (skip for docs-only) | `STATUS-gemini.md` | Merge/push to `main` only when Jen asks |
| `yourtinysyllabus-web` (marketing site) | `C:\StriatumOS\yourtinysyllabus-web` (`master`, no worktree yet) | `python scripts/verify_site.py` | `STATUS.md` | `.\deploy\deploy.ps1` |

- **Never touch:** `C:\StriatumOS\yourtinysyllabus-private` and `C:\StriatumOS\yourtinysyllabus` (v1 read-only).
- **Git hygiene:** Never use `git stash` in any worktree (stashes are shared across worktrees). Stage files by name (no `git add -A`), commit with `git commit -F <msgfile>`, never force-push, and never print or commit secrets/tokens.
- **Secret check before committing in `-v2`:** `node tools/check-staged-keys.mjs` (prints key names only, never values).

## 2. Review App Sync, Deploy & Library Pack Publish

Run these from `C:\StriatumOS\yourtinysyllabus-v2` on a clean `master`. Credentials (`YTS_REVIEW_URL`, `YTS_REVIEW_SSH`, `YTS_SYNC_TOKEN`) are read by name from this shell, `.env.review-sync` (git-ignored), or Windows user env — never print or commit them.

- **Pull hosted reviews (Server → PC):**
  1. `node tool/sync-remote-reviews.mjs --status`
  2. `node tool/sync-remote-reviews.mjs --pull --dry-run`
  3. `node tool/sync-remote-reviews.mjs --pull`
  4. Review diff, run `node tool/routing.mjs audit` and `node tools/check-staged-keys.mjs`, commit, then `node tool/sync-remote-reviews.mjs --ack`.
- **Push committed cards/content/factory (PC → Server):**
  1. `node tool/push-to-review-server.mjs --check`
  2. `node tool/push-to-review-server.mjs` (refuses while unpulled server reviews exist).
- **Deploy Review App code updates:**
  1. `node tools/export-review-app-seed.mjs` and `node tools/export-review-app-seed.mjs --check`
  2. Commit & push `C:\StriatumOS\yourtinysyllabus-review-app` (`main`).
  3. On `striatum`: `git -C /home/jen/striatum/review-app pull` and `docker compose -f /home/jen/striatum/review-app/docker-compose.yml --env-file /home/jen/striatum/review-data/.env.vps up -d --build yts-review`.
- **Publish approved Library packs (`https://yourtinysyllabus.app/packs/`):**
  1. `node tools/export-packs.mjs --dry-run`
  2. `node tools/export-packs.mjs --publish` (atomic 3-phase upload; `index.json` swaps last).

## 3. MCPs, Rules & Skills Reachable in `agy`

- **MCP check:** `agy mcp list` — expects `chrome-devtools` (browser DevTools/debugging) and `cool-colab-mcp` (Colab notebooks/GPU runtime).
- **Global status rule:** `C:\Users\Lenovo\.gemini\GEMINI.md` (single `STATUS-gemini.md` rule, no duplicates).
- **v2 rules & skills:** Root `AGENTS.md` (pointed to by `GEMINI.md`), topic rules under `.agents/rules/` + `docs/rules/`, and all workflow/QC/animation skills mirrored under `.agents/skills/` (`card-maker`, `rnd`, `producer`, `librarian`, `card-checker`, `pre-review-qc`, `jen-critic`, `card-builder`, `card-qc`, `anatomy-explainer`, `webapp-testing`, plus the 4 vertical animation skills).

## 4. Edge Tasks Needing Manual Terminal / Host Steps

- **macOS / Xcode iOS signing & release:** Apple Signing Team, In-App Purchase capability, `PrivacyInfo.xcprivacy` bundle check, Archive/upload to App Store Connect, StoreKit 2 sandbox device tests.
- **Android release signing & Play Console:** External upload keystore, release signing in `android/app/build.gradle.kts`, Play Billing license-tester runs, Google Play Families / Data Safety forms.
- **VPS SSH / Docker / Caddy (`striatum`):** `node tool/make-auth-hash.mjs`, editing `/home/jen/striatum/review-data/.env.vps`, Caddyfile edits/reloads, Docker rebuilds, and static site deploy (`.\deploy\deploy.ps1`).
- **Secrets & paid API caps:** Rotating keys in `.env.review-sync` or Windows user env. ElevenLabs pauses at 129,500 of 130,000 Creator credits per 19th-to-19th billing window (`G-BILLING-1`); never buy credits.

## 5. Before Retiring `CLAUDE.md` / `.claude/` (After 1-Week Fallback)

1. Leave `CLAUDE.md`, `.claude/`, and Zed configs intact for 1 week.
2. **Required plumbing updates before deleting `.claude/` / `CLAUDE.md`:**
   - `tool/factory.mjs` (`LESSONS_MD`, line 43) currently writes `lessons.md` to `.claude/skills/card-maker/lessons.md` → repoint to `.agents/skills/card-maker/lessons.md`.
   - `tools/smoke.mjs` (lines 7897–7906) currently reads `.claude/skills/{card-maker,jen-critic,rnd,producer}/SKILL.md` and `CLAUDE.md` → repoint to `.agents/skills/` and `AGENTS.md` / `GEMINI.md`.
3. Optionally add `AGENTS.md` + `GEMINI.md` to `yourtinysyllabus-web` once its current WIP changes on `master` are committed.
4. **`yourtinysyllabus-app` audit (2026-12-28):** `.claude/settings.local.json` contains only `{"disableClaudeAiConnectors": true}` (zero secrets, hooks, or custom scripts). Zero app code or scripts reference `.claude/` or `CLAUDE.md` (only documentation/status notes and `docs/vps-packs-and-family-sync.md` audience headers). Both `CLAUDE.md` and `.claude/` stay untouched as the 1-week archive.
5. **Non-blocking CocoaPods note:** `ios/Podfile` is absent on Windows; CocoaPods runs only during macOS Xcode builds (`COCOAPODS_PARALLEL_CODE_SIGN=true` in generated Flutter ephemeral/xcconfig files is normal and non-blocking on Windows). Verify `PrivacyInfo.xcprivacy` in Xcode **Copy Bundle Resources** before archiving.
