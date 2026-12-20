# Vinyl Turntable

The Vinyl Turntable is a desktop surface with a photorealistic record deck on top of the
current wallpaper. It reads the track that Music or Spotify is playing and moves the record,
label, sleeve and tonearm to match.

## What you need

- Music or Spotify, with a track playing. No login and no setup.
- Nothing else. When no track plays, the deck shows a printed house sleeve and parks the arm.

## Where it lives

- The surface sits at desktop level, one step above the still wallpaper. App windows cover it as
  usual, and clicks pass through the room to the desktop.
- The deck shows on the main display by default. With more than one screen, the Vinyl panel
  offers **Main display**, **All displays** or **Chosen display**.
- The deck parks above the Dock.

## Turning it on

- Wallpaper tab, then the **Vinyl** gallery. Pick one of three looks:
  - **Listening Room** — daylight desk, natural oak.
  - **After Hours** — warm lamp, walnut desk, framed art.
  - **Turntable Only** — the deck alone, over your own wallpaper.
- Each card shows the live stage with the current record on it.

## What moves

- While a song plays, the platter spins at 33 rpm (or the speed you set), the label and sleeve
  show the artwork, and the tonearm tracks the groove from the first to the last track.
- When a new song starts, the arm lifts off the record, then settles onto the new groove.
- On pause, the platter coasts to a stop, the arm swings back to its rest, and the room glow
  sits still. Then the scene stops asking for new frames: it shows one still picture and uses no
  drawing time until something changes.
- The track title and time sit on the brass now-playing strip under the deck.

## Touch and controls

Turn on **Touch the deck** in the Vinyl panel to scratch the record, cue the arm and use the
deck's buttons.

- Drag sideways across the record to turn it. A fast drag coasts a little on release, then the
  record eases back to the playback position, so the label stays in step with the song.
- Drag on the arm on the right to lift it off the record. On release, it drops back onto the
  groove.
- Tap the lamp at the front right to play or pause. Tap the two round buttons left of it to go
  to the previous or next track. The menu bar popover has the same three controls at all times.
- Touch covers only the deck's own rectangle with a thin window. The rest of the desktop stays
  clickable, and dragging or tapping never takes focus from your app.

## Spaces, full-screen apps and Mission Control

The deck is part of the desktop, not a window on top of other apps.

- It appears on every desktop Space.
- It stays put during Mission Control and Space switching.
- It does not float over a full-screen app. While a full-screen app is in front on its Space, the
  deck is hidden; it is there again when you return to the desktop Space or leave full screen.
- Only the deck rectangle takes drags (and only while touch is on). Clicks on the room pass
  through to the desktop.

## Auto-pause

Some conditions stop the deck so the Mac is not working for a picture nobody sees. The deck
resumes as soon as the condition clears. The Vinyl panel shows the reason it is paused right
now.

Coverage is measured for each display on its own. A covered second screen does not freeze a
deck you are looking at. The other conditions (battery, power and heat) apply to the whole Mac.
On a single display with no windows on top, the deck does not pause at all.

- **Pause when covered** — stops when windows cover the set share of the deck's own display
  (60% by default). Raise or lower the threshold with the **Covered** slider.
- **Pause on battery** — off by default.
- **Pause in Low Power Mode** — on by default.
- **Pause under thermal pressure** — on by default.
- **Pause while the camera is in use** — off by default.

A guard freezes the scene at once, without coasting.

## Wake-ups when quiet

The controller reads what is playing and whether the deck may move on a timer. The timer is
short while a song plays or the deck is visible, and longer when the song is paused or the deck
is covered. While every deck is covered, the media read is suspended completely; it runs once
more as soon as coverage clears.

| State | Media read | Guard check |
| --- | --- | --- |
| Playing, visible | 2 s | 2 s |
| Paused or idle, visible | 6 s | 2 s |
| Paused for Low Power Mode, thermal, battery | 6 s | 6 s |
| Covered by windows | suspended | 15 s |

## Where the settings live

`~/Library/Application Support/Wijeti/Vinyl.json`. The file is written only when you change a
setting; hand edits are clamped on read, so a bad value cannot spin the platter out of range.

## For developers

- `Sources/WijetiCore/Vinyl/VinylSceneConfig.swift` — scene settings, display choice, guards.
- `Sources/WijetiCore/Vinyl/VinylMechanics.swift` — platter and tonearm math, frame policy,
  poll policy, scratch math.
- `Sources/WijetiMacOS/Wallpaper/VinylStageView.swift` — backdrop, glow, deck canvas, sleeve,
  strip and settle logic.
- `Sources/WijetiMacOS/Wallpaper/VinylTouch.swift` — touch state and the overlay view.
- `Sources/WijetiMacOS/Wallpaper/VinylTurntableController.swift` — media, guards, timers, displays.
- `Sources/WijetiMacOS/Wallpaper/VinylTurntableSurface.swift` — per-display window and touch panel.
- `Tests/WijetiCoreTests/VinylSceneTests.swift` — settings, mechanics, frame and poll policies.
- `Tests/WijetiMacOSTests/VinylSnapshotTests.swift` — reference pictures: After Hours paused,
  Listening Room paused, Turntable Only paused, and After Hours playing with artwork. Run with
  `VINYL_RECORD_SNAPSHOT=1` to accept a deliberate look change. The comparison allows a small
  per-pixel difference (fonts and the GPU can differ a little between machines); a real look
  change moves the average colour.

Runtime log lines start with `vinyl scene:` (frames and settle) and `vinyl turntable:` (guards,
windows, animating).
