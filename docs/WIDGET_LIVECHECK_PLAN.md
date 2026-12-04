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
| 7 | The Depth clock and widget cards share the same canvas: nothing reserves the clock band, so a card can land on the big clock. | `NativeWidgetLayout.placements` only knows card rects and the canvas. | `NativeWidgetLayout` |

The crash seen mid-investigation was self-inflicted: an interrupted `build-app.sh` had left an
incomplete bundle (no `Info.plist`, no presets). A complete rebuild runs clean; not a product bug.

## Increments

1. **Livecheck harness.** `--snapshot-delay <seconds>` so a web-rendered layer can be captured after
   its page settles; document the findings above.
2. **Edit code.** An "Edit Code" action on every installed widget and bundled preset that opens
   `index.jsx` / `index.coffee` / `index.js` / the original `.html` wrapper in the user's editor
   (`NSWorkspace.open`). Community widgets are already installed copies, so they get the same path.
   Reveal stays for the folder.
3. **Flicker.** Render the native canvas from an `Equatable` snapshot and only replace `rootView`
   when the snapshot actually changes; the clock/date case updates on the minute, telemetry on a
   2 s cadence.
4. **Buttons.** Persist `isInteractive` per widget. A widget that declares interactive content makes
   its layer's window accept mouse events while the pointer is over the widget (hover hit-test
   against the widget rects), so a button works without blocking the desktop everywhere.
5. **Clock band.** `NativeWidgetLayout.placements(…, avoiding: CGRect?)` pushes cards out of the
   Depth clock's rect; `HostApp` supplies the clock rect from the active depth settings.
6. **Drop everywhere.** Accept the same file types on the desktop editor and the app's main window,
   not only inside the Add Widget sheet, with a toast for rejected files.
7. **Design pass.** Card spacing, consistent typography tokens and contrast for the native pack;
   web widgets keep their own designs.

Each increment lands as its own commit with `swift build`, `swift test` and the packaged checks
that cover it.
