# STATUS: yourtinysyllabus-app
Updated: 2026-12-19 18:50 by Claude
State: waiting on Jen
One-line summary: The app can now sell Core and Family Pro through the App Store and Google Play directly, with every money action behind the Parent Gate; it is committed on a side branch (feat/store-billing-parent-gate, not pushed, not yet on main) and has not been tried on a real device. Analyze is clean and 164/164 tests pass.

## Done this session
• Store billing: one wrapper for the App Store and Google Play using Flutter's own purchase plugin, plus a fake store for tests and local runs; the RevenueCat stub is gone
• Buying, restoring and managing a plan now end in a plain message for every case: bought, trial started, waiting for approval, cancelled, failed, store unreachable
• Parent Gate: opening the paywall, buying, restoring and managing a plan all need a gate passed in the last 10 minutes, also in Parent Device Mode
• Paywall shows the store's own price and trial length, will not sell a product the store did not confirm, and opens no link out of the app
• 33 new tests; docs/guards.md has the new rules (A-GATE-2, A-BILL-1 to 3); docs/store-readiness-checklist.md section 4 rewritten

## Next step
• Jen creates the four subscription products in both stores, then a device test of buy, cancel, pending, restore, upgrade and refund (steps in docs/store-readiness-checklist.md, section 4)

## Waiting on Jen
• Say whether to merge feat/store-billing-parent-gate into main and push
• Confirm direct store billing instead of RevenueCat (keeps "Data Not Collected" true; no keys needed)
• Parent Device Mode opens settings, Family Cloud and invites with no gate; only money is gated there now. Gate the whole Parent Zone there too?
• Whether to offer a free trial, and how long
• A plan bought on iPhone does not unlock Android (no accounts). Accept, or plan for it?
• Carried over: store products, TestFlight and Play on-device test, repeat cap numbers, level-to-age bands, first library packs on the VPS, pack exporter question (state "library" inside card ZIPs)

## Blockers
• Real purchases cannot be tested until the store products exist and a device build is made (needs Jen's store accounts and a Mac for iOS)
• The pack exporter does not exist yet in the content repo (see docs/vps-packs-and-family-sync.md)

## Log
• 2026-12-19 Claude: Direct App Store / Google Play billing wrapper, fake store, restore and manage flows, Parent Gate on all money actions; Android debug build OK; 164/164 tests green; on branch feat/store-billing-parent-gate, not pushed
• 2026-12-18 Claude: Pushed to GitHub
• 2026-12-18 Claude: Single-card ZIP imports and the card reader now fail closed on a missing state; guards doc updated; everything committed; 131/131 tests green
• 2026-12-18 Claude: Check-only pass on pack checks, store guards and zh-TW / es-MX rules; analyze clean, 130/130 tests green, no changes
• 2026-12-18 Claude: Age sets with old-field fallback, fixed age order, series as one unit, repeat cap hook (off), new pack checks, guards doc, Latin American Spanish voice; 130/130 tests green
• 2026-12-17 Claude: Hidden/missing prerequisite rules, series_total fill and pack checks, level-to-age audit; 97/97 tests green
• 2026-12-17 Gemini: Store-readiness audit, karaoke sync, 20s/60s idle wake, Parent Gate and dialog lifecycle fixes; 97/97 tests green
• 2026-12-17 Claude: Ladder prerequisites, difficulty levels, level-count readout, cross-session no-repeat test; 66/66 tests green
• 2026-12-06 Gemini: Separated VPS library packs & private Family Cloud Drive pipelines + Caddy 2 `/packs/` endpoint + handoff doc; 55/55 tests green
• 2026-12-06 Gemini: Shipped Phase 3 (Milestones 1–4), flutter analyze clean, 43/43 tests green, pushed to origin/main
