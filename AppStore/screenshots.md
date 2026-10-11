# Screenshot capture walkthrough

Scene by scene, in store order. Run commands from the repo root
(`~/Dev/LunchSync/LunchSync`). Copy for each shot lives in `manifest.json`.

## Setup

**Demo data.** Launch a Debug build with `-ScreenshotDemo` (see
`LMPlayground/Utility/ScreenshotDemo.swift`). It runs on an in-memory store
seeded with made-up merchants, three accounts (Apple Card, Apple Cash,
Savings), Lunch Money categories, and a mix of pending, error, completed and
skipped transactions. It never touches the CloudKit store or the Lunch Money
API. Never capture real data.

**Build signed.** A `CODE_SIGNING_ALLOWED=NO` build has no iCloud entitlement
and crashes at launch in `CKContainer(identifier:)`. Build for a simulator
destination the normal way:

```sh
xcodebuild -project LMPlayground.xcodeproj -scheme LMPlayground \
  -destination 'id=84BB738F-3084-4A01-B39D-7984FA5F51BB' -configuration Debug \
  -derivedDataPath /tmp/lunchsync-shots build
```

**Simulators** (addressed by UDID; names exist once per runtime):

```
iPhone 17 Pro Max (iOS 27.0)  84BB738F-3084-4A01-B39D-7984FA5F51BB
iPhone Duo (iOS 27.1)         1EEBD0F3-FB22-4871-AB36-55EDC851D34B
```

```sh
for U in 84BB738F-3084-4A01-B39D-7984FA5F51BB 1EEBD0F3-FB22-4871-AB36-55EDC851D34B; do
  xcrun simctl boot $U
  xcrun simctl install $U /tmp/lunchsync-shots/Build/Products/Debug-iphonesimulator/LMPlayground.app
  xcrun simctl ui $U appearance light
done
xcrun simctl launch --terminate-running-process <UDID> com.littlebluebug.AppleCardSync -ScreenshotDemo
```

**Status bar time.** The "Last updated: 4 minutes ago, 11:32 AM" line uses the
real clock, so set the status bar to the real time (not 9:41) right before each
capture, or the two disagree:

```sh
xcrun simctl status_bar <UDID> override --time "$(date +%-I:%M)" --batteryLevel 100 \
  --batteryState charged --cellularBars 4 --wifiBars 3 --dataNetwork 5g
```

The first launch asks for notification permission; tap Allow once.

**Duo displays.** The Duo has two screens, captured separately by port UUID
(list them with `xcrun simctl io <UDID> enumerate`):

```
inner (2007 × 2853 framebuffer)  47E75982-F3E5-4350-91B4-8B8CCF092D40
cover (1398 × 2034)              E12D6500-B866-450E-82F9-4AC94892298A
```

Fold and unfold the Duo in **Device Hub** (Xcode 27's replacement for the
Simulator app); there is no `simctl` command for it. Unfolded, the inner
display captures at 2853 × 2007 landscape as-is; folded, it captures black.
render.mjs warns if a raw is the wrong size.

## iPhone 6.9" (`raw/iphone/`)

| Shot | Scene |
|---|---|
| 01-overview | Main screen as launched |
| 02-transactions | Tap "23 Transactions Completed" |
| 03-accounts | Tap "3 Accounts Connected" |
| 04-background | Tap "Background Sync" (sheet) |
| 05-categories | Tap the tag toolbar button (Wallet Categories sheet) |
| 06-detail | Completed list → Maple & Rye Bistro, top of the detail screen |

```sh
xcrun simctl io 84BB738F-3084-4A01-B39D-7984FA5F51BB screenshot AppStore/raw/iphone/01-overview.png
```

## iPhone Duo cover, folded (`raw/duo-outer/`)

| Shot | Scene |
|---|---|
| 01-overview | Main screen as launched |
| 02-transactions | Tap "23 Transactions Completed" |
| 03-background | Scroll a little, tap "Background Sync" |

```sh
xcrun simctl io 1EEBD0F3-FB22-4871-AB36-55EDC851D34B screenshot \
  --display=E12D6500-B866-450E-82F9-4AC94892298A AppStore/raw/duo-outer/01-overview.png
```

## iPhone Duo inner, unfolded landscape (`raw/duo-inner/`)

| Shot | Scene |
|---|---|
| 01-two-pane | Main screen and transaction sections side by side, as launched |
| 02-errors | Same layout, transactions pane scrolled so the Errors section shows |
| 03-detail | Tap a completed transaction; its detail pushes inside the transactions pane |

```sh
xcrun simctl io 1EEBD0F3-FB22-4871-AB36-55EDC851D34B screenshot \
  --display=47E75982-F3E5-4350-91B4-8B8CCF092D40 AppStore/raw/duo-inner/01-two-pane.png
```

## When you're done

```sh
node AppStore/render.mjs
open AppStore/preview.html
cd fastlane && fastlane ios store_page      # iPhone set + store text
# then drag AppStore/out/duo/*.png into the iPhone Duo slots in App Store Connect
```
