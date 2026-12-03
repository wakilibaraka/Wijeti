# Wijeti Audit Remediation Plan (Phased & Slice-by-Slice)

> **Handoff-ready runbook.** Any agent resuming this work in a fresh session should read **How to Resume**, pick the first unchecked slice (`[ ]`), apply the smallest complete change (**Ponytail mode: full**), run that slice's verification commands, mark the slice `[x]`, and stop cleanly if blocked.

## Goal Description

Fix all **20 primary findings** and **24 smaller verified findings** from the whole-repo `/ponytail-audit` of `/Users/baraka/Wijeti` across Swift (`WijetiCore`, `WijetiMacOS`, `WijetiApp`, `SnapGen`), the embedded Node.js widget server (`server/`), and build/release/catalog scripts (`Scripts/`).

Every slice follows **Ponytail (`full`)**:
- Smallest complete diff that fixes the root cause across all callers, tests, and fixtures.
- Reuse existing patterns and platform APIs; no speculative abstractions, config knobs, or wrappers.
- Every non-trivial fix (branch, loop, parser, security, hardware struct, persistence) leaves **one focused test**.
- Deletion beats addition; never cut security, validation at trust boundaries, or data-loss protection.

---

## How to Resume (For Any Continuing Agent)

1. **Repository root:** `/Users/baraka/Wijeti` (canonical; never edit stale copies).
2. **Baseline verification commands:**
   ```sh
   swift test
   npm --prefix server run test-local
   python3 Scripts/check_localization.py
   node Scripts/validate-catalog.mjs
   bash -n Scripts/build-app.sh Scripts/build-runtime.sh Scripts/make-dmg.sh Scripts/make-appcast.sh Scripts/release.sh Scripts/verify-release.sh
   ```
3. **Rule for Node server changes:** Whenever any file under `server/` changes, rebuild `server/release/` via `./Scripts/build-runtime.sh` (only after Slice 4.1 fixes `build-runtime.sh`, or with `npm --prefix server run release`) before testing `Wijeti.app`.
4. **Rule for `WijetiBridge.swift`:** `Sources/WijetiCore/WijetiBridge.swift` is mirrored verbatim in KatiKati (`Vendor/WijetiBridge/WijetiBridge.swift`). Note any edits to it in the final summary so KatiKati stays hash-identical.
5. **Rule for `catalog/` and `media/thumbs/`:** Never hand-edit generated catalog JSON; regenerate via `bun Scripts/sync-community-widgets.mjs` and verify with `node Scripts/validate-catalog.mjs`.
6. **Updating this file:** As each slice lands and passes verification, change `- [ ]` to `- [x]` in `plans/audit-remediation-plan.md` and record the commit SHA or date beside it.

---

## User Review Required

> [!IMPORTANT]
> **1. Node server auth token vs. `cors-anywhere` (Slice 1.1):** Locking `POST /run/` and WebSocket upgrades behind a per-launch 256-bit `WIJETI_AUTH_TOKEN` (passed via env var + injected `window.__WIJETI_TOKEN__`) blocks local privilege escalation without breaking any existing widgets. We intentionally leave `cors-anywhere` on `port + 1` enforcing `originWhitelist` only (no custom header), because third-party community widgets call `http://127.0.0.1:41417/<url>` directly without knowledge of Wijeti's token. Confirm if you also want `cors-anywhere` gated (which would require injecting a `fetch`/`XMLHttpRequest` shim into WebViews).

> [!IMPORTANT]
> **2. `WidgetImporter` ID migration (Slice 2.2):** Fixing `WidgetImporter.importWidgets(at:)` and `removeWidget(named:)` to return the server's real entry-file widget ID (`Clock-widget-index-coffee` instead of `Clock-widget`) requires updating 3 assertions in `Tests/WijetiCoreTests/PresetCatalogTests.swift:309, 320, 367` that currently assert the mismatched folder IDs.

> [!WARNING]
> **3. Deleting 219 unused localization keys (Slice 6.1):** `Resources/WijetiLocalizedStrings.lproj/*.strings` currently has 285 keys across 9 locales, of which 219 have zero references in `Sources/` or `Tests/`. Deleting them removes ~2,200 dead lines and shrinks `check_localization.py` to 66 active keys. Confirm whether to **delete** them in Phase 6 or **keep** them if upcoming UI work already plans to use them.

> [!CAUTION]
> **4. Immediate operational hazards until fixed:**
> - Do **not** run `Scripts/verify-release.sh --published` until **Slice 4.1** (it overwrites local DMGs in `dist/`).
> - Do **not** run `swift run SnapGen --native-widgets ...` without an isolated `HOME` until **Slice 4.2** (it overwrites `~/Library/Application Support/KatiKatiWijetiBridge/katikati-state.json`).

---

## Execution Roadmap

```mermaid
flowchart LR
    P1["Phase 1: Security & Safety<br/>(Slices 1.1–1.4)"]
    P2["Phase 2: Daily-Use Bugs<br/>(Slices 2.1–2.6)"]
    P3["Phase 3: Perf & Node Server<br/>(Slices 3.1–3.3)"]
    P4["Phase 4: Release, Catalog & CI<br/>(Slices 4.1–4.2)"]
    P5["Phase 5: 24 Smaller Findings<br/>(Slices 5.1–5.3)"]
    P6["Phase 6: Lean Cleanup<br/>(Slices 6.1–6.3)"]

    P1 --> P2 --> P3 --> P4 --> P5 --> P6
```

### Progress Tracker

- [x] **Slice 1.1:** Node server per-launch auth token & disconnect kill (#1) *(2026-12-03)*
- [x] **Slice 1.2:** Safe imports, zip guards, `.html` escaping & URL/path validation (#2, #3, S2, S3, S22) *(2026-12-03)*
- [x] **Slice 1.3:** Catalog risk classifier & inspector badge tone (#14) *(2026-12-03)*
- [x] **Slice 1.4:** Child-process PID registration race & Carbon hotkey `deinit` (S1, S24) *(2026-12-03)*
- [x] **Slice 2.1:** `AppDelegate` strong retention & WebView CSS injection (#4, #5) *(2026-12-03)*
- [x] **Slice 2.2:** Widget ID alignment for install, unhide, reveal & remove (#6) *(2026-12-03)*
- [x] **Slice 2.3:** `NowPlayingProbe` pipe deadlock & `FanSpeedReader` 80-byte SMC struct (#7, #8) *(2026-12-03)*
- [x] **Slice 2.4:** Wallpaper correctness: HEIC guards, mirroring, crossfade race, paused reload & mutual exclusion (#9, #10, S19) *(2026-12-03)*
- [x] **Slice 2.5:** Resource leaks, quit teardown, headless-screen crash & `GeolocationBridge` (#11, S27) *(2026-12-03)*
- [x] **Slice 2.6:** Bundle, normalize & cache localization in `Wijeti.app` (#12) *(2026-12-03)*
- [x] **Slice 3.1:** `MenuBarWeatherProvider` offline backoff & `inFlight` guard (#15) *(2026-12-03)*
- [x] **Slice 3.2:** Off-main-thread image/CoreImage work & timer throttling (#16, S21) *(2026-12-03)*
- [x] **Slice 3.3:** Node server atomic settings write, safe `WidgetBundler.get`, reducer & watcher fixes (#17, S30) *(2026-12-03)*
- [x] **Slice 4.1:** Release & packaging scripts (`verify-release.sh`, `release.sh`, `make-appcast.sh`, `build-runtime.sh`, `build-app.sh`) (#13, #18, S29) *(2026-12-03)*
- [x] **Slice 4.2:** Catalog sync determinism, `SnapGen` fixes & CI Node test job (#19, S28, S29) *(2026-12-03)*
- [x] **Slice 5.1:** Core supervision, video cache quota, bridge permissions & `HostSocket` safety (S4, S5, S8, S13, S14, S15) *(2026-12-03)*
- [x] **Slice 5.2:** Wallpaper math (`SolarCalculator`, DST), atomic HEIC export & resilient JSON decoding (S6, S7, S10, S11, S12, S16) *(2026-12-03)*
- [x] **Slice 5.3:** Studio/Pane UX bugs, stale `NSScreen`, `PermissionProbe`, `WidgetLayoutEditor` & `LockScreen` polish (S9, S17, S18, S20, S23, S25, S26) *(2026-12-03)*
- [x] **Slice 6.1:** Delete confirmed dead code & ignore scratch folders (#20) *(2026-12-03)*
- [x] **Slice 6.2:** Consolidate duplicated platform & script helpers (#20) *(2026-12-03)*
- [x] **Slice 6.3:** Split `DesktopPicturePane.swift` by wallpaper engine (#20) *(2026-12-03)*

---

## Inventory of the 24+ Smaller Verified Findings (Cross-Reference)

Every smaller finding omitted from the top-20 audit report is tracked below and mapped to its slice:

| ID | File & Lines | Finding | Target Slice |
|---|---|---|---|
| S1 | `Sources/WijetiMacOS/AppKitProcessLauncher.swift:23-26, 93-96` | Fast child exit unregisters before `register(pid)` runs → stale PID later `SIGKILL`ed if recycled | Slice 1.4 |
| S2 | `Sources/WijetiCore/Wallpaper/AerialCatalog.swift:191-198`, `VideoCacheManager.swift:48-61` | Unvalidated URL schemes (`file://` copied into cache) + non-atomic move + temp file leak | Slice 1.2 |
| S3 | `Sources/WijetiCore/WidgetImporter.swift:274-278` | Dropped widget folders copy symlinks without rejecting them (unlike `.zip`) | Slice 1.2 |
| S4 | `Sources/WijetiCore/ServerSupervisor.swift:123-133, 208-212` | Missing `generation` guard on `onOutput` and scheduled restart callbacks | Slice 5.1 |
| S5 | `Sources/WijetiCore/Wallpaper/VideoCacheManager.swift:25-36, 142-155, 169-172` | `evictions` wipes whole cache when `incoming > quota`; no post-download eviction; unlocked `quotaBytes` | Slice 5.1 |
| S6 | `Sources/WijetiCore/Wallpaper/SolarCalculator.swift:83-134` | UTC+13/+14 negative-longitude +24h shift, DST 1h shift, infinite loop on `sampleInterval <= 0` | Slice 5.2 |
| S7 | `Sources/WijetiCore/Wallpaper/DesktopVideo.swift:98-117`, `DepthWallpaper.swift:565` | Unknown enum raw value fails decoding and wipes entire settings JSON | Slice 5.2 |
| S8 | `Sources/WijetiCore/WijetiBridge.swift:678-690`, `BridgeHost.swift:20-31, 58-83` | World-readable `0644` window before `chmod 0600` + unsynchronized `BridgeHost` RMW | Slice 5.1 |
| S9 | `Sources/WijetiMacOS/PermissionProbe.swift:209-215` | Temporary `EKEventStore()`/`CNContactStore()` deallocated before async TCC prompts complete | Slice 5.3 |
| S10 | `Sources/WijetiCore/Wallpaper/DynamicHeicEncoder.swift:141-168` | Non-atomic delete-then-move + leaked temp file on mid-loop failure | Slice 5.2 |
| S11 | `Sources/WijetiCore/Wallpaper/DesktopVideo.swift:213-236` | `DisplayTopology.slice` returns non-nil slice for unknown display | Slice 5.2 |
| S12 | `Sources/WijetiCore/Wallpaper/AerialCatalog.swift:239-254` | `LocalVideoLibrary.videos(in:)` treats subdirectories named `*.mov` as videos | Slice 5.2 |
| S13 | `Sources/WijetiCore/WijetiBridge.swift:590-604` | `BridgeArbitration.owner` reports `.conflict` when Wijeti is stopped (sync KatiKati copy) | Slice 5.1 |
| S14 | `Sources/WijetiMacOS/AppKitProcessLauncher.swift:61-81`, `ServerEventParser.swift:20-31` | Unbounded partial-line buffer + O(n²) tail string slicing | Slice 5.1 |
| S15 | `Sources/WijetiMacOS/HostSocket.swift:14-59` | `NSInvalidArgumentException` crash on non-JSON values + missing `deinit` | Slice 5.1 |
| S16 | `Sources/WijetiCore/Wallpaper/DepthWallpaper.swift:344-350`, `UserWidgetStore.swift:34-46` | DST 1h drift in `nextTransitionDate`; corrupt `UserWidgets.json` wiped without `.bak` | Slice 5.2 |
| S17 | `Sources/WijetiMacOS/Wallpaper/DesktopPicturePane.swift:587-616, 831, 841, 1155-1180` | Live Feed "Minutes" stored as seconds (`0 min`); Play button fails on guard-pause; `<60s` shows `"0 min"` | Slice 5.3 |
| S18 | `Sources/WijetiMacOS/ScreenCoordinator.swift:804-809` | `warnedWebFrames` keyed by screen index only (foreground clobbers background) | Slice 5.3 |
| S19 | `Sources/WijetiMacOS/Wallpaper/VideoWallpaperSurface.swift:96, 135-143, 162` | Paused video reloads & plays 0.5s on every Space change; post-teardown `slots[activeSlot]` crash | Slice 2.4 |
| S20 | `VideoWallpaperSurface.swift:11`, `DepthWallpaperSurface.swift:14`, `MusicDockWindow.swift:11`, `DepthCompanionWindow.swift:19` | Stale `NSScreen` cached across display resolution/arrangement changes | Slice 5.3 |
| S21 | `VideoWallpaperController.swift:258`, `DepthWallpaperController.swift:514-525`, `MusicDockWindow.swift:389`, `OverlayController.swift:57-298` | Wasteful 2s/3s/20s timers, HUD Location caption empty when Library closed, 1 Hz `DateFormatter` alloc, uncached artwork decode | Slice 3.2 |
| S22 | `WidgetWebViewController.swift:37, 244-258, 284-288`, `WidgetPreviewController.swift:76, 227` | `escapeForJavaScript` misses newlines; unrestricted iframe schemes (`file://`); unvalidated `preset.id` path | Slice 1.2 |
| S23 | `LockScreenController.swift:155, 303-313`, `ImageSegmenter.swift:57` | Duplicate `NowPlayingProbe`; `NSHostingView` recreated every 20s; `precondition` crash on 1px mask mismatch | Slice 5.3 |
| S24 | `Sources/WijetiMacOS/GlobalHotKeys.swift:84-91, 107-111` | Use-after-free risk in Carbon hotkey handler (no `deinit` calling `uninstall()`) | Slice 1.4 |
| S25 | `WidgetLibraryWindow.swift:419`, `RightContextualInspectorView.swift:430-436`, `TrayMenuController.swift:597-631` | Disconnected Studio "Calm" toggle; placebo "Screen Anchor" grid; stale Desktop Widgets submenu checkmark | Slice 5.3 |
| S26 | `Sources/WijetiMacOS/WidgetLayoutEditor.swift:533-588` | Click-to-select pushes no-op undo entry; corner resize past screen edge desyncs `contentScale` | Slice 5.3 |
| S27 | `Sources/WijetiMacOS/GeolocationBridge.swift:35-79, 143-161` | Dead WebViews leak location updates forever; `didFailWithError` never calls JS `onErr` | Slice 2.5 |
| S28 | `Sources/SnapGen/SnapGenMain.swift:35-38`, `NativeProof.swift:31-59` | Wrong `#filePath` depth (0 presets loaded); overwrites live user KatiKati bridge state | Slice 4.2 |
| S29 | `Scripts/release.sh:89, 106-111`, `verify-release.sh:32-37`, `sync-community-widgets.mjs:1017-1142` | `--dry-run` aborts; preflight misses staged changes; verify-release passes on 0 DMGs; non-deterministic `usedIds` + bogus hosted `screenshotSource` | Slices 4.1 & 4.2 |
| S30 | `server/src/reducer.js:114-135`, `directory_watcher.coffee:47-50`, `app.coffee:42-44` | Undefined settings crash in `SCREEN_SELECTED`/`DESELECTED`; `foundPaths` never deleted + prefix collision without `/`; relative symlink broken | Slice 3.3 |

---

## Proposed Changes

### Phase 1 — Trust Boundaries, Security & Safety Rails

#### Slice 1.1: Node server per-launch auth token & disconnect cleanup (Finding #1)
- **[MODIFY] `Sources/WijetiCore/ServerSupervisor.swift` (L3–11, L75–120):** Add `public var environment: [String: String] = [:]` to `ServerLaunchRequest` and `ServerSupervisor.init` so secrets are never exposed in `ps aux` argv.
- **[MODIFY] `Sources/WijetiMacOS/AppKitProcessLauncher.swift` (L87–97):** Merge `request.environment` into `ProcessInfo.processInfo.environment` when non-empty.
- **[MODIFY] `Sources/WijetiMacOS/HostApp.swift` (L165–180) & `Sources/WijetiMacOS/WidgetPreviewController.swift` (L61–63, L162–185):** Generate one 32-byte random hex token (`SecRandomCopyBytes`) per server instance; pass via `environment: ["WIJETI_AUTH_TOKEN": token]`, pass into `HostSocket.open(url:authToken:)` and `WidgetWebViewController(argvPath:authToken:)`.
- **[MODIFY] `Sources/WijetiMacOS/HostSocket.swift` (L23–72) & `Sources/WijetiMacOS/WidgetWebViewController.swift` (L20–41):** `HostSocket` sets `X-Wijeti-Token` header; `WidgetWebViewController` injects `window.__WIJETI_TOKEN__ = <json>;` at `.atDocumentStart`.
- **[MODIFY] `server/server.coffee`, `server/src/app.coffee`, `server/src/command_server.coffee`, `server/src/runShellCommand.js`, `server/src/SharedSocket.js`, `server/client.coffee`:**
  - Read `authToken = options.authToken ? process.env.WIJETI_AUTH_TOKEN ? ''`.
  - When `authToken` is non-empty, verify `X-Wijeti-Token` header on `POST /run/` and `X-Wijeti-Token` header or `?token=` query param in `MessageBus` `verifyClient` using `crypto.timingSafeEqual`.
  - Pass token from `SharedSocket.js` (internal server socket), `client.coffee` (browser WebSocket), and `runShellCommand.js` (`POST /run/`).
  - In `command_server.coffee`: add `shell.stdin.on('error', ->)`, register stdout/stderr/error/close listeners before `req.on('end')`, and kill `shell` on `res.on('close')` if `!res.writableEnded`.
- **Verify:** Add test in `server/spec/backend/command_server_spec.js` (403 without token, 200 with token); run `npm --prefix server run test-local && swift test`.

#### Slice 1.2: Safe imports, zip guards, `.html` escaping & URL/path validation (Findings #2, #3 + S2, S3, S22)
- **[MODIFY] `Sources/WijetiCore/Wallpaper/DepthWallpaper.swift` (L652–709):** Reject empty, `.`, `..`, `/`, `\0` pack IDs in `DepthCustomPackStore` and verify `canonicalPathURL` stays under `root.canonicalPathURL`; in `copyReplacing`, compare `canonicalPathURL` and write via temp copy + `replaceItemAt`.
- **[MODIFY] `Sources/WijetiCore/WidgetArchive.swift` (L65–207):** Keep `stderr` separate from `stdout` in `run(_:)`; fail closed if `unzip -Z -l` or `unzip -l` returns non-zero or unparseable byte total; cap buffered output; detach `readabilityHandler` before draining EOF; `SIGKILL` + `waitUntilExit()` on timeout; delete `scratchDirectory` on error; compute relative symlink paths via `canonicalPathURL`.
- **[MODIFY] `Sources/WijetiCore/WidgetImporter.swift` (L146–151, L274–284):** Strip `\r`, `\n`, `\u{2028}`, `\u{2029}`, and `*/` in `htmlWrapperSource`; reject dropped folders containing symlinks.
- **[MODIFY] `Sources/WijetiCore/Wallpaper/AerialCatalog.swift` (L191–198) & `VideoCacheManager.swift` (L48–61):** Restrict URLs to `http`/`https`; remove `temporary` on failure; replace destination atomically via `replaceItemAt`.
- **[MODIFY] `Sources/WijetiMacOS/WidgetWebViewController.swift` (L35–41, L244–258, L284–288) & `WidgetPreviewController.swift` (L76–82):** JSON-encode `argvPath`; restrict iframe navigations to `http`/`https`/`about`/`data`/`blob`; verify `preset.id` stays inside `presetsDirectory.canonicalPathURL`.
- **Verify:** Add tests in `WidgetArchiveTests.swift`, `UserWidgetTests.swift`, `DepthWallpaperTests.swift`, `DesktopVideoTests.swift`; run `swift test`.

#### Slice 1.3: Catalog risk classifier & inspector badge tone (Finding #14)
- **[MODIFY] `Scripts/sync-community-widgets.mjs` (L53–64, L528–545):** Remove `python`, `python3`, `node`, `perl`, `ruby`, `php`, `swift`, `git`, `brew`, `open`, `defaults` from `READ_ONLY_COMMANDS`; classify output redirects (`>`, `>>`) and command substitution (`$(`, backticks) as `"unclassified"`.
- **[MODIFY] `Sources/WijetiMacOS/RightContextualInspectorView.swift` (L418–419):** Map `"destructive"` → `.negative`, `"read-only"`/`"none"` → `.positive`, `"network"`/`"unclassified"`/default → `.warning`.
- **[MODIFY] `Scripts/validate-catalog.mjs` (L81):** Disallow `commandKind === 'none'` when `w.command` is non-empty.
- **Verify:** Run `bun Scripts/sync-community-widgets.mjs`, `node Scripts/validate-catalog.mjs`, `swift test`.

#### Slice 1.4: Child-process PID race & Carbon hotkey `deinit` (S1, S24)
- **[MODIFY] `Sources/WijetiMacOS/AppKitProcessLauncher.swift` (L14–98):** Synchronize `ChildProcessRegistry` register/unregister with an `NSLock` + `terminated` flag on `AppKitProcessHandle` so a fast-exiting child can never leave a stale PID registered.
- **[MODIFY] `Sources/WijetiMacOS/GlobalHotKeys.swift` (L70–92):** Add `deinit` cleanup for `refs` and `handler` so Carbon never calls into a freed `Unmanaged` pointer.
- **Verify:** Add fast-exit child test in `Tests/WijetiMacOSTests/`; run `swift test`.

---

### Phase 2 — Core Daily-Use Runtime Bugs

#### Slice 2.1: `AppDelegate` strong retention & WebView CSS injection (Findings #4, #5)
- **[MODIFY] `Sources/WijetiApp/main.swift` (L901–905):** Bind `let delegate = MainActor.assumeIsolated { AppDelegate(options: options) }`, set `application.delegate = delegate`, and run `withExtendedLifetime(delegate) { application.run() }`.
- **[MODIFY] `Sources/WijetiMacOS/WidgetWebViewController.swift` (L45–49):** Replace raw CSS string in `WKUserScript` with valid JS that appends a `<style>` element with the transparent/no-scrollbar rules.
- **Verify:** Add `JavaScriptCore` (`JSContext`) syntax test for all `WidgetWebViewController` user scripts in `WijetiMacOSTests`; run `swift test`.

#### Slice 2.2: Widget ID alignment for install, unhide, reveal & remove (Finding #6)
- **[MODIFY] `Sources/WijetiCore/WidgetImporter.swift` (L232–254):** Derive `result.installed` and `removeWidget(named:)` return IDs from the entry file inside `destination` (matching `server/src/resolveWidget.js`), and allow `removeWidget(named:)` to delete loose `.jsx`/`.js`/`.coffee` files (such as `GettingStarted.jsx`).
- **[MODIFY] `Sources/WijetiMacOS/WidgetLibraryWindow.swift` (L1446–1508):** Use `widget.folder` in `revealOnDisk(_:)` and `remove(_:)`, deleting `folderName(forServerID:)`.
- **[MODIFY] `Tests/WijetiCoreTests/PresetCatalogTests.swift` (L309, L320, L367):** Update expected server IDs (`Clock-widget-index-coffee`, `clock-jsx-clock-jsx`, `Top-widget-index-coffee`), and add tests for removing both a `.widget` folder and loose `GettingStarted.jsx`.
- **Verify:** `swift test`.

#### Slice 2.3: Hardware & media probes (`NowPlayingProbe` & `FanSpeedReader`) (Findings #7, #8)
- **[MODIFY] `Sources/WijetiMacOS/LockScreen/NowPlayingProbe.swift` (L142–176):** Set `terminationHandler` before `process.run()`; drain `pipe.fileHandleForReading` on a background queue concurrently with the timeout wait so >64 KB base64 artwork never deadlocks.
- **[MODIFY] `Sources/WijetiMacOS/System/FanSpeedReader.swift` (L52–78, L134–140):** Add explicit padding so `MemoryLayout<SMCKeyData>.stride == 80` matching Apple's C `SMCKeyData_t`; decode `flt ` little-endian.
- **Verify:** Add `WijetiMacOSTests` tests for 80-byte `SMCKeyData` stride/offsets + `flt ` LE decoding + >100 KB stdout draining without timeout; run `swift test`.

#### Slice 2.4: Wallpaper correctness & mutual exclusion (Findings #9, #10 + S19)
- **[MODIFY] `Sources/WijetiCore/Wallpaper/DynamicHeicImporter.swift` (L38–99):** Guard `.isFinite` on `t`, `altitude`, `azimuth`; clamp `t` to `0...1` before `Int(...)`; cap frame count (256) and clean up temp dir on error.
- **[MODIFY] `Sources/WijetiCore/Wallpaper/DynamicWallpaperScheduler.swift` (L51–60) & `SolarCalculator.swift` (L147–153):** Guard finite altitude/azimuth; replace `while` azimuth loop with O(1) `truncatingRemainder(dividingBy: 360)`.
- **[MODIFY] `Sources/WijetiMacOS/Wallpaper/VideoWallpaperSurface.swift` (L96–200) & `DepthWallpaperSurface.swift` (L185–255):** Translate by `width` when mirroring X (`scaleX: -1`); guard crossfade completion with `guard outgoing !== slots[activeSlot]`; fix paused-video reload on line 96 (`guard currentVideo?.id != video.id`) and bounds-check `slots` after teardown.
- **[MODIFY] `Sources/WijetiMacOS/HostApp.swift` (L330–345), `DesktopPicturePane.swift` (L103–112, L255–283), `DynamicWallpaperController.swift` (L65–72):** Route activation of Still, Video, Depth, and Dynamic engines through one mutual-exclusion helper on `HostApp`.
- **Verify:** Add `DynamicWallpaperTests` for `NaN`/`Infinity`/`1e20`; run `swift test`.

#### Slice 2.5: Resource leaks, quit teardown, headless crash & `GeolocationBridge` (Finding #11 + S27)
- **[MODIFY] `Sources/WijetiMacOS/System/SystemTelemetryProvider.swift` (L43–45):** `defer { mach_port_deallocate(mach_task_self_, host) }`.
- **[MODIFY] `Sources/WijetiMacOS/LockScreen/OverlaySpaceHost.swift` (L60, L121–130):** Return `Unmanaged<CFArray>?`, consume with `takeRetainedValue()`, call `tearDown()` in `deinit`.
- **[MODIFY] `WallpaperEngine.swift` (L280–304), `VideoWallpaperController.swift` (L68–75, L380–403), `SceneWallpaperSync.swift` (L49–74):** Separate `workspaceObservers` and remove from `NSWorkspace.shared.notificationCenter`.
- **[MODIFY] `Sources/WijetiMacOS/HostApp.swift` (L366–378):** Call `wallpaper.stop()` and `lockScreen.stop()` in `stop()`.
- **[MODIFY] `ScreenCoordinator.swift` (L1470–1483), `WidgetPreviewController.swift` (L146–158), `GeolocationBridge.swift` (L11–79, L143–161):** Call `controller.shutdown()` on removed desktop & preview WebViews; guard `screens.first` (no `NSScreen.screens[0]` crash); stop `CLLocationManager` on shutdown/dead WebViews and forward errors to JS `onErr`.
- **Verify:** `swift test`.

#### Slice 2.6: Bundle, normalize & cache localization in `Wijeti.app` (Finding #12)
- **[MODIFY] `Scripts/build-app.sh` (L103–120):** Copy `Resources/WijetiLocalizedStrings.lproj` into `$APP/Contents/Resources/`.
- **[MODIFY] `Sources/WijetiMacOS/Localization/WijetiL10n.swift` (L48–62):** Resolve normalized fallback tags (`zh_Hans_CN` → `zh-Hans`, `pt_BR` → `pt-BR`, `fr_FR` → `fr`) and cache loaded `[String: String]` tables in memory per locale identifier.
- **Verify:** Add `WijetiMacOSTests` locale lookup test; run `python3 Scripts/check_localization.py && swift test`.

---

### Phase 3 — Performance, Reliability & Node Server Hardening

#### Slice 3.1: `MenuBarWeatherProvider` offline backoff & `inFlight` guard (Finding #15)
- **[MODIFY] `Sources/WijetiMacOS/MenuBar/MenuBarWeatherProvider.swift` (L56–82):** Split `guard !inFlight else { return }` from coordinate validation; track `lastAttemptAt` with a 5-minute cooldown on failed fetches.
- **Verify:** Add `WijetiMacOSTests` test for backoff and cached value preservation; run `swift test`.

#### Slice 3.2: Off-main-thread image/CoreImage work & timer throttling (Finding #16 + S21)
- **[MODIFY] `AppDesign.swift`, `WidgetLibraryView.swift` (L674–685), `HomeCommandCenterView.swift` (L223–336), `TrueAspectScreenPreview.swift`:** Add shared `NSCache`-backed thumbnail loader (`CGImageSourceCreateThumbnailAtIndex`) and remove inline `NSImage(contentsOf:)` from SwiftUI `body`.
- **[MODIFY] `WallpaperEngine.swift` (L140–275), `DynamicWallpaperController.swift` (L191–226), `DepthWallpaperSurface.swift` (L152–153):** Cache accent hexes by file path, reuse one `CIContext`, move CoreImage/image decoding off main thread.
- **[MODIFY] `VideoWallpaperController.swift` (L258–330), `DepthWallpaperController.swift` (L514–525), `MusicDockWindow.swift` (L110–125, L389–392), `OverlayController.swift` (L57–298):** Diff guard state before `notifyChange()`, move HUD location caption update into `OverlayController`, gate `mediaTimer` on dock/companion visibility + cache decoded artwork `NSImage`, run `OverlayController.timer` only when enabled, and cache static `DateFormatter`s.
- **Verify:** `swift test`.

#### Slice 3.3: Node server atomic settings write, safe `WidgetBundler.get`, reducer & watcher fixes (Finding #17 + S30)
- **[MODIFY] `server/src/Settings.js` (L28–38):** Serialize writes and use temp-file + `fs.rename` atomic replacement.
- **[MODIFY] `server/src/WidgetBundler.js` (L26–28):** Return `bundles[id] && bundles[id].widget ? bundles[id].widget.body : undefined`.
- **[MODIFY] `server/src/reducer.js` (L114–135), `directory_watcher.coffee` (L47–50), `app.coffee` (L42–44):** Guard missing `state.settings[id]`; require path boundary `/` and `delete foundPaths[filePath]` in `unregisterFiles`; use `fs.realpathSync(widgetPath)`.
- **Verify:** Add Node tests in `WidgetBundler_spec.js`, `reducer_spec.js`, `directory_watcher_spec.js`; run `npm --prefix server run test-local`.

---

### Phase 4 — Build, Release, Catalog & SnapGen Integrity

#### Slice 4.1: Fix release & packaging scripts (Findings #13, #18 + S29)
- **[MODIFY] `Scripts/verify-release.sh` (L32–37, L98–115):** Download published DMG into `mktemp -d` (with `EXIT` trap) before comparing SHA-256 against `$DMG`; fail if `CHECKED -eq 0` or current `$VERSION` arch DMGs are missing.
- **[MODIFY] `Scripts/release.sh` (L89–112):** Check `git diff --cached --quiet` in preflight; skip `[ -f "$DMG" ]` check when `DRY_RUN -eq 1`.
- **[MODIFY] `Scripts/make-appcast.sh` (L30–75):** Slice `RELEASE_NOTES.md` to `## Wijeti $VERSION` only; handle empty existing feeds via `</channel>`.
- **[MODIFY] `Scripts/build-runtime.sh` (L12–47):** Delete lines 33–34 so production `node_modules` stays devDependency-free; add `trap` cleanup for `TMP`; rebuild `server.js` when sources are newer.
- **[MODIFY] `Scripts/build-app.sh` (L133–176):** Fail non-zero if an explicit signing identity is missing; use `--timestamp` for Developer ID certs.
- **Verify:** `bash -n Scripts/*.sh && ./Scripts/release.sh --dry-run`.

#### Slice 4.2: Catalog sync determinism, `SnapGen` safety & CI tests (Finding #19 + S28, S29)
- **[MODIFY] `Scripts/sync-community-widgets.mjs` (L1017–1142):** Deduplicate `usedIds` after `pool` in deterministic order; skip GitHub raw screenshot probe when `w.hosted && w.screenshot` is set; set `w.commandKind` in listing fallback.
- **[MODIFY] `Sources/SnapGen/SnapGenMain.swift` (L35–38) & `NativeProof.swift` (L31–59):** Go up 3 path components from `#filePath`; refuse to write `katiKatiState` unless `--bridge-dir` is passed or `HOME` is inside a temp directory.
- **[MODIFY] `.github/workflows/ci.yml` (L26–35):** Add `npm --prefix server run test-local` and `node Scripts/validate-catalog.mjs`.
- **Verify:** `node Scripts/validate-catalog.mjs && npm --prefix server run test-local && swift build --target SnapGen && swift test`.

---

### Phase 5 — Remaining Smaller Verified Findings

#### Slice 5.1: Core supervision, cache quota, bridge permissions & `HostSocket` (S4, S5, S8, S13, S14, S15)
- `ServerSupervisor.swift`: `generation` guard on `onOutput` and `scheduler`.
- `VideoCacheManager.swift`: `guard incoming <= quota else { return [] }`, post-download eviction, lock around `quotaBytes`.
- `WijetiBridge.swift` & `BridgeHost.swift`: `0o700` dir + `0o600` temp file before rename; `@MainActor`/locked `BridgeHost`; `BridgeArbitration.owner` returns `.katiKati` when `!wijetiRunning` (sync KatiKati copy).
- `AppKitProcessLauncher.swift` & `ServerEventParser.swift`: 64 KB `partial` cap; index cursor scan instead of O(n²).
- `HostSocket.swift`: `JSONSerialization.isValidJSONObject` guard + `deinit`.
- **Verify:** Focused tests in `ServerSupervisorTests`, `DesktopVideoTests`, `WijetiBridgeTests`; `swift test`.

#### Slice 5.2: Wallpaper math, atomic HEIC export & resilient decoding (S6, S7, S10, S11, S12, S16)
- `SolarCalculator.swift`: `sampleInterval > 0` guard, local-noon `secondsFromGMT`, modulo-1440 `noonMinutes`.
- `DesktopVideo.swift` & `DepthWallpaper.swift`: string-with-fallback enum decoding; `DisplayTopology.slice` returns `nil` for unknown display; DST-safe `date(bySettingHour:minute:second:of:)`.
- `DynamicHeicEncoder.swift`: `defer` temp cleanup + `replaceItemAt`.
- `AerialCatalog.swift`: skip subdirectories in `LocalVideoLibrary.videos(in:)`.
- `UserWidgetStore.swift`: quarantine corrupt `UserWidgets.json` to `.bak`.
- **Verify:** Focused tests in `DynamicWallpaperTests`, `DesktopVideoTests`, `DepthWallpaperTests`, `UserWidgetTests`; `swift test`.

#### Slice 5.3: Studio/Pane UX bugs, stale `NSScreen`, `PermissionProbe` & `WidgetLayoutEditor` (S9, S17, S18, S20, S23, S25, S26)
- `PermissionProbe.swift`: retain `EKEventStore` / `CNContactStore` on self.
- `DesktopPicturePane.swift`: multiply Live Feed minutes × 60; format `<60s` in seconds; wire Play/Pause to `primaryPlaybackAction()`.
- `ScreenCoordinator.swift`: key `warnedWebFrames` by screen + layer and prune closed windows.
- `VideoWallpaperSurface`, `DepthWallpaperSurface`, `MusicDockWindow`, `DepthCompanionWindow`: resolve live `NSScreen` on reconfigure.
- `LockScreenController.swift` & `ImageSegmenter.swift`: inject shared `mediaProbe`; reuse `NSHostingView.rootView`; replace `precondition` with `throw`.
- `WidgetLibraryWindow.swift`, `RightContextualInspectorView.swift`, `TrayMenuController.swift`: sync Studio Calm toggle with `HostApp`; remove placebo Screen Anchor grid; refresh Desktop Widgets submenu in `refreshStatus()`.
- `WidgetLayoutEditor.swift`: skip no-op click undo + `onChange`; derive `contentScale` from clamped frame.
- **Verify:** `swift test` + targeted `WijetiMacOSTests` for `addFeed` and `WidgetLayoutEditor`.

---

### Phase 6 — Lean Cleanup & De-duplication (Finding #20)

#### Slice 6.1: Delete confirmed dead code & ignore scratch dirs
- Delete `SettingsStore.swift`, `SettingsStoreTests.swift`, `AppKitPlatform.widgetSettingsFile`, dead `WidgetLibraryWindow`/`WidgetLibraryView`/`PreferencesWindow`/`TrayMenuController`/`WijetiL10n`/`SolarCalculator`/`VideoCacheManager`/`WidgetImporter` symbols; add `.freebuff/`, `.cloud-attachments/`, `.impeccable/` to `.gitignore`.
- *(If approved in User Review #3)* Prune 219 unused localization keys across `WijetiLocalizedStrings.swift` and all 9 `.strings` files.

#### Slice 6.2: Consolidate duplicated helpers
- Unify `Color(hex:)` in `AppDesign.swift`, `NSScreen.wijetiDisplayUUID`, `BatteryReader`, `DepthWallpaperSettings.formattedClockTime`, and `CATEGORY_ORDER` import in `validate-catalog.mjs`.

#### Slice 6.3: Split `DesktopPicturePane.swift` by engine
- Split into focused section views + per-section models (`Still`, `Video`, `Depth`, `Overlay`) so 3-second video ticks stop rebuilding unrelated tabs.

---

## Verification Plan

### Automated Gate (after every slice)
```sh
swift test
npm --prefix server run test-local
python3 Scripts/check_localization.py
node Scripts/validate-catalog.mjs
bash -n Scripts/build-app.sh Scripts/build-runtime.sh Scripts/make-dmg.sh Scripts/make-appcast.sh Scripts/release.sh Scripts/verify-release.sh
```

### Manual Verification (after Phase 2 and Phase 6)
1. Build and launch: `ARCH=arm64 ./Scripts/build-app.sh && open build/arm64/Wijeti.app`.
2. Auth token (#1): `curl -i -X POST http://127.0.0.1:41416/run/ -H "Origin: http://127.0.0.1:41416" -d "id"` returns `403`.
3. Widgets (#5, #6): install a `.widget` folder, check zero JS `SyntaxError`, then **Reveal** and **Remove** both it and `GettingStarted.jsx`.
4. Wallpapers (#7, #10): play a track with cover art (Music Dock updates in <1s); test **Mirrored** on 2 displays; switch between all 4 wallpaper engines and confirm only one runs.
5. Localization (#12): launch with `-AppleLanguages '(fr)'` and confirm French UI strings render.

---

## Re-plan If
- Any bundled or popular community widget invokes `POST /run/` directly via `fetch` instead of `uebersicht.run` (would fail 403 once Slice 1.1 adds `X-Wijeti-Token`).
- Changing `WidgetImporter` IDs in Slice 2.2 conflicts with existing user entries in `UserWidgets.json` or `WidgetSettings.json`.
- `FanSpeedReader` returns unexpected RPM values on live Apple Silicon vs. Intel hardware (verify `flt ` vs `fpe2`).
- KatiKati's vendored `WijetiBridge.swift` cannot be updated in lockstep for Slice 5.1.
