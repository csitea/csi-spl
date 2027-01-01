#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9736 (HUM-10, t1 6d00fb7f msg 271f815d; t1 2bd9d9df msg
#          98ac9978 "Is A new prio 1 appears it bypasses EVERYTHING and even
#          pauses prio 2,3,4,5 lanes"; t1 50130074 msg 968a7a95 "the check to
#          not OVERLOAD"). Example 38 of SPL-9729: three lanes on box x, one of
#          them a 4, x at its high mark, a new 1 hand-pinned to x. It started
#          on x as a fourth lane and nobody was paused: a pinned row held only
#          past the overflow mark (200 % of its band's high), and the pause ran
#          only on a fleet capacity hold. The real spl_spawn_place_pin_hold on
#          a stubbed pick, the real do_spl_lane_preempt (SPAWN_PREEMPT=dry):
#   1. example 38, the placer on x: the 1 waits on x ("at or over its high
#      mark"), the 3 behind it is not held, and the pause names G4 on x.
#      RED on origin/master a8e642c29c: the 1 is not held, nothing is named
#   2. the placer on y: the 1 waits on x, never moves, and the pause is
#      asked for box x (PREEMPT_BOX = x), not for y: x is asked for the facts
#      of its lanes (SPL-9735, spawn-remote.sh --preempt, stubbed); no answer
#      yet: nothing is named, no blocker; x answers: G4 on x is named, never a
#      lane of y
#   3. every lane of x a 1: the 1 waits, nothing is named, one note,
#      no fall-over to another box
#   4. a priority 3 row pinned to x waits there too and asks no pause
#   5. the load of x cannot be read (no % on its line), or x's free CPU
#      decides (LOAD NOT JUDGED): not held, as before
#   6. a review seat pinned to x at 150 % of its high keeps its overflow
#      mark (200 %): not held; at 200 % it is
#   7. a home placer (SPAWN_PLACE_ONLY_BOX) holds the pinned 1 but asks no
#      pause, as at the head; a cordon on x holds it and asks no pause
#   8. (N2 of the TESTS seat g-621) the other full-box holds of the pinned 1
#      ask the pause on x too, one case each: NO ROOM, AT LANE CAP, WINDOWS,
#      AGENTS (x at 50 %, under its high mark, so the hold is that reason).
#      CONTROL: MEM (not a full box) holds it and asks no pause. RED: each
#      reason dropped from spl_spawn_place_pin_p1's list, its case fails
#   9. (N1) the class note of a launch: spl_spawn_place_landed of a ci row
#      started on this box writes <spool>/<id>/lifetime/class = ci; a bug
#      row, a ci row started on another box, nothing. The note is read back
#      by spl_lane_preempt_class; a damaged note falls back to the brief's
#      Class: line (ci, or bug), no brief: feature. RED: the note call
#      removed from spl_spawn_place_landed fails the first check
#  10. SPL-9930 (spec 157 4.2a): the waiting-review alarm by hold class, the
#      real spl_spawn_q_p1_r and spl_spawn_place_seat_alarm on planted rows and
#      hold lines, no hub, no send. A seat behind a priority 1 row that can
#      start: silent; a priority 1 row that cannot: one alarm that names it and
#      its cause within 15 min, past the gap of a seat alarm; an After: line
#      and a pause: silent; capacity 60 min; a quota only when another vendor
#      can review; the rest 30 min. RED on origin/master c8d6619b14. A full
#      pinned box on the line the real hold writes: RED on 09cdb900b3.
#      SPL-10058: a seat's minutes are those it was held, not in line; RED on
#      c9b464b3b6: 133 min in line and 4 min cordoned alarmed
#  11. SPL-10169 (spec 157 4.25): a row whose brief says "Box-only: x". RED on
#      origin/master 5f75277999: (a) a review seat past the seats' mark fell
#      over to y; (b) with no BOX line for x the row was launched at, now held
#      as a silent box; (c) so was one whose line names another box or two;
#      (d) the last look; (e) a standing seat, on any box, was offered its round.
#      GUARD (green there): x DEGRADED holds. CONTROLS: the same row, no line
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT="${PLACE_PROJ_ROOT:-$(cd "$TEST_DIR/../../.." && pwd)}"
fails=0 passes=0
pass() { echo "PASS: $1"; passes=$((passes + 1)); }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
export WIP_NO_PUSH_FILE=/dev/null # SPL-7844: an empty no-push repo list
trap 'rm -rf "${T:?}"' EXIT
mkdir -p "$T/spool/dispatch" "$T/briefs" "$T/asks"
export SPOOL_TEST=1

# lane ID PRIO BOX: one live fleet-lanes row, its pane idle
lane() {
  mkdir -p "$T/spool/$1"; printf '{"state":"idle"}' >"$T/spool/$1/heartbeat.json"
  jq -n -c --arg i "$1" --argjson p "$2" --arg b "$3" '{agent_id: $i, agent_box: $b, priority: $p, age_s: 100, state: "live", scope: "", issues: []}'
}
lanes() { printf '%s\n' "$@" | jq -s -c '{lanes: .}' >"$T/lanes.json"; }
# box NAME PCT [extra]: a do_spl_box_pick BOX line, band 85..90
box() { printf 'BOX %s  load5 %s  cpus 10  %s  x  band 85..90 (box)  idle 5%% mem 40 GB%s\n' "$1" "${2%\%}" "$2" "${3:-}"; }
row() { jq -n -c --arg i "$1" --argjson p "$2" --arg pl "$3" --arg c "${4:-feature}" '{ask_id: $i, state: "queued", _l: true, priority: $p, placement: $pl, class: $c}'; }
rows() { printf '%s\n' "$@" | jq -s -c .; }

# hold ROWS [VAR=val...]: spl_spawn_place_pin_hold on ROWS; the rows left to
# $T/left, the logs to $T/err
hold() {
  local r="$1"; shift
  env "$@" ROWS="$r" SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$T/asks" PREEMPT_LANES_FILE="$T/lanes.json" T="$T" PROJ_PATH="$PROJ_ROOT" \
    PREEMPT_REMOTE="$T/remote.sh" SPAWN_PLACE_BRIEF_DIR="$T/briefs" SPAWN_PREEMPT="${MODE:-dry}" SPAWN_AFTER_LANES_CMD=false SPAWN_PLACE_BOXES="x y" bash -c '
    do_log() { printf "%s\n" "$*"; }
    source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
    source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    source "$PROJ_PATH/src/bash/run/spl-rotate-lib.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-lane-wip-push.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-lane-preempt.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
    spl_spawn_place_pick_out() { cat "$T/pick"; echo "pick=${PICK:-hold reason=test}"; }
    spl_spawn_place_wait() { printf "%s|%s\n" "$1" "$2" >>"$T/wait"; }; spl_spawn_place_wait_keep() { :; }
    spl_spawn_place_seats() { jq -c "[.[] | select(.ask_id == \"seat\")]" <<<"$1"; }
    spl_lane_preempt_gate() { return 0; }
    spl_spawn_place_dispatch() { printf c-002@x; }
    spl_spawn_q_send() { printf "%s|%s|%s\n" "$2" "$3" "$5" >>"$T/sent"; }
    spl_spawn_q_rows() { echo "[]"; }
    spl_hub_operator_call() { SPL_HUB_OP_STATUS=200; SPL_HUB_OP_BODY="{}"; }
    holder=c-001@$ASKS_BOX
    eval "${CODE:-spl_spawn_place_pin_hold \"\$ROWS\"}"' >"$T/left" 2>"$T/err"
}
# The other box (SPL-9735): $T/far.facts is what it answers; the calls in $T/far.calls
cat >"$T/remote.sh" <<'FAREOF'
#!/usr/bin/env bash
echo "$*" >>"$T/far.calls"
case "$1 ${6:-}" in "--preempt facts") echo "task facts" ;; "--preempt pause") echo "task pause" ;; *) cat "$T/far.$3" 2>/dev/null ;; esac
FAREOF
chmod +x "$T/remote.sh"
far() { printf 'spawn-reply v1\nstatus: %s\n%s\n' "$2" "$3" >"$T/far.$1"; }
left() { jq -r '[.[].ask_id] | join(" ")' "$T/left" 2>/dev/null; }
fell() { jq -r '[.[] | select(._b) | "\(.ask_id)=\(._b)"] | join(" ")' "$T/left" 2>/dev/null; }
named() { sed -n 's/.*would pause \([a-z]-[a-z0-9]*@[a-z0-9-]*\) .*/\1/p' "$T/err" | sed -n 1p; }
reset() { rm -f "$T/wait" "$T/sent" "$T/asks/.place.preempt" "$T/far."*; rm -rf "$T/spool/dispatch/.preempt.none" "$T/spool/dispatch/.preempt"; }

P1="$(row a1000001 1 claude:hand-x-lane-p1)"; K3="$(row bbbb0003 3 claude:lane-k3)"
lanes "$(lane c-a1 1 x)" "$(lane c-d2 2 x)" "$(lane c-g4 4 x)" "$(lane c-b1 1 y)" "$(lane c-e3 3 y)"
{ box x 90%; box y 60%; } >"$T/pick"

# 1. example 38, the placer on x -------------------------------------------------
reset; hold "$(rows "$P1" "$K3")" ASKS_BOX=x
[[ "$(left)" == bbbb0003 ]] && grep -q "is pinned to x: box x at 90% is at or over its high mark (90%); it stays queued" "$T/err" &&
  pass "1. example 38: the 1 pinned to x at its high mark waits on x, the 3 behind it is not held" || fail "1. hold: left '$(left)' / $(cat "$T/err")"
[[ "$(named)" == c-g4@x ]] && pass "1. ... and the pause names G4, the 4 on x (SPAWN_PREEMPT=dry)" || fail "1. victim '$(named)' / $(cat "$T/err")"

# 2. the placer on y: the pause is asked for x --------------------------------------
reset; hold "$(rows "$P1" "$K3")" ASKS_BOX=y
[[ "$(left)" == bbbb0003 && -z "$(fell)" && ! -s "$T/sent" ]] && grep -q "waits on a capacity hold (pinned to x: box x at 90% is at or over its high mark (90%))" "$T/err" &&
  grep -q -- "--preempt --box x --wait 0 facts c-d2 c-g4" "$T/far.calls" && ! grep -q -- "--box y" "$T/far.calls" && grep -q "would pause no lane yet (another box is asked)" "$T/err" &&
  pass "2. the placer on y: the 1 waits on x, is not moved, box x is asked for its facts (PREEMPT_BOX = x), nothing named yet, no blocker" || fail "2. y: left '$(left)' fell '$(fell)' / $(cat "$T/err" "$T/far.calls" "$T/sent" 2>/dev/null)"
rm -f "$T/asks/.place.preempt"; far facts ok 'facts: {"c-d2@x":{"protect":"","idle":true},"c-g4@x":{"protect":"","idle":true}}'
hold "$(rows "$P1" "$K3")" ASKS_BOX=y
[[ "$(named)" == c-g4@x ]] && pass "2. ... x answers: G4, the 4 on x, is named, not the 3 on y" || fail "2. y victim '$(named)' / $(cat "$T/err")"

# 3. every lane of x a 1 -------------------------------------------------------------
reset; lanes "$(lane c-a1 1 x)" "$(lane c-x1 1 x)" "$(lane c-z1 1 x)" "$(lane c-e3 3 y)"
hold "$(rows "$P1")" ASKS_BOX=x
[[ -z "$(left)" && -z "$(named)" && "$(grep -c '|note|[*]*SPAWN QUEUE: priority 1 ask' "$T/sent" 2>/dev/null)" == 1 ]] && grep -q "capacity hold on x .*no eligible priority 2..5 lane (3 priority 1)" "$T/sent" &&
  pass "3. every lane of x a 1: the 1 waits on x, nothing named, one note" || fail "3. all ones: left '$(left)' named '$(named)' sent '$(cat "$T/sent" 2>/dev/null)' / $(cat "$T/err")"
hold "$(rows "$P1")" ASKS_BOX=x
[[ "$(grep -c '|note|[*]*SPAWN QUEUE: priority 1 ask' "$T/sent" 2>/dev/null)" == 1 ]] && pass "3. ... a second tick sends no second note" || fail "3. notes: $(cat "$T/sent")"
lanes "$(lane c-a1 1 x)" "$(lane c-d2 2 x)" "$(lane c-g4 4 x)" "$(lane c-b1 1 y)" "$(lane c-e3 3 y)"

# 4. a priority 3 row pinned to x ---------------------------------------------------
reset; hold "$(rows "$(row cccc0003 3 claude:hand-x-lane-p3)")" ASKS_BOX=x
[[ -z "$(left)" ]] && grep -q "is pinned to x: box x at 90% is at or over its high mark" "$T/err" && ! grep -q "pausing\|would pause" "$T/err" &&
  pass "4. a 3 pinned to x at its high mark waits there and asks no pause" || fail "4. p3: left '$(left)' / $(cat "$T/err")"

# 5. the load of x cannot be read, or its free CPU decides ---------------------------
reset; { echo "BOX x  load5 ?  cpus 10  x  band 85..90 (box)"; box y 60%; } >"$T/pick"
hold "$(rows "$P1")" ASKS_BOX=x
[[ "$(left)" == a1000001 ]] && pass "5. no load figure for x: not held, as before" || fail "5. unread: left '$(left)' / $(cat "$T/err")"
reset; { box x 120% "  LOAD NOT JUDGED"; box y 60%; } >"$T/pick"
hold "$(rows "$P1")" ASKS_BOX=x
[[ "$(left)" == a1000001 ]] && pass "5. x's free CPU decides (LOAD NOT JUDGED): not held, as before (spec 157 4.7)" || fail "5. free cpu: left '$(left)' / $(cat "$T/err")"
reset; { box x 89%; box y 60%; } >"$T/pick"
hold "$(rows "$P1")" ASKS_BOX=x
[[ "$(left)" == a1000001 ]] && pass "5. CONTROL x at 89 %, under its high mark 90 %: the 1 starts there" || fail "5. under: left '$(left)' / $(cat "$T/err")"

# 6. a review seat keeps its overflow mark -------------------------------------------
printf '# Lane brief: R7 review of SPL-1\n' >"$T/briefs/r7-reviewer.md"
SEAT="$(row seat 3 claude:hand-x-r7-reviewer)"
reset; { box x 150%; box y 60%; } >"$T/pick"
hold "$(rows "$SEAT")" ASKS_BOX=x
[[ "$(left)" == seat ]] && pass "6. a review seat pinned to x at 150 % of its high: not held (it keeps the overflow mark, 200 %)" || fail "6. seat: left '$(left)' / $(cat "$T/err")"
reset; { box x 180%; box y 300%; } >"$T/pick"
hold "$(rows "$SEAT")" ASKS_BOX=x
[[ -z "$(left)" ]] && grep -q "is past its overflow mark (180%" "$T/err" && pass "6. CONTROL the seat at 200 % of its high: held, as before" || fail "6. seat over: left '$(left)' / $(cat "$T/err")"

# 7. a home placer asks no pause; a cordon asks none ---------------------------------
reset; { box x 90%; box y 95%; } >"$T/pick"
hold "$(rows "$P1")" ASKS_BOX=x SPAWN_PLACE_ONLY_BOX=x
[[ -z "$(left)" ]] && ! grep -q "pausing\|would pause" "$T/err" && pass "7. a home placer holds the pinned 1 and asks no pause" || fail "7. home: left '$(left)' / $(cat "$T/err")"
reset; { box x 10% "  CORDONED (until 2026-12-27T23:00:00Z)"; box y 60%; } >"$T/pick"
hold "$(rows "$P1")" ASKS_BOX=x
[[ -z "$(left)" ]] && grep -q "box x is CORDONED" "$T/err" && ! grep -q "pausing\|would pause" "$T/err" && pass "7. x cordoned: the 1 waits, no pause (not a full box)" || fail "7. cordon: left '$(left)' / $(cat "$T/err")"


# 8. (N2) the other full-box holds ask the pause too; MEM does not -------------------
for r in "NO ROOM|  NO ROOM (3 of 3 lanes busy): not picked|box x NO ROOM (3 of 3 lanes busy): not picked" \
         "AT LANE CAP|  lanes 3/3 (claude), AT LANE CAP: not picked|box x lanes 3/3 (claude), AT LANE CAP: not picked" \
         "WINDOWS|  WINDOWS 40 >= 40: not picked|box x WINDOWS 40 >= 40: not picked" \
         "AGENTS|  AGENTS 12 >= 12: not picked|box x AGENTS 12 >= 12: not picked"; do
  IFS='|' read -r what tail want <<<"$r"
  reset; { box x 50% "$tail"; box y 60%; } >"$T/pick"
  hold "$(rows "$P1")" ASKS_BOX=x
  [[ -z "$(left)" && "$(named)" == c-g4@x ]] && grep -qF "is pinned to x: $want; it stays queued" "$T/err" &&
    pass "8. $what on x: the pinned 1 waits on x and the pause names G4 on x" || fail "8. $what: left '$(left)' named '$(named)' / $(cat "$T/err")"
done
reset; { box x 50% "  MEM 2 GB < 4 GB: not picked"; box y 60%; } >"$T/pick"
hold "$(rows "$P1")" ASKS_BOX=x
[[ -z "$(left)" ]] && grep -q "is pinned to x: box x MEM 2 GB < 4 GB: not picked" "$T/err" && ! grep -q "pausing\|would pause" "$T/err" &&
  pass "8. CONTROL MEM on x (not a full box): the 1 waits, no pause" || fail "8. mem: left '$(left)' / $(cat "$T/err")"

# 9. (N1) the class note of a launch ---------------------------------------------------
# landed ROW AGENT_OUT: spl_spawn_place_landed of a launch of ROW on box x that printed AGENT_OUT
landed() {
  local fly="$T/fly"; rm -rf "$fly"; mkdir -p "$fly"
  printf '%s\0' 0 "" c-001@x "$1" claude lane-ci "$T/briefs/lane-ci.md" "" "" >"$fly/args"
  echo 0 >"$fly/rc"; printf '%s\n' "$2" >"$fly/out"; : >"$fly/err"
  env FLY="$fly" SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$T/asks" T="$T" PROJ_PATH="$PROJ_ROOT" ASKS_BOX=x bash -c '
    do_log() { :; }
    source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
    source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
    for f in spl_spawn_place_launch_note spl_spawn_place_gap_arm spl_spawn_place_wait spl_spawn_place_dark_clear spl_spawn_place_failed_clear \
      spl_spawn_placed_close spl_review_notify_placed spl_spawn_after_launched spl_spawn_place_review_fallthrough; do eval "$f() { :; }"; done
    spl_spawn_place_landed "$FLY"' >/dev/null 2>&1
}
cls() { env SPOOL_ROOT="$T/spool" PROJ_PATH="$PROJ_ROOT" ID="$1" bash -c 'do_log() { :; }; source "$PROJ_PATH/src/bash/run/spl-lane-preempt.func.sh"; spl_lane_preempt_class "$ID"'; }
rm -rf "$T/spool/c-901" "$T/spool/c-902" "$T/spool/c-903"
landed "$(row dddd0001 1 claude:lane-ci ci)" "c-901"
[[ "$(cat "$T/spool/c-901/lifetime/class" 2>/dev/null)" == ci ]] && pass "9. a ci row started on this box leaves lifetime/class = ci" || fail "9. note: '$(cat "$T/spool/c-901/lifetime/class" 2>/dev/null)'"
landed "$(row dddd0002 2 claude:lane-bug bug)" "c-902"
[[ ! -e "$T/spool/c-902/lifetime/class" ]] && pass "9. CONTROL a bug row: no note" || fail "9. bug note: $(cat "$T/spool/c-902/lifetime/class")"
landed "$(row dddd0003 1 claude:lane-ci ci)" "c-903@y"
[[ ! -e "$T/spool/c-903/lifetime/class" ]] && pass "9. CONTROL a ci row started on box y: no note here (y's own lane)" || fail "9. far note: $(ls -R "$T/spool/c-903")"
[[ "$(cls c-901)" == ci ]] && pass "9. the note is read back: the lane's class is ci" || fail "9. read: $(cls c-901)"
mkdir -p "$T/spool/c-904/lifetime"; printf '\x01\xffzz9!\n' >"$T/spool/c-904/lifetime/class"; printf 'Class: ci\n' >"$T/spool/c-904/lifetime/brief.md"
[[ "$(cls c-904)" == ci ]] && pass "9. a damaged note falls back to the brief's Class: ci line" || fail "9. damaged ci: $(cls c-904)"
printf 'Class: bug\n' >"$T/spool/c-904/lifetime/brief.md"
[[ "$(cls c-904)" == bug ]] && pass "9. ... and to Class: bug, so a damaged note never makes a ci lane" || fail "9. damaged bug: $(cls c-904)"
rm -f "$T/spool/c-904/lifetime/brief.md"
[[ "$(cls c-904)" == feature ]] && pass "9. a damaged note and no brief: feature" || fail "9. damaged none: $(cls c-904)"

# 10. SPL-9930: which hold alarms, and when -------------------------------------------
ar() { jq -n -c --arg i "$1" --argjson p "$2" --arg pl "$3" --argjson m "$4" '{ask_id: $i, state: "queued", _l: true, priority: $p, placement: $pl, class: "feature", wait_s: ($m * 60), enqueued_at: "2026-01-15T10:00:00Z", position: 1}'; }
held() { printf '%s\t1765000000\t%s\n' "$1" "$2" >>"$T/asks/.place.wait"; }  # ASK WHY: a hold line of the last tick
al() {  # ROWS [VAR=val...]: one alarm step; OUT = the vendors that are out, ROOM = the fleet's hold
  local r="$1"; shift
  env "$@" ROWS="$r" SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$T/asks" T="$T" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" ASKS_BOX=x \
    SPAWN_PLACE_BRIEF_DIR="$T/briefs" SPAWN_PLACE_BOXES="x y" bash -c '
    do_log() { printf "%s\n" "$*"; }
    for f in "$PROJ_PATH"/src/bash/features/spawn-agents/lib/{spool-env,spool-asks}.inc.sh "$PROJ_PATH"/src/bash/run/spl-{spawn-queue,spawn-place}.func.sh; do source "$f"; done
    spl_spawn_place_pick_out() { cat "$T/pick"; echo "pick=hold reason=test"; }
    spl_spawn_place_seats() { jq -c "[.[] | select(.placement | endswith(\"-reviewer\"))]" <<<"$1"; }
    spl_spawn_place_no_room() { [[ -n "${ROOM:-}" ]] && printf %s "$ROOM"; }; spl_spawn_place_seat_past() { return 1; }
    spl_spawn_place_vendor_out() { [[ " ${OUT:-} " != *" $1 "* ]] || echo "$1 out"; }
    spl_spawn_after_state() { grep -q "^After:" "$1" && printf "held\twaiting on SPL-7: not landed"; }
    spl_spawn_topic_paused() { [[ "$1" == "${PAUSED:-}" ]] || return 1; printf "HUM-1\t2026-01-15T10:00:00Z\t"; }
    spl_spawn_place_dispatch() { printf c-002@x; }
    spl_spawn_q_send() { printf "blocker %s\n" "$(tr "\\n" " " <<<"$5")" >>"$T/alarm"; }
    spl_asks_alert_post() { printf "post [%s] %s\n" "${3:-none}" "$(tr "\\n" " " <<<"$2")" >>"$T/alarm"; }
    spl_spawn_q_p1_r "$ROWS" || :
    SPAWN_PLACE_BARRIER=5 spl_spawn_place_seat_alarm c-001@x "$ROWS"' >"$T/out" 2>"$T/err"
}
fresh() { rm -f "$T/alarm" "$T/asks/".place.*; { box x 50%; box y 60%; } >"$T/pick"; }
said() { grep -c "^blocker " "$T/alarm" 2>/dev/null; }  # how many alarms went out
quiet() { [[ ! -s "$T/alarm" ]] && pass "10. $1: no alarm" || fail "10. $1: $(cat "$T/alarm") / $(cat "$T/err")"; }
fires() {  # NAME BLOCKER_RX POST_RX
  [[ "$(said)" == 1 ]] && grep -qE "^blocker .*$2" "$T/alarm" && grep -qE "^post .*$3" "$T/alarm" && pass "10. $1" || fail "10. $1: $(cat "$T/alarm" 2>/dev/null) / $(cat "$T/out" "$T/err")"
}
for s in lane-p1 weekly-disk-p1 hand-x-lane-p1 s-reviewer; do printf '# Lane brief: review of a change\nKind: tests\nWorkspace: t1\nIssue: SPL-1\n' >"$T/briefs/$s.md"; done
printf '# Lane brief: waits\nAfter: SPL-7\n' >"$T/briefs/after-p1.md"
TP=7c0de153-0000-4000-8000-000000009930; printf '# Lane brief: paused\nTopic: %s\n' "$TP" >"$T/briefs/paused-p1.md"
A1=aaaaaaaa-0000-4000-8000-000000000001 B1=bbbbbbbb-0000-4000-8000-000000000001 S2=cccccccc-0000-4000-8000-000000000002
CORD="pinned to x: box x is CORDONED (do_spl_box_cordon): not picked"
seat() { ar $S2 2 claude:s-reviewer "$1"; }
since() { printf '%s\t%s\t%s\n' $S2 "$(( $(date +%s) - $1 * 60 ))" "$(( $(date +%s) - ${2:-1} * 60 ))" >"$T/asks/.place.seat-held"; }  # MIN [LAST]: held MIN minutes, last tick LAST ago
cord() { { box x 10% "  CORDONED (until 2030-01-15T23:00:00Z)"; box y 60%; } >"$T/pick"; }

fresh; held $S2 "PRIO-01 first: priority-1 row(s) not started: aaaaaaaa (claude:weekly-disk-p1) (SPL-8310)"
al "$(rows "$(ar $A1 1 claude:weekly-disk-p1 40)" "$(seat 40)")"
quiet "a priority 2 seat 40 min in line behind a priority 1 row that can start (its slug names two classes)"
fresh; held $A1 "$CORD"; cord; al "$(rows "$(ar $A1 1 claude:hand-x-lane-p1 16)")"
fires "a priority 1 row pinned to a cordoned box, no seat behind it: one alarm names it and the cordon" \
  "aaaaaaaa \(claude:hand-x-lane-p1\), 16 min in line, cannot start: box cordoned: pinned to x: box x is CORDONED" "\[p1-row-stuck\] .*aaaaaaaa, 16 min in line, cannot start: box cordoned; row: SPL-1 "
[[ "$(sed -n '/^post/p' "$T/alarm")" == post* && "$(sed -n '/^post/p' "$T/alarm")" != *@(hand-x|box x)* ]] && pass "10. ... its #alerts post carries neither the slug nor the box" || fail "10. post: $(cat "$T/alarm")"
al "$(rows "$(ar $A1 1 claude:hand-x-lane-p1 17)")"
[[ "$(said)" == 1 ]] && pass "10. CONTROL a second tick sends nothing new for the same ask" || fail "10. second: $(cat "$T/alarm")"
held $B1 "$CORD"; al "$(rows "$(ar $A1 1 claude:hand-x-lane-p1 18)" "$(ar $B1 1 claude:hand-x-lane-p1 18)")"
[[ "$(said)" == 2 ]] && grep -q '1 priority 1 row.*bbbbbbbb' <<<"$(sed -n '/^blocker/p' "$T/alarm" | tail -1)" && pass "10. a second stuck priority 1 row 1 min later: its own alarm, alone" || fail "10. two: $(cat "$T/alarm")"
fresh; cord; held $A1 "$CORD"; held $B1 "$CORD"; al "$(rows "$(ar $A1 1 claude:hand-x-lane-p1 16)" "$(ar $B1 1 claude:hand-x-lane-p1 16)")"
fires "two stuck priority 1 rows in one tick: one alarm names both" "2 priority 1 row.*aaaaaaaa.*bbbbbbbb" "aaaaaaaa.*bbbbbbbb"
fresh; cord; held $A1 "$CORD"; al "$(rows "$(ar $A1 1 claude:hand-x-lane-p1 14)")"; quiet "the same row 14 min in line"
fresh; held $A1 "$CORD"; al "$(rows "$(ar $A1 1 claude:hand-x-lane-p1 90)")"; quiet "the cordon ended after the last tick wrote its line"
fresh; cord; held $A1 "$CORD"; touch "$T/asks/.place.seat-alarm.last"
al "$(rows "$(ar $A1 1 claude:hand-x-lane-p1 16)")"
[[ "$(said)" == 1 ]] && pass "10. a stuck priority 1 row inside the gap of a seat alarm: it alarms" || fail "10. gap: $(cat "$T/alarm" "$T/err" 2>/dev/null)"
fresh; al "$(rows "$(ar $A1 1 claude:after-p1 90)")"; quiet "a priority 1 row its After: line holds (section 4.2 alarms)"
fresh; al "$(rows "$(ar $A1 1 claude:paused-p1 90)")" PAUSED=$TP; quiet "a priority 1 row of a paused topic"
fresh; al "$(rows "$(ar $A1 1 claude:lane-p1 90)")"; quiet "a priority 1 row with no hold"
fresh; held $A1 "pinned to x: box x DISK / 97%: not picked"; al "$(rows "$(ar $A1 1 claude:hand-x-lane-p1 16)")"
fires "a priority 1 row held by its box's full disk, which holds the queue: it alarms" "cannot start: pinned to x: box x DISK" "cannot start: disk;"
# capacity: the hold line spl_spawn_place_pin_hold itself writes, not a copy of it (R7 a-349 W1; every class: spl-spawn-place-hold-class.tst.sh)
C1="$(ar $A1 1 claude:hand-x-lane-p1 0)"
full() {  # MIN [CLASS]: the row MIN min in line on the pick of $T/pick, held by the real hold
  rm -f "$T/alarm" "$T/wait" "$T/asks/".place.*; hold "$(rows "$C1")" ASKS_BOX=x
  held $A1 "$(sed "s/^[^|]*|//" "$T/wait")"
  al "$(rows "$(jq -c --argjson m "$1" --arg c "${2:-feature}" '.wait_s = $m * 60 | .class = $c' <<<"$C1")")"
}
while IFS='|' read -r n pct mark cls; do
  fresh; { box x "$pct" "$mark"; box y 60%; } >"$T/pick"
  full 59; grep -q "pinned to x: box x" "$T/asks/.place.wait" && quiet "a priority 1 row pinned to a box $n, 59 min" || fail "10. $n is not held: $(cat "$T/err")"
  full 60; fires "... and at 60 min it alarms" "60 min in line, cannot start: pinned to x: box x" "60 min in line, cannot start: $cls;"
done <<'CAP'
at its high mark|95%||CPU overflow
at its window ceiling|50%|  WINDOWS at the ceiling 40 on this box: not picked|window ceiling
with 40 agents|50%|  AGENTS 40 >= the ceiling 40: not picked|window ceiling
with no free CPU|50%|  NO ROOM (idle 10% < 20%): not picked|no free capacity
CAP
fresh; { box x 95%; box y 60%; } >"$T/pick"; C1="$(jq -c '.priority = 3' <<<"$C1")"
full 59 ci; quiet "a ci row of priority 3 (it counts as 1) on a full pinned box, 59 min"
full 61 ci; fires "... and at 61 min it alarms as a priority 1 row" "1 priority 1 row.*61 min in line, cannot start: pinned to x: box x at 95%" "cannot start: CPU overflow;"
# SPL-10344: a work window that opens again by itself never alarms (like a
# pause); the real window table: feature held 00-23 every day, UTC
printf 'env:\n  rhythm:\n    timezone: UTC\n    work_windows:\n      feature: {start: 0, end: 23, days: [1, 2, 3, 4, 5, 6, 7]}\n' >"$T/ww.yaml"
WW=(RHYTHM_CNF="$T/ww.yaml" RHYTHM_NOW=2027-01-01T10:00Z) WO=(RHYTHM_CNF="$T/ww.yaml" RHYTHM_NOW=2027-01-01T23:30Z)
fresh; al "$(rows "$(ar $A1 1 claude:lane-p1 14)")" "${WW[@]}"; quiet "a priority 1 row its work window holds, 14 min"
fresh; al "$(rows "$(ar $A1 1 claude:lane-p1 16)")" "${WW[@]}"; quiet "a priority 1 row its work window holds, 16 min (SPL-10344)"
fresh; al "$(rows "$(ar $A1 1 claude:lane-p1 1200)")" "${WW[@]}"; quiet "a priority 1 row its work window holds, 20 hours"
fresh; cord; held $A1 "$CORD"; al "$(rows "$(ar $A1 1 claude:hand-x-lane-p1 1200)")" "${WO[@]}"
fires "the same row once its window is open, held by a cordon: it alarms for the cordon" "1200 min in line, cannot start: box cordoned: pinned to x" "cannot start: box cordoned;"
fresh; cord; held $B1 "$CORD"; al "$(rows "$(ar $A1 1 claude:lane-p1 16)" "$(jq -c '.class = "bug"' <<<"$(ar $B1 1 claude:hand-x-lane-p1 16)")")" "${WW[@]}"
[[ "$(said)" == 1 ]] && grep -q '^blocker .*1 priority 1 row.*bbbbbbbb' "$T/alarm" && ! grep -q aaaaaaaa "$T/alarm" &&
  pass "10. a window row and a cordoned row in one tick: the cordoned one alarms alone, the count leaves the window row out" || fail "10. mixed: $(cat "$T/alarm" "$T/err" 2>/dev/null)"
# a held class whose window has no next opening ("placed from the window's
# end": SPL_WW_HELD names a class the table does not know) still alarms
WE=(SPL_WW_HELD=" feature " SPL_WW_NOW="$(date +%s)")
fresh; al "$(rows "$(ar $A1 1 claude:lane-p1 14)")" "${WE[@]}"; quiet "a priority 1 row its window holds with no next opening, 14 min"
fresh; al "$(rows "$(ar $A1 1 claude:lane-p1 16)")" "${WE[@]}"
fires "... and at 15 min it alarms" "16 min in line, cannot start: work window feature .*placed from the window's end" "cannot start: work window, no opening;"
WWS="work window refactor (08-20 Mon-Fri Europe/Berlin): placed from Fri 2027-01-01 20:00 CET (19:00Z)"
fresh; held $S2 "$WWS"; since 90; al "$(rows "$(seat 90)")"; quiet "a review seat its work window holds, 90 min"
fresh; held $S2 "work window refactor (no window: always open): placed from the window's end"; since 31; al "$(rows "$(seat 31)")"
fires "CONTROL a review seat its window holds with no next opening: 30 min" "held 31 min: work window refactor" "held 31 min by: work window, no opening;"

fresh; held $S2 "no reply from y since 10:00"; since 31; al "$(rows "$(seat 31)")"
fires "CONTROL a seat on a silent box alarms after 30 min" "cccccccc \(claude:s-reviewer\), 31 min in line, held 31 min: no reply from y" "\[review-seats-held\] .*31 min in line, held 31 min by: silent box;"
fresh; held $S2 "no reply from y since 10:00"; since 29; al "$(rows "$(seat 29)")"; quiet "CONTROL the same seat at 29 min"
fresh; since 40; al "$(rows "$(seat 40)")" ROOM="agent windows 40 >= the ceiling 40"; quiet "a full fleet at 40 min"
fresh; since 61; al "$(rows "$(seat 61)")" ROOM="agent windows 40 >= the ceiling 40"
fires "CONTROL a full fleet at 61 min alarms" "61 min in line, held 61 min: agent windows 40" "min by: window ceiling;"
W="waiting: claude weekly >= 90% on box x"
fresh; held $S2 "$W"; since 90; al "$(rows "$(seat 90)")" OUT="agy grok"; quiet "a seat out of quota, every other vendor out too"
fresh; held $S2 "$W"; since 31; al "$(rows "$(seat 31)")" OUT="agy"
fires "a seat out of quota while grok can review: 30 min" "waiting: claude weekly" "min by: weekly quota;"
fresh; held $S2 "placed as agy, and the agy program or its login is missing on x"; since 31; al "$(rows "$(seat 31)")" OUT="agy grok claude"
fires "a missing agy program is no quota: it alarms whoever else is out" "agy program" "min by: vendor CLI missing;"
printf 'env:\n  box:\n    seat_alarm: {capacity_min: 20, other_min: soon}\n' >"$T/cnf.yaml"
fresh; since 21; al "$(rows "$(seat 21)")" ROOM="agent windows 40 >= the ceiling 40" SPAWN_PLACE_CNF="$T/cnf.yaml"
[[ "$(said)" == 1 ]] && grep -q "WARN env.box.seat_alarm.other_min 'soon' is not a whole number of minutes: 30" "$T/err" && pass "10. the times are read from cnf env.box.seat_alarm, a bad one warns and keeps its default" || fail "10. cnf: $(cat "$T/alarm" "$T/err" 2>/dev/null)"
# SPL-10058: the minutes of the hold. older: MIN more minutes of ticks went by
older() { awk -F'\t' -v OFS='\t' -v m="$1" '{ $2 -= m * 60 } 1' "$T/asks/.place.seat-held" >"$T/h" 2>/dev/null; cp "$T/h" "$T/asks/.place.seat-held"; }
why() { rm -f "$T/asks/.place.wait"; [[ -z "$1" ]] || held $S2 "$1"; }
SIL="no reply from y since 10:00" FULL="agent windows 40 >= the ceiling 40" P1ST="PRIO-01 first: priority-1 row(s) not started: aaaaaaaa"
fresh; why "$CORD"; since 4; al "$(rows "$(seat 133)")"; quiet "a seat 133 min in line and 4 min under a cordon"
fresh; why "$CORD"; al "$(rows "$(seat 133)")"; quiet "no record of the hold (a new file, the lease came from another box): it counts from now"
older 29; al "$(rows "$(seat 162)")"; quiet "... and 29 min later"
older 1; al "$(rows "$(seat 163)")"
fires "... and at 30 min it alarms, with both times" "163 min in line, held 30 min: pinned to x: box x is CORDONED" "163 min in line, held 30 min by: box cordoned;"
fresh; why "$CORD"; al "$(rows "$(seat 60)")"; older 20; why "$SIL"; touch "$T/asks/.place.seat-alarm.last"; al "$(rows "$(seat 80)")"
quiet "held 20 min, now for another reason, inside the gap between alarms"
rm "$T/asks/.place.seat-alarm.last"; older 11; al "$(rows "$(seat 91)")"
fires "a hold that changed its reason and class goes on counting" "91 min in line, held 31 min: no reply from y" "held 31 min by: silent box;"
fresh; why "$CORD"; since 50; why ""; al "$(rows "$(seat 90)")"; why "$CORD"; al "$(rows "$(seat 91)")"; quiet "a tick in which it could start ended the hold"
for f in dark failed; do
  fresh; since 50; printf '%s\ty\t1\n' $S2 >"$T/asks/.place.$f"; al "$(rows "$(seat 90)")"; quiet "the next try of a silent box or a failed start ($f)"
  why "$SIL"; al "$(rows "$(seat 91)")"; fires "... does not end the hold" "held 50 min: no reply" "held 50 min by"
done
fresh; why "$P1ST"; since 20 10; al "$(rows "$(seat 90)")"; why "$CORD"; al "$(rows "$(seat 91)")"; quiet "10 min behind a priority 1 row do not count"
older 20; al "$(rows "$(seat 111)")"; fires "... and do not take away the 10 before them" "held 30 min: pinned to x" "held 30 min by"
fresh; why "$CORD"; since 90 31; al "$(rows "$(seat 133)")"; quiet "a record with no tick for 31 min (the lease was on another box)"
fresh; why "$CORD"; since 90 -5; al "$(rows "$(seat 133)")"; quiet "a record of the future"
fresh; since 59; al "$(rows "$(seat 200)")" ROOM="$FULL"; quiet "a full fleet for 59 min, 200 min in line"
# 11. SPL-10169: Box-only: -------------------------------------------------------------
only() { printf '# Lane brief: R7 review of SPL-1\n%s\n' "$1" >"$T/briefs/bo-reviewer.md"; }  # LINE
BO="$(row seat 1 claude:hand-x-bo-reviewer)"
{ box x 180%; box y 10%; } >"$T/pick"
reset; only "Box-only: x"; hold "$(rows "$BO" "$K3")" ASKS_BOX=y PICK=y
[[ "$(left)" == bbbb0003 ]] && grep -q 'past its overflow mark (180%.*no fall-over: its brief says "Box-only: x"' "$T/err" &&
  pass "11a. a review seat, Box-only: x, x past the seats' mark, y free: held, the row behind it is not" || fail "11a. left '$(left)' fell '$(fell)' / $(cat "$T/err")"
reset; only ""; hold "$(rows "$BO")" ASKS_BOX=y PICK=y
[[ "$(fell)" == seat=y ]] && pass "11a. CONTROL the same seat without the line falls over to y" || fail "11a. control: fell '$(fell)' / $(cat "$T/err")"
box y 10% >"$T/pick"
reset; hold "$(rows "$BO")" ASKS_BOX=y PICK=y
[[ "$(left)" == seat ]] && pass "11b. CONTROL no line in the brief, no BOX line for x: still tried there, as before" || fail "11b. control: left '$(left)' / $(cat "$T/err")"
reset; only "Box-only: x"; hold "$(rows "$BO" "$K3")" ASKS_BOX=y PICK=y
[[ "$(left)" == bbbb0003 ]] && grep -q '^seat|pinned to x: no reply from x: the box pick has no BOX line' "$T/wait" && pass "11b. no BOX line for x: held, its hold line says why" || fail "11b. left '$(left)' / $(cat "$T/err")"
why="$(sed -n 's/^seat|//p' "$T/wait" 2>/dev/null | tail -1)"
got="$(bash -c 'source "$1/src/bash/run/spl-spawn-queue.func.sh"; source "$1/src/bash/run/spl-spawn-place.func.sh"; echo "$(spl_spawn_q_p1_hold_class "$2")|$(spl_spawn_place_hold_class "$2")|$(spl_spawn_place_prio_hold_class "$2")"' _ "$PROJ_ROOT" "$why" 2>/dev/null)"
[[ "$got" == "silent box|silent box|silent box" ]] && pass "11b. that line is the silent box class: a priority 1 row held for x holds no lower row" || fail "11b. class: '$got' of '$why'"
{ box x 10%; box y 10%; } >"$T/pick"
for c in "Box-only: x|seat" "**Box-only:** X (its key is there)|seat" $'Box-only: x\nBox-only: `x`|seat' "Box-only: y|" $'Box-only: x\nBox-only: y|' "Box-only: <box>|" "Box-only: x, y|" "see Box-only: y|seat"; do
  reset; only "${c%|*}"; hold "$(rows "$BO")" ASKS_BOX=y PICK=y
  [[ "$(left)" == "${c##*|}" ]] && pass "11c. pinned to x, the brief says '${c%|*}': $([[ -n "${c##*|}" ]] && echo starts on x || echo held)" || fail "11c. '${c%|*}': left '$(left)' / $(cat "$T/err")"
done
{ box x 10% "  DEGRADED"; box y 10%; } >"$T/pick"
reset; only "Box-only: x"; hold "$(rows "$BO")" ASKS_BOX=y PICK=y
[[ -z "$(left)" ]] && grep -q "box x is DEGRADED" "$T/err" && pass "11. GUARD x DEGRADED: held, moved nowhere" || fail "11. degraded: left '$(left)' / $(cat "$T/err")"
look() {  # PLACEMENT BOX: held or go, the last look before the launch
  hold "[]" ASKS_BOX=y R="$(row seat 1 "$1")" B="$2" CODE='spl_spawn_q_op() { :; }; spl_spawn_place_reading() { :; }; if spl_spawn_place_last_look c-001@y seat claude 1 200 "$B" "$R" >&2; then echo held; else echo go; fi'
  cat "$T/left"
}
box y 10% >"$T/pick"; reset
[[ "$(look claude:hand-x-bo-reviewer x)|$(look claude:bo-reviewer y)|$(look claude:bo-reviewer "")" == "held|held|held" ]] &&
  pass "11d. the last look: no BOX line for x, another box, or no box named: held" || fail "11d. look: $(cat "$T/left" "$T/err")"
{ box x 10%; box y 10%; } >"$T/pick"
[[ "$(look claude:hand-x-bo-reviewer x)" == go ]] && only "" && [[ "$(look claude:bo-reviewer "")" == go ]] && pass "11d. CONTROL x has room: go; no line and no box: go, as before" || fail "11d. control: $(cat "$T/left" "$T/err")"
stand() { hold "[]" ASKS_BOX=y CODE='spl_spawn_place_ws_refused() { return 1; }; spl_review_standing_take() { echo "${REVIEW_STANDING:-cnf}"; }; spl_spawn_place_standing h r claude bo-reviewer b'; cat "$T/left"; }
got="$(stand)"; only "Box-only: x"; got+="|$(stand)"
[[ "$got" == "cnf|off" ]] && pass "11e. no standing seat is offered the round of a Box-only: brief (CONTROL: without the line the switch decides)" || fail "11e. standing: '$got' / $(cat "$T/err")"

echo "n=$((passes + fails)) checks"
if (( fails == 0 )); then echo "ALL PASS"; else echo "FAILED: $fails"; exit 1; fi
