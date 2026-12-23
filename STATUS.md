# STATUS: yourtinysyllabus-app
Updated: 2026-12-23 15:13 by Claude
State: waiting on Jen
One-line summary: Main is pushed and matches origin. The store review notes now say plainly: any device can switch zones, the Parent Gate guards Kids Zone to Parent Zone, and in the Kids Zone a child can only play. Not tried on a device or the VPS. Analyze is clean and 229/229 tests pass.

## Done this session
• Pushed main to origin with a normal push (no force); the three gate and pack commits are now on origin
• Reworded docs/store-review-notes.md: one app with two zones on every device, no parent-only kind of phone; the gate stands only on the way from the Kids Zone to the Parent Zone; kids cannot buy, restore or do anything but play
• The notes also say the Parent Zone stays open while the app is in the background (kept as decided, for picking media in Studio)
• One line in the store checklist updated to match; no app code changed

## Next step
• Upload stage 1 of the test pack to the VPS and run the device check (docs/store-readiness-checklist.md, section 6)

## Waiting on Jen
• Decide about the set-up choice still labelled "Only grown-ups": with it the app opens in the Parent Zone with no gate. The notes now call it a start setting, not a kind of phone. Keep it (maybe rename the label), or remove it so every device opens in the Kids Zone? Removing or renaming is an app change, not done here
• Upload the test pack to the VPS (it is not there yet) and run the device check
• The content repo's exporter must write the recall list (format in the pack doc, 1.6b)
• Store needs: real app icon, public privacy policy address, Android upload key, store products, purchase device test
• Carried over: billing choices, repeat cap numbers, level-to-age bands, state "library" inside card ZIPs

## Blockers
• Android release builds still use the debug key and the Flutter logo icon; Google Play will not take them
• Real purchases need the store products and a device build (Jen's store accounts, a Mac for iOS)
• The real pack exporter does not exist yet in the content repo (the test pack covers device checks only)

## Log
• 2026-12-23 Claude: Pushed main to origin (normal push, the three gate commits included); store review notes reworded: any device can switch zones, the gate guards Kids Zone to Parent Zone, kids can only play; docs only; 229/229 tests pass
• 2026-12-23 Claude: Gate only at Kids Zone to Parent Zone, purchases included; 10-card test pack maker with withdraw and recall stages; store review notes; on main, not pushed; 229/229 tests pass
• 2026-12-23 Claude: Parent Gate narrowed to Kids Zone to Parent Zone only (purchases keep it); recall stays Wi-Fi only; device check steps written; committed on main, not pushed; 217/217 tests pass
• 2026-12-23 Claude: Start zone per device with one Kids Zone switch (replaces Parent Device Mode), recall list with quarantine and parent note; committed on main, not pushed; 215/215 tests pass
• 2026-12-23 Claude: Family Cloud Wi-Fi rule, withdrawn cards keep playing, safer family card files, gate tests; pushed to main; 194/194 tests pass
• 2026-12-22 Claude: Pack source switch, remote pack checks, real Wi-Fi check; on main, not pushed; 183/183 tests pass
• 2026-12-22 Claude: Two-agent setup (AGENTS.md, CLAUDE.md, GEMINI.md, STATUS-gemini.md) on branch docs/dual-agent-routing; docs only
• 2026-12-19 Claude: Direct App Store / Google Play billing wrapper, fake store, Parent Gate on all money actions; 164/164 tests green
