#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9930 (spec 157 4.2a): the class of every hold line, and with it
#          the minutes to its alarm, on the line AS THE CODE WRITES IT: the real
#          do_spl_box_pick on planted box samples, the real holds of the placer
#          on that answer, the reason they put in .place.wait. No copy of a line
#          is typed here, so a reworded one that no pattern of
#          spl_spawn_place_hold_class knows turns this test red. Before, a full
#          pinned box read "other": 15 min for a priority 1 row, not 60.
#   1. a row pinned to a box that takes none (spl_spawn_place_pin_hold)
#   2. this box at its window ceiling (spl_spawn_place_full_hold, also when the
#      pick without it names another cause; spl_spawn_place_full_launch_hold)
#   3. the last look before a launch (spl_spawn_place_last_look)
#   4. spawn-window's HOLD when the other box did not start the lane
#   5. a brief this box does not have, may not hold or cannot read; a start that failed
#   6. the room holds (spl_spawn_place_no_room)
#   7. the wait behind a pinned row of a higher priority (SPL-9956)
# No hub, no send. RED: every check marked W1 on 09cdb900b3 (PLACE_PROJ_ROOT).
# RED: the two SPL-8101 checks on 445481bd08.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT="${PLACE_PROJ_ROOT:-$(cd "$TEST_DIR/../../.." && pwd)}"
fails=0 passes=0
pass() { echo "PASS: $1"; passes=$((passes + 1)); }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
for b in jq yq; do command -v "$b" >/dev/null || { echo "FAIL: $b is required"; exit 1; }; done
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
export SPOOL_TEST=1 T PROJ_ROOT
A="$T/asks"; mkdir -p "$A" "$T/spool" "$T/briefs" "$T/bin" "$T/home" "$T/cli"
# a vendor CLI of the test's own, so the box it runs on needs none (a CI runner
# has none): the pick asks box-a's login shell, whose PATH $T/home sets, and
# reads box-b's from its BOX-0 row (the hub stub's cli=)
printf '#!/bin/sh\nexit 0\n' >"$T/cli/claude"; chmod +x "$T/cli/claude"
printf 'PATH="%s:$PATH"\n' "$T/cli" >"$T/home/.bash_profile"

cat >"$T/bin/hub" <<'STUB'
#!/usr/bin/env bash
case "$1" in fleet-load) cat "$T/target.json" ;; box-stats) cat "$T/stats.json" ;; box-beat) echo '{"rows":[]}' ;; lane) echo '{"lanes":[{"agent_id":"BOX-0","agent_box":"box-b","state":"live","age_s":1,"scope":"cli=claude"}]}' ;; esac
STUB
# the real pick on the planted samples: the placer's own call hands it the BOX_PICK_* env
cat >"$T/bin/pick" <<'STUB'
#!/usr/bin/env bash
export SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=box-a LANE_BOX=box-a LANE_FLEET=main LANE_HUB_CMD="$T/bin/hub" BOX_PICK_CNF="$T/cnf.yaml" LOGIN_STATE_DIR="$T/login"
export HOME="$T/home" SPOOL_AGENT_USER="$(id -un)" CLAUDE_BIN=claude
unset SPOOL_VENDOR_CLIS_CMD
export SPL_PRIVATE_CNF="$T/none.yaml" SPL_PRIVATE_WARN=0 LANE_CI_CMD="echo 0" LANE_QUOTA_CMD="echo" PROJ_PATH=/x/csi-spl-orc APP_PATH=/x
do_log() { echo "$*"; }; do_require_bin() { command -v "$1" >/dev/null; }
source "$PROJ_ROOT/src/bash/run/spl-box-pick.func.sh"; do_spl_box_pick
STUB
chmod +x "$T/bin/hub" "$T/bin/pick"
echo '{"low":50,"high":75,"box_order":["box-a","box-b"],"boxes":{},"source":"hub"}' >"$T/target.json"
# cnf [PICK flow map]
cnf() { printf 'env:\n  box:\n    fleet_load:\n      box_order: [box-a, box-b]\n    pick: %s\n' "${1:-{\}}" >"$T/cnf.yaml"; }
# stats A_JSON [B_JSON]: both boxes idle, 32 cores, sampled now, but for the fields given
stats() {
  jq -nc --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --argjson a "$1" --argjson b "${2:-{\}}" '
    {at: $at, load5: 1, cpus: 32, cpu_pct: 3, mem_avail_kb: 60000000, disks: [], agents_live: 3} as $d
    | {rows: [$d + {box: "box-a"} + $a, $d + {box: "box-b"} + $b], hours: []}' >"$T/stats.json"
}
# place CODE [VAR=val...]: CODE with the real placer functions, box-a's placer
place() {
  local code="$1"; shift
  env SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$A" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" ASKS_BOX=box-a LANE_BOX=box-a SPAWN_PLACE_BOXES="box-a box-b" \
    SPAWN_PLACE_BRIEF_DIR="$T/briefs" SPAWN_PLACE_PICK_CMD="$T/bin/pick" SPAWN_PLACE_WINDOWS_CMD="echo ${WINDOWS:-12}" "$@" bash -c '
    do_log() { printf "%s\n" "$*"; }
    for f in "$PROJ_PATH"/src/bash/features/spawn-agents/lib/{spool-env,spool-asks}.inc.sh "$PROJ_PATH"/src/bash/run/spl-{spawn-queue,spawn-place,spawn-place-fill,spawn-place-failed,spawn-after}.func.sh; do source "$f"; done
    spl_spawn_place_seats() { echo "[]"; }; spl_spawn_place_pin_p1() { return 1; }; spl_spawn_q_op() { :; }; spl_spawn_place_gap_hold() { return 1; }
    eval "$1"' _ "$code"
}
ID=a1b2c3d4-0000-4000-8000-000000000001
row() { jq -nc --arg i "$ID" --arg p "$1" --argjson x "${2:-{\}}" '[{ask_id: $i, state: "queued", _l: true, priority: 1, placement: $p} + $x]'; }
# wrote CODE [VAR=val...]: L = the reason CODE's hold left for the row in .place.wait
wrote() { rm -f "$A/.place."*; place "$@" >"$T/out" 2>&1; L="$(cut -f3- "$A/.place.wait" 2>/dev/null)"; }
# is NAME CLASS P1_MIN SEAT_MIN LINE_PART: L holds LINE_PART and is of CLASS, with these minutes
is() {
  local got
  got="$(place 'spl_spawn_place_alarm_cnf; c="$(spl_spawn_place_hold_class "$L")"
    spl_spawn_place_alarm_min_r "$c" p1_stuck_min; p="${REPLY:-never}"; spl_spawn_place_alarm_min_r "$c"; echo "$c|$p|${REPLY:-never}"' L="$L" 2>&1)"
  [[ "$L" == *"$5"* && "$got" == "$2|$3|$4" ]] && pass "$1 -> $2, priority 1 $3 min, seat $4 min" || fail "$1: want $2|$3|$4, got $got for '$L' / $(tail -3 "$T/out" 2>/dev/null)"
}
pin='spl_spawn_place_pin_hold "$R"'
PA="$(row claude:hand-box-a-lane)" PB="$(row claude:hand-box-b-lane)"
echo "# Lane brief: a lane" >"$T/briefs/lane.md"

# 1. pinned to a box that takes none ---------------------------------------------
cnf; stats '{"load5": 28}'; wrote "$pin" R="$PA"
is "1. W1 a box at 87% on its high mark 75%" "CPU overflow" 60 60 "pinned to box-a: box box-a at 87% is at or over its high mark"
stats '{"load5": 60}'; wrote "$pin" R="$PA"
is "1. a box past its overflow mark" "CPU overflow" 60 60 "is past its overflow mark"
stats '{}'; wrote "$pin" R="$PA" SPAWN_PLACE_FULL_HERE=box-a
is "1. W1 this box at its window ceiling" "window ceiling" 60 60 "pinned to box-a: box box-a WINDOWS at the ceiling"
stats '{}' '{"agents_live": 45}'; wrote "$pin" R="$PB"
is "1. W1 another box at its window ceiling" "window ceiling" 60 60 "pinned to box-b: box box-b AGENTS 45"
cnf '{room: {enabled: true}}'; stats '{"cpu_pct": 95}'; wrote "$pin" R="$PA"
is "1. W1 a box with no free CPU" "no free capacity" 60 60 "pinned to box-a: box box-a NO ROOM ("
cnf '{per_box: {box-a: {min_free_gb: 200}}}'; stats '{}'; wrote "$pin" R="$PA"
is "1. a box under its own memory limit" "box limits" 60 60 "pinned to box-a: box box-a MEM"
cnf; stats '{"disks": [{"mount": "/", "total_kb": 100, "avail_kb": 3, "used_kb": 97}]}'; wrote "$pin" R="$PA"
is "1. CONTROL a box with a full disk" disk 15 30 "pinned to box-a: box box-a DISK"
stats '{"load5": 28}'; wrote "$pin" R="$(row claude:lane)" SPAWN_PLACE_ONLY_BOX=box-a
is "1. W1 a home placer's busy box while another is free" "CPU overflow" 60 60 "over its high mark 75%, while box-b is under its band"

# 2. this box at its window ceiling ------------------------------------------------
stats '{}'; wrote 'spl_spawn_place_full_hold "$R"' R="$PA" SPAWN_PLACE_FULL_HERE=box-a
is "2. W1 a row pinned to the full box" "window ceiling" 60 60 "this box is full: "
cat >"$T/bin/pick2" <<'STUB'
#!/usr/bin/env bash
[ -n "${BOX_PICK_KIND:-}" ] || { echo "pick=box-b reason=idle"; exit 0; }
exec "$T/bin/pick"
STUB
chmod +x "$T/bin/pick2"; stats '{}' '{"disks": [{"mount": "/", "total_kb": 100, "avail_kb": 3, "used_kb": 97}]}'
wrote 'spl_spawn_place_full_hold "$R"' R="$(row claude:lane)" SPAWN_PLACE_FULL_HERE=box-a SPAWN_PLACE_PICK_CMD="$T/bin/pick2"
is "2. the pick without the full box names a disk: the class is this box's" "window ceiling" 60 60 "DISK"
stats '{}'; wrote 'spl_spawn_place_full_launch_hold c-001@box-a "$ID" ""' ID="$ID" SPAWN_PLACE_FULL_HERE=box-a
is "2. W1 a launch that names no other box" "window ceiling" 60 60 "this box is full: "

# 3. the last look before a launch -------------------------------------------------
look='spl_spawn_place_reading() { echo load; }; spl_spawn_place_pin_full() { return 1; }; spl_spawn_place_last_look c-001@box-a "$ID" claude 0 200 box-b "{}"'
fill="spl_lane_spool() { echo '{\"rows\": [{\"box\": \"box-b\", \"at\": \"x\", \"agents_live\": 40}]}'; }; spl_spawn_place_fill_coming() { echo 1; }; spl_spawn_place_per_start() { echo 1; }; $look"
stats '{}' '{"load5": 20}'; wrote "$fill" ID="$ID" SPAWN_PLACE_FILL_NOW=box-b
is "3. W1 the fill's box is not under its band any more" "CPU overflow" 60 60 "it is not under its load band any more"
stats '{}'; wrote "$fill" ID="$ID" SPAWN_PLACE_FILL_NOW=box-b
is "3. W1 the fill's box has no window left" "window ceiling" 60 60 "its sample names 40 agents"
wrote "spl_spawn_place_flight_on() { printf 'a\nb\nc\n'; }; $fill" ID="$ID" SPAWN_PLACE_FILL_NOW=box-b
is "3. W1 the fill's box has its starts in flight" "no free capacity" 60 60 "3 start(s) in flight to box-b"

closed='mkdir -p "$SPOOL_ROOT/dispatch"; : >"$SPOOL_ROOT/dispatch/box.leave"; spl_spawn_place_closed_hold "$ID" ""; rm -f "$SPOOL_ROOT/dispatch/box.leave"'
wrote "$closed" ID="$ID"
is "3. this box is draining (SPL-10341)" "box draining" 15 30 "no room: box-a is draining"

# 4. spawn-window's HOLD: the other box did not start it, this one takes none ------
SW="$PROJ_ROOT/src/bash/features/spawn-agents/scripts/spawn-window.sh"
tpl="$(sed -n 's/.*spawn-window: HOLD ${TITLE}: \(the spawn on .*\)\. Queue it; nothing was spawned\..*/\1/p' "$SW")"
none() {  # [VAR=val...]: L = that line with the real sw_here_full on the planted samples
  L="$(env "$@" TPL="$tpl" SW="$SW" KIND=claude TARGET=box-b rc=5 bash -c '
    eval "$(awk "/^sw_here_full\(\)/,/^}/" "$SW")"; sw_pick_out() { "$T/bin/pick"; }; spool_fleet_box() { echo box-a; }
    full="$(sw_here_full box-a)"; eval "echo \"$TPL\""')"
}
stats '{"load5": 28}'; none
is "4. W1 it is at its high mark" "CPU overflow" 60 60 "takes none: load5 88% of its cores"
stats '{}'; none BOX_PICK_FULL=box-a
is "4. W1 it is at its window ceiling" "window ceiling" 60 60 "takes none: WINDOWS at the ceiling"
cnf '{per_box: {box-a: {min_free_gb: 200}}}'; none
is "4. W1 it is under its memory limit" "box limits" 60 60 "takes none: MEM"
cnf '{room: {enabled: true}}'; stats '{"cpu_pct": 95}'; none
is "4. W1 it has no free CPU" "no free capacity" 60 60 "takes none: NO ROOM ("

# 5. the brief, and a failed start --------------------------------------------------
cnf; stats '{}'; away='spl_spawn_brief_skipped() { [[ -z "${SKIP:-}" ]] || printf "%s\t%s\n" "$ID" "$SKIP"; }; spl_spawn_place_away_hold "$R"'
wrote "$away" ID="$ID" SKIP="its workspace is one this box never holds" R="$(row claude:gone '{"_l": false}')"
is "5. a brief kept off this box (never_workspaces)" "workspace box rule" 15 30 "its brief is kept off box-a"
wrote "$away" ID="$ID" R="$(row claude:weekly-report '{"_l": false, "writer_box": "box-b"}')"
is "5. a brief on another box, its slug names a class" "brief on another box" 15 30 "weekly-report.md is not under"
wrote "$away" ID="$ID" R="$(row claude:gone '{"_l": false, "writer_box": "box-b", "hold_reason": "held: waiting on SPL-7: not landed"}')"
is "5. ... and its After: line holds it there: section 4.2 alarms" "After: prerequisite" never never "on box-b: held: waiting on SPL-7"
wrote 'spl_spawn_after_fetch() { :; }; spl_spawn_place_brief_r() { REPLY=/none/weekly-x.md; }; spl_spawn_place_after_hold "$R"' R="$(row claude:weekly-x)"
is "5. a brief here that cannot be read" "brief not readable" 15 30 "weekly-x.md cannot be read on box-a"
failed='printf "%s\tbox-b\t%s\texit 7\trow\n" "$ID" "$(date +%s)" >"$SPOOL_ASKS_DIR/.place.failed"; spl_spawn_place_failed_silent() { printf "%s" "${QUIET:-}"; }; spl_spawn_place_failed_hold "$R"'
wrote "$failed" ID="$ID" R="$PB"
is "5. a start that failed on its pinned box" "failed start" 15 30 "its start failed on box-b"
wrote "${failed/\"\$ID\"/other}" ID="$ID" QUIET=box-b R="$PB"
is "5. a box that did not answer a start" "silent box" 15 30 "it goes to box-b, which has not answered"

wrote 'spl_spawn_place_ws_box() { echo "wait its workspace has no agy sign-in on box-b"; }; spl_spawn_place_ws_of() { echo ws-x; }; spl_spawn_place_ws_hold "$R"' R="$(row agy:gone)"
is "5. an agy row of a hosted workspace (SPL-10382)" "workspace box rule" 15 30 "workspace agy: its workspace has no agy sign-in on box-b"

# 6. the room holds -------------------------------------------------------------------
room() { L="$(place 'spl_spawn_place_no_room' "$@" 2>/dev/null)"; }
WINDOWS=40 room SPAWN_PLACE_ONLY_BOX=box-a; is "6. every window taken" "window ceiling" 60 60 "agent windows 40 >= the ceiling"
WINDOWS=x room; is "6. the windows could not be counted: a fault, no full box" other 15 30 "could not be counted"
stats '{"load5": 60}' '{"load5": 60}'; room; is "6. every box past its overflow mark" "CPU overflow" 60 60 "overflow mark"
stats '{}' '{"agents_live": 45}'; room BOX_PICK_KIND=claude SPAWN_PLACE_LEAVE_OUT=box-a; is "6. every box held by its own limits" "box limits" 60 60 "per-box limits"
cnf '{per_box: {box-a: {max_lanes: 0}, box-b: {max_lanes: 0}}}'; stats '{}'; room
is "6. every box at its own lane cap (SPL-8101)" "lane cap" 60 60 "at its lane cap (box-a 0/0 (cap 0/box), box-b 0/0 (cap 0/box))"
got="$(place 'spl_spawn_place_seat_hold "$L" && echo may-pass; spl_spawn_place_seat() { jq -c ".[0]" <<<"$1"; }; spl_spawn_place_seat_past() { echo box-b; }
  spl_spawn_place_take() { :; }; spl_spawn_place_seat_take c-001@box-a "$R" "$L"' L="$L" R="$(row claude:r7-x)" 2>&1)"
[[ "$got" == may-pass$'\n'"INFO review seat past the lane cap hold: "* ]] && pass "6. a review seat may pass that hold, and its log line names the lane cap (SPL-8101)" || fail "6. seat past the lane cap: $got"; cnf

# 7. the queue's own order: behind a pinned row of a higher priority (SPL-9956)
stats '{}'; wrote 'spl_spawn_place_failed_silent() { :; }; spl_spawn_place_failed_hold "$R"' R="$(row claude:hand-box-b-lane '{"_pb": ["box-b"]}')"
is "7. a row pinned to a box where another goes first" "PRIO-01 first" never never "it stays off box-b, where a pinned row of a higher priority goes first"

# 8. an unknown workspace: the row keeps who was asked (SPL-10081) ---------------
why=""; out="spawn-window: HOLD x: a lane whose workspace is unknown never runs on box-b (its never_workspaces). Queue it; nothing was spawned."
line="$(grep -m1 "why=.*queue the lane, spawn nothing" "$PROJ_ROOT/src/bash/run/spl-spawn-place.func.sh")"
eval "$line"
[[ "$why" == *"never runs on box-b (its never_workspaces)" ]] && pass "8. CONTROL no reason given: as before" || fail "8. control: $why"
out+=" Why unknown: the hub names none for discussion d1 (asked: the desks)."; eval "$line"
[[ "$why" == *"(its never_workspaces). Why unknown: the hub names none for discussion d1 (asked: the desks)." ]] && pass "8. the reason stays, the launcher's words go" || fail "8. reason: $why"
echo "n=$((passes + fails)) checks"
if (( fails == 0 )); then echo "ALL PASS"; else echo "FAILED: $fails"; exit 1; fi
