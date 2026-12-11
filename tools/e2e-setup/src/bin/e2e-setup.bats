(* e2e-setup -- the subcommands of the e2e-setup action (bats-lang/pwa#99;
   the shell files of the action moved here by bats-lang/quire#645). CI tooling:
   nothing here belongs to what pwa generates or to what the app runs. Area
   keyword: e2e-setup-tool (.claude/rules/e2e-setup.md).

   e2e-setup retry LABEL PROGRAM [ARGUMENT...]
   e2e-setup npm-ci
   e2e-setup browsers
   e2e-setup playwright-version
   e2e-setup playwright-environment
   e2e-setup asan
   e2e-setup stall-tools key|install
   e2e-setup japanese-font key|install

   retry runs PROGRAM ARGUMENT... (found on PATH, the environment inherited, in the
   current directory) at most E2E_ATTEMPTS times (default 3, 1 to 9). Each attempt's
   stdout and stderr are written to $RUNNER_TEMP/e2e-setup-attempt.log (/tmp when
   RUNNER_TEMP is not set; emptied first), which is shown on stdout when the attempt
   ends. An attempt that passed ends the command with 0. A failed attempt is run again
   only when its output names a download that failed: a connection that dropped (npm's
   and Playwright's words for it), an archive cut short (sdkmanager's "ZipFile unknown
   archive", which it reports with exit 0, bats-lang/quire#617) or a repository index
   cut short ("parsing problem. XML document structures must start and end within the
   same entity", bats-lang/pwa#169): the ERE in this file, matched by grep -E. Any other
   failure (a lock that does not match package.json, a version that does not exist, a
   missing file) and the failure of the last attempt end the command with the program's
   status (1 when it had none), because another try cannot change it. Before the next
   attempt a ::warning:: line names the attempt and E2E_PAUSE_S seconds (default 15, 0
   to 3600, doubled after each attempt) pass.

   npm-ci installs exactly package-lock.json in the current directory: retry "npm ci"
   of npm ci --no-audit --no-fund --fetch-retries=E2E_NPM_FETCH_RETRIES (default 5)
   with npm's own backoff E2E_NPM_RETRY_MIN_MS and E2E_NPM_RETRY_MAX_MS (default 10000
   and 60000). npm ci removes node_modules first, so running the whole install again is
   safe. It fails at once when package.json or package-lock.json is missing.

   browsers is retry "playwright install" of node_modules/.bin/playwright install
   chromium, which finds a browsers directory restored from the cache complete and
   downloads nothing. Chromium alone, as gen-pwa test checks for it
   (chromium_headless_shell-<revision>).

   playwright-version prints, on stdout, the lines the action appends to GITHUB_OUTPUT
   (the interface of bats clone-repository and record-commit: lines on stdout, the
   caller redirects them; its ::error:: lines go to stderr, so none reaches the file):

     version=<the installed Playwright's version>
     browsers=<$BROWSERS_PATH, else $HOME/.cache/ms-playwright>
     browsers-key=<$KEY_PREFIX, else playwright-browsers->version

   and "Playwright <version>" on stderr. The version is read from the version of
   node_modules/playwright-core/package.json (the package that holds browsers.json), so
   the key changes when the lock moves Playwright and at no other time. It checks no
   minimum: the minimum is gen-pwa test's own (the floor of src/test_run.bats, pwa#104),
   which every job that uses this action runs, so it lives in one place.

   playwright-environment prints PLAYWRIGHT_BROWSERS_PATH=<the same directory> for the
   action to append to GITHUB_ENV.

   asan installs Chromium's public AddressSanitizer build (bats-lang/pwa#236, piece 5 of
   pwa#132) from ASAN_URL into the directory ASAN_DIR, for an app that runs its first screen
   under it. The zip is downloaded by curl (retry "AddressSanitizer download": a connection
   that dropped or a body cut short is tried again), its SHA-256 (sha256sum) must be
   ASAN_SHA256 or the file is refused, said, and left unpacked, and only the files the
   browser needs are unzipped into ASAN_DIR (unzip), the zip removed (rm), and libpci3
   installed by apt-get (sudo, retried the same way). On success it prints, for the action
   to append to GITHUB_OUTPUT, the line browser=<ASAN_DIR>/chrome. The three variables are
   all required. Not here: freeing the runner's disk, which is the app's to judge (quire#1049).

   stall-tools (moved from stall-tools.sh by bats-lang/pwa#380; keyword: stall-tools, the
   detail in .claude/rules/e2e-setup.md) installs gdb, elfutils, libc6-dbg of exactly the
   installed libc6 (dpkg-query) and rr for an app's stall capture. key resolves the packages
   with apt-get -s install from the index the runner image has (no mirror, once a job: the state
   directory E2E_STALL_STATE, else RUNNER_TEMP or /tmp and /stall-tools-state) and prints
   key=stall-tools-<RUNNER_OS, linux>-<RUNNER_ARCH, x64>-libc6-<version>-<count>-<16 hex of the
   SHA-256 of their sorted list> for GITHUB_OUTPUT. install copies the .debs the cache directory
   STALL_DEBS_DIR holds into apt's archives (E2E_APT_ARCHIVES, else /var/cache/apt/archives),
   downloads each group, writes the cache when all three were fetched and one was missing,
   then installs each group; every apt-get call is sudo timeout -k 10 E2E_APT_HANG_S (600)
   apt-get with apt's own bounds (E2E_APT_NET_S, 30 s), up to E2E_ATTEMPTS (3) tries after a
   pause of E2E_PAUSE_S (5) seconds times the try, one apt-get update in a run after apt's 100,
   and a tool that could not be installed is an ::error:: and exit 1.

   japanese-font (moved from japanese-font.sh by bats-lang/pwa#380; keyword: japanese-font)
   key prints key=japanese-font-ipafont-gothic-<version>-<12 hex of the deb's SHA-256>. install
   uses the fonts of FONT_DIR when their SHA-256 are the pinned ones, else fetches the deb with
   curl from the first URL that gives the pinned file (archive.ubuntu.com, then Launchpad),
   extracts it with dpkg-deb into a mktemp directory and keeps the fonts in FONT_DIR; then
   copies them to $HOME/.local/share/fonts/pwa-e2e-japanese and, where fc-cache runs, requires
   fc-list to name a Japanese font in that directory. E2E_FONT_URLS, E2E_FONT_DEB_SHA256 and
   E2E_FONT_FILES_SHA256 are for the tests only (tests/e2e-setup/check.sh).

   Exit 0: done. 1: a failure of the work (said on stdout as ::error::). 2: the
   arguments are not usable (a usage line on stderr). The arguments may hold at most
   4095 bytes. Every offset into them carries its bounds in its type, so no read is
   guarded at run time. A text from the environment or the file is refused when it holds
   a control byte (so a value cannot add a line of output), and a version holds only
   letters, digits and . - + . *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B
#use env as E
#use file as F
#use json as J
#use list as L
#use process as P
#use result as R

(* ============================================================
   Builders and output
   ============================================================ *)

(* text longer than the builder's cap (524288 bytes) is cut there: every text here
   is a path, a label or a version, far shorter *)
fn _put (out: !$B.builder_v >> $B.builder_v, value: int): void =
  if $B.length(out) < 524288 then $B.put_char(out, $AR.low_byte(value)) else ()

fn _bput {text_size:nat} (out: !$B.builder_v >> $B.builder_v, text: string text_size): void = let
  fun loop {text_size:nat}{i:nat | i <= text_size} .<text_size - i>.
    (out: !$B.builder_v >> $B.builder_v, text: string text_size, size: int text_size, i: int i): void =
    if i >= size then ()
    else let
      val () = _put(out, char2int0(string_get_at(text, i)))
    in loop(out, text, size, i + 1) end
in loop(out, text, g1u2i(string1_length(text)), 0) end

(* number in decimal *)
fun _put_int {number:nat} .<number>. (out: !$B.builder_v >> $B.builder_v, number: int number): void =
  if number < 10 then _put(out, 48 + number)
  else let
    val () = _put_int(out, number / 10)
  in _put(out, 48 + (number - (number / 10) * 10)) end

(* bytes[start, stop) appended to out *)
fun _put_range {l:agz}{size:pos}{start:nat}{stop:int | start <= stop; stop <= size} .<stop - start>.
  (bytes: !$A.borrow(byte, l, size), start: int start, stop: int stop, size: int size,
   out: !$B.builder_v >> $B.builder_v): void =
  if start >= stop then ()
  else let
    val () = _put(out, byte2int0($A.read<byte>(bytes, start)))
  in _put_range(bytes, start + 1, stop, size, out) end

(* a decoded JSON string's first length bytes appended to out *)
fun _put_text {l:agz}{capacity:pos}{length:nat | length <= capacity}{i:nat | i <= length} .<length - i>.
  (bytes: !$A.borrow(byte, l, capacity), length: int length, i: int i,
   out: !$B.builder_v >> $B.builder_v): void =
  if i >= length then ()
  else let
    val () = _put(out, byte2int0($A.read<byte>(bytes, i)))
  in _put_text(bytes, length, i + 1, out) end

(* a builder holding the text *)
fn _builder_of {text_size:nat} (text: string text_size): $B.builder_v = let
  var out : $B.builder_v = $B.create()
  val () = _bput(out, text)
in out end

(* the builder's bytes to stdout (when to_error is false) or stderr; consumed *)
fn _emit (message: $B.builder_v, to_error: bool): void = let
  val @(array, size) = $B.to_arr(message)
  val @(frozen, view) = $A.freeze<byte>(array)
  fun loop {l:agz}{i:nat}{size:nat | i <= size; size <= 524288} .<size - i>.
    (view: !$A.borrow(byte, l, 524288), i: int i, size: int size, to_error: bool): void =
    if i >= size then ()
    else let
      val letter = int2char0(byte2int0($A.read<byte>(view, i)))
      val () = (if to_error then prerr_char(letter) else print_char(letter))
    in loop(view, i + 1, size, to_error) end
  val () = loop(view, 0, size, to_error)
  val () = $A.drop<byte>(frozen, view)
in $A.free<byte>($A.thaw<byte>(frozen)) end

fn _say_text {text_size:nat} (text: string text_size): void = _emit(_builder_of(text), true)

(* the text to stdout, then the order of what the children print is the order of the calls *)
fn _out_text {text_size:nat} (text: string text_size): void = let
  val () = _emit(_builder_of(text), false)
in fileref_flush(stdout_ref) end

fn _out (message: $B.builder_v): void = let
  val () = _emit(message, false)
in fileref_flush(stdout_ref) end

(* the text's bytes appended to out; the text consumed *)
fn _append (out: !$B.builder_v >> $B.builder_v, text: $B.builder_v): void = let
  val @(array, size) = $B.to_arr(text)
  val @(frozen, view) = $A.freeze<byte>(array)
  val () = _put_range(view, 0, size, 524288, out)
  val () = $A.drop<byte>(frozen, view)
in $A.free<byte>($A.thaw<byte>(frozen)) end

(* ============================================================
   The environment and the arguments
   ============================================================ *)

fun _fill {text_size:nat}{l:agz}{i:nat | i <= text_size} .<text_size - i>.
  (array: !$A.arr(byte, l, text_size), text: string text_size, size: int text_size, i: int i): void =
  if i >= size then ()
  else let
    val () = $A.set<byte>(array, i, int2byte0(char2int0(string_get_at(text, i))))
  in _fill(array, text, size, i + 1) end

(* The variable name's value appended to out: whether it is set and not empty *)
fn _env {name_size:pos | name_size < 1048576}
  (name: string name_size, out: !$B.builder_v >> $B.builder_v): bool = let
  val name_length = g1u2i(string1_length(name))
  val name_array = $A.alloc<byte>(name_length)
  val () = _fill(name_array, name, name_length, 0)
  val @(frozen_name, name_borrow) = $A.freeze<byte>(name_array)
  val buffer = $A.alloc<byte>(4096)
  val got = $E.get(name_borrow, name_length, buffer, 4096)
  val () = $A.drop<byte>(frozen_name, name_borrow)
  val () = $A.free<byte>($A.thaw<byte>(frozen_name))
  val value_size = (case+ got of | ~$R.some(count) => count | ~$R.none() => 0): [count:nat | count <= 4096] int count
  val @(frozen_buffer, buffer_borrow) = $A.freeze<byte>(buffer)
  val () = _put_range(buffer_borrow, 0, value_size, 4096, out)
  val () = $A.drop<byte>(frozen_buffer, buffer_borrow)
  val () = $A.free<byte>($A.thaw<byte>(frozen_buffer))
in value_size > 0 end

(* The decimal digit c is, or ~1 when it is none *)
fn _digit_of (c: int): [digit:int | ~1 <= digit; digit <= 9] int digit =
  if c = 48 then 0
  else if c = 49 then 1
  else if c = 50 then 2
  else if c = 51 then 3
  else if c = 52 then 4
  else if c = 53 then 5
  else if c = 54 then 6
  else if c = 55 then 7
  else if c = 56 then 8
  else if c = 57 then 9
  else ~1

(* The number the text starts with, or ~1 when it starts with none *)
fn _number_of (text: $B.builder_v): [number:int | ~1 <= number] int number = let
  val @(array, size) = $B.to_arr(text)
  val @(frozen, view) = $A.freeze<byte>(array)
  fun loop {l:agz}{i:nat}{size:nat | i <= size; size <= 524288}{number:int | ~1 <= number} .<size - i>.
    (view: !$A.borrow(byte, l, 524288), i: int i, size: int size, number: int number)
    : [result:int | ~1 <= result] int result =
    if i >= size then number
    else let
      val digit = _digit_of(byte2int0($A.read<byte>(view, i)))
    in
      if digit < 0 then number
      else if number > 100000 then number
      else let
        val base = (if number < 0 then 0 else number): [base:nat | base >= 0] int base
      in loop(view, i + 1, size, base * 10 + digit) end
    end
  val result = loop(view, 0, size, ~1)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in result end

(* The variable's number, else default_value, kept within low and high *)
fn _number_env {name_size:pos | name_size < 1048576}{low,high,default_value:nat | low <= default_value; default_value <= high}
  (name: string name_size, default_value: int default_value, low: int low, high: int high)
  : [number:nat | low <= number; number <= high] int number = let
  var value : $B.builder_v = $B.create()
  val is_set = _env(name, value)
  val number = _number_of(value)
in
  if ~is_set then default_value
  else if number < low then low
  else if number > high then high
  else number
end

(* The process's arguments, NUL-separated, into buffer: their length *)
fn _arguments_read {l:agz} (buffer: !$A.arr(byte, l, 4096)): [size:nat | size <= 4096] int size =
  case+ $E.args_read(buffer, 4096) of
  | ~$R.some(size) => size
  | ~$R.none() => 0

(* Where the argument starting at start ends (its NUL), within size *)
fun _argument_end {l:agz}{start:nat}{size:nat | start <= size; size <= 4096} .<size - start>.
  (bytes: !$A.borrow(byte, l, 4096), start: int start, size: int size)
  : [stop:nat | start <= stop; stop <= size] int stop =
  if start >= size then start
  else if byte2int0($A.read<byte>(bytes, start)) = 0 then start
  else _argument_end(bytes, start + 1, size)

(* The start of the argument count arguments after the one at start *)
fun _skip_arguments {l:agz}{size:nat | size <= 4096}{start:nat | start <= size}{count:nat} .<count>.
  (bytes: !$A.borrow(byte, l, 4096), size: int size, start: int start, count: int count)
  : [after:nat | after <= size] int after =
  if count <= 0 then start
  else let
    val stop = _argument_end(bytes, start, size)
  in
    if stop >= size then size else _skip_arguments(bytes, size, stop + 1, count - 1)
  end

(* The argument at index (the program is 0): [start, stop), at size when absent *)
fn _argument_range {l:agz}{size:nat | size <= 4096}{index:nat}
  (bytes: !$A.borrow(byte, l, 4096), size: int size, index: int index)
  : [start,stop:nat | start <= stop; stop <= size] @(int start, int stop) = let
  val start = _skip_arguments(bytes, size, 0, index)
  val stop = _argument_end(bytes, start, size)
in @(start, stop) end

(* Whether bytes[start, stop) is exactly literal *)
fn _is {literal_size:nat}{l:agz}{start:nat}{stop:int | start <= stop; stop <= 4096}
  (bytes: !$A.borrow(byte, l, 4096), start: int start, stop: int stop, literal: string literal_size): bool = let
  val literal_length = g1u2i(string1_length(literal))
  fun loop {literal_size:nat}{j:nat | j <= literal_size} .<literal_size - j>.
    (bytes: !$A.borrow(byte, l, 4096), start: int start, stop: int stop,
     literal: string literal_size, literal_length: int literal_size, j: int j): bool =
    if j >= literal_length then true
    else if start + j >= stop then false
    else if byte2int0($A.read<byte>(bytes, start + j)) <> char2int0(string_get_at(literal, j)) then false
    else loop(bytes, start, stop, literal, literal_length, j + 1)
in stop - start = literal_length && loop(bytes, start, stop, literal, literal_length, 0) end

(* The arguments' bytes [start, stop) as a builder *)
fn _range_text {l:agz}{start:nat}{stop:int | start <= stop; stop <= 4096}
  (arguments: !$A.borrow(byte, l, 4096), start: int start, stop: int stop): $B.builder_v = let
  var out : $B.builder_v = $B.create()
  val () = _put_range(arguments, start, stop, 4096, out)
in out end

(* ============================================================
   Running a program
   ============================================================ *)

fn _argument (text: $B.builder_v): $P.arg_entry = let
  val @(array, size) = $B.into_arr(text)
in @(array, size) end

fn _argument_of {text_size:nat} (text: string text_size): $P.arg_entry = _argument(_builder_of(text))

fn _arguments2 (first: $P.arg_entry, second: $P.arg_entry): $L.listv($P.arg_entry) =
  $L.list_vt_cons(first, $L.list_vt_cons(second, $L.list_vt_nil()))

(* The arguments from start on, each as one argument *)
fun _rest {l:agz}{size:nat | size <= 4096}{start:nat | start <= size} .<size - start>.
  (bytes: !$A.borrow(byte, l, 4096), size: int size, start: int start): $L.listv($P.arg_entry) =
  if start >= size then $L.list_vt_nil()
  else let
    val stop = _argument_end(bytes, start, size)
    val first = _argument(_range_text(bytes, start, stop))
  in
    if stop >= size then $L.list_vt_cons(first, $L.list_vt_nil())
    else $L.list_vt_cons(first, _rest(bytes, size, stop + 1))
  end

(* program (found on PATH) with arguments, its stdin /dev/null and its stdout and
   stderr as given (a stream handed over is closed here): its status, ~1 when it could
   not be run. The environment is inherited. Stdout is flushed first, so the lines this
   process printed come before the program's. *)
fn _exec {program_size:nat | program_size < $B.BUILDER_CAP}
  (program: string program_size, arguments: $L.listv($P.arg_entry),
   out: $P.stream_config(false), err: $P.stream_config(false)): int = let
  val () = fileref_flush(stdout_ref)
  val @(nul_proof | path) = $P.path_of_string_proved(program)
  val @(frozen_path, path_borrow) = $A.barr_freeze(path)
  val argv = $L.list_vt_cons(_argument_of(program), arguments)
  val spawned = $P.spawn_inherit_env_proved(nul_proof | path_borrow, argv, $P.dev_null(), out, err)
  val () = $A.cborrow_drop(frozen_path, path_borrow)
  val () = $A.barr_free($A.barr_thaw(frozen_path))
in
  case+ spawned of
  | ~$R.ok(started) => let
      val+ ~$P.spawn_pipes_mk(child, stdin_pipe, stdout_pipe, stderr_pipe) = started
      val () = $P.pipe_end_close(stdin_pipe)
      val () = $P.pipe_end_close(stdout_pipe)
      val () = $P.pipe_end_close(stderr_pipe)
    in (case+ $P.child_wait_outcome(child) of | ~$P.child_exited(code) => code | ~$P.child_signaled(_) => ~1 | ~$P.child_wait_failed(_) => ~1 | ~$P.child_wait_unexpected(_) => ~1) end
  | ~$R.err(_) => ~1
end

(* sleep seconds *)
fn _pause {seconds:nat} (seconds: int seconds): void = let
  var text : $B.builder_v = $B.create()
  val () = _put_int(text, seconds)
  val _ = _exec("sleep", $L.list_vt_cons(_argument(text), $L.list_vt_nil()), $P.inherit(), $P.inherit())
in () end

(* ============================================================
   Files
   ============================================================ *)

(* Whether the file at the path (a builder, consumed) can be opened for reading *)
fn _exists (path: $B.builder_v): bool = let
  val () = _put(path, 0)
  val @(path_array, _) = $B.to_arr(path)
  val @(frozen_path, path_borrow) = $A.freeze<byte>(path_array)
  val found = (case+ $F.file_open(path_borrow, 524288, $F.ReadOnly(), $F.OpenExisting(), 0) of
    | ~$R.err(_) => false
    | ~$R.ok(fd) => let
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      in true end): bool
  val () = $A.drop<byte>(frozen_path, path_borrow)
  val () = $A.free<byte>($A.thaw<byte>(frozen_path))
in found end

(* The file at the path (a builder, consumed) opened for writing *)
fn _open_log (path: $B.builder_v, opening: $F.opening): $R.result($F.fd, $F.io_error) = let
  val () = _put(path, 0)
  val @(array, _) = $B.to_arr(path)
  val @(frozen, view) = $A.freeze<byte>(array)
  val opened = $F.file_open(view, 524288, $F.WriteOnly(), opening, 420)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in opened end

(* where an attempt's output is kept: RUNNER_TEMP, else /tmp, and the name *)
fn _log_text (): $B.builder_v = let
  var out : $B.builder_v = $B.create()
  val is_set = _env("RUNNER_TEMP", out)
  val () = (if ~is_set then _bput(out, "/tmp") else ())
  val () = _bput(out, "/e2e-setup-attempt.log")
in out end

(* ============================================================
   retry
   ============================================================ *)

(* The ERE of a download that failed: npm's and Playwright's words for a connection that
   dropped, curl's numbers for a connection that failed or a body cut short, apt's for a
   package it could not fetch, sdkmanager's for an archive or an index cut short *)
#define NETWORK_PATTERN "code (ECONNRESET|ECONNREFUSED|ECONNABORTED|ETIMEDOUT|ESOCKETTIMEDOUT|EAI_AGAIN|ENOTFOUND|EPIPE|EHOSTUNREACH|ENETUNREACH|FETCH_ERROR|E429|E50[0-9])|network (read|timeout|socket)|socket hang up|Download failed|ECONNRESET|ETIMEDOUT|EAI_AGAIN|curl: \\((7|18|28|35|52|55|56)\\)|Failed to fetch|ZipFile unknown archive|parsing problem|XML document structures must start and end within the same entity"

(* "N" as an argument: --name=N *)
fn _number_argument {head_size:nat}{high:nat}
  (head: string head_size, number: int high): $P.arg_entry = let
  var out : $B.builder_v = $B.create()
  val () = _bput(out, head)
  val () = _put_int(out, number)
in _argument(out) end

(* The value of an environment variable, empty when it is not set, as one argument *)
fn _asan_value {name_size:pos | name_size < 1048576} (name: string name_size): $P.arg_entry = let
  var text : $B.builder_v = $B.create()
  val _ = _env(name, text)
in _argument(text) end

(* ASAN_DIR and ".zip": where the download is kept *)
fn _asan_zip (): $P.arg_entry = let
  var zip : $B.builder_v = $B.create()
  val _ = _env("ASAN_DIR", zip)
  val () = _bput(zip, ".zip")
in _argument(zip) end

(* The program and arguments of the command (kind 0: the arguments from start on; 1: npm
   ci; 2: playwright install; 3 to 7: the steps of asan), for env *)
fn _command {l:agz}{size:nat | size <= 4096}{start:nat | start <= size}
  (kind: int, bytes: !$A.borrow(byte, l, 4096), size: int size, start: int start): $L.listv($P.arg_entry) =
  if kind = 1 then let
    val retries = _number_env("E2E_NPM_FETCH_RETRIES", 5, 0, 20)
    val minimum = _number_env("E2E_NPM_RETRY_MIN_MS", 10000, 0, 600000)
    val maximum = _number_env("E2E_NPM_RETRY_MAX_MS", 60000, 0, 600000)
  in
    $L.list_vt_cons(_argument_of("npm"), $L.list_vt_cons(_argument_of("ci"),
    $L.list_vt_cons(_argument_of("--no-audit"), $L.list_vt_cons(_argument_of("--no-fund"),
    $L.list_vt_cons(_number_argument("--fetch-retries=", retries),
    _arguments2(_number_argument("--fetch-retry-mintimeout=", minimum),
      _number_argument("--fetch-retry-maxtimeout=", maximum)))))))
  end
  else if kind = 2 then
    $L.list_vt_cons(_argument_of("node_modules/.bin/playwright"),
      _arguments2(_argument_of("install"), _argument_of("chromium")))
  else if kind = 3 then
    $L.list_vt_cons(_argument_of("curl"), $L.list_vt_cons(_argument_of("-fsSL"),
    $L.list_vt_cons(_argument_of("--connect-timeout"), $L.list_vt_cons(_argument_of("30"),
    $L.list_vt_cons(_argument_of("--max-time"), $L.list_vt_cons(_argument_of("600"),
    $L.list_vt_cons(_argument_of("-o"), _arguments2(_asan_zip(), _asan_value("ASAN_URL")))))))))
  else if kind = 4 then
    $L.list_vt_cons(_argument_of("sha256sum"), $L.list_vt_cons(_asan_zip(), $L.list_vt_nil()))
  else if kind = 5 then
    $L.list_vt_cons(_argument_of("unzip"), $L.list_vt_cons(_argument_of("-q"),
    $L.list_vt_cons(_asan_zip(), $L.list_vt_cons(_argument_of("-d"), $L.list_vt_cons(_asan_value("ASAN_DIR"),
    $L.list_vt_cons(_argument_of("chrome"), $L.list_vt_cons(_argument_of("*.pak"),
    $L.list_vt_cons(_argument_of("icudtl.dat"), $L.list_vt_cons(_argument_of("*.bin"),
    $L.list_vt_cons(_argument_of("*.so"), $L.list_vt_cons(_argument_of("libvulkan.so.1"),
    $L.list_vt_cons(_argument_of("locales/*"), $L.list_vt_cons(_argument_of("chrome_crashpad_handler"),
      $L.list_vt_cons(_argument_of("vk_swiftshader_icd.json"), $L.list_vt_nil()))))))))))))))
  else if kind = 6 then
    $L.list_vt_cons(_argument_of("rm"), _arguments2(_argument_of("-f"), _asan_zip()))
  else if kind = 7 then
    $L.list_vt_cons(_argument_of("sudo"), $L.list_vt_cons(_argument_of("apt-get"),
    $L.list_vt_cons(_argument_of("install"), $L.list_vt_cons(_argument_of("-y"),
    $L.list_vt_cons(_argument_of("-q"), $L.list_vt_cons(_argument_of("-o"),
    $L.list_vt_cons(_argument_of("Acquire::Retries=3"), $L.list_vt_cons(_argument_of("-o"),
    $L.list_vt_cons(_argument_of("Acquire::http::Timeout=30"), $L.list_vt_cons(_argument_of("-o"),
      _arguments2(_argument_of("Acquire::https::Timeout=30"), _argument_of("libpci3"))))))))))))
  else _rest(bytes, size, start)

(* The label (kind 0: the arguments' bytes [start, stop)) *)
fn _label {l:agz}{start:nat}{stop:int | start <= stop; stop <= 4096}
  (kind: int, bytes: !$A.borrow(byte, l, 4096), start: int start, stop: int stop): $B.builder_v =
  if kind = 1 then _builder_of("npm ci")
  else if kind = 2 then _builder_of("playwright install")
  else if kind = 3 then _builder_of("AddressSanitizer download")
  else if kind = 7 then _builder_of("apt-get install libpci3")
  else _range_text(bytes, start, stop)

(* One attempt: its status, ~1 when the command could not be run, ~2 when the log cannot
   be written. Its stdout and stderr are the log, emptied first. *)
fn _attempt {l:agz}{size:nat | size <= 4096}{start:nat | start <= size}
  (kind: int, bytes: !$A.borrow(byte, l, 4096), size: int size, start: int start): int = let
  val () = (case+ _open_log(_log_text(), $F.CreateOrTruncate()) of
    | ~$R.ok(emptied) => $R.discard<int><$F.io_error>($F.file_close(emptied))
    | ~$R.err(_) => ())
in
  case+ _open_log(_log_text(), $F.CreateOrAppend()) of
  | ~$R.err(_) => ~2
  | ~$R.ok(out_fd) =>
    (case+ _open_log(_log_text(), $F.CreateOrAppend()) of
    | ~$R.err(_) => let
        val () = $R.discard<int><$F.io_error>($F.file_close(out_fd))
      in ~2 end
    | ~$R.ok(err_fd) => _exec("env", _command(kind, bytes, size, start), $P.inherit_fd(out_fd), $P.inherit_fd(err_fd)))
end

(* The log to stdout (the job's log shows an attempt's output when it ends) *)
fn _show_log (): void = let
  val _ = _exec("cat", $L.list_vt_cons(_argument(_log_text()), $L.list_vt_nil()), $P.inherit(), $P.inherit())
in () end

(* Whether the log names a download that failed *)
fn _network_failure (): bool =
  _exec("grep", $L.list_vt_cons(_argument_of("-Eq"), _arguments2(_argument_of(NETWORK_PATTERN), _argument(_log_text()))),
    $P.dev_null(), $P.dev_null()) = 0

(* ::error:: or ::warning:: LABEL, then the text, to stdout *)
fn _annotate {head_size,tail_size:nat}
  (head: string head_size, label: $B.builder_v, tail: string tail_size): void = let
  var out : $B.builder_v = $B.create()
  val () = _bput(out, head)
  val () = _append(out, label)
  val () = _bput(out, tail)
  val () = _put(out, 10)
in _out(out) end

(* The status the command ends with for a failed attempt's *)
fn _failure (status: int): int = if status > 0 then status else 1

(* Runs the command up to attempts times in all, left of them remaining: 0 when an
   attempt passed, else the status of the last *)
fun _again {l:agz}{size:nat | size <= 4096}{start:nat | start <= size}
  {label_start:nat}{label_stop:int | label_start <= label_stop; label_stop <= 4096}
  {attempt,attempts,left,pause:nat} .<left>.
  (kind: int, bytes: !$A.borrow(byte, l, 4096), size: int size, start: int start,
   label_start: int label_start, label_stop: int label_stop,
   attempt: int attempt, attempts: int attempts, left: int left, pause: int pause): int = let
  val status = _attempt(kind, bytes, size, start)
  val () = (if status = ~2 then _annotate("::error::", _label(kind, bytes, label_start, label_stop),
      " could not write the log of its attempt\n") else _show_log())
in
  if status = 0 then 0
  else if status = ~2 then 1
  else if ~_network_failure() then let
    val () = _annotate("::error::", _label(kind, bytes, label_start, label_stop),
      " failed, and not from the network: trying again would change nothing")
  in _failure(status) end
  else if left <= 1 then let
    var message : $B.builder_v = $B.create()
    val () = _bput(message, "::error::")
    val () = _append(message, _label(kind, bytes, label_start, label_stop))
    val () = _bput(message, " failed ")
    val () = _put_int(message, attempts)
    val () = _bput(message,
      " times on a download (the connection dropped, or an archive was cut short, each time); nothing was tested\n")
    val () = _out(message)
  in _failure(status) end
  else let
    var message : $B.builder_v = $B.create()
    val () = _bput(message, "::warning::")
    val () = _append(message, _label(kind, bytes, label_start, label_stop))
    val () = _bput(message, ": the download failed (try ")
    val () = _put_int(message, attempt)
    val () = _bput(message, " of ")
    val () = _put_int(message, attempts)
    val () = _bput(message, "); again in ")
    val () = _put_int(message, pause)
    val () = _bput(message, "s\n")
    val () = _out(message)
    val () = _pause(pause)
  in
    _again(kind, bytes, size, start, label_start, label_stop, attempt + 1, attempts, left - 1, pause * 2)
  end
end

(* Runs the command for kind (1: npm ci, 2: playwright install) or the arguments' (0): 0 or the status *)
fn _retry {l:agz}{size:nat | size <= 4096}{start:nat | start <= size}
  {label_start:nat}{label_stop:int | label_start <= label_stop; label_stop <= 4096}
  (kind: int, bytes: !$A.borrow(byte, l, 4096), size: int size, start: int start,
   label_start: int label_start, label_stop: int label_stop): int = let
  val attempts = _number_env("E2E_ATTEMPTS", 3, 1, 9)
  val pause = _number_env("E2E_PAUSE_S", 15, 0, 3600)
in _again(kind, bytes, size, start, label_start, label_stop, 1, attempts, attempts, pause) end

(* ============================================================
   npm-ci and browsers
   ============================================================ *)

fn _npm_ci {l:agz}{size:nat | size <= 4096}
  (bytes: !$A.borrow(byte, l, 4096), size: int size): int =
  if ~_exists(_builder_of("package.json")) then let
    val () = _out_text("::error::no package.json in the working directory\n")
  in 1 end
  else if ~_exists(_builder_of("package-lock.json")) then let
    val () = _out_text("::error::no package-lock.json in the working directory: run npm install and commit the lock; the e2e jobs install exactly it\n")
  in 1 end
  else _retry(1, bytes, size, size, 0, 0)

fn _browsers {l:agz}{size:nat | size <= 4096}
  (bytes: !$A.borrow(byte, l, 4096), size: int size): int = let
  var directory : $B.builder_v = $B.create()
  val is_set = _env("PLAYWRIGHT_BROWSERS_PATH", directory)
  val () = $B.builder_free(directory)
in
  if ~is_set then let
    val () = _out_text("::error::PLAYWRIGHT_BROWSERS_PATH, the browsers directory, is not set\n")
  in 1 end
  else if ~_exists(_builder_of("node_modules/.bin/playwright")) then let
    val () = _out_text("::error::node_modules/.bin/playwright is not there\n")
  in 1 end
  else _retry(2, bytes, size, size, 0, 0)
end

(* ============================================================
   playwright-version and playwright-environment
   ============================================================ *)

(* the first length bytes of the borrow are exactly the literal *)
fn _literal_equal {l:agz}{capacity:pos}{length:nat | length <= capacity}{literal_size:nat}
  (bytes: !$A.borrow(byte, l, capacity), length: int length, literal: string literal_size): bool = let
  val literal_length = g1u2i(string1_length(literal))
  fun loop {literal_size:nat}{j:nat | j <= literal_size} .<literal_size - j>.
    (bytes: !$A.borrow(byte, l, capacity), length: int length, literal: string literal_size,
     literal_length: int literal_size, j: int j): bool =
    if j >= literal_length then true
    else if j >= length then false
    else if byte2int0($A.read<byte>(bytes, j)) <> char2int0(string_get_at(literal, j)) then false
    else loop(bytes, length, literal, literal_length, j + 1)
in length = literal_length && loop(bytes, length, literal, literal_length, 0) end

(* whether the key is exactly the literal; the key consumed *)
fn _key_is {l:agz}{capacity:pos}{length:nat | length <= capacity}{literal_size:nat}
  (key: $A.arr(byte, l, capacity), length: int length, literal: string literal_size): bool = let
  val @(frozen, view) = $A.freeze<byte>(key)
  val same = _literal_equal(view, length, literal)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in same end

(* A value as the reading sees it: an object, a string (decoded, cut at the builder's
   cap) or anything else *)
datavtype shape =
  | shape_object of ([size:nat] $J.json_entries(size))
  | shape_text of ($B.builder_v)
  | shape_other of ()

fn _shape (value: $J.json_v): shape =
  case+ value of
  | ~$J.json_null() => shape_other()
  | ~$J.json_bool(_) => shape_other()
  | ~$J.json_num(number, _, parsed) => let
      val () = $R.option_discard<int>(parsed)
      val () = $A.free<byte>(number)
    in shape_other() end
  | ~$J.json_str(text, length) => let
      var out : $B.builder_v = $B.create()
      val @(frozen, view) = $A.freeze<byte>(text)
      val () = _put_text(view, length, 0, out)
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in shape_text(out) end
  | ~$J.json_arr(items) => let
      val () = $J.json_list_free(items)
    in shape_other() end
  | ~$J.json_obj(entries) => shape_object(entries)

(* the value's text when it is a string, else an empty text; the value consumed *)
fn _text_of (value: $J.json_v): $B.builder_v =
  case+ _shape(value) of
  | ~shape_text(text) => text
  | ~shape_object(entries) => let
      val () = $J.json_entries_free(entries)
    in $B.create() end
  | ~shape_other() => $B.create()

(* the text of the member "version" of an object, empty when it has none *)
fun _version_entries {size:nat} .<size>. (entries: $J.json_entries(size)): $B.builder_v =
  case+ entries of
  | ~$J.json_entries_nil() => $B.create()
  | ~$J.json_entries_cons(key, key_length, value, rest) =>
    if _key_is(key, key_length, "version") then let
      val text = _text_of(value)
      val () = $J.json_entries_free(rest)
    in text end
    else let
      val () = $J.json_free(value)
    in _version_entries(rest) end

(* The version member of the JSON in the n bytes of the borrow *)
fn _version_in {l:agz}{n:pos} (answer: !$A.borrow(byte, l, n), size: int n): $B.builder_v =
  case+ $J.parse_text(answer, size) of
  | ~$R.err(error) => let
      val _ = $J.parse_error_pos(error)
    in $B.create() end
  | ~$R.ok(root) => (case+ _shape(root) of
    | ~shape_object(entries) => _version_entries(entries)
    | ~shape_text(text) => let val () = $B.builder_free(text) in $B.create() end
    | ~shape_other() => $B.create())

(* The version member of the JSON file at the path (a builder, consumed): empty when the
   file cannot be read, is empty, is over 1048576 bytes or is not an object with one *)
fn _version_of_file (path: $B.builder_v): $B.builder_v = let
  val () = _put(path, 0)
  val @(path_array, _) = $B.to_arr(path)
  val @(frozen_path, path_borrow) = $A.freeze<byte>(path_array)
  val text = (case+ $F.file_open(path_borrow, 524288, $F.ReadOnly(), $F.OpenExisting(), 0) of
    | ~$R.err(_) => $B.create()
    | ~$R.ok(fd) => let
        val file_size = (case+ $F.fd_size(fd) of
          | ~$R.ok(size) => size
          | ~$R.err(_) => ~1): [file_size:int | ~1 <= file_size] int file_size
        val found = (if file_size < 1 then $B.create()
          else if file_size > 1048576 then $B.create()
          else let
            val buffer = $A.alloc<byte>(file_size)
            val count = (case+ $F.file_read(fd, buffer, file_size) of
              | ~$R.ok(count) => count
              | ~$R.err(_) => ~1): [count:int] int count
            val @(frozen, view) = $A.freeze<byte>(buffer)
            val read = (if count = file_size then _version_in(view, file_size) else $B.create()): $B.builder_v
            val () = $A.drop<byte>(frozen, view)
            val () = $A.free<byte>($A.thaw<byte>(frozen))
          in read end): $B.builder_v
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      in found end): $B.builder_v
  val () = $A.drop<byte>(frozen_path, path_borrow)
  val () = $A.free<byte>($A.thaw<byte>(frozen_path))
in text end

(* Whether a byte may be in a version: a letter, a digit, . - + *)
fn _version_byte (c: int): bool =
  (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c = 46 || c = 45 || c = 43

(* The number of bytes under 32 (or, for a version, outside _version_byte) in the text, and of dots *)
fn _inspect (text: $B.builder_v, version: bool): @(bool, bool, $B.builder_v) = let
  val @(array, size) = $B.to_arr(text)
  val @(frozen, view) = $A.freeze<byte>(array)
  fun loop {l:agz}{i:nat}{size:nat | i <= size; size <= 524288} .<size - i>.
    (view: !$A.borrow(byte, l, 524288), i: int i, size: int size, version: bool, dots: int): int =
    if i >= size then dots
    else let
      val c = byte2int0($A.read<byte>(view, i))
    in
      if c < 32 then ~1
      else if version && ~_version_byte(c) then ~1
      else loop(view, i + 1, size, version, (if c = 46 then dots + 1 else dots))
    end
  val dots = loop(view, 0, size, version, 0)
  val starts_digit = (if size > 0 then
      (byte2int0($A.read<byte>(view, 0)) >= 48 && byte2int0($A.read<byte>(view, 0)) <= 57) else false): bool
  var out : $B.builder_v = $B.create()
  val () = _put_range(view, 0, size, 524288, out)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in @(dots >= 0, starts_digit && dots >= 2, out) end

(* The value of the variable, else the default; refused (and the second part false) when it holds a control byte *)
fn _setting {name_size:pos | name_size < 1048576}{default_size:nat}
  (name: string name_size, default_text: string default_size): @(bool, $B.builder_v) = let
  var value : $B.builder_v = $B.create()
  val is_set = _env(name, value)
  val () = (if ~is_set then _bput(value, default_text) else ())
  val @(clean, _, text) = _inspect(value, false)
in @(clean, text) end

(* the browsers directory: BROWSERS_PATH, else $HOME/.cache/ms-playwright *)
fn _browsers_path (): @(bool, $B.builder_v) = let
  var chosen : $B.builder_v = $B.create()
  val is_set = _env("BROWSERS_PATH", chosen)
  val has_home = (if is_set then false else _env("HOME", chosen)): bool
  val () = (if is_set then ()
    else if has_home then _bput(chosen, "/.cache/ms-playwright")
    else _bput(chosen, ".cache/ms-playwright"))
  val @(clean, _, text) = _inspect(chosen, false)
in @(clean, text) end

(* the installed version, read again from the file (a builder is consumed by a read) *)
fn _version_text (): $B.builder_v = _version_of_file(_builder_of("node_modules/playwright-core/package.json"))

fn _playwright_version (): int =
  if ~_exists(_builder_of("node_modules/playwright-core/package.json")) then let
    val () = _say_text("::error::node_modules/playwright-core is not there: does package.json depend on @playwright/test?\n")
  in 1 end
  else let
    val @(version_clean, version_ok, version) = _inspect(
      _version_of_file(_builder_of("node_modules/playwright-core/package.json")), true)
    val @(path_clean, path) = _browsers_path()
    val @(head_clean, head) = _setting("KEY_PREFIX", "playwright-browsers-")
  in
    if ~(version_clean && version_ok) then let
      var message : $B.builder_v = $B.create()
      val () = _bput(message, "::error::cannot read a version from '")
      val () = _append(message, version)
      val () = _bput(message, "'\n")
      val () = _emit(message, true)
      val () = $B.builder_free(path)
      val () = $B.builder_free(head)
    in 1 end
    else if ~(path_clean && head_clean) then let
      val () = _say_text("::error::BROWSERS_PATH or KEY_PREFIX holds a control character\n")
      val () = $B.builder_free(version)
      val () = $B.builder_free(path)
      val () = $B.builder_free(head)
    in 1 end
    else let
      var said : $B.builder_v = $B.create()
      val () = _bput(said, "Playwright ")
      val () = _append(said, _version_text())
      val () = _put(said, 10)
      val () = _emit(said, true)
      var lines : $B.builder_v = $B.create()
      val () = _bput(lines, "version=")
      val () = _append(lines, _version_text())
      val () = _bput(lines, "\nbrowsers=")
      val () = _append(lines, path)
      val () = _bput(lines, "\nbrowsers-key=")
      val () = _append(lines, head)
      val () = _append(lines, version)
      val () = _put(lines, 10)
      val () = _out(lines)
    in 0 end
  end

fn _playwright_environment (): int = let
  val @(clean, path) = _browsers_path()
in
  if ~clean then let
    val () = _say_text("::error::BROWSERS_PATH holds a control character\n")
    val () = $B.builder_free(path)
  in 1 end
  else let
    var lines : $B.builder_v = $B.create()
    val () = _bput(lines, "PLAYWRIGHT_BROWSERS_PATH=")
    val () = _append(lines, path)
    val () = _put(lines, 10)
    val () = _out(lines)
  in 0 end
end

(* ============================================================
   asan
   ============================================================ *)

(* One run of the command of kind, its output shown: its status *)
fn _once {l:agz}{size:nat | size <= 4096}
  (kind: int, bytes: !$A.borrow(byte, l, 4096), size: int size): int = let
  val status = _attempt(kind, bytes, size, size)
  val () = (if status = ~2 then _out_text("::error::could not write the log of an attempt\n") else _show_log())
in (if status = ~2 then 1 else status) end

(* Whether the sha256sum line in the log is ASAN_SHA256 and two spaces and the zip *)
fn _asan_matches (): bool = let
  var expected : $B.builder_v = $B.create()
  val _ = _env("ASAN_SHA256", expected)
  val () = _bput(expected, "  ")
  val _ = _env("ASAN_DIR", expected)
  val () = _bput(expected, ".zip")
in
  _exec("grep", $L.list_vt_cons(_argument_of("-Fxq"), _arguments2(_argument(expected), _argument(_log_text()))),
    $P.dev_null(), $P.dev_null()) = 0
end

fn _asan_unpack_and_install {l:agz}{size:nat | size <= 4096}
  (bytes: !$A.borrow(byte, l, 4096), size: int size, directory: $B.builder_v): int = let
  val unpacked = _once(5, bytes, size)
in
  if unpacked <> 0 then let
    val () = $B.builder_free(directory)
    val () = _out_text("::error::the AddressSanitizer build could not be unpacked\n")
  in unpacked end
  else let
    val _ = _once(6, bytes, size)
    val installed = _retry(7, bytes, size, size, 0, 0)
  in
    if installed <> 0 then let
      val () = $B.builder_free(directory)
    in installed end
    else let
      var line : $B.builder_v = $B.create()
      val () = _bput(line, "browser=")
      val () = _append(line, directory)
      val () = _bput(line, "/chrome\n")
      val () = _out(line)
    in 0 end
  end
end

fn _asan {l:agz}{size:nat | size <= 4096}
  (bytes: !$A.borrow(byte, l, 4096), size: int size): int = let
  var url : $B.builder_v = $B.create()
  val has_url = _env("ASAN_URL", url)
  val () = $B.builder_free(url)
  var hash : $B.builder_v = $B.create()
  val has_hash = _env("ASAN_SHA256", hash)
  val () = $B.builder_free(hash)
  val @(clean, directory) = _setting("ASAN_DIR", "")
in
  if ~(has_url && has_hash && clean && $B.length(directory) > 0) then let
    val () = $B.builder_free(directory)
    val () = _out_text("::error::ASAN_URL, ASAN_SHA256 and ASAN_DIR are all required\n")
  in 1 end
  else let
    val downloaded = _retry(3, bytes, size, size, 0, 0)
  in
    if downloaded <> 0 then let
      val () = $B.builder_free(directory)
    in downloaded end
    else let
      val _ = _once(4, bytes, size)
    in
      if ~_asan_matches() then let
        val () = $B.builder_free(directory)
        val () = _out_text("::error::the SHA-256 of the AddressSanitizer download is not the pinned ASAN_SHA256 (the line above is the file's): refused\n")
      in 1 end
      else _asan_unpack_and_install(bytes, size, directory)
    end
  end
end

(* ============================================================
   Texts read whole: a builder's array frozen, read by index below its length
   ============================================================ *)

(* Whether c is a byte of [[:space:]]: tab, newline, vertical tab, form feed, return, space *)
fn _is_space (c: int): bool = c = 32 || (c >= 9 && c <= 13)

(* The first index from i on, below stop, whose byte is not a space; stop when there is none *)
fun _skip_space {l:agz}{i:nat}{stop:int | i <= stop; stop <= 524288} .<stop - i>.
  (view: !$A.borrow(byte, l, 524288), i: int i, stop: int stop): [j:int | i <= j; j <= stop] int j =
  if i >= stop then i
  else if _is_space(byte2int0($A.read<byte>(view, i))) then _skip_space(view, i + 1, stop)
  else i

(* The first index from i on, below stop, whose byte is a space; stop when there is none *)
fun _skip_word {l:agz}{i:nat}{stop:int | i <= stop; stop <= 524288} .<stop - i>.
  (view: !$A.borrow(byte, l, 524288), i: int i, stop: int stop): [j:int | i <= j; j <= stop] int j =
  if i >= stop then i
  else if _is_space(byte2int0($A.read<byte>(view, i))) then i
  else _skip_word(view, i + 1, stop)

(* The first index from i on, below stop, whose byte is c; stop when there is none *)
fun _skip_to {l:agz}{i:nat}{stop:int | i <= stop; stop <= 524288} .<stop - i>.
  (view: !$A.borrow(byte, l, 524288), i: int i, stop: int stop, c: int): [j:int | i <= j; j <= stop] int j =
  if i >= stop then i
  else if byte2int0($A.read<byte>(view, i)) = c then i
  else _skip_to(view, i + 1, stop, c)

(* Whether the bytes from at on, below stop, begin with the literal *)
fn _has_at {l:agz}{at:nat}{stop:int | at <= stop; stop <= 524288}{literal_size:nat}
  (view: !$A.borrow(byte, l, 524288), at: int at, stop: int stop, literal: string literal_size): bool = let
  fun loop {literal_size:nat}{j:nat | j <= literal_size} .<literal_size - j>.
    (view: !$A.borrow(byte, l, 524288), at: int at, stop: int stop,
     literal: string literal_size, literal_length: int literal_size, j: int j): bool =
    if j >= literal_length then true
    else if at + j >= stop then false
    else if byte2int0($A.read<byte>(view, at + j)) <> char2int0(string_get_at(literal, j)) then false
    else loop(view, at, stop, literal, literal_length, j + 1)
in loop(view, at, stop, literal, g1u2i(string1_length(literal)), 0) end

(* Whether first[start, stop) is the size bytes of second *)
fn _same_text {l1,l2:agz}{start:nat}{stop:int | start <= stop; stop <= 524288}{size:nat | size <= 524288}
  (first: !$A.borrow(byte, l1, 524288), start: int start, stop: int stop,
   second: !$A.borrow(byte, l2, 524288), size: int size): bool = let
  fun loop {start:nat}{size:nat | start + size <= 524288; size <= 524288}{j:nat | j <= size} .<size - j>.
    (first: !$A.borrow(byte, l1, 524288), start: int start,
     second: !$A.borrow(byte, l2, 524288), size: int size, j: int j): bool =
    if j >= size then true
    else if byte2int0($A.read<byte>(first, start + j)) <> byte2int0($A.read<byte>(second, j)) then false
    else loop(first, start, second, size, j + 1)
in if stop - start = size then loop(first, start, second, size, 0) else false end

(* view[start, stop) as a builder *)
fn _slice {l:agz}{start:nat}{stop:int | start <= stop; stop <= 524288}
  (view: !$A.borrow(byte, l, 524288), start: int start, stop: int stop): $B.builder_v = let
  var out : $B.builder_v = $B.create()
  val () = _put_range(view, start, stop, 524288, out)
in out end

(* the directory, a slash and the name *)
fn _path {l:agz}{size:nat | size <= 524288}{name_size:nat}
  (directory: !$A.borrow(byte, l, 524288), directory_size: int size, name: string name_size): $B.builder_v = let
  var out : $B.builder_v = $B.create()
  val () = _put_range(directory, 0, directory_size, 524288, out)
  val () = _put(out, 47)
  val () = _bput(out, name)
in out end

(* the directory, a slash and names[start, stop) *)
fn _path_in {l,ln:agz}{size:nat | size <= 524288}{start:nat}{stop:int | start <= stop; stop <= 524288}
  (directory: !$A.borrow(byte, l, 524288), directory_size: int size,
   names: !$A.borrow(byte, ln, 524288), start: int start, stop: int stop): $B.builder_v = let
  var out : $B.builder_v = $B.create()
  val () = _put_range(directory, 0, directory_size, 524288, out)
  val () = _put(out, 47)
  val () = _put_range(names, start, stop, 524288, out)
in out end

(* a number in decimal, any sign *)
fn _put_number (out: !$B.builder_v >> $B.builder_v, number: int): void =
  if $B.length(out) + 11 <= 524288 then $B.put_int(out, number) else ()

(* ============================================================
   Files and the output of a program
   ============================================================ *)

(* At most wanted bytes read from the file *)
fn _read_some {wanted:pos | wanted <= 1048576} (fd: !$F.fd, wanted: int wanted): $B.builder_v = let
  val buffer = $A.alloc<byte>(wanted)
  val count = (case+ $F.file_read(fd, buffer, wanted) of
    | ~$R.ok(count) => count
    | ~$R.err(_) => 0): [count:nat | count <= wanted] int count
  val @(frozen, view) = $A.freeze<byte>(buffer)
  var out : $B.builder_v = $B.create()
  val () = _put_range(view, 0, count, wanted, out)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in out end

(* The bytes of the file at the path (a builder, consumed), its first 1048576 at most (the
   builder keeps 524288): empty when it cannot be read *)
fn _read_file (path: $B.builder_v): $B.builder_v = let
  val () = _put(path, 0)
  val @(path_array, _) = $B.to_arr(path)
  val @(frozen_path, path_borrow) = $A.freeze<byte>(path_array)
  val text = (case+ $F.file_open(path_borrow, 524288, $F.ReadOnly(), $F.OpenExisting(), 0) of
    | ~$R.err(_) => $B.create()
    | ~$R.ok(fd) => let
        val file_size = (case+ $F.fd_size(fd) of
          | ~$R.ok(size) => size
          | ~$R.err(_) => 0): [file_size:nat] int file_size
        val found = (if file_size < 1 then $B.create()
          else let
            val wanted = (if file_size > 1048576 then 1048576 else file_size): [wanted:pos | wanted <= 1048576] int wanted
          in _read_some(fd, wanted) end): $B.builder_v
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      in found end): $B.builder_v
  val () = $A.drop<byte>(frozen_path, path_borrow)
  val () = $A.free<byte>($A.thaw<byte>(frozen_path))
in text end

(* The text (consumed) as the whole of the file at the path (consumed): whether it was written *)
fn _write_file (path: $B.builder_v, text: $B.builder_v): bool = let
  val @(array, size) = $B.to_arr(text)
  val @(frozen, view) = $A.freeze<byte>(array)
  val @(head, tail) = $A.borrow_split<byte>(frozen, view, size)
  val written = (case+ _open_log(path, $F.CreateOrTruncate()) of
    | ~$R.err(_) => false
    | ~$R.ok(fd) => let
        val wrote = (if size > 0 then (case+ $F.file_write(fd, head, size) of
            | ~$R.ok(_) => true
            | ~$R.err(_) => false) else true): bool
        val closed = (case+ $F.file_close(fd) of | ~$R.ok(_) => true | ~$R.err(_) => false): bool
      in wrote && closed end): bool
  val () = $A.drop<byte>(frozen, $A.borrow_join<byte>(frozen, head, tail))
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in written end

(* RUNNER_TEMP, else /tmp, and the name: where this tool keeps a file of its own *)
fn _temp_path {name_size:nat} (name: string name_size): $B.builder_v = let
  var out : $B.builder_v = $B.create()
  val is_set = _env("RUNNER_TEMP", out)
  val () = (if ~is_set then _bput(out, "/tmp") else ())
  val () = _bput(out, name)
in out end

fn _capture_path (): $B.builder_v = _temp_path("/e2e-setup-capture.out")

(* program with arguments, its stdout kept in the capture file (read by _captured) and its
   stderr shown (or not, when quiet): its status, ~2 when the capture file cannot be written *)
fn _capture {program_size:nat | program_size < $B.BUILDER_CAP}
  (program: string program_size, arguments: $L.listv($P.arg_entry), quiet: bool): int =
  case+ _open_log(_capture_path(), $F.CreateOrTruncate()) of
  | ~$R.ok(out_fd) =>
    if quiet then _exec(program, arguments, $P.inherit_fd(out_fd), $P.dev_null())
    else _exec(program, arguments, $P.inherit_fd(out_fd), $P.inherit())
  | ~$R.err(_) => let
      val _ = _exec(program, arguments, $P.dev_null(), $P.dev_null())
    in ~2 end

fn _captured (): $B.builder_v = _read_file(_capture_path())

(* program with arguments, its streams the job's: its status *)
fn _run {program_size:nat | program_size < $B.BUILDER_CAP}
  (program: string program_size, arguments: $L.listv($P.arg_entry)): int =
  _exec(program, arguments, $P.inherit(), $P.inherit())

fn _one (first: $P.arg_entry): $L.listv($P.arg_entry) = $L.list_vt_cons(first, $L.list_vt_nil())

(* rm -rf the path, mkdir -p the path: what each answered is not needed *)
fn _remove (path: $B.builder_v): void = let
  val _ = _run("rm", _arguments2(_argument_of("-rf"), _argument(path)))
in () end

fn _make_directory (path: $B.builder_v): void = let
  val _ = _run("mkdir", _arguments2(_argument_of("-p"), _argument(path)))
in () end

(* Whether the variable is set and not empty, and its value *)
fn _env_text {name_size:pos | name_size < 1048576} (name: string name_size): @(bool, $B.builder_v) = let
  var out : $B.builder_v = $B.create()
  val is_set = _env(name, out)
in @(is_set, out) end

(* The first line of the text (consumed), without its newline *)
fn _first_line (text: $B.builder_v): $B.builder_v = let
  val @(array, size) = $B.to_arr(text)
  val @(frozen, view) = $A.freeze<byte>(array)
  val line = _slice(view, 0, _skip_to(view, 0, size, 10))
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in line end

(* The seconds since 1970 that date prints *)
fn _now (): int = let
  val _ = _capture("date", _one(_argument_of("+%s")), false)
  val @(array, size) = $B.to_arr(_captured())
  val @(frozen, view) = $A.freeze<byte>(array)
  fun loop {l:agz}{i:nat}{size:nat | i <= size; size <= 524288} .<size - i>.
    (view: !$A.borrow(byte, l, 524288), i: int i, size: int size, number: int): int =
    if i >= size then number
    else let
      val digit = _digit_of(byte2int0($A.read<byte>(view, i)))
    in
      if digit < 0 then number
      else if number > 200000000 then number
      else loop(view, i + 1, size, number * 10 + digit)
    end
  val seconds = loop(view, 0, size, 0)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in seconds end

(* Whether the file at the path (a builder, consumed) holds the line exactly *)
fn _holds_line (line: $B.builder_v, path: $B.builder_v): bool =
  _exec("grep", $L.list_vt_cons(_argument_of("-Fxq"), _arguments2(_argument(line), _argument(path))),
    $P.dev_null(), $P.dev_null()) = 0

(* ============================================================
   stall-tools
   ============================================================ *)

(* The index of the '(' that opens the version: at i, or after an old version in brackets
   and a space; stop when the line has none there *)
fn _version_open {l:agz}{i:nat}{stop:int | i <= stop; stop <= 524288}
  (view: !$A.borrow(byte, l, 524288), i: int i, stop: int stop): [j:int | i <= j; j <= stop] int j =
  if i >= stop then stop
  else let
    val c = byte2int0($A.read<byte>(view, i))
  in
    if c = 40 then i
    else if c <> 91 then stop
    else let
      val close = _skip_to(view, i + 1, stop, 93)
    in
      if close >= stop then stop
      else let
        val after = _skip_space(view, close + 1, stop)
      in
        if after = close + 1 then stop
        else if after >= stop then stop
        else if byte2int0($A.read<byte>(view, after)) = 40 then after
        else stop
      end
    end
  end

(* The byte, a colon written %3a *)
fn _put_epoch (out: !$B.builder_v >> $B.builder_v, c: int): void =
  if c = 58 then _bput(out, "%3a") else _put(out, c)

(* view[start, stop) appended to out, a colon written %3a as apt writes an epoch in a file name *)
fun _put_version {l:agz}{start:nat}{stop:int | start <= stop; stop <= 524288} .<stop - start>.
  (view: !$A.borrow(byte, l, 524288), start: int start, stop: int stop, out: !$B.builder_v >> $B.builder_v): void =
  if start >= stop then ()
  else let
    val c = byte2int0($A.read<byte>(view, start))
    val () = _put_epoch(out, c)
  in _put_version(view, start + 1, stop, out) end

(* The line [start, stop) of apt-get -s install, when it is an Inst line, as the .deb apt
   fetches for it (name_version_architecture.deb and a newline) appended to out. The line is
   read as the ERE ^Inst[[:space:]]+(name)[[:space:]]+(\[[^]]*\][[:space:]]+)?\((version)[[:space:]][^[]*\[(arch)\]\) *)
fn _deb_name {l:agz}{start:nat}{stop:int | start <= stop; stop <= 524288}
  (view: !$A.borrow(byte, l, 524288), start: int start, stop: int stop, out: !$B.builder_v >> $B.builder_v): void =
  if stop - start < 5 then ()
  else if ~_has_at(view, start, stop, "Inst") then ()
  else let
    val name_start = _skip_space(view, start + 4, stop)
    val name_stop = _skip_word(view, name_start, stop)
    val after_name = _skip_space(view, name_stop, stop)
  in
    if name_start = start + 4 then ()
    else if name_stop = name_start then ()
    else if after_name = name_stop then ()
    else let
      val version_open = _version_open(view, after_name, stop)
    in
      if version_open >= stop then ()
      else let
        val version_stop = _skip_word(view, version_open + 1, stop)
      in
        if version_stop = version_open + 1 then ()
        else if version_stop >= stop then ()
        else let
          val arch_open = _skip_to(view, version_stop + 1, stop, 91)
        in
          if arch_open >= stop then ()
          else let
            val arch_stop = _skip_to(view, arch_open + 1, stop, 93)
          in
            if arch_stop = arch_open + 1 then ()
            else if arch_stop + 1 >= stop then ()
            else if byte2int0($A.read<byte>(view, arch_stop + 1)) <> 41 then ()
            else let
              val () = _put_range(view, name_start, name_stop, 524288, out)
              val () = _put(out, 95)
              val () = _put_version(view, version_open + 1, version_stop, out)
              val () = _put(out, 95)
              val () = _put_range(view, arch_open + 1, arch_stop, 524288, out)
              val () = _bput(out, ".deb\n")
            in () end
          end
        end
      end
    end
  end

(* The .debs of every Inst line of the text from start on, appended to out *)
fun _deb_names {l:agz}{size:nat | size <= 524288}{start:nat | start <= size} .<size - start>.
  (view: !$A.borrow(byte, l, 524288), size: int size, start: int start, out: !$B.builder_v >> $B.builder_v): void =
  if start >= size then ()
  else let
    val stop = _skip_to(view, start, size, 10)
    val () = _deb_name(view, start, stop, out)
  in if stop >= size then () else _deb_names(view, size, stop + 1, out) end

(* view[start, stop) without its spaces appended to out *)
fun _put_unspaced {l:agz}{start:nat}{stop:int | start <= stop; stop <= 524288} .<stop - start>.
  (view: !$A.borrow(byte, l, 524288), start: int start, stop: int stop, out: !$B.builder_v >> $B.builder_v): void =
  if start >= stop then ()
  else let
    val c = byte2int0($A.read<byte>(view, start))
    val () = (if c <> 32 then _put(out, c) else ())
  in _put_unspaced(view, start + 1, stop, out) end

(* The index after i, when i is below stop *)
fn _past {i:nat}{stop:int | i <= stop} (i: int i, stop: int stop): [j:int | i <= j; j <= stop] int j =
  if i < stop then i + 1 else i

(* The smaller of the two *)
fn _least {n,m:nat} (n: int n, m: int m): [j:nat | j <= n; j <= m] int j = if n < m then n else m

(* The second field ('|' between them) of each line of apt-cache madison from start on,
   without its spaces, joined by a space: the versions the index has *)
fun _index_lines {l:agz}{size:nat | size <= 524288}{start:nat | start <= size} .<size - start>.
  (view: !$A.borrow(byte, l, 524288), size: int size, start: int start, first: bool,
   out: !$B.builder_v >> $B.builder_v): void =
  if start >= size then ()
  else let
    val stop = _skip_to(view, start, size, 10)
    val bar = _skip_to(view, start, stop, 124)
    val () = (if ~first then _put(out, 32) else ())
    val field_start = _past(bar, stop)
    val () = _put_unspaced(view, field_start, _skip_to(view, field_start, stop, 124), out)
  in if stop >= size then () else _index_lines(view, size, stop + 1, false, out) end

(* Whether a word of the text from start on (words are apart by spaces) is the size bytes of word *)
fun _has_word {l,lw:agz}{size:nat | size <= 524288}{start:nat | start <= size}{word_size:nat | word_size <= 524288}
  .<size - start>.
  (view: !$A.borrow(byte, l, 524288), size: int size, start: int start,
   word: !$A.borrow(byte, lw, 524288), word_size: int word_size): bool = let
  val word_start = _skip_space(view, start, size)
in
  if word_start >= size then false
  else let
    val word_stop = _skip_word(view, word_start + 1, size)
  in
    if _same_text(view, word_start, word_stop, word, word_size) then true
    else _has_word(view, size, word_stop, word, word_size)
  end
end

(* What a call answered that could not be run: the shell's number for it *)
fn _status_of (status: int): int = if status < 0 then 127 else status

(* The label of the packages of group (0: gdb and elfutils, 1: libc6-dbg, 2: rr, else the update) *)
fn _apt_label (out: !$B.builder_v >> $B.builder_v, group: int): void =
  if group = 0 then _bput(out, "gdb, elfutils")
  else if group = 1 then _bput(out, "libc6-dbg")
  else if group = 2 then _bput(out, "rr")
  else _bput(out, "apt-get update")

(* The packages of group: libc6-dbg of exactly the installed libc6, never an upgrade of libc6 *)
fn _apt_packages {l:agz}{size:nat | size <= 524288}
  (group: int, libc: !$A.borrow(byte, l, 524288), libc_size: int size): $L.listv($P.arg_entry) =
  if group = 0 then _arguments2(_argument_of("gdb"), _argument_of("elfutils"))
  else if group = 1 then let
    var request : $B.builder_v = $B.create()
    val () = _bput(request, "libc6-dbg=")
    val () = _put_range(libc, 0, libc_size, 524288, request)
  in _arguments2(_argument_of("--no-upgrade"), _argument(request)) end
  else if group = 2 then _one(_argument_of("rr"))
  else $L.list_vt_nil()

(* The action of mode (0: the simulation, 1: the download, 2: the install, else the update) before rest *)
fn _apt_action (mode: int, rest: $L.listv($P.arg_entry)): $L.listv($P.arg_entry) =
  if mode = 0 then $L.list_vt_cons(_argument_of("-s"), $L.list_vt_cons(_argument_of("install"),
    $L.list_vt_cons(_argument_of("-y"), $L.list_vt_cons(_argument_of("-q"), rest))))
  else if mode = 1 then $L.list_vt_cons(_argument_of("install"), $L.list_vt_cons(_argument_of("-y"),
    $L.list_vt_cons(_argument_of("-q"), $L.list_vt_cons(_argument_of("--download-only"), rest))))
  else if mode = 2 then $L.list_vt_cons(_argument_of("install"), $L.list_vt_cons(_argument_of("-y"),
    $L.list_vt_cons(_argument_of("-q"), rest)))
  else $L.list_vt_cons(_argument_of("update"), $L.list_vt_cons(_argument_of("-q"), rest))

(* sudo's arguments for one bounded call of apt-get: apt's own transfer bounds, and timeout
   around the whole call (a hang guard, never a budget) *)
fn _apt_arguments {l:agz}{size:nat | size <= 524288}{hang,net:nat}
  (mode: int, group: int, libc: !$A.borrow(byte, l, 524288), libc_size: int size,
   hang: int hang, net: int net): $L.listv($P.arg_entry) =
  $L.list_vt_cons(_argument_of("timeout"), $L.list_vt_cons(_argument_of("-k"), $L.list_vt_cons(_argument_of("10"),
  $L.list_vt_cons(_number_argument("", hang), $L.list_vt_cons(_argument_of("apt-get"),
  $L.list_vt_cons(_argument_of("-o"), $L.list_vt_cons(_number_argument("Acquire::http::Timeout=", net),
  $L.list_vt_cons(_argument_of("-o"), $L.list_vt_cons(_number_argument("Acquire::https::Timeout=", net),
  $L.list_vt_cons(_argument_of("-o"), $L.list_vt_cons(_argument_of("Acquire::Retries=3"),
    _apt_action(mode, _apt_packages(group, libc, libc_size)))))))))))))

(* Up to attempts bounded calls of apt-get, this the try-th: 0 when one passed, else the
   status of the last. A call that fails or is stopped makes the next run after a pause that
   grows with the try. *)
fun _apt_attempt {l:agz}{size:nat | size <= 524288}{hang,net,pause,wait:nat}{round:pos}{attempts:pos | round <= attempts}
  .<attempts - round>.
  (mode: int, group: int, libc: !$A.borrow(byte, l, 524288), libc_size: int size,
   hang: int hang, net: int net, pause: int pause, wait: int wait, round: int round, attempts: int attempts): int = let
  val status = _status_of(_run("sudo", _apt_arguments(mode, group, libc, libc_size, hang, net)))
in
  if status = 0 then 0
  else let
    var message : $B.builder_v = $B.create()
    val () = _bput(message, "::warning::")
    val () = _apt_label(message, group)
    val () = (if status = 124 || status = 137 then let
        val () = _bput(message, ": apt-get did not return in ")
        val () = _put_int(message, hang)
      in _bput(message, "s and was stopped (try ") end
      else let
        val () = _bput(message, ": apt-get failed with ")
        val () = _put_number(message, status)
      in _bput(message, " (try ") end)
    val () = _put_int(message, round)
    val () = _bput(message, " of ")
    val () = _put_int(message, attempts)
    val () = _bput(message, ")\n")
    val () = _out(message)
  in
    if round >= attempts then status
    else let
      val () = _pause(wait)
    in _apt_attempt(mode, group, libc, libc_size, hang, net, pause, wait + pause, round + 1, attempts) end
  end
end

(* The settings of the apt calls: E2E_APT_HANG_S (600), E2E_APT_NET_S (30), E2E_PAUSE_S (5), E2E_ATTEMPTS (3) *)
fn _apt_call {l:agz}{size:nat | size <= 524288}
  (mode: int, group: int, libc: !$A.borrow(byte, l, 524288), libc_size: int size): int =
  _apt_attempt(mode, group, libc, libc_size,
    _number_env("E2E_APT_HANG_S", 600, 1, 86400), _number_env("E2E_APT_NET_S", 30, 1, 3600),
    _number_env("E2E_PAUSE_S", 5, 0, 3600), _number_env("E2E_PAUSE_S", 5, 0, 3600), 1, _number_env("E2E_ATTEMPTS", 3, 1, 9))

(* The .debs of group into apt's archives (a package there asks the mirror for nothing): 0
   or the status of the last call, and whether the index was updated in the run. The one
   apt-get update (pwa#360): once in a run, when a download ended with apt's own error, 100
   (a file the image's index names and the mirror no longer has, quire#1122), and the
   download is then made once more. A call the hang guard stopped updates nothing. *)
fn _fetched {l:agz}{size:nat | size <= 524288}
  (group: int, libc: !$A.borrow(byte, l, 524288), libc_size: int size, updated: bool): @(int, bool) = let
  val status = _apt_call(1, group, libc, libc_size)
in
  if status = 0 then @(0, updated)
  else if updated then @(status, updated)
  else if status <> 100 then @(status, updated)
  else let
    val update = _apt_call(3, 3, libc, libc_size)
  in
    if update <> 0 then @(update, true)
    else @(_apt_call(1, group, libc, libc_size), true)
  end
end

(* libc6-dbg fetched as _fetched does; a version the index does not have after the update is
   said with the ones it has (quire#1122) *)
fn _libc_fetched {l:agz}{size:nat | size <= 524288}
  (libc: !$A.borrow(byte, l, 524288), libc_size: int size, updated: bool): @(int, bool) = let
  val @(status, updated) = _fetched(1, libc, libc_size, updated)
in
  if status = 0 then @(0, updated)
  else let
    val _ = _capture("apt-cache", _arguments2(_argument_of("madison"), _argument_of("libc6-dbg")), false)
    val @(answer_array, answer_size) = $B.to_arr(_captured())
    val @(answer_frozen, answer) = $A.freeze<byte>(answer_array)
    var versions : $B.builder_v = $B.create()
    val () = _index_lines(answer, answer_size, 0, true, versions)
    val () = $A.drop<byte>(answer_frozen, answer)
    val () = $A.free<byte>($A.thaw<byte>(answer_frozen))
    val @(versions_array, versions_size) = $B.to_arr(versions)
    val @(versions_frozen, versions_view) = $A.freeze<byte>(versions_array)
    val () = (if _has_word(versions_view, versions_size, 0, libc, libc_size) then ()
      else let
        var message : $B.builder_v = $B.create()
        val () = _bput(message, "::error::libc6-dbg=")
        val () = _put_range(libc, 0, libc_size, 524288, message)
        val () = _bput(message, " was asked for and is not in the index after an update (it has: ")
        val () = _put_range(versions_view, 0, versions_size, 524288, message)
        val () = _bput(message, ")\n")
      in _out(message) end)
    val () = $A.drop<byte>(versions_frozen, versions_view)
    val () = $A.free<byte>($A.thaw<byte>(versions_frozen))
  in @(status, updated) end
end

(* ::error:: for the tool, with the status of the last apt-get call *)
fn _tool_failed {name_size:nat} (name: string name_size, status: int): void = let
  var message : $B.builder_v = $B.create()
  val () = _bput(message, "::error::")
  val () = _bput(message, name)
  val () = _bput(message, " could not be installed: apt-get failed with status ")
  val () = _put_number(message, status)
  val () = _put(message, 10)
in _out(message) end

(* The installed libc6's version, from dpkg *)
fn _libc_version (): $B.builder_v = let
  val _ = _capture("dpkg-query", $L.list_vt_cons(_argument_of("-W"),
    _arguments2(_argument_of("-f=${Version}"), _argument_of("libc6"))), false)
in _first_line(_captured()) end

(* E2E_STALL_STATE, else RUNNER_TEMP (else /tmp) and /stall-tools-state *)
fn _stall_state (): $B.builder_v = let
  var out : $B.builder_v = $B.create()
  val is_set = _env("E2E_STALL_STATE", out)
  val () = (if ~is_set then let
      val has_temp = _env("RUNNER_TEMP", out)
      val () = (if ~has_temp then _bput(out, "/tmp") else ())
    in _bput(out, "/stall-tools-state") end else ())
in out end

(* The packages resolved into the state's expected, a .deb a line, sorted, by apt-get -s
   install, which reads the lists the runner image has and asks no mirror (pwa#360); once a run
   of the job (the state's prepared says it was) *)
fn _prepare {l,ls:agz}{size,state_size:nat | size <= 524288; state_size <= 524288}
  (state: !$A.borrow(byte, ls, 524288), state_size: int state_size,
   libc: !$A.borrow(byte, l, 524288), libc_size: int size): void =
  if _exists(_path(state, state_size, "prepared")) then ()
  else let
    val () = _remove(_path(state, state_size, ""))
    val () = _make_directory(_path(state, state_size, ""))
    val hang = _number_env("E2E_APT_HANG_S", 600, 1, 86400)
    val net = _number_env("E2E_APT_NET_S", 30, 1, 3600)
    var debs : $B.builder_v = $B.create()
    fn simulated {l:agz}{size:nat | size <= 524288}{hang,net:nat}
      (group: int, libc: !$A.borrow(byte, l, 524288), libc_size: int size, hang: int hang, net: int net,
       out: !$B.builder_v >> $B.builder_v): void = let
      val _ = _capture("sudo", _apt_arguments(0, group, libc, libc_size, hang, net), true)
      val @(array, answer_size) = $B.to_arr(_captured())
      val @(frozen, answer) = $A.freeze<byte>(array)
      val () = _deb_names(answer, answer_size, 0, out)
      val () = $A.drop<byte>(frozen, answer)
    in $A.free<byte>($A.thaw<byte>(frozen)) end
    val () = simulated(0, libc, libc_size, hang, net, debs)
    val () = simulated(1, libc, libc_size, hang, net, debs)
    val () = simulated(2, libc, libc_size, hang, net, debs)
    val _ = _write_file(_capture_path(), debs)
    val _ = _run("sort", $L.list_vt_cons(_argument_of("-u"), $L.list_vt_cons(_argument_of("-o"),
      _arguments2(_argument(_path(state, state_size, "expected")), _argument(_capture_path())))))
  in
    case+ _open_log(_path(state, state_size, "prepared"), $F.CreateOrTruncate()) of
    | ~$R.ok(fd) => $R.discard<int><$F.io_error>($F.file_close(fd))
    | ~$R.err(_) => ()
  end

(* The key: stall-tools-<RUNNER_OS, linux>-<RUNNER_ARCH, x64>-libc6-<the installed libc6>-<the
   count of the packages>-<16 hex of the SHA-256 of their list>, so it names their versions *)
fn _stall_key {l,ls:agz}{size,state_size:nat | size <= 524288; state_size <= 524288}
  (state: !$A.borrow(byte, ls, 524288), state_size: int state_size,
   libc: !$A.borrow(byte, l, 524288), libc_size: int size): int = let
  val @(list_array, list_size) = $B.to_arr(_read_file(_path(state, state_size, "expected")))
  val @(list_frozen, list) = $A.freeze<byte>(list_array)
  fun lines {l:agz}{size:nat | size <= 524288}{start:nat | start <= size} .<size - start>.
    (list: !$A.borrow(byte, l, 524288), size: int size, start: int start, count: int): int =
    if start >= size then count
    else let
      val stop = _skip_to(list, start, size, 10)
    in if stop >= size then count + 1 else lines(list, size, stop + 1, count + 1) end
  val count = lines(list, list_size, 0, 0)
  val () = $A.drop<byte>(list_frozen, list)
  val () = $A.free<byte>($A.thaw<byte>(list_frozen))
  val _ = _capture("sha256sum", _one(_argument(_path(state, state_size, "expected"))), false)
  val @(sum_array, sum_size) = $B.to_arr(_captured())
  val @(sum_frozen, sum) = $A.freeze<byte>(sum_array)
  var line : $B.builder_v = $B.create()
  val () = _bput(line, "key=stall-tools-")
  val () = (if ~_env("RUNNER_OS", line) then _bput(line, "linux") else ())
  val () = _put(line, 45)
  val () = (if ~_env("RUNNER_ARCH", line) then _bput(line, "x64") else ())
  val () = _bput(line, "-libc6-")
  val () = _put_range(libc, 0, libc_size, 524288, line)
  val () = _put(line, 45)
  val () = _put_number(line, count)
  val () = _put(line, 45)
  val () = _put_range(sum, 0, _least(sum_size, 16), 524288, line)
  val () = _put(line, 10)
  val () = $A.drop<byte>(sum_frozen, sum)
  val () = $A.free<byte>($A.thaw<byte>(sum_frozen))
  val () = _out(line)
in 0 end

(* Each .deb of the list from start on that the cache holds copied to apt's archives:
   the count of the list's packages and of the ones the cache held *)
fun _restore {l,ld,la:agz}{size:nat | size <= 524288}{start:nat | start <= size}
  {debs_size,archives_size:nat | debs_size <= 524288; archives_size <= 524288} .<size - start>.
  (list: !$A.borrow(byte, l, 524288), size: int size, start: int start,
   debs: !$A.borrow(byte, ld, 524288), debs_size: int debs_size,
   archives: !$A.borrow(byte, la, 524288), archives_size: int archives_size,
   total: int, cached: int): @(int, int) =
  if start >= size then @(total, cached)
  else let
    val stop = _skip_to(list, start, size, 10)
    val found = _exists(_path_in(debs, debs_size, list, start, stop))
    val () = (if found then let
        val _ = _run("sudo", $L.list_vt_cons(_argument_of("cp"), $L.list_vt_cons(_argument_of("-f"),
          _arguments2(_argument(_path_in(debs, debs_size, list, start, stop)),
            _argument(_path_in(archives, archives_size, list, start, stop))))))
      in () end else ())
    val cached = (if found then cached + 1 else cached): int
  in
    if stop >= size then @(total + 1, cached)
    else _restore(list, size, stop + 1, debs, debs_size, archives, archives_size, total + 1, cached)
  end

(* Each .deb of the list from start on copied from apt's archives to the cache; at the first
   that cannot be, the cache removed, so it holds exactly the resolved packages or nothing *)
fun _keep {l,ld,la:agz}{size:nat | size <= 524288}{start:nat | start <= size}
  {debs_size,archives_size:nat | debs_size <= 524288; archives_size <= 524288} .<size - start>.
  (list: !$A.borrow(byte, l, 524288), size: int size, start: int start,
   debs: !$A.borrow(byte, ld, 524288), debs_size: int debs_size,
   archives: !$A.borrow(byte, la, 524288), archives_size: int archives_size): void =
  if start >= size then ()
  else let
    val stop = _skip_to(list, start, size, 10)
    val copied = _run("cp", $L.list_vt_cons(_argument_of("-f"),
      _arguments2(_argument(_path_in(archives, archives_size, list, start, stop)),
        _argument(_path_in(debs, debs_size, list, start, stop)))))
  in
    if copied <> 0 then _remove(_path(debs, debs_size, ""))
    else if stop >= size then ()
    else _keep(list, size, stop + 1, debs, debs_size, archives, archives_size)
  end

(* The install of the three groups, what the cache holds first; the status of the step *)
fn _stall_install {l,ls,ld,la:agz}{size,state_size,debs_size,archives_size:nat |
    size <= 524288; state_size <= 524288; debs_size <= 524288; archives_size <= 524288}
  (state: !$A.borrow(byte, ls, 524288), state_size: int state_size,
   libc: !$A.borrow(byte, l, 524288), libc_size: int size,
   debs: !$A.borrow(byte, ld, 524288), debs_size: int debs_size,
   archives: !$A.borrow(byte, la, 524288), archives_size: int archives_size, started: int): int = let
  val @(list_array, list_size) = $B.to_arr(_read_file(_path(state, state_size, "expected")))
  val @(list_frozen, list) = $A.freeze<byte>(list_array)
  val @(total, cached) = _restore(list, list_size, 0, debs, debs_size, archives, archives_size, 0, 0)
  var said : $B.builder_v = $B.create()
  val () = _bput(said, "Stall tools: ")
  val () = _put_number(said, cached)
  val () = _bput(said, " of ")
  val () = _put_number(said, total)
  val () = _bput(said, " packages restored from the cache\n")
  val () = _out(said)
  val @(gdb_fetched, updated) = _fetched(0, libc, libc_size, false)
  val () = (if gdb_fetched <> 0 then let
      val () = _tool_failed("gdb", gdb_fetched)
    in _tool_failed("elfutils", gdb_fetched) end else ())
  val @(libc_fetched, updated) = _libc_fetched(libc, libc_size, updated)
  val () = (if libc_fetched <> 0 then _tool_failed("libc6-dbg", libc_fetched) else ())
  val @(rr_fetched, _) = _fetched(2, libc, libc_size, updated)
  val () = (if rr_fetched <> 0 then _tool_failed("rr", rr_fetched) else ())
  val all_fetched = (gdb_fetched = 0 && libc_fetched = 0 && rr_fetched = 0): bool
  val () = (if cached <> total && all_fetched then let
      val () = _remove(_path(debs, debs_size, ""))
      val () = _make_directory(_path(debs, debs_size, ""))
    in _keep(list, list_size, 0, debs, debs_size, archives, archives_size) end else ())
  val () = $A.drop<byte>(list_frozen, list)
  val () = $A.free<byte>($A.thaw<byte>(list_frozen))
  val gdb_installed = (if gdb_fetched <> 0 then gdb_fetched else _apt_call(2, 0, libc, libc_size)): int
  val () = (if gdb_fetched = 0 && gdb_installed <> 0 then let
      val () = _tool_failed("gdb", gdb_installed)
    in _tool_failed("elfutils", gdb_installed) end else ())
  val libc_installed = (if libc_fetched <> 0 then libc_fetched else _apt_call(2, 1, libc, libc_size)): int
  val () = (if libc_fetched = 0 && libc_installed <> 0 then _tool_failed("libc6-dbg", libc_installed) else ())
  (* rr is its own install: a package that is missing must not take gdb with it *)
  val rr_installed = (if rr_fetched <> 0 then rr_fetched else _apt_call(2, 2, libc, libc_size)): int
  val () = (if rr_fetched = 0 && rr_installed <> 0 then _tool_failed("rr", rr_installed) else ())
  var done : $B.builder_v = $B.create()
  val () = _bput(done, "Install gdb: installed=")
  val () = (if gdb_installed = 0 then _bput(done, "yes after ") else _bput(done, "no after "))
  val () = _put_number(done, _now() - started)
  val () = _bput(done, " s\n")
  val () = _out(done)
in
  if gdb_installed = 0 && libc_installed = 0 && rr_installed = 0 then 0 else 1
end

(* stall-tools key (install false) or install *)
fn _stall_tools (install: bool): int = let
  val started = _now()
  val @(libc_array, libc_size) = $B.to_arr(_libc_version())
  val @(libc_frozen, libc) = $A.freeze<byte>(libc_array)
  val @(state_array, state_size) = $B.to_arr(_stall_state())
  val @(state_frozen, state) = $A.freeze<byte>(state_array)
  val @(has_debs, debs_text) = _env_text("STALL_DEBS_DIR")
  val status = (if install && ~has_debs then let
      val () = $B.builder_free(debs_text)
      val () = _out_text("::error::STALL_DEBS_DIR, the directory of the cached .debs, is not set\n")
    in 1 end
    else let
      val () = _prepare(state, state_size, libc, libc_size)
    in
      if ~install then let
        val () = $B.builder_free(debs_text)
      in _stall_key(state, state_size, libc, libc_size) end
      else let
        val @(archives_clean, archives_text) = _setting("E2E_APT_ARCHIVES", "/var/cache/apt/archives")
        val @(debs_array, debs_size) = $B.to_arr(debs_text)
        val @(debs_frozen, debs) = $A.freeze<byte>(debs_array)
        val @(archives_array, archives_size) = $B.to_arr(archives_text)
        val @(archives_frozen, archives) = $A.freeze<byte>(archives_array)
        val installed = _stall_install(state, state_size, libc, libc_size, debs, debs_size,
          archives, archives_size, started)
        val () = $A.drop<byte>(archives_frozen, archives)
        val () = $A.free<byte>($A.thaw<byte>(archives_frozen))
        val () = $A.drop<byte>(debs_frozen, debs)
        val () = $A.free<byte>($A.thaw<byte>(debs_frozen))
      in installed end
    end): int
  val () = $A.drop<byte>(state_frozen, state)
  val () = $A.free<byte>($A.thaw<byte>(state_frozen))
  val () = $A.drop<byte>(libc_frozen, libc)
  val () = $A.free<byte>($A.thaw<byte>(libc_frozen))
in status end

(* ============================================================
   japanese-font
   ============================================================ *)

#define FONT_PACKAGE "fonts-ipafont-gothic"
#define FONT_VERSION "00303-21ubuntu1"
#define FONT_DEB "fonts-ipafont-gothic_00303-21ubuntu1_all.deb"
#define FONT_DEB_SHA256 "71e63f0f88cca672fbb24ed27873d799d8c37233f001aa0bbcdc2f303b1b98a2"
#define FONT_FILES_SHA256 "503af4a8b84d1079b8e2e358dc7f7a7fb8cb7a1f212f35eaef6782dbfc75a55e  ipag.ttf\na63f6153841e56ec9df1b31a54d98d3f41d8aaa1c3d8df30a33502296f5b8068  ipagp.ttf"
#define FONT_URLS "http://archive.ubuntu.com/ubuntu/pool/universe/f/fonts-ipafont/fonts-ipafont-gothic_00303-21ubuntu1_all.deb https://launchpad.net/ubuntu/+archive/primary/+files/fonts-ipafont-gothic_00303-21ubuntu1_all.deb"

(* The variable's value, else the default: a text of any bytes *)
fn _text_env {name_size:pos | name_size < 1048576}{default_size:nat}
  (name: string name_size, default_text: string default_size): $B.builder_v = let
  var out : $B.builder_v = $B.create()
  val is_set = _env(name, out)
  val () = (if ~is_set then _bput(out, default_text) else ())
in out end

(* files[start, sum_stop), two spaces, the directory, a slash, files[name_start, stop) and a
   newline appended to out: nothing for a line with no sum *)
fn _put_sum {l,ld:agz}{start:nat}{sum_stop:int | start <= sum_stop}{name_start:int | sum_stop <= name_start}
  {stop:int | name_start <= stop; stop <= 524288}{directory_size:nat | directory_size <= 524288}
  (files: !$A.borrow(byte, l, 524288), start: int start, sum_stop: int sum_stop, name_start: int name_start,
   stop: int stop, directory: !$A.borrow(byte, ld, 524288), directory_size: int directory_size,
   out: !$B.builder_v >> $B.builder_v): void =
  if sum_stop = start then ()
  else let
    val () = _put_range(files, start, sum_stop, 524288, out)
    val () = _bput(out, "  ")
    val () = _put_range(directory, 0, directory_size, 524288, out)
    val () = _put(out, 47)
    val () = _put_range(files, name_start, stop, 524288, out)
  in _put(out, 10) end

(* The lines "SHA-256  name" of the pinned files from start on, as sha256sum -c reads them,
   each name in the directory, appended to out *)
fun _sums_in {l,ld:agz}{size:nat | size <= 524288}{start:nat | start <= size}{directory_size:nat | directory_size <= 524288}
  .<size - start>.
  (files: !$A.borrow(byte, l, 524288), size: int size, start: int start,
   directory: !$A.borrow(byte, ld, 524288), directory_size: int directory_size,
   out: !$B.builder_v >> $B.builder_v): void =
  if start >= size then ()
  else let
    val stop = _skip_to(files, start, size, 10)
    val sum_stop = _skip_word(files, start, stop)
    val name_start = _skip_space(files, sum_stop, stop)
    val () = _put_sum(files, start, sum_stop, name_start, stop, directory, directory_size, out)
  in if stop >= size then () else _sums_in(files, size, stop + 1, directory, directory_size, out) end

(* Whether the pinned files are in the directory with their pinned bytes *)
fn _fonts_ok {l,ld:agz}{size:nat | size <= 524288}{directory_size:nat | directory_size <= 524288}
  (files: !$A.borrow(byte, l, 524288), size: int size,
   directory: !$A.borrow(byte, ld, 524288), directory_size: int directory_size): bool = let
  var sums : $B.builder_v = $B.create()
  val () = _sums_in(files, size, 0, directory, directory_size, sums)
  val _ = _write_file(_temp_path("/e2e-setup-fonts.sha256"), sums)
in
  _exec("sha256sum", _arguments2(_argument_of("-c"), _argument(_temp_path("/e2e-setup-fonts.sha256"))),
    $P.dev_null(), $P.dev_null()) = 0
end

(* source, middle, a slash and files[start, stop) *)
fn _source_path {l,ls:agz}{source_size:nat | source_size <= 524288}{middle_size:nat}
  {start:nat}{stop:int | start <= stop; stop <= 524288}
  (source: !$A.borrow(byte, ls, 524288), source_size: int source_size, middle: string middle_size,
   files: !$A.borrow(byte, l, 524288), start: int start, stop: int stop): $B.builder_v = let
  var path : $B.builder_v = $B.create()
  val () = _put_range(source, 0, source_size, 524288, path)
  val () = _bput(path, middle)
  val () = _put(path, 47)
  val () = _put_range(files, start, stop, 524288, path)
in path end

(* cp's arguments: each pinned file of the list from start on in the source directory (its
   path, then middle), then the target *)
fun _font_sources {l,ls:agz}{size:nat | size <= 524288}{start:nat | start <= size}
  {source_size:nat | source_size <= 524288}{middle_size:nat} .<size - start>.
  (files: !$A.borrow(byte, l, 524288), size: int size, start: int start,
   source: !$A.borrow(byte, ls, 524288), source_size: int source_size, middle: string middle_size,
   target: $B.builder_v): $L.listv($P.arg_entry) =
  if start >= size then _one(_argument(target))
  else let
    val stop = _skip_to(files, start, size, 10)
    val name_start = _skip_space(files, _skip_word(files, start, stop), stop)
  in
    if name_start >= stop then
      (if stop >= size then _one(_argument(target))
       else _font_sources(files, size, stop + 1, source, source_size, middle, target))
    else let
      val path = _source_path(source, source_size, middle, files, name_start, stop)
    in
      if stop >= size then _arguments2(_argument(path), _argument(target))
      else $L.list_vt_cons(_argument(path), _font_sources(files, size, stop + 1, source, source_size, middle, target))
    end
  end

(* Whether the deb in the work directory is the one pinned by its SHA-256 *)
fn _deb_pinned {lw,lh:agz}{work_size,hash_size:nat | work_size <= 524288; hash_size <= 524288}
  (work: !$A.borrow(byte, lw, 524288), work_size: int work_size,
   hash: !$A.borrow(byte, lh, 524288), hash_size: int hash_size): bool = let
  val _ = _capture("sha256sum", _one(_argument(_path(work, work_size, FONT_DEB))), false)
  var line : $B.builder_v = $B.create()
  val () = _put_range(hash, 0, hash_size, 524288, line)
  val () = _bput(line, "  ")
  val () = _put_range(work, 0, work_size, 524288, line)
  val () = _put(line, 47)
  val () = _bput(line, FONT_DEB)
in _holds_line(line, _capture_path()) end

(* The deb fetched by curl from the first of the URLs from start on (apart by spaces) that
   gives the pinned file, into the work directory: whether one did *)
fun _font_fetch {lu,lw,lh:agz}{size:nat | size <= 524288}{start:nat | start <= size}
  {work_size,hash_size:nat | work_size <= 524288; hash_size <= 524288} .<size - start>.
  (urls: !$A.borrow(byte, lu, 524288), size: int size, start: int start,
   work: !$A.borrow(byte, lw, 524288), work_size: int work_size,
   hash: !$A.borrow(byte, lh, 524288), hash_size: int hash_size): bool = let
  val url_start = _skip_space(urls, start, size)
in
  if url_start >= size then false
  else let
    val url_stop = _skip_word(urls, url_start + 1, size)
    val status = _run("curl", $L.list_vt_cons(_argument_of("-fsSL"), $L.list_vt_cons(_argument_of("--retry"),
      $L.list_vt_cons(_argument_of("3"), $L.list_vt_cons(_argument_of("--retry-all-errors"),
      $L.list_vt_cons(_argument_of("--connect-timeout"), $L.list_vt_cons(_argument_of("20"),
      $L.list_vt_cons(_argument_of("--max-time"), $L.list_vt_cons(_argument_of("300"),
      $L.list_vt_cons(_argument_of("-o"), _arguments2(_argument(_path(work, work_size, FONT_DEB)),
        _argument(_slice(urls, url_start, url_stop)))))))))))))
  in
    if status = 0 && _deb_pinned(work, work_size, hash, hash_size) then true
    else let
      var message : $B.builder_v = $B.create()
      val () = _bput(message, "::warning::")
      val () = _put_range(urls, url_start, url_stop, 524288, message)
      val () = _bput(message, ": not fetched, or not the file pinned by SHA-256\n")
      val () = _out(message)
    in _font_fetch(urls, size, url_stop, work, work_size, hash, hash_size) end
  end
end

(* The fonts fetched into the directory, from the first URL that gives the pinned deb: 0, or 1
   when none did or the fonts in it are not the pinned bytes *)
fn _font_download {l,ld:agz}{size:nat | size <= 524288}{directory_size:nat | directory_size <= 524288}
  (files: !$A.borrow(byte, l, 524288), size: int size,
   directory: !$A.borrow(byte, ld, 524288), directory_size: int directory_size): int = let
  val () = _remove(_path(directory, directory_size, ""))
  val _ = _capture("mktemp", _one(_argument_of("-d")), false)
  val @(work_array, work_size) = $B.to_arr(_first_line(_captured()))
  val @(work_frozen, work) = $A.freeze<byte>(work_array)
  val @(urls_array, urls_size) = $B.to_arr(_text_env("E2E_FONT_URLS", FONT_URLS))
  val @(urls_frozen, urls) = $A.freeze<byte>(urls_array)
  val @(hash_array, hash_size) = $B.to_arr(_text_env("E2E_FONT_DEB_SHA256", FONT_DEB_SHA256))
  val @(hash_frozen, hash) = $A.freeze<byte>(hash_array)
  val fetched = _font_fetch(urls, urls_size, 0, work, work_size, hash, hash_size)
  val () = $A.drop<byte>(hash_frozen, hash)
  val () = $A.free<byte>($A.thaw<byte>(hash_frozen))
  val () = $A.drop<byte>(urls_frozen, urls)
  val () = $A.free<byte>($A.thaw<byte>(urls_frozen))
  val status = (if ~fetched then let
      val () = _out_text("::error::fonts-ipafont-gothic 00303-21ubuntu1 could not be fetched from any URL: the pages would show empty boxes for Japanese\n")
    in 1 end
    else let
      val _ = _run("dpkg-deb", $L.list_vt_cons(_argument_of("-x"),
        _arguments2(_argument(_path(work, work_size, FONT_DEB)), _argument(_path(work, work_size, "files")))))
      val () = _make_directory(_path(directory, directory_size, ""))
      val _ = _run("cp", $L.list_vt_cons(_argument_of("-f"), _font_sources(files, size, 0, work, work_size,
        "/files/usr/share/fonts/opentype/ipafont-gothic", _path(directory, directory_size, ""))))
    in
      if _fonts_ok(files, size, directory, directory_size) then let
        val () = _out_text("Japanese font: fonts-ipafont-gothic 00303-21ubuntu1 downloaded\n")
      in 0 end
      else let
        val () = _out_text("::error::the fonts of fonts-ipafont-gothic 00303-21ubuntu1 are not the pinned bytes\n")
        val () = _remove(_path(directory, directory_size, ""))
      in 1 end
    end): int
  val () = _remove(_path(work, work_size, ""))
  val () = $A.drop<byte>(work_frozen, work)
  val () = $A.free<byte>($A.thaw<byte>(work_frozen))
in status end

(* The fonts of the directory in the user's fonts, and fontconfig listing them (judged by the
   file: a font the machine had already must not pass for ours) *)
fn _font_place {l,ld:agz}{size:nat | size <= 524288}{directory_size:nat | directory_size <= 524288}
  (files: !$A.borrow(byte, l, 524288), size: int size,
   directory: !$A.borrow(byte, ld, 524288), directory_size: int directory_size): int = let
  val @(has_home, home) = _env_text("HOME")
  val () = _bput(home, "/.local/share/fonts/pwa-e2e-japanese")
  val @(target_array, target_size) = $B.to_arr(home)
  val @(target_frozen, target) = $A.freeze<byte>(target_array)
  val status = (if ~has_home then let
      val () = _out_text("::error::HOME is not set\n")
    in 1 end
    else let
      val () = _make_directory(_path(target, target_size, ""))
      val copied = _run("cp", $L.list_vt_cons(_argument_of("-f"),
        _font_sources(files, size, 0, directory, directory_size, "", _path(target, target_size, ""))))
    in
      if copied <> 0 then let
        val () = _out_text("::error::the fonts could not be copied to the user's fonts\n")
      in 1 end
      else if _run("fc-cache", _arguments2(_argument_of("-f"), _argument(_slice(target, 0, target_size)))) = ~1 then 0
      else let
        val _ = _capture("fc-list", $L.list_vt_cons(_argument_of("-f"),
          _arguments2(_argument_of("%{file}\\n"), _argument_of(":lang=ja"))), false)
        var pattern : $B.builder_v = $B.create()
        val () = _put_range(target, 0, target_size, 524288, pattern)
        val () = _put(pattern, 47)
        val listed = _exec("grep", $L.list_vt_cons(_argument_of("-qF"), _arguments2(_argument(pattern),
          _argument(_capture_path()))), $P.dev_null(), $P.dev_null())
      in
        if listed = 0 then 0
        else let
          val () = _out_text("::error::fontconfig lists no Japanese font after the install\n")
        in 1 end
      end
    end): int
  val () = $A.drop<byte>(target_frozen, target)
  val () = $A.free<byte>($A.thaw<byte>(target_frozen))
in status end

(* japanese-font key (install false) or install *)
fn _japanese_font (install: bool): int =
  if ~install then let
    val @(hash_array, hash_size) = $B.to_arr(_text_env("E2E_FONT_DEB_SHA256", FONT_DEB_SHA256))
    val @(hash_frozen, hash) = $A.freeze<byte>(hash_array)
    var line : $B.builder_v = $B.create()
    val () = _bput(line, "key=japanese-font-ipafont-gothic-00303-21ubuntu1-")
    val () = _put_range(hash, 0, _least(hash_size, 12), 524288, line)
    val () = _put(line, 10)
    val () = $A.drop<byte>(hash_frozen, hash)
    val () = $A.free<byte>($A.thaw<byte>(hash_frozen))
    val () = _out(line)
  in 0 end
  else let
    val @(has_directory, directory_text) = _env_text("FONT_DIR")
    val @(directory_array, directory_size) = $B.to_arr(directory_text)
    val @(directory_frozen, directory) = $A.freeze<byte>(directory_array)
    val @(files_array, files_size) = $B.to_arr(_text_env("E2E_FONT_FILES_SHA256", FONT_FILES_SHA256))
    val @(files_frozen, files) = $A.freeze<byte>(files_array)
    val status = (if ~has_directory then let
        val () = _out_text("::error::FONT_DIR, the directory of the cached fonts, is not set\n")
      in 1 end
      else if _fonts_ok(files, files_size, directory, directory_size) then let
        val () = _out_text("Japanese font: fonts-ipafont-gothic 00303-21ubuntu1 from the cache, nothing downloaded\n")
      in _font_place(files, files_size, directory, directory_size) end
      else let
        val downloaded = _font_download(files, files_size, directory, directory_size)
      in
        if downloaded <> 0 then downloaded
        else _font_place(files, files_size, directory, directory_size)
      end): int
    val () = $A.drop<byte>(files_frozen, files)
    val () = $A.free<byte>($A.thaw<byte>(files_frozen))
    val () = $A.drop<byte>(directory_frozen, directory)
    val () = $A.free<byte>($A.thaw<byte>(directory_frozen))
  in status end

(* ============================================================
   The command
   ============================================================ *)

implement main0 () = let
  val arguments = $A.alloc<byte>(4096)
  val size = _arguments_read(arguments)
  val @(frozen, view) = $A.freeze<byte>(arguments)
  val @(command_start, command_stop) = _argument_range(view, size, 1)
  val @(label_start, label_stop) = _argument_range(view, size, 2)
  val @(program_start, program_stop) = _argument_range(view, size, 3)
  val fits = (size < 4095): bool
  val no_more = (label_start >= size): bool
  val status = (if ~fits then let
      val () = _say_text("e2e-setup: the arguments are over 4095 bytes\n")
    in 2 end
    else if _is(view, command_start, command_stop, "retry") then
      (if label_stop > label_start && program_stop > program_start
       then _retry(0, view, size, program_start, label_start, label_stop)
       else let
         val () = _say_text("usage: e2e-setup retry LABEL PROGRAM [ARGUMENT...]\n")
       in 2 end)
    else if _is(view, command_start, command_stop, "npm-ci") && no_more then _npm_ci(view, size)
    else if _is(view, command_start, command_stop, "browsers") && no_more then _browsers(view, size)
    else if _is(view, command_start, command_stop, "playwright-version") && no_more then _playwright_version()
    else if _is(view, command_start, command_stop, "playwright-environment") && no_more then _playwright_environment()
    else if _is(view, command_start, command_stop, "asan") && no_more then _asan(view, size)
    else if _is(view, command_start, command_stop, "stall-tools") && program_start >= size
      && (_is(view, label_start, label_stop, "key") || _is(view, label_start, label_stop, "install"))
      then _stall_tools(_is(view, label_start, label_stop, "install"))
    else if _is(view, command_start, command_stop, "japanese-font") && program_start >= size
      && (_is(view, label_start, label_stop, "key") || _is(view, label_start, label_stop, "install"))
      then _japanese_font(_is(view, label_start, label_stop, "install"))
    else let
      val () = _say_text("usage: e2e-setup retry LABEL PROGRAM [ARGUMENT...] | npm-ci | browsers | playwright-version | playwright-environment | asan | stall-tools key|install | japanese-font key|install\n")
    in 2 end): int
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in (if status <> 0 then exit_void(status) else ()) end
