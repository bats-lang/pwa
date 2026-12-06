---
paths:
  - src/lib.bats
  - .github/workflows/android.yml
  - tests/android/**
  - tests/android-smoke-dom/**
  - tools/android-sdk-pins/**
  - tests/android-sdk-pins/**
---

# The Android smoke test

* The Android smoke test runs on AOSP's emulator image, without Google
  Play services: on a fresh boot they restart their process at no set
  time, and Android kills every app holding a connection to one of
  their providers, as Android System WebView does to their FontsProvider
  (quire#220). The system image is cached between runs.
* The SDK packages the smoke test runs on (platform-tools, platforms;android-34,
  the emulator, the system image) are pinned by revision, each with the SHA-1
  of its archive in Google's repository XML (bats-lang/pwa#137).
  `tools/android-sdk-pins` (a bats binary: no shell of ours) installs them
  from `pins.txt`: a line is `<name> <url> <sha1> <unzip-into> <package-dir>`
  and `<name>.xml` is the `package.xml` sdkmanager writes for that revision.
  A package whose `package.xml` is those bytes is left alone; else the zip is
  downloaded with curl, its SHA-1 (sha1sum) must be the pin's (a mismatch is
  not installed and is tried again, `ANDROID_SDK_PINS_ATTEMPTS`, default 3,
  with a pause that doubles from `ANDROID_SDK_PINS_PAUSE_S`, default 15; then
  the run fails naming the package), the package directory is replaced, and
  `<name>.xml` copied in. sdkmanager has no revision syntax for these packages
  and the emulator action's `emulator-build` downloads with no checksum and no
  retry, so the archive is installed as Google's repository manager does:
  unpacked into the SDK, with the `package.xml` beside it, which makes
  sdkmanager see the revision as installed.
* The emulator action runs sdkmanager for the same packages after the tool: a
  no-op while the pins are the newest in the stable channel, and an upgrade
  when Google has published newer ones. So `android.yml` runs the tool a second
  time in the action's `pre-emulator-launch-script`, which puts the pins back
  before the emulator starts (the AVD is made before that, and refers to the
  image by its directory, `image.sysdir.1=system-images/android-34/default/x86_64/`
  in its `config.ini`, which the tool keeps and replaces the contents of; the
  emulator reads the kernel, ramdisk and system image from that directory at
  boot). The tool is built in the job `sdk-pins-tool`
  (the bats setup action, called by commit, at pwa's own `.github/bats-version`),
  a job of its own that the build and the smoke test wait for (`build-android` runs
  the build through it, pwa#276), and handed to them as an artifact. The system
  image's cache key ends with the SHA-256 of `pins.txt`, which the tool prints
  (`android-sdk-pins key`, run in the step "Name the system image's cache"; not
  `hashFiles`, a GitHub expression no test can run), so a pin that moves is a new
  key and an old key never serves a changed image (pwa#138).
* Moving a pin is a pull request that runs the same CI, never a floating
  install: take the new revision's `<checksum>`, `<url>` and `<display-name>` from
  `https://dl.google.com/android/repository/repository2-1.xml` (the system image:
  `.../sys-img/android/sys-img2-1.xml`; the sdkmanager default is the newest
  of the stable channel, `channel-0`, and for `platforms;android-34` the highest
  revision), edit its line in `pins.txt`, and replace `<name>.xml` with the
  `package.xml` sdkmanager writes for it (`sdkmanager --sdk_root=<empty dir>
  --install '<package>' --channel=0`, copy `<dir>/package.xml`). `android-sdk-pins repin`
  does that by program (below). When Google removes an archive the pin names, the
  smoke test's job fails in the step "Install the emulator's SDK packages at their
  pins" with `curl: (22) ... 404` and `the download failed`, then `no download that
  matches the pinned SHA-1 could be had: refused`; the fix is that pull request. A
  replaced archive at the same URL fails with `is not the pinned one: its SHA-1
  differs from the pin`.
* `android-sdk-pins repin <feed-directory>`, run in the directory of `pins.txt`, moves
  the pins to the newest stable revision in Google's two repository XML files, which
  the caller has put in `<feed-directory>` as `repository2-1.xml` and `sys-img2-1.xml`
  (the tool makes no network call). Beside them the caller writes `<archive file
  name>.age`, the whole days since the archive's `Last-Modified`, for the pinned
  archive of each package and for the one it may move to (the repository XML has no
  date). The XML is read as text, never parsed as a tree: a package is the
  `<remotePackage path="P">` blocks of its path (a block with another attribute,
  `obsolete="true"`, is not one); the stable channel is the `<channel id="X">stable`
  whose id the block's `<channelRef ref="X"/>` names (the ids are Google's to number;
  a revision on dev, beta or canary is not a newer pin); the latest revision is the
  greatest major, minor, micro (absent is 0) whatever the order of the blocks; its
  archive is the first `<archive>` with `host-os` linux or none, `host-bits` 64 or
  none and no `host-arch`; its `<checksum>` must be 40 lower case hex digits and its
  `<url>` letters, digits, dot, minus, underscore; the URL is the pinned URL's
  directory and that name. A moved package gets its `pins.txt` line (only the URL and
  the SHA-1 change; every other byte of the file is kept) and its `<name>.xml` with
  the `<revision>` written as sdkmanager writes it and the `<display-name>` of the
  feed, the rest of the file as it was (the package's own type details are not
  rewritten: for a platform, the block with the same `<extension-level>` when both
  have one). Each package prints a record, tab separated: `android-sdk`, name, old and
  new revision, age, `moved` or `current`: the format of repository-prototype's
  `tools/repin`, whose `kind` word is the first column. Exit 0 when every package was
  examined; 1 when one cannot be (a checksum that is not a SHA-1, no Linux archive, no
  stable channel, a missing `.age`, `<name>.xml` or feed), said on stderr; 2 when
  `pins.txt` is not usable. After a 1 the files already written are the caller's to
  discard. `tests/android-sdk-pins/repin.sh` runs it against fixtures of the feeds
  (`tests/android-sdk-pins/repin/`: pins already the newest, newer revisions only on
  another channel or obsolete, a platform of another extension level, a newer stable
  one in any block order, every pin newer with another stable channel id) and the
  unusable cases.
* `tests/android-sdk-pins/check.sh` (the `check` job) runs the tool against small
  packages and a stand-in for Google's server: the pinned download installed
  (its first response cut short), a package already as pinned left alone with
  nothing downloaded, a download with a bad SHA-1 refused on every try with the
  package that was there kept, a package at another revision replaced (the old
  files gone, the new in place, `package.xml` the pinned one), the lines
  installed in order and stopping at the first that fails, a 404, and a pins
  file that is not usable, and the digest `key` prints (the SHA-256 of
  `pins.txt`; another when a SHA-1, a URL or a line of the pins changes; none
  without `pins.txt`). The
  real packages are installed by the smoke test itself, in the `android` job.
* An image in the cache or an SDK of the runner that is not the pinned revision
  is replaced; one that is cannot be told apart by its files, only by its
  `package.xml`, which the tool compares byte for byte.

* The emulator step is run again when the action's SDK install fails before an emulator
  started (bats-lang/pwa#214). The emulator action installs SDK packages itself
  (`sdkmanager --install`, which fetches Google's repository manifests again), has no
  retry and no input to skip the install (`installAndroidSdk` in its source always runs),
  and a cut-short manifest (`sys-img2-3.xml`, "XML document structures must start and end
  within the same entity", then "Failed to find package") failed the job before an
  emulator started and removed a merge queue entry. So `android.yml` has the step as
  "(attempt 1 of 2)" with `continue-on-error`, the step "Whether the emulator step runs
  again" and "(attempt 2 of 2)" (the same env and with, by YAML alias), whose whole
  condition is `steps.decide.outputs.again == 'true'`. The decision is
  `android-sdk-pins decide MARKER` (bats): it gets the outcome of the first attempt
  (`ANDROID_SMOKE_OUTCOME`), the attempt and the attempts (`ANDROID_SMOKE_ATTEMPT`,
  `ANDROID_SMOKE_ATTEMPTS`) and the marker file, prints `again=true` or `again=false`
  (the step appends it to `GITHUB_OUTPUT`), and exits 1 for a failure that is not run
  again, which fails the job. The marker (`$RUNNER_TEMP/emulator-installed`) is made by
  the first line of the action's `pre-emulator-launch-script`, which runs after the
  install group: a failed attempt without it failed before an emulator started and is
  run again (the log says which attempt runs); with it, it is the test's verdict. The
  first attempt's log, with its sdkmanager warnings, stays as its own step.
* What `tools/android-sdk-pins/src/smoke_tests.bats` (`bats test`, run by `check.yml`'s
  "SDK pins tool" step; tools/pin-audit's tests of repository-prototype are the
  precedent for running a built binary against stand-ins) keeps the smoke test's
  three kinds of case, and also the build's (`build-again`, its cases and its own golden
  file `tests/build-wiring.txt`, in `.claude/rules/android-gradle-retry.md`). The smoke
  test's: the
  decision on every input; the flow played with a stand-in sdkmanager (a cut-short
  manifest on its first call, then the whole one) and a stand-in action, which fails
  when the wiring check refuses the real `android.yml`; and the wiring. The block of
  lines of `android.yml` from the name line of the first attempt through the line before
  the name line of the upload step is compared with `tools/android-sdk-pins/tests/wiring.txt`
  as one exact text. Each of the two bounding lines occurs exactly once, the first before
  the second. On the two lines that name the emulator action everything up to and
  including the at sign is compared byte for byte, and the two texts after the at sign
  must be equal; the form of a pin is the claim of `bats check-pins`, which the pin audit
  runs on pwa, and is not restated. Each line of the block is read, so deleting it,
  changing it, inserting a line after it and swapping it with a differing neighbour are
  each refused; the cut is refused when a bounding line is absent, repeated or out of
  order. The cases are generated from the lines of the real `android.yml` and played on
  every run: for each line of the block one edit of each kind, five cut cases, two mask
  cases and three controls that are accepted. A change to the block is made in
  `wiring.txt` in the same pull request. The build step's block is compared the same way
  with `tests/build-wiring.txt` (a change to it is made there in the same pull request).

# The pnpm download of the Android build (pwa#158)

* pnpm 12's corepack entry downloads its native binary from the registry on
  first use, with a fixed 30 s timeout for the metadata and no retry (get-pnpm's
  `registry.js`); 9 of 12 runs of quire's `android / build-android` failed on
  it. `fetch-pnpm.sh` (written beside `build-android.sh`, which sources it)
  runs pnpm once, again when the output says the network failed (the same
  family of words as the e2e-setup action's `e2e-setup retry`), 3 tries and a pause
  that doubles, and exits non-zero naming the URL pnpm named. Shell, since
  it is a generated script that runs in an app's checkout with no bats and
  no pwa (`e2e-setup retry` cannot be called from there); the avenue tried first
  was `e2e-setup retry`, which is a file of this repository and not of the app's.
* Pins: the wrapper's sha512 in the `corepack pnpm@12.9.1+sha512.<hex>`
  spec (corepack refuses another tarball), and the binary's sha256 for
  linux-x64, linux-arm64, darwin-x64 and darwin-arm64 (glibc); any other host
  says so and keeps the registry-signature check get-pnpm does. Both move
  with the version, from `npm pack pnpm@<v>` and `npm pack @pnpm/exe.<target>@<v>`
  (the binary is `package/pnpm`). `tests/android/pnpm.sh` takes the real
  tarballs from npm and fails if a pin is not theirs.
* The cache `~/.cache/node/corepack` is checked too: a binary that is not the
  pinned one is removed and the build fails.

# The page's DOM, kept when the smoke test's wait gives up (pwa#166)

* The dump (`ui.xml`, the accessibility tree) and the screenshot (the pixels) can
  disagree about a page: the WebView's tree may lack text that is on the screen.
  Neither shows the page's own state, so when `shown` gives up, `smoke-test.sh`
  also keeps the page's DOM, `dom.html`, beside them in the artifact
  `android-smoke-test`. A fix for a missing text starts from which of the three
  has it: the DOM, the tree or the pixels.
* `keep_dom` (in the smoke script) reads the app's pid,
  finds `webview_devtools_remote_<pid>` in `/proc/net/unix`, makes `adb forward
  tcp:0 localabstract:<it>` (a port the host picks, so it cannot meet a forward the
  failure evidence in `android.yml` makes on 9222), asks each page of
  `/json` for `document.documentElement.outerHTML` over the DevTools protocol
  (`Runtime.evaluate`) and writes them, each after a line `<!-- page: type url -->`.
  A message over 64 MiB is not read. It removes the forward.
* It says what it could not do in `dom.html` itself: `No DevTools socket (app pid
  N)`, or `DevTools did not answer` (60 s at most). A run that gives up twice keeps
  the last, as `ui.xml` does.
* Shell and python3, since the script runs on the emulator's host with adb and no
  bats, in an app's checkout (bats has no WebSocket client and the script no bats;
  `tests/android/activity.sh` is the precedent for a test of generated shell). It
  runs on the CI host only and reads the page: no JS of pwa's is added to the page
  or the activity, and nothing the app runs changes.
* `tests/android-smoke-dom/check.sh <smoke-test.sh>` (a step of `check`) runs the
  script against a stand-in `adb` and a stand-in DevTools endpoint (`server.py`: a
  page and a worker listed, a console event before the answer, the document in two
  frames of more than 65535 bytes with a ping between): a text never shown keeps
  `dom.html` with the `bats-root` element next to the other three files; a text
  shown keeps none and makes no forward; no socket and a silent page are said in
  the file, and the forward is removed after silence.

# "On the screen" is the page's answer, not the accessibility tree's (pwa#201)

* `shown` (in `smoke-test.sh`) used to poll `uiautomator dump` for the text. Each dump
  opens an accessibility connection for about a second, and Chromium's WebView
  builds its tree only while one is connected; on a slow emulator all 64 dumps of
  a run (run 40095843379, job 120880157426) came back without the text of a page
  that had loaded and drawn it (`dom.html` and `screenshot.png` of that run had
  it). The check was a race with the tree.
* It now asks the page, over the DevTools socket `keep_dom` already uses
  (`devtools_eval`), every 2 s: `document.visibilityState === "visible" &&
  document.body !== null && document.body.innerText.indexOf(<text>) >= 0` (the
  `SHOWN` expression). `innerText` is the text as laid out (not hidden by CSS) and
  `visible` says the page is the one in front, which is what "on the screen" meant;
  the screenshot, taken at the end as before, is the evidence that it was drawn.
  Found is the answer `true`. It reads only; nothing in the page or the app changes.
* Research (what comparable suites decide on): Appium's WebView automation switches
  to the WEBVIEW context, which is chromedriver over the same DevTools protocol,
  and reads the page (`getPageSource`, `execute`) rather than the native tree;
  Playwright's Android support (`device.webView()`) drives a WebView's pages over
  DevTools as well. Both ask the page, as here. Neither was run for this change.
* The wait is 60 polls or `SMOKE_WAIT_S` seconds (default 120, "two minutes"; the
  test sets it to seconds), whichever ends first: a silent page takes 15 s a poll.
  On giving up, `ui.xml` (one dump, for evidence), `dom.html`, `shown-answer.txt` (the
  last answer) and the screenshot are kept, and the failure line says how many polls
  were made, when the last was and what it answered.
* `tests/android-smoke-dom/check.sh` plays it (`server.py` answers the page's
  question from its document): a dump that never holds the text while the page has
  it passes, with no `uiautomator` call; a dump that holds a text the page lacks,
  and a page that has the text but is not visible, fail.
* **Overlap, not an in-place change (pwa#202).** The new text did not fit the published
  `n + 15000` of the old font scale form (head 10400 to about 10900 bytes),
  and a published bound is part of the type a dependent compiles against. So the fix was
  the new form `build_smoke_test_script_font_scale_devtools` (`n + 16000`) beside it, which
  `create_android_locked` writes and so which every app build's `smoke-test.sh` is, and the
  old form (it polled `uiautomator dump`) was kept for one published version and removed by
  bats-lang/pwa#203 (the form without the font scale step was removed by #189), with its
  `shown()` and failure-line pieces. The script is built from pieces (`_smoke_head_a`,
  `_smoke_shown_devtools`, `_smoke_head_b`, the font scale step, `_smoke_tail_a`,
  `_smoke_never_devtools`, `_smoke_tail_b`) each with its own bound.
  `tests/dynamic/smoke-compat` calls the old forms that remain and compares their text with
  `expected`, so an edit cannot drop them. `build_main_activity` is not changed (11500). No
  dependent calls either form directly (quire's `gen-pwa` calls `create_android_locked`).

# The system font scale on the emulator (pwa#154, quire#412)

* Chromium cannot stand in for the Android WebView's text size (quire's
  `font-scale.spec.js` plays `text-size-adjust` instead), so the real WebView is
  played here. With the text shown, `smoke-test.sh` sets `settings put system
  font_scale` to 1.0, 1.3 and 2.0 and back to 1.0, and at each reads the page
  through `devtools_eval` (the DevTools reader of `keep_dom`, now taking the
  expression): the height of the first line box of the smoke text (a `Range` over
  its text node, as the page lays it out) and the window's and the page's width.
  It fails unless, at 1.3 and 2.0, that line is the 1.0 line times the scale
  within 10%, the page is no wider than the window (`scrollWidth`) and the text
  lies inside the window. That is the claim "the shell sets no `textZoom`, so the
  system scale reaches the page": a shell that calls `setTextZoom(100)` keeps the
  line at its 1.0 height. The probe reads and measures only; the page, the
  activity and the app are not changed.
* The activity is recreated by a font scale (see the file hand-over steps), so each
  scale is probed again until the answer is right, 15 tries 2 s apart: a page that
  is still loading, or still at the old scale, is not a failure, the last answer is.
* `build_smoke_test_script_font_scale_devtools` is the form of this step `create_android_locked` once wrote;
  `tests/android-smoke-dom/check.sh` plays the step against the stand-in
  `adb` (it records the scale set) and `server.py`, whose probe answers a line
  20 px times the scale: passes; the line staying at 20 px (a shell with
  `textZoom`), a page wider than the window, text past the window's edge and a
  silent page each fail with their reason.

# The first launch's activity is created twice, and Capacitor's `triggerEvent` runs early (pwa#207)

* Evidence: quire run 40219569509, job 121251976507, artifact `android-smoke-test` 12609084687
  (pid 2278): `E Capacitor/Console: File: https://localhost/ - Line 1 - Msg: Uncaught TypeError:
  Cannot read properties of undefined (reading 'triggerEvent')` at 18:24:59.409, the line before
  `Handling local request: https://localhost/bridge.js`. The smoke test classifies, ignores and
  allows no console error: this one fails it (`tests/android-smoke-dom/check.sh`, case 7, plays
  the lines of that run).
* The call is Capacitor's: `MockCordovaWebViewImpl.handlePause/handleResume` evaluate
  `window.Capacitor.triggerEvent('pause'/'resume','document')`, and `window.Capacitor` is defined by
  `native-bridge.js` in the page. It runs early because the activity was created, resumed (58.618),
  paused (58.628), stopped (58.647), destroyed (58.655) and created again (`BatsFiles: recreated`
  58.686) during the load.
* What the log shows of why: the script's only intent is one `monkey ... LAUNCHER` (START at
  57.800; no share intent, kill or stop), the generated project sets no `configChanges` or
  `launchMode`, no `Config changes` line is logged before 18:25:22. At 58.087 the app's process
  fails to open SystemUI's fabricated theme overlays (`/data/resource-cache/com.android.systemui-
  neutral-3qzX.frro`, `-accent-`, `-dynamic-`: `Zip: EOCD not found ... is not zip`, `Invalid
  file`, i.e. being written), and Android's user-completed boot work runs at 58.99 to 59.03
  (`ssm.onCompletedEventUser-0_{|Unlocked|}_...`). The script already waits for
  `sys.boot_completed` and the broadcast queue. The relaunch is system_server's and the log gives
  no reason for it.
* `check.yml` has a `workflow_dispatch` input `emulator-options`, handed to `android.yml`'s
  `emulator-extra-options` and added to the emulator's options (`-cores 1`).
* The wait (pwa#207, and not the whole cause: quire run 47175876643 passed it and was relaunched 0.7 s after system_server's user-completed event, which comes 5 s after the unlock, so `build_smoke_test_script_scaled_probes_completed` also waits for that event's log line, `check.sh` case 12, pwa#357): `sys.boot_completed` is set by system_server before user 0 is
  unlocked, and the unlock (`ssm.onCompletedEventUser-0_{|Unlocked|}_...`, the theme overlays
  SystemUI writes, the user-completed boot work) runs after it, so the first launch of 57.8 was
  inside it. The smoke form of pwa#207 (`build_smoke_test_script_font_scale_devtools`) waits, after
  `sys.boot_completed` and before the broadcast queue drains, until `adb shell am
  get-started-user-state 0` prints `RUNNING_UNLOCKED` (`ActivityManagerShellCommand`
  `get-started-user-state`, the state `UserController` reaches when the user is unlocked); the old
  forms keep the text they had (`tests/dynamic/smoke-compat`). `check.sh` case 8 plays a user
  locked for three answers (the install comes after the fourth) and one that stays locked (no
  install, no launch). Comparable tools: reactivecircus/android-emulator-runner polls only
  `sys.boot_completed` (every 2 s) and then sends `input keyevent 82`; Skia's and Flutter's
  scripts poll `sys.boot_completed`; Jenkins' emulator plugin moved from `dev.bootcomplete` to
  `init.svc.bootanim`, which `-no-boot-anim` makes ready too early, and on API 36 the property is
  absent; none waits for the user's unlock, which is why this wait is the user state. Gradle
  managed devices' wait could not be found in documentation.

# The app's probes: a long press and taps (pwa#205, quire#753)

* Chromium cannot draw Android's floating selection menu, so quire#753's question (does a
  system menu drawn over a toolbar button hide it) is asked of the real WebView. The newest
  smoke form, `build_smoke_test_script_probes` (the form `create_android_locked` writes), adds a step
  after the font scale. It reads files next to `smoke-test.sh`, each a JavaScript expression run
  through `devtools_eval`; an app with none of them gets the script it had, and the step makes no
  call. The step only reads the page and sends input through adb: nothing pwa generates for the
  app and nothing the app runs changes (`build_main_activity` is untouched).
* `smoke-select-point.js` answers `<x> <y>` in device pixels; the script runs `adb shell input
  swipe x y x y` for the long press. An answer that is not two such numbers (nothing, the words
  `DevTools did not answer`) fails the run with a line starting `Long press:`.
* `smoke-tap-points.js` answers a line `<name> <x> <y>` for each button; the script runs `adb
  shell input tap x y` for each, in order, after the long press, and then runs
  `smoke-tap-result.js`, which answers `true` when the page saw a click on every named button,
  else the names it missed. Anything but `true` fails the run with a line starting `Taps:` that
  names the missed buttons. A line that is not a name and a point, no line at all, and one of the
  two files without the other fail it too (an app's mistake is not skipped).
* Overlap (pwa#202's rule): `build_smoke_test_script_font_scale_devtools` keeps its type and text
  beside the new form, and `tests/dynamic/smoke-compat` calls it (removal: pwa#218).
* `tests/android-smoke-dom/check.sh` case 9 plays it: `server.py` answers a probe whose first
  line is `// stand-in answer` with the lines after it. Each class has a case that fails when the
  class occurs (a tap dropped, a result ignored, a short press, a probe that answers nothing
  passing), shown by editing the generated script.

# The probes run with the book open, at each font scale (pwa#267)

* Evidence: `build_smoke_test_script_probes` ran its probes while the library was showing (no book
  open) and once, at font scale 1.0; `devtools_eval` has no `awaitPromise` and no retry, so a probe
  could not wait for a book to render, and only adb can change the system font scale.
* `build_smoke_test_script_scaled_probes` (the form `create_android_locked` writes) replaces the
  probes step by `_smoke_probes_scaled`. With the text shown and at least one probe file next to the
  script: `smoke-open.js` (optional app setup probe) runs once, an answer of `DevTools did not
  answer` fails with a line starting `Setup:`; then for each scale of 1.0 and 2.0 the script sets
  `settings put system font_scale`, polls `smoke-ready.js` (optional; 60 polls or `SMOKE_WAIT_S`
  seconds like `shown()`) until it answers `true`, else fails with a line starting `Ready:` that names
  the scale, polls made and the last answer, and only then makes the long press, the taps and the
  result of pwa#205, whose `Long press:` and `Taps:` lines now read `font scale <scale>:` after the
  colon. The scale is put back to 1.0 at the end. A failure at one scale does not skip the other.
  The app keeps the book open across the activity's recreation by a font scale (that is the app's, the
  readiness probe is what waits for it).
* Overlap: `build_smoke_test_script_probes` keeps its type and text, deprecated by a comment, and
  `tests/dynamic/smoke-compat` prints it (a third section of `expected`); removed by pwa#270.
* `tests/android-smoke-dom/check.sh` case 10 plays it with `server.py`'s probes that answer by scale
  (`// stand-in answer by scale`, sections `@1.0` and `@2.0`, calls logged): the setup probe called
  once, a readiness that never answers true failing naming the step and scale 1.0, readiness lost
  at 2.0 only, a long press and taps at both scales at each scale's points, and a miss at 2.0 named
  with its scale and not at 1.0. Case 9 now expects its probes at both scales.

* The page-state script of the smoke test (the Python of `devtools_eval()`, keyword: page-state) names
  each DevTools outcome as text (pwa#335, from quire#1141 where it died with `KeyError: 'value'` and the
  evidence lost the page's state): a protocol `error`, an exception with its `text` and `description`, a
  result with no `value` with its type and description, a reply with no result object, and a value. The
  form `build_smoke_test_script_scaled_probes_named` writes it (`create_android_locked` calls `..._completed`, the same text with the wait of pwa#357); the
  form before (`build_smoke_test_script_scaled_probes_printed`, which reads
  `answer['result']['result']['value']`) is kept byte for byte beside it for one published version,
  called by `tests/dynamic/smoke-compat`, and removed by the ticket filed with pwa#335.
  `tests/android-smoke-dom/check.sh` (case 11) feeds the stand-in's modes `error`, `exception`,
  `novalue`, `objectvalue` and `noresultobject`. A reply that is not a JSON object is not named.
