#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the gate's side of do_spl_push_master's fast path (SPL-7579):
#          PRE_PUSH_CARRY_PARTS, set by the pre-push hook only on the worker's
#          own marked push after a gate that PASSED lost the push to a master
#          move on paths disjoint from the lane's. STUB parts (iac and api
#          pass iff <tree>/<dir>/flag says 'good'; hygiene and iac count their
#          runs), so nothing heavy runs; SPL_GATE_SLOTS=0, no box slot is taken.
#     1. carry "iac": iac (a slot part) does not run, logs PART iac PASS-carried;
#        hygiene (cheap) runs; rc 0; the run writes no tree-pass record
#        CONTROL: the same tree without the carry runs iac
#     2. a cheap part named in the carry still runs (hygiene)
#     3. a part that takes no slot (PRE_PUSH_SLOT_PARTS='') is never carried
#     4. a carried run is no blank check: a red api part not in the carry
#        still FAILs the gate (rc 1)
#     5. the carry and its run id never reach a part's processes
#   THE BINDING (W1, W2 of g-022's review): a part carries only on a pass this
#   gate recorded under the same run id (PRE_PUSH_CARRY_RUN) on the same lane
#   patch-ids. Case 0 makes that record with a whole pass under run R1.
#     6. W1 g-022's probe B: a carry under a run id with no recorded pass (R2),
#        with none at all, or over a planted record file -> iac RUNS, the log
#        says carry REFUSED
#     7. W2 the lane's file has other bytes under the same path name -> iac RUNS;
#        a clean rebase onto a trunk that moved elsewhere keeps the patch-ids
#        and still carries
#     8. W3 _pp_gate_reads: a master change to a workflow, cnf, a carried
#        part's test, a lint config, a manifest or the gate's code is a gate
#        input; a product file, or a test of a part not carried, is not
#------------------------------------------------------------------------------
set -uo pipefail
unset PRE_PUSH_NO_CACHE PRE_PUSH_MODE PRE_PUSH_SKIP_PASSED PRE_PUSH_ONLY PRE_PUSH_LINT PRE_PUSH_LINT_ONLY PRE_PUSH_CROSS PRE_PUSH_E2E PRE_PUSH_FEATURES PRE_PUSH_CARRY_PARTS PRE_PUSH_CARRY_RUN PRE_PUSH_CARRY_PASS PRE_PUSH_SLOT_PARTS 2>/dev/null || true
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
FUNC="$(cd "$TEST_DIR/../run" && pwd)/check-pre-push.func.sh"

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }
eq() { [ "$2" = "$3" ] && pass "$1" || fail "$1" "want '$2' got '$3'"; }

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
ROOT=$(mktemp -d); trap 'rm -rf "$ROOT"' EXIT
R="$ROOT/repo"; LOG="$ROOT/pp.log"; PASSF="$ROOT/tree.pass"; CPASS="$ROOT/carry.pass"; HYG="$ROOT/hyg.runs"; IAC="$ROOT/iac.runs"
git init -q "$R"
for d in csi-spl-api csi-spl-iac; do mkdir -p "$R/$d"; echo good >"$R/$d/flag"; done
git -C "$R" add -A; git -C "$R" commit -qm seed; git -C "$R" branch trunk; git -C "$R" checkout -q -b lane
echo x >"$R/csi-spl-iac/a.sh"; git -C "$R" add -A; git -C "$R" commit -qm "lane: iac"

gate() {  # [env...] -> rc; this run's verdict lines in $LOG
  : >"$LOG"; : >"$HYG"; : >"$IAC"
  ( env "$@" PRE_PUSH_TREE="$R" PRE_PUSH_BASE=trunk PRE_PUSH_LOG="$LOG" PRE_PUSH_CACHE="$ROOT/parts.green" \
      PRE_PUSH_PASS="$PASSF" PRE_PUSH_CARRY_PASS="$CPASS" PRE_PUSH_NO_CACHE=1 PRE_PUSH_EXTRA_PATH='' SPL_GATE_SLOTS=0 HYG="$HYG" IAC="$IAC" \
      bash -c '. "$0"
        do_check_dist_hygiene() { echo x >>"$HYG"; }
        _pp_missing_tools() { :; }; _ppl_plan() { _PPL_SELECTED=""; }; _ppl_typos() { :; }; _pp_release_note() { :; }
        _pp_part_iac() { echo x >>"$IAC"; [ -n "${SEEN:-}" ] && bash -c '"'"'echo "${PRE_PUSH_CARRY_PARTS-unset} ${PRE_PUSH_CARRY_RUN-unset}"'"'"' >"$SEEN"
          grep -q good "$1/csi-spl-iac/flag"; }
        _pp_part_api() { grep -q good "$1/csi-spl-api/flag" || { echo "FAIL: api flag is not good"; return 1; }; }
        do_log() { echo "$*"; }
        do_check_pre_push' "$FUNC" ) >"$ROOT/out" 2>&1
}
n() { wc -l <"$1" | tr -d ' '; }
recs() { wc -l 2>/dev/null <"$PASSF" | tr -d ' ' || echo 0; }

# 0
gate PRE_PUSH_CARRY_RUN=R1; eq "0. a whole pass under run R1 -> rc 0" 0 "$?"
eq "0. ... iac ran" 1 "$(n "$IAC")"
eq "0. ... it recorded one carry pass per planned part" "$(grep -m1 '^PRE_PUSH_PLAN' "$ROOT/out" | sed 's/.*parts=//' | wc -w | tr -d ' ')" "$(n "$CPASS")"

# 1
r0="$(recs)"
gate PRE_PUSH_CARRY_RUN=R1 PRE_PUSH_CARRY_PARTS="iac"; eq "1. carry iac under R1 -> rc 0" 0 "$?"
eq "1. ... iac (a slot part) did not run" 0 "$(n "$IAC")"
grep -q ' PART iac PASS-carried 0s .*fast-path=SPL-7579' "$LOG" && pass "1. ... logged PART iac PASS-carried" \
  || fail "1. ... logged PART iac PASS-carried" "$(grep ' PART iac ' "$LOG")"
eq "1. ... hygiene (cheap) ran" 1 "$(n "$HYG")"
eq "1. ... a carried run writes no tree-pass record" "$r0" "$(recs)"
gate; eq "1. CONTROL: no carry -> rc 0" 0 "$?"
eq "1. CONTROL: ... iac ran" 1 "$(n "$IAC")"

# 2
gate PRE_PUSH_CARRY_RUN=R1 PRE_PUSH_CARRY_PARTS="hygiene iac"; eq "2. a cheap part named in the carry still runs (hygiene)" "1 0" "$(n "$HYG") $(n "$IAC")"

# 3
gate PRE_PUSH_CARRY_RUN=R1 PRE_PUSH_CARRY_PARTS="iac" PRE_PUSH_SLOT_PARTS=""; eq "3. a part that takes no slot is never carried (iac ran)" 1 "$(n "$IAC")"

# 6 W1 (before 4 and 5 add lane commits)
refused() { grep -q 'carry REFUSED for iac' "$ROOT/out" && pass "$1 ... the log says carry REFUSED" || fail "$1 ... the log says carry REFUSED" "$(grep -i carry "$ROOT/out" | sed -n 1,3p)"; }
gate PRE_PUSH_CARRY_RUN=R2 PRE_PUSH_CARRY_PARTS="iac"; eq "6. W1 probe B: carry iac under run R2 (no recorded pass) -> iac RUNS" "0 1" "$? $(n "$IAC")"; refused "6. R2"
gate PRE_PUSH_CARRY_PARTS="iac"; eq "6. W1 carry iac with no run id -> iac RUNS" "0 1" "$? $(n "$IAC")"; refused "6. no run id"
cp "$CPASS" "$ROOT/cpass.keep"; printf 'parts=iac\n%s\n' "$(printf 'carry-pass v1 run=R3 part=iac' | sha1sum | cut -c1-40)" >>"$CPASS"
gate PRE_PUSH_CARRY_RUN=R3 PRE_PUSH_CARRY_PARTS="iac"; eq "6. W1 a planted record line (R3) -> iac RUNS" "0 1" "$? $(n "$IAC")"
cp "$ROOT/cpass.keep" "$CPASS"

# 7 W2
cp -a "$R" "$ROOT/repo.keep"
echo y >"$R/csi-spl-iac/a.sh"; git -C "$R" add -A; git -C "$R" commit -q --amend -m "lane: iac"
gate PRE_PUSH_CARRY_RUN=R1 PRE_PUSH_CARRY_PARTS="iac"; eq "7. W2 same path, other bytes -> iac RUNS" "0 1" "$? $(n "$IAC")"; refused "7. W2"
rm -rf "$R"; cp -a "$ROOT/repo.keep" "$R"
git -C "$R" checkout -q trunk; echo z >"$R/other.txt"; git -C "$R" add -A; git -C "$R" commit -qm "trunk moved"
git -C "$R" checkout -q lane; git -C "$R" rebase -q trunk
gate PRE_PUSH_CARRY_RUN=R1 PRE_PUSH_CARRY_PARTS="iac"; eq "7. W2 a clean rebase onto a moved trunk keeps the patch-ids -> iac carried" "0 0" "$? $(n "$IAC")"

# 4
echo bad >"$R/csi-spl-api/flag"; echo t >"$R/csi-spl-api/t.go"; git -C "$R" add -A; git -C "$R" commit -qm "lane: api red"
gate PRE_PUSH_CARRY_RUN=R1 PRE_PUSH_CARRY_PARTS="iac"; eq "4. carry iac, a red api part -> the gate FAILs (rc 1)" 1 "$?"
grep -q ' PART api FAIL ' "$LOG" && pass "4. ... api logged FAIL" || fail "4. ... api logged FAIL" "$(grep ' PART api ' "$LOG")"
echo good >"$R/csi-spl-api/flag"; git -C "$R" commit -qam "lane: api green"

# 5
gate PRE_PUSH_CARRY_RUN=R1 PRE_PUSH_CARRY_PARTS="api" SEEN="$ROOT/seen5"; eq "5. the carry and its run id never reach a part's processes" "unset unset" "$(cat "$ROOT/seen5" 2>/dev/null)"

# 8 W3, against the real gate tables of this tree
TOP="$(cd "$TEST_DIR/../../../.." && pwd)"
reads() { bash -c '. "$1"; _pp_gate_reads "$2" "$3"' _ "$FUNC" "$TOP" "$1"; }
IN=".github/workflows/10_ci-quality.yml
csi-spl-cnf/csi-spl/dev.env.yaml
csi-spl-orc/src/bash/tests/spl-push-master.tst.sh
csi-spl-iac/.shellcheckrc
.shellcheck-warning-baseline.txt
csi-spl-wui/package.json
csi-spl-wui/pnpm-lock.yaml
csi-spl-api/src/go/spool-hub-api/go.sum
csi-spl-iac/src/bash/run/check-pre-push-lint.func.sh
csi-spl-iac/src/bash/run/sec-shellcheck.func.sh
csi-spl-iac/lib/bash/funcs/gate-slot.func.sh
csi-spl-orc/src/bash/run/spl-push-master.func.sh"
OUT="csi-spl-orc/src/bash/run/spl-blog-check.func.sh
csi-spl-doc/doc/md/pre-push-gate.md
csi-spl-wui/tests/unit/cleancode.test.mjs"
got="$(printf '%s\n%s\n' "$IN" "$OUT" | reads "orc orc-features hygiene")"
eq "8. W3 every gate input is named (orc carried)" "$IN" "$got"
got="$(printf '%s\n' "csi-spl-wui/tests/unit/cleancode.test.mjs" | reads "orc wui")"
eq "8. W3 ... a test of a carried part (wui) is a gate input" "csi-spl-wui/tests/unit/cleancode.test.mjs" "$got"

echo "-- check-pre-push-carry.tst.sh: $fails failed"
[ "$fails" -eq 0 ]
