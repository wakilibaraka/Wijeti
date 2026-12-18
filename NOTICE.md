# Third-party notices

Wijeti is licensed under the GNU General Public License v3.0 (see `LICENSE`). It bundles and builds on the following components, each
under its own license. The complete corresponding source for everything shipped in the app is in this
repository (`server/` is the unmodified engine source).

| Component | Use | License |
| --- | --- | --- |
| [Übersicht](https://github.com/felixhageloh/Uebersicht) widget engine (`server/`) by Felix Hageloh | Widget runtime, run as a separate process | GPL-3.0 (see `server/package.json`) |
| [Node.js](https://nodejs.org) (`node-arm64` / `node-x64`) | Runs the widget engine | MIT, Copyright Node.js contributors. Full text: <https://github.com/nodejs/node/blob/main/LICENSE> |
| [Sparkle](https://sparkle-project.org) | Automatic updates | MIT, Copyright (c) 2006-2013 Andy Matuschak and others |
| [MediaRemoteAdapter](https://github.com/ungive/mediaremote-adapter) | The lock card's music fallback: a one-shot `perl` read of the system Now Playing when no app is publishing to the bridge | MIT |
| Bundled widgets (`Resources/presets/`) | Example widgets | Per widget; `liquid-glass-calendar.widget/LICENSE` applies to that widget |
| npm dependencies of the widget engine (`server/node_modules`) | Engine dependencies | Each package's own license, included in its folder |
| [Aerial](https://github.com/AerialScreensaver/Aerial) by Guillaume Louel and contributors | Aerial catalogue format, expansion manifests, and the auto-pause/guard feature set that this app reimplements | MIT |
| [WallpaperMachine](https://github.com/MMFoundation/WallpaperMachine) | Architectural reference only: per-display desktop surfaces and a single media/state session feeding every surface | GPL-3.0 — no source copied |
| [hazel](https://github.com/harryfrzz/hazel) | Architectural reference only: desktop-level video `NSWindow` and looping playback | GPL-3.0 — no source copied |
| [Equinox](https://github.com/rlxone/Equinox) by Roman Chistyakov (rlxone) | Dynamic wallpaper format reference: the `apple_desktop` solar / `h24` / `apr` metadata layout and the Solar / Time / Appearance studio workflow that this app reimplements | MIT with an additional restriction clause — no source copied |
| [Turquoise mountain lake](https://commons.wikimedia.org/wiki/File:Turquoise_mountain_lake_(Unsplash).jpg) by Volker Schnäbele | Eberlsee depth scene (`wallpapers/packs/eberlsee-6k/`): cropped to 16:9 at 6000×3375 and foreground mask added | CC0 1.0 Universal (public domain dedication) |
| [Long mountain valley](https://commons.wikimedia.org/wiki/File:Long_mountain_valley_(Unsplash).jpg) by Robert Ruggiero | Connemara depth scene (`wallpapers/packs/connemara-6k/`): cropped to 16:9 at 6000×3375 and foreground mask added | CC0 1.0 Universal (public domain dedication) |

Wijeti itself is GPL-3.0, so the GPL references above are licence-compatible; they are listed
because the design was studied, not because their code is bundled. The live-wallpaper engine,
display topology, occlusion measurement and catalogue parser in `Sources/` are original to this
repository.

`SolarCalculator` implements the public-domain NOAA solar position equations directly; Equinox's
`SolarNOAA` code is not copied. Equinox's own license adds a restriction clause beyond MIT, so it is
cited as a format and workflow reference only, and the encoder, scheduler and studio here are
original to this repository.

The MIT license requires this notice to accompany copies of the software:

> Permission is hereby granted, free of charge, to any person obtaining a copy of this software and
> associated documentation files (the "Software"), to deal in the Software without restriction,
> including without limitation the rights to use, copy, modify, merge, publish, distribute,
> sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is
> furnished to do so, subject to the following conditions: The above copyright notice and this
> permission notice shall be included in all copies or substantial portions of the Software. THE
> SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED.
