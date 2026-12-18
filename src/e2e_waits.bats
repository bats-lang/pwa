(* e2e_waits -- gen-pwa e2e-waits: the e2e specs of an app that wait by time (bats-lang/pwa#361, keyword: e2e waits).
   Build tooling for the app's CI, run by gen-pwa test before Playwright starts: nothing here is part of what pwa
   generates or of what the app runs. A race that reached main (quire#1318) was never caught by a test because the
   suite waited by a timer, a throttled CPU or a poll limit past the test's budget, where the step must be held open
   by a seam (a promise or a gate the test releases) and the test wait for an event.

   gen-pwa e2e-waits [ROOT]     (ROOT holds e2e/; default: the current directory)

   reads every .js, .mjs, .cjs, .ts and .mts file below ROOT/e2e (a directory node_modules and the names . and .. are
   not entered), and says each finding on standard output as
   `e2e/<path>:<line>: <what> (<the line, trimmed, cut at 80 characters>)`; the exit status is 1 when there is a
   finding or a refusal, else 0. A finding is a line (a line whose first non-space text is a comment mark, two
   slashes, a star or a slash and a star, is not code) with:

   * `waitForTimeout(`;
   * a sleep: `setTimeout(` (not `test.setTimeout(`, a test's budget) whose first argument is a bare function name
     (`setTimeout(r, 500)`) or an arrow that only resolves (`() => resolve()`, `() => { resolve(); }`, the resolver named
     r, res, resolve, done, ok or fulfill) and whose delay is not 0 (a 0 is a yield to the event loop). A timer with a
     body of its own is a limit, not a sleep; a timer whose handle is kept (`limit = setTimeout(`) is a limit when
     `clearTimeout(limit)` is within 15 lines either side of it, and a sleep when it is never cleared;
   * (the exception: the first line of ROOT's e2e/ that is `const lasting = ...setTimeout(...)` defines the one span helper, an
     instrument's own duration or cadence, and is no finding; a second such line is, bats-lang/pwa#402)
   * `setCPUThrottlingRate`, which makes a test slow to widen a race instead of holding its step open;
   * a limit `timeout: N` (N a number written out) with N greater than the test's budget: the wait outlasts the
     test it is in. The budget is the M of the last `test.setTimeout(M)` above the line in the file (an M that is not a
     number written out is a budget this lint cannot read, and no limit is judged below it), else the config's
     own timeout, else Playwright's default of 30000 ms; a budget of 0 is no timeout, and no limit is judged under it.
     The config is ROOT's first playwright.config.ts, .js, .mts, .mjs, .cts or .cjs (Playwright's order), and its
     timeout is the `timeout: N` key of brace depth 1, the config object's own (a key nested in it, a comment and a
     string are skipped); a timeout that is not a number written out is refused as its own case, never guessed.

   A spec that holds a step open by a promise it releases, and waits for an event, is none of these. A file over
   1048575 bytes, one that cannot be read and a directory nested deeper than 16 levels are refused as their own cases,
   never read cut. Lines are split at a newline only; a space and a word character are ASCII ones. *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use env as E
#use file as F
#use result as R

val g_refused = ref<int>(0)
val g_kept_from = ref<[i:int] int i>(0)
val g_kept_to = ref<[i:int] int i>(0)
val g_budget = ref<int>(~1)
val g_spans = ref<int>(0)
(* the budget of a test with no test.setTimeout above it: the config's timeout, or 30000; -1 when none is judged *)
val g_config_budget = ref<int>(30000)

fn is_word (c: int): bool = (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c = 95

(* A character of an identifier: a word character or a dollar *)
fn is_name (c: int): bool = is_word(c) || c = 36

fn is_digit (c: int): bool = c >= 48 && c <= 57

(* ============================================================
   Bytes
   ============================================================ *)

(* The byte of a[0, n) at i, or 0 outside it *)
fn byte_in {l:agz}{m:pos}{n:nat | n <= m}{i:int}
  (a: !$A.arr(byte, l, m), n: int n, i: int i): int =
  if i < 0 then 0
  else if i >= n then 0
  else byte2int0($A.get<byte>(a, i))

(* Python's str.isspace on ASCII: the space, \t \n \v \f \r and the separators 28 to 31 *)
fn is_space (c: int): bool =
c = 32 || (c >= 9 && c <= 13) || (c >= 28 && c <= 31)

(* One past the last position of a[0, e) whose byte is not a space, or 0 *)
fun trim_end_loop {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n} .<e>.
  (a: !$A.arr(byte, l, m), n: int n, e: int e): [q:nat | q <= e] int q =
  if e <= 0 then 0
  else if is_space(byte_in(a, n, e - 1)) then trim_end_loop(a, n, e - 1)
  else e

fn trim_end {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}
  (a: !$A.arr(byte, l, m), n: int n, e: int e): [q:nat | q <= e] int q =
trim_end_loop(a, n, e)

(* The text s is the bytes of a[0, n) at p (and is within them) *)
fun has_text_at_loop {l:agz}{m:pos}{n:nat | n <= m}{p:int}{sl:nat}{i:nat | i <= sl} .<sl - i>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, s: string sl, slen: int sl, i: int i): bool =
  if i >= slen then true
  else if p + i < 0 then false
  else if p + i >= n then false
  else if byte_in(a, n, p + i) = char2int0(string_get_at(s, i))
  then has_text_at_loop(a, n, p, s, slen, i + 1)
  else false

fn has_text_at {l:agz}{m:pos}{n:nat | n <= m}{p:int}{sl:nat}{i:nat | i <= sl}
  (a: !$A.arr(byte, l, m), n: int n, p: int p, s: string sl, slen: int sl, i: int i): bool =
has_text_at_loop(a, n, p, s, slen, i)

(* The end of the line that starts at p: the first newline of a[p, n), or n *)
fun line_end_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [e:nat | p <= e; e <= n] int e =
  if p >= n then p
  else if byte_in(a, n, p) = 10 then p
  else line_end_loop(a, n, p + 1)

fn line_end {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [e:nat | p <= e; e <= n] int e =
line_end_loop(a, n, p)

(* a[from, to) printed as it is *)
fun print_span_loop {l:agz}{m:pos}{n:nat | n <= m}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, m), n: int n, i: int i, upto: int): void =
  if i >= n then ()
  else if i >= upto then ()
  else let
    val () = print_char(int2char0(byte_in(a, n, i)))
  in print_span_loop(a, n, i + 1, upto) end

fn print_span {l:agz}{m:pos}{n:nat | n <= m}{i:nat | i <= n}
  (a: !$A.arr(byte, l, m), n: int n, i: int i, upto: int): void =
print_span_loop(a, n, i, upto)

(* ============================================================
   Paths: an array of 8192 bytes, the position 8192 meaning that something did not fit
   ============================================================ *)

fn new_path (): [l:agz] $A.arr(byte, l, 8192) =
$A.alloc<byte>(8192)

fun add_text_loop {l:agz}{sl:nat}{p:nat}{i:nat | i <= sl; p + sl <= 8191} .<sl - i>.
  (path: !$A.arr(byte, l, 8192), s: string sl, slen: int sl, p: int p, i: int i): void =
  if i >= slen then ()
  else let
    val () = $A.set<byte>(path, p + i, $A.int2byte($AR.low_byte(char2int0(string_get_at(s, i)))))
  in add_text_loop(path, s, slen, p, i + 1) end

(* The text s put at p: the position after it, or 8192 when it does not fit (and then it stays 8192) *)
fn path_add_text {l:agz}{p:nat | p <= 8192}{sl:nat}
  (path: !$A.arr(byte, l, 8192), p: int p, s: string sl): [q:nat | q <= 8192] int q =
let
  val slen = g1u2i(string1_length(s))
in
  if p + slen > 8191 then 8192
  else let
    val () = add_text_loop(path, s, slen, p, 0)
  in p + slen end
end

fun add_bytes_loop {l:agz}{ls:agz}{ms:pos}{n:nat | n <= ms}{p:nat}{i:nat | i <= n; p + n <= 8191} .<n - i>.
  (path: !$A.arr(byte, l, 8192), src: !$A.arr(byte, ls, ms), n: int n, p: int p, i: int i): void =
  if i >= n then ()
  else let
    val () = $A.set<byte>(path, p + i, $A.get<byte>(src, i))
  in add_bytes_loop(path, src, n, p, i + 1) end

(* The bytes src[from, upto) put at p, as path_add_text puts a text *)
fn path_add_bytes {l:agz}{ls:agz}{ms:pos}{n:nat | n <= ms}{p:nat | p <= 8192}
  (path: !$A.arr(byte, l, 8192), p: int p, src: !$A.arr(byte, ls, ms), n: int n): [q:nat | q <= 8192] int q =
  if p + n > 8191 then 8192
  else let
    val () = add_bytes_loop(path, src, n, p, 0)
  in p + n end

(* ============================================================
   A file read whole, at most 65536 bytes (read_large: 1048575)
   ============================================================ *)

datavtype small_text =
  | {l:agz}{m:pos}{n:nat | n < m} small_ok of ($A.arr(byte, l, m), int n)
  | small_absent of ()
  | small_unreadable of ($F.io_error)
  | small_too_large of ()

(* A path that names nothing (or a directory, or goes through a file) is absent, as os.path.isfile says; any other failure is its own *)
fn small_of_error (e: $F.io_error): small_text =
  case+ e of
  | $F.NotFound() => small_absent()
  | $F.NotADirectory() => small_absent()
  | $F.IsADirectory() => small_absent()
  | _ => small_unreadable(e)

fn small_in_fd {cap:nat | cap <= 1048575} (fd: $F.fd, cap: int cap): small_text =
  case+ $F.fd_size(fd) of
  | ~$R.err(e) => let
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in small_of_error(e) end
  | ~$R.ok(z) =>
    if z > cap then let
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in small_too_large() end
    else let
      val buf = $A.alloc<byte>(z + 1)
      val got = $F.file_read(fd, buf, z + 1)
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in
      case+ got of
      | ~$R.err(e) => let
          val () = $A.free<byte>(buf)
        in small_of_error(e) end
      | ~$R.ok(k) =>
        if k = z then small_ok(buf, z)
        else let
          val () = $A.free<byte>(buf)
        in small_unreadable($F.DeviceError()) end
    end

(* The same, for a file of at most 1048575 bytes (the largest array the array package allocates, less the byte the read asks for
   past the end; keyword: e2e waits, quire#1205: a spec of e2e/ is over 65536 bytes). A larger file is small_too_large. *)
fn read_large {l:agz} (path: $A.arr(byte, l, 8192)): small_text =
let
  val @(fz, bv) = $A.freeze<byte>(path)
  val opened = $F.file_open(bv, 8192, $F.ReadOnly(), $F.OpenExisting(), 0)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ opened of
  | ~$R.err(e) => small_of_error(e)
  | ~$R.ok(fd) => small_in_fd(fd, 1048575)
end

(* ============================================================
   A directory's names
   ============================================================ *)

(* The entries of the directory at the path (consumed), sorted by name, "." and ".." among them *)
fn read_directory {l:agz} (path: $A.arr(byte, l, 8192)): $R.result([k:nat] $F.entries(k), $F.io_error) =
let
  val @(fz, bv) = $A.freeze<byte>(path)
  val r = $F.dir_read(bv, 8192)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in r end

(* Entry i's name in an array of 1024 bytes and its length *)
fn entry_name {n:nat}{i:nat | i < n} (es: !$F.entries(n), i: int i): [l:agz][k:nat | k < 1024] @($A.arr(byte, l, 1024), int k) =
let
  val name = $A.alloc<byte>(1024)
  val k = $F.entries_name(es, i, name, 1024)
in @(name, k) end

(* The name is "." or ".." *)
fn is_dot_name {l:agz}{k:nat | k < 1024} (name: !$A.arr(byte, l, 1024), k: int k): bool =
  if k = 1 then byte_in(name, 1024, 0) = 46
  else if k = 2 then byte_in(name, 1024, 0) = 46 && byte_in(name, 1024, 1) = 46
  else false

(* ============================================================
   The arguments
   ============================================================ *)

(* The position of argument number i (argv[0] is 0) in the NUL-separated bytes a[0, n), or n when there are fewer *)
fun arg_start_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, i: int): [q:nat | p <= q; q <= n] int q =
  if i <= 0 then p
  else if p >= n then n
  else if byte_in(a, n, p) = 0 then arg_start_loop(a, n, p + 1, i - 1)
  else arg_start_loop(a, n, p + 1, i)

fn arg_start {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}
  (a: !$A.arr(byte, l, m), n: int n, p: int p, i: int): [q:nat | p <= q; q <= n] int q =
arg_start_loop(a, n, p, i)

(* The end of the argument that starts at p: its NUL, or n *)
fun arg_end_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [e:nat | p <= e; e <= n] int e =
  if p >= n then p
  else if byte_in(a, n, p) = 0 then p
  else arg_end_loop(a, n, p + 1)

fn arg_end {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [e:nat | p <= e; e <= n] int e =
arg_end_loop(a, n, p)

fun add_range_loop {l:agz}{ls:agz}{ms:pos}{p:nat}{from:nat}{k:nat | from + k <= ms; p + k <= 8191}{i:nat | i <= k} .<k - i>.
  (path: !$A.arr(byte, l, 8192), src: !$A.arr(byte, ls, ms), from: int from, k: int k, p: int p, i: int i): void =
  if i >= k then ()
  else let
    val () = $A.set<byte>(path, p + i, $A.get<byte>(src, from + i))
  in add_range_loop(path, src, from, k, p, i + 1) end

(* The bytes src[from, upto) of src[0, n) put at p, as path_add_text puts a text *)
fn path_add_range {l:agz}{ls:agz}{ms:pos}{n:nat | n <= ms}{p:nat | p <= 8192}{from:nat | from <= n}{upto:nat | from <= upto; upto <= n}
  (path: !$A.arr(byte, l, 8192), p: int p, src: !$A.arr(byte, ls, ms), n: int n, from: int from, upto: int upto): [q:nat | q <= 8192] int q =
  if p + (upto - from) > 8191 then 8192
  else let
    val () = add_range_loop(path, src, from, upto - from, p, 0)
  in p + (upto - from) end


fun arg_copy_loop {l:agz}{ld:agz}{from:nat}{k:nat | from + k <= 4096}{i:nat | i <= k} .<k - i>.
  (a: !$A.arr(byte, l, 4096), dst: !$A.arr(byte, ld, 4096), from: int from, k: int k, i: int i): void =
  if i >= k then ()
  else let
    val () = $A.set<byte>(dst, i, $A.get<byte>(a, from + i))
  in arg_copy_loop(a, dst, from, k, i + 1) end

(* The argument bytes a[from, upto) as an array of 4096 of their own, and their count *)
fn arg_copy {l:agz}{n:nat | n <= 4096}{from:nat | from <= n}{upto:nat | from <= upto; upto <= n}
  (a: !$A.arr(byte, l, 4096), n: int n, from: int from, upto: int upto): [ld:agz][k:nat | k <= 4096] @($A.arr(byte, ld, 4096), int k) = let
  val dst = $A.alloc<byte>(4096)
  val () = arg_copy_loop(a, dst, from, upto - from, 0)
in @(dst, upto - from) end

(* ============================================================
   Scanning a line a[p, e) (the line is within a[0, n))
   ============================================================ *)

fun skip_ws_loop {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e} .<e - i>.
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i): [q:nat | q <= e] int q =
  if i >= e then e
  else if is_space(byte_in(a, n, i)) then skip_ws_loop(a, n, e, i + 1)
  else i

(* The first position at or after i, and before e, that is not a space, or e *)
fn skip_ws {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:int}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i): [q:nat | q <= e] int q =
  if i >= e then e
  else if i < 0 then skip_ws_loop(a, n, e, 0)
  else skip_ws_loop(a, n, e, i)

(* The text s is the bytes of the line at i *)
fn text_in {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:int}{sl:nat}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i, s: string sl): bool = let
  val slen = g1u2i(string1_length(s))
in
  if i < 0 then false
  else if i + slen <= e then has_text_at(a, n, i, s, slen, 0)
  else false
end

(* The end of the run of word characters (or, with dollar, identifier characters) from i *)
fun run_end_loop {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e} .<e - i>.
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i, dollar: bool): [q:nat | i <= q; q <= e] int q =
  if i >= e then e
  else if (if dollar then is_name(byte_in(a, n, i)) else is_word(byte_in(a, n, i))) then run_end_loop(a, n, e, i + 1, dollar)
  else i

(* The line starts, after its spaces, with a comment mark: it is not code *)
fn is_comment_line {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{p:int}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, p: int p): bool = let
  val q = skip_ws(a, n, e, p)
in
  text_in(a, n, e, q, "//") || text_in(a, n, e, q, "*") || text_in(a, n, e, q, "/*")
end

(* ============================================================
   waitForTimeout(
   ============================================================ *)

fun has_wait_for_timeout {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e} .<e - i>.
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i): bool =
  if i >= e then false
  else if byte_in(a, n, i) = 119 && ~is_word(byte_in(a, n, i - 1)) && text_in(a, n, e, i, "waitForTimeout") then let
    val j = skip_ws(a, n, e, i + 14)
  in
    if j < e && byte_in(a, n, j) = 40 then true else has_wait_for_timeout(a, n, e, i + 1)
  end
  else has_wait_for_timeout(a, n, e, i + 1)

(* ============================================================
   setTimeout( with a bare function or a resolving arrow, and a delay that is not 0
   ============================================================ *)

(* After the comma at the position j - 1: the delay is not a 0 followed by a comma or a closing parenthesis *)
fn not_zero_delay {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:int}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i): bool = let
  val j = skip_ws(a, n, e, i)
in
  if j < e && byte_in(a, n, j) = 48 then let
    val k = skip_ws(a, n, e, j + 1)
  in
    ~(k < e && (byte_in(a, n, k) = 44 || byte_in(a, n, k) = 41))
  end
  else true
end

(* Spaces, a comma, and then a delay that is not 0 *)
fn comma_then_delay {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:int}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i): bool = let
  val j = skip_ws(a, n, e, i)
in
  if j < e && byte_in(a, n, j) = 44 then not_zero_delay(a, n, e, j + 1) else false
end

(* The bytes [from, upto) are one of the names a promise's resolver has *)
fn resolver_name {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{from:int}{upto:int}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, from: int from, upto: int upto): bool = let
  val len = upto - from
in
  (len = 1 && text_in(a, n, e, from, "r")) || (len = 3 && text_in(a, n, e, from, "res"))
    || (len = 7 && text_in(a, n, e, from, "resolve")) || (len = 4 && text_in(a, n, e, from, "done"))
    || (len = 2 && text_in(a, n, e, from, "ok")) || (len = 7 && text_in(a, n, e, from, "fulfill"))
end

(* Spaces, an opening parenthesis, spaces and a closing one from i: the position after it, or -1 *)
fn empty_call {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:int}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i): [q:int] int q = let
  val j = skip_ws(a, n, e, i)
in
  if j < e && byte_in(a, n, j) = 40 then let
    val k = skip_ws(a, n, e, j + 1)
  in
    if k < e && byte_in(a, n, k) = 41 then k + 1 else ~1
  end
  else ~1
end

(* What follows the arrow of `() =>`: a resolver called, or a braced body that only calls it, then the comma and the delay *)
fn arrow_body {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{k:nat | k <= e}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, k: int k): bool =
  if k >= e then false
  else if byte_in(a, n, k) = 123 then let
    val s = skip_ws(a, n, e, k + 1)
    val r = run_end_loop(a, n, e, s, false)
  in
    if ~resolver_name(a, n, e, s, r) then false
    else let
      val c = empty_call(a, n, e, r)
    in
      if c < 0 then false
      else let
        val s1 = skip_ws(a, n, e, c)
        val s2 = (if s1 < e && byte_in(a, n, s1) = 59 then s1 + 1 else s1): [q:int] int q
        val s3 = skip_ws(a, n, e, s2)
      in
        if s3 < e && byte_in(a, n, s3) = 125 then comma_then_delay(a, n, e, s3 + 1) else false
      end
    end
  end
  else let
    val r = run_end_loop(a, n, e, k, false)
  in
    if ~resolver_name(a, n, e, k, r) then false
    else let
      val c = empty_call(a, n, e, r)
    in
      if c < 0 then false else comma_then_delay(a, n, e, c)
    end
  end

(* The text setTimeout is at i, with its spaces and an opening parenthesis: its first argument makes it a sleep *)
fn sleep_here {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:int}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i): bool = let
  val j = skip_ws(a, n, e, i + 10)
in
  if j >= e then false
  else if byte_in(a, n, j) <> 40 then false
  else let
    val k = skip_ws(a, n, e, j + 1)
    val c = byte_in(a, n, k)
  in
    if k >= e then false
    else if c = 95 || c = 36 || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) then let
      val r = run_end_loop(a, n, e, k, true)
    in comma_then_delay(a, n, e, r) end
    else if c = 40 then let
      val k2 = skip_ws(a, n, e, k + 1)
    in
      if k2 < e && byte_in(a, n, k2) = 41 then let
        val k3 = skip_ws(a, n, e, k2 + 1)
      in
        if text_in(a, n, e, k3, "=>") then arrow_body(a, n, e, skip_ws(a, n, e, k3 + 2)) else false
      end
      else false
    end
    else false
  end
end

fun has_sleep {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e} .<e - i>.
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i): bool =
  if i >= e then false
  else if byte_in(a, n, i) = 115 && ~is_word(byte_in(a, n, i - 1)) && byte_in(a, n, i - 1) <> 46
    && text_in(a, n, e, i, "setTimeout") && sleep_here(a, n, e, i) then true
  else has_sleep(a, n, e, i + 1)


(* ============================================================
   A kept handle: `name = setTimeout(` and a clearTimeout of the name within 15 lines
   ============================================================ *)

fn kept_match {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{j:int}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, j: int j): bool = let
  val k = skip_ws(a, n, e, j)
in
  if k < e && byte_in(a, n, k) = 61 then let
    val k2 = skip_ws(a, n, e, k + 1)
  in
    if text_in(a, n, e, k2, "setTimeout") then let
      val k3 = skip_ws(a, n, e, k2 + 10)
    in k3 < e && byte_in(a, n, k3) = 40 end
    else false
  end
  else false
end

fn next_from {e:nat}{i:nat | i < e}{j:nat | i <= j; j <= e} (i: int i, j: int j): [q:nat | i < q; q <= e] int q =
  if j > i then j else i + 1

(* The first identifier of the line that is followed by `= setTimeout(`: its bytes are kept in g_kept_from and g_kept_to *)
fun kept_find {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e} .<e - i>.
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i): bool =
  if i >= e then false
  else if is_name(byte_in(a, n, i)) then let
    val j = run_end_loop(a, n, e, i, true)
  in
    if kept_match(a, n, e, j) then let
      val () = !g_kept_from := i
      val () = !g_kept_to := j
    in true end
    else kept_find(a, n, e, next_from{e}(i, j))
  end
  else kept_find(a, n, e, i + 1)

fun range_eq {l:agz}{m:pos}{n:nat | n <= m}{x:int}{y:int}{len:nat}{j:nat | j <= len} .<len - j>.
  (a: !$A.arr(byte, l, m), n: int n, x: int x, y: int y, len: int len, j: int j): bool =
  if j >= len then true
  else if byte_in(a, n, x + j) = byte_in(a, n, y + j) then range_eq(a, n, x, y, len, j + 1)
  else false

(* clearTimeout, spaces, an opening parenthesis, spaces, the name, spaces, a closing parenthesis, at i *)
fn clear_at {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:int}{from:int}{upto:int}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i, from: int from, upto: int upto): bool =
  if ~(byte_in(a, n, i) = 99 && ~is_word(byte_in(a, n, i - 1)) && text_in(a, n, e, i, "clearTimeout")) then false
  else let
    val j = skip_ws(a, n, e, i + 12)
  in
    if j < e && byte_in(a, n, j) = 40 then let
      val k = skip_ws(a, n, e, j + 1)
      val len = upto - from
    in
      if len < 0 then false
      else if k + len <= e && range_eq(a, n, k, from, len, 0) then let
        val q = skip_ws(a, n, e, k + len)
      in q < e && byte_in(a, n, q) = 41 end
      else false
    end
    else false
  end

fun line_clears {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e}{from:int}{upto:int} .<e - i>.
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i, from: int from, upto: int upto): bool =
  if i >= e then false
  else if clear_at(a, n, e, i, from, upto) then true
  else line_clears(a, n, e, i + 1, from, upto)

(* The start of the line that holds position i *)
fun line_start {l:agz}{m:pos}{n:nat | n <= m}{i:nat} .<i>.
  (a: !$A.arr(byte, l, m), n: int n, i: int i): [q:nat | q <= i] int q =
  if i <= 0 then 0
  else if byte_in(a, n, i - 1) = 10 then i
  else line_start(a, n, i - 1)

(* The start of the line k lines before the line that starts at p, or the first line *)
fun back_lines {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}{k:nat} .<p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, k: int k): [q:nat | q <= p] int q =
  if k <= 0 then p
  else if p <= 0 then 0
  else back_lines(a, n, line_start(a, n, p - 1), k - 1)

(* The start of the line k lines after the line that starts at p, or n *)
fun forward_lines {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}{k:nat} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, k: int k): [q:nat | q <= n] int q =
  if k <= 0 then p
  else if p >= n then n
  else let
    val e = line_end(a, n, p)
  in
    if e >= n then n else forward_lines(a, n, e + 1, k - 1)
  end

(* Some code line that starts before limit, from p on, clears the name a[from, upto) *)
fun window_clears {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}{limit:int}{from:int}{upto:int} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, limit: int limit, from: int from, upto: int upto): bool =
  if p >= limit then false
  else if p >= n then false
  else let
    val e = line_end(a, n, p)
  in
    if ~is_comment_line(a, n, e, p) && line_clears(a, n, e, p, from, upto) then true
    else if e >= n then false
    else window_clears(a, n, e + 1, limit, from, upto)
  end


(* ============================================================
   The verdicts on one line
   ============================================================ *)

(* The first position of the text s in a[i, e), or -1 *)
fun find_text {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e}{sl:nat} .<e - i>.
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i, s: string sl): [q:int] int q =
  if i >= e then ~1
  else if text_in(a, n, e, i, s) then i
  else find_text(a, n, e, i + 1, s)

(* The number written out in digits at a[i, e), or -1 when no digit is there; at most 999999999 (a longer one is that) *)
fun read_digits {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e} .<e - i>.
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i, acc: int, count: int): int =
  if i >= e then (if count = 0 then ~1 else acc)
  else if is_digit(byte_in(a, n, i)) then
    read_digits(a, n, e, i + 1, (if acc >= 99999999 then 999999999 else acc * 10 + (byte_in(a, n, i) - 48)), count + 1)
  else if count = 0 then ~1
  else acc

(* Every byte of a[from, upto) is a digit, and there is one *)
fun all_digits {l:agz}{m:pos}{n:nat | n <= m}{i:nat | i <= n}{upto:nat | upto <= n} .<n - i>.
  (a: !$A.arr(byte, l, m), n: int n, i: int i, upto: int upto): bool =
  if i >= upto then true
  else if is_digit(byte_in(a, n, i)) then (if i + 1 <= n then all_digits(a, n, i + 1, upto) else false)
  else false

(* The M of `test.setTimeout(M)` on the line (M a number written out, then the closing parenthesis), -1 when the line
   has no test.setTimeout, -2 when its argument is anything else (testInfo.timeout + 120000): a budget this lint cannot read *)
fn budget_of_line {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{p:nat | p <= e}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, p: int p): int = let
  val j = find_text(a, n, e, p, "test.setTimeout")
in
  if j < 0 then ~1
  else let
    val k = skip_ws(a, n, e, j + 15)
  in
    if k < e && byte_in(a, n, k) = 40 then let
      val d = skip_ws(a, n, e, k + 1)
      val r = run_end_loop(a, n, e, d, false)
      val after = skip_ws(a, n, e, r)
    in
      if r > d && after < e && byte_in(a, n, after) = 41 && all_digits(a, n, d, r) then read_digits(a, n, e, d, 0, 0)
      else ~2
    end
    else ~1
  end
end

(* The N of the first `timeout: N` of the line that is greater than the budget, or -1 *)
fun limit_scan {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e} .<e - i>.
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i, budget: int): int =
  if i >= e then ~1
  else if byte_in(a, n, i) = 116 && ~is_word(byte_in(a, n, i - 1)) && text_in(a, n, e, i, "timeout") then let
    val j = skip_ws(a, n, e, i + 7)
  in
    if j < e && byte_in(a, n, j) = 58 then let
      val v = read_digits(a, n, e, skip_ws(a, n, e, j + 1), 0, 0)
    in
      if v > budget then v else limit_scan(a, n, e, i + 1, budget)
    end
    else limit_scan(a, n, e, i + 1, budget)
  end
  else limit_scan(a, n, e, i + 1, budget)

(* A sleep: a setTimeout that is no limit, and no kept handle that is cleared near it *)
fn is_sleep {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{p:nat | p <= e}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, p: int p): bool =
  if ~has_sleep(a, n, e, p) then false
  else if kept_find(a, n, e, p) then
    ~window_clears(a, n, back_lines(a, n, p, 15), forward_lines(a, n, p, 16), !g_kept_from, !g_kept_to)
  else true

(* The line defines the span helper: `const lasting =` before its setTimeout (an instrument's own duration or cadence, which is what a
   measurement is, not a wait for a step; the rule of quire's own lint, quire#976). The first definition of ROOT's e2e/ is none of the
   findings; a second one is, as is any other sleep (bats-lang/pwa#402, keyword: span helper). *)
fn is_span_helper {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{p:nat | p <= e}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, p: int p): bool = let
  val d = find_text(a, n, e, p, "const lasting =")
  val t = find_text(a, n, e, p, "setTimeout")
in
  if d < 0 then false
  else if t < d then false
  else let
    val first = !g_spans = 0
    val () = !g_spans := !g_spans + 1
  in first end
end

(* ============================================================
   Printing
   ============================================================ *)

(* a[from, e) cut after 80 UTF-8 characters *)
fun print_cut {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e} .<e - i>.
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i, seen: int): void =
  if i >= e then ()
  else let
    val c = byte_in(a, n, i)
    val continuation = c >= 128 && c < 192
  in
    if ~continuation && seen >= 80 then ()
    else let
      val () = print_char(int2char0(c))
    in print_cut(a, n, e, i + 1, (if continuation then seen else seen + 1)) end
  end

(* The larger of two positions that are within e *)
fn larger {e:nat}{s:nat | s <= e}{t:nat | t <= e} (s: int s, t: int t): [q:nat | s <= q; q <= e] int q =
  if t < s then s else t

(* `<file>:<line>: <what> (<the line trimmed>)`; the what is said by the caller *)
fn say_finding {lr:agz}{rn:nat | rn <= 8191}{l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{p:nat | p <= e}
  (rel: !$A.arr(byte, lr, 8192), rn: int rn, a: !$A.arr(byte, l, m), n: int n, e: int e, p: int p, number: int): void = let
  val () = print_span(rel, 8192, 0, rn)
  val () = print! (":", number, ": ")
in () end

fn say_snippet {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{p:nat | p <= e}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, p: int p): void = let
  val s = skip_ws(a, n, e, p)
  val t = trim_end(a, n, e)
  val () = print! (" (")
  val () = print_cut(a, n, larger{e}(s, t), s, 0)
  val () = println! (")")
  val () = !g_refused := !g_refused + 1
in () end

(* ============================================================
   One file
   ============================================================ *)

fn say_line {lr:agz}{rn:nat | rn <= 8191}{l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{p:nat | p <= e}
  (rel: !$A.arr(byte, lr, 8192), rn: int rn, a: !$A.arr(byte, l, m), n: int n, e: int e, p: int p, number: int): void =
  if has_wait_for_timeout(a, n, e, p) then let
    val () = say_finding(rel, rn, a, n, e, p, number)
    val () = print! ("waitForTimeout( holds the test for a time; wait for an event")
  in say_snippet(a, n, e, p) end
  else if is_sleep(a, n, e, p) then (if is_span_helper(a, n, e, p) then () else let
    val () = say_finding(rel, rn, a, n, e, p, number)
    val () = print! ("a setTimeout sleep holds the test for a time; wait for an event")
  in say_snippet(a, n, e, p) end)
  else if ~(find_text(a, n, e, p, "setCPUThrottlingRate") < 0) then let
    val () = say_finding(rel, rn, a, n, e, p, number)
    val () = print! ("Emulation.setCPUThrottlingRate widens a race; hold the async step open with the page's own gate")
  in say_snippet(a, n, e, p) end
  else if !g_budget < 0 then ()
  else let
    val v = limit_scan(a, n, e, p, !g_budget)
  in
    if v < 0 then ()
    else let
      val () = say_finding(rel, rn, a, n, e, p, number)
      val () = print! ("a wait limit of ", v, " ms is past the test's budget of ", !g_budget, " ms")
    in say_snippet(a, n, e, p) end
  end

fun waits_pass {lr:agz}{rn:nat | rn <= 8191}{l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (rel: !$A.arr(byte, lr, 8192), rn: int rn, a: !$A.arr(byte, l, m), n: int n, p: int p, number: int): void = let
  val e = line_end(a, n, p)
  val () = (if is_comment_line(a, n, e, p) then ()
    else let
      val b = budget_of_line(a, n, e, p)
      (* test.setTimeout(0) is no timeout, and a budget written as an expression is one this lint cannot read: no limit
         is judged below either *)
      val () = (if b > 0 then !g_budget := b else if b = 0 || b = ~2 then !g_budget := ~1 else ())
    in say_line(rel, rn, a, n, e, p, number) end)
in
  if e >= n then () else waits_pass(rel, rn, a, n, e + 1, number + 1)
end

fn analyze_text {lr:agz}{rn:nat | rn <= 8191}{l:agz}{m:pos}{n:nat | n <= m}
  (rel: !$A.arr(byte, lr, 8192), rn: int rn, a: !$A.arr(byte, l, m), n: int n): void = let
  val () = !g_budget := !g_config_budget
in waits_pass(rel, rn, a, n, 0, 1) end

(* ============================================================
   The paths and the walk: files of a directory by name, then its directories by name (os.walk's order)
   ============================================================ *)

fn say_refusal {lr:agz}{rn:nat | rn <= 8191} (rel: !$A.arr(byte, lr, 8192), rn: int rn, why: string): void =
  let
    val () = print_span(rel, 8192, 0, rn)
    val () = println! (": ", why)
  in !g_refused := !g_refused + 1 end

(* The path of the directory the run starts in, then `/`, then rel *)
fn full_of {lroot:agz}{rootn:nat | rootn <= 4096}{lr:agz}{rn:nat | rn <= 8191}
  (root: !$A.arr(byte, lroot, 4096), rootn: int rootn, rel: !$A.arr(byte, lr, 8192), rn: int rn)
  : [l:agz][q:nat | q <= 8192] @($A.arr(byte, l, 8192), int q) = let
  val path = new_path()
  val p1 = path_add_bytes(path, 0, root, rootn)
  val p2 = path_add_text(path, p1, "/")
  val p3 = path_add_range(path, p2, rel, rn, 0, rn)
in @(path, p3) end

(* rel, a slash and the name *)
fn child_rel {lr:agz}{rn:nat | rn <= 8191}{lb:agz}{k:nat | k < 1024}
  (rel: !$A.arr(byte, lr, 8192), rn: int rn, name: !$A.arr(byte, lb, 1024), k: int k)
  : [l:agz][q:nat | q <= 8192] @($A.arr(byte, l, 8192), int q) = let
  val path = new_path()
  val p1 = path_add_range(path, 0, rel, rn, 0, rn)
  val p2 = path_add_text(path, p1, "/")
  val p3 = path_add_bytes(path, p2, name, k)
in @(path, p3) end

fn analyze_path {lroot:agz}{rootn:nat | rootn <= 4096}{lr:agz}{rn:nat | rn <= 8191}
  (root: !$A.arr(byte, lroot, 4096), rootn: int rootn, rel: !$A.arr(byte, lr, 8192), rn: int rn): void = let
  val @(path, p) = full_of(root, rootn, rel, rn)
in
  if p >= 8192 then let
    val () = $A.free<byte>(path)
  in say_refusal(rel, rn, "the path does not fit in 8191 bytes") end
  else
    case+ read_large(path) of
    | ~small_absent() => ()
    | ~small_too_large() => say_refusal(rel, rn, "the file is larger than 1048575 bytes: it is not read")
    | ~small_unreadable(e) =>
      let
        val () = print_span(rel, 8192, 0, rn)
        val () = println! (": the file cannot be read: ", $F.io_error_text(e))
      in !g_refused := !g_refused + 1 end
    | ~small_ok(a, n) => let
        val () = analyze_text(rel, rn, a, n)
      in $A.free<byte>(a) end
end

fn is_directory {lroot:agz}{rootn:nat | rootn <= 4096}{lr:agz}{rn:nat | rn <= 8191}
  (root: !$A.arr(byte, lroot, 4096), rootn: int rootn, rel: !$A.arr(byte, lr, 8192), rn: int rn): bool = let
  val @(path, p) = full_of(root, rootn, rel, rn)
in
  if p >= 8192 then let
    val () = $A.free<byte>(path)
  in false end
  else
    case+ read_directory(path) of
    | ~$R.err(_) => false
    | ~$R.ok(es) => let
        val () = $F.entries_free(es)
      in true end
end

fn ends_with {l:agz}{k:nat | k < 1024}{sl:nat} (name: !$A.arr(byte, l, 1024), k: int k, s: string sl): bool = let
  val slen = g1u2i(string1_length(s))
in
  if k >= slen then has_text_at(name, 1024, k - slen, s, slen, 0) else false
end

fn is_source_name {l:agz}{k:nat | k < 1024} (name: !$A.arr(byte, l, 1024), k: int k): bool =
  ends_with(name, k, ".js") || ends_with(name, k, ".mjs") || ends_with(name, k, ".cjs") || ends_with(name, k, ".ts") || ends_with(name, k, ".mts")

fn is_node_modules {l:agz}{k:nat | k < 1024} (name: !$A.arr(byte, l, 1024), k: int k): bool =
  if k = 12 then has_text_at(name, 1024, 0, "node_modules", 12, 0) else false

(* The sources among the entries of the directory rel *)
fun files_loop {lroot:agz}{rootn:nat | rootn <= 4096}{lr:agz}{rn:nat | rn <= 8191}{n:nat}{i:nat | i <= n} .<n - i>.
  (root: !$A.arr(byte, lroot, 4096), rootn: int rootn, rel: !$A.arr(byte, lr, 8192), rn: int rn,
   es: !$F.entries(n), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val @(name, k) = entry_name(es, i)
    val () = (if is_dot_name(name, k) then ()
      else if ~is_source_name(name, k) then ()
      else let
        val @(rel2, q) = child_rel(rel, rn, name, k)
        val () = (if q >= 8192 then say_refusal(rel, rn, "a name below it does not fit in a path of 8191 bytes")
          else analyze_path(root, rootn, rel2, q))
      in $A.free<byte>(rel2) end)
    val () = $A.free<byte>(name)
  in files_loop(root, rootn, rel, rn, es, n, i + 1) end

(* The directory rel: its sources, then each directory below it but node_modules *)
fun walk_dir {lroot:agz}{rootn:nat | rootn <= 4096}{lr:agz}{rn:nat | rn <= 8191}{d:nat} .<d, 1, 0>.
  (root: !$A.arr(byte, lroot, 4096), rootn: int rootn, rel: !$A.arr(byte, lr, 8192), rn: int rn, depth: int d): void = let
  val @(path, p) = full_of(root, rootn, rel, rn)
in
  if p >= 8192 then let
    val () = $A.free<byte>(path)
  in say_refusal(rel, rn, "the path does not fit in 8191 bytes") end
  else
    case+ read_directory(path) of
    | ~$R.err(e) => (case+ e of
        | $F.NotFound() => ()
        | $F.NotADirectory() => ()
        | _ =>
          let
            val () = print_span(rel, 8192, 0, rn)
            val () = println! (": cannot list the directory: ", $F.io_error_text(e))
          in !g_refused := !g_refused + 1 end)
    | ~$R.ok(es) => let
        val n = $F.entries_count(es)
        val () = files_loop(root, rootn, rel, rn, es, n, 0)
        val () = dirs_loop(root, rootn, rel, rn, depth, es, n, 0)
      in $F.entries_free(es) end
end

and dirs_loop {lroot:agz}{rootn:nat | rootn <= 4096}{lr:agz}{rn:nat | rn <= 8191}{d:nat}{n:nat}{i:nat | i <= n} .<d, 0, n - i>.
  (root: !$A.arr(byte, lroot, 4096), rootn: int rootn, rel: !$A.arr(byte, lr, 8192), rn: int rn,
   depth: int d, es: !$F.entries(n), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val @(name, k) = entry_name(es, i)
    val () = (if is_dot_name(name, k) then ()
      else if is_node_modules(name, k) then ()
      else let
        val @(rel2, q) = child_rel(rel, rn, name, k)
        val () = (if q >= 8192 then say_refusal(rel, rn, "a name below it does not fit in a path of 8191 bytes")
          else if depth <= 0 then
            (if is_directory(root, rootn, rel2, q) then say_refusal(rel2, q, "nested deeper than 16 directories: it is not read") else ())
          else walk_dir(root, rootn, rel2, q, depth - 1))
      in $A.free<byte>(rel2) end)
    val () = $A.free<byte>(name)
  in dirs_loop(root, rootn, rel, rn, depth, es, n, i + 1) end


(* ============================================================
   The config's budget: the timeout of the Playwright config's own object (bats-lang/pwa#361)
   ============================================================ *)

(* Past the end of a string whose opening quote q is before i: one past its closing quote (a backslash escapes the byte
   after it), or n *)
fun string_end {l:agz}{m:pos}{n:nat | n <= m}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, m), n: int n, i: int i, q: int): [r:nat | i <= r; r <= n] int r =
  if i >= n then n
  else if byte_in(a, n, i) = 92 then (if i + 2 <= n then string_end(a, n, i + 2, q) else n)
  else if byte_in(a, n, i) = q then i + 1
  else string_end(a, n, i + 1, q)

(* Past the end of a block comment whose opening is before i: one past its star and slash, or n *)
fun comment_end {l:agz}{m:pos}{n:nat | n <= m}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, m), n: int n, i: int i): [r:nat | i <= r; r <= n] int r =
  if i >= n then n
  else if byte_in(a, n, i) = 42 && byte_in(a, n, i + 1) = 47 then (if i + 2 <= n then i + 2 else n)
  else comment_end(a, n, i + 1)

(* The value of a `timeout:` key whose colon is at j: the number written out after it, ended by a comma, a closing brace
   or the end of the text; -2 when the value is anything else *)
fn timeout_value {l:agz}{m:pos}{n:nat | n <= m}{j:nat | j < n}
  (a: !$A.arr(byte, l, m), n: int n, j: int j): int = let
  val k = skip_ws(a, n, n, j + 1)
  val r = run_end_loop(a, n, n, k, false)
  val after = skip_ws(a, n, n, r)
  val closed = (after >= n || byte_in(a, n, after) = 44 || byte_in(a, n, after) = 125): bool
in
  if r > k && closed && all_digits(a, n, k, r) then read_digits(a, n, n, k, 0, 0)
  else ~2
end

(* The N of the `timeout: N` at brace depth 1 of the config a[i, n), the config object's own key (a string, a line
   comment and a block comment are skipped): -1 when there is none, -2 when its value is not a number written out *)
fun config_timeout {l:agz}{m:pos}{n:nat | n <= m}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, m), n: int n, i: int i, depth: int): int =
  if i >= n then ~1
  else let
    val c = byte_in(a, n, i)
  in
    if c = 39 || c = 34 || c = 96 then config_timeout(a, n, string_end(a, n, i + 1, c), depth)
    else if c = 47 && byte_in(a, n, i + 1) = 47 then config_timeout(a, n, line_end(a, n, i + 1), depth)
    else if c = 47 && byte_in(a, n, i + 1) = 42 then
      (if i + 2 <= n then config_timeout(a, n, comment_end(a, n, i + 2), depth) else ~1)
    else if c = 123 then config_timeout(a, n, i + 1, depth + 1)
    else if c = 125 then config_timeout(a, n, i + 1, depth - 1)
    else if depth = 1 && c = 116 && ~is_name(byte_in(a, n, i - 1)) && text_in(a, n, n, i, "timeout") then let
      val j = skip_ws(a, n, n, i + 7)
    in
      if j < n then
        (if byte_in(a, n, j) = 58 then timeout_value(a, n, j) else config_timeout(a, n, i + 1, depth))
      else ~1
    end
    else config_timeout(a, n, i + 1, depth)
  end

(* The budget the config named names (ROOT/name): its timeout, 30000 when it has none, -1 (none judged) for a timeout
   of 0 and for a refusal, which is said; -3 when there is no such file *)
fn config_named {lroot:agz}{rootn:nat | rootn <= 4096}{sl:nat}
  (root: !$A.arr(byte, lroot, 4096), rootn: int rootn, name: string sl): int = let
  val rel = new_path()
  val rn = path_add_text(rel, 0, name)
in
  if rn >= 8192 then let
    val () = $A.free<byte>(rel)
  in ~3 end
  else let
    val @(path, p) = full_of(root, rootn, rel, rn)
  in
    if p >= 8192 then let
      val () = $A.free<byte>(path)
      val () = say_refusal(rel, rn, "the path does not fit in 8191 bytes")
      val () = $A.free<byte>(rel)
    in ~1 end
    else
      case+ read_large(path) of
      | ~small_absent() => let
          val () = $A.free<byte>(rel)
        in ~3 end
      | ~small_too_large() => let
          val () = say_refusal(rel, rn, "the file is larger than 1048575 bytes: it is not read, so the tests' budget cannot be read")
          val () = $A.free<byte>(rel)
        in ~1 end
      | ~small_unreadable(e) => let
          val () = print_span(rel, 8192, 0, rn)
          val () = println! (": the file cannot be read, so the tests' budget cannot be read: ", $F.io_error_text(e))
          val () = !g_refused := !g_refused + 1
          val () = $A.free<byte>(rel)
        in ~1 end
      | ~small_ok(a, n) => let
          val v = config_timeout(a, n, 0, 0)
          val () = $A.free<byte>(a)
        in
          if v = ~2 then let
            val () = say_refusal(rel, rn, "its timeout is not a number written out, so the tests' budget cannot be read; write it as one")
            val () = $A.free<byte>(rel)
          in ~1 end
          else let
            val () = $A.free<byte>(rel)
          in
            if v = ~1 then 30000 else if v = 0 then ~1 else v
          end
        end
  end
end

(* The config file names Playwright looks for, in its order *)
fn config_name {i:nat | i < 6} (i: int i): [sl:nat] string sl =
  if i = 0 then "playwright.config.ts"
  else if i = 1 then "playwright.config.js"
  else if i = 2 then "playwright.config.mts"
  else if i = 3 then "playwright.config.mjs"
  else if i = 4 then "playwright.config.cts"
  else "playwright.config.cjs"

(* The budget of a test with no test.setTimeout above its limit: the first config's (config_named), or 30000 with none *)
fun config_budget {lroot:agz}{rootn:nat | rootn <= 4096}{i:nat | i <= 6} .<6 - i>.
  (root: !$A.arr(byte, lroot, 4096), rootn: int rootn, i: int i): int =
  if i >= 6 then 30000
  else let
    val v = config_named(root, rootn, config_name(i))
  in
    if v = ~3 then config_budget(root, rootn, i + 1) else v
  end

(* ============================================================
   The run
   ============================================================ *)

(* The findings and refusals of ROOT/e2e: their count *)
fn run_root {lroot:agz}{rootn:nat | rootn <= 4096} (root: !$A.arr(byte, lroot, 4096), rootn: int rootn): int = let
  val rel = new_path()
  val rn = path_add_text(rel, 0, "e2e")
in
  if rn >= 8192 then let
    val () = $A.free<byte>(rel)
  in 1 end
  else let
    val () = !g_config_budget := config_budget(root, rootn, 0)
    val () = walk_dir(root, rootn, rel, rn, 16)
    val () = $A.free<byte>(rel)
  in !g_refused end
end

(* The process's arguments, NUL-separated, into buf: their length *)
fn args_of {l:agz} (buf: !$A.arr(byte, l, 4096)): [k:nat | k <= 4096] int k =
  case+ $E.args_read(buf, 4096) of
  | ~$R.some(k) => k
  | ~$R.none() => 0

(* Whether the first argument is "e2e-waits" *)
#pub fn e2e_waits_wanted (): bool

(* gen-pwa e2e-waits [ROOT]: the findings of ROOT/e2e said on standard output; 0 when there are none, 1 when there are *)
#pub fn e2e_waits_run (): int

(* The findings of ./e2e, said on standard output, for gen-pwa test to refuse a suite that waits by time; their count *)
#pub fn e2e_waits_here (): int

implement e2e_waits_wanted () = let
  val buf = $A.alloc<byte>(4096)
  val k = args_of(buf)
  val s = arg_start(buf, k, 0, 1)
  val e = arg_end(buf, k, s)
  val same = has_text_at(buf, k, s, "e2e-waits", 9, 0)
  val wanted = (e - s = 9 && same): bool
  val () = $A.free<byte>(buf)
in wanted end

implement e2e_waits_run () = let
  val buf = $A.alloc<byte>(4096)
  val k = args_of(buf)
  val s = arg_start(buf, k, 0, 2)
  val e = arg_end(buf, k, s)
  val @(dir, dn) = arg_copy(buf, k, s, e)
  val () = $A.free<byte>(buf)
  (* no root given: the current directory *)
  val () = (if dn = 0 then $A.set<byte>(dir, 0, $A.int2byte($AR.low_byte(46))) else ())
  val width = (if dn = 0 then 1 else dn): [q:nat | q <= 4096] int q
  val found = run_root(dir, width)
  val () = $A.free<byte>(dir)
in if found > 0 then 1 else 0 end

implement e2e_waits_here () = let
  val dir = $A.alloc<byte>(4096)
  val () = $A.set<byte>(dir, 0, $A.int2byte($AR.low_byte(46)))
  val count = run_root(dir, 1)
  val () = $A.free<byte>(dir)
in count end
