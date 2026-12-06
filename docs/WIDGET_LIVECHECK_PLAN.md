# Widget livecheck and customisation plan

Investigation first, then increments. Everything below was checked against a packaged build
(`build/arm64/Wijeti.app`) launched with an isolated `HOME`, not against the source tree.

## What the livecheck found

| # | Finding | Evidence | Where it lives |
| --- | --- | --- | --- |
| 1 | One community widget on a layer sent the **whole layer** back to the web page; the native cards on that layer disappeared with it. | `native: layer 1-foreground stays on the web page (…/KatiKatiTodo.widget/index.jsx has no native renderer)`; no `native: mounted` for that layer. | `NativeRenderPlan.instancePlan` / `ScreenCoordinator.applyNative` — **fixed** (see increment 8) |
| 2 | The web fallback drew **nothing** in the first livecheck run: the layer's window snapshot was fully transparent. The server only came up ~20 s after launch and the snapshot fired 5 s after the state landed, so this was a load race rather than a blank page — `--snapshot-delay` fixed the harness, and the mixed-layer run now captures the page. | `foreground-screen1.png` empty in the old run; `mixed-layer-page.png` renders the to-do widget. | `WidgetWebViewController`, `--snapshot-dir` timing |
| 3 | Native cards re-render by **replacing the whole `rootView`** once per second, even when nothing changed. That is the flicker surface: SwiftUI re-lays the tree, `ProgressView`/`TimelineView` restart, blur materials re-composite. | `NativeWidgetCanvasController.refresh()` assigns `hosting.rootView` on every tick. | `NativeWidgetCanvas.swift` |
| 4 | Widget **buttons cannot be clicked**. Every desktop window sets `ignoresMouseEvents = true` except while Edit Desktop Layout is on. | `DesktopWindow.setType`, `WidgetWebViewController:212`. | `DesktopWindow.swift` |
| 5 | There is **no code editor path**: installed widgets and presets offer "Reveal" only, and community widgets are installed JSX copies, so the source exists but nothing opens it for editing. | `WidgetLibraryView` rows: `Reveal`, `Reveal Source`. | `WidgetLibraryModel.revealSource(for:)` |
| 6 | Imports already accept `.widget` folders, `.zip`, `.jsx`, `.coffee`, `.js`, `.html`/`.htm` — but only through the Add Widget sheet's drop target and the library window drop. HTML is wrapped into a generated `index.jsx`. | `WidgetImporter.entryExtensions` / `htmlExtensions`; `AddWidgetSheet` copy. | `WidgetImporter.swift` |
| 7 | The Depth clock and widget cards share the same canvas: nothing reserved the clock band, so a card could land on the big clock. | `NativeWidgetLayout.placements` only knew card rects and the canvas. | `NativeWidgetLayout` — **fixed** (see increment 5) |
| 8 | The page probe reported **no visible widgets** on every run, so the mixed-layer check could not prove which web widgets were painted. | The probe reported `complete`, one body child, 37 bytes of HTML and `dark`, with an empty id list, while six KatiKati cards were on screen. `offsetParent` is `null` for `position: fixed` elements, and the probe ran once at `didFinish`, before the widget client inserted anything. | `WidgetWebViewController.logPageProbe` — **fixed**: queries `[data-widget-id], .widget`, judges visibility from `getClientRects()`, and probes again 3 s after navigation; the log now lists all six ids. |
| 9 | **Quick Capture overlapped Word of the Day** on the bottom-left of a fresh install. | `foreground-screen1.png`: both cards are `position: fixed; left: 24px`; Word sits at `bottom: 32%`, Quick Capture at `top: 60%`, and the two rects intersect on a 1112 pt display. | `Resources/presets/KatiKatiQuickCapture.widget/index.jsx` and `widgets/katikati/quick-capture/index.jsx` — **fixed**: Quick Capture anchors at `top: 72%`; the rebuilt snapshot shows the cards stacked with a gap. |

The crash seen mid-investigation was self-inflicted: an interrupted `build-app.sh` had left an
incomplete bundle (no `Info.plist`, no presets). A complete rebuild runs clean; not a product bug.

## Increments

1. **Livecheck harness.** `--snapshot-delay <seconds>` so a web-rendered layer can be captured after
   its page settles; document the findings above.
2. **Edit code.** An "Edit Code" action on every installed widget and bundled preset that opens
   `index.jsx` / `index.coffee` / `index.js` or the live `page.html` for new HTML imports.
   Community widgets use the same installed-source path. Reveal stays for the folder.
   HTML edits are picked up when the widget is reloaded; older HTML imports still use their
   embedded JSX wrapper.
3. **Flicker.** Render the native canvas from an `Equatable` snapshot and only replace `rootView`
   when the snapshot actually changes; the clock/date case updates on the minute, telemetry on a
   2 s cadence.
4. **Buttons.** ✅ The global Interactive Widgets switch enables mouse input. Hover-gated or
   per-widget interaction is a product decision, recorded under plan status rather than left as
   an implementation gap.
5. **Clock band.** ✅ Done. `DepthClockStyle.clockExclusion(in:)` turns the painted clock (font
   size, vertical offset, centred five-glyph width) into a `NativeWidgetExclusion`, `HostApp`
   supplies it per display from the active depth settings (scene preset clock first, then the
   shared style), and `NativeWidgetLayout.placements(…, avoiding:)` packs cards into the strip
   below the clock. If that strip is too short the cards use the strip above it; a canvas too
   short for either scales the cards into the lower strip so they still never cover the clock.
   Stack mode also starts below the clock, because the clock band is not the user's overlap
   choice. Tests in `WidgetPlacementTests` pin the geometry, non-overlap and determinism.
6. **Drop everywhere.** ✅ Done for the app's main window (the library) and the Add Widget sheet:
   one `WidgetImporter` now installs `.widget` folders, `.zip` bundles, `.jsx`, `.coffee`, `.js`,
   `.html`, `.md` and `.txt`. Zips are validated and extracted by `WidgetArchive` before anything
   is installed. Single-file imports get a `widget.json`; bundle manifests are retained.
   A manifest may identify code in its bundle, but a standalone JSON manifest is not runnable
   and is rejected with instructions to drop the whole folder or ZIP. Markdown and text render as
   escaped plain text, not as executable markup. The library reports failures by filename through
   its localization keys; detailed validation diagnostics are currently in English. Desktop
   widget windows are not drop targets, so they do not intercept unrelated desktop drags.
   Core tests cover format detection, installation, and invalid inputs including traversal.
7. **Design pass.** ✅ Done for the native pack; web widgets keep their own designs.
   `NativeWidgetStyle.cardPadding` (16) is now the single inset every card uses instead of a
   literal 14, the ink opacities live on the style (`primaryTextAlpha`, `secondaryTextAlpha`,
   secondary raised to 0.70 dark / 0.62 light) and the view reads them, so the contrast test
   measures what the cards actually paint. The digital clock's date accent moved from `#C79A5B`
   to `#7A5A1E`; the old pale brass measured 2.2:1 on the cream surface. `NativeWidgetStyle`
   now exposes WCAG luminance/contrast helpers, and `NativeWidgetTests` asserts AA (4.5:1) for
   primary, secondary and accent ink on every one of the sixteen palettes.
8. **Mixed layers.** ✅ Done. `NativeRenderPlan.InstancePlan.mixed` keeps native cards on a
   layer that also holds a community widget; the page stays mounted for the community widget
   and `WidgetWebViewController.setNativeOwnedWidgets` injects a stylesheet hiding the
   `data-widget-id`/`id` of every widget the native canvas draws (a stylesheet, so elements the
   page adds later are covered too). The stylesheet is re-applied on every navigation. The page
   probe now also logs the ids of visible `.widget` elements.
   Packaged proof in an isolated `HOME` with `WeatherNow.widget` + `KatiKatiTodo.widget` on one
   layer: `native: mounted layer 1-foreground … canvas=native canvas: weather` plus
   `native: layer 1-foreground keeps its web page for …/KatiKatiTodo.widget/index.jsx while
   drawing WeatherNow-widget-index-jsx natively`; the page snapshot shows only the to-do card
   ([page](verification/mixed-layer-page.png)) and the native snapshot shows only the weather
   card ([native](verification/mixed-layer-native.png)). No widget is drawn twice.

Each increment lands as its own commit with `swift build`, `swift test` and the packaged checks
that cover it.

## Widget buttons and the verification harness

Buttons only work while **Interactive Widgets** is on. It is a persisted switch, off by default,
because a widget window that always accepts clicks would swallow every click meant for the
desktop. It is reachable from the menu-bar menu and from the widget inspector, next to Edit Code.

The packaged smoke run uses these flags:

- `--interactive-widgets` enables interaction for the run without persisting it.
- `--drop-widgets <dir>` feeds files to the same library handler as the drop target; it does
  not synthesize the Finder gesture or exercise `NSItemProvider` delivery.
- `--snapshot-dir <dir> --snapshot-delay 15 --click-widget 240,200 --exit-after-snapshot`
  captures the desktop layers, delivers local AppKit mouse-down/mouse-up to the foreground
  widget view, then captures `*-after.png`. It doesn't move the user's mouse.
- The page probe line (`page probe: ready|nodes|bytes|title|appearance|ids`) lists the ids of
  laid-out `[data-widget-id]`/`.widget` elements, which is how the mixed-layer run shows the page
  hiding the native card without a screenshot. It is taken once at `didFinish` and again 3 s later:
  the first probe lands before the client inserts widgets, and `offsetParent` cannot be used for
  visibility because the bundled presets are `position: fixed`.

The packaged run installed HTML, JSX, CoffeeScript and ZIP, and reported both the broken
ZIP and PNG as rejected. The actual desktop layer showed all four and changed the HTML button
from green **LIGHTS OFF** to orange **LIGHTS ON**: [before](verification/dropped-widgets-before.png)
· [after](verification/dropped-widgets-button-after.png). This checks WebKit event handling
and painting, not the WindowServer's physical pointer routing. WebKit's PDF capture is a
best-effort fallback when the primary snapshot is unavailable; a blank fallback is not proof.

## Plan status

Every code increment in this plan is implemented and covered: harness, Edit Code, flicker,
interactive buttons, clock band, drop everywhere, design tokens and mixed layers. A later packaged
run found and fixed two regressions, both proved in the rebuilt app: the fixed-position page probe
(finding 8) and the Quick Capture / Word of the Day overlap (finding 9). What remains is not
implementation work in this repository; it needs a person, hardware or a platform gate, and each
item says which:

- **Real Finder drag, physical click, external editor launch.** The harness feeds the library
  handler directly (`--drop-widgets`), delivers AppKit mouse events to the widget view
  (`--click-widget`) and opens TextEdit through `NSWorkspace`. Driving the user's own pointer,
  Finder and screen is deliberately out of bounds for an unattended agent, so a person has to
  repeat these three gestures on a desktop session.
- **Per-widget interaction / hover gating.** The switch is global. A per-widget opt-in would be
  a product decision (it changes the default click-through contract), not a bug fix.
- **Clock-band visual confirmation.** The packaged run proves it numerically — clock band
  `clock=y:51 w:1442 x:113 h:517` versus cards `weather@1382,584+260x150`,
  `calendar@1382,750+240x180` — but the isolated depth wallpaper snapshot came back white, so
  the painted clock is not in that capture. A run with screen-recording permission on the real
  desktop would turn the numeric proof into a visual one.
- **ZIP threat model.** Extraction validates entry names, entry count (5,000) and size (200 MB)
  and times out; it is not a malware scan and is not meant to be. Widgets are code; only import
  from trusted sources. This is a documented boundary, not an unfinished feature.

No pending increment remains in this document; anything new should be filed as a new plan.
