(* version_tests -- the tests of e2e-setup's version-pins (bats-lang/pwa#144; area keyword
   version-pins, the header of src/bin/e2e-setup.bats), run by `bats test` in tools/e2e-setup after
   `bats build`. Each case is a directory under build/version-pins-tests holding a repository's
   version files and workflows and the stand-ins of the two lookups: VERSION_PINS_NODE_INDEX is a
   file:// URL of a Node index (index.json), VERSION_PINS_TEMURIN is the file:// prefix of Temurin's
   lists (temurin/<feature version>), and VERSION_PINS_TODAY stands for the clock (2026-12-01, so a
   release is old enough on or before 2026-11-24). The built tool is run in the case's directory
   with its standard output and standard error kept in files. *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B
#use env as E
#use file as F
#use list as L
#use process as P
#use result as R

(* the text appended to a builder of unknown length (cut at the cap) *)
fn _bput {text_size:nat} (out: !$B.builder_v >> $B.builder_v, text: string text_size): void = let
  fun loop {text_size:nat}{i:nat | i <= text_size} .<text_size - i>.
    (out: !$B.builder_v >> $B.builder_v, text: string text_size, size: int text_size, i: int i): void =
    if i >= size then ()
    else let
      val () = (if $B.length(out) < 524288 then $B.put_char(out, $AR.low_byte(char2int0(string_get_at(text, i)))) else ())
    in loop(out, text, size, i + 1) end
in loop(out, text, g1u2i(string1_length(text)), 0) end

(* text as a builder *)
fn _text {n:nat | n < 4000} (text: string n): $B.builder_v = let
  var out : $B.builder(0) = $B.create()
  val () = $B.bput(out, text)
in out end

fn _arg_of (text: $B.builder_v): $P.arg_entry = let
  val @(array, size) = $B.into_arr(text)
in @(array, size) end

fn _arg {n:nat | n < 4000} (text: string n): $P.arg_entry = _arg_of(_text(text))

(* the working directory the tests run in (PWD), as a builder *)
fn _pwd_into (out: !$B.builder_v >> $B.builder_v): void = let
  val name = $A.alloc<byte>(3)
  val () = $A.set<byte>(name, 0, int2byte0(80))
  val () = $A.set<byte>(name, 1, int2byte0(87))
  val () = $A.set<byte>(name, 2, int2byte0(68))
  val @(frozen_name, name_borrow) = $A.freeze<byte>(name)
  val buffer = $A.alloc<byte>(4096)
  val got = $E.get(name_borrow, 3, buffer, 4096)
  val () = $A.drop<byte>(frozen_name, name_borrow)
  val () = $A.free<byte>($A.thaw<byte>(frozen_name))
  val size = (case+ got of | ~$R.some(count) => count | ~$R.none() => 0): [count:nat | count <= 4096] int count
  val @(frozen_buffer, view) = $A.freeze<byte>(buffer)
  fun copy {l:agz}{n:nat | n <= 4096}{i:nat | i <= n} .<n - i>.
    (view: !$A.borrow(byte, l, 4096), n: int n, i: int i, out: !$B.builder_v >> $B.builder_v): void =
    if i >= n then ()
    else let
      val () = (if $B.length(out) < 524288 then $B.put_char(out, $AR.low_byte(byte2int0($A.read<byte>(view, i)))) else ())
    in copy(view, n, i + 1, out) end
  val () = copy(view, size, 0, out)
  val () = $A.drop<byte>(frozen_buffer, view)
in $A.free<byte>($A.thaw<byte>(frozen_buffer)) end

(* build/version-pins-tests/<name>/<file> *)
fn _case_path {n,m:nat | n < 100; m < 200} (name: string n, file: string m): $B.builder_v = let
  var out : $B.builder(0) = $B.create()
  val () = $B.bput(out, "build/version-pins-tests/")
  val () = $B.bput(out, name)
  val () = $B.bput(out, "/")
  val () = $B.bput(out, file)
in out end

(* <the working directory>/build/version-pins-tests/<name><tail> appended to out *)
fn _absolute_into {n,m:nat | n < 100; m < 200} (out: !$B.builder_v >> $B.builder_v, name: string n, tail: string m): void = let
  val () = _pwd_into(out)
  val () = _bput(out, "/build/version-pins-tests/")
  val () = _bput(out, name)
in _bput(out, tail) end

(* the path (a builder, its text then a zero byte) opened *)
fn _open (path: $B.builder_v, access: $F.access, opening: $F.opening): $R.result($F.fd, $F.io_error) = let
  var with_zero : $B.builder_v = path
  val () = (if $B.length(with_zero) < 524288 then $B.put_byte(with_zero, 0) else ())
  val @(array, _) = $B.to_arr(with_zero)
  val @(frozen, view) = $A.freeze<byte>(array)
  val opened = $F.file_open(view, 524288, access, opening, 420)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in opened end

fun _copy_to {l,k:agz}{cap:pos}{n:pos | n <= cap}{i:nat | i <= n} .<n - i>.
  (source: !$A.borrow(byte, l, cap), destination: !$A.arr(byte, k, n), size: int n, i: int i): void =
  if i >= size then ()
  else let
    val () = $A.set<byte>(destination, i, $A.read<byte>(source, i))
  in _copy_to(source, destination, size, i + 1) end

(* The file made (or emptied) to hold the text *)
fn _write (path: $B.builder_v, text: $B.builder_v): bool =
  case+ _open(path, $F.WriteOnly(), $F.CreateOrTruncate()) of
  | ~$R.err(_) => let val () = $B.builder_free(text) in false end
  | ~$R.ok(fd) => let
      val @(array, size) = $B.to_arr(text)
      val @(frozen, view) = $A.freeze<byte>(array)
      val written = (if size > 0 then let
          val exact = $A.alloc<byte>(size)
          val () = _copy_to(view, exact, size, 0)
          val @(exact_frozen, exact_view) = $A.freeze<byte>(exact)
          val result = (case+ $F.file_write(fd, exact_view, size) of | ~$R.ok(_) => true | ~$R.err(_) => false): bool
          val () = $A.drop<byte>(exact_frozen, exact_view)
          val () = $A.free<byte>($A.thaw<byte>(exact_frozen))
        in result end
        else true): bool
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in written end

fn _put_file {n,m,k:nat | n < 100; m < 200; k < 4000} (name: string n, file: string m, text: string k): bool =
  _write(_case_path(name, file), _text(text))

(* Whether the bytes of the file are exactly the literal *)
fn _file_is {n,m,k:nat | n < 100; m < 200; k < 4000} (name: string n, file: string m, literal: string k): bool =
  case+ _open(_case_path(name, file), $F.ReadOnly(), $F.OpenExisting()) of
  | ~$R.err(_) => false
  | ~$R.ok(fd) => let
      val size = (case+ $F.fd_size(fd) of | ~$R.ok(s) => s | ~$R.err(_) => ~1): [s:int | ~1 <= s] int s
      val literal_length = g1u2i(string1_length(literal))
      val same = (if size < 1 then literal_length = 0 && size = 0
        else if size > 4096 then false
        else let
          val buffer = $A.alloc<byte>(size)
          val count = (case+ $F.file_read(fd, buffer, size) of | ~$R.ok(k) => k | ~$R.err(_) => ~1): [c:int] int c
          val @(frozen, view) = $A.freeze<byte>(buffer)
          fun loop {l:agz}{s:pos}{i:nat | i <= s} .<s - i>.
            (view: !$A.borrow(byte, l, s), s: int s, literal: string s, i: int i): bool =
            if i >= s then true
            else if byte2int0($A.read<byte>(view, i)) <> char2int0(string_get_at(literal, i)) then false
            else loop(view, s, literal, i + 1)
          val result = (if count = size then (if size = literal_length then loop(view, size, literal, 0) else false) else false): bool
          val () = $A.drop<byte>(frozen, view)
          val () = $A.free<byte>($A.thaw<byte>(frozen))
        in result end): bool
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in same end

fn _one (first: $P.arg_entry): $L.listv($P.arg_entry) = $L.list_vt_cons(first, $L.list_vt_nil())

fn _cons (first: $P.arg_entry, rest: $L.listv($P.arg_entry)): $L.listv($P.arg_entry) = $L.list_vt_cons(first, rest)

(* A program run with its streams shared: its status *)
fn _run_shared {p:nat | p < 4000} (program: string p, args: $L.listv($P.arg_entry)): int = let
  val @(nul | path) = $P.path_of_string_proved(program)
  val @(frozen, view) = $A.barr_freeze(path)
  val argv = $L.list_vt_cons(_arg(program), args)
  val spawned = $P.spawn_inherit_env_proved(nul | view, argv, $P.dev_null(), $P.inherit(), $P.inherit())
  val () = $A.cborrow_drop(frozen, view)
  val () = $A.barr_free($A.barr_thaw(frozen))
in
  case+ spawned of
  | ~$R.ok(started) => let
      val+ ~$P.spawn_pipes_mk(child, stdin_pipe, stdout_pipe, stderr_pipe) = started
      val () = $P.pipe_end_close(stdin_pipe)
      val () = $P.pipe_end_close(stdout_pipe)
      val () = $P.pipe_end_close(stderr_pipe)
    in (case+ $P.child_wait(child) of | ~$R.ok(code) => code | ~$R.err(_) => ~1) end
  | ~$R.err(_) => ~1
end

(* The program with the arguments, the standard output written to out_path and the standard error to
   err_path (made or emptied; builders consumed): its exit status, ~1 when it could not be run *)
fn _run {p:nat | p < 4000} (program: string p, args: $L.listv($P.arg_entry),
  out_path: $B.builder_v, err_path: $B.builder_v): int =
  case+ _open(out_path, $F.WriteOnly(), $F.CreateOrTruncate()) of
  | ~$R.err(_) => let
      val () = $B.builder_free(err_path)
    in _run_shared("true", args) end
  | ~$R.ok(out_fd) =>
    (case+ _open(err_path, $F.WriteOnly(), $F.CreateOrTruncate()) of
    | ~$R.err(_) => let
        val () = $R.discard<int><$F.io_error>($F.file_close(out_fd))
      in _run_shared("true", args) end
    | ~$R.ok(err_fd) => let
        val @(nul | path) = $P.path_of_string_proved(program)
        val @(frozen, view) = $A.barr_freeze(path)
        val argv = $L.list_vt_cons(_arg(program), args)
        val spawned = $P.spawn_inherit_env_proved(nul | view, argv, $P.dev_null(), $P.inherit_fd(out_fd), $P.inherit_fd(err_fd))
        val () = $A.cborrow_drop(frozen, view)
        val () = $A.barr_free($A.barr_thaw(frozen))
      in
        case+ spawned of
        | ~$R.ok(started) => let
            val+ ~$P.spawn_pipes_mk(child, stdin_pipe, stdout_pipe, stderr_pipe) = started
            val () = $P.pipe_end_close(stdin_pipe)
            val () = $P.pipe_end_close(stdout_pipe)
            val () = $P.pipe_end_close(stderr_pipe)
          in (case+ $P.child_wait(child) of | ~$R.ok(code) => code | ~$R.err(_) => ~1) end
        | ~$R.err(_) => ~1
      end)

(* NAME=<absolute path of the case's tail> as one argument *)
fn _assign {n,m,h:nat | n < 100; m < 200; h < 100} (variable: string h, name: string n, tail: string m, scheme: bool): $P.arg_entry = let
  var out : $B.builder_v = $B.create()
  val () = _bput(out, variable)
  val () = _bput(out, "=")
  val () = (if scheme then _bput(out, "file://") else ())
  val () = _absolute_into(out, name, tail)
in _arg_of(out) end

(* a case's directory with nothing in it but the folders the cases write into *)
fn _fresh {n:nat | n < 100} (name: string n): void = let
  val _ = _run_shared("rm", _cons(_arg("-rf"), _cons(_arg("--"), _one(_arg_of(_case_path(name, ""))))))
  val _ = _run_shared("mkdir", _cons(_arg("-p"), _cons(_arg("--"), _cons(_arg_of(_case_path(name, "temurin")),
    _cons(_arg_of(_case_path(name, "app")), _one(_arg_of(_case_path(name, ".github/workflows"))))))))
in () end

(* the tool's version-pins in the case's directory, today 2026-12-01: its status; its standard output
   is the case's out file and its standard error the case's err file *)
fn _play {n:nat | n < 100} (name: string n): int = let
  var tool : $B.builder_v = $B.create()
  val () = _pwd_into(tool)
  val () = _bput(tool, "/dist/debug/e2e-setup")
  val argv = _cons(_arg("-C"), _cons(_arg_of(_case_path(name, "")),
    _cons(_assign("RUNNER_TEMP", name, "", false),
    _cons(_arg("VERSION_PINS_TODAY=2026-12-01"),
    _cons(_assign("VERSION_PINS_NODE_INDEX", name, "/index.json", true),
    _cons(_assign("VERSION_PINS_TEMURIN", name, "/temurin/", true),
    _cons(_assign("REPIN_RECORDS", name, "/records", false),
    _cons(_arg_of(tool), _cons(_arg("version-pins"), _one(_arg(".")))))))))))
in _run("env", argv, _case_path(name, "out"), _case_path(name, "err")) end

(* the Node index the cases share, on 2026-12-01 (a release is old enough on or before 2026-11-24): the
   line 22 has 22.21.0 (2026-11-28, too new), 22.20.1 (2026-11-10) and 22.20.0; the line 26 has 26.1.0
   (2026-11-28, too new) and 26.0.0 (2026-11-10); 27.0.0-alpha.0 and 23.1.0 are not LTS releases *)
#define NODE_INDEX "[{\"version\":\"v27.0.0-alpha.0\",\"date\":\"2026-11-25\",\"lts\":false},{\"version\":\"v26.1.0\",\"date\":\"2026-11-28\",\"lts\":\"Lithium\"},{\"version\":\"v22.21.0\",\"date\":\"2026-11-28\",\"lts\":\"Jod\"},{\"version\":\"v26.0.0\",\"date\":\"2026-11-10\",\"lts\":\"Lithium\"},{\"version\":\"v22.20.1\",\"date\":\"2026-11-10\",\"lts\":\"Jod\"},{\"version\":\"v23.1.0\",\"date\":\"2026-10-20\",\"lts\":false},{\"version\":\"v22.20.0\",\"date\":\"2026-10-01\",\"lts\":\"Jod\"}]"

(* Temurin's 21 list, newest first: 21.0.14 is from 2026-11-30 (too new); 21.0.13+100000002 (the respin
   21.0.13.1, 2026-11-12) is above 21.0.13+9 (2026-11-10) *)
#define TEMURIN_21 "[{\"timestamp\":\"2026-11-30T10:00:00Z\",\"version_data\":{\"semver\":\"21.0.14+1.0.LTS\"}},{\"timestamp\":\"2026-11-12T10:00:00Z\",\"version_data\":{\"semver\":\"21.0.13+100000002.0.LTS\"}},{\"timestamp\":\"2026-11-10T10:00:00Z\",\"version_data\":{\"semver\":\"21.0.13+9.0.LTS\"}}]"

(* a case with the stand-ins and the given version files made *)
fn _case {n:nat | n < 100} (name: string n): bool = let
  val () = _fresh(name)
  val a = _put_file(name, "index.json", NODE_INDEX)
  val b = _put_file(name, "temurin/21", TEMURIN_21)
in a && b end

(* a case with one version file: whether the run ended with the status and left the file as given *)
fn _one_file {n,m,k,j:nat | n < 100; m < 200; k < 4000; j < 4000}
  (name: string n, file: string m, before: string k, status: int, after: string j): bool = let
  val ready = _case(name) && _put_file(name, file, before)
  val ended = _play(name)
in ready && ended = status && _file_is(name, file, after) end

$UNITTEST.run begin

fn test_nvmrc_moved (): bool =
  _one_file("nvmrc", ".nvmrc", "22.20.0\n", 0, "22.20.1\n")
  && _file_is("nvmrc", "out", "./.nvmrc: node 22.20.0 -> 22.20.1\n")
  && _file_is("nvmrc", "records", "node\t.nvmrc\t22.20.0\t22.20.1\t21\tmoved\n")

fn test_nvmrc_keeps_its_v (): bool =
  _one_file("nvmrc-v", ".nvmrc", "v22.20.0\n", 0, "v22.20.1\n")

fn test_already_newest (): bool =
  _one_file("current", ".nvmrc", "26.1.0\n", 0, "26.1.0\n")
  && _file_is("current", "out", "./.nvmrc: node 26.1.0 (current)\n")
  && _file_is("current", "records", "node\t.nvmrc\t26.1.0\t26.1.0\t3\tcurrent\n")

fn test_major_not_moved (): bool =
  _one_file("major", ".nvmrc", "22.20.1\n", 0, "22.20.1\n")
  && _file_is("major", "out", "./.nvmrc: node 22.20.1 (major, not moved: 26.1.0, 3 days old)\n")
  && _file_is("major", "records", "node\t.nvmrc\t22.20.1\t26.1.0\t3\tmajor, not moved\n")

fn test_only_too_new (): bool =
  _one_file("too-new", ".nvmrc", "26.0.0\n", 0, "26.0.0\n")
  && _file_is("too-new", "out", "./.nvmrc: node 26.0.0 (too new: 26.1.0, 3 days old)\n")
  && _file_is("too-new", "records", "node\t.nvmrc\t26.0.0\t26.1.0\t3\ttoo new\n")

fn test_never_moved_down (): bool =
  _one_file("not-down", ".nvmrc", "26.0.5\n", 0, "26.0.5\n")
  && _file_is("not-down", "out", "./.nvmrc: node 26.0.5 (too new: 26.1.0, 3 days old)\n")

fn test_above_every_release_refused (): bool =
  _one_file("above", ".nvmrc", "26.9.0\n", 1, "26.9.0\n")

fn test_line_without_lts_refused (): bool =
  _one_file("odd", ".nvmrc", "23.1.0\n", 1, "23.1.0\n")

fn test_java_version_moved (): bool =
  _one_file("java", "app/.java-version", "21.0.12+8.0.LTS\n", 0, "21.0.13+100000002.0.LTS\n")
  && _file_is("java", "out", "./app/.java-version: java 21.0.12+8.0.LTS -> 21.0.13+100000002.0.LTS\n")
  && _file_is("java", "records", "java\tapp/.java-version\t21.0.12+8.0.LTS\t21.0.13+100000002.0.LTS\t19\tmoved\n")

fn test_java_respin_too_new (): bool =
  _one_file("java-respin", "app/.java-version", "21.0.13+100000002.0.LTS\n", 0, "21.0.13+100000002.0.LTS\n")
  && _file_is("java-respin", "records", "java\tapp/.java-version\t21.0.13+100000002.0.LTS\t21.0.14+1.0.LTS\t1\ttoo new\n")

fn test_java_feature_lookup_fails (): bool =
  _one_file("java-17", "app/.java-version", "17.0.12+7\n", 1, "17.0.12+7\n")

fn test_tool_versions_moved (): bool =
  _one_file("tools", ".tool-versions", "python 3.12\nnodejs 22.20.0\n", 0, "python 3.12\nnodejs 22.20.1\n")

fn test_tool_versions_java_line_refused (): bool =
  _one_file("tools-java", ".tool-versions", "java temurin-21\nnodejs 22.20.0\n", 1, "java temurin-21\nnodejs 22.20.0\n")

fn test_lookup_fails (): bool = let
  val ready = _case("no-answer") && _put_file("no-answer", ".nvmrc", "22.20.0\n")
    && _run_shared("rm", _cons(_arg("-f"), _one(_arg_of(_case_path("no-answer", "index.json"))))) = 0
  val status = _play("no-answer")
in ready && status = 1 && _file_is("no-answer", ".nvmrc", "22.20.0\n") end

fn _garbage {n,k:nat | n < 100; k < 4000} (name: string n, answer: string k): bool = let
  val ready = _case(name) && _put_file(name, ".nvmrc", "22.20.0\n") && _put_file(name, "index.json", answer)
  val status = _play(name)
in ready && status = 1 && _file_is(name, ".nvmrc", "22.20.0\n") end

fn test_lookup_garbage (): bool =
  _garbage("garbage-text", "oops") && _garbage("garbage-object", "{\"a\"") && _garbage("garbage-list", "[1,2]")
  && _garbage("garbage-empty", "[]  ") && _garbage("garbage-not-list", "{\"version\":\"v22.20.1\"}")

fn test_unpinned_left_alone (): bool =
  _one_file("unpinned", ".nvmrc", "# unpinned: needs 18\n18.0.0\n", 0, "# unpinned: needs 18\n18.0.0\n")
  && _file_is("unpinned", "out", "./.nvmrc: (unpinned)\n")

fn test_not_a_version (): bool =
  _one_file("lts-star", ".nvmrc", "lts/*\n", 1, "lts/*\n")

fn test_number_over_nine_digits_refused (): bool =
  _one_file("long", ".nvmrc", "22.1234567890.0\n", 1, "22.1234567890.0\n")

fn test_workflow_literal_refused (): bool = let
  val ready = _case("literal") && _put_file("literal", ".nvmrc", "22.20.0\n")
    && _put_file("literal", ".github/workflows/a.yml", "jobs:\n  a:\n    steps:\n      - uses: actions/setup-node@v4\n        with:\n          node-version: 22\n")
  val status = _play("literal")
in ready && status = 1 && _file_is("literal", ".nvmrc", "22.20.0\n") end

fn test_workflow_files_and_expressions_accepted (): bool = let
  val ready = _case("workflow-ok") && _put_file("workflow-ok", ".nvmrc", "22.20.0\n")
    && _put_file("workflow-ok", ".github/workflows/a.yml", "jobs:\n  a:\n    steps:\n      - uses: actions/setup-node@v4\n        with:\n          node-version-file: .nvmrc\n          # node-version: 20\n      - uses: actions/setup-java@v4\n        with:\n          node-version: ${{ inputs.node }}\n")
  val status = _play("workflow-ok")
in ready && status = 0 && _file_is("workflow-ok", ".nvmrc", "22.20.1\n") end

fn test_other_distribution_refused (): bool = let
  val ready = _case("zulu") && _put_file("zulu", "app/.java-version", "21.0.12+8.0.LTS\n")
    && _put_file("zulu", ".github/workflows/a.yml", "steps:\n  - uses: actions/setup-java@v4\n    with:\n      distribution: zulu\n      java-version-file: app/.java-version\n")
  val status = _play("zulu")
in ready && status = 1 && _file_is("zulu", "app/.java-version", "21.0.12+8.0.LTS\n") end

fn test_temurin_distribution_accepted (): bool = let
  val ready = _case("temurin") && _put_file("temurin", "app/.java-version", "21.0.12+8.0.LTS\n")
    && _put_file("temurin", ".github/workflows/a.yml", "steps:\n  - uses: actions/setup-java@v4\n    with:\n      distribution: temurin\n      java-version-file: app/.java-version\n")
  val status = _play("temurin")
in ready && status = 0 && _file_is("temurin", "app/.java-version", "21.0.13+100000002.0.LTS\n") end

end
