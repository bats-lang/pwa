#!/bin/bash
# hunt (bats-lang/pwa#235) against fixtures of the jobs' results (tests/hunt/results, one directory
# for each case, hunt-result-I/hunt-result.txt for each job as actions/download-artifact lays
# the artifacts out): the summary and the counts of each case against the text they must give
# (tests/hunt/expected), the line `run` writes for a command that passes, fails, is cut off by
# its limit, kills the timeout that runs it, cannot be started, and a result file that cannot
# be written, the matrix `plan` prints, and each argument it refuses.
# Shell, since it drives a built binary against files (tests/queue-passed/check.sh is the
# precedent); the tool it tests is bats.
#
# usage: tests/hunt/check.sh <hunt binary>
set -eu
BIN=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
HERE=$(cd "$(dirname "$0")" && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
FAILED=0

# expect <name> <wanted exit> <wanted stdout file> <command...>: the command's exit and stdout
expect() {
  name=$1; want_rc=$2; want_out=$3; shift 3
  set +e
  "$@" > "$TMP/out" 2> "$TMP/err"
  rc=$?
  set -e
  echo "== $name (exit $rc)"
  cat "$TMP/out"; cat "$TMP/err"
  if [ "$rc" != "$want_rc" ] || ! cmp -s "$TMP/out" "$want_out"; then
    echo "FAIL $name: wanted exit $want_rc and"; cat "$want_out"
    FAILED=$((FAILED + 1))
  fi
}

# the text of a result for a command that ran under `hunt run`
# result <name> <wanted line> <limit> <program and arguments...>
result() {
  name=$1; want=$2; limit=$3; shift 3
  rm -f "$TMP/result"
  printf '%s\n' "$want" > "$TMP/want"
  expect "run $name" 0 /dev/null "$BIN" run "$TMP/result" "$limit" "$@"
  if ! cmp -s "$TMP/result" "$TMP/want"; then
    echo "FAIL run $name: the result file holds"; cat "$TMP/result"; echo "wanted"; cat "$TMP/want"
    FAILED=$((FAILED + 1))
  fi
}

# the three cases of results: all passed (0), a hang (1), and one of each kind with a job whose
# artifact is not there (job 6) and texts that are no result (1)
for case in "all-passed 3 0" "one-hung 4 1" "mixed 11 1"; do
  set -- $case
  expect "summary $1" "$3" "$HERE/expected/$1.summary" "$BIN" summary "$HERE/results/$1" "$2"
  expect "counts $1" 0 "$HERE/expected/$1.counts" "$BIN" counts "$HERE/results/$1" "$2"
done

# the line of each way a command ends. The limit is 1s, so the hang is seen at once
result passed passed 5s true
result failed "failed 7" 5s sh -c 'exit 7'
result not-found "failed 127" 5s no-such-program-of-hunt
result hung hung 1s sleep 30
# the limit is the program's own to hit: a command that exits 124 is read as hung (documented)
result exit-124 hung 5s sh -c 'exit 124'
# the command kills the timeout that runs it (its parent), so the signal ends the timeout itself
result signaled "signaled 9" 5s sh -c 'kill -KILL $PPID; sleep 5'
# the arguments reach the command as they are, spaces and all
result arguments passed 5s sh -c 'test "$1" = "a b  c"' sh 'a b  c'
# a timeout that cannot be found (no PATH) cannot be started
printf 'unknown\n' > "$TMP/want"
rm -f "$TMP/result"
expect "run unknown" 0 /dev/null env PATH=/nonexistent "$BIN" run "$TMP/result" 5s true
cmp -s "$TMP/result" "$TMP/want" || { echo "FAIL run unknown"; cat "$TMP/result"; FAILED=$((FAILED + 1)); }
# a result file that cannot be written is the tool's failure
printf '::error::hunt: cannot write the result file\n' > "$TMP/want"
expect "run unwritable" 1 "$TMP/want" "$BIN" run "$TMP/no-such-directory/result" 5s true

# the matrix
printf 'matrix=[1]\n' > "$TMP/want"
expect "plan 1" 0 "$TMP/want" "$BIN" plan 1
printf 'matrix=[1,2,3]\n' > "$TMP/want"
expect "plan 3" 0 "$TMP/want" "$BIN" plan 3
python3 -c "print('matrix=[' + ','.join(str(i) for i in range(1, 65)) + ']')" > "$TMP/want"
expect "plan 64" 0 "$TMP/want" "$BIN" plan 64

# each refusal: exit 2 and the usage line
printf 'usage: hunt plan SHARDS | run RESULT LIMIT PROGRAM [ARGUMENT...] | summary DIRECTORY SHARDS | counts DIRECTORY SHARDS\n' > "$TMP/usage"
expect "no arguments" 2 "$TMP/usage" "$BIN"
expect "another command" 2 "$TMP/usage" "$BIN" print 3
expect "plan 0" 2 "$TMP/usage" "$BIN" plan 0
expect "plan 65" 2 "$TMP/usage" "$BIN" plan 65
expect "plan not a number" 2 "$TMP/usage" "$BIN" plan 3x
expect "plan empty" 2 "$TMP/usage" "$BIN" plan ""
expect "plan two numbers" 2 "$TMP/usage" "$BIN" plan 3 4
expect "run limit zero" 2 "$TMP/usage" "$BIN" run "$TMP/r" 0s true
expect "run limit without a unit" 2 "$TMP/usage" "$BIN" run "$TMP/r" 5 true
expect "run limit with a bad unit" 2 "$TMP/usage" "$BIN" run "$TMP/r" 5d true
expect "run limit over 999" 2 "$TMP/usage" "$BIN" run "$TMP/r" 1000s true
expect "run without a program" 2 "$TMP/usage" "$BIN" run "$TMP/r" 5s
expect "summary without a count" 2 "$TMP/usage" "$BIN" summary "$HERE/results/mixed"
expect "summary of no jobs" 2 "$TMP/usage" "$BIN" summary "$HERE/results/mixed" 0
expect "counts of too many jobs" 2 "$TMP/usage" "$BIN" counts "$HERE/results/mixed" 65

if [ "$FAILED" != 0 ]; then echo "$FAILED case(s) failed"; exit 1; fi
echo "all cases passed"
