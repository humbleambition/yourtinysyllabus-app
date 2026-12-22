# AGENTS.md: yourtinysyllabus-app

Flutter kid app (iOS + Android). Shared rules for Claude Code and Antigravity (Gemini).
Full guard list, and what checks each one: `docs/guards.md`. Read it before changing behavior.

## Layout
- `lib/engine/`: feed order, ages, ladder, series. `lib/models/`: cards, profiles.
- `lib/player/`: card web view, local server, voice, karaoke. `lib/studio/`: parent-made cards.
- `lib/services/`: `library_packs/`, `family_cloud/`, `billing/`. `lib/storage/`: saved state, offline files.
- `lib/ui/`: `gate/` (Parent Gate), `onboarding/`, `parent/`, `shell/`, `studio/`.
- `tool/level_counts.dart`: pack check to run before publishing. `test/`, `docs/`.
- Card content lives in `yourtinysyllabus-v2`. Never edit sibling repos from here.

## Invariants (never weaken; fix the code, not the guard test)
- Fail closed: library cards need `state == "library"`; missing or unknown is refused. Family cards need parent approval. Exceptions: A-APPROVE-1 only.
- `age_set` is whole years 2 to 8 with no gap; older age fields are only a fallback. One series, one age set.
- Every series episode carries the same `series_total`.
- `zh-TW`: Traditional characters, Taiwan Mandarin, Zhuyin on by default. Never Simplified.
- `es`: neutral Latin American Spanish; voice falls back to `es-MX`, never Spain.
- Parent Gate stays in front of every surface listed in A-GATE-1. Never add a way around it.
- Kid feed: no external links, no network calls. Whole app: no ads, analytics, trackers or device IDs.
- Never print or commit secrets, keys or tokens.

## Two agents, one repo
- Claude updates `STATUS.md`. Antigravity updates `STATUS-gemini.md`. Read both first; write only your own.
- Antigravity works in its own git worktree on its own branch, never in the main checkout.
- Check `git status` and the current branch before editing and again before committing.
- Never `git stash` in a worktree: stashes are shared by all worktrees. Commit to your branch instead.
- Stage files by name (no `git add -A`). Commit with a message file (`git commit -F`).
- Merge or push only when Jen asks.

## Verify
- One pass at the end of the run: `flutter analyze`, then `flutter test`. Not after every edit.
- Send test output to a log file with a hard timeout; piped output hides hanging tests.
- Docs-only changes need neither. Report failures as they are.
