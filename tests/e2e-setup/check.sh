#!/bin/bash
# The e2e-setup action's scripts (.github/actions/e2e-setup), run by hand
# as its steps run them. Checked: npm ci retried when the connection drops
# (a fake npm; then the real npm against a registry that resets the first
# requests, once inside npm's own retries and once past them), not retried
# for a failure that is not the network's, a lock that does not match
# package.json or is missing fails, the Playwright minimum, the browsers'
# key changing with the Playwright version and not with the app, the
# browsers install retried, sdkmanager's cut repository index retried, and the stall
# tools' apt calls bounded (a
# stalled apt-get is stopped and the next attempt runs, pwa#163) and their packages kept
# between runs (a miss, a hit that asks the mirror for nothing, a cache of another libc6, a
# damaged package, the key, which asks no mirror, pwa#227, pwa#360), and the AddressSanitizer build (a stand-in server: a
# connection dropped and a body cut short are retried, a file with another SHA-256 is refused, pwa#236). The action's YAML (setup-node, the cache) can
# only run in a workflow: the job of check.yml that uses it is that test.
# usage: tests/e2e-setup/check.sh <the e2e-setup tool, tools/e2e-setup/dist/debug/e2e-setup>
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
ACT=$(cd "$HERE/../../.github/actions/e2e-setup" && pwd)
# the tool the action's steps call (tools/e2e-setup), built by the caller: the first argument
TOOL=${1:?usage: tests/e2e-setup/check.sh <the e2e-setup tool>}
TOOL=$(cd "$(dirname "$TOOL")" && pwd)/$(basename "$TOOL")
TMP=$(mktemp -d)
STUB_PID=
ASAN_STUB_PID=
cleanup() { [ -z "$STUB_PID" ] || kill "$STUB_PID" 2>/dev/null || true; [ -z "$ASAN_STUB_PID" ] || kill "$ASAN_STUB_PID" 2>/dev/null || true; rm -rf "$TMP"; }
trap cleanup EXIT
fail() { echo "FAIL: $1"; shift; for f in "$@"; do echo "--- $f"; cat "$f"; done; exit 1; }
export E2E_PAUSE_S=0 E2E_NPM_RETRY_MIN_MS=50 E2E_NPM_RETRY_MAX_MS=200

# --- a fake npm: fails N times with a given message, then succeeds
mkdir -p "$TMP/bin" "$TMP/p1"
cat > "$TMP/bin/npm" <<'FAKE'
#!/bin/sh
n=$(cat "$FAKE_COUNT" 2>/dev/null || echo 0); n=$((n + 1)); echo $n > "$FAKE_COUNT"
echo "args: $*" >> "$FAKE_COUNT.args"
if [ "$n" -le "${FAKE_FAILS:-0}" ]; then echo "$FAKE_MESSAGE" >&2; exit 1; fi
exit 0
FAKE
chmod +x "$TMP/bin/npm"
echo '{"name":"p"}' > "$TMP/p1/package.json"; echo '{}' > "$TMP/p1/package-lock.json"
fake() { # <fails> <message> -> runs npm-ci in p1
  rm -f "$TMP/count" "$TMP/count.args"
  (cd "$TMP/p1" && PATH="$TMP/bin:$PATH" FAKE_COUNT="$TMP/count" FAKE_FAILS=$1 FAKE_MESSAGE=$2 "$TOOL" npm-ci) > "$TMP/out" 2>&1
}
ECONN='npm error code ECONNRESET
npm error network read ECONNRESET'

fake 2 "$ECONN" || fail "two dropped connections were not retried" "$TMP/out"
[ "$(cat "$TMP/count")" = 3 ] || fail "npm ran $(cat "$TMP/count") times, not 3"
grep -q '^args: ci --no-audit --no-fund --fetch-retries=5 --fetch-retry-mintimeout=50 --fetch-retry-maxtimeout=200$' "$TMP/count.args" || fail "npm's arguments" "$TMP/count.args"
if fake 3 "$ECONN"; then fail "three dropped connections passed" "$TMP/out"; fi
grep -q 'failed 3 times on a download' "$TMP/out" || fail "the message of exhausted tries" "$TMP/out"
[ "$(cat "$TMP/count")" = 3 ] || fail "tries past 3"
if fake 1 'npm error code EUSAGE
npm error `npm ci` can only install packages when your package.json and package-lock.json are in sync'; then fail "a lock out of sync passed" "$TMP/out"; fi
[ "$(cat "$TMP/count")" = 1 ] || fail "a failure that is not the network's was retried"
grep -q 'not from the network' "$TMP/out" || fail "the message of a failure not the network's" "$TMP/out"
# the registry says 503: also retried
fake 1 'npm error code E503' || fail "E503 not retried" "$TMP/out"

# --- no lock, no package.json
mkdir "$TMP/p2"; echo '{}' > "$TMP/p2/package.json"
(cd "$TMP/p2" && "$TOOL" npm-ci) > "$TMP/out" 2>&1 && fail "no lock passed" "$TMP/out"
grep -q 'no package-lock.json' "$TMP/out" || fail "the message of no lock" "$TMP/out"

# --- the real npm against a registry that resets connections
if command -v npm >/dev/null && command -v node >/dev/null; then
  mkdir -p "$TMP/tiny" && echo '{"name":"tiny","version":"1.0.0"}' > "$TMP/tiny/package.json"
  (cd "$TMP/tiny" && npm pack --silent --pack-destination "$TMP" >/dev/null)
  node "$HERE/registry-stub.js" "$TMP/tiny-1.0.0.tgz" > "$TMP/port" &
  STUB_PID=$!
  for _ in $(seq 50); do [ -s "$TMP/port" ] && break; sleep 0.1; done
  PORT=$(cat "$TMP/port")
  INTEG=sha512-$(openssl dgst -sha512 -binary "$TMP/tiny-1.0.0.tgz" | base64 -w0)
  real() { # <resets> <dir> -> npm-ci against the stub, in a fresh project
    rm -rf "$2"; mkdir -p "$2"
    echo '{"name":"proj","version":"1.0.0","dependencies":{"tiny":"1.0.0"}}' > "$2/package.json"
    cat > "$2/package-lock.json" <<LOCK
{"name":"proj","version":"1.0.0","lockfileVersion":3,"requires":true,"packages":{"":{"name":"proj","version":"1.0.0","dependencies":{"tiny":"1.0.0"}},"node_modules/tiny":{"version":"1.0.0","resolved":"http://127.0.0.1:$PORT/tiny-1.0.0.tgz","integrity":"$INTEG"}}}
LOCK
    curl -s "http://127.0.0.1:$PORT/__reset/$1" >/dev/null
    (cd "$2" && npm_config_cache="$TMP/npmcache-$1" "$TOOL" npm-ci) > "$TMP/out" 2>&1
  }
  # 3 resets: inside npm's own 5 retries, one npm ci
  real 3 "$TMP/r1" || fail "3 resets (npm's own retries)" "$TMP/out"
  [ -f "$TMP/r1/node_modules/tiny/package.json" ] || fail "tiny not installed"
  [ "$(curl -s "http://127.0.0.1:$PORT/__count")" = 4 ] || fail "requests seen: $(curl -s "http://127.0.0.1:$PORT/__count"), not 4"
  # 8 resets: npm gives up after 6 requests, the second npm ci succeeds
  real 8 "$TMP/r2" || fail "8 resets (past npm's retries)" "$TMP/out"
  [ -f "$TMP/r2/node_modules/tiny/package.json" ] || fail "tiny not installed after 8 resets"
  grep -q 'the download failed (try 1 of 3)' "$TMP/out" || fail "the warning of the whole install again" "$TMP/out"
  # resets for ever: fails with the clear message
  real 1000 "$TMP/r3" && fail "endless resets passed" "$TMP/out"
  grep -q 'failed 3 times on a download' "$TMP/out" || fail "the message of endless resets" "$TMP/out"
  # a lock that does not match package.json: fails at once, one try
  real 0 "$TMP/r4" || fail "the control install" "$TMP/out"
  echo '{"name":"proj","version":"1.0.0","dependencies":{"tiny":"2.0.0"}}' > "$TMP/r4/package.json"
  rm -rf "$TMP/r4/node_modules"
  (cd "$TMP/r4" && npm_config_cache="$TMP/npmcache-0" "$TOOL" npm-ci) > "$TMP/out" 2>&1 && fail "a lock out of sync passed" "$TMP/out"
  grep -q 'not from the network' "$TMP/out" || fail "an out-of-sync lock was retried" "$TMP/out"
  grep -q "npm error code E" "$TMP/out" || fail "npm says no code for the mismatch" "$TMP/out"
else
  echo "SKIP: the real npm against a faulting registry (no node or npm)"
fi

# --- the Playwright version: the browsers' key (the minimum is gen-pwa test's, pwa#104, quire#645)
pw() { # <dir> <version>
  mkdir -p "$1/node_modules/playwright-core"
  echo "{\"name\":\"playwright-core\",\"version\":\"$2\"}" > "$1/node_modules/playwright-core/package.json"
}
ver() { # <dir> -> the outputs in <dir>/gh-out, the environment in <dir>/gh-env
  rm -f "$1/gh-out" "$1/gh-env"
  (cd "$1" && BROWSERS_PATH=/tmp/br KEY_PREFIX=pb-Linux-X64- "$TOOL" playwright-version > "$1/gh-out" 2> "$TMP/out" \
    && BROWSERS_PATH=/tmp/br "$TOOL" playwright-environment > "$1/gh-env" 2>> "$TMP/out")
}
mkdir "$TMP/a" "$TMP/b" "$TMP/c"
pw "$TMP/a" 1.58.2; pw "$TMP/b" 1.58.2; pw "$TMP/c" 1.57.0
echo 'console.log("app a")' > "$TMP/a/app.js"; echo 'console.log("app b, other")' > "$TMP/b/app.js"
ver "$TMP/a" || fail "1.58.2" "$TMP/out"
ver "$TMP/b" || fail "1.58.2 (b)" "$TMP/out"
cmp -s "$TMP/a/gh-out" "$TMP/b/gh-out" || fail "the key changed with the app" "$TMP/a/gh-out" "$TMP/b/gh-out"
grep -q '^version=1.58.2$' "$TMP/a/gh-out" || fail "the version" "$TMP/a/gh-out"
grep -q '^browsers=/tmp/br$' "$TMP/a/gh-out" || fail "the directory" "$TMP/a/gh-out"
grep -q '^browsers-key=pb-Linux-X64-1.58.2$' "$TMP/a/gh-out" || fail "the key" "$TMP/a/gh-out"
grep -q '^PLAYWRIGHT_BROWSERS_PATH=/tmp/br$' "$TMP/a/gh-env" || fail "the env" "$TMP/a/gh-env"
ver "$TMP/c" || fail "1.57.0 (no minimum here)" "$TMP/out"
grep -q '^browsers-key=pb-Linux-X64-1.57.0$' "$TMP/c/gh-out" || fail "the key moves with the version" "$TMP/c/gh-out"
pw "$TMP/c" 1.59.0-alpha-1756; ver "$TMP/c" || fail "a pre-release" "$TMP/out"
grep -q '^browsers-key=pb-Linux-X64-1.59.0-alpha-1756$' "$TMP/c/gh-out" || fail "the key of a pre-release" "$TMP/c/gh-out"
mkdir "$TMP/d"; ver "$TMP/d" && fail "no playwright-core passed" "$TMP/out"
grep -q 'playwright-core is not there' "$TMP/d/gh-out" "$TMP/out" || fail "the message of no Playwright" "$TMP/out"
# a version that is not one, or that would add a line to the outputs, is refused and prints no output
for bad in 'x' '1.58' '1.58.0\nevil=1' '1 .2.3'; do
  mkdir -p "$TMP/g/node_modules/playwright-core"
  printf '{"version":"%s"}' "$bad" > "$TMP/g/node_modules/playwright-core/package.json"
  ver "$TMP/g" && fail "version '$bad' passed" "$TMP/g/gh-out"
  [ ! -s "$TMP/g/gh-out" ] || fail "output for version '$bad'" "$TMP/g/gh-out"
done
printf '{"name":"x"}' > "$TMP/g/node_modules/playwright-core/package.json"; ver "$TMP/g" && fail "no version member passed" "$TMP/g/gh-out"
printf 'not json' > "$TMP/g/node_modules/playwright-core/package.json"; ver "$TMP/g" && fail "not JSON passed" "$TMP/g/gh-out"

# --- the browsers: installed into the directory, retried
mkdir -p "$TMP/e/node_modules/.bin"
cat > "$TMP/e/node_modules/.bin/playwright" <<'FAKE'
#!/bin/sh
n=$(cat "$FAKE_COUNT" 2>/dev/null || echo 0); n=$((n + 1)); echo $n > "$FAKE_COUNT"
echo "$* in $PLAYWRIGHT_BROWSERS_PATH" >> "$FAKE_COUNT.args"
if [ "$n" -le "${FAKE_FAILS:-0}" ]; then echo "Error: Download failed: server returned code 500 body" >&2; exit 1; fi
mkdir -p "$PLAYWRIGHT_BROWSERS_PATH/chromium_headless_shell-1"
FAKE
chmod +x "$TMP/e/node_modules/.bin/playwright"
rm -f "$TMP/count" "$TMP/count.args"
(cd "$TMP/e" && FAKE_COUNT="$TMP/count" FAKE_FAILS=2 PLAYWRIGHT_BROWSERS_PATH="$TMP/br/ms" "$TOOL" browsers) > "$TMP/out" 2>&1 || fail "the browsers install, 2 drops" "$TMP/out"
[ -d "$TMP/br/ms/chromium_headless_shell-1" ] || fail "no browsers directory"
[ "$(cat "$TMP/count")" = 3 ] || fail "the install ran $(cat "$TMP/count") times"
grep -q "^install chromium in $TMP/br/ms$" "$TMP/count.args" || fail "install's arguments" "$TMP/count.args"

# --- retry: sdkmanager's repository index cut short is a download failure (pwa#169)
cat > "$TMP/index-cut" <<'FAKE'
#!/bin/sh
n=$(cat "$FAKE_COUNT" 2>/dev/null || echo 0); n=$((n + 1)); echo $n > "$FAKE_COUNT"
if [ "$n" -le 1 ]; then
  echo "Warning: Errors during XML parse:" >&2
  echo "Warning: Additionally, the fallback loader failed to parse the XML." >&2
  echo "parsing problem. XML document structures must start and end within the same entity." >&2
  echo "Failed to find package 'system-images;android-34;default;x86_64'" >&2
  exit 1
fi
exit 0
FAKE
chmod +x "$TMP/index-cut"
rm -f "$TMP/count"
(E2E_ATTEMPTS=3 E2E_PAUSE_S=0 FAKE_COUNT="$TMP/count"; export E2E_ATTEMPTS E2E_PAUSE_S FAKE_COUNT
 "$TOOL" retry "the SDK packages" "$TMP/index-cut") > "$TMP/out" 2>&1 \
  || fail "a repository index cut short was not retried" "$TMP/out"
[ "$(cat "$TMP/count")" = 2 ] || fail "the index case ran $(cat "$TMP/count") times, not 2"
grep -q 'the download failed (try 1 of 3)' "$TMP/out" \
  || fail "the index retry was not said" "$TMP/out"

# --- the stall tools: every apt call bounded, a stalled one stopped, the next attempt run;
# the packages kept between runs (pwa#227): a miss fetches and keeps them, a hit asks the mirror for nothing
mkdir -p "$TMP/f/bin"
cat > "$TMP/f/bin/sudo" <<'FAKE'
#!/bin/sh
exec "$@"
FAKE
cat > "$TMP/f/bin/dpkg-query" <<'FAKE'
#!/bin/sh
printf '%s' "${FAKE_LIBC:-2.39-0ubuntu8}"
FAKE
cat > "$TMP/f/bin/apt-get" <<'FAKE'
#!/bin/sh
# A fake apt-get over the archives directory E2E_APT_ARCHIVES.
# FAKE_STALL: the number of first calls (simulations apart) that never return (a mirror that stalls)
# -s install: the Inst lines of the packages; --download-only: a .deb the archives lack is
# taken from the "mirror" (listed in $FAKE_COUNT.fetched); a .deb whose bytes are not the
# mirror's is fetched again (apt checks an archive against the index's hashes); install: the
# .debs it used are listed in $FAKE_COUNT.installed, from the archives, else the mirror
ARGS="$*"
sim=no; dl=no; action=; pkgs=
while [ $# -gt 0 ]; do
  case $1 in
    -o) shift ;;
    -s) sim=yes ;;
    --download-only) dl=yes ;;
    -*) ;;
    update|install) action=$1 ;;
    *) pkgs="$pkgs $1" ;;
  esac
  shift
done
# FAKE_FAIL: a package whose download and install fail (status 100); FAKE_FAIL_INSTALL: one whose
# install fails after its download succeeded (libc6-dbg=<version> is the package libc6-dbg)
failing() { for pkg in $pkgs; do [ "${pkg%%=*}" = "$1" ] && return 0; done; return 1; }
# FAKE_MISSING: the index lacks the installed libc6's libc6-dbg (quire#1122), until an update when FAKE_REFRESH_FIXES
if [ "$sim" = no ] && [ "$action" = update ]; then echo update >> "$FAKE_COUNT.updated"; fi
if [ "$action" = install ] && [ -n "${FAKE_MISSING:-}" ] && failing libc6-dbg \
  && ! { [ -n "${FAKE_REFRESH_FIXES:-}" ] && [ -s "$FAKE_COUNT.updated" ]; }; then
  echo "E: Version '2.39-0ubuntu8' for 'libc6-dbg' was not found" >&2; exit 100
fi
if [ "$sim" = no ] && [ "$action" = install ]; then
  if [ -n "${FAKE_FAIL:-}" ] && failing "$FAKE_FAIL"; then echo "E: unable to locate $FAKE_FAIL" >&2; exit 100; fi
  if [ "$dl" = no ] && [ -n "${FAKE_FAIL_INSTALL:-}" ] && failing "$FAKE_FAIL_INSTALL"; then echo "E: dpkg failed for $FAKE_FAIL_INSTALL" >&2; exit 100; fi
fi
if [ "$sim" = no ]; then
  n=$(cat "$FAKE_COUNT" 2>/dev/null || echo 0); n=$((n + 1)); echo $n > "$FAKE_COUNT"
  echo "$ARGS" >> "$FAKE_COUNT.args"
  if [ "$n" -le "${FAKE_STALL:-0}" ]; then exec sleep 60; fi
fi
debs_of() { # <package> -> name version arch lines
  case $1 in
    gdb) echo "gdb 15.1-1 amd64"; echo "gdb-common 1:15.1-1 all" ;;
    elfutils) echo "elfutils 0.190-1 amd64" ;;
    libc6-dbg=*) echo "libc6-dbg ${1#libc6-dbg=} amd64" ;;
    rr) echo "rr 5.7.0-1 amd64" ;;
  esac
}
for pkg in $pkgs; do
  debs_of "$pkg" | while read -r name version arch; do
    case $version in *:*) fversion=${version%%:*}%3a${version#*:} ;; *) fversion=$version ;; esac
    file=${name}_${fversion}_${arch}.deb
    if [ "$sim" = yes ]; then
      echo "Inst $name (${version} Ubuntu:24.04/noble-updates [$arch])"
    elif [ "$action" = install ]; then
      if [ "$dl" = no ]; then
        if [ "$(cat "$E2E_APT_ARCHIVES/$file" 2>/dev/null)" != "mirror:$file" ]; then echo "$file" >> "$FAKE_COUNT.fetched"; fi
        echo "$file" >> "$FAKE_COUNT.installed"
      elif [ "$(cat "$E2E_APT_ARCHIVES/$file" 2>/dev/null)" != "mirror:$file" ]; then
        echo "$file" >> "$FAKE_COUNT.fetched"
        echo "mirror:$file" > "$E2E_APT_ARCHIVES/$file"
      fi
    fi
  done
done
exit 0
FAKE
cat > "$TMP/f/bin/apt-cache" <<'FAKE'
#!/bin/sh
# madison of libc6-dbg: the versions of FAKE_INDEX (default: the installed libc6's)
for v in ${FAKE_INDEX:-${FAKE_LIBC:-2.39-0ubuntu8}}; do
  echo " libc6-dbg | $v | http://archive.ubuntu.com/ubuntu noble-updates/main amd64 Packages"
done
FAKE
chmod +x "$TMP/f/bin/sudo" "$TMP/f/bin/dpkg-query" "$TMP/f/bin/apt-get" "$TMP/f/bin/apt-cache"
stall() { # <stalled calls> <debs dir> [libc6] -> stall-tools.sh install, an empty archives directory and state
  rm -rf "$TMP/count" "$TMP/count.updated" "$TMP/count.args" "$TMP/count.fetched" "$TMP/count.installed" "$TMP/f/arch" "$TMP/f/state"
  mkdir -p "$TMP/f/arch"
  PATH="$TMP/f/bin:$PATH" FAKE_COUNT="$TMP/count" FAKE_STALL=$1 FAKE_LIBC=${3:-2.39-0ubuntu8} E2E_APT_HANG_S=1 E2E_PAUSE_S=0 \
    E2E_APT_ARCHIVES="$TMP/f/arch" E2E_STALL_STATE="$TMP/f/state" STALL_DEBS_DIR=$2 "$ACT/stall-tools.sh" install > "$TMP/out" 2>&1
}
# The key names the runner (RUNNER_OS, RUNNER_ARCH: a GitHub runner sets them, "Linux" and "X64";
# the script falls back to linux and x64 when they are unset), so the test sets them itself and
# does not read the environment it runs in: stall_key takes them as arguments, "-" for unset.
stall_key() { # <libc6> [runner os] [runner arch] -> the key of stall-tools.sh key, in $TMP/f/key
  rm -rf "$TMP/count" "$TMP/count.args" "$TMP/f/state"; : > "$TMP/f/key"
  case ${2:-Linux} in -) runner_os='-u RUNNER_OS' ;; *) runner_os="RUNNER_OS=${2:-Linux}" ;; esac
  case ${3:-X64} in -) runner_arch='-u RUNNER_ARCH' ;; *) runner_arch="RUNNER_ARCH=${3:-X64}" ;; esac
  # shellcheck disable=SC2086
  env $runner_os $runner_arch PATH="$TMP/f/bin:$PATH" FAKE_COUNT="$TMP/count" FAKE_LIBC=$1 E2E_PAUSE_S=0 E2E_STALL_STATE="$TMP/f/state" \
    GITHUB_OUTPUT="$TMP/f/key" "$ACT/stall-tools.sh" key > "$TMP/out" 2>&1
}
stall 1 "$TMP/f/debs1" || fail "stall-tools.sh failed after a stalled download" "$TMP/out"
grep -q 'gdb, elfutils: apt-get did not return in 1s and was stopped (try 1 of 3)' "$TMP/out" || fail "the stalled download was not stopped" "$TMP/out"
grep -q 'installed=yes' "$TMP/out" || fail "the next attempt did not install" "$TMP/out"
[ "$(grep -c '^-o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30 -o Acquire::Retries=3 install -y -q --download-only gdb elfutils$' "$TMP/count.args")" = 2 ] || fail "the download did not run twice, bounded" "$TMP/count.args"
# no update (pwa#360: the packages are named from the image's index): the stalled download twice, then
# a download of the other 2 groups and an install of each of the 3 (7 calls)
[ "$(wc -l < "$TMP/count.args")" = 7 ] || fail "apt-get ran $(wc -l < "$TMP/count.args") times, not 7" "$TMP/count.args"
! grep -q ' update -q$' "$TMP/count.args" || fail "an update ran with a mirror that answers" "$TMP/count.args"
[ "$(grep -c '^-o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30 -o Acquire::Retries=3 ' "$TMP/count.args")" = 7 ] || fail "an apt call without apt's own bounds" "$TMP/count.args"
grep -q 'install -y -q --no-upgrade libc6-dbg=2.39-0ubuntu8$' "$TMP/count.args" || fail "libc6-dbg is not pinned to the installed libc6" "$TMP/count.args"
! grep -q '::error::' "$TMP/out" || fail "an installer that succeeds said an error" "$TMP/out"
# every call stalls: three tries of each of the 3 downloads (9 calls) and no update (pwa#360), then the step
# fails (pwa#291), naming each of the 4 tools
if stall 1000 "$TMP/f/debs2"; then fail "stall-tools.sh passed when every call stalled" "$TMP/out"; fi
grep -q 'installed=no' "$TMP/out" || fail "installed=no not said" "$TMP/out"
for tool in gdb elfutils libc6-dbg rr; do
  grep -q "^::error::$tool could not be installed: apt-get failed with status 124$" "$TMP/out" || fail "the missing $tool not said, with the status" "$TMP/out"
done
! grep -q ' update -q$' "$TMP/count.args" || fail "a mirror that stalls was asked for an update" "$TMP/count.args"
[ "$(wc -l < "$TMP/count.args")" = 9 ] || fail "apt-get ran $(wc -l < "$TMP/count.args") times, not 9" "$TMP/count.args"
# stalled download, no update: the first group's 3 tries stall and the step fails naming it with 124; the
# index is not updated, and the other groups are downloaded and installed (the 3 stalls, 2 downloads, 2 installs)
if stall 3 "$TMP/f/debs-stalled"; then fail "stall-tools.sh passed when the gdb download stalled every try" "$TMP/out"; fi
grep -q '^::error::gdb could not be installed: apt-get failed with status 124$' "$TMP/out" || fail "the stalled gdb not said, with the status" "$TMP/out"
! grep -q ' update -q$' "$TMP/count.args" || fail "a stalled download updated the index" "$TMP/count.args"
[ "$(wc -l < "$TMP/count.args")" = 7 ] || fail "apt-get ran $(wc -l < "$TMP/count.args") times, not 7" "$TMP/count.args"
grep -q '^libc6-dbg_2.39-0ubuntu8_amd64.deb$' "$TMP/count.installed" || fail "libc6-dbg was not installed after the gdb stall" "$TMP/count.installed"
grep -q '^rr_5.7.0-1_amd64.deb$' "$TMP/count.installed" || fail "rr was not installed after the gdb stall" "$TMP/count.installed"
# a tool that cannot be downloaded, or installed after its download, fails the step and names it with
# apt's status (gdb and elfutils are one apt call, so both are named); the other tools are still tried
for mode in FAKE_FAIL FAKE_FAIL_INSTALL; do
  for tool in gdb elfutils libc6-dbg rr; do
    case $tool in gdb|elfutils) named="gdb elfutils" ;; *) named=$tool ;; esac
    if (export "$mode=$tool"; stall 0 "$TMP/f/debs-$mode-$tool"); then fail "stall-tools.sh passed with $tool failing ($mode)" "$TMP/out"; fi
    for n in $named; do
      grep -q "^::error::$n could not be installed: apt-get failed with status 100$" "$TMP/out" || fail "$n not named when $tool fails ($mode)" "$TMP/out"
    done
    [ "$(grep -c '^::error::' "$TMP/out")" = "$(echo $named | wc -w)" ] || fail "an error for a tool that installed, when $tool fails ($mode)" "$TMP/out"
    case $tool in rr|libc6-dbg) grep -q 'installed=yes' "$TMP/out" || fail "gdb not installed when only $tool fails ($mode)" "$TMP/out" ;; esac
  done
done

# libc6-dbg of the installed libc6 is not in the index (quire#1122): the index is updated once and the exact
# version asked again; when that finds it the step passes, else the miss is named with the versions the index has
(export FAKE_MISSING=1 FAKE_REFRESH_FIXES=1 FAKE_INDEX=2.39-0ubuntu9; stall 0 "$TMP/f/debs-missing-fixed") || fail "a miss the update fixes failed the step" "$TMP/out"
[ "$(grep -c ' update -q$' "$TMP/count.args")" = 1 ] || fail "the index was not updated once" "$TMP/count.args"
! grep -q '^::error::' "$TMP/out" || fail "a miss the update fixed said an error" "$TMP/out"
grep -q '^libc6-dbg_2.39-0ubuntu8_amd64.deb$' "$TMP/count.installed" || fail "libc6-dbg was not installed after the update" "$TMP/count.installed"
if (export FAKE_MISSING=1 FAKE_INDEX="2.39-0ubuntu9 2.39-0ubuntu10"; stall 0 "$TMP/f/debs-missing"); then fail "stall-tools.sh passed with the version not in the index" "$TMP/out"; fi
grep -q "^::error::libc6-dbg=2.39-0ubuntu8 was asked for and is not in the index after an update (it has: 2.39-0ubuntu9 2.39-0ubuntu10)$" "$TMP/out" || fail "the miss was not named after the update" "$TMP/out"
grep -q '^::error::libc6-dbg could not be installed: apt-get failed with status 100$' "$TMP/out" || fail "libc6-dbg not named as failed" "$TMP/out"
[ "$(grep -c ' update -q$' "$TMP/count.args")" = 1 ] || fail "the index was updated more than once for a miss" "$TMP/count.args"
grep -q 'installed=yes' "$TMP/out" || fail "gdb not installed when only libc6-dbg is missing" "$TMP/out"
# the nearest input that is no miss: the version is in the index and the download fails with apt's 100; the one update, no miss said
if (export FAKE_FAIL=libc6-dbg; stall 0 "$TMP/f/debs-fail-in-index"); then fail "stall-tools.sh passed with libc6-dbg failing" "$TMP/out"; fi
[ "$(grep -c ' update -q$' "$TMP/count.args")" = 1 ] || fail "a failure that is no miss updated the index again" "$TMP/count.args"
! grep -q 'is not in the index' "$TMP/out" || fail "a failure that is no miss said a miss" "$TMP/out"
# two groups end with apt's 100 (libc6-dbg not in the index, rr failing): one update in the run, not one a group;
# count.args holds gdb's download, the update and gdb's install (3: the fake's 100s exit before they are counted)
if (export FAKE_MISSING=1 FAKE_FAIL=rr FAKE_INDEX=2.39-0ubuntu9; stall 0 "$TMP/f/debs-two-100"); then fail "stall-tools.sh passed with libc6-dbg and rr failing" "$TMP/out"; fi
[ "$(grep -c ' update -q$' "$TMP/count.args")" = 1 ] || fail "two groups failing with 100 updated the index more than once" "$TMP/count.args"
[ "$(wc -l < "$TMP/count.args")" = 3 ] || fail "apt-get ran $(wc -l < "$TMP/count.args") times, not 3" "$TMP/count.args"
grep -q '^::error::rr could not be installed: apt-get failed with status 100$' "$TMP/out" || fail "rr not named as failed" "$TMP/out"

# a miss: the mirror is asked for each of the 5 packages once, and they are kept
stall 0 "$TMP/f/cache" || fail "a miss" "$TMP/out"
grep -q '^Stall tools: 0 of 5 packages restored from the cache$' "$TMP/out" || fail "a miss not said" "$TMP/out"
[ "$(sort "$TMP/count.fetched" | uniq | wc -l)" = 5 ] && [ "$(wc -l < "$TMP/count.fetched")" = 5 ] || fail "the mirror was not asked for each package once" "$TMP/count.fetched"
[ "$(ls "$TMP/f/cache" | wc -l)" = 5 ] || fail "a miss did not keep the 5 packages" "$TMP/out"
[ -f "$TMP/f/cache/gdb-common_1%3a15.1-1_all.deb" ] && [ -f "$TMP/f/cache/libc6-dbg_2.39-0ubuntu8_amd64.deb" ] || fail "the kept names (an epoch is %3a)" "$TMP/out"
grep -q 'installed=yes' "$TMP/out" || fail "a miss did not install" "$TMP/out"
# a hit: the mirror is asked for nothing, and the same 5 packages are installed
stall 0 "$TMP/f/cache" || fail "a hit" "$TMP/out"
grep -q '^Stall tools: 5 of 5 packages restored from the cache$' "$TMP/out" || fail "a hit not said" "$TMP/out"
[ ! -s "$TMP/count.fetched" ] || fail "a hit asked the mirror" "$TMP/count.fetched"
[ "$(sort -u "$TMP/count.installed" | wc -l)" = 5 ] || fail "a hit did not install the 5 packages" "$TMP/count.installed"
# a cache of another libc6 (the image moved): libc6-dbg of the installed one only, from the mirror;
# the old one is neither installed nor kept
stall 0 "$TMP/f/cache" 2.39-0ubuntu7 || fail "a cache of another libc6" "$TMP/out"
grep -q '^Stall tools: 4 of 5 packages restored from the cache$' "$TMP/out" || fail "the other libc6 was trusted" "$TMP/out"
[ "$(cat "$TMP/count.fetched")" = libc6-dbg_2.39-0ubuntu7_amd64.deb ] || fail "the mirror was asked for more or less than libc6-dbg of the installed libc6" "$TMP/count.fetched"
! grep -q 'ubuntu8' "$TMP/count.installed" || fail "libc6-dbg of the other libc6 was installed" "$TMP/count.installed"
[ -f "$TMP/f/cache/libc6-dbg_2.39-0ubuntu7_amd64.deb" ] && [ ! -e "$TMP/f/cache/libc6-dbg_2.39-0ubuntu8_amd64.deb" ] || fail "the cache was not rewritten for the installed libc6" "$TMP/out"
# a damaged cached package: apt's own check fetches it again
stall 0 "$TMP/f/cache" 2.39-0ubuntu7 || fail "a hit before the damage" "$TMP/out"
printf 'damaged' > "$TMP/f/cache/rr_5.7.0-1_amd64.deb"
stall 0 "$TMP/f/cache" 2.39-0ubuntu7 || fail "a damaged package" "$TMP/out"
[ "$(cat "$TMP/count.fetched")" = rr_5.7.0-1_amd64.deb ] || fail "a damaged package was trusted" "$TMP/count.fetched"
# the key names the packages' versions and the libc6: it moves with either
stall_key 2.39-0ubuntu8 || fail "the key" "$TMP/out"
KEY8=$(cat "$TMP/f/key")
echo "$KEY8" | grep -q '^key=stall-tools-Linux-X64-libc6-2.39-0ubuntu8-5-[0-9a-f]\{16\}$' || fail "the key" "$TMP/f/key"
# the runner is in the key: unset it is linux and x64, another runner is another key
stall_key 2.39-0ubuntu8 - - || fail "the key with no runner variables" "$TMP/out"
cat "$TMP/f/key" | grep -q '^key=stall-tools-linux-x64-libc6-2.39-0ubuntu8-5-[0-9a-f]\{16\}$' || fail "the key of no runner variables" "$TMP/f/key"
stall_key 2.39-0ubuntu8 macOS ARM64 || fail "the key of another runner" "$TMP/out"
cat "$TMP/f/key" | grep -q '^key=stall-tools-macOS-ARM64-libc6-2.39-0ubuntu8-5-[0-9a-f]\{16\}$' || fail "the key of another runner" "$TMP/f/key"
stall_key 2.39-0ubuntu7 || fail "the key of another libc6" "$TMP/out"
[ "$(cat "$TMP/f/key")" != "$KEY8" ] || fail "the key did not move with the libc6" "$TMP/f/key"
stall_key 2.39-0ubuntu8 || fail "the key again" "$TMP/out"
[ "$(cat "$TMP/f/key")" = "$KEY8" ] || fail "the key is not the same for the same packages" "$TMP/f/key"
# the key asks no mirror (pwa#360): with every apt-get that goes to it stalled, it still names the packages at once
rm -rf "$TMP/count" "$TMP/count.args" "$TMP/f/state"; : > "$TMP/f/key"
PATH="$TMP/f/bin:$PATH" FAKE_COUNT="$TMP/count" FAKE_STALL=1000 FAKE_LIBC=2.39-0ubuntu8 RUNNER_OS=Linux RUNNER_ARCH=X64 E2E_APT_HANG_S=1 E2E_PAUSE_S=0 E2E_STALL_STATE="$TMP/f/state" \
  GITHUB_OUTPUT="$TMP/f/key" "$ACT/stall-tools.sh" key > "$TMP/out" 2>&1 || fail "a key with a mirror that stalls failed the job" "$TMP/out"
[ "$(cat "$TMP/f/key")" = "$KEY8" ] || fail "the key of a mirror that stalls is not the key of one that answers" "$TMP/f/key"
[ ! -e "$TMP/count.args" ] || fail "the key step called apt-get against the mirror" "$TMP/count.args"

# --- the Japanese font: a miss fetches the pinned deb, a hit fetches nothing (pwa#226)
mkdir -p "$TMP/j/root/usr/share/fonts/opentype/ipafont-gothic" "$TMP/j/root/DEBIAN"
printf 'font one' > "$TMP/j/root/usr/share/fonts/opentype/ipafont-gothic/ipag.ttf"
printf 'font two' > "$TMP/j/root/usr/share/fonts/opentype/ipafont-gothic/ipagp.ttf"
printf 'Package: fonts-ipafont-gothic\nVersion: 00303-21ubuntu1\nArchitecture: all\nMaintainer: t <t@example.com>\nDescription: test\n' > "$TMP/j/root/DEBIAN/control"
dpkg-deb -b "$TMP/j/root" "$TMP/j/good.deb" > /dev/null
printf 'other' > "$TMP/j/root/usr/share/fonts/opentype/ipafont-gothic/ipag.ttf"
dpkg-deb -b "$TMP/j/root" "$TMP/j/bad.deb" > /dev/null
GOOD_SHA=$(sha256sum "$TMP/j/good.deb" | cut -d' ' -f1)
FILES_SUMS="$(printf 'font one' | sha256sum | cut -d' ' -f1)  ipag.ttf
$(printf 'font two' | sha256sum | cut -d' ' -f1)  ipagp.ttf"
font() { # <urls> <fonts dir> -> japanese-font.sh install with the test's pins, HOME in $TMP/j/home
  E2E_FONT_URLS=$1 E2E_FONT_DEB_SHA256=$GOOD_SHA E2E_FONT_FILES_SHA256=$FILES_SUMS \
    HOME="$TMP/j/home" FONT_DIR=$2 "$ACT/japanese-font.sh" install > "$TMP/out" 2>&1
}
# fontconfig stand-ins: the test fonts are not fonts, so fc-list names the files of the
# user's fonts directory as a real fontconfig names a real font, and a machine that
# already has IPAGothic cannot make the check pass (CI failed on a runner without it)
mkdir -p "$TMP/j/bin"
printf '#!/bin/sh\nexit 0\n' > "$TMP/j/bin/fc-cache"
printf '#!/bin/sh\nls "$HOME"/.local/share/fonts/pwa-e2e-japanese/*.ttf 2>/dev/null\n' > "$TMP/j/bin/fc-list"
chmod +x "$TMP/j/bin/fc-cache" "$TMP/j/bin/fc-list"
rm -rf "$TMP/j/home"; mkdir -p "$TMP/j/home"
OLDPATH=$PATH; PATH="$TMP/j/bin:$PATH"
font "file://$TMP/j/good.deb" "$TMP/j/cache" || fail "a miss with a good deb" "$TMP/out"
grep -q '[0-9] downloaded$' "$TMP/out" || fail "a miss said it downloaded nothing" "$TMP/out"
[ -f "$TMP/j/cache/ipag.ttf" ] && [ -f "$TMP/j/home/.local/share/fonts/pwa-e2e-japanese/ipagp.ttf" ] || fail "the fonts are not in the cache directory and the user's fonts"
font "file://$TMP/j/missing.deb" "$TMP/j/cache" || fail "a hit asked for a download" "$TMP/out"
grep -q 'from the cache, nothing downloaded' "$TMP/out" || fail "a hit was not said" "$TMP/out"
printf 'damaged' > "$TMP/j/cache/ipag.ttf"
font "file://$TMP/j/good.deb" "$TMP/j/cache" || fail "a damaged cache was not fetched again" "$TMP/out"
grep -q '[0-9] downloaded$' "$TMP/out" || fail "a damaged cache was trusted" "$TMP/out"
font "file://$TMP/j/missing.deb file://$TMP/j/good.deb" "$TMP/j/cache2" || fail "the second URL was not tried" "$TMP/out"
grep -q 'missing.deb: not fetched' "$TMP/out" || fail "the first URL's failure was not said" "$TMP/out"
font "file://$TMP/j/bad.deb" "$TMP/j/cache3" && fail "a deb with another hash passed" "$TMP/out"
grep -q 'could not be fetched from any URL' "$TMP/out" || fail "the message of a wrong hash" "$TMP/out"
[ ! -e "$TMP/j/cache3" ] || fail "a wrong deb left a cache directory"
font "file://$TMP/j/missing.deb" "$TMP/j/cache4" && fail "no URL working passed" "$TMP/out"
GITHUB_OUTPUT="$TMP/j/key" "$ACT/japanese-font.sh" key
grep -q '^key=japanese-font-ipafont-gothic-00303-21ubuntu1-71e63f0f88cc$' "$TMP/j/key" || fail "the key" "$TMP/j/key"

# fontconfig listing none of our files fails the step, though another IPAGothic is installed
printf '#!/bin/sh\necho /usr/share/fonts/opentype/ipafont-gothic/ipag.ttf\n' > "$TMP/j/bin/fc-list"
font "file://$TMP/j/good.deb" "$TMP/j/cache5" && fail "a font fontconfig does not list from our directory passed" "$TMP/out"
grep -q 'fontconfig lists no Japanese font after the install' "$TMP/out" || fail "the message of an unlisted font" "$TMP/out"
PATH=$OLDPATH

# --- job-took.sh (pwa#319): `job took <seconds> s` is the last line of the output, passed or failed
last_line() { tail -n 1 "$TMP/took"; }
unset JOB_TOOK_START # CI's job has one (e2e-setup's first step); these cases count from the script's own start
"$ACT/job-took.sh" sh -c 'echo run output' > "$TMP/took" 2>&1 || fail "job-took.sh failed a passing command" "$TMP/took"
last_line | grep -qE '^job took [0-9]+ s$' || fail "a passing command: the last line" "$TMP/took"
status=0
"$ACT/job-took.sh" sh -c 'echo run output; exit 3' > "$TMP/took" 2>&1 || status=$?
[ "$status" = 3 ] || fail "a failing command: the exit status was $status, not 3" "$TMP/took"
grep -qE '^job took [0-9]+ s$' "$TMP/took" || fail "a failing command printed no 'job took' line" "$TMP/took"
last_line | grep -qE '^job took [0-9]+ s$' || fail "a failing command: the line is not the last" "$TMP/took"
grep -q '^run output$' "$TMP/took" || fail "the command's own output is missing" "$TMP/took"
# counted from JOB_TOOK_START when the job has one
JOB_TOOK_START=$(( $(date +%s) - 100 )) "$ACT/job-took.sh" false > "$TMP/took" 2>&1 && fail "false passed" "$TMP/took"
grep -qE '^job took 10[0-9] s$' "$TMP/took" || fail "the seconds from JOB_TOOK_START" "$TMP/took"
# the action starts the clock and puts the script on PATH; android.yml has the line in each of its 3 jobs
grep -q 'JOB_TOOK_START=' "$ACT/action.yml" || fail "e2e-setup does not start the clock"
[ "$(grep -c 'echo "job took ' "$HERE/../../.github/workflows/android.yml")" = 3 ] || fail "android.yml does not print the line in each of its jobs"

# --- the AddressSanitizer build (pwa#236): a stand-in server that drops connections and cuts the body short
mkdir -p "$TMP/asan-src/locales"
printf '#!/bin/sh\necho chrome\n' > "$TMP/asan-src/chrome"; chmod +x "$TMP/asan-src/chrome"
for f in resources.pak icudtl.dat snapshot.bin libEGL.so libvulkan.so.1 locales/en-US.pak chrome_crashpad_handler vk_swiftshader_icd.json unwanted.txt; do
  head -c 200000 /dev/urandom > "$TMP/asan-src/$f"
done
(cd "$TMP/asan-src" && zip -q -r "$TMP/asan.zip" .)
ASAN_HASH=$(sha256sum "$TMP/asan.zip" | cut -d' ' -f1)
node "$HERE/registry-stub.js" "$TMP/asan.zip" > "$TMP/asan-port" &
ASAN_STUB_PID=$!
for _ in $(seq 50); do [ -s "$TMP/asan-port" ] && break; sleep 0.1; done
ASAN_PORT=$(cat "$TMP/asan-port")
# sudo and apt-get are the runner's: a stand-in sudo says what it was asked
cat > "$TMP/bin/sudo" <<'FAKE'
#!/bin/sh
echo "sudo $*" >> "$FAKE_SUDO"
FAKE
chmod +x "$TMP/bin/sudo"
asan() { # <fault> <count> <sha256> -> the tool against the stub, in a fresh directory $TMP/asan-run
  rm -rf "$TMP/asan-run"; mkdir -p "$TMP/asan-run"; rm -f "$TMP/sudo.args"
  curl -s "http://127.0.0.1:$ASAN_PORT/__reset/0" >/dev/null; curl -s "http://127.0.0.1:$ASAN_PORT/__truncate/0" >/dev/null
  curl -s "http://127.0.0.1:$ASAN_PORT/__$1/$2" >/dev/null
  (cd "$TMP/asan-run" && PATH="$TMP/bin:$PATH" FAKE_SUDO="$TMP/sudo.args" ASAN_URL="http://127.0.0.1:$ASAN_PORT/asan.zip" \
    ASAN_SHA256=$3 ASAN_DIR="$TMP/asan-run/asan" "$TOOL" asan) > "$TMP/out" 2>&1
}
asan reset 0 "$ASAN_HASH" || fail "the AddressSanitizer build was not installed" "$TMP/out"
grep -qx "browser=$TMP/asan-run/asan/chrome" "$TMP/out" || fail "the browser line" "$TMP/out"
[ -x "$TMP/asan-run/asan/chrome" ] || fail "chrome was not unpacked"
for f in resources.pak icudtl.dat snapshot.bin libEGL.so libvulkan.so.1 locales/en-US.pak chrome_crashpad_handler vk_swiftshader_icd.json; do
  [ -f "$TMP/asan-run/asan/$f" ] || fail "$f was not unpacked" "$TMP/out"
done
[ ! -e "$TMP/asan-run/asan/unwanted.txt" ] || fail "a file the browser does not need was unpacked"
[ ! -e "$TMP/asan-run/asan.zip" ] || fail "the zip was kept"
grep -q 'libpci3' "$TMP/sudo.args" || fail "libpci3 was not installed" "$TMP/sudo.args"
# a dropped connection and a body cut short are tried again, as retry tries again
asan reset 2 "$ASAN_HASH" || fail "two dropped connections were not retried" "$TMP/out"
grep -q 'AddressSanitizer download: the download failed (try 1 of 3)' "$TMP/out" || fail "the warning of a dropped connection" "$TMP/out"
[ "$(curl -s "http://127.0.0.1:$ASAN_PORT/__count")" = 3 ] || fail "requests seen after two resets: $(curl -s "http://127.0.0.1:$ASAN_PORT/__count"), not 3"
asan truncate 2 "$ASAN_HASH" || fail "two cut-short downloads were not retried" "$TMP/out"
grep -q 'AddressSanitizer download: the download failed (try 2 of 3)' "$TMP/out" || fail "the warning of a cut-short download" "$TMP/out"
grep -q 'curl: (18)' "$TMP/out" || fail "curl did not say the body was cut short" "$TMP/out"
[ -x "$TMP/asan-run/asan/chrome" ] || fail "chrome was not unpacked after a cut-short download"
# a body cut short for ever: three tries, said
asan truncate 1000 "$ASAN_HASH" && fail "endless cut-short downloads passed" "$TMP/out"
grep -q 'AddressSanitizer download failed 3 times on a download' "$TMP/out" || fail "the message of exhausted tries" "$TMP/out"
[ ! -e "$TMP/asan-run/asan" ] || fail "something was unpacked from a download that never finished"
# a file with another SHA-256 is refused and said, with the hash it has, and nothing is unpacked or installed
asan reset 0 "$(printf '0%.0s' $(seq 64))" && fail "a file with the wrong SHA-256 was accepted" "$TMP/out"
grep -q "$ASAN_HASH  $TMP/asan-run/asan.zip" "$TMP/out" || fail "the hash of the file is not shown" "$TMP/out"
grep -q 'is not the pinned ASAN_SHA256' "$TMP/out" || fail "the refusal is not said" "$TMP/out"
[ ! -e "$TMP/asan-run/asan" ] || fail "a refused file was unpacked"
[ ! -e "$TMP/sudo.args" ] || fail "a refused file's libraries were installed" "$TMP/sudo.args"
# the three variables are required
(cd "$TMP" && ASAN_SHA256=$ASAN_HASH ASAN_DIR="$TMP/x" "$TOOL" asan) > "$TMP/out" 2>&1 && fail "no ASAN_URL passed" "$TMP/out"
grep -q 'ASAN_URL, ASAN_SHA256 and ASAN_DIR are all required' "$TMP/out" || fail "the message of a missing variable" "$TMP/out"

echo "e2e-setup: all checks passed"
