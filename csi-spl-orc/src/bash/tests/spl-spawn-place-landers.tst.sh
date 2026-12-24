#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8653 (owner HUM-10, t1 26fb2390, msg d08fb858, poll bdb504af
#          = Y: "LAND rows (PASS + GO) skip the night class band (bug 45%,
#          OVER), so 19 landers stop waiting behind feature rows"). The
#          placer's band pick takes a LAND row right after the review seats,
#          ahead of the tiers and the bands; the PRIO-01 hold and the room
#          hold stay above it.
#   1. spl_spawn_place_band: a priority 4 bug LAND row behind feature rows
#      while bug is OVER -> the LAND row is picked (slug -land, -land-r<N>,
#      and a brief LAND heading marked _d); one bypass log line, WHY land
#   2. a priority 3 LAND row behind a priority 3 feature head (strict queue
#      order tier) -> the LAND row is picked
#   3. CONTROL: a non-LAND bug row behind the features keeps the band
#      behaviour (the feature is picked); a slug like -landing or
#      -land-review-notes is no LAND row (a -reviewer slug is a review
#      row since SPL-8926, spl-spawn-place-review-rows.tst.sh)
#   4. a logged review seat goes before a LAND row
#   5. spl_spawn_place_mark: _d is set from the brief's first heading
#      ("Lane brief: LAND", "LAND SPL-"), not for "POST-LAND R7 REVIEW"
#   6. the tick: a queued priority 1 row held on its pin -> no LAND row is
#      placed; CONTROL: with none, the LAND row is placed before the feature
#      head; the room hold (no_room) holds the LAND row too
#   7. SPL-9110 (owner poll d28be97a = B: "a land row released by its After:
#      ranks right after the P1 rows"): a priority 3 LAND row with no LAND
#      heading (_d false) and a -land-r<N>-<hex> or -land<N>-<hex> slug, behind
#      priority 2 rows -> the LAND row is picked (band and tick); CONTROL:
#      -land2-review, -highland-<hex>, -handland2-<hex> and -land-r4-zz are
#      no LAND rows (the priority 2 head is taken)
# RED control: PLACE_FUNC=<origin/master's spl-spawn-place.func.sh, copied into
# src/bash/run so its siblings load> fails 9 of 14 (1, 2,
# 4b, 5 and 6b); the 5 controls pass. SPL-9110: origin/master 28e9399c72's
# spl-spawn-place.func.sh fails the 4 case 7 picks; the case 7 control passes.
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
SEAT4=44000000-0000-4000-8000-000000000004
mkdir -p "$T/asks" "$T/spool" "$T/briefs"
printf '2026-11-14T00:00:00Z\t%s\t%s\tc-001@sat\tseat\n' "$SEAT4" "$GO" >"$T/asks/bypass.tsv"
# the night of 12-20: bug 45%, OVER; feature under its hi
jq -n -c '{known: 20, unknown: 0, lanes: [], bypasses: [],
  by: {refactor: {n: 5, pct: 25, lo: 20, hi: 30, verdict: "ok"}, bug: {n: 9, pct: 45, lo: 20, hi: 30, verdict: "OVER"},
       feature: {n: 6, pct: 30, lo: 40, hi: 100, verdict: "UNDER"}}}' >"$T/share.json"

# row ID PRIO [CLASS] [PLACEMENT] [STATE]: one queue row.
row() {
  jq -n -c --arg i "$1" --argjson p "$2" --arg c "${3:-feature}" --arg pl "${4:-claude:lane-$1}" --arg s "${5:-queued}" \
    '{ask_id: $i, state: $s, class: $c, priority: $p, placement: $pl, position: 0, queue_len: 0}'
}
q() { printf '%s\n' "$@" | jq -s -c 'to_entries | map(.value + {position: (.key + 1), queue_len: length}) | map(.value // .)'; }

run() {
  env SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$T/asks" PROJ_PATH="$PROJ_ROOT" SPAWN_SHARE_DISPATCH=c-002@sat RHYTHM_NOW=2026-01-15T12:00Z \
    SPL_SPAWN_REVIEW_SEAT_GO="$GO" SHARE="$T/share.json" PLACE_FUNC="$PLACE_FUNC" SPAWN_PLACE_BRIEF_DIR="$T/briefs" T="$T" bash -c '
    do_log() { printf "%s\n" "$*"; }
    source "$1/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    source "$1/src/bash/run/spl-spawn-share.func.sh"
    source "$PLACE_FUNC"
    spl_spawn_share() { cat "$SHARE"; }
    spl_spawn_place_seat_slug() { return 0; }
    spl_ww_blocker() { return 1; }
    shift; "$@"' _ "$PROJ_ROOT" "$@" >"$T/out" 2>"$T/err"
}
picked() { jq -r '.ask_id // ""' "$T/out" 2>/dev/null; }
band() { run spl_spawn_place_band "$(jq -c '.[0]' <<<"$1")" "$1" c-001@sat; }

# 1. priority 4: a bug LAND row behind feature rows while bug is OVER
band "$(q "$(row f1 4)" "$(row f2 4)" "$(row L1 4 bug claude:c003-spl8635-land)")"
[[ "$(picked)" == L1 ]] && grep -q "INFO lander pick: ask L1" "$T/err" &&
  pass "1 a bug LAND row (-land) behind feature rows, bug OVER -> the LAND row is picked" || fail "1 -land: $(cat "$T/out") | $(tail -c 400 "$T/err")"
grep -qP '\tL1\tland\t' "$T/asks/bypass.tsv" && pass "1 one bypass log line, WHY land" || fail "1 bypass log: $(cat "$T/asks/bypass.tsv")"
band "$(q "$(row f1 4)" "$(row L2 4 bug claude:hand-deb-c003-spl8491-land-r3)")"
[[ "$(picked)" == L2 ]] && pass "1 a hand-pinned -land-r3 row is a LAND row" || fail "1 -land-r3: $(cat "$T/out") | $(tail -c 300 "$T/err")"
band "$(q "$(row f1 4)" "$(row L3 4 bug claude:c003-spl8583-merge | jq -c '._d = true')")"
[[ "$(picked)" == L3 ]] && pass "1 a row whose brief heading marks it LAND (_d) is a LAND row, whatever its slug" || fail "1 _d: $(cat "$T/out") | $(tail -c 300 "$T/err")"
band "$(q "$(row f1 4)" "$(row L4 4 bug claude:c003-spl1-land | jq -c '._l = false')" "$(row L5 4 bug claude:c003-spl2-land)")"
[[ "$(picked)" == L5 ]] && pass "1 a LAND row the placer cannot launch (_l false) is skipped for the next one" || fail "1 _l: $(cat "$T/out")"

# 2. priority 3: strict queue order would take the feature head
band "$(q "$(row f3 3)" "$(row L6 3 bug claude:c003-spl8635-land)")"
[[ "$(picked)" == L6 ]] && pass "2 a priority 3 LAND row is picked before the priority 3 feature head" || fail "2 tier 3: $(cat "$T/out") | $(tail -c 300 "$T/err")"

# 3. CONTROL: non-LAND rows keep the band behaviour
band "$(q "$(row f1 4)" "$(row b1 4 bug claude:c003-spl8000-fix)")"
[[ "$(picked)" == f1 ]] && grep -q "INFO band pick: ask f1" "$T/err" && pass "3 CONTROL a non-LAND bug row behind a feature, bug OVER -> the band picks the feature" || fail "3 control: $(cat "$T/out") | $(tail -c 300 "$T/err")"
band "$(q "$(row f1 4)" "$(row x1 4 bug claude:c003-landing-page)" "$(row x2 4 bug claude:c003-spl1-land-review-notes)" "$(row x3 4 bug claude:c003-island)")"
[[ "$(picked)" == f1 ]] && ! grep -q "lander pick" "$T/err" && pass "3 -landing-page, -land-review-notes and -island are no LAND rows" || fail "3 near slugs: $(cat "$T/out") | $(tail -c 300 "$T/err")"

# 4. a review seat goes first, then the lander
band "$(q "$(row f1 4)" "$(row L1 4 bug claude:c003-spl8635-land)" "$(row $SEAT4 4 bug agy:s4-reviewer)")"
[[ "$(picked)" == "$SEAT4" ]] && pass "4 a logged review seat is picked before a LAND row" || fail "4 seat first: $(cat "$T/out") | $(tail -c 300 "$T/err")"
band "$(q "$(row f1 4)" "$(row L1 4 bug claude:c003-spl8635-land)" "$(row b5 4 bug claude:x-reviewer)")"
[[ "$(picked)" == L1 ]] && pass "4 an unlogged -reviewer row is no seat: the LAND row is picked" || fail "4 unlogged: $(cat "$T/out") | $(tail -c 300 "$T/err")"

# 5. the mark: _d from the brief's first heading
printf '# Lane brief: LAND SPL-8583 (x), claude R7 PASS + line ok, GO given\n' >"$T/briefs/m1.md"
printf '# LAND SPL-8419 round 2\n' >"$T/briefs/m2.md"
printf '# Lane brief: POST-LAND R7 REVIEW (claude seat) of SPL-8352\n' >"$T/briefs/m3.md"
printf '# Lane brief: placer change\n\nLAND SPL-1 is not the heading\n' >"$T/briefs/m4.md"
run spl_spawn_place_mark "$(q "$(row a1 4 bug claude:m1)" "$(row a2 4 bug claude:m2)" "$(row a3 4 bug claude:m3)" "$(row a4 4 bug claude:m4)")"
d="$(jq -r '[.[] | "\(.ask_id)=\(._d)"] | join(" ")' "$T/out" 2>/dev/null)"
[[ "$d" == "a1=true a2=true a3=false a4=false" ]] && pass "5 _d: LAND headings marked, POST-LAND review and a body line not" || fail "5 mark: '$d' | $(tail -c 300 "$T/err")"

# 6. the tick, every hold and the launcher stubbed (as spl-spawn-place-prio-tiers.tst.sh case 5)
tick() {
  printf '%s' "$1" >"$T/q.json"; : >"$T/took"
  HELD="${2:-}" NOROOM="${3:-}" run eval '
    spl_ww_state() { :; }; spl_spawn_group_feed() { :; }; spl_spawn_q_rows() { cat "$T/q.json"; }
    spl_spawn_place_stalled() { return 1; }; spl_spawn_place_supply() { :; }
    spl_spawn_place_mark() { jq -c "[.[] | . + {_l: true, _h: false, _k: false}]" <<<"$1"; }
    spl_spawn_place_seat_alarm() { :; }; spl_spawn_after_alarm() { :; }; spl_spawn_place_dark_alarm() { :; }
    for f in paused_hold work_window_hold agy_hold away_hold agy_box_hold dark_hold; do eval "spl_spawn_place_$f() { printf %s \"\$1\"; }"; done
    spl_spawn_place_after_hold() { printf %s "$1"; }
    spl_spawn_place_pin_hold() { local i; for i in $HELD; do spl_spawn_place_wait "$i" "pinned to boxa: box boxa is CORDONED"; done
      jq -c --arg h " $HELD " "[.[] | select(.ask_id as \$i | \$h | contains(\" \" + \$i + \" \") | not)]" <<<"$1"; }
    spl_spawn_place_band_sample() { :; }
    spl_spawn_place_no_room() { [[ -n "$NOROOM" ]] && { printf %s "$NOROOM"; return 0; }; return 1; }
    spl_spawn_place_seat_take() { return 1; }; spl_spawn_place_preempt_take() { return 1; }
    spl_spawn_place_take() { jq -r .ask_id <<<"$2" >>"$T/took"; return 0; }
    spl_spawn_place_tick c-001@sat'
}
took() { paste -sd' ' "$T/took" 2>/dev/null; }
A1=11111111-0000-4000-8000-000000000001
tick "$(q "$(row $A1 1)" "$(row f3 3)" "$(row L6 3 bug claude:c003-spl8635-land)")" "$A1"
[[ -z "$(took)" ]] && pass "6 tick: a priority 1 row held on its pin -> the LAND row still holds" || fail "6 p1: took '$(took)' | $(tail -c 400 "$T/err")"
: >"$T/asks/.place.wait"
tick "$(q "$(row f3 3)" "$(row L6 3 bug claude:c003-spl8635-land)")"
[[ "$(took)" == L6 ]] && pass "6 tick: no priority 1 waiting -> the LAND row is placed before the feature head" || fail "6 land: took '$(took)' | $(tail -c 400 "$T/err")"
tick "$(q "$(row f3 3)" "$(row L6 3 bug claude:c003-spl8635-land)")" "" "box boxa is CORDONED"
[[ -z "$(took)" ]] && pass "6 tick: the room hold (a cordon) holds the LAND row too" || fail "6 no room: took '$(took)' | $(tail -c 400 "$T/err")"

# 7. SPL-9110: a released priority 3 LAND row ranks before priority 2 rows
for s in c003-spl8956-land-r4-ade3f296 c003-spl8975-land2-2a44fb5b; do
  band "$(q "$(row p2a 2)" "$(row p2b 2 bug)" "$(row L7 3 bug "claude:$s")")"
  [[ "$(picked)" == L7 ]] && grep -q "INFO lander pick: ask L7" "$T/err" &&
    pass "7 band: a priority 3 LAND row ($s, no LAND heading) behind priority 2 rows -> the LAND row is picked" ||
    fail "7 band $s: $(cat "$T/out") | $(tail -c 300 "$T/err")"
  : >"$T/asks/.place.wait"
  tick "$(q "$(row p2a 2)" "$(row p2b 2 bug)" "$(row L7 3 bug "claude:$s")")"
  [[ "$(took)" == L7 ]] && pass "7 tick: the released priority 3 LAND row ($s) is placed before the priority 2 head" ||
    fail "7 tick $s: took '$(took)' | $(tail -c 400 "$T/err")"
done
band "$(q "$(row p2a 2)" "$(row y1 3 bug claude:c003-spl1-land2-review)" "$(row y2 3 bug claude:c003-highland-ade3f296)" \
  "$(row y3 3 bug claude:c003-handland2-ab12cd3)" "$(row y4 3 bug claude:c003-spl1-land-r4-zz)")"
[[ "$(picked)" == p2a ]] && ! grep -q "lander pick" "$T/err" &&
  pass "7 CONTROL -land2-review, -highland-<hex>, -handland2-<hex>, -land-r4-zz are no LAND rows: the priority 2 head is taken" ||
  fail "7 near slugs: $(cat "$T/out") | $(tail -c 300 "$T/err")"

echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
