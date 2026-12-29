(* test_run -- gen-pwa test: runs an app's Playwright suite against its
   built PWA (bats-lang/pwa#82). Tooling for the app's tests: nothing
   here is part of what pwa generates or of what the app runs.

   gen-pwa test [--timings <dir>] [--evidence <dir>] [-- <playwright args>]

   1. A slot of the machine's lock: flock on one of PWA_TEST_SLOTS
      (default 1) files in PWA_TEST_LOCK_DIR (default ~/.cache/pwa-test),
      said when the run waits for one. The kernel releases it when the
      run ends, however it ends, and what the run starts inherits it.
      A run that cannot take one is refused, said, and runs nothing
      (bats-lang/pwa#155: flock(1) also stops on an open failure).
   2. The browsers' location (PLAYWRIGHT_BROWSERS_PATH, else Playwright's
      default) must hold the headless Chromium the project's Playwright
      expects: chromium_headless_shell-<revision> in playwright-core's
      browsers.json, which is what a headless run of browserName chromium
      launches (Playwright's default; a headed run launches chromium-
      <revision>, a channel another build). That is the whole of the
      check: a headed run's Chromium, a channel, another browser, and
      ffmpeg (video recording only) are not checked, and Playwright
      reports a missing one when a test launches it. Nothing is
      downloaded, and a missing or older one is said with both revisions.
   3. The workers: the cores divided by the slots, at least 1 (measured,
      bats-lang/pwa#364, keyword: workers measured).
   4. The tests tagged @serial run alone on one worker, then the others
      on those workers; a --grep or --workers of the caller's makes it
      one run, as given.
   5. Each Playwright run is started by a keeper (node -e: Bats has no
      sockets) that serves dist/pwa on 127.0.0.1 at a port the kernel
      picks, hands Playwright PWA_TEST_BASE_URL, and stops Playwright's
      process group, and itself with its server, when its stdin (a pipe
      from this process) closes: when gen-pwa ends, however it ends.
   6. --timings <dir> adds Playwright's JSON reporter to each run, into
      <dir>/serial.json and <dir>/parallel.json.

   PWA_TEST_PLAYWRIGHT names the Playwright to run (default the
   project's node_modules/.bin/playwright). *)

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

staload EW = "./e2e_waits.sats"

(* ============================================================
   Builders and arguments
   ============================================================ *)

fn _put (out: !$B.builder_v >> $B.builder_v, v: int): void =
  if $B.length(out) < 524288 then $B.put_char(out, $AR.low_byte(v)) else ()

fn _bput {sn:nat} (out: !$B.builder_v >> $B.builder_v, s: string sn): void = let
  fun loop {sl:nat}{i:nat | i <= sl} .<sl - i>.
    (out: !$B.builder_v >> $B.builder_v, s: string sl, n: int sl, i: int i): void =
    if i >= n then ()
    else let
      val () = _put(out, char2int0(string_get_at(s, i)))
    in loop(out, s, n, i + 1) end
in loop(out, s, g1u2i(string1_length(s)), 0) end

(* v >= 0 in decimal *)
fun _put_int {v:nat} .<v>. (out: !$B.builder_v >> $B.builder_v, v: int v): void =
  if v < 10 then _put(out, 48 + v)
  else let
    val () = _put_int(out, v / 10)
  in _put(out, 48 + (v - (v / 10) * 10)) end

fn _put_nat (out: !$B.builder_v >> $B.builder_v, v: int): void = let
  val v1 = g1ofg0(v)
in if v1 >= 0 then _put_int(out, v1) else _put(out, 48) end

(* b[i, k) appended to out *)
fun _put_range {l:agz}{n:pos}{i:nat} .<max(n - i, 0)>.
  (b: !$A.borrow(byte, l, n), i: int i, k: int, n: int n, out: !$B.builder_v >> $B.builder_v): void =
  if i >= k then ()
  else if i >= n then ()
  else let
    val () = _put(out, byte2int0($A.read<byte>(b, i)))
  in _put_range(b, i + 1, k, n, out) end

fn _nat (x: int): [n:nat] int n = let
  val y = g1ofg0(x)
in if y >= 0 then y else 0 end

fn _arg (b: $B.builder_v): $P.arg_entry = let
  val @(a, k) = $B.to_arr(b)
in @(a, k) end

fn _arg_s {sn:nat} (s: string sn): $P.arg_entry = let
  var b : $B.builder_v = $B.create()
  val () = _bput(b, s)
in _arg(b) end

fun _rev {n:nat} .<n>.
  (xs: $L.list_vt($P.arg_entry, n), acc: $L.listv($P.arg_entry)): $L.listv($P.arg_entry) =
  case+ xs of
  | ~$L.list_vt_nil() => acc
  | ~$L.list_vt_cons(x, tl) => _rev(tl, $L.list_vt_cons(x, acc))

(* b's bytes to stderr; b consumed *)
fn _say (b: $B.builder_v): void = let
  val @(a, k) = $B.to_arr(b)
  val @(fz, bv) = $A.freeze<byte>(a)
  fun loop {l:agz}{i:nat} .<max(524288 - i, 0)>.
    (bv: !$A.borrow(byte, l, 524288), i: int i, k: int): void =
    if i >= k then ()
    else if i >= 524288 then ()
    else let
      val () = prerr_char(int2char0(byte2int0($A.read<byte>(bv, i))))
    in loop(bv, i + 1, k) end
  val () = loop(bv, 0, k)
  val () = $A.drop<byte>(fz, bv)
in $A.free<byte>($A.thaw<byte>(fz)) end

(* ============================================================
   The environment, the arguments, and sh
   ============================================================ *)

fun _fill {sn:nat}{l:agz}{i:nat | i <= sn} .<sn - i>.
  (a: !$A.arr(byte, l, sn), s: string sn, n: int sn, i: int i): void =
  if i >= n then ()
  else let
    val () = $A.set<byte>(a, i, int2byte0(char2int0(string_get_at(s, i))))
  in _fill(a, s, n, i + 1) end

(* The variable name's value, cut at `most` bytes, appended to out: whether
   it is set and not empty *)
fn _env_most {sn:pos | sn < 1048576}{most:pos | most <= 1048576}
  (name: string sn, most: int most, out: !$B.builder_v >> $B.builder_v): bool = let
  val n = g1u2i(string1_length(name))
  val a = $A.alloc<byte>(n)
  val () = _fill(a, name, n, 0)
  val @(fz_a, bv_a) = $A.freeze<byte>(a)
  val buf = $A.alloc<byte>(most)
  val got = $E.get(bv_a, n, buf, most)
  val () = $A.drop<byte>(fz_a, bv_a)
  val () = $A.free<byte>($A.thaw<byte>(fz_a))
  val k = (case+ got of | ~$R.some(k) => k | ~$R.none() => 0): int
  val @(fz_b, bv_b) = $A.freeze<byte>(buf)
  val () = _put_range(bv_b, 0, k, most, out)
  val () = $A.drop<byte>(fz_b, bv_b)
  val () = $A.free<byte>($A.thaw<byte>(fz_b))
in k > 0 end

fn _env {sn:pos | sn < 1048576} (name: string sn, out: !$B.builder_v >> $B.builder_v): bool =
  _env_most(name, 4096, out)

(* The process's arguments, NUL-separated, into buf: their length *)
fn _args {l:agz} (buf: !$A.arr(byte, l, 4096)): int =
  case+ $E.args_read(buf, 4096) of
  | ~$R.some(k) => k
  | ~$R.none() => 0

(* Where the argument starting at i ends (its NUL), within k *)
fun _arg_end {l:agz}{i:nat} .<max(4096 - i, 0)>.
  (b: !$A.borrow(byte, l, 4096), i: int i, k: int): int =
  if i >= k then k
  else if i >= 4096 then i
  else if byte2int0($A.read<byte>(b, i)) = 0 then i
  else _arg_end(b, i + 1, k)

(* Whether b[s, e) is exactly s2 (whole: true), or starts with it *)
fn _is {sn:nat}{l:agz} (b: !$A.borrow(byte, l, 4096), s: int, e: int, lit: string sn, whole: bool): bool = let
  val n = g1u2i(string1_length(lit))
  fun loop {sl:nat}{j:nat | j <= sl} .<sl - j>.
    (b: !$A.borrow(byte, l, 4096), s: int, e: int, lit: string sl, n: int sl, j: int j): bool =
    if j >= n then true
    else let
      val at = g1ofg0(s + j)
    in
      if at < 0 then false
      else if at >= 4096 then false
      else if s + j >= e then false
      else if byte2int0($A.read<byte>(b, at)) <> char2int0(string_get_at(lit, j)) then false
      else loop(b, s, e, lit, n, j + 1)
    end
in
  if whole then (e - s = n && loop(b, s, e, lit, n, 0))
  else (e - s >= n && loop(b, s, e, lit, n, 0))
end

(* b[i, k) up to its first newline appended to out *)
fun _put_line {l:agz}{i:nat} .<max(4096 - i, 0)>.
  (b: !$A.borrow(byte, l, 4096), i: int i, k: int, out: !$B.builder_v >> $B.builder_v): void =
  if i >= k then ()
  else if i >= 4096 then ()
  else let
    val c = byte2int0($A.read<byte>(b, i))
  in
    if c = 10 then ()
    else let val () = _put(out, c) in _put_line(b, i + 1, k, out) end
  end

(* The program (looked up on PATH) run with argv: the first line of its
   stdout appended to out, and its status (-1 when it could not be run).
   What it writes to stderr is shown. *)
fn _first_line {pn:nat | pn < 524288}
  (program: string pn, argv: $L.listv($P.arg_entry), out: !$B.builder_v >> $B.builder_v): int = let
  val @(nul_x | x) = $P.path_of_string_proved(program)
  val @(fz_x, bv_x) = $A.barr_freeze(x)
  val buf = $A.alloc<byte>(4096)
  val rc = (case+ $P.spawn_inherit_env_proved(nul_x | bv_x, argv, $P.dev_null(), $P.pipe_new(), $P.inherit()) of
    | ~$R.ok(sp) => let
        val+ ~$P.spawn_pipes_mk(child, sin_p, sout_p, serr_p) = sp
        val () = $P.pipe_end_close(sin_p)
        val () = $P.pipe_end_close(serr_p)
        val+ ~$P.pipe_fd(out_fd) = sout_p
        val k = (case+ $F.file_read(out_fd, buf, 4096) of
          | ~$R.ok(n) => n | ~$R.err(_) => 0): int
        val () = $R.discard<int><$F.io_error>($F.file_close(out_fd))
        val ec = (case+ $P.child_wait_outcome(child) of | ~$P.child_exited(n) => n | ~$P.child_signaled(_) => ~1 | ~$P.child_wait_failed(_) => ~1 | ~$P.child_wait_unexpected(_) => ~1): int
        val @(fz_b, bv_b) = $A.freeze<byte>(buf)
        val () = _put_line(bv_b, 0, k, out)
        val () = $A.drop<byte>(fz_b, bv_b)
        val () = $A.free<byte>($A.thaw<byte>(fz_b))
      in ec end
    | ~$R.err(_) => let
        val () = $A.free<byte>(buf)
      in ~1 end): int
  val () = $A.cborrow_drop(fz_x, bv_x)
  val () = $A.barr_free($A.barr_thaw(fz_x))
in rc end

(* sh -c script with args as $1, $2, ...: as _first_line *)
fn _sh {sn:nat}
  (script: string sn, args: $L.listv($P.arg_entry), out: !$B.builder_v >> $B.builder_v): int =
  _first_line("sh", $L.list_vt_cons(_arg_s("sh"), $L.list_vt_cons(_arg_s("-c"),
    $L.list_vt_cons(_arg_s(script), $L.list_vt_cons(_arg_s("sh"), args)))), out)

(* The number b starts with, or ~1 when it starts with none *)
fn _number_of (b: $B.builder_v): int = let
  val @(a, k) = $B.to_arr(b)
  val @(fz, bv) = $A.freeze<byte>(a)
  fun loop {l:agz}{i:nat} .<max(524288 - i, 0)>.
    (bv: !$A.borrow(byte, l, 524288), i: int i, k: int, acc: int): int =
    if i >= k then acc
    else if i >= 524288 then acc
    else let
      val c = byte2int0($A.read<byte>(bv, i))
    in
      if c >= 48 && c <= 57 then
        (if acc > 100000 then acc
         else let
           val base = (if acc < 0 then 0 else acc): int
         in loop(bv, i + 1, k, base * 10 + (c - 48)) end)
      else acc
    end
  val r = loop(bv, 0, k, ~1)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in r end

(* ============================================================
   1. The machine's lock
   ============================================================ *)

(* PWA_TEST_SLOTS, 1 to 64: how many runs the machine takes at once *)
fn _slots (): int = let
  var b : $B.builder_v = $B.create()
  val set = _env("PWA_TEST_SLOTS", b)
  val n = _number_of(b)
in if ~set then 1 else if n < 1 then 1 else if n > 64 then 64 else n end

(* The lock's directory appended to out: PWA_TEST_LOCK_DIR, else
   ~/.cache/pwa-test *)
fn _lock_dir (out: !$B.builder_v >> $B.builder_v): void = let
  var d : $B.builder_v = $B.create()
  val set = _env("PWA_TEST_LOCK_DIR", d)
  val @(a, k) = $B.to_arr(d)
  val @(fz, bv) = $A.freeze<byte>(a)
  val () = _put_range(bv, 0, k, 524288, out)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
  var h : $B.builder_v = $B.create()
  val home = (if set then false else _env("HOME", h)): bool
  val @(ha, hk) = $B.to_arr(h)
  val @(fz_h, bv_h) = $A.freeze<byte>(ha)
  val () = _put_range(bv_h, 0, (if home then hk else 0), 524288, out)
  val () = $A.drop<byte>(fz_h, bv_h)
  val () = $A.free<byte>($A.thaw<byte>(fz_h))
in if set then _bput(out, "") else _bput(out, "/.cache/pwa-test") end

(* A slot of the lock, or why the run is refused without one (pwa#155) *)
datavtype slot =
  | SlotHeld of $F.fd
  | NoLockDir        (* the lock's directory cannot be made *)
  | NoLockFile       (* a slot's file cannot be opened *)
  | LockUnsupported  (* its file system has no locks *)

(* What trying slot i without waiting found *)
datavtype try_found =
  | Taken of $F.fd
  | Busy
  | Unopenable   (* the slot's file cannot be opened *)
  | Unlockable   (* it opens, but cannot be locked *)

fn _slot_open (i: int): $R.result($F.fd, $F.io_error) = let
  var p : $B.builder_v = $B.create()
  val () = _lock_dir(p)
  val () = _bput(p, "/slot-")
  val () = _put_nat(p, i)
  val () = _bput(p, ".lock")
  val () = _put(p, 0)
  val @(pa, _) = $B.to_arr(p)
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  val r = $F.file_open(bv_p, 524288, $F.ReadWrite(), $F.CreateOrOpen(), 420)
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
in r end

fn _slot_try (i: int, wait: $F.lock_wait): try_found =
  case+ _slot_open(i) of
  | ~$R.err(_) => Unopenable()
  | ~$R.ok(fd) =>
    (case+ $F.fd_lock(fd, $F.LockExclusive(), wait) of
    | ~$R.ok(_) => Taken(fd)
    | ~$R.err(e) => let
        val busy = (case+ e of $F.WouldBlock() => true | _ => false): bool
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      in if busy then Busy() else Unlockable() end)

(* The first free slot of i to n - 1, without waiting *)
fun _slot_free {i,n:nat} .<max(n - i, 0)>. (i: int i, n: int n): try_found =
  if i >= n then Busy()
  else (case+ _slot_try(i, $F.LockFailsAtOnce()) of
    | ~Taken(fd) => Taken(fd)
    | ~Busy() => _slot_free(i + 1, n)
    | ~Unopenable() => Unopenable()
    | ~Unlockable() => Unlockable())

(* A run that waits for a slot used to block on slot 0: flock(2) waits on
   one file only, so with a free slot beside it the run waited for the
   wrong one. It polls now: a pass tries every slot without waiting, then
   sleeps a second (POSIX sleep takes whole seconds), and passes go on
   until one takes a slot. The passes are counted, which gives the
   recursion its termination metric: after SLOT_PASSES_MAX passes (a day)
   the run waits on slot 0 as before, and so does a run whose sleep cannot
   be started. Decided by research (bats-lang/pwa#84): flock(1) has no
   wait on several files either, and its users poll `flock -n` over them
   with a sleep between passes; GNU make's jobserver keeps its tokens in
   one pipe, not in per-slot lock files, so it is no model here; bats's
   BATS_SLOTS still blocks on slot 0 and says so (bats-lang/bats, helpers),
   which is left to a change of its own. *)
fn _slot_blocking (): slot =
  case+ _slot_try(0, $F.LockWaits()) of
  | ~Taken(fd) => SlotHeld(fd)
  | ~Busy() => LockUnsupported()
  | ~Unopenable() => NoLockFile()
  | ~Unlockable() => LockUnsupported()

(* sleep 1 ran and returned 0 *)
fn _pass_pause (): bool = let
  var ignored : $B.builder_v = $B.create()
  val rc = _sh("sleep 1", $L.list_vt_nil(), ignored)
  val () = $B.builder_free(ignored)
in rc = 0 end

(* One day of passes, a second each *)
#define SLOT_PASSES_MAX 86400

(* The passes of a run that waits for one of n slots (0 to n - 1), with
   p passes made before this one *)
fun _slot_poll {n:nat} {p:nat} .<max(SLOT_PASSES_MAX - p, 0)>. (n: int n, p: int p): slot =
  if p >= SLOT_PASSES_MAX then _slot_blocking()
  else if ~_pass_pause() then _slot_blocking()
  else (case+ _slot_free(0, n) of
    | ~Taken(fd) => SlotHeld(fd)
    | ~Unopenable() => NoLockFile()
    | ~Unlockable() => LockUnsupported()
    | ~Busy() => _slot_poll(n, p + 1))

(* Takes a slot: the first free one, else, said, the first one to free
   up while a pass is made every second (_slot_poll) *)
fn _lock (): slot = let
  var d : $B.builder_v = $B.create()
  val () = _lock_dir(d)
  var ignored : $B.builder_v = $B.create()
  val made = _sh("mkdir -p \"$1\"", $L.list_vt_cons(_arg(d), $L.list_vt_nil()), ignored)
  val () = $B.builder_free(ignored)
  val n = g1ofg0(_slots())
in
  if made <> 0 then NoLockDir()
  else if n < 1 then NoLockDir()
  else (case+ _slot_free(0, n) of
    | ~Taken(fd) => SlotHeld(fd)
    | ~Unopenable() => NoLockFile()
    | ~Unlockable() => LockUnsupported()
    | ~Busy() => let
        var m : $B.builder_v = $B.create()
        val () = _bput(m, "gen-pwa test: waiting for another gen-pwa test (")
        val () = _put_nat(m, n)
        val () = _bput(m, " at once, PWA_TEST_SLOTS)\n")
        val () = _say(m)
      in
        _slot_poll(n, 0)
      end)
end

fn _unlock (s: slot): void =
  case+ s of
  | ~SlotHeld(fd) => $R.discard<int><$F.io_error>($F.file_close(fd))
  | ~NoLockDir() => ()
  | ~NoLockFile() => ()
  | ~LockUnsupported() => ()

(* A run without its slot is refused, not run (bats-lang/pwa#155) *)
fn _lock_refused (s: !slot): bool =
  case+ s of
  | SlotHeld(_) => false
  | NoLockDir() => true
  | NoLockFile() => true
  | LockUnsupported() => true


(* ============================================================
   2. Playwright and its browsers
   ============================================================ *)

(* What the browsers' location holds against what the project's
   Playwright expects *)
datatype browsers =
  | BrowsersReady
  | BrowsersOlder      (* only older revisions than Playwright expects *)
  | BrowsersMissing    (* the revision expected, or any older, is not there *)
  | NoPlaywrightCore   (* the project has no playwright-core to read *)

(* The browsers' location appended to out: PLAYWRIGHT_BROWSERS_PATH, else
   Playwright's default on macOS, else elsewhere *)
fn _browsers_dir (out: !$B.builder_v >> $B.builder_v): void = let
  var b : $B.builder_v = $B.create()
  val set = _env("PLAYWRIGHT_BROWSERS_PATH", b)
  val @(a, k) = $B.to_arr(b)
  val @(fz, bv) = $A.freeze<byte>(a)
  val () = _put_range(bv, 0, k, 524288, out)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
  var dflt : $B.builder_v = $B.create()
  val _ = (if set then 0
    else _sh("if [ -d \"$HOME/Library/Caches/ms-playwright\" ]; then echo \"$HOME/Library/Caches/ms-playwright\"; else echo \"$HOME/.cache/ms-playwright\"; fi",
      $L.list_vt_nil(), dflt)): int
  val @(da, dk) = $B.to_arr(dflt)
  val @(fz_d, bv_d) = $A.freeze<byte>(da)
  val () = _put_range(bv_d, 0, dk, 524288, out)
  val () = $A.drop<byte>(fz_d, bv_d)
in $A.free<byte>($A.thaw<byte>(fz_d)) end

(* The Playwright to run appended to out: PWA_TEST_PLAYWRIGHT, else the
   project's own; whether it was named *)
fn _playwright (out: !$B.builder_v >> $B.builder_v): bool = let
  var b : $B.builder_v = $B.create()
  val named = _env("PWA_TEST_PLAYWRIGHT", b)
  val @(a, k) = $B.to_arr(b)
  val @(fz, bv) = $A.freeze<byte>(a)
  val () = _put_range(bv, 0, k, 524288, out)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
  val () = (if named then _bput(out, "") else _bput(out, "node_modules/.bin/playwright"))
in named end

(* ============================================================
   2a. The Playwright version (bats-lang/pwa#92)
   ============================================================ *)

(* The least Playwright gen-pwa test runs. Before it, the fake clock
   (page.clock) can set the time back: its real-time sync starts a
   _runTo(now) that yields to the event loop, page.clock.fastForward
   jumps meanwhile, and the older _runTo then calls _advanceNow with its
   old target, undoing the jump (a test that counts minutes lost one in
   about five runs on 1.56.1, none in 40 on 1.58.2: quire#352, quire#366).
   From 1.57.0 on _advanceNow starts with
   `if (this._now.ticks > to) return`, a target in the past is ignored
   (read from playwright-core/lib/generated/clockSource.js of 1.56.1,
   1.57.0 and 1.58.0); the release notes of 1.57 and 1.58 do not mention
   it. 1.58 is the floor because it is the oldest the suites using
   gen-pwa test are run on. A constant, not a setting of the app: an app
   that needs a newer Playwright says so in its package.json, which npm
   enforces when it installs (and e2e-setup's playwright-minimum checks
   in CI), and a setting that could only raise this floor would be a path
   to prove for no gain. *)
#define PLAYWRIGHT_MIN_MAJOR 1
#define PLAYWRIGHT_MIN_MINOR 58
#define PLAYWRIGHT_MIN_PATCH 0

(* A Playwright version as its package.json writes it: major.minor.patch
   and, optionally, a pre-release or build suffix (- or +, then
   letters, digits, dots, hyphens and plus signs). Each number has 1 to 6
   digits. The bool is whether it is a release: no suffix, or only build
   metadata (+), which semver does not order by; a - suffix is a pre-release. *)
datavtype version_read =
  | VersionRead of (int, int, int, bool)
  | VersionUnreadable

datatype support =
  | PlaywrightSupported
  | PlaywrightTooOld
  | PlaywrightUnreadable

(* b[i], or ~1 outside b[0, k) *)
fn _at {l:agz}{n:pos} (b: !$A.borrow(byte, l, n), n: int n, k: int, i: int): int = let
  val j = g1ofg0(i)
in
  if j < 0 then ~1
  else if j >= n then ~1
  else if j >= k then ~1
  else byte2int0($A.read<byte>(b, j))
end

(* The decimal digits of b[i, k) from i: their value, where they end, and
   how many (7 when there are more than 6: the number is refused) *)
fun _digits {l:agz}{n:pos}{i:nat} .<max(n - i, 0)>.
  (b: !$A.borrow(byte, l, n), n: int n, k: int, i: int i, acc: int, count: int): @(int, int, int) =
  if i >= k then @(acc, i, count)
  else if i >= n then @(acc, i, count)
  else let
    val c = byte2int0($A.read<byte>(b, i))
  in
    if c >= 48 && c <= 57 then
      (if count >= 6 then @(acc, i, 7)
       else _digits(b, n, k, i + 1, acc * 10 + (c - 48), count + 1))
    else @(acc, i, count)
  end

fn _digits_from {l:agz}{n:pos} (b: !$A.borrow(byte, l, n), n: int n, k: int, i: int): @(int, int, int) = let
  val j = g1ofg0(i)
in if j < 0 then @(0, i, 0) else _digits(b, n, k, j, 0, 0) end

(* Whether b[i, k) is one or more letters, digits, dots, hyphens and
   plus signs, and nothing else *)
fun _suffix_ok {l:agz}{n:pos}{i:nat} .<max(n - i, 0)>.
  (b: !$A.borrow(byte, l, n), n: int n, k: int, i: int i, seen: bool): bool =
  if i >= k then seen
  else if i >= n then seen
  else let
    val c = byte2int0($A.read<byte>(b, i))
    val word = ((c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122)
      || c = 46 || c = 45 || c = 43): bool
  in if word then _suffix_ok(b, n, k, i + 1, true) else false end

fn _suffix_from {l:agz}{n:pos} (b: !$A.borrow(byte, l, n), n: int n, k: int, i: int): bool = let
  val j = g1ofg0(i)
in if j < 0 then false else _suffix_ok(b, n, k, j, false) end

(* b[0, k) as a version; total: every text is one or the other *)
fn version_read_of {l:agz}{n:pos} (b: !$A.borrow(byte, l, n), n: int n, k: int): version_read = let
  val @(major, e1, c1) = _digits_from(b, n, k, 0)
  val dot1 = (c1 >= 1 && c1 <= 6 && _at(b, n, k, e1) = 46): bool
  val @(minor, e2, c2) = _digits_from(b, n, k, e1 + 1)
  val dot2 = (dot1 && c2 >= 1 && c2 <= 6 && _at(b, n, k, e2) = 46): bool
  val @(patch, e3, c3) = _digits_from(b, n, k, e2 + 1)
  val numbers = (dot2 && c3 >= 1 && c3 <= 6): bool
  val after = _at(b, n, k, e3)
  val tail = (if after = ~1 then true
    else if after = 45 || after = 43 then _suffix_from(b, n, k, e3 + 1)
    else false): bool
in
  if numbers && tail then VersionRead(major, minor, patch, after <> 45)
  else VersionUnreadable()
end

(* Whether a version is at least the floor; a pre-release of the floor
   itself is below it, as semver orders it *)
fn _at_least (major: int, minor: int, patch: int, release: bool): bool =
  if major <> PLAYWRIGHT_MIN_MAJOR then major > PLAYWRIGHT_MIN_MAJOR
  else if minor <> PLAYWRIGHT_MIN_MINOR then minor > PLAYWRIGHT_MIN_MINOR
  else if patch <> PLAYWRIGHT_MIN_PATCH then patch > PLAYWRIGHT_MIN_PATCH
  else release

fn version_support (v: version_read): support =
  case+ v of
  | ~VersionUnreadable() => PlaywrightUnreadable()
  | ~VersionRead(major, minor, patch, release) =>
    if _at_least(major, minor, patch, release) then PlaywrightSupported()
    else PlaywrightTooOld()

(* ============================================================
   2b. Playwright's own files (bats-lang/pwa#393, keyword: playwright-core files)
   ============================================================ *)

(* The project's Playwright is the playwright-core the project's node would
   resolve: node_modules/playwright-core/package.json in the working
   directory or the nearest parent that has one (node's own search, less the
   global folders). Its version is the `version` of that file and the
   revision of the headless Chromium it expects is the `revision` of the
   member of `browsers` of browsers.json named chromium-headless-shell. Both
   files are read and parsed here: nothing is run of node's or Playwright's. *)

(* A file's bytes: the parents climbed to look for it are at most 1024 (a
   path holds 4096 bytes, so no more than 2048 can be named), and a file read
   is at most 65536 bytes (the two are about 2 KiB and 3 KiB); a larger or
   an empty file, or one that cannot be read, is none *)
datavtype file_text =
  | {l:agz}{n:pos | n <= 65536} file_text_of of ($A.arr(byte, l, n), int n)
  | file_text_none of ()

(* Whether a file exists at the path (a builder, consumed) *)
fn _exists_at (path: $B.builder_v): bool = let
  val () = _put(path, 0)
  val @(path_array, _) = $B.to_arr(path)
  val @(frozen_path, path_borrow) = $A.freeze<byte>(path_array)
  val found = $F.file_exists(path_borrow, 524288)
  val () = $A.drop<byte>(frozen_path, path_borrow)
  val () = $A.free<byte>($A.thaw<byte>(frozen_path))
in found end

(* The file at the path (a builder, consumed) *)
fn _file_text (path: $B.builder_v): file_text = let
  val () = _put(path, 0)
  val @(path_array, _) = $B.to_arr(path)
  val @(frozen_path, path_borrow) = $A.freeze<byte>(path_array)
  val text = (case+ $F.file_open(path_borrow, 524288, $F.ReadOnly(), $F.OpenExisting(), 0) of
    | ~$R.err(_) => file_text_none()
    | ~$R.ok(fd) => let
        val size = (case+ $F.fd_size(fd) of
          | ~$R.ok(size) => size
          | ~$R.err(_) => ~1): [size:int | ~1 <= size] int size
        val found = (if size < 1 then file_text_none()
          else if size > 65536 then file_text_none()
          else let
            val buffer = $A.alloc<byte>(size)
            val count = (case+ $F.file_read(fd, buffer, size) of
              | ~$R.ok(count) => count
              | ~$R.err(_) => ~1): [count:int] int count
          in
            if count = size then file_text_of(buffer, size)
            else let val () = $A.free<byte>(buffer) in file_text_none() end
          end): file_text
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      in found end): file_text
  val () = $A.drop<byte>(frozen_path, path_borrow)
  val () = $A.free<byte>($A.thaw<byte>(frozen_path))
in text end

fun _put_ups {d:nat} .<d>. (out: !$B.builder_v >> $B.builder_v, d: int d): void =
  if d <= 0 then ()
  else let val () = _bput(out, "/..") in _put_ups(out, d - 1) end

(* The k bytes of base, `depth` times /.., then tail *)
fn _path_up {l:agz}{tail_size:nat}
  (base: !$A.borrow(byte, l, 524288), k: int, depth: int, tail: string tail_size): $B.builder_v = let
  var out : $B.builder_v = $B.create()
  val () = _put_range(base, 0, k, 524288, out)
  val () = _put_ups(out, _nat(depth))
  val () = _bput(out, tail)
in out end

(* How many parents above base (0: base itself) have node_modules/playwright-core/package.json,
   the nearest; ~1 when none of the `left` next do *)
fun _core_depth {l:agz}{left:nat} .<left>.
  (base: !$A.borrow(byte, l, 524288), k: int, depth: int, left: int left): int =
  if left <= 0 then ~1
  else if _exists_at(_path_up(base, k, depth, "/node_modules/playwright-core/package.json")) then depth
  else _core_depth(base, k, depth + 1, left - 1)

(* The working directory, as a path *)
fn _here (): $B.builder_v = let
  var out : $B.builder_v = $B.create()
  val () = _bput(out, ".")
in out end

(* ---- reading the two files' JSON ---- *)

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

(* 1 for the key name, 2 for the key revision, else 0; the key consumed *)
fn _key_which {l:agz}{capacity:pos}{length:nat | length <= capacity}
  (key: $A.arr(byte, l, capacity), length: int length): int = let
  val @(frozen, view) = $A.freeze<byte>(key)
  val which = (if _literal_equal(view, length, "name") then 1
    else if _literal_equal(view, length, "revision") then 2
    else 0): int
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in which end

(* whether the text is exactly the literal; the text consumed *)
fn _builder_is {literal_size:nat} (text: $B.builder_v, literal: string literal_size): bool = let
  val @(array, size) = $B.to_arr(text)
  val @(frozen, view) = $A.freeze<byte>(array)
  val same = _literal_equal(view, size, literal)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in same end

fun _put_text {l:agz}{capacity:pos}{length:nat | length <= capacity}{i:nat | i <= length} .<length - i>.
  (bytes: !$A.borrow(byte, l, capacity), length: int length, i: int i,
   out: !$B.builder_v >> $B.builder_v): void =
  if i >= length then ()
  else let
    val () = _put(out, byte2int0($A.read<byte>(bytes, i)))
  in _put_text(bytes, length, i + 1, out) end

(* A value as the reading sees it: an object, an array, a string (decoded,
   cut at the builder's cap) or anything else *)
datavtype shape =
  | shape_object of ([size:nat] $J.json_entries(size))
  | shape_array of ([size:nat] $J.json_list(size))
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
  | ~$J.json_arr(items) => shape_array(items)
  | ~$J.json_obj(entries) => shape_object(entries)

(* the value's text when it is a string, else an empty text; the value consumed *)
fn _text_of (value: $J.json_v): $B.builder_v =
  case+ _shape(value) of
  | ~shape_text(text) => text
  | ~shape_object(entries) => let
      val () = $J.json_entries_free(entries)
    in $B.create() end
  | ~shape_array(items) => let
      val () = $J.json_list_free(items)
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

(* Whether the n bytes are a JSON object, and its version member (as _version_entries) *)
fn _version_in {l:agz}{n:pos} (source: !$A.borrow(byte, l, n), size: int n): @(bool, $B.builder_v) =
  case+ $J.parse_text(source, size) of
  | ~$R.err(error) => let
      val _ = $J.parse_error_pos(error)
    in @(false, $B.create()) end
  | ~$R.ok(root) => (case+ _shape(root) of
    | ~shape_object(entries) => @(true, _version_entries(entries))
    | ~shape_array(items) => let
        val () = $J.json_list_free(items)
      in @(false, $B.create()) end
    | ~shape_text(text) => let
        val () = $B.builder_free(text)
      in @(false, $B.create()) end
    | ~shape_other() => @(false, $B.create()))

(* the text of the members name and revision of an object, each empty when it has none;
   a name or revision given twice is the last one, as JSON.parse reads it *)
fun _name_and_revision {size:nat} .<size>.
  (entries: $J.json_entries(size)): @($B.builder_v, $B.builder_v) =
  case+ entries of
  | ~$J.json_entries_nil() => @($B.create(), $B.create())
  | ~$J.json_entries_cons(key, key_length, value, rest) => let
      val which = _key_which(key, key_length)
      val @(name, revision) = _name_and_revision(rest)
    in
      if which = 1 then
        (if $B.length(name) = 0 then let
           val () = $B.builder_free(name)
         in @(_text_of(value), revision) end
         else let
           val () = $J.json_free(value)
         in @(name, revision) end)
      else if which = 2 then
        (if $B.length(revision) = 0 then let
           val () = $B.builder_free(revision)
         in @(name, _text_of(value)) end
         else let
           val () = $J.json_free(value)
         in @(name, revision) end)
      else let
        val () = $J.json_free(value)
      in @(name, revision) end
    end

(* the revision of a browser of browsers.json when it is the headless shell, else empty;
   the value consumed *)
fn _headless_revision (value: $J.json_v): $B.builder_v =
  case+ _shape(value) of
  | ~shape_object(entries) => let
      val @(name, revision) = _name_and_revision(entries)
    in
      if _builder_is(name, "chromium-headless-shell") then revision
      else let
        val () = $B.builder_free(revision)
      in $B.create() end
    end
  | ~shape_array(items) => let
      val () = $J.json_list_free(items)
    in $B.create() end
  | ~shape_text(text) => let
      val () = $B.builder_free(text)
    in $B.create() end
  | ~shape_other() => $B.create()

(* the revision of the first browser of the list that is the headless shell *)
fun _headless_in_list {size:nat} .<size>. (items: $J.json_list(size)): $B.builder_v =
  case+ items of
  | ~$J.json_list_nil() => $B.create()
  | ~$J.json_list_cons(item, rest) => let
      val revision = _headless_revision(item)
    in
      if $B.length(revision) > 0 then let
        val () = $J.json_list_free(rest)
      in revision end
      else let
        val () = $B.builder_free(revision)
      in _headless_in_list(rest) end
    end

(* the headless shell's revision among the member "browsers" of an object *)
fun _browsers_member {size:nat} .<size>. (entries: $J.json_entries(size)): $B.builder_v =
  case+ entries of
  | ~$J.json_entries_nil() => $B.create()
  | ~$J.json_entries_cons(key, key_length, value, rest) =>
    if _key_is(key, key_length, "browsers") then let
      val revision = (case+ _shape(value) of
        | ~shape_array(items) => _headless_in_list(items)
        | ~shape_object(inner) => let
            val () = $J.json_entries_free(inner)
          in $B.create() end
        | ~shape_text(text) => let
            val () = $B.builder_free(text)
          in $B.create() end
        | ~shape_other() => $B.create()): $B.builder_v
      val () = $J.json_entries_free(rest)
    in revision end
    else let
      val () = $J.json_free(value)
    in _browsers_member(rest) end

(* The headless shell's revision in the n bytes of browsers.json, empty when there is none *)
fn _revision_in {l:agz}{n:pos} (source: !$A.borrow(byte, l, n), size: int n): $B.builder_v =
  case+ $J.parse_text(source, size) of
  | ~$R.err(error) => let
      val _ = $J.parse_error_pos(error)
    in $B.create() end
  | ~$R.ok(root) => (case+ _shape(root) of
    | ~shape_object(entries) => _browsers_member(entries)
    | ~shape_array(items) => let
        val () = $J.json_list_free(items)
      in $B.create() end
    | ~shape_text(text) => let
        val () = $B.builder_free(text)
      in $B.create() end
    | ~shape_other() => $B.create())

fn _file_version (file: file_text): @(bool, $B.builder_v) =
  case+ file of
  | ~file_text_none() => @(false, $B.create())
  | ~file_text_of(array, size) => let
      val @(frozen, view) = $A.freeze<byte>(array)
      val found = _version_in(view, size)
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in found end

fn _file_revision (file: file_text): $B.builder_v =
  case+ file of
  | ~file_text_none() => $B.create()
  | ~file_text_of(array, size) => let
      val @(frozen, view) = $A.freeze<byte>(array)
      val found = _revision_in(view, size)
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in found end

(* The number the text is: 1 to 6 digits, else ~1; the text consumed *)
fn _revision_number (text: $B.builder_v): int = let
  val @(array, size) = $B.to_arr(text)
  val @(frozen, view) = $A.freeze<byte>(array)
  val @(value, stop, count) = _digits_from(view, 524288, size, 0)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in if count >= 1 && count <= 6 && stop = size then value else ~1 end

(* The project's Playwright's version, searched from the directory `start` (a
   path, consumed) up: whether a package.json was found and is a JSON object,
   and its version's text (empty when it has none as a string). Nothing of
   Playwright's is run. *)
fn playwright_version_from (start: $B.builder_v): @(bool, $B.builder_v) = let
  val @(array, size) = $B.to_arr(start)
  val @(frozen, base) = $A.freeze<byte>(array)
  val depth = _core_depth(base, size, 0, 1024)
  val found = (if depth < 0 then @(false, $B.create())
    else _file_version(_file_text(_path_up(base, size, depth, "/node_modules/playwright-core/package.json")))): @(bool, $B.builder_v)
  val () = $A.drop<byte>(frozen, base)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in found end

(* The revisions of the headless shell in a browsers' location: the first
   name of the entries from i, of chromium_headless_shell-<1 to 6 digits>,
   with that number, else ~1 *)
fun _has_prefix {l:agz}{sn:nat}{j:nat | j <= sn} .<sn - j>.
  (name: !$A.borrow(byte, l, 1024), size: int, literal: string sn, length: int sn, j: int j): bool =
  if j >= length then true
  else if _at(name, 1024, size, j) <> char2int0(string_get_at(literal, j)) then false
  else _has_prefix(name, size, literal, length, j + 1)

fn _headless_name_revision {l:agz} (name: !$A.borrow(byte, l, 1024), size: int): int = let
  val literal = "chromium_headless_shell-"
in
  if _has_prefix(name, size, literal, g1u2i(string1_length(literal)), 0) then let
    val @(value, stop, count) = _digits_from(name, 1024, size, 24)
  in if count >= 1 && count <= 6 && stop = size then value else ~1 end
  else ~1
end

(* a space and the revision appended to out *)
fn _put_revision (out: !$B.builder_v >> $B.builder_v, revision: int): void = let
  val () = _put(out, 32)
in _put_nat(out, revision) end

(* Whether the entry named for revision `want` is there; the other revisions
   in order of the entries (sorted by name), each after a space, in older (before
   want) and newer (after) *)
fun _scan {n:int}{i:nat | i <= n} .<n - i>.
  (entries: !$F.entries(n), n: int n, i: int i, want: int,
   older: !$B.builder_v >> $B.builder_v, newer: !$B.builder_v >> $B.builder_v): bool =
  if i >= n then false
  else let
    val buffer = $A.alloc<byte>(1024)
    val size = $F.entries_name(entries, i, buffer, 1024)
    val @(frozen, view) = $A.freeze<byte>(buffer)
    val revision = _headless_name_revision(view, size)
    val () = $A.drop<byte>(frozen, view)
    val () = $A.free<byte>($A.thaw<byte>(frozen))
  in
    if revision = want then true
    else let
      val () = (if revision >= 0 && revision < want then _put_revision(older, revision))
      val () = (if revision > want then _put_revision(newer, revision))
    in _scan(entries, n, i + 1, want, older, newer) end
  end

(* text appended to out; the text consumed *)
fn _append (out: !$B.builder_v >> $B.builder_v, text: $B.builder_v): void = let
  val @(array, size) = $B.to_arr(text)
  val @(frozen, view) = $A.freeze<byte>(array)
  val () = _put_range(view, 0, size, 524288, out)
  val () = $A.drop<byte>(frozen, view)
in $A.free<byte>($A.thaw<byte>(frozen)) end

(* What the location (a path, consumed) holds of the headless shell revision
   `want` of Playwright `version` (consumed), and what to say of it *)
fn _classify (version: $B.builder_v, want: int, location: $B.builder_v): @(browsers, $B.builder_v) = let
  val () = _put(location, 0)
  val @(array, size) = $B.to_arr(location)
  val @(frozen, path) = $A.freeze<byte>(array)
  var older : $B.builder_v = $B.create()
  var newer : $B.builder_v = $B.create()
  val ready = (case+ $F.dir_read(path, 524288) of
    | ~$R.err(_) => false
    | ~$R.ok(entries) => let
        val found = _scan(entries, $F.entries_count(entries), 0, want, older, newer)
        val () = $F.entries_free(entries)
      in found end): bool
  val () = $A.drop<byte>(frozen, path)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
  val found = (if ready then BrowsersReady()
    else if $B.length(older) > 0 && $B.length(newer) = 0 then BrowsersOlder()
    else BrowsersMissing()): browsers
  val older_text = older
  val newer_text = newer
  var said : $B.builder_v = $B.create()
  val () = (if ready then let
      val () = _append(said, version)
      val () = _bput(said, " ")
      val () = _put_nat(said, want)
      val () = $B.builder_free(older_text)
      val () = $B.builder_free(newer_text)
    in () end
    else let
      val () = _bput(said, "Playwright ")
      val () = _append(said, version)
      val () = _bput(said, " expects chromium_headless_shell-")
      val () = _put_nat(said, want)
      val () = _bput(said, "; the location has:")
      val () = (if $B.length(older_text) > 0 then _append(said, older_text)
        else let
          val () = $B.builder_free(older_text)
        in _bput(said, " no older revision") end)
      val () = (if $B.length(newer_text) > 0 then let
          val () = _bput(said, ", newer:")
        in _append(said, newer_text) end
        else $B.builder_free(newer_text))
    in () end)
in @(found, said) end

(* What the browsers' location holds against what the project's Playwright, found
   from the directory `start` (consumed) up, expects; and what to say of it. A
   project with no playwright-core, or whose two files do not say a version and
   a revision, is NoPlaywrightCore. Nothing is downloaded. *)
fn _browsers_from (start: $B.builder_v, location: $B.builder_v): @(browsers, $B.builder_v) = let
  val @(array, size) = $B.to_arr(start)
  val @(frozen, base) = $A.freeze<byte>(array)
  val depth = _core_depth(base, size, 0, 1024)
  val @(read, version) = (if depth < 0 then @(false, $B.create())
    else _file_version(_file_text(_path_up(base, size, depth, "/node_modules/playwright-core/package.json")))): @(bool, $B.builder_v)
  val want = (if depth < 0 then ~1
    else _revision_number(_file_revision(_file_text(_path_up(base, size, depth, "/node_modules/playwright-core/browsers.json"))))): int
  val () = $A.drop<byte>(frozen, base)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in
  if read && $B.length(version) > 0 && want >= 0 then _classify(version, want, location)
  else let
    val () = $B.builder_free(version)
    val () = $B.builder_free(location)
  in @(NoPlaywrightCore(), $B.create()) end
end

(* What the location holds, and what the check said of it *)
fn _browsers (): @(browsers, $B.builder_v) = let
  var dir : $B.builder_v = $B.create()
  val () = _browsers_dir(dir)
in _browsers_from(_here(), dir) end

(* What the version check found: the version supported, too old or not
   a version, or no answer (no playwright-core, no node: the browsers
   check says so) *)
datatype version_gate =
  | GateOpen
  | GateTooOld
  | GateUnreadable
  | GateNoAnswer

(* The gate, and the version's text (to say it) *)
fn _version_gate (): @(version_gate, $B.builder_v) = let
  val @(read, said) = playwright_version_from(_here())
  val @(a, k) = $B.to_arr(said)
  val @(fz, bv) = $A.freeze<byte>(a)
  var text : $B.builder_v = $B.create()
  val () = _put_range(bv, 0, k, 524288, text)
  val found = (if ~read then GateNoAnswer()
    else (case+ version_support(version_read_of(bv, 524288, k)) of
      | PlaywrightSupported() => GateOpen()
      | PlaywrightTooOld() => GateTooOld()
      | PlaywrightUnreadable() => GateUnreadable())): version_gate
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in @(found, text) end

(* ============================================================
   2c. The prerequisites of the native stacks (bats-lang/pwa#231)
   ============================================================ *)

(* What the native stacks of a frozen page need of the machine: one of gdb,
   eu-stack and pstack; timeout; root, or sudo without a password; a
   ptrace_scope of 0 without either; a kernel log that can be read. Each one
   missing is said on stderr with what to install, and nothing stops the run.
   Each command run here ends by SIGKILL at its limit. *)

datatype stack_tool = StackToolInstalled | NoStackTool

datatype privilege =
  | RunsAsRoot
  | SudoWithoutPassword
  | NoPrivilege

datatype kernel_log =
  | KernelLogReadable
  | KernelLogRefused   (* dmesg failed, by itself and by sudo *)
  | NoDmesg            (* dmesg is not installed *)

(* The machine as the check found it; the int is ptrace_scope, below 0 when
   the kernel has none *)
datavtype machine =
  | OtherSystem
  | LinuxWithoutTimeout of (stack_tool)   (* nothing that needs a limit was run *)
  | LinuxMachine of (stack_tool, privilege, int, kernel_log)

#define NOT_AVAILABLE "gen-pwa test: native stacks of a frozen renderer: not available: "
#define LACKS_LINUX "this is not Linux (no /proc, no ptrace_scope)\n"
#define LACKS_STACK_TOOL "none of gdb, eu-stack and pstack is installed (apt install gdb elfutils)\n"
#define LACKS_TIMEOUT "timeout is not installed, and it bounds each command (apt install coreutils)\n"
#define LACKS_SUDO "passwordless sudo (the kernel stacks, dmesg and attaching to a renderer need root; add a NOPASSWD sudoers rule for this user, apt install sudo)\n"
#define LACKS_DMESG "dmesg is not installed (apt install util-linux)\n"
#define LACKS_KERNEL_LOG "the kernel log is not readable (kernel.dmesg_restrict; passwordless sudo or root reads it)\n"

fn _lacks {sn:nat} (out: !$B.builder_v >> $B.builder_v, what: string sn): void = let
  val () = _bput(out, NOT_AVAILABLE)
in _bput(out, what) end

fn _lacks_stack_tool (out: !$B.builder_v >> $B.builder_v, tool: stack_tool): void =
  case+ tool of
  | StackToolInstalled() => ()
  | NoStackTool() => _lacks(out, LACKS_STACK_TOOL)

(* A line for each prerequisite the machine (consumed) lacks *)
fn prerequisite_lines (found: machine): $B.builder_v = let
  var out : $B.builder_v = $B.create()
  val () = (case+ found of
    | ~OtherSystem() => _lacks(out, LACKS_LINUX)
    | ~LinuxWithoutTimeout(tool) => let
        val () = _lacks_stack_tool(out, tool)
      in _lacks(out, LACKS_TIMEOUT) end
    | ~LinuxMachine(tool, privilege, scope, log) => let
        val () = _lacks_stack_tool(out, tool)
        val () = (case+ privilege of
          | RunsAsRoot() => ()
          | SudoWithoutPassword() => ()
          | NoPrivilege() => let
              val () = _lacks(out, LACKS_SUDO)
            in
              if scope > 0 then let
                val () = _lacks(out, "ptrace_scope is ")
                val () = _put_nat(out, scope)
              in _bput(out, ", so gdb attaches only to its own children (run as root, or sysctl kernel.yama.ptrace_scope=0)\n") end
              else ()
            end)
      in
        case+ log of
        | KernelLogReadable() => ()
        | KernelLogRefused() => _lacks(out, LACKS_KERNEL_LOG)
        | NoDmesg() => _lacks(out, LACKS_DMESG)
      end): void
in out end

(* Whether the path (a builder, consumed) is a file that can be executed, or a
   link to one *)
fn _executable_at (path: $B.builder_v): bool = let
  val () = _put(path, 0)
  val @(path_array, _) = $B.to_arr(path)
  val @(frozen_path, path_borrow) = $A.freeze<byte>(path_array)
  val found = (case+ $F.file_info(path_borrow, 524288) of
    | ~$F.FileInfoFailed(_) => false
    | ~$F.FileInfo(kind, _, mode, _) => (case+ kind of
      | $F.RegularFile() => $F.mode_is_executable(mode)
      | $F.Symlink() => (case+ $F.file_mode(path_borrow, 524288) of
        | ~$R.ok(target_mode) => $F.mode_is_executable(target_mode)
        | ~$R.err(_) => false)
      | $F.Directory() => false
      | $F.OtherFile() => false)): bool
  val () = $A.drop<byte>(frozen_path, path_borrow)
  val () = $A.free<byte>($A.thaw<byte>(frozen_path))
in found end

(* Where the directory of PATH that starts at i ends: its colon, or k *)
fun _directory_end {l:agz}{i:nat} .<max(524288 - i, 0)>.
  (b: !$A.borrow(byte, l, 524288), i: int i, k: int): int =
  if i >= k then k
  else if i >= 524288 then k
  else if byte2int0($A.read<byte>(b, i)) = 58 then i
  else _directory_end(b, i + 1, k)

(* Whether a directory of b[i, k), PATH's value, has the tool; an empty one is
   passed over, as the page watch's find does *)
fun _tool_from {sn:nat}{l:agz}{i:nat} .<max(524288 - i, 0)>.
  (name: string sn, b: !$A.borrow(byte, l, 524288), i: int i, k: int): bool =
  if i >= k then false
  else if i >= 524288 then false
  else let
    val stop = _directory_end(b, i, k)
    var path : $B.builder_v = $B.create()
    val () = _put_range(b, i, stop, 524288, path)
    val () = _bput(path, "/")
    val () = _bput(path, name)
    val here = _executable_at(path)
    val next = g1ofg0(stop + 1)
  in
    if here && stop > i then true
    else if next <= i then false
    else _tool_from(name, b, next, k)
  end

(* Whether the tool is on PATH; a PATH over 128 KiB is cut (Linux takes no
   longer variable) *)
fn _installed {sn:nat} (name: string sn): bool = let
  var value : $B.builder_v = $B.create()
  val _ = _env_most("PATH", 131072, value)
  val @(array, size) = $B.to_arr(value)
  val @(frozen, view) = $A.freeze<byte>(array)
  val found = _tool_from(name, view, 0, size)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in found end

(* The first line of a file of /proc, whose size reads as 0: empty when it
   cannot be read *)
fn _proc_line {sn:nat} (name: string sn): $B.builder_v = let
  var path : $B.builder_v = $B.create()
  val () = _bput(path, name)
  val () = _put(path, 0)
  val @(path_array, _) = $B.to_arr(path)
  val @(frozen_path, path_borrow) = $A.freeze<byte>(path_array)
  var line : $B.builder_v = $B.create()
  val () = (case+ $F.file_open(path_borrow, 524288, $F.ReadOnly(), $F.OpenExisting(), 0) of
    | ~$R.err(_) => ()
    | ~$R.ok(fd) => let
        val buffer = $A.alloc<byte>(4096)
        val count = (case+ $F.file_read(fd, buffer, 4096) of
          | ~$R.ok(count) => count
          | ~$R.err(_) => 0): int
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
        val @(frozen, view) = $A.freeze<byte>(buffer)
        val () = _put_line(view, 0, count, line)
        val () = $A.drop<byte>(frozen, view)
      in $A.free<byte>($A.thaw<byte>(frozen)) end)
  val () = $A.drop<byte>(frozen_path, path_borrow)
  val () = $A.free<byte>($A.thaw<byte>(frozen_path))
in line end

datatype command_end =
  | CommandSucceeded   (* it exited with status 0 *)
  | CommandFailed      (* any other end, its limit over, or it could not start *)

(* timeout -s KILL <seconds> <command>, the argv of it: a program cannot ignore
   SIGKILL *)
fn _limited {sn:nat} (seconds: string sn, command: $L.listv($P.arg_entry)): $L.listv($P.arg_entry) =
  $L.list_vt_cons(_arg_s("timeout"), $L.list_vt_cons(_arg_s("-s"), $L.list_vt_cons(_arg_s("KILL"),
    $L.list_vt_cons(_arg_s(seconds), command))))

(* The argv of _limited run, with nothing to read and nothing shown *)
fn _end_of (argv: $L.listv($P.arg_entry)): command_end = let
  val @(nul_x | x) = $P.path_of_string_proved("timeout")
  val @(fz_x, bv_x) = $A.barr_freeze(x)
  val ended = (case+ $P.spawn_inherit_env_proved(nul_x | bv_x, argv, $P.dev_null(), $P.dev_null(), $P.dev_null()) of
    | ~$R.err(_) => CommandFailed()
    | ~$R.ok(sp) => let
        val+ ~$P.spawn_pipes_mk(child, sin_p, sout_p, serr_p) = sp
        val () = $P.pipe_end_close(sin_p)
        val () = $P.pipe_end_close(sout_p)
        val () = $P.pipe_end_close(serr_p)
      in
        case+ $P.child_wait_outcome(child) of
        | ~$P.child_exited(status) => if status = 0 then CommandSucceeded() else CommandFailed()
        | ~$P.child_signaled(_) => CommandFailed()
        | ~$P.child_wait_failed(_) => CommandFailed()
        | ~$P.child_wait_unexpected(_) => CommandFailed()
      end): command_end
  val () = $A.cborrow_drop(fz_x, bv_x)
  val () = $A.barr_free($A.barr_thaw(fz_x))
in ended end

(* timeout -s KILL 10 sudo -n timeout -s KILL 5 <program>: the inner limit ends
   the program, which a user that is not root cannot signal; the outer one ends
   the wait for a sudo that does not return *)
fn _by_sudo {sn:nat} (program: string sn): command_end =
  _end_of(_limited("10", $L.list_vt_cons(_arg_s("sudo"), $L.list_vt_cons(_arg_s("-n"),
    _limited("5", $L.list_vt_cons(_arg_s(program), $L.list_vt_nil()))))))

fn _privilege (): privilege = let
  var user : $B.builder_v = $B.create()
  val status = _first_line("timeout", _limited("5", $L.list_vt_cons(_arg_s("id"), $L.list_vt_cons(_arg_s("-u"), $L.list_vt_nil()))), user)
  val root = _builder_is(user, "0")
in
  if status = 0 && root then RunsAsRoot()
  else (case+ _by_sudo("true") of
    | CommandSucceeded() => SudoWithoutPassword()
    | CommandFailed() => NoPrivilege())
end

fn _kernel_log (): kernel_log =
  if ~_installed("dmesg") then NoDmesg()
  else (case+ _end_of(_limited("5", $L.list_vt_cons(_arg_s("dmesg"), $L.list_vt_nil()))) of
    | CommandSucceeded() => KernelLogReadable()
    | CommandFailed() => (case+ _by_sudo("dmesg") of
      | CommandSucceeded() => KernelLogReadable()
      | CommandFailed() => KernelLogRefused()))

fn _machine (): machine =
  if ~_builder_is(_proc_line("/proc/sys/kernel/ostype"), "Linux") then OtherSystem()
  else let
    val tool = (if _installed("gdb") then StackToolInstalled()
      else if _installed("eu-stack") then StackToolInstalled()
      else if _installed("pstack") then StackToolInstalled()
      else NoStackTool()): stack_tool
  in
    if ~_installed("timeout") then LinuxWithoutTimeout(tool)
    else LinuxMachine(tool, _privilege(), _number_of(_proc_line("/proc/sys/kernel/yama/ptrace_scope")), _kernel_log())
  end

(* ============================================================
   3. The workers
   ============================================================ *)

(* One worker per core of the slot, not Playwright's half (keyword: workers measured, bats-lang/pwa#364): quire's sync
   group on a 4-core ubuntu-24.04 runner, three runs each, all 389 passed: 2 workers 11.6m, 14.1m, 10.6m; 3 workers
   12.6m, 10.0m, 8.6m; 4 workers 8.4m, 8.1m, 7.7m (Playwright's `passed (T)`; the figures and run links are on the issue) *)
fn _workers (slots: int): int = let
  var b : $B.builder_v = $B.create()
  val _ = _sh("getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2", $L.list_vt_nil(), b)
  val cores = _number_of(b)
  val c1 = (if cores < 1 then 1 else cores): int
  val s1 = (if slots < 1 then 1 else slots): int
  val per = c1 / s1
in if per < 1 then 1 else per end

(* ============================================================
   4, 5, 6. The runs
   ============================================================ *)

(* What a run's keeper said by its status. The keeper's status is either
   its own outcome (70, 71, 143, below) or Playwright's, which it passes
   on only as 0 (passed) or 1 (failed), so Playwright's status can never
   be read as one of the keeper's. When the keeper's exit status cannot be
   read (child_wait_outcome's signaled, wait_failed and wait_unexpected: a signal, or waitpid failed) that is
   KeeperStatusUnread, not a failure of Playwright. *)
datatype run_end =
  | RunPassed
  | RunFailed         (* Playwright's tests failed *)
  | ServeFailed       (* dist/pwa could not be served *)
  | PlaywrightAbsent  (* Playwright could not be started *)
  | RunStopped        (* stopped: gen-pwa's end, or a signal to the keeper *)
  | KeeperAbsent      (* node could not be started *)
  | KeeperStatusUnread (* the keeper's exit status could not be read: killed by a signal, or waitpid failed *)

(* The tag of a timed test (keyword: timed tag): the tests that carry it
   run alone on one worker (the serial run's --grep), and the page watch
   leaves the DevTools debugger off for their pages, so their wasm runs the
   tiers a user's browser runs (bats-lang/pwa#377). One constant, for both. *)
#define TIMED_TAG "@serial"

(* The keeper: serves argv[1] (dist/pwa) on 127.0.0.1 at a port the
   kernel picks, runs argv[2] with the rest in its own process group with
   PWA_TEST_BASE_URL and PWA_TEST_PORT, and exits with its status: 0 if
   Playwright passed, else 1 (Playwright's own status is not passed on).
   When its stdin closes (gen-pwa ended) or it is signalled, it stops that
   group and exits 143. 70: it could not serve (an exception in the
   server stops the run the same way); 71: argv[2] could not be
   started. A path with a NUL is refused (400) before the file system
   sees it. *)
#define KEEPER "const http=require('http'),fs=require('fs'),path=require('path'),{spawn}=require('child_process');const [root,cmd,...args]=process.argv.slice(1);const types={'.html':'text/html; charset=utf-8','.js':'text/javascript; charset=utf-8','.mjs':'text/javascript; charset=utf-8','.css':'text/css; charset=utf-8','.json':'application/json','.webmanifest':'application/manifest+json','.wasm':'application/wasm','.png':'image/png','.jpg':'image/jpeg','.jpeg':'image/jpeg','.gif':'image/gif','.webp':'image/webp','.svg':'image/svg+xml','.ico':'image/x-icon','.woff2':'font/woff2','.woff':'font/woff','.ttf':'font/ttf','.txt':'text/plain; charset=utf-8','.xml':'application/xml','.epub':'application/epub+zip','.map':'application/json'};const base=path.resolve(root);let child=null,stopping=false,code=143;const server=http.createServer((q,r)=>{try{let p;try{p=decodeURIComponent(new URL(q.url,'http://h').pathname)}catch(e){r.writeHead(400);r.end();return}if(p.includes('\\0')){r.writeHead(400);r.end();return}let f=path.join(base,p);if(f!==base&&!f.startsWith(base+path.sep)){r.writeHead(403);r.end();return}fs.stat(f,(e,s)=>{if(!e&&s.isDirectory())f=path.join(f,'index.html');fs.readFile(f,(e2,d)=>{if(e2){r.writeHead(404,{'content-type':'text/plain; charset=utf-8'});r.end('not found');return}r.writeHead(200,{'content-type':types[path.extname(f).toLowerCase()]||'application/octet-stream','cache-control':'no-store'});r.end(q.method==='HEAD'?undefined:d)})})}catch(e){try{r.writeHead(500);r.end()}catch(e2){}}});const stop=()=>{if(stopping)return;stopping=true;if(!child)process.exit(code);try{process.kill(-child.pid,'SIGTERM')}catch(e){}setTimeout(()=>{try{process.kill(-child.pid,'SIGKILL')}catch(e){}process.exit(code)},5000).unref()};process.on('uncaughtException',e=>{console.error('gen-pwa test: the server failed: '+e.message);code=70;stop()});for(const s of ['SIGINT','SIGTERM','SIGHUP'])process.on(s,stop);process.stdin.on('end',stop);process.stdin.on('error',stop);process.stdin.resume();server.on('error',e=>{console.error('gen-pwa test: cannot serve '+root+': '+e.message);process.exit(70)});fs.stat(path.join(base,'index.html'),e=>{if(e){console.error('gen-pwa test: '+root+'/index.html not found: build the app first');process.exit(70)}server.listen(0,'127.0.0.1',()=>{const port=server.address().port;const env={...process.env,PWA_TEST_BASE_URL:'http://127.0.0.1:'+port,PWA_TEST_PORT:String(port)};const watch=env.PWA_TEST_WATCH_SOURCE;delete env.PWA_TEST_WATCH_SOURCE;if(watch){try{const wd=fs.mkdtempSync(path.join(require('os').tmpdir(),'pwa-test-'));const wf=path.join(wd,'watch.cjs');fs.writeFileSync(wf,watch);process.on('exit',()=>{try{fs.rmSync(wd,{recursive:true,force:true})}catch(e){}});env.NODE_OPTIONS=(env.NODE_OPTIONS?env.NODE_OPTIONS+' ':'')+'--require=\"'+wf+'\"'}catch(e){console.error('gen-pwa test: hang evidence not available: '+e.message)}}child=spawn(cmd,args,{stdio:['ignore','inherit','inherit'],detached:true,env});child.on('error',e=>{console.error('gen-pwa test: cannot run '+cmd+': '+e.message);process.exit(71)});child.on('exit',(status)=>{try{process.kill(-child.pid,'SIGKILL')}catch(e){}process.exit(stopping?code:(status===0?0:1))})})})"

fn _end_of (status: int): run_end =
  if status = 0 then RunPassed()
  else if status = 70 then ServeFailed()
  else if status = 71 then PlaywrightAbsent()
  else if status = 143 then RunStopped()
  else RunFailed()

(* b[i, e) as an argument *)
fn _arg_range {l:agz} (b: !$A.borrow(byte, l, 4096), i: int, e: int): $P.arg_entry = let
  var a : $B.builder_v = $B.create()
  val () = _put_range(b, _nat(i), e, 4096, a)
in _arg(a) end

(* The user's Playwright arguments (after "--") pushed onto acc, in
   reverse: whether one of them chooses tests or workers *)
fun _push_user {l:agz}{i:nat} .<max(4096 - i, 0)>.
  (b: !$A.borrow(byte, l, 4096), i: int i, k: int,
   acc: $L.listv($P.arg_entry), chooses: bool): @($L.listv($P.arg_entry), bool) =
  if i >= k then @(acc, chooses)
  else if i >= 4096 then @(acc, chooses)
  else let
    val e = _arg_end(b, i, k)
    val a = _arg_range(b, i, e)
    val c = _is(b, i, e, "--grep", false) || _is(b, i, e, "-g", true)
      || _is(b, i, e, "--workers", false) || _is(b, i, e, "-j", true)
    val next = g1ofg0(e + 1)
  in
    if next <= i then @($L.list_vt_cons(a, acc), chooses || c)
    else _push_user(b, next, k, $L.list_vt_cons(a, acc), chooses || c)
  end

(* Where the user's Playwright arguments start: after "--", or k *)
fun _after_dashes {l:agz}{i:nat} .<max(4096 - i, 0)>.
  (b: !$A.borrow(byte, l, 4096), i: int i, k: int): int =
  if i >= k then k
  else if i >= 4096 then k
  else let
    val e = _arg_end(b, i, k)
    val next = g1ofg0(e + 1)
  in
    if _is(b, i, e, "--", true) then e + 1
    else if next <= i then k
    else _after_dashes(b, next, k)
  end

(* The value after the option named (--timings, --evidence) among
   gen-pwa's own options (argv[2] on, before "--"), appended to out:
   whether it was given *)
fun _option_from {sn:nat}{l:agz}{i:nat} .<max(4096 - i, 0)>.
  (name: string sn, b: !$A.borrow(byte, l, 4096), i: int i, k: int, out: !$B.builder_v >> $B.builder_v): bool =
  if i >= k then false
  else if i >= 4096 then false
  else let
    val e = _arg_end(b, i, k)
    val next = g1ofg0(e + 1)
  in
    if _is(b, i, e, "--", true) then false
    else if _is(b, i, e, name, true) then let
        val v = _nat(e + 1)
        val ve = _arg_end(b, v, k)
        val () = _put_range(b, v, ve, 4096, out)
      in ve > v end
    else if next <= i then false
    else _option_from(name, b, next, k, out)
  end

(* Where argv[2] (after the program and "test") starts *)
fn _options_start {l:agz} (b: !$A.borrow(byte, l, 4096), k: int): int = let
  val e0 = _nat(_arg_end(b, 0, k) + 1)
in _arg_end(b, e0, k) + 1 end

(* A run's kind: the @serial tests on one worker; the others; or one run
   of what the user's arguments choose *)
datatype run_kind = SerialRun | ParallelRun | AsGiven

fn _workers_arg (n: int): $P.arg_entry = let
  var w : $B.builder_v = $B.create()
  val () = _bput(w, "--workers=")
  val () = _put_nat(w, n)
in _arg(w) end

(* PLAYWRIGHT_JSON_OUTPUT_NAME=<timings>/<run>.json when --timings was
   given, else nothing: a run without it leaves the caller's own
   variable, and its own reporters, as they are. timings consumed. *)
fn _json_entries (timed: bool, kind: run_kind, timings: $B.builder_v): $L.listv($P.arg_entry) =
  if ~timed then let
    val () = $B.builder_free(timings)
  in $L.list_vt_nil() end
  else let
    var jn : $B.builder_v = $B.create()
    val () = _bput(jn, "PLAYWRIGHT_JSON_OUTPUT_NAME=")
    val @(ta, tk) = $B.to_arr(timings)
    val @(fz_t, bv_t) = $A.freeze<byte>(ta)
    val () = _put_range(bv_t, 0, tk, 524288, jn)
    val () = $A.drop<byte>(fz_t, bv_t)
    val () = $A.free<byte>($A.thaw<byte>(fz_t))
    val () = (case+ kind of
      | SerialRun() => _bput(jn, "/serial.json")
      | ParallelRun() => _bput(jn, "/parallel.json")
      | AsGiven() => _bput(jn, "/run.json"))
  in $L.list_vt_cons(_arg(jn), $L.list_vt_nil()) end

(* The page watch (bats-lang/pwa#132, #230): the preload every Playwright
   process of a run loads (NODE_OPTIONS --require, written by the keeper).
   It wraps the launch of the project's own playwright-core, so every
   browser a test gets is watched with no import in a spec: each page is
   armed (a DevTools session with the debugger on and every breakpoint
   off, keyword: debugger point, bats-lang/pwa#400: turned on only for a page
   the test opens with newPage, answered before newPage returns it, so before
   the test can navigate it; any other page, a popup or one the scan finds,
   gets it only for a capture; in a test tagged TIMED_TAG the debugger stays off until a capture,
   since with it on V8 runs every wasm function in its debugging tier,
   bats-lang/pwa#377), asked to evaluate 1 every 2 s, and captured when it does not
   answer in 5 s or when its test is near its timeout: the V8 pause frames
   (else a 2 s CPU profile), the page's recent console, errors and
   requests, and the runner's load, in <evidence dir>/<project>-<test>-<n>.json.
   JavaScript because it runs in Playwright's workers, with the page's
   DevTools session; the text has no double quote and no backslash, so it
   is written here as it runs. Search .claude/rules/gen-pwa-test.md for
   "page watch". *)
fn _watch_source (out: !$B.builder_v >> $B.builder_v): void = let
  val () = _bput(out, "'use strict';\n")
  val () = _bput(out, "const fs = require('fs'), os = require('os'), path = require('path');\n")
  val () = _bput(out, "const DIR = process.env.PWA_TEST_EVIDENCE_DIR;\n")
  val () = _bput(out, "const TIMED_TAG = '")
  val () = _bput(out, TIMED_TAG)
  val () = _bput(out, "';\n")
  val () = _bput(out, "const ANSWER_MS = 5000, PROBE_MS = 2000, SCAN_MS = 500, CMD_MS = 2000, PAUSE_MS = 3000, PROFILE_MS = 2000, MARGIN_MS = 15000;\n")
  val () = _bput(out, "const say = (text) => { try { console.error('gen-pwa test: ' + text); } catch (e) { /* stderr gone */ } };\n")
  val () = _bput(out, "const why = (e) => String((e && e.message) || e).slice(0, 300);\n")
  val () = _bput(out, "const pause = (ms) => new Promise((resolve) => { setTimeout(resolve, ms).unref(); });\n")
  val () = _bput(out, "const within = async (promise, ms) => {\n")
  val () = _bput(out, "  let timer; const started = Date.now();\n")
  val () = _bput(out, "  const silent = new Promise((resolve) => { timer = setTimeout(() => resolve({ answered: false, ms }), ms); });\n")
  val () = _bput(out, "  const outcome = Promise.resolve(promise).then((value) => ({ answered: true, ms: Date.now() - started, value }), (e) => ({ answered: true, ms: Date.now() - started, error: why(e) }));\n")
  val () = _bput(out, "  try { return await Promise.race([outcome, silent]); } finally { clearTimeout(timer); }\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const cut = (text) => JSON.parse(JSON.stringify(String(text == null ? '' : text).slice(0, 300)));\n")
  val () = _bput(out, "const ring = (most) => { const list = []; return { push(entry) { list.push(entry); if (list.length > most) list.shift(); }, list: () => list.map((entry) => ({ ...entry })) }; };\n")
  val () = _bput(out, "const keepHistory = (page) => {\n")
  val () = _bput(out, "  const kept = { console: ring(100), pageerror: ring(100), requestfailed: ring(100) };\n")
  val () = _bput(out, "  const inFlight = new Map();\n")
  val () = _bput(out, "  const listen = (event, listener) => { try { page.on(event, (...args) => { try { listener(...args); } catch (e) { /* evidence only */ } }); } catch (e) { /* no history */ } };\n")
  val () = _bput(out, "  listen('console', (m) => kept.console.push({ at: Date.now(), type: m.type(), text: cut(m.text()) }));\n")
  val () = _bput(out, "  listen('pageerror', (e) => kept.pageerror.push({ at: Date.now(), message: cut(e && e.message) }));\n")
  val () = _bput(out, "  listen('request', (r) => { inFlight.set(r, { at: Date.now(), method: r.method(), url: cut(r.url()) }); if (inFlight.size > 100) inFlight.delete(inFlight.keys().next().value); });\n")
  val () = _bput(out, "  listen('requestfinished', (r) => { inFlight.delete(r); });\n")
  val () = _bput(out, "  listen('requestfailed', (r) => { const began = inFlight.get(r); inFlight.delete(r); const f = r.failure(); kept.requestfailed.push({ at: Date.now(), url: cut(r.url()), ms: began ? Date.now() - began.at : null, failure: cut(f && f.errorText) }); });\n")
  val () = _bput(out, "  return { snapshot: () => ({ note: 'the last 100 of each kind, oldest first; at is epoch ms; inFlight holds the requests begun and not finished or failed', console: kept.console.list(), pageerror: kept.pageerror.list(), requestfailed: kept.requestfailed.list(), inFlight: [...inFlight.values()].map((e) => ({ ...e, ageMs: Date.now() - e.at })) }) };\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const small = (file) => { try { return fs.readFileSync(file, 'utf8').slice(0, 2000); } catch (e) { return 'not available: ' + String((e && e.code) || e); } };\n")
  val () = _bput(out, "const loadNow = () => ({ at: Date.now(), loadavg: os.loadavg(), cpus: os.cpus().length, freeMemory: os.freemem(), pressure: { cpu: small('/proc/pressure/cpu'), memory: small('/proc/pressure/memory'), io: small('/proc/pressure/io') } });\n")
  (* keyword: input apart from the pause (bats-lang/quire#1532): Blink drops, acknowledged as not consumed, every input
     event that reaches a page paused in the debugger. So a pause and an input exclude each other: every Input command of
     the DevTools protocol passes one function of Playwright (its session's send, one prototype for the pages', the frames'
     and the tests' own sessions), an input waits for the end of a pause, and no pause is asked while one is not answered.
     Only the paused renderer drops input, so only its pages wait (bats-lang/pwa#419): the page and those that one opened and
     that can script it (canAccessOpener), which run in one renderer. A session's page is the browser's own answer to
     Target.getTargetInfo, which it gives while the page is stuck *)
  val () = _bput(out, "const input = { followed: false, why: 'no page was armed', send: null, sent: new Map(), holds: [], waiting: [], openers: new Map(), pages: new WeakMap() };\n")
  val () = _bput(out, "const rendererOf = (target) => { while (input.openers.has(target)) target = input.openers.get(target); return target; };\n")
  val () = _bput(out, "const sameRenderer = (one, other) => rendererOf(one) === rendererOf(other);\n")
  val () = _bput(out, "const isHeld = (target) => input.holds.some((each) => sameRenderer(each, target));\n")
  val () = _bput(out, "const hold = (target) => {\n")
  val () = _bput(out, "  input.holds.push(target);\n")
  val () = _bput(out, "  return () => { input.holds.splice(input.holds.indexOf(target), 1); input.waiting = input.waiting.filter((each) => isHeld(each.target) || (each.go(), false)); };\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const pageOf = (wire) => {\n")
  val () = _bput(out, "  if (input.pages.has(wire)) return input.pages.get(wire);\n")
  val () = _bput(out, "  const page = { target: null, queued: 0 }; input.pages.set(wire, page);\n")
  val () = _bput(out, "  page.known = input.send.call(wire, 'Target.getTargetInfo').then(({ targetInfo: info }) => { page.target = info.targetId; if (info.openerId && info.canAccessOpener) input.openers.set(info.targetId, info.openerId); }, () => { page.target = ''; });\n")
  val () = _bput(out, "  return page;\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const follow = (session) => {\n")
  val () = _bput(out, "  if (input.followed) return;\n")
  val () = _bput(out, "  try {\n")
  val () = _bput(out, "    const proto = Object.getPrototypeOf(session._connection.toImpl(session)._session);\n")
  val () = _bput(out, "    const send = proto.send; if (typeof send !== 'function') throw new Error('Playwright has no session send');\n")
  val () = _bput(out, "    input.send = send;\n")
  val () = _bput(out, "    proto.send = function (method, params) {\n")
  val () = _bput(out, "      if (!method.startsWith('Input.')) return send.call(this, method, params);\n")
  val () = _bput(out, "      const page = pageOf(this);\n")
  val () = _bput(out, "      const go = () => { const mark = {}; const over = () => input.sent.delete(mark); input.sent.set(mark, { method, target: page.target }); const answer = send.call(this, method, params); answer.then(over, over); return answer; };\n")
  val () = _bput(out, "      const turn = () => (isHeld(page.target) ? new Promise((resolve) => { input.waiting.push({ target: page.target, go: () => resolve(go()) }); }) : go());\n")
  (* until the page is known, input queues for it, in the order it was sent *)
  val () = _bput(out, "      if (page.target !== null && !page.queued) return turn();\n")
  val () = _bput(out, "      page.queued += 1; return page.known.then(() => { page.queued -= 1; return turn(); });\n")
  val () = _bput(out, "    };\n")
  val () = _bput(out, "    input.followed = true;\n")
  val () = _bput(out, "  } catch (e) { input.why = why(e); }\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const arm = async (page, chromium) => {\n")
  val () = _bput(out, "  const info = running();\n")
  val () = _bput(out, "  const armed = { session: null, scripts: new Map(), error: null, taking: false, debugging: false, withdrawn: false, target: '', timed: Boolean(info && info.tags.includes(TIMED_TAG)) };\n")
  val () = _bput(out, "  if (!chromium) { armed.error = 'not available: the browser is not Chromium (no DevTools session)'; return armed; }\n")
  val () = _bput(out, "  try {\n")
  val () = _bput(out, "    const session = await page.context().newCDPSession(page);\n")
  val () = _bput(out, "    armed.session = session; follow(session);\n")
  val () = _bput(out, "    if (input.followed) { const page = pageOf(session._connection.toImpl(session)._session); await page.known; armed.target = page.target; if (!page.target) input.why = 'the browser did not say which page it goes to'; }\n")
  val () = _bput(out, "    session.on('Debugger.scriptParsed', (e) => { if (e.url) armed.scripts.set(e.scriptId, e.url); });\n")
  val () = _bput(out, "    session.on('Debugger.paused', () => { if (!armed.taking) session.send('Debugger.resume').catch(() => {}); });\n")
  val () = _bput(out, "  } catch (e) { armed.session = null; armed.error = 'not available: ' + why(e); }\n")
  val () = _bput(out, "  return armed;\n")
  val () = _bput(out, "};\n")
  (* keyword: debugger point (bats-lang/pwa#400): the one point the debugger goes on, awaited by newPage *)
  val () = _bput(out, "const debugOn = (entry) => entry.debugged || (entry.debugged = (async () => {\n")
  val () = _bput(out, "  const armed = await entry.armed; if (!armed.session || armed.timed) return;\n")
  val () = _bput(out, "  await armed.session.send('Debugger.enable'); await armed.session.send('Debugger.setBreakpointsActive', { active: false }); armed.debugging = true;\n")
  val () = _bput(out, "})().catch((e) => say('hang evidence not available: the debugger was not turned on: ' + why(e))));\n")
  val () = _bput(out, "const profile = async (s) => {\n")
  val () = _bput(out, "  const first = [await within(s.send('Profiler.enable'), CMD_MS), await within(s.send('Profiler.start'), CMD_MS)];\n")
  val () = _bput(out, "  const bad = first.find((r) => !r.answered || r.error);\n")
  val () = _bput(out, "  if (bad) return 'not available: the profiler ' + (bad.error || 'did not answer');\n")
  val () = _bput(out, "  await pause(PROFILE_MS);\n")
  val () = _bput(out, "  const stopped = await within(s.send('Profiler.stop'), CMD_MS);\n")
  val () = _bput(out, "  if (!stopped.answered || stopped.error || !stopped.value) return 'not available: the profile ' + (stopped.error || 'was not returned');\n")
  val () = _bput(out, "  const rows = new Map();\n")
  val () = _bput(out, "  for (const node of stopped.value.profile.nodes) {\n")
  val () = _bput(out, "    const f = node.callFrame; const key = (f.functionName || '(anonymous)') + ' ' + f.url + ':' + (f.lineNumber + 1) + ':' + (f.columnNumber + 1);\n")
  val () = _bput(out, "    rows.set(key, (rows.get(key) || 0) + (node.hitCount || 0));\n")
  val () = _bput(out, "  }\n")
  val () = _bput(out, "  return { note: 'samples of the 2 s profile by function, most first', top: [...rows].sort((a, b) => b[1] - a[1]).slice(0, 15).map(([where, samples]) => ({ where, samples })) };\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const stacks = async (armed) => {\n")
  val () = _bput(out, "  if (!armed.session) return { pause: armed.error || 'not available: the page was not armed' };\n")
  val () = _bput(out, "  const s = armed.session; armed.taking = true;\n")
  val () = _bput(out, "  let leaving = !armed.debugging;\n")
  val () = _bput(out, "  try {\n")
  val () = _bput(out, "    if (leaving) {\n")
  val () = _bput(out, "      const on = await within(s.send('Debugger.enable'), CMD_MS);\n")
  val () = _bput(out, "      if (!on.answered || on.error) return { pause: 'not available: the debugger was off (' + (armed.timed ? 'a test tagged ' + TIMED_TAG : armed.withdrawn ? 'an earlier capture withdrew its pause' : 'a page the test did not get from newPage') + ') and Debugger.enable ' + (on.error || 'was not answered within ' + CMD_MS + ' ms'), profile: await profile(s) };\n")
  val () = _bput(out, "      await within(s.send('Debugger.setBreakpointsActive', { active: false }), CMD_MS);\n")
  val () = _bput(out, "    }\n")
  val () = _bput(out, "    if (!armed.target) return { pause: 'not asked: a paused page drops input, and the input sent to it cannot be followed: ' + input.why, profile: await profile(s) };\n")
  val () = _bput(out, "    const flying = [...input.sent.values()].filter((each) => sameRenderer(each.target, armed.target)).map((each) => each.method);\n")
  val () = _bput(out, "    if (flying.length) return { pause: 'not asked: a paused page drops input, and ' + flying.join(', ') + ' is not answered yet', profile: await profile(s) };\n")
  val () = _bput(out, "    const letGo = hold(armed.target);\n")
  val () = _bput(out, "    const paused = new Promise((resolve) => s.once('Debugger.paused', resolve));\n")
  val () = _bput(out, "    const sent = await within(s.send('Debugger.pause'), CMD_MS);\n")
  val () = _bput(out, "    const event = await within(paused, PAUSE_MS);\n")
  val () = _bput(out, "    if (event.answered) {\n")
  val () = _bput(out, "      const resumed = s.send('Debugger.resume'); resumed.then(letGo, letGo); await within(resumed, CMD_MS);\n")
  val () = _bput(out, "      const frames = event.value.callFrames.slice(0, 40).map((f) => ({ function: f.functionName || '(anonymous)', url: f.url || armed.scripts.get(f.location.scriptId) || '', line: f.location.lineNumber + 1, column: f.location.columnNumber + 1 }));\n")
  val () = _bput(out, "      return { pause: { reason: event.value.reason, frames } };\n")
  val () = _bput(out, "    }\n")
  (* V8 keeps a pause it could not take yet: turning the debugger off withdraws it, and input waits for that *)
  val () = _bput(out, "    armed.taking = false; armed.debugging = false; armed.withdrawn = true; leaving = false;\n")
  val () = _bput(out, "    s.send('Debugger.disable').then(letGo, letGo);\n")
  val () = _bput(out, "    return { pause: 'not available: no pause within ' + PAUSE_MS + ' ms (the command ' + (sent.answered ? 'was answered' : 'was not answered') + ')', profile: await profile(s) };\n")
  val () = _bput(out, "  } catch (e) { return { pause: 'not available: ' + why(e) }; } finally { armed.taking = false; if (leaving) await within(s.send('Debugger.disable'), CMD_MS); }\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const running = () => {\n")
  val () = _bput(out, "  try {\n")
  val () = _bput(out, "    const i = require(require.resolve('@playwright/test', { paths: [process.cwd()] })).test.info();\n")
  val () = _bput(out, "    return { id: i.testId, title: i.titlePath.join(' '), project: (i.project && i.project.name) || 'test', timeout: i.timeout, tags: Array.isArray(i.tags) ? i.tags : [] };\n")
  val () = _bput(out, "  } catch (e) { return null; }\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const numbers = new Map();\n")
  val () = _bput(out, "const evidenceBase = (info) => {\n")
  val () = _bput(out, "  const name = ((info ? info.project + '-' + info.title : 'outside-a-test').replace(/[^A-Za-z0-9._-]+/g, '-').slice(0, 100)) || 'test';\n")
  val () = _bput(out, "  const n = (numbers.get(name) || 0) + 1; numbers.set(name, n);\n")
  val () = _bput(out, "  return path.resolve(DIR, name + '-' + n);\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const write = (file, body, reason) => {\n")
  val () = _bput(out, "  try { fs.mkdirSync(DIR, { recursive: true }); fs.writeFileSync(file + '.tmp', JSON.stringify(body, null, 2)); fs.renameSync(file + '.tmp', file); if (reason) say('hang evidence: ' + file + ' (' + reason + ')'); } catch (e) { say('hang evidence not available: cannot write ' + file + ': ' + why(e)); }\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const cp = require('child_process');\n")
  val () = _bput(out, "const NL = String.fromCharCode(10), QUOTE = String.fromCharCode(34);\n")
  val () = _bput(out, "const OUTPUT_MAX = 16777216, HELPER_MS = 5000, FALLBACK_MS = 10000, GDB_S = 15, CORE_S = 15, FROZEN_CPU_S = 0.1, CPU_WINDOW_MS = 1000, FRAMES = 40, MOST_RENDERERS = 6, MOST_OTHERS = 4;\n")
  val () = _bput(out, "const CORE_MAX_BYTES = 268435456, QUIET_MIN_BYTES = 16777216, QUIET_MOST = 200, LOG_LINES = 40, READ_MOST = 2000;\n")
  val () = _bput(out, "const GDB_MS = (GDB_S + CORE_S) * 1000 + 2000;\n")
  val () = _bput(out, "const text = (value) => String(value == null ? '' : value);\n")
  val () = _bput(out, "const clip = (value, most) => { const t = text(value); return t.length > most ? t.slice(0, most) + NL + '... (' + (t.length - most) + ' more characters cut)' : t; };\n")
  val () = _bput(out, "const oneLine = (value) => text(value).split(NL).join(' ').trim();\n")
  val () = _bput(out, "const isRoot = typeof process.getuid === 'function' && process.getuid() === 0;\n")
  val () = _bput(out, "const find = (tool) => {\n")
  val () = _bput(out, "  for (const dir of text(process.env.PATH).split(path.delimiter)) {\n")
  val () = _bput(out, "    if (!dir) continue;\n")
  val () = _bput(out, "    const file = path.join(dir, tool);\n")
  val () = _bput(out, "    try { fs.accessSync(file, fs.constants.X_OK); if (fs.statSync(file).isFile()) return file; } catch (e) { /* not in this directory */ }\n")
  val () = _bput(out, "  }\n")
  val () = _bput(out, "  return null;\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const run = (command, args, ms) => new Promise((resolve) => {\n")
  val () = _bput(out, "  const started = Date.now();\n")
  val () = _bput(out, "  const done = (outcome) => resolve({ ok: false, code: 'error', stdout: '', stderr: '', timedOut: false, ...outcome, ms: Date.now() - started });\n")
  val () = _bput(out, "  let child;\n")
  val () = _bput(out, "  try {\n")
  val () = _bput(out, "    // spawn and not execFile, which does not pass detached on: the group this command leads is what the limit ends\n")
  val () = _bput(out, "    child = cp.spawn(command, args, { detached: true, stdio: ['ignore', 'pipe', 'pipe'] });\n")
  val () = _bput(out, "  } catch (e) { done({ error: why(e) }); return; }\n")
  val () = _bput(out, "  const said = { stdout: '', stderr: '' };\n")
  val () = _bput(out, "  let timedOut = false, tooLong = false;\n")
  val () = _bput(out, "  const end = () => {\n")
  val () = _bput(out, "    try { process.kill(-child.pid, 'SIGKILL'); } catch (e) { /* the group is gone, or it is root's and the timeout inside sudo ends it */ }\n")
  val () = _bput(out, "    // a process that left the group can hold the pipes open, and close waits for them\n")
  val () = _bput(out, "    child.stdout.destroy(); child.stderr.destroy();\n")
  val () = _bput(out, "  };\n")
  val () = _bput(out, "  const timer = setTimeout(() => { timedOut = true; end(); }, ms);\n")
  val () = _bput(out, "  for (const name of ['stdout', 'stderr']) {\n")
  val () = _bput(out, "    child[name].setEncoding('utf8');\n")
  val () = _bput(out, "    child[name].on('data', (part) => {\n")
  val () = _bput(out, "      said[name] += part;\n")
  val () = _bput(out, "      if (said[name].length > OUTPUT_MAX) { said[name] = said[name].slice(0, OUTPUT_MAX); tooLong = true; end(); }\n")
  val () = _bput(out, "    });\n")
  val () = _bput(out, "  }\n")
  val () = _bput(out, "  child.once('error', (e) => { clearTimeout(timer); done({ ...said, code: String(e.code || 'error'), error: why(e) }); });\n")
  val () = _bput(out, "  child.once('close', (status, signal) => {\n")
  val () = _bput(out, "    clearTimeout(timer);\n")
  val () = _bput(out, "    const ok = status === 0 && !timedOut && !tooLong;\n")
  val () = _bput(out, "    const error = ok ? undefined : tooLong ? command + ' wrote more than ' + OUTPUT_MAX + ' characters' : why(new Error('Command failed: ' + [command, ...args].join(' ') + '\\n' + said.stderr));\n")
  val () = _bput(out, "    done({ ...said, ok, code: tooLong ? 'ERR_CHILD_PROCESS_STDIO_MAXBUFFER' : status === null ? String(signal || 'error') : status, timedOut, error });\n")
  val () = _bput(out, "  });\n")
  val () = _bput(out, "});\n")
  val () = _bput(out, "const rooted = (args, ms) => {\n")
  val () = _bput(out, "  const limited = ['timeout', '-s', 'KILL', String(Math.max(1, Math.floor(ms / 1000) - 2)), ...args];\n")
  val () = _bput(out, "  return isRoot ? limited : ['sudo', '-n', ...limited];\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const runRoot = (args, ms) => { const full = rooted(args, ms); return run(full[0], full.slice(1), ms); };\n")
  val () = _bput(out, "const unavailable = (outcome, what) => 'not available: ' + (clip(oneLine(outcome.stderr), 200) || outcome.error || what);\n")
  val () = _bput(out, "const parseMaps = (input, exe) => {\n")
  val () = _bput(out, "  const bases = new Map(); const regions = [];\n")
  val () = _bput(out, "  for (const line of text(input).split(NL)) {\n")
  val () = _bput(out, "    const f = line.trim().split(/ +/);\n")
  val () = _bput(out, "    if (f.length < 5 || f[0].indexOf('-') < 0) continue;\n")
  val () = _bput(out, "    const [lo, hi] = f[0].split('-');\n")
  val () = _bput(out, "    const name = f.slice(5).join(' ').replace(/ [(]deleted[)]$/, '');\n")
  val () = _bput(out, "    const file = name.startsWith('/') ? name : null;\n")
  val () = _bput(out, "    regions.push({ start: BigInt('0x' + lo), end: BigInt('0x' + hi), file: file || (f[1].indexOf('x') >= 0 ? '(anonymous executable memory)' : null) });\n")
  val () = _bput(out, "    if (file && BigInt('0x' + f[2]) === 0n && (!bases.has(file) || BigInt('0x' + lo) < BigInt('0x' + bases.get(file)))) bases.set(file, lo);\n")
  val () = _bput(out, "  }\n")
  val () = _bput(out, "  return { exeBase: bases.get(exe) || null, modules: [...bases].map(([file, base]) => ({ path: file, base })), regions };\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const locate = (line, maps) => {\n")
  val () = _bput(out, "  const found = /^#[0-9]+ +(0x[0-9a-f]+)/.exec(line); const frame = { text: line };\n")
  val () = _bput(out, "  if (!found || !maps) return frame;\n")
  val () = _bput(out, "  frame.pc = found[1];\n")
  val () = _bput(out, "  const pc = BigInt(found[1]);\n")
  val () = _bput(out, "  const region = maps.regions.find((r) => pc >= r.start && pc < r.end);\n")
  val () = _bput(out, "  frame.module = region ? region.file : null;\n")
  val () = _bput(out, "  const module = region && region.file && maps.modules.find((m) => m.path === region.file);\n")
  val () = _bput(out, "  if (module) frame.offset = '0x' + (pc - BigInt('0x' + module.base)).toString(16);\n")
  val () = _bput(out, "  return frame;\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const parseGdb = (input, pid, maps) => {\n")
  val () = _bput(out, "  const threads = []; let current = null;\n")
  val () = _bput(out, "  for (const line of text(input).split(NL)) {\n")
  val () = _bput(out, "    if (line.startsWith('Thread ') && line.trimEnd().endsWith('):')) {\n")
  val () = _bput(out, "      const lwp = /LWP ([0-9]+)/.exec(line); const first = line.indexOf(QUOTE); const last = line.lastIndexOf(QUOTE);\n")
  val () = _bput(out, "      current = { number: Number(line.slice(7, line.indexOf(' ', 7))), lwp: lwp ? Number(lwp[1]) : null, name: first >= 0 && last > first ? line.slice(first + 1, last) : null, frames: [] };\n")
  val () = _bput(out, "      threads.push(current);\n")
  val () = _bput(out, "    } else if (current && /^#[0-9]+ /.test(line)) current.frames.push(locate(line.trim(), maps));\n")
  val () = _bput(out, "  }\n")
  val () = _bput(out, "  return { threads, mainThread: threads.find((t) => t.lwp === pid) || null };\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const FRAME_LINE = /^(#0 |0x[0-9a-f]+: )/m;\n")
  val () = _bput(out, "const parseCgroup = (input) => { const line = text(input).split(NL).find((l) => l.startsWith('0::')); return line ? line.slice(3).trim() : null; };\n")
  val () = _bput(out, "const readSmall = (file) => { try { return fs.readFileSync(file, 'utf8').slice(0, READ_MOST).trim(); } catch (e) { return 'not available: ' + String((e && e.code) || e); } };\n")
  val () = _bput(out, "const CGROUP_FILES = ['memory.events', 'memory.current', 'memory.max', 'cpu.stat', 'cgroup.freeze'];\n")
  val () = _bput(out, "const cgroupEvidence = (pid, roots = {}) => {\n")
  val () = _bput(out, "  const where = parseCgroup(readSmall(path.join(roots.proc || '/proc', String(pid), 'cgroup')));\n")
  val () = _bput(out, "  if (!where) return { pid, cgroup: 'not available: no cgroup v2 line in /proc/' + pid + '/cgroup' };\n")
  val () = _bput(out, "  const dir = path.join(roots.cgroup || '/sys/fs/cgroup', where); const files = {};\n")
  val () = _bput(out, "  for (const name of CGROUP_FILES) files[name] = readSmall(path.join(dir, name));\n")
  val () = _bput(out, "  return { pid, path: where, files };\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const LOG_PATTERN = /out of memory|oom-kill|oom_reaper|killed process|hung task|blocked for more than|segfault|general protection|call trace|bug:|soft lockup/i;\n")
  val () = _bput(out, "const parseKernelLog = (input) => { const matched = text(input).split(NL).filter((l) => LOG_PATTERN.test(l)); return { lines: matched.slice(-LOG_LINES), matched: matched.length }; };\n")
  val () = _bput(out, "const kernelLog = async () => {\n")
  val () = _bput(out, "  const dmesg = find('dmesg');\n")
  val () = _bput(out, "  if (!dmesg) return 'not available: dmesg is not installed';\n")
  val () = _bput(out, "  const out = await runRoot([dmesg], HELPER_MS);\n")
  val () = _bput(out, "  return out.ok ? parseKernelLog(out.stdout) : unavailable(out, 'dmesg gave no output');\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const cpuOver = (before, after, ms) => after.map((p) => { const e = before.find((o) => o.id === p.id); return { pid: p.id, type: p.type, cpuSeconds: e ? Number((p.cpuTime - e.cpuTime).toFixed(3)) : null, overSeconds: ms / 1000 }; });\n")
  val () = _bput(out, "const frozenOf = (processes) => {\n")
  val () = _bput(out, "  const renderers = processes.filter((p) => p.type === 'renderer' && p.cpuSeconds !== null);\n")
  val () = _bput(out, "  return { renderers, busy: renderers.filter((p) => p.cpuSeconds >= FROZEN_CPU_S) };\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const processCpu = async (browser) => {\n")
  val () = _bput(out, "  let session;\n")
  val () = _bput(out, "  try {\n")
  val () = _bput(out, "    session = (await within(browser.newBrowserCDPSession(), CMD_MS)).value;\n")
  val () = _bput(out, "    if (!session) return 'not available: no DevTools session of the browser';\n")
  val () = _bput(out, "    const read = async () => { const r = await within(session.send('SystemInfo.getProcessInfo'), CMD_MS); return r.value ? r.value.processInfo : null; };\n")
  val () = _bput(out, "    const before = await read(); await pause(CPU_WINDOW_MS); const after = await read();\n")
  val () = _bput(out, "    if (!before || !after) return 'not available: SystemInfo.getProcessInfo did not answer';\n")
  val () = _bput(out, "    return cpuOver(before, after, CPU_WINDOW_MS);\n")
  val () = _bput(out, "  } catch (e) { return 'not available: ' + why(e); } finally { if (session) session.detach().catch(() => {}); }\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const kernelTasks = async (pid) => {\n")
  val () = _bput(out, "  let tids = [];\n")
  val () = _bput(out, "  try { tids = fs.readdirSync('/proc/' + pid + '/task'); } catch (e) { return 'not available: ' + String((e && e.code) || e); }\n")
  val () = _bput(out, "  const read = (tid, file) => { try { return fs.readFileSync('/proc/' + pid + '/task/' + tid + '/' + file, 'utf8').trim(); } catch (e) { return '(' + ((e && e.code) || e) + ')'; } };\n")
  val () = _bput(out, "  const tasks = tids.map((tid) => { const stat = read(tid, 'stat'); return { tid: Number(tid), comm: read(tid, 'comm'), state: stat.slice(stat.lastIndexOf(')') + 2, stat.lastIndexOf(')') + 3), wchan: read(tid, 'wchan'), syscall: read(tid, 'syscall'), kernelStack: read(tid, 'stack') }; });\n")
  val () = _bput(out, "  const denied = tasks.filter((t) => /^[(](EACCES|EPERM)/.test(t.kernelStack));\n")
  val () = _bput(out, "  if (denied.length) {\n")
  val () = _bput(out, "    const tail = find('tail');\n")
  val () = _bput(out, "    const out = tail ? await runRoot([tail, '-v', '-n', '+1', ...denied.map((t) => '/proc/' + pid + '/task/' + t.tid + '/stack')], HELPER_MS) : null;\n")
  val () = _bput(out, "    for (const t of denied) {\n")
  val () = _bput(out, "      const block = out && out.stdout.split('==> ').find((b) => b.startsWith('/proc/' + pid + '/task/' + t.tid + '/stack <=='));\n")
  val () = _bput(out, "      t.kernelStack = block ? block.slice(block.indexOf(NL) + 1).trim() : (out ? unavailable(out, 'not read') : 'not available: tail is not installed');\n")
  val () = _bput(out, "    }\n")
  val () = _bput(out, "  }\n")
  val () = _bput(out, "  return tasks;\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const quietRanges = (pid) => {\n")
  val () = _bput(out, "  const ranges = []; let current = null;\n")
  val () = _bput(out, "  let input = '';\n")
  val () = _bput(out, "  try { input = fs.readFileSync('/proc/' + pid + '/smaps', 'utf8'); } catch (e) { return ranges; }\n")
  val () = _bput(out, "  for (const line of input.split(NL)) {\n")
  val () = _bput(out, "    const head = /^([0-9a-f]+)-([0-9a-f]+) [^ ]+ /.exec(line);\n")
  val () = _bput(out, "    if (head) current = { start: BigInt('0x' + head[1]), end: BigInt('0x' + head[2]) };\n")
  val () = _bput(out, "    else if (current && line.startsWith('Rss:')) { if (/^Rss: +0 kB/.test(line) && current.end - current.start >= BigInt(QUIET_MIN_BYTES)) ranges.push(current); current = null; }\n")
  val () = _bput(out, "  }\n")
  val () = _bput(out, "  return ranges.slice(0, QUIET_MOST);\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const gdbStacks = async (gdb, pid, maps, corePath) => {\n")
  val () = _bput(out, "  const prlimit = corePath ? find('prlimit') : null;\n")
  val () = _bput(out, "  const core = prlimit ? corePath : null;\n")
  val () = _bput(out, "  const args = [gdb, '-batch', '-nx', '-q', '-iex', 'set auto-load off', '-iex', 'set debuginfod enabled off', '-iex', 'set pagination off', '-iex', 'set confirm off',\n")
  val () = _bput(out, "    '-iex', 'set print frame-info location-and-address', '-ex', 'info threads', '-ex', 'thread apply all bt ' + FRAMES,\n")
  val () = _bput(out, "    ...(core ? ['-ex', 'set scheduler-locking on'] : []),\n")
  val () = _bput(out, "    ...(core ? quietRanges(pid).flatMap((r) => ['-ex', 'call (int)madvise(' + r.start + 'UL, ' + (r.end - r.start) + 'UL, 16)']) : []),\n")
  val () = _bput(out, "    ...(core ? ['-ex', 'generate-core-file ' + core] : []), '-p', String(pid)];\n")
  val () = _bput(out, "  const out = await runRoot(core ? [prlimit, '--fsize=' + CORE_MAX_BYTES, '--', ...args] : args, GDB_MS);\n")
  val () = _bput(out, "  if (!out.ok) { try { process.kill(pid, 'SIGCONT'); } catch (e) { await runRoot(['kill', '-CONT', String(pid)], HELPER_MS); } }\n")
  val () = _bput(out, "  const parsed = parseGdb(out.stdout, pid, maps);\n")
  val () = _bput(out, "  const frames = parsed.mainThread ? parsed.mainThread.frames.length : 0;\n")
  val () = _bput(out, "  let coreNote = prlimit ? 'not available: gdb did not write the core' : 'not available: prlimit is not installed (the core is bounded by it)';\n")
  val () = _bput(out, "  const callsFailed = (out.stderr.match(/Evaluation of the expression containing the function/g) || []).length;\n")
  val () = _bput(out, "  if (core && callsFailed) coreNote = 'not available: ' + callsFailed + ' of the calls that leave the empty reservations out of the dump failed (a stopped process cannot run a call), so the dump would be the whole address space and the file is removed';\n")
  val () = _bput(out, "  else if (core && out.stdout.indexOf('Saved corefile') >= 0) {\n")
  val () = _bput(out, "    try {\n")
  val () = _bput(out, "      const bytes = fs.statSync(core).size; const magic = Buffer.alloc(4); const fd = fs.openSync(core, 'r'); try { fs.readSync(fd, magic, 0, 4, 0); } finally { fs.closeSync(fd); }\n")
  val () = _bput(out, "      coreNote = bytes <= CORE_MAX_BYTES && magic.toString('latin1') === String.fromCharCode(127) + 'ELF' ? { file: core, bytes } : 'not available: the file gdb wrote is not a core of at most ' + CORE_MAX_BYTES + ' bytes';\n")
  val () = _bput(out, "    } catch (e) { coreNote = 'not available: ' + why(e); }\n")
  val () = _bput(out, "  }\n")
  val () = _bput(out, "  if (core && typeof coreNote === 'string') { try { fs.unlinkSync(core); } catch (e) { /* none was written */ } }\n")
  val () = _bput(out, "  return { ok: frames > 0, exitCode: out.code, timedOut: out.timedOut, ms: out.ms, stderr: clip(out.stderr, 2000), threadCount: parsed.threads.length, mainThread: parsed.mainThread, threads: parsed.threads, core: coreNote };\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const fallbackStacks = async (pid) => {\n")
  val () = _bput(out, "  const tried = [];\n")
  val () = _bput(out, "  for (const [tool, args] of [['eu-stack', ['-p', String(pid), '-m', '-n', String(FRAMES)]], ['pstack', [String(pid)]]]) {\n")
  val () = _bput(out, "    const file = find(tool);\n")
  val () = _bput(out, "    if (!file) { tried.push({ tool, stacks: 'not available: ' + tool + ' is not installed' }); continue; }\n")
  val () = _bput(out, "    const out = await runRoot([file, ...args], FALLBACK_MS);\n")
  val () = _bput(out, "    const ok = FRAME_LINE.test(out.stdout);\n")
  val () = _bput(out, "    tried.push({ tool, ok, exitCode: out.code, text: ok ? clip(out.stdout, 100000) : unavailable(out, tool + ' printed no frames') });\n")
  val () = _bput(out, "    if (ok) break;\n")
  val () = _bput(out, "  }\n")
  val () = _bput(out, "  return tried;\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const stacksOf = async (pid, corePath, useGdb) => {\n")
  val () = _bput(out, "  const result = { pid };\n")
  val () = _bput(out, "  let exe = null;\n")
  val () = _bput(out, "  try { exe = fs.readlinkSync('/proc/' + pid + '/exe').replace(/ [(]deleted[)]$/, ''); } catch (e) { result.exe = 'not available: ' + String((e && e.code) || e); }\n")
  val () = _bput(out, "  let maps = null;\n")
  val () = _bput(out, "  if (exe) {\n")
  val () = _bput(out, "    result.exe = exe;\n")
  val () = _bput(out, "    try { maps = parseMaps(fs.readFileSync('/proc/' + pid + '/maps', 'utf8'), exe); result.maps = { exeBase: maps.exeBase, modules: maps.modules }; } catch (e) { result.maps = 'not available: ' + String((e && e.code) || e); }\n")
  val () = _bput(out, "  }\n")
  val () = _bput(out, "  result.cgroup = cgroupEvidence(pid);\n")
  val () = _bput(out, "  if (useGdb) result.kernel = await kernelTasks(pid);\n")
  val () = _bput(out, "  const gdb = useGdb ? find('gdb') : null;\n")
  val () = _bput(out, "  if (gdb) result.gdb = await gdbStacks(gdb, pid, maps, corePath);\n")
  val () = _bput(out, "  else result.gdb = useGdb ? 'not available: gdb is not installed' : 'not used: gdb is for the renderers';\n")
  val () = _bput(out, "  if (!(result.gdb && result.gdb.ok)) result.fallback = await fallbackStacks(pid);\n")
  val () = _bput(out, "  return result;\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "const nativeEvidence = async (browser, coreBase) => {\n")
  val () = _bput(out, "  const out = { note: 'taken when the page does not answer: every renderer of the browser idle over 1 s is taken as frozen; stacks by gdb, else eu-stack, else pstack; a part the machine lacks reads not available' };\n")
  val () = _bput(out, "  const processes = await processCpu(browser);\n")
  val () = _bput(out, "  out.processes = processes;\n")
  val () = _bput(out, "  if (!Array.isArray(processes)) { out.stacks = processes; return out; }\n")
  val () = _bput(out, "  const { renderers, busy } = frozenOf(processes);\n")
  val () = _bput(out, "  out.frozenBelowCpuSeconds = FROZEN_CPU_S;\n")
  val () = _bput(out, "  if (busy.length) out.stacks = 'not taken: renderer ' + busy.map((p) => p.pid + ' used ' + p.cpuSeconds + ' s of CPU').join(', ') + ' over 1 s, so the page is presumed busy, not frozen';\n")
  val () = _bput(out, "  else if (!renderers.length) out.stacks = 'not available: the browser reported no renderer';\n")
  val () = _bput(out, "  else {\n")
  val () = _bput(out, "    out.renderers = await Promise.all(renderers.slice(0, MOST_RENDERERS).map((p) => stacksOf(p.pid, coreBase + '-' + p.pid + '.core', true).catch((e) => ({ pid: p.pid, error: why(e) }))));\n")
  val () = _bput(out, "    out.others = await Promise.all(processes.filter((p) => p.type !== 'renderer').slice(0, MOST_OTHERS).map((p) => stacksOf(p.pid, null, false).catch((e) => ({ pid: p.pid, error: why(e) }))));\n")
  val () = _bput(out, "  }\n")
  val () = _bput(out, "  out.kernelLog = await kernelLog();\n")
  val () = _bput(out, "  return out;\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "module.exports = { stacksOf, run, rooted, parseMaps, parseGdb, parseCgroup, cgroupEvidence, parseKernelLog, cpuOver, frozenOf, locate };\n")
  val () = _bput(out, "const watch = (browser) => {\n")
  val () = _bput(out, "  const chromium = browser.browserType().name() === 'chromium';\n")
  val () = _bput(out, "  const pages = new Map(); const started = new Map(); const samples = [];\n")
  val () = _bput(out, "  let stopped = false;\n")
  val () = _bput(out, "  browser.on('disconnected', () => { stopped = true; });\n")
  val () = _bput(out, "  const capture = async (page, entry, kind, reason) => {\n")
  val () = _bput(out, "    if (entry.kinds.has(kind)) return;\n")
  val () = _bput(out, "    entry.kinds.add(kind);\n")
  val () = _bput(out, "    const info = running();\n")
  val () = _bput(out, "    const armed = (await within(entry.armed, CMD_MS)).value || { session: null, scripts: new Map(), error: 'not available: the page stopped answering before its debugger was enabled' };\n")
  val () = _bput(out, "    let url = ''; try { url = page.url(); } catch (e) { url = 'not available: ' + why(e); }\n")
  val () = _bput(out, "    const debug = !armed.session ? 'not armed (the pause says why)' : armed.timed ? 'off from the page creation (a test tagged ' + TIMED_TAG + ', bats-lang/pwa#377), enabled for this capture' : armed.debugging ? 'on before newPage returned the page (bats-lang/pwa#400)' : armed.withdrawn ? 'off since an earlier capture withdrew its pause, enabled for this capture' : 'off: a page the test did not get from newPage (a popup, or one the scan found), enabled for this capture';\n")
  val () = _bput(out, "    const found = await stacks(armed);\n")
  val () = _bput(out, "    const base = evidenceBase(info); const file = base + '.json';\n")
  val () = _bput(out, "    const body = { reason, at: new Date().toISOString(), test: info && info.title, project: info && info.project, url, pageAgeMs: Date.now() - entry.seenAt, debugger: debug, ...found, history: entry.history.snapshot(), runnerLoad: { now: loadNow(), last: samples.slice() } };\n")
  val () = _bput(out, "    write(file, body, reason);\n")
  val () = _bput(out, "    const answers = kind === 'answer' ? false : (await within(page.evaluate(() => 1), CMD_MS)).answered;\n")
  val () = _bput(out, "    body.native = answers ? 'not taken: the page answers an evaluate' : await nativeEvidence(browser, base).catch((e) => 'not available: ' + why(e));\n")
  val () = _bput(out, "    write(file, body, null);\n")
  val () = _bput(out, "  };\n")
  val () = _bput(out, "  const probe = async (page, entry) => {\n")
  val () = _bput(out, "    while (!stopped && !page.isClosed()) {\n")
  val () = _bput(out, "      const answer = await within(page.evaluate(() => 1), ANSWER_MS);\n")
  val () = _bput(out, "      if (stopped || page.isClosed()) return;\n")
  val () = _bput(out, "      if (!answer.answered) { await capture(page, entry, 'answer', 'page did not answer an evaluate within ' + ANSWER_MS / 1000 + ' s'); return; }\n")
  val () = _bput(out, "      await pause(PROBE_MS);\n")
  val () = _bput(out, "    }\n")
  val () = _bput(out, "  };\n")
  val () = _bput(out, "  const track = (page) => {\n")
  val () = _bput(out, "    if (pages.has(page)) return pages.get(page);\n")
  val () = _bput(out, "    const entry = { seenAt: Date.now(), history: keepHistory(page), kinds: new Set() };\n")
  val () = _bput(out, "    entry.armed = arm(page, chromium); pages.set(page, entry);\n")
  val () = _bput(out, "    probe(page, entry).catch((e) => say('hang evidence not available: ' + why(e)));\n")
  val () = _bput(out, "    return entry;\n")
  val () = _bput(out, "  };\n")
  val () = _bput(out, "  const scan = () => { for (const context of browser.contexts()) for (const page of context.pages()) track(page); };\n")
  val () = _bput(out, "  if (typeof browser.newContext === 'function') {\n")
  val () = _bput(out, "    const make = browser.newContext;\n")
  val () = _bput(out, "    browser.newContext = async function (...args) {\n")
  val () = _bput(out, "      const context = await make.apply(this, args);\n")
  val () = _bput(out, "      try { context.on('page', track); } catch (e) { say('hang evidence not available: ' + why(e)); }\n")
  val () = _bput(out, "      const open = context.newPage;\n")
  val () = _bput(out, "      if (typeof open === 'function') context.newPage = async function (...more) { const page = await open.apply(this, more); await debugOn(track(page)); return page; };\n")
  val () = _bput(out, "      return context;\n")
  val () = _bput(out, "    };\n")
  val () = _bput(out, "  }\n")
  val () = _bput(out, "  const nearTimeout = () => {\n")
  val () = _bput(out, "    const info = running(); if (!info || !(info.timeout > 0)) return;\n")
  val () = _bput(out, "    if (!started.has(info.id)) started.set(info.id, Date.now());\n")
  val () = _bput(out, "    const left = info.timeout - (Date.now() - started.get(info.id));\n")
  val () = _bput(out, "    if (left > Math.min(MARGIN_MS, info.timeout / 3)) return;\n")
  val () = _bput(out, "    for (const [page, entry] of pages) if (!page.isClosed()) capture(page, entry, 'timeout', 'test is within ' + Math.max(0, Math.round(left / 1000)) + ' s of its timeout').catch((e) => say('hang evidence not available: ' + why(e)));\n")
  val () = _bput(out, "  };\n")
  val () = _bput(out, "  (async () => {\n")
  val () = _bput(out, "    while (!stopped) {\n")
  val () = _bput(out, "      try { scan(); samples.push(loadNow()); if (samples.length > 30) samples.shift(); nearTimeout(); } catch (e) { say('hang evidence not available: ' + why(e)); }\n")
  val () = _bput(out, "      await pause(SCAN_MS);\n")
  val () = _bput(out, "    }\n")
  val () = _bput(out, "  })();\n")
  val () = _bput(out, "};\n")
  val () = _bput(out, "try {\n")
  val () = _bput(out, "  const core = require(require.resolve('playwright-core', { paths: [process.cwd()] }));\n")
  val () = _bput(out, "  const proto = Object.getPrototypeOf(core.chromium);\n")
  val () = _bput(out, "  if (DIR && !proto.__pwaEvidence) {\n")
  val () = _bput(out, "    Object.defineProperty(proto, '__pwaEvidence', { value: true });\n")
  val () = _bput(out, "    const launch = proto.launch;\n")
  val () = _bput(out, "    proto.launch = async function (...args) {\n")
  val () = _bput(out, "      const browser = await launch.apply(this, args);\n")
  val () = _bput(out, "      try { watch(browser); } catch (e) { say('hang evidence not available: ' + why(e)); }\n")
  val () = _bput(out, "      return browser;\n")
  val () = _bput(out, "    };\n")
  val () = _bput(out, "  }\n")
  val () = _bput(out, "} catch (e) { say('hang evidence not available: ' + why(e)); }\n")
in () end

(* PWA_TEST_EVIDENCE_DIR=<the --evidence directory>, else pwa-evidence
   (bats-lang/pwa#230). evidence consumed. *)
fn _evidence_entry (given: bool, evidence: $B.builder_v): $P.arg_entry =
  if ~given then let
    val () = $B.builder_free(evidence)
  in _arg_s("PWA_TEST_EVIDENCE_DIR=pwa-evidence") end
  else let
    var dir : $B.builder_v = $B.create()
    val () = _bput(dir, "PWA_TEST_EVIDENCE_DIR=")
    val @(ea, ek) = $B.to_arr(evidence)
    val @(fz_e, bv_e) = $A.freeze<byte>(ea)
    val () = _put_range(bv_e, 0, ek, 524288, dir)
    val () = $A.drop<byte>(fz_e, bv_e)
    val () = $A.free<byte>($A.thaw<byte>(fz_e))
  in _arg(dir) end

(* Runs the keeper for one run of Playwright: its end *)
fn _run (kind: run_kind, workers: int): run_end = let
  val buf = $A.alloc<byte>(4096)
  val k = _args(buf)
  val @(fz_b, bv_b) = $A.freeze<byte>(buf)
  val opts = _nat(_options_start(bv_b, k))
  var timings : $B.builder_v = $B.create()
  val timed = _option_from("--timings", bv_b, opts, k, timings)
  var evidence : $B.builder_v = $B.create()
  val evidenced = _option_from("--evidence", bv_b, opts, k, evidence)
  val user = _nat(_after_dashes(bv_b, opts, k))
  (* node -e KEEPER dist/pwa <playwright> test <ours...> <the user's...>, reversed *)
  var pw : $B.builder_v = $B.create()
  val _ = _playwright(pw)
  val acc = $L.list_vt_cons(_arg_s("test"), $L.list_vt_cons(_arg(pw),
    $L.list_vt_cons(_arg_s("dist/pwa"), $L.list_vt_cons(_arg_s(KEEPER),
    $L.list_vt_cons(_arg_s("-e"), $L.list_vt_cons(_arg_s("node"), $L.list_vt_nil()))))))
  val acc = (case+ kind of
    | SerialRun() => $L.list_vt_cons(_arg_s("--pass-with-no-tests"), $L.list_vt_cons(_workers_arg(1),
        $L.list_vt_cons(_arg_s(TIMED_TAG), $L.list_vt_cons(_arg_s("--grep"), acc))))
    | ParallelRun() => $L.list_vt_cons(_arg_s("--pass-with-no-tests"), $L.list_vt_cons(_workers_arg(workers),
        $L.list_vt_cons(_arg_s(TIMED_TAG), $L.list_vt_cons(_arg_s("--grep-invert"), acc))))
    | AsGiven() => $L.list_vt_cons(_workers_arg(workers), acc)): $L.listv($P.arg_entry)
  val acc = (if timed then $L.list_vt_cons(_arg_s("--reporter=list,json"), acc) else acc): $L.listv($P.arg_entry)
  val @(acc, _) = _push_user(bv_b, user, k, acc, false)
  val () = $A.drop<byte>(fz_b, bv_b)
  val () = $A.free<byte>($A.thaw<byte>(fz_b))
  (* the environment: the browsers' location, and the timings' file *)
  var bp : $B.builder_v = $B.create()
  val () = _bput(bp, "PLAYWRIGHT_BROWSERS_PATH=")
  val () = _browsers_dir(bp)
  var source : $B.builder_v = $B.create()
  val () = _bput(source, "PWA_TEST_WATCH_SOURCE=")
  val () = _watch_source(source)
  val env = $L.list_vt_cons(_arg(bp), $L.list_vt_cons(_evidence_entry(evidenced, evidence), $L.list_vt_cons(_arg(source), _json_entries(timed, kind, timings))))
  val @(nul_x | x) = $P.path_of_string_proved("node")
  val @(fz_x, bv_x) = $A.barr_freeze(x)
  val ended = (case+ $P.spawn_inherit_env_with_proved(nul_x | bv_x, _rev(acc, $L.list_vt_nil()), env,
      $P.pipe_new(), $P.inherit(), $P.inherit()) of
    | ~$R.ok(sp) => let
        val+ ~$P.spawn_pipes_mk(child, sin_p, sout_p, serr_p) = sp
        val () = $P.pipe_end_close(sout_p)
        val () = $P.pipe_end_close(serr_p)
        (* sin_p, the keeper's stdin, stays open until it ends: its end,
           at gen-pwa's end however it comes, is what stops the keeper *)
        val ec = (case+ $P.child_wait_outcome(child) of
          | ~$P.child_exited(n) => _end_of(n)
          | ~$P.child_signaled(_) => KeeperStatusUnread()
          | ~$P.child_wait_failed(_) => KeeperStatusUnread()
          | ~$P.child_wait_unexpected(_) => KeeperStatusUnread()): run_end
        val () = $P.pipe_end_close(sin_p)
      in ec end
    | ~$R.err(_) => KeeperAbsent()): run_end
  val () = $A.cborrow_drop(fz_x, bv_x)
  val () = $A.barr_free($A.barr_thaw(fz_x))
in ended end

(* Says how a run ended: whether it passed *)
fn _said {sn:nat} (name: string sn, e: run_end): bool = let
  var m : $B.builder_v = $B.create()
  val () = _bput(m, "gen-pwa test: ")
  val () = _bput(m, name)
  val passed = (case+ e of RunPassed() => true | _ => false): bool
  val () = (case+ e of
    | RunPassed() => _bput(m, ": passed\n")
    | RunFailed() => _bput(m, ": tests failed\n")
    | ServeFailed() => _bput(m, ": dist/pwa could not be served (see above)\n")
    | PlaywrightAbsent() => _bput(m, ": Playwright could not be started (npm install, or set PWA_TEST_PLAYWRIGHT)\n")
    | RunStopped() => _bput(m, ": stopped\n")
    | KeeperAbsent() => _bput(m, ": node could not be started\n")
    | KeeperStatusUnread() => _bput(m, ": its exit status could not be read (killed by a signal, or waitpid failed), so how the run ended is not known\n"))
  val () = _say(m)
in passed end

(* ============================================================
   gen-pwa test
   ============================================================ *)

#pub fn gen_test_wanted (): bool

#pub fn gen_test_run (): int

implement gen_test_wanted () = let
  val buf = $A.alloc<byte>(4096)
  val k = _args(buf)
  val @(fz_b, bv_b) = $A.freeze<byte>(buf)
  val s = g1ofg0(_arg_end(bv_b, 0, k) + 1)
  val wanted = (if s < 0 then false
    else if s >= k then false
    else _is(bv_b, s, _arg_end(bv_b, s, k), "test", true)): bool
  val () = $A.drop<byte>(fz_b, bv_b)
  val () = $A.free<byte>($A.thaw<byte>(fz_b))
in wanted end

fun _drop_args {n:nat} .<n>. (xs: $L.list_vt($P.arg_entry, n)): void =
  case+ xs of
  | ~$L.list_vt_nil() => ()
  | ~$L.list_vt_cons(x, tl) => let
      val @(a, _) = x
      val () = $A.free<byte>(a)
    in _drop_args(tl) end

fn _say_s {sn:nat} (s: string sn): void = let
  var m : $B.builder_v = $B.create()
  val () = _bput(m, s)
in _say(m) end

(* before, then what b holds, then after, to stderr; b consumed *)
fn _say_line {sa,sb:nat} (before: string sa, b: $B.builder_v, after: string sb): void = let
  var m : $B.builder_v = $B.create()
  val () = _bput(m, before)
  val @(a, k) = $B.to_arr(b)
  val @(fz, bv) = $A.freeze<byte>(a)
  val () = _put_range(bv, 0, k, 524288, m)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
  val () = _bput(m, after)
in _say(m) end

(* Whether the user's arguments choose the tests or the workers *)
fn _user_chooses (): bool = let
  val buf = $A.alloc<byte>(4096)
  val k = _args(buf)
  val @(fz_b, bv_b) = $A.freeze<byte>(buf)
  val opts = _nat(_options_start(bv_b, k))
  val user = _nat(_after_dashes(bv_b, opts, k))
  val @(acc, chooses) = _push_user(bv_b, user, k, $L.list_vt_nil(), false)
  val () = _drop_args(acc)
  val () = $A.drop<byte>(fz_b, bv_b)
  val () = $A.free<byte>($A.thaw<byte>(fz_b))
in chooses end

(* Where gen-pwa's own options (argv[2] on, before "--") hold one that
   is not --timings <dir> or --evidence <dir>: its start, or ~1 when they are
   all known *)
fun _unknown_option {l:agz}{i:nat} .<max(4096 - i, 0)>.
  (b: !$A.borrow(byte, l, 4096), i: int i, k: int): int =
  if i >= k then ~1
  else if i >= 4096 then ~1
  else let
    val e = _arg_end(b, i, k)
    val next = _nat(e + 1)
  in
    if _is(b, i, e, "--", true) then ~1
    else if _is(b, i, e, "--timings", true) || _is(b, i, e, "--evidence", true) then
      (* a "--" for the directory is the end of gen-pwa's options, not a directory *)
      (if _is(b, next, _arg_end(b, next, k), "--", true) then ~1 else let
        val after = _nat(_arg_end(b, next, k) + 1)
      in if after <= i then ~1 else _unknown_option(b, after, k) end)
    else i
  end

(* Whether the option named (--timings, --evidence) among gen-pwa's own
   options (argv[2] on, before "--") has no directory: it is the last
   argument, empty, or "--" *)
fun _option_bare {sn:nat}{l:agz}{i:nat} .<max(4096 - i, 0)>.
  (name: string sn, b: !$A.borrow(byte, l, 4096), i: int i, k: int): bool =
  if i >= k then false
  else if i >= 4096 then false
  else let
    val e = _arg_end(b, i, k)
    val next = g1ofg0(e + 1)
  in
    if _is(b, i, e, "--", true) then false
    else if _is(b, i, e, name, true) then let
        val v = _nat(e + 1)
        val ve = _arg_end(b, v, k)
      in
        if ve <= v || _is(b, v, ve, "--", true) then true
        else let
          val after = g1ofg0(ve + 1)
        in if after <= i then false else _option_bare(name, b, after, k) end
      end
    else if next <= i then false
    else _option_bare(name, b, next, k)
  end

(* Says an option gen-pwa test does not know, or a --timings with no
   directory: whether there was one *)
fn _options_refused (): bool = let
  val buf = $A.alloc<byte>(4096)
  val k = _args(buf)
  val @(fz_b, bv_b) = $A.freeze<byte>(buf)
  val bare = _option_bare("--timings", bv_b, _nat(_options_start(bv_b, k)), k)
  val () = (if bare then _say_s("gen-pwa test: --timings needs a directory: gen-pwa test [--timings <dir>] [--evidence <dir>] [-- <playwright args>]\n") else ())
  val bare_evidence = _option_bare("--evidence", bv_b, _nat(_options_start(bv_b, k)), k)
  val () = (if bare_evidence then _say_s("gen-pwa test: --evidence needs a directory: gen-pwa test [--timings <dir>] [--evidence <dir>] [-- <playwright args>]\n") else ())
  val bad = _unknown_option(bv_b, _nat(_options_start(bv_b, k)), k)
  val () = (if bad >= 0 then let
      var m : $B.builder_v = $B.create()
      val () = _bput(m, "gen-pwa test: unknown option '")
      val () = _put_range(bv_b, _nat(bad), _arg_end(bv_b, _nat(bad), k), 4096, m)
      val () = _bput(m, "': gen-pwa test [--timings <dir>] [--evidence <dir>] [-- <playwright args>]\n")
    in _say(m) end else ())
  val () = $A.drop<byte>(fz_b, bv_b)
  val () = $A.free<byte>($A.thaw<byte>(fz_b))
in bare || bare_evidence || bad >= 0 end

(* Says why a refused run is refused; a held slot says nothing *)
fn _lock_said (s: !slot): void =
  case+ s of
  | SlotHeld(_) => ()
  | NoLockDir() => _say_s("gen-pwa test: the lock's directory (PWA_TEST_LOCK_DIR) could not be made: refusing to run without the machine's lock\n")
  | NoLockFile() => _say_s("gen-pwa test: a lock file in PWA_TEST_LOCK_DIR could not be opened: refusing to run without the machine's lock\n")
  | LockUnsupported() => _say_s("gen-pwa test: the lock's file system has no locks: refusing to run without the machine's lock\n")

(* A suite that waits by time is refused before any browser starts (bats-lang/pwa#361): the findings of e2e/ are said on
   standard output, one for each line, and the run says why it stops *)
fn _waits_by_time (): bool = let
  val found = $EW.e2e_waits_here()
in
  if found > 0 then let
    val () = _say_s("gen-pwa test: the specs of e2e/ wait by time (above): hold the async step open with the page's own gate and wait for an event (gen-pwa e2e-waits says the same)\n")
  in true end
  else false
end

implement gen_test_run () =
  if _options_refused () then 2
  else if _waits_by_time () then 1 else let
  val held = _lock()
  val () = _lock_said(held)
in
  if _lock_refused(held) then let
    val () = _unlock(held)
  in 1 end
  else let
  val @(gate, version_text) = _version_gate()
  val gated = (case+ gate of
    | GateOpen() => true
    | GateNoAnswer() => true
    | GateTooOld() => false
    | GateUnreadable() => false): bool
  val () = (case+ gate of
    | GateOpen() => $B.builder_free(version_text)
    | GateNoAnswer() => $B.builder_free(version_text)
    | GateTooOld() => _say_line("gen-pwa test: this project's Playwright is ", version_text,
        ", older than 1.58, whose fake clock ignores a target in the past; before it page.clock.fastForward can set the time back and a test that counts time fails now and then (bats-lang/pwa#92). Install 1.58 or later: npm install --save-dev @playwright/test@^1.58, then npx playwright install chromium\n")
    | GateUnreadable() => _say_line("gen-pwa test: cannot tell the version of this project's Playwright (node_modules/playwright-core/package.json says '", version_text,
        "'), so it cannot be checked against the 1.58 the fake clock needs (bats-lang/pwa#92): npm install, and use a released @playwright/test\n"))
  val @(found, said) = _browsers()
  val ready = (case+ found of
    | BrowsersReady() => gated
    | BrowsersOlder() => false
    | BrowsersMissing() => false
    | NoPlaywrightCore() => false): bool
  val () = (case+ found of
    | BrowsersReady() => $B.builder_free(said)
    | BrowsersOlder() => _say_line("gen-pwa test: the headless Chromium is older than this Playwright expects: ", said,
        " (install the Playwright it was installed for, or the browsers this one expects: npx playwright install chromium; this check covers the headless shell only)\n")
    | BrowsersMissing() => _say_line("gen-pwa test: the headless Chromium this Playwright expects is not installed: ", said,
        " (npx playwright install chromium installs it; set PLAYWRIGHT_BROWSERS_PATH where it is. This check covers the headless shell only: a headed run's Chromium (chromium-<revision>), a channel, or another browser is not checked, and Playwright reports a missing one when a test launches it)\n")
    | NoPlaywrightCore() => let
        val () = $B.builder_free(said)
      in _say_s("gen-pwa test: the project has no Playwright (node_modules/playwright-core): npm install\n") end)
  val status = (if ~ready then 1
    else let
      val () = _say(prerequisite_lines(_machine()))
      val workers = _workers(_slots())
    in
      if _user_chooses() then (if _said("tests as given", _run(AsGiven(), workers)) then 0 else 1)
      else let
        val serial = _said("@serial tests, alone on one worker", _run(SerialRun(), workers))
        val parallel = _said("the other tests", _run(ParallelRun(), workers))
      in if serial && parallel then 0 else 1 end
    end): int
  val () = _unlock(held)
  in status end
end

(* ============================================================
   Tests (bats test): the Playwright version check, bats-lang/pwa#92
   ============================================================ *)

$UNITTEST.run begin
fun _load {sn:nat}{l:agz}{i:nat | i <= sn} .<sn - i>.
  (a: !$A.arr(byte, l, 4096), s: string sn, n: int sn, i: int i): void =
  if i >= n then ()
  else if i >= 4096 then ()
  else let
    val () = $A.set<byte>(a, i, int2byte0(char2int0(string_get_at(s, i))))
  in _load(a, s, n, i + 1) end

(* The support the check gives the text s *)
fn _support_of {sn:nat} (s: string sn): support = let
  val a = $A.alloc<byte>(4096)
  val n = g1u2i(string1_length(s))
  val () = _load(a, s, n, 0)
  val @(fz, bv) = $A.freeze<byte>(a)
  val k = (if n > 4096 then 4096 else n): int
  val r = version_support(version_read_of(bv, 4096, k))
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in r end

fn _accepted {sn:nat} (s: string sn): bool =
  (case+ _support_of(s) of
   | PlaywrightSupported() => true
   | PlaywrightTooOld() => false
   | PlaywrightUnreadable() => false)

fn _too_old {sn:nat} (s: string sn): bool =
  (case+ _support_of(s) of
   | PlaywrightSupported() => false
   | PlaywrightTooOld() => true
   | PlaywrightUnreadable() => false)

fn _refused_unreadable {sn:nat} (s: string sn): bool =
  (case+ _support_of(s) of
   | PlaywrightSupported() => false
   | PlaywrightTooOld() => false
   | PlaywrightUnreadable() => true)

fn test_just_below_the_floor (): bool = _too_old("1.57.9")
fn test_the_floor (): bool = _accepted("1.58.0")
fn test_the_locked_version (): bool = _accepted("1.58.2")
(* 100 is more than 58, though "1.100.0" sorts before "1.58.0" as text *)
fn test_numbers_not_text (): bool = _accepted("1.100.0") && _too_old("1.9.0")
fn test_next_major (): bool = _accepted("2.0.0") && _accepted("10.0.0")
fn test_older_majors (): bool = _too_old("0.99.99") && _too_old("1.0.0") && _too_old("1.56.1")
(* semver: a pre-release of the floor is before it; of anything later, not *)
fn test_pre_release (): bool =
  _too_old("1.58.0-alpha-1") && _too_old("1.57.0-beta.1") && _accepted("1.59.0-alpha-1756")
  && _accepted("1.58.1-rc.1") && _accepted("1.58.0+build.5")
fn test_garbage (): bool =
  _refused_unreadable("") && _refused_unreadable("garbage") && _refused_unreadable("undefined")
  && _refused_unreadable("1") && _refused_unreadable("1.58") && _refused_unreadable("1.58.")
  && _refused_unreadable("1..0") && _refused_unreadable(".58.0") && _refused_unreadable("1.58.x")
  && _refused_unreadable("1.58.0.1") && _refused_unreadable("v1.58.0")
  && _refused_unreadable(" 1.58.0") && _refused_unreadable("1.58.0 ") && _refused_unreadable("-1.58.0")
  && _refused_unreadable("1.58.0-") && _refused_unreadable("1.58.0-a b") && _refused_unreadable("1.58.0x")
fn test_numbers_too_long (): bool =
  _refused_unreadable("1.1000000.0") && _refused_unreadable("99999999999999.0.0")
  && _accepted("1.999999.0")

(* ---- the files of Playwright, bats-lang/pwa#393: real directories in a made one ---- *)

(* A directory made for one test: its path *)
fn _made_root (case_number: int): $B.builder_v = let
  val temp_name = $A.alloc<byte>(19)
  val () = _fill(temp_name, "/tmp/pwa-test-core-", 19, 0)
  val out = $A.alloc<byte>(64)
  val @(frozen, view) = $A.freeze<byte>(temp_name)
  val () = (case+ $F.file_make_temp_directory(view, 19, out, 64) of
    | ~$F.TempDirectoryMade() => ()
    | ~$F.TempDirectoryFailed(_) => ())
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
  val @(frozen_out, view_out) = $A.freeze<byte>(out)
  var root : $B.builder_v = $B.create()
  val () = _put_range(view_out, 0, 25, 64, root)
  val () = $A.drop<byte>(frozen_out, view_out)
  val () = $A.free<byte>($A.thaw<byte>(frozen_out))
in root end

fn _remove_all (path: $B.builder_v): void = let
  val () = _put(path, 0)
  val @(array, _) = $B.to_arr(path)
  val @(frozen, view) = $A.freeze<byte>(array)
  val () = (case+ $F.file_remove_tree(view, 524288) of
    | ~$F.TreeRemoved(_) => ()
    | ~$F.TreeAbsent() => ()
    | ~$F.TreeRefused(_) => ()
    | ~$F.TreeFailed(_) => ()
    | ~$F.TreeLeftMounts(_, _) => ()
    | ~$F.TreeLeftSome(_, _, _, _) => ())
  val () = $A.drop<byte>(frozen, view)
in $A.free<byte>($A.thaw<byte>(frozen)) end

fn _make_directory {l:agz}{tail_size:nat}
  (base: !$A.borrow(byte, l, 524288), k: int, tail: string tail_size): void = let
  val path = _path_up(base, k, 0, tail)
  val () = _put(path, 0)
  val @(array, _) = $B.to_arr(path)
  val @(frozen, view) = $A.freeze<byte>(array)
  val () = (case+ $F.file_make_directories(view, 524288, 493) of
    | ~$F.DirectoriesCreated(_) => ()
    | ~$F.DirectoryExisted() => ()
    | ~$F.MakeDirectoriesFailed(_) => ())
  val () = $A.drop<byte>(frozen, view)
in $A.free<byte>($A.thaw<byte>(frozen)) end

fn _write_file {l:agz}{tail_size:nat}{content_size:pos | content_size <= 4096}
  (base: !$A.borrow(byte, l, 524288), k: int, tail: string tail_size, content: string content_size): void = let
  val path = _path_up(base, k, 0, tail)
  val () = _put(path, 0)
  val @(array, _) = $B.to_arr(path)
  val @(frozen, view) = $A.freeze<byte>(array)
  val n = g1u2i(string1_length(content))
  val data = $A.alloc<byte>(n)
  val () = _fill(data, content, n, 0)
  val @(frozen_data, view_data) = $A.freeze<byte>(data)
  val () = (case+ $F.file_open(view, 524288, $F.WriteOnly(), $F.CreateOrTruncate(), 420) of
    | ~$R.err(_) => ()
    | ~$R.ok(fd) => let
        val () = (case+ $F.file_write_outcome(fd, view_data, n) of
          | ~$F.FullWrite(_) => ()
          | ~$F.PartialWrite(_, _) => ()
          | ~$F.EmptyWrite() => ()
          | ~$F.FailedWrite(_) => ())
      in $R.discard<int><$F.io_error>($F.file_close(fd)) end)
  val () = $A.drop<byte>(frozen_data, view_data)
  val () = $A.free<byte>($A.thaw<byte>(frozen_data))
  val () = $A.drop<byte>(frozen, view)
in $A.free<byte>($A.thaw<byte>(frozen)) end

#define CORE_DIRECTORY "/project/node_modules/playwright-core"
#define CORE_PACKAGE "/project/node_modules/playwright-core/package.json"
#define CORE_BROWSERS "/project/node_modules/playwright-core/browsers.json"
#define PACKAGE_TEXT "{\"name\":\"playwright-core\",\"version\":\"1.58.2\",\"bin\":{\"playwright-core\":\"cli.js\"}}"
#define BROWSERS_TEXT "{\"comment\":\"x\",\"browsers\":[{\"name\":\"chromium\",\"revision\":\"1200\",\"installByDefault\":true},{\"name\":\"chromium-headless-shell\",\"revision\":\"1187\",\"installByDefault\":true},{\"name\":\"ffmpeg\",\"revision\":\"1011\"}]}"

(* The status (1 ready, 2 older, 3 missing, 4 no playwright-core) and what is said, for a
   project at `start` below the made directory whose playwright-core is there when
   `core` and whose browsers' location (the made directory's `location`) has the
   directories `first` and `second` (each a path below it; "" for none) *)
fn _browsers_case {start_size:nat}{first_size:nat}{second_size:nat}{said_size:nat}
  (core: bool, start: string start_size, first: string first_size, second: string second_size,
   status: int, said: string said_size): bool = let
  val root = _made_root(0)
  val @(array, k) = $B.to_arr(root)
  val @(frozen, base) = $A.freeze<byte>(array)
  val () = _make_directory(base, k, "/location")
  val () = _make_directory(base, k, start)
  val first_length = (g1u2i(string1_length(first))): int
  val second_length = (g1u2i(string1_length(second))): int
  val () = (if first_length > 0 then _make_directory(base, k, first))
  val () = (if second_length > 0 then _make_directory(base, k, second))
  val () = (if core then let
      val () = _make_directory(base, k, CORE_DIRECTORY)
      val () = _write_file(base, k, CORE_PACKAGE, PACKAGE_TEXT)
    in _write_file(base, k, CORE_BROWSERS, BROWSERS_TEXT) end)
  val @(found, said_text) = _browsers_from(_path_up(base, k, 0, start), _path_up(base, k, 0, "/location"))
  val got = (case+ found of
    | BrowsersReady() => 1
    | BrowsersOlder() => 2
    | BrowsersMissing() => 3
    | NoPlaywrightCore() => 4): int
  val said_ok = (if status = 1 then let val () = $B.builder_free(said_text) in true end
    else _builder_is(said_text, said)): bool
  val () = _remove_all(_path_up(base, k, 0, ""))
  val () = $A.drop<byte>(frozen, base)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in got = status && said_ok end

#define SHELL_1187 "/location/chromium_headless_shell-1187"
#define SHELL_1100 "/location/chromium_headless_shell-1100"
#define SHELL_1200 "/location/chromium_headless_shell-1200"

fn test_browsers_ready (): bool =
  _browsers_case(true, "/project", SHELL_1187, "", 1, "")
(* node finds playwright-core in a parent's node_modules *)
fn test_browsers_ready_from_a_subdirectory (): bool =
  _browsers_case(true, "/project/src/deeper", SHELL_1187, "", 1, "")
(* a revision beside the right one changes nothing *)
fn test_browsers_ready_among_others (): bool =
  _browsers_case(true, "/project", SHELL_1100, SHELL_1187, 1, "")
fn test_browsers_only_older (): bool =
  _browsers_case(true, "/project", SHELL_1100, "", 2,
    "Playwright 1.58.2 expects chromium_headless_shell-1187; the location has: 1100")
fn test_browsers_none (): bool =
  _browsers_case(true, "/project", "", "", 3,
    "Playwright 1.58.2 expects chromium_headless_shell-1187; the location has: no older revision")
fn test_browsers_only_newer (): bool =
  _browsers_case(true, "/project", SHELL_1200, "", 3,
    "Playwright 1.58.2 expects chromium_headless_shell-1187; the location has: no older revision, newer: 1200")
fn test_browsers_older_and_newer (): bool =
  _browsers_case(true, "/project", SHELL_1100, SHELL_1200, 3,
    "Playwright 1.58.2 expects chromium_headless_shell-1187; the location has: 1100, newer: 1200")
(* the headed Chromium's directory is not the headless shell's *)
fn test_browsers_headed_is_not_the_shell (): bool =
  _browsers_case(true, "/project", "/location/chromium-1187", "", 3,
    "Playwright 1.58.2 expects chromium_headless_shell-1187; the location has: no older revision")
fn test_browsers_no_playwright_core (): bool =
  _browsers_case(false, "/project", SHELL_1187, "", 4, "")

(* The version found from `start` below a made directory, with the package.json
   `content` at the project (none when it is empty) *)
fn _version_case {content_size:pos | content_size <= 4096}{version_size:nat}
  (content: string content_size, present: bool, read: bool, version: string version_size): bool = let
  val root = _made_root(0)
  val @(array, k) = $B.to_arr(root)
  val @(frozen, base) = $A.freeze<byte>(array)
  val () = _make_directory(base, k, "/project/sub")
  val () = (if present then let
      val () = _make_directory(base, k, CORE_DIRECTORY)
    in _write_file(base, k, CORE_PACKAGE, content) end)
  val @(found, text) = playwright_version_from(_path_up(base, k, 0, "/project/sub"))
  val same = _builder_is(text, version)
  val () = _remove_all(_path_up(base, k, 0, ""))
  val () = $A.drop<byte>(frozen, base)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in found = read && same end

fn test_version_read (): bool = _version_case(PACKAGE_TEXT, true, true, "1.58.2")
fn test_version_of_an_older_playwright (): bool =
  _version_case("{\"version\":\"1.56.1\"}", true, true, "1.56.1")
fn test_version_no_member (): bool = _version_case("{\"name\":\"playwright-core\"}", true, true, "")
fn test_version_not_a_string (): bool = _version_case("{\"version\":158}", true, true, "")
fn test_version_not_json (): bool = _version_case("not json", true, false, "")
fn test_version_not_an_object (): bool = _version_case("[\"1.58.2\"]", true, false, "")
fn test_version_no_file (): bool = _version_case("x", false, false, "")

(* A run whose slot is NoLockDir, NoLockFile or LockUnsupported is refused
   (bats-lang/pwa#155); the real refusals are checked by check.sh *)
fn test_no_lock_dir_refused (): bool = let
  val s = NoLockDir()
  val r = _lock_refused(s)
  val () = _unlock(s)
in r end
fn test_no_lock_file_refused (): bool = let
  val s = NoLockFile()
  val r = _lock_refused(s)
  val () = _unlock(s)
in r end
fn test_lock_unsupported_refused (): bool = let
  val s = LockUnsupported()
  val r = _lock_refused(s)
  val () = _unlock(s)
in r end

(* ---- the prerequisites of the native stacks (bats-lang/pwa#231): the lines of each machine;
   the machine itself is read by check.sh's runs ---- *)

(* The lines are, in order, those of the reasons that are not empty *)
fn _lines_are {a,b,c:nat} (found: machine, first: string a, second: string b, third: string c): bool = let
  fn put {sn:nat} (out: !$B.builder_v >> $B.builder_v, reason: string sn): void =
    if string1_length(reason) > 0 then let
      val () = _bput(out, "gen-pwa test: native stacks of a frozen renderer: not available: ")
    in _bput(out, reason) end
    else ()
  var want : $B.builder_v = $B.create()
  val () = put(want, first)
  val () = put(want, second)
  val () = put(want, third)
  val @(array, size) = $B.to_arr(want)
  val @(frozen, view) = $A.freeze<byte>(array)
  val @(said_array, said_size) = $B.to_arr(prerequisite_lines(found))
  val @(said_frozen, said_view) = $A.freeze<byte>(said_array)
  fun same {l,m:agz}{i:nat} .<max(524288 - i, 0)>.
    (one: !$A.borrow(byte, l, 524288), other: !$A.borrow(byte, m, 524288), i: int i, k: int): bool =
    if i >= k then true
    else if i >= 524288 then true
    else if byte2int0($A.read<byte>(one, i)) <> byte2int0($A.read<byte>(other, i)) then false
    else same(one, other, i + 1, k)
  val equal = (size = said_size && same(view, said_view, 0, size)): bool
  val () = $A.drop<byte>(said_frozen, said_view)
  val () = $A.free<byte>($A.thaw<byte>(said_frozen))
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in equal end

#define SCOPE_1 "ptrace_scope is 1, so gdb attaches only to its own children (run as root, or sysctl kernel.yama.ptrace_scope=0)\n"
#define SCOPE_2 "ptrace_scope is 2, so gdb attaches only to its own children (run as root, or sysctl kernel.yama.ptrace_scope=0)\n"

fn test_prerequisites_all_there (): bool =
  _lines_are(LinuxMachine(StackToolInstalled(), SudoWithoutPassword(), 0, KernelLogReadable()), "", "", "")
  && _lines_are(LinuxMachine(StackToolInstalled(), RunsAsRoot(), 0, KernelLogReadable()), "", "", "")
fn test_prerequisites_not_linux (): bool = _lines_are(OtherSystem(), LACKS_LINUX, "", "")
fn test_prerequisites_no_stack_tool (): bool =
  _lines_are(LinuxMachine(NoStackTool(), RunsAsRoot(), 0, KernelLogReadable()), LACKS_STACK_TOOL, "", "")
fn test_prerequisites_no_timeout (): bool =
  _lines_are(LinuxWithoutTimeout(StackToolInstalled()), LACKS_TIMEOUT, "", "")
  && _lines_are(LinuxWithoutTimeout(NoStackTool()), LACKS_STACK_TOOL, LACKS_TIMEOUT, "")
(* root and sudo attach whatever ptrace_scope is; a kernel with none (below 0) restricts nothing *)
fn test_prerequisites_ptrace_scope (): bool =
  _lines_are(LinuxMachine(StackToolInstalled(), RunsAsRoot(), 1, KernelLogReadable()), "", "", "")
  && _lines_are(LinuxMachine(StackToolInstalled(), SudoWithoutPassword(), 1, KernelLogReadable()), "", "", "")
  && _lines_are(LinuxMachine(StackToolInstalled(), NoPrivilege(), 1, KernelLogReadable()), LACKS_SUDO, SCOPE_1, "")
  && _lines_are(LinuxMachine(StackToolInstalled(), NoPrivilege(), 2, KernelLogReadable()), LACKS_SUDO, SCOPE_2, "")
  && _lines_are(LinuxMachine(StackToolInstalled(), NoPrivilege(), 0, KernelLogReadable()), LACKS_SUDO, "", "")
  && _lines_are(LinuxMachine(StackToolInstalled(), NoPrivilege(), ~1, KernelLogReadable()), LACKS_SUDO, "", "")
fn test_prerequisites_kernel_log (): bool =
  _lines_are(LinuxMachine(StackToolInstalled(), RunsAsRoot(), 0, NoDmesg()), LACKS_DMESG, "", "")
  && _lines_are(LinuxMachine(StackToolInstalled(), NoPrivilege(), 1, KernelLogRefused()), LACKS_SUDO, SCOPE_1, LACKS_KERNEL_LOG)
end
