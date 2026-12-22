# STATUS: yourtinysyllabus-app
Updated: 2026-12-22 14:15 by Claude
State: waiting on Jen
One-line summary: Shared rules for Claude and Antigravity are committed on the branch docs/dual-agent-routing (from main, not pushed). The store billing work is finished but still waits on its own branch, feat/store-billing-parent-gate; its full status is in that branch's STATUS.md.

## Done this session
• Added AGENTS.md (shared rules) with one-line CLAUDE.md and GEMINI.md pointing to it
• Added STATUS-gemini.md so each tool has its own status file
• Turned off Claude's online connectors for this project, on this computer only
• No app code or tests changed, so the tests were not run

## Next step
• Merge docs/dual-agent-routing into main, then bring main into the billing branch

## Waiting on Jen
• Say whether to merge and push docs/dual-agent-routing
• Say whether to merge and push feat/store-billing-parent-gate (its other open questions are in that branch's STATUS.md)
• Carried over: repeat cap numbers, level-to-age bands, TestFlight on-device test, first library packs on the VPS, whether card ZIPs should also carry state "library"

## Blockers
• The pack exporter does not exist yet in the content repo (see docs/vps-packs-and-family-sync.md, "Waiting on the content repo")

## Log
• 2026-12-22 Claude: Two-agent setup (AGENTS.md, CLAUDE.md, GEMINI.md, STATUS-gemini.md) on branch docs/dual-agent-routing; docs only
• 2026-12-18 Claude: Pushed to GitHub
• 2026-12-18 Claude: Single-card ZIP imports and the card reader now fail closed on a missing state; guards doc updated; everything committed; 131/131 tests green
• 2026-12-18 Claude: Check-only pass on pack checks, store guards and zh-TW / es-MX rules; analyze clean, 130/130 tests green, no changes
• 2026-12-18 Claude: Age sets with old-field fallback, fixed age order, series as one unit, repeat cap hook (off), new pack checks, guards doc, Latin American Spanish voice; 130/130 tests green
• 2026-12-17 Claude: Hidden/missing prerequisite rules, series_total fill and pack checks, level-to-age audit; 97/97 tests green
• 2026-12-17 Gemini: Store-readiness audit, karaoke sync, 20s/60s idle wake, Parent Gate and dialog lifecycle fixes; 97/97 tests green
• 2026-12-17 Claude: Ladder prerequisites, difficulty levels, level-count readout, cross-session no-repeat test; 66/66 tests green
• 2026-12-06 Gemini: Separated VPS library packs & private Family Cloud Drive pipelines + Caddy 2 `/packs/` endpoint + handoff doc; 55/55 tests green
• 2026-12-06 Gemini: Shipped Phase 3 (Milestones 1–4), flutter analyze clean, 43/43 tests green, pushed to origin/main
