(* e2e_waits_test -- the tests of gen-pwa e2e-waits (bats-lang/pwa#361; area keyword e2e waits), run by `bats test`
   in tests/e2e-waits after the example's build-pwa is built (check.yml, the step "gen-pwa e2e-waits").

   Each case is a directory cases/accept/NAME or cases/reject/NAME holding the e2e/ of an app. The built binary runs
   there (`env -C`) as `build-pwa e2e-waits`; its exit status and its standard output (the first 65536 bytes) are read.
   An accepted case says nothing and exits 0. A refused case exits 1 and says exactly the lines of its `expect` file:
   `e2e/<file>:<line>: <what> (<the line>)`, each finding with its file and line. The refused cases are the controls of
   the accepted ones: a lint that finds nothing cannot pass them. *)

#include "share/atspre_staload.hats"

#use array as A
#use builder as B
#use file as F
#use list as L
#use process as P
#use result as R

(* the built generator, from a case's directory (cases/KIND/NAME) *)
#define GENERATOR "../../../../../example/dist/debug/build-pwa"

(* ============================================================
   Text, paths and arguments
   ============================================================ *)

fn _arg_of (text: $B.builder_v): $P.arg_entry = let
  val @(array, size) = $B.into_arr(text)
in @(array, size) end

fn _arg {n:nat | n < 4000} (text: string n): $P.arg_entry = let
  var out : $B.builder(0) = $B.create()
  val () = $B.bput(out, text)
in _arg_of(out) end

fn _nil (): $L.listv($P.arg_entry) = $L.list_vt_nil()

fn _cons (first: $P.arg_entry, rest: $L.listv($P.arg_entry)): $L.listv($P.arg_entry) =
  $L.list_vt_cons(first, rest)

(* the path as an array of 524288 bytes, the text then zeros *)
fn _zero_path (path: $B.builder_v): [l:agz] $A.arr(byte, l, 524288) = let
  var held : $B.builder_v = path
  val @(array, _) = $B.to_arr(held)
in array end

(* src[j, k) to dst at at + j *)
fun _move {l,ls:agz}{k:nat | k <= 4096}{at:nat | at + k <= 65536}{j:nat | j <= k} .<k - j>.
  (source: !$A.arr(byte, ls, 4096), destination: !$A.arr(byte, l, 65536), j: int j, k: int k, at: int at): void =
  if j >= k then ()
  else let
    val () = $A.set<byte>(destination, at + j, $A.get<byte>(source, j))
  in _move(source, destination, j + 1, k, at) end

(* The bytes of fd to its end into acc from place at: the place after them. Reads at most
   f chunks of 4096 bytes; the bytes past the 65536th are read and dropped, so the child
   never blocks on a full pipe. *)
fun _drain {l,ls:agz}{at:nat | at <= 65536}{f:nat} .<f>.
  (fd: !$F.fd, acc: !$A.arr(byte, l, 65536), scratch: !$A.arr(byte, ls, 4096), at: int at, f: int f)
  : [c:nat | c <= 65536] int c =
  if f <= 0 then at
  else (case+ $F.file_read(fd, scratch, 4096) of
    | ~$R.err(_) => at
    | ~$R.ok(k) =>
        if k <= 0 then at
        else if at + k <= 65536 then let
          val () = _move(scratch, acc, 0, k, at)
        in _drain(fd, acc, scratch, at + k, f - 1) end
        else _drain(fd, acc, scratch, at, f - 1))

(* Whether view[at + j ..] starts with the literal from its place j *)
fun _match_at {l:agz}{cap:pos}{n:nat | n <= cap}{at:nat}{m:nat}{j:nat | j <= m} .<m - j>.
  (view: !$A.borrow(byte, l, cap), n: int n, at: int at, literal: string m, m: int m, j: int j): bool =
  if j >= m then true
  else if at + j >= n then false
  else if byte2int0($A.read<byte>(view, at + j)) <> char2int0(string_get_at(literal, j)) then false
  else _match_at(view, n, at, literal, m, j + 1)

fun _contains_from {l:agz}{cap:pos}{n:nat | n <= cap}{at:nat | at <= n}{m:nat} .<n - at>.
  (view: !$A.borrow(byte, l, cap), n: int n, at: int at, literal: string m, m: int m): bool =
  if at >= n then false
  else if _match_at(view, n, at, literal, m, 0) then true
  else _contains_from(view, n, at + 1, literal, m)

(* Whether view[0, n) holds the literal (the empty literal is always held) *)
fn _contains {l:agz}{cap:pos}{n:nat | n <= cap}{m:nat}
  (view: !$A.borrow(byte, l, cap), n: int n, literal: string m): bool = let
  val m = g1u2i(string1_length(literal))
in if m = 0 then true else _contains_from(view, n, 0, literal, m) end

(* The file at the path opened as asked; a file it makes has the mode *)
fn _open (path: $B.builder_v, access: $F.access, opening: $F.opening, mode: int): $R.result($F.fd, $F.io_error) = let
  val array = _zero_path(path)
  val @(frozen, view) = $A.freeze<byte>(array)
  val opened = $F.file_open(view, 524288, access, opening, mode)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in opened end


(* cases/KIND/NAME/REL as a builder (REL may be empty) *)
fn _path {k,c,r:nat | k < 10; c < 100; r < 100} (kind: string k, name: string c, rel: string r): $B.builder_v = let
  var out : $B.builder(0) = $B.create()
  val () = $B.bput(out, "cases/")
  val () = $B.bput(out, kind)
  val () = $B.bput(out, "/")
  val () = $B.bput(out, name)
  val () = $B.bput(out, rel)
in out end

(* ============================================================
   One case
   ============================================================ *)

fun _same_bytes {l,le:agz}{n:nat | n <= 65536; n <= 4096}{i:nat | i <= n} .<n - i>.
  (left: !$A.borrow(byte, l, 65536), right: !$A.borrow(byte, le, 4096), n: int n, i: int i): bool =
  if i >= n then true
  else if byte2int0($A.read<byte>(left, i)) <> byte2int0($A.read<byte>(right, i)) then false
  else _same_bytes(left, right, n, i + 1)

(* Whether view[0, n) is exactly the bytes of the file at the path (at most 4096 of them) *)
fn _same_as_file {l:agz}{n:nat | n <= 65536} (view: !$A.borrow(byte, l, 65536), n: int n, path: $B.builder_v): bool =
  case+ _open(path, $F.ReadOnly(), $F.OpenExisting(), 0) of
  | ~$R.err(_) => false
  | ~$R.ok(fd) => let
      val buffer = $A.alloc<byte>(4096)
      val count = (case+ $F.file_read(fd, buffer, 4096) of | ~$R.ok(k) => k | ~$R.err(_) => ~1): int
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      val @(frozen, expect_view) = $A.freeze<byte>(buffer)
      val c1 = g1ofg0(count)
      val same = (if c1 < 0 then false else if c1 >= 4096 then false else if c1 <> n then false else _same_bytes(view, expect_view, c1, 0)): bool
      val () = $A.drop<byte>(frozen, expect_view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in same end

(* The generator in the case's directory with e2e-waits: its exit status, and whether its standard output is exactly
   the file `expect` of the case (an accepted case has none, and says nothing) *)
fn _case {k,c,w:nat | k < 10; c < 100; w < 20} (kind: string k, name: string c, command: string w, expected: bool): @(int, bool) = let
  val @(nul | path) = $P.path_of_string_proved("env")
  val @(frozen, view) = $A.barr_freeze(path)
  val argv = _cons(_arg("env"), _cons(_arg("-C"), _cons(_arg_of(_path(kind, name, "")),
    _cons(_arg(GENERATOR), _cons(_arg(command), _nil())))))
  val spawned = $P.spawn_inherit_env_with_proved(nul | view, argv, _nil(), $P.inherit(), $P.pipe_new(), $P.inherit())
  val () = $A.cborrow_drop(frozen, view)
  val () = $A.barr_free($A.barr_thaw(frozen))
in
  case+ spawned of
  | ~$R.ok(spawned_process) => let
      val+ ~$P.spawn_pipes_mk(child, stdin_pipe, stdout_pipe, stderr_pipe) = spawned_process
      val () = $P.pipe_end_close(stdin_pipe)
      val () = $P.pipe_end_close(stderr_pipe)
      val+ ~$P.pipe_fd(stdout_fd) = stdout_pipe
      val acc = $A.alloc<byte>(65536)
      val scratch = $A.alloc<byte>(4096)
      val count = _drain(stdout_fd, acc, scratch, 0, 1024)
      val () = $A.free<byte>(scratch)
      val () = $R.discard<int><$F.io_error>($F.file_close(stdout_fd))
      val code = (case+ $P.child_wait_outcome(child) of | ~$P.child_exited(c) => c | ~$P.child_signaled(_) => ~1 | ~$P.child_wait_failed(_) => ~1 | ~$P.child_wait_unexpected(_) => ~1): int
      val @(acc_frozen, acc_view) = $A.freeze<byte>(acc)
      val same = (if expected then _same_as_file(acc_view, count, _path(kind, name, "/expect")) else count = 0): bool
      val () = $A.drop<byte>(acc_frozen, acc_view)
      val () = $A.free<byte>($A.thaw<byte>(acc_frozen))
    in @(code, same) end
  | ~$R.err(_) => @(~1, false)
end

fn _accepts {c:nat | c < 100} (name: string c): bool = let
  val @(status, said_nothing) = _case("accept", name, "e2e-waits", false)
in status = 0 && said_nothing end

fn _refuses {c:nat | c < 100} (name: string c): bool = let
  val @(status, same) = _case("reject", name, "e2e-waits", true)
in status = 1 && same end

(* gen-pwa test runs the lint first and stops before any browser: the findings on standard output, exit 1 *)
fn _test_refuses {c:nat | c < 100} (name: string c): bool = let
  val @(status, same) = _case("reject", name, "test", true)
in status = 1 && same end

(* ============================================================
   Tests (bats test)
   ============================================================ *)

$UNITTEST.run begin

(* a spec that holds a step open by a gate it releases, and waits for an event, is none of the waits *)
fn test_gate_held_open_is_accepted (): bool = _accepts("gate-held-open")

(* a limit within the test's own budget is a wait for an event with the budget as its limit *)
fn test_limit_within_the_budget_is_accepted (): bool = _accepts("limit-within-budget")

(* a comment that names the calls is not code *)
fn test_comment_naming_the_calls_is_accepted (): bool = _accepts("comment-mentions-the-calls")

fn test_wait_for_timeout_is_refused (): bool = _refuses("wait-for-timeout")

fn test_bare_setTimeout_sleep_is_refused (): bool = _refuses("bare-sleep")

fn test_cpu_throttling_is_refused (): bool = _refuses("cpu-throttle")

fn test_limit_past_the_budget_is_refused (): bool = _refuses("limit-past-budget")

(* a timer whose handle is cleared near it is a limit, not a sleep; a yield (delay 0) is no wait *)
fn test_cleared_handle_is_accepted (): bool = _accepts("handle-cleared-limit")

fn test_zero_delay_is_accepted (): bool = _accepts("zero-delay-yield")

(* with no test.setTimeout above a limit, the budget is the config's timeout, and Playwright's default of 30000 ms with no config *)
fn test_limit_past_the_default_budget_is_refused (): bool = _refuses("limit-past-the-default-budget")

fn test_limit_within_the_config_budget_is_accepted (): bool = _accepts("limit-within-the-config-budget")

(* the config object's own timeout, not one nested in it, in a comment or in a string *)
fn test_limit_past_the_config_budget_is_refused (): bool = _refuses("limit-past-the-config-budget")

(* test.setTimeout of an expression is a budget this lint cannot read: no limit below it is judged, not one guessed *)
fn test_budget_written_as_an_expression_is_accepted (): bool = _accepts("budget-written-as-an-expression")

(* a config timeout that is not a number written out is a budget this lint cannot read: refused, never guessed *)
fn test_config_timeout_not_a_number_is_refused (): bool = _refuses("config-timeout-not-a-number")

fn test_arrow_sleep_is_refused (): bool = _refuses("arrow-sleep")

fn test_handle_never_cleared_is_refused (): bool = _refuses("handle-never-cleared")

(* a spec in a directory below e2e/ is read too *)
fn test_nested_directory_is_read (): bool = _refuses("nested-directory")

(* each finding is a line of its own, with its file and line *)
fn test_two_findings_are_two_lines (): bool = _refuses("two-findings")

(* the one `const lasting =` definition of e2e/ is a span helper (an instrument's own duration), not a wait; a second definition and any other sleeper stay findings (bats-lang/pwa#402, keyword: span helper) *)
fn test_one_span_helper_is_accepted (): bool = _accepts("span-helper")

fn test_second_span_helper_is_refused (): bool = _refuses("span-helper-twice")

fn test_span_helper_beside_another_sleeper_is_refused (): bool = _refuses("span-helper-and-sleeper")

(* gen-pwa test says the same and stops before a browser starts *)
fn test_gen_pwa_test_refuses_a_suite_that_waits (): bool = _test_refuses("wait-for-timeout")

end
