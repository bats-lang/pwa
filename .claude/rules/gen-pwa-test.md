---
paths:
  - src/test_run.bats
  - tests/test-command/**
---

# gen-pwa test (pwa#82)

`test_wanted` and `test_run` (`src/test_run.bats`) are the app
generator's `test` subcommand: an app's gen-pwa calls them when its
first argument is `test`, as the example's `build-pwa` does. They run the
app's Playwright suite against its built `dist/pwa`; they are tooling
for the app's tests, not part of anything pwa generates or the app runs,
so a change to them is a process change (see "Adversarial review before merge" in CLAUDE.md). A run
takes a slot of the machine's lock (flock, file's `fd_lock`, on one of
`PWA_TEST_SLOTS` files in `PWA_TEST_LOCK_DIR`); a run that cannot take one
(directory, file or lock unavailable) is refused, said, exit 1, and runs
nothing (bats-lang/pwa#155, the `_lock_refused` predicate), as `flock(1)`
does (it exits 66 on an open failure and 1 on a busy lock under `-n`); the
research is on that issue. It checks that the browsers'
location holds the headless Chromium the project's Playwright expects
(never downloading), runs the tests tagged `@serial` alone on one worker
and then the others (on the cores divided by the slots, keyword: workers measured), each
through a keeper (`node -e`: Bats has no sockets; the browser check
reads Playwright's `browsers.json` with `node -e` too, and these two are
its only JavaScript) that serves `dist/pwa` at a port the kernel picks
(`PWA_TEST_BASE_URL`) and stops Playwright's process group when gen-pwa
ends, however it ends. It also refuses a Playwright older than 1.58 (pwa#92: `version_read_of`,
`version_support`, a total read of the version into a `version_read` and a
`support`, not a comparison of strings; the floor is a constant, the app
raises it by its own `package.json`, and e2e-setup's `playwright-minimum`
is the same check in CI). `bats test` tests the read
(`$UNITTEST` block of `src/test_run.bats`); `tests/test-command/check.sh`
checks the command with a stand-in Playwright (`PWA_TEST_PLAYWRIGHT`) and
stand-in versions. The design and what was
searched are on bats-lang/pwa#82.

## The page watch (pwa#132, pwa#230)

Every run also supplies a preload to Playwright's processes, so a hung page
leaves evidence with no import in a spec and no change of the app's config.
`_watch_source` (`src/test_run.bats`) is its text, passed to the keeper in
`PWA_TEST_WATCH_SOURCE`; the keeper writes it to a temporary `watch.cjs`, adds
`--require="<file>"` to the child's `NODE_OPTIONS` (the caller's kept before it)
and removes the file when it exits. The preload wraps `launch` of the project's
own `playwright-core` (resolved from the working directory; on any surprise the
launch is left as it was), so each browser a test gets is watched: pages are
armed from its creation (the browser's `newContext` is wrapped to listen for the context's `page` event, and a scan every 0.5 s is the fallback) with a DevTools session (debugger on, breakpoints off), asked to evaluate
`1` every 2 s, and captured when one does not answer in 5 s or when the running
test (`test.info()`) is within 15 s (a third of a shorter timeout) of its
timeout. A capture is the pause frames, else a 2 s CPU profile, the page's last
100 console messages, errors and failed requests with the requests in flight,
and the runner's load and pressure, in `<--evidence dir>/<project>-<test>-<n>.json`
(default `pwa-evidence`, `PWA_TEST_EVIDENCE_DIR`; Playwright clears `outputDir`,
which is why it is not under it), with one line on stderr naming the file. A
part that cannot be taken is `not available: <why>`; nothing fails a test.

Why a preload: the measured alternatives are on pwa#132 (comment 6424242835): a
reporter or `globalSetup` runs in the runner process and has no page; an auto
fixture needs the spec to import `test` from the file; an npm package is code
of the app's own. The text has no double quote and no backslash because it is
written as Bats strings; it is JavaScript because it runs in the workers with
the page's DevTools session (the keeper and the browser check are the others).
`tests/test-command/watch.test.mjs` (`node --test`, run by `check.sh` on the
preload the stand-in run wrote) plays a stand-in `playwright-core` through the
frozen page, the profile, the timeout and each part failing. The flight recorder and the reporter are
pwa#232 and #233; the native stacks and the prerequisites check are the next section.
Do not make a directory under `/proc` in a test: node's recursive `mkdir` never
returns there.

Non-bats code here, and the avenue exhausted (pwa#230, keyword: non-bats): the
preload and `watch.test.mjs` are JavaScript because the behaviour is that of a
node process (a `--require` hook, the wrapped `launch` of `playwright-core`, the
page's DevTools events); searched: the `$UNITTEST` block of `src/test_run.bats`
and `bats test` (pure Bats functions, no JavaScript engine and no way to load
`playwright-core`), `bats_modules/process` and `file` (they can spawn and read a
process, but not play a page's session), `tests/dynamic` (shell too); node and
`node:test` are what Playwright itself needs, so no new dependency. The
`check.sh` lines extend the harness that already checks every option of
`gen-pwa test` through the built binary and a stand-in Playwright (a `#!/bin/sh`
program, because the stand-in must be an executable and `check.sh` writes it
next to its assertions); a Bats test could spawn the binary through `process`,
but it would need that same stand-in executable, so it moves the shell and does
not remove it.

## Native stacks of a frozen renderer (pwa#231, keyword: native-stacks)

A capture of a page that did not answer an evaluate (or of a test near its timeout whose page
then does not answer one) adds `native` to the evidence file, written again over the first
write (a temporary file renamed, so a reader never sees half of one) once it is taken. The
renderers' CPU time over 1 s comes from the browser's `SystemInfo.getProcessInfo`; when every
renderer used under 0.1 s the page is taken as frozen (a renderer that used more is busy, and
nothing is attached: gdb stops what it attaches to). For each of up to 6 idle renderers: the
binary and its mappings, the cgroup's files (`memory.events`, `memory.current`, `memory.max`,
`cpu.stat`, `cgroup.freeze`), every thread's state, wait channel, system call and kernel stack
(root reads the stack: `sudo -n tail`), gdb's `thread apply all bt 40` (each frame with its
module and offset), else `eu-stack`, else `pstack`, and a core file. The browser, GPU and
other processes get only eu-stack or pstack, which do not stop them. The kernel log's OOM,
hung-task and segfault lines come from `dmesg`. The core is written by the same gdb after the
stacks (one stop), bounded by `prlimit --fsize` (256 MB), with the empty reservations left out
by `madvise(MADV_DONTDUMP)` calls (a Chromium renderer reserves over a terabyte; quire's
measurement on pwa#231): a process in a group stop (SIGSTOP) cannot run a call, so its core
is not written and the file is removed (`not available: ...` says so); a core is kept only
when it is an ELF file of at most the bound. A part the machine lacks reads `not available:
<why>`, nothing fails a test.

Every command has a hard limit: `run` ends the command and its process group with SIGKILL at
its limit, and a command that needs root also runs under `timeout -s KILL` (a SIGKILL of sudo
does not reach root's process), so none waits for ever. gdb is bounded at 32 s, the fallback
tools at 10 s, the helpers at 5 s. A gdb killed in the middle of a call can leave a process
stopped, so a gdb that did not end well is followed by SIGCONT.

`gen-pwa test` prints the prerequisites before it runs (`PREREQUISITES`, one `sh` script like
the browser check; each line starts `gen-pwa test: native stacks of a frozen renderer: not
available:` and names the package): one of gdb, eu-stack or pstack; `timeout`; passwordless sudo
unless root; `ptrace_scope` at 1 or more unless root or sudo; `dmesg` installed and readable
(directly or by sudo). It never stops the run. `tests/test-command/check.sh` runs `gen-pwa
test` with a PATH of stand-ins for each case (all present, each stack tool alone, none, no
timeout, no sudo, ptrace_scope 1 with and without sudo, no dmesg, a restricted dmesg, root).
`watch.test.mjs` (`node --test`) tests the parsers (`parseMaps`, `parseGdb`, `parseCgroup`,
`cgroupEvidence`, `parseKernelLog`, `cpuOver`, `frozenOf`) on text, the hard limit with a
command that never returns, and `stacksOf` and the whole capture on real processes: a SIGSTOPped
one named as the renderer by a stand-in browser, and one blocked in a futex (a core that is an
ELF file). Research: quire's `e2e/stall-capture.js` (the same measurements, quire#575, #591);
gdb's `generate-core-file` writes every readable page, 77 GB (sparse) for a stopped headless
shell, which is why the bound and the check of the file exist.
