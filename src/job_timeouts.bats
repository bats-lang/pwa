(* job_timeouts -- every job of a workflow here has a timeout-minutes (keyword: job-timeouts, bats-lang/pwa#406).

   A job with no timeout-minutes that hangs holds its pull request's required checks for GitHub's default of 360
   minutes (quire#1461: an upload step stood 45 minutes at BlobNotFound). The scan walks a directory for the .yml
   files and reports each job that has neither a timeout-minutes of its own nor a uses: (a job that calls a reusable
   workflow cannot have one; its caller's workflow has it) as path:line: text, the line being the job's own. A file that
   is a byte-identical copy of repository-prototype's template (the review gate and its relay) is not scanned: a
   timeout there is the template's, and a copy that differs fails the canonical-files check. The tests at the end run
   it by `bats test`, from the package root: over .github/workflows, which must report nothing, and over
   tests/static/job-timeouts, whose reject directory must be refused with its two jobs and whose accept directory
   with none. *)

#include "share/atspre_staload.hats"

#use array as A
#use result as R

(* Test code only: in the $UNITTEST block, so a dependent's build emits none of it *)
$UNITTEST.run(native) begin

#use file as F

fn ch (c: char): int = char2int0(c)

(* ============================================================
   The jobs of one workflow, line by line
   ============================================================ *)

(* whether the line src[k, le) begins with the text t of n bytes, from the byte j of the text *)
fun begins_with {l:agz}{m:nat}{le:nat | le <= m}{k:nat | k <= le}{n:nat}{j:nat | j <= n} .<n - j>.
  (src: !$A.arr(byte, l, m), le: int le, k: int k, t: $A.text(n), n: int n, j: int j): bool =
  if j >= n then true
  else if k + j >= le then false
  else if byte2int0($A.get<byte>(src, k + j)) = byte2int0($A.text_get(t, j)) then begins_with(src, le, k, t, n, j + 1)
  else false

(* the number of blanks the line src[ls, le) starts with *)
fun indent_of {l:agz}{m:nat}{le:nat | le <= m}{i:nat | i <= le} .<le - i>.
  (src: !$A.arr(byte, l, m), le: int le, i: int i): [r:nat | i <= r; r <= le] int r =
  if i >= le then i
  else if byte2int0($A.get<byte>(src, i)) = 32 then indent_of(src, le, i + 1)
  else i

fun print_kept {l:agz}{m:nat}{s,e:nat | s <= e; e <= m} .<e - s>.
  (kept: !$A.arr(byte, l, m), s: int s, e: int e): void =
  if s >= e then ()
  else let
    val () = print_char(int2char0(byte2int0($A.get<byte>(kept, s))))
  in print_kept(kept, s + 1, e) end

fun print_path {lp:agz}{np:nat}{i:nat | i <= np} .<np - i>.
  (path: !$A.borrow(byte, lp, np), np: int np, i: int i): void =
  if i >= np then ()
  else let
    val () = print_char(int2char0(byte2int0($A.read<byte>(path, i))))
  in print_path(path, np, i + 1) end

(* path:line: text of a job that has no timeout-minutes and no uses; 1 when the job is open and has neither *)
fn close_job {lp:agz}{np:nat}{l:agz}{m:nat}{hs,he:nat | hs <= he; he <= m}
  (path: !$A.borrow(byte, lp, np), np: int np, kept: !$A.arr(byte, l, m),
   open_job: bool, hs: int hs, he: int he, hline: int, has_limit: bool): int =
  if ~open_job then 0
  else if has_limit then 0
  else let
    val () = print_path(path, np, 0)
    val () = print! (":", hline, ": ")
    val () = print_kept(kept, hs, he)
    val () = println! ()
  in 1 end

(* The lines of kept[0, m), the line starting at ls and reached to i, numbered from line. in_jobs: the lines are
   those of the jobs: section. open_job: a job header was read, at hs to he on line hline, and has_limit says it has
   a timeout-minutes or a uses:. The jobs reported are added to hits. *)
fun scan_lines {lp:agz}{np:nat}{l:agz}{n:nat}{m:nat | m <= n}{ls,i:nat | ls <= i; i <= m}{hs,he:nat | hs <= he; he <= m} .<m - i>.
  (path: !$A.borrow(byte, lp, np), np: int np, kept: !$A.arr(byte, l, n), m: int m,
   ls: int ls, i: int i, line: int, in_jobs: bool, open_job: bool, hs: int hs, he: int he, hline: int,
   has_limit: bool, hits: int): int =
  if i >= m then hits + close_job(path, np, kept, open_job, hs, he, hline, has_limit)
  else if byte2int0($A.get<byte>(kept, i)) = 10 then let
    val at = indent_of(kept, i, ls)
    val blanks = at - ls
  in
    if at >= i then scan_lines(path, np, kept, m, i + 1, i + 1, line + 1, in_jobs, open_job, hs, he, hline, has_limit, hits)
    else if byte2int0($A.get<byte>(kept, at)) = ch('#') then
      scan_lines(path, np, kept, m, i + 1, i + 1, line + 1, in_jobs, open_job, hs, he, hline, has_limit, hits)
    else if blanks = 0 then let
      (* a top-level key: jobs: opens the section, any other closes it (and the job that was open) *)
      val here = close_job(path, np, kept, open_job, hs, he, hline, has_limit)
    in
      scan_lines(path, np, kept, m, i + 1, i + 1, line + 1,
        begins_with(kept, i, at, $A.text_lit("jobs:"), 5, 0), false, hs, he, hline, false, hits + here)
    end
    else if ~in_jobs then
      scan_lines(path, np, kept, m, i + 1, i + 1, line + 1, in_jobs, open_job, hs, he, hline, has_limit, hits)
    else if blanks = 2 then let
      (* a job header: the one before it is closed *)
      val here = close_job(path, np, kept, open_job, hs, he, hline, has_limit)
    in scan_lines(path, np, kept, m, i + 1, i + 1, line + 1, in_jobs, true, at, i, line, false, hits + here) end
    else if blanks = 4 andalso (begins_with(kept, i, at, $A.text_lit("timeout-minutes:"), 16, 0)
        orelse begins_with(kept, i, at, $A.text_lit("uses:"), 5, 0)) then
      scan_lines(path, np, kept, m, i + 1, i + 1, line + 1, in_jobs, open_job, hs, he, hline, true, hits)
    else scan_lines(path, np, kept, m, i + 1, i + 1, line + 1, in_jobs, open_job, hs, he, hline, has_limit, hits)
  end
  else scan_lines(path, np, kept, m, ls, i + 1, line, in_jobs, open_job, hs, he, hline, has_limit, hits)

(* ============================================================
   A file read whole
   ============================================================ *)

fun copy_bytes {ls:agz}{ns:pos}{ld:agz}{nd:pos}{j,m,at:nat | j <= m; m <= ns; at + m <= nd} .<m - j>.
  (src: !$A.arr(byte, ls, ns), dst: !$A.arr(byte, ld, nd), j: int j, m: int m, at: int at): void =
  if j >= m then ()
  else let
    val () = $A.set<byte>(dst, at + j, $A.get<byte>(src, j))
  in copy_bytes(src, dst, j + 1, m, at) end

fun load_chunks {ld:agz}{nd:pos}{lc:agz}{i:nat | i <= nd} .<nd - i>.
  (f: !$F.fd, dst: !$A.arr(byte, ld, nd), chunk: !$A.arr(byte, lc, 8192), nd: int nd, i: int i): bool =
  if i >= nd then true
  else (case+ $F.file_read(f, chunk, 8192) of
    | ~$R.err(_) => false
    | ~$R.ok(k) =>
      if k <= 0 then false
      else if i + k > nd then let
        val () = copy_bytes(chunk, dst, 0, nd - i, i)
      in load_chunks(f, dst, chunk, nd, nd) end
      else let
        val () = copy_bytes(chunk, dst, 0, k, i)
      in load_chunks(f, dst, chunk, nd, i + k) end)

datavtype blob =
  | blob_empty
  | blob_lost of string
  | {l:agz}{n:pos | n <= 1048576} blob_some of ($A.arr(byte, l, n), int n)

(* the whole file, at most a mebibyte, or why it is not had *)
fn load_file {lp:agz}{np:pos | np < 1048576} (path: !$A.borrow(byte, lp, np), np: int np): blob =
  case+ $F.file_size(path, np) of
  | ~$R.err(e) => blob_lost($F.io_error_text(e))
  | ~$R.ok(size) =>
    if size <= 0 then blob_empty()
    else if size > 1048576 then blob_lost("is longer than 1 MiB")
    else (case+ $F.file_open(path, np, $F.ReadOnly(), $F.OpenExisting(), 0) of
      | ~$R.err(e) => blob_lost($F.io_error_text(e))
      | ~$R.ok(f) => let
          val dst = $A.alloc<byte>(size)
          val chunk = $A.alloc<byte>(8192)
          val loaded = load_chunks(f, dst, chunk, size, 0)
          val () = $A.free<byte>(chunk)
          val () = $R.discard<int><$F.io_error>($F.file_close(f))
        in
          if loaded then blob_some(dst, size)
          else let val () = $A.free<byte>(dst) in blob_lost("ended before its size") end
        end)

(* path: why, for a file or directory the scan could not read; 1 *)
fn report_failure {lp:agz}{np:nat} (path: !$A.borrow(byte, lp, np), np: int np, why: string): int = let
  val () = print_path(path, np, 0)
  val () = println! (": ", why)
in 1 end

(* the jobs of the file at path that have no limit, reported; how many *)
fn scan_file {lp:agz}{np:pos | np < 1048576} (path: !$A.borrow(byte, lp, np), np: int np): int =
  case+ load_file(path, np) of
  | ~blob_empty() => 0
  | ~blob_lost(why) => report_failure(path, np, why)
  | ~blob_some(src, n) => let
      val hits = scan_lines(path, np, src, n, 0, 0, 1, false, false, 0, 0, 0, false, 0)
      val () = $A.free<byte>(src)
    in hits end

(* ============================================================
   The tree: the .yml files under a directory, by name
   ============================================================ *)

fun fill_text {l:agz}{n:pos}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, n), t: $A.text(n), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val () = $A.set<byte>(a, i, $A.text_get(t, i))
  in fill_text(a, t, n, i + 1) end

fn path_of_text {n:pos | n < 1048576} (t: $A.text(n), n: int n): [l:agz] $A.arr(byte, l, n) = let
  val a = $A.alloc<byte>(n)
  val () = fill_text(a, t, n, 0)
in a end

fun copy_borrowed {lp:agz}{np:nat}{ld:agz}{nd:nat | np <= nd}{j:nat | j <= np} .<np - j>.
  (src: !$A.borrow(byte, lp, np), dst: !$A.arr(byte, ld, nd), np: int np, j: int j): void =
  if j >= np then ()
  else let
    val () = $A.set<byte>(dst, j, $A.read<byte>(src, j))
  in copy_borrowed(src, dst, np, j + 1) end

fn is_dot_entry {ln:agz}{nl:nat | nl < 1024} (name: !$A.arr(byte, ln, 1024), nl: int nl): bool =
  if nl = 1 then byte2int0($A.get<byte>(name, 0)) = ch('.')
  else if nl = 2 then byte2int0($A.get<byte>(name, 0)) = ch('.') andalso byte2int0($A.get<byte>(name, 1)) = ch('.')
  else false

(* whether the name ends with the text t of n bytes *)
fun name_ends {ln:agz}{nl:nat | nl < 1024}{n:nat}{j:nat | j <= n} .<n - j>.
  (name: !$A.arr(byte, ln, 1024), nl: int nl, t: $A.text(n), n: int n, j: int j): bool =
  if j >= n then true
  else if nl < n then false
  else if byte2int0($A.get<byte>(name, nl - n + j)) = byte2int0($A.text_get(t, j)) then name_ends(name, nl, t, n, j + 1)
  else false

(* whether the name is the whole text t of n bytes *)
fn name_is {ln:agz}{nl:nat | nl < 1024}{n:nat} (name: !$A.arr(byte, ln, 1024), nl: int nl, t: $A.text(n), n: int n): bool =
  nl = n andalso name_ends(name, nl, t, n, 0)

(* the files that are scanned: .yml, but the review gate and its relay, which are the template's *)
fn is_scanned {ln:agz}{nl:nat | nl < 1024} (name: !$A.arr(byte, ln, 1024), nl: int nl): bool =
  name_ends(name, nl, $A.text_lit(".yml"), 4, 0)
  andalso ~name_is(name, nl, $A.text_lit("review-gate.yml"), 15)
  andalso ~name_is(name, nl, $A.text_lit("review-gate-relay.yml"), 21)

(* The .yml files under the directory at path, in the order of their paths, scanned: the jobs
   reported and the entries that could not be read. A directory deeper than d more levels is
   one of those: the path of each level is 1024 bytes at most, so d bounds the length. *)
fun walk {lp:agz}{np:pos}{d:nat | np + 1024 * d <= 1000000} .<d, 1, 0>.
  (path: !$A.borrow(byte, lp, np), np: int np, d: int d, scan_it: bool): int =
  case+ $F.dir_read(path, np) of
  | ~$R.err(e) =>
    (case+ e of
     | $F.NotADirectory() => if scan_it then scan_file(path, np) else 0
     | _ => report_failure(path, np, $F.io_error_text(e)))
  | ~$R.ok(es) =>
    if d <= 0 then let
      val () = $F.entries_free(es)
    in report_failure(path, np, "is nested too deep") end
    else let
      val name = $A.alloc<byte>(1024)
      val hits = entries_loop(path, np, d, es, $F.entries_count(es), 0, name, 0)
      val () = $A.free<byte>(name)
      val () = $F.entries_free(es)
    in hits end

and entries_loop {lp:agz}{np:pos}{d:pos | np + 1024 * d <= 1000000}{k:nat}{i:nat | i <= k}{ln:agz} .<d, 0, k - i>.
  (path: !$A.borrow(byte, lp, np), np: int np, d: int d, es: !$F.entries(k), k: int k, i: int i,
   name: !$A.arr(byte, ln, 1024), hits: int): int =
  if i >= k then hits
  else let
    val nl = $F.entries_name(es, i, name, 1024)
    val here = visit_entry(path, np, d, name, nl)
  in entries_loop(path, np, d, es, k, i + 1, name, hits + here) end

and visit_entry {lp:agz}{np:pos}{d:pos | np + 1024 * d <= 1000000}{ln:agz}{nl:nat | nl < 1024} .<d, 0, 0>.
  (path: !$A.borrow(byte, lp, np), np: int np, d: int d, name: !$A.arr(byte, ln, 1024), nl: int nl): int =
  if is_dot_entry(name, nl) then 0
  else let
    val child_len = np + 1 + nl
    val child = $A.alloc<byte>(child_len)
    val () = copy_borrowed(path, child, np, 0)
    val () = $A.set<byte>(child, np, $A.text_get($A.text_lit("/"), 0))
    val () = copy_bytes(name, child, 0, nl, np + 1)
    val @(frozen, view) = $A.freeze<byte>(child)
    val hits = walk(view, child_len, d - 1, is_scanned(name, nl))
    val () = $A.drop<byte>(frozen, view)
    val () = $A.free<byte>($A.thaw<byte>(frozen))
  in hits end

(* The path of a text: a directory is walked, a file is scanned as it is; a path that is
   missing is a failure *)
fn scan_path {n:pos | n < 1000} (t: $A.text(n), n: int n): int = let
  val p = path_of_text(t, n)
  val @(frozen, view) = $A.freeze<byte>(p)
  val hits = (if $F.file_exists(view, n) then walk(view, n, 64, true)
    else report_failure(view, n, "is missing")): int
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in hits end

(* ============================================================
   The tests
   ============================================================ *)

(* Every job of the workflows here has a limit *)
fn test_every_job_has_a_limit (): bool =
  scan_path($A.text_lit(".github/workflows"), 17) = 0

(* The fixture's jobs: one with no timeout-minutes among others that have one or call a workflow, and one in a file of
   its own; both are reported *)
fn test_fixture_without_limits_is_refused (): bool =
  scan_path($A.text_lit("tests/static/job-timeouts/reject"), 32) = 2

(* A timeout-minutes of a job and a uses: of another, and the keys of a job that are not at its level: nothing to report *)
fn test_fixture_with_limits_is_accepted (): bool =
  scan_path($A.text_lit("tests/static/job-timeouts/accept"), 32) = 0

(* A path that is not there is a failure, not an empty tree *)
fn test_missing_directory_is_a_failure (): bool =
  scan_path($A.text_lit("tests/static/job-timeouts/not-there"), 35) = 1

end
