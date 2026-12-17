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
#   5. a bad DRY_RUN and a bad PREEMPT_ASK are refused
#   6. row B16b, case C414a, DRY_RUN=0 (Q7 = A): the lane gets the PAUSED
#      note; its dirty work is on refs/heads/wip/<branch> of the (sandbox)
#      origin by the real do_spl_lane_wip_push; paused.json holds the ask,
#      priority, issue, branch, wip ref and session; its window closes by
#      id; the holder and the issue are told; queue.lane_preempted is logged.
#      A gate that starts in the grace time, or a wip push that fails, calls
#      that pause off (the lane told, no paused.json) and the next victim is
#      paused. No victim at all: rc 2. The dry run writes nothing.
#   7. the placer (spl_spawn_place_preempt_take): an effective priority 1
#      head (priority 1, or a ci row) on a window-ceiling or load hold pauses
#      ONE lane of this box (DRY_RUN=0, PREEMPT_BOX = this box) and is taken
#      at once with SPAWN_PLACE_GAP_MIN=0; a priority 2 head and a gap hold
#      pause nothing; a second hold of the same ask inside the cooldown
#      pauses no second lane, nor hours later (at most ONE pause per ask,
#      spec 150 3.4.1; R7 c-286 W2); SPAWN_PREEMPT=dry (the default until
#      B16c) names the victim in the tick's output only (DRY_RUN=1, nothing
#      taken), =off does nothing
#   8. a resumed lane (lifetime/resumed younger than SPAWN_PREEMPT_COOLDOWN_MIN,
#      5) is immune, an older stamp is not; a gate that starts during the wip
#      push calls the pause off (no paused.json, no close; R7 c-286 N2)
# RED controls: the picker with the review order dropped (sort by priority
# first) fails case 1; the pause without do_spl_lane_wip_push, or without
# paused.json, fails case 6; the re-check without SPAWN_PLACE_GAP_MIN=0
# fails case 7.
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
# A gate on a lane listed in $T/gate-late starts at its second look (in the
# grace time, after the facts read).
run() {
  env "$@" SPOOL_ROOT="$T/spool" ASKS_BOX=boxa PREEMPT_LANES_FILE="$T/lanes.json" PREEMPT_ASK="${ASK:-1a2b3c4d}" \
    PREEMPT_FUNC="$PREEMPT_FUNC" ROT="$PROJ_ROOT/src/bash/run/spl-rotate-lib.func.sh" T="$T" \
    WIPF="$PROJ_ROOT/src/bash/run/spl-lane-wip-push.func.sh" PREEMPT_CLOSE="$T/close.sh" SPAWN_PREEMPT_GRACE_SEC="${GRACE:-0}" PREEMPT_POLL_SEC=0 \
    WIP_GIT_NAME=t WIP_GIT_EMAIL=t@example.com bash -c '
    do_log() { printf "%s\n" "$*"; }
    source "$ROT"
    source "$WIPF"
    source "$PREEMPT_FUNC"
    spl_lane_preempt_gate() {
      grep -qx "$1" "$T/gate" 2>/dev/null && { printf "mid-push or gate: git push"; return 0; }
      if grep -qx "$1" "$T/gate-late" 2>/dev/null; then
        echo x >>"$T/gc.$1"; (( $(wc -l <"$T/gc.$1") >= 2 )) && printf "mid-push or gate: do_spl_push_master"
      fi
      if grep -qx "$1" "$T/gate-push" 2>/dev/null; then
        echo x >>"$T/gp.$1"; (( $(wc -l <"$T/gp.$1") >= 3 )) && printf "mid-push or gate: do_spl_push_master"
      fi
      return 0
    }
    spl_lane_preempt_issue() { printf "%s|%s\n" "$1" "$2" >>"$T/issue"; }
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
run DRY_RUN=2; [[ "$(cat "$T/rc")" != 0 ]] && grep -q "FATAL DRY_RUN must be 0 or 1" "$T/out" && [[ -z "$(victim)" ]] &&
  pass "5 a bad DRY_RUN is refused" || fail "5 dry: $(cat "$T/rc") $(cat "$T/out")"
ASK='x;rm' run; [[ "$(cat "$T/rc")" != 0 ]] && grep -q "FATAL PREEMPT_ASK" "$T/out" && pass "5 a bad PREEMPT_ASK is refused" || fail "5 ask: $(cat "$T/out")"

# 6. the live pause (row B16b, case C414a), on a sandbox origin
gq() { git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=master -c advice.detachedHead=false "$@" >/dev/null 2>&1; }
gq init --bare "$T/origin.git"; gq clone "$T/origin.git" "$T/repo"
mkdir -p "$T/repo/csi-spl-x"; echo base >"$T/repo/csi-spl-x/edit.txt"; gq -C "$T/repo" add csi-spl-x/edit.txt
gq -C "$T/repo" commit -m base; gq -C "$T/repo" push origin HEAD:master
printf '#!/usr/bin/env bash\necho "$*" >>"%s/closed"\n' "$T" >"$T/close.sh"
# wt ID: a worktree on branch ID-x with a dirty edit and a new file, in the registry.
wt() {
  gq -C "$T/repo" worktree add -b "$1-x" "$T/wt/$1" master
  echo "work of $1" >"$T/wt/$1/csi-spl-x/edit.txt"; echo "new of $1" >"$T/wt/$1/csi-spl-x/new.txt"
  printf '%s\tclaude\t%%1\t%s\t20261216T000000Z\n' "$1" "$T/wt/$1" >>"$T/spool/registry.tsv"
}
wipref() { git -C "$T/origin.git" rev-parse -q --verify "refs/heads/wip/$1-x" 2>/dev/null; }
reset6() { reset; rm -rf "$T/wt" "$T/closed" "$T/issue" "$T"/gc.* "$T/gate-late" "$T"/gp.* "$T/gate-push"; gq -C "$T/repo" worktree prune
  for b in $(git -C "$T/repo" for-each-ref --format='%(refname:short)' refs/heads/ | grep -- '-x$'); do gq -C "$T/repo" branch -D "$b"; done
  for r in $(git -C "$T/origin.git" for-each-ref --format='%(refname)' refs/heads/wip/); do gq -C "$T/origin.git" update-ref -d "$r"; done; }
ISS='{"issues":[{"key":"SPL-11","status":"wip"}],"vendor":"claude","topic_id":"45c362c9-1d33-40c3-974d-7bf630dd9b40"}'

reset6; wt w5; wt w4
printf '{"state":"idle","session":"s-123"}' >"$T/spool/w5/heartbeat.json" 2>/dev/null || { mkdir -p "$T/spool/w5"; printf '{"state":"idle","session":"s-123"}' >"$T/spool/w5/heartbeat.json"; }
hb w4 idle
lanes "$(lane w5 5 boxa 100 "$ISS")" "$(lane w4 4)"
run DRY_RUN=1
[[ "$(victim)" == w5@boxa && ! -e "$T/spool/w5/lifetime/paused.json" && ! -e "$T/closed" && -z "$(wipref w5)" ]] &&
  pass "6 DRY_RUN=1 names w5 and writes, pushes and closes nothing" || fail "6 dry: $(cat "$T/out")"
run DRY_RUN=0 PREEMPT_TOPIC=feedbeef-0000
P="$T/spool/w5/lifetime/paused.json"
[[ "$(cat "$T/rc")" == 0 ]] && grep -q "^preempt-paused	w5@boxa" "$T/out" && pass "6 DRY_RUN=0 pauses w5" || fail "6 live: $(cat "$T/rc") $(cat "$T/out")"
grep -q '^w5|note|\*\*PAUSED for priority-1 ask 1a2b3c4d (topic feedbeef):\*\* finish your current command' "$T/sent" &&
  pass "6 w5 got the PAUSED note first" || fail "6 note: $(cat "$T/sent")"
r="$(wipref w5)"; [[ -n "$r" ]] && [[ "$(git -C "$T/origin.git" show "$r:csi-spl-x/edit.txt" 2>/dev/null)" == "work of w5" ]] &&
  [[ "$(git -C "$T/origin.git" show "$r:csi-spl-x/new.txt" 2>/dev/null)" == "new of w5" ]] &&
  pass "6 w5's dirty edit and its new file are on refs/heads/wip/w5-x of the origin" || fail "6 wip: ref '$r' $(cat "$T/out")"
[[ -f "$P" ]] && jq -e --arg wt "$T/wt/w5" '.preempted_by_ask == "1a2b3c4d" and .preempted_by_topic == "feedbeef-0000" and .original_priority == 5
  and .original_issue == "SPL-11" and .branch == "w5-x" and .wip_ref == "refs/heads/wip/w5-x" and .worktree == $wt
  and .session_id == "s-123" and .vendor == "claude" and .box == "boxa" and .resume_ask_id == null and (.paused_at | length) == 20' "$P" >/dev/null &&
  pass "6 paused.json holds the ask, topic, priority, issue, worktree, branch, wip ref, session, vendor, box" || fail "6 paused.json: $(cat "$P" 2>/dev/null)"
[[ "$(cat "$T/wt/w5/csi-spl-x/edit.txt" 2>/dev/null)" == "work of w5" ]] && git -C "$T/repo" show-ref -q --verify refs/heads/w5-x && pass "6 the worktree, its edit and the branch stay" || fail "6 kept"
[[ "$(cat "$T/closed" 2>/dev/null)" == "--agent w5" ]] && pass "6 its window is closed by id (tmux-close-window.sh --agent w5)" || fail "6 close: $(cat "$T/closed" 2>/dev/null)"
grep -q '^c-002@boxa|note|\*\*Paused w5@boxa (priority 5, SPL-11) for priority 1 ask 1a2b3c4d' "$T/sent" && grep -q '^SPL-11|\*\*Paused w5@boxa' "$T/issue" &&
  pass "6 the dispatch holder and issue SPL-11 are told" || fail "6 told: $(cat "$T/sent") $(cat "$T/issue" 2>/dev/null)"
jq -e -s 'length == 1 and .[0].kind == "queue.lane_preempted" and .[0].lane == "w5@boxa" and .[0].priority == 5' "$T/spool/dispatch/queue-events.jsonl" >/dev/null &&
  pass "6 queue.lane_preempted is logged" || fail "6 event: $(cat "$T/spool/dispatch/queue-events.jsonl" 2>/dev/null)"
[[ ! -e "$T/spool/w4/lifetime/paused.json" ]] && pass "6 one victim only: w4 runs on" || fail "6 w4 paused too"

# a gate that starts in the grace time calls w5 off; w4 is paused
reset6; wt w5; wt w4; hb w5 working; hb w4 idle; echo w5 >"$T/gate-late"
lanes "$(lane w5 5)" "$(lane w4 4)"
run DRY_RUN=0 GRACE=1
[[ ! -e "$T/spool/w5/lifetime/paused.json" && -z "$(wipref w5)" ]] && grep -q '^w5|note|\*\*Pause called off:\*\* you started a push or gate' "$T/sent" &&
  grep -q "^preempt-paused	w4@boxa" "$T/out" && [[ -f "$T/spool/w4/lifetime/paused.json" ]] &&
  pass "6 a gate started in the grace time: w5 called off and told, w4 paused" || fail "6 gate: $(cat "$T/out") $(cat "$T/sent")"

# a wip push that fails calls w5 off (nothing lost, nothing paused); w4 is paused
reset6; wt w5; wt w4; hb w5 idle; hb w4 idle
gq -C "$T/repo" config extensions.worktreeConfig true; gq -C "$T/wt/w5" config --worktree remote.origin.url "$T/no-such-origin.git"
lanes "$(lane w5 5)" "$(lane w4 4)"
run DRY_RUN=0
[[ ! -e "$T/spool/w5/lifetime/paused.json" && -f "$T/wt/w5/csi-spl-x/edit.txt" ]] && ! grep -q -- '--agent w5' "$T/closed" 2>/dev/null &&
  grep -q '^c-002@boxa|blocker|\*\*SPAWN QUEUE: priority 1 ask 1a2b3c4d could not pause w5' "$T/sent" &&
  grep -q "^preempt-paused	w4@boxa" "$T/out" && [[ -n "$(wipref w4)" ]] &&
  pass "6 a failed wip push: w5 stays up with its work, the holder gets a blocker, w4 is paused" || fail "6 wip fail: $(cat "$T/out") $(cat "$T/sent")"
gq -C "$T/repo" config --unset extensions.worktreeConfig

# nothing eligible under DRY_RUN=0: rc 2
reset6; hb p2 idle; lanes "$(lane p2 2)"
run DRY_RUN=0; [[ "$(cat "$T/rc")" == 2 ]] && grep -q "no eligible prio 3..5 victim" "$T/out" && pass "6 no victim under DRY_RUN=0: rc 2" || fail "6 none: $(cat "$T/rc") $(cat "$T/out")"

# 7. the placer's trigger
mkdir -p "$T/asks"
prow() { jq -n -c --arg i "$1" --argjson p "$2" --arg c "${3:-feature}" '{ask_id: $i, state: "queued", class: $c, priority: $p, discussion: "feedbeef-1", placement: "claude:x", position: 1, queue_len: 1}'; }
# ptake HEAD WHY [VAR=val...]: spl_spawn_place_preempt_take; the stubbed
# do_spl_lane_preempt logs its env to $T/pcalls, no_room holds unless the gap is 0.
ptake() {
  local h="$1" w="$2"; shift 2
  env "$@" SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$T/asks" ASKS_BOX=boxa PROJ_PATH="$PROJ_ROOT" APP_PATH="$T/none" T="$T" \
    PLACE_FUNC="$PROJ_ROOT/src/bash/run/spl-spawn-place.func.sh" bash -c '
    do_log() { printf "%s\n" "$*"; }
    source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    source "$PLACE_FUNC"
    do_spl_lane_preempt() { echo "ask=$PREEMPT_ASK box=$PREEMPT_BOX topic=$PREEMPT_TOPIC dry=$DRY_RUN" >>"$T/pcalls"; [[ "$DRY_RUN" == 0 ]] && printf "preempt-paused\tw5@boxa (priority 5, worker, idle, age 1s)\n" || printf "preempt-victim\tw5@boxa (priority 5, worker, idle, age 1s)\n"; return 0; }
    spl_spawn_place_no_room() { [[ "${SPAWN_PLACE_GAP_MIN:-10}" == 0 ]] && return 1; printf "the last placement started under 10 min ago"; return 0; }
    spl_spawn_place_band() { printf "%s" "$1"; }
    spl_spawn_place_take_next() { jq -r .ask_id <<<"$2" >>"$T/taken"; }
    spl_spawn_place_preempt_take c-002@boxa "$1" "[$1]" "$2"' _ "$h" "$w" >"$T/out" 2>&1
  echo $? >"$T/rc"
}
pre7() { rm -f "$T/pcalls" "$T/taken" "$T/asks/.place.preempt"; }
CEIL="agent windows 40 >= the ceiling 40"
pre7; ptake "$(prow a1111111 1)" "$CEIL" SPAWN_PREEMPT=live
[[ "$(cat "$T/rc")" == 0 && "$(cat "$T/pcalls")" == "ask=a1111111 box=boxa topic=feedbeef-1 dry=0" && "$(cat "$T/taken")" == a1111111 ]] &&
  pass "7 a priority 1 head on the window ceiling: one lane of this box paused, the head taken at once (gap skipped)" || fail "7 p1: $(cat "$T/rc") $(cat "$T/pcalls" "$T/out" 2>/dev/null)"
ptake "$(prow a1111111 1)" "the fleet load target says hold (load 9.1)" SPAWN_PREEMPT=live
[[ "$(cat "$T/rc")" == 1 && "$(grep -c . "$T/pcalls")" == 1 ]] && grep -q "already paused a lane at .*; at most one pause per ask" "$T/out" &&
  pass "7 the same ask again on a load hold: no second lane" || fail "7 one per ask: $(cat "$T/pcalls" "$T/out")"
printf 'a1111111\t%s\n' "$(( $(date +%s) - 3 * 3600 ))" >"$T/asks/.place.preempt"
ptake "$(prow a1111111 1)" "$CEIL" SPAWN_PREEMPT=live
[[ "$(cat "$T/rc")" == 1 && "$(grep -c . "$T/pcalls")" == 1 ]] &&
  pass "7 the same ask 3 h after its pause: still no second lane (one per ask, not a time gap)" || fail "7 one per ask, 3 h: $(cat "$T/pcalls" "$T/out")"
pre7; ptake "$(prow c2222222 3 ci)" "the fleet load target says hold (load 9.1)" SPAWN_PREEMPT=live
[[ "$(cat "$T/rc")" == 0 && "$(cat "$T/taken")" == c2222222 ]] && pass "7 a ci row counts as priority 1 on a load hold" || fail "7 ci: $(cat "$T/out")"
pre7; ptake "$(prow b3333333 2)" "$CEIL"
[[ "$(cat "$T/rc")" == 1 && ! -e "$T/pcalls" ]] && pass "7 a priority 2 head pauses nothing" || fail "7 p2: $(cat "$T/pcalls" 2>/dev/null)"
pre7; ptake "$(prow a1111111 1)" "the last placement started under 3 min ago (the floor)"
[[ "$(cat "$T/rc")" == 1 && ! -e "$T/pcalls" ]] && pass "7 the gap is no capacity hold: nothing paused" || fail "7 gap: $(cat "$T/pcalls" 2>/dev/null)"
pre7; ptake "$(prow a1111111 1)" "$CEIL"
[[ "$(cat "$T/rc")" == 1 && "$(cat "$T/pcalls")" == *"dry=1" && ! -e "$T/taken" ]] && grep -q "ask a1111111 would pause w5@boxa (priority 5, worker, idle, age 1s) (SPAWN_PREEMPT=dry: nothing paused)" "$T/out" && pass "7 the default (SPAWN_PREEMPT unset) is dry until B16c: the tick names the victim (DRY_RUN=1), nothing taken" || fail "7 dry: $(cat "$T/pcalls" "$T/out" 2>/dev/null)"
pre7; ptake "$(prow a1111111 1)" "$CEIL" SPAWN_PREEMPT=off
[[ "$(cat "$T/rc")" == 1 && ! -e "$T/pcalls" ]] && pass "7 SPAWN_PREEMPT=off: nothing" || fail "7 off"

# 8. a resumed lane is immune for SPAWN_PREEMPT_COOLDOWN_MIN (5; spec 150 3.4.1)
reset; hb w5 idle; hb w4 idle; mkdir -p "$T/spool/w5/lifetime"; touch "$T/spool/w5/lifetime/resumed"
lanes "$(lane w5 5)" "$(lane w4 4)"
run; [[ "$(victim)" == w4@boxa ]] && pass "8 w5 resumed just now is immune: w4 is picked" || fail "8 immune: $(cat "$T/out")"
touch -d "@$(( $(date +%s) - 6 * 60 ))" "$T/spool/w5/lifetime/resumed"
run; [[ "$(victim)" == w5@boxa ]] && pass "8 CONTROL w5 resumed 6 min ago: picked again" || fail "8 not immune: $(cat "$T/out")"
lanes "$(lane w5 5)"; touch "$T/spool/w5/lifetime/resumed"
run; [[ -z "$(victim)" ]] && grep -q "1 resumed 0 min ago (immune for 5 min)" "$T/out" && pass "8 the INFO line names the immunity" || fail "8 why: $(cat "$T/out")"
# a gate that starts during the wip push (after the grace) calls the pause off (R7 c-286 N2)
reset6; wt w5; hb w5 idle; echo w5 >"$T/gate-push"
lanes "$(lane w5 5)"
run DRY_RUN=0
[[ ! -e "$T/spool/w5/lifetime/paused.json" && ! -e "$T/closed" ]] && grep -q '^w5|note|\*\*Pause called off:\*\* you started a push or gate' "$T/sent" &&
  grep -q "started during the wip push" "$T/out" && ! grep -q "^preempt-paused" "$T/out" &&
  pass "8 a gate started during the wip push: no paused.json, the window stays, w5 told" || fail "8 gate in push: $(cat "$T/out") $(cat "$T/sent" 2>/dev/null)"

echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
