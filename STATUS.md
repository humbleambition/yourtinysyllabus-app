# STATUS: yourtinysyllabus-app
Updated: 2026-12-22 14:39 by Claude
State: waiting on Jen
One-line summary: The app can now take library cards from the VPS, from another web address with an optional CDN, or from nowhere (built-in and saved cards only), and refuses anything not marked library. Committed on main, not pushed; not tried on a real device. Analyze is clean and 183/183 tests pass.

## Done this session
• Pack source: switch between built-in/saved cards and online packs (new parent switch in Controls); web addresses are checked and set by the build (docs/vps-packs-and-family-sync.md, 1.7)
• Broken, missing or wrong pack files install nothing and leave the saved cards alone; bad ages or series numbers are refused too (docs/guards.md, A-SOURCE-1 to 4)
• Fixed: the app never really checked for Wi-Fi and would have used mobile data for library cards; it now asks the phone (new plugin: connectivity_plus)
• Cleaned up the merge leftovers in this file

## Next step
• Put a first small test pack on the VPS and try it on a phone: Wi-Fi, mobile data, airplane mode, and the new switch

## Waiting on Jen
• Say whether to push main
• Family Cloud sync has the same missing Wi-Fi check: fix it the same way?
• A card already saved on a phone keeps playing if it later loses "library" in the pack: remove it at the next sync?
• Subscription products in both stores, then the purchase device test (docs/store-readiness-checklist.md, section 4)
• Billing choices: direct store billing instead of RevenueCat; free trial and length; an iPhone plan does not unlock Android; gate the whole Parent Zone in Parent Device Mode?
• Carried over: repeat cap numbers, level-to-age bands, TestFlight and Play device test, state "library" inside card ZIPs

## Blockers
• Real purchases cannot be tested until the store products and a device build exist (Jen's store accounts, a Mac for iOS)
• The pack exporter does not exist yet in the content repo

## Log
• 2026-12-22 Claude: Pack source switch, remote pack checks, real Wi-Fi check; on main, not pushed; Analyze is clean and 183/183 tests pass.
• 2026-12-19 Claude: Direct App Store / Google Play billing wrapper, fake store, restore and manage flows, Parent Gate on all money actions; Android debug build OK; 164/164 tests green; on branch feat/store-billing-parent-gate, not pushed
• 2026-12-22 Claude: Two-agent setup (AGENTS.md, CLAUDE.md, GEMINI.md, STATUS-gemini.md) on branch docs/dual-agent-routing; docs only
• 2026-12-18 Claude: Pushed to GitHub
• 2026-12-18 Claude: Single-card ZIP imports and the card reader now fail closed on a missing state; guards doc updated; everything committed; 131/131 tests green
• 2026-12-18 Claude: Check-only pass on pack checks, store guards and zh-TW / es-MX rules; analyze clean, 130/130 tests green, no changes
• 2026-12-18 Claude: Age sets with old-field fallback, fixed age order, series as one unit, repeat cap hook (off), new pack checks, guards doc, Latin American Spanish voice; 130/130 tests green
• 2026-12-17 Claude: Hidden/missing prerequisite rules, series_total fill and pack checks, level-to-age audit; 97/97 tests green
• 2026-12-17 Gemini: Store-readiness audit, karaoke sync, 20s/60s idle wake, Parent Gate and dialog lifecycle fixes; 97/97 tests green
• 2026-12-17 Claude: Ladder prerequisites, difficulty levels, level-count readout, cross-session no-repeat test; 66/66 tests green
