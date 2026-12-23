# STATUS: yourtinysyllabus-app
Updated: 2026-12-23 11:26 by Claude
State: waiting on Jen
One-line summary: Family Cloud now stays off mobile data unless a parent allows it, and saved library cards keep playing if they later lose "library". Committed on main, not pushed; not tried on a real device. Analyze is clean and 194/194 tests pass.

## Done this session
• Family Cloud asks the phone for Wi-Fi before any sync, the kids' name list included; off Wi-Fi, uploads wait in a queue
• Relatives on mobile data now choose: wait for Wi-Fi, or tap "Send with mobile data" (Retry used mobile data without asking)
• A family card file with an unsafe id is refused, so it can never overwrite a library card
• New tests: Wi-Fi rule, withdrawn library cards, and the Parent Gate in front of Studio, Family Cloud and invite links
• Store checklist has a new list of open blockers (docs/store-readiness-checklist.md, section 5)

## Next step
• Try Family Cloud and a small test pack on a phone: Wi-Fi, mobile data, airplane mode

## Waiting on Jen
• Say whether to push main
• Parent Device Mode opens Studio and Family Cloud with no Parent Gate: keep it, or gate the whole Parent Zone?
• A saved card pulled for a serious reason cannot be recalled from phones: add a recall list?
• Store needs: real app icon, public privacy policy address, Android upload key, store products, then the purchase device test
• Billing choices: direct store billing instead of RevenueCat; free trial and length; an iPhone plan does not unlock Android
• Carried over: repeat cap numbers, level-to-age bands, TestFlight and Play device test, state "library" inside card ZIPs

## Blockers
• Android release builds still use the debug key and the Flutter logo icon; Google Play will not take them
• Real purchases need the store products and a device build (Jen's store accounts, a Mac for iOS)
• The pack exporter does not exist yet in the content repo

## Log
• 2026-12-23 Claude: Family Cloud Wi-Fi rule, withdrawn cards keep playing, safer family card files, gate tests; on main, not pushed; 194/194 tests pass
• 2026-12-22 Claude: Pack source switch, remote pack checks, real Wi-Fi check; on main, not pushed; Analyze is clean and 183/183 tests pass.
• 2026-12-19 Claude: Direct App Store / Google Play billing wrapper, fake store, restore and manage flows, Parent Gate on all money actions; Android debug build OK; 164/164 tests green; on branch feat/store-billing-parent-gate, not pushed
• 2026-12-22 Claude: Two-agent setup (AGENTS.md, CLAUDE.md, GEMINI.md, STATUS-gemini.md) on branch docs/dual-agent-routing; docs only
• 2026-12-18 Claude: Pushed to GitHub
• 2026-12-18 Claude: Single-card ZIP imports and the card reader now fail closed on a missing state; guards doc updated; everything committed; 131/131 tests green
• 2026-12-18 Claude: Check-only pass on pack checks, store guards and zh-TW / es-MX rules; analyze clean, 130/130 tests green, no changes
• 2026-12-18 Claude: Age sets with old-field fallback, fixed age order, series as one unit, repeat cap hook (off), new pack checks, guards doc, Latin American Spanish voice; 130/130 tests green
• 2026-12-17 Claude: Hidden/missing prerequisite rules, series_total fill and pack checks, level-to-age audit; 97/97 tests green
• 2026-12-17 Gemini: Store-readiness audit, karaoke sync, 20s/60s idle wake, Parent Gate and dialog lifecycle fixes; 97/97 tests green
