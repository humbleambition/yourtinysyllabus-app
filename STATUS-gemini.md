# STATUS: yourtinysyllabus-app (Gemini / Antigravity)
Updated: 2026-12-29 22:45 by Gemini
State: waiting on Jen
One-line summary: Completed playback/gesture/audio/Zhuyin overhaul, max-2 language streak cap, flattened Family Cloud & Contributors screen, restored photo voice recording, and live frame-first Parent Studio; 0 analyze issues, 308/308 tests passing, 0 secret matches, committed on main (not pushed).

## Done this session
• Hardened swipe gesture locks (`draw_it`, `number_drag`, physics) with pointer/blur/card-change/timeout fail-safes, distinct orange Replay styling, AudioContext tracking & resume, and iOS/Android shared audio-session recovery.
• Added WKWebView-safe Zhuyin ruby CSS and runtime sync without touching bundled ZIP hashes, plus a capped semi-random language scheduler in PresentationEngine (max 2 consecutive same-language cards, series exempt, 20-card cooldown intact).
• Flattened Family Cloud Sync & Contributors onto one screen, removed "Zero server middleman" prefix, OAuth labels, invite/fallback links, and manual Google Drive linking; added plain provider buttons, Per-Child Profile Folders on both roles (Share hidden for contributors), and Share All Folders for 2+ children.
• Restored photo voice recording with host audio-pause coordination, safe native teardown, re-entrancy guards, and always-available photo voice playback pill even without a title.
• Upgraded Parent Studio with pinned Post Photo / Post Whole Video buttons, live photo previews (filters, doodles, text, stickers, hotspots, crop grid, Peekaboo clouds), and a frame-first video filmstrip timeline with draggable handles and pinned audio/SFX markers; 12 new overhaul tests (308/308 green).

## Next step
• Confirm whether to push `main` to origin, then pull on macOS and test playback audio, Zhuyin ruby rendering, photo voice recording, and the new Studio previews on an iPhone.

## Waiting on Jen
• Confirm whether to push `main` to origin.
• Run on-device iOS walkthrough for audio resume, Zhuyin, Family Cloud roles, voice recording, and Studio editing.

## Blockers
• none

## Log
• 2026-12-29 Gemini: Playback/gesture/audio/Zhuyin overhaul, max-2 language cap, flat Family Cloud & Contributors, restored photo voice recording, live Studio previews & frame-first video timeline on main; 0 analyze issues, 308/308 tests passing, 0 secret matches; committed locally (not pushed).
• 2026-12-29 Gemini: Refined Parent Zone Transition Timer, multi-child targeting, Kid Profiles, History, and Controls (deduped, collapsible, bulk toggle, per-child topic tickers) on main; 0 analyze issues, 296/296 tests passing, 0 secret matches; committed locally (not pushed).
• 2026-12-29 Gemini: Applied iPhone Duo walkthrough fixes and v2 pack/transition alignment on main; 0 analyze issues, 282/282 tests passing, 0 secret matches; committed locally (not pushed).
• 2026-12-28 Gemini: Merged feat/transition-timer-and-agy-readiness (f8b967a) into main (3e3c6df); 0 analyze issues, 268/268 tests passing, 0 secret matches; pushed main to origin.
• 2026-12-28 Gemini: Built clock-time Transition Timer, unified Parent Zone landing + Controls override, Family Cloud remote timer trigger + warning banner, and agy-readiness docs on feat/transition-timer-and-agy-readiness; 0 analyze issues, 268/268 tests passing, secret scan clean; not merged or pushed.
• 2026-12-28 Gemini: Added the agy-only workflow cheat sheet on docs/agy-solo-workflow (docs only, kept Claude files as 1-week fallback); not merged or pushed.
• 2026-12-27 Gemini: Merged feat/demo-20-library-cards (06d5557) into main (4aaa3a0); 20 approved cards (0 problems), 0 analyze issues, 257/257 tests passing, secret scan clean; pushed main to origin.
• 2026-12-27 Gemini: Swapped bundled demo set to 20 curated approved v2 library card ZIPs on feat/demo-20-library-cards; fail-closed ZIP serving + A-APPROVE-1 doc + tests updated; 0 analyze issues, 257/257 tests passing, secret scan clean; not merged or pushed.
• 2026-12-27 Gemini: Merged feat/parent-zone-studio-oauth (b4c3e9e) into main (f192488); 0 analyze issues, 253/253 tests passing, secret scan clean; pushed main to origin.
• 2026-12-27 Gemini: Finished Parent Zone IA, 1% sliders, Google Drive OAuth/email sharing, Share Sheet intake, and Studio wipe/audio fixes (0 analyze issues, 253 tests passing).
