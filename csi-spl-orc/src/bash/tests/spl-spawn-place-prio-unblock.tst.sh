#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 150 row B15c (section 3.4.1, case C420; owner HUM-10 poll
#          2846b563 Q10 = C, msg fd876ec6; poll 9813894b Q12 = C, msg
#          877622f3). The priority barrier's grace time: a queued priority
#          1..4 ask held on a box cordon, a vendor quota, a silent box or a
#          stuck After: prerequisite for env.box.spawn_priority.unblock_grace_min
#          (120) minutes or more stops holding priority 4 and 5 asks back.
#   1. the grace time: SPAWN_PRIO_UNBLOCK_GRACE_MIN, the cnf, 120 by
#      default, 0 = off, a bad value -> one WARN and 120
#   2. the qualifying holds: cordon, agy quota, weekly, no reply, held:
#      waiting on; NOT a post-land After: delay, a missing agy program or
#      login, a missing vendor CLI, a brief on another box, DEGRADED, DISK,
#      the overflow mark; spl_spawn_place_hold_class names an After: hold
#   3. .place.prio-hold: first sighting stamps now, the next tick keeps it,
#      a switch to another qualifying hold keeps it, a non-qualifying hold or
#      a row no longer queued drops it; a silent-box row takes .place.dark's
#      first epoch and keeps it when the 30-min retry release takes its hold
#      line away (R7 c-062 W1: dark 130 min, released, still exempt)
#   4. the tick: a priority 2 ask cordoned 130 min -> the priority 4 row is
#      placed, one INFO "priority grace" line, ONE note to the dispatch
#      holder (none on the next tick), the held row keeps its place; at 60
#      min -> not placed; an exempt 2 with a DEGRADED (non-qualifying)
#      priority 3 -> not placed; a post-land After: delay 130 min -> not
#      placed; a stuck After: 130 min -> placed; a missing agy program 130
#      min -> not placed; grace 0 -> not placed; priority 5 behind an exempt
#      2 and a non-exempt held 4 -> not placed, with the 4 exempt too ->
#      placed; the dark-box and After: alarms still run every tick
#   5. a priority 3 row behind a priority 1 ask cordoned 130 min is placed and
#      named (INFO, ONE note); CONTROL: at 60 min it waits, unnamed
# RED control: PLACE_FUNC=<the B15b placer> fails 1-4.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
PLACE_FUNC="${PLACE_FUNC:-$PROJ_ROOT/src/bash/run/spl-spawn-place.func.sh}"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export SPOOL_TEST=1
mkdir -p "$T/asks" "$T/spool" "$T/why"
printf 'env:\n  box:\n    spawn_priority:\n      unblock_grace_min: 90\n' >"$T/cnf.yaml"
NOW="$(date +%s)"

row() {
  jq -n -c --arg i "$1" --argjson p "$2" --arg c "${3:-feature}" --arg s "${4:-queued}" \
    '{ask_id: $i, state: $s, class: $c, priority: $p, placement: "claude:lane-\($i)", position: 0, queue_len: 0}'
}
q() { printf '%s\n' "$@" | jq -s -c 'to_entries | map(.value + {position: (.key + 1), queue_len: length})'; }

# run FN ARGS...: FN from the placer, with stubs; stdout to $T/out, stderr to $T/err.
run() {
  env SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$T/asks" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T/none" SPAWN_SHARE_DISPATCH=c-002@sat \
    RHYTHM_NOW=2026-01-15T12:00Z PLACE_FUNC="$PLACE_FUNC" T="$T" bash -c '
    do_log() { printf "%s\n" "$*"; }
    source "$1/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    source "$1/src/bash/run/spl-spawn-share.func.sh"
    source "$PLACE_FUNC"
    shift; "$@"' _ "$PROJ_ROOT" "$@" >"$T/out" 2>"$T/err"
}

# 1. the grace time
# shellcheck disable=SC2163  # "$@" holds NAME=value pairs, exported as given
g() { ( [[ $# -eq 0 ]] || export "$@"; run spl_spawn_place_unblock_grace_min ); cat "$T/out"; }
[[ "$(g SPAWN_PRIO_UNBLOCK_GRACE_MIN=30)" == 30 ]] && pass "1 SPAWN_PRIO_UNBLOCK_GRACE_MIN=30 -> 30" || fail "1 env: $(cat "$T/out" "$T/err")"
[[ "$(g SPAWN_PLACE_CNF="$T/cnf.yaml")" == 90 ]] && pass "1 the cnf env.box.spawn_priority.unblock_grace_min 90 -> 90" || fail "1 cnf: $(cat "$T/out" "$T/err")"
[[ "$(g SPAWN_PLACE_CNF="$T/none.yaml")" == 120 ]] && pass "1 no cnf -> 120" || fail "1 default: $(cat "$T/out")"
[[ "$(g SPAWN_PRIO_UNBLOCK_GRACE_MIN=0)" == 0 ]] && pass "1 0 = off" || fail "1 zero: $(cat "$T/out")"
[[ "$(g SPAWN_PRIO_UNBLOCK_GRACE_MIN=2h)" == 120 ]] && grep -q "WARN the priority grace time '2h'" "$T/err" &&
  pass "1 '2h' -> one WARN, 120" || fail "1 bad: $(cat "$T/out" "$T/err")"

# 2. the qualifying holds
cls() { run spl_spawn_place_prio_hold_class "$1"; cat "$T/out"; }
ok=1
while IFS='|' read -r want why; do
  got="$(cls "$why")"
  [[ "$got" == "$want" ]] || { ok=0; fail "2 '$why': got '$got', want '$want'"; }
done <<'EOF'
box cordoned|pinned to boxa: box boxa is CORDONED (do_spl_box_cordon)
agy quota|placed as agy, and agy is out of quota until 2026-12-17T00:00Z
agy quota|placed as agy, and agy on boxa is at its quota limit until 2026-12-17T00:00Z
weekly quota|pinned to boxa: claude weekly 95% >= 90%: not picked
silent box|no reply from boxa since 2026-12-16T08:00Z
After: prerequisite|held: waiting on SPL-123: not landed on origin/master
|held: waiting on SPL-123: landed 2026-12-16T08:00Z, placed after its 30 min delay (12 min left)
|placed as agy, and the agy program or its login is missing on boxa
|no box to start grok on: no box has its CLI
|its brief x.md is not under /d on boxa: it was queued on boxb, so the file is there
|pinned to boxa: box boxa is DEGRADED
|pinned to boxa: box boxa DISK 95%
|pinned to boxa: box boxa is past its overflow mark
EOF
(( ok )) && pass "2 the four qualifying holds and none of the others (W2: a post-land delay is not stuck)"
run spl_spawn_place_hold_class "held: waiting on SPL-123: not landed on origin/master"
[[ "$(cat "$T/out")" == "After: prerequisite" ]] && pass "2 spl_spawn_place_hold_class names an After: hold, not other" || fail "2 hold class: $(cat "$T/out")"

# 3. tracking
wait_line() { printf '%s\t%s\t%s\n' "$1" "$NOW" "$2" >>"$T/asks/.place.wait"; }
track() { run spl_spawn_place_prio_hold_track "$1"; }
first() { awk -F'\t' -v i="$1" '$1 == i { print $3 }' "$T/asks/.place.prio-hold"; }
: >"$T/asks/.place.wait"; rm -f "$T/asks/.place.prio-hold" "$T/asks/.place.dark"
wait_line a2 "pinned to boxa: box boxa is CORDONED"
wait_line b3 "pinned to boxa: box boxa is DEGRADED"
wait_line c5 "pinned to boxa: box boxa is CORDONED"
all="$(q "$(row a2 2)" "$(row b3 3)" "$(row c5 5)")"
track "$all"
f1="$(first a2)"
[[ -n "$f1" && $(( f1 - NOW )) -ge 0 && -z "$(first b3)" && -z "$(first c5)" ]] &&
  pass "3 first sighting: the cordoned priority 2 ask is tracked from now; DEGRADED and a priority 5 ask are not" || fail "3 first: $(cat "$T/asks/.place.prio-hold") | $(cat "$T/err")"
printf 'a2\tbox cordoned\t%s\t0\n' "$(( NOW - 7800 ))" >"$T/asks/.place.prio-hold"
: >"$T/asks/.place.wait"; wait_line a2 "pinned to boxa: claude weekly 95% >= 90%: not picked"
track "$all"
[[ "$(first a2)" == "$(( NOW - 7800 ))" ]] && grep -q $'^a2\tweekly quota\t' "$T/asks/.place.prio-hold" &&
  pass "3 a switch to another qualifying hold keeps the first epoch" || fail "3 switch: $(cat "$T/asks/.place.prio-hold")"
: >"$T/asks/.place.wait"; wait_line a2 "pinned to boxa: box boxa is DEGRADED"
track "$all"
[[ -z "$(first a2)" ]] && pass "3 a switch to a non-qualifying hold drops the row" || fail "3 drop: $(cat "$T/asks/.place.prio-hold")"
printf 'a2\tbox cordoned\t%s\t1\n' "$(( NOW - 7800 ))" >"$T/asks/.place.prio-hold"
: >"$T/asks/.place.wait"; wait_line a2 "pinned to boxa: box boxa is CORDONED"
track "$(q "$(row b3 3)")"
[[ -z "$(first a2)" ]] && pass "3 a row no longer queued is dropped" || fail "3 gone: $(cat "$T/asks/.place.prio-hold")"
# W1: dark 130 min, the retry release took its hold line away
: >"$T/asks/.place.wait"; rm -f "$T/asks/.place.prio-hold"
printf 'd1\tboxa\t%s\t%s\t1\n' "$(( NOW - 7800 ))" "$(( NOW - 1900 ))" >"$T/asks/.place.dark"
track "$(q "$(row d1 1)")"
run spl_spawn_place_prio_exempt
[[ "$(first d1)" == "$(( NOW - 7800 ))" ]] && grep -q $'^d1\tsilent box\t' "$T/asks/.place.prio-hold" && [[ "$(jq -c . "$T/out")" == '["d1"]' ]] &&
  pass "3 W1: a priority 1 row dark 130 min, released for its retry (no hold line), is a silent box from .place.dark's first epoch, exempt" ||
  fail "3 W1: $(cat "$T/asks/.place.prio-hold") | exempt $(cat "$T/out")"
rm -f "$T/asks/.place.dark" "$T/asks/.place.prio-hold"; : >"$T/asks/.place.wait"

# 4. the tick
# tick QUEUE HELD...: HELD = id=<why>@<minutes held>; the pin stub holds each with its why.
tick() {
  local h id rest
  printf '%s' "$1" >"$T/q.json"; shift
  : >"$T/took"; : >"$T/alarms"; rm -f "$T/sent"; : >"$T/held"
  for h in "$@"; do
    id="${h%%=*}"; rest="${h#*=}"
    printf '%s\n' "$id" >>"$T/held"; printf '%s' "${rest%@*}" >"$T/why/$id"
    [[ "${rest##*@}" == - ]] || printf '%s\tx\t%s\t0\n' "$id" "$(( NOW - ${rest##*@} * 60 ))" >>"$T/asks/.place.prio-hold.seed"
  done
  [[ -f "$T/asks/.place.prio-hold.seed" && "${KEEP_TRACK:-0}" == 0 ]] && mv -f "$T/asks/.place.prio-hold.seed" "$T/asks/.place.prio-hold"
  rm -f "$T/asks/.place.prio-hold.seed"
  run eval '
    spl_ww_state() { :; }; spl_spawn_group_feed() { :; }; spl_spawn_q_rows() { cat "$T/q.json"; }
    spl_spawn_place_stalled() { return 1; }; spl_spawn_place_supply() { :; }
    spl_spawn_place_mark() { jq -c "[.[] | . + {_l: true, _h: false, _k: false}]" <<<"$1"; }
    spl_spawn_place_seat_alarm() { :; }; spl_spawn_after_alarm() { echo after >>"$T/alarms"; }; spl_spawn_place_dark_alarm() { echo dark >>"$T/alarms"; }
    for f in paused_hold work_window_hold agy_hold away_hold agy_box_hold dark_hold; do eval "spl_spawn_place_$f() { printf %s \"\$1\"; }"; done
    spl_spawn_place_after_hold() { printf %s "$1"; }; spl_spawn_place_dispatch() { printf c-002@sat; }
    spl_spawn_place_pin_hold() { local i; while IFS= read -r i; do [[ -n "$i" ]] && spl_spawn_place_wait "$i" "$(cat "$T/why/$i")"; done <"$T/held"
      jq -c --rawfile h "$T/held" "[.[] | select(.ask_id as \$i | \$h | split(\"\\n\") | index(\$i) | not)]" <<<"$1"; }
    spl_spawn_place_band_sample() { :; }; spl_spawn_place_no_room() { return 1; }
    spl_spawn_place_take() { jq -r .ask_id <<<"$2" >>"$T/took"; return 0; }
    spl_spawn_q_send() { printf "%s|%s|%s\n" "$2" "$3" "$5" >>"$T/sent"; }
    spl_spawn_place_tick c-001@sat'
}
took() { paste -sd' ' "$T/took"; }
CORD="pinned to boxa: box boxa is CORDONED (do_spl_box_cordon)"
tick "$(q "$(row a2 2)" "$(row f4 4)")" "a2=$CORD@130"
if [[ "$(took)" == f4 ]] && grep -q "INFO priority grace: ask f4 (priority 4) may start: .*a2 (priority 2, box cordoned, held 130 min >= 120 min)" "$T/err" &&
   [[ "$(grep -c . "$T/sent" 2>/dev/null)" == 1 ]] && grep -q '^c-002@sat|note|\*\*SPAWN QUEUE: priority grace time passed (120 min' "$T/sent" &&
   grep -q $'^a2\tbox cordoned\t[0-9]*\t1$' "$T/asks/.place.prio-hold"; then
  pass "4 a priority 2 ask cordoned 130 min: the priority 4 row is placed, one INFO line, ONE note to the dispatch holder, told stamped"
else fail "4 cordon 130: took '$(took)' | sent $(cat "$T/sent" 2>/dev/null) | $(grep -m3 -i 'grace\|barrier' "$T/err") | $(cat "$T/asks/.place.prio-hold")"; fi
[[ "$(sort -u "$T/alarms" | paste -sd' ')" == "after dark" ]] && pass "4 the dark-box and After: alarms still ran" || fail "4 alarms: $(cat "$T/alarms")"
KEEP_TRACK=1 tick "$(q "$(row a2 2)" "$(row f4 4)")" "a2=$CORD@-"
[[ "$(took)" == f4 && ! -s "$T/sent" ]] && pass "4 the next tick: placed again, no second note (once per hold episode)" || fail "4 repeat: took '$(took)' | sent $(cat "$T/sent" 2>/dev/null)"
grep -q '"a2"' "$T/q.json" && pass "4 the held ask stays in the queue at its place (never declined or moved)" || fail "4 held row"
rm -f "$T/asks/.place.prio-hold"
tick "$(q "$(row a2 2)" "$(row f4 4)")" "a2=$CORD@60"
[[ -z "$(took)" ]] && pass "4 cordoned 60 min (< 120): the priority 4 row waits" || fail "4 cordon 60: took '$(took)'"
rm -f "$T/asks/.place.prio-hold"
tick "$(q "$(row a2 2)" "$(row b3 3)" "$(row f4 4)")" "a2=$CORD@130" "b3=pinned to boxa: box boxa is DEGRADED@-"
[[ -z "$(took)" ]] && pass "4 mixed: an exempt 2 and a DEGRADED (non-qualifying) 3 -> the 4 waits" || fail "4 mixed: took '$(took)'"
rm -f "$T/asks/.place.prio-hold"
tick "$(q "$(row a2 2)" "$(row f4 4)")" "a2=held: waiting on SPL-9: landed 2026-12-16T08:00Z, placed after its 30 min delay (12 min left)@130"
[[ -z "$(took)" ]] && pass "4 a post-land After: delay is never exempt (W2): the 4 waits" || fail "4 delay: took '$(took)'"
rm -f "$T/asks/.place.prio-hold"
tick "$(q "$(row a2 2)" "$(row f4 4)")" "a2=held: waiting on SPL-9: not landed on origin/master@130"
[[ "$(took)" == f4 ]] && grep -q "After: prerequisite, held 130 min" "$T/err" && pass "4 a stuck After: prerequisite 130 min: the 4 is placed (Q12 = C)" || fail "4 stuck after: took '$(took)'"
rm -f "$T/asks/.place.prio-hold"
tick "$(q "$(row a2 2)" "$(row f4 4)")" "a2=placed as agy, and the agy program or its login is missing on boxa@130"
[[ -z "$(took)" ]] && pass "4 a missing agy program never counts: the 4 waits" || fail "4 agy missing: took '$(took)'"
rm -f "$T/asks/.place.prio-hold"
SPAWN_PRIO_UNBLOCK_GRACE_MIN=0 tick "$(q "$(row a2 2)" "$(row f4 4)")" "a2=$CORD@130"
[[ -z "$(took)" ]] && pass "4 grace 0 = off: the 4 waits" || fail "4 grace 0: took '$(took)'"
rm -f "$T/asks/.place.prio-hold"
tick "$(q "$(row a2 2)" "$(row h4 4)" "$(row f5 5)")" "a2=$CORD@130" "h4=$CORD@30"
[[ -z "$(took)" ]] && pass "4 priority 5 behind an exempt 2 and a cordoned 4 under the grace time: waits" || fail "4 five a: took '$(took)'"
rm -f "$T/asks/.place.prio-hold"
tick "$(q "$(row a2 2)" "$(row h4 4)" "$(row f5 5)")" "a2=$CORD@130" "h4=$CORD@125"
[[ "$(took)" == f5 ]] && pass "4 priority 5 once every 1..4 ask above it is exempt: placed" || fail "4 five b: took '$(took)' | $(grep -i grace "$T/err")"


# 5. a priority 3 row behind a priority 1 ask held past the grace time (R7
# c-129 W2): the barrier held it (owner HUM-10 2026-12-17), so the grace
# time names it like a 4 or a 5: INFO line, ONE note; CONTROL under 120 min
rm -f "$T/asks/.place.prio-hold"
tick "$(q "$(row a1 1)" "$(row b3 3)")" "a1=$CORD@130"
[[ "$(took)" == b3 ]] && grep -q "INFO priority grace: ask b3 (priority 3) may start: .*a1 (priority 1, box cordoned, held 130 min >= 120 min)" "$T/err" &&
  [[ "$(grep -c . "$T/sent" 2>/dev/null)" == 1 ]] && grep -q 'meanwhile ask b3 (priority 3)' "$T/sent" &&
  pass "5 a priority 1 ask cordoned 130 min: the priority 3 row is placed, named in one INFO line and ONE note" ||
  fail "5 p3 grace: took '$(took)' | sent $(cat "$T/sent" 2>/dev/null) | $(grep -m3 -i 'grace\|barrier' "$T/err")"
rm -f "$T/asks/.place.prio-hold"
tick "$(q "$(row a1 1)" "$(row b3 3)")" "a1=$CORD@60"
[[ -z "$(took)" && ! -s "$T/sent" ]] && ! grep -q "priority grace" "$T/err" &&
  pass "5 CONTROL: cordoned 60 min (< 120): the priority 3 row waits, no grace line, no note" || fail "5 control: took '$(took)' | sent $(cat "$T/sent" 2>/dev/null)"
rm -f "$T/asks/.place.prio-hold"

echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
