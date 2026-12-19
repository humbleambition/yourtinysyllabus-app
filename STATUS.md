# STATUS: yourtinysyllabus-app
Updated: 2026-12-18 23:15 by Claude
State: waiting on Jen
One-line summary: Single-card imports now refuse any card not marked "library", including cards with no state; all work so far is committed and pushed to GitHub. Analyze is clean and 131/131 tests pass.

## Done this session
• A single card imported as a ZIP must now say "library" itself; a missing state or a missing manifest is refused
• Cards from a pack may leave the state out of their ZIP only because the pack list already says "library"; a ZIP naming any other state is still refused
• The card reader now treats a card with no state as a draft; only the sample cards built into the app may skip it, and a test checks them
• docs/guards.md now spells out that one exception
• Committed all the uncommitted work in one commit and pushed it to GitHub

## Next step
• Build the pack exporter in the content repo so the first library packs can reach the VPS

## Waiting on Jen
• When the pack exporter is built: whether card ZIPs should also carry state "library" inside them (the app does not need it yet)
• Carried over: repeat cap numbers, level-to-age bands, live RevenueCat keys, TestFlight on-device test, first library packs on the VPS

## Blockers
• The pack exporter does not exist yet in the content repo (see docs/vps-packs-and-family-sync.md, "Waiting on the content repo")

## Log
• 2026-12-18 Claude: Pushed to GitHub
• 2026-12-18 Claude: Single-card ZIP imports and the card reader now fail closed on a missing state; guards doc updated; everything committed; 131/131 tests green
• 2026-12-18 Claude: Check-only pass on pack checks, store guards and zh-TW / es-MX rules; analyze clean, 130/130 tests green, no changes
• 2026-12-18 Claude: Age sets with old-field fallback, fixed age order, series as one unit, repeat cap hook (off), new pack checks, guards doc, Latin American Spanish voice; 130/130 tests green
• 2026-12-17 Claude: Hidden/missing prerequisite rules, series_total fill and pack checks, level-to-age audit; 97/97 tests green
• 2026-12-17 Gemini: Store-readiness audit, karaoke sync, 20s/60s idle wake, Parent Gate and dialog lifecycle fixes; 97/97 tests green
• 2026-12-17 Claude: Ladder prerequisites, difficulty levels, level-count readout, cross-session no-repeat test; 66/66 tests green
• 2026-12-06 Gemini: Separated VPS library packs & private Family Cloud Drive pipelines + Caddy 2 `/packs/` endpoint + handoff doc; 55/55 tests green
• 2026-12-06 Gemini: Shipped Phase 3 (Milestones 1–4), flutter analyze clean, 43/43 tests green, pushed to origin/main
• 2026-12-06 Gemini: Phase 3 Milestone 3 committed & pushed (2-Tier RevenueCat Paywall, 7-day offline grace, Restore Purchases; 38/38 tests)
• 2026-12-06 Gemini: Phase 3 Milestone 2 committed & pushed (Contributor Mode & Bucket 2 Auto-Offload; 35/35 tests)
