(* hunt_tests -- the tests of hunt (bats-lang/pwa#235; area keyword hunt), run by `bats test` in
   tools/hunt after `bats build` (hunt-check.yml's `hunt-tool` job), as tools/android-sdk-pins's
   are: each case runs the built dist/debug/hunt with its standard output and error in the
   files stdout and stderr of a directory of its own under build/hunt-tests/, and compares its
   status and what it wrote with the exact text it must write.

   The fixtures are pwa's tests/hunt: results/<fixture>/hunt-result-I/hunt-result.txt, laid out
   as actions/download-artifact lays out artifacts named hunt-result-I, for three fixtures
   (every job passed; one hung; one of each kind, with a job whose artifact is not there and
   five texts that are no result), and expected/<fixture>.summary and expected/<fixture>.counts,
   the text `summary` and `counts` must print for each.

   The cases: the summary (its status and text) and the counts of each fixture; the line `run`
   writes, with nothing on its stdout, for a command that passes, exits 7, is not found, hangs,
   exits 124 on its own, kills the timeout that runs it, gets its arguments with spaces intact,
   and for a timeout that cannot be found (no PATH); a result file that cannot be written; the
   matrix `plan` prints; and each refused argument (status 2 and the usage line). The commands
   `run` is given are third-party tools used as they are (true, sleep, sh, env). *)

#include "share/atspre_staload.hats"

#use array as A
#use builder as B
#use file as F
#use list as L
#use process as P
#use result as R

(* text as a builder *)
fn _text_of {a:nat | a < 4000} (text: string a): $B.builder_v = let
  var out : $B.builder(0) = $B.create()
  val () = $B.bput(out, text)
in out end

(* the builder's text as one argument *)
fn _arg_of (text: $B.builder_v): $P.arg_entry = let
  val @(array, size) = $B.into_arr(text)
in @(array, size) end

fn _arg_text {a:nat | a < 4000} (text: string a): $P.arg_entry = _arg_of(_text_of(text))

fn _no_arguments (): $L.listv($P.arg_entry) = $L.list_vt_nil()

fn _one (first: $P.arg_entry): $L.listv($P.arg_entry) = $L.list_vt_cons(first, $L.list_vt_nil())

fn _two (first: $P.arg_entry, second: $P.arg_entry): $L.listv($P.arg_entry) =
  $L.list_vt_cons(first, _one(second))

fn _three (first: $P.arg_entry, second: $P.arg_entry, third: $P.arg_entry): $L.listv($P.arg_entry) =
  $L.list_vt_cons(first, _two(second, third))

fn _four (first: $P.arg_entry, second: $P.arg_entry, third: $P.arg_entry, fourth: $P.arg_entry): $L.listv($P.arg_entry) =
  $L.list_vt_cons(first, _three(second, third, fourth))

(* build/hunt-tests/<name>, the directory of a case *)
fn _case_directory {n:nat | n < 100} (name: string n): $B.builder_v = let
  var out : $B.builder(0) = $B.create()
  val () = $B.bput(out, "build/hunt-tests/")
  val () = $B.bput(out, name)
in out end

(* build/hunt-tests/<name>/<file> *)
fn _case_path {n,m:nat | n < 100; m < 200} (name: string n, file: string m): $B.builder_v = let
  var out : $B.builder(0) = $B.create()
  val () = $B.bput(out, "build/hunt-tests/")
  val () = $B.bput(out, name)
  val () = $B.bput(out, "/")
  val () = $B.bput(out, file)
in out end

(* the directory of a fixture's results, ../../tests/hunt/results/<fixture> *)
fn _results {f:nat | f < 100} (fixture: string f): $B.builder_v = let
  var out : $B.builder(0) = $B.create()
  val () = $B.bput(out, "../../tests/hunt/results/")
  val () = $B.bput(out, fixture)
in out end

(* the text a command must print for a fixture, ../../tests/hunt/expected/<fixture>.<command> *)
fn _expected {f,c:nat | f < 100; c < 100} (fixture: string f, command: string c): $B.builder_v = let
  var out : $B.builder(0) = $B.create()
  val () = $B.bput(out, "../../tests/hunt/expected/")
  val () = $B.bput(out, fixture)
  val () = $B.bput(out, ".")
  val () = $B.bput(out, command)
in out end

(* The path (a builder, its text then a zero byte) opened with access and opening: the
   file, else none. The builder is consumed. *)
fn _open (path: $B.builder_v, access: $F.access, opening: $F.opening): $R.result($F.fd, $F.io_error) = let
  var with_zero : $B.builder_v = path
  val () = (if $B.length(with_zero) < 524288 then $B.put_byte(with_zero, 0) else ())
  val @(array, _) = $B.to_arr(with_zero)
  val @(frozen, view) = $A.freeze<byte>(array)
  val opened = $F.file_open(view, 524288, access, opening, 420)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in opened end

(* The size of the file, 0 when it is not there *)
fn _size_of (path: $B.builder_v): int =
  case+ _open(path, $F.ReadOnly(), $F.OpenExisting()) of
  | ~$R.err(_) => 0
  | ~$R.ok(fd) => let
      val size = (case+ $F.fd_size(fd) of | ~$R.ok(s) => s | ~$R.err(_) => 0): int
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in size end

(* The file's bytes into buffer (131072 bytes): how many, ~1 when it cannot be read whole *)
fn _read_into {l:agz} (path: $B.builder_v, buffer: !$A.arr(byte, l, 131072)): [k:int | ~1 <= k; k <= 131072] int k =
  case+ _open(path, $F.ReadOnly(), $F.OpenExisting()) of
  | ~$R.err(_) => ~1
  | ~$R.ok(fd) => let
      val size = (case+ $F.fd_size(fd) of | ~$R.ok(s) => s | ~$R.err(_) => ~1): int
      val count = (if size < 0 then ~1
        else if size >= 131072 then ~1
        else (case+ $F.file_read(fd, buffer, 131072) of
          | ~$R.ok(k) => (if k = size then k else ~1)
          | ~$R.err(_) => ~1)): [k:int | ~1 <= k; k <= 131072] int k
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in count end

(* whether the first size bytes of view are those of the literal of that size *)
fun _literal_loop {l:agz}{size:nat | size <= 131072}{j:nat | j <= size} .<size - j>.
  (view: !$A.borrow(byte, l, 131072), size: int size, literal: string size, j: int j): bool =
  if j >= size then true
  else if byte2int0($A.read<byte>(view, j)) <> char2int0(string_get_at(literal, j)) then false
  else _literal_loop(view, size, literal, j + 1)

(* whether the file holds exactly the literal *)
fn _file_is {literal_size:nat} (path: $B.builder_v, literal: string literal_size): bool = let
  val buffer = $A.alloc<byte>(131072)
  val size = _read_into(path, buffer)
  val @(frozen, view) = $A.freeze<byte>(buffer)
  val literal_length = g1u2i(string1_length(literal))
  val same = (if size < 0 then false
    else if size <> literal_length then false
    else _literal_loop(view, size, literal, 0)): bool
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in same end

(* whether the first size bytes of the two views are the same *)
fun _bytes_loop {al,bl:agz}{size:nat | size <= 131072}{j:nat | j <= size} .<size - j>.
  (got: !$A.borrow(byte, al, 131072), wanted: !$A.borrow(byte, bl, 131072), size: int size, j: int j): bool =
  if j >= size then true
  else if byte2int0($A.read<byte>(got, j)) <> byte2int0($A.read<byte>(wanted, j)) then false
  else _bytes_loop(got, wanted, size, j + 1)

(* whether the two files hold the same bytes *)
fn _same_files (got_path: $B.builder_v, wanted_path: $B.builder_v): bool = let
  val got_buffer = $A.alloc<byte>(131072)
  val wanted_buffer = $A.alloc<byte>(131072)
  val got_size = _read_into(got_path, got_buffer)
  val wanted_size = _read_into(wanted_path, wanted_buffer)
  val @(got_frozen, got_view) = $A.freeze<byte>(got_buffer)
  val @(wanted_frozen, wanted_view) = $A.freeze<byte>(wanted_buffer)
  val same = (if got_size < 0 then false
    else if wanted_size < 0 then false
    else if got_size <> wanted_size then false
    else _bytes_loop(got_view, wanted_view, got_size, 0)): bool
  val () = $A.drop<byte>(got_frozen, got_view)
  val () = $A.free<byte>($A.thaw<byte>(got_frozen))
  val () = $A.drop<byte>(wanted_frozen, wanted_view)
  val () = $A.free<byte>($A.thaw<byte>(wanted_frozen))
in same end

fun _free_arguments {n:nat} .<n>. (xs: $L.list_vt($P.arg_entry, n)): void =
  case+ xs of
  | ~$L.list_vt_nil() => ()
  | ~$L.list_vt_cons(@(array, _), rest) => let
      val () = $A.free<byte>(array)
    in _free_arguments(rest) end

(* program (found on PATH, or a path) with the arguments after its own name and the NAME=VALUE
   entries of extra added to the environment, its standard output written to the file at
   out_path and its standard error to the file at err_path (both made or emptied, the builders
   consumed): its exit status, ~1 when it could not be run or a file could not be made *)
fn _run_into {p:nat | p < 4000}
  (program: string p, args: $L.listv($P.arg_entry), extra: $L.listv($P.arg_entry),
   out_path: $B.builder_v, err_path: $B.builder_v): int = let
  val opened_out = _open(out_path, $F.WriteOnly(), $F.CreateOrTruncate())
  val opened_err = _open(err_path, $F.WriteOnly(), $F.CreateOrTruncate())
in
  case+ opened_out of
  | ~$R.err(_) => let
      val () = _free_arguments(args)
      val () = _free_arguments(extra)
    in (case+ opened_err of
      | ~$R.err(_) => ~1
      | ~$R.ok(err_fd) => let
          val () = $R.discard<int><$F.io_error>($F.file_close(err_fd))
        in ~1 end) end
  | ~$R.ok(out_fd) => (case+ opened_err of
      | ~$R.err(_) => let
          val () = _free_arguments(args)
          val () = _free_arguments(extra)
          val () = $R.discard<int><$F.io_error>($F.file_close(out_fd))
        in ~1 end
      | ~$R.ok(err_fd) => let
          val @(nul | path) = $P.path_of_string_proved(program)
          val @(frozen, view) = $A.barr_freeze(path)
          val argv = $L.list_vt_cons(_arg_text(program), args)
          val spawned = $P.spawn_inherit_env_with_proved(nul | view, argv, extra, $P.inherit(),
            $P.inherit_fd(out_fd), $P.inherit_fd(err_fd))
          val () = $A.cborrow_drop(frozen, view)
          val () = $A.barr_free($A.barr_thaw(frozen))
        in
          case+ spawned of
          | ~$R.ok(spawned_process) => let
              val+ ~$P.spawn_pipes_mk(child, stdin_pipe, stdout_pipe, stderr_pipe) = spawned_process
              val () = $P.pipe_end_close(stdin_pipe)
              val () = $P.pipe_end_close(stdout_pipe)
              val () = $P.pipe_end_close(stderr_pipe)
            in (case+ $P.child_wait_outcome(child) of | ~$P.child_exited(code) => code | ~$P.child_signaled(_) => ~1 | ~$P.child_wait_failed(_) => ~1 | ~$P.child_wait_unexpected(_) => ~1) end
          | ~$R.err(_) => ~1
        end)
end

(* An empty directory for the case: removed, then made, by rm and mkdir *)
fn _fresh {n:nat | n < 100} (name: string n): void = let
  val _ = _run_into("rm", _three(_arg_text("-rf"), _arg_text("--"), _arg_of(_case_directory(name))), _no_arguments(),
    _text_of("/dev/null"), _text_of("/dev/null"))
  val _ = _run_into("mkdir", _three(_arg_text("-p"), _arg_text("--"), _arg_of(_case_directory(name))), _no_arguments(),
    _text_of("/dev/null"), _text_of("/dev/null"))
in () end

(* the built hunt with the arguments, in a fresh directory of the case: its status, its
   stdout and stderr the files stdout and stderr of the case *)
fn _hunt {n:nat | n < 100} (name: string n, args: $L.listv($P.arg_entry)): int =
  _run_into("dist/debug/hunt", args, _no_arguments(), _case_path(name, "stdout"), _case_path(name, "stderr"))

(* summary or counts of a fixture of shards jobs: the status, and the text the fixture's
   expected file holds *)
fn _reads {n,c,f,s:nat | n < 100; c < 100; f < 100; s < 100}
  (name: string n, command: string c, fixture: string f, shards: string s, status: int): bool = let
  val () = _fresh(name)
  val got = _hunt(name, _three(_arg_text(command), _arg_of(_results(fixture)), _arg_text(shards)))
in got = status && _same_files(_case_path(name, "stdout"), _expected(fixture, command)) end

(* run with the result file of the case and then the arguments (LIMIT PROGRAM...): status 0,
   nothing on stdout, and the result file holds exactly the wanted line *)
fn _ran {n,w:nat | n < 100; w < 100} (name: string n, wanted: string w, args: $L.listv($P.arg_entry)): bool = let
  val () = _fresh(name)
  val got = _hunt(name, $L.list_vt_cons(_arg_text("run"), $L.list_vt_cons(_arg_of(_case_path(name, "result")), args)))
in got = 0 && _size_of(_case_path(name, "stdout")) = 0 && _file_is(_case_path(name, "result"), wanted) end

(* plan of shards jobs: status 0 and exactly the wanted matrix line *)
fn _planned {n,s:nat | n < 100; s < 100}{w:nat} (name: string n, shards: string s, wanted: string w): bool = let
  val () = _fresh(name)
  val got = _hunt(name, _two(_arg_text("plan"), _arg_text(shards)))
in got = 0 && _file_is(_case_path(name, "stdout"), wanted) end

#define USAGE "usage: hunt plan SHARDS | run RESULT LIMIT PROGRAM [ARGUMENT...] | summary DIRECTORY SHARDS | counts DIRECTORY SHARDS\n"

(* a refused call: status 2 and exactly the usage line on stdout *)
fn _refused {n:nat | n < 100} (name: string n, args: $L.listv($P.arg_entry)): bool = let
  val () = _fresh(name)
  val got = _hunt(name, args)
in got = 2 && _file_is(_case_path(name, "stdout"), USAGE) end

$UNITTEST.run begin

(* the three fixtures: every job passed (0), a hang (1), and one of each kind with a job whose
   artifact is not there and texts that are no result (1); counts always exits 0 *)
fn test_summary_all_passed (): bool = _reads("summary-all-passed", "summary", "all-passed", "3", 0)
fn test_counts_all_passed (): bool = _reads("counts-all-passed", "counts", "all-passed", "3", 0)
fn test_summary_one_hung (): bool = _reads("summary-one-hung", "summary", "one-hung", "4", 1)
fn test_counts_one_hung (): bool = _reads("counts-one-hung", "counts", "one-hung", "4", 0)
fn test_summary_mixed (): bool = _reads("summary-mixed", "summary", "mixed", "11", 1)
fn test_counts_mixed (): bool = _reads("counts-mixed", "counts", "mixed", "11", 0)

(* the line of each way a command ends; the limit of the hang is 1s, so it is seen at once *)
fn test_run_passed (): bool = _ran("run-passed", "passed\n", _two(_arg_text("5s"), _arg_text("true")))
fn test_run_failed (): bool =
  _ran("run-failed", "failed 7\n", _four(_arg_text("5s"), _arg_text("sh"), _arg_text("-c"), _arg_text("exit 7")))
fn test_run_not_found (): bool =
  _ran("run-not-found", "failed 127\n", _two(_arg_text("5s"), _arg_text("no-such-program-of-hunt")))
fn test_run_hung (): bool = _ran("run-hung", "hung\n", _three(_arg_text("1s"), _arg_text("sleep"), _arg_text("30")))

(* the limit is the program's own to hit: a command that exits 124 is read as hung (documented) *)
fn test_run_exit_124 (): bool =
  _ran("run-exit-124", "hung\n", _four(_arg_text("5s"), _arg_text("sh"), _arg_text("-c"), _arg_text("exit 124")))

(* the command kills the timeout that runs it (its parent), so the signal ends the timeout itself *)
fn test_run_signaled (): bool =
  _ran("run-signaled", "signaled 9\n",
    _four(_arg_text("5s"), _arg_text("sh"), _arg_text("-c"), _arg_text("kill -KILL $PPID; sleep 5")))

(* the arguments reach the command as they are, spaces and all *)
fn test_run_arguments (): bool =
  _ran("run-arguments", "passed\n", $L.list_vt_cons(_arg_text("5s"), $L.list_vt_cons(_arg_text("sh"),
    _four(_arg_text("-c"), _arg_text("test \"$1\" = \"a b  c\""), _arg_text("sh"), _arg_text("a b  c")))))

(* a timeout that cannot be found (no PATH) cannot be started: the line is unknown *)
fn test_run_unknown (): bool = let
  val () = _fresh("run-unknown")
  val got = _run_into("env", $L.list_vt_cons(_arg_text("PATH=/nonexistent"), $L.list_vt_cons(_arg_text("dist/debug/hunt"),
    _four(_arg_text("run"), _arg_of(_case_path("run-unknown", "result")), _arg_text("5s"), _arg_text("true")))),
    _no_arguments(), _case_path("run-unknown", "stdout"), _case_path("run-unknown", "stderr"))
in got = 0 && _size_of(_case_path("run-unknown", "stdout")) = 0
  && _file_is(_case_path("run-unknown", "result"), "unknown\n") end

(* a result file that cannot be written is the tool's failure *)
fn test_run_unwritable (): bool = let
  val () = _fresh("run-unwritable")
  val got = _hunt("run-unwritable", _four(_arg_text("run"), _arg_of(_case_path("run-unwritable", "no-such-directory/result")),
    _arg_text("5s"), _arg_text("true")))
in got = 1 && _file_is(_case_path("run-unwritable", "stdout"), "::error::hunt: cannot write the result file\n") end

(* the matrix *)
fn test_plan_1 (): bool = _planned("plan-1", "1", "matrix=[1]\n")
fn test_plan_3 (): bool = _planned("plan-3", "3", "matrix=[1,2,3]\n")
fn test_plan_64 (): bool = _planned("plan-64", "64",
  "matrix=[1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,41,42,43,44,45,46,47,48,49,50,51,52,53,54,55,56,57,58,59,60,61,62,63,64]\n")

(* each refusal: exit 2 and the usage line *)
fn test_refused_no_arguments (): bool = _refused("no-arguments", _no_arguments())
fn test_refused_another_command (): bool = _refused("another-command", _two(_arg_text("print"), _arg_text("3")))
fn test_refused_plan_0 (): bool = _refused("plan-0", _two(_arg_text("plan"), _arg_text("0")))
fn test_refused_plan_65 (): bool = _refused("plan-65", _two(_arg_text("plan"), _arg_text("65")))
fn test_refused_plan_not_a_number (): bool = _refused("plan-not-a-number", _two(_arg_text("plan"), _arg_text("3x")))
fn test_refused_plan_empty (): bool = _refused("plan-empty", _two(_arg_text("plan"), _arg_text("")))
fn test_refused_plan_two_numbers (): bool =
  _refused("plan-two-numbers", _three(_arg_text("plan"), _arg_text("3"), _arg_text("4")))
fn test_refused_run_limit_zero (): bool = _refused("run-limit-zero",
  _four(_arg_text("run"), _arg_of(_case_path("run-limit-zero", "result")), _arg_text("0s"), _arg_text("true")))
fn test_refused_run_limit_without_a_unit (): bool = _refused("run-limit-without-a-unit",
  _four(_arg_text("run"), _arg_of(_case_path("run-limit-without-a-unit", "result")), _arg_text("5"), _arg_text("true")))
fn test_refused_run_limit_with_a_bad_unit (): bool = _refused("run-limit-with-a-bad-unit",
  _four(_arg_text("run"), _arg_of(_case_path("run-limit-with-a-bad-unit", "result")), _arg_text("5d"), _arg_text("true")))
fn test_refused_run_limit_over_999 (): bool = _refused("run-limit-over-999",
  _four(_arg_text("run"), _arg_of(_case_path("run-limit-over-999", "result")), _arg_text("1000s"), _arg_text("true")))
fn test_refused_run_without_a_program (): bool = _refused("run-without-a-program",
  _three(_arg_text("run"), _arg_of(_case_path("run-without-a-program", "result")), _arg_text("5s")))
fn test_refused_summary_without_a_count (): bool =
  _refused("summary-without-a-count", _two(_arg_text("summary"), _arg_of(_results("mixed"))))
fn test_refused_summary_of_no_jobs (): bool =
  _refused("summary-of-no-jobs", _three(_arg_text("summary"), _arg_of(_results("mixed")), _arg_text("0")))
fn test_refused_counts_of_too_many_jobs (): bool =
  _refused("counts-of-too-many-jobs", _three(_arg_text("counts"), _arg_of(_results("mixed")), _arg_text("65")))

end
