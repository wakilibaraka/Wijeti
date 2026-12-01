# Wallpapers

`catalog/wallpapers.json` is the manifest the app reads. This folder holds small
metadata and preview assets only.

## Add a wallpaper pack

1. **Dynamic `.heic` or a small loop:** put the file under `wallpapers/packs/` and
   add a preview JPEG under `wallpapers/previews/`.
2. **Large video (`.mp4` / `.mov`):** upload it to a
   [GitHub Release](https://github.com/wakilibaraka/Wijeti/releases) on this repo.
   Release assets support up to 2 GB and keep the clone small; do not commit the
   video.
3. Add a pack to `catalog/wallpapers.json`:

```json
{
  "id": "aurora-night",
  "name": "Aurora Night",
  "kind": "video",
  "downloadUrl": "https://github.com/wakilibaraka/Wijeti/releases/download/wallpapers-1/aurora-night.mp4",
  "preview": "wallpapers/previews/aurora-night.jpg",
  "license": "CC-BY-4.0",
  "credit": "Your name"
}
```

`kind` is `video`, `aerial` or `dynamic-heic`. `downloadUrl` must be HTTPS.
`preview` is optional but recommended.

4. Run `bun Scripts/validate-catalog.mjs --check` and commit the manifest, file
   and preview together.
