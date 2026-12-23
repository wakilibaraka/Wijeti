#!/bin/bash
# One-command isolated livecheck for the packaged app.
#
# Checks three things against a throwaway settings/widgets folder and a random port:
#   1. A real `.wijeti` theme import with a widget folder installs the widget and scene.
#   2. `--settings` runs use their own defaults suite and leave the real preferences untouched.
#   3. Helpers stop on quit, and an orphaned helper from a force-killed run is reaped at launch.
#
# Usage: Scripts/livecheck.sh [path-to-WijetiApp]
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

APP="${1:-build/arm64/Wijeti.app/Contents/MacOS/WijetiApp}"
if [ ! -x "$APP" ]; then
  echo "No app at $APP — run Scripts/build-app.sh first."
  exit 1
fi

ROOT=$(mktemp -d /tmp/wijeti-livecheck.XXXXXX)
PID=""
LOG="$ROOT/app.log"
FAIL=0

descendants() {
  local parent="$1" child
  for child in $(/bin/ps -axww -o pid=,ppid= | awk -v p="$parent" '$2 == p { print $1 }'); do
    echo "$child"
    descendants "$child"
  done
}

cleanup() {
  if [ -n "$PID" ]; then
    local kids
    kids="$(descendants "$PID" | tr '\n' ' ')"
    kill -TERM "$PID" 2>/dev/null
    for _ in $(seq 1 50); do
      kill -0 "$PID" 2>/dev/null || break
      sleep 0.1
    done
    kill -KILL "$PID" 2>/dev/null
    for kid in $kids; do kill -TERM "$kid" 2>/dev/null; done
    sleep 0.2
    for kid in $kids; do kill -KILL "$kid" 2>/dev/null; done
    wait "$PID" 2>/dev/null
  fi
  rm -rf "$ROOT"
}
trap cleanup EXIT

stop_app() {
  local pid="$1"
  kill -TERM "$pid" 2>/dev/null
  for _ in $(seq 1 60); do
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.1
  done
  if kill -0 "$pid" 2>/dev/null; then
    kill -KILL "$pid" 2>/dev/null
  fi
  wait "$pid" 2>/dev/null
}

check() {
  if eval "$1"; then
    echo "ok   $2"
  else
    echo "FAIL $2"
    FAIL=1
  fi
}

mkdir -p "$ROOT/settings" "$ROOT/widgets" "$ROOT/drop" "$ROOT/theme/LivecheckPanel.widget"
cat > "$ROOT/theme/LivecheckPanel.widget/index.jsx" <<'JSX'
export const refreshFrequency = false;
export const className = `
  position: fixed;
  top: 200px;
  left: 40px;
  width: 220px;
  padding: 12px;
  background: rgba(18, 18, 22, 0.62);
  color: #f5f5f7;
  border-radius: 12px;
`;
export const render = () => <div>Livecheck theme widget</div>;
JSX
python3 - "$ROOT" <<'PY'
import json
import pathlib
import sys
root = pathlib.Path(sys.argv[1])
manifest = {
    "version": 1,
    "name": "Livecheck Theme",
    "widgets": ["LivecheckPanel.widget"],
    "scenes": [{
        "id": "livecheck-theme",
        "name": "Livecheck Theme",
        "swatchHex": "#38BDF8",
        "packId": "fuji-express-depth",
    }],
}
(root / "theme" / "wijeti-theme.json").write_text(json.dumps(manifest, indent=2))
PY
(cd "$ROOT/theme" && /usr/bin/zip -q -r "$ROOT/drop/Livecheck.wijeti" .) || exit 1

# Fingerprint the real preferences so the isolated run can prove it did not touch them.
REAL_DEFAULTS_BEFORE="$(defaults export com.wijeti.Wijeti - 2>/dev/null | shasum -a 256 | awk '{print $1}')"

PORT=$((42000 + RANDOM % 400))
"$APP" --settings "$ROOT/settings" --widgets "$ROOT/widgets" --port "$PORT" \
  --show-library --drop-widgets "$ROOT/drop" -OnboardingDidComplete YES >"$LOG" 2>&1 &
PID=$!

for _ in $(seq 1 40); do
  grep -q "theme: imported Livecheck Theme (1 scenes, 1 widgets, 0 skipped)" "$LOG" && break
  kill -0 "$PID" 2>/dev/null || break
  sleep 1
done
for _ in $(seq 1 10); do
  grep -q "LivecheckPanel-widget-index-jsx" "$LOG" && break
  sleep 1
done

echo "--- theme + isolation log ---"
grep -E "isolated run:|theme: imported|theme: .* failed|tray installed:" "$LOG" | head -20

SUITE="$(sed -n 's/.*isolated run: defaults suite \([^;]*\);.*/\1/p' "$LOG" | head -1)"
check '[[ -n "$SUITE" ]]' "isolated defaults suite is active"
check 'grep -q "tray installed:" "$LOG"' "menu bar item installed"
check 'grep -q "theme: imported Livecheck Theme (1 scenes, 1 widgets, 0 skipped)" "$LOG"' "theme import reports 1 scene, 1 widget"
check '[[ -f "$ROOT/widgets/LivecheckPanel.widget/index.jsx" ]]' "theme widget folder installed"
check 'grep -q "livecheck-theme" "$ROOT/settings/ScenePresets.json" 2>/dev/null' "theme scene saved to ScenePresets.json"
check 'grep -q "LivecheckPanel-widget-index-jsx" "$LOG"' "imported widget is live in the running app"
check '[[ -f "$ROOT/settings/WidgetSettings.json" ]]' "isolated settings folder is used"

# Capture the helper tree while the app is alive, then quit gracefully.
KIDS="$(descendants "$PID" | tr '\n' ' ')"
stop_app "$PID"
PID=""
sleep 0.5
REAL_DEFAULTS_AFTER="$(defaults export com.wijeti.Wijeti - 2>/dev/null | shasum -a 256 | awk '{print $1}')"
check '[[ "$REAL_DEFAULTS_BEFORE" == "$REAL_DEFAULTS_AFTER" ]]' "real defaults unchanged"
check '[[ ! -e "$HOME/Library/Preferences/$SUITE.plist" ]]' "isolated defaults suite removed on quit"

LEFTOVER=0
for kid in $KIDS; do
  if kill -0 "$kid" 2>/dev/null; then LEFTOVER=1; fi
done
if /bin/ps -axww -o command= | grep -F -- "-s $ROOT/settings" | grep -qv grep; then
  LEFTOVER=1
fi
check '[[ "$LEFTOVER" == "0" ]]' "no helper process left after quit"

# Orphan reaping: force-kill one instance, then launch another and prove it cleans up.
mkdir -p "$ROOT/orphan-settings" "$ROOT/orphan-widgets" "$ROOT/next-settings" "$ROOT/next-widgets"
PORT2=$((PORT + 1))
"$APP" --settings "$ROOT/orphan-settings" --widgets "$ROOT/orphan-widgets" --port "$PORT2" \
  -OnboardingDidComplete YES >"$ROOT/orphan.log" 2>&1 &
ORPHAN_PID=$!
for _ in $(seq 1 30); do
  grep -q "server started on port $PORT2" "$ROOT/orphan.log" && break
  kill -0 "$ORPHAN_PID" 2>/dev/null || break
  sleep 1
done
ORPHAN_KIDS="$(descendants "$ORPHAN_PID" | tr '\n' ' ')"
kill -KILL "$ORPHAN_PID" 2>/dev/null
wait "$ORPHAN_PID" 2>/dev/null
sleep 0.5

PORT3=$((PORT + 2))
"$APP" --settings "$ROOT/next-settings" --widgets "$ROOT/next-widgets" --port "$PORT3" \
  -OnboardingDidComplete YES >"$ROOT/next.log" 2>&1 &
PID=$!
for _ in $(seq 1 30); do
  grep -q "server started on port $PORT3" "$ROOT/next.log" && break
  kill -0 "$PID" 2>/dev/null || break
  sleep 1
done
sleep 1
grep -E "reaped .* orphaned helper" "$ROOT/next.log" || true

ORPHANS_ALIVE=0
for kid in $ORPHAN_KIDS; do
  if kill -0 "$kid" 2>/dev/null; then ORPHANS_ALIVE=1; fi
done
check '[[ "$ORPHANS_ALIVE" == "0" ]]' "orphaned helpers are cleaned up at launch"
stop_app "$PID"
PID=""

# Power-user URL actions: drive every new action through the packaged app's real handler,
# reusing the theme widget so refresh and reload have a target.
echo "--- power-user URL actions ---"
mkdir -p "$ROOT/url-settings"
URL_PORT=$((PORT + 3))
URLS="wijeti://playback/pause,wijeti://playback/pause,wijeti://playback/resume,wijeti://playback/resume,wijeti://add-widget?id=DigitalClock.widget,wijeti://layout/on,wijeti://layout/off,wijeti://interactive/on,wijeti://interactive/off,wijeti://lock/on,wijeti://lock/off,wijeti://refresh,wijeti://reload"
"$APP" --settings "$ROOT/url-settings" --widgets "$ROOT/widgets" --port "$URL_PORT" \
  -OnboardingDidComplete YES --url-sequence "$URLS" --url-interval 2 >"$ROOT/urls.log" 2>&1 &
PID=$!
for _ in $(seq 1 40); do
  grep -q "url: sequence 13/13 .* (handled)" "$ROOT/urls.log" && break
  kill -0 "$PID" 2>/dev/null || break
  sleep 1
done
URL_KIDS="$(descendants "$PID" | tr '\n' ' ')"
grep -E "url: sequence|video wallpaper: manual pause|library: selected preset|layout editor:|widgets: interactive|widgets: refreshed|widgets: reloaded" "$ROOT/urls.log" | head -40
check '[[ "$(grep -c "url: sequence .* (handled)" "$ROOT/urls.log")" == "13" ]]' "all 13 URL actions are handled"
check '[[ "$(grep -c "video wallpaper: manual pause on" "$ROOT/urls.log")" == "1" ]]' "repeated pause stays paused"
check '[[ "$(grep -c "video wallpaper: manual pause off" "$ROOT/urls.log")" == "1" ]]' "repeated resume stays resumed"
check 'grep -q "library: selected preset DigitalClock.widget" "$ROOT/urls.log"' "add-widget selects the named preset"
check 'grep -q "layout editor: on" "$ROOT/urls.log"' "layout/on opens the editor"
check 'grep -q "layout editor: off" "$ROOT/urls.log"' "layout/off closes the editor"
check 'grep -q "widgets: interactive on" "$ROOT/urls.log"' "interactive/on enables clicks"
check 'grep -q "widgets: interactive off" "$ROOT/urls.log"' "interactive/off restores click-through"
check 'grep -q "layout editor: all widgets locked" "$ROOT/urls.log"' "lock/on locks every widget"
check 'grep -q "layout editor: all widgets unlocked" "$ROOT/urls.log"' "lock/off unlocks every widget"
check 'grep -q "widgets: refreshed [1-9]" "$ROOT/urls.log"' "refresh re-runs widget commands"
check 'grep -q "widgets: reloaded" "$ROOT/urls.log"' "reload reloads widgets from disk"
URL_SUITE="$(sed -n 's/.*isolated run: defaults suite \([^;]*\);.*/\1/p' "$ROOT/urls.log" | head -1)"
stop_app "$PID"
PID=""
sleep 0.5
URL_LEFTOVER=0
for kid in $URL_KIDS; do
  if kill -0 "$kid" 2>/dev/null; then URL_LEFTOVER=1; fi
done
check '[[ "$URL_LEFTOVER" == "0" ]]' "no helper process left after URL action run"
if [ -n "$URL_SUITE" ]; then
  check '[[ ! -e "$HOME/Library/Preferences/$URL_SUITE.plist" ]]' "URL action run leaves no isolated defaults suite"
fi

if [ "$FAIL" -eq 0 ]; then
  echo "RESULT: PASS"
else
  echo "RESULT: FAIL"
  cp "$LOG" /tmp/wijeti-livecheck.log 2>/dev/null || true
  cp "$ROOT/orphan.log" /tmp/wijeti-livecheck-orphan.log 2>/dev/null || true
  cp "$ROOT/next.log" /tmp/wijeti-livecheck-next.log 2>/dev/null || true
  echo "logs copied to /tmp/wijeti-livecheck*.log"
fi
exit "$FAIL"
