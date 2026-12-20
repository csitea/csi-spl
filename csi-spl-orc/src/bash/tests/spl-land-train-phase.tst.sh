#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the land queue and the land train write the lane's phase on the
# fleet lane map (spec 206 F4 row R14b, SPL-8401): the enqueue writes
# wait-land (the lane only waits for the train, the box pick does not count
# it), and each send-back of the train writes build (the lane works again).
# A temp bare origin, a fake spool (lease, holder outbox, automation.log),
# entries made by the real do_spl_land_queue, the real do_spl_land_train with
# a stub gate (red on a red-* file) and a stub send, and the real
# do_spl_lane_phase against a hub stub with the contract of `spool lane`
# (a put upserts <agent>@<box>, a put with no --phase keeps the stored one).
#   1. RED: a queued lane reads build -> the enqueue writes wait-land on the
#      lane's row of this box; every other field of the row kept, state live
#   2. the enqueue stands when the phase cannot be written: LANE_PHASE_OFF=1
#      writes nothing, the hub down writes nothing; both entries are queued
#   3. RED: a lane sent back by the train stays wait-land -> the red culprit
#      reads build, the green lane that landed beside it is not set to build
#   4. RED: the same for a conflict with the train's stack
#   5. the box: one id open on this box and on another -> the enqueue and the
#      send-back write only this box's row (the GO's `to`, hashed to the
#      entry's tag); a GO to the id on another box is not taken
#   6. a refused entry (no PASS row, pushed past the hook) sent back by the
#      train reads build too; a dry run of the train writes nothing
#   7. RED (SPL-8524 round 2): a lane of another box (LAND_QUEUE_LANE=
#      <id>@<box>, its GO to <id>@<box>) -> the enqueue writes that box's
#      row, the send-back goes to <id>@<box> and writes that box's row; the
#      same id of this box gets no message and keeps its row; the train
#      records no range in this box's spool for it
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
unset AGENT_ID LAND_QUEUE_CMD LAND_QUEUE_GO LAND_QUEUE_SHA LAND_QUEUE_LANE LAND_QUEUE_SEQ LAND_QUEUE_REMOTE \
  LAND_TRAIN_CMD LAND_TRAIN_MAX LAND_TRAIN_WAIT_S LAND_TRAIN_RETRIES LAND_TRAIN_REMOTE LAND_TRAIN_STATE \
  LAND_TRAIN_GATE_CMD LAND_TRAIN_SEND_CMD LAND_TRAIN_NOW LEASE_MACHINE LEASE_STALE SPL_PREPUSH_OVERRIDE SPL_CNF \
  LANE_PHASE_OFF LANE_FLEET LANE_PHASE_BOX
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
export IN_ORC_RUN="spl-land-train spl-land-queue spl-land-slot spl-dispatch-lease spl-accepted-close spl-done-claim-check spl-push-master"
SR="$T/spool" BX=tb
export SPOOL_ROOT="$SR" SPOOL_BOX_TAG="$BX" SPOOL_DESK_BOX="$BX"
mkdir -p "$SR/dispatch" "$SR/c-003/outbox" "$T/tmp" "$T/nohooks" "$T/bin" "$T/hub"
: >"$SR/dispatch/automation.log"
printf 'c-003 %s\n' "$(date +%s)" >"$SR/dispatch/lease"

# The hub stub (the contract of `spool lane`, as tests/spl-lane-phase.tst.sh).
cat >"$T/bin/hub" <<'STUB'
#!/usr/bin/env bash
[ "${HUB_DOWN:-0}" = 1 ] && { echo "dial: connection refused" >&2; exit 1; }
shift
fleet="" agent="" box="" repo="" branch="" scope="" files="" topic="" issue="" origin="" state=live liststate="" phase=""
while [ $# -gt 0 ]; do case "$1" in
  --fleet) fleet="$2";; --agent) agent="$2";; --box) box="$2";; --repo) repo="$2";; --branch) branch="$2";;
  --scope) scope="$2";; --files) files="$2";; --topic) topic="$2";; --issue) issue="$2";; --origin-issue) origin="$2";;
  --state) state="$2" liststate="$2";; --phase) phase="$2";; esac; shift 2; done
f="$HUB_DIR/$fleet.json"; [ -s "$f" ] || echo '{"lanes":[]}' >"$f"
if [ -n "$agent" ]; then
  echo "$agent@$box ${phase:-keep}" >>"$HUB_DIR/puts"
  was="$(jq -r --arg a "$agent" --arg b "$box" '[.lanes[] | select(.agent_id == $a and .agent_box == $b)][0] // {} | .phase // "build"' "$f")"
  row="$(jq -n -c --arg a "$agent" --arg b "$box" --arg r "$repo" --arg br "$branch" --arg s "$scope" --arg fl "$files" \
    --arg t "$topic" --arg i "$issue" --arg o "$origin" --arg st "$state" --arg p "${phase:-$was}" \
    '{agent_id:$a, agent_box:$b, repo:$r, branch:$br, scope:$s, files:($fl | split(",") | map(select(length > 0))),
      topic:$t, issue_key:$i, origin_issue:$o, state:$st, phase:$p, age_s:0}')"
  jq -c --argjson row "$row" '.lanes = ([.lanes[] | select(.agent_id != $row.agent_id or .agent_box != $row.agent_box)] + [$row])' "$f" >"$f.new" && mv "$f.new" "$f"
  jq -c --arg f "$fleet" --argjson row "$row" '{fleet:$f, lanes:[$row]}' <<<'{}'
else
  jq -c --arg f "$fleet" --arg st "$liststate" '{fleet:$f, lanes:[.lanes[] | select($st == "" or .state == $st or ($st == "live" and .state == "paused"))]}' "$f"
fi
STUB
chmod +x "$T/bin/hub"
echo '{"lanes":[]}' >"$T/hub/main.json"; : >"$T/hub/puts"
# lanerow <id> [box]: an open build row of that lane on the hub
lanerow() {
  jq -c --arg a "$1" --arg b "${2:-$BX}" '.lanes += [{agent_id:$a, agent_box:$b, repo:"csi-spl", branch:($a + "-x"),
    scope:"the x lane", files:["csi-spl-orc/x/" + $a], topic:"t-1", issue_key:"SPL-1", origin_issue:"SPL-0", state:"live", phase:"build", age_s:1}]' \
    "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"
}
phase() { jq -r --arg a "$1" --arg b "${2:-$BX}" '[.lanes[] | select(.agent_id == $a and .agent_box == $b)][0].phase // "none"' "$T/hub/main.json"; }
HUBENV=(LANE_FLEET=main LANE_HUB_CMD="$T/bin/hub" HUB_DIR="$T/hub" LANE_PANES_CMD=false LANE_CI_CMD="echo 0"
  SPOOL_VENDOR_CLIS_CMD=false LANE_HUB_BACKOFF=0 LANE_HUB_TRIES=1)

B="$T/origin.git"
G=(-c user.name=lane -c user.email=lane@example.com -c init.defaultBranch=master -c advice.detachedHead=false)
git "${G[@]}" init -q --bare "$B"
git "${G[@]}" clone -q "$B" "$T/train" 2>/dev/null
git -C "$T/train" config core.hooksPath "$T/nohooks"
printf 'one\ntwo\nthree\n' >"$T/train/base.txt"; git -C "$T/train" add base.txt; git -C "$T/train" "${G[@]}" commit -qm base
git -C "$T/train" push -q origin HEAD:master
cat >"$T/gate.sh" <<'EOF'
#!/bin/bash
compgen -G "$1/red-*" >/dev/null && { echo "FAIL: orc part: planted red"; exit 1; }
exit 0
EOF
printf '#!/bin/bash\necho "SEND $*" >>"%s/send.log"\n' "$T" >"$T/send.sh"
: >"$T/send.log"

uuid() { printf '%08x-0000-4000-8000-%012x\n' "$1" "$1"; }
N=0
# go <to> <sha>: a GO from the holder in its outbox; its id in GO_ID
go() {
  local id; N=$((N + 1)); id="$(uuid "$N")"; GO_ID="$id"
  printf '{"body":"GO %s","files":[],"from":"c-003","kind":"task","msg_id":"%s","task_id":"dispatch-t%s","to":"%s","ts":"2026-12-18T07:07:06Z","v":1}' \
    "$2" "$id" "$N" "$1" >"$SR/c-003/outbox/20261218T070706Z--c-003--go-${id:0:8}.json"
}
passrow() { echo "PASS 2026-12-18T07:07:08Z $(uuid 9$N) dispatch-t$N $1 g-525 $2" >>"$SR/dispatch/automation.log"; }
lanewt() {
  local d="$T/wt-$1-$RANDOM"
  git "${G[@]}" clone -q "$B" "$d" 2>/dev/null
  git -C "$d" config core.hooksPath "$T/nohooks"; git -C "$d" config user.name lane; git -C "$d" config user.email lane@example.com
  mkdir -p "$SR/$1/lifetime"
  echo "$d"
}
commit() {
  printf '%s\n' "$3" >"$1/$2"; git -C "$1" add "$2"; git -C "$1" commit -qm "feat(x, SPL-1): $2"
  git -C "$1" rev-parse HEAD
}
# enqueue <dir> <id> <sha> [VAR=value]...: review branch, GO + PASS row, the real enqueue; output in EQ
enqueue() {
  local d="$1" id="$2" sha="$3"; shift 3
  git -C "$d" push -q -f origin "$sha:refs/heads/review/$id"
  go "$id" "$sha"; passrow "$id" "$sha"
  EQ="$(SNIPPET='cd "$WT" && do_spl_land_queue' in_orc WT="$d" "${HUBENV[@]}" LAND_QUEUE_CMD=enqueue LAND_QUEUE_GO="$GO_ID" \
    AGENT_ID="$id" DRY_RUN=0 "$@" 2>&1)"
}
train() {
  SNIPPET='cd "$WT" && do_spl_land_train' in_orc WT="$T/train" "${HUBENV[@]}" LAND_TRAIN_GATE_CMD="bash $T/gate.sh" \
    LAND_TRAIN_SEND_CMD="bash $T/send.sh" LAND_TRAIN_STATE="$T/lt" TMPDIR="$T/tmp" LAND_SLOT_POLL_S=1 \
    LAND_TRAIN_CMD=run DRY_RUN=0 "$@" 2>&1
}
check() {  # <name> <want> <got> [context]
  [[ "$3" == "$2" ]] && pass "$1" || { fail "$1 (want '$2', got '$3')"; [[ -n "${4:-}" ]] && printf '%s\n' "$4" | tail -n 12 | sed 's/^/    | /'; }
}

# 1. RED: a queued lane reads build
lanerow c-101
WA="$(lanewt c-101)"; A="$(commit "$WA" a.txt a)"; enqueue "$WA" c-101 "$A"
[[ "$EQ" == *"as land queue entry 000001"* ]] && pass "1. setup: the entry is queued" || fail "1. setup: $EQ"
check "1. RED: the enqueue writes wait-land on the lane's row" wait-land "$(phase c-101)" "$EQ"
check "1. every other field of the row kept, state live" \
  '{"repo":"csi-spl","branch":"c-101-x","files":["csi-spl-orc/x/c-101"],"issue_key":"SPL-1","state":"live"}' \
  "$(jq -c '.lanes[] | select(.agent_id == "c-101") | {repo,branch,files,issue_key,state}' "$T/hub/main.json")"

# 2. the enqueue stands when the phase cannot be written
lanerow c-102
WB="$(lanewt c-102)"; Bc="$(commit "$WB" b.txt b)"; enqueue "$WB" c-102 "$Bc" LANE_PHASE_OFF=1
[[ "$EQ" == *"as land queue entry 000002"* ]] && pass "2. LANE_PHASE_OFF=1: the entry is queued" || fail "2. $EQ"
check "2. LANE_PHASE_OFF=1 writes nothing" build "$(phase c-102)"
lanerow c-103
WC="$(lanewt c-103)"; C="$(commit "$WC" c.txt c)"; enqueue "$WC" c-103 "$C" HUB_DOWN=1; rc=$?
[[ $rc == 0 && "$EQ" == *"as land queue entry 000003"* ]] && pass "2. the hub down: the entry is queued, exit 0" || fail "2. rc=$rc $EQ"
check "2. the hub down writes nothing" build "$(phase c-103)"

# 3. RED: the train's red culprit is set back to build; the green lane is not
lanerow c-104; lanerow c-105
WD="$(lanewt c-104)"; D="$(commit "$WD" red-d.txt d)"; enqueue "$WD" c-104 "$D"
WE="$(lanewt c-105)"; E="$(commit "$WE" e.txt e)"; enqueue "$WE" c-105 "$E"
check "3. setup: the culprit-to-be is wait-land" wait-land "$(phase c-104)"
: >"$T/hub/puts"
out="$(train LAND_TRAIN_MAX=9)"   # takes 000001..000005 (000002, 000003 too)
[[ "$out" == *"LANDED LAND-TRAIN: "* ]] && grep -q -- '--to c-104 --kind reject' "$T/send.log" &&
  pass "3. setup: the train lands the rest and sends c-104 back" || { fail "3. setup"; printf '%s\n' "$out" | tail -n 12; }
check "3. RED: the red culprit sent back reads build" build "$(phase c-104)" "$out"
check "3. the green lane that landed beside it keeps wait-land" wait-land "$(phase c-105)"
check "3. one put for the one send-back" "c-104@$BX build" "$(cat "$T/hub/puts")"

# 4. RED: a conflict with the stack
: >"$T/send.log"
lanerow c-110; lanerow c-111
WI="$(lanewt c-110)"; I1="$(commit "$WI" base.txt "$(printf 'one\nTWO-i\nthree')")"; enqueue "$WI" c-110 "$I1"
WJ="$(lanewt c-111)"; J1="$(commit "$WJ" base.txt "$(printf 'one\nTWO-j\nthree')")"; enqueue "$WJ" c-111 "$J1"
out="$(train)"
grep -q -- '--to c-111 .*CONFLICT, your lane stops' "$T/send.log" && pass "4. setup: c-111 is stopped by a conflict" || { fail "4. setup"; printf '%s\n' "$out" | tail -n 12; }
check "4. RED: the lane sent back on a conflict reads build" build "$(phase c-111)" "$out"
check "4. the lane that landed keeps wait-land" wait-land "$(phase c-110)"

# 5. one id open on this box and on another: only this box's row is written
: >"$T/send.log"
lanerow c-120; lanerow c-120 far-box
WK="$(lanewt c-120)"; K1="$(commit "$WK" red-k.txt k)"; enqueue "$WK" c-120 "$K1"
check "5. the enqueue writes this box's row" wait-land "$(phase c-120)" "$EQ"
check "5. the other box's row of the same id is untouched" build "$(phase c-120 far-box)"
jq -c '.lanes |= map(if .agent_id == "c-120" and .agent_box == "far-box" then .phase = "wait-go" else . end)' "$T/hub/main.json" >"$T/hub/m" && mv "$T/hub/m" "$T/hub/main.json"
out="$(train LAND_TRAIN_NOW=$(( $(date +%s) + 301 )))"
grep -q -- '--to c-120 --kind reject' "$T/send.log" && pass "5. setup: c-120 is sent back (red)" || { fail "5. setup"; printf '%s\n' "$out" | tail -n 12; }
check "5. the send-back writes this box's row build" build "$(phase c-120)" "$out"
check "5. the send-back leaves the other box's row as it was" wait-go "$(phase c-120 far-box)"
go c-120@far-box "$K1"; F_GO="$GO_ID"; go c-120 "$K1"; T_GO="$GO_ID"
got="$(SNIPPET="LT_HOLDER=c-003 LH=c-003; echo \"[\$(_spl_land_train_lane_box \"\$(_spl_land_slot_owner c-120@$BX)\" $T_GO)]\" \"[\$(_spl_land_train_lane_box \"\$(_spl_land_slot_owner c-120@$BX)\" $F_GO)]\" \"[\$(_spl_land_train_lane_box \"\$(_spl_land_slot_owner c-120@far-box)\" $F_GO)]\"" in_orc 2>&1)"
check "5. the GO's box: a bare to is the holder's box; a to on another box is not this entry's; it is its own entry's" \
  "[$BX] [] [far-box]" "$got"

# 6. a refused entry sent back reads build; a dry run writes nothing
: >"$T/send.log"
lanerow c-130
WL="$(lanewt c-130)"; L1="$(commit "$WL" l.txt l)"; enqueue "$WL" c-130 "$L1"
check "6. setup: c-130 is wait-land" wait-land "$(phase c-130)"
: >"$T/hub/puts"
out="$(train DRY_RUN=1 LAND_TRAIN_NOW=$(( $(date +%s) + 301 )))"
[[ "$out" == *"DRY_RUN would take"* && ! -s "$T/hub/puts" ]] && pass "6. a dry run of the train writes no phase" || { fail "6. dry run puts: $(cat "$T/hub/puts")"; printf '%s\n' "$out" | tail -n 5; }
sed -i "/ c-130 /d" "$SR/dispatch/automation.log"   # its PASS row gone: the train's re-check refuses it
out="$(train LAND_TRAIN_NOW=$(( $(date +%s) + 301 )))"
grep -q -- '--to c-130 .*automation.log has no PASS row' "$T/send.log" && pass "6. setup: c-130 is refused again by the train" || { fail "6. setup"; printf '%s\n' "$out" | tail -n 12; }
check "6. the refused lane sent back reads build" build "$(phase c-130)" "$out"

# 7. RED: a lane of another box is sent back there, never to the same id here
: >"$T/send.log"
lanerow c-140; lanerow c-140 far-box
WM="$(lanewt c-140)"; M1="$(commit "$WM" red-m.txt m)"
git -C "$WM" push -q -f origin "$M1:refs/heads/review/c-140"
go c-140@far-box "$M1"; passrow c-140 "$M1"
EQ="$(SNIPPET='cd "$WT" && do_spl_land_queue' in_orc WT="$WM" "${HUBENV[@]}" LAND_QUEUE_CMD=enqueue LAND_QUEUE_GO="$GO_ID" \
  LAND_QUEUE_LANE=c-140@far-box DRY_RUN=0 2>&1)"
check "7. the enqueue writes the row of the lane's box" wait-land "$(phase c-140 far-box)" "$EQ"
check "7. the same id's row of this box is untouched" build "$(phase c-140)"
jq -c '.lanes |= map(if .agent_id == "c-140" and .agent_box == "tb" then .phase = "wait-go" else . end)' "$T/hub/main.json" >"$T/hub/m" && mv "$T/hub/m" "$T/hub/main.json"
out="$(train LAND_TRAIN_NOW=$(( $(date +%s) + 301 )))"
grep -q -- '--to c-140@far-box --kind reject' "$T/send.log" && pass "7. the send-back goes to <id>@<its box>" || { fail "7. no send-back to c-140@far-box ($(cat "$T/send.log"))"; printf '%s\n' "$out" | tail -n 12; }
grep -q -- '--to c-140 ' "$T/send.log" && fail "7. the same id of this box got the send-back" || pass "7. the same id of this box got no message"
check "7. the send-back writes build on the lane's box row" build "$(phase c-140 far-box)" "$out"
check "7. the same id's row of this box keeps its phase" wait-go "$(phase c-140)"
got="$(SNIPPET="_spl_land_train_record \"000099 \$(_spl_land_slot_owner c-140@far-box) $M1 x\" aaaa bbbb; _spl_land_train_record \"000098 \$(_spl_land_slot_owner c-140@$BX) $M1 x\" cccc dddd" in_orc 2>&1)"
check "7. the train records only the range of the lane of this box in this box's spool" "cccc..dddd" "$(awk '{ print $2 }' "$SR/c-140/lifetime/push-master/pushes.log" 2>/dev/null)" "$got"

echo "spl-land-train-phase: $fails failure(s)"
[[ "$fails" == 0 ]]
