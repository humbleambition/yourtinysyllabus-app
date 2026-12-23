# Store Review Notes: Kids Zone, Parent Zone and the Parent Gate

Short notes for App Store and Google Play reviewers, and the facts behind them. Rules and tests: [guards.md](guards.md) (A-GATE-1, A-GATE-2, A-KIDS-1, A-KIDS-2). Release checklist: [store-readiness-checklist.md](store-readiness-checklist.md).

## The model in three lines

1. **One app, two zones, on every device.** There is no parent edition and no special kind of phone. Any install can be in the Kids Zone or the Parent Zone and can switch between them.
2. **The Parent Gate guards one way: Kids Zone to Parent Zone.** Going the other way (Parent Zone to Kids Zone) is one tap and needs no gate.
3. **In the Kids Zone a child can only play.** Cards, and the topic picker if a parent switched it on. Nothing to buy, no billing or Restore, no settings, no accounts, no links, nothing that leaves the app.

## Text to paste into the review notes

> Your Tiny Syllabus has two areas, and every install of the app has both.
>
> **Kids Zone.** The child plays learning cards and, if the parent switched it on, picks a topic. That is all a child can do here. There are no purchases, no prices, no Restore, no locked or "buy more" items, no settings, no ads, no links out of the app, no sign-in and no account actions. No store or billing screen can be opened from the Kids Zone.
>
> **Parent Zone.** Settings, child profiles, family cards, Family Cloud, backups, subscription plans and Restore Purchases.
>
> **Parent Gate.** The only way from the Kids Zone to the Parent Zone is to press and hold the top-right corner of the screen for 3 seconds and then solve a two-digit sum. Once an adult is in the Parent Zone, the app does not ask again for each screen, and the Parent Zone stays open if the adult leaves the app for a moment (for example to pick a photo for a family card). The adult taps "Kids Zone" to hand the device back to a child; from then on the only way back is the gate. Closing the app does not get around the gate: a device in the Kids Zone reopens in the Kids Zone.
>
> **Any device can switch zones.** There is no parent-only device and no separate parent app. One setting, made by an adult, only decides which zone the app opens in. The default ("My child") opens in the Kids Zone. An adult may instead choose to open in the Parent Zone on a phone the child does not use alone (the set-up screen labels this choice "Only grown-ups"); that phone still has the same Kids Zone, one tap away, and getting back out of it needs the Parent Gate like anywhere else.
>
> **To review purchases:** finish set-up with "My child", hold the top-right corner for 3 seconds, solve the sum, then open Suggest > Subscription Plans. Purchases go through the store's own in-app purchase sheet. There are no accounts, and the family contributor mode is free.

## The facts behind it

| Statement | Where it is kept |
| --- | --- |
| Every install has both zones and one "Kids Zone" switch in the Parent Zone. No build, mode or device type lacks either zone. | `lib/app.dart`, `ParentZoneScreen`; A-GATE-1 |
| Kids Zone to Parent Zone always meets the Parent Gate (3-second hold, then a sum), also after the app is closed and reopened, on every device. | `_openParentGateAndZone` in `lib/app.dart`; A-GATE-1 |
| The Kids Zone holds the cards and the optional topic picker (with the Goodnight screen), and nothing else: no plans, prices, locked items or "buy more" teasers, no links and no network calls. | `test/store_compliance_test.dart`; A-GATE-1, A-KIDS-2 |
| No store can be reached from the Kids Zone: buying, Restore and managing a subscription are refused by the billing code unless the Parent Zone is open. | `ParentGateSession`, `EntitlementService`; A-GATE-2 |
| Purchases, Restore, managing a subscription, settings, Family Cloud and backups are Parent Zone screens. Inside the Parent Zone there is no second gate, also after the app was in the background. | A-GATE-1, A-GATE-2 |
| Which zone the app opens in is one setting per device (`deviceStartZone`). A new or unreadable setting means Kids Zone. It is picked at set-up and changed later only from inside the Parent Zone. | `OnboardingFlow`, `AppSettings.deviceStartZone`; A-GATE-1 |
| A device set to open in the Parent Zone starts there with no gate. After "Kids Zone" is tapped it stays in the Kids Zone, also across a restart, until the gate is passed. | `kidsZoneOpen`; A-GATE-1 |
| No ads, analytics, trackers or device IDs anywhere in the app. | A-KIDS-1 |

## Things a reviewer may ask

- **"Can a child buy something?"** Not from the Kids Zone. It has no purchase, price, Restore or account screen, and the billing code refuses to call the store while the Kids Zone is showing.
- **"Where is the gate in front of the purchase button?"** It is at the door of the Parent Zone, not on each button: every purchase screen sits inside the area behind it.
- **"I opened the app and reached purchases with no gate."** The device was set to open in the Parent Zone ("Only grown-ups" at set-up). An adult makes that choice, and the store's own purchase confirmation still applies. It is the same app with the same two zones: tap "Kids Zone" to see the gate, or set the device up as "My child".
- **"What if a parent leaves the Parent Zone open and hands the phone over?"** The Parent Zone stays open until an adult taps "Kids Zone"; it does not close by itself when the app goes to the background. That is by design, so that picking media for a family card does not throw the parent out. The store's own purchase confirmation still applies.
- **"Can a child see what they are missing?"** No. Today a plan only changes what the Parent Zone offers (Family Cloud); the feed is the same with or without one, and the Kids Zone never shows a locked card or an offer.

Not yet checked on a real device (2026-12-23); the device steps are in the checklist, section 6.
