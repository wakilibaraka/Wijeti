# Changelog

## Unreleased

- Still wallpaper previews each display's scene before activation and remembers display assignments
  across reconnects. Wijeti waits for a running KatiKati to release the wallpaper, saves restore
  assets before painting, and respects desktop pictures changed outside the session.
- The lock-screen studio has an opt-in Clock card. The still-photo folder review shows exported
  image dimensions before applying a pack.

Interactive desktop layout editing, follow-ups.

- Edit Desktop Layout (⌘E): select a widget for eight resize handles and a toolbar (lock, scale,
  z-order, reset size, hide); drag to move, drag a handle to resize (corners scale, sides resize one
  axis); edges and centres snap to other widgets and the screen, ⌥ snaps to an 8 pt grid, and ⌘
  bypasses snapping for free placement. Locked widgets cannot be moved or nudged unless you hold ⌘
  (or ⌘⌥), which moves them without unlocking them. Arrow keys nudge 1 pt (10 pt with ⇧), ⌘Z /
  ⇧⌘Z undo and redo, and Esc deselects then exits. Geometry is saved per display and restored on
  launch.
- Widgets no longer carry a per-widget window level: every widget shares one canvas per display and
  layer, and an OS window level applies to a whole window, so a per-card level could only ever be
  draw order. Draw order is now expressed solely through `zIndex`. The stored `WidgetWindowLevel`
  field was removed to avoid implying OS-level placement that the shared canvas cannot provide.
- README and this changelog document the layout editor shortcut and controls.
- Outside the editor, `⌘`-drag on the desktop moves the widget under the pointer (`⌥` adds the 8 pt
  grid) without opening an overlay first. The drag is ignored where another app's window is on top,
  so a `⌘`-drag inside a browser still belongs to the browser, and the click is only swallowed once
  the pointer actually travels. The origin and size conversions live in `WidgetDrag`, covered by
  tests.
- The editor asks the web pages for their widget rectangles before it draws, so the overlay is not
  empty on the first open; a capture that never answers still opens it after two seconds.
- `--edit-layout` opens Edit Desktop Layout at launch.
- The desktop drag now spells out both halves of the gesture: `⌘`-drag moves a widget, `⌘⌥`-drag
  moves one that is locked (a plain `⌘`-drag leaves a locked widget where it is), `⌥` adds the 8 pt
  grid. The decisions live in `WidgetDragPolicy`, next to the geometry they act on.
- `--drag-smoke <file>` runs one modifier-drag through the coordinator's real begin/update/end path
  and writes `id: (x,y) -> (x,y)` to the file, so a packaged build can prove the gesture moves a
  widget on screen without a synthetic mouse.

Music without KatiKati, and a stack order you choose.

- The music card no longer needs KatiKati running. While KatiKati is up, its bridge is used as
  before; with it closed, Wijeti reads the system's own Now Playing one-shot through the bundled
  MediaRemote adapter (`perl mediaremote-adapter.pl … get`), which covers every player including
  YouTube Music. The bridge file is no longer trusted once its writer is gone — its pid is checked —
  so a closed KatiKati cannot freeze the last track on the lock screen forever. No adapter, no perl
  or no track simply means no card; `--now-playing` prints what the fallback reads.
- The card list in the studio **is** the stack order: drag a row to reorder, tick one to add it at
  the end, and the saved layout draws the cards in exactly that order — the surface iterates the
  saved list rather than the enum. Order survives a reload, and duplicates or unknown names in a
  hand-edited file are dropped.

A studio you can design in, and a dock it can be seen to respect.

- The studio opens as large as the display allows with the preview centred, and the preview is a
  **real-size lock screen scaled down** — `LockScreenSurfaceView` at the display's point size — so
  card widths, the clock and the card positions are in the proportions the lock screen really has.
  **Fit / 150% / 200%** zooms for reading text. The card and preset panels are compact lists sized
  to the window instead of leaving half of it empty.
- Cards are clamped into the band between the clock and the password field when they are drawn, so
  a tall vertical stack can no longer climb over the time; an oversized stack is centred in the
  band rather than overhanging either end.
- **Desktop Widgets** in the menu bar carries the placement controls next to the widgets they
  affect: *Keep clear of KatiKati's dock* with the dock's measured height beside it, *Warn when
  widgets overlap*, and **Lock Screen Studio…**. The app menu gains **Lock Screen Studio…** (⇧⌘L),
  and Settings › Widgets gains the overlap-warning switch.
- Widgets may overlap. Wijeti names the pair once when it happens and says where to silence it;
  the warning is a note, not a correction, and can be switched off in either place.
- The dock band KatiKati publishes (46 pt on this Mac, trimmed with the shared 8 pt gap) is
  reserved before anything is placed, for the native canvases and the web layers alike.

A lock screen studio: design the cards, place them, see it live.

- **Settings › Wallpaper › Lock screen › Design…** (or `--show-lock-studio`) opens a window whose
  preview is the lock surface itself. `LockScreenSurfaceView` draws both, so what is previewed is
  what the overlay renders rather than a look-alike that can drift from it. It re-reads the bridge
  every five seconds, and **Preview on my screen** flashes the real overlay for fifteen seconds.
- Cards are placed by dragging them on the preview. The anchor is saved normalised (0…1) and
  clamped at draw time against the measured stack, so a wide stack can never sit half off the
  screen; saved values are limited to a band that keeps the cards clear of the clock above and the
  password field below. Scale (0.75–1.5), spacing and a vertical stack are saved with it.
- Five place presets (Middle, Below the clock, Above the field, Right side, Left rail) and five
  whole-set presets (Essentials, Music first, Day ahead, Minimal, Everything) set the cards and
  the placement in one click.
- Two new cards: **Battery** (charge and charging state; absent on a Mac that has no battery) and
  **Next up** (a countdown to the soonest real event, falling back to a holiday only when nothing
  else is coming).
- Six cards no longer run off the edge: the row wraps onto centred lines at 780 pt.
- The card kinds moved to `WijetiCore`, so presets, settings and their tests need no screen.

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
- The calendar card also carries Christian and Islamic holidays by default, computed on the machine
  for the next 60 days: fixed feasts and the movable ones off the Gregorian computus (Good Friday,
  Easter, Ascension, Pentecost), and the Islamic dates from Foundation's Umm al-Qura calendar
  (New Year, Ashura, Mawlid, Ramadan, Eid al-Fitr, Arafah, Eid al-Adha). They merge with the
  user's events in time order, count down as *Today* / *Tomorrow* / *Nd*, and keep their names
  under busy-only detail because a public feast is not private. Dots are gold for Christian and
  green for Islamic dates; an Islamic date is the computed one and can differ a day from a local
  sighting.
- Settings › Wallpaper › Lock screen › **Cards** picks which cards the surface draws (Calendar,
  Weather, Now playing, Glances). Settings files written before this show all of them; an empty
  list stays empty.
- Fixed: after an unlock the panels stayed alive in the private space (which is what keeps them
  pinned), so "we have panels" let the next KatiKati publish put the cards back over the desktop.
  The surface now tracks whether it is actually showing and only refreshes then.
- The **Now playing** card finally has a track to draw. Busy-only detail redacted music metadata
  out of the shared bridge, so the file arrived with a duration and no title and the card's
  `title != nil` test never passed. Busy-only is the calendar switch — its row says "Event
  detail" — so it now hides event names only; music titles and artists pass through, as they do on
  the system's own lock screen. Both copies of the bridge contract changed together (KatiKati's
  `Vendor/WijetiBridge` is verbatim and hashes the same).
- Cards are capped at 250 pt wide. The calendar rows carry a `Spacer` before their countdown, so
  one card could take the whole width and push the others to the screen edges.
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
