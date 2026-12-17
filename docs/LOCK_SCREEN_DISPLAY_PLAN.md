# Lock screen and display plan — landed status

Plan for the lock screen half of a whole-Mac scene and the six dead or mis-wired controls
found in the Displays and Settings surfaces. This file records what landed, what the honest
limits are, and what still needs a person on a real Mac.

## What was found

There is no `DesktopSurfaceManager` in this repo. The real surface owners are `ScreenCoordinator`
(widgets), `DepthWallpaperController` (4-layer scene), `VideoWallpaperController`, `WallpaperEngine`
(stills via `NSWorkspace`), `OverlayController`, and `LockScreenController`. Depth already handles
plug/unplug + wake and per-display scene assignment. Scene presets carried no lock-screen facet,
and there was no lock→desktop transition code.

### Dead / mis-wired controls (all fixed)

| # | Control | Problem | Fix |
|---|---|---|---|
| 1 | Settings → General → Show Welcome Tour inside the library | `WidgetLibraryView` passed `onShowOnboarding: {}` | `HostApp.onShowOnboarding`, set in `WijetiApp/main.swift`, library routes through it |
| 2 | Displays → Independent/Cloned/Mirrored/Spanned | Wrote `desktop.video.arrangement` only | Depth has its own `arrangement`; the picker binds to the active engine |
| 3 | Displays → monitor thumbnails | Selection was local state in `HomeCommandCenterView` | One shared `ScreenTopologyMonitor` in `WidgetLibraryModel`, injected into hero + displays + lock studio |
| 4 | Displays tab second monitor | Fabricated `"Studio Display 27" (Preview)` | Real `NSScreen.screens` only; on one screen a labelled preview tile that is not a drop target |
| 5 | Hero Apply to Desktop | Silent no-op when depth was already on | Re-applies the active scene when it is already enabled |
| 6 | Tray Play / Pause Wallpaper | With depth active it tore the scene down | Tray names the item Turn Scene On/Off for depth; pause is kept for video |

## Honest limits (drive the design)

- macOS does not let a third-party app own `loginwindow`. Wijeti's existing technique — a
  `canBecomeVisibleWithoutLogin` panel pinned into a private SkyLight space, **cards only** — stays.
- "Lock screen wallpaper" means: write the active scene's base frame to the macOS desktop picture
  via `NSWorkspace.setDesktopImageURL` (the same path `WallpaperEngine` uses). The native lock
  screen shows that exact picture, with Wijeti's cards over it. After unlock the desktop surface
  paints the same frame, so the seam is invisible.
- There is no real video-in-mask Portal renderer. The three archetypes are named combinations of
  existing engines and card styles, not a new renderer.
- There are no per-widget surface styles on desktop widgets, no change to the Node server, and no
  screenshot or end-to-end test suites.

## Status (2026-12-17)

Landed in `72ad42f` on `main`, and closed out on `feat/lock-screen-plan-closeout`:

| Slice | State | Where it lives |
|---|---|---|
| Phase 0 — theme spine | **Done** | `LockScreen/LockScreenWidget.swift` (`LockScreenCardStyle` `.borderless`/`.frosted`/`.obsidian`), `LockScreen/LockScreenThemeFacet.swift` (`widgets`, `layout`, `cardStyle`, `cardStyles`, `matchesSystemWallpaper`, `archetype`), `WholeMacScenePreset` optional `lock:` + `decodeFlexible` + unchanged `exportWebCompatibleJSON`, built-in `alpine-depth`, `portal-window`, `ambient-album` |
| Lock surface styles | **Done** | `LockScreenController` settings `cardStyle`/`cardStyles`/`matchesSystemWallpaper`, `apply(_ facet:)`, `themeFacet`; `LockScreenSurface` per-card style variants |
| Desktop picture sync | **Done** | `Wallpaper/SceneWallpaperSync.swift`; decisions extracted to `WijetiCore/Wallpaper/SceneWallpaperBookkeeping.swift` with tests in `SceneWallpaperBookkeepingTests` (capture-first-wins, restore-on-off, still-picture takeover, display removal, partial scene removal) |
| Unlock reveal | **Done (Depth only)** | `LockToDesktopChoreography` (`standard`, stages, `isFinished`), `LockToDesktopTransitionController` (listens to `com.apple.screenIsUnlocked`, drives `DepthWallpaperController.setArrival`), preview in `LockToDesktopPreviewView` shown from Home and Lock Studio |
| `matchesSystemWallpaper` default | **Settled** | Facet = scene's intent, `LockScreenSettings` = user's copy; both default to `false` at the declaration and on decode. Built-in archetypes opt in explicitly with `true`. Applying a facet copies the value into settings. |
| Discoverability where scenes apply | **Done** | Home hero card beside the scene strip: "Lock wallpaper matches desktop picture" switch (same setting as Lock Studio → Lock wallpaper); Scene Presets rail in the library tells where the switch is |
| Honest limits beside the choreography | **Done** | Doc comment on `LockToDesktopChoreography` lists all five limits |

### Verification used

- `swift build`
- `swift test` (includes `SceneWallpaperBookkeepingTests`, `LockScreenThemeFacetTests`,
  `LockScreenSettingsTests`)
- `python3 Scripts/check_localization.py`

### Manual gate — needs a person on a real Mac

These cannot be checked from tests or logs and are not claimed as verified:

- Lock the real Mac with a Depth scene active and confirm the native lock screen shows the scene's
  picture with Wijeti's cards over it, then unlock and watch the reveal.
- In Lock Studio, try Borderless / Frosted / Obsidian and a per-card override, and play
  Lock → Desktop preview.
- On Displays, drag a scene onto a real monitor, switch Independent/Cloned/Mirrored/Spanned with a
  scene active, and check the on-screen result.
- Settings → General → Show Welcome Tour from inside the library (the standalone Preferences window
  already worked).
- Tray: with depth active, "Turn Scene Off" / "Turn Scene On"; with video active, "Pause
  Wallpaper" / "Resume Wallpaper".
