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
and then the others (on half the cores divided by the slots), each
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
frozen page, the profile, the timeout and each part failing. Native stacks and the
prerequisites check are pwa#231, the flight recorder pwa#232; the reporter is below.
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

## The evidence check and the preflight (pwa#132, pwa#233, keyword: evidence check)

Every run also has a reporter (`_reporter_source`, `src/test_run.bats`), passed to the keeper in
`PWA_TEST_REPORTER_SOURCE`; the keeper writes it to `reporter.cjs` beside `watch.cjs` and puts its path
where gen-pwa's argument says `@evidence-reporter@`: `--reporter=list,<file>`, or `list,json,<file>` with
`--timings`. It replaces the config's reporters (as `--timings`' `json` already does), and an app's own
`--reporter` after `--` replaces it in turn: the run is then not checked. The keeper also sets
`PWA_TEST_EVIDENCE_RUN`, an id of its own run, which the preload writes into each capture
(`run`, `testId`, `retry`), so the reporter reads a file by content and never by a name or a file time, and a
file of an earlier run (the directory is not cleared) is no evidence of this one. A keeper that cannot write
its two files says `PREFLIGHT FAILED: evidence files` and exits 70, never runs Playwright without them.

* **Preflight (onBegin, before the first test).** Playwright does not wait for an async `onBegin`
  (measured on 1.58.2: a reporter that waited 3 s before exiting let the test run first), so it is
  synchronous: the evidence directory is written and read back, then, for each distinct `launchOptions` of
  a Chromium project (a project whose `browserName` or `defaultBrowserType` is another browser is not
  watched, so not launched), `spawnSync` runs `reporter.cjs` itself as a child (`require.main === module`),
  which inherits `NODE_OPTIONS` and so loads the preload as the workers do, launches the project's own
  `playwright-core` Chromium, opens a page and waits for `__pwaEvidence.armed(page)` (the preload's
  promise of the page's DevTools session; the property is on `BrowserType.prototype`, where the preload
  marks that it has wrapped `launch`). A part that fails ends the run, `exit 1`, with
  `PREFLIGHT FAILED: <part>: <why>` (`evidence directory`, `browser`); the first test never starts.
* **The check (onEnd).** A test that timed out (`timedOut`: the page that froze, or a test that waits
  forever) needs a file of this run for its test id and retry; the preload writes one when a page does
  not answer or the test is within a third of its timeout. A timed-out test with no file, even one that
  opened no page, is `EVIDENCE MISSING: <test> (timed out, retry n) left no file in <dir>`, and the
  reporter returns `{ status: 'failed' }`, so a timeout that a retry passed still fails the run. A test that
  failed another way (an assertion: its page answered) needs none. No tag (`@serial`) and no app path is
  in the code.

Tests: `tests/test-command/reporter.test.mjs` (`node --test`, run by `check.sh` on the `reporter.cjs` and
`watch.cjs` the stand-in run wrote) plays a stand-in `playwright-core` through the preflight (passing, and
failing for each part, injected: a DevTools session refused, a launch refused, no preload, an unwritable
directory) and through the check (a frozen page with its file, with none, a file of another run, test or
retry); `check.sh` checks the reporter's argument, its removal after the run and the run's id.
Non-bats code: as for the preload above (a Playwright reporter is a module its node process loads, and
the preflight needs the project's `playwright-core`); the avenue exhausted is the one named there.
