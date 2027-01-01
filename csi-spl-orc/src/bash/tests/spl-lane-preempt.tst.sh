#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 150 row B16a (section 3.4.1 "Priority-1 preemption", case
#          C413; owner HUM-10 t1 45c362c9 msg 1eeb0f9a, poll 5c77d515 A; poll
#          42eb27c6 Q8 = A, msg 9b05df65; t1 2bd9d9df msg 98ac9978 "even
#          pauses prio 2,3,4,5 lanes", SPL-9584). do_spl_lane_preempt, the
#          dry run:
#   1. order (SPL-9674, owner msgs 0fdfadef, a7adc444; it ends Q8 = A): 5 ->
#      4 -> 3 -> 2, a priority 5 review seat before a priority 3 coding lane;
#      a worker before a review seat only within one priority. Priority 2
#      (SPL-9584): only priority 2 lanes run, the youngest idle one is
#      picked; a priority 3 lane goes before a priority 2 one; a priority 1
#      lane is never picked (the control)
#   2. protected, never picked: priority 1, a role seat, a human hold,
#      a lane mid-push or gate, an ACCEPTED lane, a lane of another box, a
#      queued or paused row
#   3. ties: an idle pane before a busy one, then the youngest; with no box
#      the box with the higher load first; PREEMPT_BOX keeps to that box
#   4. none eligible: INFO "no eligible prio 2..5 victim" and ONE blocker to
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
#      ONE lane of any box (DRY_RUN=0; a pinned head: of its box) and is taken
#      at once with SPAWN_PLACE_GAP_MIN=0; a priority 2 head and a gap hold
#      pause nothing; a second hold of the same ask inside the cooldown
#      pauses no second lane, nor hours later (at most ONE pause per ask,
#      spec 150 3.4.1; R7 c-286 W2); SPAWN_PREEMPT=dry (the default until
#      B16c) names the victim in the tick's output only (DRY_RUN=1, nothing
#      taken), =off does nothing
#   8. a resumed lane (lifetime/resumed younger than SPAWN_PREEMPT_COOLDOWN_MIN,
#      5) is immune, an older stamp is not; a gate that starts during the wip
#      push calls the pause off (no paused.json, no close; R7 c-286 N2)
#  10. SPL-9674 (owner HUM-10, t1 6d00fb7f, msg 5eeda7af): a running priority 5
#      lane a priority 1 row waits on (After: its key, its slug, or through a
#      chain) counts as priority 1: the priority 4 lane is named, the log says
#      why; its review lane too, another lane of the slug's issue not. Not
#      protected any more: no priority 1 row waits, the prerequisite landed,
#      only a priority 2 row waits. The queue not read: nothing is picked
#  11. SPL-9735: the pick covers every box. A 4 here, a 5 on another box: the 5
#      is named on the facts its own box sent; no answer yet: nothing is
#      paused, then the lane here; a hold, or no facts: never picked. The far
#      box pauses it (PREEMPT_LANE), only its own lane, only for a queued
#      priority 1 ask; one pause per ask on every box (the hub's claim); a
#      lane lowered to 5 before a 5 from the start; no ENV, no ASKS_BOX: runs
#  12. SPL-9736: a running ci lane (a repair of a red master; its fleet-lanes
#      row carries its issue's priority, 5 here) counts as priority 1 and is
#      never named: by the lifetime/class the placer wrote at its launch, or by
#      its brief's Class: ci line; the priority 3 lane is named. Only ci lanes
#      left: no victim, "priority 1" in the reason. CONTROL: the same lane with
#      no class is named first. RED on origin/master a8e642c29c: the ci lane is
#      named (lprio read only .priority). On another box (SPL-9735 + 9736): a
#      far lane whose facts say ci is never named, a far box with only ci
#      lanes gives no victim, and the box asked to pause its own ci lane
#      (PREEMPT_LANE) refuses it. CONTROL: the same far facts without ci: the
#      far 5 is named. The facts of a ci lane carry ci: true.
#  13. SPL-9747 (HUM-10, t1 159bec58 msg 99ff7e78, t1 d51bae23 msg f60f6faa):
#      no room on any box: 5, then 4, then 3, then 2, never 1 (guards). The
#      placer (spl_spawn_place_preempt) names nothing when the box pick names
#      a box with room ("room on <box>"), when it does not answer or a box sent
#      no load sample (one WARN), or on a load hold a pause cannot lift
#      (cordon, disk, recovering, weekly quota); it names a victim on a lane
#      cap hold, at its own ceiling with the other boxes held, and for a job
#      pinned to a full box whatever the other boxes say. RED on origin/master
#      2320262aec: the 9 cases that name nothing (the victim was named).
# RED controls: the picker with reviews last whatever their priority
# (origin/master before SPL-9674) fails case 1; the picker at lprio >= 3 (origin/master before
# SPL-9584) fails the priority 2 cases of case 1; the pause without do_spl_lane_wip_push, or without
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
    WIPF="$PROJ_ROOT/src/bash/run/spl-lane-wip-push.func.sh" PREEMPT_CLOSE="$T/close.sh" PREEMPT_REMOTE="$T/remote.sh" SPAWN_PREEMPT_GRACE_SEC="${GRACE:-0}" PREEMPT_POLL_SEC=0 \
    WIP_NO_PUSH_FILE=/dev/null WIP_GIT_NAME=t WIP_GIT_EMAIL=t@example.com PREEMPT_RUN="$T/run.sh" SPAWN_PLACE_BRIEF_DIR="$T/briefs" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T/repo" \
    SPOOL_ASKS_DIR="$T/asks" SPAWN_AFTER_LANES_CMD=false SPAWN_PLACE_PAUSED_CMD="$T/paused.sh" bash -c '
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
    spl_asks_hub() { [[ "$1" == put ]] || return 0; [[ ! -e "$T/hub-down" ]] || return 1; local n=false; grep -qxF "$7" "$T/claims" 2>/dev/null || { n=true; echo "$7" >>"$T/claims"; }; echo "{\"created\":$n,\"asks\":[{}]}"; }
    spl_spawn_place_dispatch() { printf c-002@boxa; }
    spl_spawn_q_send() { printf "%s|%s|%s\n" "$2" "$3" "$5" >>"$T/sent"; }
    spl_spawn_q_rows() { [[ ! -e "$T/queue-down" ]] || return 1; [[ -s "$T/queue.json" ]] || { echo "[]"; return 0; }; sed "s/SELF/$(cat "$T/rask" 2>/dev/null)/g" "$T/queue.json"; }
    source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    spl_hub_operator_call() { printf "%s %s %s\n" "$1" "$2" "$3" >>"$T/ops"; SPL_HUB_OP_STATUS=200; SPL_HUB_OP_BODY="{}"; }
    do_spl_lane_preempt' >"$T/out" 2>&1
  echo $? >"$T/rc"
}
victim() { awk -F'\t' '$1 == "preempt-victim" { print $2 }' "$T/out" | cut -d' ' -f1; }
reset() { rm -rf "$T/spool"; mkdir -p "$T/spool/dispatch"; rm -f "$T/sent" "$T/gate" "$T/claims" "$T/far."*; }

# The other box: $T/far.facts and $T/far.pause are what it answers (section 11).
cat >"$T/remote.sh" <<'FAREOF'
#!/usr/bin/env bash
echo "$*" >>"$T/far.calls"
[[ ! -e "$T/far.old" ]] || { echo "spawn-remote: usage" >&2; exit 2; }  # a checkout with no --preempt
case "$1 ${6:-}" in "--preempt facts") echo "task facts" ;; "--preempt pause") echo "task pause" ;; *) cat "$T/far.$3" 2>/dev/null ;; esac
FAREOF
chmod +x "$T/remote.sh"; export T
far() { printf 'spawn-reply v1\nstatus: %s\n%s\n' "$2" "$3" >"$T/far.$1"; }

# 1. order
reset
for i in w5 w4 w3 r5 r4 r3; do hb "$i" idle; done
REV='{"issues":[{"key":"SPL-1","status":"wip","review":true}]}'
lanes "$(lane w3 3)" "$(lane r5 5 boxa 100 "$REV")" "$(lane w4 4)" "$(lane w5 5)" "$(lane r4-reviewer 4)" "$(lane r3 3 boxa 100 "$REV")"
hb r4-reviewer idle
run; [[ "$(victim)" == w5@boxa ]] && pass "1 the priority 5 worker first" || fail "1 w5: $(cat "$T/out")"
lanes "$(lane w3 3)" "$(lane r5 5 boxa 100 "$REV")" "$(lane w4 4)" "$(lane r4-reviewer 4)"
run; [[ "$(victim)" == r5@boxa ]] && pass "1 then the priority 5 review seat, before the priority 4 worker" || fail "1 w4: $(cat "$T/out")"
lanes "$(lane w3 3)" "$(lane r4-reviewer 4)" "$(lane w4 4)"
run; [[ "$(victim)" == w4@boxa ]] && pass "1 within one priority the worker before the review seat" || fail "1 w3: $(cat "$T/out")"
lanes "$(lane r3 3 boxa 100 "$REV")" "$(lane r4-reviewer 4)" "$(lane r5 5 boxa 100 "$REV")"
run; [[ "$(victim)" == r5@boxa ]] && grep -q "review seat" "$T/out" && pass "1 only review seats: the priority 5 one" || fail "1 r5: $(cat "$T/out")"
lanes "$(lane r3 3 boxa 100 "$REV")" "$(lane r4-reviewer 4)"
run; [[ "$(victim)" == r4-reviewer@boxa ]] && pass "1 a -reviewer slug is a review seat, 4 before 3" || fail "1 r4: $(cat "$T/out")"
lanes "$(lane n0 0 | jq -c 'del(.priority)')"; hb n0 idle
run; [[ "$(victim)" == n0@boxa ]] && grep -q "priority 3" "$T/out" && pass "1 a lane with no priority counts as 3" || fail "1 none: $(cat "$T/out")"
# Priority 2 (SPL-9584, owner t1 2bd9d9df msg 98ac9978).
hb q2 idle
lanes "$(lane q2 2)"
run; [[ "$(victim)" == q2@boxa ]] && grep -q "priority 2, worker" "$T/out" && pass "1 only a priority 2 lane runs, a priority 1 ask is held: that lane is the victim" || fail "1 p2 only: $(cat "$T/out")"
hb q2old idle; hb q2busy busy
lanes "$(lane q2old 2 boxa 900)" "$(lane q2busy 2 boxa 10)" "$(lane q2 2 boxa 100)"
run; [[ "$(victim)" == q2@boxa ]] && pass "1 only priority 2 lanes run: the youngest idle one is picked" || fail "1 p2 youngest idle: $(cat "$T/out")"
hb w3 idle
lanes "$(lane q2 2 boxa 1)" "$(lane w3 3 boxa 900)"
run; [[ "$(victim)" == w3@boxa ]] && pass "1 a priority 3 and a priority 2 lane run: the priority 3 lane is picked" || fail "1 p3 before p2: $(cat "$T/out")"
hb r2-reviewer idle
lanes "$(lane r2-reviewer 2)" "$(lane r5 5 boxa 100 "$REV")" "$(lane q2 2)"
run; [[ "$(victim)" == r5@boxa ]] && pass "1 a priority 5 review seat before a priority 2 worker" || fail "1 p2 worker: $(cat "$T/out")"
lanes "$(lane q2 2)" "$(lane r5 5 boxa 100 "$REV")" "$(lane w3 3)"
run; [[ "$(victim)" == r5@boxa ]] && pass "1 the owner's case: P2 worker, P5 review, P3 worker -> the P5" || fail "1 owner case: $(cat "$T/out")"
lanes "$(lane r2-reviewer 2)"
run; [[ "$(victim)" == r2-reviewer@boxa ]] && pass "1 a priority 2 review seat, last of all" || fail "1 r2: $(cat "$T/out")"
hb p1 idle
lanes "$(lane p1 1)"
run; [[ -z "$(victim)" ]] && grep -q "no eligible prio 2..5 victim" "$T/out" && grep -q "1 priority 1" "$T/out" && pass "1 control: a priority 1 lane is never picked" || fail "1 p1 control: $(cat "$T/out")"

# 2. protections
reset
for i in p1 rs hh gt ac qd; do hb "$i" idle; done
mkdir -p "$T/spool/ac/archive"; printf '{"v":1,"body":"ACCEPTED sha abc"}' >"$T/spool/ac/archive/m.json"
printf '%s\n' "$(( $(date +%s) + 3600 ))" >"$T/spool/hh/.human-hold"
echo gt >"$T/gate"; far facts ok "facts: {}"
lanes "$(lane p1 1)" "$(lane rs 5 boxa 100 '{"role_seat":true}')" "$(lane hh 5)" "$(lane gt 5)" "$(lane ac 5)" \
  "$(lane ob 5 boxb)" "$(lane qd 5 boxa 100 '{"state":"queued"}')"
run
if [[ -z "$(victim)" ]] && grep -q "INFO prio-1 preemption: no eligible prio 2..5 victim for ask 1a2b3c4d" "$T/out"; then
  pass "2 priority 1, a role seat, a human hold, a gate, ACCEPTED, another box, a queued row: none picked"
else fail "2 protected: $(cat "$T/out")"; fi
grep -q "1 human hold for 60 min" "$T/out" && grep -q "1 mid-push or gate: git push" "$T/out" && grep -q "1 ACCEPTED" "$T/out" &&
  grep -q "1 the facts of boxb were not read" "$T/out" && grep -q "1 role seat" "$T/out" && grep -q "1 priority 1" "$T/out" &&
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
far facts ok "facts: {}"
run PREEMPT_BOX=boxb; [[ -z "$(victim)" ]] && grep -q "1 the facts of boxb were not read" "$T/out" && pass "3 PREEMPT_BOX=boxb: boxb did not send its facts, nothing is picked" || fail "3 box b: $(cat "$T/out")"
run PREEMPT_BOX=boxa; [[ "$(victim)" == c5@boxa ]] && pass "3 PREEMPT_BOX=boxa keeps to boxa" || fail "3 box a: $(cat "$T/out")"
# the global load tie-break, through the picker with both boxes' facts
F='{"c5@boxa":{"protect":"","idle":true},"d5@boxb":{"protect":"","idle":true}}'
got="$(PREEMPT_FUNC="$PREEMPT_FUNC" bash -c 'source "$PREEMPT_FUNC"; spl_lane_preempt_pick "$1" "$2" "" "$3"' _ "$(jq -c .lanes "$T/lanes.json")" "$F" '{"boxa":10,"boxb":40}' | cut -d' ' -f1)"
[[ "$got" == d5@boxb ]] && pass "3 global hold: the box with the higher load first" || fail "3 load: $got"
got="$(PREEMPT_FUNC="$PREEMPT_FUNC" bash -c 'source "$PREEMPT_FUNC"; spl_lane_preempt_pick "$1" "$2" "" "$3"' _ "$(jq -c .lanes "$T/lanes.json")" "$F" '{"boxa":90,"boxb":40}' | cut -d' ' -f1)"
[[ "$got" == c5@boxa ]] && pass "3 global hold: load decides, not the order" || fail "3 load 2: $got"

# 5. refusals
run DRY_RUN=2; [[ "$(cat "$T/rc")" != 0 ]] && grep -q "FATAL DRY_RUN must be 0 or 1" "$T/out" && [[ -z "$(victim)" ]] &&
  pass "5 a bad DRY_RUN is refused" || fail "5 dry: $(cat "$T/rc") $(cat "$T/out")"
ASK='x;rm' run; [[ "$(cat "$T/rc")" != 0 ]] && grep -q "FATAL PREEMPT_ASK" "$T/out" && pass "5 a bad PREEMPT_ASK is refused" || fail "5 ask: $(cat "$T/out")"

# 6. the live pause (row B16b, case C414a), on a sandbox origin
# The ./run of do_spl_ask_put and do_spl_spawn_enqueue (row B16c): logs the
# action and its env; $T/run-fail.<action> makes it refuse.
cat >"$T/run.sh" <<'RUNEOF'
#!/usr/bin/env bash
printf '%s ASK_ID=%s ASK_FROM=%s ASK_TOPIC=%s ASK_DISCUSSION=%s SPAWN_CLASS=%s SPAWN_PLACE=%s\n' "$2" "${ASK_ID:-}" "${ASK_FROM:-}" \
  "${ASK_TOPIC:-}" "${ASK_DISCUSSION:-}" "${SPAWN_CLASS:-}" "${SPAWN_PLACE:-}" >>"$T/runs"
printf '%s' "${ASK_ID:-}" >"$T/rask"
[[ ! -e "$T/run-fail.$2" ]] || { echo "FATAL $2 refused by the test"; exit 1; }
[[ ! -e "$T/run-parked.$2" ]] || sed "s/RASK/${ASK_ID:0:8}/" "$T/run-parked.$2"
RUNEOF
chmod +x "$T/run.sh"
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
reset6() { reset; rm -rf "$T/wt" "$T/closed" "$T/issue" "$T"/gc.* "$T/gate-late" "$T"/gp.* "$T/gate-push" "$T/runs" "$T/rask" "$T/ops" "$T/queue.json" "$T/briefs" "$T"/run-fail.* "$T"/run-parked.*; gq -C "$T/repo" worktree prune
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
[[ -f "$P" ]] && jq -e --arg wt "$T/wt/w5" --arg r "$(cat "$T/rask" 2>/dev/null)" '.preempted_by_ask == "1a2b3c4d" and .preempted_by_topic == "feedbeef-0000" and .original_priority == 5
  and .original_issue == "SPL-11" and .branch == "w5-x" and .wip_ref == "refs/heads/wip/w5-x" and .worktree == $wt
  and .session_id == "s-123" and .vendor == "claude" and .box == "boxa" and .resume_ask_id == $r and ($r | length) == 36 and (.paused_at | length) == 20' "$P" >/dev/null &&
  pass "6 paused.json holds the ask, topic, priority, issue, worktree, branch, wip ref, session, vendor, box, resume ask (B16c)" || fail "6 paused.json: $(cat "$P" 2>/dev/null)"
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
reset6; hb p1 idle; lanes "$(lane p1 1)"
run DRY_RUN=0; [[ "$(cat "$T/rc")" == 2 ]] && grep -q "no eligible prio 2..5 victim" "$T/out" && pass "6 no victim under DRY_RUN=0: rc 2" || fail "6 none: $(cat "$T/rc") $(cat "$T/out")"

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
    do_spl_lane_preempt() { echo "ask=$PREEMPT_ASK box=${PREEMPT_BOX:-any} topic=$PREEMPT_TOPIC dry=$DRY_RUN" >>"$T/pcalls"; [[ "$DRY_RUN" == 0 ]] && printf "preempt-paused\tw5@boxa (priority 5, worker, idle, age 1s)\n" || printf "preempt-victim\tw5@boxa (priority 5, worker, idle, age 1s)\n"; return 0; }
    spl_spawn_place_no_room() { [[ "${SPAWN_PLACE_GAP_MIN:-10}" == 0 ]] && return 1; printf "the last placement started under 10 min ago"; return 0; }
    spl_spawn_place_band() { printf "%s" "$1"; }
    spl_spawn_place_take_next() { jq -r .ask_id <<<"$2" >>"$T/taken"; }
    spl_spawn_place_preempt_take c-002@boxa "$1" "[$1]" "$2"' _ "$h" "$w" >"$T/out" 2>&1
  echo $? >"$T/rc"
}
# The box pick the placer reads (SPL-9747): $T/pick.out; by default every box
# is at its lane cap, so no box has room and a pause may be named.
LANECAP='pick=hold reason=every box with a sample is at its per-core lane cap (boxa 8/8, boxb 8/8; lanes_per_core 1): queue the lane, spawn nothing'
pickout() { printf '%s\n' "$@" >"$T/pick.out"; }
pickout "BOX boxa  load5 9" "BOX boxb  load5 9" "$LANECAP"
export SPAWN_PLACE_PICK_CMD="cat $T/pick.out"
pre7() { rm -f "$T/pcalls" "$T/taken" "$T/asks/.place.preempt"; }
CEIL="agent windows 40 >= the ceiling 40"
pre7; ptake "$(prow a1111111 1)" "$CEIL" SPAWN_PREEMPT=live
[[ "$(cat "$T/rc")" == 0 && "$(cat "$T/pcalls")" == "ask=a1111111 box=any topic=feedbeef-1 dry=0" && "$(cat "$T/taken")" == a1111111 ]] &&
  pass "7 a priority 1 head on the window ceiling: one lane of any box paused, the head taken at once (gap skipped)" || fail "7 p1: $(cat "$T/rc") $(cat "$T/pcalls" "$T/out" 2>/dev/null)"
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
[[ "$(cat "$T/rc")" == 1 && "$(cat "$T/pcalls")" == *"dry=1" && ! -e "$T/taken" ]] && grep -q "ask a1111111 would pause w5@boxa (priority 5, worker, idle, age 1s) (SPAWN_PREEMPT=dry: nothing paused)" "$T/out" && pass "7 the default (SPAWN_PREEMPT unset) is dry until the owner turns it live: the tick names the victim (DRY_RUN=1), nothing taken" || fail "7 dry: $(cat "$T/pcalls" "$T/out" 2>/dev/null)"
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

# 9. row B16c, case C414b (Q7 = A): the resume
# 9a. the pause queues the resume ask: brief, ask, queue row, paused.json, notes
reset6; wt w5; hb w5 idle
printf '{"state":"idle","session":"s-9"}' >"$T/spool/w5/heartbeat.json"
printf '# Lane brief: w5 work\nClass: bug\nKind: complex_coding\nIssue: SPL-11\nAfter: SPL-9\nAgent-Id: w5\n\n## Do\nthe work of w5\n' >"$T/spool/w5/brief.md"
TOPIC9=45c362c9-1d33-40c3-974d-7bf630dd9b40
lanes "$(lane w5 5 boxa 100 "$ISS")"
printf '[{"ask_id":"x2222222-0000-4000-8000-000000000000","state":"queued","priority":2,"position":1},
 {"ask_id":"a5555555-0000-4000-8000-000000000000","state":"queued","priority":5,"position":2},
 {"ask_id":"b5555555-0000-4000-8000-000000000000","state":"queued","priority":5,"position":3},
 {"ask_id":"SELF","state":"queued","priority":5,"position":4}]' >"$T/queue.json"
run DRY_RUN=0
R="$(cat "$T/rask" 2>/dev/null)"; B="$(ls "$T/briefs"/resume-lane-w5-*.md 2>/dev/null | sed -n 1p)"
grep -q "^do_spl_ask_put ASK_ID=$R ASK_FROM=c-002@boxa ASK_TOPIC=$TOPIC9 ASK_DISCUSSION=$TOPIC9 " "$T/runs" 2>/dev/null &&
  grep -q "^do_spl_spawn_enqueue ASK_ID=$R .* ASK_DISCUSSION=$TOPIC9 SPAWN_CLASS=bug SPAWN_PLACE=claude:resume-lane-w5-[0-9]\{14\}$" "$T/runs" &&
  pass "9a the pause puts the resume ask on the lane's discussion, class bug (its brief) and vendor claude" || fail "9a ask: $(cat "$T/runs" 2>/dev/null) $(cat "$T/out")"
[[ -n "$B" ]] && grep -qx 'Resume-Lane: w5' "$B" && grep -qx 'Issue: SPL-11' "$B" && grep -qx "Ask-Topic: $TOPIC9" "$B" && grep -qx 'WIP: refs/heads/wip/w5-x' "$B" &&
  grep -qx 'the work of w5' "$B" && grep -qx 'Kind: complex_coding' "$B" && ! grep -qE '^(After|Agent-Id): ' "$B" && [[ "$(grep -c '^Issue:' "$B")" == 1 ]] &&
  pass "9a its brief: Resume-Lane: w5, the issue, topic and wip ref, then w5's brief without its After:, Agent-Id: and Issue: lines" || fail "9a brief: $(cat "$B" 2>/dev/null)"
jq -e --arg r "$R" '.resume_ask_id == $r and (.resume_place | startswith("claude:resume-lane-w5-"))' "$T/spool/w5/lifetime/paused.json" >/dev/null &&
  grep -q "^c-002@boxa|note|.*Resume ask: ${R:0:8} (Resume-Lane: w5, at the front of priority 5" "$T/sent" &&
  jq -e -s --arg r "$R" '.[0].resume_ask == $r' "$T/spool/dispatch/queue-events.jsonl" >/dev/null &&
  pass "9a paused.json, the holder's note and queue.lane_preempted name the resume ask" || fail "9a told: $(cat "$T/sent")"
# 9b. the front of its tier: directly above the first other priority 5 row
grep -qxF "PUT /v1/operator/fleet-asks/$R/position?fleet=main {\"before\":\"x2222222-0000-4000-8000-000000000000\",\"after\":\"a5555555-0000-4000-8000-000000000000\"}" "$T/ops" 2>/dev/null &&
  [[ "$(grep -c . "$T/ops")" == 1 ]] && grep -q "standing owner msg 9b05df65" "$T/out" &&
  pass "9b the resume ask goes to the FRONT of priority 5 (before the older a5, after the priority 2 row), citing 9b05df65" || fail "9b front: $(cat "$T/ops" 2>/dev/null) $(cat "$T/out")"
# a priority the hub put lower is set to the lane's first; no peer at 5: no move
front() {  # QUEUE-JSON [P] -> $T/ops of spl_lane_preempt_resume_front R P (5)
  printf '%s' "$1" >"$T/queue.json"; rm -f "$T/ops"; printf 'r0000000-0000-4000-8000-000000000000' >"$T/rask"
  T="$T" PREEMPT_FUNC="$PREEMPT_FUNC" bash -c 'do_log() { printf "%s\n" "$*"; }; source "$PREEMPT_FUNC"
    spl_spawn_q_rows() { sed "s/SELF/$(cat "$T/rask")/g" "$T/queue.json"; }
    spl_hub_operator_call() { printf "%s %s %s\n" "$1" "$2" "$3" >>"$T/ops"; SPL_HUB_OP_STATUS=200; }
    spl_lane_preempt_resume_front r0000000-0000-4000-8000-000000000000 "$1"' _ "${2:-5}" >"$T/out" 2>&1
}
front '[{"ask_id":"x2","state":"queued","priority":2,"position":1},{"ask_id":"c4","state":"queued","priority":4,"position":2},{"ask_id":"SELF","state":"queued","priority":5,"position":3}]'
[[ ! -e "$T/ops" ]] && grep -q "already first of priority 5" "$T/out" &&
  pass "9b no other priority 5 row: no move (never under a P+1 row, which would take its priority)" || fail "9b no peer: $(cat "$T/ops" 2>/dev/null)"
front '[{"ask_id":"SELF","state":"queued","priority":3,"position":1},{"ask_id":"a5","state":"queued","priority":5,"position":2}]'
[[ "$(sed -n 1p "$T/ops")" == "PUT /v1/operator/fleet-asks/r0000000-0000-4000-8000-000000000000/priority?fleet=main {\"priority\":5}" ]] &&
  pass "9b the ask's priority is set to the lane's (5) first" || fail "9b prio: $(cat "$T/ops" 2>/dev/null)"
front '[{"ask_id":"x2","state":"queued","priority":2,"position":1},{"ask_id":"SELF","state":"queued","priority":5,"position":2},{"ask_id":"a5","state":"queued","priority":5,"position":3}]'
[[ ! -e "$T/ops" ]] && pass "9b already first of its tier: no move" || fail "9b first: $(cat "$T/ops")"
front '[{"ask_id":"d5","state":"queued","priority":5,"position":1},{"ask_id":"SELF","state":"queued","priority":4,"position":2}]' 4
[[ ! -e "$T/ops" ]] && pass "9b a priority 4 resume ask is never moved under a priority 5 row (it would take priority 5)" || fail "9b demote: $(cat "$T/ops")"
# a refused enqueue: the pause stands, the holder gets a blocker naming the hand restore
reset6; wt w5; hb w5 idle; touch "$T/run-fail.do_spl_spawn_enqueue"
lanes "$(lane w5 5 boxa 100 "$ISS")"
run DRY_RUN=0
[[ -f "$T/spool/w5/lifetime/paused.json" ]] && jq -e '.resume_ask_id == null' "$T/spool/w5/lifetime/paused.json" >/dev/null &&
  grep -q '^c-002@boxa|blocker|\*\*SPAWN QUEUE: the resume ask of paused lane w5 was NOT queued\*\*.*do_spl_spawn_enqueue refused: FATAL.*RESUME_LANE=w5 DRY_RUN=0 ./run -a do_spl_lane_resume' "$T/sent" &&
  grep -q "Resume ask: NOT queued" "$T/sent" && pass "9a a refused enqueue: the pause stands, one blocker names the hand restore" || fail "9a refused: $(cat "$T/sent")"

# SPL-9351: the hub parked the resume ask: told as PARKED, kept in paused.json, not moved
source "$TEST_DIR/parked-line.inc.sh"
W9="its discussion $TOPIC9 is archived: parked until it is unarchived"
for m in compact full; do
  reset6; wt w5; hb w5 idle; lanes "$(lane w5 5 boxa 100 "$ISS")"
  printf '[{"ask_id":"a5555555-0000-4000-8000-000000000000","state":"queued","priority":5,"position":1}]' >"$T/queue.json"
  parked_line RASK "$W9" claude:resume-lane-w5-1 "$m" >"$T/run-parked.do_spl_spawn_enqueue"
  run DRY_RUN=0; R="$(cat "$T/rask" 2>/dev/null)"
  grep -qF "Resume ask: $R (Resume-Lane: w5; row B16c) is PARKED, not queued: $W9. w5 comes back only after" "$T/sent" && ! grep -q "at the front of priority" "$T/sent" &&
    grep -qF "resume ask ${R:0:8} of w5 (claude:resume-lane-w5-" "$T/out" && ! grep -q "resume ask ${R:0:8} queued" "$T/out" && [[ ! -e "$T/ops" ]] &&
    jq -e --arg r "$R" '.resume_ask_id == $r' "$T/spool/w5/lifetime/paused.json" >/dev/null &&
    pass "9a a resume ask the hub parked ($m log): PARKED with the reason, its id in paused.json, no move" || fail "9a parked $m: $(cat "$T/sent" "$T/out")"
done

# 9c. the placer: logged review seat -> Resume-Lane: -> class-band peers (Q11 = B / Q13 = A)
PLACE_FUNC="$PROJ_ROOT/src/bash/run/spl-spawn-place.func.sh"
prow9() {  # ID PRIO CLASS POS [extra json]
  jq -n -c --arg i "$1" --argjson p "$2" --arg c "$3" --argjson n "$4" --argjson x "${5:-{\}}" \
    '{ask_id: $i, state: "queued", class: $c, priority: $p, position: $n, placement: "claude:s-\($i)", _l: true, _k: false, _r: false} + $x'
}
band() {  # HEAD-ID ROWS... -> the picked ask_id
  local h="$1"; shift
  local rows; rows="$(printf '%s\n' "$@" | jq -s -c .)"
  env SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$T/asks" ASKS_BOX=boxa PROJ_PATH="$PROJ_ROOT" APP_PATH="$T/none" T="$T" PLACE_FUNC="$PLACE_FUNC" \
    SPL_SPAWN_REVIEW_SEAT_GO=994f2257-8ad1-4010-88c8-4f0a16230937 SPAWN_PLACE_SHARE='{"by":{"bug":{"pct":0,"lo":10,"hi":40},"feature":{"pct":0,"lo":10,"hi":40},"refactor":{"pct":0,"lo":10,"hi":40}}}' bash -c '
    do_log() { :; }
    source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    source "$PLACE_FUNC"
    spl_spawn_place_bypass_note() { :; }
    spl_spawn_place_band "$(jq -c --arg h "$1" "first(.[] | select(.ask_id == \$h))" <<<"$2")" "$2" | jq -r .ask_id' _ "$h" "$rows" 2>/dev/null
}
rm -rf "$T/asks"; mkdir -p "$T/asks"
RSM='{"_r":true}'
got="$(band b4 "$(prow9 b4 4 bug 1)" "$(prow9 f4 4 feature 2)" "$(prow9 r4 4 feature 3 "$RSM")")"
[[ "$got" == r4 ]] && pass "9c a priority 4 Resume-Lane: row goes ahead of its tier's class-band peers" || fail "9c resume first: '$got'"
printf '2026-12-18T00:00:00Z\tv4\t994f2257-8ad1-4010-88c8-4f0a16230937\tc-002@boxa\tseat\n' >"$T/asks/bypass.tsv"
got="$(band b4 "$(prow9 b4 4 bug 1)" "$(prow9 r4 4 feature 2 "$RSM")" "$(prow9 v4 4 feature 3 '{"placement":"agy:s-v4-reviewer"}')")"
[[ "$got" == v4 ]] && pass "9c a logged review seat of the tier goes ahead of the Resume-Lane: row (Q11 = B)" || fail "9c seat first: '$got'"
rm -f "$T/asks/bypass.tsv"
got="$(band c3 "$(prow9 c3 3 bug 1)" "$(prow9 r4 4 feature 2 "$RSM")")"
[[ "$got" == c3 ]] && pass "9c a priority 4 Resume-Lane: row never jumps a priority 3 head" || fail "9c tier: '$got'"
got="$(band b4 "$(prow9 b4 4 bug 1)" "$(prow9 r4 4 feature 2 '{"_r":true,"_l":false}')")"
[[ "$got" != r4 ]] && pass "9c a Resume-Lane: row this box cannot launch is not picked" || fail "9c _l: '$got'"
# the barrier: a prio 4 resume waits behind a queued prio 3, a prio 5 review seat behind a queued prio 4 resume (SPL-9674, Q13 = A)
held9() {  # ALL-ROWS EXEMPT ROW -> true|false
  env PLACE_FUNC="$PLACE_FUNC" SPOOL_ROOT="$T/spool" bash -c 'source "$PLACE_FUNC"
    b="$(spl_spawn_place_barrier "$1" "$2")"; jq -r --argjson b "$b" "$(spl_spawn_place_held_jq) held(\$b)" <<<"$3"' _ "$1" "$2" "$3"
}
ALL="[$(prow9 c3 3 bug 1),$(prow9 r4 4 feature 2 "$RSM")]"
[[ "$(held9 "$ALL" '[]' "$(prow9 r4 4 feature 2 "$RSM")")" == true ]] && pass "9c a priority 4 resume ask waits while a priority 3 ask is queued (Q9 = B)" || fail "9c barrier 3"
[[ "$(held9 "$ALL" '["c3"]' "$(prow9 r4 4 feature 2 "$RSM")")" == false ]] && pass "9c ... and starts once that ask is past its grace (Q10 = C / Q12 = C exempt)" || fail "9c grace"
ALL="[$(prow9 r4 4 feature 1 "$RSM"),$(prow9 v5 5 feature 2 '{"placement":"agy:s-v5-reviewer"}')]"
[[ "$(held9 "$ALL" '[]' "$(prow9 v5 5 feature 2 '{"placement":"agy:s-v5-reviewer"}')")" == true ]] && pass "9c a priority 5 review seat waits behind a queued priority 4 Resume-Lane: ask (SPL-9674, owner msg a7adc444)" || fail "9c Q13"
ALL="[$(prow9 r4 4 feature 1 "$RSM"),$(prow9 v5 5 feature 2 '{"placement":"agy:s-v5-feature"}')]"
[[ "$(held9 "$ALL" '[]' "$(prow9 v5 5 feature 2 '{"placement":"agy:s-v5-feature"}')")" == true ]] && pass "9c CONTROL a priority 5 author row still waits behind a queued priority 4 Resume-Lane: ask (Q9 = B)" || fail "9c Q9 author"
# the mark: a brief with a Resume-Lane: line is _r
mkdir -p "$T/spool/dispatch/briefs"; printf 'Resume-Lane: c-123\n' >"$T/spool/dispatch/briefs/s-r1.md"; printf 'Issue: SPL-1\n' >"$T/spool/dispatch/briefs/s-n1.md"
got="$(env SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$T/asks" ASKS_BOX=boxa PROJ_PATH="$PROJ_ROOT" PLACE_FUNC="$PLACE_FUNC" bash -c 'do_log() { :; }
  source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"; source "$PLACE_FUNC"
  spl_spawn_place_mark "[{\"ask_id\":\"r1\",\"state\":\"queued\",\"placement\":\"claude:s-r1\"},{\"ask_id\":\"n1\",\"state\":\"queued\",\"placement\":\"claude:s-n1\"}]" | jq -r "map(\"\(.ask_id)=\(._r)\") | join(\" \")"' 2>/dev/null)"
[[ "$got" == "r1=true n1=false" ]] && pass "9c the placer marks a Resume-Lane: brief's row _r" || fail "9c mark: '$got'"

# 9d. do_spl_lane_resume: A restores in the worktree, B falls back to a fresh lane
RESUME_FUNC="$PROJ_ROOT/src/bash/run/spl-lane-resume.func.sh"
pj9() {  # write c-905's paused.json, worktree $T/wt9
  mkdir -p "$T/spool/c-905/lifetime" "$T/wt9"; rm -f "$T/spool/c-905/lifetime"/paused.json* "$T/spool/c-905/lifetime/resumed"
  jq -n --arg wt "$T/wt9" '{paused_at: "2026-12-18T10:00:00Z", preempted_by_ask: "1a2b3c4d", original_priority: 4, original_issue: "SPL-11",
    worktree: $wt, branch: "c-905-x", wip_ref: "refs/heads/wip/c-905-x", session_id: "s-9", vendor: "claude", box: "boxa", resume_ask_id: "r9"}' >"$T/spool/c-905/lifetime/paused.json"
}
resume() {  # RESTORE-OUTPUT [VAR=val...]
  local o="$1"; shift
  rm -f "$T/sent" "$T/issue" "$T/spool/dispatch/queue-events.jsonl" "$T/pj-at-restore"
  printf '#!/usr/bin/env bash\n[[ -e "%s/spool/$1/lifetime/paused.json" ]] && echo present >"%s/pj-at-restore"\nprintf "%%s\\n" "%s"\n' "$T" "$T" "$o" >"$T/restore.sh"; chmod +x "$T/restore.sh"
  env DRY_RUN=0 "$@" SPOOL_ROOT="$T/spool" ASKS_BOX=boxa RESUME_FUNC="$RESUME_FUNC" PREEMPT_FUNC="$PREEMPT_FUNC" T="$T" RESUME_RESTORE_CMD="$T/restore.sh" bash -c '
    do_log() { printf "%s\n" "$*" >&2; }
    source "$PREEMPT_FUNC"; source "$RESUME_FUNC"
    spl_lane_preempt_issue() { printf "%s|%s\n" "$1" "$2" >>"$T/issue"; }
    spl_spawn_place_dispatch() { printf c-002@boxa; }
    spl_spawn_q_send() { printf "%s|%s|%s\n" "$2" "$3" "$5" >>"$T/sent"; }
    do_spl_lane_resume' >"$T/out" 2>"$T/err"
  echo $? >"$T/rc"
}
pj9; resume 'STARTED c-905: claude session s-9 in /x [%42]' RESUME_LANE=c-905
L="$T/spool/c-905/lifetime"
[[ "$(cat "$T/rc")" == 0 && "$(cat "$T/out")" == "c-905 %42" && ! -e "$T/pj-at-restore" ]] &&
  pass "9d A: c-905 restored in its worktree (restore-<vendor>.sh by id), '<id> <pane>' printed, paused.json aside before the restore" || fail "9d A: $(cat "$T/rc") $(cat "$T/out" "$T/err")"
[[ ! -e "$L/paused.json" && ! -e "$L/paused.json.resuming" ]] && ls "$L"/paused.json.*.A >/dev/null 2>&1 && [[ -e "$L/resumed" ]] &&
  pass "9d A: paused.json cleared (kept as paused.json.<ts>.A), lifetime/resumed touched (the cooldown)" || fail "9d A clear: $(ls "$L")"
grep -q '^c-905|note|\*\*RESUMED after the priority 1 pause:\*\*' "$T/sent" && grep -q '^c-002@boxa|note|\*\*Resumed c-905 (priority 4, SPL-11)\*\* in its own worktree' "$T/sent" &&
  grep -q '^SPL-11|\*\*Resumed c-905' "$T/issue" && jq -e -s '.[0].kind == "queue.lane_resumed" and .[0].lane == "c-905@boxa" and .[0].mode == "A" and .[0].priority == 4 and .[0].resume_ask == "r9"' "$T/spool/dispatch/queue-events.jsonl" >/dev/null &&
  pass "9d A: the lane, the holder and SPL-11 are told; queue.lane_resumed is logged" || fail "9d A told: $(cat "$T/sent" "$T/issue" 2>/dev/null)"
pj9; resume 'REFUSE  c-905: its session is unknown' RESUME_LANE=c-905
[[ "$(cat "$T/rc")" == 3 && ! -e "$L/paused.json" && ! -e "$L/paused.json.resuming" ]] && ls "$L"/paused.json.*.B >/dev/null 2>&1 &&
  grep -q '^c-002@boxa|note|\*\*Resumed c-905 (priority 4, SPL-11) as a fresh lane (handover Mode B)\*\*.*REFUSE c-905: its session is unknown.*refs/heads/wip/c-905-x' "$T/sent" &&
  ! grep -q '^c-905|' "$T/sent" && jq -e -s '.[0].mode == "B"' "$T/spool/dispatch/queue-events.jsonl" >/dev/null &&
  pass "9d B: a refused restore: rc 3 (a fresh lane from the wip ref), paused.json not left stale, the holder told why" || fail "9d B: $(cat "$T/rc") $(ls "$L") $(cat "$T/sent")"
pj9; rm -rf "$T/wt9"; resume 'STARTED c-905: never called [%1]' RESUME_LANE=c-905
[[ "$(cat "$T/rc")" == 3 ]] && grep -q "worktree '$T/wt9' is gone" "$T/sent" && pass "9d B: the worktree is gone: no restore, rc 3" || fail "9d gone: $(cat "$T/sent")"
rm -f "$L"/paused.json*; resume x RESUME_LANE=c-905
[[ "$(cat "$T/rc")" == 3 && ! -s "$T/sent" ]] && pass "9d no paused.json here: rc 3, nothing told" || fail "9d none: $(cat "$T/rc")"
pj9; printf 'Resume-Lane: c-905\n' >"$T/rb.md"; resume 'STARTED c-905: x [%42]' RESUME_BRIEF="$T/rb.md" DRY_RUN=1
[[ "$(cat "$T/rc")" == 0 && -e "$L/paused.json" && ! -s "$T/sent" ]] && grep -qP '^resume-mode\tc-905\tA$' "$T/out" &&
  pass "9d DRY_RUN=1 (the default) reads the id from the brief, plans A and changes nothing" || fail "9d dry: $(cat "$T/out")"

# 11. every box (SPL-9735).
sent_ago() { sed -i -E "s/^[0-9]+/$(( $(date +%s) - $2 ))/" "$T/spool/dispatch/.preempt/$1"; }
FREE5='facts: {"z5@boxb":{"protect":"","idle":true}}'
reset; hb x4 idle; lanes "$(lane x4 4)" "$(lane z5 5 boxb)"; far facts ok "$FREE5"
run; [[ "$(victim)" == z5@boxb ]] && pass "11 a 4 on boxa, a 5 on boxb: the 5 is named" || fail "11 far: $(cat "$T/out")"
reset; hb x4 idle; run
[[ -z "$(victim)" ]] && grep -q "waits for the facts of boxb" "$T/out" && [[ ! -s "$T/sent" ]] && pass "11 boxb has not answered yet: nothing is named, no blocker" || fail "11 wait: $(cat "$T/out")"
sent_ago facts.boxb 200; run; [[ "$(victim)" == x4@boxa ]] && pass "11 boxb never answers: its lane is not picked, the 4 is" || fail "11 unread: $(cat "$T/out")"
reset; hb x4 idle; far facts ok 'facts: {"z5@boxb":{"protect":"human hold for 9 min","idle":true},"x4@boxa":{"protect":"forged"}}'
run; [[ "$(victim)" == x4@boxa ]] && pass "11 a hold read on boxb protects its lane; boxb cannot speak for a lane of boxa" || fail "11 hold: $(cat "$T/out")"
reset; far facts ok "$FREE5"; far pause ok "paused: z5@boxb (priority 5)"; run DRY_RUN=0
grep -q "^preempt-paused	z5@boxb" "$T/out" && grep -q -- "--preempt --box boxb --wait 0 pause 1a2b3c4d z5" "$T/far.calls" && pass "11 live: boxb is asked to pause z5 and did" || fail "11 pause: $(cat "$T/out" "$T/far.calls")"
reset6; wt x4; hb x4 idle; far facts ok "$FREE5"; run DRY_RUN=0
[[ "$(cat "$T/rc")" == 3 && ! -e "$T/closed" ]] && pass "11 boxb pauses it now: this round pauses nothing else" || fail "11 pending: $(cat "$T/rc" "$T/out")"
sent_ago pause.1a2b3c4d 400; run DRY_RUN=0
grep -q "^preempt-paused	x4@boxa" "$T/out" && pass "11 boxb went away mid-pause: z5 counts as running, x4 is paused" || fail "11 gone: $(cat "$T/out")"
reset6; wt x4; hb x4 idle; far facts ok "$FREE5"; far pause refused "reason: a gate runs"; run DRY_RUN=0
grep -q "^preempt-paused	x4@boxa" "$T/out" && pass "11 boxb refuses: the next lane is paused" || fail "11 refused: $(cat "$T/out")"
# live, and boxb never answers: its lane keeps running, no pause is asked of it, the 4 here is paused.
# silent = the request left, nothing came back; old = its receiver does not know the request.
for how in silent old; do
  reset6; wt x4; hb x4 idle; [[ $how == silent ]] || touch "$T/far.old"
  run DRY_RUN=0; first="$(cat "$T/rc")$(cat "$T/closed" 2>/dev/null)"; sent_ago facts.boxb 200; run DRY_RUN=0
  [[ "$first" == 3 && "$(cat "$T/closed")" == "--agent x4" ]] && grep -q "^preempt-paused	x4@boxa" "$T/out" && ! grep -q "wait 0 pause" "$T/far.calls" &&
    pass "11 live, boxb never answers ($how): z5 keeps running, nothing asks to pause it; x4 is paused" || fail "11 never answers ($how): $first $(cat "$T/out" "$T/far.calls")"
done
# the far side: PREEMPT_LANE
AID=1a2b3c4d-0000-4000-8000-000000000001
p1row() { printf '[{"ask_id":"%s","state":"%s","priority":%s,"placement":"claude:p","position":1}]' "$AID" "$1" "$2" >"$T/queue.json"; }
reset6; wt x4; hb x4 idle; p1row queued 1
ASK=$AID run DRY_RUN=0 PREEMPT_LANE=z5; [[ "$(cat "$T/rc")" == 1 && ! -e "$T/closed" ]] && grep -q "z5 is no live lane of boxa" "$T/out" && pass "11 a lane of another box is refused" || fail "11 not mine: $(cat "$T/out")"
for q in "queued 2" "acked 1"; do p1row $q; ASK=$AID run DRY_RUN=0 PREEMPT_LANE=x4
  [[ "$(cat "$T/rc")" == 1 && ! -e "$T/closed" ]] && grep -q "is no queued priority 1 ask" "$T/out" && pass "11 an ask that is $q is refused" || fail "11 ask $q: $(cat "$T/out")"; done
p1row queued 1; ASK=$AID run DRY_RUN=0 PREEMPT_LANE=x4; grep -q "^preempt-paused	x4@boxa" "$T/out" && pass "11 its own lane for a queued priority 1 ask is paused" || fail "11 own: $(cat "$T/out")"
# one pause per ask, whichever box
reset6; wt x4; hb x4 idle; lanes "$(lane x4 4)"; run DRY_RUN=0; rm "$T/spool/x4/lifetime/paused.json" "$T/closed"; run DRY_RUN=0
[[ ! -e "$T/closed" && ! -e "$T/spool/x4/lifetime/paused.json" ]] && grep -q "^preempt-paused	no second lane" "$T/out" && pass "11 the ask's pause is on the hub already: no second lane on any box" || fail "11 claim: $(cat "$T/out")"
reset6; wt x4; hb x4 idle; touch "$T/hub-down"; run DRY_RUN=0; rm "$T/hub-down"
[[ ! -e "$T/closed" ]] && pass "11 the hub does not take the claim: nothing is paused" || fail "11 hub down: $(cat "$T/out")"
# lowered, ENV, ASKS_BOX
reset; hb a5 working; hb b5 idle; printf 'Priority: 1\n' >"$T/spool/a5/brief.md"; printf 'Priority: 5\n' >"$T/spool/b5/brief.md"
lanes "$(lane b5 5 boxa 10)" "$(lane a5 5 boxa 900)"; run; [[ "$(victim)" == a5@boxa ]] && pass "11 a lane lowered from 1 to 5 goes before a 5 from the start" || fail "11 lowered: $(cat "$T/out")"
got="$(env -u ENV LANE_ENV=dev PREEMPT_FUNC="$PREEMPT_FUNC" T="$T" SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=boxa PREEMPT_ASK=1a2b3c4d bash -uc 'do_log() { :; }; source "$PREEMPT_FUNC"
  spl_lane_preempt_lanes() { echo "env=$ENV box=$ASKS_BOX" >&2; return 1; }; do_spl_lane_preempt' 2>&1)"
[[ "$got" == "env=dev box=boxa" ]] && pass "11 no ENV and no ASKS_BOX (cron, a hand run): the fleet's env and this box" || fail "11 env: $got"
got="$(env -u GCP_ACCOUNT SPL_CNF=x PREEMPT_FUNC="$PREEMPT_FUNC" bash -uc 'do_log() { :; }; source "$PREEMPT_FUNC"; do_gcp_pin_account() { GCP_ACCOUNT=sa; }
  spl_hub_operator_call() { SPL_HUB_OP_STATUS="$([[ "${GCP_ACCOUNT:-}" == sa ]] && echo 200 || echo 401)"; }; spl_lane_preempt_op PUT /x "{}" && echo done')"
[[ "$got" == "done" ]] && pass "11 the resume ask's priority is set under a pinned account" || fail "11 account: $got"
got="$(env -u ENV -u PREEMPT_ASK SPOOL_ROOT="$T/spool" LANE_BOX=boxa PREEMPT_FACTS=b5 "$PROJ_ROOT/run" -a do_spl_lane_preempt 2>&1)"
grep -q '^preempt-facts	{"b5@boxa":{"protect":"","idle":true,"was":5' <<<"$got" && pass "11 the facts through the real ./run, with no ask, no ENV and no hub" || fail "11 ./run facts: $got"

# 10. a running lane a priority 1 row waits on
printf '#!/usr/bin/env bash\necho "{\\"lanes\\":[]}"\n' >"$T/paused.sh"; chmod +x "$T/paused.sh"
reset6; mkdir -p "$T/briefs"
q10() { jq -n -c --arg i "$1" --argjson p "$2" --arg s "$3" '{ask_id: $i, state: "queued", class: "bug", priority: $p, placement: "claude:\($s)", position: 1}'; }
b10() { printf '# Lane brief: %s\n%s\n' "$1" "${2:-}" >"$T/briefs/$1.md"; }
i10() { jq -n -c --arg k "$1" --argjson r "${2:-false}" '{issues: [{key: $k, status: "wip"} + (if $r then {review: true} else {} end)]}'; }
queue() { printf '%s\n' "$@" | jq -s -c . >"$T/queue.json"; }
for i in w5 w4 v5 s5; do hb "$i" idle; done
P1ASK=aaaa1111-0000-4000-8000-000000000001
b10 one "After: SPL-50"; queue "$(q10 $P1ASK 1 one)"
lanes "$(lane w5 5 boxa 100 "$(i10 SPL-50)")" "$(lane w4 4 boxa 100 "$(i10 SPL-40)")"
run; [[ "$(victim)" == w4@boxa ]] && pass "10 a priority 1 row waits on the running priority 5 lane's issue: the priority 4 lane is named" || fail "10 key: $(cat "$T/out")"
grep -qF "INFO prio-1 preemption: w5@boxa (priority 5) is protected, it counts as 1: priority 1 ask aaaa1111 waits on SPL-50" "$T/out" && pass "10 ... and the log says why" || fail "10 log: $(cat "$T/out")"
lanes "$(lane w5 5 boxa 100 "$(i10 SPL-50)")"
run; [[ -z "$(victim)" ]] && grep -q "no eligible prio 2..5 victim.*1 priority 1 ask aaaa1111 waits on it" "$T/out" && pass "10 only that lane runs: no victim, the reason named" || fail "10 none: $(cat "$T/out")"
lanes "$(lane v5 5 boxa 100 "$(i10 SPL-50 true)")" "$(lane w4 4)"
run; [[ "$(victim)" == w4@boxa ]] && pass "10 the review lane of that issue is protected too" || fail "10 review: $(cat "$T/out")"
b10 one "After: five"; b10 five "After: SPL-50"; queue "$(q10 $P1ASK 1 one)" "$(q10 bbbb1111 3 five)"
lanes "$(lane w5 5 boxa 100 "$(i10 SPL-50)")" "$(lane w4 4)"
run; [[ "$(victim)" == w4@boxa ]] && grep -q "priority 1 ask aaaa1111 waits on SPL-50" "$T/out" && pass "10 through a chain (1 -> a queued 3 -> the running 5)" || fail "10 chain: $(cat "$T/out")"
wt s5; gq -C "$T/wt/s5" branch -m s5-do-five; b10 do-five "Issue: SPL-60"; b10 one "After: do-five"; queue "$(q10 $P1ASK 1 one)"
lanes "$(lane s5 5 boxa 100 "$(i10 SPL-60)")" "$(lane w4 4)"
run; [[ "$(victim)" == w4@boxa ]] && pass "10 After: names the running lane's slug (its worktree branch)" || fail "10 slug: $(cat "$T/out")"
lanes "$(lane w5 5 boxa 100 "$(i10 SPL-60)")" "$(lane v5 5 boxa 1 "$(i10 SPL-60 true)")" "$(lane w4 4)"
run; [[ "$(victim)" == w5@boxa ]] && grep -q "v5@boxa (priority 5) is protected" "$T/out" && pass "10 ... the slug's review lane is protected, another author lane of the issue is not" || fail "10 slug rev: $(cat "$T/out")"
lanes "$(lane w5 5 boxa 100 "$(i10 SPL-50)")" "$(lane w4 4)"
b10 one "After: SPL-50"; queue "$(q10 $P1ASK 2 one)"
run; [[ "$(victim)" == w5@boxa ]] && pass "10 CONTROL a priority 2 row waits on it: not protected (not ordered)" || fail "10 p2: $(cat "$T/out")"
queue "$(q10 $P1ASK 1 one | jq -c '.state = "done"')"
run; [[ "$(victim)" == w5@boxa ]] && pass "10 CONTROL the priority 1 row is declined or placed: its own number counts again" || fail "10 done: $(cat "$T/out")"
queue "$(q10 $P1ASK 1 one)"; gq -C "$T/repo" checkout -q master; gq -C "$T/repo" commit --allow-empty -m "fix(orc, SPL-50): done"; gq -C "$T/repo" push origin HEAD:master; gq -C "$T/repo" fetch origin
run; [[ "$(victim)" == w5@boxa ]] && pass "10 CONTROL SPL-50 landed: the priority 5 lane is named again" || fail "10 landed: $(cat "$T/out")"
touch "$T/queue-down"; run; [[ -z "$(victim)" ]] && grep -q "WARN prio-1 preemption: the queue was not read" "$T/out" && pass "10 the queue is not read: nothing is picked" || fail "10 down: $(cat "$T/out")"; rm -f "$T/queue-down"

# 12. a ci lane counts as priority 1 (SPL-9736)
reset; rm -f "$T/queue.json"
for i in ci5 cb5 w3; do hb "$i" idle; done
mkdir -p "$T/spool/ci5/lifetime" "$T/spool/cb5/lifetime"
printf 'ci\n' >"$T/spool/ci5/lifetime/class"
printf '# Lane brief: fix the red master\n\nClass: ci\nPriority: 5\n' >"$T/spool/cb5/lifetime/brief.md"
lanes "$(lane ci5 5)" "$(lane w3 3)"
run; [[ "$(victim)" == w3@boxa ]] && pass "12 a ci lane (lifetime/class ci, row priority 5) is never named: the priority 3 lane is" || fail "12 class file: $(cat "$T/out")"
lanes "$(lane cb5 5)" "$(lane w3 3)"
run; [[ "$(victim)" == w3@boxa ]] && pass "12 a ci lane by its brief's Class: ci line is never named either" || fail "12 brief: $(cat "$T/out")"
lanes "$(lane ci5 5)" "$(lane cb5 5)"
run; [[ -z "$(victim)" ]] && grep -q "no eligible prio 2..5 victim.*2 priority 1" "$T/out" && pass "12 only ci lanes run: no victim, they count as priority 1" || fail "12 none: $(cat "$T/out")"
rm -f "$T/spool/ci5/lifetime/class"
lanes "$(lane ci5 5)" "$(lane w3 3)"
run; [[ "$(victim)" == ci5@boxa ]] && pass "12 CONTROL the same lane with no class: the priority 5 lane is named first" || fail "12 control: $(cat "$T/out")"


# 12. ... on another box: the class is read there and sent in its facts
reset; hb x4 idle; lanes "$(lane x4 4)" "$(lane z5 5 boxb)"; far facts ok 'facts: {"z5@boxb":{"protect":"","idle":true,"ci":true}}'
run; [[ "$(victim)" == x4@boxa ]] && pass "12 a lane of boxb whose facts say ci is never named: the 4 here is" || fail "12 far ci: $(cat "$T/out")"
lanes "$(lane z5 5 boxb)"
run; [[ -z "$(victim)" ]] && grep -q "no eligible prio 2..5 victim.*1 priority 1" "$T/out" && pass "12 only a ci lane on boxb: no victim, it counts as priority 1" || fail "12 far ci none: $(cat "$T/out")"
reset; hb x4 idle; lanes "$(lane x4 4)" "$(lane z5 5 boxb)"; far facts ok 'facts: {"z5@boxb":{"protect":"","idle":true,"ci":false}}'
run; [[ "$(victim)" == z5@boxb ]] && pass "12 CONTROL the same far facts without ci: the 5 of boxb is named" || fail "12 far control: $(cat "$T/out")"
reset; hb b5 idle; mkdir -p "$T/spool/b5/lifetime"; printf 'ci\n' >"$T/spool/b5/lifetime/class"
got="$(env -u ENV -u PREEMPT_ASK SPOOL_ROOT="$T/spool" LANE_BOX=boxa PREEMPT_FACTS=b5 "$PROJ_ROOT/run" -a do_spl_lane_preempt 2>&1)"
grep -q '^preempt-facts	{"b5@boxa":{.*"ci":true}}' <<<"$got" && pass "12 the facts a box sends for its ci lane carry ci: true" || fail "12 facts ci: $got"
reset6; wt x4; hb x4 idle; mkdir -p "$T/spool/x4/lifetime"; printf 'ci\n' >"$T/spool/x4/lifetime/class"; lanes "$(lane x4 4)"; p1row queued 1
ASK=$AID run DRY_RUN=0 PREEMPT_LANE=x4
[[ ! -e "$T/closed" && ! -e "$T/spool/x4/lifetime/paused.json" ]] && ! grep -q "^preempt-paused	x4" "$T/out" && pass "12 the box asked to pause its own ci lane refuses: it reads the class again" || fail "12 far own ci: $(cat "$T/out")"
rm -f "$T/spool/x4/lifetime/class"; ASK=$AID run DRY_RUN=0 PREEMPT_LANE=x4
grep -q "^preempt-paused	x4@boxa" "$T/out" && pass "12 CONTROL the same lane with no class: it is paused" || fail "12 far own control: $(cat "$T/out")"

# 13. SPL-9747 (HUM-10, t1 159bec58 msg 99ff7e78, t1 d51bae23 msg f60f6faa):
# no room on any box -> 5, then 4, then 3, then 2; room on a box -> nothing.
# 13a the order, one picker run per step (guards: green on origin/master too)
reset; for i in w5 w4 w3 q2 p1; do hb "$i" idle; done
lanes "$(lane q2 2)" "$(lane w3 3)" "$(lane p1 1)" "$(lane w4 4)" "$(lane w5 5)"
run; [[ "$(victim)" == w5@boxa ]] && pass "13 no room anywhere: the priority 5 lane first" || fail "13 order 5: $(cat "$T/out")"
lanes "$(lane q2 2)" "$(lane w3 3)" "$(lane p1 1)" "$(lane w4 4)"
run; [[ "$(victim)" == w4@boxa ]] && pass "13 then the priority 4 lane" || fail "13 order 4: $(cat "$T/out")"
lanes "$(lane q2 2)" "$(lane w3 3)" "$(lane p1 1)"
run; [[ "$(victim)" == w3@boxa ]] && pass "13 then the priority 3 lane, the 2 not yet" || fail "13 order 3: $(cat "$T/out")"
lanes "$(lane q2 2)" "$(lane p1 1)"
run; [[ "$(victim)" == q2@boxa ]] && pass "13 a priority 2 lane only when no 5, 4 or 3 lane is left" || fail "13 order 2: $(cat "$T/out")"
lanes "$(lane p1 1)"
run; [[ -z "$(victim)" ]] && grep -q "no eligible prio 2..5 victim.*1 priority 1" "$T/out" && pass "13 a priority 1 lane is never named" || fail "13 p1: $(cat "$T/out")"
# 13b the placer asks the box pick first. proom HEAD WHY [BOX] [VAR=val...]:
# spl_spawn_place_preempt, do_spl_lane_preempt stubbed as in 7.
proom() {
  local h="$1" w="$2" b="${3:-}"; shift 3
  env "$@" SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$T/asks" ASKS_BOX=boxa PROJ_PATH="$PROJ_ROOT" APP_PATH="$T/none" T="$T" \
    PLACE_FUNC="$PROJ_ROOT/src/bash/run/spl-spawn-place.func.sh" bash -c '
    do_log() { printf "%s\n" "$*"; }
    source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    source "$PLACE_FUNC"
    do_spl_lane_preempt() { echo "ask=$PREEMPT_ASK box=${PREEMPT_BOX:-any} dry=$DRY_RUN" >>"$T/pcalls"; printf "preempt-victim\tw5@boxa (priority 5, worker, idle, age 1s)\n"; return 0; }
    spl_spawn_place_preempt "$1" "$2" c-002@boxa "$3"' _ "$h" "$w" "$b" >"$T/out" 2>&1
  echo $? >"$T/rc"
}
P1="$(prow a1111111 1)"
pre7; pickout "BOX boxb  load5 1" "pick=boxb reason=boxb is the first box in order below its low mark (10% < 30%)"
proom "$P1" "$CEIL" ""
[[ "$(cat "$T/rc")" == 1 && ! -e "$T/pcalls" ]] && grep -q "ask a1111111 would pause no lane: room on boxb (SPAWN_PREEMPT=dry: nothing paused)" "$T/out" &&
  pass "13 this box at its ceiling, boxb has room: nothing named, the line says room on boxb" || fail "13 room on boxb: $(cat "$T/pcalls" "$T/out" 2>/dev/null)"
pre7; proom "$P1" "$CEIL" "" SPAWN_PREEMPT=live
[[ "$(cat "$T/rc")" == 1 && ! -e "$T/pcalls" && ! -s "$T/asks/.place.preempt" ]] && grep -q "ask a1111111 paused no lane: room on boxb" "$T/out" &&
  pass "13 live, room on boxb: nothing paused, no pause recorded for the ask" || fail "13 live room: $(cat "$T/pcalls" "$T/out" 2>/dev/null)"
pre7; proom "$P1" "the fleet load target says hold reason=every box at its high mark" ""
[[ ! -e "$T/pcalls" ]] && grep -q "would pause no lane: room on boxb" "$T/out" &&
  pass "13 a load hold the fresh pick no longer gives: room on boxb, nothing named" || fail "13 load room: $(cat "$T/pcalls" "$T/out" 2>/dev/null)"
pre7; pickout "WARN hub not read"
proom "$P1" "$CEIL" ""
[[ ! -e "$T/pcalls" && "$(grep -c '^WARN' "$T/out")" == 1 ]] && grep -q "WARN priority 1 head: the box pick did not answer: nothing is paused" "$T/out" &&
  pass "13 the box pick does not answer: nothing named, one WARN" || fail "13 no pick: $(cat "$T/pcalls" "$T/out" 2>/dev/null)"
pre7; pickout "BOX boxa  load5 9" "WARN box boxc: no load sample in the last 10m, skipped" "$LANECAP"
proom "$P1" "the fleet load target says hold reason=every box with a sample is at its per-core lane cap" ""
[[ ! -e "$T/pcalls" && "$(grep -c '^WARN' "$T/out")" == 1 ]] && grep -q "WARN priority 1 head: box boxc sent no load sample (it may have room): nothing is paused" "$T/out" &&
  pass "13 a box does not answer (no load sample): nothing named, one WARN" || fail "13 no sample: $(cat "$T/pcalls" "$T/out" 2>/dev/null)"
for h in "pick=hold reason=every box with a sample is CORDONED (boxa boxb): queue the lane, spawn nothing" \
  "pick=hold reason=every box with a sample is at or over the disk headroom mark 90% (boxa / 95%): queue the lane, spawn nothing" \
  "pick=hold reason=every box that could take this lane is in its recovering hold (boxa stall): queue the lane, spawn nothing" \
  "pick=hold reason=waiting: claude weekly >= 95% on boxa, boxb [boxa 97%]: queue the lane, spawn nothing"; do
  pre7; pickout "$h"; proom "$P1" "the fleet load target says ${h#pick=}" ""
  [[ ! -e "$T/pcalls" ]] && grep -q "would pause no lane: the hold is not one of room" "$T/out" &&
    pass "13 a hold a pause cannot lift pauses nothing: ${h:17:48}" || fail "13 not room ${h:17:40}: $(cat "$T/pcalls" "$T/out" 2>/dev/null)"
done
pre7; pickout "BOX boxa  load5 9" "$LANECAP"; proom "$P1" "the fleet load target says ${LANECAP#pick=}" ""
[[ "$(cat "$T/pcalls" 2>/dev/null)" == "ask=a1111111 box=any dry=1" ]] && pass "13 guard: every box at its lane cap, no room anywhere: the victim is named" || fail "13 lane cap: $(cat "$T/pcalls" "$T/out" 2>/dev/null)"
pre7; pickout "pick=hold reason=every box with a sample is CORDONED (boxb): queue the lane, spawn nothing"; proom "$P1" "$CEIL" ""
[[ "$(cat "$T/pcalls" 2>/dev/null)" == "ask=a1111111 box=any dry=1" ]] && pass "13 guard: this box at its ceiling and the other boxes held: a pause here lets it start, the victim is named" || fail "13 ceil hold: $(cat "$T/pcalls" "$T/out" 2>/dev/null)"
pre7; pickout "pick=nokind reason=no box with room has a claude CLI for the agent user: spawn nothing"; proom "$P1" "$CEIL" ""
[[ -s "$T/pcalls" ]] && pass "13 guard: this box at its ceiling, no other box with the CLI: the victim is named" || fail "13 nokind: $(cat "$T/out")"
pre7; pickout "BOX boxb  load5 1" "pick=boxb reason=boxb is the first box in order below its low mark (10% < 30%)"
proom "$(prow a1111111 1 | jq -c '.placement = "claude:hand-boxa-x"')" "pinned to boxa: box boxa NO ROOM (40/40)" boxa
[[ "$(cat "$T/pcalls" 2>/dev/null)" == "ask=a1111111 box=boxa dry=1" ]] && pass "13 guard: a job pinned to full boxa counts boxa only (SPL-9736): room on boxb changes nothing" || fail "13 pinned: $(cat "$T/pcalls" "$T/out" 2>/dev/null)"
echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
