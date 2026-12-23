# Store Review Notes: Kids Zone, Parent Zone and the Parent Gate

Short notes for App Store and Google Play reviewers, and the facts behind them. Rules and tests: [guards.md](guards.md) (A-GATE-1, A-GATE-2, A-KIDS-1, A-KIDS-2). Release checklist: [store-readiness-checklist.md](store-readiness-checklist.md).

## Text to paste into the review notes

> Your Tiny Syllabus has two areas.
>
> **Kids Zone.** The child sees learning cards and, if the parent switched it on, a topic picker. Nothing else: no settings, no purchases, no prices, no locked or "buy more" items, no ads, no links out of the app, no sign-in.
>
> **Parent Zone.** Settings, child profiles, family cards, Family Cloud, backups, subscription plans and Restore Purchases.
>
> **Parent Gate.** The only way from the Kids Zone to the Parent Zone is to press and hold the top-right corner of the screen for 3 seconds and then solve a two-digit sum. Once an adult is in the Parent Zone, the app does not ask again for each screen. Closing the app does not get around the gate: a device in the Kids Zone reopens in the Kids Zone.
>
> **Which area the app opens in is chosen by an adult at set-up** ("Who uses this device?"). "My child" is the default: the app opens in the Kids Zone and everything else is behind the Parent Gate. "Only grown-ups" is for a parent's own phone: the app opens in the Parent Zone, and the parent taps "Kids Zone" to hand the phone to a child; getting back then needs the Parent Gate.
>
> **To review purchases:** finish set-up with "My child", hold the top-right corner for 3 seconds, solve the sum, then open Suggest > Subscription Plans. Purchases go through the store's own in-app purchase sheet. There are no accounts, and the family contributor mode is free.

## The facts behind it

| Statement | Where it is kept |
| --- | --- |
| An adult picks the start zone at set-up; a new or unreadable setting means Kids Zone. It can be changed later only from inside the Parent Zone. | `OnboardingFlow`, `AppSettings.deviceStartZone`; A-GATE-1 |
| Kids Zone to Parent Zone always meets the Parent Gate (3-second hold, then a sum), also after the app is closed and reopened. | `_openParentGateAndZone` in `lib/app.dart`; A-GATE-1 |
| Purchases, Restore, managing a subscription, settings, Family Cloud and backups are Parent Zone screens. Inside the Parent Zone there is no second gate. | A-GATE-1, A-GATE-2 |
| No store can be reached from the Kids Zone: the billing code refuses unless the Parent Zone is open. | `ParentGateSession`, `EntitlementService`; A-GATE-2 |
| The Kids Zone has no plans, prices, locked items or "buy more" teasers, no links and no network calls. | `test/store_compliance_test.dart`; A-KIDS-2 |
| No ads, analytics, trackers or device IDs anywhere in the app. | A-KIDS-1 |

## Things a reviewer may ask

- **"I opened the app and reached purchases with no gate."** The device was set up as "Only grown-ups". That choice is made by an adult at set-up, and the store's own purchase confirmation still applies. To see the gate, tap "Kids Zone" in the Parent Zone, or set the device up as "My child".
- **"Where is the gate in front of the purchase button?"** It is at the door of the Parent Zone, not on each button: every purchase screen sits inside the area behind it.
- **"Can a child see what they are missing?"** No. Today a plan only changes what the Parent Zone offers (Family Cloud); the feed is the same with or without one, and the Kids Zone never shows a locked card or an offer.

Not yet checked on a real device (2026-12-23); the device steps are in the checklist, section 6.
