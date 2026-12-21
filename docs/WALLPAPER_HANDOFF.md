# KatiKati wallpaper handoff

Current KatiKati delegates wallpaper and lock-screen surfaces to Wijeti. The
older switchable bridge is recorded in KatiKati commits `c327cd36` and
`0f2aaea4`. Commits `3df1eb64` and `19b4683c` retired the old painters.
Run both apps on builds that agree on ownership. Older KatiKati builds that
still paint must release their wallpaper before Wijeti takes over.

Wijeti already integrates the DW-13 terrain rotation, solar and lunar logic,
capture store, bridge settings importer, and wallpaper/animation hosts.
KatiKati commits `4b8fc9e4`, `09cb69b5` and `eaa12b1d` document the source
work. The Aesthetic experiment is documented in the still photo folder guide.

## Using the migrated feature

- Start in Wallpaper → Still. The Off-to-active transition previews the scene
  for each display. Cancel keeps the current desktop. With no photo folder,
  the built-in renderer selects distinct terrain on a typical multi-display
  setup. Existing pins apply to all displays. Display UUIDs retain their
  rotation slots across reconnects.
- Switching Still off or quitting restores pictures the session applied, as
  long as the desktop still shows them. Initial paint requires an archived
  original for each target. Captured originals live beside the settings file
  and outside the renderer cache.
- With a still scene, add Wijeti's Digital Clock from the widget library if
  you want a desktop clock. Depth scenes have their own Clock module switch.
  For the lock screen, enable cards and add Clock explicitly. The lock card
  shares the Digital Clock's time and date formatting and uses the studio's
  Borderless, Frosted and Obsidian treatments. Procedural wallpaper files
  contain scenery and atmosphere.

## Verification

Run the focused checks with:

```sh
swift test --filter 'WallpaperParityTests|WallpaperPlanTests|LockScreenSettingsTests|LockScreenThemeFacetTests'
```

The parity checks render all seven nature scenes with fixed inputs in a
temporary output directory and test the animation windows using their owning
AppKit instance. For a live handoff, use two displays and a test macOS session:
record the two original pictures, start both current apps, preview and enable
Still, then disconnect and reconnect a monitor. Compare the scenes and toggle
animation. Quit each app in both orders. Verify the original pictures are
restored and that changing a wallpaper manually is respected. Test the depth
Clock module and the lock-screen Clock card enabled and disabled separately,
including unlock. Clean up the test session after observing restoration.

The handoff probes passed for seven distinct image files, animation on/off/on
on two connected displays, persisted display slots, restore after the source
was removed, and the Clock card's opt-in settings. They did not change the
desktop picture or lock the session. The two-app lifecycle and real lock and
unlock checks are still open.
