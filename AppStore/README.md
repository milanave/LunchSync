# App Store page assets

Screenshots are **designed as HTML**, rendered to exact App Store pixel sizes
by headless Chrome, and uploaded with fastlane. This is the same pipeline as
Chilltacular (`~/Dev/Upcoming/Upcoming/AppStore`), restyled for Lunch Sync in
light appearance, with frames for the iPhone Duo.

```
manifest.json   the shot list: headline/sub/eyebrow/accent/layout per shot, per platform
template/       screenshot.html + style.css (the marketing frame design)
raw/            your app captures, one folder per platform (commit them)
assets/         app icon used in the wordmark
render.mjs      renders manifest.json into the finals (below)
preview.html    contact sheet of the rendered finals (regenerated, gitignored)
out/duo/        Duo finals for manual upload (regenerated, gitignored)
```

| Platform | Final size | Lands in | Uploaded by |
|---|---|---|---|
| `iphone` (6.9") | 1320 × 2868 | `fastlane/screenshots/en-US/` | `fastlane ios store_page` |
| `duo-outer` (cover) | 1398 × 2034 | `AppStore/out/duo/` | you, in App Store Connect |
| `duo-inner` (unfolded) | 2853 × 2007 | `AppStore/out/duo/` | you, in App Store Connect |
| `search` (iOS 27 search card) | 3840 × 2560 | `AppStore/out/placements/` | you, in App Store Connect |
| `header` (iOS 27 page header) | 3840 × 1646 | `AppStore/out/placements/` | you, in App Store Connect |

`search` and `header` are the optional Header and Search Results artwork (iOS 27+,
live in App Store Connect since 2026-10-05). They are compositions rather than
screenshots: `template/placement.html` places existing captures from a shot's
`devices` list (frame, raw, x, y, width in canvas pixels). Upload them under
Product Page Information → Header and Search Results.

The Duo sets are manual because the App Store Connect API has no Duo
screenshot type yet (checked 2026-10-11), and fastlane rejects sizes it doesn't
know. Duo screenshots become required in April 2027 for apps built with the
iOS 27.1 SDK.

## The loop

Run from the repo root (`~/Dev/LunchSync/LunchSync`):

```sh
# 1. drop raw captures into AppStore/raw/<platform>/<id>.png
#    (shot-by-shot walkthrough with copy + commands: AppStore/screenshots.md)
# 2. render finals; placeholder frames appear for any missing raws
node AppStore/render.mjs            # everything, or e.g. `duo` / `iphone-01` to filter
open AppStore/preview.html          # eyeball the set
# 3. upload iPhone screenshots + store text (never submits for review)
cd fastlane && fastlane ios store_page
# 4. drag AppStore/out/duo/duoOuter-*.png and duoInner-*.png into the
#    iPhone Duo slots of the version in App Store Connect
```

Run fastlane with `LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8` exported.

## Capturing raws

- **Light appearance**, status bar at 9:41 with full battery and signal.
- **Demo data only.** This is a finance app: never capture real Wallet or
  Lunch Money data. Launch with the screenshot demo flag (see screenshots.md).
- Captures must be the simulator's native size; don't resize. `render.mjs`
  warns when a raw doesn't match its platform's size. On the Duo, that usually
  means the capture came from the wrong pose or orientation.

| Platform | Simulator | Raw pixels |
|---|---|---|
| iPhone | iPhone 17 Pro Max | 1320 × 2868 |
| Duo cover | iPhone Duo, folded | 1398 × 2034 |
| Duo inner | iPhone Duo, unfolded, landscape | 2853 × 2007 |

## Editing the designs

- Copy, accent colors, shot order, add/remove shots: `manifest.json`. Filenames
  sort into store order via the `01-`/`02-` id prefix; max 10 per platform.
- Look and feel (background, bezels, type scale): `template/style.css`.
- To art-direct one shot in a browser, open
  `template/screenshot.html?platform=duo-inner&layout=hero&headline=Test&wordmark=1`.

## Store text

`fastlane/metadata/en-US/*.txt` is the store copy. Limits: subtitle ≤ 30
characters, keywords ≤ 100, promotional text ≤ 170. `store_page` and `promote`
both upload it. `name.txt` must match the name registered in App Store Connect.

## Upload notes

- `store_page` uploads only screenshots and store text, to the version that is
  currently editable in App Store Connect. No binary, no review submission.
- It overwrites every iPhone screenshot set, including the old 6.5" set, and
  may clear Duo sets added by hand. Re-check the Duo slots afterward.
- deliver uploads every screenshot twice (an App Store Connect checksum race);
  the lane's `dedupe_screenshots` step removes the copies.
