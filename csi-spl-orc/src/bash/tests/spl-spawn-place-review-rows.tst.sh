#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8926 (owner flow order 2026-12-18, msg 67117faf: the dispatch
#          holder places review seats and takeover lanes AHEAD of every new
#          author lane). The band took only -reviewer / -panel-seat rows on the
#          review-seat GO and -land / -land-r<N> rows, so do_spl_review_split's
#          -r7 / -tests-r7 seats, -takeover-r<N> lanes and -land-<sha8> rows
#          waited behind new bug author rows of the same priority.
#   1. spl_spawn_place_band, a priority 3 plain bug head: a -r7, a -tests-r7,
#      a -takeover-r2 and a -land-<sha8> row behind it -> that row is picked
#   5. SPL-9674 (owner t1 6d00fb7f, msg a7adc444; it ends SPL-9120): a review
#      seat, takeover or land row goes first only among its own priority, in
#      the band and at the barrier; so does a blocker; the review seats of
#      several priorities go by priority; a P1 row's prerequisite as before
#   2. several review rows -> the first by queue position
#   3. CONTROL: a priority 1 row and a ci row still come first; a priority 4
#      -r7 row waits behind a priority 3 author head (SPL-9674); near slugs (-r7x, -takeover-redo,
#      -land-notes, -panel-seat-no-ui-swap) are no review rows; a row the
#      placer cannot launch (_l false) is skipped
#   4. spl_spawn_place_review_row_jq is the one slug rule: the lander uses it
#   6. SPL-9532 (owner msg 67117faf; form 53e2a77c for ci): among priority 1
#      rows a ci row first, then a review seat, takeover, rewrite or LAND
#      row, then the rest, each oldest first; one that cannot start stops no
#      other row; the log line names the rule
# RED control: PLACE_FUNC=<origin/master's spl-spawn-place.func.sh, copied into
# src/bash/run so its siblings load> fails 8 of 13 (1, 2 and the _l case 3);
# the other controls pass.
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
mkdir -p "$T/asks" "$T/spool" "$T/briefs"
: >"$T/asks/bypass.tsv"
jq -n -c '{known: 20, unknown: 0, lanes: [], bypasses: [],
  by: {refactor: {n: 5, pct: 25, lo: 20, hi: 30, verdict: "ok"}, bug: {n: 9, pct: 45, lo: 20, hi: 30, verdict: "OVER"},
       feature: {n: 6, pct: 30, lo: 40, hi: 100, verdict: "UNDER"}}}' >"$T/share.json"

# row ID PRIO [CLASS] [PLACEMENT]: one queue row.
row() {
  jq -n -c --arg i "$1" --argjson p "$2" --arg c "${3:-bug}" --arg pl "${4:-claude:lane-$1}" \
    '{ask_id: $i, state: "queued", class: $c, priority: $p, placement: $pl, position: 0, queue_len: 0}'
}
q() { printf '%s\n' "$@" | jq -s -c 'to_entries | map(.value + {position: (.key + 1), queue_len: length}) | map(.value // .)'; }

run() {
  env SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$T/asks" PROJ_PATH="$PROJ_ROOT" SPAWN_SHARE_DISPATCH=c-002@sat RHYTHM_NOW=2026-01-15T12:00Z \
    SPL_SPAWN_REVIEW_SEAT_GO="$GO" SHARE="$T/share.json" PLACE_FUNC="$PLACE_FUNC" SPAWN_PLACE_BRIEF_DIR="$T/briefs" T="$T" T6="${T6:-}" bash -c '
    do_log() { printf "%s\n" "$*"; }
    source "$1/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    source "$1/src/bash/run/spl-spawn-share.func.sh"
    source "$PLACE_FUNC"
    spl_spawn_share() { cat "$SHARE"; }
    spl_spawn_place_seat_slug() { [[ "$1" != *-no-ui-swap ]]; }
    spl_ww_blocker() { return 1; }
    shift; "$@"' _ "$PROJ_ROOT" "$@" >"$T/out" 2>"$T/err"
}
picked() { jq -r '.ask_id // ""' "$T/out" 2>/dev/null; }
band() { run spl_spawn_place_band "$(jq -c '.[0]' <<<"$1")" "$1" c-001@sat; }
B="$(row b1 3)"

# 1. each review row kind behind a plain priority 3 bug head
for s in grok:c003-spl8868-r7 grok:c003-spl8867-tests-r7 claude:c003-spl8916-takeover-r2 claude:c003-spl8640-land-fe236be4; do
  band "$(q "$B" "$(row b2 3)" "$(row R 3 bug "$s")")"
  [[ "$(picked)" == R ]] && pass "1 $s behind a plain bug row -> picked" || fail "1 $s: $(cat "$T/out") | $(tail -c 300 "$T/err")"
done
grep -q "lander pick: ask R" "$T/err" && pass "1 the -land-<sha8> row is a LAND row" || fail "1 land-sha log: $(tail -c 300 "$T/err")"
band "$(q "$B" "$(row R 3 bug grok:c003-spl8868-r7)")"
grep -q "INFO review-row pick: ask R" "$T/err" && pass "1 one review-row log line" || fail "1 log: $(tail -c 300 "$T/err")"

# 2. the first review row by queue position
band "$(q "$B" "$(row t1 3 bug claude:c003-x-takeover-r1)" "$(row r1 3 bug agy:c003-y-r7)")"
[[ "$(picked)" == t1 ]] && pass "2 two review rows -> the first by position" || fail "2 order: $(cat "$T/out")"

# 3. controls
band "$(q "$B" "$(row R 3 bug grok:c003-spl8868-r7)" "$(row P1 1)")"
[[ "$(picked)" == P1 ]] && pass "3 CONTROL a priority 1 row still comes first" || fail "3 p1: $(cat "$T/out")"
band "$(q "$B" "$(row R 3 bug grok:c003-spl8868-r7)" "$(row C1 3 ci)")"
[[ "$(picked)" == C1 ]] && pass "3 CONTROL a ci row still comes first" || fail "3 ci: $(cat "$T/out")"
band "$(q "$B" "$(row R 4 bug grok:c003-spl8868-r7)")"
[[ "$(picked)" == b1 ]] && pass "3 a priority 4 -r7 row waits behind a priority 3 author head (SPL-9674)" || fail "3 prio: $(cat "$T/out")"
band "$(q "$B" "$(row n1 3 bug claude:c003-r7x)" "$(row n2 3 bug claude:c003-takeover-redo)" "$(row n3 3 bug claude:c003-land-notes)" "$(row n4 3 bug claude:c003-panel-seat-no-ui-swap)")"
[[ "$(picked)" == b1 ]] && ! grep -q "review-row pick\|lander pick" "$T/err" && pass "3 CONTROL near slugs are no review rows" || fail "3 near: $(cat "$T/out") | $(tail -c 300 "$T/err")"
band "$(q "$B" "$(row R 3 bug grok:c003-a-r7 | jq -c '._l = false')" "$(row R2 3 bug grok:c003-b-tests-r7)")"
[[ "$(picked)" == R2 ]] && pass "3 a review row the placer cannot launch is skipped" || fail "3 _l: $(cat "$T/out")"

# 5. SPL-9674 (owner HUM-10, t1 6d00fb7f, msg a7adc444): a review seat,
#    takeover or land row goes before the author rows of its own priority only
H2="$(row a2 2)"
band "$(q "$H2" "$(row a2b 2)" "$(row R3 3 bug grok:c003-spl8205-reviewer)" "$(row T4 4 bug claude:c003-x-takeover-r2)")"
[[ "$(picked)" == a2 ]] && ! grep -q "review-row pick" "$T/err" && pass "5a P2 author head, a P3 -reviewer and a P4 -takeover-r2 row -> the P2 head" || fail "5a: $(cat "$T/out") | $(tail -c 300 "$T/err")"
band "$(q "$H2" "$(row L5 5 bug claude:c003-spl8640-land-fe236be4)")"
[[ "$(picked)" == a2 ]] && pass "5b a P5 -land-<sha8> row waits behind a P2 author row" || fail "5b: $(cat "$T/out") | $(tail -c 300 "$T/err")"
band "$(q "$(row p1 1)" "$(row R3 3 bug grok:c003-spl8205-reviewer)")"
[[ "$(picked)" == p1 ]] && pass "5c CONTROL a P1 author row still wins over a P3 review row" || fail "5c: $(cat "$T/out")"
band "$(q "$H2" "$(row R3 3 bug grok:c003-spl8205-reviewer)" "$(row C3 3 ci)")"
[[ "$(picked)" == C3 ]] && pass "5d CONTROL a ci row still wins over a P3 review row" || fail "5d: $(cat "$T/out")"
band "$(q "$(row T4 4 bug claude:c003-x-takeover-r2)" "$(row a3 3)" "$(row R3 3 bug agy:c003-y-r7)")"
[[ "$(picked)" == R3 ]] && pass "5e a P4 takeover (first by position), a P3 author and a P3 review row -> the P3 review row" || fail "5e: $(cat "$T/out")"
band "$(q "$H2" "$(row R3 3 bug agy:c003-y-r7 | jq -c '._l = false')" "$(row a3 3)")"
[[ "$(picked)" == a2 ]] && pass "5f CONTROL no launchable review row: the P2 head stays" || fail "5f: $(cat "$T/out")"
band "$(q "$H2" "$(row k4 4 | jq -c '._k = true')")"
[[ "$(picked)" == a2 ]] && pass "5h a P4 blocker row waits behind a P2 author row" || fail "5h: $(cat "$T/out")"
seats="$(q "$(row S4 4 bug agy:s4-reviewer)" "$(row S3 3 bug agy:s3-reviewer)" | jq -c --arg g "$GO" 'map(. + {flag: "bypass", flag_msg: $g})')"
run spl_spawn_place_seat "$seats"
[[ "$(picked)" == S3 ]] && pass "5i two seats on the GO, P4 first by position -> the P3 one" || fail "5i: $(cat "$T/out" "$T/err")"
T6="$(q "$H2" "$(row L5 5 bug claude:c003-x-land)")"
run eval 'SPAWN_PLACE_P1_EXEMPT=L5; spl_spawn_place_band "$(jq -c ".[0]" <<<"$T6")" "$T6"'
[[ "$(picked)" == L5 ]] && pass "5j CONTROL a P5 land row a P1 row waits on (After:) keeps its place" || fail "5j: $(cat "$T/out" "$T/err")"
# the barrier (held($b)): a review row is held behind a higher priority like
# an author row
held() {  # ALL ROW -> true|false
  env PLACE_FUNC="$PLACE_FUNC" SPOOL_ROOT="$T/spool" bash -c 'source "$PLACE_FUNC"
    b="$(spl_spawn_place_barrier "$1")"; jq -r --argjson b "$b" "$(spl_spawn_place_held_jq) held(\$b)" <<<"$2"' _ "$1" "$2"
}
R4="$(row R4 4 bug grok:c003-spl8259-delta-r7)"; L5="$(row L5 5 bug claude:c003-x-land-fe236be4)"; A4="$(row a4 4)"
[[ "$(held "$(q "$H2" "$R4")" "$R4")" == true ]] && pass "5g a P4 -r7 row is held behind a queued P2 author row" || fail "5g barrier r7"
[[ "$(held "$(q "$(row a3 3)" "$L5")" "$L5")" == true ]] && pass "5g a P5 land row is held behind a queued P3 author row" || fail "5g barrier land"
[[ "$(held "$(q "$H2" "$A4")" "$A4")" == true ]] && pass "5g CONTROL a P4 author row is still held behind a P2 row" || fail "5g author 4"
[[ "$(held "$(q "$(row p1 1)" "$R4")" "$R4")" == true ]] && pass "5g CONTROL a P4 -r7 row is held behind a queued P1 row" || fail "5g p1 r7"
R3="$(row R3 3 bug grok:c003-a-reviewer)"
[[ "$(held "$(q "$(row p1 1)" "$R3")" "$R3")" == true ]] && pass "5g CONTROL a P3 review row is held behind a queued P1 row" || fail "5g p1 r3"

# 6. SPL-9532: the order among priority 1 rows
at() { jq -c --arg t "2026-12-25T$1Z" '. + {enqueued_at: $t}' <<<"$2"; }  # HH:MM:SS ROW
AU="$(at 05:21:31 "$(row a62b99c2 1 bug claude:c003-author-fix)")"
RV="$(at 05:22:15 "$(row 9c446f41 1 bug grok:c003-spl9000-r7)")"
band "$(q "$RV" "$AU")"
[[ "$(picked)" == 9c446f41 ]] && grep -q "INFO priority 1 head: ask 9c446f41 .*review seat, takeover, rewrite or LAND row.*SPL-9532" "$T/err" &&
  pass "6a the 2026-12-25 case: the review of 05:22:15Z before the author row of 05:21:31Z, the rule logged" || fail "6a: $(cat "$T/out") | $(tail -c 300 "$T/err")"
for s in claude:c003-x-takeover-r2 claude:c003-x-land-fe236be4 claude:c003-x-rewrite-r2 claude:c003-x-rw grok:c003-x-panel-seat; do
  band "$(q "$AU" "$(at 05:30:00 "$(row R 1 bug "$s")")")"
  [[ "$(picked)" == R ]] && pass "6b a younger $s goes before the author row" || fail "6b $s: $(cat "$T/out")"
done
band "$(q "$AU" "$(at 05:40:00 "$(row R2 1 bug agy:c003-y-reviewer)")" "$RV")"
[[ "$(picked)" == 9c446f41 ]] && pass "6c two review rows: the older one, whatever its position" || fail "6c: $(cat "$T/out")"
A2="$(at 05:10:00 "$(row a2 1 feature claude:c003-panel-seat-no-ui-swap)")"
band "$(q "$AU" "$A2")"
[[ "$(picked)" == a2 ]] && grep -q "priority 1 head: ask a2 .*the oldest priority 1 row" "$T/err" && pass "6d CONTROL only author rows (one near slug): the oldest, as before" || fail "6d: $(cat "$T/out") | $(tail -c 300 "$T/err")"
band "$(q "$(at 05:00:00 "$RV" | jq -c '._l = false')" "$AU")"
[[ "$(picked)" == a62b99c2 ]] && pass "6e an older review the placer cannot launch: the author row goes" || fail "6e: $(cat "$T/out")"
# the launcher answers HOLD (10) for the review: the next rows of the same tick
T6="$(q "$RV" "$(at 05:23:00 "$(row R2 1 bug agy:c003-y-takeover)")" "$AU" | jq -c 'map(._l = true)')"
run eval 'spl_spawn_place_dark_hold() { printf "%s" "$1"; }
  spl_spawn_place_take() { jq -r .ask_id <<<"$2"; [[ "$(jq -r .placement <<<"$2")" == *author* ]] || return 10; }
  spl_spawn_place_take_next c-001@sat "$(spl_spawn_place_band "$(jq -c ".[0]" <<<"$T6")" "$T6")" "$T6"'
[[ "$(paste -sd' ' "$T/out")" == "9c446f41 R2 a62b99c2" ]] && pass "6f both reviews held by the launcher: the author row starts in the same tick" || fail "6f: $(cat "$T/out") | $(tail -c 300 "$T/err")"
# ci: the 2026-12-25 07:02Z case, 50f81ddf and b8864b96 behind 33284f03
C1="$(at 06:54:44 "$(row 50f81ddf 1 ci)")"; C2="$(at 06:55:07 "$(row b8864b96 3 ci grok:c003-ci-r7)")"; O="$(at 06:28:09 "$(row 33284f03 1)")"
band "$(q "$C1" "$C2" "$O" "$RV")"
[[ "$(picked)" == 50f81ddf ]] && grep -q "INFO ci head: ask 50f81ddf .*trunk red goes first" "$T/err" && pass "6g the 07:02Z case: the ci row before an older author row and an older review, the rule logged" || fail "6g: $(cat "$T/out") | $(tail -c 300 "$T/err")"
band "$(q "$C2" "$C1" "$O")"
[[ "$(picked)" == 50f81ddf ]] && pass "6h two ci rows: the older one" || fail "6h: $(cat "$T/out")"
band "$(q "$(at 05:00:00 "$C1" | jq -c '._l = false')" "$O")"
[[ "$(picked)" == 33284f03 ]] && pass "6i a ci row that cannot start holds no other row" || fail "6i: $(cat "$T/out")"
# author rows too: a row the placer cannot launch goes after every one it can
N1="$(at 05:00:00 "$(row a1 1)" | jq -c '._l = false')"; N2="$(at 05:10:00 "$(row a2 1)" | jq -c '._l = true')"
band "$(q "$N1" "$N2")"
[[ "$(picked)" == a2 ]] && pass "6j an older author row the placer cannot launch: the younger one that can start goes" || fail "6j: $(cat "$T/out") | $(tail -c 300 "$T/err")"
band "$(q "$(jq -c '._l = false' <<<"$N2")" "$(at 05:05:00 "$RV" | jq -c '._l = false')" "$N1")"
[[ "$(picked)" == a1 ]] && pass "6k no priority 1 row can be launched: the oldest is still picked, for the holder" || fail "6k: $(cat "$T/out") | $(tail -c 300 "$T/err")"

# 4. the one slug rule
n="$(grep -c 'test("-land\[' "$PLACE_FUNC")"
[[ "$n" == 1 ]] && pass "4 the LAND slug pattern lives once ($n)" || fail "4 land pattern count $n"

echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
