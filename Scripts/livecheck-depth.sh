#!/bin/bash
# Depth-wallpaper livecheck.
#
# Launches the built Wijeti.app against an isolated temp settings folder with the 4-layer
# Depth Wallpaper engine enabled (`fuji-express-depth` + preview Music Dock + Companion HUD),
# verifies real desktop-level AppKit windows are created with their foreground mask loaded,
# optionally captures per-display screenshots (`--shots <dir>`), and tears down cleanly
# without touching the user's real settings.
#
# Usage: Scripts/livecheck-depth.sh [--shots <dir>] [path-to-WijetiApp]
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

SHOTS_DIR=""
if [ "${1:-}" = "--shots" ] && [ -n "${2:-}" ]; then
  SHOTS_DIR="$2"
  shift 2
fi

APP="${1:-build/arm64/Wijeti.app/Contents/MacOS/WijetiApp}"
if [ ! -x "$APP" ]; then
  echo "No app at $APP — run Scripts/build-app.sh first."
  exit 1
fi

ROOT=$(mktemp -d /tmp/wijeti-depth.XXXXXX)
mkdir -p "$ROOT/settings" "$ROOT/widgets"
LOG="$ROOT/app.log"
PID=""
cleanup() {
  if [ -n "$PID" ]; then
    kill "$PID" 2>/dev/null
    wait "$PID" 2>/dev/null
  fi
  rm -rf "$ROOT"
}
trap cleanup EXIT

python3 - "$ROOT" <<'PY'
import json
import pathlib
import sys

root = pathlib.Path(sys.argv[1])
settings = {
    "isEnabled": True,
    "activePackID": "fuji-express-depth",
    "phaseOverride": "day",
    "companions": {
        "showTopCenterPill": True,
        "showBatteryWidget": True,
        "showCalendarWidget": True,
        "showMusicDock": True,
        "musicDockTheme": "frosted-dark",
        "musicDockIdleBehavior": "auto-hide",
        "musicDockPinnedToReference": True,
        "previewMusicDockWhenIdle": True,
        "displayPolicy": "main-only",
    },
}
(root / "settings" / "DepthWallpaper.json").write_text(json.dumps(settings, indent=2))
PY

PORT=$((41700 + RANDOM % 300))
"$APP" --settings "$ROOT/settings" --widgets "$ROOT/widgets" --port "$PORT" >"$LOG" 2>&1 &
PID=$!
sleep 9

if [ -n "$SHOTS_DIR" ]; then
  mkdir -p "$SHOTS_DIR"
  for d in 1 2; do
    screencapture -x -D "$d" "$SHOTS_DIR/display-$d.png" 2>/dev/null || rm -f "$SHOTS_DIR/display-$d.png"
  done
  ls -la "$SHOTS_DIR" || true
fi

echo "--- depth wallpaper log ---"
grep -o "depth wallpaper:.*" "$LOG" | head -20

fail=0
check() {
  if grep -qE "$1" "$LOG"; then
    echo "ok   $2"
  else
    echo "FAIL $2"
    fail=1
  fi
}

check "depth wallpaper: catalog loaded 4 built-in pack\\(s\\)" "built-in depth catalog loaded"
check "depth wallpaper: ready [1-9][0-9]* display" "ready for connected display(s)"
check "depth wallpaper: desktop window .* mask yes" "desktop-level compositor window with foreground mask"
check "depth wallpaper: companion overlay window " "companion HUD window active"
check "depth wallpaper: music dock window " "music dock window active for legacy showMusicDock=true"

if grep -qiE "\berror\b|crash|failed to" "$LOG"; then
  echo "--- errors in the log ---"
  grep -iE "\berror\b|crash|failed to" "$LOG" | head -10
  fail=1
fi

if [ "$fail" -eq 0 ]; then
  echo "RESULT: PASS"
else
  echo "RESULT: FAIL"
  cp "$LOG" /tmp/wijeti-depth-livecheck.log
  echo "copied log to /tmp/wijeti-depth-livecheck.log"
fi
exit "$fail"
