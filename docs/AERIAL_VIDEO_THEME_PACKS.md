# Aerial video as theme-pack backgrounds — design plan

Status: **implemented.** Extends the Widgetter parity work (WT-04) so a Whole-Mac Scene Preset
can name a live video background, not only a Depth pack.

Landed: `SceneBackgroundEngine` + `SceneVideoBackground` on `WholeMacScenePreset` (tolerant
Codable, old scenes decode as `.depth`), the `.video` branch in `HostApp.applyScenePreset`, the
video facet captured by save/export, and `SceneBackgroundTests`. Decisions taken: the Depth
clock/dock are not painted over video in v1, and the user's manual video playlist is restored
when a Depth scene takes the background back.

## Problem

`WholeMacScenePreset` carries a single `packId`, which is always a Depth pack, and
`HostApp.applyScenePreset(_:)` calls `deactivateOtherWallpaperEngines(except: .depth)` before
writing depth settings. Live video lives in a separate `DesktopVideoSettings` store and
`VideoWallpaperController`. The two engines are mutually exclusive, so a scene cannot currently
name a video — selecting a pack always switches the desktop to Depth.

## Combined scene model

Extend the existing preset rather than adding a parallel one, so there stays one `Codable`, one
`ScenePresets.json`, one picker and one import/export path.

```swift
public enum SceneBackgroundEngine: String, Codable, Sendable { case depth, video }

public struct SceneVideoBackground: Codable, Equatable, Sendable {
    public var videoID: String                  // Aerial catalogue id (stable key)
    public var url: URL                         // snapshot URL, used if the id is gone
    public var title: String
    public var pack: String?                    // Aerial manifest/pack label
    public var timeOfDay: WallpaperPhase?       // from the catalogue entry
    public var source: WallpaperVideo.Source    // aerial / local / live
    public var playbackRate: Double?            // nil = keep the current video setting
    public var rotation: Int?                   // nil = keep the current setting
}

// WholeMacScenePreset gains:
public var backgroundEngine: SceneBackgroundEngine   // default .depth
public var video: SceneVideoBackground?              // required when engine == .video
public var schemaVersion: Int                        // default 1
```

Rules:

- `backgroundEngine == .depth` → the existing `packId` / `phaseMode` path is unchanged.
- `.video` → `video` is required; `packId` is kept as a harmless fallback so older readers and
  the web prototype do not break.
- The clock (`clock`) and dock (`dockTheme`) are Depth-rendered facets today. In v1 a video scene
  stores them but does not paint them; see the first open decision.
- `installedWidgetIDs` and `lock` are engine-agnostic and behave identically.

## Schema and migration

- **Decode:** `backgroundEngine` absent → `.depth`; absent but `video` present → infer `.video`.
  A `.video` scene whose `video` is missing downgrades to `.depth` with a logged warning rather
  than failing the whole preset.
- **No renames:** `packId` stays required, so every built-in and every saved
  `ScenePresets.json` decodes unchanged. Migration is lazy — no file rewrite.
- `decodeFlexible(from:)` and `exportWebCompatibleJSON()` carry the new keys; unknown keys stay
  ignored, so `wijeti-v5.html` keeps working and simply ignores `video`.
- `saveCurrentScenePreset()` records the engine and video from whichever controller is active
  (`host.videoWallpaper` current item, or `desktopPicture.depth`).
- `schemaVersion` gives a future migration a hook; v1 never rewrites a file.

## Apply path

`HostApp.applyScenePreset(_:)` branches on the engine; the lock facet and
`installSceneWidgets` stay shared (they do not depend on the background).

```swift
switch preset.backgroundEngine {
case .depth:
    // current implementation, unchanged
case .video:
    deactivateOtherWallpaperEngines(except: .video)
    guard let resolved = resolveVideo(preset.video) else { report; return }
    videoWallpaper.update {
        $0.isEnabled = true
        $0.playlist = [resolved]                    // scene owns the background
        $0.playbackRate = preset.video?.playbackRate ?? $0.playbackRate
        $0.rotation = preset.video?.rotation ?? $0.rotation
    }
}
```

- `resolveVideo`: prefer the current Aerial catalogue entry by `videoID`, fall back to the stored
  `url`, and if neither resolves keep the previous background and surface a toast — never a blank
  desktop.
- **Playlist semantics:** a video scene replaces the active playlist. The user's prior manual
  playlist is saved and restored when a non-video scene is applied, so applying a pack does not
  destroy their library.
- `applyScenePreset(_:to:)` stays depth-only until video supports per-display scene assignment.

## Risks

1. **Engine exclusivity.** Both apply paths call `deactivateOtherWallpaperEngines`; a branch plus
   tests must guarantee switching scenes never leaves two engines painting.
2. **Clock/dock are Depth-only.** A video scene currently loses them. Either accept for v1 or
   render clock/dock through the overlay; needs a product decision.
3. **Aerial manifest drift.** Ids and URLs change between packs. Store both and resolve
   defensively, as `resolveVideo` above.
4. **Streaming and guards.** Video is heavier and is paused by thermal/battery/low-power guards,
   which can read as "the scene did not apply". Surface the pause state; keep current guard
   defaults.
5. **Cache dependency.** `playbackSource == .cache` needs a downloaded file. Applying a scene must
   not block on a download: start streaming and upgrade to the cache copy when it exists.
6. **Export compatibility.** `wijeti-v5.html` ignores `video` and would render the depth half of a
   video scene. Acceptable, documented.
7. **Testability.** AVPlayer surfaces cannot run in unit tests. Keep decoding/mapping pure and
   gate real playback to a packaged manual pass.
8. **Storage.** A scene stores only id + URL, so `ScenePresets.json` stays small; cap any
   imported metadata.

## Acceptance

- `SceneBackgroundTests`: old JSON decodes; engine inferred from `video`; missing video downgrades;
  export/import round-trips.
- `HostApp` apply-path test with injected fake controllers (no painting) asserting exactly one
  engine is active.
- Packaged manual pass: apply depth scene → video scene → depth scene; confirm one engine at a
  time, widgets and lock facet apply, guards behave.
- No change to depth-only presets or built-in packs.

## Open decisions

- Render the Depth clock/dock over video, or drop them in video scenes for v1?
- Restore the user's manual video playlist when leaving a video scene? (Recommended: yes.)
- Per-display video scenes: deferred.
