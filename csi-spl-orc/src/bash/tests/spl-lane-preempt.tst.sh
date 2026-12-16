#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 150 row B16a (section 3.4.1 "Priority-1 preemption", case
#          C413; owner HUM-10 t1 45c362c9 msg 1eeb0f9a, poll 5c77d515 A; poll
#          42eb27c6 Q8 = A, msg 9b05df65). do_spl_lane_preempt, the dry run:
#   1. order: a non-review lane 5 -> 4 -> 3 before ANY review seat (a
#      priority 3 coding lane before a priority 5 review seat); review seats
#      5 -> 4 -> 3 only when no non-review lane is eligible
#   2. protected, never picked: priority 1 and 2, a role seat, a human hold,
#      a lane mid-push or gate, an ACCEPTED lane, a lane of another box, a
#      queued or paused row
#   3. ties: an idle pane before a busy one, then the youngest; with no box
#      the box with the higher load first; PREEMPT_BOX keeps to that box
#   4. none eligible: INFO "no eligible prio 3..5 victim" and ONE blocker to
#      the dispatch holder per ask (none on the second run)
#   5. DRY_RUN=0 is refused (the live pause is B16b); a bad PREEMPT_ASK too
# RED control: the picker with the review order dropped (sort by priority
# first) fails case 1.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
PREEMPT_FUNC="${PREEMPT_FUNC:-$PROJ_ROOT/src/bash/run/spl-lane-preempt.func.sh}"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/spool/dispatch"

# lane ID PRIO [box] [age] [extra json]: one live fleet-lanes row.
lane() {
  jq -n -c --arg i "$1" --argjson p "$2" --arg b "${3:-boxa}" --argjson a "${4:-100}" --argjson x "${5:-{\}}" \
    '{agent_id: $i, agent_box: $b, priority: $p, age_s: $a, state: "live", scope: "", issues: []} + $x'
}
lanes() { printf '%s\n' "$@" | jq -s -c '{lanes: .}' >"$T/lanes.json"; }
# idle ID: its heartbeat reads idle; busy ID: working.
hb() { mkdir -p "$T/spool/$1"; printf '{"state":"%s"}' "$2" >"$T/spool/$1/heartbeat.json"; }

# run [VAR=val...]: do_spl_lane_preempt; stdout+stderr to $T/out, rc to $T/rc.
run() {
  env "$@" SPOOL_ROOT="$T/spool" ASKS_BOX=boxa PREEMPT_LANES_FILE="$T/lanes.json" PREEMPT_ASK="${ASK:-1a2b3c4d}" \
    PREEMPT_FUNC="$PREEMPT_FUNC" ROT="$PROJ_ROOT/src/bash/run/spl-rotate-lib.func.sh" T="$T" bash -c '
    do_log() { printf "%s\n" "$*"; }
    source "$ROT"
    source "$PREEMPT_FUNC"
    spl_lane_preempt_gate() { grep -qx "$1" "$T/gate" 2>/dev/null && printf "mid-push or gate: git push"; return 0; }
    spl_spawn_place_dispatch() { printf c-002@boxa; }
    spl_spawn_q_send() { printf "%s|%s|%s\n" "$2" "$3" "$5" >>"$T/sent"; }
    do_spl_lane_preempt' >"$T/out" 2>&1
  echo $? >"$T/rc"
}
victim() { awk -F'\t' '$1 == "preempt-victim" { print $2 }' "$T/out" | cut -d' ' -f1; }
reset() { rm -rf "$T/spool"; mkdir -p "$T/spool/dispatch"; rm -f "$T/sent" "$T/gate"; }

# 1. order
reset
for i in w5 w4 w3 r5 r4 r3; do hb "$i" idle; done
REV='{"issues":[{"key":"SPL-1","status":"wip","review":true}]}'
lanes "$(lane w3 3)" "$(lane r5 5 boxa 100 "$REV")" "$(lane w4 4)" "$(lane w5 5)" "$(lane r4-reviewer 4)" "$(lane r3 3 boxa 100 "$REV")"
hb r4-reviewer idle
run; [[ "$(victim)" == w5@boxa ]] && pass "1 the priority 5 worker first" || fail "1 w5: $(cat "$T/out")"
lanes "$(lane w3 3)" "$(lane r5 5 boxa 100 "$REV")" "$(lane w4 4)" "$(lane r4-reviewer 4)"
run; [[ "$(victim)" == w4@boxa ]] && pass "1 then the priority 4 worker" || fail "1 w4: $(cat "$T/out")"
lanes "$(lane w3 3)" "$(lane r5 5 boxa 100 "$REV")" "$(lane r4-reviewer 4)"
run; [[ "$(victim)" == w3@boxa ]] && pass "1 Q8 = A: a priority 3 worker before a priority 5 review seat" || fail "1 w3: $(cat "$T/out")"
lanes "$(lane r3 3 boxa 100 "$REV")" "$(lane r4-reviewer 4)" "$(lane r5 5 boxa 100 "$REV")"
run; [[ "$(victim)" == r5@boxa ]] && grep -q "review seat" "$T/out" && pass "1 no worker left: the priority 5 review seat, last resort" || fail "1 r5: $(cat "$T/out")"
lanes "$(lane r3 3 boxa 100 "$REV")" "$(lane r4-reviewer 4)"
run; [[ "$(victim)" == r4-reviewer@boxa ]] && pass "1 a -reviewer slug is a review seat, 4 before 3" || fail "1 r4: $(cat "$T/out")"
lanes "$(lane n0 0 | jq -c 'del(.priority)')"; hb n0 idle
run; [[ "$(victim)" == n0@boxa ]] && grep -q "priority 3" "$T/out" && pass "1 a lane with no priority counts as 3" || fail "1 none: $(cat "$T/out")"

# 2. protections
reset
for i in p1 p2 rs hh gt ac qd; do hb "$i" idle; done
mkdir -p "$T/spool/ac/archive"; printf '{"v":1,"body":"ACCEPTED sha abc"}' >"$T/spool/ac/archive/m.json"
printf '%s\n' "$(( $(date +%s) + 3600 ))" >"$T/spool/hh/.human-hold"
echo gt >"$T/gate"
lanes "$(lane p1 1)" "$(lane p2 2)" "$(lane rs 5 boxa 100 '{"role_seat":true}')" "$(lane hh 5)" "$(lane gt 5)" "$(lane ac 5)" \
  "$(lane ob 5 boxb)" "$(lane qd 5 boxa 100 '{"state":"queued"}')"
run
if [[ -z "$(victim)" ]] && grep -q "INFO prio-1 preemption: no eligible prio 3..5 victim for ask 1a2b3c4d" "$T/out"; then
  pass "2 priority 1, 2, a role seat, a human hold, a gate, ACCEPTED, another box, a queued row: none picked"
else fail "2 protected: $(cat "$T/out")"; fi
grep -q "1 human hold for 60 min" "$T/out" && grep -q "1 mid-push or gate: git push" "$T/out" && grep -q "1 ACCEPTED" "$T/out" &&
  grep -q "1 on another box" "$T/out" && grep -q "1 role seat" "$T/out" && grep -q "1 priority 1" "$T/out" &&
  pass "2 the INFO line counts each reason" || fail "2 why: $(cat "$T/out")"

# 4. none eligible: one blocker per ask
[[ "$(grep -c . "$T/sent" 2>/dev/null)" == 1 ]] && grep -q '^c-002@boxa|blocker|\*\*SPAWN QUEUE: priority 1 ask 1a2b3c4d waits' "$T/sent" &&
  pass "4 ONE blocker to the dispatch holder" || fail "4 sent: $(cat "$T/sent" 2>/dev/null)"
run; [[ "$(grep -c . "$T/sent")" == 1 ]] && pass "4 the second run sends none for the same ask" || fail "4 again: $(cat "$T/sent")"
ASK=9f9f9f9f run; [[ "$(grep -c . "$T/sent")" == 2 ]] && pass "4 another ask: its own blocker" || fail "4 other ask: $(cat "$T/sent")"

# 3. ties
reset
hb a5 working; hb b5 idle; hb c5 idle
lanes "$(lane a5 5 boxa 10)" "$(lane b5 5 boxa 900)" "$(lane c5 5 boxa 50)"
run; [[ "$(victim)" == c5@boxa ]] && pass "3 idle before busy, then the youngest" || fail "3 idle/age: $(cat "$T/out")"
lanes "$(lane a5 5 boxa 10)"
run; [[ "$(victim)" == a5@boxa ]] && grep -q busy "$T/out" && pass "3 a busy lane when it is the only one" || fail "3 busy: $(cat "$T/out")"
lanes "$(lane c5 5 boxa 50)" "$(lane d5 5 boxb 50)"
run PREEMPT_BOX=boxb; [[ -z "$(victim)" ]] && grep -q "1 on another box" "$T/out" && pass "3 PREEMPT_BOX=boxb: the boxb lane's facts are read on boxb only, nothing here" || fail "3 box b: $(cat "$T/out")"
run PREEMPT_BOX=boxa; [[ "$(victim)" == c5@boxa ]] && pass "3 PREEMPT_BOX=boxa keeps to boxa" || fail "3 box a: $(cat "$T/out")"
# the global load tie-break, through the picker with both boxes' facts
F='{"c5":{"protect":"","idle":true},"d5":{"protect":"","idle":true}}'
got="$(PREEMPT_FUNC="$PREEMPT_FUNC" bash -c 'source "$PREEMPT_FUNC"; spl_lane_preempt_pick "$1" "$2" "" "$3"' _ "$(jq -c .lanes "$T/lanes.json")" "$F" '{"boxa":10,"boxb":40}' | cut -d' ' -f1)"
[[ "$got" == d5@boxb ]] && pass "3 global hold: the box with the higher load first" || fail "3 load: $got"
got="$(PREEMPT_FUNC="$PREEMPT_FUNC" bash -c 'source "$PREEMPT_FUNC"; spl_lane_preempt_pick "$1" "$2" "" "$3"' _ "$(jq -c .lanes "$T/lanes.json")" "$F" '{"boxa":90,"boxb":40}' | cut -d' ' -f1)"
[[ "$got" == c5@boxa ]] && pass "3 global hold: load decides, not the order" || fail "3 load 2: $got"

# 5. refusals
run DRY_RUN=0; [[ "$(cat "$T/rc")" != 0 ]] && grep -q "FATAL DRY_RUN=0: the live pause is spec 150 row B16b" "$T/out" && [[ -z "$(victim)" ]] &&
  pass "5 DRY_RUN=0 is refused" || fail "5 dry: $(cat "$T/rc") $(cat "$T/out")"
ASK='x;rm' run; [[ "$(cat "$T/rc")" != 0 ]] && grep -q "FATAL PREEMPT_ASK" "$T/out" && pass "5 a bad PREEMPT_ASK is refused" || fail "5 ask: $(cat "$T/out")"

echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
