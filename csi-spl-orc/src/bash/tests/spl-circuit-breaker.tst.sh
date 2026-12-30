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
#     9. do_spl_circuit_breaker: show (empty, populated), reset (the next
#        failure is count 1), refusals (no CB_AGENT, an unknown lane, a bad
#        CB_CMD); show and a refusal through ./run too
#    10. no redaction (absent, failing): rc 42, the log lines withheld in the
#        file and the message, no token, no log line
#    11. do_check_pre_push itself on a fixture repo with one failing part:
#        rc 1, then rc 42
#    12. through the REAL spool-send.sh on a sandbox root, the gate run by the
#        push worker's own _spl_push_master_pregate_run under setsid -f: the
#        detached send is refused, sent stays 0 and the gate's line says so;
#        PUSH_CMD=status in the lane's tmux window sends exactly one blocker
#        (its uuid Task: as dispatch-<first 8>), a second one sends none
#    13. a send that delivered but rang no pane (rc 5) is sent; rc 10 is not
#    14. two gate runs of one lane at once: one message, both counted
#    15. a state that cannot be read: rc 1, one WARN, no shell error
#    16. INCONCLUSIVE (SPL-8278: test files killed on their cap, trunk finished
#        them): the 1st and 2nd in a row keep rc 1 and send nothing, the 3rd
#        with the same part and files: rc 42, the summary, one blocker; a 4th:
#        rc 42, no second message. The summary says timeout, not a proven
#        break, with the cap, trunk's time and the load of each run
#    17. other killed files start at 1 again; a 2nd part INCONCLUSIVE in the
#        same run has its own count and does not reset the first one's
#    18. the two counts do not mix, both ways; a whole pass clears both;
#        CB_CMD=show shows both, reset clears both
#    19. both trip in one run: rc 42, ONE message that holds both
#    20. no lane: nothing counted; an old state file (4 columns) counts on
#    21. a send that fails keeps sent 0: both kept summaries go at the next
#        spl_cb_send_kept (PUSH_CMD=status), in one message, once
#   Red on origin/master before SPL-9253: the breaker file does not exist,
#   every case fails. Red before the timeout count (6f4626231d): 16 to 21.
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
unset SPL_CB_NESTED SPL_CB_AGENT SPL_CB_TO SPL_CB_REDACT "${!PRE_PUSH_@}" "${!SPL_PREPUSH_@}" 2>/dev/null
export SPOOL_ROOT="$T/spool" TMPDIR="$T"
S="$SPOOL_ROOT" L=c-900 TOKEN="ghp_abcdefghijklmnopqrstuvwxyz0123456789"
mkdir -p "$S/$L/lifetime"
printf 'Topic: 11111111-2222-3333-4444-555555555555 (t1)\nTask: dispatch-x-lane\nIssue: SPL-1\n' >"$S/$L/lifetime/brief.md"
echo SPL-77 >"$S/$L/lifetime/issue"
# the stub spool-send: one file per message in a mock inbox, its --to in to.log
mkdir -p "$S/sent"
cat >"$T/send.sh" <<'EOF'
[ -z "${SEND_HOLD:-}" ] || { : >"$SEND_HOLD.$$"; sleep 2; }  # plays a slow send
to="" body=""; while (( $# )); do case "$1" in --to) to="$2"; shift ;; --body) body="$2"; shift ;; esac; shift; done
echo "$to" >>"$SPOOL_ROOT/sent/to.log"; printf '%s\n' "$body" >"$SPOOL_ROOT/sent/msg.$RANDOM$RANDOM"
exit "${SEND_RC:-0}"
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
  local _PP_CB_LANE _PP_CB_SIGS _PP_CB_TMOS _PP_CB_TAIL _PP_CB_TAILF SPL_CB_NESTED="${SPL_CB_NESTED:-}"; _pp_cb_load; _pp_cb_setup
  _pp_run_exec stub "${2:-_stub_part}" "$R" trunkbase orc "" "$SECONDS" >>"$T/gate.out" 2>&1
  [[ -z "${3:-}" ]] || _pp_run_exec stub2 "$3" "$R" trunkbase iac "" "$SECONDS" >>"$T/gate.out" 2>&1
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

# --- 9. the action ----------------------------------------------------------------------------
export AGENT_ID=$L; reset
act() { CB_AGENT="$1" CB_CMD="$2" do_spl_circuit_breaker 2>&1; }
o="$(act "$L" show)"; [[ $? == 0 && "$o" == "no failure recorded for $L" ]] && pass "9. show, nothing recorded" || fail "9. show empty: $o"
gate A >/dev/null; o="$(act "$L" "")"
[[ "$o" == "$L:orc:fail:A_is_broken"$'\t1\t0\t'* ]] && pass "9. show (the default) prints the state" || fail "9. show: $o"
o="$(act "$L" reset)"; rc=$?; r="$(gate A)"
[[ "$rc" == 0 && "$o" == *"$L reset"* && "$r" == 1 && "$(st)" == 1 && "$(msgs)" == 0 ]] && pass "9. reset: the next failure is count 1, rc 1" || fail "9. reset rc=$rc $o then rc=$r count=$(st)"
o="$(act "$L" bogus)"; [[ $? == 1 && "$o" == *"CB_CMD must be show or reset (got 'bogus')"* && "$(st)" == 1 ]] && pass "9. a bad CB_CMD is refused, the state kept" || fail "9. bad CB_CMD: $o"
o="$(act "" reset)"; [[ $? == 1 && "$o" == *"names no lane"* ]] && pass "9. no CB_AGENT is refused" || fail "9. no CB_AGENT: $o"
o="$(act c-901 reset)"; [[ $? == 1 && "$o" == *"'c-901' names no lane"* ]] && pass "9. an unknown lane is refused" || fail "9. unknown lane: $o"
o="$(cd "$PROJ_ROOT" && CB_AGENT=$L ./run -a do_spl_circuit_breaker 2>&1)"; [[ $? == 0 && "$o" == *"$L:orc:fail:A_is_broken"* ]] && pass "9. ./run -a do_spl_circuit_breaker shows it" || fail "9. ./run show: $o"
o="$(cd "$PROJ_ROOT" && env -u CB_AGENT ./run -a do_spl_circuit_breaker 2>&1)"; [[ $? != 0 && "$o" == *CB_AGENT* ]] && pass "9. ./run without CB_AGENT is refused" || fail "9. ./run no CB_AGENT: $o"

# --- 10. no redaction, no log lines -------------------------------------------------------------
echo 'import sys; sys.exit(3)' >"$T/bad-redact.py"
for x in "$T/nonexistent" "$T/bad-redact.py"; do
  reset; gate A >/dev/null; r="$(SPL_CB_REDACT="$x" gate A)"; f="$(cat "$S/$L/circuit-breaker.summary.md")"; m="$(cat "$S/sent/msg."*)"
  w="(the log lines are withheld: the redaction pass could not run)"
  [[ "$r" == 42 && "$f" == *"$w"* && "$m" == *"$w"* && "$f$m" != *"$TOKEN"* && "$f$m" != *"in the log"* && "$f$m" != *"FAIL: A is broken"* ]] &&
    pass "10. ${x##*/}: rc 42, the log lines withheld in the file and the message" || fail "10. ${x##*/}: rc=$r $m"
done

# --- 11. the whole gate, do_check_pre_push, on a fixture repo -------------------------------------
# A tree of its own: hygiene, the part every push runs, is red on HEAD and
# green on trunk; its ./run is what the push worker starts (case 12).
W="$T/wt"; mkdir -p "$W/csi-spl-iac"
cat >"$W/csi-spl-iac/run" <<EOF
#!/usr/bin/env bash
do_log() { echo "\$*"; }
APP_PATH="$W"
do_check_dist_hygiene() { [[ ! -e "\$HYGIENE_TREE/bad" ]] || { echo "FAIL: bad is broken"; return 1; }; }
. "$GATE"; . "$CB"
do_check_pre_push
EOF
chmod +x "$W/csi-spl-iac/run"
{ git init -q "$W"; git -C "$W" add csi-spl-iac/run; git -C "$W" commit -qm base; git -C "$W" branch trunkbase; echo x >"$W/bad"; git -C "$W" add bad; git -C "$W" commit -qm bad; } >/dev/null 2>&1
export PRE_PUSH_BASE=trunkbase PRE_PUSH_LINT=0 XDG_CACHE_HOME="$T/cache"
reset; r1=0 r2=0
"$W/csi-spl-iac/run" >"$T/whole1.out" 2>&1 || r1=$?
m1="$(msgs)"; "$W/csi-spl-iac/run" >"$T/whole2.out" 2>&1 || r2=$?
[[ "$r1" == 1 && "$m1" == 0 && "$r2" == 42 && "$(msgs)" == 1 && "$(cut -f1 "$S/$L/circuit-breaker.tsv")" == "$L:hygiene:"* ]] &&
  pass "11. do_check_pre_push: rc 1, then rc 42 and one message" || fail "11. r1=$r1 r2=$r2 msgs=$(msgs) $(tail -5 "$T/whole2.out")"
/usr/bin/grep -q 'the dispatch holder has your failure summary' "$T/whole2.out" && pass "11. sent: the gate's line says the holder has it" || fail "11. line: $(tail -1 "$T/whole2.out")"

# --- 12. the real spool-send.sh, from the detached worker and from the lane's window -----------------
# shellcheck source=alarm-real-send.inc.sh
source "$TEST_DIR/alarm-real-send.inc.sh"
A="$T/real"; alarm_sandbox "$A"; RL="$A/spool/$L"; mkdir -p "$RL/lifetime" "$RL/inbox" "$RL/outbox"
printf 'Task: 11111111-2222-3333-4444-555555555555\n' >"$RL/lifetime/brief.md"
echo "c-002@box-a 1798143833" >"$A/spool/dispatch/lease"
# the caller's REAL process chain, mirrored to a /proc of our own so that only
# its cgroup is fixed: a test run from cron would else prove a cron job
cat >"$T/real-send.sh" <<EOF
p=\$\$ P="$T/proc.\$\$"
while [ "\${p:-0}" -gt 1 ]; do
  mkdir -p "\$P/\$p"; cat "/proc/\$p/comm" >"\$P/\$p/comm"; cat "/proc/\$p/status" >"\$P/\$p/status"
  echo '0::/user.slice/user-2001.slice/session-c7.scope' >"\$P/\$p/cgroup"
  p="\$(awk '\$1 == "PPid:" { print \$2 }' "\$P/\$p/status")"
done
SPOOL_FROM_GUARD_PROC="\$P" SPOOL_FROM_GUARD_PID=\$\$ bash "$A/bin/send" "\$@" 2>>"$T/real-send.err"; rc=\$?
echo "rc=\$rc" >>"$T/real-send.err"; exit \$rc
EOF
PM="$PROJ_ROOT/src/bash/run/spl-push-master.func.sh"
cat >"$T/worker.sh" <<EOF
do_log() { echo "\$*"; }
unset AGENT_ID; . "$PM"; cd "$W"; lane=$L PUSH_WT="$W" PUSH_STATE="$T/pstate"
_spl_push_master_pregate_run review/x "$T/worker.out"; echo "\$?" >"$T/worker.tmp"; mv "$T/worker.tmp" "$T/worker.rc"
EOF
cat >"$T/status.sh" <<EOF
do_log() { echo "\$*"; }
. "$PM"; do_spl_push_master >"$T/status.out" 2>&1; echo "\$?" >"$T/status.tmp"; mv "$T/status.tmp" "$T/status.rc"
EOF
mkdir -p "$T/pstate"; printf 'REFUSED x\n' >"$T/pstate/status"
worker() {  # one detached gate run; prints its rc
  rm -f "$T/worker.rc"
  SPOOL_ROOT="$A/spool" SPL_CB_SEND="$T/real-send.sh" setsid -f bash "$T/worker.sh" </dev/null >>"$T/worker.err" 2>&1
  wait_event 60 test -s "$T/worker.rc"; cat "$T/worker.rc" 2>/dev/null
}
TM=(env -u TMUX -u TMUX_PANE tmux -S "$A/tmux.sock" -f /dev/null)
status_in() {  # <window name>: PUSH_CMD=status in that window; prints its rc
  rm -f "$T/status.rc"
  "${TM[@]}" new-window -d -t t: -n "$1" "exec env SPOOL_TEST=1 SPOOL_ROOT='$A/spool' SPL_CB_SEND='$T/real-send.sh' AGENT_ID=$L PUSH_CMD=status PUSH_WORKTREE='$W' PUSH_STATE_DIR='$T/pstate' bash '$T/status.sh'"
  wait_event 60 test -s "$T/status.rc"; cat "$T/status.rc" 2>/dev/null
}
got() { find "$A/spool" -path '*/inbox/*.json' | wc -l; }
sent_f() { cut -f3 "$RL/circuit-breaker.tsv" 2>/dev/null; }
r1="$(worker)"; r2="$(worker)"
[[ "$r1" == 1 && "$r2" == 42 && "$(sent_f)" == 0 && "$(got)" == 0 ]] && /usr/bin/grep -q "proves no agent id (detached" "$T/real-send.err" &&
  pass "12. the detached worker: rc 1, rc 42, the send refused, sent 0" || fail "12. worker r1=$r1 r2=$r2 sent=$(sent_f) got=$(got) $(cat "$T/real-send.err" "$T/worker.err")"
/usr/bin/grep -q "NOT sent yet, it is kept in $RL/circuit-breaker.summary.md: your next PUSH_CMD=status" "$T/worker.out" && ! /usr/bin/grep -q 'the dispatch holder has your failure summary' "$T/worker.out" &&
  pass "12. the gate's line says it is not sent, names the file and the status call" || fail "12. line: $(tail -2 "$T/worker.out")"
"${TM[@]}" new-session -d -s t -n home 'sleep 600' && trap '"${TM[@]}" kill-server 2>/dev/null; rm -rf "$T"' EXIT
r="$(status_in c-901@box-a)"
[[ "$r" == 1 && "$(got)" == 0 && "$(sent_f)" == 0 ]] && pass "12. status from another lane's window sends nothing" || fail "12. other window rc=$r got=$(got) $(cat "$T/status.out")"
r="$(status_in "$L@box-a")"; j="$(cat "$A/spool/c-002/inbox/"*.json 2>/dev/null)"
[[ "$r" == 1 && "$(got)" == 1 && "$(sent_f)" == 1 && "$(head -n 1 "$T/status.out")" == "REFUSED x" ]] &&
  pass "12. status in the lane's window: the verdict and its rc as before, exactly one message, sent 1" || fail "12. status rc=$r got=$(got) sent=$(sent_f) $(cat "$T/status.out" "$T/real-send.err")"
[[ "$(jq -r '.from+" "+.kind+" "+.task_id' <<<"$j" 2>/dev/null)" == "$L blocker dispatch-11111111" && "$j" == *CIRCUIT-BREAKER-TRIPPED* ]] &&
  pass "12. a blocker from the lane to the lease holder, a uuid Task: as dispatch-<first 8>" || fail "12. message: $j"
r="$(status_in "$L@box-a")"
[[ "$r" == 1 && "$(got)" == 1 ]] && pass "12. a second status sends none" || fail "12. second status rc=$r got=$(got)"

# --- 13. / 14. / 15. what is sent, two runs at once, an unreadable state -----------------------------
sent3() { cut -f3 "$S/$L/circuit-breaker.tsv"; }
reset; gate A >/dev/null; SEND_RC=5 gate A >/dev/null; a="$(sent3)"
reset; gate A >/dev/null; SEND_RC=10 gate A >/dev/null; b="$(sent3)"
[[ "$a" == 1 && "$b" == 0 ]] && pass "13. rc 5 (delivered, no pane) is sent, rc 10 is not" || fail "13. rc5 -> $a, rc10 -> $b"
reset; sig="$L:orc:x"; spl_cb_record "$L" fail "$sig" /dev/null
SEND_HOLD="$T/hold" spl_cb_record "$L" fail "$sig" /dev/null & p1=$!
held() { compgen -G "$T/hold.*" >/dev/null; }; wait_event 30 held
spl_cb_record "$L" fail "$sig" /dev/null; r2=$?; wait "$p1"; r1=$?
[[ "$r1$r2" == 4242 && "$(msgs)" == 1 && "$(st)" == 3 ]] && pass "14. two runs at once: one message, count 3" || fail "14. r1=$r1 r2=$r2 msgs=$(msgs) count=$(st)"
reset; mkdir "$S/$L/circuit-breaker.tsv"; : >"$T/gate.out"; r="$(gate A)"; rmdir "$S/$L/circuit-breaker.tsv" 2>/dev/null
[[ "$r" == 1 && "$(/usr/bin/grep -c 'cannot be read or written: this gate run is not counted' "$T/gate.out")" == 1 ]] && ! /usr/bin/grep -qE 'line [0-9]+:' "$T/gate.out" &&
  pass "15. a state that cannot be read: rc 1, one WARN, no shell error" || fail "15. rc=$r $(tail -4 "$T/gate.out")"

# --- 16. to 21. INCONCLUSIVE: killed on the cap, trunk finished ---------------------------------------
LOAD1=31.5
_pp_load_read() { _PP_LOAD="$LOAD1 16"; }
# _kill <tree> <file>...: the iac runner's lines; the tree run is killed at 300 s, trunk took 10 s
_kill() {
  local t="$1" f; shift
  for f in "$@"; do
    if [[ "$t" == "$R" ]]; then printf 'TIMED OUT (>300s), killed: %s\n--- %s took 300s\n' "$f" "$f"; else echo "--- $f took 10s"; fi
  done
  [[ "$t" != "$R" ]]
}
_kill_z() { _kill "$1" z.tst.sh; }
_kill_y() { _kill "$1" y.tst.sh; }
cnt() { awk -F'\t' -v k="$1" '($5 == "timeout" ? "timeout" : "fail") == k && index($1, ENVIRON["L"] ":" ENVIRON["CP"] ":") == 1 { print $2; f = 1 } END { if (!f) print "none" }' "$S/$L/circuit-breaker.tsv" 2>/dev/null || echo none; }
export L CP=orc
Z="$S/$L/circuit-breaker.summary.md"
reset; : >"$T/gate.out"; r1="$(gate x _kill_z)"; r2="$(LOAD1=32.5 gate x _kill_z)"
[[ "$r1$r2" == 11 && "$(cnt timeout)" == 2 && "$(msgs)" == 0 && ! -e "$Z" ]] && ! /usr/bin/grep -q TRIPPED "$T/gate.out" &&
  pass "16. INCONCLUSIVE once and twice: rc 1, no message, no summary" || fail "16. r1=$r1 r2=$r2 count=$(cnt timeout) msgs=$(msgs)"
r3="$(LOAD1=33.5 gate x _kill_z)"; m3="$(msgs)"
[[ "$r3" == 42 && "$m3" == 1 && -s "$Z" ]] && pass "16. the 3rd in a row: rc 42, the summary, one blocker" || fail "16. 3rd rc=$r3 msgs=$m3 $(tail -2 "$T/gate.out")"
/usr/bin/grep -q 'CIRCUIT-BREAKER-TRIPPED (rc 42): the same test files timed out 3 times in a row.*not a proven break.*STOP retrying' "$T/gate.out" && pass "16. the gate's output says timeout, stop retrying" || fail "16. line: $(tail -1 "$T/gate.out")"
m="$(cat "$S/sent/msg."* 2>/dev/null)"; ok=1
for w in "agent: $L" "issue: SPL-77" "part: orc" "z.tst.sh" "a timeout, not a proven break" "tree>300s trunk=10s/300s load1=31.5 nproc=16" "load1=32.5" "load1=33.5"; do
  [[ "$m" == *"$w"* ]] || { ok=0; fail "16. the summary lacks '$w': $m"; }
done
[[ "$m" != *"with the same error"* ]] || { ok=0; fail "16. the summary calls it an error: $m"; }
(( ok )) && pass "16. the summary: a timeout, the cap, trunk's time, the load of the 3 runs"
r4="$(gate x _kill_z)"; [[ "$r4" == 42 && "$(msgs)" == 1 ]] && pass "16. a 4th: rc 42, still one message" || fail "16. 4th rc=$r4 msgs=$(msgs)"

reset; gate x _kill_z >/dev/null; gate x _kill_z >/dev/null; r="$(gate x _kill_y)"; c="$(cnt timeout)"
[[ "$r" == 1 && "$c" == 1 && "$(msgs)" == 0 ]] && pass "17. another killed file: back to 1" || fail "17. rc=$r count=$c"
reset; gate x _kill_z >/dev/null; r2="$(gate x _kill_z _kill_y)"; c="$(cnt timeout) $(CP=iac cnt timeout)"; r3="$(gate x _kill_z)"
[[ "$r2" == 1 && "$c" == "2 1" && "$r3" == 42 && "$(msgs)" == 1 ]] && pass "17. a 2nd part has its own count, the first goes on to 3" || fail "17. r2=$r2 counts=$c r3=$r3 msgs=$(msgs)"

reset; gate A >/dev/null; gate x _kill_z >/dev/null; c="$(cnt fail) $(cnt timeout)"; r="$(gate A)"
[[ "$c" == "1 1" && "$r" == 42 && "$(cnt timeout)" == 1 ]] && pass "18. a timeout between two failures neither raises nor clears: 2nd failure rc 42" || fail "18. counts=$c rc=$r timeouts=$(cnt timeout)"
reset; gate x _kill_z >/dev/null; gate x _kill_z >/dev/null; r1="$(gate A)"; c="$(cnt fail) $(cnt timeout)"; o="$(act "$L" show)"; r="$(gate x _kill_z)"
[[ "$r1" == 1 && "$c" == "1 2" && "$r" == 42 && "$(cnt fail)" == 1 ]] && pass "18. a failure between timeouts neither raises nor clears: 3rd timeout rc 42" || fail "18. r1=$r1 counts=$c rc=$r"
[[ "$o" == *"$L:orc:fail:A_is_broken"* && "$o" == *"z.tst.sh"*timeout* ]] && pass "18. show shows both" || fail "18. show: $o"
act "$L" reset >/dev/null; [[ "$(act "$L" show)" == "no failure recorded for $L" ]] && pass "18. reset clears both" || fail "18. reset: $(act "$L" show)"
reset; gate A >/dev/null; gate x _kill_z >/dev/null; gate x _kill_z >/dev/null; p="$(gate good)"; c="$(cnt fail) $(cnt timeout)"; r="$(gate x _kill_z)"
[[ "$p" == 0 && "$c" == "none none" && "$r" == 1 && "$(cnt timeout)" == 1 ]] && pass "18. a whole pass clears both" || fail "18. pass=$p counts=$c rc=$r"

reset; CP=iac; gate good _stub_part _kill_z >/dev/null; gate A _stub_part _kill_z >/dev/null; r3="$(gate A _stub_part _kill_z)"; m="$(cat "$S/sent/msg."* 2>/dev/null)"; CP=orc
[[ "$r3" == 42 && "$(msgs)" == 1 && "$m" == *"with the same error"* && "$m" == *"a timeout, not a proven break"* && "$m" == *"FAIL: A is broken"* ]] &&
  pass "19. both trip in one run: one message that holds both" || fail "19. r3=$r3 msgs=$(msgs) $m"

reset; r="$(unset AGENT_ID; for _ in 1 2 3; do gate x _kill_z; done)"
[[ "$r" == $'1\n1\n1' && ! -e "$S/$L/circuit-breaker.tsv" && "$(msgs)" == 0 ]] && pass "20. no lane: three timeouts, nothing counted" || fail "20. no lane: $r"
reset; printf '%s\t1\t0\t2026-12-01T00:00:00Z\n' "$L:orc:fail:A_is_broken" >"$S/$L/circuit-breaker.tsv"
gate x _kill_z >/dev/null; c="$(cnt fail) $(cnt timeout)"; r="$(gate A)"
[[ "$c" == "1 1" && "$r" == 42 ]] && pass "20. an old state file: its failure counts on, the timeout starts at 1" || fail "20. old state: counts=$c rc=$r"

reset; export SEND_RC=10
gate A >/dev/null; gate A >/dev/null; for _ in 1 2; do gate x _kill_z >/dev/null; done; : >"$T/gate.out"; r="$(gate x _kill_z)"
unset SEND_RC; rm -f "$S/sent/"*; k="$(cut -f3 "$S/$L/circuit-breaker.tsv" | paste -sd' ')"
[[ "$r" == 42 && "$k" == "0 0" ]] && /usr/bin/grep -q 'NOT sent yet' "$T/gate.out" && pass "21. not sent: both kept at sent 0, the gate's line says so" || fail "21. rc=$r sent=$k $(tail -1 "$T/gate.out")"
spl_cb_send_kept "$L" >/dev/null; spl_cb_send_kept "$L" >/dev/null; m="$(cat "$S/sent/msg."* 2>/dev/null)"
[[ "$(msgs)" == 1 && "$(cut -f3 "$S/$L/circuit-breaker.tsv" | paste -sd' ')" == "1 1" && "$m" == *"FAIL: A is broken"* && "$m" == *"a timeout, not a proven break"* ]] &&
  pass "21. the next status sends both in one message, once" || fail "21. msgs=$(msgs) $m"
reset; gate x _kill_z >/dev/null; gate x _kill_z >/dev/null; echo old >"$Z"; spl_cb_send_kept "$L" >/dev/null
[[ "$(msgs)" == 0 ]] && pass "21. a count of 2 timeouts sends nothing at status" || fail "21. sent at 2: $(cat "$S/sent/msg."*)"

echo "spl-circuit-breaker: ${fails} failure(s)"
[ "$fails" -eq 0 ]
