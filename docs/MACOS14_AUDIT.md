# macOS 14 floor audit (WT-09)

The plan asks two things before lowering the deployment target from macOS 15 to 14: does the code
actually use 15-only API, and is the move worth its cost. The API half was answered by building,
not by reading.

## What was measured

```sh
cp Package.swift /tmp/Package.swift.bak
sed -i '' 's/\.macOS(\.v15)/.macOS(.v14)/' Package.swift
swift build --scratch-path /tmp/wijeti-v14      # clean build, no cached objects
cp /tmp/Package.swift.bak Package.swift
```

Result (2026-12-04, Apple M3, macOS 27.2.1 toolchain):

```
Build complete! (54.91 sec)
exit 0
```

No `error:` and no `@available` warnings from any target: `WijetiCore`, `WijetiMacOS`,
`WijetiApp` and `SnapGen` compile against a macOS 14 minimum as they stand. Nothing in the code
uses `MeshGradient`, the new `onChange` signature, the `Tab` builder, or any other 15-only symbol.

The test targets were not rebuilt with the lower floor, so this is a *build* audit, not a claim
that every test passes on 14.

## Cost/benefit

In favour of dropping:

- The compile step is free — no rewrite is needed.
- Every shipped widget is HTML/JSX in a web view; the native cards use long-standing AppKit and
  SwiftUI APIs. The raster path (depth wallpaper, video wallpaper, HUD) is the only part that could
  behave differently, and it is already gated by runtime checks (`AVPlayer`, `CIFilter`).
- A wider audience is the plan's stated reason, and the beta is ad-hoc signed (WT-08), so the
  audience question is partly gated on distribution anyway.

Against dropping now:

- The app is a *wallpaper host*: it paints desktop-level windows, uses private-ish surfaces
  (`DesktopWindow` levels, IOKit counters, SMC fans) and a bundled Node server. "Compiles" is the
  cheapest part of that risk; an OS-level behaviour difference would only show on a real 14 machine.
- No macOS 14 test machine or CI runner exists for this repo, and WT-08 (Developer ID, notarized
  DMG) is still open. Shipping a wider floor before the signing/notarization story is solved widens
  the support surface without adding users who can install comfortably.
- The minimum is also a support promise. Reverting a floor after release is possible; taking it back
  is not.

## Decision

Keep the floor at macOS 15 for this release. The audit is recorded here so the decision does not
have to be re-litigated from scratch: when WT-08 lands and a 14 machine is available for one
runtime pass (depth wallpaper, video wallpaper, HUD, widget server, lock screen), the floor can
drop to 14 with a one-line `Package.swift` change and no code edits.
