(* hunt -- the Bats side of the hunt workflow (bats-lang/pwa#235, piece 6 of
   bats-lang/pwa#132): a rare hang is hunted by running an app's e2e command in
   N fresh jobs, and this tool plans the jobs, runs the command in one with a
   time limit and writes down how it ended, and reads the N results back into a
   summary that says which jobs hung. CI tooling: nothing here belongs to what
   pwa generates or to what the app runs. Area keyword: hunt; its tests are
   tools/hunt/src/hunt_tests.bats.

   hunt plan SHARDS
   hunt run RESULT LIMIT PROGRAM [ARGUMENT...]
   hunt summary DIRECTORY SHARDS
   hunt counts DIRECTORY SHARDS

   plan prints, on stdout, the line the workflow appends to GITHUB_OUTPUT:
   matrix=[1,2,...,SHARDS] (SHARDS from 1 to 64).

   run runs PROGRAM ARGUMENT... (found on PATH, the environment inherited, its
   stdout and stderr this process's) under GNU timeout(1), used as it is, with the
   limit LIMIT (one to three digits, 1 to 999, and the unit s, m or h, as timeout
   writes a duration: 30m), and writes how it ended as one line to the file
   RESULT (created or emptied). The line is exactly one of:

     passed            the command exited with 0
     failed N          it exited with the status N (not 0, and not 124)
     signaled N        a signal with the number N ended it
     hung              timeout(1) ended it at the limit (its status 124: a
                       command that itself exits with 124 is read as hung)
     unknown           the command could not be started, or the wait failed or
                       answered neither an exit nor a signal

   run exits 0 when the line was written, whatever it says: that a job hung is the
   finding, not a failure of the tool. It exits 1 when the file cannot be written.
   A job that is cut off by the workflow's own limit writes no line at all, which
   summary says as "no result".

   summary reads DIRECTORY/hunt-result-I/hunt-result.txt for I from 1 to SHARDS
   (the layout actions/download-artifact gives artifacts named hunt-result-I) and
   prints on stdout the markdown for the job summary: the counts and a line for each
   job (the line of its file, "no result" for a file that is not there, and
   "unexpected result:" with the file's first line, made printable and cut at 80
   bytes, for any other text). It exits 0 when every job passed and 1 otherwise.

   counts prints the lines the workflow appends to GITHUB_OUTPUT, passed=N
   failed=N signaled=N hung=N unknown=N missing=N unexpected=N, and exits 0.

   Exit 2: the arguments are not usable (a usage line on stdout). They may hold at
   most 4095 bytes. Every offset into them carries its bounds in its type, so no
   read is guarded at run time. *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B
#use env as E
#use file as F
#use list as L
#use process as P
#use result as R

(* ============================================================
   Builders and output
   ============================================================ *)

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
   Numbers and texts
   ============================================================ *)

(* The digits of the bytes [i, stop) after the number acc: the number, or ~1 when a byte
   is no digit or the number passes high *)
fun _digits {l:agz}{i:nat}{stop:int | i <= stop; stop <= 4096}{acc:nat} .<stop - i>.
  (bytes: !$A.borrow(byte, l, 4096), i: int i, stop: int stop, high: int, acc: int acc)
  : [result:int | ~1 <= result] int result =
  if i >= stop then acc
  else let
    val digit = _digit_of(byte2int0($A.read<byte>(bytes, i)))
  in
    if digit < 0 then ~1
    else if acc > high then ~1
    else _digits(bytes, i + 1, stop, high, acc * 10 + digit)
  end

(* The number the bytes [start, stop) are, from low to high, else ~1 (an empty argument, a
   byte that is no digit, a number out of the range) *)
fn _number_in {l:agz}{start:nat}{stop:int | start <= stop; stop <= 4096}
  (bytes: !$A.borrow(byte, l, 4096), start: int start, stop: int stop, low: int, high: int)
  : [result:int | ~1 <= result] int result =
  if start >= stop then ~1
  else let
    val number = _digits(bytes, start, stop, high, 0)
  in
    if number < low then ~1 else if number > high then ~1 else number
  end

(* Whether the bytes [start, stop) are a limit: one to three digits (1 to 999) and the unit
   s, m or h *)
fn _limit_ok {l:agz}{start:nat}{stop:int | start <= stop; stop <= 4096}
  (bytes: !$A.borrow(byte, l, 4096), start: int start, stop: int stop): bool =
  if stop - start < 2 then false
  else let
    val unit = byte2int0($A.read<byte>(bytes, stop - 1))
  in
    if unit = 115 || unit = 109 || unit = 104 then _number_in(bytes, start, stop - 1, 1, 999) >= 1
    else false
  end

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

(* the first length bytes of the borrow begin with the literal, then hold one to five digits
   and a newline, and nothing more *)
fn _prefixed {l:agz}{length:nat | length <= 524288}{literal_size:nat}
  (bytes: !$A.borrow(byte, l, 524288), length: int length, literal: string literal_size): bool = let
  val literal_length = g1u2i(string1_length(literal))
  fun begins {literal_size:nat}{j:nat | j <= literal_size} .<literal_size - j>.
    (bytes: !$A.borrow(byte, l, 524288), length: int length, literal: string literal_size,
     literal_length: int literal_size, j: int j): bool =
    if j >= literal_length then true
    else if j >= length then false
    else if byte2int0($A.read<byte>(bytes, j)) <> char2int0(string_get_at(literal, j)) then false
    else begins(bytes, length, literal, literal_length, j + 1)
  fun digits {i:nat | i <= length} .<length - i>.
    (bytes: !$A.borrow(byte, l, 524288), length: int length, i: int i, count: int): bool =
    if i >= length then false
    else let
      val c = byte2int0($A.read<byte>(bytes, i))
    in
      if c = 10 then (i + 1 = length) && count >= 1 && count <= 5
      else if c >= 48 && c <= 57 then digits(bytes, length, i + 1, count + 1)
      else false
    end
in
  if begins(bytes, length, literal, literal_length, 0) then
    (if literal_length <= length then digits(bytes, length, literal_length, 0) else false)
  else false
end

(* The first line of the borrow's first size bytes, a byte outside the printable ASCII
   as ?, cut at 80 bytes, appended to out *)
fun _put_line {l:agz}{i:nat}{size:nat | i <= size; size <= 524288} .<size - i>.
  (view: !$A.borrow(byte, l, 524288), i: int i, size: int size, out: !$B.builder_v >> $B.builder_v): void =
  if i >= size then ()
  else if i >= 80 then ()
  else let
    val c = byte2int0($A.read<byte>(view, i))
  in
    if c = 10 then ()
    else let
      val () = _put(out, (if c >= 32 && c <= 126 then c else 63))
    in _put_line(view, i + 1, size, out) end
  end

(* ============================================================
   The results
   ============================================================ *)

(* a status or a signal number as the process package gives it (a plain int) in decimal, at
   most fuel digits above the last (an int has ten digits) *)
fun _put_plain {fuel:nat} .<fuel>. (out: !$B.builder_v >> $B.builder_v, number: int, fuel: int fuel): void =
  if number < 10 then _put(out, 48 + number)
  else if fuel <= 0 then _put(out, 48)
  else let
    val () = _put_plain(out, number / 10, fuel - 1)
  in _put(out, 48 + (number - (number / 10) * 10)) end

(* The kind of a result text, and its first line printable; the text consumed.
   0 passed, 1 failed N, 2 signaled N, 3 hung, 4 unknown, 6 any other text
   (5, no file, is made by the caller) *)
fn _kind_of (text: $B.builder_v): @(int, $B.builder_v) = let
  val @(array, size) = $B.to_arr(text)
  val @(frozen, view) = $A.freeze<byte>(array)
  val kind = (if _literal_equal(view, size, "passed\n") then 0
    else if _prefixed(view, size, "failed ") then 1
    else if _prefixed(view, size, "signaled ") then 2
    else if _literal_equal(view, size, "hung\n") then 3
    else if _literal_equal(view, size, "unknown\n") then 4
    else 6): int
  var line : $B.builder_v = $B.create()
  val () = _put_line(view, 0, size, line)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in @(kind, line) end

(* The first 4096 bytes of the file at the path (a builder, consumed), and whether the file
   could be opened *)
fn _read_file (path: $B.builder_v): @(bool, $B.builder_v) = let
  val () = _put(path, 0)
  val @(path_array, _) = $B.to_arr(path)
  val @(frozen_path, path_borrow) = $A.freeze<byte>(path_array)
  var text : $B.builder_v = $B.create()
  val found = (case+ $F.file_open(path_borrow, 524288, $F.ReadOnly(), $F.OpenExisting(), 0) of
    | ~$R.err(_) => false
    | ~$R.ok(fd) => let
        val buffer = $A.alloc<byte>(4096)
        val count = (case+ $F.file_read(fd, buffer, 4096) of
          | ~$R.ok(count) => count
          | ~$R.err(_) => 0): [count:nat | count <= 4096] int count
        val @(frozen, view) = $A.freeze<byte>(buffer)
        val () = _put_range(view, 0, count, 4096, text)
        val () = $A.drop<byte>(frozen, view)
        val () = $A.free<byte>($A.thaw<byte>(frozen))
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      in true end): bool
  val () = $A.drop<byte>(frozen_path, path_borrow)
  val () = $A.free<byte>($A.thaw<byte>(frozen_path))
in @(found, text) end

(* The content as the file at path, created or emptied first; whether it was written and
   closed. Both are consumed. *)
fn _write_file (path: $B.builder_v, content: $B.builder_v): bool = let
  val () = _put(path, 0)
  val @(path_array, _) = $B.to_arr(path)
  val @(frozen_path, path_borrow) = $A.freeze<byte>(path_array)
  val written = (case+ $F.file_open(path_borrow, 524288, $F.WriteOnly(), $F.CreateOrTruncate(),
    420) of
    | ~$R.err(_) => let val () = $B.builder_free(content) in false end
    | ~$R.ok(fd) => let
        val @(array, size) = $B.to_arr(content)
        val @(frozen, view) = $A.freeze<byte>(array)
        val @(left, right) = $A.borrow_split<byte>(frozen, view, size)
        val wrote = (if size <= 0 then true
          else (case+ $F.file_write(fd, left,
            size) of | ~$R.ok(_) => true | ~$R.err(_) => false)): bool
        val closed = (case+ $F.file_close(fd) of | ~$R.ok(_) => true | ~$R.err(_) => false): bool
        val whole = $A.borrow_join<byte>(frozen, left, right)
        val () = $A.drop<byte>(frozen, whole)
        val () = $A.free<byte>($A.thaw<byte>(frozen))
      in wrote && closed end): bool
  val () = $A.drop<byte>(frozen_path, path_borrow)
  val () = $A.free<byte>($A.thaw<byte>(frozen_path))
in written end

(* The file of job i under the directory (the arguments' [start, stop)) *)
fn _shard_path {l:agz}{start:nat}{stop:int | start <= stop; stop <= 4096}{i:nat}
  (bytes: !$A.borrow(byte, l, 4096), start: int start, stop: int stop, i: int i): $B.builder_v = let
  var out : $B.builder_v = $B.create()
  val () = _put_range(bytes, start, stop, 4096, out)
  val () = _bput(out, "/hunt-result-")
  val () = _put_int(out, i)
  val () = _bput(out, "/hunt-result.txt")
in out end

(* The kind of job i's result (5 when its file is not there) and the line to show *)
fn _shard_kind {l:agz}{start:nat}{stop:int | start <= stop; stop <= 4096}{i:nat}
  (bytes: !$A.borrow(byte, l, 4096), start: int start, stop: int stop, i: int i): @(int, $B.builder_v) = let
  val @(found, text) = _read_file(_shard_path(bytes, start, stop, i))
in
  if found then _kind_of(text)
  else let
    val () = $B.builder_free(text)
  in @(5, $B.create()) end
end

(* How many of the jobs i to shards have the kind wanted, added to acc *)
fun _count {l:agz}{start:nat}{stop:int | start <= stop; stop <= 4096}{shards:nat}{i:pos | i <= shards + 1}{acc:nat} .<shards + 1 - i>.
  (bytes: !$A.borrow(byte, l, 4096), start: int start, stop: int stop, shards: int shards,
   i: int i, wanted: int, acc: int acc): [result:nat] int result =
  if i > shards then acc
  else let
    val @(kind, line) = _shard_kind(bytes, start, stop, i)
    val () = $B.builder_free(line)
    val next = (if kind = wanted then acc + 1 else acc): [next:nat] int next
  in _count(bytes, start, stop, shards, i + 1, wanted, next) end

(* The line of each of the jobs i to shards, appended to out *)
fun _lines {l:agz}{start:nat}{stop:int | start <= stop; stop <= 4096}{shards:nat}{i:pos | i <= shards + 1} .<shards + 1 - i>.
  (bytes: !$A.borrow(byte, l, 4096), start: int start, stop: int stop, shards: int shards,
   i: int i, out: !$B.builder_v >> $B.builder_v): void =
  if i > shards then ()
  else let
    val @(kind, line) = _shard_kind(bytes, start, stop, i)
    val () = _bput(out, "* job ")
    val () = _put_int(out, i)
    val () = _bput(out, ": ")
    val () = (if kind = 5 then _bput(out, "no result (the job ended without writing one)")
      else if kind = 6 then _bput(out, "unexpected result: ")
      else ())
    val () = _append(out, line)
    val () = _put(out, 10)
  in _lines(bytes, start, stop, shards, i + 1, out) end

(* name=count for one kind, one line *)
fn _count_line {name_size:nat}{l:agz}{start:nat}{stop:int | start <= stop; stop <= 4096}{shards:nat}
  (bytes: !$A.borrow(byte, l, 4096), start: int start, stop: int stop, shards: int shards,
   name: string name_size, kind: int, out: !$B.builder_v >> $B.builder_v): void = let
  val () = _bput(out, name)
  val () = _put_int(out, _count(bytes, start, stop, shards, 1, kind, 0))
in _put(out, 10) end

fn _counts {l:agz}{start:nat}{stop:int | start <= stop; stop <= 4096}{shards:nat}
  (bytes: !$A.borrow(byte, l, 4096), start: int start, stop: int stop, shards: int shards): int = let
  var out : $B.builder_v = $B.create()
  val () = _count_line(bytes, start, stop, shards, "passed=", 0, out)
  val () = _count_line(bytes, start, stop, shards, "failed=", 1, out)
  val () = _count_line(bytes, start, stop, shards, "signaled=", 2, out)
  val () = _count_line(bytes, start, stop, shards, "hung=", 3, out)
  val () = _count_line(bytes, start, stop, shards, "unknown=", 4, out)
  val () = _count_line(bytes, start, stop, shards, "missing=", 5, out)
  val () = _count_line(bytes, start, stop, shards, "unexpected=", 6, out)
  val () = _out(out)
in 0 end

(* the counts of one kind as "N name, " in the summary's sentence *)
fn _count_phrase {name_size:nat}{l:agz}{start:nat}{stop:int | start <= stop; stop <= 4096}{shards:nat}
  (bytes: !$A.borrow(byte, l, 4096), start: int start, stop: int stop, shards: int shards,
   name: string name_size, kind: int, out: !$B.builder_v >> $B.builder_v): void = let
  val () = _put_int(out, _count(bytes, start, stop, shards, 1, kind, 0))
in _bput(out, name) end

(* the job summary's markdown; 0 when every job passed, else 1 *)
fn _summary {l:agz}{start:nat}{stop:int | start <= stop; stop <= 4096}{shards:nat}
  (bytes: !$A.borrow(byte, l, 4096), start: int start, stop: int stop, shards: int shards): int = let
  val passed = _count(bytes, start, stop, shards, 1, 0, 0)
  var out : $B.builder_v = $B.create()
  val () = _bput(out, "## Hunt: ")
  val () = _put_int(out, shards)
  val () = _bput(out, " fresh jobs\n\n")
  val () = _count_phrase(bytes, start, stop, shards, " passed, ", 0, out)
  val () = _count_phrase(bytes, start, stop, shards, " failed, ", 1, out)
  val () = _count_phrase(bytes, start, stop, shards, " signaled, ", 2, out)
  val () = _count_phrase(bytes, start, stop, shards, " hung, ", 3, out)
  val () = _count_phrase(bytes, start, stop, shards, " unknown, ", 4, out)
  val () = _count_phrase(bytes, start, stop, shards, " with no result, ", 5, out)
  val () = _count_phrase(bytes, start, stop, shards, " unexpected\n\n", 6, out)
  val () = _lines(bytes, start, stop, shards, 1, out)
  val () = _out(out)
in (if passed = shards then 0 else 1) end

(* ============================================================
   plan
   ============================================================ *)

fun _matrix {n:nat}{i:nat | i <= n + 1} .<n + 1 - i>.
  (out: !$B.builder_v >> $B.builder_v, i: int i, n: int n): void =
  if i > n then ()
  else let
    val () = (if i > 1 then _put(out, 44) else ())
    val () = _put_int(out, i)
  in _matrix(out, i + 1, n) end

fn _plan {shards:nat} (shards: int shards): int = let
  var out : $B.builder_v = $B.create()
  val () = _bput(out, "matrix=[")
  val () = _matrix(out, 1, shards)
  val () = _bput(out, "]\n")
  val () = _out(out)
in 0 end

(* ============================================================
   run
   ============================================================ *)

fn _argument (text: $B.builder_v): $P.arg_entry = let
  val @(array, size) = $B.into_arr(text)
in @(array, size) end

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

(* How the child ended, as the line of the result file *)
fn _result_text (outcome: $P.child_outcome): $B.builder_v = let
  var out : $B.builder_v = $B.create()
  val () = (case+ outcome of
    | ~$P.child_exited(code) =>
      (if code = 0 then _bput(out, "passed\n")
       else if code = 124 then _bput(out, "hung\n")
       else if code > 0 then let
         val () = _bput(out, "failed ")
         val () = _put_plain(out, code, 10)
       in _put(out, 10) end
       else _bput(out, "unknown\n"))
    | ~$P.child_signaled(signal) =>
      (if signal > 0 then let
         val () = _bput(out, "signaled ")
         val () = _put_plain(out, signal, 10)
       in _put(out, 10) end
       else _bput(out, "unknown\n"))
    | ~$P.child_wait_failed(_) => _bput(out, "unknown\n")
    | ~$P.child_wait_unexpected(_) => _bput(out, "unknown\n"))
in out end

(* timeout LIMIT PROGRAM ARGUMENT... (the arguments from start on), its stdin /dev/null and
   its stdout and stderr this process's: how it ended as a result line *)
fn _timeout {l:agz}{size:nat | size <= 4096}{start:nat | start <= size}
  {limit_start:nat}{limit_stop:int | limit_start <= limit_stop; limit_stop <= 4096}
  (bytes: !$A.borrow(byte, l, 4096), size: int size, start: int start,
   limit_start: int limit_start, limit_stop: int limit_stop): $B.builder_v = let
  val () = fileref_flush(stdout_ref)
  val @(nul_proof | path) = $P.path_of_string_proved("timeout")
  val @(frozen_path, path_borrow) = $A.barr_freeze(path)
  val argv = $L.list_vt_cons(_argument(_builder_of("timeout")),
    $L.list_vt_cons(_argument(_range_text(bytes, limit_start, limit_stop)), _rest(bytes, size, start)))
  val spawned = $P.spawn_inherit_env_proved(nul_proof | path_borrow, argv, $P.dev_null(), $P.inherit(), $P.inherit())
  val () = $A.cborrow_drop(frozen_path, path_borrow)
  val () = $A.barr_free($A.barr_thaw(frozen_path))
in
  case+ spawned of
  | ~$R.ok(started) => let
      val+ ~$P.spawn_pipes_mk(child, stdin_pipe, stdout_pipe, stderr_pipe) = started
      val () = $P.pipe_end_close(stdin_pipe)
      val () = $P.pipe_end_close(stdout_pipe)
      val () = $P.pipe_end_close(stderr_pipe)
    in _result_text($P.child_wait_outcome(child)) end
  | ~$R.err(_) => _builder_of("unknown\n")
end

fn _run {l:agz}{size:nat | size <= 4096}{result_start:nat}{result_stop:int | result_start <= result_stop; result_stop <= size}
  {limit_start:nat}{limit_stop:int | limit_start <= limit_stop; limit_stop <= size}{start:nat | start <= size}
  (bytes: !$A.borrow(byte, l, 4096), size: int size, result_start: int result_start, result_stop: int result_stop,
   limit_start: int limit_start, limit_stop: int limit_stop, start: int start): int =
  if _write_file(_range_text(bytes, result_start, result_stop),
    _timeout(bytes, size, start, limit_start, limit_stop)) then 0
  else let
    val () = _out_text("::error::hunt: cannot write the result file\n")
  in 1 end

(* ============================================================
   The command
   ============================================================ *)

#define USAGE "usage: hunt plan SHARDS | run RESULT LIMIT PROGRAM [ARGUMENT...] | summary DIRECTORY SHARDS | counts DIRECTORY SHARDS\n"

fn _usage (): int = let
  val () = _out_text(USAGE)
in 2 end

(* the number is one the arguments gave (~1: they gave none) *)
fn _planned {shards:int} (shards: int shards): int = if shards >= 1 then _plan(shards) else _usage()

fn _summarized {l:agz}{start:nat}{stop:int | start <= stop; stop <= 4096}{shards:int}
  (bytes: !$A.borrow(byte, l, 4096), start: int start, stop: int stop, shards: int shards): int =
  if shards >= 1 then _summary(bytes, start, stop, shards) else _usage()

fn _counted {l:agz}{start:nat}{stop:int | start <= stop; stop <= 4096}{shards:int}
  (bytes: !$A.borrow(byte, l, 4096), start: int start, stop: int stop, shards: int shards): int =
  if shards >= 1 then _counts(bytes, start, stop, shards) else _usage()

fn _ran {l:agz}{size:nat | size <= 4096}{result_start:nat}{result_stop:int | result_start <= result_stop; result_stop <= size}
  {limit_start:nat}{limit_stop:int | limit_start <= limit_stop; limit_stop <= size}{start:nat | start <= size}
  (bytes: !$A.borrow(byte, l, 4096), size: int size, result_start: int result_start, result_stop: int result_stop,
   limit_start: int limit_start, limit_stop: int limit_stop, start: int start): int =
  if _limit_ok(bytes, limit_start, limit_stop)
  then _run(bytes, size, result_start, result_stop, limit_start, limit_stop, start) else _usage()

implement main0 () = let
  val arguments = $A.alloc<byte>(4096)
  val size = _arguments_read(arguments)
  val @(frozen, view) = $A.freeze<byte>(arguments)
  val @(command_start, command_stop) = _argument_range(view, size, 1)
  val @(second_start, second_stop) = _argument_range(view, size, 2)
  val @(third_start, third_stop) = _argument_range(view, size, 3)
  val @(fourth_start, _) = _argument_range(view, size, 4)
  val shards_second = _number_in(view, second_start, second_stop, 1, 64)
  val shards_third = _number_in(view, third_start, third_stop, 1, 64)
  val fits = (size < 4095): bool
  val status = (if ~fits then let
      val () = _out_text("hunt: the arguments are over 4095 bytes\n")
    in 2 end
    else if _is(view, command_start, command_stop, "plan") && third_start >= size
    then _planned(shards_second)
    else if _is(view, command_start, command_stop, "run") && second_stop > second_start && fourth_start < size
    then _ran(view, size, second_start, second_stop, third_start, third_stop, fourth_start)
    else if _is(view, command_start, command_stop, "summary") && second_stop > second_start
      && fourth_start >= size
    then _summarized(view, second_start, second_stop, shards_third)
    else if _is(view, command_start, command_stop, "counts") && second_stop > second_start
      && fourth_start >= size
    then _counted(view, second_start, second_stop, shards_third)
    else _usage()): int
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in (if status <> 0 then exit_void(status) else ()) end
