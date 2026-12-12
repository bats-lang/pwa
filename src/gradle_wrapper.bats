(* gradle_wrapper -- the Gradle the generated Android project builds with
   (bats-lang/pwa#192, keyword: gradle-wrapper, .claude/rules/android-lock.md).

   The version and the checksum below are the one place pwa states them, as exact text:
   the generated build-android.sh puts gradle-wrapper.properties, written from them, over
   the one `cap add android` made, so the app builds with the Gradle pwa tested and the
   wrapper verifies the download against the published checksum. *)

#include "share/atspre_staload.hats"

#use builder as B

(* The Gradle release pinned: the newest stable 8.x at least 7 days old. 8.x is the
   line Capacitor's Android template (AGP 8.13) is made for. *)
#pub fn gradle_version (): [n:pos | n <= 32] string n

(* the body of https://services.gradle.org/distributions/gradle-<version>-bin.zip.sha256 *)
#pub fn gradle_sha256 (): string 64

(* gradle-wrapper.properties for the release `version`, its distribution verified against
   `sha256`: the keys and values Gradle's own `wrapper` task writes, in its order *)
#pub fn build_gradle_wrapper_properties {nv:pos | nv <= 32}{n:nat | n + 400 <= $B.BUILDER_CAP}
  (b: !$B.builder(n) >> [m:nat | n <= m; m <= n + 400] $B.builder(m), version: string nv, sha256: string 64): void

implement gradle_version () = "8.14.8"

implement gradle_sha256 () = "94da89692fc3ca6d2d0ce6bb48548762ea0f1897ba444286f5c7f3759c7af651"

implement build_gradle_wrapper_properties (b, version, sha256) = let
  val () = $B.bput(b, "distributionBase=GRADLE_USER_HOME\n")
  val () = $B.bput(b, "distributionPath=wrapper/dists\n")
  val () = $B.bput(b, "distributionSha256Sum=")
  val () = $B.bput(b, sha256)
  val () = $B.bput(b, "\n")
  val () = $B.bput(b, "distributionUrl=https\\://services.gradle.org/distributions/gradle-")
  val () = $B.bput(b, version)
  val () = $B.bput(b, "-bin.zip\n")
  val () = $B.bput(b, "networkTimeout=10000\n")
  val () = $B.bput(b, "validateDistributionUrl=true\n")
  val () = $B.bput(b, "zipStoreBase=GRADLE_USER_HOME\n")
  val () = $B.bput(b, "zipStorePath=wrapper/dists\n")
in end

(* ============================================================
   Tests (bats test): the file holds the pin, and another pin gives another file
   ============================================================ *)

$UNITTEST.run begin
#use array as A

fun _same_bytes {l1,l2:agz}{n:nat | n <= $B.BUILDER_CAP}{i:nat | i <= n} .<n - i>.
  (b1: !$A.borrow(byte, l1, $B.BUILDER_CAP), b2: !$A.borrow(byte, l2, $B.BUILDER_CAP), n: int n, i: int i): bool =
  if i >= n then true
  else if byte2int0($A.read<byte>(b1, i)) = byte2int0($A.read<byte>(b2, i)) then _same_bytes(b1, b2, n, i + 1)
  else false

(* whether the two builders hold the same text *)
fn _same (b1: $B.builder_v, b2: $B.builder_v): bool = let
  val @(a1, k1) = $B.to_arr(b1)
  val @(a2, k2) = $B.to_arr(b2)
  val @(fz1, bv1) = $A.freeze<byte>(a1)
  val @(fz2, bv2) = $A.freeze<byte>(a2)
  val r = (if k1 = k2 then _same_bytes(bv1, bv2, k1, 0) else false): bool
  val () = $A.drop<byte>(fz1, bv1)
  val () = $A.free<byte>($A.thaw<byte>(fz1))
  val () = $A.drop<byte>(fz2, bv2)
  val () = $A.free<byte>($A.thaw<byte>(fz2))
in r end

fn _pinned (): bool = let
  var made = $B.create()
  val () = build_gradle_wrapper_properties(made, gradle_version(), gradle_sha256())
  var written = $B.create()
  val () = $B.bput(written, "distributionBase=GRADLE_USER_HOME\ndistributionPath=wrapper/dists\n")
  val () = $B.bput(written, "distributionSha256Sum=")
  val () = $B.bput(written, gradle_sha256())
  val () = $B.bput(written, "\n")
  val () = $B.bput(written, "distributionUrl=https\\://services.gradle.org/distributions/gradle-")
  val () = $B.bput(written, gradle_version())
  val () = $B.bput(written, "-bin.zip\n")
  val () = $B.bput(written, "networkTimeout=10000\nvalidateDistributionUrl=true\n")
  val () = $B.bput(written, "zipStoreBase=GRADLE_USER_HOME\nzipStorePath=wrapper/dists\n")
in _same(made, written) end

fn _other_pin_is_written (): bool = let
  var made = $B.create()
  val () = build_gradle_wrapper_properties(made, "9.9.2", "971fcd7150ca4ba04852c0b2ca0d2d0ab9468e14b03473eab19528809914c76b")
  var written = $B.create()
  val () = $B.bput(written, "distributionBase=GRADLE_USER_HOME\ndistributionPath=wrapper/dists\n")
  val () = $B.bput(written, "distributionSha256Sum=971fcd7150ca4ba04852c0b2ca0d2d0ab9468e14b03473eab19528809914c76b\n")
  val () = $B.bput(written, "distributionUrl=https\\://services.gradle.org/distributions/gradle-9.9.2-bin.zip\n")
  val () = $B.bput(written, "networkTimeout=10000\nvalidateDistributionUrl=true\n")
  val () = $B.bput(written, "zipStoreBase=GRADLE_USER_HOME\nzipStorePath=wrapper/dists\n")
in _same(made, written) end

fn _other_pin_differs (): bool = let
  var pinned = $B.create()
  val () = build_gradle_wrapper_properties(pinned, gradle_version(), gradle_sha256())
  var other = $B.create()
  val () = build_gradle_wrapper_properties(other, "9.9.2", "971fcd7150ca4ba04852c0b2ca0d2d0ab9468e14b03473eab19528809914c76b")
in not (_same(pinned, other)) end

(* the file the package pins holds its version and its checksum, as the text Gradle's wrapper task writes *)
fn test_the_file_holds_the_pin (): bool = _pinned()

(* a different version and checksum give the file for that version and checksum, and not the pinned one *)
fn test_another_pin_another_file (): bool = _other_pin_is_written() && _other_pin_differs()
end
