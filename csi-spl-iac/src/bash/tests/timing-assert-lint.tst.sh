#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: timing-assert-lint.py (the lint-test-timing pre-push part, SPL-8395
#          row 2) refuses an ADDED test line that asserts a fixed wall-clock
#          bound of <= 10 s, and only that.
#   1. bash hits: an elapsed var vs a literal (-lt, -le, (( < )), reversed
#      -gt), $((SECONDS - s)) -le N, a ms var, timeout N, timeout -k 1 2,
#      an inner timeout after an outer long one, sleep N; <check>, a sleep
#      line followed by a check line
#   2. bash passes: wait_event, a load-scaled bound, a non-literal timeout,
#      timeout 30, a count (not a clock) -le 1, a poll loop with break,
#      a comment, a lower bound, -lt 11
#   3. go hits: time.Since(..) > 5*time.Second, a Since var >= 600 ms,
#      time.After(2 * time.Second); passes: time.After(base + 5s), 30 s
#   4. --diff-base: a pre-existing hit is not reported, an added one is;
#      --ok allows it as ALLOWED (exit 0); a bad base fails closed (exit 2);
#      a renamed test's moved lines stay old, only its new line is refused
#   5. the pre-push part: an added assert is a lint-test-timing FAIL naming
#      its command; an event wait or a load-scaled bound passes; a push that
#      touches no test does not run the part; SPL_TIMING_ASSERT_OK allows a
#      hit and logs it
#------------------------------------------------------------------------------
set -uo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_PREFIX
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
LINT="$TEST_DIR/../scripts/timing-assert-lint.py"

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
# The fixtures write each planted bound as @N@ and fx turns it into N, so
# this file's own lines hold no literal bound for the part to refuse.
fx() { sed 's/@\([0-9.]*\)@/\1/g'; }

# hits_in <file> -> the "<line>:<kind>" of every hit, one per line
hits_in() { python3 "$LINT" "$1" 2>&1 | sed -nE 's/^TIMING [^:]+:([0-9]+): ([a-z]+):.*/\1:\2/p' | paste -sd' ' -; }

# 1. bash hits (line numbers in the comment column)
fx >"$T/hit.tst.sh" <<'EOF'
t0=$SECONDS; el=$((SECONDS - t0))
[ "$el" -lt @10@ ] && pass x
(( el < @5@ )) || fail x
[[ @8@ -gt $el ]] && pass x
check "fast" test $((SECONDS - s)) -le @3@
ms=$(( $(date +%s%3N) - m0 ))
test "$ms" -lt @6000@
timeout @3@ bash -c x
orphan="timeout -k 1 @2@ bash x"
timeout 15 script -qec 'timeout @5@ git log'
sleep @2@; [[ -f "$T/x" ]] && pass x
sleep @0.5@
grep -q done "$T/log"
EOF
got="$(hits_in "$T/hit.tst.sh")"
want="2:elapsed 3:elapsed 4:elapsed 5:elapsed 7:elapsed 8:timeout 9:timeout 10:timeout 11:sleep 12:sleep"
[[ "$got" == "$want" ]] && pass "1. every bash form of a fixed bound <= 10 s is a hit, at its line" \
  || fail "1. bash hits" "want '$want' got '$got'"

# 2. bash passes
cat >"$T/ok.tst.sh" <<'EOF'
# shellcheck source=wait-event.inc.sh
. "$TEST_DIR/wait-event.inc.sh"
t0=$SECONDS; el=$((SECONDS - t0))
wait_event 5 test -f "$T/x"
(( el < 5 * LOAD_SCALE ))
[ "$el" -lt "$((5 * scale))" ]
timeout "$CAP" bash -c x
timeout 30 bash -c x
[ "$count" -le 1 ] && pass x
for _ in $(seq 1 20); do sleep 1; [ -f "$T/rc" ] && break; done
# (( el < 5 )) in a comment
[ "$el" -ge 2 ] && pass "it waited"
[ "$el" -lt 11 ] && pass x
sleep 1 &
EOF
got="$(hits_in "$T/ok.tst.sh")"
[[ -z "$got" ]] && pass "2. an event wait, a scaled or non-literal bound, a count, a poll loop, a comment, > 10 s: no hit" \
  || fail "2. bash passes" "got '$got'"

# 3. go
fx >"$T/x_test.go" <<'EOF'
package x
func TestX(t *testing.T) {
	if d := time.Since(start); d > @5@*time.Second {
	took := time.Since(start)
	if took >= @600@ * time.Millisecond {
	case <-time.After(@2@ * time.Second):
	case <-time.After(refreshWait + 5*time.Second):
	if d := time.Since(start); d > 30*time.Second {
	// case <-time.After(time.Second):
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
}
EOF
got="$(hits_in "$T/x_test.go")"
want="3:elapsed 5:elapsed 6:after"
[[ "$got" == "$want" ]] && pass "3. go: a short elapsed bound and time.After hit; a scaled, a 30 s, a comment and a request context do not" \
  || fail "3. go" "want '$want' got '$got'"

# 4. --diff-base: added lines only
R="$T/r"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
git init -q "$R"
printf '%s\n' 'el=$((SECONDS - t0))' '[ "$el" -lt @5@ ] && pass old' | fx >"$R/a.tst.sh"
git -C "$R" add a.tst.sh; git -C "$R" commit -qm base; git -C "$R" branch -f base
printf '%s\n' 'timeout @3@ bash -c x' | fx >>"$R/a.tst.sh"
git -C "$R" commit -qam add
rc=0; out="$(cd "$R" && python3 "$LINT" --diff-base base a.tst.sh 2>&1)" || rc=$?
[[ "$rc" == 1 && "$out" == *"TIMING a.tst.sh:3: timeout"* && "$out" != *"a.tst.sh:2:"* ]] \
  && pass "4a. only the added line is refused; the pre-existing one is not" || fail "4a" "rc=$rc $out"
rc=0; out="$(cd "$R" && python3 "$LINT" --diff-base base --ok "a.tst.sh:3" a.tst.sh 2>&1)" || rc=$?
[[ "$rc" == 0 && "$out" == *"ALLOWED a.tst.sh:3: timeout"* ]] && pass "4b. --ok allows it, printed as ALLOWED" || fail "4b" "rc=$rc $out"
rc=0; out="$(cd "$R" && python3 "$LINT" --diff-base no-such-rev a.tst.sh 2>&1)" || rc=$?
[[ "$rc" == 2 ]] && pass "4c. an unknown base fails closed (exit 2)" || fail "4c" "rc=$rc $out"
# 4d. R7 a-371 W1: a moved test keeps its old lines as old. The file list is
# the NEW path only (as _pp_changed gives it), and that must not hide the
# rename from git diff -M.
git -C "$R" branch -f base2
git -C "$R" mv a.tst.sh moved.tst.sh
printf '%s\n' 'sleep @1@; [[ -f x ]] && pass new' | fx >>"$R/moved.tst.sh"
git -C "$R" add moved.tst.sh; git -C "$R" commit -qm move
rc=0; out="$(cd "$R" && python3 "$LINT" --diff-base base2 moved.tst.sh 2>&1)" || rc=$?
[[ "$rc" == 1 && "$out" == *"TIMING moved.tst.sh:4: sleep"* && "$out" != *"moved.tst.sh:2:"* && "$out" != *"moved.tst.sh:3:"* ]] \
  && pass "4d. a renamed test: only its added line is refused, the moved old ones are not" || fail "4d" "rc=$rc $out"

# 5. the pre-push part
RUN_DIR="$TEST_DIR/../run"
do_log() { echo "$*"; }
do_check_dist_hygiene() { return 0; }
# shellcheck source=../run/check-pre-push.func.sh
. "$RUN_DIR/check-pre-push.func.sh"
_pp_release_note() { return 0; }  # its fixture commits carry no release note; that part has its own suite
G="$T/repo"
TD=csi-spl-orc/src/bash/tests
mkdir -p "$G/$TD"
git -C "$G" init -q
printf '%s\n' '#!/bin/bash' 's0=$SECONDS' 'el=$((SECONDS - s0))' '[ "$el" -lt @5@ ] && echo old' | fx >"$G/$TD/old.tst.sh"
git -C "$G" add -A; git -C "$G" commit -qm baseline; git -C "$G" branch -f base
LOG="$T/pre-push.log"
gate() {
  local rc=0 out
  : >"$LOG"
  out="$(PRE_PUSH_LINT_ONLY=lint-test-timing PRE_PUSH_EXTRA_PATH='' PRE_PUSH_ONLY=lint \
    PRE_PUSH_TREE="$G" PRE_PUSH_BASE=base PRE_PUSH_LOG="$LOG" PRE_PUSH_NO_CACHE=1 \
    PRE_PUSH_CACHE="$T/cache" do_check_pre_push 2>&1)" || rc=$?
  printf '%s\n' "$out" >"$T/out"
  echo "$rc"
}
verdict() { sed -nE "s/.* PART $1 ([A-Za-z-]+) .*/\\1/p" "$LOG" | tail -1; }
plant() {  # <commit msg> <lines...>
  local m="$1"; shift
  printf '%s\n' "$@" | fx >>"$G/$TD/old.tst.sh"
  git -C "$G" add -A; git -C "$G" commit -qm "$m"
}
reset_to_base() { git -C "$G" reset -q --hard base; }

plant assert '(( el < @5@ )) && echo fast'
rc="$(gate)"
[[ "$rc" == 1 && "$(verdict lint-test-timing)" == FAIL ]] \
  && grep -q "TIMING $TD/old.tst.sh:5: elapsed" "$T/out" \
  && grep -q "timing-assert-lint.py --diff-base base $TD/old.tst.sh" "$T/out" \
  && ! grep -q "old.tst.sh:4:" "$T/out" \
  && pass "5a. an added fixed bound in a pushed test is a lint-test-timing FAIL naming its command; the old line is not" \
  || fail "5a. gate" "rc=$rc verdict=$(verdict lint-test-timing) $(grep -E 'TIMING|timing' "$T/out")"

reset_to_base
plant event '. "$TEST_DIR/wait-event.inc.sh"' 'wait_event 5 test -f "$T/done"' '(( el < 5 * LOAD_SCALE )) && echo scaled'
rc="$(gate)"
[[ "$rc" == 0 && "$(verdict lint-test-timing)" == PASS ]] \
  && pass "5b. an event wait and a load-scaled bound pass, with an old fixed bound still in the file" \
  || fail "5b. gate fixed" "rc=$rc verdict=$(verdict lint-test-timing) $(cat "$T/out")"

reset_to_base
printf '%s\n' '# notes' >"$G/notes.md"; git -C "$G" add -A; git -C "$G" commit -qm doc
rc="$(gate)"
[[ "$rc" == 0 && "$(verdict lint-test-timing)" != PASS && "$(verdict lint-test-timing)" != FAIL ]] \
  && ! grep -q 'timing-assert-lint.py' "$T/out" \
  && pass "5c. a push that touches no test does not run the part ($(verdict lint-test-timing))" \
  || fail "5c. untouched" "rc=$rc verdict=$(verdict lint-test-timing)"

reset_to_base
plant allowed 'timeout @3@ bash -c x'
rc=0; : >"$LOG"
out="$(SPL_TIMING_ASSERT_OK="$TD/old.tst.sh:5" PRE_PUSH_LINT_ONLY=lint-test-timing PRE_PUSH_EXTRA_PATH='' PRE_PUSH_ONLY=lint \
  PRE_PUSH_TREE="$G" PRE_PUSH_BASE=base PRE_PUSH_LOG="$LOG" PRE_PUSH_NO_CACHE=1 \
  PRE_PUSH_CACHE="$T/cache" do_check_pre_push 2>&1)" || rc=$?
[[ "$rc" == 0 && "$(verdict lint-test-timing)" == PASS ]] \
  && grep -q "WARN pre-push: SPL_TIMING_ASSERT_OK -- the fixed timing bound $TD/old.tst.sh:5: timeout" <<<"$out" \
  && pass "5d. SPL_TIMING_ASSERT_OK=<file:line> allows the hit and logs it" \
  || fail "5d. escape" "rc=$rc verdict=$(verdict lint-test-timing) $(grep -i timing <<<"$out")"

[[ "$fails" -eq 0 ]] && echo "PASS: all $(basename "$0") assertions"
exit "$fails"
