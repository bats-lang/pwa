#!/bin/bash
# The relock's Android SDK pins (bats-lang/pwa#185, area: android-relock): relock.sh against a
# fixture of Google's two repository XML files served from a directory (file:// URLs, the
# archives' Last-Modified set by touch), with the tool built by the caller. Shell, since it
# drives a shell script and a built binary against files, as tests/android-sdk-pins/repin.sh does.
#
# usage: tests/android-relock/check.sh <android-sdk-pins binary> [<repin binary of
#        repository-prototype's tools/repin: the pull request's table is rendered and read>]
set -eu
BIN=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
REPIN=
if [ $# -ge 2 ]; then REPIN=$(cd "$(dirname "$2")" && pwd)/$(basename "$2"); fi
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
FIXTURES=$ROOT/tests/android-sdk-pins/repin
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; exit 1; }

# server <name> <feed set>: $TMP/<name>-server serves the set's two feeds and one file for each
# archive the feeds list, whose age in days (Last-Modified) is the table's, else 100
server() {
  dir=$TMP/$1-server
  mkdir -p "$dir/sys-img/android"
  cp "$FIXTURES/$2/repository2-1.xml" "$dir/"
  cp "$FIXTURES/$2/sys-img2-1.xml" "$dir/sys-img/android/"
  for entry in pt-r1:40 pl-r3:41 emu-r1:42 sys-r4:43 emu-r4:9 emu-r38:11 pt-r2:12 pl-r5:13 sys-r6:14; do
    name=${entry%%:*}.zip
    printf x > "$dir/$name"
    touch -d "$(( ${entry#*:} * 24 + 12 )) hours ago" "$dir/$name"
  done
  cat "$dir/repository2-1.xml" "$dir/sys-img/android/sys-img2-1.xml" | grep -o '<url>[^<]*</url>' \
    | while read -r line; do
        name=${line#<url>}; name=${name%</url>}
        [ -e "$dir/$name" ] || { printf x > "$dir/$name"; touch -d "2412 hours ago" "$dir/$name"; }
      done
}

# relock <name>: relock.sh in $TMP/<name>, a copy of the fixture pins and packages, against
# $TMP/<name>-server; its status, records and stderr are $TMP/<name>.status, .out and .err
relock() {
  mkdir -p "$TMP/$1"
  cp "$FIXTURES/pins.txt" "$FIXTURES"/*.xml "$TMP/$1/"
  : > "$TMP/$1.out"
  set +e
  ANDROID_SDK_PINS_BIN=$BIN ANDROID_SDK_FEEDS_URL=file://$TMP/$1-server \
    ANDROID_SDK_ARCHIVES_URL=file://$TMP/$1-server REPIN_RECORDS=$TMP/$1.out \
    sh "$ROOT/tools/android-sdk-pins/relock.sh" "$TMP/$1" 2> "$TMP/$1.err"
  echo $? > "$TMP/$1.status"
  set -e
  echo "== $1 (exit $(cat "$TMP/$1.status"))"
  cat "$TMP/$1.out" "$TMP/$1.err"
}
status_is() { [ "$(cat "$TMP/$1.status")" = "$2" ] || fail "$1: exit $(cat "$TMP/$1.status"), not $2"; }
unchanged() { name=$1; shift; for f in "$@"; do cmp "$FIXTURES/$f" "$TMP/$name/$f" || fail "$name: $f changed"; done; }
record() { local IFS=$'\t'; echo "$*"; }
PACKAGES="emulator.xml platform-tools.xml platforms-android-34.xml system-image.xml"

# 1. every pin current: the run does nothing (no file changed, four current records)
server current current
relock current
status_is current 0
unchanged current pins.txt $PACKAGES
{ record android-sdk platform-tools 37.0.1 37.0.1 40 current
  record android-sdk platforms-android-34 3 3 41 current
  record android-sdk emulator 37.2.12 37.2.12 42 current
  record android-sdk system-image 4 4 43 current; } > "$TMP/current.want"
cmp "$TMP/current.want" "$TMP/current.out" || fail "current: not four current records"
echo "ok: every pin current, nothing moved"

# 2. the emulator is older than the stable one: pins.txt moves it to that revision with the
# feed's SHA-1, emulator.xml is the new revision, the rest stays, the record names both
NEW_SHA=0123456789abcdef0123456789abcdef01234567
server newer newer
relock newer
status_is newer 0
# the fixture's pins name http://x.test/: the move keeps the pinned URL's directory
{ head -n 3 "$FIXTURES/pins.txt"
  echo "emulator http://x.test/emu-r4.zip $NEW_SHA . emulator"
  tail -n 1 "$FIXTURES/pins.txt"; } > "$TMP/newer.want"
cmp "$TMP/newer.want" "$TMP/newer/pins.txt" || fail "newer: pins.txt is not just the emulator moved to emu-r4 with the feed's SHA-1"
unchanged newer platform-tools.xml platforms-android-34.xml system-image.xml
grep -q '<major>37</major><minor>4</minor><micro>1</micro>' "$TMP/newer/emulator.xml" \
  || fail "newer: emulator.xml is not revision 37.4.1"
{ record android-sdk platform-tools 37.0.1 37.0.1 40 current
  record android-sdk platforms-android-34 3 3 41 current
  record android-sdk emulator 37.2.12 37.4.1 9 moved
  record android-sdk system-image 4 4 43 current; } > "$TMP/newer.want.out"
cmp "$TMP/newer.want.out" "$TMP/newer.out" || fail "newer: the records are not the move"
echo "ok: emulator 37.2.12 moved to 37.4.1"

# 3. the pull request's table, rendered by repository-prototype's tools/repin
if [ -n "$REPIN" ]; then
  "$REPIN" table "$TMP/newer.out" > "$TMP/newer.table"
  cat "$TMP/newer.table"
  grep -Fxq '| android-sdk | emulator | 37.2.12 | 37.4.1 | 9 days | moved |' "$TMP/newer.table" \
    || fail "table: the emulator's old and new revision are not in the row"
  "$REPIN" table "$TMP/current.out" > "$TMP/current.table"
  grep -Fq 'moved' "$TMP/current.table" && fail "table: a current run lists a move"
  echo "ok: the table names the old and the new revision"
fi

# 4. the newest archive gives no Last-Modified (not served): the run fails, nothing is written
server noage newer
rm "$TMP/noage-server/emu-r4.zip"
relock noage
[ "$(cat "$TMP/noage.status")" != 0 ] || fail "noage: the run passed with no age for the new archive"
grep -qF "emulator: the age file of the new archive cannot be read" "$TMP/noage.err" || fail "noage: stderr lacks the reason"
unchanged noage pins.txt emulator.xml
echo "ok: a missing age fails the run and moves nothing"

# 5. a feed that is not served: the run fails
server nofeed current
rm "$TMP/nofeed-server/repository2-1.xml"
relock nofeed
[ "$(cat "$TMP/nofeed.status")" != 0 ] || fail "nofeed: the run passed without a feed"
unchanged nofeed pins.txt $PACKAGES
echo "ok: a missing feed fails the run"

# 6. relock.yml calls relock.sh with the pins directory, as this test does
grep -Fxq '        sh tools/android-sdk-pins/relock.sh tools/android-sdk-pins' "$ROOT/.github/workflows/relock.yml" \
  || fail "relock.yml does not run the script with the pins directory"
echo "ok: relock.yml runs relock.sh"

# 7. the Gradle pin (bats-lang/pwa#351, keyword: gradle-wrapper): tools/android-sdk-pins/gradle-relock.sh moves the two
# literals of src/gradle_wrapper.bats by repository-prototype's `repin gradle`, against a fixture of
# Gradle's versions/all (tests/android-relock/gradle/versions.json: the real feed on 2026-12-12, with
# the newest snapshot-nightly, release candidate and 9.x, and 8.14.9, 8.14.8, 8.14.7, 8.14.3) and the
# published .sha256 bodies, served by file:// URLs, at the clock 2026-12-12 12:00:00 UTC. 8.14.9 is 2
# days old, so the newest stable 8.x at least 7 days old is 8.14.8 (22 days).
[ -n "$REPIN" ] || fail "gradle: the repin binary is the second argument"
GRADLE=$ROOT/tests/android-relock/gradle
GRADLE_NOW=1797076800
OLD_SHA=bd71102213493060956ec229d946beee57158dbd89d0e62b91bca0fa2c5f3531
NEW_SHA_GRADLE=94da89692fc3ca6d2d0ce6bb48548762ea0f1897ba444286f5c7f3759c7af651
# gradle_source <name> <version> <sha256>: $TMP/<name>/gradle_wrapper.bats holds that pin among other lines
gradle_source() {
  mkdir -p "$TMP/$1"
  { echo "(* a source *)"
    echo "implement gradle_version () = \"$2\""
    echo ""
    echo "implement gradle_sha256 () = \"$3\""
    echo "implement other () = \"8.14.3\""; } > "$TMP/$1/gradle_wrapper.bats"
  cp "$TMP/$1/gradle_wrapper.bats" "$TMP/$1.before"
}
# gradle_relock <name>: tools/android-sdk-pins/gradle-relock.sh on that source; status, records, stderr as relock's
gradle_relock() {
  : > "$TMP/$1.out"
  set +e
  REPIN=$REPIN GRADLE_NOW=$GRADLE_NOW GRADLE_VERSIONS_URL=file://$GRADLE/versions.json \
    GRADLE_DISTRIBUTIONS_URL=file://$GRADLE REPIN_RECORDS=$TMP/$1.out \
    sh "$ROOT/tools/android-sdk-pins/gradle-relock.sh" "$TMP/$1/gradle_wrapper.bats" > "$TMP/$1.log" 2> "$TMP/$1.err"
  echo $? > "$TMP/$1.status"
  set -e
  echo "== $1 (exit $(cat "$TMP/$1.status"))"
  cat "$TMP/$1.log" "$TMP/$1.out" "$TMP/$1.err"
}

# 7a. the real source has each literal exactly once, in the form the script reads and writes
[ "$(grep -c '^implement gradle_version () = "[0-9A-Za-z.-]*"$' "$ROOT/src/gradle_wrapper.bats")" = 1 ] \
  || fail "gradle: src/gradle_wrapper.bats has not exactly one gradle_version literal"
[ "$(grep -c '^implement gradle_sha256 () = "[0-9a-f]\{64\}"$' "$ROOT/src/gradle_wrapper.bats")" = 1 ] \
  || fail "gradle: src/gradle_wrapper.bats has not exactly one gradle_sha256 literal"

# 7b. an older pin: both literals move to the newest stable 8.x at least 7 days old, with its published
# checksum, nothing else changes, and the record names both versions and the age
gradle_source gradle-old 8.14.3 "$OLD_SHA"
gradle_relock gradle-old
status_is gradle-old 0
{ echo "(* a source *)"
  echo "implement gradle_version () = \"8.14.8\""
  echo ""
  echo "implement gradle_sha256 () = \"$NEW_SHA_GRADLE\""
  echo "implement other () = \"8.14.3\""; } > "$TMP/gradle-old.want"
cmp "$TMP/gradle-old.want" "$TMP/gradle-old/gradle_wrapper.bats" || fail "gradle-old: the file is not the pin moved to 8.14.8 and nothing else"
grep -Fxq "$(record gradle gradle 8.14.3 8.14.8 22 moved)" "$TMP/gradle-old.out" \
  || fail "gradle-old: the records lack the move 8.14.3 to 8.14.8, 22 days"
grep -q "8.14.9.*moved" "$TMP/gradle-old.out" && fail "gradle-old: 8.14.9 (2 days old) is named as a target"
echo "ok: 8.14.3 moved to 8.14.8 with its published checksum"

# 7c. the pin is current: nothing is written and no record is a move
gradle_source gradle-current 8.14.8 "$NEW_SHA_GRADLE"
gradle_relock gradle-current
status_is gradle-current 0
cmp "$TMP/gradle-current.before" "$TMP/gradle-current/gradle_wrapper.bats" || fail "gradle-current: the file changed"
grep -q "	moved$" "$TMP/gradle-current.out" && fail "gradle-current: a record is a move"
echo "ok: a current pin is not moved"

# 7d. the table of the pull request names the old and the new version
"$REPIN" table "$TMP/gradle-old.out" > "$TMP/gradle-old.table"
cat "$TMP/gradle-old.table"
grep -Fxq '| gradle | gradle | 8.14.3 | 8.14.8 | 22 days | moved |' "$TMP/gradle-old.table" \
  || fail "gradle table: the old and the new version are not in the row"
echo "ok: the table names the old and the new version"

# 7e. the target's checksum is not served: the run fails and moves nothing
mkdir -p "$TMP/nosha-feed"
cp "$GRADLE/versions.json" "$TMP/nosha-feed/"
gradle_source gradle-nosha 8.14.3 "$OLD_SHA"
: > "$TMP/gradle-nosha.out"
set +e
REPIN=$REPIN GRADLE_NOW=$GRADLE_NOW GRADLE_VERSIONS_URL=file://$GRADLE/versions.json \
  GRADLE_DISTRIBUTIONS_URL=file://$TMP/nosha-feed REPIN_RECORDS=$TMP/gradle-nosha.out \
  sh "$ROOT/tools/android-sdk-pins/gradle-relock.sh" "$TMP/gradle-nosha/gradle_wrapper.bats" > /dev/null 2>&1
nosha_status=$?
set -e
[ "$nosha_status" != 0 ] || fail "gradle-nosha: the run passed without the published checksum"
cmp "$TMP/gradle-nosha.before" "$TMP/gradle-nosha/gradle_wrapper.bats" || fail "gradle-nosha: the file changed"
[ ! -s "$TMP/gradle-nosha.out" ] || fail "gradle-nosha: a record was written"
echo "ok: a missing checksum fails the run and moves nothing"

# 7f. a source with the pin twice is refused
gradle_source gradle-twice 8.14.3 "$OLD_SHA"
echo 'implement gradle_version () = "8.14.3"' >> "$TMP/gradle-twice/gradle_wrapper.bats"
cp "$TMP/gradle-twice/gradle_wrapper.bats" "$TMP/gradle-twice.before"
gradle_relock gradle-twice
[ "$(cat "$TMP/gradle-twice.status")" != 0 ] || fail "gradle-twice: the run passed with two gradle_version literals"
cmp "$TMP/gradle-twice.before" "$TMP/gradle-twice/gradle_wrapper.bats" || fail "gradle-twice: the file changed"
echo "ok: a pin written twice is refused"

# 7g. relock.yml runs the script on the source, and the source is among the paths the command may write
grep -Fxq '        sh tools/android-sdk-pins/gradle-relock.sh src/gradle_wrapper.bats' "$ROOT/.github/workflows/relock.yml" \
  || fail "relock.yml does not run the Gradle script on src/gradle_wrapper.bats"
grep -Fxq '        src/gradle_wrapper.bats' "$ROOT/.github/workflows/relock.yml" \
  || fail "relock.yml does not list src/gradle_wrapper.bats in repin-paths"
echo "ok: relock.yml runs the Gradle script"
