# No-nag invariant

**Wijeti never shows an unprompted nag surface.** This is a product invariant, not a preference,
and `Scripts/check-no-nag.sh` fails the build when it is broken.

## What the invariant forbids

- Store-review prompts (`SKStoreReviewController`, `requestReview(in:)`, or any "Rate Wijeti" modal).
- "Upgrade to Pro" banners, paywalls, locked features or countdown offers.
- Recurring donation or "support us" modals, on launch, on wake, or on any widget interaction.
- Permission or Automation dialogs fired as a side effect of launch, window display, widget mount,
  or a passive metadata read.
- Any window, panel, sheet or toast that appears without the user asking for it.

What it permits: the first-run onboarding (once, on a fresh install), a window the user opened,
a sheet the user's own action produced, a toast that answers something the user just changed, and
system permission prompts that follow a click on **Allow** in Settings → Permissions, or a click on
  the small Allow button on a widget that needs that permission.

## Presenter inventory

Every surface that can appear, and the only path that may show it:

| Surface | File | Shown by |
| --- | --- | --- |
| Widget Library window | `Sources/WijetiMacOS/WidgetLibraryWindow.swift` | ⌘L, the menu bar, `wijeti://library`, or finishing onboarding |
| Preferences window | `Sources/WijetiMacOS/PreferencesWindow.swift` | ⌘, or the menu bar |
| Onboarding | `Sources/WijetiMacOS/OnboardingWindow.swift` | First launch only (`OnboardingDidComplete`), or **Welcome Tour** in Settings |
| KatiKati takeover | `Sources/WijetiMacOS/TakeoverWindow.swift` | After onboarding, when KatiKati is running — the user chooses |
| Lock Screen Studio | `Sources/WijetiMacOS/LockScreen/LockScreenStudioWindow.swift` | Selecting Lock Screen in the library |
| Add Widget sheet | `Sources/WijetiMacOS/AddWidgetSheet.swift` | ⌘N or **Add Widget…** |
| Customize sheet | `Sources/WijetiMacOS/WidgetLibraryView.swift` | Immediately after the user imports a widget |
| Command review sheet | `Sources/WijetiMacOS/WidgetLibraryView.swift` | Installing a community widget that runs shell commands |
| Library alert | `Sources/WijetiMacOS/WidgetLibraryView.swift` | A failed action the user started (e.g. remove) |
| Permissions alert | `Sources/WijetiMacOS/PermissionsSettings.swift` | **Allow** / **Open Settings** in Permissions |
| Warning toast | `Sources/WijetiMacOS/WarningToast.swift` | A placement change the user just made (dock overlap, stacking) |
| Desktop surfaces | `DesktopWindow`, `MusicDockWindow`, `OverlayController`, wallpaper surfaces | Passive: they never take key focus and never open on their own |
| Sparkle update prompt | `Sources/WijetiMacOS/UpdateController.swift` | **Check for Updates**, or the user's own "check automatically" toggle |
| Critical telemetry alert | `Sources/WijetiMacOS/System/TelemetryAlertNotifier.swift` | The user's own **Alert when critical** toggle in a System Telemetry widget's inspector; off by default |

## How the guard works

`Scripts/check-no-nag.sh` checks three things a future change could reintroduce by accident:

1. No review-prompt API and no paywall/upsell copy anywhere in `Sources/`.
2. `askUser: true` (the Automation consent prompt) appears only in `PermissionProbe.swift`, so
   consent stays a click in Settings → Permissions.
3. `onboarding.show(` is called only from the app delegate's first-run path and the explicit
   Welcome Tour action.

`Scripts/release.sh` runs the guard before it builds, so a release cannot ship around it. Add a
rule to the script before adding a surface the inventory above does not list.
