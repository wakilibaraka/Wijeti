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

> **Audit (2026-12-05):** every Priority Issue row below is landed in code with a test or
explicitly deferred with its reason inline. The only open boxes are hardware-, credential- or
human-gated; none is open for lack of implementation.

### P0

| # | Feature | Checklist | Est. |
|---|---|---|---|
| 1 | GPU telemetry sampler | - [x] Add `GPUSampler` to `SystemTelemetryProvider` (utilization; temperature deliberately omitted — no validated standard-user source)<br>- [x] Read only while a GPU card or HUD module is visible; unsupported Macs read `nil`, never 0<br>- [x] Native widget + HUD module + picker entry (`GPULoad.widget`)<br>- [x] Availability copy ("Unavailable on this Mac")<br>- [x] WT-01a packaged hardware probe on Apple Silicon (Apple M3, `Mac15,12`, macOS 27.2.1): idle 60%, under a Metal compute load 94% then 92%, recorded below<br>- [ ] WT-01a Intel row (no Intel Mac available this turn) | **M** |
| 2 | No nag/watermark invariant | - [x] `docs/NO_NAG_INVARIANT.md` with the full presenter inventory<br>- [x] Audit found no promotional surface<br>- [x] `Scripts/check-no-nag.sh`, run from the `Scripts/release.sh` preflight | **S** |
| 3 | Robust Now Playing widget | - [x] Five states (`playing` / `paused` / `idle` / `unavailable` / `adapterMissing`) in `WijetiCore/NowPlayingState.swift`, drawn by the card and the HUD<br>- [x] Distinct empty copy plus an inline non-blocking hint<br>- [x] Permission status stays in the Permissions pane: Automation is a user click, and transport uses MediaRemote, not Apple Events<br>- [x] Packaged capture of the Now Playing card drawing a real bridge track (`Kala Ambeho — Bwana Asemaa`)<br>- [ ] Full 2×3 matrix: `idle` / `adapterMissing` / `unavailable` / `playing` / `paused` × Music / Spotify. A bundle copy without `mediaremote-adapter.pl` still rendered the bridge track, so adapter-missing could not be forced; it stays covered by `NowPlayingPayloadTests` only. Live `paused` and player-specific rows need a real Music/Spotify session | **S** |

### P1

| # | Feature | Checklist | Est. |
|---|---|---|---|
| 4 | Curated theme packs | - [x] Pack schema already existed as `WholeMacScenePreset` (wallpaper pack + phase + clock + dock theme + widget set + lock facet); no second schema was added<br>- [x] The three reference looks (Alpine Depth, Portal Window, Ambient Album) now carry their own widget sets: selecting a pack installs them through the library's importer<br>- [x] Picker surfaces: Studio → Home scene strip and the Library rail's **Scene Presets** list (both mark the active pack); the menu bar popover applies the same packs<br>- [x] Import/export JSON round-trips the pack, now including letter-spacing and depth occlusion (a test caught the loss)<br>- [x] The shipped scene catalogue stays the Depth catalogue with local art; Aerial video is a scene background facet (next row), not a second catalogue<br>- [x] Aerial video wallpapers as pack backgrounds — `backgroundEngine` + `SceneVideoBackground` on the same preset, applied through `HostApp`; old scenes decode as Depth (`SceneBackgroundTests`) | **M** |
| 5 | Resizable library window | - [x] Already `.resizable`; `AppMetrics.libraryMinimum` (780×520) pinned by `LibraryLayoutTests` against one full card column<br>- [x] Standard SwiftUI `ScrollView` throughout (no custom scrollbar)<br>- [x] VoiceOver labels/values/hints on rail buttons, gallery cards, grids and search<br>- [ ] Manual VoiceOver pass and "Show scroll bars: Always" check — needs a person at the machine; agent runs cannot drive VoiceOver or the user's input devices | **S** |
| 6 | Internet speed widget | - [x] Audit: no first-party speed preset shipped — the 33 Network & IP entries were all community widgets, and the only speed readout was a line inside System Telemetry<br>- [x] `NetworkSpeed.widget` ships natively (card + JSX fallback) with its own routing, style, size and honest "Measuring…" first tick<br>- [x] Pickable under **Network & IP**, ordered right after System, with a copy that says it measures local counters only<br>- [x] HUD module `OverlayModuleKind.network` (`↓ 1.5 MB/s  ↑ 100 KB/s`, or `—` before two samples)<br>- [x] Onboarding finish step names the Network Speed card and the local-first promise; there is no website in this repo, so the site copy stays out of scope | **S** |
| 7 | Monetization policy | - [x] `docs/FUNDING_AND_PRIVACY.md`: every feature free/unlocked, funding strictly passive<br>- [x] No persistent nag surfaces, enforced by `check-no-nag.sh` | **S** (policy) |

### P2

| # | Feature | Checklist | Est. |
|---|---|---|---|
| 8 | Notarization + App Store | - [x] Developer ID signing path in `build-app.sh` (hardened runtime, timestamp) and `Scripts/notarize.sh` (`notarytool submit --wait` + `stapler staple/validate`), wired into `release.sh` and checked by `verify-release.sh`<br>- [x] Auto-update channel: per-architecture Sparkle appcasts, verified against the DMGs<br>- [ ] Apple Developer account + signing certs — **deferred:** no account, certificate or notary credentials exist in this environment; the release owner must set `SIGN_IDENTITY` and one notary credential set<br>- [ ] App Store listing, screenshots, review — **deferred:** requires the Developer account and Apple's human review; not producible from the repo | **XL** |
| 9 | Lower macOS floor (15→14) | - [x] Audit API usage for 14 compat: a clean `swift build --scratch-path` with the floor at 14 compiles every target with no errors and no availability warnings<br>- [x] Cost/benefit write-up in [MACOS14_AUDIT.md](MACOS14_AUDIT.md); decision recorded there: stay on 15 until WT-08 lands and a real 14 machine can take a runtime pass | **L** (unknown) |
| 10 | Local-first/no-telemetry differentiator | - [x] `docs/FUNDING_AND_PRIVACY.md` lists every outbound endpoint and separates user-installed widgets<br>- [x] README block linking both policies<br>- [x] Settings → General gains a **Local-first** section (no account, no analytics, no telemetry); the onboarding finish step repeats the promise<br>- [x] `nettop`/`lsof` trace on the packaged app: idle install owns only loopback sockets to its bundled server; no non-loopback socket exists (recorded in `docs/FUNDING_AND_PRIVACY.md`)<br>- [x] Website copy is out of scope: this repo has no site | **S** |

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

- **WT-09 / WT-10 (evidence half).** `docs/MACOS14_AUDIT.md` records a clean macOS 14 build (no
  errors, no availability warnings) and the decision to stay on 15 until WT-08 and a real 14
  machine exist. `docs/FUNDING_AND_PRIVACY.md` gains the measured `nettop`/`lsof` trace: an idle
  packaged install owns only loopback sockets, and Settings → General now carries a **Local-first**
  section with the onboarding finish step repeating the promise.

- **WT-04 — Aerial video backgrounds.** `WholeMacScenePreset` gains a `backgroundEngine`
  (`.depth` / `.video`) and a `SceneVideoBackground` facet; `HostApp.applyScenePreset` drives
  the video engine for `.video` scenes, saves and restores the user's manual playlist, and old
  scenes decode as Depth. Depth clock/dock are not painted over video in v1. Covered by
  `SceneBackgroundTests` (model/migration) and `SceneBackgroundApplyTests`, which drives the real
  `HostApp` + controllers headlessly and proves engine switch, rate/rotation application,
  manual-playlist capture and restore, and saved-snapshot fallback. Design in
  [AERIAL_VIDEO_THEME_PACKS.md](AERIAL_VIDEO_THEME_PACKS.md).
- **WT-04 packaged run (2026-12-06).** A packaged arm64 build with isolated settings and a local
  4 s test video ran `--url-sequence "wijeti://scene/video-test,wijeti://scene/depth-test"
  --url-interval 6`. Logs: `video wallpaper: diag local:test status=1 control=2 rate=0.50 time=0.86`
  (AVPlayer loaded and advancing), then `video wallpaper: surface 1 detached/ordered out/closed`
  and `depth wallpaper: desktop window … / companion hud window … / music dock window … / ready`.
  Screenshots show the colour test pattern followed by the Depth night frame. The playback line is
  gated by `WIJETI_VIDEO_DIAGNOSTICS=1`; `--url-sequence` drives the real URL action path.

### Plan status

All agent-completable work in this plan has landed. What is left is gated by something this
repository cannot provide, so it is recorded here rather than left as an anonymous open box:

| Item | Gate |
| --- | --- |
| WT-08 notarization / App Store | Automation landed (`Scripts/notarize.sh`, called by `release.sh` and checked by `verify-release.sh`). Producing and publishing the artefacts still needs an Apple Developer account, a Developer ID certificate, notary credentials and a release owner; the App Store listing also needs Apple's review. |
| WT-09 macOS 14 floor | A real macOS 14 machine for a runtime pass (the compile audit is recorded in [MACOS14_AUDIT.md](MACOS14_AUDIT.md); the decision is to stay on 15 until then). |
| WT-05 VoiceOver + scroll-bar check | A person at the machine to run VoiceOver and change the system scroll-bar setting. |
| WT-03 live Now Playing matrix | Live Music and Spotify sessions with real playback and paused states; the state matrix itself is covered by `NowPlayingPayloadTests`. |
| WT-01a Intel GPU row | An Intel Mac. No synthetic number is recorded in its place. |

Nothing in this document is waiting on code inside this repository. New work should start from a
new plan with its own gates.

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

### New native cards packaged walk (2026-12-22)

Built `build/arm64/Wijeti.app` (v0.2.1-beta.1 build 5) and ran both packaged checks with
`--settings` and `--widgets` pointed at throwaway folders on random ports.

- **Preset walk:** `--verify-presets` walked the bundled catalog (17 presets at this revision) and
  wrote `Summary: 17/17 OK` to `preset-walk-report.txt`. The five new cards' PNGs are saved as
  `preset-flip-clock.png`, `preset-photo-frame.png`, `preset-system-telemetry.png`,
  `preset-gpu-load.png` and `preset-network-speed.png`. `--preview-preset` previews render the
  cards themselves, so these PNGs are the preview pane's own snapshots.
- **Desktop canvas:** `--snapshot-dir … --snapshot-delay 6 --exit-after-snapshot` with
  FlipClock, PhotoFrame (configured from a local JPEG), SystemTelemetry, GPULoad and NetworkSpeed
  installed captured `native-five-new-cards.png` (3312×2068, 2×). The canvas shows live values:
  GPU 48%, Network 5.8 KB/s down / 6.2 KB/s up, System Telemetry RAM 83%, CPU 92% (tick delta),
  SSD 22 GB free (important-usage availability), network row, Thermal Fair, and no dead fan row
  or top-app rows clipped. The 2 s publish loop updates CPU after the first baseline tick.

No new defects were found in the built app for these five cards.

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
| Apple M3 (`Mac15,12`), 10-core GPU | 27.2.1 | 60% (a busy desktop: the installed `Wijeti.app` and its wallpaper were already painting) | 94%, then 92%, during a 26 s Metal compute dispatch loop | No (not shipped) |
| _Intel iGPU (needs an Intel Mac)_ | | | | _No (not shipped)_ |

The load number came from the HUD's own log line (`hud: gpu module reads …`) on the packaged build,
with the stress loop in a separate process; the idle number is the same line on the same machine
with no stress running. A machine that reports `Unavailable on this Mac` is still a valid record.

A configuration that reports `Unavailable on this Mac` is a legitimate result: record it, and keep
the unavailable copy rather than inventing a zero.
