#!/usr/bin/env bash
# Build Wijeti.app and install it into /Applications, replacing only a copy signed with the
# same requirement. Then run KatiKati's shared duplicate check.
#
#   ARCH=arm64 Scripts/install-local.sh
#   ARCH=x86_64 Scripts/install-local.sh
#
# The shared check keeps one signed copy each of KatiKati and Wijeti in /Applications and
# moves inactive duplicates to the Trash. It runs only after the signed replacement passes
# verification. This script does not touch app data, settings, or macOS permissions.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Wijeti"
EXECUTABLE="WijetiApp"
BUNDLE_ID="com.wijeti.Wijeti"
DEST="/Applications/$APP_NAME.app"
ARCH="${ARCH:-$(uname -m)}"

case "$ARCH" in
  arm64|x86_64) ;;
  *) echo "error: ARCH must be arm64 or x86_64 (got '$ARCH')" >&2; exit 1 ;;
esac

# Locate the shared checker in the KatiKati checkout.
KATIKATI_REPO="${KATIKATI_REPO:-}"
if [[ -z "$KATIKATI_REPO" ]]; then
  for candidate in "$HOME/Desktop/KatiKati" "$ROOT/../KatiKati"; do
    if [[ -f "$candidate/Scripts/check_local_app_bundles.swift" ]]; then
      KATIKATI_REPO="$candidate"
      break
    fi
  done
fi
CHECK="${KATIKATI_REPO:+$KATIKATI_REPO/Scripts/check_local_app_bundles.swift}"
[[ -n "$CHECK" && -f "$CHECK" ]] || {
  echo "error: shared duplicate check not found. Set KATIKATI_REPO to the KatiKati checkout." >&2
  exit 1
}

echo "==> Building Wijeti ($ARCH)…"
ARCH="$ARCH" "$ROOT/Scripts/build-app.sh"
BUILT="$ROOT/build/$ARCH/Wijeti.app"
[[ -d "$BUILT" ]] || { echo "error: build output missing: $BUILT" >&2; exit 1; }

STAGE="$(mktemp -d "$(dirname "$DEST")/.wijeti-install.XXXXXXXX")"
PREVIOUS="$STAGE/Wijeti.previous"
INSTALL_OK=0
cleanup_install() {
  if [[ -d "$PREVIOUS" && ! -e "$DEST" ]]; then
    mv "$PREVIOUS" "$DEST" || echo "Previous app remains available at $PREVIOUS" >&2
  fi
  if [[ "$INSTALL_OK" == "1" ]]; then
    # The verified replacement is installed; do not leave a backup copy in /Applications.
    rm -rf "$STAGE"
  elif [[ -d "$PREVIOUS" ]]; then
    echo "Previous app kept at $PREVIOUS" >&2
  else
    rm -rf "$STAGE"
  fi
}

# Remove staging folders left by older runs of this script. Only folders that hold nothing
# but an inactive Wijeti.previous copy are touched.
prune_stale_stages() {
  local base dir
  base="$(dirname "$DEST")"
  for dir in "$base"/.wijeti-install.*; do
    [[ -d "$dir" ]] || continue
    [[ "$dir" == "$STAGE" ]] && continue
    [[ -d "$dir/Wijeti.previous" ]] || continue
    if /bin/ps -axww -o command= | grep -F "$dir/" | grep -qv grep; then
      continue
    fi
    rm -rf "$dir"
  done
}
trap cleanup_install EXIT
trap 'exit 1' INT TERM HUP
APP="$STAGE/$APP_NAME.app"
cp -R "$BUILT" "$APP"

[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist" 2>/dev/null)" == "$BUNDLE_ID" ]] \
  || { echo "error: staged app has an unexpected bundle identifier: $APP" >&2; exit 1; }
codesign --verify --strict "$APP"

if [[ -e "$DEST" || -L "$DEST" ]]; then
  [[ -d "$DEST" && ! -L "$DEST" ]] || { echo "Unexpected destination at $DEST" >&2; exit 1; }
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$DEST/Contents/Info.plist" 2>/dev/null)" == "$BUNDLE_ID" ]] \
    || { echo "Destination belongs to another app: $DEST" >&2; exit 1; }
  OLD_REQUIREMENT="$(codesign -d -r- "$DEST" 2>&1 | sed -n 's/^designated => //p')"
  NEW_REQUIREMENT="$(codesign -d -r- "$APP" 2>&1 | sed -n 's/^designated => //p')"
  [[ -n "$OLD_REQUIREMENT" && "$OLD_REQUIREMENT" == "$NEW_REQUIREMENT" ]] \
    || { echo "Signing requirement differs. Keep the installed copy or sign with its identity." >&2; exit 1; }
fi

wijeti_executables() {
  /bin/ps -axww -o comm= | sed 's/^ *//' | grep -E "/(Wijeti\.app|Wijeti)/Contents/MacOS/$EXECUTABLE$" || true
}
OTHER_RUNNING="$(wijeti_executables | grep -vxF "$DEST/Contents/MacOS/$EXECUTABLE" || true)"
if [[ -n "$OTHER_RUNNING" ]]; then
  echo "Quit the other Wijeti copy before installing: $OTHER_RUNNING" >&2
  exit 1
fi

wijeti_pids_at() {
  /bin/ps -axww -o pid=,comm= | awk -v executable="$1" '
    { pid = $1; sub(/^[[:space:]]*[0-9]+[[:space:]]+/, ""); if ($0 == executable) print pid }
  '
}
for pid in $(wijeti_pids_at "$DEST/Contents/MacOS/$EXECUTABLE"); do
  [[ "$(/bin/ps -p "$pid" -o comm= | sed 's/^ *//')" == "$DEST/Contents/MacOS/$EXECUTABLE" ]] || continue
  kill -TERM "$pid" 2>/dev/null || true
done
for attempt in $(seq 1 25); do
  [[ -z "$(wijeti_pids_at "$DEST/Contents/MacOS/$EXECUTABLE")" ]] && break
  sleep 0.2
done
if [[ -n "$(wijeti_pids_at "$DEST/Contents/MacOS/$EXECUTABLE")" ]]; then
  echo "Wijeti did not quit. Installation stopped before replacing $DEST." >&2
  exit 1
fi

replace_verified() {
  local incoming="$1" destination="$2" previous="$3"
  /usr/bin/codesign --verify --strict "$incoming" || return 1
  if [[ -e "$destination" || -L "$destination" ]]; then
    [[ -d "$destination" && ! -L "$destination" && ! -e "$previous" ]] || return 1
    mv "$destination" "$previous" || return 1
  fi
  if ! mv "$incoming" "$destination"; then
    if [[ -d "$previous" && ! -e "$destination" ]]; then
      mv "$previous" "$destination" || echo "Previous app remains available at $previous" >&2
    fi
    return 1
  fi
}
replace_verified "$APP" "$DEST" "$PREVIOUS"

VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$DEST/Contents/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$DEST/Contents/Info.plist")"
echo "==> Installed: $VER ($BUILD)"
codesign --verify --strict "$DEST"
echo "    Signature check passed"
INSTALL_OK=1
prune_stale_stages

# Compile the shared duplicate check once and reuse the binary until its source changes;
# `swift <file>` recompiles KatiKati's tests on every install and takes minutes.
CHECK_BIN="${TMPDIR:-/tmp}/wijeti-check-local-app-bundles"
CHECK_HASH="$(shasum -a 256 "$CHECK" | awk '{print $1}')"
if [[ ! -x "$CHECK_BIN" || "$(cat "$CHECK_BIN.hash" 2>/dev/null)" != "$CHECK_HASH" ]]; then
  echo "==> Compiling shared duplicate check (cached afterwards)…"
  rm -f "$CHECK_BIN.tmp"
  if /usr/bin/swiftc -O "$CHECK" -o "$CHECK_BIN.tmp" 2>/dev/null; then
    mv "$CHECK_BIN.tmp" "$CHECK_BIN"
    printf '%s' "$CHECK_HASH" > "$CHECK_BIN.hash"
  else
    rm -f "$CHECK_BIN.tmp"
  fi
fi

# Run only after the signed replacement is installed. Launch even if cleanup needs attention.
CLEANUP_STATUS=0
if [[ -x "$CHECK_BIN" ]]; then
  "$CHECK_BIN" || CLEANUP_STATUS=$?
else
  /usr/bin/swift "$CHECK" || CLEANUP_STATUS=$?
fi
echo "==> Launching ${DEST}…"
open "$DEST"
exit "$CLEANUP_STATUS"
