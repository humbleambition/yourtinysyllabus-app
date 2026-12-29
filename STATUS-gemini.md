# STATUS: yourtinysyllabus-app (Gemini / Antigravity)
Updated: 2026-12-29 11:46 by Gemini
State: waiting on Jen
One-line summary: Applied all 9 iPhone Duo walkthrough fixes and v2 alignment on main, verified 0 analyze issues, 282/282 tests passing, and 0 secret matches, and committed locally on main (not pushed).

## Done this session
• Updated Support email to jen@striatumos.consulting, renamed onboarding start-zone choice to Kids Zone / Parent Zone with inclusive "your grown-up" wording (and aligned store review notes).
• Replaced the raw JSON backup modal with Save / Restore Profiles & Settings (up to 2 dated on-device snapshots, keeping device start zone per A-GATE-1).
• Hardened remote timer payload with type marker and collision guards, added two-device child-folder polling and Google Drive empty-folder guard.
• Added interior drag scroll-locking for interactive cards, hid the card top-right language switcher on served library HTML, raised multi-language repeat gap to 20 cards, restored the Parent Gate circular hold ring with easy mental-math sums, and themed Parent Zone/Gate/Onboarding with the Tactile Storybook Editorial palette.
• Aligned transition_modes, transition_role, exclude_from_normal_feed, graduation_policy, ladder_map, and family-to-topic parity with v2 pack exports; excluded lib_transition_v1 from normal feed and unplayed buffer math.

## Next step
• Pull main on macOS after pushing (when Jen asks) and re-run the iPhone Duo two-device walkthrough to verify touch dragging, hold ring, warm palette, and remote timer sync.

## Waiting on Jen
• Confirm whether to push main to origin.
• Run iPhone Duo walkthrough on macOS build.

## Blockers
• none

## Log
• 2026-12-29 Gemini: Applied iPhone Duo walkthrough fixes and v2 pack/transition alignment on main; 0 analyze issues, 282/282 tests passing, 0 secret matches; committed locally (not pushed).
• 2026-12-28 Gemini: Merged feat/transition-timer-and-agy-readiness (f8b967a) into main (3e3c6df); 0 analyze issues, 268/268 tests passing, 0 secret matches; pushed main to origin.
• 2026-12-28 Gemini: Built clock-time Transition Timer, unified Parent Zone landing + Controls override, Family Cloud remote timer trigger + warning banner, and agy-readiness docs on feat/transition-timer-and-agy-readiness; 0 analyze issues, 268/268 tests passing, secret scan clean; not merged or pushed.
• 2026-12-28 Gemini: Added the agy-only workflow cheat sheet on docs/agy-solo-workflow (docs only, kept Claude files as 1-week fallback); not merged or pushed.
• 2026-12-27 Gemini: Merged feat/demo-20-library-cards (06d5557) into main (4aaa3a0); 20 approved cards (0 problems), 0 analyze issues, 257/257 tests passing, secret scan clean; pushed main to origin.
• 2026-12-27 Gemini: Swapped bundled demo set to 20 curated approved v2 library card ZIPs on feat/demo-20-library-cards; fail-closed ZIP serving + A-APPROVE-1 doc + tests updated; 0 analyze issues, 257/257 tests passing, secret scan clean; not merged or pushed.
• 2026-12-27 Gemini: Merged feat/parent-zone-studio-oauth (b4c3e9e) into main (f192488); 0 analyze issues, 253/253 tests passing, secret scan clean; pushed main to origin.
• 2026-12-27 Gemini: Finished Parent Zone IA, 1% sliders, Google Drive OAuth/email sharing, Share Sheet intake, and Studio wipe/audio fixes (0 analyze issues, 253 tests passing).
• 2026-12-22 Claude: Created this file as part of the two-agent setup
