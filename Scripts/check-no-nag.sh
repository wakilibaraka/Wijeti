#!/usr/bin/env bash
# Guards the product invariant: Wijeti never shows an unprompted nag surface.
#
#   Scripts/check-no-nag.sh
#
# Checked, all of them things a later change could reintroduce by accident:
#   1. No store-review prompt API and no paywall/upsell copy anywhere in Sources/.
#   2. Automation consent is requested only from PermissionProbe — that is, from the user's
#      click in Settings → Permissions, never from launch, a widget mount or a passive read.
#   3. Onboarding is presented only from the app delegate's first-run path and the explicit
#      "Welcome Tour" action.
#
# Exit status is 1 when an invariant is broken, 0 when the sources are clean.
# See docs/NO_NAG_INVARIANT.md for the surface inventory this protects.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

FAILED=0
fail() { echo "check-no-nag: $*" >&2; FAILED=1; }

# 1. No review prompts, paywalls or upgrade banners.
if grep -rInE 'SKStoreReviewController|requestReview\(|Upgrade to Pro|Subscribe to unlock|Start your free trial|paywall' Sources/; then
  fail "a review prompt, paywall or upsell surface was added to Sources/"
fi

# 2. Automation consent fires only from the Permissions pane, on a user click.
if grep -rIn 'askUser: true' Sources/ | grep -v '^Sources/WijetiMacOS/PermissionProbe.swift:'; then
  fail "Automation consent is requested outside PermissionProbe (it must stay user-initiated)"
fi

# 3. Onboarding is the first run or the explicit Welcome Tour.
if grep -rIn 'onboarding\.show(' Sources/ \
  | grep -vE '^Sources/WijetiApp/main.swift:|^Sources/WijetiMacOS/OnboardingWindow.swift:'; then
  fail "onboarding is presented from a non-first-run, non-tour path"
fi

if [ "$FAILED" -ne 0 ]; then
  echo "check-no-nag: FAILED" >&2
  exit 1
fi
echo "check-no-nag: no nag surfaces, lazy Automation consent, first-run-only onboarding"
