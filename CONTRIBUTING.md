# Contributing

1. `swift build` and `swift test` must pass (CI runs both on arm64 and x86_64).
2. Keep `Sources/WijetiCore` free of AppKit/SwiftUI imports; platform code goes in `WijetiMacOS`.
3. Adding a permission is one entry in `PermissionCatalog` plus its `Info.plist` usage key and
   entitlement; `PermissionCatalogTests` checks both.
4. Do not commit build output (`build/`, `dist/`, `.build/`) or DMGs.
5. Releases: bump `VERSION` / `BUILD_NUMBER`, run `Scripts/release.sh`.

## Widget catalog

The browsable gallery in `wijeti-v5.html` reads `catalog/widgets.json`. That file,
`catalog/index.json`, `catalog/no-command-audit.json` and every thumbnail under
`media/thumbs/` are **generated**; do not hand-edit them.

```sh
bun Scripts/sync-community-widgets.mjs          # rebuild catalog + thumbnails
bun Scripts/sync-community-widgets.mjs --check  # counts, audit, missing thumbs
bun Scripts/validate-catalog.mjs --check        # schema, guards, hosted manifests
```

`catalog/guards.json` records the current floors (widgets, KatiKati, official,
thumbnails, per-category counts). The validator fails when any of them drop, so a
bad sync cannot silently delete widgets. Raise a guard deliberately when the
catalog genuinely grows or a category is renamed.

### Add a hosted widget

Hosted widgets are first-party and download directly from this repository.

1. Create `widgets/katikati/<slug>/` or `widgets/curated/<slug>/`.
2. Add a self-contained entry (`index.jsx`, `index.js` or `index.html`) and a
   `widget.json`:

```json
{
  "id": "katikati-glass-clock",
  "name": "Glass Clock",
  "description": "A translucent clock for the desktop.",
  "author": "Emmanuel Baraka (Wakili Baraka)",
  "collection": "katikati",
  "category": "Clock & Calendar",
  "entry": "index.jsx",
  "entryType": "jsx",
  "command": null,
  "commandKind": "none",
  "commandRisk": "none",
  "refresh": "60 s",
  "anchor": "top-right",
  "license": "GPL-3.0",
  "verified": true,
  "featured": true,
  "hosted": true,
  "version": "1.0.0",
  "repoUrl": "https://github.com/wakilibaraka/Wijeti/tree/main/widgets/katikati/glass-clock",
  "downloadUrl": "https://raw.githubusercontent.com/wakilibaraka/Wijeti/main/widgets/katikati/glass-clock/index.jsx",
  "screenshot": "media/thumbs/katikati-glass-clock.jpg"
}
```

3. Put a 640px-wide JPEG preview at `media/thumbs/katikati-<slug>.jpg`.
4. Run the sync and validator, then commit the widget, manifest and thumbnail together.

KatiKati-derived widgets are **GPL-3.0** because KatiKati is GPL-3.0. Record that
license in `widget.json`; do not relabel them MIT.

### Community widgets

`Scripts/sync-community-widgets.mjs` merges the tracesof.net feed with the
`felixhageloh/uebersicht-widgets` submodules, downloads screenshots into
`media/thumbs/`, and extracts commands, refresh cadence, entry files and licenses.
Network fetches are cached under `Scripts/.cache/` (git-ignored). Widgets whose
upstream repo has disappeared stay in the catalog with an honest `unreadable-source`
audit verdict rather than being dropped.

### Wallpapers

See [wallpapers/README.md](wallpapers/README.md). Large `.mp4`/`.mov` files belong in
GitHub Releases; `catalog/wallpapers.json` stores metadata and URLs only.

### Pull requests

CI runs `Scripts/validate-catalog.mjs` and the catalog count check whenever
`catalog/`, `widgets/`, `media/` or `wallpapers/` change. A PR that edits a hosted
widget must include the regenerated catalog and thumbnail in the same commit.
