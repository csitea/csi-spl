#!/usr/bin/env bash
# spawn-window.sh PLACEMENT (owner GO 2026-10-03, real load 2026-10-04): a
# new lane (TITLE auto) starts on the fleet box with the fewest BUSY agents -
# the agents live there NOW (this box: its tmux panes; another box: its own
# BOX-0 report row) - then the most free memory, then here; and the lane
# map's header shows that load per box. Measured before: 9 agents on the box the
# orchestrator runs on, 2 on the other, because every lane started where the
# orchestrator was.
#
# The load comes from the REAL lane map action (do_spl_lane_map, json) over a
# stub hub and a stub tmux (the panes of this box); spawn-remote.sh is a stub. Nothing is spawned: a placement that
# stays here runs into "no tmux session" (exit 5, no tmux server here), one
# that goes elsewhere prints the stub's "<ID>@<box> <PANE>".
#   1. busy 8 elsewhere, 0 here -> here; CONTROL busy 0 elsewhere, 8 here -> there
#   2. a tie -> here; CONTROL one more here -> there
#   3. SPAWN_BOX=local wins over a lighter box; SPAWN_BOX=<box> wins over the
#      load; CONTROL the same load without it -> there
#   4. the remote does not answer (spawn-remote exit 5) -> here, with a WARN;
#      CONTROL exit 0 -> its line, no WARN; an explicit SPAWN_BOX does not fall back
#   5. role seats (001-003, lease.conf ids) are not busy; CONTROL the same
#      count of build ids is
#   6. the header: one line per box (lease.conf boxes too), busy, seats, mem;
#      CONTROL a box outside lease.conf with no row is not listed
#   7. guards: an explicit TITLE never moves; no fleet = no lane map call;
#      another box holding the orch lease = here
#   8. a lane running 3 h with a live pane is busy (the 2 h row window said
#      0); CONTROL its pane dead -> not busy; another box's report counts its
#      lanes 3 h old too
#   9. a finished lane (row still live, written 10 min ago, its pane gone) is
#      not busy; CONTROL the panes alive; another box: a lane written done
#      after its report leaves the count, one written live after it joins
#  10. memory breaks a busy tie: the other box has more free memory -> there;
#      CONTROL the same memory -> here
#  11. a box under SPAWN_MEM_FLOOR_MB (default 4096) is skipped even when
#      idle; CONTROL a lower floor -> there; this box under the floor -> there
#  12. the BOX-0 report: this box publishes `mem_kb=<n> live=<ids>` (at most
#      every LANE_BOX_ROW_S); the header shows the other box's mem from its
#      report; a stale report (LANE_BOX_ROW_MAX_S) falls back to its rows;
#      BOX-0 is never listed as a lane
#  13. VENDOR CLI (SPL-1649, a-864: an agy lane placed on a box without agy):
#      this box without agy, the other with it -> there, never here; CONTROL
#      this box with agy -> here; no box with agy -> exit 13, nothing spawned;
#      a box with no cli= (unknown) stays a candidate; SPAWN_BOX (this box or
#      the other) without it -> exit 13; a load target pick without it is
#      overruled, pick=nokind is exit 13, the pick is told the kind; a failed remote spawn does not fall back to a box without
#      it; the BOX-0 row publishes cli= and the map reads it back
#  14. WEEKLY QUOTA (SPL-2035): the BOX-0 row publishes wk=<kind>:<pct>; a
#      pick=hold on it is exit 10 with its waiting reason
#  15. LATE REMOTE (SPL-2801, ask 08d9ae0a became two lanes, one per box, on
#      2026-10-21): the remote does not answer in time but its lane for the
#      slug is live in the lane map -> its "<ID>@<box> -", exit 0, nothing
#      starts here; CONTROL no such slug in the map -> the fallback still
#      starts here; a done row or another slug does not block it; a branch
#      "<ID>-<slug>-<n>" matches too. SPL-8593: a reply that came after the
#      wait (spawn-remote.sh --reply) -> its line, exit 0; CONTROL no reply
#  16. CORDON (SPL-4318, found by c-177): the three paths that place without
#      the load target pick honour do_spl_box_cordon. 1) no pick line: the
#      busy count skips a cordoned box, every box cordoned = exit 10, no lane
#      map load and this box cordoned = exit 10; 2) the
#      orch lease on another box and this box cordoned = exit 10; 3) a failed
#      remote spawn does not fall back to a cordoned box here (exit 10);
#      CONTROL each path without the cordon, and an expired cordon is none
#  17. SPL-4380 (R7 bf8dc25f W3/W4). W3: the cordon is written on the orch
#      holder's box only; that box's BOX-0 row publishes it (cordon=), so
#      path 2 here (the lease on that box) holds on it with no marker here;
#      CONTROL the same row without cordon=, an expired one is none. W4: a
#      NEW named id on a cordoned box is refused (exit 10, the line names
#      the box and the lift action), by a local marker or a published one;
#      a respawn (SPAWN_REUSE_ID=1) on it is not; CONTROL no cordon
#  18. SPL-5397 (a-494, 2026-11-10 16:30Z: a placer tick began while one box
#      held the orch lease, the lease moved mid-tick, and the agy seat started
#      on that box, which has no agy): every path that starts the lane HERE checks
#      this box's CLI. The orch lease on another box, no fleet, a named
#      TITLE, a respawn, the busy count picking this box: this box without
#      agy -> exit 13, REFUSED, nothing
#      started; CONTROL each with agy here -> starts here
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
unset LEASE_MACHINE LANE_FLEET SPAWN_BOX SPAWN_REMOTE_CMD SPAWN_PLACE_MAP_CMD SPAWN_DRY_RUN SPAWN_BOX_PICK_CMD
command -v jq >/dev/null || { nok "jq is required"; t_done; exit 1; }
SW="$T_SCRIPTS/spawn-window.sh"
ORC="$T_REPO/csi-spl-orc"
HERE_BOX=box-a OTHER=box-b
export SPOOL_DESK_BOX="$HERE_BOX"
mkdir -p "$SPOOL_ROOT/dispatch" "$T_TMP/bin" "$T_TMP/wd"
conf() {  # [SEAT_IDS (3, default c-001..c-003)] extra lease.conf lines
  local ids="c-002 c-003 c-001"; case "${1:-}" in seats=*) ids="${1#seats=}"; shift ;; esac
  set -- $ids "$@"
  printf '%s\n' "LEASE_MASTER=$1" "LEASE_FAILOVER=$2" "LEASE_ORCH=$3" LEASE_FLEET=main \
    "LEASE_PRIORITY=$HERE_BOX,$OTHER" "${@:4}" > "$SPOOL_ROOT/dispatch/lease.conf"
}
conf
echo "c-001@$HERE_BOX 1" > "$SPOOL_ROOT/dispatch/lease.orch"
printf 'MemTotal: 1 kB\nMemAvailable: 4194304 kB\n' > "$T_TMP/meminfo"
G=1048576  # kB per GB

# rows <box> <n> <first-id-number> [age_s] [state]: n lanes on that box
ROWS="$T_TMP/rows.json" PANES="$T_TMP/panes"
rows() { local i; for ((i = 0; i < $2; i++)); do printf 'c-%03d %s %s %s\n' $(( $3 + i )) "$1" "${4:-60}" "${5:-live}"; done; }
# report <box> <mem_kb> <age_s> <id,id,...>: that box's BOX-0 load row
report() { printf 'BOX-0 %s %s live mem_kb=%s live=%s\n' "$1" "$3" "$2" "$4"; }
set_rows() {  # "<id> <box> [age_s] [state] [scope...]" lines on stdin; this box's live rows are its live panes
  jq -R -s -c '{lanes: [split("\n")[] | select(length > 0) | split(" ") |
    {agent_id: .[0], agent_box: .[1], repo: "r", branch: "b", scope: (.[4:] | join(" ")), files: [], topic: "",
     state: (.[3] // "live"), age_s: ((.[2] // "60") | tonumber)}]}' > "$ROWS"
  jq -r --arg b "$HERE_BOX" '.lanes[] | select(.agent_box == $b and .state == "live" and .agent_id != "BOX-0") | "0 \(.agent_id)@sat build"' "$ROWS" > "$PANES"
}
panes() { printf '%s\n' "$@" > "$PANES"; }  # "<pane_dead> <window name>" lines
cat > "$T_TMP/bin/hub" <<STUB
#!/usr/bin/env bash
case " \$* " in *" --agent "*) echo "\$*" >> "$T_TMP/hub.puts" ;; esac
cat "$ROWS"
STUB
# The real action, as lane-map.sh --json runs it.
cat > "$T_TMP/bin/map" <<STUB
#!/usr/bin/env bash
cd "$ORC" && SPOOL_ROOT="$SPOOL_ROOT" LANE_BOX="$HERE_BOX" LANE_HUB_CMD="$T_TMP/bin/hub" LANE_MEMINFO="$T_TMP/meminfo" \
  LANE_REPO_DIRS="$T_TMP/none" LANE_CI_CMD="echo 0" LANE_PANES_CMD="cat $PANES" LANE_FORMAT=\${FMT:-json} bash -c '
  do_log() { echo "\$*" >&2; }
  source src/bash/run/spl-lane-map.func.sh
  do_spl_lane_map'
STUB
# spawn-remote stub: logs its args, answers REMOTE_RC / "<ID>@<box> %9";
# REMOTE_TASK prints the filed request's "task <id>" on a failure; --reply
# answers LATE_LINE, else exit 5 (no reply)
cat > "$T_TMP/bin/remote" <<STUB
#!/usr/bin/env bash
if [ "\$1" = --reply ]; then
  echo "\$*" >> "$T_TMP/reply.calls"
  [ -n "\${LATE_LINE:-}" ] || exit 5
  echo "\$LATE_LINE"; exit 0
fi
echo "\$*" >> "$T_TMP/remote.calls"
[ "\${REMOTE_RC:-0}" = 0 ] || { [ -z "\${REMOTE_TASK:-}" ] || echo "task \$REMOTE_TASK"; echo "spawn-remote: no reply" >&2; exit "\$REMOTE_RC"; }
echo "c-200@\$2 %9"
STUB
chmod +x "$T_TMP/bin/"*
export SPAWN_PLACE_MAP_CMD="$T_TMP/bin/map" SPAWN_REMOTE_CMD="$T_TMP/bin/remote"
# The busy count alone; the load target pick has its own test (test-spawn-load-target.sh).
export SPAWN_BOX_PICK=0
# This box can start every kind unless a case says otherwise (13.).
ALL_KINDS=claude,grok,agy,qwen,mistral
export SPOOL_VENDOR_CLIS_CMD="echo $ALL_KINDS"

spawn() {  # [TITLE] -> OUT, RC
  rm -f "$T_TMP/remote.calls"
  OUT="$(bash "$SW" claude "${1:-auto}" "$T_TMP/wd" 2>&1)"; RC=$?
}
went_here() { [ "$RC" = 5 ] && [[ "$OUT" == *"no tmux session"* ]] && [ ! -e "$T_TMP/remote.calls" ]; }
went_there() { [ "$RC" = 0 ] && [[ "$OUT" == *"c-200@$OTHER %9"* ]] && grep -q -- "--box $OTHER claude auto $T_TMP/wd" "$T_TMP/remote.calls"; }

# 1.
{ rows "$OTHER" 8 100; } | set_rows
spawn; check "1. busy 8 there, 0 here: stays here" went_here
{ rows "$HERE_BOX" 8 100; echo "c-002 $OTHER"; } | set_rows
spawn; check "1. CONTROL busy 8 here, 0 there: starts there, prints <ID>@<box> <PANE>" went_there
has "1. ... and says why on stderr" "placing auto on $OTHER (fewest busy agents, then most free memory)" "$OUT"

# 2.
{ rows "$HERE_BOX" 3 100; rows "$OTHER" 3 200; } | set_rows
spawn; check "2. a tie (3 = 3) stays here" went_here
{ rows "$HERE_BOX" 4 100; rows "$OTHER" 3 200; } | set_rows
spawn; check "2. CONTROL 4 here, 3 there: starts there" went_there

# 3.
{ rows "$HERE_BOX" 8 100; echo "c-002 $OTHER"; } | set_rows
rm -f "$T_TMP/remote.calls"
OUT="$(SPAWN_BOX=local bash "$SW" claude auto "$T_TMP/wd" 2>&1)"; RC=$?
check "3. SPAWN_BOX=local wins over a lighter box" went_here
OUT="$(SPAWN_BOX=$HERE_BOX bash "$SW" claude auto "$T_TMP/wd" 2>&1)"; RC=$?
check "3. SPAWN_BOX=<this box> wins too" went_here
{ rows "$OTHER" 8 100; } | set_rows
rm -f "$T_TMP/remote.calls"
OUT="$(SPAWN_BOX=$OTHER bash "$SW" claude auto "$T_TMP/wd" 2>&1)"; RC=$?
check "3. SPAWN_BOX=<other box> wins over its heavier load" went_there
spawn; check "3. CONTROL the same load without SPAWN_BOX stays here" went_here
OUT="$(SPAWN_BOX='a b' bash "$SW" claude auto "$T_TMP/wd" 2>&1)"; RC=$?
eq "3. a SPAWN_BOX that is not one box id: usage exit 2" 2 "$RC"

# 4.
{ rows "$HERE_BOX" 8 100; echo "c-002 $OTHER"; } | set_rows
rm -f "$T_TMP/remote.calls"
OUT="$(REMOTE_RC=5 bash "$SW" claude auto "$T_TMP/wd" 2>&1)"; RC=$?
check "4. the remote does not answer: asked it, then starts here" \
  bash -c '[ "$1" = 5 ] && [[ "$2" == *"no tmux session"* ]] && [ -e "$3" ]' _ "$RC" "$OUT" "$T_TMP/remote.calls"
has "4. ... with a WARN on stderr" "WARN the spawn on $OTHER did not start (spawn-remote exit 5" "$OUT"
spawn; check "4. CONTROL the remote answers: its line" went_there
hasnt "4. CONTROL ... and no placement WARN (spool-env may WARN about a stale bin)" "WARN the spawn on" "$OUT"
OUT="$(SPAWN_BOX=$OTHER REMOTE_RC=5 bash "$SW" claude auto "$T_TMP/wd" 2>&1)"; RC=$?
eq "4. an explicit SPAWN_BOX does not fall back: exit 8" 8 "$RC"

# 5. c-001..c-003 and the lease.conf ids are role seats
conf 'seats=c-077 c-078 c-079'
{ printf 'c-001 %s\nc-002 %s\nc-003 %s\nc-077 %s\n' "$HERE_BOX" "$HERE_BOX" "$HERE_BOX" "$HERE_BOX"; rows "$OTHER" 1 200; } | set_rows
spawn; check "5. 4 role seats here, 1 build lane there: stays here" went_here
load="$(FMT=json "$T_TMP/bin/map" 2>/dev/null | jq -c --arg b "$HERE_BOX" '.load[] | select(.box == $b) | [.busy, .seats]')"
eq "5. here: busy 0, seats 4" "[0,4]" "$load"
{ rows "$HERE_BOX" 4 100; rows "$OTHER" 1 200; } | set_rows
spawn; check "5. CONTROL 4 build lanes here, 1 there: starts there" went_there
conf

# 6. the header
{ rows "$HERE_BOX" 2 100; echo "c-001 $HERE_BOX"; rows "$OTHER" 8 200; } | set_rows
hdr="$(FMT=table "$T_TMP/bin/map" 2>/dev/null)"
has "6. header: this box, busy, seats, mem from meminfo" "BOX $HERE_BOX (here)  busy 2  seats 1  mem 4.0G" "$hdr"
has "6. header: the other box (no report), mem ?, read from its rows" "BOX $OTHER  busy 8  seats 0  mem ?  (rows < 2h)" "$hdr"
eq "6. header lines come first, one per box" "BOX BOX AGENT@BOX" "$(head -3 <<<"$hdr" | awk '{printf "%s%s", (NR > 1 ? " " : ""), $1}')"
hasnt "6. CONTROL a box outside lease.conf with no row is not listed" "BOX box-c" "$hdr"
conf "LEASE_PRIORITY_ORCH=$OTHER,box-c"
has "6. ... and is listed once lease.conf ranks it, marked no live row" "BOX box-c  busy 0  seats 0  mem ?  (no live row)" \
  "$(FMT=table "$T_TMP/bin/map" 2>/dev/null)"
conf

# 7. guards (CONTROL for the down box: 1. CONTROL, the same load plus one seat there)
{ rows "$HERE_BOX" 8 100; } | set_rows
spawn; check "7. a box with no live row at all is down: stays here" went_here
{ rows "$HERE_BOX" 8 100; echo "c-002 $OTHER"; } | set_rows
spawn c-150; check "7. an explicit TITLE never moves" went_here
echo "c-001@$OTHER 1" > "$SPOOL_ROOT/dispatch/lease.orch"
spawn; check "7. the orch lease is held on another box: stays here (its serve would refuse us)" went_here
echo "c-001@$HERE_BOX 1" > "$SPOOL_ROOT/dispatch/lease.orch"
conf; grep -v LEASE_FLEET "$SPOOL_ROOT/dispatch/lease.conf" > "$T_TMP/c" && mv "$T_TMP/c" "$SPOOL_ROOT/dispatch/lease.conf"
OUT="$(SPAWN_PLACE_MAP_CMD="touch $T_TMP/map.called" bash "$SW" claude auto "$T_TMP/wd" 2>&1)"; RC=$?
check "7. no fleet: the lane map is never called" test ! -e "$T_TMP/map.called"
conf
OUT="$(SPAWN_PLACE_MAP_CMD="touch $T_TMP/map.called" bash "$SW" claude auto "$T_TMP/wd" 2>&1)"; RC=$?
check "7. CONTROL in a fleet it is" test -e "$T_TMP/map.called"
has "7. ... and an unreadable map stays here with a WARN" "WARN no lane map load" "$OUT"

# load <box> <field>: one field of a box's load, as the placement reads it
load() { FMT=json "$T_TMP/bin/map" 2>/dev/null | jq -c --arg b "$1" ".load[] | select(.box == \$b) | $2"; }

# 8. long-running lanes
{ rows "$HERE_BOX" 2 100 10800; report "$OTHER" $((32 * G)) 60 c-200; rows "$OTHER" 1 200 10800; } | set_rows
eq "8. here: 2 lanes 3 h old with live panes are busy 2" 2 "$(load "$HERE_BOX" .busy)"
eq "8. there: its report counts a lane 3 h old, busy 1" 1 "$(load "$OTHER" .busy)"
spawn; check "8. 2 busy here, 1 there: starts there" went_there
panes "1 c-100@sat build" "1 c-101@sat build"
eq "8. CONTROL the same rows with dead panes: busy 0 here" 0 "$(load "$HERE_BOX" .busy)"
spawn; check "8. CONTROL ... and stays here" went_here

# 9. finished lanes
{ rows "$HERE_BOX" 4 100 600; report "$OTHER" $((32 * G)) 60 c-200; rows "$OTHER" 1 200 60; } | set_rows
panes
eq "9. 4 rows still live, written 10 min ago, no pane left: busy 0 here" 0 "$(load "$HERE_BOX" .busy)"
spawn; check "9. 0 busy here, 1 there: stays here" went_here
{ rows "$HERE_BOX" 4 100 600; report "$OTHER" $((32 * G)) 60 c-200; rows "$OTHER" 1 200 60; } | set_rows
spawn; check "9. CONTROL the same rows with their panes alive (busy 4): starts there" went_there
{ report "$OTHER" $((32 * G)) 300 c-200,c-201,c-202; rows "$OTHER" 1 201 120 "done"; rows "$OTHER" 1 205 30; rows "$OTHER" 1 202 400 "done"; } | set_rows
eq "9. there: report 3, minus c-201 done after it, plus c-205 live after it (c-202 done before: ignored)" 3 "$(load "$OTHER" .busy)"

# 10. memory breaks a tie
{ rows "$HERE_BOX" 2 100; report "$OTHER" $((32 * G)) 60 c-200,c-201; } | set_rows
spawn; check "10. 2 busy each, 32G there vs 4G here: starts there" went_there
{ rows "$HERE_BOX" 2 100; report "$OTHER" $((4 * G)) 60 c-200,c-201; } | set_rows
spawn; check "10. CONTROL 2 busy each, the same 4G: stays here" went_here
{ rows "$HERE_BOX" 2 100; report "$OTHER" $((32 * G)) 60 c-200,c-201,c-202; } | set_rows
spawn; check "10. memory never beats a lower busy count: 2 here, 3 there with 32G: here" went_here

# 11. the low-memory floor
{ rows "$HERE_BOX" 5 100; report "$OTHER" $((1 * G)) 60 ""; } | set_rows
spawn; check "11. idle there but 1G free (floor 4096 MB): skipped, stays here" went_here
rm -f "$T_TMP/remote.calls"
OUT="$(SPAWN_MEM_FLOOR_MB=512 bash "$SW" claude auto "$T_TMP/wd" 2>&1)"; RC=$?
check "11. CONTROL a 512 MB floor: starts there" went_there
{ rows "$HERE_BOX" 1 100; report "$OTHER" $((32 * G)) 60 c-200,c-201,c-202; } | set_rows
rm -f "$T_TMP/remote.calls"
OUT="$(SPAWN_MEM_FLOOR_MB=8192 bash "$SW" claude auto "$T_TMP/wd" 2>&1)"; RC=$?
check "11. this box under the floor (4G < 8G): the busier box with room wins" went_there
OUT="$(SPAWN_MEM_FLOOR_MB=lots bash "$SW" claude auto "$T_TMP/wd" 2>&1)"; RC=$?
eq "11. a SPAWN_MEM_FLOOR_MB that is not a number: usage exit 2" 2 "$RC"

# 12. the report
rm -f "$T_TMP/hub.puts"
{ rows "$HERE_BOX" 1 100; echo "c-001 $HERE_BOX"; report "$OTHER" $((32 * G)) 60 c-200; } | set_rows
hdr="$(FMT=table "$T_TMP/bin/map" 2>/dev/null)"
has "12. this box publishes its BOX-0 row: free kB and its live pane ids" \
  "lane --fleet main --agent BOX-0 --box $HERE_BOX --scope mem_kb=4194304 cli=$ALL_KINDS ws=- live=c-001,c-100 --state live" "$(cat "$T_TMP/hub.puts" 2>/dev/null)"
has "12. the header shows the other box's mem from its report" "BOX $OTHER  busy 1  seats 0  mem 32.0G" "$hdr"
hasnt "12. BOX-0 is never a lane in the table" "BOX-0" "$hdr"
eq "12. ... nor in the json lanes" "[]" "$(FMT=json "$T_TMP/bin/map" 2>/dev/null | jq -c '[.lanes[] | select(.agent_id == "BOX-0")]')"
rm -f "$T_TMP/hub.puts"
{ rows "$HERE_BOX" 1 100; report "$HERE_BOX" 1 120 c-100; } | set_rows
FMT=table "$T_TMP/bin/map" >/dev/null 2>&1
check "12. a report of this box 2 min old is not rewritten" test ! -e "$T_TMP/hub.puts"
{ rows "$HERE_BOX" 1 100; report "$HERE_BOX" 1 400 c-100; } | set_rows
FMT=table "$T_TMP/bin/map" >/dev/null 2>&1
check "12. CONTROL one 400 s old is" test -s "$T_TMP/hub.puts"
{ rows "$HERE_BOX" 1 100; report "$OTHER" $((32 * G)) 4000 c-200,c-201,c-202; rows "$OTHER" 1 200 60; } | set_rows
eq "12. a report over an hour old is not read: the other box falls back to its rows" '[1,"?","rows"]' "$(load "$OTHER" '[.busy, .mem, .src]')"

# 13. vendor CLI: the kind goes only where its CLI is (here: no agy)
NO_AGY="echo claude,grok,qwen,mistral"
# report_cli <box> <cli value> <age_s> <ids>: a BOX-0 row that publishes cli=
report_cli() { printf 'BOX-0 %s %s live mem_kb=%s cli=%s live=%s\n' "$1" "$3" $((32 * G)) "$2" "$4"; }
spawn_k() {  # KIND [env...] -> OUT, RC
  local kind="$1"; shift
  rm -f "$T_TMP/remote.calls"
  OUT="$(env "$@" bash "$SW" "$kind" auto "$T_TMP/wd" 2>&1)"; RC=$?
}
went_there_k() { [ "$RC" = 0 ] && [[ "$OUT" == *"c-200@$OTHER %9"* ]] && grep -q -- "--box $OTHER $1 auto $T_TMP/wd" "$T_TMP/remote.calls"; }
refused() { [ "$RC" = 13 ] && [[ "$OUT" == *"REFUSED"* ]] && [ ! -e "$T_TMP/remote.calls" ]; }
{ report_cli "$OTHER" claude,agy 60 c-200,c-201; } | set_rows
spawn_k agy SPOOL_VENDOR_CLIS_CMD="$NO_AGY"
check "13. agy, this box without agy (0 busy), the other with it (2 busy): starts there" went_there_k agy
spawn_k agy
check "13. CONTROL this box with agy: stays here (fewest busy)" went_here
spawn_k claude SPOOL_VENDOR_CLIS_CMD="$NO_AGY"
check "13. CONTROL claude, which this box has: stays here" went_here
eq "13. the map reads the other box's cli= back" '["claude","agy"]' "$(load "$OTHER" .clis)"
eq "13. ... and this box's from spool_vendor_clis" '["claude","grok","qwen","mistral"]' \
  "$(SPOOL_VENDOR_CLIS_CMD="$NO_AGY" load "$HERE_BOX" .clis)"
{ report_cli "$OTHER" claude 60 c-200; } | set_rows
spawn_k agy SPOOL_VENDOR_CLIS_CMD="$NO_AGY"
check "13. no box has agy: exit 13, nothing spawned, no remote request" refused
{ report_cli "$OTHER" - 60 c-200; } | set_rows
eq "13. cli=- is measured none" '[]' "$(load "$OTHER" .clis)"
{ report "$OTHER" $((32 * G)) 60 c-200,c-201; } | set_rows
eq "13. a report with no cli= is unknown" 'null' "$(load "$OTHER" .clis)"
spawn_k agy SPOOL_VENDOR_CLIS_CMD="$NO_AGY"
check "13. ... and stays a candidate: starts there" went_there_k agy
{ report_cli "$OTHER" claude 60 c-200; } | set_rows
spawn_k agy SPOOL_VENDOR_CLIS_CMD="$NO_AGY" SPAWN_BOX=local
check "13. SPAWN_BOX=local on a box without agy: exit 13" refused
spawn_k claude SPOOL_VENDOR_CLIS_CMD="$NO_AGY" SPAWN_BOX=local
check "13. CONTROL SPAWN_BOX=local with claude: starts here" went_here
spawn_k agy SPAWN_BOX="$OTHER"
check "13. SPAWN_BOX=<other> measured without agy: exit 13, no remote request" refused
{ report_cli "$OTHER" claude,agy 60 c-200; } | set_rows
spawn_k agy SPAWN_BOX="$OTHER"
check "13. CONTROL SPAWN_BOX=<other> with agy: starts there" went_there_k agy
{ report_cli "$OTHER" claude,agy 60 c-200,c-201; } | set_rows
spawn_k agy SPOOL_VENDOR_CLIS_CMD="$NO_AGY" SPAWN_BOX_PICK=1 SPAWN_BOX_PICK_CMD="echo pick=$HERE_BOX reason=below-low-mark"
check "13. the load target picks this box, which has no agy: overruled, starts there" went_there_k agy
has "13. ... with a WARN naming the pick" "WARN load target picked $HERE_BOX, which has no agy CLI" "$OUT"
spawn_k agy SPAWN_BOX_PICK=1 SPAWN_BOX_PICK_CMD="echo pick=$HERE_BOX reason=below-low-mark"
check "13. CONTROL the same pick with agy here: stays here" went_here
spawn_k agy SPAWN_BOX_PICK=1 SPAWN_BOX_PICK_CMD="echo pick=nokind reason=no box with room has a agy CLI"
check "13. the load target says pick=nokind: exit 13, nothing spawned, no remote request" refused
printf '#!/usr/bin/env bash\necho "pick=${BOX_PICK_KIND:-none}-box reason=stub"\n' > "$T_TMP/bin/pick-kind" && chmod +x "$T_TMP/bin/pick-kind"
spawn_k agy SPAWN_BOX_PICK=1 SPAWN_BOX_PICK_CMD="$T_TMP/bin/pick-kind"
check "13. the pick is told the kind (BOX_PICK_KIND=agy)" bash -c '[ "$1" = 0 ] && grep -q -- "--box agy-box agy auto" "$2"' _ "$RC" "$T_TMP/remote.calls"
{ rows "$HERE_BOX" 8 100; report_cli "$OTHER" claude,agy 60 c-200; } | set_rows
spawn_k agy REMOTE_RC=5 SPOOL_VENDOR_CLIS_CMD="$NO_AGY"
check "13. the remote spawn fails and this box has no agy: exit 13, not started here" \
  bash -c '[ "$1" = 13 ] && [[ "$2" == *REFUSED* ]] && [[ "$2" != *"no tmux session"* ]]' _ "$RC" "$OUT"
spawn_k agy REMOTE_RC=5
check "13. CONTROL with agy here: falls back here" bash -c '[ "$1" = 5 ] && [[ "$2" == *"no tmux session"* ]]' _ "$RC" "$OUT"
rm -f "$T_TMP/hub.puts"
{ rows "$HERE_BOX" 1 100; } | set_rows
SPOOL_VENDOR_CLIS_CMD="$NO_AGY" FMT=table "$T_TMP/bin/map" >/dev/null 2>&1
has "13. the BOX-0 row publishes this box's kinds" "--scope mem_kb=4194304 cli=claude,grok,qwen,mistral ws=- live=c-100" "$(cat "$T_TMP/hub.puts" 2>/dev/null)"
rm -f "$T_TMP/hub.puts"
SPOOL_VENDOR_CLIS_CMD=false FMT=table "$T_TMP/bin/map" >/dev/null 2>&1
has "13. CONTROL a probe that cannot measure publishes no cli=" "--scope mem_kb=4194304 ws=- live=c-100" "$(cat "$T_TMP/hub.puts" 2>/dev/null)"

# 14. weekly quota (SPL-2035): the BOX-0 row publishes this box's wk=; a pick
# that holds on it is exit 10 with the waiting reason, nothing spawned
rm -f "$T_TMP/hub.puts"
LANE_QUOTA_CMD="echo claude:96" SPOOL_VENDOR_CLIS_CMD="$NO_AGY" FMT=table "$T_TMP/bin/map" >/dev/null 2>&1
has "14. the BOX-0 row publishes this box's weekly usage" "--scope mem_kb=4194304 cli=claude,grok,qwen,mistral wk=claude:96 ws=- live=c-100" "$(cat "$T_TMP/hub.puts" 2>/dev/null)"
spawn_k claude SPAWN_BOX_PICK=1 SPAWN_BOX_PICK_CMD="echo pick=hold reason=waiting: claude weekly >= 90% on box-a, box-b: queue the lane, spawn nothing"
check "14. pick=hold on the weekly quota: exit 10, the reason on stderr, no remote request" \
  bash -c '[ "$1" = 10 ] && [[ "$2" == *"HOLD auto: waiting: claude weekly >= 90% on box-a, box-b"* ]] && [ ! -e "$3" ]' _ "$RC" "$OUT" "$T_TMP/remote.calls"

# 15. a late remote: its lane for the slug is already live there
printf '# brief\n' > "$T_TMP/brief.md"
slug_rows() {  # STATE SLUG: 8 busy here; c-740 on the other box, branch c-740-SLUG, in STATE
  { rows "$HERE_BOX" 8 100; echo "c-002 $OTHER"; echo "c-740 $OTHER 60 $1"; } | set_rows
  jq -c --arg b "c-740-$2" '.lanes |= map(if .agent_id == "c-740" then .branch = $b else . end)' "$ROWS" > "$ROWS.t" && mv "$ROWS.t" "$ROWS"
}
spawn_slug() {  # SLUG -> OUT, RC; the remote never answers (exit 5)
  rm -f "$T_TMP/remote.calls"
  OUT="$(REMOTE_RC=5 bash "$SW" claude auto "$T_TMP/wd" "$T_TMP/brief.md" "$1" 2>&1)"; RC=$?
}
slug_rows live c002-s143-r3-releases
spawn_slug c002-s143-r3-releases
check "15. no answer in time, but c-740 runs the slug there: exit 0, its line, not started here" \
  bash -c '[ "$1" = 0 ] && [[ "$2" == *"c-740@'"$OTHER"' -"* ]] && [[ "$2" != *"no tmux session"* ]] && [ -e "$3" ]' _ "$RC" "$OUT" "$T_TMP/remote.calls"
has "15. ... and says why on stderr" "c-740@$OTHER already runs slug c002-s143-r3-releases: not starting it again here" "$OUT"
spawn_slug C002_S143_R3_Releases
check "15. ... the slug is matched the way spawn-core names the branch" \
  bash -c '[ "$1" = 0 ] && [[ "$2" == *"c-740@'"$OTHER"' -"* ]]' _ "$RC" "$OUT"
slug_rows live c002-other-slug
spawn_slug c002-s143-r3-releases
check "15. CONTROL no lane with the slug in the map: the fallback still starts here" \
  bash -c '[ "$1" = 5 ] && [[ "$2" == *"no tmux session"* ]] && [[ "$2" == *"WARN the spawn on"* ]]' _ "$RC" "$OUT"
slug_rows "done" c002-s143-r3-releases
spawn_slug c002-s143-r3-releases
check "15. CONTROL a done lane with the slug does not block it: starts here" \
  bash -c '[ "$1" = 5 ] && [[ "$2" == *"no tmux session"* ]]' _ "$RC" "$OUT"
slug_rows live c002-s143-r3-releases
rm -f "$T_TMP/remote.calls"
OUT="$(REMOTE_RC=5 bash "$SW" claude auto "$T_TMP/wd" "$T_TMP/brief.md" 2>&1)"; RC=$?
check "15. CONTROL no slug given: nothing to match, starts here" \
  bash -c '[ "$1" = 5 ] && [[ "$2" == *"no tmux session"* ]]' _ "$RC" "$OUT"
slug_rows live c002-s143-r3-releases-2
spawn_slug c002-s143-r3-releases
check "15. its branch took a -<n> suffix (spawn-core: the name was taken): still its line, not started here" \
  bash -c '[ "$1" = 0 ] && [[ "$2" == *"c-740@'"$OTHER"' -"* ]] && [[ "$2" != *"no tmux session"* ]]' _ "$RC" "$OUT"
slug_rows live c002-s143-r3-releases-x
spawn_slug c002-s143-r3-releases
check "15. CONTROL another slug that only starts with it: starts here" \
  bash -c '[ "$1" = 5 ] && [[ "$2" == *"no tmux session"* ]]' _ "$RC" "$OUT"
# SPL-8593 (2026-12-19, a-523 on the other box, a-149 here): the far box
# answered after the wait, its lane not yet in the map. One read of the reply
# after the withdraw finds it: its line, exit 0, nothing starts here.
slug_rows live c002-other-slug
rm -f "$T_TMP/reply.calls"
OUT="$(REMOTE_TASK=0b1c2d3e-0000-5000-8000-000000000001 LATE_LINE="a-523@$OTHER %7" REMOTE_RC=5 \
  bash "$SW" claude auto "$T_TMP/wd" "$T_TMP/brief.md" c002-s143-r3-releases 2>&1)"; RC=$?
check "15. a reply that came after the wait: exit 0, the far seat's line, not started here" \
  bash -c '[ "$1" = 0 ] && [[ "$2" == *"a-523@'"$OTHER"' %7"* ]] && [[ "$2" != *"no tmux session"* ]] && [[ "$2" != *"starting here instead"* ]]' _ "$RC" "$OUT"
has "15. ... the reply was read for the filed task" "--reply --box $OTHER --task 0b1c2d3e-0000-5000-8000-000000000001" "$(cat "$T_TMP/reply.calls" 2>/dev/null)"
has "15. ... and says why on stderr" "answered after the wait (spawn-remote exit 5): a-523@$OTHER runs it there" "$OUT"
OUT="$(REMOTE_TASK=0b1c2d3e-0000-5000-8000-000000000001 REMOTE_RC=5 \
  bash "$SW" claude auto "$T_TMP/wd" "$T_TMP/brief.md" c002-s143-r3-releases 2>&1)"; RC=$?
check "15. CONTROL no reply and no live lane for the slug: the fallback still starts here" \
  bash -c '[ "$1" = 5 ] && [[ "$2" == *"no tmux session"* ]] && [[ "$2" == *"starting here instead"* ]]' _ "$RC" "$OUT"

# 16. the cordon on the paths without the pick (SPL-4318)
cordon() {  # BOX [SECONDS from now, default 3600]
  mkdir -p "$SPOOL_ROOT/dispatch/cordon"
  printf 'until=%s at=t by=test min=60\n' "$(( $(date +%s) + ${2:-3600} ))" > "$SPOOL_ROOT/dispatch/cordon/$1"
}
uncordon() { rm -rf "$SPOOL_ROOT/dispatch/cordon"; }
held() { [ "$RC" = 10 ] && [[ "$OUT" == *"HOLD auto: $1 is CORDONED"* ]] && [[ "$OUT" != *"no tmux session"* ]]; }
nopick=(SPAWN_BOX_PICK=1 "SPAWN_BOX_PICK_CMD=echo hub timeout")
{ rows "$HERE_BOX" 8 100; echo "c-002 $OTHER"; } | set_rows
spawn_k claude "${nopick[@]}"
check "16. CONTROL no pick line, no cordon: the busy count starts there" went_there
cordon "$OTHER"
spawn_k claude "${nopick[@]}"
check "16. path 1: no pick line, the lighter box cordoned: the busy count skips it, stays here" went_here
cordon "$HERE_BOX"
spawn_k claude "${nopick[@]}"
check "16. path 1: every box cordoned: exit 10, nothing spawned, no remote request" \
  bash -c '[ "$1" = 10 ] && [[ "$2" == *"is CORDONED"* ]] && [[ "$2" != *"no tmux session"* ]] && [ ! -e "$3" ]' _ "$RC" "$OUT" "$T_TMP/remote.calls"
uncordon
spawn_k claude "${nopick[@]}" "SPAWN_PLACE_MAP_CMD=echo {}"
check "16. CONTROL path 1: no lane map load, no cordon: starts here with a WARN" \
  bash -c '[ "$1" = 5 ] && [[ "$2" == *"WARN no lane map load"* ]]' _ "$RC" "$OUT"
cordon "$HERE_BOX"
spawn_k claude "${nopick[@]}" "SPAWN_PLACE_MAP_CMD=echo {}"
# SPL-9887: a retry, never a CORDONED hold (the placer sends the text to the hub, where it let
# lower priorities start before a priority 1 job). RED on 497ac11d0d: "... is CORDONED (...) and there is no lane map load".
check "16. path 1: no lane map load, this box cordoned: exit 10, not started here, no CORDONED hold, the text says the map was not read" \
  bash -c '[ "$1" = 10 ] && [[ "$2" == *"HOLD auto: $3 could not read the lane map, so it picked no other box"*"tried again next tick. Queue it; nothing was spawned."* ]] &&
    [[ "$2" != *CORDONED* && "$2" != *"no tmux session"* ]]' _ "$RC" "$OUT" "$HERE_BOX"
spawn_k claude "${nopick[@]}" "SPAWN_PLACE_MAP_CMD=false"
check "16. path 1: the map command fails, this box cordoned: the same retry" \
  bash -c '[ "$1" = 10 ] && [[ "$2" == *"could not read the lane map"* && "$2" != *CORDONED* ]]' _ "$RC" "$OUT"
uncordon
echo "c-001@$OTHER 1" > "$SPOOL_ROOT/dispatch/lease.orch"
spawn; check "16. CONTROL path 2: the orch lease on another box, no cordon: stays here" went_here
cordon "$HERE_BOX" -60
spawn; check "16. CONTROL path 2: an expired cordon is none: stays here" went_here
cordon "$HERE_BOX"
spawn; check "16. path 2: the orch lease on another box, this box cordoned: exit 10, nothing spawned" held "$HERE_BOX"
uncordon
echo "c-001@$HERE_BOX 1" > "$SPOOL_ROOT/dispatch/lease.orch"
rm -f "$T_TMP/remote.calls"
OUT="$(REMOTE_RC=5 bash "$SW" claude auto "$T_TMP/wd" 2>&1)"; RC=$?
check "16. CONTROL path 3: the remote spawn fails, no cordon: falls back here" \
  bash -c '[ "$1" = 5 ] && [[ "$2" == *"no tmux session"* ]]' _ "$RC" "$OUT"
cordon "$HERE_BOX"
rm -f "$T_TMP/remote.calls"
OUT="$(REMOTE_RC=5 bash "$SW" claude auto "$T_TMP/wd" 2>&1)"; RC=$?
check "16. path 3: the remote spawn fails, this box cordoned: exit 10, not started here" \
  bash -c '[ "$1" = 10 ] && [[ "$2" == *"HOLD auto: '"$HERE_BOX"' is CORDONED"* ]] && [[ "$2" != *"no tmux session"* ]] && [ -e "$3" ]' _ "$RC" "$OUT" "$T_TMP/remote.calls"
uncordon

# 17. SPL-4380: the cordon read where it is written, and a named id honours it
FUT=$(( $(date +%s) + 3600 )) PAST=$(( $(date +%s) - 60 ))
echo "c-001@$OTHER 1" > "$SPOOL_ROOT/dispatch/lease.orch"
pub() {  # [cordon= value]: OTHER's BOX-0 row, as its lane map publishes it
  { rows "$OTHER" 1 300; echo "BOX-0 $OTHER 30 live mem_kb=8388608${1:+ cordon=$1} live=c-300"; } | set_rows
}
pub; spawn; check "17. W3 CONTROL path 2: the holder's BOX-0 row has no cordon=: stays here" went_here
pub "$HERE_BOX:$PAST"; spawn; check "17. W3 CONTROL path 2: an expired published cordon is none: stays here" went_here
pub "$HERE_BOX:$FUT"; spawn
check "17. W3 path 2: no marker here, the holder's BOX-0 row cordons this box: exit 10, nothing spawned" held "$HERE_BOX"
refused() { [ "$RC" = 10 ] && [[ "$OUT" == *"REFUSED $1: $HERE_BOX is CORDONED"* ]] &&
  [[ "$OUT" == *"BOX=$HERE_BOX CORDON_CMD=off DRY_RUN=0 ./run -a do_spl_box_cordon"* ]] && [[ "$OUT" != *"no tmux session"* ]] &&
  [ ! -e "$SPOOL_ROOT/c-5${1#c-5}/inbox" ]; }
pub; spawn c-501; check "17. W4 CONTROL a new named id, no cordon: starts here" went_here
cordon "$HERE_BOX"
spawn c-502; check "17. W4 a new named id, this box cordoned here: refused, exit 10, the lift action named" refused c-502
uncordon
pub "$HERE_BOX:$FUT"
spawn c-503; check "17. W4 a new named id, this box cordoned by the holder's BOX-0 row: refused, exit 10" refused c-503
cordon "$HERE_BOX"
mkdir -p "$SPOOL_ROOT/c-504/inbox"
rm -f "$T_TMP/remote.calls"
OUT="$(SPAWN_REUSE_ID=1 bash "$SW" claude c-504 "$T_TMP/wd" 2>&1)"; RC=$?
check "17. W4 a respawn (SPAWN_REUSE_ID=1) on a cordoned box is not refused: it starts here" went_here
uncordon
echo "c-001@$HERE_BOX 1" > "$SPOOL_ROOT/dispatch/lease.orch"

# 18. SPL-5397: the vendor CLI on every path that starts here
nocli() { [ "$RC" = 13 ] && [[ "$OUT" == *"REFUSED $1 (agy) on $HERE_BOX: the lane would start here and this box has no agy CLI"* ]] &&
  [[ "$OUT" != *"no tmux session"* ]] && [ ! -e "$T_TMP/remote.calls" ]; }
here_k() { [ "$RC" = 5 ] && [[ "$OUT" == *"no tmux session"* ]] && [ ! -e "$T_TMP/remote.calls" ]; }
{ rows "$HERE_BOX" 1 100; report_cli "$OTHER" claude,agy 60 c-200; } | set_rows
echo "c-001@$OTHER 1" > "$SPOOL_ROOT/dispatch/lease.orch"
spawn_k agy SPOOL_VENDOR_CLIS_CMD="$NO_AGY"
check "18. the orch lease on another box, this box without agy: exit 13, nothing started (a-494)" nocli auto
spawn_k agy
check "18. CONTROL the orch lease on another box, agy here: starts here" here_k
echo "c-001@$HERE_BOX 1" > "$SPOOL_ROOT/dispatch/lease.orch"
grep -v LEASE_FLEET "$SPOOL_ROOT/dispatch/lease.conf" > "$T_TMP/c" && mv "$T_TMP/c" "$SPOOL_ROOT/dispatch/lease.conf"
spawn_k agy SPOOL_VENDOR_CLIS_CMD="$NO_AGY"
check "18. no fleet, this box without agy: exit 13, nothing started" nocli auto
spawn_k agy
check "18. CONTROL no fleet, agy here: starts here" here_k
conf
rm -f "$T_TMP/remote.calls"
OUT="$(SPOOL_VENDOR_CLIS_CMD="$NO_AGY" bash "$SW" agy a-605 "$T_TMP/wd" 2>&1)"; RC=$?
check "18. a named TITLE, this box without agy: exit 13, nothing started" nocli a-605
OUT="$(bash "$SW" agy a-606 "$T_TMP/wd" 2>&1)"; RC=$?
check "18. CONTROL a named TITLE, agy here: starts here" here_k
mkdir -p "$SPOOL_ROOT/a-607/inbox"
OUT="$(SPAWN_REUSE_ID=1 SPOOL_VENDOR_CLIS_CMD="$NO_AGY" bash "$SW" agy a-607 "$T_TMP/wd" 2>&1)"; RC=$?
check "18. a respawn (SPAWN_REUSE_ID=1), this box without agy: exit 13, nothing started" nocli a-607
OUT="$(SPAWN_REUSE_ID=1 bash "$SW" agy a-607 "$T_TMP/wd" 2>&1)"; RC=$?
check "18. CONTROL a respawn, agy here: starts here" here_k
# The busy count picks this box from a map measured with agy; the measurement at launch has none (a flaky
# or changed CLI between the two reads): the guard still refuses. FLIP: 1st call with agy, then without.
printf '#!/usr/bin/env bash\nf="%s/flip.n"; n=$(cat "$f" 2>/dev/null || echo 0); echo $((n + 1)) > "$f"\n[ "$n" = 0 ] && echo claude,agy || echo claude\n' "$T_TMP" > "$T_TMP/flip"
{ rows "$HERE_BOX" 0 100; report_cli "$OTHER" claude,agy 60 c-200,c-201; } | set_rows
rm -f "$T_TMP/flip.n"; spawn_k agy SPOOL_VENDOR_CLIS_CMD="bash $T_TMP/flip"
check "18. the busy count picks this box (0 busy, 2 there), then this box has no agy: exit 13, nothing started" nocli auto
rm -f "$T_TMP/flip.n"; spawn_k agy
check "18. CONTROL the same busy pick, agy here: starts here" here_k

t_done
