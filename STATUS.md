# STATUS: yourtinysyllabus-app
Updated: 2026-12-23 13:50 by Claude
State: waiting on Jen
One-line summary: The Parent Gate now stands only between the Kids Zone and the Parent Zone; purchases still ask it. Recall list is in and stays Wi-Fi only. Committed on main, not pushed; not tried on a real device. Analyze is clean and 217/217 tests pass.

## Done this session
• Inside the Parent Zone, Family Cloud, sharing a card and backups open with no second gate, on every device
• An invite link meets the gate only while the Kids Zone is showing; a parent phone opens it at once
• Kept on purpose: purchases ask the gate on every device, and setting a child's device to open in the Parent Zone asks it
• Recall list unchanged from the earlier commit: hidden and set aside, parent note, Wi-Fi rule; decision recorded
• Guards doc (A-GATE-1, A-GATE-2), pack doc and store checklist updated; full device steps are in the store checklist, section 6

## Next step
• Real-device check, once on a Kids Zone device and once on a Parent Zone phone (full steps: docs/store-readiness-checklist.md, section 6):
• Wi-Fi: test cards arrive and play, Family Cloud syncs. Mobile data: nothing new arrives until the parent switch is on
• Airplane mode: saved cards keep playing, nothing hangs
• Small test pack: take one card out (it keeps playing), put another on the recall list (it goes, and the parent note shows)
• Gate: the hold and the sum are the only way out of the Kids Zone, also after closing and reopening the app

## Waiting on Jen
• Say whether to push main
• Purchases still ask the gate on a parent phone (both stores expect it): keep, or drop too?
• A small test pack on a public HTTPS folder does not exist yet: who builds and hosts it?
• The content repo's exporter must write the recall list (format in the pack doc, 1.6b)
• Store needs: real app icon, public privacy policy address, Android upload key, store products, purchase device test
• Carried over: billing choices, repeat cap numbers, level-to-age bands, state "library" inside card ZIPs

## Blockers
• Android release builds still use the debug key and the Flutter logo icon; Google Play will not take them
• Real purchases need the store products and a device build (Jen's store accounts, a Mac for iOS)
• The pack exporter does not exist yet in the content repo, so there is no test pack either

## Log
• 2026-12-23 Claude: Parent Gate narrowed to Kids Zone to Parent Zone only (purchases keep it); recall stays Wi-Fi only; device check steps written; committed on main, not pushed; 217/217 tests pass
• 2026-12-23 Claude: Start zone per device with one Kids Zone switch (replaces Parent Device Mode), recall list with quarantine and parent note; committed on main, not pushed; 215/215 tests pass
• 2026-12-23 Claude: Family Cloud Wi-Fi rule, withdrawn cards keep playing, safer family card files, gate tests; pushed to main; 194/194 tests pass
• 2026-12-22 Claude: Pack source switch, remote pack checks, real Wi-Fi check; on main, not pushed; 183/183 tests pass
• 2026-12-22 Claude: Two-agent setup (AGENTS.md, CLAUDE.md, GEMINI.md, STATUS-gemini.md) on branch docs/dual-agent-routing; docs only
• 2026-12-19 Claude: Direct App Store / Google Play billing wrapper, fake store, Parent Gate on all money actions; 164/164 tests green
