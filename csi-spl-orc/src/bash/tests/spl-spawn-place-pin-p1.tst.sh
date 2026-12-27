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
#      asked for box x (PREEMPT_BOX = x), not for y; pausing a lane of
#      another box is lane c003-pause-fleet-wide's; until it lands, the
#      blocker names x
#   3. every lane of x a 1: the 1 waits, nothing is named, one blocker,
#      no fall-over to another box
#   4. a priority 3 row pinned to x waits there too and asks no pause
#   5. the load of x cannot be read (no % on its line), or x's free CPU
#      decides (LOAD NOT JUDGED): not held, as before
#   6. a review seat pinned to x at 150 % of its high keeps its overflow
#      mark (200 %): not held; at 200 % it is
#   7. a home placer (SPAWN_PLACE_ONLY_BOX) holds the pinned 1 but asks no
#      pause, as at the head; a cordon on x holds it and asks no pause
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT="${PLACE_PROJ_ROOT:-$(cd "$TEST_DIR/../../.." && pwd)}"
fails=0 passes=0
pass() { echo "PASS: $1"; passes=$((passes + 1)); }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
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
    SPAWN_PLACE_BRIEF_DIR="$T/briefs" SPAWN_PREEMPT="${MODE:-dry}" SPAWN_AFTER_LANES_CMD=false SPAWN_PLACE_BOXES="x y" bash -c '
    do_log() { printf "%s\n" "$*"; }
    source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
    source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    source "$PROJ_PATH/src/bash/run/spl-rotate-lib.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-lane-wip-push.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-lane-preempt.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
    spl_spawn_place_pick_out() { cat "$T/pick"; echo "pick=hold reason=test"; }
    spl_spawn_place_wait() { printf "%s|%s\n" "$1" "$2" >>"$T/wait"; }; spl_spawn_place_wait_keep() { :; }
    spl_spawn_place_seats() { jq -c "[.[] | select(.ask_id == \"seat\")]" <<<"$1"; }
    spl_lane_preempt_gate() { return 0; }
    spl_spawn_place_dispatch() { printf c-002@x; }
    spl_spawn_q_send() { printf "%s|%s|%s\n" "$2" "$3" "$5" >>"$T/sent"; }
    spl_spawn_q_rows() { echo "[]"; }
    spl_hub_operator_call() { SPL_HUB_OP_STATUS=200; SPL_HUB_OP_BODY="{}"; }
    holder=c-001@$ASKS_BOX
    spl_spawn_place_pin_hold "$ROWS"' >"$T/left" 2>"$T/err"
}
left() { jq -r '[.[].ask_id] | join(" ")' "$T/left" 2>/dev/null; }
fell() { jq -r '[.[] | select(._b) | "\(.ask_id)=\(._b)"] | join(" ")' "$T/left" 2>/dev/null; }
named() { sed -n 's/.*would pause \([a-z]-[a-z0-9]*@[a-z0-9-]*\) .*/\1/p' "$T/err" | sed -n 1p; }
reset() { rm -f "$T/wait" "$T/sent" "$T/asks/.place.preempt"; rm -rf "$T/spool/dispatch/.preempt.none"; }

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
[[ "$(left)" == bbbb0003 && -z "$(fell)" ]] && grep -q "waits on a capacity hold (pinned to x: box x at 90% is at or over its high mark (90%))" "$T/err" &&
  grep -q "a1000001 waits on a capacity hold on x and no running lane can make room" "$T/sent" &&
  pass "2. the placer on y: the 1 waits on x, is not moved, and the pause is asked for box x (PREEMPT_BOX = x)" || fail "2. y: left '$(left)' fell '$(fell)' / $(cat "$T/err")"

# 3. every lane of x a 1 -------------------------------------------------------------
reset; lanes "$(lane c-a1 1 x)" "$(lane c-x1 1 x)" "$(lane c-z1 1 x)" "$(lane c-e3 3 y)"
hold "$(rows "$P1")" ASKS_BOX=x
[[ -z "$(left)" && -z "$(named)" && "$(grep -c 'blocker' "$T/sent" 2>/dev/null)" == 1 ]] && grep -q "capacity hold on x .*no eligible priority 2..5 lane (3 priority 1)" "$T/sent" &&
  pass "3. every lane of x a 1: the 1 waits on x, nothing named, one blocker" || fail "3. all ones: left '$(left)' named '$(named)' sent '$(cat "$T/sent" 2>/dev/null)' / $(cat "$T/err")"
hold "$(rows "$P1")" ASKS_BOX=x
[[ "$(grep -c 'blocker' "$T/sent" 2>/dev/null)" == 1 ]] && pass "3. ... a second tick sends no second blocker" || fail "3. blockers: $(cat "$T/sent")"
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

echo "n=$((passes + fails)) checks"
if (( fails == 0 )); then echo "ALL PASS"; else echo "FAILED: $fails"; exit 1; fi
