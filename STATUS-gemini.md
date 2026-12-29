# STATUS: yourtinysyllabus-app (Gemini / Antigravity)
Updated: 2026-12-29 16:09 by Gemini
State: waiting on Jen
One-line summary: Refined Parent Zone, unified Transition Timer card with multi-child targeting, cleaned Kid Profiles/History/Controls, added per-child topic tickers and bulk toggle; 0 analyze issues, 296/296 tests passing, 0 secret matches, committed on main (not pushed).

## Done this session
• Unified Transition Timer heading/subcopy, collapsed Scheduled Timers by default (preserving bedtime Quiet until morning + Parent Gate unlock), merged Family Cloud note into the One-Off Hand-Back Timer card, and added optional activity chips plus a single unified trigger button.
• Added pure helpers (`child_name_formatter.dart`, `profile_targeting.dart`), multi-child concurrent one-off timer targeting with stale-ID pruning and sooner-clock-time resolution, and reusable checkboxes shown only for 2+ profiles.
• Removed `(Band ...)` / `Level ...` from Kid Profiles rows, profile editor, and onboarding birthday preview; kept inclusive `"your grown-up"` tone.
• Made History flat for 1 child and collapsible per child for 2+, personalized Hidden Cards empty state, and swept `"this child"` out of `lib/ui`.
• Removed duplicate Transition Timer row from Controls, collapsed Topics/Feed/Offline Storage by default, added Select All / Deselect All and per-child topic tickers + Language Rotation child chips for 2+ profiles; added 14 new tests (296/296 green).

## Next step
• Confirm whether to push `main` to origin, then pull on macOS and run the iPhone Duo walkthrough covering multi-child timers, History, and Controls.

## Waiting on Jen
• Confirm whether to push `main` to origin.
• Run iPhone Duo walkthrough on macOS build.

## Blockers
• none

## Log
• 2026-12-29 Gemini: Refined Parent Zone Transition Timer, multi-child targeting, Kid Profiles, History, and Controls (deduped, collapsible, bulk toggle, per-child topic tickers) on main; 0 analyze issues, 296/296 tests passing, 0 secret matches; committed locally (not pushed).
• 2026-12-29 Gemini: Applied iPhone Duo walkthrough fixes and v2 pack/transition alignment on main; 0 analyze issues, 282/282 tests passing, 0 secret matches; committed locally (not pushed).
• 2026-12-28 Gemini: Merged feat/transition-timer-and-agy-readiness (f8b967a) into main (3e3c6df); 0 analyze issues, 268/268 tests passing, 0 secret matches; pushed main to origin.
• 2026-12-28 Gemini: Built clock-time Transition Timer, unified Parent Zone landing + Controls override, Family Cloud remote timer trigger + warning banner, and agy-readiness docs on feat/transition-timer-and-agy-readiness; 0 analyze issues, 268/268 tests passing, secret scan clean; not merged or pushed.
• 2026-12-28 Gemini: Added the agy-only workflow cheat sheet on docs/agy-solo-workflow (docs only, kept Claude files as 1-week fallback); not merged or pushed.
• 2026-12-27 Gemini: Merged feat/demo-20-library-cards (06d5557) into main (4aaa3a0); 20 approved cards (0 problems), 0 analyze issues, 257/257 tests passing, secret scan clean; pushed main to origin.
• 2026-12-27 Gemini: Swapped bundled demo set to 20 curated approved v2 library card ZIPs on feat/demo-20-library-cards; fail-closed ZIP serving + A-APPROVE-1 doc + tests updated; 0 analyze issues, 257/257 tests passing, secret scan clean; not merged or pushed.
• 2026-12-27 Gemini: Merged feat/parent-zone-studio-oauth (b4c3e9e) into main (f192488); 0 analyze issues, 253/253 tests passing, secret scan clean; pushed main to origin.
• 2026-12-27 Gemini: Finished Parent Zone IA, 1% sliders, Google Drive OAuth/email sharing, Share Sheet intake, and Studio wipe/audio fixes (0 analyze issues, 253 tests passing).
• 2026-12-22 Claude: Created this file as part of the two-agent setup
