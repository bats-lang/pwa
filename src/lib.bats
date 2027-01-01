(* pwa -- PWA and Android app shell generator for bats WASM apps *)
(* Native build tool: writes index.html, bridge.js, service-worker.js, manifest.json to disk *)
(* All JS generation is delegated to the bridge package: the page holds
   bridge.js and nothing else, and the service worker is bridge's. *)
(* For Android: writes a Capacitor project around the PWA (create_android_locked) *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B
#use file as F
#use path as P
#use result as R
#use str as S
#use wasm.bats-packages.dev/bridge as BR

staload TR = "./test_run.sats"
staload SP = "./static_pages.sats"
staload PV = "./public_values.sats"
staload EW = "./e2e_waits.sats"
staload GW = "./gradle_wrapper.sats"

(* ============================================================
   Builder-based API (generate file contents into builders)
   ============================================================ *)

(* index.html: the app's name while it loads, and bridge.js, which loads
   the app; no script of its own *)
#pub fn build_html {na:nat | na < 256}{n:nat | n + 2000 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 2000] $B.builder(m), app_name: string na): void

#pub fn build_manifest {na:nat | na < 256}{n:nat | n + 900 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 900] $B.builder(m), app_name: string na): void

(* The manifest of an app that opens files of type mime (extension ext,
   with its dot): as build_manifest, and the system opens those files
   with the installed app (file_handlers: bridge reads launchQueue and
   hands them to the app's listen_external_files) and
   shares them with it (share_target: a POST bridge's service worker
   keeps, and bridge hands to the app's listen_external_files) *)
#pub fn build_manifest_opening {na:nat | na < 256}{nm,ne:nat | nm < 256; ne < 256}{n:nat | n + 2600 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 2600] $B.builder(m), app_name: string na, mime: string nm, ext: string ne): void

(* capacitor.config.json: the app's name and id, and web_dir, the PWA's
   directory relative to the Capacitor project's *)
#pub fn build_capacitor_config {na:nat | na < 256}{ni:nat | ni < 256}{nd:nat | nd < 256}{n:nat | n + 1200 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 1200] $B.builder(m), app_name: string na, app_id: string ni, web_dir: string nd): void

(* package.json of the Capacitor project: Capacitor 8's core, Android
   platform and CLI, and the plugins bridge's atoms use, from bridge's
   table of them (bridge#119), so the app has every plugin an atom may
   call and pwa names none itself *)
(* deprecated (plugin-overlap): the Android project gets build_capacitor_package_package_info, with bridge's package-info plugin (pwa#413); this keeps its type and its eight plugins, removed by bats-lang/pwa#415 *)
#pub fn build_capacitor_package {n:nat | n + 900 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 900] $B.builder(m)): void

(* build_capacitor_package with bridge's package-info plugin too, a larger bound: what the Android project gets (keyword: plugin-overlap, pwa#413) *)
#pub fn build_capacitor_package_package_info {n:nat | n + 940 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 940] $B.builder(m)): void

(* Gradle appended to android/app/build.gradle: the release build is
   signed with android/app/release.jks when it is there, with the
   passwords and alias from the environment (ANDROID_KEYSTORE_PASSWORD,
   ANDROID_KEY_ALIAS, ANDROID_KEY_PASSWORD), never from a file; the
   version code is ANDROID_VERSION_CODE (1 when unset); the Kotlin
   standard library is pinned to one version, which Capacitor's
   dependencies otherwise pull in twice: the one bridge's plugins need
   (produce_kotlin_version, the newest any is compiled with; an older
   one crashed the app at a plugin's first call, quire#223) *)
#pub fn build_android_gradle {n:nat | n + 2000 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 2000] $B.builder(m)): void

(* build-android.sh: builds the Capacitor project it sits in into a
   release AAB and APK (pnpm install from a lock, cap add android, the app's own
   MainActivity, its intent filters and launcher icon, the Gradle above,
   cap sync, gradlew bundleRelease assembleRelease; pnpm comes from
   fetch-pnpm.sh, below); signed when
   ANDROID_KEYSTORE names a keystore file. The launcher icon is the
   PWA's icon-512.png in web_dir (relative to the project), when there
   is one. The install (bats-lang/pwa#131) runs pnpm install --frozen-lockfile on the
   pnpm-lock.yaml the app commits beside the script (it fails when the lock
   does not match package.json and never rewrites it) and stops with a
   message when there is none, so what pnpm resolves for the plugins' own
   dependencies cannot move under a commit (android-lock). *)
#pub fn build_android_script_locked {nw:nat | nw < 256}{n:nat | n + 5000 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 5000] $B.builder(m), web_dir: string nw): void

(* build_android_script_locked, which also sets the minimum SDK level of the
   project to min_sdk (an Android API level, bats-lang/pwa#308, keyword:
   android-lock): right after cap add android the script rewrites the line
   minSdkVersion = N of android/variables.gradle, where Capacitor keeps it, and
   stops with a message when the line is not there. build_android_script_locked
   writes no such step: the level is Capacitor's own. *)
#pub fn build_android_script_locked_min_sdk {nw:nat | nw < 256}{k:pos | k < 1000}{n:nat | n + 6500 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 6500] $B.builder(m), web_dir: string nw, min_sdk: int k): void

(* fetch-pnpm.sh: sourced by build-android.sh, which then runs "$pnpm"
   (bats-lang/pwa#158). pnpm 12's corepack entry downloads its native
   binary from the registry on first use, with a 30 s timeout and no
   retry, so one slow answer failed the Android build. The script runs
   pnpm once, again when the network failed (3 tries, the pause doubling;
   PNPM_ATTEMPTS and PNPM_PAUSE_S for the tests), and exits non-zero
   naming the URL when every try failed. The wrapper is pinned by its
   sha512 (corepack refuses another tarball) and the binary by its
   sha256, for the hosts pnpm releases one for (tests/android/pnpm.sh). *)
#pub fn build_pnpm_script {n:nat | n + 4000 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 4000] $B.builder(m)): void

(* MainActivity.java for app app_id: the Capacitor activity, which hands
   each file the app is opened with (VIEW) or shared (SEND,
   SEND_MULTIPLE) to the page. The file is copied to the app's cache,
   and the page is given its local URL and name through
   bridge's batsNative.deliverFile (the bridge's external files), once the page has
   it. Each intent is handed over once: Capacitor's BridgeActivity.onCreate
   hands the launch intent to onNewIntent (its load()), which is its one
   hand-over, and an intent handed over before (the activity recreated,
   or started again from the recent apps) is not handed over again
   (bats-lang/quire#247), to the page or to Capacitor's plugins: an
   address the app was opened at (the App plugin's appUrlOpen) reaches
   the page once too. At each window insets dispatch to the web view,
   whether the status bar and the navigation bar are shown (the window's
   own insets, ViewCompat.getRootWindowInsets, isVisible of each: from
   API 30 Android's visibility; below it androidx's reading of the
   window's insets) goes to bridge's batsNative.systemBars, the latest
   once the page has it; the web view takes the insets as it would
   without the listener (bats-lang/quire#314). *)
#pub fn build_main_activity {ni:nat | ni < 256}{n:nat | n + 11500 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 11500] $B.builder(m), app_id: string ni): void

(* The intent filters build-android.sh adds to MainActivity: it opens
   (VIEW) and is shared (SEND, SEND_MULTIPLE) files of type mime *)
#pub fn build_intent_filters {nm:nat | nm < 256}{n:nat | n + 1500 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 1500] $B.builder(m), mime: string nm): void

(* ============================================================
   High-level API -- write complete PWA/APK to a directory
   ============================================================ *)

(* Create a complete PWA in out_dir.
   Writes index.html, bridge.js, service-worker.js, manifest.json.
   Copies wasm from wasm_path as wasm_name.
   assets[0, asset_len): null-separated source paths to copy into out_dir. *)
#pub fn create_pwa {na:nat | na < 256}{ni:nat | ni < 256}{nw:nat | nw < 256}{nn:nat | nn < 200}{nd:nat | nd < 256}{la:agz}{nas:pos | nas + 257 <= $B.BUILDER_CAP}{k:nat | k <= nas}
  (app_name: string na, app_id: string ni,
   wasm_path: string nw, wasm_name: string nn,
   out_dir: string nd,
   assets: !$A.arr(byte, la, nas), asset_len: int k, asset_max: int nas): void

(* As create_pwa, for an app that opens files of type mime (extension
   ext, with its dot): the installed app is offered them by the system
   (build_manifest_opening), and bridge's service worker keeps those
   shared with it, for bridge to hand them to the app *)
#pub fn create_pwa_opening {na:nat | na < 256}{ni:nat | ni < 256}{nw:nat | nw < 256}{nn:nat | nn < 200}{nd:nat | nd < 256}{la:agz}{nas:pos | nas + 257 <= $B.BUILDER_CAP}{k:nat | k <= nas}{nm,ne:nat | nm < 256; ne < 256}
  (app_name: string na, app_id: string ni,
   wasm_path: string nw, wasm_name: string nn,
   out_dir: string nd,
   assets: !$A.arr(byte, la, nas), asset_len: int k, asset_max: int nas,
   mime: string nm, ext: string ne): void

(* As create_pwa and create_pwa_opening, for an app that renders outside
   content (keyword: book bridge, bats-lang/quire#1063): bridge.js is
   bridge's produce_bridge_app_book, which holds the platform atom, the
   image error atom and the book operations (opcodes 13 to 18). The forms
   before them are kept beside them and write the bridge without the book
   operations *)
#pub fn create_pwa_book {na:nat | na < 256}{ni:nat | ni < 256}{nw:nat | nw < 256}{nn:nat | nn < 200}{nd:nat | nd < 256}{la:agz}{nas:pos | nas + 257 <= $B.BUILDER_CAP}{k:nat | k <= nas}
  (app_name: string na, app_id: string ni,
   wasm_path: string nw, wasm_name: string nn,
   out_dir: string nd,
   assets: !$A.arr(byte, la, nas), asset_len: int k, asset_max: int nas): void

#pub fn create_pwa_opening_book {na:nat | na < 256}{ni:nat | ni < 256}{nw:nat | nw < 256}{nn:nat | nn < 200}{nd:nat | nd < 256}{la:agz}{nas:pos | nas + 257 <= $B.BUILDER_CAP}{k:nat | k <= nas}{nm,ne:nat | nm < 256; ne < 256}
  (app_name: string na, app_id: string ni,
   wasm_path: string nw, wasm_name: string nn,
   out_dir: string nd,
   assets: !$A.arr(byte, la, nas), asset_len: int k, asset_max: int nas,
   mime: string nm, ext: string ne): void

(* smoke-test.sh, for app app_id: on a running emulator or device
   (adb), installs the APK given as its first argument (signing it with
   a throwaway key when it is unsigned), launches it, and waits up to
   two minutes for the text given as its second argument to be on the
   screen; writes screenshot.png, ui.xml and logcat.txt to the directory
   given as its third, and dom.html (the page's DOM, through the WebView's
   remote debugging socket, python3 on the host) when the text never shows
   (bats-lang/pwa#166). With a fourth, fifth and sixth (a file, its type
   and a text, on an emulator where adb can be root), it then starts the
   app anew with the file (VIEW) and waits for that text too, turns and
   recreates the activity, and opens and shares the file with it while it
   is open (VIEW, SEND): the activity must hand the file to the page once
   for each intent, and for none as it is turned or recreated
   (bats-lang/quire#247). Fails when a text never shows, a file is not
   handed over once, the app crashes, or the page logs an error to the
   console. *)
(* a long press and taps at the points the app's probe files name (android-smoke, pwa#205) *)
(* deprecated (android-smoke): create_android_locked writes build_smoke_test_script_scaled_probes_printed, which opens the app and plays the probes at each font scale (pwa#267); this keeps its type and its text, removed by bats-lang/pwa#270 *)
#pub fn build_smoke_test_script_probes {ni:nat | ni < 256}{n:nat | n + 18560 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 18560] $B.builder(m), app_id: string ni): void

(* the app's setup probe once, then at font scales 1.0 and 2.0 its readiness probe, a long press, taps and their result (android-smoke, pwa#267) *)
(* deprecated (android-smoke): create_android_locked writes build_smoke_test_script_scaled_probes_printed, which prints the long press, each tap and the page's answer (pwa#313); this keeps its type and its text, removed by the ticket that removes the old forms *)
#pub fn build_smoke_test_script_scaled_probes {ni:nat | ni < 256}{n:nat | n + 20600 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 20600] $B.builder(m), app_id: string ni): void

(* deprecated (android-smoke): create_android_locked writes build_smoke_test_script_scaled_probes_named, whose page-state script names every DevTools outcome (pwa#335); this keeps its type and its text, removed by the ticket filed with pwa#335 *)
(* a form: build_smoke_test_script_scaled_probes with the Probe lines that print the long press, each tap and the page's answer (android-smoke, pwa#313) *)
#pub fn build_smoke_test_script_scaled_probes_printed {ni:nat | ni < 256}{n:nat | n + 20600 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 20600] $B.builder(m), app_id: string ni): void

(* deprecated (android-smoke): create_android_locked writes build_smoke_test_script_scaled_probes_completed, which waits for the user-completed event before the first launch (pwa#357); this keeps its type and its text, removed by pwa#358 *)
(* a form: build_smoke_test_script_scaled_probes_printed with the page-state script of the evidence naming each DevTools outcome (android-smoke, pwa#335): a protocol error, an exception with its text and description, a result with no value with its type and description, and a value; the old form raised KeyError on a reply with no value. Its text is longer, so its bound is 21800. *)
#pub fn build_smoke_test_script_scaled_probes_named {ni:nat | ni < 256}{n:nat | n + 21800 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 21800] $B.builder(m), app_id: string ni): void

(* deprecated (android-smoke): create_android_locked writes build_smoke_test_script_scaled_probes_stalled, which prints the state of a page that never was ready (pwa#425); this keeps its type and its text, removed by pwa#427 *)
(* a form: build_smoke_test_script_scaled_probes_named with a wait, after the user's unlock, for system_server's user-completed event, which relaunches an app that is launched before it (android-smoke, pwa#357). Its text is longer, so its bound is 22485. *)
#pub fn build_smoke_test_script_scaled_probes_completed {ni:nat | ni < 256}{n:nat | n + 22485 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 22485] $B.builder(m), app_id: string ni): void

(* the newest form: build_smoke_test_script_scaled_probes_completed that prints, when smoke-ready.js gives up and before the next font scale recreates the activity, the DevTools target list, the state of the page and of its service worker, the WebView's processes and the activity's lifecycle (android-smoke, pwa#425). Its text is longer, so its bound is 27600. *)
#pub fn build_smoke_test_script_scaled_probes_stalled {ni:nat | ni < 256}{n:nat | n + 27600 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 27600] $B.builder(m), app_id: string ni): void

(* Writes a Capacitor project in project_dir for the PWA in web_dir
   (relative to project_dir): capacitor.config.json, package.json,
   android-release.gradle, gradle-wrapper.properties (the Gradle pwa pins,
   keyword: gradle-wrapper), MainActivity.java, intent-filters.xml,
   backup-rules.xml and data-extraction-rules.xml (Auto Backup keeps
   bridge's backed-up files only), .nvmrc and .java-version (the Node and
   Java versions the build reads), build-android.sh and smoke-test.sh. Running build-android.sh (Node,
   a JDK and the Android SDK needed) builds the Android app, which opens
   and is shared files of type mime. No secret is written: signing
   reads the keystore and its passwords when the build runs.
   The app commits a pnpm-lock.yaml beside the project, and the install
   from it is frozen (bats-lang/pwa#131, android-lock). *)
#pub fn create_android_locked {na:nat | na < 256}{ni:nat | ni < 256}{nw:nat | nw < 256}{nd:nat | nd < 256}{nm:nat | nm < 256}
  (app_name: string na, app_id: string ni, web_dir: string nw, project_dir: string nd, mime: string nm): void

(* create_android_locked for an app that needs Android API level min_sdk or
   newer (bats-lang/pwa#308, keyword: android-lock): the project is the same
   and its build-android.sh (build_android_script_locked_min_sdk) sets the
   minimum SDK level of the Android project it builds to min_sdk. The existing
   create_android_locked keeps the level Capacitor writes. *)
#pub fn create_android_locked_min_sdk {na:nat | na < 256}{ni:nat | ni < 256}{nw:nat | nw < 256}{nd:nat | nd < 256}{nm:nat | nm < 256}{k:pos | k < 1000}
  (app_name: string na, app_id: string ni, web_dir: string nw, project_dir: string nd, mime: string nm, min_sdk: int k): void

(* ============================================================
   Internal: paths and files
   ============================================================ *)

(* a[i, e) into b *)
fun _put_range {l:agz}{na:nat}{i,e:nat | i <= e; e <= na}{n:nat | n + e - i <= $B.BUILDER_CAP} .<e - i>.
  (a: !$A.arr(byte, l, na), i: int i, e: int e,
   b: !$B.builder(n) >> $B.builder(n + e - i)): void =
  if i >= e then ()
  else let
    val () = $B.put_byte(b, $AR.low_byte(byte2int0($A.get<byte>(a, i))))
  in _put_range(a, i + 1, e, b) end

(* Opens the NUL-terminated path in b (consumed) for access, as opening
   says, with mode *)
fn _open_built (b: $B.builder_v, access: $F.access, opening: $F.opening, mode: int): $R.result($F.fd, $F.io_error) = let
  val @(pa, _) = $B.to_arr(b)
  val @(fz, bv) = $A.freeze<byte>(pa)
  val r = $F.file_open(bv, 524288, access, opening, mode)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in r end

(* Opens dir/filename for writing (created with mode, truncated) *)
fn _open_out {nd:nat | nd < 256}{nf:nat | nf < 256}
  (dir: string nd, filename: string nf, mode: int): $R.result($F.fd, $F.io_error) = let
  var pb = $B.create()
  val () = $B.bput(pb, dir)
  val () = $B.put_char(pb, 47)
  val () = $B.bput(pb, filename)
  val () = $B.put_char(pb, 0)
in _open_built(pb, $F.WriteOnly(), $F.CreateOrTruncate(), mode) end

(* Creates the directory dir (mode 0755); nothing when it exists *)
fn _mkdir {nd:nat | nd < 256} (dir: string nd): void = let
  var mb = $B.create()
  val () = $B.bput(mb, dir)
  val () = $B.put_char(mb, 0)
  val @(ma, _) = $B.to_arr(mb)
  val @(fzm, bvm) = $A.freeze<byte>(ma)
  val () = $R.discard<int><$F.io_error>($F.file_mkdir(bvm, 524288, 493))
  val () = $A.drop<byte>(fzm, bvm)
in $A.free<byte>($A.thaw<byte>(fzm)) end

(* Writes the bytes of content to f *)
fn _write_builder (f: !$F.fd, content: $B.builder_v): void = let
  val @(ca, cl) = $B.to_arr(content)
  val @(fz, bv) = $A.freeze<byte>(ca)
in
  if cl > 0 then let
    val @(left, right) = $A.borrow_split<byte>(fz, bv, cl)
    val () = $R.discard<int><$F.io_error>((case+ $F.file_write(f, left, cl) of
      | ~$R.ok(w) => $R.ok(w) | ~$R.err(e) => $R.err(e)): $R.result(int, $F.io_error))
    val () = $A.drop<byte>(fz, $A.borrow_join<byte>(fz, left, right))
  in $A.free<byte>($A.thaw<byte>(fz)) end
  else let
    val () = $A.drop<byte>(fz, bv)
  in $A.free<byte>($A.thaw<byte>(fz)) end
end

(* Writes content to dir/filename, created with mode *)
fn _write_mode {nd:nat | nd < 256}{nf:nat | nf < 256}
  (dir: string nd, filename: string nf, content: $B.builder_v, mode: int): void =
  case+ _open_out(dir, filename, mode) of
  | ~$R.ok(fd) => let
      val () = _write_builder(fd, content)
    in $R.discard<int><$F.io_error>($F.file_close(fd)) end
  | ~$R.err(_) => $B.builder_free(content)

(* Writes content to dir/filename (mode 0644) *)
fn _write_to {nd:nat | nd < 256}{nf:nat | nf < 256}
  (dir: string nd, filename: string nf, content: $B.builder_v): void =
  _write_mode(dir, filename, content, 420)

(* Copies the file src (opened by the NUL-terminated path in sb) to f *)
fn _copy_from (sb: $B.builder_v, f: !$F.fd): void =
  case+ _open_built(sb, $F.ReadOnly(), $F.OpenExisting(), 0) of
  | ~$R.ok(sfd) => let
      val () = $R.discard<int><$F.io_error>((case+ $F.fd_copy(sfd, f) of
        | ~$R.ok(c) => $R.ok(c) | ~$R.err(e) => $R.err(e)): $R.result(int, $F.io_error))
    in $R.discard<int><$F.io_error>($F.file_close(sfd)) end
  | ~$R.err(_) => ()

(* Copy file from src to dir/filename *)
fn _copy_to {ns:nat | ns < 256}{nd:nat | nd < 256}{nf:nat | nf < 256}
  (src: string ns, dir: string nd, filename: string nf): void =
  case+ _open_out(dir, filename, 420) of
  | ~$R.ok(fd) => let
      var sb = $B.create()
      val () = $B.bput(sb, src)
      val () = $B.put_char(sb, 0)
      val () = _copy_from(sb, fd)
    in $R.discard<int><$F.io_error>($F.file_close(fd)) end
  | ~$R.err(_) => ()

(* ============================================================
   Implementations -- builder API
   ============================================================ *)

implement build_html (b, app_name) = let
  val () = $B.bput(b, "<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n")
  val () = $B.bput(b, "  <meta charset=\"UTF-8\">\n")
  val () = $B.bput(b, "  <meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0, viewport-fit=cover\">\n")
  val () = $B.bput(b, "  <title>")
  val () = $B.bput(b, app_name)
  val () = $B.bput(b, "</title>\n")
  val () = $B.bput(b, "  <meta name=\"theme-color\" content=\"#ffffff\">\n")
  val () = $B.bput(b, "  <link rel=\"manifest\" href=\"manifest.json\">\n")
  val () = $B.bput(b, "  <link rel=\"icon\" href=\"icon-192.png\" type=\"image/png\">\n")
  val () = $B.bput(b, "  <link rel=\"apple-touch-icon\" href=\"icon-192.png\">\n")
  val () = $B.bput(b, "  <style>\n")
  val () = $B.bput(b, "    body { margin: 0; font-family: system-ui, sans-serif; }\n")
  val () = $B.bput(b, "    .loading { display: flex; flex-direction: column; align-items: center;\n")
  val () = $B.bput(b, "      justify-content: center; height: 100vh; }\n")
  val () = $B.bput(b, "    .spinner { width: 40px; height: 40px; border: 4px solid #eee;\n")
  val () = $B.bput(b, "      border-top-color: #333; border-radius: 50%;\n")
  val () = $B.bput(b, "      animation: spin 0.8s linear infinite; }\n")
  val () = $B.bput(b, "    @keyframes spin { to { transform: rotate(360deg); } }\n")
  val () = $B.bput(b, "    .app-name { margin-top: 16px; font-size: 18px; color: #666; }\n")
  val () = $B.bput(b, "  </style>\n")
  val () = $B.bput(b, "</head>\n<body>\n")
  val () = $B.bput(b, "  <div id=\"bats-root\">\n")
  val () = $B.bput(b, "    <div class=\"loading\">\n")
  val () = $B.bput(b, "      <div class=\"spinner\"></div>\n")
  val () = $B.bput(b, "      <div class=\"app-name\">")
  val () = $B.bput(b, app_name)
  val () = $B.bput(b, "</div>\n")
  val () = $B.bput(b, "    </div>\n")
  val () = $B.bput(b, "  </div>\n")
  val () = $B.bput(b, "  <script type=\"module\" src=\"bridge.js\"></script>\n")
  val () = $B.bput(b, "</body>\n</html>\n")
in end


implement build_manifest (b, app_name) = let
  val () = $B.bput(b, "{\n")
  val () = $B.bput(b, "  \"name\": \"")
  val () = $B.bput(b, app_name)
  val () = $B.bput(b, "\",\n")
  val () = $B.bput(b, "  \"short_name\": \"")
  val () = $B.bput(b, app_name)
  val () = $B.bput(b, "\",\n")
  val () = $B.bput(b, "  \"start_url\": \".\",\n")
  val () = $B.bput(b, "  \"display\": \"standalone\",\n")
  val () = $B.bput(b, "  \"background_color\": \"#ffffff\",\n")
  val () = $B.bput(b, "  \"theme_color\": \"#ffffff\",\n")
  val () = $B.bput(b, "  \"icons\": [\n")
  val () = $B.bput(b, "    { \"src\": \"icon-192.png\", \"sizes\": \"192x192\", \"type\": \"image/png\" },\n")
  val () = $B.bput(b, "    { \"src\": \"icon-512.png\", \"sizes\": \"512x512\", \"type\": \"image/png\" }\n")
  val () = $B.bput(b, "  ]\n")
  val () = $B.bput(b, "}\n")
in end

implement build_manifest_opening (b, app_name, mime, ext) = let
  val () = $B.bput(b, "{\n")
  val () = $B.bput(b, "  \"name\": \"")
  val () = $B.bput(b, app_name)
  val () = $B.bput(b, "\",\n")
  val () = $B.bput(b, "  \"short_name\": \"")
  val () = $B.bput(b, app_name)
  val () = $B.bput(b, "\",\n")
  val () = $B.bput(b, "  \"start_url\": \".\",\n")
  val () = $B.bput(b, "  \"display\": \"standalone\",\n")
  val () = $B.bput(b, "  \"background_color\": \"#ffffff\",\n")
  val () = $B.bput(b, "  \"theme_color\": \"#ffffff\",\n")
  val () = $B.bput(b, "  \"icons\": [\n")
  val () = $B.bput(b, "    { \"src\": \"icon-192.png\", \"sizes\": \"192x192\", \"type\": \"image/png\" },\n")
  val () = $B.bput(b, "    { \"src\": \"icon-512.png\", \"sizes\": \"512x512\", \"type\": \"image/png\" }\n")
  val () = $B.bput(b, "  ],\n")
  val () = $B.bput(b, "  \"file_handlers\": [{ \"action\": \"./\", \"accept\": { \"")
  val () = $B.bput(b, mime)
  val () = $B.bput(b, "\": [\"")
  val () = $B.bput(b, ext)
  val () = $B.bput(b, "\"] } }],\n")
  val () = $B.bput(b, "  \"share_target\": { \"action\": \"./share-target\", \"method\": \"POST\", \"enctype\": \"multipart/form-data\",\n")
  val () = $B.bput(b, "    \"params\": { \"files\": [{ \"name\": \"file\", \"accept\": [\"")
  val () = $B.bput(b, mime)
  val () = $B.bput(b, "\", \"")
  val () = $B.bput(b, ext)
  val () = $B.bput(b, "\"] }] } }\n")
  val () = $B.bput(b, "}\n")
in end

implement build_capacitor_config (b, app_name, app_id, web_dir) = let
  val () = $B.bput(b, "{\n")
  val () = $B.bput(b, "  \"appId\": \"")
  val () = $B.bput(b, app_id)
  val () = $B.bput(b, "\",\n")
  val () = $B.bput(b, "  \"appName\": \"")
  val () = $B.bput(b, app_name)
  val () = $B.bput(b, "\",\n")
  val () = $B.bput(b, "  \"webDir\": \"")
  val () = $B.bput(b, web_dir)
  val () = $B.bput(b, "\",\n")
  val () = $B.bput(b, "  \"server\": {\n")
  val () = $B.bput(b, "    \"androidScheme\": \"https\"\n")
  val () = $B.bput(b, "  },\n")
  (* the page's console in logcat in a release build too, where the
     smoke test looks for its errors *)
  val () = $B.bput(b, "  \"loggingBehavior\": \"production\",\n")
  val () = $B.bput(b, "  \"android\": {\n")
  val () = $B.bput(b, "    \"adjustMarginsForEdgeToEdge\": \"auto\"\n")
  val () = $B.bput(b, "  },\n")
  (* The page lays itself out with the env() safe-area insets, which the
     WebView gives it: SystemBars need not inject its own CSS variables
     (which it tries before the page has a document, an error on every
     start) *)
  val () = $B.bput(b, "  \"plugins\": {\n")
  val () = $B.bput(b, "    \"SystemBars\": {\n")
  val () = $B.bput(b, "      \"insetsHandling\": \"native\"\n")
  val () = $B.bput(b, "    },\n")
  (* fetch and XMLHttpRequest to another origin go through the
     platform's HTTP, which CORS does not restrict: an app can read a
     server (an OPDS catalogue, say) that a browser page cannot. The
     app's own files (relative URLs) still load through the WebView *)
  val () = $B.bput(b, "    \"CapacitorHttp\": {\n")
  val () = $B.bput(b, "      \"enabled\": true\n")
  val () = $B.bput(b, "    }\n")
  val () = $B.bput(b, "  }\n")
  val () = $B.bput(b, "}\n")
in end

(* package.json up to the plugins' dependencies, shared by the two forms (keyword: plugin-overlap) *)
fn _capacitor_package_head {n:nat | n + 137 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> $B.builder(n + 137)): void = let
  val () = $B.bput(b, "{\n")
  val () = $B.bput(b, "  \"name\": \"android-shell\",\n")
  val () = $B.bput(b, "  \"private\": true,\n")
  val () = $B.bput(b, "  \"dependencies\": {\n")
  val () = $B.bput(b, "    \"@capacitor/android\": \"^8.1.0\",\n")
  val () = $B.bput(b, "    \"@capacitor/core\": \"^8.1.0\",\n")
in end

(* package.json after the plugins' dependencies, shared by the two forms (keyword: plugin-overlap) *)
fn _capacitor_package_tail {n:nat | n + 66 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> $B.builder(n + 66)): void = let
  val () = $B.bput(b, "\n  },\n")
  val () = $B.bput(b, "  \"devDependencies\": {\n")
  val () = $B.bput(b, "    \"@capacitor/cli\": \"^8.1.0\"\n")
  val () = $B.bput(b, "  }\n")
  val () = $B.bput(b, "}\n")
in end

implement build_capacitor_package (b) = let
  val () = _capacitor_package_head(b)
  val () = $BR.produce_plugin_dependencies(b, "    ")
in _capacitor_package_tail(b) end

implement build_capacitor_package_package_info (b) = let
  val () = _capacitor_package_head(b)
  val () = $BR.produce_plugin_dependencies_package_info(b, "    ")
in _capacitor_package_tail(b) end

implement build_android_gradle (b) = let
  val () = $B.bput(b, "\n// Appended by the pwa package's build-android.sh\n")
  val () = $B.bput(b, "android {\n")
  val () = $B.bput(b, "    defaultConfig {\n")
  val () = $B.bput(b, "        versionCode Integer.parseInt(System.getenv('ANDROID_VERSION_CODE') ?: '1')\n")
  val () = $B.bput(b, "    }\n")
  val () = $B.bput(b, "    if (file('release.jks').exists()) {\n")
  val () = $B.bput(b, "        signingConfigs {\n")
  val () = $B.bput(b, "            release {\n")
  val () = $B.bput(b, "                storeFile file('release.jks')\n")
  val () = $B.bput(b, "                storePassword System.getenv('ANDROID_KEYSTORE_PASSWORD')\n")
  val () = $B.bput(b, "                keyAlias System.getenv('ANDROID_KEY_ALIAS')\n")
  val () = $B.bput(b, "                keyPassword System.getenv('ANDROID_KEY_PASSWORD')\n")
  val () = $B.bput(b, "            }\n")
  val () = $B.bput(b, "        }\n")
  val () = $B.bput(b, "        buildTypes {\n")
  val () = $B.bput(b, "            release {\n")
  val () = $B.bput(b, "                signingConfig signingConfigs.release\n")
  val () = $B.bput(b, "            }\n")
  val () = $B.bput(b, "        }\n")
  val () = $B.bput(b, "    }\n")
  val () = $B.bput(b, "}\n")
  val () = $B.bput(b, "configurations.all {\n")
  val () = $B.bput(b, "    resolutionStrategy {\n")
  val () = $B.bput(b, "        force 'org.jetbrains.kotlin:kotlin-stdlib:")
  val () = $B.bput(b, $BR.produce_kotlin_version())
  val () = $B.bput(b, "'\n")
  val () = $B.bput(b, "        force 'org.jetbrains.kotlin:kotlin-stdlib-jdk7:")
  val () = $B.bput(b, $BR.produce_kotlin_version())
  val () = $B.bput(b, "'\n")
  val () = $B.bput(b, "        force 'org.jetbrains.kotlin:kotlin-stdlib-jdk8:")
  val () = $B.bput(b, $BR.produce_kotlin_version())
  val () = $B.bput(b, "'\n")
  val () = $B.bput(b, "    }\n")
  val () = $B.bput(b, "}\n")
in end

(* the script's text up to its pnpm, shared by the two forms *)
fn _android_script_head
  {n:nat | n + 1100 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 1100] $B.builder(m)): void = let
  val () = $B.bput(b, "#!/bin/sh\n")
  val () = $B.bput(b, "# Builds this Capacitor project into a release AAB and APK, in\n")
  val () = $B.bput(b, "# android/app/build/outputs/{bundle,apk}/release/. Needs Node with\n")
  val () = $B.bput(b, "# corepack (22 or 24; Node 25 ships none), a JDK (21) and the Android\n")
  val () = $B.bput(b, "# SDK (ANDROID_HOME).\n")
  val () = $B.bput(b, "#\n")
  val () = $B.bput(b, "# Signed when ANDROID_KEYSTORE names a keystore file, with\n")
  val () = $B.bput(b, "# ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_ALIAS and ANDROID_KEY_PASSWORD;\n")
  val () = $B.bput(b, "# unsigned otherwise. ANDROID_VERSION_CODE is the version code (1 when\n")
  val () = $B.bput(b, "# unset); each upload to Google Play needs a higher one.\n")
  val () = $B.bput(b, "set -eu\n")
  val () = $B.bput(b, "cd \"$(dirname \"$0\")\"\n")
  val () = $B.bput(b, "rm -rf android\n")
  val () = $B.bput(b, "# pnpm, at one version, through the corepack Node ships (quire#321: it\n")
  val () = $B.bput(b, "# installs a package from a subfolder of a git repository, which npm\n")
  val () = $B.bput(b, "# cannot); node_modules flat, where Capacitor's Gradle files look for\n")
  val () = $B.bput(b, "# the plugins (pnpm reads nodeLinker from pnpm-workspace.yaml, not\n")
  val () = $B.bput(b, "# from .npmrc)\n")
  val () = $B.bput(b, "export COREPACK_ENABLE_DOWNLOAD_PROMPT=0\n")
in end

(* the script's pnpm: fetched at its pinned version, and the flat node_modules, shared by the two forms *)
fn _android_script_pnpm
  {n:nat | n + 300 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 300] $B.builder(m)): void = let
  val () = $B.bput(b, "# at its pinned version, fetched with a retry (bats-lang/pwa#158)\n")
  val () = $B.bput(b, ". ./fetch-pnpm.sh\n")
  val () = $B.bput(b, "printf 'nodeLinker: hoisted\\n' > pnpm-workspace.yaml\n")
in end

(* the script's cap add, which writes android/ and its variables.gradle, shared by the two forms *)
fn _android_script_cap_add
  {n:nat | n + 60 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 60] $B.builder(m)): void =
  $B.bput(b, "$pnpm exec cap add android\n")

(* the minimum SDK level of the generated project (bats-lang/pwa#308, keyword: android-lock):
   Capacitor keeps it in android/variables.gradle, as the line minSdkVersion = N; the line is
   rewritten to the level the app asks for and the script stops when it is not there after,
   so a Capacitor that moved it elsewhere fails the build and never ignores the setting *)
fn _android_script_min_sdk {k:pos | k < 1000}{n:nat | n + 1000 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 1000] $B.builder(m), min_sdk: int k): void = let
  val () = $B.bput(b, "# the minimum SDK level the app asks for (bats-lang/pwa#308): Capacitor keeps it\n")
  val () = $B.bput(b, "# in variables.gradle; the build stops when the line is not there afterwards\n")
  val () = $B.bput(b, "awk '/^[[:space:]]*minSdkVersion[[:space:]]*=/ { sub(/=.*/, \"= ")
  val () = $B.put_int(b, min_sdk)
  val () = $B.bput(b, "\") } { print }' android/variables.gradle > android/variables.gradle.new\n")
  val () = $B.bput(b, "mv android/variables.gradle.new android/variables.gradle\n")
  val () = $B.bput(b, "grep -Eq '^[[:space:]]*minSdkVersion = ")
  val () = $B.put_int(b, min_sdk)
  val () = $B.bput(b, "$' android/variables.gradle || {\n")
  val () = $B.bput(b, "  echo \"error: android/variables.gradle has no minSdkVersion line to set\" >&2\n")
  val () = $B.bput(b, "  exit 1\n")
  val () = $B.bput(b, "}\n")
in end

(* the script's text after its cap add, shared by the two forms *)
fn _android_script_tail {nw:nat | nw < 256}{n:nat | n + 1950 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 1950] $B.builder(m), web_dir: string nw): void = let
  val () = $B.bput(b, "if [ -n \"${ANDROID_KEYSTORE:-}\" ]; then\n")
  val () = $B.bput(b, "  cp \"$ANDROID_KEYSTORE\" android/app/release.jks\n")
  val () = $B.bput(b, "fi\n")
  val () = $B.bput(b, "# the app's activity, which hands the files it is opened with and\n")
  val () = $B.bput(b, "# shared to the page, and its intent filters\n")
  val () = $B.bput(b, "cp MainActivity.java \"$(find android/app/src/main/java -name MainActivity.java)\"\n")
  val () = $B.bput(b, "m=android/app/src/main/AndroidManifest.xml\n")
  val () = $B.bput(b, "awk 'FNR==NR { f = f $0 \"\\n\"; next } /<\\/activity>/ && !d { printf \"%s\", f; d = 1 } { print }' intent-filters.xml \"$m\" > \"$m.new\"\n")
  val () = $B.bput(b, "mv \"$m.new\" \"$m\"\n")
  val () = $B.bput(b, "# Auto Backup keeps the directory of bridge's backed-up files and\n")
  val () = $B.bput(b, "# nothing else of the app's (the WebView's data, the books, stay out)\n")
  val () = $B.bput(b, "mkdir -p android/app/src/main/res/xml\n")
  val () = $B.bput(b, "cp backup-rules.xml android/app/src/main/res/xml/backup_rules.xml\n")
  val () = $B.bput(b, "cp data-extraction-rules.xml android/app/src/main/res/xml/data_extraction_rules.xml\n")
  val () = $B.bput(b, "awk '/<application/ && !d { sub(/<application/, \"<application android:fullBackupContent=\\\"@xml/backup_rules\\\" android:dataExtractionRules=\\\"@xml/data_extraction_rules\\\"\"); d = 1 } { print }' \"$m\" > \"$m.new\"\n")
  val () = $B.bput(b, "mv \"$m.new\" \"$m\"\n")
  val () = $B.bput(b, "# the launcher icon: the PWA's\n")
  val () = $B.bput(b, "icon=\"")
  val () = $B.bput(b, web_dir)
  val () = $B.bput(b, "/icon-512.png\"\n")
  val () = $B.bput(b, "if [ -f \"$icon\" ]; then\n")
  val () = $B.bput(b, "  for d in android/app/src/main/res/mipmap-*dpi; do\n")
  val () = $B.bput(b, "    for f in ic_launcher ic_launcher_round ic_launcher_foreground; do\n")
  val () = $B.bput(b, "      cp \"$icon\" \"$d/$f.png\"\n")
  val () = $B.bput(b, "    done\n")
  val () = $B.bput(b, "  done\n")
  val () = $B.bput(b, "  rm -rf android/app/src/main/res/mipmap-anydpi-v26\n")
  val () = $B.bput(b, "fi\n")
  val () = $B.bput(b, "# the Gradle pwa pins (gradle-wrapper.properties, bats-lang/pwa#192, keyword: gradle-wrapper)\n")
  val () = $B.bput(b, "cp gradle-wrapper.properties android/gradle/wrapper/gradle-wrapper.properties\n")
  val () = $B.bput(b, "cat android-release.gradle >> android/app/build.gradle\n")
  val () = $B.bput(b, "$pnpm exec cap sync android\n")
  val () = $B.bput(b, "cd android\n")
  val () = $B.bput(b, "./gradlew bundleRelease assembleRelease\n")
in end

(* the locked script up to and with its install, shared by the two forms of it *)
fn _android_script_locked_install {n:nat | n + 2900 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 2900] $B.builder(m)): void = let
  val () = _android_script_head(b)
  val () = $B.bput(b, "# The lock is checked before pnpm is fetched, so an app without one is told\n")
  val () = $B.bput(b, "# so at once, with nothing downloaded (bats-lang/pwa#164). The install is\n")
  val () = $B.bput(b, "# from the lock the app commits (pnpm-lock.yaml, next to this\n")
  val () = $B.bput(b, "# script), exactly and nothing else: --frozen-lockfile fails when the\n")
  val () = $B.bput(b, "# lock does not match package.json and never rewrites it, so what pnpm\n")
  val () = $B.bput(b, "# resolves for the plugins' own dependencies cannot move under a commit\n")
  val () = $B.bput(b, "# (bats-lang/pwa#131). It is made, in a clean directory holding the\n")
  val () = $B.bput(b, "# package.json written beside this script, by:\n")
  val () = $B.bput(b, "#   printf 'nodeLinker: hoisted\\n' > pnpm-workspace.yaml\n")
  val () = $B.bput(b, "#   corepack pnpm@12.9.1 install --lockfile-only\n")
  val () = $B.bput(b, "[ -f pnpm-lock.yaml ] || {\n")
  val () = $B.bput(b, "  echo \"error: no pnpm-lock.yaml next to $0: the plugins are installed from a committed lock, never resolved afresh (see the comment above this check)\" >&2\n")
  val () = $B.bput(b, "  exit 1\n")
  val () = $B.bput(b, "}\n")
  val () = _android_script_pnpm(b)
  val () = $B.bput(b, "$pnpm install --frozen-lockfile\n")
in end

implement build_android_script_locked (b, web_dir) = let
  val () = _android_script_locked_install(b)
  val () = _android_script_cap_add(b)
in _android_script_tail(b, web_dir) end

implement build_android_script_locked_min_sdk (b, web_dir, min_sdk) = let
  val () = _android_script_locked_install(b)
  val () = _android_script_cap_add(b)
  val () = _android_script_min_sdk(b, min_sdk)
in _android_script_tail(b, web_dir) end

implement build_pnpm_script (b) = let
  val () = $B.bput(b, "# Makes pnpm ready for build-android.sh, which sources this file and then runs\n")
  val () = $B.bput(b, "# \"$pnpm\" (bats-lang/pwa#158). pnpm 12's corepack entry downloads its native\n")
  val () = $B.bput(b, "# binary from the registry on first use, with a 30 s timeout and no retry, so\n")
  val () = $B.bput(b, "# one slow answer failed the build. Here the first run is retried when the\n")
  val () = $B.bput(b, "# network failed (PNPM_ATTEMPTS tries, default 3; PNPM_PAUSE_S, default 15,\n")
  val () = $B.bput(b, "# the first pause, doubled each time), and what it fetched is checked against\n")
  val () = $B.bput(b, "# pins: the wrapper's sha512 by corepack (a tarball that differs is refused)\n")
  val () = $B.bput(b, "# and the binary's sha256 below, for the hosts pnpm releases a binary for.\n")
  val () = $B.bput(b, "pnpm_version=12.9.1\n")
  val () = $B.bput(b, "pnpm=\"corepack pnpm@$pnpm_version+sha512.06b055fff5cd20dc12781de173ced3310ce0951bf2ec620211a16045d5444d5c93a663210764ef29a653a610459ba0368f0e74f84d80c54723cf95aae7bc0d6d\"\n")
  val () = $B.bput(b, "attempts=${PNPM_ATTEMPTS:-3}\n")
  val () = $B.bput(b, "pause=${PNPM_PAUSE_S:-15}\n")
  val () = $B.bput(b, "try=1\n")
  val () = $B.bput(b, "log=$(mktemp)\n")
  val () = $B.bput(b, "until $pnpm --version > \"$log\" 2>&1; do\n")
  val () = $B.bput(b, "  cat \"$log\" >&2\n")
  val () = $B.bput(b, "  if ! grep -Eq 'Could not reach|Could not download .*: (429|5[0-9][0-9]) |ECONN|ETIMEDOUT|EAI_AGAIN|fetch failed|timed out' \"$log\"; then\n")
  val () = $B.bput(b, "    echo \"build-android.sh: pnpm failed, and not from the network: trying again would change nothing\" >&2\n")
  val () = $B.bput(b, "    rm -f \"$log\"; exit 1\n")
  val () = $B.bput(b, "  fi\n")
  val () = $B.bput(b, "  url=$(sed -n 's/.*Could not \\(reach\\|download\\) \\(https\\{0,1\\}:\\/\\/[^ ]*\\).*/\\2/p' \"$log\" | tail -n 1)\n")
  val () = $B.bput(b, "  url=${url%:}\n")
  val () = $B.bput(b, "  url=${url:-${COREPACK_NPM_REGISTRY:-https://registry.npmjs.org}}\n")
  val () = $B.bput(b, "  if [ \"$try\" -ge \"$attempts\" ]; then\n")
  val () = $B.bput(b, "    echo \"build-android.sh: could not download pnpm from $url in $attempts tries\" >&2\n")
  val () = $B.bput(b, "    rm -f \"$log\"; exit 1\n")
  val () = $B.bput(b, "  fi\n")
  val () = $B.bput(b, "  echo \"build-android.sh: the download from $url failed (try $try of $attempts); again in ${pause}s\" >&2\n")
  val () = $B.bput(b, "  sleep \"$pause\"\n")
  val () = $B.bput(b, "  pause=$((pause * 2)); try=$((try + 1))\n")
  val () = $B.bput(b, "done\n")
  val () = $B.bput(b, "cat \"$log\"; rm -f \"$log\"\n")
  val () = $B.bput(b, "binary=${COREPACK_HOME:-${XDG_CACHE_HOME:-$HOME/.cache}/node/corepack}/v1/pnpm/$pnpm_version/pnpm-native\n")
  val () = $B.bput(b, "host=$(uname -s)-$(uname -m)\n")
  val () = $B.bput(b, "if [ \"$(uname -s)\" = Linux ] && ldd --version 2>&1 | grep -qi musl; then host=$host-musl; fi\n")
  val () = $B.bput(b, "case $host in\n")
  val () = $B.bput(b, "  Linux-x86_64) want=e5cbe9432a815791a541c33aa736d6c66cfc005560397d6c07deb9898947ee96 ;;\n")
  val () = $B.bput(b, "  Linux-aarch64) want=36fb9c61cd01b303c7bd00483039167b254fd130b2e1f9618721fa64a20acae0 ;;\n")
  val () = $B.bput(b, "  Darwin-x86_64) want=c737e3b0cefd53c7ab8fcd7ff4767eb55b1bd2f846dfcd780d55f947bf3619cc ;;\n")
  val () = $B.bput(b, "  Darwin-arm64) want=95396efaa4fae8ae0a70b3a3e5a70350f23f3839de546c758ae59f3ef80b1cdd ;;\n")
  val () = $B.bput(b, "  *) want= ;;\n")
  val () = $B.bput(b, "esac\n")
  val () = $B.bput(b, "if [ -z \"$want\" ]; then\n")
  val () = $B.bput(b, "  echo \"build-android.sh: no pinned checksum of the pnpm binary for $host; the npm signature checked at its download is the only check\" >&2\n")
  val () = $B.bput(b, "elif [ ! -f \"$binary\" ]; then\n")
  val () = $B.bput(b, "  echo \"build-android.sh: the pnpm binary is not at $binary, so it cannot be checked\" >&2\n")
  val () = $B.bput(b, "  exit 1\n")
  val () = $B.bput(b, "else\n")
  val () = $B.bput(b, "  if command -v sha256sum > /dev/null; then got=$(sha256sum \"$binary\"); else got=$(shasum -a 256 \"$binary\"); fi\n")
  val () = $B.bput(b, "  got=${got%% *}\n")
  val () = $B.bput(b, "  if [ \"$got\" != \"$want\" ]; then\n")
  val () = $B.bput(b, "    echo \"build-android.sh: the pnpm binary $binary has sha256 $got, not the pinned $want; removed\" >&2\n")
  val () = $B.bput(b, "    rm -f \"$binary\"; exit 1\n")
  val () = $B.bput(b, "  fi\n")
  val () = $B.bput(b, "fi\n")
in end

implement build_main_activity (b, app_id) = let
  val () = $B.bput(b, "package ")
  val () = $B.bput(b, app_id)
  val () = $B.bput(b, ";\n")
  val () = $B.bput(b, "\n")
  val () = $B.bput(b, "import android.content.Intent;\n")
  val () = $B.bput(b, "import android.database.Cursor;\n")
  val () = $B.bput(b, "import android.media.AudioManager;\n")
  val () = $B.bput(b, "import android.net.Uri;\n")
  val () = $B.bput(b, "import android.os.Bundle;\n")
  val () = $B.bput(b, "import android.os.Handler;\n")
  val () = $B.bput(b, "import android.os.Looper;\n")
  val () = $B.bput(b, "import android.provider.OpenableColumns;\n")
  val () = $B.bput(b, "import android.util.Log;\n")
  val () = $B.bput(b, "import android.view.KeyEvent;\n")
  val () = $B.bput(b, "import androidx.core.view.ViewCompat;\n")
  val () = $B.bput(b, "import androidx.core.view.WindowInsetsCompat;\n")
  val () = $B.bput(b, "import com.getcapacitor.BridgeActivity;\n")
  val () = $B.bput(b, "import java.io.File;\n")
  val () = $B.bput(b, "import java.io.FileOutputStream;\n")
  val () = $B.bput(b, "import java.io.InputStream;\n")
  val () = $B.bput(b, "import java.io.OutputStream;\n")
  val () = $B.bput(b, "import java.util.ArrayList;\n")
  val () = $B.bput(b, "import org.json.JSONObject;\n")
  val () = $B.bput(b, "\n")
  val () = $B.bput(b, "// Written by the pwa package. Hands each file the app is opened with\n")
  val () = $B.bput(b, "// (VIEW) or shared (SEND, SEND_MULTIPLE) to the page: the file is\n")
  val () = $B.bput(b, "// copied to the cache, and the page fetches it from its local URL.\n")
  val () = $B.bput(b, "// The volume keys, which a WebView never gives the page, are offered\n")
  val () = $B.bput(b, "// to it as a browser's keydown; one the page takes is the page's.\n")
  val () = $B.bput(b, "// Whether each system bar is shown is handed to the page at each window\n")
  val () = $B.bput(b, "// insets dispatch, which a WebView never tells the page either.\n")
  val () = $B.bput(b, "public class MainActivity extends BridgeActivity {\n")
  val () = $B.bput(b, "    private static final String TAG = \"BatsFiles\";\n")
  val () = $B.bput(b, "    private final Handler handler = new Handler(Looper.getMainLooper());\n")
  val () = $B.bput(b, "\n")
  val () = $B.bput(b, "    // Whether the intent BridgeActivity.onCreate's load() hands to\n")
  val () = $B.bput(b, "    // onNewIntent was handed over before: the activity is recreated (a\n")
  val () = $B.bput(b, "    // configuration change it does not take itself, or its process\n")
  val () = $B.bput(b, "    // stopped in the background), or started from the recent apps again\n")
  val () = $B.bput(b, "    // with the intent it was first started with. Only while onCreate runs.\n")
  val () = $B.bput(b, "    private boolean launchHandedOver;\n")
  val () = $B.bput(b, "\n")
  val () = $B.bput(b, "    @Override\n")
  val () = $B.bput(b, "    public void onCreate(Bundle savedInstanceState) {\n")
  val () = $B.bput(b, "        launchHandedOver = savedInstanceState != null\n")
  val () = $B.bput(b, "            || (getIntent().getFlags() & Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0;\n")
  val () = $B.bput(b, "        // An earlier run's files go before super.onCreate, whose load()\n")
  val () = $B.bput(b, "        // hands the launch intent to onNewIntent: that is its one hand-over\n")
  val () = $B.bput(b, "        if (savedInstanceState == null) {\n")
  val () = $B.bput(b, "            File[] old = incoming().listFiles();\n")
  val () = $B.bput(b, "            if (old != null) for (File f : old) f.delete();\n")
  val () = $B.bput(b, "        }\n")
  val () = $B.bput(b, "        Log.i(TAG, savedInstanceState == null ? \"created\" : \"recreated\");\n")
  val () = $B.bput(b, "        super.onCreate(savedInstanceState);\n")
  val () = $B.bput(b, "        launchHandedOver = false;\n")
  val () = $B.bput(b, "        // At each window insets dispatch, the window's own insets' isVisible\n")
  val () = $B.bput(b, "        // of the status bar and of the navigation bar (not the insets the\n")
  val () = $B.bput(b, "        // web view is given, which Capacitor's SystemBars rewrites, and from\n")
  val () = $B.bput(b, "        // which androidx reads visibility below API 30), handed to the page\n")
  val () = $B.bput(b, "        // (bridge's batsNative.systemBars); the web view then takes the\n")
  val () = $B.bput(b, "        // insets as it does with no listener (its own onApplyWindowInsets)\n")
  val () = $B.bput(b, "        if (bridge != null && bridge.getWebView() != null)\n")
  val () = $B.bput(b, "            ViewCompat.setOnApplyWindowInsetsListener(bridge.getWebView(), (view, insets) -> {\n")
  val () = $B.bput(b, "                WindowInsetsCompat window = ViewCompat.getRootWindowInsets(view);\n")
  val () = $B.bput(b, "                if (window != null) reportBars(\"(globalThis.batsNative && globalThis.batsNative.systemBars ? globalThis.batsNative.systemBars(\"\n")
  val () = $B.bput(b, "                    + window.isVisible(WindowInsetsCompat.Type.statusBars()) + \",\"\n")
  val () = $B.bput(b, "                    + window.isVisible(WindowInsetsCompat.Type.navigationBars()) + \") : false)\");\n")
  val () = $B.bput(b, "                return ViewCompat.onApplyWindowInsets(view, insets);\n")
  val () = $B.bput(b, "            });\n")
  val () = $B.bput(b, "    }\n")
  val () = $B.bput(b, "\n")
  val () = $B.bput(b, "    @Override\n")
  val () = $B.bput(b, "    protected void onNewIntent(Intent intent) {\n")
  val () = $B.bput(b, "        setIntent(intent);\n")
  val () = $B.bput(b, "        if (launchHandedOver) {\n")
  val () = $B.bput(b, "            // load()'s call, not the system's: neither the page nor\n")
  val () = $B.bput(b, "            // Capacitor's plugins (the App plugin's appUrlOpen, an address\n")
  val () = $B.bput(b, "            // the app was opened at) are given it again\n")
  val () = $B.bput(b, "            launchHandedOver = false;\n")
  val () = $B.bput(b, "            Log.i(TAG, \"the launch intent was handed over before\");\n")
  val () = $B.bput(b, "            return;\n")
  val () = $B.bput(b, "        }\n")
  val () = $B.bput(b, "        super.onNewIntent(intent);\n")
  val () = $B.bput(b, "        handle(intent);\n")
  val () = $B.bput(b, "    }\n")
  val () = $B.bput(b, "\n")
  val () = $B.bput(b, "    // A volume key goes to the page first, as the keydown a browser would\n")
  val () = $B.bput(b, "    // send (AudioVolumeUp, AudioVolumeDown). When the page takes it\n")
  val () = $B.bput(b, "    // (preventDefault: a reader turning pages with it), that is all;\n")
  val () = $B.bput(b, "    // else the volume changes, as the key would have changed it.\n")
  val () = $B.bput(b, "    @Override\n")
  val () = $B.bput(b, "    public boolean dispatchKeyEvent(KeyEvent event) {\n")
  val () = $B.bput(b, "        int code = event.getKeyCode();\n")
  val () = $B.bput(b, "        if (code != KeyEvent.KEYCODE_VOLUME_UP && code != KeyEvent.KEYCODE_VOLUME_DOWN)\n")
  val () = $B.bput(b, "            return super.dispatchKeyEvent(event);\n")
  val () = $B.bput(b, "        if (bridge == null || bridge.getWebView() == null) return super.dispatchKeyEvent(event);\n")
  val () = $B.bput(b, "        if (event.getAction() != KeyEvent.ACTION_DOWN) return true;\n")
  val () = $B.bput(b, "        final boolean up = code == KeyEvent.KEYCODE_VOLUME_UP;\n")
  val () = $B.bput(b, "        final String js = \"(globalThis.batsNative ? globalThis.batsNative.key(\"\n")
  val () = $B.bput(b, "            + JSONObject.quote(up ? \"AudioVolumeUp\" : \"AudioVolumeDown\") + \") : false)\";\n")
  val () = $B.bput(b, "        bridge.getWebView().evaluateJavascript(js, r -> {\n")
  val () = $B.bput(b, "            boolean taken = \"true\".equals(r);\n")
  val () = $B.bput(b, "            Log.i(TAG, \"volume key: \" + (taken ? \"the page took it\" : \"the page left it\"));\n")
  val () = $B.bput(b, "            if (taken) return;\n")
  val () = $B.bput(b, "            AudioManager audio = (AudioManager) getSystemService(AUDIO_SERVICE);\n")
  val () = $B.bput(b, "            if (audio != null) audio.adjustSuggestedStreamVolume(\n")
  val () = $B.bput(b, "                up ? AudioManager.ADJUST_RAISE : AudioManager.ADJUST_LOWER,\n")
  val () = $B.bput(b, "                AudioManager.USE_DEFAULT_STREAM_TYPE, AudioManager.FLAG_SHOW_UI);\n")
  val () = $B.bput(b, "        });\n")
  val () = $B.bput(b, "        return true;\n")
  val () = $B.bput(b, "    }\n")
  val () = $B.bput(b, "\n")
  val () = $B.bput(b, "    private File incoming() {\n")
  val () = $B.bput(b, "        File dir = new File(getCacheDir(), \"incoming\");\n")
  val () = $B.bput(b, "        dir.mkdirs();\n")
  val () = $B.bput(b, "        return dir;\n")
  val () = $B.bput(b, "    }\n")
  val () = $B.bput(b, "\n")
  val () = $B.bput(b, "    private void handle(Intent intent) {\n")
  val () = $B.bput(b, "        if (intent == null) return;\n")
  val () = $B.bput(b, "        String action = intent.getAction();\n")
  val () = $B.bput(b, "        if (Intent.ACTION_VIEW.equals(action)) {\n")
  val () = $B.bput(b, "            // an address at the app's own scheme is not a file: Capacitor's\n")
  val () = $B.bput(b, "            // App plugin gives it to the page\n")
  val () = $B.bput(b, "            Uri data = intent.getData();\n")
  val () = $B.bput(b, "            if (data != null && (\"content\".equals(data.getScheme()) || \"file\".equals(data.getScheme()))) deliver(data);\n")
  val () = $B.bput(b, "        } else if (Intent.ACTION_SEND.equals(action)) {\n")
  val () = $B.bput(b, "            deliver((Uri) intent.getParcelableExtra(Intent.EXTRA_STREAM));\n")
  val () = $B.bput(b, "        } else if (Intent.ACTION_SEND_MULTIPLE.equals(action)) {\n")
  val () = $B.bput(b, "            ArrayList<Uri> uris = intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM);\n")
  val () = $B.bput(b, "            if (uris != null) for (Uri u : uris) deliver(u);\n")
  val () = $B.bput(b, "        }\n")
  val () = $B.bput(b, "    }\n")
  val () = $B.bput(b, "\n")
  val () = $B.bput(b, "    private String nameOf(Uri uri) {\n")
  val () = $B.bput(b, "        String name = uri.getLastPathSegment();\n")
  val () = $B.bput(b, "        try (Cursor c = getContentResolver().query(uri, null, null, null, null)) {\n")
  val () = $B.bput(b, "            if (c != null && c.moveToFirst()) {\n")
  val () = $B.bput(b, "                int i = c.getColumnIndex(OpenableColumns.DISPLAY_NAME);\n")
  val () = $B.bput(b, "                if (i >= 0 && c.getString(i) != null) name = c.getString(i);\n")
  val () = $B.bput(b, "            }\n")
  val () = $B.bput(b, "        } catch (Exception e) {\n")
  val () = $B.bput(b, "            // the name is only shown while the file is imported\n")
  val () = $B.bput(b, "        }\n")
  val () = $B.bput(b, "        return name == null ? \"\" : name;\n")
  val () = $B.bput(b, "    }\n")
  val () = $B.bput(b, "\n")
  val () = $B.bput(b, "    private void deliver(final Uri uri) {\n")
  val () = $B.bput(b, "        Log.i(TAG, \"handed \" + uri);\n")
  val () = $B.bput(b, "        if (uri == null) return;\n")
  val () = $B.bput(b, "        new Thread(() -> {\n")
  val () = $B.bput(b, "            try {\n")
  val () = $B.bput(b, "                String name = nameOf(uri);\n")
  val () = $B.bput(b, "                File out = File.createTempFile(\"file\", \".bin\", incoming());\n")
  val () = $B.bput(b, "                try (InputStream in = getContentResolver().openInputStream(uri);\n")
  val () = $B.bput(b, "                     OutputStream os = new FileOutputStream(out)) {\n")
  val () = $B.bput(b, "                    byte[] buf = new byte[65536];\n")
  val () = $B.bput(b, "                    int n;\n")
  val () = $B.bput(b, "                    while ((n = in.read(buf)) > 0) os.write(buf, 0, n);\n")
  val () = $B.bput(b, "                }\n")
  val () = $B.bput(b, "                final String js = \"(globalThis.batsNative ? globalThis.batsNative.deliverFile(\"\n")
  val () = $B.bput(b, "                    + JSONObject.quote(\"/_capacitor_file_\" + out.getAbsolutePath())\n")
  val () = $B.bput(b, "                    + \",\" + JSONObject.quote(name) + \") : false)\";\n")
  val () = $B.bput(b, "                Log.i(TAG, \"copied \" + out.length() + \" bytes to \" + out);\n")
  val () = $B.bput(b, "                handler.post(() -> hand(js, 240));\n")
  val () = $B.bput(b, "            } catch (Exception e) {\n")
  val () = $B.bput(b, "                // a file that cannot be read is not handed over\n")
  val () = $B.bput(b, "                Log.w(TAG, \"cannot read \" + uri, e);\n")
  val () = $B.bput(b, "            }\n")
  val () = $B.bput(b, "        }).start();\n")
  val () = $B.bput(b, "    }\n")
  val () = $B.bput(b, "\n")
  val () = $B.bput(b, "    // The latest report of the system bars the page has not taken yet\n")
  val () = $B.bput(b, "    private String barsReport;\n")
  val () = $B.bput(b, "\n")
  val () = $B.bput(b, "    private void reportBars(String js) {\n")
  val () = $B.bput(b, "        boolean idle = barsReport == null;\n")
  val () = $B.bput(b, "        barsReport = js;\n")
  val () = $B.bput(b, "        if (idle) handBars(240);\n")
  val () = $B.bput(b, "    }\n")
  val () = $B.bput(b, "\n")
  val () = $B.bput(b, "    // Hands the latest report to the page once it has the bridge (every\n")
  val () = $B.bput(b, "    // quarter second, for a minute at most); one made meanwhile goes next\n")
  val () = $B.bput(b, "    private void handBars(final int tries) {\n")
  val () = $B.bput(b, "        final String js = barsReport;\n")
  val () = $B.bput(b, "        if (js == null || bridge == null || bridge.getWebView() == null) return;\n")
  val () = $B.bput(b, "        bridge.getWebView().evaluateJavascript(js, r -> {\n")
  val () = $B.bput(b, "            if (\"true\".equals(r)) {\n")
  val () = $B.bput(b, "                if (js.equals(barsReport)) barsReport = null;\n")
  val () = $B.bput(b, "                else handBars(tries);\n")
  val () = $B.bput(b, "            } else if (tries > 0) handler.postDelayed(() -> handBars(tries - 1), 250);\n")
  val () = $B.bput(b, "            else barsReport = null;\n")
  val () = $B.bput(b, "        });\n")
  val () = $B.bput(b, "    }\n")
  val () = $B.bput(b, "\n")
  val () = $B.bput(b, "    // Runs js once the page has the bridge (every quarter second, for a\n")
  val () = $B.bput(b, "    // minute at most)\n")
  val () = $B.bput(b, "    private void hand(final String js, final int tries) {\n")
  val () = $B.bput(b, "        if (bridge == null || bridge.getWebView() == null) {\n")
  val () = $B.bput(b, "            if (tries > 0) handler.postDelayed(() -> hand(js, tries - 1), 250);\n")
  val () = $B.bput(b, "            return;\n")
  val () = $B.bput(b, "        }\n")
  val () = $B.bput(b, "        bridge.getWebView().evaluateJavascript(js, r -> {\n")
  val () = $B.bput(b, "            if (\"true\".equals(r)) Log.i(TAG, \"handed to the page\");\n")
  val () = $B.bput(b, "            else if (tries > 0) handler.postDelayed(() -> hand(js, tries - 1), 250);\n")
  val () = $B.bput(b, "            else Log.w(TAG, \"the page never took the file\");\n")
  val () = $B.bput(b, "        });\n")
  val () = $B.bput(b, "    }\n")
  val () = $B.bput(b, "}\n")
in end

implement build_intent_filters (b, mime) = let
  val () = $B.bput(b, "            <intent-filter>\n")
  val () = $B.bput(b, "                <action android:name=\"android.intent.action.VIEW\" />\n")
  val () = $B.bput(b, "                <category android:name=\"android.intent.category.DEFAULT\" />\n")
  val () = $B.bput(b, "                <category android:name=\"android.intent.category.BROWSABLE\" />\n")
  val () = $B.bput(b, "                <data android:scheme=\"content\" />\n")
  val () = $B.bput(b, "                <data android:mimeType=\"")
  val () = $B.bput(b, mime)
  val () = $B.bput(b, "\" />\n")
  val () = $B.bput(b, "            </intent-filter>\n")
  val () = $B.bput(b, "            <intent-filter>\n")
  val () = $B.bput(b, "                <action android:name=\"android.intent.action.SEND\" />\n")
  val () = $B.bput(b, "                <action android:name=\"android.intent.action.SEND_MULTIPLE\" />\n")
  val () = $B.bput(b, "                <category android:name=\"android.intent.category.DEFAULT\" />\n")
  val () = $B.bput(b, "                <data android:mimeType=\"")
  val () = $B.bput(b, mime)
  val () = $B.bput(b, "\" />\n")
  val () = $B.bput(b, "            </intent-filter>\n")
in end

(* the wait of the newest form (android-smoke, pwa#207) *)
fn _smoke_unlock {n:nat | n + 326 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 326] $B.builder(m)): void = let
  val () = $B.bput(b, "# sys.boot_completed is set while user 0 is still locked: the user's unlock\n")
  val () = $B.bput(b, "# (SystemUI's theme overlays, the user-completed boot work) runs after it,\n")
  val () = $B.bput(b, "# and an app launched meanwhile is relaunched (android-smoke, pwa#207).\n")
  val () = $B.bput(b, "until [ \"$(adb shell am get-started-user-state 0 | tr -d '\\r')\" = RUNNING_UNLOCKED ]; do sleep 2; done\n")
in end

(* the wait for the user-completed event, after the wait of _smoke_unlock (android-smoke, pwa#357) *)
fn _smoke_completed {n:nat | n + 685 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 685] $B.builder(m)): void = let
  val () = $B.bput(b, "# The unlock is followed five seconds later by system_server's user-completed\n")
  val () = $B.bput(b, "# event (SystemServiceManager: Calling onCompletedEventUser 0; the overlay,\n")
  val () = $B.bput(b, "# wallpaper and UI mode services run), and an app launched before it is relaunched\n")
  val () = $B.bput(b, "# while its first page loads (quire run 47175876643, pwa#357). It is logged once:\n")
  val () = $B.bput(b, "# wait until the system log has it, and end the script when it does not come.\n")
  val () = $B.bput(b, "polls=0\n")
  val () = $B.bput(b, "until adb logcat -d -b system -s SystemServiceManager:I | tr -d '\\r' | grep -q 'Calling onCompletedEventUser 0$'; do\n")
  val () = $B.bput(b, "  polls=$((polls + 1))\n")
  val () = $B.bput(b, "  [ \"$polls\" -lt 60 ] || { echo \"No user-completed event of user 0 in the system log after two minutes (pwa#357)\"; exit 1; }\n")
  val () = $B.bput(b, "  sleep 2\n")
  val () = $B.bput(b, "done\n")
in end

(* the smoke test script up to its shown(), shared by every form (android-smoke) *)
fn _smoke_head_a1 {ni:nat | ni < 256}{n:nat | n + ni + 1863 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + ni + 1863] $B.builder(m), app_id: string ni): void = let
  val () = $B.bput(b, "#!/bin/sh\n")
  val () = $B.bput(b, "# usage: smoke-test.sh <apk> <text> <out-dir> [<file> <type> <text>]\n")
  val () = $B.bput(b, "# On a running emulator or device (adb): installs the APK (signed\n")
  val () = $B.bput(b, "# with a throwaway key when unsigned), launches the app, and waits\n")
  val () = $B.bput(b, "# up to two minutes for <text> on the screen. Writes screenshot.png,\n")
  val () = $B.bput(b, "# ui.xml and logcat.txt to <out-dir>, and dom.html (the page's DOM)\n")
  val () = $B.bput(b, "# when the text does not show (android-smoke). Fails when the text never\n")
  val () = $B.bput(b, "# shows, the app crashes, or the page logs a console error. With\n")
  val () = $B.bput(b, "# <file> <type> <text>, then starts the app anew with the file (VIEW),\n")
  val () = $B.bput(b, "# waits for that text too, and checks that each intent's file is\n")
  val () = $B.bput(b, "# handed to the page once: as the app starts, not again when it is\n")
  val () = $B.bput(b, "# turned or recreated, and once each while it is open (VIEW, SEND).\n")
  val () = $B.bput(b, "# With the text shown, plays the system font scale 1.3 and 2.0 and\n")
  val () = $B.bput(b, "# fails unless the text on the page is about that many times as high as\n")
  val () = $B.bput(b, "# at 1.0 and fits the window (android-smoke, pwa#154).\n")
  val () = $B.bput(b, "set -eu\n")
  val () = $B.bput(b, "APP_ID='")
  val () = $B.bput(b, app_id)
  val () = $B.bput(b, "'\n")
  val () = $B.bput(b, "APK=$1\n")
  val () = $B.bput(b, "TEXT=$2\n")
  val () = $B.bput(b, "OUT=$3\n")
  val () = $B.bput(b, "mkdir -p \"$OUT\"\n")
  val () = $B.bput(b, "case \"$APK\" in\n")
  val () = $B.bput(b, "  *unsigned*)\n")
  val () = $B.bput(b, "    SIGNER=$(find \"$ANDROID_HOME/build-tools\" -name apksigner | sort | tail -1)\n")
  val () = $B.bput(b, "    keytool -genkeypair -keystore \"$OUT/smoke.jks\" -alias smoke -keyalg RSA \\\n")
  val () = $B.bput(b, "      -keysize 2048 -validity 1 -storepass smokepass -keypass smokepass \\\n")
  val () = $B.bput(b, "      -dname CN=smoke >/dev/null\n")
  val () = $B.bput(b, "    \"$SIGNER\" sign --ks \"$OUT/smoke.jks\" --ks-pass pass:smokepass \\\n")
  val () = $B.bput(b, "      --out \"$OUT/smoke-signed.apk\" \"$APK\"\n")
  val () = $B.bput(b, "    rm -f \"$OUT/smoke.jks\"\n")
  val () = $B.bput(b, "    APK=\"$OUT/smoke-signed.apk\"\n")
  val () = $B.bput(b, "    ;;\n")
  val () = $B.bput(b, "esac\n")
  val () = $B.bput(b, "# The emulator reports booted before Android has unlocked the user and\n")
  val () = $B.bput(b, "# sent BOOT_COMPLETED; an app launched then is relaunched as boot\n")
  val () = $B.bput(b, "# finishes, and its first page is torn down while it loads. Wait for\n")
  val () = $B.bput(b, "# boot, then for the broadcast queue (BOOT_COMPLETED's) to drain.\n")
  val () = $B.bput(b, "adb wait-for-device\n")
  val () = $B.bput(b, "until [ \"$(adb shell getprop sys.boot_completed | tr -d '\\r')\" = 1 ]; do sleep 2; done\n")
in end

(* the rest of the head up to the line that reads the answer, shared by the old and the named form (android-smoke) *)
fn _smoke_head_a2_pre {n:nat | n + 3700 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 3700] $B.builder(m)): void = let
  val () = $B.bput(b, "timeout 300 adb shell am wait-for-broadcast-idle >/dev/null\n")
  val () = $B.bput(b, "adb install -r \"$APK\"\n")
  val () = $B.bput(b, "adb logcat -c\n")
  val () = $B.bput(b, "# Writes to the file $2 what the JavaScript expression $1 gives in each\n")
  val () = $B.bput(b, "# page of the app (after a line naming the page), read through the\n")
  val () = $B.bput(b, "# WebView's remote debugging socket (adb forward to the app's\n")
  val () = $B.bput(b, "# webview_devtools_remote_<pid>, the DevTools protocol over a WebSocket,\n")
  val () = $B.bput(b, "# python3 on this host); with $3 = plain, only the value of the first\n")
  val () = $B.bput(b, "# page, with no line before it. @TEXT@ in the expression is the text\n")
  val () = $B.bput(b, "# the smoke test waits for, as a JavaScript string. The expression only\n")
  val () = $B.bput(b, "# reads; nothing in the app changes (android-smoke)\n")
  val () = $B.bput(b, "devtools_eval() {\n")
  val () = $B.bput(b, "  dom_file=$2\n")
  val () = $B.bput(b, "  pid=$(adb shell pidof \"$APP_ID\" | tr -d '\\r')\n")
  val () = $B.bput(b, "  unix=$(adb shell cat /proc/net/unix)\n")
  val () = $B.bput(b, "  name=\"webview_devtools_remote_${pid:-none}\"\n")
  val () = $B.bput(b, "  socket=$(echo \"$unix\" | grep -o \"$name\" | head -1)\n")
  val () = $B.bput(b, "  if [ -z \"$socket\" ]; then\n")
  val () = $B.bput(b, "    echo \"No DevTools socket (app pid ${pid:-none})\" > \"$dom_file\"\n")
  val () = $B.bput(b, "    return 0\n")
  val () = $B.bput(b, "  fi\n")
  val () = $B.bput(b, "  port=$(adb forward tcp:0 \"localabstract:$socket\" | tr -d '\\r')\n")
  val () = $B.bput(b, "  PROBE_TEXT=$TEXT timeout 60 python3 - \"$port\" \"$dom_file\" \"$1\" \"${3:-}\" <<'DOM' || {\n")
  val () = $B.bput(b, "import base64, json, os, socket, struct, sys, urllib.request\n")
  val () = $B.bput(b, "port, out, expression, plain = int(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]\n")
  val () = $B.bput(b, "expression = expression.replace('@TEXT@', json.dumps(os.environ['PROBE_TEXT']))\n")
  val () = $B.bput(b, "LIMIT = 1 << 26  # a DevTools message over 64 MiB is not read\n")
  val () = $B.bput(b, "CRLF = bytes([13, 10])\n")
  val () = $B.bput(b, "local = urllib.request.build_opener(urllib.request.ProxyHandler({}))\n")
  val () = $B.bput(b, "listing = local.open('http://127.0.0.1:%d/json' % port, timeout=10)\n")
  val () = $B.bput(b, "pages = json.load(listing)\n")
  val () = $B.bput(b, "def read_exact(sock, n):\n")
  val () = $B.bput(b, "    data = b''\n")
  val () = $B.bput(b, "    while len(data) < n:\n")
  val () = $B.bput(b, "        chunk = sock.recv(n - len(data))\n")
  val () = $B.bput(b, "        if not chunk: raise EOFError\n")
  val () = $B.bput(b, "        data += chunk\n")
  val () = $B.bput(b, "    return data\n")
  val () = $B.bput(b, "def send(sock, text):\n")
  val () = $B.bput(b, "    data = text.encode()\n")
  val () = $B.bput(b, "    n = len(data)\n")
  val () = $B.bput(b, "    if n < 126: head = bytes([0x81, 0x80 | n])\n")
  val () = $B.bput(b, "    elif n < 65536: head = bytes([0x81, 0xfe]) + struct.pack('>H', n)\n")
  val () = $B.bput(b, "    else: head = bytes([0x81, 0xff]) + struct.pack('>Q', n)\n")
  val () = $B.bput(b, "    mask = os.urandom(4)\n")
  val () = $B.bput(b, "    masked = bytes(b ^ mask[i % 4] for i, b in enumerate(data))\n")
  val () = $B.bput(b, "    sock.sendall(head + mask + masked)\n")
  val () = $B.bput(b, "def receive(sock):\n")
  val () = $B.bput(b, "    message = b''\n")
  val () = $B.bput(b, "    while True:\n")
  val () = $B.bput(b, "        first, second = read_exact(sock, 2)\n")
  val () = $B.bput(b, "        n = second & 0x7f\n")
  val () = $B.bput(b, "        if n == 126: n = struct.unpack('>H', read_exact(sock, 2))[0]\n")
  val () = $B.bput(b, "        elif n == 127: n = struct.unpack('>Q', read_exact(sock, 8))[0]\n")
  val () = $B.bput(b, "        if len(message) + n > LIMIT: raise EOFError\n")
  val () = $B.bput(b, "        payload = read_exact(sock, n)\n")
  val () = $B.bput(b, "        kind, last = first & 0x0f, first & 0x80\n")
  val () = $B.bput(b, "        if kind == 8: raise EOFError\n")
  val () = $B.bput(b, "        if kind in (0, 1, 2): message += payload\n")
  val () = $B.bput(b, "        if last and kind != 9: return message.decode(errors='replace')\n")
  val () = $B.bput(b, "def handshake(sock, path):\n")
  val () = $B.bput(b, "    key = base64.b64encode(os.urandom(16)).decode()\n")
  val () = $B.bput(b, "    lines = ['GET %s HTTP/1.1' % path, 'Host: 127.0.0.1:%d' % port,\n")
  val () = $B.bput(b, "             'Upgrade: websocket', 'Connection: Upgrade',\n")
  val () = $B.bput(b, "             'Sec-WebSocket-Key: ' + key, 'Sec-WebSocket-Version: 13']\n")
  val () = $B.bput(b, "    sock.sendall(CRLF.join(l.encode() for l in lines) + CRLF + CRLF)\n")
  val () = $B.bput(b, "    reply = b''\n")
  val () = $B.bput(b, "    while CRLF + CRLF not in reply: reply += sock.recv(1)\n")
  val () = $B.bput(b, "def document(page):\n")
  val () = $B.bput(b, "    path = page['webSocketDebuggerUrl'].split(str(port), 1)[1]\n")
  val () = $B.bput(b, "    sock = socket.create_connection(('127.0.0.1', port), timeout=15)\n")
  val () = $B.bput(b, "    handshake(sock, path)\n")
  val () = $B.bput(b, "    call = {'expression': expression,\n")
  val () = $B.bput(b, "            'returnByValue': True}\n")
  val () = $B.bput(b, "    send(sock, json.dumps({'id': 1, 'method': 'Runtime.evaluate',\n")
  val () = $B.bput(b, "                           'params': call}))\n")
  val () = $B.bput(b, "    while True:\n")
  val () = $B.bput(b, "        answer = json.loads(receive(sock))\n")
  val () = $B.bput(b, "        if answer.get('id') == 1:\n")
  val () = $B.bput(b, "            sock.close()\n")
in end

(* the answer read as before pwa#335: a reply with no value raises KeyError; kept byte for byte for the old published forms (deprecated, android-smoke) *)
fn _smoke_head_a2_old_answer {n:nat | n + 140 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 140] $B.builder(m)): void = let
  val () = $B.bput(b, "            value = answer['result']['result']['value']\n")
  val () = $B.bput(b, "            return value if isinstance(value, str) else json.dumps(value)\n")
in end

(* the rest of the head after the answer is read (android-smoke) *)
fn _smoke_head_a2_post {n:nat | n + 700 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 700] $B.builder(m)): void = let
  val () = $B.bput(b, "kept = []\n")
  val () = $B.bput(b, "for page in pages:\n")
  val () = $B.bput(b, "    if page.get('webSocketDebuggerUrl') and (not plain or page.get('type') == 'page'):\n")
  val () = $B.bput(b, "        where = (page.get('type'), page.get('url'))\n")
  val () = $B.bput(b, "        head = '' if plain else '<!-- page: %s %s -->' % where + chr(10)\n")
  val () = $B.bput(b, "        kept.append(head + document(page) + chr(10))\n")
  val () = $B.bput(b, "        if plain: break\n")
  val () = $B.bput(b, "if not kept: raise SystemExit('DevTools lists no page')\n")
  val () = $B.bput(b, "open(out, 'w', encoding='utf-8').write(''.join(kept))\n")
  val () = $B.bput(b, "DOM\n")
  val () = $B.bput(b, "    echo \"DevTools did not answer\" > \"$dom_file\"\n")
  val () = $B.bput(b, "  }\n")
  val () = $B.bput(b, "  adb forward --remove \"tcp:$port\" || true\n")
  val () = $B.bput(b, "}\n")
  val () = $B.bput(b, "# Keeps the page's DOM in $OUT/dom.html: its outerHTML (android-smoke)\n")
  val () = $B.bput(b, "keep_dom() {\n")
  val () = $B.bput(b, "  devtools_eval 'document.documentElement.outerHTML' \"$OUT/dom.html\"\n")
  val () = $B.bput(b, "}\n")
in end

(* the answer named (android-smoke, pwa#335): a protocol error, an exception with its text and description, a result with no value with its type and description, and a value are each written as text, and nothing raises *)
fn _smoke_head_a2_named_answer {n:nat | n + 1400 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 1400] $B.builder(m)): void = let
  val () = $B.bput(b, "            return named(answer)\n")
  val () = $B.bput(b, "def named(answer):\n")
  val () = $B.bput(b, "    result = answer.get('result')\n")
  val () = $B.bput(b, "    if not isinstance(result, dict):\n")
  val () = $B.bput(b, "        if 'error' in answer: return 'DevTools answered with an error: ' + json.dumps(answer['error'])\n")
  val () = $B.bput(b, "        return 'DevTools answered with no result: ' + json.dumps(answer)\n")
  val () = $B.bput(b, "    details = result.get('exceptionDetails')\n")
  val () = $B.bput(b, "    if details is not None:\n")
  val () = $B.bput(b, "        thrown = details.get('exception') if isinstance(details, dict) else None\n")
  val () = $B.bput(b, "        text = details.get('text') if isinstance(details, dict) else None\n")
  val () = $B.bput(b, "        description = thrown.get('description') if isinstance(thrown, dict) else None\n")
  val () = $B.bput(b, "        return 'DevTools answered with an exception: text %s, description %s' % (json.dumps(text), json.dumps(description))\n")
  val () = $B.bput(b, "    inner = result.get('result')\n")
  val () = $B.bput(b, "    if not isinstance(inner, dict):\n")
  val () = $B.bput(b, "        return 'DevTools answered with no result object: ' + json.dumps(result)\n")
  val () = $B.bput(b, "    if 'value' not in inner:\n")
  val () = $B.bput(b, "        return 'DevTools answered with no value: type %s, description %s' % (json.dumps(inner.get('type')), json.dumps(inner.get('description')))\n")
  val () = $B.bput(b, "    value = inner['value']\n")
  val () = $B.bput(b, "    return value if isinstance(value, str) else json.dumps(value)\n")
in end

(* the rest of the head: the broadcast queue drains, then the app is installed *)
fn _smoke_head_a2 {n:nat | n + 4677 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 4677] $B.builder(m)): void = let
  val () = _smoke_head_a2_pre(b)
  val () = _smoke_head_a2_old_answer(b)
in _smoke_head_a2_post(b) end

(* the same head with the answer named (android-smoke, pwa#335) *)
fn _smoke_head_a2_named {n:nat | n + 5800 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 5800] $B.builder(m)): void = let
  val () = _smoke_head_a2_pre(b)
  val () = _smoke_head_a2_named_answer(b)
in _smoke_head_a2_post(b) end

(* shown() asking the page over DevTools (android-smoke, pwa#201) *)
fn _smoke_shown_devtools {n:nat | n + 920 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 920] $B.builder(m)): void = let
  val () = $B.bput(b, "# The page's own answer: visible, with the text (android-smoke, pwa#201)\n")
  val () = $B.bput(b, "SHOWN='document.visibilityState === \"visible\" && document.body !== null && document.body.innerText.indexOf(@TEXT@) >= 0'\n")
  val () = $B.bput(b, "# Waits up to two minutes (SMOKE_WAIT_S) for $1 on the screen: found is 1 once\n")
  val () = $B.bput(b, "# the page says so; else ui.xml and the DOM are kept (the WebView's tree stays partial)\n")
  val () = $B.bput(b, "shown() {\n")
  val () = $B.bput(b, "  found=0\n")
  val () = $B.bput(b, "  polls=0\n")
  val () = $B.bput(b, "  last_poll=never\n")
  val () = $B.bput(b, "  last_answer=\n")
  val () = $B.bput(b, "  started=$(date +%s)\n")
  val () = $B.bput(b, "  while [ $polls -lt 60 ] && [ $(( $(date +%s) - started )) -lt \"${SMOKE_WAIT_S:-120}\" ]; do\n")
  val () = $B.bput(b, "    sleep 2\n")
  val () = $B.bput(b, "    polls=$((polls + 1))\n")
  val () = $B.bput(b, "    last_poll=$(date +%T)\n")
  val () = $B.bput(b, "    devtools_eval \"$SHOWN\" \"$OUT/shown-answer.txt\" plain\n")
  val () = $B.bput(b, "    last_answer=$(head -c 200 \"$OUT/shown-answer.txt\")\n")
  val () = $B.bput(b, "    if [ \"$last_answer\" = true ]; then found=1; return 0; fi\n")
  val () = $B.bput(b, "  done\n")
  val () = $B.bput(b, "  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 && adb shell cat /sdcard/ui.xml > \"$OUT/ui.xml\" || true\n")
  val () = $B.bput(b, "  keep_dom\n")
  val () = $B.bput(b, "}\n")
in end

(* the smoke test script from shown() to the font scale, shared by every form (android-smoke) *)
fn _smoke_head_b {n:nat | n + 3420 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 3420] $B.builder(m)): void = let
  val () = $B.bput(b, "# How many of the activity's log lines (tag BatsFiles) hold $1\n")
  val () = $B.bput(b, "logged() {\n")
  val () = $B.bput(b, "  adb logcat -d -s BatsFiles:I | grep -cF \"$1\" || true\n")
  val () = $B.bput(b, "}\n")
  val () = $B.bput(b, "failed=0\n")
  val () = $B.bput(b, "fail() {\n")
  val () = $B.bput(b, "  echo \"$1\"; failed=1\n")
  val () = $B.bput(b, "}\n")
  val () = $B.bput(b, "adb shell monkey -p \"$APP_ID\" -c android.intent.category.LAUNCHER 1 >/dev/null\n")
  val () = $B.bput(b, "shown \"$TEXT\"\n")
  val () = $B.bput(b, "# A volume key is offered to the page first (the activity logs whether\n")
  val () = $B.bput(b, "# the page took it); it must reach the page, and not crash the app\n")
  val () = $B.bput(b, "if [ $found = 1 ]; then\n")
  val () = $B.bput(b, "  adb shell input keyevent KEYCODE_VOLUME_DOWN\n")
  val () = $B.bput(b, "  volume=0\n")
  val () = $B.bput(b, "  for _ in $(seq 10); do\n")
  val () = $B.bput(b, "    sleep 1\n")
  val () = $B.bput(b, "    if [ \"$(logged \"volume key: the page\")\" -gt 0 ]; then volume=1; break; fi\n")
  val () = $B.bput(b, "  done\n")
  val () = $B.bput(b, "  if [ $volume = 0 ]; then fail \"A volume key never reached the page\"; fi\n")
  val () = $B.bput(b, "fi\n")
  val () = $B.bput(b, "# Waits up to two minutes until the activity has handed $1 files to the\n")
  val () = $B.bput(b, "# page since $2 were, then five seconds for any more; fails unless $1\n")
  val () = $B.bput(b, "# were, saying $3\n")
  val () = $B.bput(b, "handed() {\n")
  val () = $B.bput(b, "  for _ in $(seq 60); do\n")
  val () = $B.bput(b, "    if [ $(( $(logged \"handed to the page\") - $2 )) -ge \"$1\" ]; then break; fi\n")
  val () = $B.bput(b, "    sleep 2\n")
  val () = $B.bput(b, "  done\n")
  val () = $B.bput(b, "  sleep 5\n")
  val () = $B.bput(b, "  n=$(( $(logged \"handed to the page\") - $2 ))\n")
  val () = $B.bput(b, "  if [ \"$n\" != \"$1\" ]; then fail \"$3: the activity handed $n files to the page, not $1\"; fi\n")
  val () = $B.bput(b, "}\n")
  val () = $B.bput(b, "# The file is put in the app's cache (adb as root, on an emulator) and\n")
  val () = $B.bput(b, "# handed to the app as another app would, each time to be handed to\n")
  val () = $B.bput(b, "# the page once (bats-lang/quire#247)\n")
  val () = $B.bput(b, "if [ $found = 1 ] && [ $# -ge 6 ]; then\n")
  val () = $B.bput(b, "  TEXT=$6\n")
  val () = $B.bput(b, "  DEST=\"/data/data/$APP_ID/cache/smoke-share\"\n")
  val () = $B.bput(b, "  adb root >/dev/null\n")
  val () = $B.bput(b, "  adb wait-for-device\n")
  val () = $B.bput(b, "  adb push \"$4\" /data/local/tmp/smoke-share >/dev/null\n")
  val () = $B.bput(b, "  OWNER=$(adb shell stat -c %u \"/data/data/$APP_ID\" | tr -d '\\r')\n")
  val () = $B.bput(b, "  adb shell \"cp /data/local/tmp/smoke-share $DEST && chown $OWNER:$OWNER $DEST && restorecon $DEST\"\n")
  val () = $B.bput(b, "  # Started anew with the file, as a file manager opens it: one\n")
  val () = $B.bput(b, "  # hand-over, and one copy of the file in the cache\n")
  val () = $B.bput(b, "  adb shell am force-stop \"$APP_ID\"\n")
  val () = $B.bput(b, "  start=$(logged \"handed to the page\")\n")
  val () = $B.bput(b, "  adb shell am start -W -a android.intent.action.VIEW -d \"file://$DEST\" -t \"$5\" -n \"$APP_ID/.MainActivity\" >/dev/null\n")
  val () = $B.bput(b, "  shown \"$TEXT\"\n")
  val () = $B.bput(b, "fi\n")
  val () = $B.bput(b, "if [ $found = 1 ] && [ $# -ge 6 ]; then\n")
  val () = $B.bput(b, "  handed 1 \"$start\" \"Started with the file\"\n")
  val () = $B.bput(b, "  copies=$(adb shell ls \"/data/data/$APP_ID/cache/incoming\" | wc -l)\n")
  val () = $B.bput(b, "  if [ \"$copies\" -ne 1 ]; then fail \"Started with the file, the app copied it $copies times\"; fi\n")
  val () = $B.bput(b, "  # Turned, then recreated (by a font scale, which Capacitor's activity\n")
  val () = $B.bput(b, "  # does not take itself): the file it was started with is not handed\n")
  val () = $B.bput(b, "  # over again\n")
  val () = $B.bput(b, "  recreated=$(logged \"recreated\")\n")
  val () = $B.bput(b, "  adb shell settings put system accelerometer_rotation 0\n")
  val () = $B.bput(b, "  adb shell settings put system user_rotation 1\n")
  val () = $B.bput(b, "  sleep 5\n")
  val () = $B.bput(b, "  adb shell settings put system font_scale 1.15\n")
  val () = $B.bput(b, "  for _ in $(seq 30); do\n")
  val () = $B.bput(b, "    sleep 1\n")
  val () = $B.bput(b, "    if [ \"$(logged \"recreated\")\" -gt \"$recreated\" ]; then break; fi\n")
  val () = $B.bput(b, "  done\n")
  val () = $B.bput(b, "  if [ \"$(logged \"recreated\")\" -le \"$recreated\" ]; then fail \"The activity was never recreated\"; fi\n")
  val () = $B.bput(b, "  shown \"$TEXT\"\n")
  val () = $B.bput(b, "  handed 1 \"$start\" \"Turned and recreated\"\n")
  val () = $B.bput(b, "  adb shell settings put system font_scale 1.0\n")
  val () = $B.bput(b, "  adb shell settings put system user_rotation 0\n")
  val () = $B.bput(b, "  shown \"$TEXT\"\n")
  val () = $B.bput(b, "  # While it is open, opened with the file and shared it: each once\n")
  val () = $B.bput(b, "  adb shell am start -a android.intent.action.VIEW -d \"file://$DEST\" -t \"$5\" -n \"$APP_ID/.MainActivity\" >/dev/null\n")
  val () = $B.bput(b, "  handed 2 \"$start\" \"Opened with the file while open\"\n")
  val () = $B.bput(b, "  adb shell am start -a android.intent.action.SEND -t \"$5\" --eu android.intent.extra.STREAM \"file://$DEST\" -n \"$APP_ID/.MainActivity\" >/dev/null\n")
  val () = $B.bput(b, "  handed 3 \"$start\" \"Shared the file while open\"\n")
  val () = $B.bput(b, "fi\n")
in end

(* the font scale step of the smoke test script (android-smoke, pwa#154) *)
fn _smoke_font_scale {n:nat | n + 3330 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 3330] $B.builder(m)): void = let
  val () = $B.bput(b, "# The text's size and place on the page, read as the page lays it out (a\n")
  val () = $B.bput(b, "# line box of the text, the window's and the page's width), for the font\n")
  val () = $B.bput(b, "# scale check (android-smoke)\n")
  val () = $B.bput(b, "PROBE=$(cat <<'JS'\n")
  val () = $B.bput(b, "(function (needle) {\n")
  val () = $B.bput(b, "  var line = 0, left = 0, right = 0, node;\n")
  val () = $B.bput(b, "  var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);\n")
  val () = $B.bput(b, "  while ((node = walker.nextNode())) {\n")
  val () = $B.bput(b, "    var at = node.nodeValue.indexOf(needle);\n")
  val () = $B.bput(b, "    if (at >= 0) {\n")
  val () = $B.bput(b, "      var range = document.createRange();\n")
  val () = $B.bput(b, "      range.setStart(node, at);\n")
  val () = $B.bput(b, "      range.setEnd(node, at + needle.length);\n")
  val () = $B.bput(b, "      var rects = range.getClientRects();\n")
  val () = $B.bput(b, "      if (rects.length > 0) {\n")
  val () = $B.bput(b, "        line = rects[0].height;\n")
  val () = $B.bput(b, "        left = rects[0].left;\n")
  val () = $B.bput(b, "        right = rects[rects.length - 1].right;\n")
  val () = $B.bput(b, "      }\n")
  val () = $B.bput(b, "      break;\n")
  val () = $B.bput(b, "    }\n")
  val () = $B.bput(b, "  }\n")
  val () = $B.bput(b, "  return JSON.stringify({line: line, left: left, right: right,\n")
  val () = $B.bput(b, "    width: window.innerWidth, scrollWidth: document.documentElement.scrollWidth});\n")
  val () = $B.bput(b, "})(@TEXT@)\n")
  val () = $B.bput(b, "JS\n")
  val () = $B.bput(b, ")\n")
  val () = $B.bput(b, "# Whether the text of file $2 (the probe at font scale $3) is the text of\n")
  val () = $B.bput(b, "# file $1 (at scale 1.0) as the system scale makes it: its line about $3 times\n")
  val () = $B.bput(b, "# as high, inside the window, the page no wider than the window. Prints why not.\n")
  val () = $B.bput(b, "font_scaled() {\n")
  val () = $B.bput(b, "  python3 -I - \"$1\" \"$2\" \"$3\" <<'CHECK'\n")
  val () = $B.bput(b, "import json, sys\n")
  val () = $B.bput(b, "try:\n")
  val () = $B.bput(b, "    base = json.load(open(sys.argv[1]))\n")
  val () = $B.bput(b, "    now = json.load(open(sys.argv[2]))\n")
  val () = $B.bput(b, "    scale = float(sys.argv[3])\n")
  val () = $B.bput(b, "except (OSError, ValueError):\n")
  val () = $B.bput(b, "    raise SystemExit('DevTools did not answer')\n")
  val () = $B.bput(b, "if not base['line'] or not now['line']:\n")
  val () = $B.bput(b, "    raise SystemExit('the text is not on the page')\n")
  val () = $B.bput(b, "ratio = now['line'] / base['line']\n")
  val () = $B.bput(b, "if not scale * 0.9 <= ratio <= scale * 1.1:\n")
  val () = $B.bput(b, "    raise SystemExit('its line is %.2f times as high as at 1.0 (%s px, then %s px), not about %s times' % (ratio, base['line'], now['line'], scale))\n")
  val () = $B.bput(b, "if now['scrollWidth'] > now['width'] + 1:\n")
  val () = $B.bput(b, "    raise SystemExit('the page is %s px wide in a window of %s px' % (now['scrollWidth'], now['width']))\n")
  val () = $B.bput(b, "if now['left'] < -1 or now['right'] > now['width'] + 1:\n")
  val () = $B.bput(b, "    raise SystemExit('the text spans %s to %s px in a window of %s px' % (now['left'], now['right'], now['width']))\n")
  val () = $B.bput(b, "print('ratio %.2f (line %s px, then %s px), the text spans %s to %s px of %s' % (ratio, base['line'], now['line'], now['left'], now['right'], now['width']))\n")
  val () = $B.bput(b, "CHECK\n")
  val () = $B.bput(b, "}\n")
  val () = $B.bput(b, "# The system font scale (android-smoke, pwa#154): the shell sets no\n")
  val () = $B.bput(b, "# textZoom, so the scale reaches the page. At 1.3 and 2.0 the text is\n")
  val () = $B.bput(b, "# about that many times as high as at 1.0 and still fits the window\n")
  val () = $B.bput(b, "if [ $found = 1 ]; then\n")
  val () = $B.bput(b, "  adb shell settings put system font_scale 1.0\n")
  val () = $B.bput(b, "  ok=0\n")
  val () = $B.bput(b, "  for _ in $(seq 15); do\n")
  val () = $B.bput(b, "    sleep 2\n")
  val () = $B.bput(b, "    devtools_eval \"$PROBE\" \"$OUT/font-1.0.json\" plain\n")
  val () = $B.bput(b, "    if grep -q '\"line\":[1-9]' \"$OUT/font-1.0.json\"; then ok=1; break; fi\n")
  val () = $B.bput(b, "  done\n")
  val () = $B.bput(b, "  if [ $ok = 0 ]; then\n")
  val () = $B.bput(b, "    fail \"Font scale 1.0: the text was never on the page\"\n")
  val () = $B.bput(b, "  else\n")
  val () = $B.bput(b, "    for scale in 1.3 2.0; do\n")
  val () = $B.bput(b, "      adb shell settings put system font_scale \"$scale\"\n")
  val () = $B.bput(b, "      ok=0\n")
  val () = $B.bput(b, "      reason=\"the text was never on the page\"\n")
  val () = $B.bput(b, "      for _ in $(seq 15); do\n")
  val () = $B.bput(b, "        sleep 2\n")
  val () = $B.bput(b, "        devtools_eval \"$PROBE\" \"$OUT/font-$scale.json\" plain\n")
  val () = $B.bput(b, "        if reason=$(font_scaled \"$OUT/font-1.0.json\" \"$OUT/font-$scale.json\" \"$scale\" 2>&1); then ok=1; break; fi\n")
  val () = $B.bput(b, "      done\n")
  val () = $B.bput(b, "      if [ $ok = 1 ]; then echo \"Font scale $scale: $reason\"; else fail \"Font scale $scale: $reason\"; fi\n")
  val () = $B.bput(b, "    done\n")
  val () = $B.bput(b, "  fi\n")
  val () = $B.bput(b, "  adb shell settings put system font_scale 1.0\n")
  val () = $B.bput(b, "fi\n")
in end

(* the probes step of the newest form: a long press and taps at the points the app's probes name (android-smoke, pwa#205) *)
fn _smoke_probes {n:nat | n + 2560 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 2560] $B.builder(m)): void = let
  val () = $B.bput(b, "# The app's probes, files next to this script, each a JavaScript expression the\n")
  val () = $B.bput(b, "# page answers over DevTools (android-smoke, pwa#205). An app with none gets none of this.\n")
  val () = $B.bput(b, "HERE=$(cd \"$(dirname \"$0\")\" && pwd)\n")
  val () = $B.bput(b, "# Whether $1 is a coordinate in device pixels\n")
  val () = $B.bput(b, "is_pixel() {\n")
  val () = $B.bput(b, "  printf '%s\\n' \"$1\" | grep -Eq '^[0-9]+(\\.[0-9]+)?$'\n")
  val () = $B.bput(b, "}\n")
  val () = $B.bput(b, "if [ $found = 1 ] && { [ -f \"$HERE/smoke-select-point.js\" ] || [ -f \"$HERE/smoke-tap-points.js\" ] || [ -f \"$HERE/smoke-tap-result.js\" ]; }; then\n")
  val () = $B.bput(b, "  shown \"$TEXT\"\n")
  val () = $B.bput(b, "fi\n")
  val () = $B.bput(b, "# A long press (a real one, in the real WebView) at the point <x> <y> the probe\n")
  val () = $B.bput(b, "# smoke-select-point.js answers, to see the selection the app draws\n")
  val () = $B.bput(b, "if [ $found = 1 ] && [ -f \"$HERE/smoke-select-point.js\" ]; then\n")
  val () = $B.bput(b, "  devtools_eval \"$(cat \"$HERE/smoke-select-point.js\")\" \"$OUT/select-point.txt\" plain\n")
  val () = $B.bput(b, "  read -r px py extra < \"$OUT/select-point.txt\" || true\n")
  val () = $B.bput(b, "  if is_pixel \"$px\" && is_pixel \"$py\" && [ -z \"$extra\" ]; then\n")
  val () = $B.bput(b, "    adb shell input swipe \"${px%%.*}\" \"${py%%.*}\" \"${px%%.*}\" \"${py%%.*}\" 1000\n")
  val () = $B.bput(b, "    sleep 1\n")
  val () = $B.bput(b, "  else\n")
  val () = $B.bput(b, "    fail \"Long press: smoke-select-point.js answered '$(head -c 200 \"$OUT/select-point.txt\")', not x and y in device pixels\"\n")
  val () = $B.bput(b, "  fi\n")
  val () = $B.bput(b, "fi\n")
  val () = $B.bput(b, "# A tap at the centre of each button the probe smoke-tap-points.js names (lines\n")
  val () = $B.bput(b, "# <name> <x> <y>), then the page's answer smoke-tap-result.js: true when it saw a\n")
  val () = $B.bput(b, "# click on every one, else the names it missed\n")
  val () = $B.bput(b, "if [ $found = 1 ] && { [ -f \"$HERE/smoke-tap-points.js\" ] || [ -f \"$HERE/smoke-tap-result.js\" ]; }; then\n")
  val () = $B.bput(b, "  if [ ! -f \"$HERE/smoke-tap-points.js\" ] || [ ! -f \"$HERE/smoke-tap-result.js\" ]; then\n")
  val () = $B.bput(b, "    fail \"Taps: smoke-tap-points.js and smoke-tap-result.js go together, and one is missing\"\n")
  val () = $B.bput(b, "  else\n")
  val () = $B.bput(b, "    devtools_eval \"$(cat \"$HERE/smoke-tap-points.js\")\" \"$OUT/tap-points.txt\" plain\n")
  val () = $B.bput(b, "    taps=0\n")
  val () = $B.bput(b, "    while read -r name px py extra; do\n")
  val () = $B.bput(b, "      [ -n \"$name\" ] || continue\n")
  val () = $B.bput(b, "      if is_pixel \"$px\" && is_pixel \"$py\" && [ -z \"$extra\" ]; then\n")
  val () = $B.bput(b, "        adb shell -n input tap \"${px%%.*}\" \"${py%%.*}\"\n")
  val () = $B.bput(b, "        taps=$((taps + 1))\n")
  val () = $B.bput(b, "        sleep 1\n")
  val () = $B.bput(b, "      else\n")
  val () = $B.bput(b, "        fail \"Taps: smoke-tap-points.js answered the line '$name $px $py $extra', not a name and x and y in device pixels\"\n")
  val () = $B.bput(b, "      fi\n")
  val () = $B.bput(b, "    done < \"$OUT/tap-points.txt\"\n")
  val () = $B.bput(b, "    if [ $taps = 0 ]; then\n")
  val () = $B.bput(b, "      fail \"Taps: smoke-tap-points.js named no button ('$(head -c 200 \"$OUT/tap-points.txt\")')\"\n")
  val () = $B.bput(b, "    else\n")
  val () = $B.bput(b, "      devtools_eval \"$(cat \"$HERE/smoke-tap-result.js\")\" \"$OUT/tap-result.txt\" plain\n")
  val () = $B.bput(b, "      if [ \"$(head -c 200 \"$OUT/tap-result.txt\")\" != true ]; then\n")
  val () = $B.bput(b, "        fail \"Taps: the page saw no click on: $(head -c 200 \"$OUT/tap-result.txt\" | tr '\\n' ' ')\"\n")
  val () = $B.bput(b, "      fi\n")
  val () = $B.bput(b, "    fi\n")
  val () = $B.bput(b, "  fi\n")
  val () = $B.bput(b, "fi\n")
in end

(* the probes step of the form with the font scales: an app setup probe once, then at each scale a readiness wait, a long press, taps and the result (android-smoke, pwa#267) *)
fn _smoke_probes_scaled {n:nat | n + 4600 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 4600] $B.builder(m)): void = let
  val () = $B.bput(b, "# The app's probes, files next to this script, each a JavaScript expression the\n")
  val () = $B.bput(b, "# page answers over DevTools (android-smoke, pwa#267). An app with none gets none of this.\n")
  val () = $B.bput(b, "# smoke-open.js runs once; then at each font scale smoke-ready.js is polled until it\n")
  val () = $B.bput(b, "# answers true, before the long press, the taps and their result\n")
  val () = $B.bput(b, "HERE=$(cd \"$(dirname \"$0\")\" && pwd)\n")
  val () = $B.bput(b, "# Whether $1 is a coordinate in device pixels\n")
  val () = $B.bput(b, "is_pixel() {\n")
  val () = $B.bput(b, "  printf '%s\\n' \"$1\" | grep -Eq '^[0-9]+(\\.[0-9]+)?$'\n")
  val () = $B.bput(b, "}\n")
  val () = $B.bput(b, "# Waits (60 polls or SMOKE_WAIT_S seconds, as shown() does) until smoke-ready.js\n")
  val () = $B.bput(b, "# answers true at font scale $1; fails naming the step when it never does\n")
  val () = $B.bput(b, "ready() {\n")
  val () = $B.bput(b, "  [ -f \"$HERE/smoke-ready.js\" ] || return 0\n")
  val () = $B.bput(b, "  r_polls=0\n")
  val () = $B.bput(b, "  r_answer=\n")
  val () = $B.bput(b, "  r_started=$(date +%s)\n")
  val () = $B.bput(b, "  while [ $r_polls -lt 60 ] && [ $(( $(date +%s) - r_started )) -lt \"${SMOKE_WAIT_S:-120}\" ]; do\n")
  val () = $B.bput(b, "    sleep 2\n")
  val () = $B.bput(b, "    r_polls=$((r_polls + 1))\n")
  val () = $B.bput(b, "    devtools_eval \"$(cat \"$HERE/smoke-ready.js\")\" \"$OUT/ready-answer.txt\" plain\n")
  val () = $B.bput(b, "    r_answer=$(head -c 200 \"$OUT/ready-answer.txt\")\n")
  val () = $B.bput(b, "    if [ \"$r_answer\" = true ]; then return 0; fi\n")
  val () = $B.bput(b, "  done\n")
  val () = $B.bput(b, "  fail \"Ready: smoke-ready.js never answered true at font scale $1 ($r_polls polls, the last answered '$r_answer')\"\n")
  val () = $B.bput(b, "  return 1\n")
  val () = $B.bput(b, "}\n")
  val () = $B.bput(b, "if [ $found = 1 ] && { [ -f \"$HERE/smoke-open.js\" ] || [ -f \"$HERE/smoke-ready.js\" ] || [ -f \"$HERE/smoke-select-point.js\" ] || [ -f \"$HERE/smoke-tap-points.js\" ] || [ -f \"$HERE/smoke-tap-result.js\" ]; }; then\n")
  val () = $B.bput(b, "  if [ -f \"$HERE/smoke-open.js\" ]; then\n")
  val () = $B.bput(b, "    devtools_eval \"$(cat \"$HERE/smoke-open.js\")\" \"$OUT/open-answer.txt\" plain\n")
  val () = $B.bput(b, "    if [ \"$(head -c 200 \"$OUT/open-answer.txt\")\" = 'DevTools did not answer' ]; then fail \"Setup: smoke-open.js was not answered\"; fi\n")
  val () = $B.bput(b, "  fi\n")
  val () = $B.bput(b, "  for scale in 1.0 2.0; do\n")
  val () = $B.bput(b, "    adb shell settings put system font_scale \"$scale\"\n")
  val () = $B.bput(b, "    if ready \"$scale\"; then\n")
  val () = $B.bput(b, "      # A long press (a real one, in the real WebView) at the point <x> <y> the probe\n")
  val () = $B.bput(b, "      # smoke-select-point.js answers, to see the selection the app draws\n")
  val () = $B.bput(b, "      if [ -f \"$HERE/smoke-select-point.js\" ]; then\n")
  val () = $B.bput(b, "        devtools_eval \"$(cat \"$HERE/smoke-select-point.js\")\" \"$OUT/select-point-$scale.txt\" plain\n")
  val () = $B.bput(b, "        read -r px py extra < \"$OUT/select-point-$scale.txt\" || true\n")
  val () = $B.bput(b, "        if is_pixel \"$px\" && is_pixel \"$py\" && [ -z \"$extra\" ]; then\n")
  val () = $B.bput(b, "          adb shell input swipe \"${px%%.*}\" \"${py%%.*}\" \"${px%%.*}\" \"${py%%.*}\" 1000\n")
  val () = $B.bput(b, "          sleep 1\n")
  val () = $B.bput(b, "        else\n")
  val () = $B.bput(b, "          fail \"Long press: font scale $scale: smoke-select-point.js answered '$(head -c 200 \"$OUT/select-point-$scale.txt\")', not x and y in device pixels\"\n")
  val () = $B.bput(b, "        fi\n")
  val () = $B.bput(b, "      fi\n")
  val () = $B.bput(b, "      # A tap at the centre of each button the probe smoke-tap-points.js names (lines\n")
  val () = $B.bput(b, "      # <name> <x> <y>), then the page's answer smoke-tap-result.js: true when it saw a\n")
  val () = $B.bput(b, "      # click on every one, else the names it missed\n")
  val () = $B.bput(b, "      if [ -f \"$HERE/smoke-tap-points.js\" ] || [ -f \"$HERE/smoke-tap-result.js\" ]; then\n")
  val () = $B.bput(b, "        if [ ! -f \"$HERE/smoke-tap-points.js\" ] || [ ! -f \"$HERE/smoke-tap-result.js\" ]; then\n")
  val () = $B.bput(b, "          fail \"Taps: font scale $scale: smoke-tap-points.js and smoke-tap-result.js go together, and one is missing\"\n")
  val () = $B.bput(b, "        else\n")
  val () = $B.bput(b, "          devtools_eval \"$(cat \"$HERE/smoke-tap-points.js\")\" \"$OUT/tap-points-$scale.txt\" plain\n")
  val () = $B.bput(b, "          taps=0\n")
  val () = $B.bput(b, "          while read -r name px py extra; do\n")
  val () = $B.bput(b, "            [ -n \"$name\" ] || continue\n")
  val () = $B.bput(b, "            if is_pixel \"$px\" && is_pixel \"$py\" && [ -z \"$extra\" ]; then\n")
  val () = $B.bput(b, "              adb shell -n input tap \"${px%%.*}\" \"${py%%.*}\"\n")
  val () = $B.bput(b, "              taps=$((taps + 1))\n")
  val () = $B.bput(b, "              sleep 1\n")
  val () = $B.bput(b, "            else\n")
  val () = $B.bput(b, "              fail \"Taps: font scale $scale: smoke-tap-points.js answered the line '$name $px $py $extra', not a name and x and y in device pixels\"\n")
  val () = $B.bput(b, "            fi\n")
  val () = $B.bput(b, "          done < \"$OUT/tap-points-$scale.txt\"\n")
  val () = $B.bput(b, "          if [ $taps = 0 ]; then\n")
  val () = $B.bput(b, "            fail \"Taps: font scale $scale: smoke-tap-points.js named no button ('$(head -c 200 \"$OUT/tap-points-$scale.txt\")')\"\n")
  val () = $B.bput(b, "          else\n")
  val () = $B.bput(b, "            devtools_eval \"$(cat \"$HERE/smoke-tap-result.js\")\" \"$OUT/tap-result-$scale.txt\" plain\n")
  val () = $B.bput(b, "            if [ \"$(head -c 200 \"$OUT/tap-result-$scale.txt\")\" != true ]; then\n")
  val () = $B.bput(b, "              fail \"Taps: font scale $scale: the page saw no click on: $(head -c 200 \"$OUT/tap-result-$scale.txt\" | tr '\\n' ' ')\"\n")
  val () = $B.bput(b, "            fi\n")
  val () = $B.bput(b, "          fi\n")
  val () = $B.bput(b, "        fi\n")
  val () = $B.bput(b, "      fi\n")
  val () = $B.bput(b, "    fi\n")
  val () = $B.bput(b, "  done\n")
  val () = $B.bput(b, "  adb shell settings put system font_scale 1.0\n")
  val () = $B.bput(b, "fi\n")
in end

(* _smoke_probes_scaled with the lines of pwa#313 (android-smoke): the long press, each tap and the page's answer are printed, so the log shows them. Its text is longer, so it fills 4588 of its bound 4600, in two pieces: the newest form adds a line between them (pwa#425). The old failure lines are unchanged. *)
(* the first piece: up to the line that says smoke-ready.js never answered true *)
fn _smoke_probes_scaled_ready {n:nat | n + 1260 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 1260] $B.builder(m)): void = let
  val () = $B.bput(b, "# The app's probes, files next to this script, each a JavaScript expression the\n")
  val () = $B.bput(b, "# page answers over DevTools (android-smoke, pwa#267). An app with none gets none of this.\n")
  val () = $B.bput(b, "# smoke-open.js runs once; then at each font scale smoke-ready.js is polled until it\n")
  val () = $B.bput(b, "# answers true, before the long press, the taps and their result. The long press, each\n")
  val () = $B.bput(b, "# tap and the page's answer are printed as Probe lines (pwa#313)\n")
  val () = $B.bput(b, "HERE=$(cd \"$(dirname \"$0\")\" && pwd)\n")
  val () = $B.bput(b, "# Whether $1 is a coordinate in device pixels\n")
  val () = $B.bput(b, "is_pixel() {\n")
  val () = $B.bput(b, "  printf '%s\\n' \"$1\" | grep -Eq '^[0-9]+(\\.[0-9]+)?$'\n")
  val () = $B.bput(b, "}\n")
  val () = $B.bput(b, "# Waits (60 polls or SMOKE_WAIT_S seconds, as shown() does) until smoke-ready.js\n")
  val () = $B.bput(b, "# answers true at font scale $1; fails naming the step when it never does\n")
  val () = $B.bput(b, "ready() {\n")
  val () = $B.bput(b, "  [ -f \"$HERE/smoke-ready.js\" ] || return 0\n")
  val () = $B.bput(b, "  r_polls=0\n")
  val () = $B.bput(b, "  r_answer=\n")
  val () = $B.bput(b, "  r_started=$(date +%s)\n")
  val () = $B.bput(b, "  while [ $r_polls -lt 60 ] && [ $(( $(date +%s) - r_started )) -lt \"${SMOKE_WAIT_S:-120}\" ]; do\n")
  val () = $B.bput(b, "    sleep 2\n")
  val () = $B.bput(b, "    r_polls=$((r_polls + 1))\n")
  val () = $B.bput(b, "    devtools_eval \"$(cat \"$HERE/smoke-ready.js\")\" \"$OUT/ready-answer.txt\" plain\n")
  val () = $B.bput(b, "    r_answer=$(head -c 200 \"$OUT/ready-answer.txt\")\n")
  val () = $B.bput(b, "    if [ \"$r_answer\" = true ]; then return 0; fi\n")
  val () = $B.bput(b, "  done\n")
  val () = $B.bput(b, "  fail \"Ready: smoke-ready.js never answered true at font scale $1 ($r_polls polls, the last answered '$r_answer')\"\n")
in end

(* the second piece: the end of ready(), then the probes *)
fn _smoke_probes_scaled_after {n:nat | n + 3335 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 3335] $B.builder(m)): void = let
  val () = $B.bput(b, "  return 1\n")
  val () = $B.bput(b, "}\n")
  val () = $B.bput(b, "if [ $found = 1 ] && { [ -f \"$HERE/smoke-open.js\" ] || [ -f \"$HERE/smoke-ready.js\" ] || [ -f \"$HERE/smoke-select-point.js\" ] || [ -f \"$HERE/smoke-tap-points.js\" ] || [ -f \"$HERE/smoke-tap-result.js\" ]; }; then\n")
  val () = $B.bput(b, "  if [ -f \"$HERE/smoke-open.js\" ]; then\n")
  val () = $B.bput(b, "    devtools_eval \"$(cat \"$HERE/smoke-open.js\")\" \"$OUT/open-answer.txt\" plain\n")
  val () = $B.bput(b, "    if [ \"$(head -c 200 \"$OUT/open-answer.txt\")\" = 'DevTools did not answer' ]; then fail \"Setup: smoke-open.js was not answered\"; fi\n")
  val () = $B.bput(b, "  fi\n")
  val () = $B.bput(b, "  for scale in 1.0 2.0; do\n")
  val () = $B.bput(b, "    adb shell settings put system font_scale \"$scale\"\n")
  val () = $B.bput(b, "    if ready \"$scale\"; then\n")
  val () = $B.bput(b, "      # A long press (a real one, in the real WebView) at the point <x> <y> the probe\n")
  val () = $B.bput(b, "      # smoke-select-point.js answers, to see the selection the app draws\n")
  val () = $B.bput(b, "      if [ -f \"$HERE/smoke-select-point.js\" ]; then\n")
  val () = $B.bput(b, "        devtools_eval \"$(cat \"$HERE/smoke-select-point.js\")\" \"$OUT/select-point-$scale.txt\" plain\n")
  val () = $B.bput(b, "        read -r px py extra < \"$OUT/select-point-$scale.txt\" || true\n")
  val () = $B.bput(b, "        if is_pixel \"$px\" && is_pixel \"$py\" && [ -z \"$extra\" ]; then\n")
  val () = $B.bput(b, "          adb shell input swipe \"${px%%.*}\" \"${py%%.*}\" \"${px%%.*}\" \"${py%%.*}\" 1000\n")
  val () = $B.bput(b, "          echo \"Probe long press: font scale $scale at $px $py\"\n")
  val () = $B.bput(b, "          sleep 1\n")
  val () = $B.bput(b, "        else\n")
  val () = $B.bput(b, "          fail \"Long press: font scale $scale: smoke-select-point.js answered '$(head -c 200 \"$OUT/select-point-$scale.txt\")', not x and y in device pixels\"\n")
  val () = $B.bput(b, "        fi\n")
  val () = $B.bput(b, "      fi\n")
  val () = $B.bput(b, "      # A tap at the centre of each button the probe smoke-tap-points.js names (lines\n")
  val () = $B.bput(b, "      # <name> <x> <y>), then the page's answer smoke-tap-result.js: true when it saw a\n")
  val () = $B.bput(b, "      # click on every one, else the names it missed\n")
  val () = $B.bput(b, "      if [ -f \"$HERE/smoke-tap-points.js\" ] || [ -f \"$HERE/smoke-tap-result.js\" ]; then\n")
  val () = $B.bput(b, "        if [ ! -f \"$HERE/smoke-tap-points.js\" ] || [ ! -f \"$HERE/smoke-tap-result.js\" ]; then\n")
  val () = $B.bput(b, "          fail \"Taps: font scale $scale: smoke-tap-points.js and smoke-tap-result.js go together, and one is missing\"\n")
  val () = $B.bput(b, "        else\n")
  val () = $B.bput(b, "          devtools_eval \"$(cat \"$HERE/smoke-tap-points.js\")\" \"$OUT/tap-points-$scale.txt\" plain\n")
  val () = $B.bput(b, "          taps=0\n")
  val () = $B.bput(b, "          while read -r name px py extra; do\n")
  val () = $B.bput(b, "            [ -n \"$name\" ] || continue\n")
  val () = $B.bput(b, "            if is_pixel \"$px\" && is_pixel \"$py\" && [ -z \"$extra\" ]; then\n")
  val () = $B.bput(b, "              adb shell -n input tap \"${px%%.*}\" \"${py%%.*}\"\n")
  val () = $B.bput(b, "              echo \"Probe tap: font scale $scale: $name at $px $py\"\n")
  val () = $B.bput(b, "              taps=$((taps + 1))\n")
  val () = $B.bput(b, "              sleep 1\n")
  val () = $B.bput(b, "            else\n")
  val () = $B.bput(b, "              fail \"Taps: font scale $scale: smoke-tap-points.js answered the line '$name $px $py $extra', not a name and x and y in device pixels\"\n")
  val () = $B.bput(b, "            fi\n")
  val () = $B.bput(b, "          done < \"$OUT/tap-points-$scale.txt\"\n")
  val () = $B.bput(b, "          if [ $taps = 0 ]; then\n")
  val () = $B.bput(b, "            fail \"Taps: font scale $scale: smoke-tap-points.js named no button ('$(head -c 200 \"$OUT/tap-points-$scale.txt\")')\"\n")
  val () = $B.bput(b, "          else\n")
  val () = $B.bput(b, "            devtools_eval \"$(cat \"$HERE/smoke-tap-result.js\")\" \"$OUT/tap-result-$scale.txt\" plain\n")
  val () = $B.bput(b, "            if [ \"$(head -c 200 \"$OUT/tap-result-$scale.txt\")\" != true ]; then\n")
  val () = $B.bput(b, "              fail \"Taps: font scale $scale: the page saw no click on: $(head -c 200 \"$OUT/tap-result-$scale.txt\" | tr '\\n' ' ')\"\n")
  val () = $B.bput(b, "            else\n")
  val () = $B.bput(b, "              echo \"Probe taps: font scale $scale: $taps taps, the page saw a click on every one: true\"\n")
  val () = $B.bput(b, "            fi\n")
  val () = $B.bput(b, "          fi\n")
  val () = $B.bput(b, "        fi\n")
  val () = $B.bput(b, "      fi\n")
  val () = $B.bput(b, "    fi\n")
  val () = $B.bput(b, "  done\n")
  val () = $B.bput(b, "  adb shell settings put system font_scale 1.0\n")
  val () = $B.bput(b, "fi\n")
in end

fn _smoke_probes_scaled_printed {n:nat | n + 4600 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 4600] $B.builder(m)): void = let
  val () = _smoke_probes_scaled_ready(b)
in _smoke_probes_scaled_after(b) end

(* what the newest form prints of a page that never was ready (android-smoke, pwa#425) *)
fn _smoke_stalled {n:nat | n + 5225 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 5225] $B.builder(m)): void = let
  val () = $B.bput(b, "# What a page that never was ready is doing, printed while it is still there: the next\n")
  val () = $B.bput(b, "# font scale recreates the activity (android-smoke, pwa#425). A resource is listed once its\n")
  val () = $B.bput(b, "# body has come; the marks are bridge's loader's. Times are the device's clock, as logcat's\n")
  val () = $B.bput(b, "STATE=$(cat <<'JS'\n")
  val () = $B.bput(b, "(function () {\n")
  val () = $B.bput(b, "  var page = self.document, workers = self.navigator.serviceWorker;\n")
  val () = $B.bput(b, "  var clock = function (t) { return new Date(performance.timeOrigin + t).toISOString().slice(11, 23); };\n")
  val () = $B.bput(b, "  var resources = performance.getEntriesByType('resource');\n")
  val () = $B.bput(b, "  var marks = performance.getEntriesByType('mark').filter(function (m) { return m.name.indexOf('bats-') === 0; });\n")
  val () = $B.bput(b, "  var marked = function (name) { return marks.filter(function (m) { return m.name === name; }).pop(); };\n")
  val () = $B.bput(b, "  var wasm = resources.filter(function (r) { return /\\.wasm$/.test(r.name); }).pop();\n")
  val () = $B.bput(b, "  var stage = !page ? (wasm ? 'its last wasm body came at ' + clock(wasm.responseEnd) : 'no wasm body came')\n")
  val () = $B.bput(b, "    : marked('bats-app-started') ? 'started, its first step waits'\n")
  val () = $B.bput(b, "    : marked('bats-load-failed') ? 'its load failed: ' + marked('bats-load-failed').detail\n")
  val () = $B.bput(b, "    : marked('bats-wasm-instantiated') ? 'instantiated, its start did not return'\n")
  val () = $B.bput(b, "    : !wasm && !marked('bats-wasm-fetched') ? 'the wasm body never came'\n")
  val () = $B.bput(b, "    : marked('bats-wasm-fetched') ? 'the wasm body came, its instantiation did not finish'\n")
  val () = $B.bput(b, "    : 'the wasm body came, no mark of bridge says whether it started';\n")
  val () = $B.bput(b, "  return JSON.stringify({stage: stage, url: location.href, opened: clock(0), now: clock(performance.now()),\n")
  val () = $B.bput(b, "    readyState: page && page.readyState, visibility: page && page.visibilityState,\n")
  val () = $B.bput(b, "    text: page && page.body && page.body.innerText.slice(0, 200),\n")
  val () = $B.bput(b, "    controller: workers && workers.controller && workers.controller.state,\n")
  val () = $B.bput(b, "    marks: marks.map(function (m) { return [m.name, clock(m.startTime)].concat(m.detail || []).join(' '); }),\n")
  val () = $B.bput(b, "    resources: resources.map(function (r) {\n")
  val () = $B.bput(b, "      return [r.name, 'start', clock(r.startTime), 'worker', Math.round(r.workerStart),\n")
  val () = $B.bput(b, "        'end', clock(r.responseEnd), 'bytes', r.decodedBodySize, 'status', r.responseStatus].join(' ');\n")
  val () = $B.bput(b, "    })});\n")
  val () = $B.bput(b, "})()\n")
  val () = $B.bput(b, "JS\n")
  val () = $B.bput(b, ")\n")
  val () = $B.bput(b, "# The CPU ticks of each thread of the process $1, as /proc gives them\n")
  val () = $B.bput(b, "ticks() {\n")
  val () = $B.bput(b, "  adb shell \"cat /proc/$1/task/[0-9]*/stat\" 2>/dev/null | tr -d '\\r'\n")
  val () = $B.bput(b, "}\n")
  val () = $B.bput(b, "stalled() {\n")
  val () = $B.bput(b, "  echo \"Stalled: font scale $1: the page's state\"\n")
  val () = $B.bput(b, "  devtools_eval \"$STATE\" \"$OUT/stalled-page-$1.txt\" plain\n")
  val () = $B.bput(b, "  cat \"$OUT/stalled-page-$1.txt\"\n")
  val () = $B.bput(b, "  echo \"Stalled: font scale $1: the DevTools targets (app pid ${pid:-none})\"\n")
  val () = $B.bput(b, "  s_port=$(adb forward tcp:0 \"localabstract:webview_devtools_remote_${pid:-none}\" | tr -d '\\r')\n")
  val () = $B.bput(b, "  curl -sS --noproxy '*' -m 10 -w '\\n' \"http://127.0.0.1:$s_port/json\" || echo \"DevTools did not list its targets\"\n")
  val () = $B.bput(b, "  adb forward --remove \"tcp:$s_port\" || true\n")
  val () = $B.bput(b, "  # Every target's state, the service worker's too: after the page's own, as a worker that does not answer ends it\n")
  val () = $B.bput(b, "  devtools_eval \"$STATE\" \"$OUT/stalled-targets-$1.txt\"\n")
  val () = $B.bput(b, "  cat \"$OUT/stalled-targets-$1.txt\"\n")
  val () = $B.bput(b, "  echo \"Stalled: font scale $1: the app's and the WebView's processes\"\n")
  val () = $B.bput(b, "  adb shell ps -A -o PID,PPID,S,WCHAN,TIME,RSS,NAME | grep -E \"PID|webview|$APP_ID\" > \"$OUT/stalled-processes-$1.txt\" || true\n")
  val () = $B.bput(b, "  cat \"$OUT/stalled-processes-$1.txt\"\n")
  val () = $B.bput(b, "  for renderer in $(awk '/sandboxed_process/ { print $1 }' \"$OUT/stalled-processes-$1.txt\"); do\n")
  val () = $B.bput(b, "    echo \"Stalled: font scale $1: the threads of the renderer $renderer that ran in two seconds (one CPU is 200 ticks)\"\n")
  val () = $B.bput(b, "    ticks \"$renderer\" > \"$OUT/stalled-ticks-before.txt\" || true\n")
  val () = $B.bput(b, "    sleep 2\n")
  val () = $B.bput(b, "    ticks \"$renderer\" > \"$OUT/stalled-ticks-after.txt\" || true\n")
  val () = $B.bput(b, "    # a thread's name may hold spaces and parentheses, so the fields are read after the last one\n")
  val () = $B.bput(b, "    awk '{ tid = $1; name = $0; sub(/^[0-9]+ /, \"\", name); sub(/\\) [A-Za-z] [-0-9 ]*$/, \")\", name)\n")
  val () = $B.bput(b, "        rest = substr($0, length(tid \" \" name) + 2); split(rest, field, \" \"); now = field[12] + field[13] }\n")
  val () = $B.bput(b, "      FILENAME == ARGV[1] { was[tid] = now; next }\n")
  val () = $B.bput(b, "      (tid in was) && now > was[tid] { print now - was[tid], \"ticks: thread\", tid, field[1], name }' \\\n")
  val () = $B.bput(b, "      \"$OUT/stalled-ticks-before.txt\" \"$OUT/stalled-ticks-after.txt\" | sort -rn > \"$OUT/stalled-threads-$1.txt\"\n")
  val () = $B.bput(b, "    if [ -s \"$OUT/stalled-threads-$1.txt\" ]; then cat \"$OUT/stalled-threads-$1.txt\"; else echo \"no thread ran\"; fi\n")
  val () = $B.bput(b, "    busy=$(awk '$1 >= 50 { print $4 }' \"$OUT/stalled-threads-$1.txt\" | tr '\\n' ' ')\n")
  val () = $B.bput(b, "    if [ -n \"$busy\" ]; then\n")
  val () = $B.bput(b, "      echo \"Stalled: font scale $1: the stacks of its busy threads\"\n")
  val () = $B.bput(b, "      adb root >/dev/null 2>&1 || true\n")
  val () = $B.bput(b, "      adb wait-for-device\n")
  val () = $B.bput(b, "      adb shell debuggerd -b \"$renderer\" 2>&1 | awk -v busy=\" $busy\" '\n")
  val () = $B.bput(b, "        /sysTid=/ { tid = $0; sub(/.*sysTid=/, \"\", tid); sub(/[^0-9].*/, \"\", tid); keep = index(busy, \" \" tid \" \") }\n")
  val () = $B.bput(b, "        /^-----/ { keep = 0 }\n")
  val () = $B.bput(b, "        keep' || true\n")
  val () = $B.bput(b, "    fi\n")
  val () = $B.bput(b, "  done\n")
  val () = $B.bput(b, "  echo \"Stalled: font scale $1: the activity, then the first lifecycle, request and plugin lines of its page\"\n")
  val () = $B.bput(b, "  adb shell dumpsys activity -p \"$APP_ID\" activities | grep -E 'ResumedActivity|Hist|state=|isibleRequested' || true\n")
  val () = $B.bput(b, "  adb logcat -d | awk '/ Capacitor: App destroyed/ { n = 0 }\n")
  val () = $B.bput(b, "    / (Capacitor: (App |Loading app|Handling local request)|BatsFiles:|Capacitor\\/Plugin: To native)/ { line[n++] = $0 }\n")
  val () = $B.bput(b, "    END { for (i = 0; i < n && i < 60; i++) print line[i] }' || true\n")
  val () = $B.bput(b, "}\n")
in end

(* _smoke_probes_scaled_printed that calls stalled() when smoke-ready.js gives up (android-smoke, pwa#425) *)
fn _smoke_probes_scaled_stalled {n:nat | n + 9840 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 9840] $B.builder(m)): void = let
  val () = _smoke_stalled(b)
  val () = _smoke_probes_scaled_ready(b)
  val () = $B.bput(b, "  stalled \"$1\"\n")
in _smoke_probes_scaled_after(b) end

(* the smoke test script from its screenshot to the line that says the text never showed (android-smoke) *)
fn _smoke_tail_a {n:nat | n + 650 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 650] $B.builder(m)): void = let
  val () = $B.bput(b, "adb exec-out screencap -p > \"$OUT/screenshot.png\"\n")
  val () = $B.bput(b, "adb logcat -d > \"$OUT/logcat.txt\"\n")
  val () = $B.bput(b, "status=$failed\n")
  val () = $B.bput(b, "# The app crashed when AndroidRuntime's FATAL EXCEPTION names its\n")
  val () = $B.bput(b, "# process on the next line; another process's (uiautomator's own, say)\n")
  val () = $B.bput(b, "# is not the app's\n")
  val () = $B.bput(b, "if grep -A1 \"FATAL EXCEPTION\" \"$OUT/logcat.txt\" | grep -q \"Process: $APP_ID,\"; then\n")
  val () = $B.bput(b, "  echo \"The app crashed:\"; grep -A20 \"FATAL EXCEPTION\" \"$OUT/logcat.txt\"; status=1\n")
  val () = $B.bput(b, "fi\n")
  val () = $B.bput(b, "# Capacitor logs the page's console.error with level E and tag Capacitor/Console\n")
  val () = $B.bput(b, "if grep -E \" E Capacitor/Console\" \"$OUT/logcat.txt\"; then\n")
  val () = $B.bput(b, "  echo \"The page logged console errors (above)\"; status=1\n")
  val () = $B.bput(b, "fi\n")
  val () = $B.bput(b, "if [ $found = 0 ]; then\n")
in end

(* the same line with what the DevTools polls answered (android-smoke, pwa#201) *)
fn _smoke_never_devtools {n:nat | n + 200 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 200] $B.builder(m)): void = let
  val () = $B.bput(b, "  echo \"'$TEXT' was not on the screen after two minutes: $polls DevTools polls, the last at $last_poll answered '$last_answer'\"; status=1\n")
in end

(* the smoke test script after that line, shared by every form (android-smoke) *)
fn _smoke_tail_b {n:nat | n + 180 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 180] $B.builder(m)): void = let
  val () = $B.bput(b, "  echo \"The app's file hand-over and page console:\"\n")
  val () = $B.bput(b, "  grep -E \" (BatsFiles|Capacitor[^ ]*) *:\" \"$OUT/logcat.txt\" | tail -40\n")
  val () = $B.bput(b, "else\n")
  val () = $B.bput(b, "  echo \"'$TEXT' is on the screen\"\n")
  val () = $B.bput(b, "fi\n")
  val () = $B.bput(b, "exit $status\n")
in end

implement build_smoke_test_script_probes (b, app_id) = let
  val () = _smoke_head_a1(b, app_id)
  val () = _smoke_unlock(b)
  val () = _smoke_head_a2(b)
  val () = _smoke_shown_devtools(b)
  val () = _smoke_head_b(b)
  val () = _smoke_font_scale(b)
  val () = _smoke_probes(b)
  val () = _smoke_tail_a(b)
  val () = _smoke_never_devtools(b)
in _smoke_tail_b(b) end

implement build_smoke_test_script_scaled_probes (b, app_id) = let
  val () = _smoke_head_a1(b, app_id)
  val () = _smoke_unlock(b)
  val () = _smoke_head_a2(b)
  val () = _smoke_shown_devtools(b)
  val () = _smoke_head_b(b)
  val () = _smoke_font_scale(b)
  val () = _smoke_probes_scaled(b)
  val () = _smoke_tail_a(b)
  val () = _smoke_never_devtools(b)
in _smoke_tail_b(b) end

implement build_smoke_test_script_scaled_probes_printed (b, app_id) = let
  val () = _smoke_head_a1(b, app_id)
  val () = _smoke_unlock(b)
  val () = _smoke_head_a2(b)
  val () = _smoke_shown_devtools(b)
  val () = _smoke_head_b(b)
  val () = _smoke_font_scale(b)
  val () = _smoke_probes_scaled_printed(b)
  val () = _smoke_tail_a(b)
  val () = _smoke_never_devtools(b)
in _smoke_tail_b(b) end

implement build_smoke_test_script_scaled_probes_named (b, app_id) = let
  val () = _smoke_head_a1(b, app_id)
  val () = _smoke_unlock(b)
  val () = _smoke_head_a2_named(b)
  val () = _smoke_shown_devtools(b)
  val () = _smoke_head_b(b)
  val () = _smoke_font_scale(b)
  val () = _smoke_probes_scaled_printed(b)
  val () = _smoke_tail_a(b)
  val () = _smoke_never_devtools(b)
in _smoke_tail_b(b) end

implement build_smoke_test_script_scaled_probes_completed (b, app_id) = let
  val () = _smoke_head_a1(b, app_id)
  val () = _smoke_unlock(b)
  val () = _smoke_completed(b)
  val () = _smoke_head_a2_named(b)
  val () = _smoke_shown_devtools(b)
  val () = _smoke_head_b(b)
  val () = _smoke_font_scale(b)
  val () = _smoke_probes_scaled_printed(b)
  val () = _smoke_tail_a(b)
  val () = _smoke_never_devtools(b)
in _smoke_tail_b(b) end

implement build_smoke_test_script_scaled_probes_stalled (b, app_id) = let
  val () = _smoke_head_a1(b, app_id)
  val () = _smoke_unlock(b)
  val () = _smoke_completed(b)
  val () = _smoke_head_a2_named(b)
  val () = _smoke_shown_devtools(b)
  val () = _smoke_head_b(b)
  val () = _smoke_font_scale(b)
  val () = _smoke_probes_scaled_stalled(b)
  val () = _smoke_tail_a(b)
  val () = _smoke_never_devtools(b)
in _smoke_tail_b(b) end

(* ============================================================
   Implementations -- high-level file API
   ============================================================ *)

(* Start of the last component of the path a[p, e): just after its last
   '/', or p *)
fun _basename {l:agz}{na:nat}{p,i:nat | p <= i; i <= na} .<i - p>.
  (a: !$A.arr(byte, l, na), p: int p, i: int i): [b:nat | p <= b; b <= i] int b =
  if i <= p then p
  else if byte2int0($A.get<byte>(a, i - 1)) = 47 then i
  else _basename(a, p, i - 1)

(* End of the path that starts at p: the first NUL at or after p, or k *)
fun _path_end {l:agz}{na:nat}{i,k:nat | i <= k; k <= na} .<k - i>.
  (a: !$A.arr(byte, l, na), i: int i, k: int k): [e:nat | i <= e; e <= k] int e =
  if i >= k then k
  else if byte2int0($A.get<byte>(a, i)) = 0 then i
  else _path_end(a, i + 1, k)

(* Copies the file at the path assets[p, e) to out_dir/<its basename> *)
fn _copy_one_asset {la:agz}{nas:nat | nas + 257 <= $B.BUILDER_CAP}{p,e:nat | p <= e; e <= nas}{nd:nat | nd < 256}
  (assets: !$A.arr(byte, la, nas), p: int p, e: int e, out_dir: string nd): void = let
  val base = _basename(assets, p, e)
  var db = $B.create()
  val () = $B.bput(db, out_dir)
  val () = $B.put_char(db, 47)
  val () = _put_range(assets, base, e, db)
  val () = $B.put_char(db, 0)
in
  case+ _open_built(db, $F.WriteOnly(), $F.CreateOrTruncate(), 420) of
  | ~$R.ok(fd) => let
      var sb = $B.create()
      val () = _put_range(assets, p, e, sb)
      val () = $B.put_char(sb, 0)
      val () = _copy_from(sb, fd)
    in $R.discard<int><$F.io_error>($F.file_close(fd)) end
  | ~$R.err(_) => ()
end

(* Copies each non-empty path of the NUL-separated list assets[p, k) *)
fun _copy_assets {la:agz}{nas:nat | nas + 257 <= $B.BUILDER_CAP}{p,k:nat | p <= k; k <= nas}{nd:nat | nd < 256} .<k - p>.
  (assets: !$A.arr(byte, la, nas), p: int p, k: int k, out_dir: string nd): void =
  if p >= k then ()
  else let
    val e = _path_end(assets, p, k)
    val () = (if e > p then _copy_one_asset(assets, p, e, out_dir) else ())
  in
    if e >= k then () else _copy_assets(assets, e + 1, k, out_dir)
  end

implement create_pwa (app_name, app_id, wasm_path, wasm_name, out_dir, assets, asset_len, asset_max) = let
  val () = _mkdir(out_dir)
  var html_b = $B.create()
  val () = build_html(html_b, app_name)
  val () = _write_to(out_dir, "index.html", html_b)
  var br_b = $B.create()
  val () = $BR.produce_bridge_app(br_b, wasm_name, "bats-root")
  val () = _write_to(out_dir, "bridge.js", br_b)
  var sw_b = $B.create()
  val () = $BR.produce_service_worker(sw_b, wasm_name)
  val () = _write_to(out_dir, "service-worker.js", sw_b)
  var mf_b = $B.create()
  val () = build_manifest(mf_b, app_name)
  val () = _write_to(out_dir, "manifest.json", mf_b)
  val () = _copy_to(wasm_path, out_dir, wasm_name)
  val () = _copy_assets(assets, 0, asset_len, out_dir)
in end

implement create_pwa_opening (app_name, app_id, wasm_path, wasm_name, out_dir, assets, asset_len, asset_max, mime, ext) = let
  val () = _mkdir(out_dir)
  var html_b = $B.create()
  val () = build_html(html_b, app_name)
  val () = _write_to(out_dir, "index.html", html_b)
  var br_b = $B.create()
  val () = $BR.produce_bridge_app(br_b, wasm_name, "bats-root")
  val () = _write_to(out_dir, "bridge.js", br_b)
  var sw_b = $B.create()
  val () = $BR.produce_service_worker(sw_b, wasm_name)
  val () = _write_to(out_dir, "service-worker.js", sw_b)
  var mf_b = $B.create()
  val () = build_manifest_opening(mf_b, app_name, mime, ext)
  val () = _write_to(out_dir, "manifest.json", mf_b)
  val () = _copy_to(wasm_path, out_dir, wasm_name)
  val () = _copy_assets(assets, 0, asset_len, out_dir)
in end

implement create_pwa_book (app_name, app_id, wasm_path, wasm_name, out_dir, assets, asset_len, asset_max) = let
  val () = _mkdir(out_dir)
  var html_b = $B.create()
  val () = build_html(html_b, app_name)
  val () = _write_to(out_dir, "index.html", html_b)
  var br_b = $B.create()
  val () = $BR.produce_bridge_app_book(br_b, wasm_name, "bats-root")
  val () = _write_to(out_dir, "bridge.js", br_b)
  var sw_b = $B.create()
  val () = $BR.produce_service_worker(sw_b, wasm_name)
  val () = _write_to(out_dir, "service-worker.js", sw_b)
  var mf_b = $B.create()
  val () = build_manifest(mf_b, app_name)
  val () = _write_to(out_dir, "manifest.json", mf_b)
  val () = _copy_to(wasm_path, out_dir, wasm_name)
  val () = _copy_assets(assets, 0, asset_len, out_dir)
in end

implement create_pwa_opening_book (app_name, app_id, wasm_path, wasm_name, out_dir, assets, asset_len, asset_max, mime, ext) = let
  val () = _mkdir(out_dir)
  var html_b = $B.create()
  val () = build_html(html_b, app_name)
  val () = _write_to(out_dir, "index.html", html_b)
  var br_b = $B.create()
  val () = $BR.produce_bridge_app_book(br_b, wasm_name, "bats-root")
  val () = _write_to(out_dir, "bridge.js", br_b)
  var sw_b = $B.create()
  val () = $BR.produce_service_worker(sw_b, wasm_name)
  val () = _write_to(out_dir, "service-worker.js", sw_b)
  var mf_b = $B.create()
  val () = build_manifest_opening(mf_b, app_name, mime, ext)
  val () = _write_to(out_dir, "manifest.json", mf_b)
  val () = _copy_to(wasm_path, out_dir, wasm_name)
  val () = _copy_assets(assets, 0, asset_len, out_dir)
in end

(* everything of the Android project but build-android.sh, which the two forms write each its own way *)
fn _android_project_files {na:nat | na < 256}{ni:nat | ni < 256}{nw:nat | nw < 256}{nd:nat | nd < 256}{nm:nat | nm < 256}
  (app_name: string na, app_id: string ni, web_dir: string nw, project_dir: string nd, mime: string nm): void = let
  val () = _mkdir(project_dir)
  var cap_b = $B.create()
  val () = build_capacitor_config(cap_b, app_name, app_id, web_dir)
  val () = _write_to(project_dir, "capacitor.config.json", cap_b)
  var pkg_b = $B.create()
  val () = build_capacitor_package_package_info(pkg_b)
  val () = _write_to(project_dir, "package.json", pkg_b)
  var gr_b = $B.create()
  val () = build_android_gradle(gr_b)
  val () = _write_to(project_dir, "android-release.gradle", gr_b)
  var gw_b = $B.create()
  val () = $GW.build_gradle_wrapper_properties(gw_b, $GW.gradle_version(), $GW.gradle_sha256())
  val () = _write_to(project_dir, "gradle-wrapper.properties", gw_b)
  var ma_b = $B.create()
  val () = build_main_activity(ma_b, app_id)
  val () = _write_to(project_dir, "MainActivity.java", ma_b)
  var if_b = $B.create()
  val () = build_intent_filters(if_b, mime)
  val () = _write_to(project_dir, "intent-filters.xml", if_b)
  (* the backup rules the manifest names: bridge's, since bridge keeps
     the files they name (its backup_file) *)
  var full_backup_b = $B.create()
  val () = $BR.produce_full_backup_content(full_backup_b)
  val () = _write_to(project_dir, "backup-rules.xml", full_backup_b)
  var extraction_b = $B.create()
  val () = $BR.produce_data_extraction_rules(extraction_b)
  val () = _write_to(project_dir, "data-extraction-rules.xml", extraction_b)
  var pnpm_b = $B.create()
  val () = build_pnpm_script(pnpm_b)
  val () = _write_to(project_dir, "fetch-pnpm.sh", pnpm_b)
  (* the versions android.yml reads with setup-node and setup-java (version files, keyword: version-file, .claude/rules/android-lock.md) *)
  var nvm_b = $B.create()
  val () = $B.bput(nvm_b, "22.23.3\n")
  val () = _write_to(project_dir, ".nvmrc", nvm_b)
  var jv_b = $B.create()
  val () = $B.bput(jv_b, "21.0.12+8.0.LTS\n")
  val () = _write_to(project_dir, ".java-version", jv_b)
  var st_b = $B.create()
  val () = build_smoke_test_script_scaled_probes_stalled(st_b, app_id)
in _write_mode(project_dir, "smoke-test.sh", st_b, 493) end

implement create_android_locked (app_name, app_id, web_dir, project_dir, mime) = let
  val () = _android_project_files(app_name, app_id, web_dir, project_dir, mime)
  var sh_b = $B.create()
  val () = build_android_script_locked(sh_b, web_dir)
in _write_mode(project_dir, "build-android.sh", sh_b, 493) end

implement create_android_locked_min_sdk (app_name, app_id, web_dir, project_dir, mime, min_sdk) = let
  val () = _android_project_files(app_name, app_id, web_dir, project_dir, mime)
  var sh_b = $B.create()
  val () = build_android_script_locked_min_sdk(sh_b, web_dir, min_sdk)
in _write_mode(project_dir, "build-android.sh", sh_b, 493) end

(* ============================================================
   gen-pwa test (bats-lang/pwa#82)
   ============================================================ *)

(* Whether the program's first argument is "test": an app's generator
   (quire's gen-pwa, the example's build-pwa) then runs its tests instead
   of generating:

     implement main0 () =
       if $P.test_wanted () then
         (let val s = $P.test_run () in if s <> 0 then exit_void (s) else () end)
       else ...

   Tooling for the app's tests: nothing of it is part of what pwa
   generates or of what the app runs. *)
#pub fn test_wanted (): bool

(* gen-pwa test [--timings <dir>] [-- <playwright args>]: runs the
   project's Playwright suite against dist/pwa, which it serves at a port
   it chooses (PWA_TEST_BASE_URL), one run at a time on the machine
   (PWA_TEST_SLOTS, PWA_TEST_LOCK_DIR), the tests tagged @serial alone
   on one worker first; 0 when every run passed (src/test_run.bats) *)
#pub fn test_run (): int

implement test_wanted () = $TR.gen_test_wanted ()

implement test_run () = $TR.gen_test_run ()

(* ============================================================
   gen-pwa pages (bats-lang/pwa#243, keyword: static-pages)
   ============================================================ *)

(* Whether the program's first argument is "pages": an app's generator
   then copies a directory of its static pages instead of generating.
   Build tooling for the app's CI: nothing of it is part of what pwa
   generates or of what the app runs. *)
#pub fn pages_wanted (): bool

(* gen-pwa pages SOURCE NAME: copies the tree at SOURCE into dist/pwa/NAME;
   0 when copied, 1 when refused or failed, said on stderr with the path
   and the system's reason (src/static_pages.bats) *)
#pub fn pages_run (): int

implement pages_wanted () = $SP.pages_wanted ()

implement pages_run () = $SP.pages_run ()

(* ============================================================
   gen-pwa e2e-waits (bats-lang/pwa#361, keyword: e2e waits)
   ============================================================ *)

(* Whether the program's first argument is "e2e-waits": an app's generator
   then reads the specs of its e2e/ for a wait by time instead of generating.
   Build tooling for the app's CI: nothing of it is part of what pwa
   generates or of what the app runs. *)
#pub fn e2e_waits_wanted (): bool

(* gen-pwa e2e-waits [ROOT]: the findings of ROOT/e2e (waitForTimeout, a
   setTimeout sleep, setCPUThrottlingRate, a wait limit past the test's
   budget) said on standard output, one for each line, with its file and
   line; 0 when there are none, 1 when there are (src/e2e_waits.bats) *)
#pub fn e2e_waits_run (): int

implement e2e_waits_wanted () = $EW.e2e_waits_wanted ()

implement e2e_waits_run () = $EW.e2e_waits_run ()

(* ============================================================
   gen-pwa values (bats-lang/pwa#244, keyword: public-values)
   ============================================================ *)

(* Whether the program's first argument is "values": an app's generator
   then writes a JSON file of its public values instead of generating.
   Build tooling for the app's CI: nothing of it is part of what pwa
   generates or of what the app runs. *)
#pub fn values_wanted (): bool

(* gen-pwa values ENVFILE OUTFILE NAME:KEY:FORM...: writes dist/pwa/OUTFILE
   from the committed env file; 0 when written, 1 when refused or failed,
   said on stderr with the name and the reason, and no file is written
   then (src/public_values.bats) *)
#pub fn values_run (): int

implement values_wanted () = $PV.values_wanted ()

implement values_run () = $PV.values_run ()

(* ============================================================
   Tests (bats test): the Android project's package.json installs the
   package-info plugin at the commit bridge's table pins (pwa#413,
   keyword: plugin-overlap), and the old form keeps its eight plugins
   ============================================================ *)

$UNITTEST.run begin
(* whether the k bytes of needle are the bytes of hay from i *)
fun _same_at {l1,l2:agz}{k:nat | k <= $B.BUILDER_CAP}{i:nat | i + k <= $B.BUILDER_CAP}{j:nat | j <= k} .<k - j>.
  (hay: !$A.borrow(byte, l1, $B.BUILDER_CAP), needle: !$A.borrow(byte, l2, $B.BUILDER_CAP),
   i: int i, k: int k, j: int j): bool =
  if j >= k then true
  else if byte2int0($A.read<byte>(hay, i + j)) = byte2int0($A.read<byte>(needle, j)) then _same_at(hay, needle, i, k, j + 1)
  else false

(* whether the k bytes of needle are in the n bytes of hay, at i or later *)
fun _found_from {l1,l2:agz}{n:nat | n <= $B.BUILDER_CAP}{k:pos | k <= $B.BUILDER_CAP}{i:nat | i <= n} .<n - i>.
  (hay: !$A.borrow(byte, l1, $B.BUILDER_CAP), needle: !$A.borrow(byte, l2, $B.BUILDER_CAP),
   n: int n, k: int k, i: int i): bool =
  if i + k > n then false
  else if _same_at(hay, needle, i, k, 0) then true
  else _found_from(hay, needle, n, k, i + 1)

(* whether the n bytes of hay hold the text s *)
fn _has {l:agz}{n:nat | n <= $B.BUILDER_CAP}{sn:pos | sn <= 512}
  (hay: !$A.borrow(byte, l, $B.BUILDER_CAP), n: int n, s: string sn): bool = let
  var line = $B.create()
  val () = $B.bput(line, s)
  val @(a, k) = $B.to_arr(line)
  val @(fz, bv) = $A.freeze<byte>(a)
  val r = (if k > 0 then _found_from(hay, bv, n, k, 0) else true): bool
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in r end

(* whether the n bytes hold the package-info plugin's line, at the capacitor-plugins commit of bridge's table (its plugin_source) *)
fn _has_package_info {l:agz}{n:nat | n <= $B.BUILDER_CAP}
  (hay: !$A.borrow(byte, l, $B.BUILDER_CAP), n: int n): bool =
  _has(hay, n, "    \"@bats-lang/capacitor-package-info\": \"github:bats-lang/capacitor-plugins#c54bbbad7e76a4d4093f43ef98cd952445228ac3&path:/packages/package-info\"")

(* whether the n bytes hold the lines of the eight plugins both forms install: SystemBars is Capacitor's Android runtime's, the others each a package of its own *)
fn _has_the_eight {l:agz}{n:nat | n <= $B.BUILDER_CAP}
  (hay: !$A.borrow(byte, l, $B.BUILDER_CAP), n: int n): bool =
  _has(hay, n, "    \"@capacitor/android\": \"^8.1.0\"")
  && _has(hay, n, "    \"@capacitor/screen-orientation\": \"8.0.2\"")
  && _has(hay, n, "    \"@capacitor-community/screen-brightness\": \"8.0.0\"")
  && _has(hay, n, "    \"@capacitor/share\": \"8.0.3\"")
  && _has(hay, n, "    \"@capacitor/filesystem\": \"8.1.5\"")
  && _has(hay, n, "    \"@capacitor/browser\": \"8.0.5\"")
  && _has(hay, n, "    \"@capacitor/app\": \"8.1.2\"")
  && _has(hay, n, "    \"@bats-lang/capacitor-google-authorize\": \"github:bats-lang/capacitor-plugins#0c5fa45f7a38a8bbce1645c912e5a81a2e495735&path:/packages/google-authorize\"")

(* what a form's package.json holds: 0 the package-info line, 1 the eight plugins' lines, 2 the eight and no package-info line *)
fn _package_json_holds {w:nat | w <= 2} (text: $B.builder_v, what: int w): bool = let
  val @(a, n) = $B.to_arr(text)
  val @(fz, bv) = $A.freeze<byte>(a)
  val r = (if what = 0 then _has_package_info(bv, n)
           else if what = 1 then _has_the_eight(bv, n)
           else _has_the_eight(bv, n) && not (_has_package_info(bv, n))): bool
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in r end

(* the package.json the Android project gets installs the package-info plugin, pinned *)
fn test_project_installs_package_info (): bool = let
  var made = $B.create()
  val () = build_capacitor_package_package_info(made)
in _package_json_holds(made, 0) end

(* and still the eight plugins it installed before, each at its pin *)
fn test_project_keeps_the_eight (): bool = let
  var made = $B.create()
  val () = build_capacitor_package_package_info(made)
in _package_json_holds(made, 1) end

(* the old form keeps its eight plugins and has no package-info line *)
fn test_old_form_without_package_info (): bool = let
  var made = $B.create()
  val () = build_capacitor_package(made)
in _package_json_holds(made, 2) end
end
