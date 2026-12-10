#!/bin/sh
# The page watch and V8's wasm tiers (bats-lang/pwa#377): gen-pwa test runs
# tier/ (the example's app, the real Playwright and Chromium), whose test
# tagged @serial must find no wasm function in V8's debug tier and whose
# untagged test must find the debugger on. Each prints the tiers it found.
# usage: tests/test-command/tier.sh <gen-pwa binary> <built dist/pwa> <node_modules with @playwright/test>
set -eu
GEN=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
PWA=$(cd "$2" && pwd)
MODULES=$(cd "$3" && pwd)
HERE=$(cd "$(dirname "$0")" && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/dist"
cp -R "$PWA" "$TMP/dist/pwa"
cp -R "$HERE/tier/." "$TMP/"
ln -s "$MODULES" "$TMP/node_modules"
cd "$TMP"
st=0
PWA_TEST_LOCK_DIR="$TMP/locks" "$GEN" test --evidence "$TMP/evidence" > "$TMP/out" 2>&1 || st=$?
grep '^wasm tiers of ' "$TMP/out" || true
[ "$st" = 0 ] || { echo "FAIL: the wasm tiers under the page watch (gen-pwa test exited $st)"; cat "$TMP/out"; exit 1; }
[ "$(grep -c '^wasm tiers of ' "$TMP/out")" = 2 ] || { echo "FAIL: the two tests did not each print their tiers"; cat "$TMP/out"; exit 1; }
echo "tier: ok"
