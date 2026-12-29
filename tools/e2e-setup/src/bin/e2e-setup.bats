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
   e2e-setup version-pins DIRECTORY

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

   version-pins DIRECTORY (bats-lang/pwa#144, keyword: version-pins) moves the version files under the
   directory (.nvmrc, .java-version, the node line of .tool-versions; not under node_modules or .git) by
   the rule of the relock's own pin mover (repository-prototype's tools/repin): a pin moves to the highest
   release of its line (Node's major version, Java's feature version) that is above it and at least 7
   days old; else a release of a higher line (Node only) is "major, not moved"; else a younger release of
   its line above it is "too new"; else it is "current". A pin never moves down. Each file is said on
   stdout ("<path>: node <old> -> <new>", "<path>: java <old> (too new: <new>, <age> days old)", ...,
   "<path>: (unpinned)"), and when REPIN_RECORDS is set (the relock's repin-command job) a move record
   (kind node or java, the path, old, new, age in days, status; tab separated) is appended to that file,
   which the relock renders as its pull request's "Moved by the repin command". Node: the releases of
   https://nodejs.org/dist/index.json (objects with version, date and lts) whose lts is a string, the v
   kept only when the file has one. Java: Temurin's general-availability releases of the file's feature
   version, https://api.adoptium.net/v3/assets/feature_releases/<n>/ga (objects with timestamp and
   version_data.semver), written as that semver (what setup-java's java-version-file matches). Versions
   are ordered by their first four runs of digits. The lookups are run by curl (a third-party tool; bats
   has no HTTP client), each answer at most 1 MiB. A file with a line "# unpinned: <reason>" is left
   alone. It refuses (1, says why, moves nothing it has not already moved) a workflow or action file
   under .github with a literal node-version: or java-version:, a distribution: other than temurin when a
   .java-version is there, a value that is not a version, a java line of a .tool-versions, a lookup that
   fails or gives text that is not a list, a list with no release of the pin's line, and a pin above every
   release of its line. The clock is date -u; the stand-ins of the tests are VERSION_PINS_TODAY
   (YYYY-MM-DD), VERSION_PINS_NODE_INDEX and VERSION_PINS_TEMURIN (a prefix to which the feature version
   is added). Tests: src/version_tests.bats (bats test).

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
   version-pins (bats-lang/pwa#144, keyword: version-pins)
   ============================================================ *)

(* A file read whole: none when it cannot be opened or read, is empty, or is over 1 MiB *)
datavtype loaded =
  | loaded_none of ()
  | {l:agz}{n:pos | n <= 1048576} loaded_some of ($A.arr(byte, l, n), int n)

fn _load (path: $B.builder_v): loaded = let
  val () = _put(path, 0)
  val @(path_array, _) = $B.to_arr(path)
  val @(frozen_path, path_borrow) = $A.freeze<byte>(path_array)
  val found = (case+ $F.file_open(path_borrow, 524288, $F.ReadOnly(), $F.OpenExisting(), 0) of
    | ~$R.err(_) => loaded_none()
    | ~$R.ok(fd) => let
        val file_size = (case+ $F.fd_size(fd) of
          | ~$R.ok(size) => size
          | ~$R.err(_) => ~1): [file_size:int | ~1 <= file_size] int file_size
        val result = (if file_size < 1 then loaded_none()
          else if file_size > 1048576 then loaded_none()
          else let
            val buffer = $A.alloc<byte>(file_size)
            val count = (case+ $F.file_read(fd, buffer, file_size) of
              | ~$R.ok(count) => count
              | ~$R.err(_) => ~1): [count:int] int count
          in
            if count = file_size then loaded_some(buffer, file_size)
            else let val () = $A.free<byte>(buffer) in loaded_none() end
          end): loaded
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      in result end): loaded
  val () = $A.drop<byte>(frozen_path, path_borrow)
  val () = $A.free<byte>($A.thaw<byte>(frozen_path))
in found end

(* The content (a builder, consumed) written to the file at the path (a builder,
   consumed), made or emptied: whether every step passed *)
fn _store (path: $B.builder_v, content: $B.builder_v): bool = let
  val () = _put(path, 0)
  val @(path_array, _) = $B.to_arr(path)
  val @(frozen_path, path_borrow) = $A.freeze<byte>(path_array)
  val @(array, size) = $B.to_arr(content)
  val @(frozen, view) = $A.freeze<byte>(array)
  val @(left, right) = $A.borrow_split<byte>(frozen, view, size)
  val stored = (case+ $F.file_open(path_borrow, 524288, $F.WriteOnly(), $F.CreateOrTruncate(), 420) of
    | ~$R.err(_) => false
    | ~$R.ok(fd) => let
        val wrote = (if size >= 1 then (case+ $F.file_write(fd, left, size) of
            | ~$R.err(_) => false
            | ~$R.ok(_) => true) else true): bool
        val closed = (case+ $F.file_close(fd) of
          | ~$R.err(_) => false
          | ~$R.ok(_) => true): bool
      in wrote && closed end): bool
  val () = $A.drop<byte>(frozen, $A.borrow_join<byte>(frozen, left, right))
  val () = $A.free<byte>($A.thaw<byte>(frozen))
  val () = $A.drop<byte>(frozen_path, path_borrow)
  val () = $A.free<byte>($A.thaw<byte>(frozen_path))
in stored end

(* ---- bytes of a borrowed text ---- *)

(* The byte at k, or ~1 outside the first size bytes *)
fn _at {l:agz}{cap:pos}{size:nat | size <= cap}{k:int}
  (view: !$A.borrow(byte, l, cap), size: int size, k: int k): int =
  if k < 0 then ~1
  else if k >= size then ~1
  else byte2int0($A.read<byte>(view, k))

(* Where the line at i ends (its newline), or size *)
fun _line_end {l:agz}{size:pos}{i:nat | i <= size} .<size - i>.
  (view: !$A.borrow(byte, l, size), size: int size, i: int i): [e:nat | i <= e; e <= size] int e =
  if i >= size then i
  else if byte2int0($A.read<byte>(view, i)) = 10 then i
  else _line_end(view, size, i + 1)

(* The first index in [i, stop) that is not a space or a tab, else stop *)
fun _skip_blanks {l:agz}{size:pos}{i:nat}{stop:nat | i <= stop; stop <= size} .<stop - i>.
  (view: !$A.borrow(byte, l, size), size: int size, i: int i, stop: int stop): [j:nat | i <= j; j <= stop] int j =
  if i >= stop then i
  else let val c = byte2int0($A.read<byte>(view, i)) in
    if c = 32 || c = 9 then _skip_blanks(view, size, i + 1, stop) else i
  end

(* The end of the token that starts at i: the first index in [i, stop) that is a space, a tab or a
   carriage return, else stop *)
fun _token_end {l:agz}{size:pos}{i:nat}{stop:nat | i <= stop; stop <= size} .<stop - i>.
  (view: !$A.borrow(byte, l, size), size: int size, i: int i, stop: int stop): [j:nat | i <= j; j <= stop] int j =
  if i >= stop then i
  else let val c = byte2int0($A.read<byte>(view, i)) in
    if c = 32 || c = 9 || c = 13 then i else _token_end(view, size, i + 1, stop)
  end

(* Whether [i, stop) starts with the literal *)
fn _starts {l:agz}{size:pos}{i:nat}{stop:nat | i <= stop; stop <= size}{literal_size:nat}
  (view: !$A.borrow(byte, l, size), size: int size, i: int i, stop: int stop, literal: string literal_size): bool = let
  fun loop {j:nat | j <= literal_size} .<literal_size - j>.
    (view: !$A.borrow(byte, l, size), size: int size, i: int i, stop: int stop,
     literal: string literal_size, literal_length: int literal_size, j: int j): bool =
    if j >= literal_length then true
    else if i + j >= stop then false
    else if byte2int0($A.read<byte>(view, i + j)) <> char2int0(string_get_at(literal, j)) then false
    else loop(view, size, i, stop, literal, literal_length, j + 1)
in loop(view, size, i, stop, literal, g1u2i(string1_length(literal)), 0) end

(* Whether [i, stop) ends with the literal *)
fn _ends {l:agz}{size:pos}{i:nat}{stop:nat | i <= stop; stop <= size}{literal_size:nat}
  (view: !$A.borrow(byte, l, size), size: int size, i: int i, stop: int stop, literal: string literal_size): bool = let
  val literal_length = g1u2i(string1_length(literal))
in
  if stop - i < literal_length then false
  else _starts(view, size, stop - literal_length, stop, literal)
end

(* Whether the literal is somewhere in [i, stop) *)
fun _contains {l:agz}{size:pos}{i:nat}{stop:nat | i <= stop; stop <= size}{literal_size:nat} .<stop - i>.
  (view: !$A.borrow(byte, l, size), size: int size, i: int i, stop: int stop, literal: string literal_size): bool =
  if i >= stop then false
  else if _starts(view, size, i, stop, literal) then true
  else _contains(view, size, i + 1, stop, literal)

(* ---- dates ---- *)

(* The number of the count digits at i, or ~1 when one is not a digit *)
fun _digits {l:agz}{cap:pos}{size:nat | size <= cap}{i:nat}{count:nat} .<count>.
  (view: !$A.borrow(byte, l, cap), size: int size, i: int i, count: int count, acc: int): int =
  if count <= 0 then acc
  else let val d = _digit_of(_at(view, size, i)) in
    if d < 0 then ~1 else _digits(view, size, i + 1, count - 1, acc * 10 + d)
  end

(* The day number (days since 1970-01-01, the civil calendar's) of the date YYYY-MM-DD that
   starts at i, or ~1 when it is not one (a year before 1970, a month or a day out of range) *)
fn _days_at {l:agz}{cap:pos}{size:nat | size <= cap}{i:nat}
  (view: !$A.borrow(byte, l, cap), size: int size, i: int i): int = let
  val y = _digits(view, size, i, 4, 0)
  val m = _digits(view, size, i + 5, 2, 0)
  val d = _digits(view, size, i + 8, 2, 0)
in
  if _at(view, size, i + 4) <> 45 then ~1
  else if _at(view, size, i + 7) <> 45 then ~1
  else if y < 1970 then ~1
  else if m < 1 || m > 12 then ~1
  else if d < 1 || d > 31 then ~1
  else let
    val shifted = (if m <= 2 then y - 1 else y): int
    val era = shifted / 400
    val year_of_era = shifted - era * 400
    val month_of_year = (if m > 2 then m - 3 else m + 9): int
    val day_of_year = (153 * month_of_year + 2) / 5 + d - 1
    val day_of_era = year_of_era * 365 + year_of_era / 4 - year_of_era / 100 + day_of_year
  in era * 146097 + day_of_era - 719468 end
end

(* The day number of the date the text starts with (consumed), or ~1 *)
fn _days_of (text: $B.builder_v): int = let
  val @(array, size) = $B.to_arr(text)
  val @(frozen, view) = $A.freeze<byte>(array)
  val days = _days_at(view, size, 0)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in days end

(* ---- running a lookup ---- *)

(* where the answer of a program is kept: RUNNER_TEMP, else /tmp, and the name *)
fn _answer_path (): $B.builder_v = let
  var out : $B.builder_v = $B.create()
  val is_set = _env("RUNNER_TEMP", out)
  val () = (if ~is_set then _bput(out, "/tmp") else ())
  val () = _bput(out, "/version-pins-answer")
in out end

(* The program with the arguments, its stdout kept in the answer file, emptied first: its
   status, ~1 when it could not be run, ~2 when the answer file cannot be written *)
fn _capture {program_size:nat | program_size < $B.BUILDER_CAP}
  (program: string program_size, arguments: $L.listv($P.arg_entry)): int =
  case+ _open_log(_answer_path(), $F.CreateOrTruncate()) of
  | ~$R.err(_) => let
      val _ = _exec(program, arguments, $P.dev_null(), $P.inherit())
    in ~2 end
  | ~$R.ok(out_fd) => _exec(program, arguments, $P.inherit_fd(out_fd), $P.inherit())

fn _a {text_size:nat} (text: string text_size, rest: $L.listv($P.arg_entry)): $L.listv($P.arg_entry) =
  $L.list_vt_cons(_argument_of(text), rest)

(* The system's date, YYYY-MM-DD, as a day number: VERSION_PINS_TODAY when it is set (a stand-in
   for the clock), else what date -u prints. ~1 when neither is a date. *)
fn _today (): int = let
  var given : $B.builder_v = $B.create()
  val is_set = _env("VERSION_PINS_TODAY", given)
  val given_days = _days_of(given)
in
  if is_set then given_days
  else let
    val status = _capture("date", _a("-u", _a("+%Y-%m-%d", $L.list_vt_nil())))
  in
    if status <> 0 then ~1
    else (case+ _load(_answer_path()) of
      | ~loaded_none() => ~1
      | ~loaded_some(array, size) => let
          val @(frozen, view) = $A.freeze<byte>(array)
          val days = _days_at(view, size, 0)
          val () = $A.drop<byte>(frozen, view)
          val () = $A.free<byte>($A.thaw<byte>(frozen))
        in days end)
  end
end

(* ---- reading a lookup's JSON ---- *)

(* whether the first klen bytes of key are exactly the literal *)
fn _key_equals {l:agz}{c:pos}{klen:nat | klen <= c}{literal_size:nat}
  (key: !$A.arr(byte, l, c), klen: int klen, literal: string literal_size): bool = let
  fun loop {j:nat | j <= literal_size} .<literal_size - j>.
    (key: !$A.arr(byte, l, c), klen: int klen, literal: string literal_size, literal_length: int literal_size, j: int j): bool =
    if j >= literal_length then true
    else if j >= klen then false
    else if byte2int0($A.get<byte>(key, j)) <> char2int0(string_get_at(literal, j)) then false
    else loop(key, klen, literal, literal_length, j + 1)
  val literal_length = g1u2i(string1_length(literal))
in klen = literal_length && loop(key, klen, literal, literal_length, 0) end

(* the first dlen bytes of text appended to out *)
fun _put_array {l:agz}{c:pos}{dlen:nat | dlen <= c}{i:nat | i <= dlen} .<dlen - i>.
  (text: !$A.arr(byte, l, c), dlen: int dlen, i: int i, out: !$B.builder_v >> $B.builder_v): void =
  if i >= dlen then ()
  else let
    val () = _put(out, byte2int0($A.get<byte>(text, i)))
  in _put_array(text, dlen, i + 1, out) end

(* The member k1 of the object (or, when nested, its member k2 when that is an object) as text
   appended to out: 1 for a string, 2 for a value that is not a string (or, when nested, a
   member that is not an object), 0 for none *)
fun _find {sz:nat}{n1,n2:nat} .<sz>.
  (entries: !$J.json_entries(sz), k1: string n1, k2: string n2, nested: bool,
   out: !$B.builder_v >> $B.builder_v): int =
  case+ entries of
  | $J.json_entries_nil() => 0
  | $J.json_entries_cons(key, key_length, value, rest) =>
    if _key_equals(key, key_length, k1) then _found(value, k2, nested, out)
    else _find(rest, k1, k2, nested, out)

and _found {sz:nat}{n2:nat} .<sz>.
  (value: !$J.json(sz), k2: string n2, nested: bool, out: !$B.builder_v >> $B.builder_v): int =
  case+ value of
  | $J.json_str(text, length) =>
      if nested then 2
      else let val () = _put_array(text, length, 0, out) in 1 end
  | $J.json_obj(inner) => if nested then _find(inner, k2, "", false, out) else 2
  | _ => 2

(* ---- choosing a release: the rule of the relock's own repin (repository-prototype's
   tools/repin, actions.bats) ---- *)

(* The numbers of a version, compared in order: its first four runs of digits (a leading v and
   the . + - between them are not numbers), ~1 for a run the version does not have, ~2 for a run
   over 9 digits (a version this tool does not read). Temurin's semver 21.0.13+100000002.0.LTS (the
   respin 21.0.13.1+2) is (21, 0, 13, 100000002), above 21.0.13+9.0.LTS's (21, 0, 13, 9). The
   first number is the line: Node's major version, Java's feature version. *)
typedef key = @(int, int, int, int)

(* The n-th run of digits of [i, size) (counted from 0) as a key's number *)
fun _field {l:agz}{cap:pos}{size:nat | size <= cap}{i:nat | i <= size} .<size - i>.
  (view: !$A.borrow(byte, l, cap), size: int size, i: int i, n: int, in_run: bool, acc: int, count: int): int =
  if i >= size then (if in_run && n = 0 then (if count > 9 then ~2 else acc) else ~1)
  else let
    val d = _digit_of(byte2int0($A.read<byte>(view, i)))
  in
    if d >= 0 then
      (if n = 0 then _field(view, size, i + 1, 0, true, (if count < 9 then acc * 10 + d else acc), count + 1)
       else _field(view, size, i + 1, n, true, acc, count))
    else if in_run then
      (if n = 0 then (if count > 9 then ~2 else acc)
       else _field(view, size, i + 1, n - 1, false, 0, 0))
    else _field(view, size, i + 1, n, false, acc, count)
  end

(* The key of the version [s, e) *)
fn _key_in {l:agz}{cap:pos}{s,e:nat | s <= e; e <= cap}
  (view: !$A.borrow(byte, l, cap), s: int s, e: int e): key =
  @(_field(view, e, s, 0, false, 0, 0), _field(view, e, s, 1, false, 0, 0),
    _field(view, e, s, 2, false, 0, 0), _field(view, e, s, 3, false, 0, 0))

(* The key of the text (consumed) *)
fn _key_of (text: $B.builder_v): key = let
  val @(array, size) = $B.to_arr(text)
  val @(frozen, view) = $A.freeze<byte>(array)
  val k = _key_in(view, 0, size)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in k end

(* Whether the key is a version's: a first number, and no run over 9 digits *)
fn _key_ok (k: key): bool = k.0 >= 0 && k.1 >= ~1 && k.2 >= ~1 && k.3 >= ~1

(* ~1, 0 or 1 as a is below, the same as or above b *)
fn _compare (a: key, b: key): int =
  if a.0 <> b.0 then (if a.0 < b.0 then ~1 else 1)
  else if a.1 <> b.1 then (if a.1 < b.1 then ~1 else 1)
  else if a.2 <> b.2 then (if a.2 < b.2 then ~1 else 1)
  else if a.3 <> b.3 then (if a.3 < b.3 then ~1 else 1)
  else 0

(* The version of a release of the list appended to out: 1 when it is a string *)
fn _version_text {sz:nat} (entries: !$J.json_entries(sz), java: bool, out: !$B.builder_v >> $B.builder_v): int =
  if java then _find(entries, "version_data", "semver", true, out)
  else _find(entries, "version", "", false, out)

(* An object of the list as a release: whether it is one, its key and its day number. A release
   of Node's index is one whose lts is a string (an LTS line; the index says false otherwise) with
   a date; one of Temurin's list has a timestamp; both have a version this tool reads. *)
fn _release {sz:nat} (entries: !$J.json_entries(sz), java: bool): @(bool, key, int) = let
  var lts : $B.builder_v = $B.create()
  val has_lts = (if java then 1 else _find(entries, "lts", "", false, lts)): int
  val () = $B.builder_free(lts)
  var date : $B.builder_v = $B.create()
  val has_date = (if java then _find(entries, "timestamp", "", false, date)
    else _find(entries, "date", "", false, date)): int
  val days = _days_of(date)
  var version : $B.builder_v = $B.create()
  val has_version = _version_text(entries, java, version)
  val k = _key_of(version)
in @(has_lts = 1 && has_date = 1 && has_version = 1 && days >= 0 && _key_ok(k), k, days) end

(* The highest release seen of a kind: whether there is one, its key and its day number *)
typedef best = @(bool, key, int)

fn _better (b: best, k: key, days: int): best =
  if ~b.0 then @(true, k, days)
  else if _compare(k, b.1) > 0 then @(true, k, days)
  else b

(* The releases of the list surveyed for the pin own: the highest of its line (top), the highest of
   its line above it released on or before cutoff (candidate), and, for Node, the highest of a higher
   line (major) *)
fun _survey {sz:nat} .<sz>.
  (items: $J.json_list(sz), java: bool, own: key, cutoff: int, top: best, candidate: best, major: best)
  : @(best, best, best) =
  case+ items of
  | ~$J.json_list_nil() => @(top, candidate, major)
  | ~$J.json_list_cons(value, rest) => let
      val @(is_release, k, days) = (case+ value of
        | $J.json_obj(entries) => _release(entries, java)
        | _ => @(false, @(~1, ~1, ~1, ~1), ~1)): @(bool, key, int)
      val () = $J.json_free(value)
      val line = (is_release && k.0 = own.0): bool
      val top2 = (if line then _better(top, k, days) else top): best
      val candidate2 = (if line && _compare(k, own) > 0 && days <= cutoff
        then _better(candidate, k, days) else candidate): best
      val major2 = (if is_release && ~java && k.0 > own.0 then _better(major, k, days) else major): best
    in _survey(rest, java, own, cutoff, top2, candidate2, major2) end

(* The version of the first release of the list whose key is k, appended to out: whether there is one *)
fun _text_of_key {sz:nat} .<sz>.
  (items: $J.json_list(sz), java: bool, k: key, out: !$B.builder_v >> $B.builder_v): bool =
  case+ items of
  | ~$J.json_list_nil() => false
  | ~$J.json_list_cons(value, rest) => let
      val found = (case+ value of
        | $J.json_obj(entries) => let
            val @(is_release, k2, _) = _release(entries, java)
          in
            if is_release && _compare(k2, k) = 0 then _version_text(entries, java, out) = 1 else false
          end
        | _ => false): bool
      val () = $J.json_free(value)
    in
      if found then let val () = $J.json_list_free(rest) in true end
      else _text_of_key(rest, java, k, out)
    end

(* An answer parsed: its list, or why it has none (1: not JSON, 2: JSON that is not a list) *)
datavtype listed =
  | listed_none of (int)
  | {sz:nat} listed_some of ($J.json_list(sz))

fn _listed {l:agz}{n:pos} (view: !$A.borrow(byte, l, n), size: int n): listed =
  case+ $J.parse_text(view, size) of
  | ~$R.err(error) => let val _ = $J.parse_error_pos(error) in listed_none(1) end
  | ~$R.ok(root) => (case+ root of
    | ~$J.json_arr(items) => listed_some(items)
    | ~$J.json_null() => listed_none(2)
    | ~$J.json_bool(_) => listed_none(2)
    | ~$J.json_num(number, _, parsed) => let
        val () = $R.option_discard<int>(parsed)
        val () = $A.free<byte>(number)
      in listed_none(2) end
    | ~$J.json_str(text, _) => let val () = $A.free<byte>(text) in listed_none(2) end
    | ~$J.json_obj(entries) => let val () = $J.json_entries_free(entries) in listed_none(2) end)

(* What becomes of a pin, in the words of the relock's move records (tools/repin records.bats): it
   moves to the highest release of its line that is above it and at least 7 days old; else a release
   of a higher line (any age, Node only) is major, not moved; else a release of its line above it
   (younger) is too new; else it is current. A pin never moves to a lower version. *)
datatype pin_status =
  | pin_moved of ()
  | pin_major_not_moved of ()
  | pin_too_new of ()
  | pin_current of ()
  | pin_failed of ()

fn _status_words (status: pin_status): [n:nat] string n =
  case+ status of
  | pin_moved() => "moved"
  | pin_major_not_moved() => "major, not moved"
  | pin_too_new() => "too new"
  | pin_current() => "current"
  | pin_failed() => "failed"

(* The decimal digits of number appended to out (0 when it is below 0), at most fuel of them *)
fun _put_count {fuel:nat} .<fuel>. (out: !$B.builder_v >> $B.builder_v, number: int, fuel: int fuel): void =
  if fuel <= 0 then ()
  else if number >= 10 then let
    val () = _put_count(out, number / 10, fuel - 1)
  in _put(out, 48 + number - (number / 10) * 10) end
  else if number < 0 then _put(out, 48)
  else _put(out, 48 + number)

(* The whole days from the day number days to today, 0 when it is later *)
fn _age (today: int, days: int): int = if today - days < 0 then 0 else today - days

(* The pin own decided by the answer [0, size): why it failed (0: it did not; 1: not JSON; 2: not a
   list; 3: no release of the pin's line; 4: a pin above every release of its line), the status, and
   the release's age in days; the release's version (the new one; for current, the pin's own) is
   appended to out *)
fn _decide {l:agz}{n:pos}
  (view: !$A.borrow(byte, l, n), size: int n, java: bool, own: key, today: int,
   out: !$B.builder_v >> $B.builder_v): @(int, pin_status, int) =
  case+ _listed(view, size) of
  | ~listed_none(why) => @(why, pin_failed(), 0)
  | ~listed_some(items) => let
      val none = @(false, @(~1, ~1, ~1, ~1), 0): best
      val @(top, candidate, major) = _survey(items, java, own, today - 7, none, none, none)
      val @(why, status, release) = (if ~top.0 then @(3, pin_failed(), none)
        else if _compare(top.1, own) < 0 then @(4, pin_failed(), none)
        else if candidate.0 then @(0, pin_moved(), candidate)
        else if major.0 then @(0, pin_major_not_moved(), major)
        else if _compare(top.1, own) > 0 then @(0, pin_too_new(), top)
        else @(0, pin_current(), top)): @(int, pin_status, best)
    in
      if why <> 0 then @(why, status, 0)
      else (case+ _listed(view, size) of
        | ~listed_none(again) => @(again, pin_failed(), 0)
        | ~listed_some(again_items) =>
            if _text_of_key(again_items, java, release.1, out) then @(0, status, _age(today, release.2))
            else @(3, pin_failed(), 0))
    end

(* The URL of Node's index: VERSION_PINS_NODE_INDEX (a stand-in), else nodejs.org's *)
fn _node_url (): $B.builder_v = let
  var out : $B.builder_v = $B.create()
  val given = _env("VERSION_PINS_NODE_INDEX", out)
  val () = (if given then () else _bput(out, "https://nodejs.org/dist/index.json"))
in out end

(* The URL of Temurin's general-availability releases of one feature version, newest first:
   VERSION_PINS_TEMURIN and the number (a stand-in: a directory of files named by the number),
   else the Adoptium API's *)
fn _java_url {major:nat} (major: int major): $B.builder_v = let
  var out : $B.builder_v = $B.create()
  val given = _env("VERSION_PINS_TEMURIN", out)
  val () = (if given then () else _bput(out, "https://api.adoptium.net/v3/assets/feature_releases/"))
  val () = _put_int(out, major)
  val () = (if given then ()
    else _bput(out, "/ga?architecture=x64&image_type=jdk&os=linux&vendor=eclipse&page_size=20&sort_order=DESC&sort_method=DATE"))
in out end

(* The pin own looked up (java: Temurin's list of its feature version major; else Node's index) and
   decided (_decide): the status and the release's age, the release's version appended to out. curl
   fetches the URL; a failure, an empty answer and an answer _decide refuses are each said on stderr
   and give pin_failed. *)
fn _lookup {major:nat} (java: bool, major: int major, own: key, today: int,
  out: !$B.builder_v >> $B.builder_v): @(pin_status, int) = let
  val url = (if java then _java_url(major) else _node_url()): $B.builder_v
  val status = _capture("curl", _a("--fail", _a("--silent", _a("--show-error", _a("--location",
    _a("--max-time", _a("60", $L.list_vt_cons(_argument(url), $L.list_vt_nil()))))))))
  val shown = (if java then _java_url(major) else _node_url()): $B.builder_v
  fn fail {reason_size:nat} (shown: $B.builder_v, reason: string reason_size): void = let
    var message : $B.builder_v = $B.create()
    val () = _bput(message, "version-pins: the lookup at ")
    val () = _append(message, shown)
    val () = _bput(message, " ")
    val () = _bput(message, reason)
    val () = _put(message, 10)
  in _emit(message, true) end
in
  if status <> 0 then let
    val () = fail(shown, "failed (curl did not answer, or answered an error)")
  in @(pin_failed(), 0) end
  else (case+ _load(_answer_path()) of
    | ~loaded_none() => let
        val () = fail(shown, "gave no answer, or one over 1 MiB")
      in @(pin_failed(), 0) end
    | ~loaded_some(array, size) => let
        val @(frozen, view) = $A.freeze<byte>(array)
        val @(why, decided, age) = _decide(view, size, java, own, today, out)
        val () = $A.drop<byte>(frozen, view)
        val () = $A.free<byte>($A.thaw<byte>(frozen))
        val () = (if why = 0 then $B.builder_free(shown)
          else if why = 1 then fail(shown, "gave text that is not JSON")
          else if why = 2 then fail(shown, "did not give a list")
          else if why = 3 then (if java then fail(shown, "has no release of the pin's feature version")
            else fail(shown, "has no LTS release of the pin's major version (an odd major is never an LTS)"))
          else fail(shown, "has no release as high as the pin, so the pin is not a release it lists"))
      in @(decided, age) end)
end

(* ---- the version files ---- *)

(* The value after a key of k bytes at p in the line [p, e): its token [s, t) (empty at e when the line is
   shorter) *)
fn _after_key {l:agz}{size:pos}{p,e:nat | p <= e; e <= size}{k:nat}
  (view: !$A.borrow(byte, l, size), size: int size, p: int p, e: int e, k: int k)
  : [s,t:nat | s <= t; t <= e] @(int s, int t) =
  if p + k <= e then let
    val s = _skip_blanks(view, size, p + k, e)
    val t = _token_end(view, size, s, e)
  in @(s, t) end
  else @(e, e)

(* Whether some line is a "# unpinned: <reason>" line: the file is left alone *)
fun _unpinned {l:agz}{size:pos}{i:nat | i <= size} .<size - i>.
  (view: !$A.borrow(byte, l, size), size: int size, i: int i): bool =
  if i >= size then false
  else let
    val e = _line_end(view, size, i)
    val p = _skip_blanks(view, size, i, e)
  in
    if _starts(view, size, p, e, "# unpinned:") then true
    else if e >= size then false
    else _unpinned(view, size, e + 1)
  end

(* The value a file holds, [s, e), and how the search ended (code 0: found, 2: none, 3: a java
   line of a .tool-versions). kind 0: the first line that is not blank or a comment, its token
   (.nvmrc, .java-version); kind 1: the value of the first nodejs or node line (.tool-versions). *)
fun _value_in {l:agz}{size:pos}{i:nat | i <= size} .<size - i>.
  (view: !$A.borrow(byte, l, size), size: int size, i: int i, kind: int)
  : [s,e:nat | s <= e; e <= size] @(int, int s, int e) = let
  val e = _line_end(view, size, i)
  val p = _skip_blanks(view, size, i, e)
in
  if p >= e then (if e >= size then @(2, 0, 0) else _value_in(view, size, e + 1, kind))
  else if kind = 0 then
    (if byte2int0($A.read<byte>(view, p)) = 35 then (if e >= size then @(2, 0, 0) else _value_in(view, size, e + 1, kind))
     else let val te = _token_end(view, size, p, e) in @(0, p, te) end)
  else if _starts(view, size, p, e, "nodejs ") then let
    val @(vs, ve) = _after_key(view, size, p, e, 7)
  in @(0, vs, ve) end
  else if _starts(view, size, p, e, "node ") then let
    val @(vs, ve) = _after_key(view, size, p, e, 5)
  in @(0, vs, ve) end
  else if _starts(view, size, p, e, "java ") then @(3, 0, 0)
  else (if e >= size then @(2, 0, 0) else _value_in(view, size, e + 1, kind))
end

(* Whether [i, stop) is made of digits and dots, and (for java) letters and + - _ *)
fun _version_run {l:agz}{size:pos}{i:nat}{stop:nat | i <= stop; stop <= size} .<stop - i>.
  (view: !$A.borrow(byte, l, size), size: int size, i: int i, stop: int stop, java: bool): bool =
  if i >= stop then true
  else let
    val c = byte2int0($A.read<byte>(view, i))
    val fine = ((c >= 48 && c <= 57) || c = 46
      || (java && ((c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c = 43 || c = 45 || c = 95))): bool
  in if fine then _version_run(view, size, i + 1, stop, java) else false end

(* Whether [vs, ve) is a version this tool moves: an optional v, a digit, then _version_run *)
fn _version_ok {l:agz}{size:pos}{vs,ve:nat | vs <= ve; ve <= size}
  (view: !$A.borrow(byte, l, size), size: int size, vs: int vs, ve: int ve, java: bool): bool =
  if vs >= ve then false
  else let
    val start = (if byte2int0($A.read<byte>(view, vs)) = 118 then vs + 1 else vs): [s:nat | vs <= s; s <= vs + 1] int s
  in
    if start >= ve then false
    else if _digit_of(byte2int0($A.read<byte>(view, start))) < 0 then false
    else _version_run(view, size, start, ve, java)
  end

(* The number the digits of [i, stop) start with (at most 6 digits are read) *)
fun _leading_number {l:agz}{size:pos}{i:nat}{stop:nat | i <= stop; stop <= size}{acc:nat} .<stop - i>.
  (view: !$A.borrow(byte, l, size), size: int size, i: int i, stop: int stop, acc: int acc): [r:nat] int r =
  if i >= stop then acc
  else if acc > 99999 then acc
  else let val d = _digit_of(byte2int0($A.read<byte>(view, i))) in
    if d < 0 then acc else _leading_number(view, size, i + 1, stop, acc * 10 + d)
  end

(* The text without a leading v, as a builder; the text consumed *)
fn _without_v (text: $B.builder_v, strip: bool): $B.builder_v = let
  val @(array, size) = $B.to_arr(text)
  val @(frozen, view) = $A.freeze<byte>(array)
  val start = (if strip && size >= 1 && byte2int0($A.read<byte>(view, 0)) = 118 then 1 else 0): [s:nat | s <= 1] int s
  var out : $B.builder_v = $B.create()
  val () = (if start <= size then _put_range(view, start, size, 524288, out) else ())
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in out end

(* An error line on stderr: head, the range of the list (a path), then tail; the range's bytes
   are the path of a file found *)
fn _path_error {l:agz}{size:pos}{ls,le:nat | ls <= le; le <= size}{tail_size:nat}
  (list: !$A.borrow(byte, l, size), size: int size, ls: int ls, le: int le, tail: string tail_size): void = let
  var message : $B.builder_v = $B.create()
  val () = _bput(message, "version-pins: ")
  val () = _put_range(list, ls, le, size, message)
  val () = _bput(message, ": ")
  val () = _bput(message, tail)
  val () = _put(message, 10)
in _emit(message, true) end

(* The line "<path>: <node or java> <old> -> <new>" (moved), or "<path>: <node or java> <old> (<status>)"
   with the release for major, not moved and too new, to stdout *)
fn _report {l,l2,l3:agz}{size:pos}{ls,le:nat | ls <= le; le <= size}{n:pos}{vs,ve:nat | vs <= ve; ve <= n}{nsize:nat | nsize <= 524288}
  (list: !$A.borrow(byte, l, size), size: int size, ls: int ls, le: int le, java: bool,
   old: !$A.borrow(byte, l2, n), n: int n, vs: int vs, ve: int ve,
   new: !$A.borrow(byte, l3, 524288), nsize: int nsize, status: pin_status, age: int): void = let
  var line : $B.builder_v = $B.create()
  val () = _put_range(list, ls, le, size, line)
  val () = _bput(line, (if java then ": java " else ": node "))
  val () = _put_range(old, vs, ve, n, line)
  val () = (case+ status of
    | pin_moved() => let
        val () = _bput(line, " -> ")
      in _put_range(new, 0, nsize, 524288, line) end
    | pin_current() => _bput(line, " (current)")
    | pin_failed() => _bput(line, " (failed)")
    | _ => let
        val () = _bput(line, " (")
        val () = _bput(line, _status_words(status))
        val () = _bput(line, ": ")
        val () = _put_range(new, 0, nsize, 524288, line)
        val () = _bput(line, ", ")
        val () = _put_count(line, age, 10)
      in _bput(line, " days old)") end)
  val () = _put(line, 10)
in _out(line) end

(* The bytes of line (consumed) appended to the file at path (consumed): whether they were written
   and the file closed *)
fn _append_to_file (path: $B.builder_v, line: $B.builder_v): bool =
  case+ _open_log(path, $F.CreateOrAppend()) of
  | ~$R.err(_) => let val () = $B.builder_free(line) in false end
  | ~$R.ok(fd) => let
      val @(array, used) = $B.to_arr(line)
      val @(frozen, view) = $A.freeze<byte>(array)
      val @(left, right) = $A.borrow_split<byte>(frozen, view, used)
      val wrote = (if used >= 1 then (case+ $F.file_write(fd, left, used) of
          | ~$R.err(_) => false
          | ~$R.ok(_) => true) else true): bool
      val closed = (case+ $F.file_close(fd) of
        | ~$R.err(_) => false
        | ~$R.ok(_) => true): bool
      val () = $A.drop<byte>(frozen, $A.borrow_join<byte>(frozen, left, right))
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in wrote && closed end

(* The line (consumed) appended to the file at path (consumed) when is_set, else both freed: whether
   it was written, or is_set is false *)
fn _append_when_set (is_set: bool, path: $B.builder_v, line: $B.builder_v): bool =
  if is_set then _append_to_file(path, line)
  else let
    val () = $B.builder_free(path)
    val () = $B.builder_free(line)
  in true end

(* The move record of the pin (repository-prototype's tools/repin format: kind, name, old, new, age,
   status, tab separated) appended to the file REPIN_RECORDS names, when it is set (the relock's
   repin-command job sets it): whether it was written, or REPIN_RECORDS is not set. The name is the
   path without a leading "./". *)
fn _record {l,l2,l3:agz}{size:pos}{ls,le:nat | ls <= le; le <= size}{n:pos}{vs,ve:nat | vs <= ve; ve <= n}{nsize:nat | nsize <= 524288}
  (list: !$A.borrow(byte, l, size), size: int size, ls: int ls, le: int le, java: bool,
   old: !$A.borrow(byte, l2, n), n: int n, vs: int vs, ve: int ve,
   new: !$A.borrow(byte, l3, 524288), nsize: int nsize, status: pin_status, age: int): bool = let
  var path : $B.builder_v = $B.create()
  val is_set = _env("REPIN_RECORDS", path)
  var line : $B.builder_v = $B.create()
  val () = _bput(line, (if java then "java\t" else "node\t"))
  val name_start = (if le - ls >= 2 then
      (if _at(list, size, ls) = 46 && _at(list, size, ls + 1) = 47 then ls + 2 else ls)
    else ls): [s:nat | ls <= s; s <= le] int s
  val () = _put_range(list, name_start, le, size, line)
  val () = _put(line, 9)
  val () = _put_range(old, vs, ve, n, line)
  val () = _put(line, 9)
  val () = _put_range(new, 0, nsize, 524288, line)
  val () = _put(line, 9)
  val () = _put_count(line, age, 10)
  val () = _put(line, 9)
  val () = _bput(line, _status_words(status))
  val () = _put(line, 10)
in _append_when_set(is_set, path, line) end

(* The line "<path>: (unpinned)" to stdout *)
fn _report_unpinned {l:agz}{size:pos}{ls,le:nat | ls <= le; le <= size}
  (list: !$A.borrow(byte, l, size), size: int size, ls: int ls, le: int le): void = let
  var line : $B.builder_v = $B.create()
  val () = _put_range(list, ls, le, size, line)
  val () = _bput(line, ": (unpinned)\n")
in _out(line) end

(* Moves the version file at [ls, le) of the list (kind 0: .nvmrc, 1: .java-version, 2:
   .tool-versions): 0 when it was moved or is current or unpinned, 1 when it could not be, said on
   stderr. A line "<path>: <what> <old> -> <new>" (or "(current)", "(unpinned)") goes to stdout. *)
fn _move_file {l:agz}{size:pos}{ls,le:nat | ls <= le; le <= size}
  (list: !$A.borrow(byte, l, size), size: int size, ls: int ls, le: int le, kind: int, today: int): int = let
  var path : $B.builder_v = $B.create()
  val () = _put_range(list, ls, le, size, path)
in
  case+ _load(path) of
  | ~loaded_none() => let
      val () = _path_error(list, size, ls, le, "cannot be read (it is empty, over 1 MiB or not readable)")
    in 1 end
  | ~loaded_some(array, n) => let
      val @(frozen, view) = $A.freeze<byte>(array)
      val status = (if _unpinned(view, n, 0) then let
          val () = _report_unpinned(list, size, ls, le)
        in 0 end
        else let
          val @(code, vs, ve) = _value_in(view, n, 0, (if kind = 2 then 1 else 0))
        in
          if code = 3 then let
            val () = _path_error(list, size, ls, le, "has a java line, whose form in .tool-versions is not known to this tool")
          in 1 end
          else if code <> 0 then let
            val () = _path_error(list, size, ls, le, "holds no version")
          in 1 end
          else if ~_version_ok(view, n, vs, ve, kind = 1) then let
            val () = _path_error(list, size, ls, le, "holds a value that is not a version (digits and dots, with a v for node), so it is not moved; mark the file with a line '# unpinned: <reason>' to leave it")
          in 1 end
          else if ~_key_ok(_key_in(view, vs, ve)) then let
            val () = _path_error(list, size, ls, le, "holds a version with a number over 9 digits, which this tool does not compare")
          in 1 end
          else let
            val has_v = (_at(view, n, vs) = 118): bool
            val own = _key_in(view, vs, ve)
            var asked : $B.builder_v = $B.create()
            val @(decided, age) = (if kind = 1 then _lookup(true, _leading_number(view, n, vs, ve, 0), own, today, asked)
              else _lookup(false, 0, own, today, asked)): @(pin_status, int)
            val looked = _without_v(asked, kind <> 1)
            var full : $B.builder_v = $B.create()
            val () = (if has_v && kind <> 1 then _put(full, 118) else ())
            val () = _append(full, looked)
            val @(narray, nsize) = $B.to_arr(full)
            val @(nfrozen, nview) = $A.freeze<byte>(narray)
            val written = (case+ decided of
              | pin_failed() => let
                  val () = _path_error(list, size, ls, le, "was not moved: its lookup failed (said above)")
                in 1 end
              | pin_moved() => let
                  var content : $B.builder_v = $B.create()
                  val () = _put_range(view, 0, vs, n, content)
                  val () = _put_range(nview, 0, nsize, 524288, content)
                  val () = _put_range(view, ve, n, n, content)
                  var again : $B.builder_v = $B.create()
                  val () = _put_range(list, ls, le, size, again)
                in
                  if _store(again, content) then 0
                  else let
                    val () = _path_error(list, size, ls, le, "cannot be written")
                  in 1 end
                end
              | _ => 0): int
            val recorded = (if written <> 0 then 1
              else let
                val () = _report(list, size, ls, le, kind = 1, view, n, vs, ve, nview, nsize, decided, age)
              in
                if _record(list, size, ls, le, kind = 1, view, n, vs, ve, nview, nsize, decided, age) then 0
                else let
                  val () = _path_error(list, size, ls, le, "was looked up, but its move record cannot be added to the file REPIN_RECORDS names")
                in 1 end
              end): int
            val () = $A.drop<byte>(nfrozen, nview)
            val () = $A.free<byte>($A.thaw<byte>(nfrozen))
          in recorded end
        end): int
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in status end
end

(* ---- the workflows ---- *)

(* Whether the value after the key at p is a literal: not empty, not a comment, not an expression *)
fn _scan_literal {l:agz}{size:pos}{p,e:nat | p <= e; e <= size}
  (view: !$A.borrow(byte, l, size), size: int size, p: int p, e: int e): bool = let
  val @(s, t) = _after_key(view, size, p, e, 13)
in
  if s >= t then false
  else if byte2int0($A.read<byte>(view, s)) = 35 then false
  else ~_contains(view, size, s, e, "${{")
end

(* The start of the key of a line [q, e): after a list item's dash and blanks when it has one *)
fn _after_dash {l:agz}{size:pos}{q,e:nat | q <= e; e <= size}
  (view: !$A.borrow(byte, l, size), size: int size, q: int q, e: int e): [p:nat | q <= p; p <= e] int p =
  if q + 2 <= e then
    (if byte2int0($A.read<byte>(view, q)) = 45 && byte2int0($A.read<byte>(view, q + 1)) = 32
     then _skip_blanks(view, size, q + 2, e) else q)
  else q

(* The first line of a workflow that holds a literal Node or Java version (a node-version: or a
   java-version: with a value that is not an expression), or, when a java-version file is there,
   a distribution: that is not temurin (the only one whose releases are looked up). code 0:
   none; 1: a literal; 2: another distribution; the line is [a, b). *)
fun _scan {l:agz}{size:pos}{i:nat | i <= size} .<size - i>.
  (view: !$A.borrow(byte, l, size), size: int size, i: int i, java: bool)
  : [a,b:nat | a <= b; b <= size] @(int, int a, int b) = let
  val e = _line_end(view, size, i)
  val q = _skip_blanks(view, size, i, e)
  val p = _after_dash(view, size, q, e)
  val keyed = (_starts(view, size, p, e, "node-version:") || _starts(view, size, p, e, "java-version:")): bool
  val other = (if java && _starts(view, size, p, e, "distribution:") then let
      val @(s, t) = _after_key(view, size, p, e, 13)
    in ~(_starts(view, size, s, t, "temurin") && t - s = 7)
       && ~(_starts(view, size, s, t, "'temurin'") && t - s = 9)
       && ~(_starts(view, size, s, t, "\"temurin\"") && t - s = 9) end
    else false): bool
in
  if keyed && _scan_literal(view, size, p, e) then @(1, i, e)
  else if other then @(2, i, e)
  else if e >= size then @(0, 0, 0)
  else _scan(view, size, e + 1, java)
end

(* Checks the workflow at [ls, le) of the list: 0 when it holds no literal, else 1 (said) *)
fn _check_workflow {l:agz}{size:pos}{ls,le:nat | ls <= le; le <= size}
  (list: !$A.borrow(byte, l, size), size: int size, ls: int ls, le: int le, java: bool): int = let
  var path : $B.builder_v = $B.create()
  val () = _put_range(list, ls, le, size, path)
in
  case+ _load(path) of
  | ~loaded_none() => let
      val () = _path_error(list, size, ls, le, "cannot be read (it is empty, over 1 MiB or not readable)")
    in 1 end
  | ~loaded_some(array, n) => let
      val @(frozen, view) = $A.freeze<byte>(array)
      val @(code, a, b) = _scan(view, n, 0, java)
      val () = (if code = 0 then ()
        else let
          var message : $B.builder_v = $B.create()
          val () = _bput(message, "version-pins: ")
          val () = _put_range(list, ls, le, size, message)
          val () = (if code = 1 then _bput(message, ": a literal version, which belongs in a version file read by node-version-file or java-version-file: ")
            else _bput(message, ": a distribution that is not temurin, whose releases are the ones looked up: "))
          val () = _put_range(view, a, b, n, message)
          val () = _put(message, 10)
        in _emit(message, true) end)
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in (if code = 0 then 0 else 1) end
end

(* ---- the files of a repository ---- *)

(* The lines of the list of files from i on: mode 0 checks each workflow, mode 1 moves each version
   file; the first failure ends it *)
fun _each {l:agz}{size:pos}{i:nat | i <= size} .<size - i>.
  (list: !$A.borrow(byte, l, size), size: int size, i: int i, mode: int, today: int, java: bool): int = let
  val e = _line_end(list, size, i)
  val status = (if e <= i then 0
    else if mode = 0 then
      (if _ends(list, size, i, e, ".yml") || _ends(list, size, i, e, ".yaml") then _check_workflow(list, size, i, e, java) else 0)
    else if _ends(list, size, i, e, "/.nvmrc") then _move_file(list, size, i, e, 0, today)
    else if _ends(list, size, i, e, "/.java-version") then _move_file(list, size, i, e, 1, today)
    else if _ends(list, size, i, e, "/.tool-versions") then _move_file(list, size, i, e, 2, today)
    else 0): int
in
  if status <> 0 then status
  else if e >= size then 0
  else _each(list, size, e + 1, mode, today, java)
end

(* version-pins DIRECTORY: moves the version files under the directory; 0 when every one was looked
   up (whatever its status), 1 when something failed (said on stderr) *)
fn _version_pins {l:agz}{start:nat}{stop:int | start <= stop; stop <= 4096}
  (bytes: !$A.borrow(byte, l, 4096), start: int start, stop: int stop): int = let
  val today = _today()
in
  if today < 0 then let
    val () = _say_text("version-pins: cannot read today's date (date -u +%Y-%m-%d, or VERSION_PINS_TODAY as YYYY-MM-DD)\n")
  in 1 end
  else let
    val status = _capture("find",
      $L.list_vt_cons(_argument(_range_text(bytes, start, stop)),
      _a("(", _a("-name", _a("node_modules", _a("-o", _a("-name", _a(".git", _a(")", _a("-prune", _a("-o", _a("-type", _a("f", _a("(", _a("-name", _a(".nvmrc", _a("-o", _a("-name", _a(".java-version", _a("-o", _a("-name", _a(".tool-versions", _a("-o", _a("-path", _a("*/.github/*.yml", _a("-o", _a("-path", _a("*/.github/*.yaml", _a(")", _a("-print", $L.list_vt_nil()))))))))))))))))))))))))))))))
  in
    if status <> 0 then let
      var message : $B.builder_v = $B.create()
      val () = _bput(message, "version-pins: cannot list the files under ")
      val () = _append(message, _range_text(bytes, start, stop))
      val () = _put(message, 10)
      val () = _emit(message, true)
    in 1 end
    else (case+ _load(_answer_path()) of
      | ~loaded_none() => let
          val () = _say_text("version-pins: no version file and no workflow found\n")
        in 0 end
      | ~loaded_some(array, n) => let
          val @(frozen, view) = $A.freeze<byte>(array)
          val java = _contains(view, n, 0, n, "/.java-version")
          val checked = _each(view, n, 0, 0, today, java)
          val moved = (if checked = 0 then _each(view, n, 0, 1, today, java) else checked): int
          val () = $A.drop<byte>(frozen, view)
          val () = $A.free<byte>($A.thaw<byte>(frozen))
        in moved end)
  end
end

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
    else if _is(view, command_start, command_stop, "version-pins") && label_stop > label_start && program_start >= size
      then _version_pins(view, label_start, label_stop)
    else let
      val () = _say_text("usage: e2e-setup retry LABEL PROGRAM [ARGUMENT...] | npm-ci | browsers | playwright-version | playwright-environment | asan | version-pins DIRECTORY\n")
    in 2 end): int
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in (if status <> 0 then exit_void(status) else ()) end
