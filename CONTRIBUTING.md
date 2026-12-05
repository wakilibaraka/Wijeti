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

### Drop targets (images, files and text)

A widget becomes a drop target by declaring the kinds it accepts in its own
`widget.json`:

```json
{
  "entry": "index.html",
  "drop": ["image", "file", "text"]
}
```

Any subset works. A missing `drop` key, an empty list, or a list with no
recognised kind means the widget is **not** a drop target, so a drop on it is
refused and logged; nothing is staged and no event fires.

| Kind | Matches |
| --- | --- |
| `image` | Files whose MIME type starts with `image/`, or named `png`, `jpg`, `jpeg`, `gif`, `webp`, `heic`, `heif`, `tiff` or `bmp`. |
| `text` | Dragged plain text, and files whose MIME type starts with `text/`. |
| `file` | Everything else. |

A drop must satisfy every kind it carries: dropping a PDF on a widget that
declares only `image` is refused rather than staged. Refusals only reach the app
log as `drop: rejected …`; no event is sent to the widget. Files over **8 MB**
are skipped (the page reads at most 20 files per drop), so a drop made only of
oversized files never reaches the widget at all.

The widget that owns the drop is whichever widget element is under the pointer
(the host marks each widget container with `data-widget-id`), and only that
widget's `drop` list is checked.

#### The `wijeti-drop` event

Once a drop is accepted, Wijeti copies the files to
`~/Library/Application Support/Wijeti/WidgetDrops/<widget folder>/<timestamp>-<id>/`
and fires one `CustomEvent` on `window`:

```js
window.addEventListener('wijeti-drop', function (event) {
  // event.detail.widgetID — id of the widget the drop resolved to (its data-widget-id).
  // event.detail.paths    — absolute paths of the staged copies, in drop order.
  //                         Empty for a text-only drop.
  // event.detail.text     — the dragged plain text, or "".
});
```

The event fires after staging, so `paths` exist by the time the listener runs.
It is the same event for a page drop and for a Finder drag that WebKit hands to
the native view, so listen once. Staged copies belong to the widget: Wijeti does
not read, move or delete them. File names are flattened (`/` and `:` become `-`),
hidden dot-files are skipped, duplicate names in one drop get `-2`, `-3`
suffixes, and `<timestamp>` is Unix seconds.

Because one page hosts every widget on a screen, `wijeti-drop` is page-wide: a
widget that listens sees accepted drops that targeted other widgets too. Filter
on `event.detail.widgetID` before acting. That id is the `data-widget-id` the
host puts on the widget container, so it is the same string your widget element
carries in the page. A page with one drop target can skip the check.

A short working widget (`index.html` plus the manifest above):

```html
<!doctype html>
<html>
<body>
  <div id="note">Drop an image, a file or some text.</div>
  <script>
    var WIDGET_ID = 'DropBox-widget'; // this widget's own data-widget-id
    window.addEventListener('wijeti-drop', function (event) {
      if (event.detail.widgetID !== WIDGET_ID) return; // belongs to another widget
      var paths = event.detail.paths;
      var text = event.detail.text;
      document.getElementById('note').textContent =
        paths.length ? paths.join('\n') : text;
    });
  </script>
</body>
</html>
```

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
