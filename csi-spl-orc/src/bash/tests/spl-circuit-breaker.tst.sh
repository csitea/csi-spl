#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the lane circuit breaker (spec 208 part 6, SPL-9253; owner HUM-10
#          878600e1 B), driven through the gate's own code: the iac
#          check-pre-push.func.sh is sourced, a stub part runs through
#          _pp_run_exec (its verdict lines call _pp_cb_note) and a "gate run"
#          ends the way do_check_pre_push ends (_pp_cb_end 1 or 0), on its
#          own SPOOL_ROOT with a stub spool-send.
#     1. a lane's 1st counted failure: today's rc 1, count 1, no message
#     2. the 2nd identical one in a row: rc 42, the summary written, exactly
#        one blocker in the mock spool to role seat 3; a 3rd: rc 42, still one
#     3. the summary names agent, task, issue, topic, part, signature and the
#        part's last lines; a planted fake token does not come through
#        (spool_redact.py), its redacted mark does
#     4. another signature resets the count to 1 (rc 1), and twice -> 42
#     5. a PASS resets: fail, pass, fail -> rc 1
#     6. a timeout never counts: twice -> rc 1, no state; nor a missing tool,
#        rc 127, a slot wait or a run budget (spl_cb_counts)
#     7. no AGENT_ID (a person): rc 1 twice, nothing written; a gate nested
#        in a part of another (SPL_CB_NESTED): off too
#     8. the wiring: do_check_pre_push sets up and ends through the breaker,
#        the push worker hands it the lane id, the seed says rc 42 = stop
#   Red on origin/master before SPL-9253: the breaker file does not exist,
#   every case fails.
#------------------------------------------------------------------------------
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
GATE="$APP_ROOT/csi-spl-iac/src/bash/run/check-pre-push.func.sh"
CB="${CB_FUNC:-$PROJ_ROOT/src/bash/run/spl-circuit-breaker.func.sh}"
[[ -r "$CB" ]] || { echo "FAIL: no $CB"; exit 1; }
# the gate this suite may run in exports SPL_CB_NESTED to its parts
unset SPL_CB_NESTED SPL_CB_AGENT SPL_CB_TO 2>/dev/null
export SPOOL_ROOT="$T/spool" TMPDIR="$T"
S="$SPOOL_ROOT" L=c-900 TOKEN="ghp_abcdefghijklmnopqrstuvwxyz0123456789"
mkdir -p "$S/$L/lifetime"
printf 'Topic: 11111111-2222-3333-4444-555555555555 (t1)\nTask: dispatch-x-lane\nIssue: SPL-1\n' >"$S/$L/lifetime/brief.md"
echo SPL-77 >"$S/$L/lifetime/issue"
# the stub spool-send: one file per message in a mock inbox, its --to in to.log
mkdir -p "$S/sent"
cat >"$T/send.sh" <<'EOF'
to="" body=""; while (( $# )); do case "$1" in --to) to="$2"; shift ;; --body) body="$2"; shift ;; esac; shift; done
echo "$to" >>"$SPOOL_ROOT/sent/to.log"; printf '%s\n' "$body" >"$SPOOL_ROOT/sent/msg.$RANDOM$RANDOM"
EOF
export SPL_CB_SEND="$T/send.sh" PRE_PUSH_BUDGET_CNF="$APP_ROOT/csi-spl-iac/src/bash/tests/fixtures/pre-push-budgets-pre-spl5574.yaml"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
do_log() { echo "$*"; }
# shellcheck source=/dev/null
. "$GATE"
# shellcheck source=/dev/null
. "$CB"

# a tree whose base ref is green: a stub part fails on HEAD when flag != good
R="$T/tree"
{ git init -q "$R"; echo good >"$R/flag"; git -C "$R" add flag; git -C "$R" commit -qm base; git -C "$R" branch trunkbase; } >/dev/null 2>&1
_stub_part() { [[ "$(cat "$1/flag")" == good ]] && return 0; echo "token $TOKEN in the log"; echo "FAIL: $(cat "$1/flag") is broken"; return 1; }
_timeout_part() { [[ "$1" == "$R" ]] || return 0; echo "slow"; return 124; }

# gate <flag> [part fn]: one gate run as do_check_pre_push runs it; prints its rc
gate() {
  echo "$1" >"$R/flag"
  local -a _PP_NAMES=() _PP_STAT=() _PP_SECS=(); local _PP_FAILED=0 _PP_PREEXIST=0 _PP_BASE_WT="" rc
  local _PP_TOP="$R" _PP_HEAD=x _PP_LOG="$T/pre-push.log" _PP_TIER=fast
  local _PP_CB_LANE _PP_CB_SIGS _PP_CB_TAIL _PP_CB_TAILF SPL_CB_NESTED="${SPL_CB_NESTED:-}"; _pp_cb_load; _pp_cb_setup
  _pp_run_exec stub "${2:-_stub_part}" "$R" trunkbase orc "" "$SECONDS" >>"$T/gate.out" 2>&1
  _pp_baseline_cleanup "$R" >/dev/null 2>&1
  if (( _PP_FAILED > 0 )); then _pp_cb_end 1 >>"$T/gate.out" 2>&1; else _pp_cb_end 0 >>"$T/gate.out" 2>&1; fi
  rc=$?; echo "$rc"
}
msgs() { find "$S/sent" -type f -name 'msg.*' | wc -l; }
st() { cut -f2 "$S/$L/circuit-breaker.tsv" 2>/dev/null || echo none; }
reset() { rm -f "$S/$L/circuit-breaker."* "$S/sent/"*; }
export AGENT_ID=$L

# --- 1. / 2. the first failure, then the same twice and three times ---------------------
r1="$(gate A)"; c1="$(st)"; m1="$(msgs)"
[[ "$r1" == 1 && "$c1" == 1 && "$m1" == 0 ]] && pass "1. 1st failure: today's rc 1, count 1, no message" || fail "1. rc=$r1 count=$c1 msgs=$m1 $(tail -5 "$T/gate.out")"
r2="$(gate A)"; m2="$(msgs)"
[[ "$r2" == 42 && "$m2" == 1 && -s "$S/$L/circuit-breaker.summary.md" ]] && pass "2. 2nd identical: rc 42, one blocker" || fail "2. rc=$r2 msgs=$m2"
/usr/bin/grep -qxE '[acgmq]-003' "$S/sent/to.log" && pass "2. it goes to role seat 3 (the dispatch lease), in its vendor's letter: $(cat "$S/sent/to.log")" || fail "2. to: $(cat "$S/sent/to.log" 2>/dev/null)"
/usr/bin/grep -q 'CIRCUIT-BREAKER-TRIPPED (rc 42).*STOP retrying' "$T/gate.out" && pass "2. the gate's output says stop retrying" || fail "2. no stop line: $(tail -3 "$T/gate.out")"
r3="$(gate A)"; m3="$(msgs)"
[[ "$r3" == 42 && "$m3" == 1 ]] && pass "2. 3rd identical: rc 42, still exactly one message" || fail "2. third rc=$r3 msgs=$m3"

# --- 3. the summary --------------------------------------------------------------------
sum="$(cat "$S/$L/circuit-breaker.summary.md")"; sent="$(cat "$S/sent/msg."*)"
ok=1; for w in "agent: $L" "task: dispatch-x-lane" "issue: SPL-77" "topic: 11111111-2222-3333-4444-555555555555" "part: orc" "signature: \`$L:orc:fail:A_is_broken\`" "FAIL: A is broken"; do
  [[ "$sent" == *"$w"* ]] || { ok=0; fail "3. the summary lacks '$w': $sent"; }
done
(( ok )) && pass "3. the summary names agent, task, issue, topic, part, signature and the log lines"
[[ "$sum$sent" != *"$TOKEN"* && "$sent" == *"<redacted:github-token>"* ]] && pass "3. the planted fake token is redacted, in the file and the message" || fail "3. token: $sent"

# --- 4. another signature resets ------------------------------------------------------------
reset; gate A >/dev/null; r="$(gate B)"; c="$(st)"
[[ "$r" == 1 && "$c" == 1 ]] && pass "4. another signature: rc 1, count back to 1" || fail "4. rc=$r count=$c"
r="$(gate B)"; [[ "$r" == 42 && "$(msgs)" == 1 ]] && pass "4. that one twice: rc 42" || fail "4. B twice rc=$r msgs=$(msgs)"

# --- 5. a PASS resets -----------------------------------------------------------------------
reset; gate A >/dev/null; p="$(gate good)"; c="$(st)"; r="$(gate A)"
[[ "$p" == 0 && "$c" == none && "$r" == 1 && "$(msgs)" == 0 ]] && pass "5. fail, PASS (state cleared), fail: rc 1" || fail "5. pass=$p state=$c rc=$r msgs=$(msgs)"

# --- 6. what never counts ----------------------------------------------------------------------
reset; r1="$(gate T _timeout_part)"; r2="$(gate T _timeout_part)"
[[ "$r1" == 1 && "$r2" == 1 && "$(st)" == none && "$(msgs)" == 0 ]] && pass "6. a timeout twice: rc 1, never counted" || fail "6. r1=$r1 r2=$r2 state=$(st)"
ok=1
for d in "TIMED OUT after 300s trunk=not-checked timed-out-not-compared" "missing-tool=yq" "rc=127-command-not-found" "slot-wait=600s" "run-budget=900s"; do
  spl_cb_counts "$d" && { ok=0; fail "6. counted: $d"; }
done
for d in "rc=1 trunk=abc1234-green failing=fail:x" "rc=1 trunk=abc1234-red new=1 failing=go-test:TestX" "rc=1 trunk=abc1234-red unparseable"; do
  spl_cb_counts "$d" || { ok=0; fail "6. not counted: $d"; }
done
(( ok )) && pass "6. counts only a part's own break: trunk green, NEW items, unparseable"

# --- 7. no lane, a nested gate --------------------------------------------------------------
reset; unset AGENT_ID; r1="$(gate A)"; r2="$(gate A)"
[[ "$r1" == 1 && "$r2" == 1 && ! -e "$S/$L/circuit-breaker.tsv" && "$(msgs)" == 0 ]] && pass "7. no AGENT_ID: rc 1 twice, nothing written" || fail "7. r1=$r1 r2=$r2 msgs=$(msgs)"
export AGENT_ID=$L SPL_CB_NESTED=1; r1="$(gate A)"; r2="$(gate A)"; unset SPL_CB_NESTED
[[ "$r1" == 1 && "$r2" == 1 && ! -e "$S/$L/circuit-breaker.tsv" ]] && pass "7. a nested gate: off" || fail "7. nested r1=$r1 r2=$r2"
r="$(unset AGENT_ID; SPL_CB_AGENT=$L gate A; SPL_CB_AGENT=$L gate A)"
[[ "$r" == $'1\n42' ]] && pass "7. SPL_CB_AGENT (the push worker's lane id) counts like AGENT_ID" || fail "7. SPL_CB_AGENT: $r"

# --- 8. the wiring ---------------------------------------------------------------------------
body="$(declare -f do_check_pre_push)"
[[ "$body" == *"_pp_cb_setup"* && "$body" == *"_pp_cb_end 1"* && "$body" == *"_pp_cb_end 0"* ]] && pass "8. do_check_pre_push ends through _pp_cb_end" || fail "8. do_check_pre_push is not wired"
[[ "$(declare -f _pp_verdict)" == *"_pp_cb_note"* ]] && pass "8. _pp_verdict hands each FAIL to _pp_cb_note" || fail "8. _pp_verdict is not wired"
/usr/bin/grep -q 'SPL_CB_AGENT="${lane:-}"' "$PROJ_ROOT/src/bash/run/spl-push-master.func.sh" && pass "8. the push worker hands the gate its lane id" || fail "8. push worker"
/usr/bin/grep -q 'Gate rc 42 = circuit breaker' "$PROJ_ROOT/src/bash/features/spawn-agents/scripts/spawn-core.inc.sh" && pass "8. the seed says rc 42 = stop retrying" || fail "8. seed line"

echo "spl-circuit-breaker: ${fails} failure(s)"
[ "$fails" -eq 0 ]
