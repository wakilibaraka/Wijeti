<p align="center">
  <img src="docs/screenshots/app-icon.png" width="128" alt="Wijeti app icon">
</p>

<h1 align="center">Wijeti</h1>

<p align="center">Native desktop widgets for macOS, written in HTML and JavaScript.</p>

<p align="center">
  <a href="https://github.com/wakilibaraka/Wijeti/releases/latest"><b>Download</b></a> ·
  <a href="INSTALL.md">Install guide</a> ·
  <a href="RELEASE_NOTES.md">Release notes</a> ·
  <a href="https://www.paypal.com/donate/?business=wakilibar%40gmail.com&currency_code=USD">Donate</a>
</p>

A native Swift desktop widget host for macOS: the spirit of
[Übersicht](https://github.com/felixhageloh/uebersicht) rewritten in Swift, with a menu bar app, a
widget library with live preview, and permissions that cover what widgets actually need.

> **Beta.** Wijeti `0.2.1-beta.1` is ad-hoc signed and not notarized. Follow
> **[INSTALL.md](INSTALL.md)** for the safe one-time steps to open it.

<p align="center">
  <img src="docs/screenshots/library-grid.png" alt="Widget Library, grid view with live preview">
</p>

## Download

Pick the build that matches your Mac from the
[Releases](https://github.com/wakilibaraka/Wijeti/releases) page:

| Mac | File |
| --- | --- |
| Apple Silicon (M1 and later) | `Wijeti-<version>-arm64.dmg` |
| Intel | `Wijeti-<version>-x86_64.dmg` |

Requires macOS 15 or later. Updates arrive automatically; use **Check for Updates…** in the
menu-bar menu to check now.

## Features

### Live video wallpapers
- **Video behind your widgets.** A hardware-decoded `AVPlayer` loop on a desktop-level window for
  every display, with cross-fades, playback speed from 0.25× to 2×, per-video rotation, and four
  display arrangements: Independent, Cloned, Mirrored and Spanned.
- **Aerial catalogues.** Import an Apple or community Aerial manifest (`videos.json` or a pack's
  `entries.json`), or point Wijeti at a folder of `.mp4`/`.mov` files. 4K/240 fps renditions are
  preferred so slowed-down playback stays smooth.
- **Guards that protect the machine.** Auto-pause when windows cover the desktop (with a
  threshold), on battery, in Low Power Mode, under thermal pressure, or while a camera is in use —
  all configurable, with a session **Play Anyway**.
- **One engine at a time.** Turning live video on turns the still picture pack off, and the other
  way round; neither fights the other for the desktop.
- **First-run wizard.** Four steps: live wallpaper + widgets, wallpaper only or widgets only; a
  visual multi-display arrangement preview (Independent, Cloned, Mirrored, Spanned); live
  Location and Accessibility badges with `x-apple.systempreferences:` deep links; then a summary
  that saves the setup and opens the Widget Library.
- **KatiKati hand-off.** When KatiKati is running and still drawing the wallpaper or desktop
  widgets, Wijeti offers to take those surfaces over instead of the two apps overwriting each other.
  The prompt writes KatiKati's own Settings → Advanced → Wijeti delegation keys, claims the
  surfaces in the shared bridge, and leaves the choice reversible from KatiKati.
- **KatiKati widgets, domesticated.** Six of KatiKati's desktop boxes ship as Wijeti presets with
  no KatiKati runtime needed: Desktop To-Do, Quick Capture, Year Progress, Word of the Day,
  Storage Glance and Keep Awake. The first two keep their content locally between launches.
- **Catalogue, cache and live feeds.** Imported Aerial packs get a filterable grid (time of day,
  scene, pack, cached only) with licence notices, per-scene **Cache** buttons and progress, a
  stream-vs-cache playback choice, a 1–100 GB LRU quota, cached-size readout and **Clear Cache**.
  The **Live Feeds** tab accepts direct HTTPS `.mp4` and HLS `.m3u8` URLs with an optional
  play-for duration, and detects `ffmpeg`/`yt-dlp` for RTSP and YouTube Live with copyable
  install commands. RTSP and YouTube feeds are stored but not played in this build: they need
  external piping, not just detection.
- **7-zone HUD.** A transparent overlay above the wallpaper and below your windows: Clock, Date,
  the scene's Location caption, Weather, Now Playing, Battery and Custom Text, each anchored to
  one of seven zones. Drag a module between zones and style font size/weight, colour, shadow and
  margin in the inspector. It is off until you turn it on, and starts with just a clock.
- **Menu-bar playback.** The status menu shows the current scene, Pause/Resume, Next Scene and a
  playback-speed submenu, plus a live pause reason ("74% covered by windows", "Thermal
  pressure", …).
- **Global shortcuts.** `⌃⌥⌘Space` toggles pause, `⌃⌥⌘←` and `⌃⌥⌘→` change scene, from any app.
  Registration conflicts are logged rather than silently swallowed.

- **Widget Library (⌘L).** Grid or list, foldable category sidebar with a count per category,
  search across names and descriptions, an **All / On Desktop / Free to Add** filter, a live
  preview with a state badge, and multi-select with bulk show / hide, placement, category and
  remove.
- **Recovers from a missing library.** When the folder that ships the bundled widgets cannot be
  read, the Library says what is wrong, shows the path it looked in, and offers **Choose
  Folder…**, **Restore Bundled Widgets** and **Copy Diagnostics** — plus a **Try Again** action
  when a preview fails instead of a spinner that never ends.
- **Add your own (⌘N).** `.zip`, folders, `.jsx` / `.js` / `.coffee` or plain `.html` pages; then
  name and categorize them. Right-click anything for its menu.
- **Permissions.** About 25 permissions (Automation per app, Calendars, Camera, Bluetooth, Full
  Disk, …) with live status and one-click prompts. Pressing **Allow** next to an app under
  Automation is what makes Wijeti appear in System Settings → Privacy & Security → Automation.
- **Menu bar.** Health indicator (Active / Reloading / Stopped), Add Widgets, Refresh, Reload,
  Settings, Check for Updates.
- **Settings.** Menu Bar appearance (style, artwork, temperature unit) and Permissions &
  Readiness, with all 25 permission statuses and the Open-Meteo data-source fields.
- **AppleScript.** `refresh`, `reload`, `count widgets`, and `every widget` with properties.

### Dynamic wallpapers
- **Dynamic Creator (Widget Library → Desktop → Dynamic Creator).** Three macOS Dynamic Desktop
  types: **Solar** (photos follow the sun), **Time** (24-hour schedule) and **Appearance**
  (Light/Dark pair). Drop-in import also unpacks an existing dynamic `.heic` back into editable
  frames.
- **Solar studio.** Search a place or use the current location, pick the day, then scrub a Canvas
  sun arc with sunrise/sunset ticks and live altitude/azimuth readouts. Dropped photos with EXIF GPS
  and capture time get their sun angle automatically; every card can be placed by hand instead.
- **Native `.heic` export.** Writes a standard macOS Dynamic Desktop file with `apple_desktop:solar`,
  `apple_desktop:h24` or `apple_desktop:apr` XMP metadata, at Original, 5K or 4K resolution and
  75–100% quality, plus a one-click **Set as macOS Wallpaper**.
- **Play without System Settings.** The same pack can run inside Wijeti: solar matching every 60
  seconds with a cross-fade, time stops, or an immediate Light/Dark switch when macOS appearance
  changes. It shares the desktop with the video engine, so only one of the two is ever live.

## Screenshots

| Library (list view) | Onboarding |
| --- | --- |
| <img src="docs/screenshots/library-list.png" alt="Library list view"> | <img src="docs/screenshots/onboarding.png" alt="Onboarding"> |

## Writing a widget

A widget is a folder containing `index.jsx` (or a single `.jsx` / `.coffee` / `.js` file):

```jsx
export const refreshFrequency = 1000;
export const command = "date '+%Y-%m-%d %H:%M'";

export const render = ({ output }) => <div>{output}</div>;
```

Drop it on the Widget Library window, or press **Add Widget**. Wijeti never needs you to open the
widgets folder (`~/Library/Application Support/Wijeti/widgets`) yourself.

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘L` | Widget Library |
| `⌘E` | Edit Desktop Layout (drag, resize, snap, lock widgets) |
| `⌘N` | Add Widgets (menu bar) |
| `⌘,` | Preferences |
| `⌘A` | Select all shown (Library) |
| `⌘⌃S` | Fold / unfold the category sidebar |
| `⌘`-drag | Move the widget under the pointer without opening the editor (`⌥` adds an 8 pt grid) |
| `⌘Q` | Quit |
| `⌃⌥⌘Space` | Pause / resume the live wallpaper (global) |
| `⌃⌥⌘←` | Previous scene (global) |
| `⌃⌥⌘→` | Next scene (global) |

## Edit Desktop Layout

Press `⌘E` to enter Edit Desktop Layout. The overlay shows every widget with a quiet outline;
click one to select it and get eight resize handles plus a toolbar:

- **Drag** the card to move it; drag a **handle** to resize (corner handles scale proportionally,
  side handles resize one axis).
- **Snapping:** edges and centres snap to other widgets and to the screen. Hold `⌥` for an 8 pt
  grid; hold `⌘` to bypass snapping for free placement.
- **Lock:** the lock button (or a locked widget) prevents accidental moves; hold `⌘` (or `⌘⌥`)
  while dragging to move a locked widget without unlocking it.
- **Toolbar:** scale down / reset / up, bring forward / backward, reset size, hide.
- **Nudge:** arrow keys move the selection 1 pt (10 pt with `⇧`); locked widgets do not nudge.
- **Undo / redo:** `⌘Z` and `⇧⌘Z`. **Escape** deselects, then exits the editor.

Outside the editor, `⌘`-drag on the desktop moves the widget under the pointer directly; the drag is
ignored where another app's window is on top, so `⌘`-drag inside a browser still belongs to the
browser. `⌘⌥`-drag also moves a widget that is locked (a plain `⌘`-drag leaves it alone), and `⌥`
still adds the 8 pt grid. `--edit-layout` opens the editor at launch, and `--drag-smoke <file>`
runs one drag through the same path and writes what moved, both for captures and smoke checks.

Geometry (frame, anchor, scale, lock, z-order) is saved per display and restored on the next launch.

## Automation links

For Shortcuts, Raycast, cron and shell scripts, `open "wijeti://…"` routes to the same actions as
the app's own controls:

| URL | Action |
| --- | --- |
| `wijeti://library` | Open the Widget Library (add `?category=Weather` to filter) |
| `wijeti://add-widget?id=<preset-id>` | Open the library on that preset |
| `wijeti://scene/<id>` | Switch to a saved scene preset |
| `wijeti://calm/on` or `/off` | Turn Calm Desktop on or off |
| `wijeti://playback/pause`, `/resume`, `/next`, `/previous` | Control the live video wallpaper |
| `wijeti://refresh`, `wijeti://reload` | Re-run widget commands or reload widgets from disk |
| `wijeti://lock/on` or `/off` | Lock or unlock every widget |
| `wijeti://interactive/on` or `/off` | Let widgets accept clicks or stay click-through |
| `wijeti://layout/on` or `/off` | Open or close Edit Desktop Layout |

## Build from source

Requires macOS 15+ (Sequoia), Xcode 16+ (`xcode-select --switch /Applications/Xcode.app`), and
Swift 6 tooling for the package. The app is Universal; the scripts build one architecture at a
time and `release.sh` builds both.

```sh
git clone https://github.com/wakilibaraka/Wijeti.git && cd Wijeti
./Scripts/build-runtime.sh                 # once: assembles server/release (Node + widget engine)
ARCH=arm64 ./Scripts/install-local.sh      # or ARCH=x86_64 → signed install to /Applications
```

After the signed replacement is verified, `install-local.sh` runs KatiKati's shared duplicate
check (`Scripts/check_local_app_bundles.swift`). It keeps one signed copy each of Wijeti and
KatiKati in `/Applications` and moves inactive duplicates to the Trash. A duplicate signed with a
different certificate, and any running copy, is left in place and reported. Set `KATIKATI_REPO`
if the KatiKati checkout is not at `~/Desktop/KatiKati` or beside this repository. The check does not change app data, settings, or macOS permissions.
The script compiles the checker once and caches the binary, and it removes its staging folder
(including the previous app copy) after a verified install.

For an isolated packaged check, run `Scripts/livecheck.sh [path-to-WijetiApp]`. It imports a
`.wijeti` theme with a widget, verifies that a `--settings` run leaves the real preferences
alone, and proves helper cleanup on quit and orphan reaping at launch.

`build-app.sh` ad-hoc signs by default and keeps `com.apple.security.cs.disable-library-validation`
(without it the bundled Node aborts loading `fsevents.node` with a Team-ID mismatch). Set
`SIGN_IDENTITY="Developer ID Application: …"` to sign with a real identity.

## Releasing

```sh
./Scripts/release.sh
```

Runs the tests, builds **both** architectures, packages `dist/<arch>/Wijeti-<version>-<arch>.dmg`
with a SHA-256 file, and signs/updates the per-architecture Sparkle feeds in `updates/`. The version
lives in `VERSION` and `BUILD_NUMBER`. See the printed commands for tagging and publishing.
Update downloads are signed with an EdDSA key held in the maintainer's Keychain
(`Sparkle/bin/generate_keys`); keep a backup of it, because losing it means existing installs can
no longer verify updates.

## Troubleshooting

- Blocked on first open → [INSTALL.md](INSTALL.md).
- A widget does nothing → **Settings → Permissions & Readiness**; Automation needs **Allow** per app.
- Logs (home folder already shortened to `~`):
  `log show --last 30m --predicate 'process == "WijetiApp"' --style compact`

## Architecture

- **Widget engine.** The `server/` directory is Übersicht's widget runtime, used unchanged
  and running as a separate process. Wijeti talks to it over a local socket.
- **Swift side.** `WijetiCore` owns the model, the server supervisor, the settings store, and
  the preset catalog. `WijetiMacOS` is the AppKit host: tray, windows, web views, preferences,
  onboarding. `WijetiApp` is the executable entry point and the AppleScript delegate.
- **Scripting.** The AppleScript dictionary is `Resources/Wijeti.sdef`. Two rules learned the
  hard way are load-bearing there: command codes must be exactly eight characters, and classes
  and properties need real Cocoa bindings.

## Roadmap

Near term: notarized builds, a second widget format (HTML packages with typed variables), an
in-app code studio, and portability groundwork for other systems.

## Credits

The widget engine in `server/` is Übersicht's, by Felix Hageloh — GPL-3.0 licensed, and used
unchanged. Wijeti is an independent Swift reimplementation of the host application.

## License

Wijeti is free and open-source software under the **GNU General Public License v3.0**; see
[LICENSE](LICENSE). Anyone can use, study, modify and redistribute it, and derived versions must
stay open under the same license. It bundles the GPL-3.0 Übersicht widget engine (`server/`) and
other third-party components; see [NOTICE.md](NOTICE.md).

## Free, no nags, local-first

Every shipped feature is free and unlocked: no paywall, no trial, no watermark, no review prompt,
and no window or modal that opens on its own. Wijeti has no telemetry and no analytics SDK, and
everything local works offline. See **[Funding and privacy](docs/FUNDING_AND_PRIVACY.md)** for
every endpoint the app can contact, and the **[no-nag invariant](docs/NO_NAG_INVARIANT.md)** for
the enforced list of surfaces and when each one may appear.

## Support the project

Wijeti is built in spare time and is free. If it is useful to you, you can help keep it going:

[![Sponsor on GitHub](https://img.shields.io/badge/Sponsor-GitHub-ea4aaa?logo=githubsponsors&logoColor=white)](https://github.com/sponsors/wakilibaraka)
[![Donate with PayPal](https://img.shields.io/badge/Donate-PayPal-0070ba?logo=paypal&logoColor=white)](https://www.paypal.com/donate/?business=wakilibar%40gmail.com&currency_code=USD)

## Contributing and security

See [CONTRIBUTING.md](CONTRIBUTING.md) and [SECURITY.md](SECURITY.md). 
## Web gallery and hosted widget catalog

The browsable gallery is `wijeti-v5.html`. It reads `catalog/widgets.json`, which
indexes **KatiKati Originals**, the official Übersicht collection and the wider
community feed, with self-contained thumbnails under `media/thumbs/`.

- **Remote entry point:** [`catalog/index.json`](catalog/index.json) — counts,
  categories, and paths for `widgets.json` and `wallpapers.json`.
- **KatiKati Originals:** [`widgets/katikati/`](widgets/katikati) — six first-party
  widgets with `widget.json` manifests, GPL-3.0 licensing and preview thumbnails.
- **Hosted widgets** download directly from this repository; community widgets keep
  their upstream `.zip` URL and repo link.
- **Wallpapers:** [`catalog/wallpapers.json`](catalog/wallpapers.json) stores metadata
  only. Large video files belong in GitHub Releases — see
  [`wallpapers/README.md`](wallpapers/README.md).

Rebuild and check the catalog with:

```sh
bun Scripts/sync-community-widgets.mjs
bun Scripts/sync-community-widgets.mjs --check
bun Scripts/validate-catalog.mjs --check
```

`catalog/guards.json` records floors for widget, KatiKati, official, thumbnail and
per-category counts; CI fails if a change drops below them.
