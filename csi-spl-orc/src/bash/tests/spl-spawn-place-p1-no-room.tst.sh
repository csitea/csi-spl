#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9429 (owner HUM-10, t1 66e16d99, form 25b9c79a, answer msg
#          b6af3cf9: "A - Yes, reviews only"): a review seat may start while
#          every priority-1 row ahead of it waits for a box with room.
#   1. the tick, the priority-1 row on a room hold and still no room: the
#      review seat (priority 2 and 3) starts past it, one line names both; the
#      priority-1 row keeps its room line
#   2. a takeover, a LAND row (by slug, by brief heading) and an author row
#      stay held; so does the gap, the window ceiling and a cordon
#   3. a priority-1 row that is acked, has no hold line, or is on a disk or a
#      box-health hold holds the review seat; so do two priority-1 rows with
#      one on a room hold; both on one -> the review seat starts
#   4. room just came free (the hold line is one tick old): the priority-1
#      row starts, never the review seat, also when the launcher holds it, on
#      the home placer (the priority-1 row on another box) and on a gap skip
#   5. another hold of this same tick replaces the room hold: review held
#   6. the claim: the same rows, the same verdicts, room read live
#   7. (round 1 FAIL no. 1) a coding row whose slug ends -reviewer (brief
#      heading "fix the bug"), with and without the review-seat GO, and an
#      unflagged real -reviewer or -panel-seat: held in the placer, its
#      PRIO-01 wait line written, a real seat behind it starts; refused by the
#      claim. A -r7 row: held in both (the placer's seat pass never takes it).
#      A brief not on this box: the claim keeps passing the GO seat.
# RED control: SRC_ROOT=<csi-spl-orc of an origin/master checkout>.
# Fixtures only: no hub, no launcher, its own spool root.
#------------------------------------------------------------------------------
set -uo pipefail
export SPOOL_TEST=1 SPAWN_PLACE_P1_OPEN='{"discussions":0,"issues":0,"topics":[],"keys":[]}'  # SPL-9515: no priority-1 discussion left
export SPAWN_QUEUE_AGE_STEP_H=0  # the rows' fixed dates must not age (SPL-9908)
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "${SRC_ROOT:-$TEST_DIR/../../..}" && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export SPOOL_TEST=1
GO=994f2257-8ad1-4010-88c8-4f0a16230937
mkdir -p "$T/asks" "$T/spool" "$T/briefs" "$T/bin"
P1=11110000-0000-4000-8000-000000000001; P1B=11120000-0000-4000-8000-000000000002
R=33330000-0000-4000-8000-000000000003
OVER="hold reason=no box with a sample is below its overflow mark (200% of its high): queue the lane, spawn nothing"
ROOM="no room: the fleet load target says $OVER"
# the load pick: PICK, but a box for the seats' own overflow mark (300)
cat >"$T/bin/pick" <<'E'
#!/usr/bin/env bash
if [[ "${BOX_PICK_OVERFLOW:-200}" == 300 ]]; then echo "pick=boxa"; else echo "pick=$PICK"; fi
E
chmod +x "$T/bin/pick"
for s in a-reviewer b-reviewer; do printf '# Lane brief: R7 review of %s\n' "$s" >"$T/briefs/$s.md"; done
printf '# Lane brief: LAND SPL-1, R7 review PASS\n' >"$T/briefs/l-reviewer.md"
printf '# Lane brief: fix the bug\n' >"$T/briefs/fix-reviewer.md"
printf '# Lane brief: spec 1 review, the PANEL seat\n' >"$T/briefs/x-panel-seat-2.md"
for s in lane-p1 lane-p1b lane-x x-takeover-r2 x-land; do printf '# Lane brief: %s\n' "$s" >"$T/briefs/$s.md"; done

# row ID PRIO PLACEMENT [JQ]: one queue row on the review-seat GO.
row() {
  jq -n -c --arg i "$1" --argjson p "$2" --arg pl "$3" --arg go "$GO" \
    '{ask_id: $i, state: "queued", class: "bug", priority: $p, placement: $pl, flag: "bypass", flag_msg: $go, enqueued_at: "2026-12-24T10:00:00Z"} | '"${4:-.}"
}
q() { printf '%s\n' "$@" | jq -s -c 'to_entries | map(.value + {position: (.key + 1), queue_len: 9})'; }
wait_line() { printf '%s\t1765000000\t%s\n' "$1" "$2" >>"$T/asks/.place.wait"; }
fresh() { rm -f "$T"/asks/.place.*; : >"$T/took"; }

run() {
  env SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$T/asks" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" SPAWN_SHARE_DISPATCH=c-002@sat RHYTHM_NOW=2026-01-15T12:00Z \
    SPL_SPAWN_REVIEW_SEAT_GO="$GO" SPAWN_PLACE_BRIEF_DIR="$T/briefs" SPAWN_PLACE_PICK_CMD="$T/bin/pick" SPAWN_PLACE_SEAT_OVERFLOW=300 \
    ASKS_BOX=boxa T="$T" PICK="${PICK-$OVER}" bash -c '
    do_log() { printf "%s\n" "$*"; }
    for f in "$1"/src/bash/features/spawn-agents/lib/{spool-env,spool-asks}.inc.sh "$1"/src/bash/run/spl-spawn-{queue,share,place,claim}.func.sh; do source "$f"; done
    spl_spawn_place_windows() { echo "${WINDOWS:-3}"; }
    shift; "$@"' _ "$PROJ_ROOT" "$@" >"$T/out" 2>"$T/err"
}
# tick ROWS [HOME]: one tick; LAUNCH10 = ids the launcher holds, HELD = ids a
# hold of this tick takes out of the line.
tick() {
  printf '%s' "$1" >"$T/q.json"; : >"$T/took"
  HOME_TICK="${2:-}" run eval '
    spl_ww_state() { :; }; spl_spawn_group_feed() { :; }; spl_spawn_q_rows() { cat "$T/q.json"; }
    spl_spawn_brief_fetch() { :; }; spl_spawn_brief_missing_warn() { :; }; spl_spawn_place_replied_close() { return 1; }
    spl_spawn_place_stalled() { return 1; }; spl_spawn_place_supply() { :; }; spl_spawn_place_band_sample() { :; }
    spl_spawn_place_seat_alarm() { :; }; spl_spawn_after_alarm() { :; }; spl_spawn_place_dark_alarm() { :; }
    for f in paused_hold work_window_hold home_hold review_vendor agy_hold away_hold agy_box_hold dark_hold; do eval "spl_spawn_place_$f() { printf %s \"\$1\"; }"; done
    spl_spawn_place_after_hold() { printf %s "$1"; }
    spl_spawn_place_home_rows() { jq -c "[.[] | select(.writer_box == \"boxa\")]" <<<"$2"; }
    spl_spawn_place_pin_hold() { local i; for i in ${HELD:-}; do spl_spawn_place_wait "$i" "pinned to boxa: box boxa DISK / 97%"; done
      jq -c --arg h " ${HELD:-} " "[.[] | select(.ask_id as \$i | \$h | contains(\" \" + \$i + \" \") | not)]" <<<"$1"; }
    spl_spawn_place_gap_box() { echo boxa; }; spl_spawn_place_gap_idle() { echo 90; }
    spl_spawn_place_take() { local i; i="$(jq -r .ask_id <<<"$2")"; echo "${i:0:4}" >>"$T/took"; [[ " ${LAUNCH10:-} " == *" $i "* ]] && return 10; return 0; }
    spl_spawn_place_tick c-001@sat $HOME_TICK'
}
took() { paste -sd' ' "$T/took"; }
# expect NAME WANT: what the tick launched.
expect() { [[ "$(took)" == "$2" ]] && pass "$1" || fail "$1: took '$(took)', want '$2' | $(tail -c 500 "$T/out") | $(tail -c 700 "$T/err")"; }
p1="$(row $P1 1 claude:lane-p1)"; p1b="$(row $P1B 1 claude:lane-p1b)"

# 1. the priority-1 row waits for room, the review seat starts
for p in 2 3 5; do
  fresh; wait_line $P1 "$ROOM"; tick "$(q "$p1" "$(row $R $p claude:a-reviewer)")"
  expect "1 priority-1 row on a room hold, still no room: a priority $p review seat starts" 3333
done
grep -q "review seat past the CPU overflow hold: ask 33330000 .*it passes priority-1 row(s) 11110000 (claude:lane-p1), no box has room for them (SPL-9429)" "$T/out" &&
  pass "1 one line names the review row and the priority-1 row it passed" || fail "1 log: $(cat "$T/out")"
grep -qF "$P1"$'\t' "$T/asks/.place.wait" && grep -qF "$ROOM" "$T/asks/.place.wait" && pass "1 the priority-1 row keeps its room line" || fail "1 wait: $(cat "$T/asks/.place.wait")"

# 2. reviews only, and only past the load hold
for s in x-takeover-r2 x-land l-reviewer lane-x x-panel-seat-takeover-r2; do
  fresh; wait_line $P1 "$ROOM"; tick "$(q "$p1" "$(row $R 2 "claude:$s")")"
  expect "2 $s stays held behind the priority-1 row on a room hold" ""
  grep -q "^$R.*PRIO-01 first: priority-1 row(s) not started: 11110000" "$T/asks/.place.wait" && pass "2 ... its wait line says PRIO-01 first" || fail "2 $s wait: $(cat "$T/asks/.place.wait")"
done
rq="$(q "$p1" "$(row $R 2 claude:a-reviewer)")"
fresh; wait_line $P1 "$ROOM"; WINDOWS=40 tick "$rq"; expect "2 the window ceiling holds the review seat too" ""
fresh; wait_line $P1 "$ROOM"; PICK="hold reason=every box with a sample is CORDONED (boxa)" tick "$rq"; expect "2 a cordon holds the review seat too" ""
fresh; wait_line $P1 "$ROOM"; touch "$T/asks/.place.last"; tick "$rq"; expect "2 the gap after a launch holds the review seat too" ""

# 3. every other state of the priority-1 row holds the review seat
fresh; tick "$rq"; expect "3 a priority-1 row with no hold line: review held" ""
for w in "pinned to boxa: box boxa DISK / 97% >= 95%" "pinned to boxa: box boxa is DEGRADED"; do
  fresh; wait_line $P1 "$w"; HELD=$P1 tick "$rq"; expect "3 a priority-1 row on '$w': review held" ""
done
gate() { run spl_spawn_place_p1_hold "$1" "$1"; jq -r '[.[].ask_id[0:4]] | join(" ")' "$T/out"; }
fresh; wait_line $P1 "$ROOM"
[[ "$(gate "$rq")" == "1111 3333" ]] && pass "3 CONTROL the gate lets the review seat stay in line" || fail "3 gate control: $(cat "$T/out" "$T/err")"
[[ "$(gate "$(q "$(row $P1 1 claude:lane-p1 '.state = "acked"')" "$(row $R 2 claude:a-reviewer)")")" == 1111 ]] &&
  pass "3 an acked priority-1 row: review held" || fail "3 acked: $(cat "$T/out" "$T/err")"
two="$(q "$p1" "$p1b" "$(row $R 2 claude:a-reviewer)")"
[[ "$(gate "$two")" == "1111 1112" ]] && pass "3 two priority-1 rows, one on a room hold: review held" || fail "3 two: $(cat "$T/out" "$T/err")"
wait_line $P1B "$ROOM"
[[ "$(gate "$two")" == "1111 1112 3333" ]] && pass "3 two priority-1 rows, both on a room hold: the review seat stays in line" || fail "3 both: $(cat "$T/out" "$T/err")"

# 4. room just came free: the priority-1 row goes first
fresh; wait_line $P1 "$ROOM"; PICK=boxa tick "$(q "$(row $R 2 claude:a-reviewer)" "$p1")"
expect "4 room just came free: the priority-1 row starts, not the review seat queued before it" 1111
fresh; wait_line $P1 "$ROOM"; PICK=boxa LAUNCH10=$P1 tick "$rq"
expect "4 room, but the launcher holds the priority-1 row: the review seat does not take the place" 1111
far="$(q "$(row $P1 1 claude:lane-p1 ".writer_box = \"sat\" | .hold_reason = \"$ROOM\"")" "$(row $R 2 claude:a-reviewer '.writer_box = "boxa"')")"
fresh; PICK=boxa tick "$far" home; expect "4 home placer, room here, the priority-1 row on another box: review held" ""
grep -q "there is room, so the priority-1 row goes first" "$T/out" && pass "4 ... and one line says why" || fail "4 home log: $(cat "$T/out" "$T/err")"
fresh; tick "$far" home; expect "4 CONTROL home placer, no room: the review seat starts" 3333
fresh; touch -d '-2 min' "$T/asks/.place.last"; echo c-100@boxa >"$T/asks/.place.agent"
PICK=boxa tick "$far" home
expect "4 home placer, the gap after a launch on an idle box: the gap skip does not take the review seat" ""

# 5. a hold of this tick replaces the room hold
fresh; wait_line $P1 "$ROOM"; HELD=$P1 tick "$rq"
expect "5 the priority-1 row's room hold became a disk hold this tick: review held" ""
grep -q "^$R.*PRIO-01 first: " "$T/asks/.place.wait" && pass "5 ... its wait line says PRIO-01 first" || fail "5 wait: $(cat "$T/asks/.place.wait")"

# 6. the claim (a hand placement, a far box's serve): the hub's hold reason
claim() { run spl_spawn_claim_p1 "$1" "$(jq -c '.[-1]' <<<"$1")"; }
hp1="$(row $P1 1 claude:lane-p1 ".hold_reason = \"$ROOM\"")"; hr="$(row $R 2 claude:a-reviewer)"
fresh; claim "$(q "$hp1" "$hr")" && [[ ! -s "$T/out" ]] && grep -q "review row 33330000 (claude:a-reviewer) passes priority-1 row(s) 11110000" "$T/err" &&
  pass "6 the claim lets the review seat pass and names both rows" || fail "6 claim: $(cat "$T/out" "$T/err")"
refused() { claim "$2" && fail "6 $1: not refused" || { grep -q "claim refused ask 33330000 .*PRIO-01 first, priority-1 row(s) not started: 11110000" "$T/out" && pass "6 $1: refused" || fail "6 $1: $(cat "$T/out" "$T/err")"; }; }
PICK=boxa refused "room just came free" "$(q "$hp1" "$hr")"
PICK="" refused "the load pick does not answer" "$(q "$hp1" "$hr")"
WINDOWS=x refused "the windows cannot be counted" "$(q "$hp1" "$hr")"
refused "a priority-1 row with no hold" "$(q "$p1" "$hr")"
refused "an acked priority-1 row" "$(q "$(jq -c '.state = "acked"' <<<"$hp1")" "$hr")"
for s in x-takeover-r2 x-land l-reviewer lane-x; do refused "$s" "$(q "$hp1" "$(row $R 2 "claude:$s")")"; done

# 7. only a row the placer's seat pass takes passes (round 1 FAIL no. 1)
R2=33340000-0000-4000-8000-000000000004
NOGO='.flag = "" | .flag_msg = ""'
held7() {  # NAME ROW: held in the tick, its PRIO-01 wait line written
  fresh; wait_line $P1 "$ROOM"; tick "$(q "$p1" "$2")"; expect "7 $1: held in the placer" ""
  grep -q "^$R.*PRIO-01 first: priority-1 row(s) not started: 11110000" "$T/asks/.place.wait" && pass "7 ... $1: its wait line says PRIO-01 first" || fail "7 $1 wait: $(cat "$T/asks/.place.wait")"
}
held7 "fix-reviewer on the GO" "$(row $R 2 claude:fix-reviewer)"
held7 "fix-reviewer without the GO" "$(row $R 2 claude:fix-reviewer "$NOGO")"
held7 "a real -reviewer without the GO" "$(row $R 2 claude:a-reviewer "$NOGO")"
held7 "a real -panel-seat without the GO" "$(row $R 2 claude:x-panel-seat-2 "$NOGO")"
held7 "a -tests-r7 row" "$(row $R 3 grok:x-tests-r7)"
fresh; wait_line $P1 "$ROOM"; tick "$(q "$p1" "$(row $R 2 claude:fix-reviewer)" "$(row $R2 2 claude:b-reviewer)")"
expect "7 fix-reviewer on the GO ahead of a real -reviewer: the real one starts" 3334
grep -q "^$R.*PRIO-01 first: " "$T/asks/.place.wait" && pass "7 ... and fix-reviewer keeps its PRIO-01 wait line" || fail "7 ahead wait: $(cat "$T/asks/.place.wait")"
fresh; wait_line $P1 "$ROOM"; tick "$(q "$p1" "$(row $R 2 claude:x-panel-seat-2)")"
expect "7 CONTROL a panel seat on the GO starts" 3333
refused "fix-reviewer on the GO" "$(q "$hp1" "$(row $R 2 claude:fix-reviewer)")"
refused "fix-reviewer without the GO" "$(q "$hp1" "$(row $R 2 claude:fix-reviewer "$NOGO")")"
refused "a real -reviewer without the GO" "$(q "$hp1" "$(row $R 2 claude:a-reviewer "$NOGO")")"
refused "a real -panel-seat without the GO" "$(q "$hp1" "$(row $R 2 claude:x-panel-seat-2 "$NOGO")")"
refused "a -tests-r7 row" "$(q "$hp1" "$(row $R 3 grok:x-tests-r7)")"
fresh; printf '%s\t%s\t%s\n' 2026-12-24T10:00:00Z "$R" "$GO" >"$T/asks/bypass.tsv"
claim "$(q "$hp1" "$(row $R 2 claude:a-reviewer "$NOGO")")" && pass "7 a real -reviewer in bypass.tsv on the GO passes the claim" || fail "7 bypass.tsv: $(cat "$T/out" "$T/err")"
wait_line $P1 "$ROOM"; tick "$(q "$p1" "$(row $R 2 claude:a-reviewer "$NOGO")")"
expect "7 a real -reviewer in bypass.tsv on the GO starts in the placer too" 3333
rm -f "$T/asks/bypass.tsv"
claim "$(q "$hp1" "$(row $R 2 claude:gone-reviewer)")" && pass "7 a GO -reviewer whose brief is not on this box: the claim keeps passing it (today's behaviour)" || fail "7 no brief: $(cat "$T/out" "$T/err")"

echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
