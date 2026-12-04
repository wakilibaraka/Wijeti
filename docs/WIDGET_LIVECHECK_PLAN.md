# Widget livecheck and customisation plan

Investigation first, then increments. Everything below was checked against a packaged build
(`build/arm64/Wijeti.app`) launched with an isolated `HOME`, not against the source tree.

## What the livecheck found

| # | Finding | Evidence | Where it lives |
| --- | --- | --- | --- |
| 1 | One community widget on a layer sends the **whole layer** back to the web page; the native cards on that layer disappear with it. | `native: layer 1-foreground stays on the web page (…/KatiKatiTodo.widget/index.jsx has no native renderer)`; no `native: mounted` for that layer. | `NativeRenderPlan.instancePlan` / `ScreenCoordinator.applyNative` |
| 2 | The web fallback drew **nothing** in the same run: the layer's window snapshot was fully transparent. The server only came up ~20 s after launch and the snapshot fires 5 s after the state lands, so this is either a load race or a real blank page — the harness cannot tell them apart yet. | `foreground-screen1.png` empty; `server started` 20 s into the run. | `WidgetWebViewController`, `--snapshot-dir` timing |
| 3 | Native cards re-render by **replacing the whole `rootView`** once per second, even when nothing changed. That is the flicker surface: SwiftUI re-lays the tree, `ProgressView`/`TimelineView` restart, blur materials re-composite. | `NativeWidgetCanvasController.refresh()` assigns `hosting.rootView` on every tick. | `NativeWidgetCanvas.swift` |
| 4 | Widget **buttons cannot be clicked**. Every desktop window sets `ignoresMouseEvents = true` except while Edit Desktop Layout is on. | `DesktopWindow.setType`, `WidgetWebViewController:212`. | `DesktopWindow.swift` |
| 5 | There is **no code editor path**: installed widgets and presets offer "Reveal" only, and community widgets are installed JSX copies, so the source exists but nothing opens it for editing. | `WidgetLibraryView` rows: `Reveal`, `Reveal Source`. | `WidgetLibraryModel.revealSource(for:)` |
| 6 | Imports already accept `.widget` folders, `.zip`, `.jsx`, `.coffee`, `.js`, `.html`/`.htm` — but only through the Add Widget sheet's drop target and the library window drop. HTML is wrapped into a generated `index.jsx`. | `WidgetImporter.entryExtensions` / `htmlExtensions`; `AddWidgetSheet` copy. | `WidgetImporter.swift` |
| 7 | The Depth clock and widget cards share the same canvas: nothing reserved the clock band, so a card could land on the big clock. | `NativeWidgetLayout.placements` only knew card rects and the canvas. | `NativeWidgetLayout` — **fixed** (see increment 5) |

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
4. **Buttons.** The global Interactive Widgets switch enables mouse input; hover-gated or
   per-widget interaction is still open.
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
7. **Design pass.** Card spacing, consistent typography tokens and contrast for the native pack;
   web widgets keep their own designs.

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

The packaged run installed HTML, JSX, CoffeeScript and ZIP, and reported both the broken
ZIP and PNG as rejected. The actual desktop layer showed all four and changed the HTML button
from green **LIGHTS OFF** to orange **LIGHTS ON**: [before](verification/dropped-widgets-before.png)
· [after](verification/dropped-widgets-button-after.png). This checks WebKit event handling
and painting, not the WindowServer's physical pointer routing. WebKit's PDF capture is a
best-effort fallback when the primary snapshot is unavailable; a blank fallback is not proof.

## Still open

- Native-vs-web is decided per *layer*: one widget without a native renderer still sends its
  whole layer to the page, so native cards on that layer vanish.
- Native card design pass (spacing, type tokens, contrast) is untouched.
- Real Finder drag and physical-click smoke checks, external editor launch, and a fresh visual
  pass on the depth-clock/calendar composition.
- Clock-band verification is numeric, not visual: the packaged run logs the clock band
  (`clock=y:51 w:1442 x:113 h:517`) and every card (`cards=weather@1382,584+260x150,
  calendar@1382,750+240x180`), which is clear of the band on both displays. The depth wallpaper
  snapshot from that isolated run came back white, so the painted clock itself is not in the
  capture; a screen-recording-permitted run on the real desktop would close that gap.
- ZIP extraction validates paths, entry count and size (5,000 entries, 200 MB) and times out;
  this is not a malware scan. Only import widgets from trusted sources.
