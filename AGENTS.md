# Wijeti — Agent Instructions

## Authoritative repository

This is the **single authoritative Wijeti project folder** for all agents
(Claude Code, Codex, OpenCode, Antigravity, Freebuff, and others):

- Path: `/Users/baraka/Wijeti`
- Remote: `https://github.com/wakilibaraka/Wijeti.git`
- Default branch: `main`

Do not use `/Users/baraka/Desktop/untitled`, `~/uebersicht/swift`, or
`~/Downloads/Wijeti…` as the working copy — those are stale duplicates or
unrelated projects. If a stale duplicate exists, reconcile into this repo
rather than editing it in place.

## Project overview

Wijeti is a macOS app (Swift Package, macOS 15+) that hosts desktop widgets,
live wallpapers, and a widget library. It embeds a Node-based widget server.

## Module boundaries

- `WijetiCore` — platform-free models, server supervisor, settings store,
  widget catalog. **Must not import AppKit or SwiftUI.**
- `WijetiMacOS` — AppKit/SwiftUI platform code, windows, views, bridges.
- `WijetiApp` — executable entry point.
- `SnapGen` — snapshot generation executable.
- Test targets: `WijetiCoreTests`, `WijetiMacOSTests`.

## Build & test

```sh
swift build                       # debug build
swift test                       # run all tests (277+)
swift build -c release --arch arm64
```

## App build & run

```sh
# Assemble Wijeti.app (bundles Node runtime + presets)
ARCH=arm64 ./Scripts/build-app.sh
# Then launch:
open build/arm64/Wijeti.app
# Signed local install to /Applications, then the shared duplicate check:
ARCH=arm64 ./Scripts/install-local.sh
```

## Catalog & localization checks

```sh
python3 Scripts/check_localization.py     # 272 keys across 9 locales
node Scripts/validate-catalog.mjs          # catalog schema + guards
bun Scripts/sync-community-widgets.mjs     # regenerate catalog + thumbnails
bun Scripts/sync-community-widgets.mjs --check
```

## Conventions

- Do not commit build output (`build/`, `dist/`, `.build/`) or DMGs.
- `server/release/` is gitignored (large Node binaries); regenerate via
  `Scripts/build-runtime.sh`.
- Hosted widgets are GPL-3.0 when KatiKati-derived; record the license in
  `widget.json`.
- `catalog/`, `catalog/index.json`, `catalog/widgets.json`,
  `catalog/no-command-audit.json`, and `media/thumbs/` are generated — do not
  hand-edit; regenerate via the sync script.
- `AGENTS.md` is canonical; `CLAUDE.md` is a symlink to it. Keep them in sync
  by editing `AGENTS.md` only.
