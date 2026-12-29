#!/bin/sh
# The static-files action (bats-lang/pwa#134) as an app calls it: check.yml runs the action in
# tests/static-files/app with the example's built generator, and this reads what the steps left in
# dist/pwa. The files and the refusals are the generator's (tests/static-pages, tests/values);
# here: the pages are copied byte for byte, the JSON is the expected one, a second copy to the same
# name and a malformed value fail the step and write nothing, and the action's YAML holds no
# shell logic. Shell, since it compares a tree and files the steps wrote (tests/values/check.sh is the precedent).
# usage: tests/static-files/check.sh <app directory> <outcome of the repeated copy> <outcome of the malformed value>
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
APP=$1
REPEAT=$2
MALFORMED=$3
ACTION=$HERE/../../.github/actions/static-files/action.yml
fail() { echo "FAIL: $1"; exit 1; }
diff -r "$HERE/app/homepage" "$APP/dist/pwa/homepage" || fail "dist/pwa/homepage is not the pages' tree"
cmp "$HERE/expected.json" "$APP/dist/pwa/public.json" || fail "public.json is not expected.json"
[ "$REPEAT" = failure ] || fail "a second copy to dist/pwa/homepage ended $REPEAT, not failure"
[ "$MALFORMED" = failure ] || fail "a malformed value ended $MALFORMED, not failure"
[ ! -e "$APP/dist/pwa/bad.json" ] || fail "a malformed value wrote dist/pwa/bad.json"
if grep -E 'run: [|>]' "$ACTION"; then fail "a run: step of the action holds more than one command"; fi
[ "$(grep -c '^      run: ' "$ACTION")" = 2 ] || fail "the action has other than its two run: steps"
echo "static-files: all checks passed"
