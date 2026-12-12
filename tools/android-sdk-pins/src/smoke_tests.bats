(* smoke_tests -- the tests of the smoke test's retry (bats-lang/pwa#214; area keyword
   android-smoke, .claude/rules/android-smoke.md), run by `bats test` in
   tools/android-sdk-pins after `bats build`, as tools/pin-audit's tests are (they run
   its built binary against stand-ins in a directory of each case under build/).

   Three kinds of case, and the cases of the build's retry (bats-lang/pwa#276; area keyword
   android-gradle-retry, .claude/rules/android-gradle-retry.md): the built `build-again` against
   a stand-in build (build_stand_in) that fails resolving a dependency a number of times, then
   passes (build-flaky, build-always, build-at-once, build-merged, build-other-failure,
   build-usage), and the wiring of the build step of android.yml, from its name line through
   the line before the name line of "Stop Gradle", compared with tests/build-wiring.txt by the
   same walk, with its own deleted, changed, added, swapped and cut cases and one accepted
   control.

   The decision: the built android-sdk-pins `decide`, on every input.

   The wiring of android.yml: the block of lines from attempt 1's name line through the
   line before the upload step's name line is compared with tests/wiring.txt as one exact
   text. Each of the two bounding lines occurs exactly once, the first before the second.
   On the two lines that name the emulator action everything up to and including the at
   sign is compared byte for byte, and the two texts after the at sign (the pin and its
   comment) must be equal on the two lines (every uses line of golden texts 3 to 6 is masked so too,
   each action's text its own, so a relock that moves a pin changes no golden; pwa#375); the form of a pin is the claim of bats
   check-pins and is not restated here. The claim is exactly this: each line of the block
   is read, so deleting it, changing it, inserting a line after it and swapping it with a
   differing neighbour are each refused; the block is not cut when a bounding line is
   absent, repeated or out of order; the two texts after the at sign must be equal. The
   cases are generated from the lines of the real android.yml and played on every run:
   for each line of the block one edit of each kind (deleted, last compared byte changed,
   a line of continue-on-error added after it, swapped with the next line), five cut cases,
   two mask cases, and three controls that are accepted. A case that is accepted fails the
   run and names its class and the index of its line; no case prints a line of the block.

   The flow: the steps played in android.yml's order with a stand-in sdkmanager (a
   cut-short manifest on its first call, then the whole one) and a stand-in action (the
   install, the marker, the test). The flow fails, and is not skipped, when the wiring
   check refuses the real android.yml. The stand-ins and the tool are built binaries,
   copied to the case's directory and run there with `env -C`. *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B
#use file as F
#use list as L
#use process as P
#use result as R

staload "smoke_files.sats"

(* build/smoke-tests/<name> as a builder, then /<file> when file is not empty *)
fn _case_path {n,m:nat | n < 100; m < 200} (name: string n, file: string m): $B.builder_v = let
  var out : $B.builder(0) = $B.create()
  val () = $B.bput(out, "build/smoke-tests/")
  val () = $B.bput(out, name)
  val () = $B.bput(out, "/")
  val () = $B.bput(out, file)
in out end

fn _case_arg {n:nat | n < 100} (name: string n): $P.arg_entry = let
  var out : $B.builder(0) = $B.create()
  val () = $B.bput(out, "build/smoke-tests/")
  val () = $B.bput(out, name)
in arg_of(out) end

(* NAME=value as one argument *)
fn _assign {n,m:nat | n < 100; m < 100} (name: string n, value: string m): $P.arg_entry = let
  var out : $B.builder(0) = $B.create()
  val () = $B.bput(out, name)
  val () = $B.bput(out, "=")
  val () = $B.bput(out, value)
in arg_of(out) end

fn _no_arguments (): $L.listv($P.arg_entry) = $L.list_vt_nil()

fn _one (first: $P.arg_entry): $L.listv($P.arg_entry) = $L.list_vt_cons(first, $L.list_vt_nil())

fn _two (first: $P.arg_entry, second: $P.arg_entry): $L.listv($P.arg_entry) =
  $L.list_vt_cons(first, _one(second))

fn _three (first: $P.arg_entry, second: $P.arg_entry, third: $P.arg_entry): $L.listv($P.arg_entry) =
  $L.list_vt_cons(first, _two(second, third))

(* A fresh directory for the case, with the tool and the two stand-ins in its bin, the
   file cut as long as cut says (the manifests that come cut short), and the file
   test-fails when the test fails *)
fn _fresh {n:nat | n < 100}{c:nat | c <= 5} (name: string n, cut: int c, test_fails: bool): void = let
  val _ = run_program("rm", _three(arg_text("-rf"), arg_text("--"), _case_arg(name)), _no_arguments())
  val _ = run_program("mkdir", _three(arg_text("-p"), arg_text("--"), arg_of(_case_path(name, "bin"))), _no_arguments())
  val _ = run_program("cp", _two(arg_text("dist/debug/android-sdk-pins"), arg_of(_case_path(name, "bin/android-sdk-pins"))), _no_arguments())
  val _ = run_program("cp", _two(arg_text("dist/debug/action_stand_in"), arg_of(_case_path(name, "bin/action"))), _no_arguments())
  val _ = run_program("cp", _two(arg_text("dist/debug/sdkmanager_stand_in"), arg_of(_case_path(name, "bin/sdkmanager"))), _no_arguments())
  fun cuts {n:nat | n < 100}{k:nat} .<k>. (name: string n, k: int k): void =
    if k <= 0 then ()
    else let val _ = append_x(_case_path(name, "cut")) in cuts(name, k - 1) end
  val () = cuts(name, cut)
  val () = (if test_fails then let val _ = append_x(_case_path(name, "test-fails")) in () end else ())
in () end

(* program in the case's directory (env -C), PATH starting at its bin, with extra *)
fn _in_case {n,p:nat | n < 100; p < 100} (name: string n, program: string p, args: $L.listv($P.arg_entry),
  extra: $L.listv($P.arg_entry)): int = let
  val argv = $L.list_vt_cons(arg_text("-C"), $L.list_vt_cons(_case_arg(name), $L.list_vt_cons(arg_text(program), args)))
in run_program("env", argv, $L.list_vt_cons(arg_text("PATH=bin:/usr/bin:/bin"), extra)) end

(* the decision of the tool, in the case's directory: its status and whether it printed the line *)
fn _decide {n:nat | n < 100}{o,l:nat | o < 100; l < 100}
  (name: string n, outcome: string o, attempt: string 1, attempts: string 1, line: string l, marker_argument: bool): @(int, bool) = let
  val marker = (if marker_argument then _one(arg_text("emulator-installed")) else _no_arguments()): $L.listv($P.arg_entry)
  val argv = $L.list_vt_cons(arg_text("-C"), $L.list_vt_cons(_case_arg(name),
    $L.list_vt_cons(arg_text("bin/android-sdk-pins"), $L.list_vt_cons(arg_text("decide"), marker))))
  val extra = $L.list_vt_cons(_assign("ANDROID_SMOKE_OUTCOME", outcome), _three(_assign("ANDROID_SMOKE_ATTEMPT", attempt),
    _assign("ANDROID_SMOKE_ATTEMPTS", attempts), arg_text("PATH=bin:/usr/bin:/bin")))
in run_says("env", argv, extra, line) end

(* ============================================================
   The wiring of android.yml: one comparison of a block with tests/wiring.txt
   ============================================================ *)

(* the byte at i, ~1 outside the buffer *)
fn _at {l:agz}{i:int} (view: !$A.borrow(byte, l, 131072), i: int i): int =
  if i >= 0 then (if i < 131072 then byte2int0($A.read<byte>(view, i)) else ~1) else ~1

(* the place after the line that starts at i (after its newline, else the end) *)
fun _eol {l:agz}{count:nat | count <= 131072}{i:nat | i <= count} .<count - i>.
  (view: !$A.borrow(byte, l, 131072), count: int count, i: int i): [r:int | i <= r; r <= count] int r =
  if i >= count then i
  else if byte2int0($A.read<byte>(view, i)) = 10 then i + 1
  else _eol(view, count, i + 1)

(* whether the len bytes of a at ai are those of b at bi *)
fun _same_loop {al,bl:agz}{ai,bi:nat}{len:nat | ai + len <= 131072; bi + len <= 131072}{j:nat | j <= len} .<len - j>.
  (av: !$A.borrow(byte, al, 131072), bv: !$A.borrow(byte, bl, 131072), ai: int ai, bi: int bi, len: int len, j: int j): bool =
  if j >= len then true
  else if byte2int0($A.read<byte>(av, ai + j)) <> byte2int0($A.read<byte>(bv, bi + j)) then false
  else _same_loop(av, bv, ai, bi, len, j + 1)

fn _same {al,bl:agz}{ac,bc:nat | ac <= 131072; bc <= 131072}{ai,bi,len:int}
  (av: !$A.borrow(byte, al, 131072), ac: int ac, ai: int ai, bv: !$A.borrow(byte, bl, 131072), bc: int bc, bi: int bi, len: int len): bool =
  if ai < 0 then false
  else if bi < 0 then false
  else if len < 0 then false
  else if ai + len > ac then false
  else if bi + len > bc then false
  else _same_loop(av, bv, ai, bi, len, 0)

(* whether the len bytes at ai are those at bi, in one buffer (false when a range leaves the buffer) *)
fun _same_in_loop {l:agz}{ai,bi:nat}{len:nat | ai + len <= 131072; bi + len <= 131072}{j:nat | j <= len} .<len - j>.
  (v: !$A.borrow(byte, l, 131072), ai: int ai, bi: int bi, len: int len, j: int j): bool =
  if j >= len then true
  else if byte2int0($A.read<byte>(v, ai + j)) <> byte2int0($A.read<byte>(v, bi + j)) then false
  else _same_in_loop(v, ai, bi, len, j + 1)

fn _same_in {l:agz}{c:nat | c <= 131072}{ai,bi,len:int}
  (v: !$A.borrow(byte, l, 131072), c: int c, ai: int ai, bi: int bi, len: int len): bool =
  if ai < 0 then false
  else if bi < 0 then false
  else if len < 0 then false
  else if ai + len > c then false
  else if bi + len > c then false
  else _same_in_loop(v, ai, bi, len, 0)

(* the place of the literal when it occurs exactly once, else ~1 *)
fn _once {l:agz}{count:nat | count <= 131072}{literal_size:nat}
  (view: !$A.borrow(byte, l, 131072), count: int count, literal: string literal_size): [p:int | ~1 <= p; p <= count] int p = let
  val first = find_from(view, count, 0, literal)
in
  if first < 0 then ~1
  else if first + 1 > count then first
  else if find_from(view, count, first + 1, literal) < 0 then first
  else ~1
end

(* the block's start and its end (the start of the upload step's name line), ~1 and ~1
   when a bounding line is absent, repeated or out of order *)
fn _cut {l:agz}{count:nat | count <= 131072}
  (view: !$A.borrow(byte, l, 131072), count: int count, which: int): [s,e:int | ~1 <= s; s <= e; e <= count] @(int s, int e) = let
  val s = (if which = 0 then _once(view, count, "      - name: Run the app on an emulator (attempt 1 of 2)\n")
    else if which = 2 then _once(view, count, "          restore-keys: |\n")
    else if which = 3 then _once(view, count, "      - name: Name the Node installation\n")
    else if which = 4 then _once(view, count, "      - name: Keep the Node installation\n")
    else if which = 5 then _once(view, count, "    - name: Name the Node installation\n")
    else if which = 6 then _once(view, count, "    - name: Keep the Node installation\n")
    else _once(view, count, "      - name: Build release AAB and APK\n")): [p:int | ~1 <= p; p <= count] int p
  val e = (if which = 0 then _once(view, count, "      - name: Upload screenshot, UI dump and logcat\n")
    else if which = 2 then _once(view, count, "      - name: Configure Gradle\n")
    else if which = 3 then _once(view, count, "      # The JDK comes from setup-java's own cache of it when the download\n")
    else if which = 4 then _once(view, count, "  # The tool that installs the smoke test's SDK packages at their pins\n")
    else if which = 5 then _once(view, count, "    - name: Install the locked packages\n")
    else if which = 6 then _once(view, count, "    # The end of the steps: the save above stays the last one (pinned by tools/android-sdk-pins)\n")
    else _once(view, count, "      - name: Stop Gradle\n")): [p:int | ~1 <= p; p <= count] int p
in
  if s < 0 then @(~1, ~1) else if e < 0 then @(~1, ~1) else if s >= e then @(~1, ~1) else @(s, e)
end

(* the start of the last line of [a, stop) whose first lead bytes are those at stop, else found *)
fun _earlier {l:agz}{count:nat | count <= 131072}{a:nat | a <= count}{fuel:nat | fuel <= 131072}{f:int | ~1 <= f; f <= count}{st,ld:int} .<fuel>.
  (view: !$A.borrow(byte, l, 131072), count: int count, a: int a, stop: int st, lead: int ld, fuel: int fuel, found: int f)
  : [r:int | ~1 <= r; r <= count] int r =
  if a >= stop then found
  else if fuel <= 0 then found
  else let
    val b = _eol(view, count, a)
    val next = (if _same_in(view, count, a, stop, lead) then a else found): [r:int | ~1 <= r; r <= count] int r
  in _earlier(view, count, b, stop, lead, fuel - 1, next) end

(* the lines of the block (from bs) against the lines of the golden text, in lockstep: a golden line
   that ends in @PIN stands for a line that has the same bytes up to and including the at sign
   and any text after it, equal to the text of the last earlier line of the block with the same
   bytes up to the at sign (the same action), if there is one (pwa#375); the other lines are equal
   byte for byte *)
fun _walk {yl,gl:agz}{yc,gc:nat | yc <= 131072; gc <= 131072}{ye:nat | ye <= yc}{yp:nat | yp <= yc}{gp:nat | gp <= gc}{fuel:nat | fuel <= 131072}{masks:int}{bs:nat | bs <= yc} .<fuel>.
  (yv: !$A.borrow(byte, yl, 131072), yc: int yc, ye: int ye, gv: !$A.borrow(byte, gl, 131072), gc: int gc,
   yp: int yp, gp: int gp, fuel: int fuel, masks: int masks, bs: int bs, pins: int): bool =
  if yp >= ye then (if gp >= gc then masks = pins else false)
  else if gp >= gc then false
  else if fuel <= 0 then false
  else let
    val y_end = _eol(yv, yc, yp)
    val g_end = _eol(gv, gc, gp)
  in
    if y_end > ye then false
    else if g_end - gp >= 5 && matches_at(gv, gc, g_end - 5, "@PIN\n") then let
      val lead = g_end - 4 - gp
      val m = yp + lead
    in
      if y_end - yp < lead + 1 then false
      else if ~_same(yv, yc, yp, gv, gc, gp, lead) then false
      else let
        val q = _earlier(yv, yc, bs, yp, lead, 131072, ~1)
      in
        if q < 0 then _walk(yv, yc, ye, gv, gc, y_end, g_end, fuel - 1, masks + 1, bs, pins)
        else if _eol(yv, yc, q) - 1 - (q + lead) = y_end - 1 - m && _same_in(yv, yc, q + lead, m, y_end - 1 - m)
        then _walk(yv, yc, ye, gv, gc, y_end, g_end, fuel - 1, masks + 1, bs, pins)
        else false
      end
    end
    else if y_end - yp = g_end - gp && _same(yv, yc, yp, gv, gc, gp, y_end - yp)
    then _walk(yv, yc, ye, gv, gc, y_end, g_end, fuel - 1, masks, bs, pins)
    else false
  end

(* the lines of the golden text from a that end in @PIN: the masked lines its block must have (pwa#375) *)
fun _pins {l:agz}{count:nat | count <= 131072}{a:nat | a <= count}{fuel:nat | fuel <= 131072} .<fuel>.
  (view: !$A.borrow(byte, l, 131072), count: int count, a: int a, fuel: int fuel, n: int): int =
  if a >= count then n
  else if fuel <= 0 then n
  else let
    val b = _eol(view, count, a)
  in _pins(view, count, b, fuel - 1, (if b - a >= 5 && matches_at(view, count, b - 5, "@PIN\n") then n + 1 else n)) end

(* whether android.yml (the bytes yv) holds the block that the golden text (gv) is *)
fn _wired {yl,gl:agz}{yc,gc:nat | yc <= 131072; gc <= 131072}
  (yv: !$A.borrow(byte, yl, 131072), yc: int yc, gv: !$A.borrow(byte, gl, 131072), gc: int gc, which: int): bool = let
  val @(s, e) = _cut(yv, yc, which)
in
  if s < 0 then false else _walk(yv, yc, e, gv, gc, s, 0, 131072, 0, s, _pins(gv, gc, 0, 131072, 0))
end

(* The two files, read: the real android.yml and the golden text of the block (which: 0 the
   emulator's, tests/wiring.txt, 1 the build's, tests/build-wiring.txt); their sizes (~1 when
   one cannot be read) *)
fn _load {yl,gl:agz} (yml: !$A.arr(byte, yl, 131072), gold: !$A.arr(byte, gl, 131072), which: int)
  : @([y:int | ~1 <= y; y <= 131072] int y, [g:int | ~1 <= g; g <= 131072] int g) = let
  val y = read_into((if which >= 5 then text_of("../../.github/actions/e2e-setup/action.yml")
    else text_of("../../.github/workflows/android.yml")): $B.builder_v, yml)
  val golden_path = (if which = 0 then text_of("tests/wiring.txt")
    else if which = 5 then text_of("tests/e2e-node-restore-wiring.txt")
    else if which = 6 then text_of("tests/e2e-node-save-wiring.txt")
    else if which = 2 then text_of("tests/restore-wiring.txt")
    else if which = 3 then text_of("tests/node-restore-wiring.txt")
    else if which = 4 then text_of("tests/node-save-wiring.txt")
    else text_of("tests/build-wiring.txt")): $B.builder_v
  val g = read_into(golden_path, gold)
in @(y, g) end

(* whether the real android.yml holds the block of the golden text *)
fn _real_wired (which: int): bool = let
  val yml = $A.alloc<byte>(131072)
  val gold = $A.alloc<byte>(131072)
  val @(yc, gc) = _load(yml, gold, which)
  val @(yf, yv) = $A.freeze<byte>(yml)
  val @(gf, gv) = $A.freeze<byte>(gold)
  val ok = (if yc < 0 then false else if gc < 0 then false else _wired(yv, yc, gv, gc, which)): bool
  val () = $A.drop<byte>(yf, yv)
  val () = $A.free<byte>($A.thaw<byte>(yf))
  val () = $A.drop<byte>(gf, gv)
  val () = $A.free<byte>($A.thaw<byte>(gf))
in ok end

(* ============================================================
   The generated cases
   ============================================================ *)

(* src[from, to) appended to out at pos: the new pos (nothing is written past the buffer) *)
fun _copy_loop {l,k:agz}{start:nat}{stop:int | start <= stop; stop <= 131072}{pos:nat | pos <= 131072} .<stop - start>.
  (src: !$A.borrow(byte, l, 131072), out: !$A.arr(byte, k, 131072), start: int start, stop: int stop, pos: int pos)
  : [r:nat | r <= 131072] int r =
  if start >= stop then pos
  else if pos >= 131072 then pos
  else let
    val () = $A.set<byte>(out, pos, $A.read<byte>(src, start))
  in _copy_loop(src, out, start + 1, stop, pos + 1) end

(* src[start, stop) appended to out at pos: the new pos (nothing is written past the buffer; a range that
   leaves the buffer writes nothing) *)
fn _copy {l,k:agz}{start,stop:int}{pos:nat | pos <= 131072}
  (src: !$A.borrow(byte, l, 131072), out: !$A.arr(byte, k, 131072), start: int start, stop: int stop, pos: int pos)
  : [r:nat | r <= 131072] int r =
  if start < 0 then pos
  else if stop > 131072 then pos
  else if start > stop then pos
  else _copy_loop(src, out, start, stop, pos)

fn _put_byte {k:agz}{pos:nat | pos <= 131072} (out: !$A.arr(byte, k, 131072), pos: int pos, value: int): [r:nat | r <= 131072] int r =
  if pos >= 131072 then pos
  else let
    val () = $A.set<byte>(out, pos, int2byte0(value))
  in pos + 1 end

fun _put_spaces {k:agz}{pos:nat | pos <= 131072}{n:nat} .<n>.
  (out: !$A.arr(byte, k, 131072), pos: int pos, n: int n): [r:nat | r <= 131072] int r =
  if n <= 0 then pos else _put_spaces(out, _put_byte(out, pos, 32), n - 1)

fn _put_text {k:agz}{pos:nat | pos <= 131072}{n:nat} (out: !$A.arr(byte, k, 131072), pos: int pos, text: string n): [r:nat | r <= 131072] int r = let
  fun loop {k:agz}{n:nat}{i:nat | i <= n}{pos:nat | pos <= 131072} .<n - i>.
    (out: !$A.arr(byte, k, 131072), text: string n, size: int n, i: int i, pos: int pos): [r:nat | r <= 131072] int r =
    if i >= size then pos
    else loop(out, text, size, i + 1, _put_byte(out, pos, char2int0(string_get_at(text, i))))
in loop(out, text, g1u2i(string1_length(text)), 0, pos) end

(* the place after the leading spaces of the line that starts at a *)
fun _indent_end {l:agz}{count:nat | count <= 131072}{a:nat | a <= count} .<count - a>.
  (view: !$A.borrow(byte, l, 131072), count: int count, a: int a): [r:int | a <= r; r <= count] int r =
  if a >= count then a
  else if byte2int0($A.read<byte>(view, a)) = 32 then _indent_end(view, count, a + 1)
  else a

(* a byte other than the one at p, as a byte value that is not a newline *)
fn _other {l:agz}{p:int} (view: !$A.borrow(byte, l, 131072), p: int p): int =
  if _at(view, p) = 120 then 121 else 120

(* the place of the first at sign in [a, b), ~1 if none *)
fun _at_sign {l:agz}{count:nat | count <= 131072}{a:nat | a <= count}{b:int | a <= b; b <= count} .<b - a>.
  (view: !$A.borrow(byte, l, 131072), count: int count, a: int a, b: int b): [r:int | ~1 <= r; r <= count] int r =
  if a >= b then ~1
  else if byte2int0($A.read<byte>(view, a)) = 64 then a
  else _at_sign(view, count, a + 1, b)

(* the kinds of edit: D deleted, C last compared byte changed, I a line added after, S swapped with the next *)
(* the file with the edit of the line [a, b) of kind (c is the end of the next line), written to out: its size *)
fn _edit {l,k:agz}{count:nat | count <= 131072}{a:nat | a <= count}{b:int | a <= b; b <= count}{c:int}
  (view: !$A.borrow(byte, l, 131072), count: int count, out: !$A.arr(byte, k, 131072), kind: int, a: int a, b: int b, c: int c)
  : [r:nat | r <= 131072] int r =
  if kind = 0 then _copy(view, out, b, count, _copy(view, out, 0, a, 0))
  else if kind = 1 then let
    val sign = (if b - a > 22 then _at_sign(view, count, a, b) else ~1): [r:int | ~1 <= r; r <= count] int r
    (* a uses line: the byte before the at sign, the last one compared when its golden line is masked (pwa#375) *)
    val i = _indent_end(view, count, a)
    val uses = (sign >= 0 && (matches_at(view, count, i, "uses: ") || matches_at(view, count, i, "- uses: "))): bool
  in
    if uses then let
      val p = sign - 1
    in
      if p >= 0 then _copy(view, out, p + 1, count, _put_byte(out, _copy(view, out, 0, p, 0), _other(view, p)))
      else 0
    end
    else if b - a <= 1 then _copy(view, out, a, count, _put_byte(out, _copy(view, out, 0, a, 0), 120))
    else let
      val p = b - 2
    in _copy(view, out, p + 1, count, _put_byte(out, _copy(view, out, 0, p, 0), _other(view, p))) end
  end
  else if kind = 2 then let
    val head = _copy(view, out, 0, b, 0)
    val spaced = _put_spaces(out, head, _indent_end(view, count, a) - a)
  in _copy(view, out, b, count, _put_text(out, spaced, "continue-on-error: true\n")) end
  else _copy(view, out, c, count, _copy(view, out, a, b, _copy(view, out, b, c, _copy(view, out, 0, a, 0))))

(* the file from a with the text after the at sign of every uses line replaced, as a relock moves each pin:
   a commit in the relock spelling whose first digit is the length of the line's text up to the at sign
   (mod 10), so one action gets one pin, and two actions whose such lengths differ get two (pwa#375): the new pos *)
fun _moved {l,k:agz}{count:nat | count <= 131072}{a:nat | a <= count}{pos:nat | pos <= 131072}{fuel:nat | fuel <= 131072} .<fuel>.
  (view: !$A.borrow(byte, l, 131072), count: int count, out: !$A.arr(byte, k, 131072), a: int a, pos: int pos, fuel: int fuel)
  : [r:nat | r <= 131072] int r =
  if a >= count then pos
  else if fuel <= 0 then pos
  else let
    val b = _eol(view, count, a)
    val sign = (if b - a > 22 then _at_sign(view, count, a, b) else ~1): [r:int | ~1 <= r; r <= count] int r
    val i = _indent_end(view, count, a)
    val uses = (sign >= 0 && (matches_at(view, count, i, "uses: ") || matches_at(view, count, i, "- uses: "))): bool
  in
    if uses then let
      val lead = _copy(view, out, a, sign + 1, pos)
      val digit = _put_byte(out, lead, 48 + (sign - i) mod 10)
    in _moved(view, count, out, b, _put_text(out, digit, "bcdefabcdefabcdefabcdefabcdefabcdefabcd # repository main 0123abc\n"), fuel - 1) end
    else _moved(view, count, out, b, _copy(view, out, a, b, pos), fuel - 1)
  end

(* one class over the block [s, e) of the file: the edit of every line (kind), each of which must be refused;
   the number of mutants played, or a negative number when one is accepted (~1 minus its line index) *)
fun _class_loop {yl,gl:agz}{yc,gc:nat | yc <= 131072; gc <= 131072}{e:int | e <= yc}{a:nat | a <= yc}{fuel:nat | fuel <= 131072} .<fuel>.
  (yv: !$A.borrow(byte, yl, 131072), yc: int yc, gv: !$A.borrow(byte, gl, 131072), gc: int gc, kind: int,
   e: int e, a: int a, index: int, played: int, fuel: int fuel, which: int): int =
  if a >= e then played
  else if fuel <= 0 then played
  else let
    val b = _eol(yv, yc, a)
    val c = _eol(yv, yc, b)
    val differ = (if kind = 3 then (if b - a <> c - b then true else ~_same_in(yv, yc, a, b, b - a)) else true): bool
  in
    if b > e then played
    else if ~differ then _class_loop(yv, yc, gv, gc, kind, e, b, index + 1, played, fuel - 1, which)
    else if kind = 3 && c > e then played
    else let
      val out = $A.alloc<byte>(131072)
      val size = _edit(yv, yc, out, kind, a, b, c)
      val @(oz, ov) = $A.freeze<byte>(out)
      val accepted = _wired(ov, size, gv, gc, which)
      val () = $A.drop<byte>(oz, ov)
      val () = $A.free<byte>($A.thaw<byte>(oz))
    in
      if accepted then ~1 - index
      else _class_loop(yv, yc, gv, gc, kind, e, b, index + 1, played + 1, fuel - 1, which)
    end
  end

(* as _eol, for a place that may be outside the buffer (then the end) *)
fn _eol_safe {l:agz}{count:nat | count <= 131072}{i:int} (view: !$A.borrow(byte, l, 131072), count: int count, i: int i): [r:int | r <= count] int r =
  if i < 0 then count else if i > count then count else _eol(view, count, i)

(* the number of lines of [a, e) *)
fun _lines {l:agz}{count:nat | count <= 131072}{a:nat | a <= count}{e:int | e <= count}{fuel:nat | fuel <= 131072} .<fuel>.
  (view: !$A.borrow(byte, l, 131072), count: int count, a: int a, e: int e, fuel: int fuel, n: int): int =
  if a >= e then n
  else if fuel <= 0 then n
  else _lines(view, count, _eol(view, count, a), e, fuel - 1, n + 1)

(* every edit of one kind over the block of the real android.yml is refused; says so *)
fn _class {n:nat} (label: string n, kind: int, which: int): bool = let
  val yml = $A.alloc<byte>(131072)
  val gold = $A.alloc<byte>(131072)
  val @(yc, gc) = _load(yml, gold, which)
  val @(yf, yv) = $A.freeze<byte>(yml)
  val @(gf, gv) = $A.freeze<byte>(gold)
  val ok = (if yc < 0 then false else if gc < 0 then false else let
      val @(s, e) = _cut(yv, yc, which)
    in
      if s < 0 then false
      else let
        val played = _class_loop(yv, yc, gv, gc, kind, e, s, 0, 0, 131072, which)
        val lines = _lines(yv, yc, s, e, 131072, 0)
        val () = (if played >= 0 then println! ("class ", label, ": ", played, " mutants over ", lines, " lines of the block, each refused")
          else println! ("class ", label, ": the edit of the line with index ", ~1 - played, " was accepted"))
      in played > 0 end
    end): bool
  val () = $A.drop<byte>(yf, yv)
  val () = $A.free<byte>($A.thaw<byte>(yf))
  val () = $A.drop<byte>(gf, gv)
  val () = $A.free<byte>($A.thaw<byte>(gf))
in ok end

(* whether the file written to out (size bytes) is refused *)
fn _refused {k,gl:agz}{gc:nat | gc <= 131072}{sz:int} (out: $A.arr(byte, k, 131072), size: int sz, gv: !$A.borrow(byte, gl, 131072), gc: int gc, which: int): bool = let
  val @(oz, ov) = $A.freeze<byte>(out)
  val clipped = (if size < 0 then 0 else if size > 131072 then 131072 else size): [z:nat | z <= 131072] int z
  val accepted = _wired(ov, clipped, gv, gc, which)
  val () = $A.drop<byte>(oz, ov)
  val () = $A.free<byte>($A.thaw<byte>(oz))
in ~accepted end

(* the five cut cases of the block [s, e) of the real android.yml: whether each is refused, and says so *)
fn _cut_cases {yl,gl:agz}{yc,gc:nat | yc <= 131072; gc <= 131072}{s,e:nat | s <= e; e <= yc}
  (yv: !$A.borrow(byte, yl, 131072), yc: int yc, gv: !$A.borrow(byte, gl, 131072), gc: int gc,
   s: int s, e: int e, which: int): bool = let
  val s2 = _eol(yv, yc, s)
  val e2 = _eol(yv, yc, e)
  val cut_1 = _refused($A.alloc<byte>(131072), 0, gv, gc, which)
  val o1 = $A.alloc<byte>(131072)
  val n1 = _copy(yv, o1, s2, yc, _copy(yv, o1, 0, s, 0))
  val r1 = _refused(o1, n1, gv, gc, which)
  val o2 = $A.alloc<byte>(131072)
  val n2 = _copy(yv, o2, e2, yc, _copy(yv, o2, 0, e, 0))
  val r2 = _refused(o2, n2, gv, gc, which)
  val o3 = $A.alloc<byte>(131072)
  val n3 = _copy(yv, o3, s2, yc, _copy(yv, o3, s, s2, _copy(yv, o3, 0, s2, 0)))
  val r3 = _refused(o3, n3, gv, gc, which)
  val o4 = $A.alloc<byte>(131072)
  val n4 = _copy(yv, o4, e2, yc, _copy(yv, o4, e, e2, _copy(yv, o4, 0, e2, 0)))
  val r4 = _refused(o4, n4, gv, gc, which)
  val o5 = $A.alloc<byte>(131072)
  val n5 = _copy(yv, o5, e2, yc, _copy(yv, o5, s, s2, _copy(yv, o5, s2, e, _copy(yv, o5, e, e2, _copy(yv, o5, 0, s, 0)))))
  val r5 = _refused(o5, n5, gv, gc, which)
  val () = let val verdict = (if cut_1 && r1 && r2 && r3 && r4 && r5 then "each refused" else "one was accepted"): string in println! ("cut cases: first bounding line absent, second absent, first twice, second twice, the two in the other order: ", verdict) end
in cut_1 && r1 && r2 && r3 && r4 && r5 end

(* the cut cases and the accepted control of a block that has no pin mask: the build's
   (which 1, tests/build-wiring.txt) or the restore's (which 2, tests/restore-wiring.txt) *)
fn _plain_cut_and_control (which: int): bool = let
  val yml = $A.alloc<byte>(131072)
  val gold = $A.alloc<byte>(131072)
  val @(yc, gc) = _load(yml, gold, which)
  val @(yf, yv) = $A.freeze<byte>(yml)
  val @(gf, gv) = $A.freeze<byte>(gold)
  val ok = (if yc < 0 then false else if gc < 0 then false else let
      val @(s, e) = _cut(yv, yc, which)
    in
      if s < 0 then false
      else let
        val cut_ok = _cut_cases(yv, yc, gv, gc, s, e, which)
        val control = _wired(yv, yc, gv, gc, which)
        val () = let val verdict = (if control then "accepted" else "refused"): string in println! ("control: the unedited android.yml against the block of golden text ", which, ": ", verdict) end
        val relocked = $A.alloc<byte>(131072)
        val moved = ~_refused(relocked, _moved(yv, yc, relocked, 0, 0, 131072), gv, gc, which)
        val () = let val verdict = (if moved then "accepted" else "refused"): string in println! ("control: every pin moved, as a relock does, against the block of golden text ", which, ": ", verdict) end
      in cut_ok && control && moved end
    end): bool
  val () = $A.drop<byte>(yf, yv)
  val () = $A.free<byte>($A.thaw<byte>(yf))
  val () = $A.drop<byte>(gf, gv)
  val () = $A.free<byte>($A.thaw<byte>(gf))
in ok end

(* the five cut cases, the two mask cases and the three controls, on the real android.yml *)
fn _cut_mask_controls (): bool = let
  val yml = $A.alloc<byte>(131072)
  val gold = $A.alloc<byte>(131072)
  val @(yc, gc) = _load(yml, gold, 0)
  val @(yf, yv) = $A.freeze<byte>(yml)
  val @(gf, gv) = $A.freeze<byte>(gold)
  val ok = (if yc < 0 then false else if gc < 0 then false else let
      val @(s, e) = _cut(yv, yc, 0)
    in
      if s < 0 then false
      else let
        val cut_ok = _cut_cases(yv, yc, gv, gc, s, e, 0)
        (* the masked texts: the first byte after the at sign of each line that names the action *)
        val literal = "android-emulator-runner@"
        val f1 = find_from(yv, yc, s, literal)
        val q1 = (if f1 < 0 then ~1 else f1 + 24): [q:int | ~1 <= q; q <= 131072 + 24] int q
        val f2 = (if f1 < 0 then ~1 else if f1 + 1 > yc then ~1 else find_from(yv, yc, f1 + 1, literal)): [f:int | ~1 <= f; f <= 131072] int f
        val q2 = (if f2 < 0 then ~1 else f2 + 24): [q:int | ~1 <= q; q <= 131072 + 24] int q
        val have = (q1 >= 0 && q1 <= yc && q2 >= 0 && q2 <= yc && q1 < q2): bool
      in
        if ~have then false
        else let
          val m1 = $A.alloc<byte>(131072)
          val k1 = _copy(yv, m1, q1 + 1, yc, _put_byte(m1, _copy(yv, m1, 0, q1, 0), _other(yv, q1)))
          val mr1 = _refused(m1, k1, gv, gc, 0)
          val m2 = $A.alloc<byte>(131072)
          val k2 = _copy(yv, m2, q2 + 1, yc, _put_byte(m2, _copy(yv, m2, 0, q2, 0), _other(yv, q2)))
          val mr2 = _refused(m2, k2, gv, gc, 0)
          val () = let val verdict = (if mr1 && mr2 then "each refused" else "one was accepted"): string in println! ("mask cases: the text after the at sign changed on the first line alone, on the second line alone: ", verdict) end
          val l1 = _eol_safe(yv, yc, q1) - 1
          val l2 = _eol_safe(yv, yc, q2) - 1
          val same_file = _wired(yv, yc, gv, gc, 0)
          (* controls: the two texts replaced by one text, in the two spellings *)
          val c1 = $A.alloc<byte>(131072)
          val t1 = "0123456789012345678901234567890123456789 # v9.9.9"
          val z1 = _copy(yv, c1, l2, yc, _put_text(c1, _copy(yv, c1, l1, q2, _put_text(c1, _copy(yv, c1, 0, q1, 0), t1)), t1))
          val c1_accepted = ~_refused(c1, z1, gv, gc, 0)
          val c2 = $A.alloc<byte>(131072)
          val t2 = "abcdefabcdefabcdefabcdefabcdefabcdefabcd # repository main 0123abc"
          val z2 = _copy(yv, c2, l2, yc, _put_text(c2, _copy(yv, c2, l1, q2, _put_text(c2, _copy(yv, c2, 0, q1, 0), t2)), t2))
          val c2_accepted = ~_refused(c2, z2, gv, gc, 0)
          val () = let val verdict = (if same_file && c1_accepted && c2_accepted then "each accepted" else "one was refused"): string in println! ("controls: the unedited file, both texts replaced in the Dependabot spelling, both in the relock spelling: ", verdict) end
        in cut_ok && mr1 && mr2 && same_file && c1_accepted && c2_accepted end
      end
    end): bool
  val () = $A.drop<byte>(yf, yv)
  val () = $A.free<byte>($A.thaw<byte>(yf))
  val () = $A.drop<byte>(gf, gv)
  val () = $A.free<byte>($A.thaw<byte>(gf))
in ok end

(* ============================================================
   The flow of android.yml's steps
   ============================================================ *)

(* The steps in android.yml's order: attempt 1, the decision with attempt 1's outcome, the second attempt
   when the decision printed again=true. The status of the job: the decision's when it failed, else the last
   attempt's. It is 99, and the case fails, when the wiring check refuses the real android.yml *)
fn _flow {n:nat | n < 100} (name: string n): int =
  if ~_real_wired(0) then 99
  else let
    val first = _in_case(name, "bin/action", _no_arguments(), _no_arguments())
    val result = (if first = 0 then _decide(name, "success", "1", "2", "again=true", true)
      else _decide(name, "failure", "1", "2", "again=true", true)): @(int, bool)
    val @(decision, again) = result
  in
    if decision <> 0 then decision
    else if again then _in_case(name, "bin/action", _no_arguments(), _no_arguments())
    else first
  end

(* ============================================================
   build-again (bats-lang/pwa#276; area keyword android-gradle-retry)
   ============================================================ *)

(* A fresh directory for a case: the tool and the build stand-in in its bin (as the build
   script, bin/build) and the stand-in as project/gradlew, and Gradle's caches under home:
   a metadata cache (home/.gradle/caches/modules-2/metadata-2.107/x) and a downloaded file
   (files-2.1/kept.jar), a byte each *)
fn _build_fresh {n:nat | n < 100} (name: string n): void = let
  val _ = run_program("rm", _three(arg_text("-rf"), arg_text("--"), _case_arg(name)), _no_arguments())
  val _ = run_program("mkdir", $L.list_vt_cons(arg_text("-p"), $L.list_vt_cons(arg_text("--"),
    $L.list_vt_cons(arg_of(_case_path(name, "bin")), $L.list_vt_cons(arg_of(_case_path(name, "project")),
    $L.list_vt_cons(arg_of(_case_path(name, "home/.gradle/caches/modules-2/metadata-2.107")),
    $L.list_vt_cons(arg_of(_case_path(name, "home/.gradle/caches/modules-2/files-2.1")), $L.list_vt_nil())))))),
    _no_arguments())
  val _ = run_program("cp", _two(arg_text("dist/debug/android-sdk-pins"), arg_of(_case_path(name, "bin/android-sdk-pins"))), _no_arguments())
  val _ = run_program("cp", _two(arg_text("dist/debug/build_stand_in"), arg_of(_case_path(name, "bin/build"))), _no_arguments())
  val _ = run_program("cp", _two(arg_text("dist/debug/build_stand_in"), arg_of(_case_path(name, "project/gradlew"))), _no_arguments())
  val _ = append_x(_case_path(name, "home/.gradle/caches/modules-2/metadata-2.107/x"))
  val _ = append_x(_case_path(name, "home/.gradle/caches/modules-2/files-2.1/kept.jar"))
in () end

(* build-again in the case's directory (env -C), HOME and GRADLE_PROJECT as the job has them, no
   pause, PATH starting at its bin, over bin/build with the argument, and the log the file log:
   the tool's status; its stdout and stderr are the files stdout and stderr of the case *)
fn _build_again_in {n,a:nat | n < 100; a < 100} (name: string n, argument: string a): int = let
  val argv = $L.list_vt_cons(arg_text("-C"), $L.list_vt_cons(_case_arg(name),
    $L.list_vt_cons(arg_text("bin/android-sdk-pins"), $L.list_vt_cons(arg_text("build-again"),
    $L.list_vt_cons(arg_text("log"), $L.list_vt_cons(arg_text("bin/build"), _one(arg_text(argument))))))))
  val extra = $L.list_vt_cons(_assign("HOME", "home"), _three(_assign("GRADLE_PROJECT", "project"),
    _assign("ANDROID_BUILD_PAUSE_S", "0"), arg_text("PATH=bin:/usr/bin:/bin")))
in run_into("env", argv, extra, _case_path(name, "stdout"), _case_path(name, "stderr")) end

(* where the literal is in the file of the case, ~1 when it is not or the file cannot be read *)
fn _place_in {n,f,l:nat | n < 100; f < 200; l < 400} (name: string n, file: string f, literal: string l): int = let
  val buffer = $A.alloc<byte>(131072)
  val size = read_into(_case_path(name, file), buffer)
  val @(frozen, view) = $A.freeze<byte>(buffer)
  val place = (if size < 0 then ~1 else find_from(view, size, 0, literal)): int
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in place end

(* how many times the literal is in the file of the case, ~1 when the file cannot be read *)
fn _times_in {n,f,l:nat | n < 100; f < 200; l < 400} (name: string n, file: string f, literal: string l): int = let
  fun count {k:agz}{size:nat | size <= 131072}{at:nat | at <= size}{literal_size:nat}{fuel:nat} .<fuel>.
    (view: !$A.borrow(byte, k, 131072), size: int size, at: int at, literal: string literal_size,
     fuel: int fuel, n: int): int =
    if fuel <= 0 then n
    else if at >= size then n
    else let
      val place = find_from(view, size, at, literal)
    in
      if place < 0 then n
      else if place + 1 > size then n
      else count(view, size, place + 1, literal, fuel - 1, n + 1)
    end
  val buffer = $A.alloc<byte>(131072)
  val size = read_into(_case_path(name, file), buffer)
  val @(frozen, view) = $A.freeze<byte>(buffer)
  val times = (if size < 0 then ~1 else count(view, size, 0, literal, 131072, 0)): int
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in times end

(* a failure to resolve what Gradle printed on a repository's silence *)
#define NOT_FOUND "> Could not find org.jetbrains.kotlin:kotlin-stdlib:2.2.0."

$UNITTEST.run begin

(* the first attempt fails resolving, the second passes: the tool passes, says the first attempt on stdout
   as a warning, stops Gradle, removes the metadata cache and keeps the downloaded file; the log holds the
   not-found line, then BUILD SUCCESSFUL *)
fn test_build_flaky (): bool = let
  val () = _build_fresh("build-flaky")
  val status = _build_again_in("build-flaky", "1")
  val warning = _place_in("build-flaky", "stdout",
    "::warning::android-sdk-pins: build attempt 1 of 3 failed resolving a dependency: running attempt 2 of 3 in 0 s\n")
  val not_found = _place_in("build-flaky", "log", NOT_FOUND)
  val success = _place_in("build-flaky", "log", "BUILD SUCCESSFUL")
in status = 0 && warning >= 0
  && _times_in("build-flaky", "stderr", "build attempt 2 of 3 passed") = 1
  && size_of(_case_path("build-flaky", "project/gradlew-calls")) = 6
  && _place_in("build-flaky", "project/gradlew-calls", "--stop") = 0
  && size_of(_case_path("build-flaky", "home/.gradle/caches/modules-2/metadata-2.107/x")) = 0
  && size_of(_case_path("build-flaky", "home/.gradle/caches/modules-2/files-2.1/kept.jar")) = 1
  && size_of(_case_path("build-flaky", "build-count")) = 2
  && not_found >= 0 && success > not_found
  && _times_in("build-flaky", "log", NOT_FOUND) = 1 end

(* a failure that is not a resolution is not run again: one attempt, no Gradle stop, the cache stays *)
fn test_build_other_failure (): bool = let
  val () = _build_fresh("build-other-failure")
  val status = _build_again_in("build-other-failure", "other")
in status = 1
  && size_of(_case_path("build-other-failure", "project/gradlew-calls")) = 0
  && size_of(_case_path("build-other-failure", "home/.gradle/caches/modules-2/metadata-2.107/x")) = 1
  && size_of(_case_path("build-other-failure", "build-count")) = 1
  && _times_in("build-other-failure", "stderr", "build attempt 1 of 3 failed, not resolving a dependency: not run again") = 1
  && _times_in("build-other-failure", "log", "error: compilation failed") = 1 end

(* a resolution failure every time: three attempts in all, then the tool's exit 1 *)
fn test_build_always (): bool = let
  val () = _build_fresh("build-always")
  val status = _build_again_in("build-always", "9")
in status = 1
  && size_of(_case_path("build-always", "build-count")) = 3
  && _times_in("build-always", "log", NOT_FOUND) = 3
  && _times_in("build-always", "stdout", "::warning::android-sdk-pins: build attempt") = 2
  && _times_in("build-always", "stderr", "build attempt 3 of 3 failed resolving a dependency, and no attempt is left") = 1 end

(* a pass at once: one attempt, nothing stopped, nothing removed *)
fn test_build_at_once (): bool = let
  val () = _build_fresh("build-at-once")
  val status = _build_again_in("build-at-once", "0")
in status = 0
  && size_of(_case_path("build-at-once", "project/gradlew-calls")) = 0
  && size_of(_case_path("build-at-once", "home/.gradle/caches/modules-2/metadata-2.107/x")) = 1
  && size_of(_case_path("build-at-once", "build-count")) = 1
  && _times_in("build-at-once", "stderr", "build attempt 1 of 3 passed") = 1 end

(* no program: the usage, exit 2 *)
fn test_build_usage (): bool = let
  val () = _build_fresh("build-usage")
  val argv = $L.list_vt_cons(arg_text("-C"), $L.list_vt_cons(_case_arg("build-usage"),
    $L.list_vt_cons(arg_text("bin/android-sdk-pins"), $L.list_vt_cons(arg_text("build-again"),
    _one(arg_text("log"))))))
  val extra = $L.list_vt_cons(_assign("GRADLE_PROJECT", "project"), _one(arg_text("PATH=bin:/usr/bin:/bin")))
  val status = run_into("env", argv, extra, _case_path("build-usage", "stdout"), _case_path("build-usage", "stderr"))
in status = 2 && _times_in("build-usage", "stderr", "usage: android-sdk-pins build-again LOG PROGRAM") = 1 end

(* the stdout and the stderr of one attempt are both in the log *)
fn test_build_merged (): bool = let
  val () = _build_fresh("build-merged")
  val status = _build_again_in("build-merged", "0")
in status = 0
  && _times_in("build-merged", "log", "a line of the build on stderr") = 1
  && _times_in("build-merged", "log", "a line of the build on stdout") = 1
  && _times_in("build-merged", "stdout", "a line of the build on stderr") = 1 end

(* a cut-short manifest on the first call: two attempts, a pass *)
fn test_cut_then_whole (): bool = let
  val () = _fresh("cut-then-whole", 1, false)
  val status = _flow("cut-then-whole")
in status = 0 && size_of(_case_path("cut-then-whole", "calls")) = 2 end

(* the generated cases: every edit of every line of the block, by kind *)
fn test_edit_deleted_line_refused (): bool = _class("D", 0, 0)
fn test_edit_changed_line_refused (): bool = _class("C", 1, 0)
fn test_edit_added_line_refused (): bool = _class("I", 2, 0)
fn test_edit_swapped_lines_refused (): bool = _class("S", 3, 0)
fn test_cut_mask_and_controls (): bool = _cut_mask_controls()

(* the walk over two texts written whole: the block is all of the file *)
fn _walk_texts {a,b:nat} (file: string a, golden: string b): bool = let
  val y = $A.alloc<byte>(131072)
  val yc = _put_text(y, 0, file)
  val g = $A.alloc<byte>(131072)
  val gc = _put_text(g, 0, golden)
  val @(yf, yv) = $A.freeze<byte>(y)
  val @(gf, gv) = $A.freeze<byte>(g)
  val ok = _walk(yv, yc, yc, gv, gc, 0, 0, 131072, 0, 0, _pins(gv, gc, 0, 131072, 0))
  val () = $A.drop<byte>(yf, yv)
  val () = $A.free<byte>($A.thaw<byte>(yf))
  val () = $A.drop<byte>(gf, gv)
  val () = $A.free<byte>($A.thaw<byte>(gf))
in ok end

(* two masked lines of an action that is not the first masked line's carry one text (pwa#375) *)
fn test_mask_later_action_one_text (): bool = let
  val golden = "      uses: first/action@PIN\n      uses: later/action@PIN\n      run: true\n      uses: later/action@PIN\n"
  val same = _walk_texts("      uses: first/action@1 # v1\n      uses: later/action@2 # v2\n      run: true\n      uses: later/action@2 # v2\n", golden)
  val differ = _walk_texts("      uses: first/action@1 # v1\n      uses: later/action@2 # v2\n      run: true\n      uses: later/action@3 # v3\n", golden)
  val () = println! ("later action: one text accepted: ", same, "; two texts refused: ", ~differ)
in same && ~differ end

(* the same for the build's block (tests/build-wiring.txt): the build step and the lines to the
   next step's name line, which call build-again *)
fn test_build_edit_deleted_line_refused (): bool = _class("build D", 0, 1)
fn test_build_edit_changed_line_refused (): bool = _class("build C", 1, 1)
fn test_build_edit_added_line_refused (): bool = _class("build I", 2, 1)
fn test_build_edit_swapped_lines_refused (): bool = _class("build S", 3, 1)
fn test_build_cut_and_control (): bool = _plain_cut_and_control(1)

(* and for the restore step's restore-keys (tests/restore-wiring.txt, bats-lang/pwa#296; area
   restore-keys): the prefix lines of the month and then of the os, from the restore-keys line to
   the name line of "Configure Gradle". A deleted, changed, added or swapped line is refused, so is
   a key line with another prefix (the changed-byte case) and a missing or repeated bounding line *)
fn test_restore_edit_deleted_line_refused (): bool = _class("restore D", 0, 2)
fn test_restore_edit_changed_line_refused (): bool = _class("restore C", 1, 2)
fn test_restore_edit_added_line_refused (): bool = _class("restore I", 2, 2)
fn test_restore_edit_swapped_lines_refused (): bool = _class("restore S", 3, 2)
fn test_restore_cut_and_control (): bool = _plain_cut_and_control(2)

(* and for the Node installation of build-android (bats-lang/pwa#298; area node-cache): the restore
   (tests/node-restore-wiring.txt, which 3), from the step that names the version to the JDK's
   comment, so the restore comes before setup-node and keeps the key of the version, and the save
   (tests/node-save-wiring.txt, which 4), the last step of the job, saved only on a miss *)
fn test_node_restore_edit_deleted_line_refused (): bool = _class("node restore D", 0, 3)
fn test_node_restore_edit_changed_line_refused (): bool = _class("node restore C", 1, 3)
fn test_node_restore_edit_added_line_refused (): bool = _class("node restore I", 2, 3)
fn test_node_restore_edit_swapped_lines_refused (): bool = _class("node restore S", 3, 3)
fn test_node_restore_cut_and_control (): bool = _plain_cut_and_control(3)
fn test_node_save_edit_deleted_line_refused (): bool = _class("node save D", 0, 4)
fn test_node_save_edit_changed_line_refused (): bool = _class("node save C", 1, 4)
fn test_node_save_edit_added_line_refused (): bool = _class("node save I", 2, 4)
fn test_node_save_edit_swapped_lines_refused (): bool = _class("node save S", 3, 4)
fn test_node_save_cut_and_control (): bool = _plain_cut_and_control(4)

(* and for the Node installation of the e2e-setup action (bats-lang/pwa#300; area node-cache), whose file is
   .github/actions/e2e-setup/action.yml: the restore (tests/e2e-node-restore-wiring.txt, which 5), from the step
   that names the version through setup-node, and the save (tests/e2e-node-save-wiring.txt, which 6), the last
   step of the action, saved only on a miss; a restore moved after setup-node or a save that runs on a hit or
   is not last is refused by the same walk *)
fn test_e2e_node_restore_edit_deleted_line_refused (): bool = _class("e2e node restore D", 0, 5)
fn test_e2e_node_restore_edit_changed_line_refused (): bool = _class("e2e node restore C", 1, 5)
fn test_e2e_node_restore_edit_added_line_refused (): bool = _class("e2e node restore I", 2, 5)
fn test_e2e_node_restore_edit_swapped_lines_refused (): bool = _class("e2e node restore S", 3, 5)
fn test_e2e_node_restore_cut_and_control (): bool = _plain_cut_and_control(5)
fn test_e2e_node_save_edit_deleted_line_refused (): bool = _class("e2e node save D", 0, 6)
fn test_e2e_node_save_edit_changed_line_refused (): bool = _class("e2e node save C", 1, 6)
fn test_e2e_node_save_edit_added_line_refused (): bool = _class("e2e node save I", 2, 6)
fn test_e2e_node_save_edit_swapped_lines_refused (): bool = _class("e2e node save S", 3, 6)
fn test_e2e_node_save_cut_and_control (): bool = _plain_cut_and_control(6)

(* a failure of the test after the emulator started is the job's failure and not run again *)
fn test_test_failure_not_run_again (): bool = let
  val () = _fresh("test-fails", 0, true)
  val status = _flow("test-fails")
in status = 1 && size_of(_case_path("test-fails", "calls")) = 1 end

(* the install fails on both attempts: two attempts, a failure *)
fn test_always_cut_fails (): bool = let
  val () = _fresh("always-cut", 2, false)
  val status = _flow("always-cut")
in status = 1 && size_of(_case_path("always-cut", "calls")) = 2 end

(* the decision on every input: the outcome (success, failure, another, none), the marker
   (there or not), the attempt (1 of 2, 2 of 2, 1 of 1) and the argument *)
fn _says {n:nat | n < 100}{o,l:nat | o < 100; l < 100}
  (name: string n, marker: bool, outcome: string o, attempt: string 1, attempts: string 1, status: int, line: string l): bool = let
  val () = _fresh(name, 0, false)
  val () = (if marker then let val _ = append_x(_case_path(name, "emulator-installed")) in () end else ())
  val @(code, said) = _decide(name, outcome, attempt, attempts, line, true)
in code = status && said end

fn test_decide_passed (): bool =
  _says("decide-passed", false, "success", "1", "2", 0, "again=false")
  && _says("decide-passed-marker", true, "success", "1", "2", 0, "again=false")

fn test_decide_retry (): bool =
  _says("decide-retry", false, "failure", "1", "2", 0, "again=true")

fn test_decide_test_verdict (): bool =
  _says("decide-verdict", true, "failure", "1", "2", 1, "again=false")

fn test_decide_no_attempt_left (): bool =
  _says("decide-last", false, "failure", "2", "2", 1, "again=false")
  && _says("decide-single", false, "failure", "1", "1", 1, "again=false")

fn test_decide_other_outcomes (): bool =
  _says("decide-cancelled", false, "cancelled", "1", "2", 1, "again=false")
  && _says("decide-skipped", false, "skipped", "1", "2", 1, "again=false")
  && _says("decide-empty", false, "", "1", "2", 1, "again=false")

fn test_decide_needs_marker_argument (): bool = let
  val () = _fresh("decide-usage", 0, false)
  val @(code, said) = _decide("decide-usage", "failure", "1", "2", "again=true", false)
in code = 2 && ~said end

end
