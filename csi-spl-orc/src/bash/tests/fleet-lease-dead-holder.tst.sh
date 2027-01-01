#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-3345, the orch lease on a dead holder seat (c-001's call, msg
#          aee024ef, 2026-10-25). sat's lease.log: 11:01:45Z sat's c-001 sat
#          on its claude session limit and the SPL-2892 HANDOFF wrote the orch
#          row to c-001@pc, a seat with no process, no window and no agents
#          record on pc. pc never renewed it, sat re-launched its in-place
#          grok switch every ~2 min (20 tries to 11:49Z, grok on its weekly
#          limit, agy "no pick", claude2 dormant) and the hub named the dead
#          seat for 45 min. Two stubbed machines, sat (ranked first) and pc:
#   1. RED CONTROL: sat's seats on a far-off limit hand both rows to pc,
#      whose role seats have no process. pc hands each row to the next box
#      of the ranking (sat, whose seat exists) on its next tick past
#      LEASE_DEAD_WAIT, and no row moves again (one hop each way, no
#      ping-pong); pc launches no in-place switch of a seat it does not
#      have (before SPL-3345 the rows stayed on c-001@pc / c-002@pc)
#   2. a dead seat under a rotation hold (rotate.hold names it) is a planned
#      gap: no dead handoff
#   3. the limit loop: sat holds orch, its seat on a limit 50 min away, the
#      grok switch fails. After the first failed switch the next one waits
#      LEASE_SWITCH_LIMIT_RETRY (900 s), not LEASE_SWITCH_RETRY (120 s), and
#      lease.log says once that the seat is on a vendor limit until the
#      reset; the NO-LOCAL-AGENT line names the reset
#   4. LEASE_HANDOFF=0 turns the dead handoff off
#   5. SPL-7377 (cause measured in SPL-7895: two boxes with dead seats, both
#      beating healthy, passed the orch row 10 times on 2026-12-06 and nobody
#      was told): a box whose role seat the roster does not name cannot take
#      the role. Both seats dead: ONE alert within 2 ticks, the row never moves
#   6. the roster still names both (a dead seat leaves it up to an hour later):
#      one hop out, one back, ONE alert, no second round
#   7. CONTROL: the other box's seat is named: the row goes there, no alert
#   8. the holder's box is off: the first healthy box with no able seat raises
#      the alert once per episode, a third box nothing; CONTROLS: the holder's
#      box beats healthy, the row is fresh, another box's seat may still take it
#   9. SPL-9974 (2026-12-29 07:59:01Z: sat's limit HANDOFF wrote orch to a box
#      off for 2 h, nobody acted for 7 min): the limit hand-off passes over a
#      silent box; CONTROL: all alive = the first ranked; none alive = the row
#      stays, HANDOFF-NONE once; a box that beats while its seat is on a limit
#      too still gets the row (one hop, then the stale path); the take-over
#      notice names the box that handed over, not the box that was off
#  10. SPL-10288: the cost of this file: the small tools its ticks start are
#      counted, never timed; CONTROL: ticks with the real tools start many more
#      and leave the same rows and the same lease.log
#  Fixtures only in a mktemp root: the test refuses to run where its roots
#  could reach the live /var/spool-hub.
#------------------------------------------------------------------------------
set -uo pipefail
export SPOOL_TEST=1  # SPL-10288: off, as in the suite: the real ./run jobs the lease starts beside its tick
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
SRC="${LEASE_SRC:-$PROJ_ROOT/src/bash/run/spl-dispatch-lease.func.sh}"
FX="$TEST_DIR/fixtures/fleet-lease"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
case "$(readlink -f "$T")" in /var/spool-hub|/var/spool-hub/*) echo "FAIL: refusing to run inside the live spool root ($T)"; exit 1 ;; esac
mkdir -p "$T/bin"

cat >"$T/bin/send" <<'STUB'
#!/bin/sh
to="" body=""
while [ $# -gt 0 ]; do case "$1" in --to) to="$2"; shift 2 ;; --body) body="$2"; shift 2 ;; *) shift ;; esac; done
echo "$to :: $body" >>"$SENT"
STUB
# the hub stub of fleet-lease.tst.sh: "holder gen at box" per fleet+role (box = who wrote it), HUB_NOW its clock
cat >"$T/bin/hub" <<'STUB'
#!/bin/sh
shift
fleet="" role="" holder="" ifgen=""
while [ $# -gt 0 ]; do case "$1" in --fleet) fleet="$2";; --role) role="$2";; --holder) holder="$2";; --if-gen) ifgen="$2";; esac; shift 2; done
f="$HUB_DIR/$fleet.$role"; h="" g=0 at=0 b=""
[ -s "$f" ] && read -r h g at b <"$f"
won=false
if [ -n "$holder" ] && [ "$ifgen" = "$g" ]; then g=$((g + 1)); h="$holder"; at="$HUB_NOW" b="$LEASE_MACHINE"; echo "$h $g $at $b" >"$f"; won=true; fi
age=-1; [ "$g" -gt 0 ] && age=$((HUB_NOW - at))
printf '{"fleet":"%s","role":"%s","holder":"%s","box":"%s","gen":%s,"age_s":%s,"won":%s}\n' "$fleet" "$role" "$h" "$b" "$g" "$age" "$won"
STUB
printf '#!/bin/sh\nf="$PANE_DIR/$1"; [ -e "$f" ] || exit 1; exec cat "$f"\n' >"$T/bin/pane"
printf '#!/bin/sh\nf="$TR_DIR/$1"; [ -e "$f" ] || exit 1; exec cat "$f"\n' >"$T/bin/tr"
printf '#!/bin/sh\ncat >>"%s/owner-dm"\n' "$T" >"$T/bin/dm"
# the in-place switch (do_spl_role_failover) as it ran on 2026-10-25: every
# vendor skipped, the seat unchanged; one line per launch
cat >"$T/bin/switch" <<'STUB'
#!/bin/sh
echo "$ROLE_FAILOVER_ROLE $ROLE_FAILOVER_SEAT silent=$ROLE_FAILOVER_SILENT" >>"$(dirname "$SPOOL_ROOT")/switches"
exit 0
STUB
chmod +x "$T/bin/"*

# one tick (SPL-10288): the plain forms of six tiny tools are answered by the
# tick's own shell with the same output and no process; any other form runs the
# real tool. The hub stub runs in a subshell, not in a new sh.
cat >"$T/tick.sh" <<'TICK'
set -uo pipefail
do_log() { echo "$*"; }
date() {
  case "$#:$*" in
    1:+%s%N) local t="${EPOCHREALTIME/[.,]/}"; echo "${t}000" ;;
    *%N*) command date "$@" ;;
    1:+*) printf "%(${1:1})T\n" -1 ;;
    "2:-u +"*) TZ=UTC0 printf "%(${2:1})T\n" -1 ;;
    "4:-u -d @"*) if [[ "$3" =~ ^@[0-9]+$ && "$4" == +* ]]; then TZ=UTC0 printf "%(${4:1})T\n" "${3:1}"; else command date "$@"; fi ;;
    *) command date "$@" ;;
  esac
}
dirname() { if [[ $# == 1 && "$1" == /*/*[^/] && "$1" != *//* ]]; then echo "${1%/*}"; else command dirname "$@"; fi; }
basename() { if [[ $# == 1 && "$1" == /*[^/] ]]; then echo "${1##*/}"; else command basename "$@"; fi; }
# rm -f of files that are not there: nothing to start a process for
rm() {
  local f
  [[ "${1:-}" == -f ]] || { command rm "$@"; return; }
  for f in "${@:2}"; do [[ "$f" == -* || -e "$f" || -L "$f" ]] && { command rm "$@"; return; }; done
  return 0
}
# sort -n of no line or one line, sed -n 1p
sort() {
  [[ "$*" == -n ]] || { command sort "$@"; return; }
  local -a l; mapfile -t l
  if (( ${#l[@]} > 1 )); then printf '%s\n' "${l[@]}" | command sort -n; elif (( ${#l[@]} )); then echo "${l[0]}"; fi
}
sed() {
  [[ "$*" == "-n 1p" ]] || { command sed "$@"; return; }
  local -a l; mapfile -t l
  (( ${#l[@]} == 0 )) || printf '%s\n' "${l[0]}"
}
eval "function $LEASE_HUB_CMD() ( source '$LEASE_HUB_CMD' )"
[[ -z "${TICK_PLAIN:-}" ]] || unset -f date dirname basename rm sort sed
source "$SRC"
spl_lease_init && spl_lease_ids master failover orch && spl_fleet_ids && spl_fleet_hub_init && spl_lease_fleet_tick
TICK
# the box health limits, read from the cnf once: each tick read the 186 KB file 12 times
source "$PROJ_ROOT/lib/bash/funcs/spl-box-health.func.sh"
PROJ_PATH="$PROJ_ROOT" spl_box_health_cnf
export BOX_HEALTH_WINDOW_MIN=$((BH_WINDOW_S / 60)) BOX_HEALTH_MIN_BEAT_PCT="$BH_MIN_PCT" BOX_HEALTH_BEAT_S="$BH_BEAT_S" \
  BOX_HEALTH_MAX_GAP_S="$BH_MAX_GAP_S" BOX_HEALTH_HOLD_MIN=$((BH_HOLD_S / 60)) BOX_HEALTH_GOOD_BEATS="$BH_GOOD_BEATS"

# agent <machine> <pid> <id>
agent() { mkdir -p "$T/$1/proc/$2" "$T/$1/pane" "$T/$1/tr"; echo claude >"$T/$1/proc/$2/comm"; printf 'SPOOL_AGENT_ID=%s\0' "$3" >"$T/$1/proc/$2/environ"; cp "$FX/good-turn.jsonl" "$T/$1/tr/$2"; }
# on_limit <machine> <now> <reset> <id>...: the watchdog's S2 kind=limit verdict and its reset
on_limit() {
  local m="$1" now="$2" r="$3" id; shift 3
  mkdir -p "$T/$m/spool/dispatch/wd"
  for id in "$@"; do echo "HIT S2 $now" >"$T/$m/spool/dispatch/wd.$id"; echo "$r" >"$T/$m/spool/dispatch/wd/$id.limit"; done
}
# reset: sat runs every role seat; pc runs none (no process, no window)
reset() {
  rm -rf "${T:?}/sat" "${T:?}/pc" "${T:?}/hub" "${T:?}/owner-dm"; mkdir -p "$T/hub" "$T/pc/proc"
  agent sat 200 c-001; agent sat 201 c-002; agent sat 202 c-003
}

PRIO=sat,pc
# tick <machine> <hub-now> [env...]: one fleet tick on that machine
tick() {
  local m="$1" now="$2"; shift 2
  mkdir -p "$T/$m/spool"
  env PROJ_PATH="$PROJ_ROOT" SRC="$SRC" SPOOL_ROOT="$T/$m/spool" LEASE_PROC_ROOT="$T/$m/proc" LEASE_SEND="$T/bin/send" \
    LEASE_PANE_CMD="$T/bin/pane" PANE_DIR="$T/$m/pane" LEASE_TRANSCRIPT_CMD="$T/bin/tr" TR_DIR="$T/$m/tr" \
    LEASE_OWNER_CMD="$T/bin/dm" SENT="$T/$m/sent" LEASE_HUB_CMD="$T/bin/hub" HUB_DIR="$T/hub" HUB_NOW="$now" LEASE_NOW="$now" \
    LEASE_FLEET=main LEASE_MACHINE="$m" LEASE_PRIORITY="$PRIO" LEASE_LIMIT_TZ=Etc/GMT-3 LEASE_HOLDDOWN=0 \
    LEASE_ORCH=c-001 LEASE_MASTER=c-002 LEASE_FAILOVER=c-003 LEASE_SWITCH_RUN="$T/bin/switch" LEASE_SWITCH_SYNC=1 "$@" bash "$T/tick.sh" >>"$T/out" 2>&1
}
# both <hub-now> [env...]: sat ticks, then pc
both() { local n="$1"; shift; tick sat "$n" "$@"; tick pc "$n" "$@"; }
hubh() { cut -d' ' -f1 "$T/hub/main.$1" 2>/dev/null; }
hub2() { echo "$(hubh orch) $(hubh dispatch)"; }
logc() { grep -c -- "$2" "$T/$1/spool/dispatch/lease.log" 2>/dev/null || true; }
swc() { [[ -f "$T/$1/switches" ]] || { echo 0; return 0; }; grep -c -- "$2" "$T/$1/switches" || true; }
lease_log() { cat "$T/$1/spool/dispatch/lease.log" 2>&1; }
# the dead seat's clock starts at pc's first tick (100000): the hand-back
# comes on pc's first tick with the row, LEASE_DEAD_WAIT (60 s) already past

# --- 1. the 2026-10-25 picture: the row handed to a dead seat comes back --------
reset
both 100000
[[ "$(hub2)" == "c-001@sat c-002@sat" ]] || fail "1. setup: hub $(hub2) $(cat "$T/out")"
lim=$((100060 + 3000))
on_limit sat 100060 "$lim" c-001 c-002 c-003
tick sat 100060
[[ "$(hub2)" == "c-001@pc c-002@pc" && "$(logc sat 'HANDOFF orch: c-001 cannot act until')" == 1 ]] ||
  fail "1. setup: sat's limit HANDOFF did not write the rows to pc: hub $(hub2) $(lease_log sat)"
tick pc 100060
for n in 100120 100180 100240 100300 100360 100420 100480 100540 100600; do
  on_limit sat "$n" "$lim" c-001 c-002 c-003
  both "$n"
done
[[ "$(hub2)" == "c-001@sat c-002@sat" ]] &&
  pass "1. RED CONTROL: pc's role seats have no process: it hands orch and dispatch to the next box of the ranking (sat), not the dead c-001@pc / c-002@pc for 45 min" ||
  fail "1. dead holder: hub $(hub2) (pc: $(lease_log pc | tail -4))"
[[ "$(logc pc 'HANDOFF-DEAD orch: c-001 has no live process on pc')" == 1 && "$(logc pc 'HANDOFF-DEAD dispatch: c-002 has no live process on pc')" == 1 &&
   "$(logc sat 'HANDOFF orch')" == 1 && "$(logc sat 'HANDOFF dispatch')" == 1 ]] &&
  pass "1. one hop each way: pc logs ONE HANDOFF-DEAD per role, sat's limit HANDOFF never fires again (no ping-pong)" ||
  fail "1. hops: pc $(logc pc HANDOFF-DEAD) sat $(logc sat HANDOFF) $(lease_log pc)"
[[ "$(swc pc .)" == 0 && "$(logc pc 'SWITCH-DEAD orch: c-001 has no live process')" == 1 ]] &&
  pass "1. pc launches no in-place switch of a seat it does not have (SWITCH-DEAD logged once)" ||
  fail "1. pc switches: $(cat "$T/pc/switches" 2>&1) $(lease_log pc)"
t0="$(grep -m1 'HANDOFF-DEAD orch' "$T/pc/spool/dispatch/lease.log" >/dev/null && cut -d' ' -f3 "$T/hub/main.orch")"
[[ "$t0" =~ ^[0-9]+$ ]] && (( t0 - 100060 <= 120 )) &&
  pass "1. the row is back on sat $(( t0 - 100060 ))s after it was handed to the dead seat (bound: LEASE_DEAD_WAIT 60 s + one LEASE_PERIOD)" ||
  fail "1. hand-back time: row at '$t0'"

# --- 2. a rotation hold is a planned gap: no dead handoff --------------------------
reset
both 200000
on_limit sat 200060 $((200060 + 3000)) c-001 c-002 c-003
mkdir -p "$T/pc/spool/dispatch"
for n in 200060 200120 200180 200240; do
  echo "c-001 $((n - 10)) rid $$" >"$T/pc/spool/dispatch/rotate.hold"
  on_limit sat "$n" $((200060 + 3000)) c-001 c-002 c-003
  both "$n"
done
[[ "$(hubh orch)" == c-001@pc && "$(logc pc 'HANDOFF-DEAD orch')" == 0 ]] &&
  pass "2. a seat under a rotation hold (rotate.hold names c-001) is not dead: orch stays on c-001@pc" ||
  fail "2. hold: hub $(hubh orch) $(lease_log pc)"

# --- 3. the limit loop: one failed switch, then wait for the limit -----------------
reset
both 300000
lim=$((300060 + 3000))
for n in $(seq 300060 60 301020); do on_limit sat "$n" "$lim" c-001; tick sat "$n" LEASE_HANDOFF=0; done
[[ "$(hubh orch)" == c-001@sat && "$(swc sat '^orch c-001')" == 1 ]] &&
  pass "3. RED CONTROL: sat's only orch seat on a limit 50 min away, the grok switch failed: ONE switch in 960 s, not one per LEASE_SWITCH_RETRY (120 s)" ||
  fail "3. switches: $(swc sat '^orch c-001') $(cat "$T/sat/switches" 2>&1)"
[[ "$(logc sat "SWITCH-LIMIT orch: c-001 (claude) sits on a vendor limit until $(date -u -d "@$lim" +%FT%TZ)")" == 1 ]] &&
  pass "3. lease.log says once that c-001 sits on a vendor limit until the reset" || fail "3. log: $(lease_log sat)"
[[ "$(grep -c "NO-LOCAL-AGENT orch: .*vendor limit until $(date -u -d "@$lim" +%FT%TZ)" "$T/sat/spool/dispatch/lease.log")" == 1 ]] &&
  pass "3. the NO-LOCAL-AGENT line names the limit's reset" || fail "3. nolocal: $(grep NO-LOCAL "$T/sat/spool/dispatch/lease.log")"
on_limit sat 301200 "$lim" c-001; tick sat 301200 LEASE_HANDOFF=0
[[ "$(swc sat '^orch c-001')" == 2 ]] &&
  pass "3. past LEASE_SWITCH_LIMIT_RETRY (900 s) the switch is tried again" || fail "3. retry: $(cat "$T/sat/switches" 2>&1)"

# --- 4. LEASE_HANDOFF=0: no dead handoff --------------------------------------------
reset
both 400000
for n in 400060 400120 400180 400240; do on_limit sat "$n" $((400060 + 3000)) c-001 c-002 c-003; tick sat "$n"; tick pc "$n" LEASE_HANDOFF=0; done
[[ "$(hub2)" == "c-001@pc c-002@pc" && "$(logc pc HANDOFF-DEAD)" == 0 ]] &&
  pass "4. LEASE_HANDOFF=0 on pc turns the dead handoff off" || fail "4. off: hub $(hub2) $(lease_log pc)"

# --- 5-8. SPL-7377: judged by an able seat, not by the beats ------------------------
# the beats stub of fleet-lease-nolocal-hold.tst.sh; the roster stub prints $ROSTER
cat >"$T/bin/beats" <<'STUB'
#!/bin/sh
m="${4%m}"
jq -c --argjson now "$HUB_NOW" --argjson s "$((m * 60))" \
  '{rows: [.[] | select(.e <= $now and .e > $now - $s) | {box, beat_at: (.e | todate)}]}' "$BEATS"
STUB
printf '#!/bin/sh\n[ -s "$ROSTER" ] && exec cat "$ROSTER"\nexit 1\n' >"$T/bin/roster"
printf '#!/bin/sh\necho "$LEASE_MACHINE $HUB_NOW :: $(cat)" >>"$ALERTS"\n' >"$T/bin/alert"
chmod +x "$T/bin/"*
# beat_to <start> <end> <box>...: a beat every 15 s (40 of 60, healthy) from each box
beat_to() {
  local s="$1" e="$2" b; shift 2
  for b in "$@"; do jq -nc --arg b "$b" --argjson s "$s" --argjson e "$e" '[range($s; $e; 15) | {box: $b, e: .}]'; done | jq -s add >"$T/beats.json"
}
PRIO=sat,pc,ox
# dead <box>...: boxes whose role seats have no process; sat holds both rows at 500000
dead() {
  local m
  rm -rf "${T:?}/sat" "${T:?}/pc" "${T:?}/ox" "${T:?}/hub" "${T:?}/alerts" "${T:?}/owner-dm"; mkdir -p "$T/hub"
  echo "c-001@sat 7 500000" >"$T/hub/main.orch"; echo "c-002@sat 7 500000" >"$T/hub/main.dispatch"
  for m in sat pc ox; do mkdir -p "$T/$m/proc"; done
  for m in sat pc ox; do [[ " $* " == *" $m "* ]] || { agent "$m" 200 c-001; agent "$m" 201 c-002; agent "$m" 202 c-003; }; done
}
# t3 <box> <now> [env...]: tick with the beats, the roster and the alert stub
t3() {
  local m="$1" n="$2"; shift 2
  tick "$m" "$n" LEASE_BEATS_CMD="$T/bin/beats" BEATS="$T/beats.json" LEASE_HEALTH_TTL=0 LEASE_ROSTER_CMD="$T/bin/roster" ROSTER="$T/roster.json" \
    LEASE_ALERT=1 LEASE_ALERT_CMD="$T/bin/alert" ALERTS="$T/alerts" "$@"
}
al() { [[ -f "$T/alerts" ]] || { echo 0; return 0; }; grep -c -- "$1" "$T/alerts" || true; }
gen() { cut -d' ' -f2 "$T/hub/main.$1"; }
# run_to <from> <to> "<box>..." [step s, default 60]
run_to() { local n m; for (( n = $1; n <= $2; n += ${4:-60} )); do for m in $3; do t3 "$m" "$n"; done; done; }

beat_to 496000 503000 sat pc
# 5. both boxes' seats dead and gone from the roster, both boxes beat healthy
PRIO=sat,pc; dead sat pc; echo '{"sat":["c-777"],"pc":["c-778"]}' >"$T/roster.json"
run_to 500000 500060 "sat pc"
[[ "$(al 'NO-LOCAL-AGENT orch on sat') $(al 'NO-LOCAL-AGENT orch')" == "1 1" ]] &&
  pass "5. both boxes' orch seats dead, both beat healthy: ONE orch alert within 2 ticks (n=1 episode, 2 boxes)" || fail "5. alerts: $(cat "$T/alerts" 2>&1) $(lease_log sat)"
run_to 500160 501500 "sat pc" 120
[[ "$(gen orch) $(gen dispatch) $(hub2)" == "7 7 c-001@sat c-002@sat" && "$(logc sat HANDOFF-DEAD) $(logc pc HANDOFF-DEAD)" == "0 0" ]] &&
  pass "5. no ping-pong: over 25 min of ticks the rows were written 0 times (n=1)" || fail "5. moves: gen $(gen orch) $(gen dispatch) $(hub2)"
[[ "$(al 'NO-LOCAL-AGENT orch') $(al 'NO-LOCAL-AGENT dispatch')" == "1 1" ]] && pass "5. still ONE alert per role after 25 min" || fail "5. repeats: $(cat "$T/alerts")"
grep -q 'no other box can take it (pc: healthy, no able orch seat)' "$T/alerts" && pass "5. the alert says the other box beats but has no able seat" || fail "5. text: $(cat "$T/alerts")"
# 6. the roster still names both dead seats: the row itself shows it
dead sat pc; echo '{"sat":["c-001","c-002","c-003"],"pc":["c-001","c-002","c-003"]}' >"$T/roster.json"
run_to 500000 500180 "sat pc"; run_to 500300 501500 "sat pc" 120
[[ "$(gen orch) $(hubh orch) $(logc sat 'HANDOFF-DEAD orch') $(logc pc 'HANDOFF-DEAD orch')" == "9 c-001@sat 1 1" ]] &&
  pass "6. a roster that still names both dead seats: one hop out, one back, then the row stays (n=1 episode, 25 min)" || fail "6. moves: gen $(gen orch) $(hub2) sat $(logc sat HANDOFF-DEAD) pc $(logc pc HANDOFF-DEAD)"
[[ "$(al 'NO-LOCAL-AGENT orch') $(al 'NO-LOCAL-AGENT orch on sat')" == "1 1" ]] && pass "6. ONE alert, from the box the row came back to" || fail "6. alerts: $(cat "$T/alerts" 2>&1)"
agent pc 200 c-001; run_to 501560 501620 "sat pc"
[[ "$(hubh orch)" == c-001@pc ]] && pass "6. pc's seat is back: it takes the silent row itself, nobody has to hand it over" || fail "6. back: $(hub2) $(lease_log pc)"
# 7. CONTROL: pc's seat lives and the roster names it
dead sat; echo '{"pc":["g-001","c-002"]}' >"$T/roster.json"
run_to 500000 500120 "sat pc"
[[ "$(hubh orch) $(al 'NO-LOCAL-AGENT')" == "c-001@pc 0" ]] && pass "7. CONTROL: the next box's seat is in the roster (under another vendor's letter too): the row goes there, no alert" || fail "7. control: $(hub2) $(cat "$T/alerts" 2>&1)"
# 8. the holder's box is off
PRIO=sat,pc,ox; dead pc ox; beat_to 496000 500000 sat; cp "$T/beats.json" "$T/b1.json"; beat_to 496000 503000 pc ox; jq -s add "$T/b1.json" "$T/beats.json" >"$T/b2.json"; mv "$T/b2.json" "$T/beats.json"
echo '{"sat":["c-001","c-002"],"pc":["c-778"]}' >"$T/roster.json"
run_to 500060 500180 "pc ox"
[[ "$(al NO-LOCAL-AGENT)" == 0 ]] && pass "8. CONTROL: the row is silent LEASE_STALE (180 s) or less: nothing yet" || fail "8. early: $(cat "$T/alerts")"
run_to 500240 500300 "pc ox"; run_to 500420 501500 "pc ox" 120
[[ "$(al 'NO-LOCAL-AGENT orch on pc') $(al 'NO-LOCAL-AGENT dispatch on pc') $(al 'on ox')" == "1 1 0" && "$(head -1 "$T/alerts")" == "pc 500240 :: "* ]] &&
  pass "8. the holder's box is off and no box has an able seat: the first healthy box alerts once per role, at the first tick past LEASE_STALE, the third box not at all (n=1 episode, 24 min)" ||
  fail "8. off: $(cat "$T/alerts" 2>&1)"
echo "c-001@sat 8 501530" >"$T/hub/main.orch"; run_to 501560 501800 "pc ox"
[[ "$(al 'NO-LOCAL-AGENT orch on pc') $(al 'NO-LOCAL-AGENT dispatch on pc')" == "2 1" ]] && pass "8. renewed, then silent again: a new episode, one more alert for that role only" || fail "8. episode: $(cat "$T/alerts")"
dead pc ox; echo '{"sat":["c-001"],"pc":["c-778"],"ox":["c-001","c-002"]}' >"$T/roster.json"; run_to 500120 500720 "pc ox" 120
[[ "$(al NO-LOCAL-AGENT)" == 0 ]] && pass "8. CONTROL: the roster still names ox's seat: it may take the row, no alert yet" || fail "8. named: $(cat "$T/alerts")"
run_to 500780 500900 "pc ox"
[[ "$(al 'NO-LOCAL-AGENT orch on pc') $(al 'on ox')" == "1 0" ]] && pass "8. nobody took it in the time every able seat has had (LEASE_SILENT_ALERT, 780 s): the alert, whatever the roster says" || fail "8. bound: $(cat "$T/alerts" 2>&1)"
dead pc ox; beat_to 496000 503000 sat pc ox; echo '{"pc":["c-778"]}' >"$T/roster.json"; run_to 500120 501080 "pc ox" 120
[[ "$(al NO-LOCAL-AGENT)" == 0 ]] && pass "8. CONTROL: the holder's box beats healthy: its own alert is the one, the others say nothing" || fail "8. healthy holder: $(cat "$T/alerts")"

# 9. SPL-9974: pc ranks first, sat holds both roles and hits a limit an hour away
PRIO=pc,sat,ox
echo '{"sat":["c-001","c-002","c-003"],"pc":["c-001","c-002","c-003"],"ox":["c-001","c-002","c-003"]}' >"$T/roster.json"
# lim9 <box beating to the end>...: sat renews at 510000, then its limit; pc's last beat is 2 h old unless named
lim9() {
  dead; rm -f "$T/hub/"*; beat_to 502000 502800 pc; mv "$T/beats.json" "$T/b1.json"
  beat_to 506000 512000 "$@"; jq -s add "$T/b1.json" "$T/beats.json" >"$T/b2.json"; mv "$T/b2.json" "$T/beats.json"
  t3 sat 510000
  on_limit sat 510060 513600 c-001 c-002 c-003; t3 sat 510060
}
lim9 sat ox
[[ "$(hub2)" == "c-001@ox c-002@ox" ]] && pass "9. RED CONTROL: pc, ranked first, silent for 2 h: sat's limit hand-off gives orch and dispatch to ox, the next box that is alive" || fail "9. silent box: hub $(hub2) $(lease_log sat | tail -4)"
lim9 sat pc ox
[[ "$(hub2)" == "c-001@pc c-002@pc" ]] && pass "9. CONTROL: all alive: the rows go to pc, the first ranked" || fail "9. all alive: hub $(hub2) $(lease_log sat | tail -4)"
on_limit pc 510060 513600 c-001 c-002 c-003; t3 pc 510060; t3 pc 510120
[[ "$(hub2) $(gen orch) $(logc pc 'HANDOFF orch')" == "c-001@pc c-002@pc 2 0" ]] && pass "9. pc beats but its seats are on a limit too: it got the rows, renews nothing and hands nothing on (the stale path)" || fail "9. limited box: hub $(hub2) gen $(gen orch) $(lease_log pc | tail -4)"
lim9 sat; on_limit sat 510120 513600 c-001 c-002 c-003; t3 sat 510120
[[ "$(hub2) $(gen orch)" == "c-001@sat c-002@sat 1" && "$(logc sat 'HANDOFF-NONE orch: .*(pc: no beats, ox: no beats)') $(logc sat 'HANDOFF-NONE dispatch') $(logc sat 'NO-LOCAL-AGENT orch')" == "1 1 1" ]] &&
  pass "9. every other box off: sat keeps both rows, HANDOFF-NONE names the boxes once, NO-LOCAL-AGENT as before" || fail "9. none alive: hub $(hub2) gen $(gen orch) $(lease_log sat | tail -6)"
dead; beat_to 496000 503000 sat ox; echo "c-001@pc 8 500000 sat" >"$T/hub/main.orch"; t3 ox 500240
dm="$(cat "$T/owner-dm" 2>/dev/null)"
[[ "$(hubh orch)" == c-001@ox && "$dm" == *"c-001@ox took over, nobody renewed the role for 240s: sat handed it over because no orch seat on sat could act"* && "$dm" != *"@pc"* && "$dm" != *"box pc"* ]] &&
  pass "9. the take-over notice names sat, which handed the role over, and why; not pc, which was off" || fail "9. notice: hub $(hubh orch) '$dm'"

# 10. the cost: the first two rounds of case 6 (the hop out), its small tools counted
mkdir -p "$T/count"
for b in yq date dirname basename rm sort sed; do
  p="$(command -v "$b")" && printf '#!/bin/sh\necho %s >>"%s"\nexec %s "$@"\n' "$b" "$T/started" "$p" >"$T/count/$b"
done
chmod +x "$T/count/"*
PRIO=sat,pc; beat_to 496000 503000 sat pc
# cost [env...]: 4 ticks on a fresh world; N = tools started, R = the rows and both lease logs, the real-clock stamps out
cost() {
  local n m
  dead sat pc; echo '{"sat":["c-001","c-002"],"pc":["c-001","c-002"]}' >"$T/roster.json"; : >"$T/started"
  for n in 500000 500060; do for m in sat pc; do t3 "$m" "$n" PATH="$T/count:$PATH" "$@"; done; done
  N="$(wc -l <"$T/started")" R="$(cat "$T/hub/"* "$T"/{sat,pc}/spool/dispatch/lease.log 2>&1 | sed -E 's/^[0-9]{4}(-[0-9]{2}){2}T([0-9]{2}:){2}[0-9]{2}Z /<ts> /')"
}
cost; n1="$N" r1="$R" c1="$(sort "$T/started" | uniq -c | xargs)"
(( n1 <= 20 )) && pass "10. 4 ticks start at most 20 small tools" || fail "10. 4 ticks started $n1 small tools, more than 20: $c1"
cost TICK_PLAIN=1 BOX_HEALTH_{WINDOW_MIN,MIN_BEAT_PCT,BEAT_S,MAX_GAP_S,HOLD_MIN,GOOD_BEATS}=
(( N > 120 )) && [[ "$R" == "$r1" && "$R" == *HANDOFF-DEAD* ]] && pass "10. CONTROL: with the real tools the same ticks start more than 120 and leave the same rows and logs" ||
  fail "10. control: $N started; $(diff <(echo "$r1") <(echo "$R"))"

echo "---"
(( fails == 0 )) && { echo "ALL PASS"; exit 0; }
echo "$fails FAILED"; exit 1
