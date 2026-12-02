#!/bin/bash
# Video-wallpaper livecheck.
#
# Builds a four-second clip with ffmpeg, launches the app against an isolated settings folder
# with the live-video engine enabled, and reads back the engine's own log lines: one desktop
# window per display, the playlist it resolved, and whether frames are running. Nothing in the
# user's real Wijeti settings is read or written, and the desktop is restored when the app quits.
#
# Usage: Scripts/livecheck-video.sh [path-to-WijetiApp]
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

APP="${1:-build/arm64/Wijeti.app/Contents/MacOS/WijetiApp}"
if [ ! -x "$APP" ]; then
  echo "No app at $APP — run Scripts/build-app.sh first."
  exit 1
fi
if ! command -v ffmpeg >/dev/null 2>&1; then
  echo "ffmpeg is required to make the test clip (brew install ffmpeg)."
  exit 1
fi

ROOT=$(mktemp -d /tmp/wijeti-video.XXXXXX)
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

ffmpeg -loglevel error -f lavfi -i "testsrc=size=960x540:rate=30:duration=4" \
  -pix_fmt yuv420p -y "$ROOT/clip.mp4" || exit 1

python3 - "$ROOT" <<'PY'
import json
import pathlib
import sys

root = pathlib.Path(sys.argv[1])
settings = {
    "isEnabled": True,
    "videosFolder": str(root),
    "arrangement": "independent",
    "playbackRate": 1.0,
    "rotation": 0,
    "transition": "crossfade",
    "transitionDuration": 0.5,
    "autoAdvance": True,
    "autoAdvanceInterval": 15,
    "advanceWhilePaused": True,
    "guards": {
        "pauseWhenCovered": True,
        "coverageThreshold": 0.6,
        "pauseOnBattery": False,
        "pauseInLowPowerMode": False,
        "pauseUnderThermalPressure": True,
        "pauseWhileCameraInUse": False,
    },
    "playlist": [],
}
(root / "settings" / "DesktopVideo.json").write_text(json.dumps(settings, indent=2))
PY

PORT=$((41600 + RANDOM % 400))
"$APP" --settings "$ROOT/settings" --widgets "$ROOT/widgets" --port "$PORT" >"$LOG" 2>&1 &
PID=$!
sleep 10

echo "--- video wallpaper log ---"
grep -o "video wallpaper:.*" "$LOG" | head -20

fail=0
check() {
  if grep -qE "$1" "$LOG"; then
    echo "ok   $2"
  else
    echo "FAIL $2"
    fail=1
  fi
}
check "video wallpaper: ready [1-9][0-9]* display" "surface(s) ready for connected display(s)"
check "video wallpaper: desktop window" "a desktop-level window exists"
check "video wallpaper: playing" "playback started"

if grep -qiE "\berror\b|crash|failed to" "$LOG"; then
  echo "--- errors in the log ---"
  grep -iE "\berror\b|crash|failed to" "$LOG" | head -10
  fail=1
fi

if [ "$fail" -eq 0 ]; then
  echo "RESULT: PASS"
else
  echo "RESULT: FAIL"
  echo "log: $LOG (kept until the script exits)"
  cp "$LOG" /tmp/wijeti-video-livecheck.log
  echo "copied to /tmp/wijeti-video-livecheck.log"
fi
exit "$fail"
