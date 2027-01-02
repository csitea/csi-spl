#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_lane_phase and spl_lane_phase_set (spec 206 F4, row R14a,
#          SPL-8184): a lane row's phase on the hub's fleet lane map (rdb 0374).
#          The hub is a stub with the contract of `spool lane`: a put upserts
#          the row <agent>@<box>, a put with no --phase keeps the stored one
#          (a new row reads build), a list with --state answers that state.
#   1. no fleet: exit 0, nothing written
#   2. wait-go on c-101@sat: the row keeps repo, branch, scope, files, topic,
#      issue and origin issue, state live, phase wait-go; the same phase again
#      puts nothing ("already")
#   3. RED CONTROL, the lane map keeps a waiting lane (S7): after wait-go the
#      collision check on c-101's file is exit 3 naming c-101@sat. CONTROL:
#      the same row closed (state done, the "waiting state" the spec refuses)
#      reads free, so the check would see the loss
#   4. never mints a row: no open row of the agent (none, or only a done
#      one) is exit 6 with no put
#   5. one id open on two boxes: exit 1 with no put; LANE_PHASE_BOX=sat
#      writes only the sat row
#   6. bad input exit 1: a phase not in the five, an id that is no agent id;
#      6c. landed (rdb 0400, SPL-8319) is one of the five: put with state
#      live, phase landed (RED on master: FATAL LANE_PHASE, nothing put)
#   7. the hub down, or refusing the put (a box binary with no --phase): exit 2
#   8. spl_lane_phase_set returns 0 whatever the writer did (hub down, bad
#      phase); dry=1 prints the PLAN line and calls no hub; an empty agent is
#      a no-op
#   9. a paused row (its topic paused) is put back with --state live (a box
#      never puts paused; the hub stores paused again for a paused topic)
#  10. the callers: do_spl_review_ready on a PASS writes wait-review for its
#      AGENT_ID, on a FAIL writes nothing; review-go's PASS record writes
#      wait-go for the author and its REVIEW FAIL hold writes build (the
#      call lines, read in the two files)
#  11. wait-gate (SPL-8958), LANE_PHASE_SAVE and LANE_PHASE_IF. RED on master
#  12. a lane whose review-ready gate waited for a slot (gate-slot's _gs_phase,
#      the real writer) ends in wait-review, whenever its keeper writes
#  13. two writers at once (the keeper's way back, review-ready's wait-review):
#      wait-review stays. RED without the per-agent lock: build is put over it
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
export REVIEW_READY_LAST="$T/review-ready-last"  # never the live per-agent record
# a valid author summary for do_spl_review_ready (spec 208 part 9, its own
# cases: spl-author-summary-check.tst.sh); no part 10 classifier is read
printf 'Author-Summary:\n2. Why: SPL-1 fixture\n3. Blast radius: docs-only\n5. Risk tier: low\n' >"$T/author-summary.md"
export REVIEW_READY_SUMMARY="$T/author-summary.md" AUTHOR_SUMMARY_CLASSIFIER="$T/no-classifier"
export LOGIN_STATE_DIR="$T/login-state"
trap 'rm -rf "$T"' EXIT
# no agent id and no gate-slot env of the caller reaches a case (SPL-8958);
# SPL_GATE_SLOT_HELD stays: the suite never queues for a second slot
unset SPOOL_AGENT_ID SPL_GATE_SLOT_AGENT SPL_GATE_SLOT_PHASE SPL_GATE_SLOT_PHASE_CMD SPL_GATE_SLOT_PHASE_TIMEOUT
source "$TEST_DIR/wait-event.inc.sh"
mkdir -p "$T/spool/dispatch"
mkdir -p "$T/bin" "$T/hub" "$T/spool"

cat >"$T/bin/hub" <<'STUB'
#!/usr/bin/env bash
[ "${HUB_DOWN:-0}" = 1 ] && { echo "dial: connection refused" >&2; exit 1; }
shift
echo "$*" >>"$HUB_DIR/calls"
fleet="" agent="" box="" repo="" branch="" scope="" files="" topic="" issue="" origin="" state=live liststate="" phase=""
[ "${HUB_NO_PHASE_FLAG:-0}" = 1 ] && [[ " $* " == *" --phase "* ]] && { echo "flag provided but not defined: -phase" >&2; exit 2; }
while [ $# -gt 0 ]; do case "$1" in
  --fleet) fleet="$2";; --agent) agent="$2";; --box) box="$2";; --repo) repo="$2";; --branch) branch="$2";;
  --scope) scope="$2";; --files) files="$2";; --topic) topic="$2";; --issue) issue="$2";; --origin-issue) origin="$2";;
  --state) state="$2" liststate="$2";; --phase) phase="$2";; esac; shift 2; done
f="$HUB_DIR/$fleet.json"; [ -s "$f" ] || echo '{"lanes":[]}' >"$f"
if [ -n "$agent" ]; then
  echo put >>"$HUB_DIR/puts"
  was="$(jq -r --arg a "$agent" --arg b "$box" '[.lanes[] | select(.agent_id == $a and .agent_box == $b)][0] // {} | .phase // "build"' "$f")"
  wst="$(jq -r --arg a "$agent" --arg b "$box" '[.lanes[] | select(.agent_id == $a and .agent_box == $b)][0] // {} | .state // ""' "$f")"
  [ "$state" = live ] && [ "$wst" = paused ] && state=paused
  row="$(jq -n -c --arg a "$agent" --arg b "$box" --arg r "$repo" --arg br "$branch" --arg s "$scope" --arg fl "$files" \
    --arg t "$topic" --arg i "$issue" --arg o "$origin" --arg st "$state" --arg p "${phase:-$was}" \
    '{agent_id:$a, agent_box:$b, repo:$r, branch:$br, scope:$s, files:($fl | split(",") | map(select(length > 0))),
      topic:$t, issue_key:$i, origin_issue:$o, state:$st, phase:$p, age_s:0}')"
  jq -c --argjson row "$row" '.lanes = ([.lanes[] | select(.agent_id != $row.agent_id or .agent_box != $row.agent_box)] + [$row])' "$f" >"$f.new" && mv "$f.new" "$f"
  jq -c --arg f "$fleet" --argjson row "$row" '{fleet:$f, lanes:[$row]}' <<<'{}'
else
  # live = open: live and paused (spec 179 3.4)
  jq -c --arg f "$fleet" --arg st "$liststate" '{fleet:$f, lanes:[.lanes[] | select($st == "" or .state == $st or ($st == "live" and .state == "paused"))]}' "$f"
fi
STUB
chmod +x "$T/bin/hub"

# seed <json rows>: the hub's main fleet
seed() { printf '{"lanes":%s}\n' "$1" >"$T/hub/main.json"; : >"$T/hub/calls"; : >"$T/hub/puts"; }
ROW101='{"agent_id":"c-101","agent_box":"sat","repo":"csi-spl","branch":"c-101-x","scope":"the x lane","files":["csi-spl-orc/src/bash/run/x.func.sh","csi-spl-doc/x.md"],"topic":"t-1","issue_key":"SPL-1","origin_issue":"SPL-0","state":"live","age_s":10}'
puts() { wc -l <"$T/hub/puts" | tr -d ' '; }
row() { jq -c --arg a "$1" --arg b "$2" '.lanes[] | select(.agent_id == $a and .agent_box == $b)' "$T/hub/main.json"; }

# on <cmd> [env...]: run in a fresh bash with the lane files sourced
on() {
  local a="$1"; shift
  env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=box-desk LANE_HUB_CMD="$T/bin/hub" HUB_DIR="$T/hub" \
    LANE_PANES_CMD=false LANE_CI_CMD="echo 0" SPOOL_VENDOR_CLIS_CMD=false LANE_HUB_BACKOFF=0 LANE_HUB_TRIES=1 "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-lane-map.func.sh"
    source "'"$PROJ_ROOT"'/src/bash/run/spl-lane-phase.func.sh"
    '"$a"
}
F=(LANE_FLEET=main)

# 1. no fleet
seed "[$ROW101]"
out="$(on do_spl_lane_phase LANE_AGENT=c-101 LANE_PHASE=wait-go)"; rc=$?
[[ $rc == 0 && "$out" == *"no fleet"* && "$(puts)" == 0 && ! -s "$T/hub/calls" ]] &&
  pass "1. no fleet: exit 0, no hub call" || fail "1. rc=$rc out=$out"

# 2. wait-go keeps every field
seed "[$ROW101]"
out="$(on do_spl_lane_phase "${F[@]}" LANE_AGENT=c-101 LANE_PHASE=wait-go)"; rc=$?
r="$(row c-101 sat)"
want='{"repo":"csi-spl","branch":"c-101-x","scope":"the x lane","files":["csi-spl-orc/src/bash/run/x.func.sh","csi-spl-doc/x.md"],"topic":"t-1","issue_key":"SPL-1","origin_issue":"SPL-0","state":"live","phase":"wait-go"}'
[[ $rc == 0 && "$(puts)" == 1 && "$(jq -c '{repo,branch,scope,files,topic,issue_key,origin_issue,state,phase}' <<<"$r")" == "$want" ]] &&
  pass "2a. wait-go written, every other field of the row kept, state live" || fail "2a. rc=$rc row=$r out=$out"
out="$(on do_spl_lane_phase "${F[@]}" LANE_AGENT=c-101 LANE_PHASE=wait-go)"; rc=$?
[[ $rc == 0 && "$(puts)" == 1 && "$out" == *"already wait-go"* ]] &&
  pass "2b. the same phase again puts nothing" || fail "2b. rc=$rc puts=$(puts) out=$out"

# 3. the lane map still sees a waiting lane
out="$(on 'LANE_CHECK=csi-spl-orc/src/bash/run/x.func.sh LANE_AGENT=c-200 do_spl_lane_map' "${F[@]}")"; rc=$?
[[ $rc == 3 && "$(jq -r .phase <<<"$(row c-101 sat)")" == wait-go && "$out" == *"csi-spl-orc/src/bash/run/x.func.sh owned by c-101@sat c-101-x"* ]] &&
  pass "3. RED CONTROL: a wait-go lane keeps its files in the collision check (exit 3, owned by c-101@sat)" ||
  fail "3. the lane map lost a waiting lane (rc=$rc): $out"
seed "[$(jq -c '.state = "done" | .phase = "wait-go"' <<<"$ROW101")]"
out="$(on 'LANE_CHECK=csi-spl-orc/src/bash/run/x.func.sh LANE_AGENT=c-200 do_spl_lane_map' "${F[@]}")"; rc=$?
[[ $rc == 0 && "$out" == free* ]] &&
  pass "3. CONTROL: the same lane closed (a waiting STATE) reads free: the check above would see the loss" ||
  fail "3. control (rc=$rc): $out"

# 4. never mints
seed '[]'
out="$(on do_spl_lane_phase "${F[@]}" LANE_AGENT=c-101 LANE_PHASE=build)"; rc=$?
[[ $rc == 6 && "$(puts)" == 0 && "$(jq '.lanes | length' "$T/hub/main.json")" == 0 ]] &&
  pass "4a. no row: exit 6, no put, no row minted" || fail "4a. rc=$rc out=$out"
seed "[$(jq -c '.state = "done"' <<<"$ROW101")]"
out="$(on do_spl_lane_phase "${F[@]}" LANE_AGENT=c-101 LANE_PHASE=build)"; rc=$?
[[ $rc == 6 && "$(puts)" == 0 && "$(jq -r .state <<<"$(row c-101 sat)")" == "done" ]] &&
  pass "4b. only a done row: exit 6, no put, the row stays done" || fail "4b. rc=$rc out=$out"

# 5. two boxes
seed "[$ROW101,$(jq -c '.agent_box = "box-desk"' <<<"$ROW101")]"
out="$(on do_spl_lane_phase "${F[@]}" LANE_AGENT=c-101 LANE_PHASE=wait-go)"; rc=$?
[[ $rc == 1 && "$(puts)" == 0 && "$out" == *"2 open rows"* ]] && pass "5a. one id open on two boxes, no box named: exit 1, no put" || fail "5a. rc=$rc out=$out"
out="$(on do_spl_lane_phase "${F[@]}" LANE_AGENT=c-101 LANE_PHASE=wait-go LANE_PHASE_BOX=sat)"; rc=$?
[[ $rc == 0 && "$(puts)" == 1 && "$(jq -r .phase <<<"$(row c-101 sat)")" == wait-go && "$(jq -r '.phase // "build"' <<<"$(row c-101 box-desk)")" == build ]] &&
  pass "5b. LANE_PHASE_BOX=sat writes the sat row only" || fail "5b. rc=$rc out=$out"

# 6. bad input
seed "[$ROW101]"
out="$(on do_spl_lane_phase "${F[@]}" LANE_AGENT=c-101 LANE_PHASE=waiting)"; rc=$?
[[ $rc == 1 && "$out" == *"FATAL LANE_PHASE"* && ! -s "$T/hub/calls" ]] && pass "6a. a phase not in the six: exit 1, no hub call" || fail "6a. rc=$rc out=$out"
seed "[$ROW101]"
out="$(on do_spl_lane_phase "${F[@]}" LANE_AGENT=c-101 LANE_PHASE=landed)"; rc=$?
[[ $rc == 0 && "$(grep -c -- '--state live --phase landed' "$T/hub/calls")" == 1 && "$(jq -c '{state,phase}' <<<"$(row c-101 sat)")" == '{"state":"live","phase":"landed"}' ]] &&
  pass "6c. landed (SPL-8319): put with state live, phase landed" || fail "6c. rc=$rc out=$out row=$(row c-101 sat)"
seed "[$ROW101]"
out="$(on do_spl_lane_phase "${F[@]}" LANE_AGENT=BOX-0 LANE_PHASE=build)"; rc=$?
[[ $rc == 1 && "$out" == *"FATAL LANE_AGENT"* ]] && pass "6b. not an agent id: exit 1" || fail "6b. rc=$rc out=$out"

# 7. hub down / put refused
out="$(on do_spl_lane_phase "${F[@]}" LANE_AGENT=c-101 LANE_PHASE=wait-go HUB_DOWN=1)"; rc=$?
[[ $rc == 2 && "$out" == *"did not answer"* ]] && pass "7a. the hub down: exit 2" || fail "7a. rc=$rc out=$out"
out="$(on do_spl_lane_phase "${F[@]}" LANE_AGENT=c-101 LANE_PHASE=wait-go HUB_NO_PHASE_FLAG=1)"; rc=$?
[[ $rc == 2 && "$out" == *"not written"*"-phase"* && "$(jq -r '.phase // "build"' <<<"$(row c-101 sat)")" == build ]] &&
  pass "7b. a box binary with no --phase: exit 2, the row unchanged" || fail "7b. rc=$rc out=$out"

# 8. the callers' wrapper never fails
out="$(on 'spl_lane_phase_set c-101 wait-go; echo "rc=$?"' "${F[@]}" HUB_DOWN=1 2>&1)"
[[ "$out" == *"rc=0"* ]] && pass "8a. spl_lane_phase_set with the hub down: rc 0" || fail "8a. $out"
out="$(on 'spl_lane_phase_set c-101 waiting; echo "rc=$?"' "${F[@]}" 2>&1)"
[[ "$out" == *"rc=0"* && "$(puts)" == 0 ]] && pass "8b. spl_lane_phase_set with a bad phase: rc 0, no put" || fail "8b. $out"
: >"$T/hub/calls"
out="$(on 'spl_lane_phase_set c-101 wait-go sat 1; echo "rc=$?"' "${F[@]}" 2>&1)"
[[ "$out" == *"PLAN PHASE c-101@sat -> wait-go"*"rc=0"* && ! -s "$T/hub/calls" ]] && pass "8c. dry=1: the PLAN line, no hub call" || fail "8c. $out"
out="$(on 'spl_lane_phase_set "" wait-go; echo "rc=$?"' "${F[@]}" 2>&1)"
[[ "$out" == "rc=0" && ! -s "$T/hub/calls" ]] && pass "8d. no agent: a no-op" || fail "8d. $out"

# 9. a paused row
seed "[$(jq -c '.state = "paused"' <<<"$ROW101")]"
out="$(on do_spl_lane_phase "${F[@]}" LANE_AGENT=c-101 LANE_PHASE=wait-review)"; rc=$?
[[ $rc == 0 && "$(grep -c -- '--state live --phase wait-review' "$T/hub/calls")" == 1 && "$(jq -c '{state,phase}' <<<"$(row c-101 sat)")" == '{"state":"paused","phase":"wait-review"}' ]] &&
  pass "9. a paused row is put back --state live with its phase (the hub keeps it paused)" || fail "9. rc=$rc calls=$(cat "$T/hub/calls") out=$out"

# 10. the callers
R="$T/repo"
g() { git -C "$R" -c user.name=t -c user.email=t@example.com "$@"; }
mkdir -p "$R/csi-spl-iac/src/bash/run" "$R/doc"
git -C "$R" init -q -b master
echo PRE_PUSH_REVIEW_PARTS >"$R/csi-spl-iac/src/bash/run/check-pre-push.func.sh"; echo a >"$R/doc/a.md"
g add -A; g commit -qm base; g checkout -q -b lane; echo b >"$R/doc/b.md"; g add -A; g commit -qm change
printf '#!/usr/bin/env bash\necho "PRE_PUSH_PLAN mode=fast tier=$PRE_PUSH_TIER parts=hygiene"\nexit "${GATE_RC:-0}"\n' >"$T/gate.sh"
rr() {
  env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=box-desk LANE_HUB_CMD="$T/bin/hub" HUB_DIR="$T/hub" \
    LANE_HUB_BACKOFF=0 LANE_HUB_TRIES=1 LANE_FLEET=main AGENT_ID=c-101 REVIEW_READY_TREE="$R" REVIEW_READY_BASE=master \
    REVIEW_READY_GATE="bash $T/gate.sh" REVIEW_READY_LOG="$T/rr.log" REVIEW_READY_BRIEF="$T/none.md" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-review-go.func.sh"
    source "'"$PROJ_ROOT"'/src/bash/run/spl-review-ready.func.sh"
    do_spl_review_ready' 2>&1
}
seed "[$ROW101]"
out="$(rr GATE_RC=1)"; rc=$?
[[ $rc == 1 && "$(puts)" == 0 && "$(jq -r '.phase // "build"' <<<"$(row c-101 sat)")" == build ]] &&
  pass "10a. review-ready FAIL: no phase written" || fail "10a. rc=$rc puts=$(puts) out=$out"
out="$(rr)"; rc=$?
[[ $rc == 0 && "$(jq -r .phase <<<"$(row c-101 sat)")" == wait-review ]] &&
  pass "10b. review-ready PASS: its AGENT_ID's lane is wait-review (lone-sourced file, the call loads the writer)" ||
  fail "10b. rc=$rc row=$(row c-101 sat) out=$out"
GO="$PROJ_ROOT/src/bash/run/spl-review-go.func.sh"
send_body="$(awk '/^_spl_review_go_send\(\)/,/^}/' "$GO")"
one_body="$(awk '/^_spl_review_go_one\(\)/,/^}/' "$GO")"
pre="$(grep -A1 "printf 'PASS %s" <<<"$send_body")"
grep -q 'spl_lane_phase_set "\$4" wait-go "\$5"' <<<"$pre" &&
  pass "10c. review-go: the PASS record is followed by the author's wait-go" || fail "10c. no wait-go after the PASS record in _spl_review_go_send"
pre="$(grep -B1 '\[\[ "\$verdict" == PASS \]\] || { _spl_review_go_hold' <<<"$one_body")"
grep -q 'spl_lane_phase_set "\$author" build' <<<"$pre" &&
  pass "10d. review-go: the REVIEW FAIL hold is preceded by the author's build" || fail "10d. no build call before the FAIL hold in _spl_review_go_one"

# 11. wait-gate, LANE_PHASE_SAVE, LANE_PHASE_IF
seed "[$ROW101]"
out="$(on do_spl_lane_phase "${F[@]}" LANE_AGENT=c-101 LANE_PHASE=wait-gate LANE_PHASE_SAVE="$T/prev")"; rc=$?
[[ $rc == 0 && "$(jq -r .phase <<<"$(row c-101 sat)")" == wait-gate && "$(cat "$T/prev")" == build && "$out" == *"(was build)"* ]] &&
  pass "11a. wait-gate written; LANE_PHASE_SAVE holds the replaced phase (build)" || fail "11a. rc=$rc prev=$(cat "$T/prev" 2>/dev/null) out=$out"
rm -f "$T/prev"
out="$(on do_spl_lane_phase "${F[@]}" LANE_AGENT=c-101 LANE_PHASE=wait-gate LANE_PHASE_SAVE="$T/prev")"; rc=$?
[[ $rc == 0 && "$(puts)" == 1 && ! -e "$T/prev" ]] && pass "11b. already wait-gate: no put, nothing saved" || fail "11b. rc=$rc puts=$(puts) out=$out"
out="$(on do_spl_lane_phase "${F[@]}" LANE_AGENT=c-101 LANE_PHASE=build LANE_PHASE_IF=wait-gate)"; rc=$?
[[ $rc == 0 && "$(puts)" == 2 && "$(jq -r .phase <<<"$(row c-101 sat)")" == build ]] &&
  pass "11c. LANE_PHASE_IF=wait-gate on a wait-gate row: build put back" || fail "11c. rc=$rc out=$out"
seed "[$(jq -c '.phase = "wait-review"' <<<"$ROW101")]"
out="$(on do_spl_lane_phase "${F[@]}" LANE_AGENT=c-101 LANE_PHASE=build LANE_PHASE_IF=wait-gate)"; rc=$?
[[ $rc == 0 && "$(puts)" == 0 && "$(jq -r .phase <<<"$(row c-101 sat)")" == wait-review && "$out" == *"is wait-review, not wait-gate"* ]] &&
  pass "11d. LANE_PHASE_IF=wait-gate on a wait-review row: no put, wait-review kept" || fail "11d. rc=$rc puts=$(puts) out=$out"
: >"$T/hub/calls"
out="$(on do_spl_lane_phase "${F[@]}" LANE_AGENT=c-101 LANE_PHASE=build LANE_PHASE_IF=waiting)"; rc=$?
[[ $rc == 1 && "$out" == *"FATAL LANE_PHASE_IF"* && ! -s "$T/hub/calls" ]] && pass "11e. a bad LANE_PHASE_IF: exit 1, no hub call" || fail "11e. rc=$rc out=$out"

# 12. the gate waited, the lane still ends in wait-review
cat >"$T/writer" <<WRITER
#!/usr/bin/env bash
do_log() { echo "\$*"; }
source "$PROJ_ROOT/src/bash/run/spl-lane-map.func.sh"; source "$PROJ_ROOT/src/bash/run/spl-lane-phase.func.sh"; do_spl_lane_phase
WRITER
cat >"$T/gate-wait.sh" <<GATE
. "$PROJ_ROOT/../csi-spl-iac/lib/bash/funcs/gate-slot.func.sh"; . "$TEST_DIR/wait-event.inc.sh"
mkdir -p "$T/gs"; _gs_phase wait "$T/gs"
wait_event 20 grep -q -- '--phase wait-gate' "$T/hub/calls"
_gs_phase back "$T/gs"
echo "PRE_PUSH_PLAN mode=fast tier=\$PRE_PUSH_TIER parts=hygiene"
GATE
seed "[$ROW101]"
out="$(rr REVIEW_READY_GATE="bash $T/gate-wait.sh" SPL_GATE_SLOT_POLL=0.1 SPL_GATE_SLOT_PHASE_CMD="bash $T/writer")"; rc=$?
wait_event 30 env_idle "HUB_DIR=$T/hub" || fail "12. the keeper did not end"
seq="$(grep -o -- '--phase [a-z-]*' "$T/hub/calls" | awk '{print $2}' | paste -sd' ')"
[[ $rc == 0 && "$seq" == "wait-gate "* && "$(jq -r .phase <<<"$(row c-101 sat)")" == wait-review ]] &&
  pass "12. the gate waited and the READY lane ends in wait-review" || fail "12. rc=$rc seq='$seq' row=$(row c-101 sat) out=$(tail -5 <<<"$out")"

# 13. two writers: the slow one holds its read until the other put, 2 s at most
cat >"$T/bin/slowhub" <<SLOW
#!/usr/bin/env bash
. "$TEST_DIR/wait-event.inc.sh"
out="\$("$T/bin/hub" "\$@")"; rc=\$?
[[ " \$* " == *" --phase "* ]] || { touch "$T/was-read"; wait_event 2 grep -q -- '--phase wait-review' "$T/hub/calls"; }
echo "\$out"; exit "\$rc"
SLOW
chmod +x "$T/bin/slowhub"
seed "[$(jq -c '.phase = "wait-gate"' <<<"$ROW101")]"
on do_spl_lane_phase "${F[@]}" LANE_HUB_CMD="$T/bin/slowhub" LANE_AGENT=c-101 LANE_PHASE=build LANE_PHASE_IF=wait-gate >/dev/null & w=$!
wait_event 20 test -e "$T/was-read"
on do_spl_lane_phase "${F[@]}" LANE_AGENT=c-101 LANE_PHASE=wait-review >/dev/null
wait "$w"
[[ "$(puts)" == 2 && "$(jq -r .phase <<<"$(row c-101 sat)")" == wait-review ]] &&
  pass "13. two writers at once: wait-review is not overwritten by the way back" || fail "13. puts=$(puts) row=$(row c-101 sat)"

echo
if (( fails == 0 )); then echo "ALL PASS"; exit 0; fi
echo "$fails FAILED"; exit 1
