# STATUS: yourtinysyllabus-app (Gemini / Antigravity)
Updated: 2026-12-31 15:33 by Gemini
State: waiting on Jen
One-line summary: Wired two-axis taxonomy (10 topics + 14 game types), verified animated WebP/poster tile cache, transition pack isolation, Kids Zone Next Card and top-left Play/Pause controls (with orange Replay hidden), and Photo Studio sticker pass-through; 0 analyze issues, 325/325 tests passing, 0 secret matches, committed on main (not pushed).

## Done this session
• Added pure two-axis taxonomy models and verified offline WebP tile cache (SHA-256, byte count, animated header check, and safe path validation).
• Wired index and manifest parsing for topics, game types, primary topic, interactive gestures, and transition metadata while keeping legacy family/topic pack checks intact and allowing in-place SHA-256 swaps even when the offline bank is full.
• Updated Topic Picker to browse all 10 topics and 14 game types with localized labels, Zhuyin, static poster instant paint / reduced-motion fallback, and graceful empty slots; updated Parent Controls topic list to match.
• Added Kids Zone top-left Play/Pause (freezes audio via GainNode mute without raw AudioContext suspend, freezes touches per card, stays clear of Parent Gate) and subtle Next Card button that clears drag locks and advances; hid the orange end-of-card Replay button in the Kids Zone only.
• Made placed Photo Studio stickers pass-through while Draw & Text is active, documented the packs index URL and safety-swap recall flow, and added 11 new unit and widget tests (325/325 green, 0 analyze issues).

## Next step
• Confirm whether to push `main` to origin, then run a clean macOS rebuild and on-device check pointing at the live packs index.

## Waiting on Jen
• Confirm whether to push `main` to origin.
• Run macOS clean rebuild and on-device check against the live packs index (including animated WebP tiles, Play/Pause audio resume on iOS WebKit, Next Card lock escape, and sticker pass-through).

## Blockers
• none

## Log
• 2026-12-31 Gemini: Wired v2 two-axis taxonomy, animated WebP/poster tile cache, transition pack isolation, Kids Zone Next Card & Play/Pause (hidden Replay), Photo Studio sticker pass-through, docs, and 11 new tests on main; 0 analyze issues, 325/325 tests passing, 0 secret matches; committed locally (not pushed).
• 2026-12-30 Gemini: Full-app audit, Family Cloud Share / stale control cleanup, RFC 9110 Range 206 fix, Studio voice auto-reset & polish, and 6 new audit tests on main; 0 analyze issues, 314/314 tests passing, 0 secret matches; committed locally (not pushed).
• 2026-12-29 Gemini: Playback/gesture/audio/Zhuyin overhaul, max-2 language cap, flat Family Cloud & Contributors, restored photo voice recording, live Studio previews & frame-first video timeline on main; 0 analyze issues, 308/308 tests passing, 0 secret matches; committed locally (not pushed).
• 2026-12-29 Gemini: Refined Parent Zone Transition Timer, multi-child targeting, Kid Profiles, History, and Controls (deduped, collapsible, bulk toggle, per-child topic tickers) on main; 0 analyze issues, 296/296 tests passing, 0 secret matches; committed locally (not pushed).
• 2026-12-29 Gemini: Applied iPhone Duo walkthrough fixes and v2 pack/transition alignment on main; 0 analyze issues, 282/282 tests passing, 0 secret matches; committed locally (not pushed).
• 2026-12-28 Gemini: Merged feat/transition-timer-and-agy-readiness (f8b967a) into main (3e3c6df); 0 analyze issues, 268/268 tests passing, 0 secret matches; pushed main to origin.
• 2026-12-28 Gemini: Built clock-time Transition Timer, unified Parent Zone landing + Controls override, Family Cloud remote timer trigger + warning banner, and agy-readiness docs on feat/transition-timer-and-agy-readiness; 0 analyze issues, 268/268 tests passing, secret scan clean; not merged or pushed.
• 2026-12-28 Gemini: Added the agy-only workflow cheat sheet on docs/agy-solo-workflow (docs only, kept Claude files as 1-week fallback); not merged or pushed.
• 2026-12-27 Gemini: Merged feat/demo-20-library-cards (06d5557) into main (4aaa3a0); 20 approved cards (0 problems), 0 analyze issues, 257/257 tests passing, secret scan clean; pushed main to origin.
• 2026-12-27 Gemini: Swapped bundled demo set to 20 curated approved v2 library card ZIPs on feat/demo-20-library-cards; fail-closed ZIP serving + A-APPROVE-1 doc + tests updated; 0 analyze issues, 257/257 tests passing, secret scan clean; not merged or pushed.
