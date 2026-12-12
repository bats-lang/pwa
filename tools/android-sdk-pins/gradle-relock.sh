#!/bin/sh
# The Gradle pin's part of the daily relock (bats-lang/pwa#351, area: android-relock, keyword:
# gradle-wrapper). Shell because bats has no HTTP client: this fetches Gradle's versions feed
# and, for a move, the target's published .sha256, as text files, and runs repository-prototype's
# `repin gradle` on them (it decides: the newest stable release of the pin's major at least 7
# days old, never a new major). It decides nothing itself: it writes the pin as the
# gradle-wrapper.properties repin reads, and writes what repin names back into the two
# literals of src/gradle_wrapper.bats.
#
# usage: relock.sh <src/gradle_wrapper.bats>     (run in the repository's root by relock-pins.yml)
# environment: REPIN_RECORDS              the file the move records are appended to (required)
#              BATS_REPOSITORY            where tools/repin is built (relock-pins.yml's job does it)
#              REPIN                      the built repin (a test's; else under BATS_REPOSITORY)
#              GRADLE_NOW                 whole seconds since the epoch, in place of the clock (a test's)
#              GRADLE_VERSIONS_URL        Gradle's versions/all (a test's; Gradle's by default)
#              GRADLE_DISTRIBUTIONS_URL   the directory of the distributions' .sha256 (a test's)
set -eu
source_file=${1:?usage: relock.sh <src/gradle_wrapper.bats>}
: "${REPIN_RECORDS:?REPIN_RECORDS names the file the move records are appended to}"
repin=${REPIN:-${BATS_REPOSITORY:?BATS_REPOSITORY names the package repository}/tools/repin/dist/debug/repin}
versions_url=${GRADLE_VERSIONS_URL:-https://services.gradle.org/versions/all}
distributions_url=${GRADLE_DISTRIBUTIONS_URL:-https://services.gradle.org/distributions}
now=${GRADLE_NOW:-$(date -u +%s)}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# the two literals of the pin, each exactly once, in the form this script writes back
version_line='^implement gradle_version () = "[0-9A-Za-z.-]*"$'
checksum_line='^implement gradle_sha256 () = "[0-9a-f]\{64\}"$'
[ "$(grep -c "$version_line" "$source_file")" = 1 ] || { echo "relock.sh: $source_file has not exactly one gradle_version literal" >&2; exit 1; }
[ "$(grep -c "$checksum_line" "$source_file")" = 1 ] || { echo "relock.sh: $source_file has not exactly one gradle_sha256 literal" >&2; exit 1; }
version=$(grep "$version_line" "$source_file" | cut -d'"' -f2)
checksum=$(grep "$checksum_line" "$source_file" | cut -d'"' -f2)

# the pin as the properties file repin reads (the shape Gradle's wrapper task writes)
{ echo "distributionBase=GRADLE_USER_HOME"
  echo "distributionPath=wrapper/dists"
  echo "distributionSha256Sum=$checksum"
  echo "distributionUrl=https\\://services.gradle.org/distributions/gradle-$version-bin.zip"
  echo "networkTimeout=10000"
  echo "validateDistributionUrl=true"
  echo "zipStoreBase=GRADLE_USER_HOME"
  echo "zipStorePath=wrapper/dists"; } > "$work/gradle-wrapper.properties"

# unpinned: Gradle's versions/all is the source the pin is taken from; no checksum of it exists to check (check-pins keyword: source of truth, repository-prototype#439)
# compact, so the text stays far under the 524288 bytes repin reads
curl -fsSL --retry 3 --retry-delay 5 "$versions_url" | jq -c . > "$work/versions.json"
# the first run of repin only learns the target: any 64 hex digits will do
printf '%064d\n' 0 > "$work/placeholder"
"$repin" gradle "$work/gradle-wrapper.properties" "$work/versions.json" "$work/placeholder" "$now" "$work/updates" > "$work/records"

if [ -s "$work/updates" ]; then
  read -r target < "$work/updates"
  case "$target" in
    ''|*[!0-9A-Za-z.-]*) echo "relock.sh: repin named a Gradle version that is refused: $target" >&2; exit 1 ;;
  esac
  [ ${#target} -le 32 ] || { echo "relock.sh: Gradle version $target is over the 32 bytes gradle_version holds" >&2; exit 1; }
  # unpinned: this download is Gradle's own published .sha256 for the release, the checksum the pin copies; it has none of its own (check-pins keyword: source of truth, repository-prototype#439)
  # the checksum Gradle publishes for the target, copied and never computed
  curl -fsSL --retry 3 --retry-delay 5 -o "$work/target.sha256" "$distributions_url/gradle-$target-bin.zip.sha256"
  "$repin" gradle "$work/gradle-wrapper.properties" "$work/versions.json" "$work/target.sha256" "$now" "$work/updates" > "$work/records"
  { read -r target; read -r target_checksum; } < "$work/updates"
  case "$target_checksum" in
    *[!0-9a-f]*) echo "relock.sh: repin named a checksum that is refused: $target_checksum" >&2; exit 1 ;;
  esac
  [ ${#target_checksum} -eq 64 ] || { echo "relock.sh: repin named a checksum of ${#target_checksum} digits" >&2; exit 1; }
  echo "moving $source_file to Gradle $target, sha256 $target_checksum"
  sed -e 's|^implement gradle_version () = "[0-9A-Za-z.-]*"$|implement gradle_version () = "'"$target"'"|' \
      -e 's|^implement gradle_sha256 () = "[0-9a-f]\{64\}"$|implement gradle_sha256 () = "'"$target_checksum"'"|' \
      "$source_file" > "$work/moved.bats"
  cat "$work/moved.bats" > "$source_file"
  grep -Fxq "implement gradle_version () = \"$target\"" "$source_file" \
    || { echo "relock.sh: $source_file does not name Gradle $target after the move" >&2; exit 1; }
  grep -Fxq "implement gradle_sha256 () = \"$target_checksum\"" "$source_file" \
    || { echo "relock.sh: $source_file does not hold the published checksum after the move" >&2; exit 1; }
fi
cat "$work/records" >> "$REPIN_RECORDS"
