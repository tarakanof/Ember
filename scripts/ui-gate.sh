#!/bin/bash
set -euo pipefail

# UI gate: open every page of the main window twice and fail when a page is
# rebuilt, fills in late or isn't loaded before it is opened (BUDGETS below).
#
# Usage: scripts/ui-gate.sh [derived-data-dir]   (default: build/DerivedData)
#
# About 45 seconds after the build. It opens an Ember window on this Mac; leave
# it in front until it closes. Live state is never touched: a scratch bundle id,
# home and producer.env, a stub server on a free local port, fake agent helpers
# and permissions, and no server discovery on the network.

BUDGETS='
unloaded       0     settings not loaded 3 s after the window opened
rebuilt        0     panes built again when a page was reopened
late           0     pages that waited over 250 ms for their content, opened or reopened
revisit_ratio  0.75  main-thread block of reopening the pages / opening them first
'

cd "$(dirname "$0")/.."
DD="${1:-build/DerivedData}"
BUNDLE_ID=com.ember.uigate
APP="$DD/Build/Products/Debug/Ember.app"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
WORK="$(mktemp -d "${TMPDIR:-/tmp}/ember-ui-gate.XXXXXX")"
STUB="" EMBER=""

finish() {
  local rc=$?
  trap - EXIT
  [ -z "$EMBER" ] || kill "$EMBER" 2>/dev/null || true
  [ -z "$STUB" ] || kill "$STUB" 2>/dev/null || true
  "$LSREGISTER" -u "$PWD/$APP" 2>/dev/null || true
  defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
  if [ "$rc" -eq 0 ]; then rm -rf "$WORK"; else echo "logs kept: $WORK" >&2; fi
  exit "$rc"
}
trap finish EXIT
trap 'exit 130' INT TERM

xcodegen generate --spec macos/project.yml --project macos >/dev/null
xcodebuild -project macos/Ember.xcodeproj -scheme Ember -configuration Debug -derivedDataPath "$DD" -quiet \
  PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO ENABLE_HARDENED_RUNTIME=NO EMBER_SPARKLE_AUTOMATIC_CHECKS=NO \
  build >"$WORK/build.log" 2>&1 || { tail -30 "$WORK/build.log" >&2; exit 1; }
[ "$(plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist")" = "$BUNDLE_ID" ] \
  || { echo "error: $APP doesn't have the scratch bundle id" >&2; exit 1; }

python3 scripts/ui-gate-server.py scripts/testdata/ui-gate.json >"$WORK/port" 2>"$WORK/stub.log" &
STUB=$!
for _ in $(seq 1 50); do [ -s "$WORK/port" ] && break; sleep 0.1; done
[ -s "$WORK/port" ] || { cat "$WORK/stub.log" >&2; exit 1; }

mkdir -p "$WORK/home/Library/Preferences"
printf 'EMBER_SOURCE=gate\nEMBER_SERVER_URL=http://127.0.0.1:%s\nEMBER_TOKEN=gate\n' "$(cat "$WORK/port")" >"$WORK/producer.env"
CFFIXED_USER_HOME="$WORK/home" EMBER_NAVIGATION_PROBE="$WORK/report.json" \
  EMBER_NAVIGATION_PROBE_ENV="$WORK/producer.env" \
  "$APP/Contents/MacOS/Ember" -dashboard.openAtLaunch YES >"$WORK/ember.log" 2>&1 &
EMBER=$!
for _ in $(seq 1 150); do kill -0 "$EMBER" 2>/dev/null || break; sleep 1; done
kill -0 "$EMBER" 2>/dev/null && { echo "error: the walk didn't finish in 150 s" >&2; exit 1; }
EMBER=""
[ -s "$WORK/report.json" ] || { echo "error: no report; the app's log:" >&2; tail -20 "$WORK/ember.log" >&2; exit 1; }

jq -r '
  def blocked: map(.blockedMs) | add;
  "unloaded \(.unloaded | length) \(.unloaded | join(", "))",
  "rebuilt \(.rebuilt)",
  [(.first[], .again[]) | select(.waitedMs > 250)] as $late |
  "late \($late | length) \([$late[] | "\(.page) \(.waitedMs | round) ms"] | join(", "))",
  "revisit_ratio \((.again | blocked) / (.first | blocked) * 100 | round / 100)",
  "info \(.first | length) pages, longest block \([.first[].blockedMs] | max | round) ms first, \([.again[].blockedMs] | max | round) ms reopened"
' "$WORK/report.json" >"$WORK/results"

failed=0
while read -r name got detail; do
  [ "$name" != info ] || { echo "     $got $detail"; continue; }
  limit="$(awk -v k="$name" '$1 == k { print $2 }' <<<"$BUDGETS")"
  what="$(awk -v k="$name" '$1 == k { $1 = $2 = ""; sub(/^ +/, ""); print }' <<<"$BUDGETS")"
  if awk -v g="$got" -v b="$limit" 'BEGIN { exit !(g + 0 > b + 0) }'; then mark=FAIL failed=1; else mark="ok  "; fi
  printf '%s %-14s %6s  budget %-5s (%s)%s\n' "$mark" "$name" "$got" "$limit" "$what" "${detail:+: $detail}"
done <"$WORK/results"
exit "$failed"
