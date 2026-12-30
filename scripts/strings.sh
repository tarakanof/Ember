#!/usr/bin/env bash
set -euo pipefail

# Keeps macos/Ember/Localizable.xcstrings in step with the code.
#
#   scripts/strings.sh sync  [DerivedData]   write every extracted key into the catalog
#   scripts/strings.sh check [DerivedData]   fail if a key is missing or a format
#                                            string has no translator comment

MODE="${1:-}"
case "$MODE" in sync|check) ;; *) echo "usage: strings.sh sync|check [DerivedData]" >&2; exit 2 ;; esac
REPO="$(cd "$(dirname "$0")/.." && pwd)"
CATALOG="$REPO/macos/Ember/Localizable.xcstrings"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

DD="${2:-}"
if [ -z "$DD" ]; then
  DD="$WORK/dd"
  echo "strings.sh: building the app to extract its strings…" >&2
  (cd "$REPO/macos" && xcodegen generate >/dev/null)
  xcodebuild -project "$REPO/macos/Ember.xcodeproj" -scheme Ember -configuration Debug \
    -derivedDataPath "$DD" CODE_SIGNING_ALLOWED=NO SWIFT_EMIT_LOC_STRINGS=YES build >"$WORK/build.log" 2>&1 \
    || { tail -40 "$WORK/build.log" >&2; exit 1; }
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
    -u "$DD/Build/Products/Debug/Ember.app" 2>/dev/null || true
fi
APP_DATA="$(find "$DD/Build/Intermediates.noindex" -path '*/Ember.build/*' -name '*.stringsdata' 2>/dev/null | sort)"
[ -n "$APP_DATA" ] || { echo "strings.sh: no Ember .stringsdata under $DD (was it an Xcode build of the app?)" >&2; exit 1; }

KIT_DATA="$(find "$DD/Build/Intermediates.noindex" -path '*/EmberKit.build/*' -name '*.stringsdata' 2>/dev/null | sort)"
[ -n "$KIT_DATA" ] || { echo "strings.sh: no EmberKit .stringsdata under $DD (build the app with SWIFT_EMIT_LOC_STRINGS=YES)" >&2; exit 1; }
mkdir -p "$WORK/kit"
while IFS= read -r f; do cp "$f" "$WORK/kit/"; done <<<"$KIT_DATA"

printf '%s\n' "$APP_DATA" >"$WORK/app.list"
if [ "$MODE" = sync ]; then
  args=()
  while IFS= read -r f; do args+=(--stringsdata "$f"); done <"$WORK/app.list"
  xcrun xcstringstool sync "$CATALOG" "${args[@]}"
fi
python3 "$REPO/scripts/strings_catalog.py" "$MODE" "$CATALOG" "$WORK/app.list" "$WORK/kit"
