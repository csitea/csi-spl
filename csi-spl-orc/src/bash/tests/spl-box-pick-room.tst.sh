#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8333 - do_spl_box_pick's free-capacity rule (cnf
#          env.box.pick.room, lib/bash/funcs/spl-box-room.func.sh), offline (a
#          stubbed hub, a synthetic cnf).
#          1. OFF is today's pick byte for byte: no key, enabled: false and
#             BOX_PICK_ROOM=0 over enabled: true print the same lines, over a
#             matrix of loads, idles, memories and lane counts.
#          2. ON: a box under its CPU idle floor is NO ROOM, the other takes
#             the lane (RED CONTROL: off, the first box in order takes it).
#          3. ON: of the boxes with room the most idle is picked, not the fill
#             order's first.
#          4. ON: the MemAvailable floor; 5. every box without room -> hold
#             naming each; 6. a per-box floor overrides the fleet one.
#          7. ON: the per-core lane cap is off, max_lanes still holds.
#          8. a review seat keeps its bypass; 9. no cpu_pct -> judged as before;
#          10. a cordoned box with room is never picked; 11. PSI when the sample
#          carries it; 12. a bad floor is FATAL; 13. the live cnf reads;
#          14. idle is 100 - cpu_pct only, load5 is not judged (SPL-8700); 15. a
#          box with free CPU is picked at its load overflow mark too (SPL-9353);
#          16. no cpu_pct keeps the old caps (R7 W1); 17. a box's own
#          min_idle_pct from the private overlay; 18. a pin to a NO ROOM box
#          is held (R7 W2); 19. a logged review seat passes the real room
#          hold in the placer, its class is "no free capacity" (R7 r3 W1);
#          20. a box with its own min_idle_pct holds a review seat too;
#          21. a fresh CPU figure decides, not the load; a missing or old one
#          leaves it to the load, and every other hold stays (SPL-9353).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
REPO_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
for b in jq yq; do command -v "$b" >/dev/null || { echo "FAIL: $b is required"; exit 1; }; done
T=$(mktemp -d)
export LOGIN_STATE_DIR="$T/login-state"
export SPL_PRIVATE_CNF="$T/no-overlay.yaml" SPL_PRIVATE_WARN=0
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/spool"
cat >"$T/bin/hub" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  fleet-load) cat "$TARGET" ;;
  box-stats) cat "$STATS" ;;
  box-beat) cat "$BEATS" ;;
  lane) cat "$LANES" ;;
esac
STUB
chmod +x "$T/bin/hub"
echo '{"rows":[]}' >"$T/beats.json"
echo '{"low":50,"high":75,"box_order":["box-a","box-b"],"boxes":{},"source":"hub"}' >"$T/target.json"
G=1048576

# cnf [ROOM flow map] [PER_BOX flow map]: env.box.pick.room as given (none = no key)
cnf() {
  printf 'env:\n  box:\n    fleet_load:\n      box_order: [box-a, box-b]\n' >"$T/cnf.yaml"
  [[ -z "${1:-}${2:-}" ]] || printf '    pick:\n' >>"$T/cnf.yaml"
  [[ -z "${2:-}" ]] || printf '      per_box: %s\n' "$2" >>"$T/cnf.yaml"
  [[ -z "${1:-}" ]] || printf '      room: %s\n' "$1" >>"$T/cnf.yaml"
}
# stats A_LOAD5 A_CPU_PCT|null A_MEM_KB B_LOAD5 B_CPU_PCT|null B_MEM_KB [A_EXTRA_JSON]: both boxes 32 cores, sampled now
stats() {
  jq -nc --arg at "$(date -u +%Y-%m-%dT%H:%M:%S.123456Z)" --argjson al "$1" --argjson ac "$2" --argjson am "$3" --argjson bl "$4" --argjson bc "$5" --argjson bm "$6" --argjson ax "${7:-{\}}" '
    {rows: [({box: "box-a", at: $at, load5: $al, cpus: 32, cpu_pct: $ac, mem_avail_kb: $am, disks: []} + $ax),
            {box: "box-b", at: $at, load5: $bl, cpus: 32, cpu_pct: $bc, mem_avail_kb: $bm, disks: []}], hours: []}' >"$T/stats.json"
}
# lanes NA NB: live task lanes on each box
lanes() {
  jq -nc --argjson a "$1" --argjson b "$2" '{fleet:"main",lanes:([range($a)|{agent_id:"c-\(100+.)",agent_box:"box-a",state:"live",age_s:60}]
    + [range($b)|{agent_id:"c-\(200+.)",agent_box:"box-b",state:"live",age_s:60}])}' >"$T/lanes.json"
}
run() {
  env SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=box-desk LANE_FLEET=main LANE_HUB_CMD="$T/bin/hub" BEATS="$T/beats.json" \
    TARGET="$T/target.json" STATS="$T/stats.json" LANES="$T/lanes.json" BOX_PICK_CNF="${CNF:-$T/cnf.yaml}" \
    LANE_CI_CMD="echo 0" LANE_QUOTA_CMD="echo" PROJ_PATH=/x/csi-spl-orc APP_PATH=/x "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { command -v "$1" >/dev/null; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-box-pick.func.sh"
    do_spl_box_pick' 2>&1
}
want() {
  if grep -q "^pick=$2 " <<<"$out" && { [[ -z "${3:-}" ]] || grep -qE -- "$3" <<<"$out"; }; then pass "$1"; else fail "$1: $out"; fi
}
ON='{enabled: true, min_idle_pct: 15, min_avail_gb: 8}'

# 1. OFF = today's pick, byte for byte, n = 4 x 3 x 2 x 2 = 48 cases per form
n=0 diff=0
for ld in "1 30" "20 30" "40 2" "60 60"; do for cp in "95 40" "50 null" "10 10"; do for mem in "60000000 60000000" "$((4 * G)) 60000000"; do for ln in "0 0" "40 3"; do
  set -- $ld $cp $mem; stats "$1" "$3" "$5" "$2" "$4" "$6"; lanes $ln
  cnf; a="$(run)"; cnf '{enabled: false, min_idle_pct: 15}'; b="$(run)"; cnf "$ON"; c="$(run BOX_PICK_ROOM=0)"
  n=$((n + 1)); [[ "$a" == "$b" && "$a" == "$c" ]] || { diff=$((diff + 1)); echo "  differs: $ld / $cp / $mem / $ln"; }
  grep -qE 'idle |NO ROOM|free capacity' <<<"$a" && diff=$((diff + 1))
done; done; done; done
((diff == 0 && n == 48)) && pass "1. OFF: no key, enabled: false and BOX_PICK_ROOM=0 print the same lines, none naming idle or room (n = $n)" ||
  fail "1. OFF differs in $diff of $n cases"

# 2. box-a (first in order, 3% load) has 5% idle; box-b 60% idle
lanes 0 0; stats 1 95 60000000 10 40 60000000
cnf; out="$(run)"; want "2. RED CONTROL off: box-a, first in order and under its low mark, takes the lane at 5% idle" box-a
cnf "$ON"; out="$(run)"
want "2. on: box-a is NO ROOM at 5% idle, box-b takes it" box-b '^BOX box-a .*  idle 5% mem 57\.2 GB  NO ROOM \(idle 5% < 15%\): not picked'
grep -q '^pick=box-b reason=box-b has the most free CPU of the boxes with room (idle 60% >= 15%, mem 57.2 GB)$' <<<"$out" &&
  pass "2. the pick line names the idle and its floor" || fail "2. reason: $out"

# 3. most idle wins over the fill order
stats 1 70 60000000 10 20 60000000; out="$(run)"; want "3. on: box-b (80% idle) beats box-a (30% idle), first in order" box-b
stats 1 20 60000000 10 70 60000000; out="$(run)"; want "3. on: and box-a when it is the more idle" box-a

# 4. memory floor
stats 1 20 $((8 * G - 1)) 10 70 60000000; out="$(run)"
want "4. on: box-a just under 8 GB MemAvailable is NO ROOM, box-b takes it" box-b 'NO ROOM \(mem 7\.9 GB < 8 GB\)'
stats 1 30 $((8 * G)) 10 80 60000000; out="$(run)"; want "4. on: exactly 8 GB is room" box-a

# 5. every box without room -> hold naming each
stats 1 95 60000000 10 99 $((2 * G)); out="$(run)"
want "5. on: no box has room -> hold naming each" hold '^pick=hold reason=no box with a sample has free capacity \(box-a idle 5% < 15%; box-b idle 1% < 15%, mem 2 GB < 8 GB\)'

# 6. per-box floor
stats 1 95 60000000 10 99 60000000
cnf '{enabled: true, min_idle_pct: 15, min_avail_gb: 8, per_box: {box-a: {min_idle_pct: 2}}}'; out="$(run)"
want "6. box-a's own idle floor 2% -> it has room at 5%" box-a

# 7. per-core cap off, max_lanes a hard cap
stats 1 40 60000000 1 50 60000000; lanes 40 0
cnf; out="$(run)"; want "7. RED CONTROL off: box-a past its per-core cap (40/32) -> box-b" box-b 'lanes 40/32 \(cap 1\.0/core\), AT LANE CAP'
cnf "$ON"; stats 1 20 60000000 1 50 60000000; out="$(run)"; want "7. on: the per-core cap is off, box-a (80% idle) takes its 41st lane" box-a
cnf "$ON" '{box-a: {max_lanes: 40}}'; out="$(run)"; want "7. on: max_lanes 40 still holds box-a" box-b 'lanes 40/40 \(cap 40/box\), AT LANE CAP'
lanes 0 0

# 8. review seat bypass
cnf "$ON"; stats 1 95 60000000 10 99 60000000
out="$(run BOX_PICK_REVIEW_SEAT=1)"; want "8. a review seat passes the room floors (the more idle box-a)" box-a 'reason=box-a has the most free CPU of the boxes it may take \(review seat, under its floor: idle 5% < 15%\)'
out="$(run)"; want "8. CONTROL a plain lane holds" hold

# 9. no cpu_pct
stats 1 null 60000000 10 null 60000000; out="$(run)"
want "9. no idle readings: the band order as before, the line says unknown" box-a '^BOX box-a .*  idle unknown mem 57\.2 GB  <- pick'

# 10. cordon
mkdir -p "$T/spool/dispatch/cordon"
printf 'until=%s at=2026-12-17T00:00:00Z by=test min=240\n' $(( $(date +%s) + 3600 )) >"$T/spool/dispatch/cordon/box-b"
stats 1 95 60000000 10 10 60000000; out="$(run)"
want "10. box-b cordoned with 90% idle is never picked; box-a has no room -> hold" hold 'CORDONED'
stats 1 50 60000000 10 10 60000000; out="$(run)"; want "10. box-a with room takes it, the cordoned box-b does not" box-a
rm -f "$T/spool/dispatch/cordon/box-b"

# 11. PSI
lanes 0 0; cnf '{enabled: true, psi_cpu_some_max: 20}'; stats 1 50 60000000 10 70 60000000 '{"psi_cpu_some_avg60": 30}'
out="$(run)"; want "11. box-a over its PSI cpu mark is NO ROOM" box-b 'NO ROOM \(psi cpu 30 > 20\)'
cnf '{enabled: true}'; stats 1 20 60000000 10 70 60000000 '{"psi_cpu_some_avg60": 30}'; out="$(run)"
want "11. CONTROL psi mark 0: PSI not judged, box-a (80% idle) picked" box-a

# 12. bad values
cnf '{enabled: true, min_idle_pct: -1}'; out="$(run)"
grep -q 'FATAL cnf env.box.pick.room' <<<"$out" && ! grep -q '^pick=' <<<"$out" && pass "12. a negative floor is FATAL, no pick" || fail "12. bad: $out"
cnf '{enabled: true, per_box: {box-a: {min_idel_pct: 2}}}'; out="$(run)"
grep -q 'FATAL cnf env.box.pick.room' <<<"$out" && pass "12. an unknown per-box key is FATAL" || fail "12. key: $out"
cnf "$ON"; out="$(run BOX_PICK_ROOM=yes)"; grep -q 'FATAL BOX_PICK_ROOM must be 1 or 0' <<<"$out" && pass "12. BOX_PICK_ROOM=yes is FATAL" || fail "12. env: $out"

# 14. SPL-8700: the idle is 100 - cpu_pct alone. cpu_pct is taken over the
# sampler's own cores (deb: 25 of 32, hubclient box_cpu_state.go), so load5 no
# longer guards the capped box; load5 counts D-state tasks, not CPU time (one
# box: load5 15.93 on 16 cpus read idle 0% at a live 46-56% idle).
# RED CONTROL: on origin/master box-a reads idle 0% (load5 25 on 25 cpus) and
# box-b takes the lane. box-b is in its band: under it, it takes the lane (22).
cnf "$ON"; lanes 0 0; stats 25 40 60000000 20 70 60000000 '{"cpus": 25}'; out="$(run)"
want "14. cpus 25, cpu_pct 40, load5 25: box-a has its 60% idle, load5 does not hold it" box-a 'idle 60% >= 15%'
grep -q 'load5 25 on 25 cpus' <<<"$out" && fail "14. load5 still named in the room line: $out" || pass "14. no room line names load5"
stats 2 90 60000000 10 95 60000000 '{"cpus": 25}'; out="$(run)"
want "14. CONTROL cpu_pct 90 at load5 2: idle 10% is NO ROOM, by cpu_pct alone" hold 'box-a idle 10% < 15%'

# 15. SPL-9353: at the overflow mark (BOX_PICK_OVERFLOW=100: the mark is its
# high, 75 %) with 90 % idle: the CPU figure decides. RED on origin/master.
stats 24 10 60000000 20 85 60000000; out="$(run BOX_PICK_OVERFLOW=100)"
want "15. box-a at its load overflow mark with 90% idle is picked" box-a 'idle 90% >= 15%'

# 16. R7 W1: a sample with no cpu_pct (the bash collector's fallback) keeps the
# old caps: the box's max_lanes and the per-core cap, as with the rule off
cnf "$ON" '{box-a: {max_lanes: 10}}'; lanes 12 0; stats 1 null 60000000 31 null 60000000; out="$(run)"
want "16. no cpu_pct, 12 lanes, max_lanes 10: box-a is AT LANE CAP, box-b takes it" box-b '^BOX box-a .*lanes 12/10 \(cap 10/box\), AT LANE CAP: not picked'
cnf "$ON"; lanes 100 0; out="$(run)"
want "16. no cpu_pct, 100 lanes on 32 cpus, no max_lanes: the per-core cap holds box-a" box-b '^BOX box-a .*lanes 100/32 \(cap 1\.0/core\), AT LANE CAP: not picked'
cnf '{enabled: true, per_box: {box-a: {max_lanes: 16}}}' '{box-a: {max_lanes: 10}}'; lanes 12 0
stats 1 20 60000000 31 90 60000000; out="$(run)"
want "16. CONTROL with cpu_pct: room max_lanes 16 is box-a's cap, it takes its 13th lane" box-a
lanes 16 0; out="$(run)"; want "16. and at 16 lanes room max_lanes holds it (box-b has no room: hold)" hold 'lanes 16/16 \(cap 16/box\), AT LANE CAP'
cnf '{enabled: true, max_lanes: 0}'; out="$(run)"; grep -q 'FATAL cnf env.box.pick.room' <<<"$out" && pass "16. room max_lanes 0 is FATAL" || fail "16. max 0: $out"
lanes 0 0

# 17. a box's own min_idle_pct from the private overlay's box_pick section (a
# box the public repo may not name; c-001@deb 0b50750e: 80 % CPU -> 20)
printf 'box_pick:\n  - box-a min_idle_pct=20\n' >"$T/overlay.yaml"
cnf "$ON"; stats 1 82 60000000 10 90 60000000
out="$(run SPL_PRIVATE_CNF="$T/overlay.yaml")"
want "17. overlay floor 20: box-a at idle 18% is NO ROOM" hold 'box-a idle 18% < 20%'
out="$(run)"; want "17. CONTROL without the overlay the fleet floor 15 lets box-a take it at 18%" box-a
stats 1 78 60000000 10 90 60000000; out="$(run SPL_PRIVATE_CNF="$T/overlay.yaml")"
want "17. CONTROL overlay floor 20: box-a at idle 22% has room" box-a 'idle 22% >= 20%'
printf 'box_pick:\n  - box-a min_idle_pct=120\n' >"$T/overlay.yaml"; out="$(run SPL_PRIVATE_CNF="$T/overlay.yaml")"
want "17. a min_idle_pct over 100 holds that box, never no floor" hold 'LIMITS min_idle_pct is not a number 0..100: not picked'

# 18. R7 W2: the placer's pinned-row check holds a pin to a NO ROOM box
pin() {
  printf '%s\n' "$1" >"$T/pick.out"
  SPAWN_PLACE_PICK_CMD="cat $T/pick.out" bash -c '
    do_log() { echo "$*"; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-spawn-place.func.sh"
    spl_spawn_place_pin_full box-a'
}
line='BOX box-a  load5 36  cpus 32  112%  full  band 50..80 (fleet)'
o="$(pin "$line  idle 0% (load5 36 on 32 cpus) mem 57.2 GB  NO ROOM (idle 0% (load5 36 on 32 cpus) < 15%, mem 7.9 GB < 8 GB): not picked  claude weekly 10%")"; rc=$?
[[ $rc == 0 && "$o" == "box box-a NO ROOM (idle 0% (load5 36 on 32 cpus) < 15%, mem 7.9 GB < 8 GB): not picked" ]] &&
  pass "18. a row pinned to a NO ROOM box is held: $o" || fail "18. pinned no room: rc=$rc $o"
o="$(pin "$line  idle 40% mem 57.2 GB")"; rc=$?
[[ $rc == 1 && -z "$o" ]] && pass "18. RED CONTROL the same box with room is not held" || fail "18. control: rc=$rc $o"

# 19. R7 r3 W1: a logged review seat passes the real room hold in the placer
# (spl_spawn_place_seat_past), unpinned and on a launch box; a plain lane does
# not; the hold's class for #alerts is "no free capacity", not "other"
mkdir -p "$T/briefs"
printf '# Lane brief: R7 reviewer for SPL-8333, review only\n' >"$T/briefs/r7-reviewer.md"
printf '# Lane brief: plain coding task\n' >"$T/briefs/plain-task.md"
printf 'env:\n  box:\n    fleet_load:\n      review_seat_overflow_pct: 300\n' >"$T/place.yaml"
cat >"$T/bin/pick" <<STUB
#!/usr/bin/env bash
do_log() { echo "\$*"; }
do_require_bin() { command -v "\$1" >/dev/null; }
source "$PROJ_ROOT/src/bash/run/spl-box-pick.func.sh"
PROJ_PATH=/x/csi-spl-orc APP_PATH=/x do_spl_box_pick
STUB
chmod +x "$T/bin/pick"
seat() {  # PLACEMENT [BOX]
  env SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=box-desk LANE_FLEET=main LANE_HUB_CMD="$T/bin/hub" BEATS="$T/beats.json" \
    TARGET="$T/target.json" STATS="$T/stats.json" LANES="$T/lanes.json" BOX_PICK_CNF="$T/cnf.yaml" \
    LANE_CI_CMD="echo 0" LANE_QUOTA_CMD="echo" SPAWN_PLACE_PICK_CMD="$T/bin/pick" SPAWN_PLACE_BRIEF_DIR="$T/briefs" \
    SPAWN_PLACE_CNF="$T/place.yaml" PROJ_PATH="$PROJ_ROOT" APP_PATH="$REPO_ROOT" bash -c '
    do_log() { echo "$*" >&2; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-spawn-place.func.sh"
    spl_spawn_place_agy_not_in() { return 0; }
    why="the fleet load target says hold reason=${WHY#pick=hold reason=}"
    [[ "${1:-}" != class ]] || { spl_spawn_place_hold_class "$why"; exit; }
    spl_spawn_place_seat_past "$1" "$why" "${2:-}" || echo HELD' _ "$@" 2>/dev/null
}
cnf "$ON"; stats 30 95 60000000 30 95 60000000; lanes 0 0
WHY="$(run | sed -n 's/^pick=hold /pick=hold /p')"
[[ "$WHY" == *"has free capacity"* ]] && pass "19. the real pick holds on room: $WHY" || fail "19. no room hold: $(run)"
o="$(WHY="$WHY" seat claude:r7-reviewer)"
[[ "$o" == box-a* ]] && pass "19. an unpinned review seat passes the room hold ($o)" || fail "19. unpinned seat: $o"
o="$(WHY="$WHY" seat claude:r7-reviewer box-a)"
[[ "$o" == box-a ]] && pass "19. a review seat on launch box box-a passes the room hold" || fail "19. seat on box-a: $o"
o="$(WHY="$WHY" seat claude:plain-task)"
[[ "$o" == HELD ]] && pass "19. RED CONTROL a plain lane stays held" || fail "19. plain: $o"
o="$(WHY="$WHY" seat class)"
[[ "$o" == "no free capacity" ]] && pass "19. the hold's #alerts class is no free capacity" || fail "19. class: $o"

# 20. c-003 2594db14 (SPL-8333 r4): a box that sets its OWN min_idle_pct
# holds a review seat under its floors too (a heat limit is absolute); the
# seat goes to a box whose floor is the fleet's, else waits
cnf "$ON"; stats 1 90 60000000 10 95 60000000; lanes 0 0
out="$(run BOX_PICK_REVIEW_SEAT=1)"; want "20. RED CONTROL fleet floors only: the review seat takes the more idle box-a" box-a
cnf '{enabled: true, min_idle_pct: 15, min_avail_gb: 8, per_box: {box-a: {min_idle_pct: 15}}}'
out="$(run BOX_PICK_REVIEW_SEAT=1)"; want "20. box-a sets its own floor (room per_box): the seat is NO ROOM there, box-b takes it" box-b 'box-a .*NO ROOM \(idle 10% < 15%\)'
cnf "$ON"; printf 'box_pick:\n  - box-a min_idle_pct=20\n' >"$T/overlay.yaml"
out="$(run BOX_PICK_REVIEW_SEAT=1 SPL_PRIVATE_CNF="$T/overlay.yaml")"; want "20. box-a's own floor from the overlay binds the seat too, box-b takes it" box-b 'box-a .*NO ROOM \(idle 10% < 20%\)'
WHY="$(run | sed -n 's/^pick=hold /pick=hold /p')"
o="$(WHY="$WHY" SPL_PRIVATE_CNF="$T/overlay.yaml" seat claude:r7-reviewer)"
[[ "$o" == box-b* ]] && pass "20. the placer sends the seat past the room hold to box-b, not to box-a over its own floor" || fail "20. unpinned seat: $o"
o="$(WHY="$WHY" SPL_PRIVATE_CNF="$T/overlay.yaml" seat claude:r7-reviewer box-a)"
[[ "$o" == HELD ]] && pass "20. a seat on launch box box-a waits: never started over box-a's own floor" || fail "20. seat on box-a: $o"
printf 'box_pick:\n  - box-a min_idle_pct=20\n  - box-b min_idle_pct=20\n' >"$T/overlay.yaml"
o="$(WHY="$WHY" SPL_PRIVATE_CNF="$T/overlay.yaml" seat claude:r7-reviewer)"
[[ "$o" == HELD ]] && pass "20. both boxes set their own floor: the seat waits" || fail "20. both own: $o"

# 21. SPL-9353: box-a at load 187 % (60 on 32), past its mark (75 % * 200 % =
# 150 %). RED on origin/master: skipped with 70 % of its CPU free.
MIN_AGO20="$(date -u -d '-20 min' +%Y-%m-%dT%H:%M:%SZ)"
cnf "$ON"; lanes 0 0; stats 60 30 60000000 10 95 60000000; out="$(run)"
want "21. box-a past its load mark with 70% idle takes the lane" box-a '^BOX box-a .* 187%  full .*  LOAD NOT JUDGED  <- pick'
o="$(pin "$(grep '^BOX box-a ' <<<"$out")")"; rc=$?
[[ $rc == 1 && -z "$o" ]] && pass "21. a row pinned to it is not held for the load" || fail "21. pin: rc=$rc $o"
stats 60 30 60000000 10 95 60000000 "{\"at\": \"$MIN_AGO20\"}"; out="$(run)"
want "21. a CPU figure 20 min old: the load decides, box-a is held" hold 'reason=no box with a sample is below its overflow mark'
o="$(pin "$(grep '^BOX box-a ' <<<"$out")")"; rc=$?
[[ $rc == 0 && "$o" == *"past its overflow mark"* ]] && pass "21. and so is a row pinned to it" || fail "21. pin old: rc=$rc $o"
stats 60 null 60000000 10 95 60000000; out="$(run)"; want "21. no CPU figure: the load decides" hold 'reason=no box with a sample is below its overflow mark'
stats 60 30 60000000 10 95 60000000 '{"at": "not a time"}'; out="$(run)"; want "21. an unreadable sample time counts as old" hold 'reason=no box with a sample is below its overflow mark'
stats 60 95 60000000 10 95 60000000; out="$(run)"; want "21. under its idle floor: NO ROOM" hold 'box-a idle 5% < 15%'
out="$(run BOX_PICK_REVIEW_SEAT=1)"; want "21. a review seat passes the floor, not the load of a box with no free CPU" box-b
stats 60 30 $((4 * G)) 10 95 60000000; out="$(run)"; want "21. free CPU does not pass the memory floor" hold 'box-a mem 4 GB < 8 GB'
stats 60 30 60000000 10 95 60000000; cnf "$ON" '{box-a: {max_lanes: 4}}'; lanes 4 0
out="$(run)"; want "21. nor the box's lane cap" hold 'lanes 4/4 \(cap 4/box\), AT LANE CAP'; lanes 0 0
cnf "$ON" '{box-a: {min_free_gb: 100}}'; out="$(run)"; want "21. nor a hold of its own limits (as HW THROTTLE)" hold 'MEM 57.2 GB free < 100 GB: not picked'
grep -q 'LOAD NOT JUDGED' <<<"$out" && fail "21. a held box says its load is not judged" || pass "21. a held box keeps its load judged"
cnf "$ON" '{box-a: {review_seat_overflow_pct: 0}}'; stats 60 30 60000000 10 40 60000000
out="$(run BOX_PICK_REVIEW_SEAT=1)"; want "21. a box's own review-seat mark (0 = none) stands" box-b
cnf; stats 60 30 60000000 60 30 60000000; out="$(run)"; want "21. CONTROL rule off: the load alone, both past -> hold" hold 'below its overflow mark'

# 13. the live cnf reads and carries the switch
LC="$REPO_ROOT/csi-spl-cnf/csi-spl/all.env.yaml"
r="$(bash -c 'do_log() { echo "$*"; }; source "'"$PROJ_ROOT"'/lib/bash/funcs/spl-box-room.func.sh"; spl_box_room "'"$LC"'"')"
[[ "$(yq -r '.env.box.pick.room.enabled' "$LC")" =~ ^(true|false)$ ]] && jq -e 'type == "object" or . == null' >/dev/null 2>&1 <<<"$r" &&
  pass "13. the live cnf's env.box.pick.room reads ($r)" || fail "13. live cnf: $r"

# 22. SPL-9730: the most free CPU, but over its high mark (130 % on 75): an author
# lane goes to the box under its band. Load5 on 32 cores; busy 22 = idle 78.
cnf "$ON"; lanes 0 0; stats 42 22 60000000 10 40 60000000; out="$(run)"
want "22. box-a at 131 % with 78 % idle, box-b at 31 % under its band: box-b" box-b '^BOX box-b .* 31%  under .*  <- pick'
out="$(run BOX_PICK_REVIEW_SEAT=1)"; want "22. CONTROL a review seat still goes by free CPU" box-a
stats 42 22 60000000 20 40 60000000; out="$(run)"; want "22. CONTROL box-b in its band (62 %): free CPU decides, as before" box-a
stats 42 22 60000000 10 95 60000000; out="$(run)"; want "22. CONTROL box-b under its band with no free CPU: box-a" box-a
# 23. SPL-10222: BOX_PICK_HIGH=1 (an author row with no pin): only a box under its high mark
stats 42 22 60000000 20 40 60000000; out="$(run BOX_PICK_HIGH=1)"; want "23. box-a at 131 % has the most free CPU, box-b is in its band (62 %): box-b" box-b
stats 42 22 60000000 24 40 60000000; out="$(run BOX_PICK_HIGH=1)"; want "23. box-b exactly at its high mark (75 %): hold" hold 'each box that may take this lane is at or over its high mark \(box-a 131% >= 75%, box-b 75% >= 75%\)'
out="$(run)"; want "23. CONTROL without it: box-a, as before" box-a

echo "spl-box-pick-room: $fails failure(s)"
[[ "$fails" -eq 0 ]]
