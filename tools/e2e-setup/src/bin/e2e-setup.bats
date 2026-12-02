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
    else let
      val () = _say_text("usage: e2e-setup retry LABEL PROGRAM [ARGUMENT...] | npm-ci | browsers | playwright-version | playwright-environment | asan\n")
    in 2 end): int
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in (if status <> 0 then exit_void(status) else ()) end
