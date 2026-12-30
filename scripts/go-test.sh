#!/usr/bin/env bash
set -euo pipefail

# Runs the Go tests with -race, with cmd/ember split across processes.
#
#   scripts/go-test.sh               every part at once
#   scripts/go-test.sh server <k/n>  part k of n of cmd/ember's tests
#   scripts/go-test.sh rest          every other package

cd "$(dirname "$0")/.."
SERVER_PARTS=4

server() {
  local k="${1%/*}" n="${1#*/}" bin="$2" names
  names="$(cd cmd/ember && "$bin" -test.list '.*' | awk -v k="$k" -v n="$n" '/^(Test|Fuzz|Example)/ && ++i % n == k - 1 { printf "%s%s", s, $0; s = "|" }')"
  [ -n "$names" ] || { echo "error: no tests in part $k/$n" >&2; exit 1; }
  (cd cmd/ember && "$bin" -test.timeout=10m -test.run "^($names)\$")
}

rest() {
  local pkgs
  pkgs="$(go list ./... | grep -v '/cmd/ember$')"
  # shellcheck disable=SC2086
  go test -race $pkgs
}

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
case "${1:-all}" in
  server)
    case "${2:-}" in [1-9]/[1-9]) ;; *) echo "usage: go-test.sh server <k/n>" >&2; exit 2 ;; esac
    go test -race -c -o "$WORK/ember.test" ./cmd/ember
    server "$2" "$WORK/ember.test" ;;
  rest) rest ;;
  all)
    go test -race -c -o "$WORK/ember.test" ./cmd/ember
    pids=""
    rest >"$WORK/rest.log" 2>&1 & pids="$pids rest:$!"
    for k in $(seq 1 "$SERVER_PARTS"); do
      server "$k/$SERVER_PARTS" "$WORK/ember.test" >"$WORK/server-$k.log" 2>&1 & pids="$pids server-$k:$!"
    done
    rc=0
    for p in $pids; do
      if wait "${p#*:}"; then echo "ok   ${p%%:*}"; else rc=1; echo "FAIL ${p%%:*}"; cat "$WORK/${p%%:*}.log"; fi
    done
    exit "$rc" ;;
  *) echo "usage: go-test.sh [server <k/n> | rest]" >&2; exit 2 ;;
esac
