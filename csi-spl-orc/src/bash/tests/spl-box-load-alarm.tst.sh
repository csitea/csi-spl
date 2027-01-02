#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_box_load_alarm (SPL-9732, spec 157 4.19.10 J13) on a written
# intake-rounds.tsv, a fixed clock and a stub send. m<N> = minute N of the clock.
#   1. under the low mark: 14 min nothing, 15 one line with the numbers, the
#      next runs nothing, 60 min later how long it stands, in the range one all-clear
#   2. nothing that may run (After:, a pin, no row), no room, a cordon, the
#      window ceiling, a login that is out: no line; the login back: 15 min anew
#   3. over the upper mark: one line, the three heaviest lanes, no role seat
#   4. no line of the round for 10 min: one line, one when it is back; not after
#      the machine itself was off; the clock set back or a gap: no false line
#   5. a send that failed is sent by the next run; the same cause within 60 min
#      is not told twice; a dry run sends and writes nothing
#   6. the switch off, or reasons off: nothing; the cron script runs the action
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
D="$T/spool/dispatch" L="$T/spool/dispatch/intake-rounds.tsv" T0=1798621200  # 2026-12-30T09:00:00Z
CG="$T/cg/spl-lanes.slice"; mkdir -p "$D" "$T/login" "$CG"
printf 'LEASE_ORCH=g-001\n' >"$D/lease.conf"
printf '#!/usr/bin/env bash\n[ ! -e "%s/send-down" ] || exit 12\necho "$*" >>"%s/sent"\n' "$T" "$T" >"$T/send"
cnf() { printf 'env: {box: {intake: {per_box: {box-b: {%s}}}}}\n' "$1" >"$T/cnf.yaml"; }
reset() { rm -f "$D"/load-alarm* "$L"* "$T/sent" "$T/send-down" "$T/login/probe"; cnf 'reasons: true, load_alarm: true'; }
# round MIN LOAD [ROOM] [ENDED] [REASON]: one round of box-b, marks 70..85; REASON "" = no row
round() {
  local at; at="$(date -u -d "@$((T0 + $1 * 60))" +%FT%TZ)"
  printf '%s\tROUND\tbox-b\t%s\t70\t85\t0\t%s\t%s\t0\t1\t%s\n' "$at" "$2" "$2" "${3:-yes}" "${4:--}" >>"$L"
  [[ -z "${5-$REST}" ]] || printf '%s\tROW\tbox-b\t73100020-0000-4000-8000-000000000001\t2\tclaude:a-row\t%s\n' "$at" "${5-$REST}" >>"$L"
}
REST='the round ended before its turn: the row(s) tried before it did not start'
rounds() { local m; for m in $(seq "$1" "$2"); do round "$m" "${@:3}"; done; }  # FROM TO LOAD ...
run() {  # MIN [VAR=VALUE ...]
  SNIPPET=do_spl_box_load_alarm in_orc IN_ORC_RUN="spl-box-load-alarm spl-spawn-place spl-spawn-queue spl-asks-open spl-lane-map" SPOOL_ROOT="$T/spool" \
    LANE_BOX=box-b ASKS_HUB_CMD=/bin/false ASKS_FLEET=main ASKS_ENV=dev ASKS_TENANT=t1 ASKS_DESK_BOX=box-b SPAWN_PLACE_CNF="$T/cnf.yaml" SPL_PRIVATE_CNF="$T/none.yaml" \
    SPAWN_QUEUE_SEND="$T/send" LOGIN_STATE_DIR="$T/login" LOAD_ALARM_CGROUP="$T/cg" LOAD_ALARM_NOW=$((T0 + $1 * 60)) DRY_RUN=0 "${@:2}" 2>&1
}
n() { [[ -s "$T/sent" ]] && grep -c . "$T/sent" || echo 0; }
is() { if [[ "$(n)" == "$2" && ( -z "${3:-}" || "$(tail -1 "$T/sent" 2>/dev/null)" == *"$3"* ) ]]; then pass "$1"; else fail "$1: sent $(n), want $2 '${3:-}' | $(cat "$T/sent" 2>/dev/null) | $out"; fi; }

# 1. under the low mark
reset; rounds 0 14 4.0; out="$(run 14)"; is "1a 14 min under the low mark: no line" 0
round 15 4.0; out="$(run 15)"; is "1b 15 min, with a row that may run: one line to this box's orchestrator" 1 "--from g-001 --to g-001 --kind note --task box-load --no-ask --body BOX LOAD: box-b is under its low mark for 15 min and has room: load5 4.0% of its cores, marks 70..85%. The first job it may run, and why it did not start: claude:a-row (priority 2, ask 73100020): $REST"
rounds 16 20 4.0; out="$(run 20)"; is "1c the next round: none" 1
rounds 21 76 4.0; out="$(run 76)"; is "1d 60 min later: how long it stands" 2 "for 76 min"
round 77 75.0; out="$(run 77)"; is "1e in its range: one all-clear" 3 "alarm 'low' of box-b is over after 77 min: load5 75.0% of its cores, marks 70..85%"
round 78 75.0; out="$(run 78)"; is "1f ... once" 3
reset; rounds 0 15 4.0; out="$(run 15)"; echo "$((T0 + 950)) login x" >"$T/login/probe"; round 16 4.0; out="$(run 16)"; is "1g told, then the login goes out: no false all-clear" 1

# 2. no line
no() { reset; rounds 0 20 4.0 "${@:2}"; out="$(run 20)"; is "2 $1: none" 0; }
no "a row on its After:" yes - "held: waiting on SPL-77: not landed"
no "a row pinned to another box" yes - "home placer: it is pinned to box-a, and box-b does not hold the orch role: the holder places it"
no "no row at all" yes - ""
no "no room" "no: not under its low mark with the starts that are coming"
no "a cordon is on" "no: CORDONED (until 10:00Z), no spawn-wait cordon"
no "the window ceiling" yes "no room: agent windows 40 >= the ceiling 40" "no room: agent windows 40 >= the ceiling 40"
reset; rounds 0 20 4.0; echo "$((T0 + 1190)) login x" >"$T/login/probe"; out="$(run 20)"; is "2 the claude login is out: none" 0
rounds 21 30 4.0; echo "$((T0 + 1790)) ok ok" >"$T/login/probe"; out="$(run 30)"; is "2 ... it came back 10 min ago: none" 0
rounds 31 36 4.0; echo "$((T0 + 2150)) ok ok" >"$T/login/probe"; out="$(run 36)"; is "2 ... 16 min ago: one" 1 "for 16 min"

# 3. over the upper mark
use() { local u; for u in "${@:2}"; do mkdir -p "$CG/spl-lane-${u%=*}-99.scope"; echo "usage_usec $(( ${u#*=} * $1 * 1000000 ))" >"$CG/spl-lane-${u%=*}-99.scope/cpu.stat"; done; }
reset; rounds 0 10 96.0 "no: x"; use 0 c-101=1 c-102=4 a-103=2 g-104=3 c-001=9; out="$(run 10)"; is "3a 10 min over the upper mark: none" 0
rounds 11 15 96.0 "no: x"; use 300 c-101=1 c-102=4 a-103=2 g-104=3 c-001=9; out="$(run 15)"
is "3b 15 min: one line that names the three heaviest lanes" 1 "over its upper mark for 15 min: load5 96.0% of its cores, marks 70..85%. The heaviest lanes, in cores: c-102 4.0, g-104 3.0, a-103 2.0."
round 16 80.0; out="$(run 16)"; is "3c under it again: one all-clear" 2 "alarm 'high' of box-b is over"

# 4. the round is dead; the clock
reset; rounds 0 5 75.0; out="$(run 5)"; out="$(run 14)"; is "4a no round for 9 min: none" 0
out="$(run 15)"; is "4a ... for 10 min: that is the alarm" 1 "box-b has had no round of the placer for 10 min"
out="$(run 20)"; is "4a ... once" 1
round 21 75.0; out="$(run 21)"; is "4a ... back: one all-clear" 2 "is over"
reset; rounds 0 5 75.0; out="$(run 5)"; out="$(run 400)"; is "4b the machine was off for hours: none in the first run" 0
reset; rounds 0 3 4.0; round 17 4.0; out="$(run 17)"; is "4c a gap of 14 min is not 15 min under the mark" 0
reset; rounds 40 50 4.0; rounds 0 15 4.0; out="$(run 15)"; is "4d the clock went back: counted anew from there" 1 "for 15 min"
reset; rounds 0 12 4.0; rounds 13 14 "?" "?"; round 15 4.0; out="$(run 15)"; is "4e two rounds with no load reading do not end it" 1

# 5. the send, the pause of 60 min, the dry run
reset; rounds 0 15 4.0; touch "$T/send-down"; out="$(run 15)"; rm "$T/send-down"; is "5a the send failed" 0
out="$(run 16)"; is "5a ... the next run sends it" 1 "for 15 min"
round 17 75.0; out="$(run 17)"; rounds 18 40 4.0; out="$(run 40)"; is "5b the same cause again within 60 min: none" 2 "is over"
rounds 41 76 4.0; out="$(run 76)"; is "5b ... after 60 min: one" 3 "for 58 min"
reset; rounds 0 15 4.0; out="$(run 15 DRY_RUN=1)"; is "5c a dry run sends nothing" 0
[[ ! -e "$D/load-alarm.state" && "$out" == *"would send"* ]] && pass "5c ... and writes nothing" || fail "5c: $out"

# 6. the switches and the timer
for c in 'reasons: true' 'load_alarm: true'; do reset; cnf "$c"; rounds 0 20 4.0; out="$(run 20)"; is "6a only '$c': none" 0; done
[[ "$out" == *"reasons is off"* ]] && pass "6a ... and says it needs reasons" || fail "6a: $out"
[[ "$(yq '[.env.box.intake.per_box[] | select(.load_alarm)] | length' "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml")" == 0 ]] && pass "6b off everywhere in the cnf" || fail "6b"
for c in 'the round ended before its turn' 'tried, and the hub or its launcher' 'PRIO-01 first: ' 'priority barrier: ' ', where a pinned row' 'no room: ' 'its start failed on '; do
  grep -qF -- "$c" "$PROJ_ROOT"/src/bash/run/spl-spawn-place*.func.sh || fail "6d the placer writes no reason '$c' any more: spl_bla_rounds may() must follow"
done
F="$T/orc"; mkdir -p "$F/src/bash/scripts"; cp "$PROJ_ROOT/src/bash/scripts/fleet-stopped-alarm-cron.sh" "$F/src/bash/scripts/"
printf '#!/bin/bash\necho "$2 dry=$DRY_RUN" >>"%s/ran"\n[ "$2" != "${BAD:-}" ]\n' "$T" >"$F/run"; chmod +x "$F/run"
FLEET_STOPPED_LOCK="$T/l" BAD=do_spl_fleet_stopped_alarm bash "$F/src/bash/scripts/fleet-stopped-alarm-cron.sh" >/dev/null 2>&1; rc=$?
[[ "$rc" == 1 && "$(xargs <"$T/ran")" == "do_spl_fleet_stopped_alarm dry=0 do_spl_box_load_alarm dry=0 do_spl_role_switch_check dry="* ]] && pass "6c the 5-minute cron script runs it, also when the other alarm failed" || fail "6c rc=$rc $(cat "$T/ran")"

(( fails == 0 )) && { echo "OK spl-box-load-alarm"; exit 0; }
echo "FAILED: $fails"; exit 1
