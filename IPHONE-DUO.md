# Adapting a SwiftUI app to iPhone Duo

Notes from adapting LunchSync to the iPhone Duo on 2026-09-19/20, written to be
copied into other apps. Everything here was verified against Xcode 27.1
(build 27A9269) and the iOS 27.1 simulator.

**Caveats:** one SwiftUI app, simulator only, no hardware. Measurements are from
Device Hub, not a device. Anything marked *unverified* is inference.

---

## 1. Environment gotchas — check these before debugging anything

### Confirm which checkout Xcode is building

If the repo has git worktrees or sibling clones, Xcode may be building a
different tree than you are editing. This is indistinguishable from a code bug:
the app just never changes. It cost three rounds of "I don't see your change"
before we caught it.

```bash
for d in ~/Library/Developer/Xcode/DerivedData/<AppName>-*; do
  plutil -p "$d/info.plist" | grep WorkspacePath
  stat -f "  %Sm" "$d"
done
```

The most recently modified DerivedData directory is the one Xcode is using.
Worktrees share a git dir but have separate working trees, so editing one is
safe for the others — the risk is purely about which one gets built.

### The foldable APIs live in `SwiftUICore`, not `SwiftUI`

Grepping `SwiftUI.framework`'s `.swiftinterface` for `ArrangementView`,
`ReservedRegion` or `DeviceHinge` returns nothing, which makes it look like
UIKit bridging is required. **It is not.** They are declared in
`SwiftUICore.framework` and re-exported through `import SwiftUI`:

| API | Module |
|---|---|
| `ArrangementView`, `splitArrangementLayoutRatio`, `splitArrangementFixedLayoutSize` | SwiftUICore |
| `ReservedRegion` (`.occlusion` / `.division`), `reservedRegions(kind:…)` | SwiftUICore |
| `DeviceHinge`, `DeviceHingeContext`, `.onHingeChange` | SwiftUICore |
| `EnvironmentValues.toolbarVerticalEdge` | SwiftUICore |
| `ToolbarItemVisibilityPriority`, `ToolbarVerticalCompressionBehavior`, `toolbarVerticalBehavior` | SwiftUI |

To search the whole SDK rather than guess at the module:

```bash
SDK=$(xcrun --sdk iphoneos27.1 --show-sdk-path)
grep -rl "ArrangementView" "$SDK/System/Library/Frameworks/"
```

### Apple's HIG page is JS-rendered

<https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo>
returns an empty shell to a plain fetch. Open it in a browser. There is also a
"Preparing your app for iPhone Duo" developer doc and three WWDC-style videos.

There is **no official Apple or Anthropic agent skill** for the Duo. The
`iphone-duo-*` repos on GitHub are unvetted community work.

---

## 2. Measured device metrics

What the app's root view actually sees — not the raw display specs:

| pose | `horizontalSizeClass` | container size |
|---|---|---|
| folded (cover display) | compact | **382 × 644** |
| unfolded, portrait | **regular** | taller than wide |
| unfolded, landscape | regular | **867 × 635** |

Hardware, for reference: `iPhone19,4`, device family 1 (so
`TARGETED_DEVICE_FAMILY = 1` needs no change). Cover display 1398×2034px @3x =
466×678pt. Inner display 2007×2853px @3x = 951×669pt.

**The container sees 867, not 951.** The system vertical bar takes ~84pt of
trailing inset (466 − 84 = 382 folded confirms the same figure). Never size
against the raw display numbers.

A 50/50 split gives ~433pt panes, so a full-width view widens only ~51pt across
the fold rather than reflowing. Height is near-constant (644 → 635).

---

## 3. The layout gate — the most transferable lesson

**Size class alone is not a sufficient condition for splitting.** Unfolded
*portrait* also reports `regular` width, and splitting it yields two cramped
columns. Gate on the size class **and** the canvas actually being landscape:

```swift
var body: some View {
    GeometryReader { proxy in
        if horizontalSizeClass == .regular,
           proxy.size.width > proxy.size.height,
           #available(iOS 27.1, *) {
            twoPane
        } else {
            singlePane
        }
    }
}
```

That distinguishes all three poses correctly. `ArrangementView` is iOS 27.1+, so
an older deployment target falls through to the existing single-pane layout for
free.

### Size class is re-derived per container

A view inside a ~433pt pane reports **compact**. A child view therefore *cannot*
tell "I am a pane in a two-pane layout" from "I am folded" by reading
`horizontalSizeClass`. The container must pass an explicit flag down:

```swift
MainView(…, showsTransactionsSection: false)   // container knows; the child cannot
```

### Diagnosing the gate

When the layout does not appear, a temporary badge settles in one run whether
the gate fell through or the pane collapsed:

```swift
#if targetEnvironment(simulator)
content.overlay(alignment: .topLeading) { debugBadge }   // "2-pane  h:regular  867×635"
#endif
```

Report **both** the branch taken and the size — the branch alone doesn't
distinguish "gate failed" from "gate passed, pane has zero width".

---

## 4. Structure

**Hoist shared model state above the layout branch.** This is mandatory, not an
optimization: both panes need the same model object, and a private
`@StateObject` inside the main view is unreachable from the other pane. Move it
to the container and pass it down as `@ObservedObject`.

**`if regular { A } else { B }` destroys `@State`.** SwiftUI gives the two
branches different identities, so every fold/unfold resets view-local state —
open sheets, scroll position, transient flags. Hoisting the model object fixes
the expensive part. The rest is a known cost unless the view is restructured so
it never sits on both sides of a branch.

**Keep navigation inside each pane.** Give each pane its own `NavigationStack`
so a push lands in that pane and leaves the other untouched. Note the HIG says
to keep navigation containers *outside* an arrangement view; a stack per pane is
a deliberate departure, taken because the alternative (`NavigationSplitView`)
replaces the detail pane on selection, which defeats a pinned pane.

**Prefer a push over swapping pane content.** An earlier design had the leading
pane drive an enum (`.transactions` / `.logs`) to swap what the trailing pane
showed. Letting the trailing pane push instead was simpler, deleted the whole
mechanism, and gave a back button for free.

---

## 5. Toolbar

The system moves toolbars to a vertical bar on the outer display and on the
inner display in landscape. **The inner display in portrait keeps horizontal
bars.** The bar sits on the **trailing** edge. This is automatic with standard
components, but two things need attention:

- **Bare `Image(systemName:)` toolbar labels break.** Items overflow into a
  menu, and a symbol with no title has nothing to render there. Use `Label`,
  with `Label { Text(…) } icon: { … }` when the icon carries a badge overlay.
- **Badged items should outlive compression:** `.visibilityPriority(.high)`
  (iOS 27+, so it needs an `#available` guard below that target — note this is
  27.0, while `ArrangementView` and `toolbarVerticalBehavior` are 27.1).

### When a pane's trailing edge is the fold

A leading pane's vertical bar renders against the crease, not the edge of the
display. Apple's rule: controls belonging to a pane other than the trailing one
stay *with* that pane — Mail puts its list controls above the leading pane. So:

```swift
leadingPane.toolbarVerticalBehavior(.disabled)   // iOS 27.1+, horizontal bar instead
```

Scope this to the two-pane case only. Folded, the main view owns the whole
display and the vertical bar is correct there. The HIG does say "in general,
don't override the default bar placement," so this is a deliberate, narrow
exception.

---

## 6. Per-app audit checklist

1. **`NavigationView`** — deprecated, and at regular width it becomes a
   two-column split with an empty detail pane. The main pre-existing landmine.
   Migrate to `NavigationStack`. Check for `.navigationViewStyle` too, and for
   nested stacks inside views that are already pushed (an inner
   `NavigationStack` in a pushed view adds a second nav bar).

2. **`GeometryReader` / `ZStack` / `.position` / `.offset` / `fullScreenCover`**
   — if the app has none, crease handling is essentially free: stock components
   (`List`, `Section`, sheets, alerts) adapt to reserved regions on their own,
   and `ArrangementView` organizes panes around them. Audit *before* writing any
   `reservedRegions` code. LunchSync needed none.

3. **Views that become permanently mounted.** A list that used to be pushed
   occasionally is now always on screen in a pane. Unbounded `FetchDescriptor`s
   and per-render sorts that were fine as a transient screen are now hot. Move
   sorting into the fetch; consider a `fetchLimit`.

4. **Mock and preview subclasses that override data methods.** If you change the
   real implementation's contract (e.g. adding a sort), the mock silently
   diverges and only the simulator shows it.

5. **Overlays that could cover the only route to something.** An empty-state
   `ContentUnavailableView` in an `.overlay` will cover a footer link beneath it;
   put it in the list instead.

---

## 7. Things that were *not* needed

Worth stating so the next app doesn't over-build:

- **No hinge observation.** If half-open should behave like fully open, size
  classes cover everything and `DeviceHinge` / `.onHingeChange` is unnecessary.
- **No `reservedRegions` calls** in an app with no custom positioning.
- **No UIKit bridging** of any kind.
- **No `TARGETED_DEVICE_FAMILY` change.**

---

## 8. Tooling note

SourceKit's single-file diagnostics are unreliable in this kind of work — it
reports cross-file types as "cannot find type in scope," and where a model type
shares a name with a SwiftUI type (e.g. a `Transaction` model vs
`SwiftUICore.Transaction`) it binds to the wrong one and cascades errors. The
code compiles because a module's own declarations shadow imported ones. **Trust
`xcodebuild`, not the inline diagnostics.**
