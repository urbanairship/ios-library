#!/bin/bash
# Checks safe_area_insets auto on a simulator: opens each thomas-layouts
# modal/safe-area-auto-*.yml scene in the DevApp, screenshots it, and runs
# thomas-layouts' scripts/check-safe-area-auto.mjs over the screenshots.
#
#   bash uitests/bin/uitest build && bash uitests/bin/uitest boot-sim && bash uitests/bin/uitest install
#   bash scripts/check-safe-area-auto.sh [simulator name or UDID] [screenshot dir]
#
# The scenes and the checker come from the thomas-layouts commit in layouts.version, so the
# DevApp's bundled scenes (make fetch-layouts) must be fetched at that commit too.
# Needs node. Exits non-zero when a scene doesn't land where conformance/safe-area-auto.yml says.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SIM="${1:-$(python3 -c "import json;print(json.load(open('$REPO_ROOT/uitests/config.json'))['ios']['simulatorName'])")}"
OUT="${2:-$REPO_ROOT/build/safe-area-auto}"
APP=com.urbanairship.richpush
REF="$(grep -v '^#' "$REPO_ROOT/layouts.version" | grep -v '^[[:space:]]*$' | head -1)"
LAYOUTS_REPO_URL="${LAYOUTS_REPO_URL:-https://github.com/urbanairship/thomas-layouts.git}"

LAYOUTS="$(mktemp -d)"
trap 'rm -rf "$LAYOUTS"' EXIT
git -C "$LAYOUTS" init --quiet
git -C "$LAYOUTS" fetch --quiet --depth 1 "$LAYOUTS_REPO_URL" "$REF"
git -C "$LAYOUTS" checkout --quiet FETCH_HEAD
npm --prefix "$LAYOUTS" ci --silent

mkdir -p "$OUT"
xcrun simctl status_bar "$SIM" override --time 9:41 --batteryState charged --batteryLevel 100 >/dev/null || true
for scene in "$LAYOUTS"/modal/safe-area-auto-*.yml; do
  name="$(basename "$scene" .yml)"
  xcrun simctl terminate "$SIM" "$APP" 2>/dev/null || true
  xcrun simctl launch "$SIM" "$APP" -thomasLayout "Scenes/Modal/$name.yml" -uiTestMode true >/dev/null
  # Long enough for the modal's enter transition to finish.
  sleep 4
  xcrun simctl io "$SIM" screenshot "$OUT/$name.png" >/dev/null 2>&1
done
xcrun simctl terminate "$SIM" "$APP" 2>/dev/null || true

node "$LAYOUTS/scripts/check-safe-area-auto.mjs" "$OUT"
