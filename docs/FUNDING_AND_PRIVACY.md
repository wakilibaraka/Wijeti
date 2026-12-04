# Funding and privacy

Two promises this project makes, written down so a future change has to argue with them.

## Funding

- **Every shipped feature is free and unlocked.** No widget, wallpaper engine, HUD module, scene
  or setting is held back behind a purchase, a subscription, a trial or an account.
- **There is no nag surface.** No review prompts, upgrade banners, countdown offers or recurring
  donation modals. See [NO_NAG_INVARIANT.md](NO_NAG_INVARIANT.md) for the full inventory and the
  automated guard that enforces it.
- **Support is passive.** The GitHub Sponsors and PayPal links in `README.md` and the app's About
  panel are the only funding surfaces; nothing opens them on the user's behalf.
- Any future paid unlock or supporter tier is a **new product decision** — it needs its own
  licensing review and implementation plan, and it must not turn any existing feature into a
  locked one.

## Privacy: Wijeti's own guarantees

Wijeti has no telemetry, no crash-analytics SDK, no advertising identifier and no device
fingerprint. It does not create an account, and the app works offline for everything that is
local: widgets, wallpapers, HUD, telemetry, lock screen.

Everything Wijeti itself can contact:

| Destination | When | What is sent |
| --- | --- | --- |
| `raw.githubusercontent.com` (Sparkle appcast) | An update check | Nothing but the feed request |
| `raw.githubusercontent.com` / GitHub releases (community catalog, hosted widget downloads, wallpaper metadata) | Browsing or installing from the community library | The request for the file the user picked |
| `api.open-meteo.com` | The Weather widget / menu-bar weather, on its refresh interval | Coordinates for the place being shown |
| `api.lyrics.ovh` | The Song Lyrics preset while it is on the desktop | Track title and artist |
| `api.coingecko.com` | The Crypto Ticker preset while it is on the desktop | Ticker symbols |
| `127.0.0.1` | Always, between Wijeti and its bundled widget server | Nothing leaves the Mac |

Nothing else is contacted at launch, in the background, or while idle. A speed test (when one is
added) will be an explicit user action and will say which service it uses.

## What Wijeti cannot vouch for

Widgets the user installs are **user-chosen code**, not Wijeti code. A community or hand-written
JSX widget runs inside the bundled Übersicht runtime with the user's own permissions, and it may
call `fetch`, `XMLHttpRequest` or a shell command. Wijeti shows a review sheet before installing a
widget that declares shell commands, and the Permissions pane exists so a grant is deliberate, but
the traffic such a widget generates is the widget author's choice, not a Wijeti guarantee.

The same applies to imported wallpaper packs and live feeds: their URLs are contacted when the
user applies them.
