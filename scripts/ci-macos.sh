#!/bin/bash
set -uo pipefail

# CI's macOS checks, the independent ones at the same time: the EmberKit tests,
# the unsigned app build with its string catalog check, and the release scripts.

cd "$(dirname "$0")/.." || exit 1
LOGS="$(mktemp -d)"
trap 'rm -rf "$LOGS"' EXIT

swift_tests() { swift test --package-path macos; }

app() {
  xcodegen generate --spec macos/project.yml --project macos &&
    xcodebuild -project macos/Ember.xcodeproj -scheme Ember \
      -configuration Debug -derivedDataPath build/DerivedData \
      CODE_SIGNING_ALLOWED=NO SWIFT_EMIT_LOC_STRINGS=YES build &&
    scripts/strings.sh check build/DerivedData
}

release_scripts() {
  scripts/release_test.sh && scripts/appcast_test.sh && scripts/release-notes_test.sh
}

start=$SECONDS
parts=""
for part in swift_tests app release_scripts; do
  ( "$part"; rc=$?; echo "$((SECONDS - start))" >"$LOGS/$part.seconds"; exit "$rc" ) >"$LOGS/$part.log" 2>&1 &
  parts="$parts $part:$!"
done

failed=""
for p in $parts; do
  part="${p%%:*}"
  if wait "${p#*:}"; then result=ok; else result=FAIL; failed="$failed $part"; fi
  echo "::group::$result $part ($(cat "$LOGS/$part.seconds" 2>/dev/null || echo '?') s)"
  cat "$LOGS/$part.log"
  echo "::endgroup::"
done
for part in $failed; do
  echo "== $part failed, last lines:"
  grep -E '(error:|FAIL|✘)' "$LOGS/$part.log" | tail -20
  tail -40 "$LOGS/$part.log"
done
[ -z "$failed" ]
