# Aesthetic — photographic time-of-day pack

Five photographic wallpapers at **5120 × 2880**, one per solar phase, composed like the
lock-screen layouts they were designed from: a very large thin clock, the date above it,
a weather column, and one glass widget group — a now-playing card, a month calendar, a
day counter or index rows with ring gauges.

| file | phase | the picture | widget group |
| --- | --- | --- | --- |
| `dawn.jpg` | `dawn` | snow-covered town under a stratovolcano, first blue light | weather · now playing |
| `day.jpg` | `day` | suspension bridge and skyline under a summer noon sky | weather · month calendar |
| `golden.jpg` | `golden` | Tuscan hills and a pond at golden hour | weather · day counters |
| `dusk.jpg` | `dusk` | mirror-still alpine lake, pink backlight on the ranges | weather · index rows · rings |
| `night.jpg` | `night` | a lit store on a snowy street, deep blue night | weather · now playing |
| `default.jpg` | — | copy of `day.jpg`, the fallback key | weather |

## Using the pack

Settings › Wallpaper › **Choose Folder…** and point it at this folder. The engine's own
pack rules then pick the file:

- **Time** mode → `<phase>.jpg` (`dawn`, `day`, `golden`, `dusk`, `night`).
- **Weather** mode → `default.jpg` (this pack has no per-sky variants), so set the mode to
  **Time** or **Both** to see the picture change with the clock.
- **Both** mode → `<phase>.jpg`, then falls back to `default.jpg`.

The picture is repainted at each solar-phase boundary the app already computes from the
sun times — no timer of its own, and nothing re-renders while the phase holds.

## What is baked in

The time, date, temperature and widget values are **part of the artwork**, not live data:
each frame carries the hour that phase usually sits at. They are a wallpaper design, not a
lock screen — the app's own clock, weather and widgets still draw over the desktop as
usual.

Base photography is generated art (not a photograph of a real place), upscaled to 5K with
a grain pass so it holds at Retina sizes; fine detail is softer than a native 5K capture.
