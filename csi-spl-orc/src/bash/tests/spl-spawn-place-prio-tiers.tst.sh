#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 150 row B15b (section 3.4.1, cases C411 and C412; owner
#          HUM-10 poll 42eb27c6 Q6 = A, Q9 = B, poll 2846b563 Q11 = B, poll
#          9813894b Q13 = A; t1 45c362c9 msgs 2d66a327, 2823645a). The
#          placer's priority barrier: a queued priority 1..3 ask, held or
#          not, blocks priority 4 and 5; a queued priority 4 ask blocks 5.
#   1. spl_spawn_place_barrier: the lowest effective priority of the
#      queued rows (ci = 1, none = 3, an acked row does not count), 5 empty
#   2. spl_spawn_place_barrier_line: a priority 4 row waits behind a priority
#      2 ask a pin hold keeps out of the line; one INFO line names the
#      waiting ask, the blocker and its .place.wait reason
#   3. Q13 = A, back for review rows with SPL-9674 (owner msg a7adc444): a
#      logged priority 5 review seat waits behind a held priority 4 ask, and
#      behind a queued priority 1 ask;
#      spl_spawn_place_seat_take finds no seat to pass the CPU overflow hold
#   4. tiers 4 and 5: with only 4 and 5 queued, a logged priority 4 seat is
#      picked first; the bands pick only among priority 4 rows (an under-band
#      priority 5 bug does not jump them)
#   5. the tick: a held priority 2 ask -> no priority 4 row is placed; a
#      launcher HOLD (rc 10) on a priority 3 head never falls through to a
#      priority 4 row; a held priority 4 ask keeps a priority 5 seat out;
#      CONTROL: only 4 and 5 queued -> the 4 is placed; SPL-9674: P5 land, P4
#      review, P3 takeover, P2 author and P2 land rows start by priority, the
#      land row first within 2
#   6. spl_spawn_place_seat_alarm stays silent for a priority 5 seat that
#      waits only on the barrier; CONTROL: it fires once the barrier is 5
#   7. owner HUM-10 2026-12-17 (relayed by c-001 f8f86835): "You should
#      not even start lanes with prio-03 and prio-04 and prio-05 if YOU DO
#      HAVE LANES which are queueing with prio-01": a queued priority 1 ask,
#      held or not, holds priority 3 rows too (a feature, a bypass head, a
#      review seat); a priority 2 row still starts; SPL-9581 (owner msgs
#      4097729f, d02b43dd): behind a priority 2 ask a priority 3 row waits
#      too, but not behind one on a cordon (it cannot start); a flagged and a
#      dragged (owner-bypass) priority 3 head wait too, and start once no
#      priority 1 is queued; case 6 at barrier 1: a priority 3 seat's alarm
#      stays silent (R7 c-129 W1)
# RED control: PLACE_FUNC=<origin/master's spl-spawn-place.func.sh> fails 1-5;
# the placer before the 2026-12-17 change fails 7.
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
GO=994f2257-8ad1-4010-88c8-4f0a16230937
SEAT5=55000000-0000-4000-8000-000000000005
A1P=11110000-0000-4000-8000-000000000001
SEAT4=44000000-0000-4000-8000-000000000004
SEAT3=33000000-0000-4000-8000-000000000003
mkdir -p "$T/asks" "$T/spool"
printf '2026-11-14T00:00:00Z\t%s\t%s\tc-001@sat\tseat\n' "$SEAT5" "$GO" "$SEAT4" "$GO" "$SEAT3" "$GO" >"$T/asks/bypass.tsv"
jq -n -c '{known: 10, unknown: 0, lanes: [], bypasses: [],
  by: {refactor: {n: 3, pct: 30, lo: 20, hi: 30, verdict: "ok"}, bug: {n: 1, pct: 10, lo: 20, hi: 30, verdict: "UNDER"},
       feature: {n: 6, pct: 60, lo: 40, hi: 100, verdict: "ok"}}}' >"$T/share.json"

# row ID PRIO [CLASS] [PLACEMENT] [STATE]: one queue row.
row() {
  jq -n -c --arg i "$1" --argjson p "$2" --arg c "${3:-feature}" --arg pl "${4:-claude:lane-$1}" --arg s "${5:-queued}" \
    '{ask_id: $i, state: $s, class: $c, priority: $p, placement: $pl, position: 0, queue_len: 0}'
}
# q ROW...: the rows as a queue, positions in the given order.
q() { printf '%s\n' "$@" | jq -s -c 'to_entries | map(.value + {position: (.key + 1), queue_len: length}) | map(.value // .)'; }

# run FN ARGS...: FN from the placer, with stubs; stdout to $T/out, stderr to $T/err.
run() {
  env SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$T/asks" PROJ_PATH="$PROJ_ROOT" SPAWN_SHARE_DISPATCH=c-002@sat RHYTHM_NOW=2026-01-15T12:00Z \
    SPL_SPAWN_REVIEW_SEAT_GO="$GO" SHARE="$T/share.json" PLACE_FUNC="$PLACE_FUNC" T="$T" bash -c '
    do_log() { printf "%s\n" "$*"; }
    source "$1/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    source "$1/src/bash/run/spl-spawn-share.func.sh"
    source "$PLACE_FUNC"
    spl_spawn_share() { cat "$SHARE"; }
    spl_spawn_place_seat_slug() { return 0; }
    shift; "$@"' _ "$PROJ_ROOT" "$@" >"$T/out" 2>"$T/err"
}
ids() { jq -r '[.[].ask_id] | join(" ")' "$T/out" 2>/dev/null; }

# 1. the barrier value
bar() { run spl_spawn_place_barrier "$1"; cat "$T/out"; }
[[ "$(bar "$(q "$(row a 3)" "$(row b 4)" "$(row c 5)")")" == 3 ]] && pass "1 queued 3, 4, 5 -> barrier 3" || fail "1 3/4/5: $(cat "$T/out" "$T/err")"
[[ "$(bar "$(q "$(row a 5 ci)")")" == 1 ]] && pass "1 a ci row counts as priority 1" || fail "1 ci: $(cat "$T/out")"
[[ "$(bar "$(q "$(row a 4)" "$(row b 5)")")" == 4 ]] && pass "1 queued 4 and 5 -> barrier 4" || fail "1 4/5: $(cat "$T/out")"
[[ "$(bar "$(q "$(row a 1 feature claude:x acked)" "$(row b 5)")")" == 5 ]] && pass "1 an acked (placing) priority 1 row does not count" || fail "1 acked: $(cat "$T/out")"
[[ "$(bar "$(q "$(row a null)")")" == 3 ]] && pass "1 a row with no priority counts as 3" || fail "1 null: $(cat "$T/out")"
[[ "$(bar '[]')" == 5 ]] && pass "1 empty queue -> barrier 5" || fail "1 empty: $(cat "$T/out")"

# 2. the line: a priority 4 row behind a held priority 2 ask
A2=22222222-0000-4000-8000-000000000002; A4=44444444-0000-4000-8000-000000000004
all="$(q "$(row $A2 2)" "$(row $A4 4)")"
printf '%s\t%s\t%s\n' "$A2" 1765000000 "pinned to boxa: box boxa is CORDONED (do_spl_box_cordon)" >"$T/asks/.place.wait"
run spl_spawn_place_barrier_line "$(q "$(row $A4 4)")" 2 "$all"
if [[ "$(ids)" == "" ]] && grep -q "INFO priority barrier: ask 44444444 (priority 4) waits: a priority 1..3 ask is queued (spec 150 3.4.1, Q9 = B; a row that cannot start holds none, SPL-9581): 22222222 (priority 2: pinned to boxa: box boxa is CORDONED" "$T/err"; then
  pass "2 a priority 4 row waits behind a held priority 2 ask; the INFO line names it and its hold"
else fail "2 barrier line: out $(head -c 300 "$T/out") | err $(head -c 400 "$T/err")"; fi
run spl_spawn_place_barrier_line "$(q "$(row a 3)" "$(row $A4 4)")" 3 "$(q "$(row a 3)" "$(row $A4 4)")"
[[ "$(ids)" == a ]] && grep -q "22222222\|in line" "$T/err" && pass "2 a launchable priority 3 row stays in the line, the 4 waits (blocker: in line)" || fail "2 mixed: $(ids) | $(cat "$T/err")"
run spl_spawn_place_barrier_line "$(q "$(row $A4 4)" "$(row c 5)")" 4 "$(q "$(row $A4 4)" "$(row c 5)")"
[[ "$(ids)" == "$A4" ]] && pass "2 queued 4 and 5: the 4 stays, the 5 waits" || fail "2 4/5: $(ids)"
: >"$T/asks/.place.wait"

# 3. Q13 = A, for review rows too (SPL-9674, owner msg a7adc444): a priority 5
#    seat waits behind a held priority 4 ask and behind a priority 1 ask
all="$(q "$(row $A4 4)" "$(row $SEAT5 5 bug agy:s5-reviewer)")"
run spl_spawn_place_barrier_line "$(q "$(row $SEAT5 5 bug agy:s5-reviewer)")" 4 "$all"
[[ "$(ids)" == "" ]] && grep -q "ask 55000000 (priority 5) waits" "$T/err" &&
  pass "3 a logged priority 5 review seat waits behind a held priority 4 ask (SPL-9674)" || fail "3 seat 5: $(ids) | $(cat "$T/err")"
all="$(q "$(row $A1P 1)" "$(row $SEAT5 5 bug agy:s5-reviewer)")"
run spl_spawn_place_barrier_line "$(q "$(row $SEAT5 5 bug agy:s5-reviewer)")" 1 "$all"
line="$(cat "$T/out")"
[[ "$(ids)" == "" ]] && grep -q "ask 55000000 (priority 5) waits: a priority 1..4 ask is queued (spec 150 3.4.1, Q9 = B; a row that cannot start holds none" "$T/err" &&
  pass "3 a logged priority 5 review seat waits behind a queued priority 1 ask" || fail "3 seat 5 p1: $(ids) | $(cat "$T/err")"
run spl_spawn_place_seat_take c-001@sat "$line" "the fleet load target says hold: past the overflow mark"
[[ ! -s "$T/out" ]] && ! grep -q "review seat past" "$T/err" && pass "3 no review seat passes the overflow hold while the barrier holds it" || fail "3 seat take: $(cat "$T/out" "$T/err")"

# 4. tiers 4 and 5: the seat of the tier first, bands within the tier
all="$(q "$(row f4 4 feature)" "$(row $SEAT4 4 bug agy:s4-reviewer)" "$(row b5 5 bug)")"
run spl_spawn_place_band "$(jq -c '.[0]' <<<"$all")" "$all"
[[ "$(jq -r .ask_id "$T/out")" == "$SEAT4" ]] && pass "4 a logged priority 4 review seat is picked first once tier 4 is open" || fail "4 seat 4: $(cat "$T/out") | $(cat "$T/err")"
all="$(q "$(row f4 4 feature)" "$(row r4 4 refactor)" "$(row b5 5 bug)")"
run spl_spawn_place_band "$(jq -c '.[0]' <<<"$all")" "$all"
[[ "$(jq -r .ask_id "$T/out")" == f4 ]] && grep -q "INFO band pick: ask f4" "$T/err" &&
  pass "4 the bands pick only among priority 4 rows: the under-band priority 5 bug does not jump them" || fail "4 tier bands: $(cat "$T/out") | $(cat "$T/err")"

# 5. the tick, with every hold and the launcher stubbed
# HELD: ask ids the pin hold keeps out of the line; HOLD10: ids the launcher holds.
tick() {
  printf '%s' "$1" >"$T/q.json"; : >"$T/took"
  HELD="${2:-}" HOLD10="${3:-}" run eval '
    spl_ww_state() { :; }; spl_spawn_group_feed() { :; }; spl_spawn_q_rows() { cat "$T/q.json"; }
    spl_spawn_place_stalled() { return 1; }; spl_spawn_place_supply() { :; }
    spl_spawn_place_mark() { jq -c "[.[] | . + {_l: true, _h: false, _k: false}]" <<<"$1"; }
    spl_spawn_place_seat_alarm() { :; }; spl_spawn_after_alarm() { :; }; spl_spawn_place_dark_alarm() { :; }
    for f in paused_hold work_window_hold agy_hold away_hold agy_box_hold dark_hold; do eval "spl_spawn_place_$f() { printf %s \"\$1\"; }"; done
    spl_spawn_place_after_hold() { printf %s "$1"; }
    spl_spawn_place_pin_hold() { local i; for i in $HELD; do spl_spawn_place_wait "$i" "pinned to boxa: box boxa is CORDONED"; done
      jq -c --arg h " $HELD " "[.[] | select(.ask_id as \$i | \$h | contains(\" \" + \$i + \" \") | not)]" <<<"$1"; }
    spl_spawn_place_band_sample() { :; }; spl_spawn_place_no_room() { return 1; }
    spl_spawn_place_take() { local i; i="$(jq -r .ask_id <<<"$2")"; echo "$i" >>"$T/took"; [[ " $HOLD10 " == *" $i "* ]] && return 10; return 0; }
    eval "${PRE:-}"
    spl_spawn_place_tick c-001@sat'
}
took() { paste -sd' ' "$T/took" 2>/dev/null; }
tick "$(q "$(row $A2 2)" "$(row $A4 4)")" "$A2"
[[ -z "$(took)" ]] && grep -q "INFO priority barrier: ask 44444444 (priority 4) waits" "$T/err" &&
  pass "5 tick: a priority 2 ask held on its pin -> the priority 4 row is not placed (Q9 = B)" || fail "5 held 2: took '$(took)' | $(tail -c 400 "$T/err")"
tick "$(q "$(row p3 3)" "$(row $A4 4)")" "" "p3"
[[ "$(took)" == p3 ]] && pass "5 tick: a launcher HOLD on the priority 3 head never falls through to the priority 4 row" || fail "5 hold 10: took '$(took)' | $(tail -c 400 "$T/err")"
tick "$(q "$(row $A4 4)" "$(row $SEAT5 5 bug agy:s5-reviewer)")" "$A4"
[[ -z "$(took)" ]] && pass "5 tick: a held priority 4 ask keeps the priority 5 review seat out (SPL-9674)" || fail "5 seat 5: took '$(took)' | $(tail -c 400 "$T/err")"
tick "$(q "$(row $A1P 1)" "$(row $SEAT5 5 bug agy:s5-reviewer)")" "$A1P"
[[ -z "$(took)" ]] && pass "5 tick: a held priority 1 ask keeps the priority 5 review seat out" || fail "5 seat 5 p1: took '$(took)' | $(tail -c 400 "$T/err")"
tick "$(q "$(row $A4 4)" "$(row c5 5)")"
[[ "$(took)" == "$A4" ]] && pass "5 CONTROL tick: only 4 and 5 queued -> the priority 4 row is placed" || fail "5 control: took '$(took)' | $(tail -c 400 "$T/err")"
L=("$(row L5 5 bug claude:c003-x-land-fe236be4)" "$(row R4 4 bug grok:c003-y-r7)" "$(row T3 3 bug claude:c003-z-takeover-r2)" "$(row a2 2)" "$(row L2 2 bug claude:c003-w-land)")
order=""
for _ in 1 2 3 4 5; do
  tick "$(q "${L[@]}")"; id="$(took)"; order+="${order:+ }$id"
  for i in "${!L[@]}"; do [[ "$(jq -r .ask_id <<<"${L[$i]}")" != "$id" ]] || unset "L[$i]"; done
done
[[ "$order" == "L2 a2 T3 R4 L5" ]] && pass "5 ticks: by priority 2, 3, 4, 5; the P2 land row before the older P2 author row (SPL-9674)" || fail "5 order: '$order' | $(tail -c 400 "$T/err")"
: >"$T/asks/.place.wait"

# 6. the review-seat alarm: silent while the seat waits only on the barrier
# alarm BAR [BLOCKER_PRIO SEAT SEAT_PRIO]: the seat 60 min in line behind the blocker.
alarm() {
  rm -f "$T/asks/.place.seat-alarm" "$T/asks/.place.seat-alarm.last" "$T/sent"
  printf '%s\t%s\t%(%s)T\n' "${3:-$SEAT5}" "$(( $(date +%s) - 3600 ))" -1 >"$T/asks/.place.seat-held"
  q "$(row $A4 "${2:-4}")" "$(row "${3:-$SEAT5}" "${4:-5}" bug agy:s-reviewer)" | jq -c '.[1].wait_s = 3600' >"$T/a.json"
  SPAWN_PLACE_BARRIER="$1" run eval '
    spl_spawn_after_held() { return 1; }; spl_spawn_place_no_room() { printf "agent windows 40 >= the ceiling 40"; }
    spl_spawn_place_seat_past() { return 1; }; spl_spawn_place_seat_what() { printf "reviews: X"; }
    spl_spawn_q_send() { echo "$5" >>"$T/sent"; }; spl_asks_alert_post() { echo post >>"$T/sent"; }
    spl_spawn_place_seat_alarm c-001@sat "$(cat "$T/a.json")"'
}
alarm 1 1
[[ ! -s "$T/sent" ]] && pass "6 no review-seat alarm for a priority 5 seat waiting only on a priority 1 barrier (B15b)" || fail "6 alarm fired: $(head -c 300 "$T/sent")"
alarm 4
[[ ! -s "$T/sent" ]] && pass "6 no alarm for a priority 5 seat waiting only on a priority 4 barrier (SPL-9674)" || fail "6 bar 4: $(cat "$T/sent" 2>/dev/null) | $(tail -c 300 "$T/err")"
alarm 5
grep -q "review seat(s) held" "$T/sent" 2>/dev/null && pass "6 CONTROL: barrier 5 -> the seat's alarm fires as before" || fail "6 control: $(cat "$T/sent" 2>/dev/null) | $(tail -c 300 "$T/err")"
alarm 1 1 "$SEAT3" 3
[[ ! -s "$T/sent" ]] && pass "6 no review-seat alarm for a priority 3 seat waiting only on a priority 1 barrier (R7 c-129 W1)" || fail "6 alarm fired at barrier 1: $(head -c 300 "$T/sent")"
alarm 3 2 "$SEAT3" 3
grep -q "review seat(s) held" "$T/sent" 2>/dev/null && pass "6 CONTROL: barrier 3 -> the priority 3 seat's alarm fires as before" || fail "6 control bar 3: $(cat "$T/sent" 2>/dev/null) | $(tail -c 300 "$T/err")"

# 7. a queued priority 1 ask holds priority 3 too (owner 2026-12-17)
A1=11111111-0000-4000-8000-000000000001
all="$(q "$(row $A1 1)" "$(row p3 3)" "$(row s3 3 bug agy:s3-reviewer)" "$(row p2 2)" "$(row $A4 4)")"
printf '%s\t%s\t%s\n' "$A1" 1765000000 "pinned to boxa: box boxa is CORDONED (do_spl_box_cordon)" >"$T/asks/.place.wait"
run spl_spawn_place_barrier_line "$(q "$(row p3 3)" "$(row s3 3 bug agy:s3-reviewer)" "$(row p2 2)" "$(row $A4 4)")" 1 "$all"
[[ "$(ids)" == p2 ]] && grep -q "INFO priority barrier: ask p3 (priority 3), s3 (priority 3), 44444444 (priority 4) waits: a priority 1..2 ask is queued (spec 150 3.4.1, Q9 = B; a row that cannot start holds none, SPL-9581): 11111111 (priority 1: pinned to boxa: box boxa is CORDONED" "$T/err" &&
  pass "7 a held priority 1 ask: the priority 3 feature, the priority 3 review seat and the 4 wait, the priority 2 row stays; the INFO line names the blocker" ||
  fail "7 prio 1 line: $(ids) | $(cat "$T/err")"
run spl_spawn_place_barrier_line "$(q "$(row p3 3)" "$(row $A4 4)")" 2 "$(q "$(row p2 2)" "$(row p3 3)" "$(row $A4 4)")"
[[ "$(ids)" == "" ]] && grep -q "ask p3 (priority 3), 44444444 (priority 4) waits: a priority 1..2 ask is queued" "$T/err" &&
  pass "7 behind a priority 2 ask the priority 3 row waits too, as the 4 does (SPL-9581, owner msg 4097729f)" || fail "7 bar 2: $(ids) | $(cat "$T/err")"
tick "$(q "$(row $A1 1)" "$(row p3 3)" "$(row $A4 4)")" "$A1"
[[ -z "$(took)" ]] && pass "7 tick: a priority 1 ask held on its pin -> no priority 3 or 4 row is placed" || fail "7 tick held 1: took '$(took)' | $(tail -c 400 "$T/err")"
tick "$(q "$(row $A1 1)" "$(row b3 3)" "$(row p2 2)")" "$A1"
[[ "$(took)" == p2 ]] && pass "7 tick: behind a held priority 1 ask the priority 2 row is placed, not the priority 3 head" || fail "7 tick 2: took '$(took)' | $(tail -c 400 "$T/err")"
PRE='spl_spawn_q_p1_stuck() { [[ "$(jq -r .ask_id <<<"$1")" == p2 ]]; }' tick "$(q "$(row p2 2)" "$(row p3 3)")" "p2"
[[ "$(took)" == p3 ]] && pass "7 tick: a priority 2 ask that cannot start (the stuck test, stubbed: this harness loads no queue file) holds no priority 3 row (SPL-9581, owner msg d02b43dd)" || fail "7 control tick: took '$(took)' | $(tail -c 400 "$T/err")"
# owner-bypass heads (R7 c-129 N1): a flagged row and a dragged row at priority 3
FL3="$(row fl3 3 | jq -c '.flag = "bypass"')"; DR3="$(row dr3 3 | jq -c '.rank_by = "HUM-10"')"
tick "$(q "$(row $A1 1)" "$FL3" "$DR3")" "$A1"
[[ -z "$(took)" ]] && pass "7 tick: a flagged and a dragged priority 3 head wait behind a held priority 1 ask" || fail "7 tick bypass: took '$(took)' | $(tail -c 400 "$T/err")"
tick "$(q "$FL3" "$DR3")"
[[ "$(took)" == fl3 ]] && pass "7 CONTROL tick: no priority 1 queued -> the flagged priority 3 head is placed" || fail "7 control bypass: took '$(took)' | $(tail -c 400 "$T/err")"
: >"$T/asks/.place.wait"

echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
