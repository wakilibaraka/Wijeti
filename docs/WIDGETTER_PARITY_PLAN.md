# Widgetter Parity Plan — Priority Issues

Derived from a feature/parity comparison with Widgetter (widgetter.com) and an analysis of Widgetter's App Store reviews (3.9★, ~1.1K ratings). Ranked by user impact and effort. Wijeti's differentiators (free/OSS, no watermark, 555-widget catalog, video/dynamic wallpapers, HUD) are assumed as strengths to preserve, not rework.

## P0 — Do first (directly answers top review complaints)

1. **First-party GPU telemetry sampler.** Widgetter's most-requested missing feature is a GPU utilization widget; neither app ships one well. Add a GPU sampler (utilization + temperature where the platform exposes it) to `SystemTelemetryProvider`, plus a widget and HUD module. Effort: medium. Files: `Sources/WijetiMacOS/System/SystemTelemetryProvider.swift`, `Sources/WijetiCore/NativeWidgets.swift`, `NativeWidgetTelemetry.swift`.

2. **No watermark / no nag overlays — keep it that way.** Widgetter's #1 complaint is a persistent, uncloseable corner watermark/ad. Wijeti is free and OSS; codify "no nag surfaces" as a product invariant and document it. Effort: trivial/docs.

3. **Robust media (Now Playing) widget.** Widgetter's music widget is reported broken (Apple Music/Spotify permission issues). Ensure Wijeti's Now Playing HUD + media widgets handle permission states and "app not running" gracefully with clear messaging and one-click permission prompts. Effort: small. Files: `Sources/WijetiMacOS/...` media probes, permissions UI.

## P1 — High value

4. **Curated theme packs.** Reviewers want more themes; Wijeti ships only 6 KatiKati presets. Add curated wallpaper+widget-layout preset packs (reusing the Aerial/wallpaper catalog). Effort: medium.

5. **Resizable Widget Library window + accessible scrollbar.** Softpedia flags Widgetter's fixed-width window and tiny scrollbar. Verify Wijeti's library window is resizable with adequate scroll affordance; fix if not. Effort: small.

6. **Internet speed widget.** Widgetter lists internet speed; confirm a first-party speed widget exists in the Network & IP category (33 widgets) and promote it. Effort: small/verify.

7. **One-time purchase / tip-jar monetization (if any).** Subscription backlash is strong ("no more subscription apps"). If monetizing, prefer one-time unlock + optional donation; never a persistent nag. Effort: policy.

## P2 — Strategic

8. **Notarization + App Store distribution.** Widgetter's biggest real advantage is trust/discoverability/auto-updates for non-technical users. Wijeti is beta/ad-hoc signed. Effort: large. Owner: release pipeline.

9. **Lower macOS floor consideration (15 → 14).** Wider audience; needs cost/benefit analysis. Effort: large/unknown.

10. **Keep local-first / no telemetry as a stated differentiator.** Widgetter collects analytics/tracking per its App Store privacy answers; Wijeti collects none. Document and surface this. Effort: trivial/docs.

## Non-goals (do not copy)

- Watermark/ad nag surfaces.
- Subscription-only gating of core widgets.
- Built-in-only widgets (Wijeti's JSX/HTML custom widgets are a strength).

## Success metrics

- GPU widget shipped and discoverable.
- Zero nag/watermark surfaces in any build.
- Notarized build available (P2).
- Theme pack count > 6.

## Per-feature checklist & effort estimates

Effort key: **S** ≤1 day, **M** 1–3 days, **L** 1–2 weeks, **XL** 2+ weeks. Estimates are engineering only (no review/release).

### P0

| # | Feature | Checklist | Est. |
|---|---|---|---|
| 1 | GPU telemetry sampler | - [x] Add `GPUSampler` to `SystemTelemetryProvider` (utilization; temperature deliberately omitted — no validated standard-user source)<br>- [x] Read only while a GPU card or HUD module is visible; unsupported Macs read `nil`, never 0<br>- [x] Native widget + HUD module + picker entry (`GPULoad.widget`)<br>- [x] Availability copy ("Unavailable on this Mac")<br>- [ ] WT-01a packaged hardware probe (Apple Silicon + Intel) | **M** |
| 2 | No nag/watermark invariant | - [x] `docs/NO_NAG_INVARIANT.md` with the full presenter inventory<br>- [x] Audit found no promotional surface<br>- [x] `Scripts/check-no-nag.sh`, run from the `Scripts/release.sh` preflight | **S** |
| 3 | Robust Now Playing widget | - [x] Five states (`playing` / `paused` / `idle` / `unavailable` / `adapterMissing`) in `WijetiCore/NowPlayingState.swift`, drawn by the card and the HUD<br>- [x] Distinct empty copy plus an inline non-blocking hint<br>- [x] Permission status stays in the Permissions pane: Automation is a user click, and transport uses MediaRemote, not Apple Events<br>- [ ] Packaged 2×3 Music/Spotify matrix | **S** |

### P1

| # | Feature | Checklist | Est. |
|---|---|---|---|
| 4 | Curated theme packs | - [x] Pack schema already existed as `WholeMacScenePreset` (wallpaper pack + phase + clock + dock theme + widget set + lock facet); no second schema was added<br>- [x] The three reference looks (Alpine Depth, Portal Window, Ambient Album) now carry their own widget sets: selecting a pack installs them through the library's importer<br>- [x] Picker surfaces: Studio → Home scene strip and the Library rail's **Scene Presets** list (both mark the active pack); the menu bar popover applies the same packs<br>- [x] Import/export JSON round-trips the pack, now including letter-spacing and depth occlusion (a test caught the loss)<br>- [ ] Aerial video wallpapers as pack backgrounds (the shipped catalogue is the Depth scene catalogue, not Aerial video; see report) | **M** |
| 5 | Resizable library window | - [x] Already `.resizable`; `AppMetrics.libraryMinimum` (780×520) pinned by `LibraryLayoutTests` against one full card column<br>- [x] Standard SwiftUI `ScrollView` throughout (no custom scrollbar)<br>- [x] VoiceOver labels/values/hints on rail buttons, gallery cards, grids and search<br>- [ ] Manual VoiceOver pass and "Show scroll bars: Always" check | **S** |
| 6 | Internet speed widget | - [x] Audit: no first-party speed preset shipped — the 33 Network & IP entries were all community widgets, and the only speed readout was a line inside System Telemetry<br>- [x] `NetworkSpeed.widget` ships natively (card + JSX fallback) with its own routing, style, size and honest "Measuring…" first tick<br>- [x] Pickable under **Network & IP**, ordered right after System, with a copy that says it measures local counters only<br>- [x] HUD module `OverlayModuleKind.network` (`↓ 1.5 MB/s  ↑ 100 KB/s`, or `—` before two samples)<br>- [ ] Onboarding/website copy mention | **S** |
| 7 | Monetization policy | - [x] `docs/FUNDING_AND_PRIVACY.md`: every feature free/unlocked, funding strictly passive<br>- [x] No persistent nag surfaces, enforced by `check-no-nag.sh` | **S** (policy) |

### P2

| # | Feature | Checklist | Est. |
|---|---|---|---|
| 8 | Notarization + App Store | - [ ] Apple Developer account + signing certs<br>- [ ] Notarized DMG build in CI<br>- [ ] App Store listing, screenshots, review<br>- [ ] Auto-update channel | **XL** |
| 9 | Lower macOS floor (15→14) | - [ ] Audit API usage for 14 compat<br>- [ ] Cost/benefit write-up; decide | **L** (unknown) |
| 10 | Local-first/no-telemetry differentiator | - [x] `docs/FUNDING_AND_PRIVACY.md` lists every outbound endpoint and separates user-installed widgets<br>- [x] README block linking both policies<br>- [ ] About/onboarding/website copy and the `nettop` trace (WT-10) | **S** |

### Sequencing

P0 (1–3) first → P1 (4–7) → P2 (8–10) as capacity allows. Items 2, 6, 7, 10 are docs/policy/verify-only and can ship in parallel with any sprint.

---

## Implementation status

Landed, with the surface that carries each one:

- **WT-01b/01c — GPU telemetry.** `gpuUtilization: Double?` and `TelemetryThresholds.gpuLevel` in
  `WijetiCore/NativeWidgetTelemetry.swift`; `GPUSampler` in `WijetiMacOS/System/
  SystemTelemetryProvider.swift` (IOKit `IOAccelerator` / `AGXAccelerator` →
  `PerformanceStatistics`) behind `read(now:includeGPU:)`; `GPULoad.widget` routed natively, drawn
  by `NativeWidgetCanvas`, listed in `Resources/presets/Catalog.json`, and selectable as a HUD
  module. Sampling is gated on a visible consumer, so a desktop with no GPU card performs no IOKit
  read at all. **Temperature is not shipped:** no validated standard-user sensor source exists, so
  the card omits it rather than printing a fabricated value.
- **WT-02a/02b — No nag.** `docs/NO_NAG_INVARIANT.md` (invariant + presenter inventory) and
  `Scripts/check-no-nag.sh`, run from the `Scripts/release.sh` preflight.
- **WT-03b — Now Playing.** `WijetiCore/NowPlayingState.swift` (five states);
  `NowPlayingProbe.adapterAvailable` and `state(maxAge:)`; distinct copy in the native card, the HUD
  line and the overlay module. Automation consent remains a click in Settings → Permissions —
  transport commands use MediaRemote, not Apple Events.
- **WT-05 — Library accessibility.** Labels/values/hints across the rail, gallery cards, both
  grids and the search field; `AppMetrics.libraryCardMinimumWidth` plus `LibraryLayoutTests` pin
  the minimum window against one full card column.
- **WT-04 — Theme packs.** The repo already had the pack schema and picker (`WholeMacScenePreset`, seven built-ins, Studio scene strip, Library rail, menu-bar popover, JSON import/export, `ScenePresets.json` persistence), so this slice did not add a parallel mechanism. What it added: the pack's **widget set is applied** when a pack is selected (`HostApp.installSceneWidgets` → the library's importer), widget sets on the three reference packs so each look is more than a wallpaper, and a fixed export/import round trip for `trackingEm` and the depth-occlusion fields. `ScenePresetPackTests` pins that every built-in pack names a wallpaper pack that actually ships, that looks and swatch colours are distinct, and that the widget sets are installable presets.
- **WT-06 — Network speed.** `NetworkSpeed.widget` ships as a first-party preset in the Network &
  IP category: native card (`NativeWidgetKind.networkSpeed`) plus the JSX fallback for mixed
  layers, drawn from `NetworkRateSampler` (a split-out interface-counter delta, so the HUD does not
  pay for a full telemetry read). The HUD gains an `OverlayModuleKind.network` line. The honest
  empty state is "Measuring…" on the first tick, and a real idle link prints `0 B/s`, not `—`.
- **WT-07 / WT-10 (documentation half).** `docs/FUNDING_AND_PRIVACY.md` with every outbound
  endpoint, the funding policy, and the boundary between Wijeti's guarantees and user-installed
  widgets; README block linking both policies.

Still open, with the gate that blocks each: **WT-01a** (packaged hardware probe), **WT-08** (Developer ID credentials + clean-machine install),
**WT-09** (availability audit before lowering the floor), **WT-10** (traffic trace and copy sync
across About, onboarding and the website).

### Defects the packaged run found (fixed)

Running the built `.app` (preset walk, installed-canvas render, HUD module) exposed four defects
that unit tests could not see. All four are fixed and covered:

1. **Native previews never appeared in the pane.** Selecting a native preset right after a web
   one left the previous page mounted: `previewReady` never flipped, so SwiftUI never re-ran
   `updateNSView`. `WidgetLibraryModel.presentPreview` now bumps `previewSurfaceGeneration` and
   the pane re-mounts on it (this also fixes card → card swaps).
2. **Native previews could not be snapshotted.** `showNative` built its hosting view with no
   frame, so `snapshot()` returned nil and `--verify-presets` wrote no PNG for any native preset.
   The host is now sized to the card, which is why the walk writes one PNG per native preset.
3. **The GPU preview never sampled the driver.** `showNative` called `liveData` without
   `includeGPU`, so the preview card could only say "Unavailable on this Mac" even on a Mac that
   reports a value. It now passes `kind.samplesGPU`.
4. **`--snapshot-dir` skipped native canvases.** `allWindows` only knows web windows, so a
   natively drawn desktop captured a blank image. `ScreenCoordinator.nativeCanvasWindows` and
   `NativeWidgetCanvasController.snapshotImage()` now write `native-<layer>-screen<N>.png`.

With WT-06 landed the packaged walk covers 23 presets; `NetworkSpeed-widget.png` renders the card,
and the desktop canvas capture shows the same card reading live bytes (`8.8 KB/s` down,
`6.6 KB/s` up while the preview walk was running).

5. **A live Network card could stay on "Measuring…" forever.** The rate sampler reset its counter
   baseline on every read, so a library preview walking the catalog (same process, same clock)
   kept re-baselining the desktop card's sampler. A read inside the minimum interval now answers
   with the last good rate and keeps the older baseline, and the sampling half is a pure
   `evaluate(totals:now:)` covered by `NetworkRateSamplerTests`.

Regression cover added: `NativeWidgetKind.requestsGPU` (only the GPU card asks), canvas data
without a GPU request carries no reading, the canvas bitmap renders, the HUD module prints
`GPU n%` or `—`, and the HUD leaves the driver alone with no GPU module.

### WT-01a record — fill this in on real hardware

```sh
ARCH=arm64 ./Scripts/build-app.sh && open build/arm64/Wijeti.app
```

| Machine | macOS | Utilization at idle | Utilization under load | Temperature shown |
| --- | --- | --- | --- | --- |
| _e.g. M2 Pro_ | _15.x_ | _<_ 5% | _Metal/video workload_ | _No (not shipped)_ |
| _e.g. Intel iGPU_ | _15.x_ | | | _No (not shipped)_ |

A configuration that reports `Unavailable on this Mac` is a legitimate result: record it, and keep
the unavailable copy rather than inventing a zero.
