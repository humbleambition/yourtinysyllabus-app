# STATUS: yourtinysyllabus-app
Updated: 2026-12-23 14:55 by Claude
State: waiting on Jen
One-line summary: The Parent Gate now stands only at the way from the Kids Zone to the Parent Zone, purchases included; a 10-card test pack maker and store review notes are in. On main, not pushed; not tried on a device or the VPS. Analyze is clean and 229/229 tests pass.

## Done this session
• Inside the Parent Zone nothing asks the gate again: plans, Restore and the start-zone switch too, also after leaving the app and coming back. The Kids Zone still cannot reach the store
• A phone set to open in the Parent Zone starts there with no gate; a Kids Zone device always starts gated
• New test pack maker: ten plain cards in three stages (all ten; one dropped, one unapproved, one recalled; recall lifted). Upload path and steps: docs/vps-packs-and-family-sync.md, section 1.8
• New docs/store-review-notes.md (text to paste for reviewers); guards A-GATE-1 and A-GATE-2, store checklist and device steps updated
• Small fix found on the way: after a wrong answer the gate could show the same sum again (about 1 in 90); it now always shows a different one

## Next step
• Jen says whether to push main; then upload stage 1 of the test pack to the VPS and run the device check (docs/store-readiness-checklist.md, section 6)

## Waiting on Jen
• Say whether to push main (ahead of origin; nothing was pushed or force-pushed)
• Confirm one effect of the new rule: on a child's device, a Parent Zone left open stays open, plans included, after the app was in the background. Keep, or close the Parent Zone when the app leaves the screen?
• Store risk to accept: on an "Only grown-ups" phone purchases have no gate of the app's own, only the store's confirmation. The review notes explain it; a reviewer may still object
• Upload the test pack to the VPS (it is not there yet) and run the device check
• The content repo's exporter must write the recall list (format in the pack doc, 1.6b)
• Store needs: real app icon, public privacy policy address, Android upload key, store products, purchase device test
• Carried over: billing choices, repeat cap numbers, level-to-age bands, state "library" inside card ZIPs

## Blockers
• Android release builds still use the debug key and the Flutter logo icon; Google Play will not take them
• Real purchases need the store products and a device build (Jen's store accounts, a Mac for iOS)
• The real pack exporter does not exist yet in the content repo (the test pack covers device checks only)

## Log
• 2026-12-23 Claude: Gate only at Kids Zone to Parent Zone, purchases included; 10-card test pack maker with withdraw and recall stages; store review notes; on main, not pushed; 229/229 tests pass
• 2026-12-23 Claude: Parent Gate narrowed to Kids Zone to Parent Zone only (purchases keep it); recall stays Wi-Fi only; device check steps written; committed on main, not pushed; 217/217 tests pass
• 2026-12-23 Claude: Start zone per device with one Kids Zone switch (replaces Parent Device Mode), recall list with quarantine and parent note; committed on main, not pushed; 215/215 tests pass
• 2026-12-23 Claude: Family Cloud Wi-Fi rule, withdrawn cards keep playing, safer family card files, gate tests; pushed to main; 194/194 tests pass
• 2026-12-22 Claude: Pack source switch, remote pack checks, real Wi-Fi check; on main, not pushed; 183/183 tests pass
• 2026-12-22 Claude: Two-agent setup (AGENTS.md, CLAUDE.md, GEMINI.md, STATUS-gemini.md) on branch docs/dual-agent-routing; docs only
• 2026-12-19 Claude: Direct App Store / Google Play billing wrapper, fake store, Parent Gate on all money actions; 164/164 tests green
