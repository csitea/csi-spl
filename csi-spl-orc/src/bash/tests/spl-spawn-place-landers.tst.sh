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
#   7. SPL-9110's slugs, SPL-9674's order (owner msg a7adc444, it ends poll
#      d28be97a = B): a priority 3 LAND row with no LAND heading (_d false) and
#      a -land-r<N>-<hex> or -land<N>-<hex> slug goes before a priority 3 row,
#      and waits behind a priority 2 row (band and tick); CONTROL:
#      -land2-review, -highland-<hex>, -handland2-<hex> and -land-r4-zz are
#      no LAND rows (the priority 2 head is taken)
#   8. SPL-9747 (owner HUM-10, msgs f60f6faa, 97a923c5): a priority 2 or 3
#      LAND row whose brief states PASS and GO passes PRIO-01 first and the
#      barrier while the boxes have a place for every priority 1 row that can
#      start and one more, or while none can start; a priority 1 row in line
#      starts first; a LAND row of a higher priority that can start holds it;
#      with the real queue functions, the tick (8a-8e), the places (8f) and
#      the claim (8g)
# RED control of 8: SRC_ROOT=<csi-spl-orc of an origin/master checkout>; the
# cases marked GUARD hold the old behaviour and are green there too.
# RED control: PLACE_FUNC=<origin/master's spl-spawn-place.func.sh, copied into
# src/bash/run so its siblings load> fails 9 of 14 (1, 2,
# 4b, 5 and 6b); the 5 controls pass. SPL-9110: origin/master 28e9399c72's
# spl-spawn-place.func.sh fails the 4 case 7 picks; the case 7 control passes.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "${SRC_ROOT:-$TEST_DIR/../../..}" && pwd)
PLACE_FUNC="${PLACE_FUNC:-$PROJ_ROOT/src/bash/run/spl-spawn-place.func.sh}"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export SPOOL_TEST=1
export SPAWN_QUEUE_AGE_STEP_H=0  # the rows' fixed dates must not age (SPL-9908)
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

# 7. a priority 3 LAND row: before priority 3 rows, behind priority 2 rows (SPL-9674)
for s in c003-spl8956-land-r4-ade3f296 c003-spl8975-land2-2a44fb5b; do
  band "$(q "$(row p3a 3)" "$(row p3b 3 bug)" "$(row L7 3 bug "claude:$s")")"
  [[ "$(picked)" == L7 ]] && grep -q "INFO lander pick: ask L7" "$T/err" &&
    pass "7 band: a priority 3 LAND row ($s, no LAND heading) behind priority 3 rows -> the LAND row is picked" ||
    fail "7 band $s: $(cat "$T/out") | $(tail -c 300 "$T/err")"
  : >"$T/asks/.place.wait"
  tick "$(q "$(row p2a 2)" "$(row p2b 2 bug)" "$(row L7 3 bug "claude:$s")")"
  [[ "$(took)" == p2a ]] && pass "7 tick: the priority 3 LAND row ($s) waits behind the priority 2 head" ||
    fail "7 tick $s: took '$(took)' | $(tail -c 400 "$T/err")"
done
band "$(q "$(row p2a 2)" "$(row y1 3 bug claude:c003-spl1-land2-review)" "$(row y2 3 bug claude:c003-highland-ade3f296)" \
  "$(row y3 3 bug claude:c003-handland2-ab12cd3)" "$(row y4 3 bug claude:c003-spl1-land-r4-zz)")"
[[ "$(picked)" == p2a ]] && ! grep -q "lander pick" "$T/err" &&
  pass "7 CONTROL -land2-review, -highland-<hex>, -handland2-<hex>, -land-r4-zz are no LAND rows: the priority 2 head is taken" ||
  fail "7 near slugs: $(cat "$T/out") | $(tail -c 300 "$T/err")"

# 8. a reviewed landing while priority 1 rows wait (SPL-9747)
mkdir -p "$T/b8" "$T/a8"
P1=11110000-0000-4000-8000-000000000001; P1B=11120000-0000-4000-8000-000000000002; P2=22220000-0000-4000-8000-000000000002
L2=2a2a0000-0000-4000-8000-000000000003; L3=3a3a0000-0000-4000-8000-000000000004; P3=33330000-0000-4000-8000-000000000005
SHA=0123456789abcdef0123456789abcdef01234567
for s in lane-p1 lane-p1b lane-p2 lane-p3 hand-boxb-lane-p1; do printf '# Lane brief: %s\n' "$s" >"$T/b8/$s.md"; done
for s in l2-land l3-land hand-boxb-l3-land l4-land; do printf '# Lane brief: LAND SPL-1 (auto lander), R7 PASS by a-001, GO given\n\n- THIS brief carries `GO %s`.\n' "$SHA" >"$T/b8/$s.md"; done
printf '# Lane brief: LAND SPL-1, R7 PASS by a-001\n\nThere is no GO given yet, and no GO %s.\n' "$SHA" >"$T/b8/nogo-land.md"
printf '# Lane brief: LAND SPL-1, R7 PASS by a-001, GO given\n\nAfter: SPL-99999\n' >"$T/b8/after-land.md"
printf '# Lane brief: LAND SPL-1, GO given\n\nThe review is not back.\n' >"$T/b8/nopass-land.md"
cat >"$T/pick8" <<'E'
#!/usr/bin/env bash
printf '%s\n' "${BOX_PICK_KIND:-none}" >>"$T/picks"
[[ -z "$PICK8" ]] || sed "s/@$BOX_PICK_KIND@/  $BOX_PICK_KIND weekly 95% >= 90%: not picked/; s/@[a-z]*@//" "$PICK8"
E
chmod +x "$T/pick8"
# box NAME LOAD [TAIL]: a BOX line of the load pick, 10 cpus, band 50..80: load 4 = 2 places, 6 = 1, 8 = none
box() { printf 'BOX %s  load5 %s  cpus 10  %s%%  under  band 50..80 (box)  %s\n' "$1" "$2" "${2%.*}0" "${3:-}"; }
boxes() { { printf '%s\n' "$@"; echo "pick=boxa reason=stub"; } >"$T/pick.out"; }
r8() {  # ID PRIO SLUG [JQ]
  jq -n -c --arg i "$1" --argjson p "$2" --arg s "$3" \
    '{ask_id: $i, state: "queued", class: "bug", priority: $p, placement: "claude:\($s)", enqueued_at: "2026-12-27T10:00:00Z", updated_at: (now | todate)} | '"${4:-.}"
}
run8() {
  env SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$T/a8" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" SPAWN_SHARE_DISPATCH=c-002@sat RHYTHM_NOW=2026-01-15T12:00Z \
    SPAWN_PLACE_BRIEF_DIR="$T/b8" SPAWN_PLACE_PICK_CMD="$T/pick8" PICK8="${PICK8-$T/pick.out}" SPAWN_PLACE_BOXES="boxa,boxb" ASKS_BOX=boxa SHARE="$T/share.json" \
    SPAWN_PLACE_P1_OPEN='{"discussions":0,"issues":0,"topics":[],"keys":[]}' T="$T" bash -c '
    do_log() { printf "%s\n" "$*"; }
    for f in "$1"/src/bash/features/spawn-agents/lib/{spool-env,spool-asks}.inc.sh "$1"/src/bash/run/spl-spawn-{queue,share,place,claim}.func.sh; do source "$f"; done
    spl_spawn_share() { cat "$SHARE"; }
    spl_spawn_place_windows() { echo "${WINDOWS:-3}"; }
    spl_lane_spool() { printf "{\"rows\": [{\"box\": \"boxb\", \"at\": \"2026-12-27T10:00:00Z\", \"agents_live\": %s}]}" "${LIVE:-3}"; }
    shift; "$@"' _ "$PROJ_ROOT" "$@" >"$T/out" 2>"$T/err"
}
# tick8 ROWS [HOME]: one tick; HELD8 = ids a disk hold of this tick keeps out.
tick8() {
  printf '%s' "$1" >"$T/q.json"; rm -f "$T"/a8/.place.*; : >"$T/took"; : >"$T/picks"
  HOME_TICK="${2:-}" run8 eval '
    spl_ww_state() { :; }; spl_spawn_group_feed() { :; }; spl_spawn_q_rows() { cat "$T/q.json"; }
    spl_spawn_brief_fetch() { :; }; spl_spawn_brief_missing_warn() { :; }; spl_spawn_place_replied_close() { return 1; }; spl_spawn_place_acked_free() { return 1; }
    spl_spawn_place_stalled() { return 1; }; spl_spawn_place_supply() { :; }; spl_spawn_place_band_sample() { :; }
    spl_spawn_place_seat_alarm() { :; }; spl_spawn_after_alarm() { :; }; spl_spawn_place_dark_alarm() { :; }
    for f in paused_hold work_window_hold home_hold review_vendor agy_hold away_hold agy_box_hold dark_hold; do eval "spl_spawn_place_$f() { printf %s \"\$1\"; }"; done
    spl_spawn_place_after_hold() { jq -c "[.[] | select((.hold_reason // \"\") | test(\"waiting on\") | not)]" <<<"$1"; }
    spl_spawn_place_home_rows() { jq -c "[.[] | select(.writer_box == \"boxa\")]" <<<"$2"; }
    spl_spawn_place_pin_hold() { local i; for i in ${HELD8:-}; do spl_spawn_place_wait "$i" "pinned to boxa: box boxa DISK / 97%"; done
      jq -c --arg h " ${HELD8:-} " "[.[] | select(.ask_id as \$i | \$h | contains(\" \" + \$i + \" \") | not)]" <<<"$1"; }
    spl_spawn_place_no_room() { return 1; }; spl_spawn_place_fill_why() { return 1; }
    spl_spawn_place_take() { jq -r ".ask_id[0:4]" <<<"$2" >>"$T/took"; return 0; }
    [[ -z "$HOME_TICK" ]] || SPAWN_PLACE_ONLY_BOX=boxa
    spl_spawn_place_tick c-001@sat $HOME_TICK'
}
ex8() { [[ "$(took)" == "$2" ]] && pass "8 $1" || fail "8 $1: took '$(took)', want '$2' | $(tail -c 500 "$T/out") | $(tail -c 900 "$T/err")"; }
p1="$(r8 $P1 1 lane-p1)"; p1b="$(r8 $P1B 1 lane-p1b)"; p2="$(r8 $P2 2 lane-p2)"; l2="$(r8 $L2 2 l2-land)"; l3="$(r8 $L3 3 l3-land)"
AFTER='.hold_reason = "on sat: held: waiting on SPL-9: not landed on origin/master"'
p1after="$(r8 $P1 1 gone-p1 "$AFTER")"

# 8a. no priority 1 row can start
boxes "$(box boxa 8)"
tick8 "$(q "$p1after" "$l2")"; ex8 "a GUARD the priority 1 author row waits for its After: -> the priority 2 landing starts" 2a2a
tick8 "$(q "$p1after" "$l3")"; ex8 "a GUARD ... the priority 3 landing starts" 3a3a
HELD8=$P2 tick8 "$(q "$p1after" "$p2" "$l3")"; ex8 "a ... also past a priority 2 author row another hold keeps out" 3a3a
grep -q "INFO priority barrier: LAND row 3a3a0000 (priority 3) passes" "$T/err" && pass "8 a the barrier's INFO line names the landing" || fail "8 a barrier line: $(cat "$T/err")"
tick8 "$(q "$p1after" "$p2" "$l3")"; ex8 "a ... also past a priority 2 author row the high mark holds (SPL-10222)" 3a3a
boxes "$(box boxa 6)"
tick8 "$(q "$p1after" "$p2" "$l3")"; ex8 "a GUARD a priority 2 author row in line starts before the priority 3 landing" 2222

# 8b. a priority 1 row that can start: room for both, or the landing waits
boxes "$(box boxa 4)"
for l in "$l2" "$l3"; do
  n="$(jq -r .priority <<<"$l")" w="$(jq -r '.ask_id[0:4]' <<<"$l")"
  tick8 "$(q "$l" "$p1")"; ex8 "b GUARD both can start -> the priority 1 author row first (landing of priority $n)" 1111
  tick8 "$(q "$(jq -c '.state = "acked" | .acked_by = "c-001@boxa" | .quiet_s = 5' <<<"$p1")" "$l")"
  ex8 "b the priority 1 row is being started, a place is left -> the priority $n landing starts" "$w"
  HELD8=$P1 tick8 "$(q "$p1" "$l")"; ex8 "b the priority 1 row on another hold, 2 places -> the priority $n landing starts" "$w"
  grep -q "LAND row ${w}0000 passes PRIO-01 first: a box has room for it beside every priority-1 row that can start: 11110000" "$T/err" &&
    pass "8 b one line names the landing and the priority 1 row" || fail "8 b line: $(cat "$T/err")"
  boxes "$(box boxa 6)"
  HELD8=$P1 tick8 "$(q "$p1" "$l")"; ex8 "b GUARD ... 1 place -> the priority $n landing waits" ""
  grep -q "^$(jq -r .ask_id <<<"$l").*PRIO-01 first: priority-1 row(s) not started: 11110000" "$T/a8/.place.wait" && grep -q "${w}0000: no box has room for it beside every priority 1 row" "$T/err" &&
    pass "8 b its wait line and the INFO line say why" || fail "8 b wait: $(cat "$T/a8/.place.wait" "$T/err")"
  boxes "$(box boxa 4)"
done
HELD8="$P1 $P1B" tick8 "$(q "$p1" "$p1b" "$l2")"; ex8 "b GUARD two priority 1 rows, 2 places -> the landing waits" ""

# 8c. landings among each other
HELD8=$P1 tick8 "$(q "$p1" "$l3" "$l2")"; ex8 "c both landings and room -> the priority 2 landing starts" 2a2a
HELD8="$P1 $L2" tick8 "$(q "$p1" "$l3" "$l2")"; ex8 "c GUARD the priority 3 landing waits while a priority 2 one can start" ""
HELD8=$P1 tick8 "$(q "$p1" "$l3" "$(r8 $L2 2 gone2-land "$AFTER")")"; ex8 "c a priority 2 landing that waits for its After: holds no priority 3 one" 3a3a

# 8d. only a priority 2 or 3 LAND row with its PASS and GO
for s in nogo-land nopass-land lane-p3; do
  HELD8=$P1 tick8 "$(q "$p1" "$(r8 $P3 3 $s)")"; ex8 "d GUARD a priority 3 $s row waits" ""
done
HELD8=$P1 tick8 "$(q "$p1" "$(r8 $P3 4 l4-land)")"; ex8 "d GUARD a priority 4 landing waits" ""

# 8e. a home placer: a priority 1 row of another box that can start goes first
own='.writer_box = "boxa"'
tick8 "$(q "$p1" "$(jq -c "$own" <<<"$l2")")" home; ex8 "e GUARD home placer, the other box's priority 1 row has no hold -> the landing waits" ""
grep -q "2a2a0000: the priority 1 row 11110000 can start: it goes first" "$T/err" && pass "8 e ... and the INFO line says why" || fail "8 e line: $(cat "$T/err")"
tick8 "$(q "$(jq -c '.hold_reason = "on sat: box sat DISK / 97%"' <<<"$p1")" "$(jq -c "$own" <<<"$l2")")" home; ex8 "e ... it is on another hold, 2 places -> the landing starts" 2a2a

boxes "$(box boxa 4)"
tick8 "$(q "$(r8 $P1 1 gone-p1)" "$l2")"; ex8 "e GUARD a priority 1 row the placer cannot launch, no hold named -> it goes to the holder, no landing starts before it" 1111
grep -q "2a2a0000: the priority 1 row 11110000 can start: it goes first" "$T/err" && pass "8 e ... the landing waits, the INFO line says why" || fail "8 e unlaunchable: $(cat "$T/err")"

# 8f. the places: pins, vendor, holds of a box, agents, no answer
fits() {  # NAME WANT ROW...
  local n="$1" w="$2"; shift 2
  HELD8="$P1 $P1B" tick8 "$(q "$@")"; ex8 "f $n" "$w"
}
boxes "$(box boxa 4)" "$(box boxb 8)"
fits "the priority 1 row is pinned to a full box, it could never start on the other -> the landing starts there (SPL-9956)" 3a3a "$(r8 $P1 1 hand-boxb-lane-p1)" "$l3"
fits "GUARD the landing is pinned to a full box -> it waits" "" "$p1" "$(r8 $L3 3 hand-boxb-l3-land)"
boxes "$(box boxa 6)" "$(box boxb 6)"
fits "1 place on each of 2 boxes -> the landing starts" 3a3a "$p1" "$l3"
fits "... the priority 1 row pinned to one, the landing takes the other" 3a3a "$(r8 $P1 1 hand-boxb-lane-p1)" "$l3"
LIVE=40 fits "GUARD ... the other box at its agent ceiling -> it waits" "" "$p1" "$l3"
WINDOWS=40 fits "GUARD ... this box at its window ceiling -> it waits" "" "$p1" "$l3"
WINDOWS=x fits "GUARD ... its windows not counted -> it waits" "" "$p1" "$l3"
for t in "CORDONED (until 2026-12-28T00:00:00Z)" "DEGRADED (beats 10%)" "NO ROOM (idle 5% < 20%): not picked"; do
  boxes "$(box boxa 6)" "$(box boxb 1 "$t")"; fits "GUARD the other box ${t%% (*} -> it waits" "" "$p1" "$l3"
done
boxes "$(box boxa 6)" "$(box boxb 1 "@grok@")"
fits "GUARD two grok priority 1 rows, only one place on a box that takes grok -> the landing waits" "" "$(r8 $P1 1 lane-p1 '.placement = "grok:lane-p1"')" "$(r8 $P1B 1 lane-p1b '.placement = "grok:lane-p1b"')" "$l3"
fits "one grok priority 1 row there, the landing on the box that takes no grok -> it starts" 3a3a "$(r8 $P1 1 lane-p1 '.placement = "grok:lane-p1"')" "$l3"
PICK8="" fits "GUARD the box pick does not answer -> it waits" "" "$p1" "$l3"
printf '%s\tc-101@boxa\n%s\tc-102@boxa\n' "$(date +%s)" "$(date +%s)" >"$T/starts"
boxes "$(box boxa 4)"
run8 eval 'cp "$T/starts" "$(spool_asks_dir)/.place.starts"; declare -A SPL_LAND_LEFT=() SPL_LAND_PICK=(); spl_spawn_place_land_places boxa "$(cat "$T/pick.out")"; echo "${SPL_LAND_LEFT[boxa]}"'
[[ "$(cat "$T/out")" == 0 ]] && pass "8 f two starts still coming take both places" || fail "8 f coming: $(cat "$T/out" "$T/err")"

boxes "$(box boxa 6)" "$(box boxb 6)"
LIVE='"?"' fits "GUARD the hub names no agent count for the other box -> it waits" "" "$p1" "$l3"
# a read that fails lets nothing pass (fail closed)
run8 eval 'SPL_SPAWN_P1_AHEAD="{broken"; w="$(spl_spawn_place_land_above "[{broken" "[]" 3)" && echo "above: $w"; w="$(spl_spawn_place_land_first "[]" 1)" && echo "first: $w"; spl_spawn_place_land_fits "{}" || echo "fits: $REPLY"'
[[ "$(cat "$T/out")" == $'above: the queue could not be read\nfirst: a priority 1 row could not be read\nfits: a priority 1 row could not be read' ]] &&
  pass "8 f rows that cannot be read: the landing waits, each with its reason" || fail "8 f unread: $(cat "$T/out" "$T/err")"

# 8g. the claim (a hand placement)
claim8() {  # NAME ok|no ROW... (the last one claims)
  local n="$1" w="$2" rc=0; shift 2
  rm -f "$T"/a8/.place.*
  run8 eval 'spl_spawn_q_raw() { return 1; }; spl_spawn_claim_p1 "$ROWS8" "$(jq -c ".[-1]" <<<"$ROWS8")"' || rc=1
  [[ "$w$rc" == ok0 || ( "$w$rc" == no1 && "$(cat "$T/out")" == "claim refused ask "* ) ]] && pass "8 g claim: $n" || fail "8 g claim: $n: rc $rc | $(cat "$T/out") | $(tail -c 700 "$T/err")"
}
cl() { local n="$1" w="$2"; shift 2; ROWS8="$(q "$@")"; export ROWS8; claim8 "$n" "$w"; }
p1disk="$(jq -c '.hold_reason = "on sat: box sat DISK / 97%"' <<<"$p1")"
boxes "$(box boxa 4)"
cl "the priority 1 row on another hold, 2 places -> the priority 2 landing" ok "$p1disk" "$l2"
cl "... the priority 3 landing, past a priority 2 author row too" ok "$p1disk" "$p2" "$l3"
cl "GUARD ... the priority 3 author row is refused" no "$p1disk" "$(r8 $P3 3 lane-p3)"
cl "GUARD a priority 1 row that can start goes first: refused" no "$p1" "$l2"
cl "GUARD the priority 3 landing behind a priority 2 one that can start: refused" no "$p1disk" "$l2" "$l3"
cl "GUARD the landing has no GO: refused" no "$p1disk" "$(r8 $L3 3 nogo-land)"
cl "GUARD the landing is held on its own After: refused" no "$p1disk" "$(r8 $L3 3 l3-land '.issue_key = "SPL-1"' | jq -c '.placement = "claude:after-land"')"
boxes "$(box boxa 6)"
cl "GUARD 1 place: refused" no "$p1disk" "$l2"

echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
