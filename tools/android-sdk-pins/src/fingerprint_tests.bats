(* fingerprint_tests -- the tests of android-sdk-pins fingerprints (bats-lang/pwa#96, #384;
   area keyword key-fingerprints, .claude/rules/key-fingerprints.md), run by `bats test` in
   tools/android-sdk-pins after `bats build`, on keystores made here with keytool, in
   build/fingerprint-tests: the fingerprints printed are the certificate's own (read a
   second way, from the exported certificate with openssl), the password reaches no output,
   a Play SHA-1 that is the key's own is refused (in either case), another key's is
   accepted (in either case), a malformed one is refused with nothing of it printed, a
   wrong password or alias fails with keytool's reason, the job summary holds the
   fingerprints and not the password, and android.yml's step calls the tool. *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B
#use list as L
#use process as P

staload "smoke_files.sats"

#define PASSWORD "s3cretpassw0rd"

(* ============================================================
   Builders
   ============================================================ *)

fn _put (out: !$B.builder_v >> $B.builder_v, value: int): void =
  if $B.length(out) < 524288 then $B.put_byte(out, $AR.low_byte(value)) else ()

fn _bput {text_size:nat} (out: !$B.builder_v >> $B.builder_v, text: string text_size): void = let
  fun loop {i:nat | i <= text_size} .<text_size - i>.
    (out: !$B.builder_v >> $B.builder_v, text: string text_size, size: int text_size, i: int i): void =
    if i >= size then ()
    else let
      val () = _put(out, char2int0(string_get_at(text, i)))
    in loop(out, text, size, i + 1) end
in loop(out, text, g1u2i(string1_length(text)), 0) end

fn _text {text_size:nat} (text: string text_size): $B.builder_v = let
  var out : $B.builder_v = $B.create()
  val () = _bput(out, text)
in out end

(* build/fingerprint-tests/<file> *)
fn _path {f:nat | f < 200} (file: string f): $B.builder_v = path2("build/fingerprint-tests", file)

(* the byte, none when ~1 *)
fn _put_unless_none (out: !$B.builder_v >> $B.builder_v, value: int): void =
  if value >= 0 then _put(out, value) else ()

(* The kinds of copy: 0 as it is, 1 lower case, 2 without its colons, 3 without its last
   pair and the colon before it, 4 with its first pair ZZ *)
fun _copy_kind {l:agz}{size:nat | size <= 524288}{i:nat | i <= size} .<size - i>.
  (view: !$A.borrow(byte, l, 524288), size: int size, i: int i, kind: int, out: !$B.builder_v >> $B.builder_v): void =
  if i >= size then ()
  else let
    val value = byte2int0($A.read<byte>(view, i))
    val emitted = (if kind = 1 && value >= 65 && value <= 70 then value + 32
      else if kind = 2 && value = 58 then ~1
      else if kind = 3 && i + 3 >= size then ~1
      else if kind = 4 && i < 2 then 90
      else value): int
    val () = _put_unless_none(out, emitted)
  in _copy_kind(view, size, i + 1, kind, out) end

(* value's text, copied as kind says, appended to out; value consumed *)
fn _append (out: !$B.builder_v >> $B.builder_v, value: $B.builder_v, kind: int): void = let
  val @(array, size) = $B.to_arr(value)
  val @(frozen, view) = $A.freeze<byte>(array)
  val () = _copy_kind(view, size, 0, kind, out)
  val () = $A.drop<byte>(frozen, view)
in $A.free<byte>($A.thaw<byte>(frozen)) end

(* NAME=value as one argument; value consumed *)
fn _assign {n:nat} (name: string n, value: $B.builder_v): $P.arg_entry = let
  var out : $B.builder_v = $B.create()
  val () = _bput(out, name)
  val () = _put(out, 61)
  val () = _append(out, value, 0)
in arg_of(out) end

(* ============================================================
   Files
   ============================================================ *)

(* Whether needle's bytes are at place of the haystack *)
fn _needle_at {lh,ln:agz}{size:nat | size <= 131072}{place:nat}{count:nat | count <= 524288}
  (haystack: !$A.borrow(byte, lh, 131072), size: int size, place: int place,
   needle: !$A.borrow(byte, ln, 524288), count: int count): bool = let
  fun loop {j:nat | j <= count} .<count - j>.
    (haystack: !$A.borrow(byte, lh, 131072), needle: !$A.borrow(byte, ln, 524288), j: int j): bool =
    if j >= count then true
    else if place + j >= size then false
    else if byte2int0($A.read<byte>(haystack, place + j)) <> byte2int0($A.read<byte>(needle, j)) then false
    else loop(haystack, needle, j + 1)
in loop(haystack, needle, 0) end

(* Whether the file holds the needle's text (not empty); the builders consumed *)
fn _holds (path: $B.builder_v, needle: $B.builder_v): bool = let
  val buffer = $A.alloc<byte>(131072)
  val size = read_into(path, buffer)
  val @(frozen, view) = $A.freeze<byte>(buffer)
  val @(needle_array, count) = $B.to_arr(needle)
  val @(needle_frozen, needle_view) = $A.freeze<byte>(needle_array)
  fun search {lh,ln:agz}{size:nat | size <= 131072}{place:nat | place <= size}{count:nat | count <= 524288} .<size - place>.
    (view: !$A.borrow(byte, lh, 131072), size: int size, place: int place,
     needle_view: !$A.borrow(byte, ln, 524288), count: int count): bool =
    if place >= size then false
    else if _needle_at(view, size, place, needle_view, count) then true
    else search(view, size, place + 1, needle_view, count)
  val found = (if size < 0 then false else if count = 0 then false
    else search(view, size, 0, needle_view, count)): bool
  val () = $A.drop<byte>(needle_frozen, needle_view)
  val () = $A.free<byte>($A.thaw<byte>(needle_frozen))
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in found end

fn _holds_text {f,t:nat | f < 200} (file: string f, text: string t): bool = _holds(_path(file), _text(text))

(* The rest of the line after the label in the file, empty when the label is not there *)
fn _value {f,t:nat | f < 200} (file: string f, label: string t): $B.builder_v = let
  val buffer = $A.alloc<byte>(131072)
  val size = read_into(_path(file), buffer)
  val @(frozen, view) = $A.freeze<byte>(buffer)
  var out : $B.builder_v = $B.create()
  fun copy {l:agz}{size:nat | size <= 131072}{i:nat | i <= size} .<size - i>.
    (view: !$A.borrow(byte, l, 131072), size: int size, i: int i, out: !$B.builder_v >> $B.builder_v): void =
    if i >= size then ()
    else let
      val value = byte2int0($A.read<byte>(view, i))
    in if value = 10 then () else let val () = _put(out, value) in copy(view, size, i + 1, out) end end
  val () = (if size < 0 then () else let
      val place = find_from(view, size, 0, label)
      val start = place + g1u2i(string1_length(label))
    in if place < 0 then () else if start > size then () else copy(view, size, start, out) end)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in out end

(* The fingerprints the tool printed for a case *)
fn _sha1_of {f:nat | f < 200} (file: string f): $B.builder_v = _value(file, "Upload key SHA-1: ")
fn _sha256_of {f:nat | f < 200} (file: string f): $B.builder_v = _value(file, "Upload key SHA-256: ")

(* ============================================================
   Checks of a value
   ============================================================ *)

(* Whether the value is pairs bytes of upper case hex, colon separated; consumed *)
fn _hex_form (value: $B.builder_v, pairs: int): bool = let
  val @(array, size) = $B.to_arr(value)
  val @(frozen, view) = $A.freeze<byte>(array)
  fun loop {l:agz}{size:nat | size <= 524288}{i:nat | i <= size} .<size - i>.
    (view: !$A.borrow(byte, l, 524288), size: int size, i: int i): bool =
    if i >= size then true
    else let
      val value = byte2int0($A.read<byte>(view, i))
      val good = (if i - (i / 3) * 3 = 2 then value = 58
        else (value >= 48 && value <= 57) || (value >= 65 && value <= 70)): bool
    in if good then loop(view, size, i + 1) else false end
  val result = (size = 3 * pairs - 1 && loop(view, size, 0)): bool
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in result end

(* Whether the value (AA:BB:...) is the digest that `openssl dgst -r` wrote first in
   the file (lower case hex), pair by pair; the value consumed *)
fn _is_digest {f:nat | f < 200} (value: $B.builder_v, file: string f, pairs: int): bool = let
  val buffer = $A.alloc<byte>(131072)
  val size = read_into(_path(file), buffer)
  val @(frozen, view) = $A.freeze<byte>(buffer)
  val @(array, count) = $B.to_arr(value)
  val @(value_frozen, value_view) = $A.freeze<byte>(array)
  fn upper (value: int): int = if value >= 97 && value <= 102 then value - 32 else value
  fun loop {lh,lv:agz}{size:nat | size <= 131072}{count:nat | count <= 524288}{i:nat | i <= count} .<count - i>.
    (view: !$A.borrow(byte, lh, 131072), size: int size,
     value_view: !$A.borrow(byte, lv, 524288), count: int count, i: int i): bool =
    if i >= count then true
    else let
      val digit = i - (i / 3) * 3
      val pair = i / 3
      val place = 2 * pair + digit
    in
      if digit = 2 then loop(view, size, value_view, count, i + 1)
      else if place >= size then false
      else if upper(byte2int0($A.read<byte>(view, place))) <> byte2int0($A.read<byte>(value_view, i)) then false
      else loop(view, size, value_view, count, i + 1)
    end
  val same = (if size < 0 then false else count = 3 * pairs - 1 && loop(view, size, value_view, count, 0)): bool
  val () = $A.drop<byte>(value_frozen, value_view)
  val () = $A.free<byte>($A.thaw<byte>(value_frozen))
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in same end

(* Whether the two values are the same text; both consumed *)
fn _same (first: $B.builder_v, second: $B.builder_v): bool = let
  val @(first_array, first_size) = $B.to_arr(first)
  val @(second_array, second_size) = $B.to_arr(second)
  val @(first_frozen, first_view) = $A.freeze<byte>(first_array)
  val @(second_frozen, second_view) = $A.freeze<byte>(second_array)
  fun loop {l1,l2:agz}{size:nat | size <= 524288}{i:nat | i <= size} .<size - i>.
    (first_view: !$A.borrow(byte, l1, 524288), second_view: !$A.borrow(byte, l2, 524288), size: int size, i: int i): bool =
    if i >= size then true
    else if byte2int0($A.read<byte>(first_view, i)) <> byte2int0($A.read<byte>(second_view, i)) then false
    else loop(first_view, second_view, size, i + 1)
  val same = (first_size = second_size && loop(first_view, second_view, first_size, 0)): bool
  val () = $A.drop<byte>(first_frozen, first_view)
  val () = $A.free<byte>($A.thaw<byte>(first_frozen))
  val () = $A.drop<byte>(second_frozen, second_view)
  val () = $A.free<byte>($A.thaw<byte>(second_frozen))
in same end

(* ============================================================
   Running
   ============================================================ *)

fn _one (first: $P.arg_entry): $L.listv($P.arg_entry) = $L.list_vt_cons(first, $L.list_vt_nil())

(* program with arguments, its output written to build/fingerprint-tests/<name>.out and .err *)
fn _quiet {p,n:nat | p < 4000; n < 100} (program: string p, args: $L.listv($P.arg_entry), name: string n): int = let
  var out : $B.builder_v = _path(name)
  val () = _bput(out, ".out")
  var err : $B.builder_v = _path(name)
  val () = _bput(err, ".err")
in run_into(program, args, $L.list_vt_nil(), out, err) end

(* keytool -genkeypair of the alias upload, the password PASSWORD *)
fn _make_key {f,d:nat | f < 200; d < 4000} (file: string f, dname: string d): int =
  _quiet("keytool", $L.list_vt_cons(arg_text("-genkeypair"), $L.list_vt_cons(arg_text("-keystore"),
    $L.list_vt_cons(arg_of(_path(file)), $L.list_vt_cons(arg_text("-storepass"), $L.list_vt_cons(arg_text(PASSWORD),
    $L.list_vt_cons(arg_text("-keypass"), $L.list_vt_cons(arg_text(PASSWORD), $L.list_vt_cons(arg_text("-alias"),
    $L.list_vt_cons(arg_text("upload"), $L.list_vt_cons(arg_text("-dname"), $L.list_vt_cons(arg_text(dname),
    $L.list_vt_cons(arg_text("-keyalg"), $L.list_vt_cons(arg_text("RSA"), $L.list_vt_cons(arg_text("-keysize"),
    $L.list_vt_cons(arg_text("2048"), $L.list_vt_cons(arg_text("-validity"), _one(arg_text("30")))))))))))))))))),
    "make-key")

(* `openssl dgst -<algorithm> -r` of the exported certificate, into <algorithm>.out *)
fn _digest {a,o:nat | a < 100; o < 100} (algorithm: string a, option: string o): int =
  _quiet("openssl", $L.list_vt_cons(arg_text("dgst"), $L.list_vt_cons(arg_text(option),
    $L.list_vt_cons(arg_text("-r"), _one(arg_of(_path("a.der")))))), algorithm)

(* build/fingerprint-tests/summary when wanted, else empty *)
fn _summary_path (wanted: bool): $B.builder_v =
  if wanted then _path("summary") else $B.create()

(* build/fingerprint-tests/<name><suffix> *)
fn _case_file {n,x:nat | n < 100} (name: string n, suffix: string x): $B.builder_v = let
  var out : $B.builder_v = _path(name)
  val () = _bput(out, suffix)
in out end

(* The tool on the keystore, as android.yml runs it, with the password, the alias, the
   Play SHA-1 (empty: none) and, when summary, build/fingerprint-tests/summary as the job
   summary (else empty: none) in its environment; its
   output in build/fingerprint-tests/<name>.out and .err; its status *)
fn _tool {n,k,w,a:nat | n < 100; k < 200}
  (name: string n, keystore: string k, password: string w, alias: string a,
   play: $B.builder_v, summary: bool): int = let
  var out : $B.builder_v = _path(name)
  val () = _bput(out, ".out")
  var err : $B.builder_v = _path(name)
  val () = _bput(err, ".err")
  val extra = $L.list_vt_cons(_assign("KEYSTORE_PASSWORD", _text(password)),
    $L.list_vt_cons(_assign("KEY_ALIAS", _text(alias)), $L.list_vt_cons(_assign("PLAY_SIGNING_SHA1", play),
    _one(_assign("GITHUB_STEP_SUMMARY", _summary_path(summary))))))
in
  run_into("dist/debug/android-sdk-pins", $L.list_vt_cons(arg_text("fingerprints"), _one(arg_of(_path(keystore)))),
    extra, out, err)
end

(* The two keystores, the exported certificate of the first, its digests by openssl,
   and the tool's plain run on each (plain, other), made once *)
fn _keys (): void =
  if size_of(_path("other.out")) > 0 then ()
  else let
    val _ = run_program("rm", $L.list_vt_cons(arg_text("-rf"), _one(arg_text("build/fingerprint-tests"))), $L.list_vt_nil())
    val _ = run_program("mkdir", $L.list_vt_cons(arg_text("-p"), _one(arg_text("build/fingerprint-tests"))), $L.list_vt_nil())
    val _ = _make_key("a.jks", "CN=Test")
    val _ = _make_key("b.jks", "CN=Other")
    val _ = _quiet("keytool", $L.list_vt_cons(arg_text("-exportcert"), $L.list_vt_cons(arg_text("-keystore"),
      $L.list_vt_cons(arg_of(_path("a.jks")), $L.list_vt_cons(arg_text("-storepass"), $L.list_vt_cons(arg_text(PASSWORD),
      $L.list_vt_cons(arg_text("-alias"), $L.list_vt_cons(arg_text("upload"), $L.list_vt_cons(arg_text("-file"),
      _one(arg_of(_path("a.der"))))))))))), "export")
    val _ = _digest("sha1", "-sha1")
    val _ = _digest("sha256", "-sha256")
    val _ = _tool("plain", "a.jks", PASSWORD, "upload", $B.create(), false)
    val _ = _tool("other", "b.jks", PASSWORD, "upload", $B.create(), false)
  in () end

fn _fingerprint_of {f:nat | f < 200} (file: string f, use_sha256: bool): $B.builder_v =
  if use_sha256 then _sha256_of(file) else _sha1_of(file)

(* The Play SHA-1 made of a case's fingerprint: before, the SHA-1 (or the SHA-256) of the
   case copied as kind says (_copy_kind), then after *)
fn _play {b,f,t:nat | f < 200} (before: string b, file: string f, use_sha256: bool, kind: int, after: string t): $B.builder_v = let
  var out : $B.builder_v = $B.create()
  val () = _bput(out, before)
  val () = _append(out, _fingerprint_of(file, use_sha256), kind)
  val () = _bput(out, after)
in out end

$UNITTEST.run begin

(* the fingerprints printed are the certificate's own, in the form AA:BB:..., and with no
   Play SHA-1 nothing is checked; the password reaches neither stream *)
fn test_fingerprints_are_the_certificates (): bool = let
  val () = _keys()
  val status = _tool("plain", "a.jks", PASSWORD, "upload", $B.create(), false)
in status = 0
  && _hex_form(_sha1_of("plain.out"), 20) && _hex_form(_sha256_of("plain.out"), 32)
  && _is_digest(_sha1_of("plain.out"), "sha1.out", 20)
  && _is_digest(_sha256_of("plain.out"), "sha256.out", 32)
  && ~_holds_text("plain.out", "Play app signing")
  && ~_holds_text("plain.out", PASSWORD) && ~_holds_text("plain.err", PASSWORD) end

(* another key's fingerprint differs *)
fn test_other_key_differs (): bool = let
  val () = _keys()
in _hex_form(_sha1_of("other.out"), 20) && ~_same(_sha1_of("other.out"), _sha1_of("plain.out")) end

(* the key's own SHA-1 as the Play SHA-1 is refused, in upper and in lower case *)
fn test_own_sha1_refused (): bool = let
  val () = _keys()
  val same = _tool("same", "a.jks", PASSWORD, "upload", _play("", "plain.out", false, 0, ""), false)
  val lower = _tool("same-lower", "a.jks", PASSWORD, "upload", _play("", "plain.out", false, 1, ""), false)
in same <> 0 && _holds_text("same.err", "upload key's SHA-1")
  && lower <> 0 && _holds_text("same-lower.err", "upload key's SHA-1") end

(* another key's SHA-1 is accepted, in upper and in lower case, and printed in upper case *)
fn test_other_sha1_accepted (): bool = let
  val () = _keys()
  val different = _tool("different", "a.jks", PASSWORD, "upload", _play("", "other.out", false, 0, ""), false)
  val lower = _tool("different-lower", "a.jks", PASSWORD, "upload", _play("", "other.out", false, 1, ""), false)
in different = 0 && lower = 0
  && _holds(_path("different.out"), _play("Play app signing SHA-1: ", "other.out", false, 0, " (not the upload key's)\n"))
  && _holds(_path("different-lower.out"), _play("Play app signing SHA-1: ", "other.out", false, 0, " (not the upload key's)\n")) end

(* not a SHA-1 fingerprint: refused, with the reason, and nothing of it printed *)
fn _malformed {n:nat | n < 100} (name: string n, play: $B.builder_v): bool = let
  val status = _tool(name, "a.jks", PASSWORD, "upload", play, false)
in status <> 0 && _holds(_case_file(name, ".err"), _text("not a SHA-1 fingerprint"))
  && ~_holds(_case_file(name, ".out"), _text("junk")) && ~_holds(_case_file(name, ".err"), _text("junk")) end

fn test_malformed_refused (): bool = let
  val () = _keys()
in _malformed("no-colons", _play("", "other.out", false, 2, ""))
  && _malformed("short", _play("", "other.out", false, 3, ""))
  && _malformed("the-sha256", _play("", "plain.out", true, 0, ""))
  && _malformed("not-hex", _play("", "other.out", false, 4, ""))
  && _malformed("own-then-line", _play("", "plain.out", false, 0, "\njunk"))
  && _malformed("line-then-own", _play("junk\n", "plain.out", false, 0, ""))
  && _malformed("other-then-line", _play("", "other.out", false, 0, "\njunk"))
  && _malformed("line-then-other", _play("junk\n", "other.out", false, 0, ""))
  && _malformed("own-then-newline", _play("", "plain.out", false, 0, "\n"))
  && _malformed("newline-then-own", _play("\n", "plain.out", false, 0, "")) end

(* a wrong password fails with keytool's reason, and the password is not printed *)
fn test_wrong_password_fails (): bool = let
  val () = _keys()
  val status = _tool("wrong-password", "a.jks", "wrong-password-x", "upload", $B.create(), false)
in status <> 0 && _holds_text("wrong-password.err", "password was incorrect")
  && ~_holds_text("wrong-password.out", "wrong-password-x") && ~_holds_text("wrong-password.err", "wrong-password-x") end

(* a wrong alias fails with keytool's reason *)
fn test_wrong_alias_fails (): bool = let
  val () = _keys()
  val status = _tool("wrong-alias", "a.jks", PASSWORD, "nothing", $B.create(), false)
in status <> 0 && _holds_text("wrong-alias.err", "does not exist") end

(* the job summary holds both fingerprints, and not the password *)
fn test_summary (): bool = let
  val () = _keys()
  val _ = run_program("rm", $L.list_vt_cons(arg_text("-f"), _one(arg_of(_path("summary")))), $L.list_vt_nil())
  val status = _tool("summary", "a.jks", PASSWORD, "upload", $B.create(), true)
in status = 0
  && _holds(_path("summary"), _sha1_of("plain.out")) && _holds(_path("summary"), _sha256_of("plain.out"))
  && ~_holds_text("summary", PASSWORD) end

(* android.yml's step runs the tool with the secrets and the input, after the tool is had *)
fn test_workflow_calls_the_tool (): bool = let
  val buffer = $A.alloc<byte>(131072)
  val size = read_into(text_of("../../.github/workflows/android.yml"), buffer)
  val @(frozen, view) = $A.freeze<byte>(buffer)
  val get = (if size < 0 then ~1 else find_from(view, size, 0,
    "      - name: Get the android-sdk-pins tool\n        uses: actions/download-artifact@")): int
  val step = (if size < 0 then ~1 else find_from(view, size, 0,
"      - name: Signing key fingerprints
        if: env.ANDROID_KEYSTORE != '' && inputs.pwa-ref != ''
        env:
          KEYSTORE_PASSWORD: ${{ secrets.KEYSTORE_PASSWORD }}
          KEY_ALIAS: ${{ secrets.KEY_ALIAS }}
          PLAY_SIGNING_SHA1: ${{ inputs.play-signing-sha1 }}
        run: sdk-pins-bin/android-sdk-pins fingerprints \"$ANDROID_KEYSTORE\"
")): int
  val needs_ref = (if size < 0 then ~1 else find_from(view, size, 0,
"      - name: A Play signing SHA-1 needs pwa-ref
        if: inputs.play-signing-sha1 != '' && inputs.pwa-ref == ''
")): int
  val needs_key = (if size < 0 then ~1 else find_from(view, size, 0,
"      - name: A Play signing SHA-1 needs a signing key
        if: inputs.play-signing-sha1 != '' && env.ANDROID_KEYSTORE == ''
")): int
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in get >= 0 && step > get && needs_ref > step && needs_key > needs_ref end

end
