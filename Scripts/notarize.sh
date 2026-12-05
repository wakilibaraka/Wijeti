#!/usr/bin/env bash
# Notarizes a signed DMG with Apple and staples the ticket, so the first launch on a clean Mac
# does not need a network round trip to Gatekeeper.
#
#   Scripts/notarize.sh dist/arm64/Wijeti-1.0.0-arm64.dmg
#   Scripts/notarize.sh <dmg> --require   # release: fail when no credentials are present
#
# Credentials (one of):
#   NOTARY_PROFILE                                  from `xcrun notarytool store-credentials`
#   APPLE_ID + APPLE_TEAM_ID + APPLE_APP_PASSWORD   an app-specific password
#   NOTARY_KEY_PATH + NOTARY_KEY_ID + NOTARY_ISSUER an App Store Connect API key (.p8)
#
# The DMG's app must already be Developer ID signed with the hardened runtime; this script only
# submits, waits, staples and validates.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

REQUIRE=0
DMG=""
for ARG in "$@"; do
  case "$ARG" in
    --require) REQUIRE=1 ;;
    -*) echo "usage: Scripts/notarize.sh <dmg> [--require]" >&2; exit 2 ;;
    *)
      if [ -z "$DMG" ]; then DMG="$ARG"; else
        echo "usage: Scripts/notarize.sh <dmg> [--require]" >&2; exit 2
      fi
      ;;
  esac
done

[ -n "$DMG" ] || { echo "usage: Scripts/notarize.sh <dmg> [--require]" >&2; exit 2; }
[ -f "$DMG" ] || { echo "notarize: $DMG does not exist" >&2; exit 1; }
command -v xcrun >/dev/null 2>&1 || { echo "notarize: xcrun is required" >&2; exit 1; }

SUBMIT_ARGS=()
if [ -n "${NOTARY_PROFILE:-}" ]; then
  SUBMIT_ARGS=(--keychain-profile "$NOTARY_PROFILE")
elif [ -n "${APPLE_ID:-}" ] && [ -n "${APPLE_TEAM_ID:-}" ] && [ -n "${APPLE_APP_PASSWORD:-}" ]; then
  SUBMIT_ARGS=(--apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" --password "$APPLE_APP_PASSWORD")
elif [ -n "${NOTARY_KEY_PATH:-}" ] && [ -n "${NOTARY_KEY_ID:-}" ] && [ -n "${NOTARY_ISSUER:-}" ]; then
  SUBMIT_ARGS=(--key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER")
fi

if [ "${#SUBMIT_ARGS[@]}" -eq 0 ]; then
  if [ "$REQUIRE" -eq 1 ]; then
    echo "notarize: no credentials. Set NOTARY_PROFILE, APPLE_ID/APPLE_TEAM_ID/APPLE_APP_PASSWORD," >&2
    echo "          or NOTARY_KEY_PATH/NOTARY_KEY_ID/NOTARY_ISSUER, then re-run." >&2
    exit 1
  fi
  echo "notarize: skipped $DMG (no credentials; pass --require to fail instead)"
  exit 0
fi

echo "==> submitting $DMG for notarization"
xcrun notarytool submit "$DMG" "${SUBMIT_ARGS[@]}" --wait

echo "==> stapling $DMG"
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
echo "==> notarized and stapled $DMG"
