#!/bin/bash
set -uo pipefail

# CI's macOS checks. Usage: scripts/ci-macos.sh [swift_tests | app | release_scripts]

cd "$(dirname "$0")/.." || exit 1

case "${1:-all}" in
  swift_tests) exec swift test --package-path macos ;;
  app)
    xcodegen generate --spec macos/project.yml --project macos &&
      xcodebuild -project macos/Ember.xcodeproj -scheme Ember \
        -configuration Debug -derivedDataPath build/DerivedData \
        CODE_SIGNING_ALLOWED=NO SWIFT_EMIT_LOC_STRINGS=YES build &&
      scripts/strings.sh check build/DerivedData
    exit ;;
  release_scripts)
    scripts/release_test.sh && scripts/appcast_test.sh && scripts/release-notes_test.sh
    exit ;;
  all) ;;
  *) echo "usage: ci-macos.sh [swift_tests | app | release_scripts]" >&2; exit 2 ;;
esac

LOGS="$(mktemp -d)"
trap 'rm -rf "$LOGS"' EXIT
start=$SECONDS
parts=""
for part in swift_tests:0 app:10 release_scripts:10; do
  name="${part%:*}"
  ( nice -n "${part#*:}" scripts/ci-macos.sh "$name"; rc=$?
    echo "$((SECONDS - start))" >"$LOGS/$name.seconds"; exit "$rc" ) >"$LOGS/$name.log" 2>&1 &
  parts="$parts $name:$!"
done

failed=0
for part in $parts; do
  name="${part%:*}"
  if wait "${part#*:}"; then result=ok lines=30; else result=FAIL lines=+1 failed=1; fi
  echo "::group::$result $name ($(cat "$LOGS/$name.seconds") s)"
  tail -n "$lines" "$LOGS/$name.log"
  echo "::endgroup::"
  if [ "$result" = FAIL ]; then
    grep -E '(error:|FAIL|✘)' "$LOGS/$name.log" | tail -20
    tail -20 "$LOGS/$name.log"
  fi
done
exit "$failed"
