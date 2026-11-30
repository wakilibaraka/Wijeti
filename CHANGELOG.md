# Changelog

## Unreleased

Desktop placement shared with KatiKati.

- Wijeti and KatiKati now run one placement rule: `WidgetPlacementRules` lives in the bridge
  contract and is copied verbatim into KatiKati's `Vendor/WijetiBridge`. KatiKati publishes where
  Dock II is on each display (`dockBands`) and the policy its boxes run (`widgetLayout`); Wijeti
  lays both its native widgets and its window layers out in a work area that trims that band plus
  8 pt. With the default **Keep Clear** policy nothing sits under Dock II or behind the system
  Dock, and native cards never overlap.
- The native set is packed, uniformly scaled and right-aligned, so spread mode provably neither
  intersects nor leaves the canvas at any work area (tested at 1440×826, 1024×546 and 480×320 with
  all eleven kinds). Side docks are trimmed too: the band's edge is decided by its centre, so a
  tall left or right bar is not mistaken for a bottom one.
- Settings › Widgets › **Desktop placement** offers the two forced modes with the warning they
  deserve: **Under Dock** (`allowUnderDock`, all-or-nothing — there is no partial level because a
  partial one has no visible effect) and **Stack** (`stack`, an 18 pt trailing cascade). Turning
  either on raises a warning toast, persists the choice, re-lays the desktop immediately and is
  published so KatiKati shows the same state.
- `SnapGen --native-widgets … --dock-band <pt>` renders the proof next to the PNG:
  `placements=11 overlaps=0 inside=11/11 dockCovered=0 work=WxH dock=Npt policy=… overlap=…`.

Lock screen cards, and a fix for the one-second flash.

- Lock-screen panels are pinned into a private SkyLight space (`OverlaySpaceHost`) as well as
  raised to `screenSaverWindow` level. Level alone is not enough: while the session is locked,
  `loginwindow` composes above an ordinary panel, so the cards were invisible for the whole lock
  and appeared only in the instant the unlock animation faded the shield away. Membership is read
  back with `SLSCopySpacesForWindows` mask `0xF` and logged; `WIJETI_OVERLAY_SPACE=0` restores the
  old behaviour for an A/B.
- The surface is now transparent and card-only. It composites on top of the real lock screen, so
  its own clock and full-screen dim would have hidden the system clock and the password field;
  glances carry their own material because a translucent fill disappears on a bright wallpaper.
- Panels are reused across refreshes inside the same screen set, so KatiKati's 20-second bridge
  publish no longer rebuilds and re-pins (and visibly blinks) the cards.
- The takeover prompt gains a **Lock screen** row. It is offered, never assumed: the overlap that
  pre-selects rows stays wallpaper + desktop widgets, so taking a wallpaper never silently takes
  the lock screen. Taking it enables Wijeti's cards with KatiKati's own detail setting and writes
  KatiKati's `com.katikati.wijeti.delegated.lockScreen` hand-off key.
- Cards sit in the middle band of the screen. The system draws its clock above and the avatar,
  name and password field below, and the stack had been landing on the password area.
- A calendar card shows the date — the lock screen shows the time but no date — plus up to three
  upcoming events, or **No events** when the bridge has none.
- Settings › Wallpaper › Lock screen › **Cards** picks which cards the surface draws (Calendar,
  Weather, Now playing, Glances). Settings files written before this show all of them; an empty
  list stays empty.
- Fixed: after an unlock the panels stayed alive in the private space (which is what keeps them
  pinned), so "we have panels" let the next KatiKati publish put the cards back over the desktop.
  The surface now tracks whether it is actually showing and only refreshes then.
- `--take-over` runs the prompt's Take Over action for every offered surface and keeps running;
  `--lock-screen-preview` draws the surface for a few seconds without locking, and logs the content
  plus the space read-back (`overlay pinned space=N pinned=1/1`).

## 0.2.1-beta.1

Widget Library and desktop layout fixes.

- A broken library is recoverable: the error state names the problem, shows the path it looked
  in, and offers **Choose Folder…**, **Restore Bundled Widgets**, **Copy Diagnostics** and
  **Reveal**. A chosen folder is remembered, and is ignored again if it stops containing a
  catalog. The same notice appears above the gallery when imported widgets still list. In a
  packaged app the bundled library lives inside the signed bundle, so Restore copies it into
  `~/Library/Application Support/Wijeti/Library` and reads the library from there.
- `--restore-presets` runs that recovery headlessly and logs the result, so a packaged build can
  prove the path works without a mouse.
- Widget names no longer truncate: cards, list rows and the inspector wrap to two lines with the
  full name in the tooltip, and status badges moved to the card footer so names get the row.
- Finding widgets: a count beside every category in the sidebar, and an **All / On Desktop /
  Free to Add** filter next to the result count.
- The preview pane reports its state — **Live preview**, **Loading**, **Unavailable** — and a
  failed preview explains itself with **Try Again**.
- Destructive actions are named: **Remove <widget> from Desktop…** in menus and the inspector,
  instead of a bare **Remove** or an unlabelled bin beside the status badge.
- Bundled presets no longer overlap on a fresh install: the welcome card moved below the clock,
  the quote joined the left rail, and the 8-ball and calendar moved clear of their neighbours.

## 0.2.0-beta.1
See [RELEASE_NOTES.md](RELEASE_NOTES.md).

## 0.1.0-beta.1
See [RELEASE_NOTES.md](RELEASE_NOTES.md).
