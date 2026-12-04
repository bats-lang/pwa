---
paths:
  - .github/actions/e2e-setup/**
  - tools/e2e-setup/**
  - tests/e2e-setup/**
  - .github/workflows/hunt.yml
  - tools/hunt/**
  - tests/hunt/**
---

# The e2e setup action (quire#637)

An app's e2e job installs Node's packages and Playwright's browsers
before `gen-pwa test`, and a dropped connection to the registry there
(quire#635: `ECONNRESET`, 16 minutes in, a merge queue entry lost) ran no
test. `.github/actions/e2e-setup` is a composite action, called by commit
as `android.yml` is (`uses: bats-lang/pwa/.github/actions/e2e-setup@<sha>`,
after the checkout), that does it once for every app:

* `actions/setup-node` with `cache: npm` (the downloads, keyed on the
  lock's hash; `cache-dependency-path` follows `working-directory`);
* `npm ci` (exactly `package-lock.json`: it fails on a lock that does not
  match `package.json` and never rewrites it) with `--fetch-retries=5`
  (npm's default is 2) and npm's default 10 s to 60 s backoff, and the
  whole install again, up to 3 tries with a doubling pause, when it fails
  with a connection's error (`e2e-setup retry`), or an index or archive cut short
  (sdkmanager's `ZipFile unknown archive`, and `parsing problem. XML document
  structures must start and end within the same entity`, both with exit 0 or
  a missing package after); any other failure ends at once;
* the installed Playwright version read from `playwright-core` and
  refused below `playwright-minimum` (pwa#92's reason: quire's fake clock
  needs 1.58), with the message saying why;
* one browsers directory, `$RUNNER_TEMP/ms-playwright`, exported as
  `PLAYWRIGHT_BROWSERS_PATH` (what `gen-pwa test` checks), restored and
  saved by `actions/cache` under the key `playwright-browsers-<os>-<arch>-<Playwright
  version>`, so the key moves when the lock moves Playwright and never
  with the app, and then `playwright install chromium`, retried the same
  way (a hit finds the directory complete and downloads nothing).

**The tool (quire#645, keyword: e2e-setup-tool).** `retry`, `npm-ci`, `browsers` and the
Playwright version are subcommands of `tools/e2e-setup`, a bats binary (`bin`, like
`tools/queue-passed`: pwa is where the apps' shared CI tooling lives, and a second repository
would need its own pins, relock and publish for four commands). The action's first steps set up
bats as the caller pins it (the setup action, by commit, as queue-passed's) and build the tool
from the action's own commit (`bats build --only release`, incremental, the compiler and packages
already there); every later step is one call of it. Values for CI are printed as lines on stdout and
the step appends them (`playwright-version >> $GITHUB_OUTPUT`, `playwright-environment >>
$GITHUB_ENV`), the way `bats clone-repository` and `record-commit` print theirs; errors go to
stdout as `::error::` (stderr for those two, so none reaches the file). `retry LABEL PROGRAM
ARGS...` runs the program through `env`, keeps each attempt's output in
`$RUNNER_TEMP/e2e-setup-attempt.log` and shows it when the attempt ends (it is no longer streamed
line by line), and retries only when the log names a download that failed (the one ERE in the
tool; `grep -Eq`, a third-party tool used as it is): npm's and Playwright's connection errors, an
archive or index cut short. **The Playwright minimum lives in one place**, `gen-pwa test`'s floor
(`src/test_run.bats`, pwa#104), which every job of this action runs: the tool checks the version
reads as one and exports it, and the input `playwright-minimum` is deprecated and ignored (removed
a relock cycle later, keyword: input-overlap). Not carried over: `mkdir -p` of the browsers
directory (`playwright install` and the cache restore make it). `tests/e2e-setup/check.sh <tool>`
runs the old cases against the tool.

It is CI and process, not a change to `gen-pwa test`: that command is
documented to check the browsers and never download them (pwa#82), and
"Changes to pwa" allows only bug fixes and new platforms, so a test
runner that installs packages over the network would be a new feature of
pwa. Playwright's CI documentation says caching the browsers "is not
recommended, since the amount of time it takes to restore the cache is
comparable" and, if done, to key it on the Playwright version; the cache
is here for the registry-free, CDN-free path, not for speed, and
`cache-browsers: false` turns it off. `tests/e2e-setup/check.sh` runs the
scripts against a fake npm and against the real npm and a registry stub
that resets the first N connections (inside npm's retries, past them, for
ever), a lock out of sync, a missing lock, the minimum and the key; the
`check` job runs it, and the example is the action's first user (its
`package-lock.json` is committed for that).

## The AddressSanitizer build (`asan-url`, `asan-sha256`, pwa#236, piece 5 of pwa#132; keyword: asan)

An app that runs its first screen under Chromium's public AddressSanitizer build (a memory error in the
browser named where a release build hangs or dies later, quire#575) had two steps of its own: a download
and a run. The download is now two inputs of the action and one subcommand of the tool, `e2e-setup asan`,
and the app's step is the call of its test with `QUIRE_BROWSER_EXECUTABLE` (or its own variable) set to the
output `asan-browser`.

* **The pins are inputs, not literals of the tool.** `asan-url` (empty installs nothing) and `asan-sha256`
  (required with it). Quire's current values are the documented example, in the input's description:
  position 1625077 (Chromium 149.0.7827.0, the branch of the headless shell the suite runs),
  `https://storage.googleapis.com/chromium-browser-asan/linux-release/asan-linux-release-1625077.zip`,
  SHA-256 `1e4744f206e8a2eca53b3184ff673e1dbed7cdcad146a0f2efc42bdde65749bc`. **How they move:** when the
  app moves to another Chromium branch (the headless shell its Playwright runs), the app picks the position
  of that branch in `chromium-browser-asan/linux-release`, downloads it, checks the server's md5 of the file
  against the download, takes the SHA-256 and changes both inputs in the pull request that moves Playwright;
  the relock does not move them (they name a file, not a package), and nothing here floats.
* **The tool** (`asan`, no argument; ASAN_URL, ASAN_SHA256 and ASAN_DIR from the step): `curl -fsSL` with a
  30 s connect and a 600 s total limit, as `retry` runs a command (a connection that dropped or a body cut
  short, curl's 7, 18, 28, 35, 52, 55 and 56, is tried again up to E2E_ATTEMPTS times; any other failure
  ends it); `sha256sum` of the zip, whose line must be `ASAN_SHA256  ASAN_DIR.zip` (`grep -Fxq`), else the
  file is refused, said with the hash it has, and nothing is unpacked or installed (not retried: another
  try of the same file gives the same hash); `unzip` of only the files the browser needs
  (`chrome`, `*.pak`, `icudtl.dat`, `*.bin`, `*.so`, `libvulkan.so.1`, `locales/*`, `chrome_crashpad_handler`,
  `vk_swiftshader_icd.json`), the zip removed, and `sudo apt-get install libpci3` (the library the build
  links that the runner image lacks), bounded by apt's own timeouts and retried as above. It prints
  `browser=<ASAN_DIR>/chrome`, which the step appends to `GITHUB_OUTPUT`. Curl, sha256sum, unzip, rm and
  apt-get are third-party tools used as they are, run by the tool as `npm` and `grep` are; bats's file
  package of the tool's lock has no unlink, so `rm -f` is the one call for it.
* **Not here: freeing the runner's disk.** Quire's step removed .NET, the Android SDK, GHC and CodeQL before
  the download and failed unless 2 GB were left (quire#1049): which toolchains an app never uses is the
  app's judgement, and the removal is a runner-image fact, so it stays quire's step (before the call) and
  moves only when a second app needs it.
* **Tested** by `tests/e2e-setup/check.sh`, against `registry-stub.js` serving a zip (its `__reset/N` drops
  the first N connections, its `__truncate/N` sends the whole length in the header and half the body):
  an install (the files, no unwanted file, the zip gone, libpci3 asked of a stand-in sudo, the output line),
  two dropped connections and two cut-short bodies retried, a body cut short for ever failing after 3
  tries with nothing unpacked, a file with another SHA-256 refused with its hash shown and nothing
  unpacked or installed, and a missing variable. The step of the action itself runs only in a workflow.

## The old `node-version` input is gone (pwa#254, pwa#261, keyword: input-overlap)

pwa#136 replaced the input `node-version` by `node-version-file` with no overlap; pwa#254 put it back,
deprecated, for one relock cycle, and pwa#261 removed it (the deprecation merged 2026-10-29; quire, the
only outside caller, does not pass it). Its default `""` was not an exact version, which failed
`bats check-pins`. The action reads `node-version-file` only, relative to `working-directory`.

## The stall tools (`stall-tools: "true"`, pwa#178, pwa#163)

An app's stall capture (quire#575) takes native stacks of a frozen renderer
with gdb, elfutils (`eu-stack`), libc6-dbg of exactly the installed libc6 and
rr. The input `stall-tools` (default `"false"`) runs `stall-tools.sh` after
the browsers, on a runner that keeps its passwordless sudo. Every apt call is
bounded twice: apt's own `-o Acquire::http::Timeout`, `Acquire::https::Timeout`
(30 s) and `Acquire::Retries=3`, and `timeout -k 10` around the call
(`E2E_APT_HANG_S`, 600 s: a hang guard for what apt's options do not reach,
never a budget), so a stalled mirror makes an attempt fail and the next of 3
attempts run (a call that never returns would stop the attempts after it).
No
wall-clock budget bounds the step. `tests/e2e-setup/check.sh` plays an
`apt-get` that never returns on its first call, and on every call.

### The packages are kept between runs (pwa#227, quire#907)

Measured (quire run 40350476504, `e2e (library)`): `Fetched 12.7 MB in 3min 53s
(54.3 kB/s)` for gdb, elfutils and libc6-dbg and `2725 kB in 41s` for rr, on a
mirror whose index files came at 10.1 MB/s a minute earlier; `Set up Node.js and
Playwright` took 22 to 37 s in six groups and 631 s and 306 s in two. About 15 MB
a job, so the packages are cached, not the index.

Three steps, in this order: `stall-tools.sh key` (`apt-get update`, bounded as
before, then `apt-get -s install` of the three groups, whose `Inst` lines name
every package apt would fetch, dependencies the image lacks included; the key is
`stall-tools-<os>-<arch>-libc6-<installed libc6>-<count>-<16 hex of the SHA-256 of
the sorted name, version and architecture list>`, so it names the versions and the
libc6 and moves with either), `actions/cache` of `$RUNNER_TEMP/stall-tools-debs`
under it, and `stall-tools.sh install`. The install copies each cached `.deb` that
is on the resolved list into apt's archives (`sudo cp`), runs `apt-get install
--download-only` for each group (apt finds an archive whose size and hashes match
the index and asks the mirror for nothing; for one it lacks or finds damaged it
asks as before, bounded as before), writes the cache directory from the archives
only when every group was fetched (a partial cache would stay under its key for
ever), and then runs the three `apt-get install` calls as before from the
archives. A key whose update failed is `stall-tools-unresolved-<run>-...`, which
no other run looks for. Nothing is trusted from the key: a cached `.deb` that is
not on today's resolved list is not copied, and apt checks the rest against the
index.

Research (2026-10-27), what the comparable setups do and what a hit costs:

* **awalsh128/cache-apt-pkgs-action** (README): resolves the packages and their
  dependencies with `apt-get`, keys on the package list and versions, caches the
  `.deb`s and on a hit installs them with `dpkg`. A hit costs the cache restore and
  the dpkg install, no mirror; a miss runs `apt-get` against the same throttled
  mirror, as here. It is "in maintenance mode" for v1, warns that install scripts and
  dpkg state of some packages do not restore, and has no bounded retry of ours; and
  its apt run is not the `libc6-dbg=<installed libc6>` and `--no-upgrade` calls here.
* **actions/cache of `/var/cache/apt/archives`** (the plain form): needs root to
  restore and save, and the runner's apt config may clean the directory after each
  install, so what is left to save depends on the image; with `--download-only` first
  the `.deb`s are there before any install runs.
* **`apt-get install --download-only`** (apt-get(8): "Download only; package files
  are only retrieved, not unpacked or installed"): puts the `.deb`s in the
  archives and runs no maintainer script; apt checks an archive against the index
  (size, SHA-256) before it uses it, which is what keeps an old cache from being
  installed. It is what this script uses, with `actions/cache` for the directory.

A hit costs: the key step's `apt-get update` (index files, fast on the mirror above),
the restore of about 15 MB from GitHub's cache (same network as the runner, no
throttled mirror), 5 `sudo cp` and the install from the archives. Not done: dpkg by
hand (apt orders the unpack and runs the triggers), and the cache of the index
(`/var/lib/apt/lists`: it moves daily, and the packages are what is slow).
Shell for the reason the other scripts are; the avenue is the one searched in
pwa#242 (a third-party action with the same miss, no bats before bats is built).

The script is shell because a composite action's steps are shell and the
action's other scripts already are (the tool's `retry` and `npm-ci`); `timeout` and
`apt-get` are the tools it drives, and bats has no process to run in a runner
before bats is built.

## The Japanese font (`japanese-font: "true"`, pwa#226, quire#907)

An app whose pages draw Japanese text needs a font with the characters, or
the page shows empty boxes. Quire installed `fonts-noto-cjk` with apt in each
of its 8 e2e groups: a 61.2 MB package from the runner image's mirror, which
some runners reach at 55 kB/s (18 min 32 s in one job, 4 s in a fast one).
Research: Playwright's dependency list for Ubuntu 24.04
(`nativeDeps.js`, `tools`) names `fonts-ipafont-gothic` (3.5 MB) and
`fonts-wqy-zenhei` (7.5 MB) and no Noto CJK, and Puppeteer's troubleshooting
guide installs the same two; `e2e-setup` runs `playwright install chromium`
without `--with-deps`, so it had none. Measured on quire main (Playwright
1.61.0, chromium headless shell 1228, `vertical.spec.js` and
`two-books.spec.js`, 23 tests): IPAGothic alone 23 passed, WenQuanYi alone 23
passed, no CJK font 1 failed (the spec's own precondition, by name), 1 skipped.

So the input installs IPAGothic: its deb (`fonts-ipafont-gothic`
00303-21ubuntu1, 3 513 360 bytes, SHA-256 of Ubuntu's `Packages` index) is
fetched by `curl` (archive.ubuntu.com, then Launchpad), checked against that
hash, extracted with `dpkg-deb -x`, and its two fonts kept in
`$RUNNER_TEMP/japanese-font` by `actions/cache` under
`japanese-font-ipafont-gothic-<version>-<12 hex of the deb's hash>`. The
key is only a locator: a restored directory is used only when both fonts
match their pinned SHA-256 (else the deb is fetched again), and a download or
hash that fails fails the step. The fonts go to
`~/.local/share/fonts/pwa-e2e-japanese` with `fc-cache`: no apt, no sudo.
Shell for the reason the other scripts are. `tests/e2e-setup/check.sh` plays
a miss, a hit, a damaged cache, a first URL that fails, a deb with another
hash and no working URL.


### Avenues searched before writing `japanese-font.sh` and its checks (pwa#242)

Non-bats code of ours needs the avenue it exhausted. Searched, 2026-10-26:

* **An apt package cache action** (awalsh128/cache-apt-pkgs-action, its README: "a composition of actions/cache and the apt utility"): on a miss it runs apt against the same throttled mirror, has no second URL and no SHA-256 of our own, is "in maintenance mode" for v1, and its README warns of packages whose install scripts or dpkg state do not restore. It would still be an action of a third party to pin, and the miss (the 18 minute case) is the case that matters. `actions/cache` of `/var/cache/apt/archives` needs root and apt on the miss for the same reason.
* **Playwright's own install of these fonts** (`playwright install --with-deps`, `nativeDeps.js`): it runs `apt-get install` for the whole Ubuntu 24.04 list (dozens of packages, not one 3.5 MB deb) through sudo and the same mirror, and has no cache or hash of ours; the browsers it downloads from its own CDN bundle no CJK font. `e2e-setup` runs it without `--with-deps` on purpose (pwa#82's rule that nothing installs system packages).
* **A bats test instead of `check.sh`**: the script runs in a runner step before bats is built (a composite action's steps are shell), so what it does cannot be bats; a bats test of it would spawn the same shell script with the same stand-ins and add a build of bats to a job that has none. `check.sh` is where the tool's `retry` and `npm-ci`, and `stall-tools.sh`, are already checked, run by the `check` job.
* **The font in the repository** (3.5 MB of binary in git): rejected, a font file of third-party licence in the tree and in every clone, against a pinned hash of Ubuntu's own file.

## The fresh-job hunt (pwa#235, piece 6 of pwa#132; keyword: hunt)

A rare hang shows in one job of a hundred, so it is hunted by running the e2e command in N fresh jobs
(each on a runner of its own, with its own setup) and asking which of them hung. quire had it as
`hunt.yml` and `scripts/hunt.py` (quire#575, #736); `.github/workflows/hunt.yml` is the reusable form, so an
app calls it by commit (`uses: bats-lang/pwa/.github/workflows/hunt.yml@<commit>`, as `android.yml` is called)
and keeps no copy. It is CI tooling, the review kind "process, documentation or CI": it runs the caller's own
command and changes nothing pwa generates or an app runs.

* **What hung is the tool's word, not GitHub's.** Whether a step that timed out is reported as `cancelled`,
  `failure` or `timed_out` is GitHub's to say, and a user's cancel looks the same, so no job's conclusion
  is read. Each fresh job runs its command through `tools/hunt` (`hunt run RESULT LIMIT PROGRAM...`), a bats
  binary that runs it under GNU timeout(1), used as it is (the process package has neither a clock nor a kill,
  so the limit is timeout's), and writes one line to a file: `passed`, `failed N`, `signaled N` (a signal ended
  the timeout itself), `hung` (timeout's status 124, the limit ended the command; a command that exits 124 on
  its own reads as hung) or `unknown` (the command could not be started or waited for). The file is uploaded as
  the artifact `hunt-result-I`; a job that is cut off before it writes one (the runner is lost, or
  `job-timeout-minutes` ends it) has no artifact and is "no result", a case of its own. `hunt summary` and
  `hunt counts` read `hunt-results/hunt-result-I/hunt-result.txt` for I from 1 to the number of jobs; a text
  that is none of the five lines is "unexpected result", with its first line made printable, never folded
  into another case. `hunt plan N` prints the matrix, so no shell counts.
* **The workflow's steps** each call one thing: the tool built once from the workflow's own commit
  (`job.workflow_sha`, pwa's pins, as `android.yml` builds the SDK pins tool) and handed to the jobs as an
  artifact; the e2e-setup action of the same commit (`e2e-setup: true`); `bash -c` of the caller's `prepare` and
  `command` (the caller's own text, passed in the environment so it is never put into the script); the tool.
  `bash -c` is the one third-party tool used as it is that runs a command line given as text; there is no avenue
  in bats for that, the process package spawns an argument list. The jobs' count is an input from 1 to 64, the
  most of one jobs listing, and `HUNT_JOB` (1 to the count) is set for `prepare` and `command`.
* **The outcome is the workflow's outputs** (`passed`, `failed`, `signaled`, `hung`, `unknown`, `missing`,
  `unexpected`: counts) and the job summary, one line for each job. The last job fails when a job did not pass,
  so a hunt that found something is red; `fail-on-finding: false` reports it in the outputs only.
* **Tests.** `tests/hunt/check.sh` drives the built tool: the summary and the counts of three fixtures of
  results (`tests/hunt/results`: every job passed, one hung, and one of each kind with a job whose artifact is
  not there and five texts that are no result) against the text they must give (`tests/hunt/expected`); the
  line `run` writes for a command that passes, exits 7, is not found, hangs, exits 124, kills its timeout,
  gets its arguments with spaces intact and cannot be started (no PATH), and a result file that cannot be
  written; the matrix; and each refused argument. Shell, since it drives a built binary against files
  (`tests/queue-passed/check.sh` is the precedent). The workflow itself is called from `check.yml` by its own
  file (a commit cannot name itself): `hunt-passing` (three jobs that pass) and `hunt-mixed` (one that passes,
  one that hangs under a 5 s limit, one that exits 7), and `hunt-outcomes` compares the outputs of both with
  one `test` each.
