# Context-aware, interactive and shareable desktop — feature roadmap plan

From the unified Obsidian Bento shell, true-aspect multi-display previews, `DesktopSafeArea`
collision solving and the 555+ widget catalogue, the next features make the desktop
context-aware, interactive and shareable. This plan orders them by what the code already has,
what has to exist before a feature can work, and what is honestly gated by the platform or by a
person. It refines the earlier priority table after reading the tree; the ordering notes in
[Where this differs from the first draft](#where-this-differs-from-the-first-draft) say why.

Effort key: **S** ≤1 day, **M** 1–3 days, **L** 1–2 weeks, **XL** 2+ weeks.

## What already exists (do not rebuild)

| Piece | Where it lives | What the roadmap builds on |
| --- | --- | --- |
| Whole-Mac Scene Preset (wallpaper pack + phase + clock + dock theme + widget set + lock facet) | `WijetiCore/Wallpaper/WholeMacScenePreset.swift` | The unit every context feature switches. `builtIn`, `WholeMacScenePresetStore` (`ScenePresets.json`), `decodeFlexible`, `exportWebCompatibleJSON`. |
| Applying a scene | `WijetiMacOS/HostApp.swift` `applyScenePreset(_:)`, `applyScenePreset(_:to:)` | Lock facet first (it writes `matchesSystemWallpaper`), then the depth pack; a per-display variant exists but only for `arrangement == .independent` and a known display UUID. |
| Scene picker surfaces | `WidgetLibraryModel.applyScenePreset(id:)`, `MenuBarPopoverModel` (`presets`, 1 s timer), Studio → Scene Presets | One implementation, three surfaces. `activeScenePresetID` is remembered in `MenuBarPreferences`. |
| Display topology | `ScreenCoordinator`, `ScreenTopology`, `DisplayTopology.slice`, `TrueAspectScreenPreview` | Display UUIDs, true-aspect previews and the `DisplayFrameInput`s a per-space plan needs. |
| Safe placement | `WijetiCore/DesktopSafeArea.swift`, `WidgetLayoutSolver` | `area(visible:dockBands:)`, `depthClockZone`, `musicDockZone`, `protectedZones`, `clamp`. 20 pt margin, 160 pt max dock inset. |
| Desktop windows | `WijetiMacOS/DesktopWindow.swift` | Borderless, `.canJoinAllSpaces`, desktop level, `ignoresMouseEvents` by default; `.foreground`/`.floating` levels already defined. |
| Global hotkeys | `WijetiMacOS/GlobalHotKeys.swift` | Carbon `RegisterEventHotKey`; defaults ⌃⌥⌘Space / ← / →; reports conflicts instead of failing silently. Pressed events only. |
| Calm Desktop | `MenuBarPreferences.calmDesktop`, `HostApp.setCalmDesktop`, `MenuBarPopoverModel`, `TrueAspectScreenPreview` | A persisted toggle the menu bar and the Studio already share. |
| `wijeti://` action router | `WijetiCore/WijetiBridge.swift` `WijetiURLRouter` (`library`, `add-widget`, `wallpaper`) | The URL grammar already exists and is tested; only app-level registration and dispatch are missing. |
| Sparkle updates | `WijetiMacOS/UpdateController.swift`, `Info.plist` (`SUFeedURL`, `SUPublicEDKey`) | Already wired to "Check for Updates…"; what is missing is the notarized DMG release, not the updater. |
| Import pipeline | `WijetiCore/WidgetImporter.swift`, `WidgetArchive.swift`, `Workspace` drop in `WidgetLibraryView`/`AddWidgetSheet` | `.widget` folders, `.zip`, `.jsx`, `.coffee`, `.js`, `.html`, `.md`, `.txt` already install; zips are validated and extracted. |
| Interactive widgets | `MenuBarPreferences` "Interactive Widgets", `HostApp.enableAllVisibleNow`, `DesktopWindow.apply(type:)` | A persisted switch that lifts desktop windows to `.foreground` so clicks reach widgets. |
| Audio + media | `NowPlayingProbe`, `MusicDockWindow`, `MusicDockTheme`, `MusicDockIdleBehavior` | Playback state and artwork already reach the dock; only audio analysis is missing. |

## Where this differs from the first draft

Two ordering changes and one honesty correction, each forced by the code:

1. **The URL scheme moves to the first slice.** The first draft put `wijeti://` at P3, but
   Shortcuts automation, Raycast/Alfred and Focus-mode wiring all need a way *in*. The grammar
   already exists in `WijetiURLRouter` and is tested (`WijetiBridgeTests`); only
   `CFBundleURLTypes` and `application(_:open:)` are missing. One small slice unblocks three
   later features, so it lands first.
2. **Per-Space scenes come after the context abstraction, before Focus automation.** A space
   switch is observable (`NSWorkspace.activeSpaceDidChangeNotification`, already used by
   `VideoWallpaperController` and `WallpaperEngine`), while Focus is not public API. Building the
   "which scene is this context" lookup for spaces gives Focus automation the same lookup to
   hang off, instead of duplicating it.
3. **Liquid Glass is not a new surface style enum.** The lock surface already has
   `LockScreenCardStyle` (`borderless` / `frosted` / `obsidian`), and the widget surface has
   its own tokens. Glass is a *rendering* variant of `.frosted`, layered on
   `NSGlassEffectView` (macOS 26 only), so it must not fork the style enums — it is a
   capability check plus a new renderer branch.
4. **Sparkle auto-updates are already done.** The first draft listed them as release readiness;
   `UpdateController` is wired and `Info.plist` carries the feed and EdDSA key. The remaining
   work there is notarization and the release pipeline (WT-08 in
   [WIDGETTER_PARITY_PLAN.md](WIDGETTER_PARITY_PLAN.md)), so it is not repeated here.
5. **Focus state has no public API.** An honest plan cannot promise "bind to Work Focus" through
   AppKit. The supported path is a Shortcuts automation (or a Focus-bound Shortcut) calling the
   app's own URL action; an unsupported detector is an explicitly flagged experiment, not the
   foundation.

## Phase 0 — Foundations (one sprint, ~4 days)

Everything later depends on these three slices; each is small and independently shippable.

### CX-01 — App-level `wijeti://` handler and command surface (**S**)

- New: `CFBundleURLTypes` in `Resources/Info.plist` (`CFBundleURLSchemes = ["wijeti"]`), plus
  the URL role in the document types if a bundle is ever double-clicked.
- New: `WijetiMacOS/URLActionHandler.swift`. It parses with the existing
  `WijetiURLRouter.action(from:)`, then dispatches:
  - `.library(category:)` → `library.model.selectedSection = .category(…)` (public state, the
    same value the sidebar writes; `applySection` is private to the view and is not reachable here),
  - `.addWidget(id:)` → `AddWidgetSheet` with the id preselected,
  - `.wallpaperFolder(path:)` → `DesktopPictureModel` source.
- New actions, same grammar, decided only where a target already exists:
  `wijeti://scene/<id>` → `WidgetLibraryModel.applyScenePreset(id:)`;
  `wijeti://calm/<on|off>` → `HostApp.setCalmDesktop`;
  `wijeti://wallpaper/<pause|next>` → the tray's existing pause/next selectors.
- Wire `application(_:open urls:)` in the delegate (`WijetiApp/main.swift`) and
  `NSAppleEventManager` for `kAEGetURL`.
- Acceptance: `URLRouterTests` gain round-trips for the three new hosts; a packaged run with
  `open "wijeti://scene/midnight-focus"` switches the scene (log line, not just a 200).
  Unknown host still returns `nil`, as `WijetiBridgeTests` already asserts.
- Why first: no new permissions, no new UI, and it is the entry point for CX-04 and CX-08.

### CX-02 — Surface style capability and glass tokens (**S/M**)

- Extend the *renderer* for the existing `LockScreenCardStyle.frosted` and the native widget
  surface, not the enums, with a capability probe in `WijetiMacOS/AppDesign.swift`:
  `glassAvailable` is a runtime check (`@available(macOS 26, *)` around the glass view; confirm
  the SDK's exact type name before relying on it — the probe returns false where the symbol is
  absent, so the 15 floor keeps compiling).
- `LockScreenCardStyle` gains a `material` description (`glass` / `blur`), and
  `NativeWidgetStyle`/`WidgetWebViewController` CSS gains a `.glass` and `.clear` variant driven
  by the same tokens (edge rim, tint alpha). The `.borderless`/`.frosted`/`.obsidian` names stay.
- Acceptance: `NativeWidgetTests` contrast math still passes for all 16 palettes with the glass
  tint; the lock card renders on macOS 15 as frosted blur, on macOS 26 as glass; the packaged
  `--capture-ui` lock/installed captures show both (the 15 path is what this machine can prove,
  the 26 path needs a 26 machine — a gate, see below).

### CX-03 — `DesktopContext` snapshot (**M**)

- New: `WijetiCore/DesktopContext.swift` — a `Sendable` value with `date`, `activeSpaceID`
  (fillable from `OverlaySpaceHost`'s existing space tracking), `displayUUIDs`, `frontmostApp`
  (`NSWorkspace.didActivateApplicationNotification`), `isCalm`, `scenePresetID`.
- Pure functions only in core (`matches(rule:)`), so a rule engine can be tested without a screen.
  Nothing in core imports AppKit — consistent with the module boundary in `AGENTS.md`.
- Acceptance: `DesktopContextTests` cover rule matching and precedence; the AppKit side only
  fills the value in.

## Phase 1 — Context-aware (the headline feature)

### CX-04 — Focus-mode and context automation (**M**, after CX-01/CX-03)

Chosen approach, in order of support level:

1. **Shortcuts automation (supported).** A Shortcut bound to a Focus state runs
   `wijeti://scene/<id>` (CX-01). Documented as the way to bind Work/Sleep/Personal; no private
   API and no permission prompt. Settings → Automation shows the exact URL to paste into Shortcuts
   with a copy button.
2. **Rule engine (supported, in-app).** `WijetiCore/SceneAutomationRule.swift`: a rule is
   `context (time window | frontmost app | display set | space) → scenePresetID`. Stored in
   `Automations.json` next to `ScenePresets.json`. Evaluated on the `DesktopContext` snapshot
   (poll or notifications), with a "do not fight the user" rule: a manual scene pick pins for
   the session unless the context changes.
3. **Unsupported Focus detector (experiment, gated).** Reading Focus state outside Shortcuts
   relies on non-public notifications / `DoNotDisturb` databases. Not built unless a maintainer
   accepts the risk; recorded as a gate, never as a shipped promise.

- Acceptance: `SceneAutomationRuleTests` cover precedence, the manual-pin rule and a missed
  notification (a context change with no rule must not switch); a packaged run logs
  `automation: Work → “Fuji 9:19 Depth”` and the scene actually changes. The Shortcuts step
  itself is a manual test (a person has to create the automation).
- Also part of this slice: the scene presets picker surfaces the *reason* a scene is active
  ("shown for Work") so a switch is never unexplained.

### CX-05 — Per-Space scene and widget sets (**M/L**, after CX-03)

- The blocker: every desktop window is `.canJoinAllSpaces` (`DesktopWindow.swift`, surfaces,
  `MusicDockWindow`, `OverlayController`). Per-Space needs `.moveToActiveSpace` windows *per
  space*, which means one window set per space and a switch on
  `NSWorkspace.activeSpaceDidChangeNotification` (already observed in
  `VideoWallpaperController` and `WallpaperEngine`).
- New: `WijetiCore/SpaceSceneMap.swift` (`spaceID → scenePresetID`), persisted in
  `SpaceScenes.json`.
- **Identifier spike first (M).** macOS reports a space *change*
  (`NSWorkspace.activeSpaceDidChangeNotification`, already observed) but not a stable space id
  through public API. `OverlaySpaceHost` reaches private `SLS*` symbols to create one private
  space of its own — that proves the technique, not a way to enumerate the user's Spaces. The
  slice starts with a spike that answers "which space is active, and is that id stable across
  relaunches?" and records the answer; if it cannot be answered safely, per-Space scenes stay a
  documented gate rather than a half-working feature.
- `HostApp.applyScenePreset` gains a per-space entry point; `TrueAspectScreenPreview` and the
  Studio gain a "Spaces" row showing which space each scene is bound to.
- Acceptance: `SpaceSceneMapTests` (pure mapping, unknown space falls back to the global scene)
  plus the spike's recorded finding;
  packaged run: two spaces, two scenes, log `space=1 scene=…` / `space=2 scene=…` on switch.
  Risk: window-per-space multiplies surfaces and memory — cap the number of distinct space
  scenes and reuse the global scene for unbound spaces.

## Phase 2 — Interactive desktop

### CX-06 — Push-to-peek overlay hotkey (**S/M**)

- Carbon's `RegisterEventHotKey` delivers *pressed* only; `GlobalHotKeys.swift` installs a
  single handler for `kEventHotKeyPressed`. Peek needs the release event too:
  extend `GlobalHotKeyController` with `InstallEventHandler` for `kEventHotKeyReleased` and a
  `Shortcut` that carries `onPress`/`onRelease`.
- `HostApp` raises every `DesktopWindow` to a new `DesktopWindowType.peek` level (between
  `.floating` and `.foreground`) for the duration, with a backdrop dim; on release it restores
  each window's previous level and `ignoresMouseEvents`. The release path must be idempotent
  (a lost release event must not leave the desktop raised), so a timer also lowers after N s.
- Default binding must not collide: `⌃⌥⌘Space` is the existing pause shortcut, so peek uses a
  different code (⌃⌥Space or a double-tap Fn via `NSEvent` tap) and reports a conflict the same
  way `install` already does.
- Acceptance: `GlobalHotKeyController` conflict test; a packaged run receives a delivered
  hot-key press/release pair and logs `peek: raised n windows` then `peek: lowered`; the visual
  check (windows actually above a maximized app) is a person's test.

### CX-07 — Drop-zone utility widgets (**M**, after interactive widgets)

- Today drops exist only in the library (`WidgetLibraryView.handleDrop`,
  `AddWidgetSheet`). Desktop windows are `ignoresMouseEvents` by default and only become
  `.foreground` with *Interactive Widgets* on.
- Slice: a `WidgetDropTarget` protocol (in `WijetiCore`) a web widget declares in `widget.json`
  (`drop: ["image", "file", "text"]`). The desktop side registers `registerForDraggedTypes`
  only for widgets that declare a target, and only in interactive mode, so unrelated desktop
  drags stay untouched (`DesktopWindow` already documents that intent).
- Ship the converters *after the plumbing*: a Quick Convert widget (image → WebP/PNG through
  `ImageSegmenter`'s existing image path) and a Shelf widget (copy files/text into a widget
  folder via `UserWidgetStore`). Neither needs new engines.
- Acceptance: `WidgetDropTargetTests` validate declared types and reject traversal; a packaged
  run with `--drop-widgets` feeds the same handler the library uses (the harness already exists
  for library drops). The real Finder drag is a person's test.

## Phase 3 — Shareable (one-file theme bundles)

### CX-08 — `.wijeti` theme bundles (**M**, after CX-01)

- A `.wijeti` file is a ZIP with a manifest at the root:
  `wijeti-theme.json` (`{ name, author, scenes: [sceneID], widgets: [folder…], wallpaper: { packId } }`),
  the `ScenePresets.json` entries it names, and optional widget folders.
- Reuse, do not fork: `WidgetArchive` validates entry names/size/timeout, and
  `WidgetImporter.importWidgets` installs folders. The bundle importer validates the manifest,
  installs widgets, then merges scenes into `WholeMacScenePresetStore.saveCustom`.
- Export: the Studio's scene row gains "Export Theme…", which writes the same manifest plus
  `exportWebCompatibleJSON()` so the file also opens in the prototype page.
- Acceptance: `ThemeBundleTests` cover a round trip (export → import → identical presets and
  widgets), a missing manifest, a traversal entry (rejected, reusing `WidgetArchive`'s checks),
  and an unknown schema version. Drag `.wijeti` onto the library and onto the app icon.

## Phase 4 — Immersive audio

### CX-09 — Audio-reactive depth and visualizer (**L**)

- Existing pieces: `MusicDockWindow` knows the track and artwork; `DepthWallpaper` renders the
  scene; `AerialCatalog` supplies the video packs. What is missing is an audio analysis source.
- Slice 1 (**M**): `WijetiCore/AudioLevelSource.swift` — an interface plus a synthetic
  implementation tests can drive, and one that reads the system audio tap only when the user opts
  in (screen/audio capture permission is a real prompt; the app's current permission story does
  not include audio capture, so this needs its own switch and copy).
- Slice 2: `DepthClockStyle` gains per-band gain (bass/mid/treble) that multiplies opacity and
  glow only — the contrast test must keep AA in the *unmodulated* state, and a gain cap keeps a
  loud passage from making text unreadable.
- Slice 3: horizon/spectrum overlay in `MusicDockWindow` (the dock already composites over the
  wallpaper).
- Acceptance: `AudioLevelSourceTests` drive the synthetic source; `NativeWidgetTests` prove the
  clock stays AA at any gain within the cap; the packaged run logs the level band; the real
  system-audio tap is a hardware/permission gate (see below).

## Sequencing and dependencies

```text
CX-01 (URL) ─┬─> CX-04 (Focus + rules)
             └─> CX-08 (.wijeti bundles)
CX-03 (context) ─┬─> CX-04
                 ├─> CX-05 (Spaces)
                 └─> CX-07 (drop targets)
CX-02 (glass) ── independent, ships any sprint
CX-06 (peek) ─── independent (Carbon + window levels)
CX-09 (audio) ── independent track, longest
```

Order: **CX-01 → CX-02 → CX-03 → CX-04 → CX-05 → CX-06 → CX-07 → CX-08 → CX-09.**
CX-01/CX-02/CX-03 land in one sprint; CX-04 and CX-05 in the next; CX-06/CX-07/CX-08 after;
CX-09 runs as a parallel track once its permission copy is agreed.

## Gates (not code in this repository)

| Item | Gate |
| --- | --- |
| Real Focus state without a Shortcut | macOS has no public Focus API; an unsupported detector needs a maintainer decision on non-public signals. |
| Liquid Glass visual proof | A macOS 26 machine. The repo's floor is macOS 15, so `NSGlassEffectView` can only be compiled behind `@available` and its look checked elsewhere. |
| Peek: "windows above a maximized app" | A person at the screen; the agent can prove the level change and the log line, not the look. |
| Real Finder drag onto a widget | A person; the `--drop-widgets` harness feeds the handler, it does not drive the Finder gesture. |
| Per-Space behaviour | A person switching Spaces, and a decision on the private `SLS*`/WindowServer route after the CX-05 spike; a stable public per-space id does not exist. |
| System-audio analysis | The audio-capture permission prompt and a maintainer decision on the wording; no fabricated level is acceptable in its place. |
| Notarized DMG / App Store | Apple Developer credentials and a release owner (WT-08 in [WIDGETTER_PARITY_PLAN.md](WIDGETTER_PARITY_PLAN.md)). |

## Test and proof conventions for every slice

- Pure logic lives in `WijetiCore` with tests in `Tests/WijetiCoreTests`; AppKit wiring is thin
  enough to read. This keeps the module boundary in `AGENTS.md` intact.
- Every slice adds its own keys to `WijetiLocalizedStrings` and all nine `.strings` tables;
  `Scripts/check_localization.py` must stay green.
- `swift build` and `swift test` green per slice; `Scripts/check-no-nag.sh`,
  `Scripts/validate-catalog.mjs` and `sync-community-widgets.mjs --check` unchanged unless a slice
  touches widgets (CX-07/CX-08) — then the catalogue is regenerated, never hand-edited.
- Packaged proof uses the existing flags (`--capture-ui`, `--snapshot-dir`,
  `--drop-widgets`, `--preview-preset`) in an isolated `HOME`; a blank or synthetic capture is
  recorded as a failure, never as proof.

## Implementation status (2026-12-05)

Phase 0, the rule engine and the sharing path are in the tree, with tests. Each row says what
landed and what did not, rather than implying the whole plan is finished.

| Slice | State | Where it lives |
| --- | --- | --- |
| CX-01 `wijeti://` | **Done** | `CFBundleURLTypes` in `Resources/Info.plist`; `WijetiURLRouter` gains `scene`, `calm` and `playback` (with round-trip tests); `WijetiMacOS/URLActionHandler.swift`; `AppDelegate.application(_:open:)` dispatches to the library, Calm Desktop and the wallpaper transport. |
| CX-02 Liquid/Clear Glass | **Done as a material variant; native 26 glass gated** | `WidgetVisualStyle.glass`, `NativeWidgetStyle.usesGlass` + rim/tint tokens, and the specular-rim surface in `NativeWidgetCanvas`. This SDK (macOS 27.2) has no glass view symbol, so the look is built from `VisualEffectView` + rim and works on the 15 floor; the macOS 26 glass API path stays a gate. |
| CX-03 `DesktopContext` | **Done** | `WijetiCore/DesktopContext.swift` (context, hour range, rule, rule set, store, driver). Hand-written rules decode leniently: a missing `apps`, `isEnabled` or `name` no longer voids the whole file. |
| CX-04 Focus/context automation | **Done** | `DesktopContextMonitor` evaluates on a 60 s timer, on app activation and on `SceneAutomationStore.didChangeNotification`, logging `automation: <rule> → “<scene>”`. Rules live in `Automations.json`. The Settings → **Automation** card lists each rule with its condition summary and scene, toggles enable, deletes, and shows copyable `wijeti://scene/…`, `calm/on`, `playback/pause` and `playback/next` links with the Shortcuts note. A toggle persists and re-evaluates the running monitor immediately. |
| CX-05 Per-Space scenes | **Map and wiring done; identifier is a guarded private provider** | `SpaceSceneMap` + store + tests; `DesktopContextMonitor.spaceChanged` applies an explicit binding on `activeSpaceDidChangeNotification`. `ActiveSpaceIDProvider` resolves `CGSGetActiveSpace` with `dlsym`; when absent it logs once and per-Space scenes stay inert. No public per-Space id exists. |
| CX-06 Peek hotkey | **Done** | `Shortcut.releaseAction` + a `kEventHotKeyReleased` handler in `GlobalHotKeys`; ⌃⌥Space in `defaultBindings`; `ScreenCoordinator.beginPeek`/`endPeek` save and restore each window's level, with `shutdown` ending a stuck peek. Visual proof above a maximized app remains a person's check. |
| CX-07 Drop-zone widgets | **Done** | `WidgetDropTarget` reads `drop: ["image","file","text"]` from a manifest. `WidgetDropDelivery` resolves the widget under the cursor to its folder/manifest, rejects a kind the widget did not declare, refuses a widget with no `drop`, flattens traversal names, caps sizes and stages files under `WidgetDrops/<widget>/…`. The page posts `{widgetID, text, files}` over the `wijetiDrop` WebKit channel; `DropWebView` also accepts the AppKit drag session for drags WebKit never turns into DOM events. Accepted payloads reach the widget as a `wijeti-drop` CustomEvent carrying the staged paths. Resolution/rejection/staging are covered by `WidgetDropDeliveryTests`. |
| CX-08 `.wijeti` bundles | **Done** | `ThemeBundleManifest`/`ThemeBundle`/`ThemeBundleArchiver`; round-trip and traversal tests; the library accepts a dropped `.wijeti` (`installThemeBundles`) and the Scene Presets rail gains **Theme…** / **Import Theme…**; `CFBundleDocumentTypes` plus a `com.wijeti.theme` export make Finder double-click an entry point. |
| CX-09 Audio-reactive depth | **Levels and gain cap done; capture not built** | `AudioLevels`, `AudioLevelSource`, `SyntheticAudioLevelSource`, capped `clockGain`, smoothing. No system-audio tap: that needs its own permission and wording decision. |

Checks used: `swift build`, `swift test` (core suites 470 tests, including
`DesktopContextTests`, `SpaceSceneMapTests`, `AudioLevelsTests`, `WidgetDropTargetTests`,
`WidgetDropDeliveryTests`, `AutomationJSONCompatibilityTests`, `ThemeBundleTests` and
`GlassSurfaceTests`; the macOS XCTest suite, including `AutomationSettingsTests`, runs in the same
command), `Scripts/check_localization.py` (318 keys, 9 locales), `Scripts/validate-catalog.mjs`,
`Scripts/check-no-nag.sh`, `plutil -lint Resources/Info.plist`.

Packaged proof for this pass (isolated `HOME`, rule written disabled, then toggled through the
Settings model exactly as the panel switch does, plus a synthetic image drop per widget folder):

```
automation: 1 rule(s) loaded
automation: Always Studio → “Studio Telemetry”
automation panel: always enabled
automation panel: always → on
drop-self-test: DropBox.widget (DropBox-widget) — staged …/WidgetDrops/DropBox.widget/…/drop-test.png
drop-self-test: Plain.widget (Plain-widget) — rejected: Plain-widget is not a drop target
```

`Automations.json` ended with `"isEnabled": true`, so the panel's write is the file the monitor
reads. The drop self-test goes through `WidgetDropDelivery`, the same object the page channel and
the AppKit drag destination call.

Packaged proof (isolated `HOME`, `--url` routes through the same handler the URL scheme uses):

```
automation: Always Studio → “Studio Telemetry”
automation: 1 rule(s) loaded
url: wijeti://calm/on → calm(true)
url: launch action wijeti://calm/on (handled)
```

`DepthWallpaper.json` then carried `"activePackID" : "window-horizon-depth"`, the pack the
Studio Telemetry scene names. The `--url <wijeti://…>` flag is the harness form: registering the
dev build with LaunchServices would take the scheme from the installed app on the user's Mac.

## Still open (needs a person or an SDK that is not here)

- **macOS 26 native glass.** This SDK (macOS 27.2) exposes no glass view symbol; the material
  variant ships instead. Revisit on a macOS 26 machine with the real API.
- **System-audio capture for CX-09.** Needs an audio tap, a permission prompt and wording the
  owner has not approved. Levels and the gain cap are done; capture is not.
- **Visual checks.** Peek above a maximized app, glass/peek appearance, VoiceOver and scrollbars.
  Not judged from logs or tests.
- **A real Finder drag onto a widget.** The AppKit destination and the DOM path are wired and the
  delivery path is exercised by the self-test, but nobody has dragged a file by hand on screen.
- **Space switching with per-Space scenes.** The binding applies on the notification; confirming
  it across real Spaces is a person's check.
- **Notarization (WT-08).** Out of scope for this pass.
