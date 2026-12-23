# STATUS: yourtinysyllabus-app
Updated: 2026-12-23 13:05 by Claude
State: waiting on Jen
One-line summary: Each device now opens in the Kids Zone or the Parent Zone, with one Kids Zone switch, and there is a recall list for serious pulls. Committed on main, not pushed; not tried on a real device. Analyze is clean and 215/215 tests pass.

## Done this session
• Parent Device Mode is gone: each device has a start zone (Kids Zone or Parent Zone), chosen at set-up and changed only behind the Parent Gate
• The Parent Zone has one "Kids Zone" switch that asks which child; on a parent phone the way back is always the 3-second hold and the Parent Gate, also after the app is closed and reopened
• On a parent phone the gate still guards money, Family Cloud (invites and account), backups, sharing a card out, and invite links
• Recall list for safety, legal or COPPA pulls: the card is hidden and set aside (not deleted), never downloaded again, and the parent gets a short note; normal withdrawals still keep playing
• Guards doc (A-GATE-1, A-RECALL-1), pack doc (1.3, 1.6b) and store checklist (section 5) updated; 21 new tests

## Next step
• Try both start zones, the Kids Zone switch and a test recall on a phone, together with the Family Cloud and pack checks still waiting

## Waiting on Jen
• Say whether to push main
• A recall waits for the next sync on Wi-Fi: allow the small recall check on mobile data too?
• Sharing a card out and the backup dialog now ask the gate on a parent phone: keep, or open freely?
• The content repo's exporter must write the recall list (format in the pack doc, 1.6b)
• Store needs: real app icon, public privacy policy address, Android upload key, store products, then the purchase device test
• Billing choices: direct store billing instead of RevenueCat; free trial and length; an iPhone plan does not unlock Android
• Carried over: repeat cap numbers, level-to-age bands, TestFlight and Play device test, state "library" inside card ZIPs

## Blockers
• Android release builds still use the debug key and the Flutter logo icon; Google Play will not take them
• Real purchases need the store products and a device build (Jen's store accounts, a Mac for iOS)
• The pack exporter does not exist yet in the content repo

## Log
• 2026-12-23 Claude: Start zone per device with one Kids Zone switch (replaces Parent Device Mode), recall list with quarantine and parent note; committed on main, not pushed; 215/215 tests pass
• 2026-12-23 Claude: Family Cloud Wi-Fi rule, withdrawn cards keep playing, safer family card files, gate tests; pushed to main; 194/194 tests pass
• 2026-12-22 Claude: Pack source switch, remote pack checks, real Wi-Fi check; on main, not pushed; Analyze is clean and 183/183 tests pass.
• 2026-12-19 Claude: Direct App Store / Google Play billing wrapper, fake store, restore and manage flows, Parent Gate on all money actions; Android debug build OK; 164/164 tests green; on branch feat/store-billing-parent-gate, not pushed
• 2026-12-22 Claude: Two-agent setup (AGENTS.md, CLAUDE.md, GEMINI.md, STATUS-gemini.md) on branch docs/dual-agent-routing; docs only
• 2026-12-18 Claude: Pushed to GitHub
• 2026-12-18 Claude: Single-card ZIP imports and the card reader now fail closed on a missing state; guards doc updated; everything committed; 131/131 tests green
• 2026-12-18 Claude: Check-only pass on pack checks, store guards and zh-TW / es-MX rules; analyze clean, 130/130 tests green, no changes
• 2026-12-18 Claude: Age sets with old-field fallback, fixed age order, series as one unit, repeat cap hook (off), new pack checks, guards doc, Latin American Spanish voice; 130/130 tests green
• 2026-12-17 Claude: Hidden/missing prerequisite rules, series_total fill and pack checks, level-to-age audit; 97/97 tests green
