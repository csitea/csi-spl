#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_red_control_check (spec 193 T1), hermetic: a throwaway git
# repo, one commit per case, each checked alone (RED_CONTROL_RANGE=<sha>).
#   1. a commit with no test file is n/a, exit 0
#   2. a new test with a valid Red-control and Green line is OK
#   3. a test change with no evidence at all is refused and named
#   4. a vacuous red (rc=0 failed=0: the case never failed) is refused
#   5. a green with skipped=2 is refused; one with passed=0 is refused
#   6. a green that leaves the skipped count out is refused
#   7. two tests changed, evidence for one: the other is refused by name
#   8. a Go test named by its package dir (`store/`) is OK
#   9. a *.inc.sh helper alone is n/a; lines that name no changed file do not count
#  10. a range: one refused commit among OK ones fails the whole run
#  11. an unreadable range is FATAL, exit 1
#  12. a count is a whole word: not_skipped=0 and skipped=0/2 are refused
#  13. a red whose defect text says rc=0 failed=0 before `->` is OK
#  14. a root commit that adds a test is checked, not n/a
#  15. a line naming a.tst.sh.old does not count for a.tst.sh
# Controls: mutants of the action (the skipped check, the red line checks,
# the per-file naming, the count's word anchors, the read after `->`,
# --root and the basename's right anchor removed) must ACCEPT the commits
# of 5, 4, 7, 12, 14 and 15, or REFUSE 13, so each case catches its defect.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export IN_ORC_RUN=spl-red-control-check
R="$T/repo"; mkdir -p "$R/t" "$R/store"
g() { git -C "$R" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "$@"; }
g init -q
# mk <msg> <path=content>...: one commit, prints its sha
mk() {
  local msg="$1" kv; shift
  for kv in "$@"; do printf '%s\n' "${kv#*=}" >>"$R/${kv%%=*}"; done
  g add -A >/dev/null && g commit -q -m "$msg" && g rev-parse HEAD
}
chk() { SNIPPET='do_spl_red_control_check' in_orc RED_CONTROL_REPO="$R" "$@" 2>&1; }
GOOD_A=$'feat: a\n\nRed-control: t/a.tst.sh on the old guard -> rc=1 failed=2\nGreen: t/a.tst.sh -> rc=0 passed=9 failed=0 skipped=0'

c1="$(mk 'docs: readme' README=x)"
c2="$(mk "$GOOD_A" t/a.tst.sh=a1)"
c3="$(mk 'fix: b, no evidence' t/b.tst.sh=b1)"
c4="$(mk $'fix: b\n\nRed-control: t/b.tst.sh on the old guard -> rc=0 failed=0\nGreen: t/b.tst.sh -> rc=0 passed=3 failed=0 skipped=0' t/b.tst.sh=b2)"
c5="$(mk $'fix: b\n\nRed-control: b.tst.sh, guard removed -> rc=1 failed=1\nGreen: b.tst.sh -> rc=0 passed=3 failed=0 skipped=2' t/b.tst.sh=b3)"
c5b="$(mk $'fix: b\n\nRed-control: b.tst.sh, guard removed -> rc=1 failed=1\nGreen: b.tst.sh -> rc=0 passed=0 failed=0 skipped=0' t/b.tst.sh=b4)"
c6="$(mk $'fix: b\n\nRed-control: b.tst.sh, guard removed -> rc=1 failed=1\nGreen: b.tst.sh -> rc=0 passed=3 failed=0' t/b.tst.sh=b5)"
c7="$(mk "$GOOD_A" t/a.tst.sh=a2 t/test-c.sh=c1)"
c8="$(mk $'fix: store\n\nRed-control: go test -run TestX ./internal/store/ on the old query -> rc=1 failed=1\nGreen: go test -run TestX ./internal/store/ -> rc=0 passed=4 failed=0 skipped=0' store/x_test.go=x1)"
c9="$(mk $'chore: helper\n\nRed-control: t/a.tst.sh -> rc=1 failed=1' t/lib.inc.sh=l1)"
c12="$(mk $'fix: e\n\nRed-control: t/e.tst.sh -> rc=1 failed=1\nGreen: t/e.tst.sh -> rc=0 passed=1 failed=0 not_skipped=0' t/e.tst.sh=e1)"
c12b="$(mk $'fix: e\n\nRed-control: t/e.tst.sh -> rc=1 failed=1\nGreen: t/e.tst.sh -> rc=0 passed=1 failed=0 skipped=0/2' t/e.tst.sh=e2)"
c13="$(mk $'fix: e\n\nRed-control: t/e.tst.sh on the rc=0 failed=0 bug -> rc=1 failed=2\nGreen: t/e.tst.sh -> rc=0 passed=1 failed=0 skipped=0' t/e.tst.sh=e3)"
c15="$(mk $'fix: a\n\nRed-control: t/a.tst.sh.old -> rc=1 failed=1\nGreen: t/a.tst.sh.old -> rc=0 passed=1 failed=0 skipped=0' t/a.tst.sh=a3)"
R0="$T/root"; mkdir -p "$R0/t"; git -C "$R0" init -q; printf 'r\n' >"$R0/t/root.tst.sh"
git -C "$R0" add -A && git -C "$R0" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -q -m 'feat: root, no evidence'
c14="$(git -C "$R0" rev-parse HEAD)"
c9b="$(mk $'fix: d\n\nRed-control: t/a.tst.sh -> rc=1 failed=1\nGreen: t/a.tst.sh -> rc=0 passed=1 failed=0 skipped=0' t/d.tst.sh=d1)"

# 1
out="$(chk RED_CONTROL_RANGE="$c1")"; rc=$?
[ "$rc" -eq 0 ] && grep -q '^n/a .*no test file' <<<"$out" && pass "1. no test file: n/a, exit 0" || fail "1. (rc $rc: $out)"
# 2
out="$(chk RED_CONTROL_RANGE="$c2")"; rc=$?
[ "$rc" -eq 0 ] && grep -q '^OK .*1 test file' <<<"$out" && pass "2. a valid red + green: OK" || fail "2. (rc $rc: $out)"
# 3
out="$(chk RED_CONTROL_RANGE="$c3")"; rc=$?
[ "$rc" -eq 1 ] && grep -q "REFUSE ${c3:0:12} t/b.tst.sh: red control absent, green run absent" <<<"$out" \
  && pass "3. no evidence: refused and named" || fail "3. (rc $rc: $out)"
# 4
out="$(chk RED_CONTROL_RANGE="$c4")"; rc=$?
[ "$rc" -eq 1 ] && grep -q 'red control vacuous' <<<"$out" && pass "4. a red with rc=0 failed=0 is refused as vacuous" || fail "4. (rc $rc: $out)"
# 5
out="$(chk RED_CONTROL_RANGE="$c5")"; rc=$?
[ "$rc" -eq 1 ] && grep -q 'green run vacuous' <<<"$out" && pass "5. a green with skipped=2 is refused" || fail "5. skipped (rc $rc: $out)"
out="$(chk RED_CONTROL_RANGE="$c5b")"; rc=$?
[ "$rc" -eq 1 ] && grep -q 'green run vacuous' <<<"$out" && pass "5. a green with passed=0 is refused" || fail "5. passed=0 (rc $rc: $out)"
# 6
out="$(chk RED_CONTROL_RANGE="$c6")"; rc=$?
[ "$rc" -eq 1 ] && grep -q 'green run vacuous' <<<"$out" && pass "6. a green with no skipped count is refused" || fail "6. (rc $rc: $out)"
# 7
out="$(chk RED_CONTROL_RANGE="$c7")"; rc=$?
[ "$rc" -eq 1 ] && grep -q 'REFUSE .* t/test-c.sh: red control absent' <<<"$out" && ! grep -q 'REFUSE .* t/a.tst.sh' <<<"$out" \
  && pass "7. two tests, evidence for one: the other is refused by name" || fail "7. (rc $rc: $out)"
# 8
out="$(chk RED_CONTROL_RANGE="$c8")"; rc=$?
[ "$rc" -eq 0 ] && grep -q '^OK ' <<<"$out" && pass "8. a Go test named by its package dir: OK" || fail "8. (rc $rc: $out)"
# 9
out="$(chk RED_CONTROL_RANGE="$c9")"; rc=$?
[ "$rc" -eq 0 ] && grep -q '^n/a ' <<<"$out" && pass "9. a *.inc.sh helper alone: n/a" || fail "9. helper (rc $rc: $out)"
out="$(chk RED_CONTROL_RANGE="$c9b")"; rc=$?
[ "$rc" -eq 1 ] && grep -q 'REFUSE .* t/d.tst.sh: red control absent' <<<"$out" \
  && pass "9. lines that name another test do not count for this one" || fail "9. naming (rc $rc: $out)"
# 10
out="$(chk RED_CONTROL_RANGE="$c1..$c3")"; rc=$?
[ "$rc" -eq 1 ] && grep -q '^OK ' <<<"$out" && grep -q '^REFUSE ' <<<"$out" && grep -q 'FAIL 1 commit(s)' <<<"$out" \
  && pass "10. one refused commit in a range fails the run" || fail "10. (rc $rc: $out)"
out="$(chk RED_CONTROL_RANGE="$c1..$c2")"; rc=$?
[ "$rc" -eq 0 ] && grep -q 'OK 1 commit(s) carry red + green evidence, 0 change no test' <<<"$out" \
  && pass "10. ...and an all-OK range passes" || fail "10. ok range (rc $rc: $out)"
# 11
out="$(chk RED_CONTROL_RANGE=nosuchref..HEAD)"; rc=$?
[ "$rc" -eq 1 ] && grep -q 'FATAL cannot read the range' <<<"$out" && pass "11. an unreadable range is FATAL" || fail "11. (rc $rc: $out)"
# 12
out="$(chk RED_CONTROL_RANGE="$c12")"; rc=$?
[ "$rc" -eq 1 ] && grep -q 'green run vacuous' <<<"$out" && pass "12. not_skipped=0 is not a skipped count: refused" || fail "12. prefix (rc $rc: $out)"
out="$(chk RED_CONTROL_RANGE="$c12b")"; rc=$?
[ "$rc" -eq 1 ] && grep -q 'green run vacuous' <<<"$out" && pass "12. skipped=0/2 is not skipped=0: refused" || fail "12. fraction (rc $rc: $out)"
# 13
out="$(chk RED_CONTROL_RANGE="$c13")"; rc=$?
[ "$rc" -eq 0 ] && grep -q '^OK ' <<<"$out" && pass "13. counts in the defect text before -> do not count: OK" || fail "13. (rc $rc: $out)"
# 14
out="$(SNIPPET='do_spl_red_control_check' in_orc RED_CONTROL_REPO="$R0" RED_CONTROL_RANGE="$c14" 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && grep -q 'REFUSE .* t/root.tst.sh: red control absent' <<<"$out" && pass "14. a root commit adding a test is checked: refused" || fail "14. (rc $rc: $out)"
# 15
out="$(chk RED_CONTROL_RANGE="$c15")"; rc=$?
[ "$rc" -eq 1 ] && grep -q 'REFUSE .* t/a.tst.sh: red control absent' <<<"$out" && pass "15. a line naming a.tst.sh.old does not count for a.tst.sh" || fail "15. (rc $rc: $out)"

# controls: each mutant must let its case's commit through
FUNC="$PROJ_ROOT/src/bash/run/spl-red-control-check.func.sh"
mutant() { # <name> <python find> <python replace>
  mkdir -p "$T/m-$1/src/bash/run" && ln -sfn "$PROJ_ROOT/lib" "$T/m-$1/lib"
  python3 - "$FUNC" "$T/m-$1/src/bash/run/spl-red-control-check.func.sh" "$2" "$3" <<'EOF'
import sys
s = open(sys.argv[1]).read()
assert sys.argv[3] in s, sys.argv[3]
open(sys.argv[2], "w").write(s.replace(sys.argv[3], sys.argv[4], 1))
EOF
}
mchk() { local m="$1"; shift; SNIPPET='do_spl_red_control_check' PROJ_ROOT="$T/m-$m" in_orc RED_CONTROL_REPO="$R" "$@" 2>&1; }
mutant skip '10#$skipped == 0' '1'
out="$(mchk skip RED_CONTROL_RANGE="$c5")"; rc=$?
[ "$rc" -eq 0 ] && pass "control 5: without the skipped check the skipped=2 commit passes" || fail "control 5 (rc $rc: $out)"
mutant red2 '[[ -n "$rc" && -n "$failed" ]] && (( 10#$rc != 0 && 10#$failed >= 1 ))' 'true'
out="$(mchk red2 RED_CONTROL_RANGE="$c4")"; rc=$?
[ "$rc" -eq 0 ] && pass "control 4: without the red checks the vacuous red passes" || fail "control 4b (rc $rc: $out)"
mutant name 'grep -qiE "(^|[^A-Za-z0-9_.-])($names)" <<<"$line" || continue' ':'
out="$(mchk name RED_CONTROL_RANGE="$c7")"; rc=$?
[ "$rc" -eq 0 ] && pass "control 7: without the per-file naming the unnamed test passes" || fail "control 7 (rc $rc: $out)"
mutant left '(^|[^A-Za-z0-9_])$2=' '(^|[^a-z])$2='
out="$(mchk left RED_CONTROL_RANGE="$c12")"; rc=$?
[ "$rc" -eq 0 ] && pass "control 12: with the old left anchor not_skipped=0 passes" || fail "control 12a (rc $rc: $out)"
mutant right '=[0-9]+([^A-Za-z0-9_/.]|$)"' '=[0-9]+"'
out="$(mchk right RED_CONTROL_RANGE="$c12b")"; rc=$?
[ "$rc" -eq 0 ] && pass "control 12: without the right anchor skipped=0/2 passes" || fail "control 12b (rc $rc: $out)"
mutant arrow '<<<"${1##*->}"' '<<<"$1"'
out="$(mchk arrow RED_CONTROL_RANGE="$c13")"; rc=$?
[ "$rc" -eq 1 ] && grep -q 'red control vacuous' <<<"$out" && pass "control 13: reading the whole line refuses the valid red" || fail "control 13 (rc $rc: $out)"
mutant root 'diff-tree --root ' 'diff-tree '
out="$(SNIPPET='do_spl_red_control_check' PROJ_ROOT="$T/m-root" in_orc RED_CONTROL_REPO="$R0" RED_CONTROL_RANGE="$c14" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && grep -q '^n/a ' <<<"$out" && pass "control 14: without --root the root commit is n/a" || fail "control 14 (rc $rc: $out)"
mutant bright 'names="${b//./\\.}([^A-Za-z0-9_.-]|$)"' 'names="${b//./\\.}"'
out="$(mchk bright RED_CONTROL_RANGE="$c15")"; rc=$?
[ "$rc" -eq 0 ] && pass "control 15: without the right anchor a.tst.sh.old counts" || fail "control 15 (rc $rc: $out)"

[ "$fails" -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
