# KatiKati ↔ Wijeti desktop-widget contract

This documents the fields Wijeti publishes in
`~/Library/Application Support/KatiKatiWijetiBridge/wijeti-state.json` so KatiKati can
agree on layout and surface ownership. The Wijeti side is implemented; the
KatiKati side is a follow-up in that repository.

## Why

Both apps can show the same thing: desktop widgets, a media card, a clock. Two
independent layouts also produce two different safe areas, so a card can look
clear in one app and be under Dock II in the other. One shared contract removes
both duplicates.

## Fields Wijeti writes

All fields are additive. A reader that does not know them ignores them, and an
older file without them decodes to empty values.

| Field | Type | Meaning |
| --- | --- | --- |
| `claimedSurfaces` | `["wallpaper", "desktopWidgets", "lockScreen", "displayAppearance"]` | Surfaces Wijeti owns. `desktopWidgets` means its desktop is live. |
| `widgets` | `[{ id, title, hidden, screens, inBackground, frame }]` | Natively drawn cards, Cocoa points. |
| `widgetLayout.dockClearance` | `"keepClear"` | Wijeti reserves KatiKati's published `dockBands` when placing. |
| `widgetLayout.overlap` | `"spread"` / `"stack"` | Placement policy; `spread` is collision-free. |
| `widgetRoles` | `{ widgetID: role }` | Visible widgets by role: `depthClock`, `nowPlaying`, `calendar`, `weather`, `system`, `onboarding`, `other`. |
| `safeAreas` | `[{ displayUUID, rect }]` | The rectangle Wijeti actually places inside: `visibleFrame` minus the dock band KatiKati published, minus a 20 pt margin. |

## What KatiKati should do

1. **Read `dockBands` from its own state, but trust `safeAreas` for alignment.**
   `safeAreas` is the post-margin rectangle; do not subtract the dock band again.
2. **Suppress duplicate semantic surfaces.** If `widgetRoles` contains a
   `nowPlaying` entry and Wijeti claims `desktopWidgets`, hide KatiKati's own
   now-playing/media card. The same applies to `depthClock` when KatiKati draws
   a clock in the same area.
3. **Do not hide on a stale file.** Apply the rules only when
   `BridgePeer.status` reports Wijeti as running for the bundle
   `com.wijeti.Wijeti`, the same liveness check Wijeti uses for KatiKati.
4. **Keep writing `dockBands` while Dock II is visible.** Wijeti's safe area
   depends on it; an auto-hiding dock publishes `autoHide: true` and reserves
   nothing.

## Failure behaviour

A missing or unreadable file, an unknown role, or a stopped peer must leave
KatiKati's own desktop unchanged. Suppression is only ever applied from a live
Wijeti that explicitly claims `desktopWidgets`.
