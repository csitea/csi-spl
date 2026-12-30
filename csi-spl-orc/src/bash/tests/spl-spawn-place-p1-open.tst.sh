#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9581 (owner HUM-10, t1 2bd9d9df, 2026-12-26, msg 1b1fa6c9:
#          "Remove the rule. Start taking next wave of priorities"): an
#          unfinished issue of a priority-1 discussion (p1_open of the orch
#          list) holds no row any more; SPL-9515 (msg 682cfe6f) did. And msg
#          4097729f: "No prio 3 can start if therrme is even 1 prio 1 or 2 lane
#          queued" (form a1b09ab2 = B: a priority 2 row that cannot start holds).
#   1. no priority-1 row queued, open issues: a priority 2, 3 or 5 row starts,
#      no line about them; an empty queue is quiet
#   2. a review seat, takeover, rewrite and LAND row (slug, heading) of such an
#      issue, by issue key, slug or discussion, still reads priority 1 and holds
#      a priority 2 row; an author row of it, and a review seat of another
#      issue, keep their own priority
#   3. a priority-1 row held on a cordon holds nothing (SPL-8402); a
#      startable one holds the priority 2 row (SPL-8310, the control)
#   4. the hub does not say (no field, null, a broken one): judged by the
#      queue alone, no WARN
#   5. the claim: the same verdicts; the hub down: judged by the rows it has;
#      a priority 3 ask while a priority 2 row is queued: refused
#   6. do_spl_spawn_queue: its first line counts what is left, no longer
#      "only priority-1 rows start"; the JSON too
#   7. no review-seat alarm for a seat an old SPL-9515 wait line names;
#      another hold still raises it
#   8. the test seam works under SPOOL_TEST=1 only
#   9. the barrier (msgs 4097729f, d02b43dd, 9edd5141): a queued row of
#      priority 2, 3 or 4 that can start holds every higher number; one on
#      its After: line or a cordon holds none; the claim too; a review seat
#      of 4 waits like any row (SPL-9674)
#  10. a priority 2 head nobody can launch (no brief, no placement, or handed
#      to the holder before) holds no launchable priority 3 author, review or
#      land row: it goes to the holder and the lower row starts, one tick; the
#      claim too. One queued on another box still holds (SPL-9674, N3)
#  11. a job a priority 1 row waits on (After:, a chain too) counts as priority
#      1 while it waits (SPL-9674, msg 5eeda7af): it starts before a waiting
#      priority 2 row, holds it at the pick, the barrier and the claim, its
#      review, takeover and LAND rows too; the queue view says why; the row the
#      hub has is never written. Its own number again: the 1 is paused,
#      declined or its prerequisite landed. A loop ends; one on another box
#      holds; one nobody can launch goes to the holder and holds nothing
# RED control: SRC_ROOT=<csi-spl-orc of an origin/master checkout>.
# Fixtures only: a stub hub, no launcher, its own spool root.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "${SRC_ROOT:-$TEST_DIR/../../..}" && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export SPOOL_TEST=1
export SPAWN_QUEUE_AGE_STEP_H=0  # the rows' fixed dates must not age (SPL-9908)
unset SPAWN_PLACE_P1_OPEN
GO=994f2257-8ad1-4010-88c8-4f0a16230937
TOPIC=587aedf5-0000-4000-8000-000000000001
mkdir -p "$T/asks" "$T/spool" "$T/briefs" "$T/bin"
P1=11110000-0000-4000-8000-000000000001; P1B=11120000-0000-4000-8000-000000000002
R=33330000-0000-4000-8000-000000000003; L=44440000-0000-4000-8000-000000000004
LEFT="1 priority-1 discussion(s) with 2 unfinished issue(s) left (SPL-9515)"
printf '#!/usr/bin/env bash\necho "pick=${PICK:-boxa}"\n' >"$T/bin/pick"
# the stub hub: the orch list from q.json (rows) and open.json (p1_open)
cat >"$T/bin/hub" <<'E'
#!/usr/bin/env bash
[[ ! -e "$T/down" ]] || exit 1
echo x >>"$T/reads"
[[ "$2" == list ]] || { echo "$*" >>"$T/wrote"; echo '{"fleet":"main","asks":[]}'; exit 0; }
jq -c --slurpfile o "$T/open.json" '{fleet: "main", asks: .} + ($o[0] // {})' "$T/q.json"
E
chmod +x "$T/bin/pick" "$T/bin/hub"
for s in lane-p1 lane-p1b lane-x a-reviewer spl77-lander-x; do printf '# Lane brief: %s\n' "$s" >"$T/briefs/$s.md"; done
printf '# Lane brief: LAND SPL-77, R7 review PASS\n' >"$T/briefs/heading.md"

row() {  # ID PRIO PLACEMENT [JQ]
  jq -n -c --arg i "$1" --argjson p "$2" --arg pl "$3" \
    '{ask_id: $i, state: "queued", class: "bug", priority: $p, placement: $pl, flag: "", flag_msg: "", enqueued_at: "2026-12-24T10:00:00Z"} | '"${4:-.}"
}
q() { printf '%s\n' "$@" | jq -s -c 'to_entries | map(.value + {position: (.key + 1), queue_len: 9})' >"$T/q.json"; }
open() { printf '%s' "$1" >"$T/open.json"; }
some() { open "{\"p1_open\":{\"discussions\":1,\"issues\":2,\"topics\":[\"$TOPIC\"],\"keys\":[\"SPL-77\",\"SPL-78\"]}}"; }
none() { open '{"p1_open":{"discussions":0,"issues":0,"topics":[],"keys":[]}}'; }
fresh() { rm -f "$T"/asks/.place.*; }
run() {
  env SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$T/asks" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" LANE_FLEET=main ASKS_HUB_CMD="$T/bin/hub" \
    SPL_SPAWN_REVIEW_SEAT_GO="$GO" SPAWN_PLACE_BRIEF_DIR="$T/briefs" SPAWN_PLACE_PICK_CMD="$T/bin/pick" SPAWN_PLACE_SEAT_OVERFLOW=300 \
    SPAWN_SHARE_DISPATCH=c-002@sat RHYTHM_NOW=2026-01-15T12:00Z ASKS_BOX=boxa T="$T" bash -c '
    do_log() { printf "%s\n" "$*"; }
    for f in "$1"/src/bash/features/spawn-agents/lib/{spool-env,spool-asks}.inc.sh "$1"/src/bash/run/spl-{asks-open,spawn-queue,spawn-share,spawn-place,spawn-claim}.func.sh; do source "$f"; done
    spl_spawn_place_windows() { echo 3; }
    shift; "$@"' _ "$PROJ_ROOT" "$@" >"$T/out" 2>"$T/err"
}
tick() {
  : >"$T/took"; : >"$T/reads"
  run eval '
    spl_ww_state() { :; }; spl_spawn_group_feed() { :; }
    spl_spawn_brief_fetch() { :; }; spl_spawn_brief_missing_warn() { :; }; spl_spawn_place_replied_close() { return 1; }
    spl_spawn_place_stalled() { return 1; }; spl_spawn_place_supply() { :; }; spl_spawn_place_band_sample() { :; }
    spl_spawn_place_seat_alarm() { :; }; spl_spawn_after_alarm() { :; }; spl_spawn_place_dark_alarm() { :; }
    for f in paused_hold work_window_hold home_hold review_vendor agy_hold away_hold agy_box_hold dark_hold after_hold; do eval "spl_spawn_place_$f() { printf %s \"\$1\"; }"; done
    spl_spawn_place_pin_hold() { local i; for i in ${HELD:-}; do spl_spawn_place_wait "$i" "pinned to boxa: box boxa is CORDONED"; done
      jq -c --arg h " ${HELD:-} " "[.[] | select(.ask_id as \$i | \$h | contains(\" \" + \$i + \" \") | not)]" <<<"$1"; }
    spl_spawn_place_gap_box() { echo boxa; }; spl_spawn_place_gap_idle() { echo 90; }
    spl_spawn_place_take() { local i; i="$(jq -r .ask_id <<<"$2")"; echo "${i:0:4}" >>"$T/took"; return 0; }
    eval "${PRE:-}"
    spl_spawn_place_tick c-001@sat'
}
expect() {  # NAME WANT
  [[ "$(paste -sd' ' "$T/took")" == "$2" ]] && pass "$1" || fail "$1: took '$(paste -sd' ' "$T/took")', want '$2' | $(tail -c 500 "$T/out") | $(tail -c 500 "$T/err")"
}
says() { [[ "$(cat "$T/out" "$T/err" | grep -cF "$2")" == "$3" ]] && pass "$1" || fail "$1: want $3 x '$2': $(cat "$T/out" "$T/err")"; }
waits() { grep "^$R" "$T/asks/.place.wait" 2>/dev/null | grep -F "$2" >/dev/null && pass "$1" || fail "$1: $(cat "$T/asks/.place.wait" 2>&1)"; }

# 1
some; fresh; q "$(row $R 2 claude:lane-x)"; tick
expect "1 open issues of a priority-1 discussion, no priority-1 row queued: the priority-2 row starts" 3333
says "1 ... no PRIO-01 line" "PRIO-01" 0
[[ "$(wc -l <"$T/reads")" == 1 ]] && pass "1 ... one hub read" || fail "1 reads: $(wc -l <"$T/reads")"
for p in 3 5; do fresh; q "$(row $R $p claude:lane-x)"; tick; expect "1 a priority-$p row starts" 3333; done
none; fresh; q "$(row $R 2 claude:lane-x)"; tick; expect "1 every such issue finished: the priority-2 row starts" 3333
some; fresh; printf '[]' >"$T/q.json"; tick; says "1 an empty queue holds nothing" "PRIO-01" 0

# 2
queue() { SPAWN_QUEUE_FORMAT="$1" SPAWN_QUEUE_SHARE=0 SPAWN_QUEUE_ARCHIVED=0 SPAWN_QUEUE_PAUSED=0 run do_spl_spawn_queue; }
prio() { queue json; jq -r '.queue[] | select(.ask_id == "'"$R"'") | .priority' "$T/out"; }
some
for c in "claude:a-reviewer|.issue_key = \"SPL-77\"|a review seat by its issue key" "agy:c003-spl9-r7|.discussion = \"$TOPIC\"|an -r7 seat by its discussion" \
  "claude:c003-spl78-takeover-r2||a takeover by its slug" "claude:c003-spl77-rewrite-a||a rewrite" "claude:c003-spl77-rw-r2||a short rewrite" \
  "claude:c003-spl77-land-1a2b3c4||a LAND row by its slug" "claude:heading|.issue_key = \"SPL-77\"|a LAND row by its heading"; do
  IFS='|' read -r pl j n <<<"$c"
  q "$(row $R 3 "$pl" "${j:-.}")"; [[ "$(prio)" == 1 ]] && pass "2 $n reads priority 1" || fail "2 $n: $(cat "$T/out" "$T/err")"
done
for c in "claude:lane-x|.issue_key = \"SPL-77\"|an author row of the issue" "claude:a-reviewer|.issue_key = \"SPL-770\"|a review seat of another issue" \
  "claude:c003-spl775-takeover-r2|.|a takeover whose slug only starts with the number" "claude:a-reviewer|.|a review seat of no issue"; do
  IFS='|' read -r pl j n <<<"$c"
  q "$(row $R 3 "$pl" "$j")"; [[ "$(prio)" == 3 ]] && pass "2 $n keeps priority 3" || fail "2 $n: $(cat "$T/out" "$T/err")"
done
fresh; q "$(row $R 3 claude:c003-spl78-takeover-r2)" "$(row $L 2 claude:lane-p1b)"; tick
expect "2 a takeover of such an issue holds a priority 2 row as a priority-1 row" 3333
grep "^$L" "$T/asks/.place.wait" 2>/dev/null | grep -F "PRIO-01 first: priority-1 row(s) not started: 33330000" >/dev/null && pass "2 ... the priority 2 row's wait line names it" || fail "2 wait: $(cat "$T/asks/.place.wait" 2>&1)"

# 3
CORD="pinned to boxa: box boxa is CORDONED"
some; fresh; printf '%s\t1765000000\t%s\n' "$P1" "$CORD" >"$T/asks/.place.wait"
q "$(row $P1 1 claude:lane-p1)" "$(row $R 2 claude:lane-x)"; HELD=$P1 tick
expect "3 the only priority-1 row is stuck on a cordon: the priority-2 row starts (SPL-8402)" 3333
grep "^$P1" "$T/asks/.place.wait" | grep -F "$CORD" >/dev/null && pass "3 ... the stuck row keeps its own hold reason" || fail "3 wait: $(cat "$T/asks/.place.wait")"
fresh; q "$(row $P1 1 claude:lane-p1)" "$(row $R 2 claude:lane-x)"; tick
expect "3 CONTROL a startable priority-1 row goes first" 1111
fresh; q "$(row $P1 1 claude:lane-p1)" "$(row $R 2 claude:lane-x)"; PICK="no box" tick
waits "3 CONTROL ... and holds the priority-2 row (SPL-8310)" "PRIO-01 first: priority-1 row(s) not started: 11110000"
q "$(row $P1 1 claude:lane-p1)" "$(row $P1B 1 claude:lane-p1b)"; fresh; HELD=$P1 tick
expect "3 a stuck priority-1 row does not hold a second one" 1112

# 4
for o in '{}' '{"p1_open":null}' '{"p1_open":{"discussions":0}}' '{"p1_open":{"discussions":"0","issues":0,"topics":[],"keys":[]}}'; do
  open "$o"; fresh; q "$(row $R 2 claude:lane-x)"; tick; expect "4 the hub answers $o: the queue alone judges, the row starts" 3333
  says "4 ... no WARN" "WARN PRIO-01" 0
done
q "$(row $P1 1 claude:lane-p1)" "$(row $R 2 claude:lane-x)"; fresh; tick; expect "4 ... a priority-1 row starts" 1111

# 5
claim() { run spl_spawn_claim_p1 "$(cat "$T/q.json")" "$(jq -c '.[-1]' "$T/q.json")"; }
some; q "$(row $R 2 claude:lane-x)"
claim && pass "5 open issues, no priority-1 row: the claim takes the priority-2 row" || fail "5 p2: $(cat "$T/out" "$T/err")"
q "$(row $R 2 claude:c003-spl77-takeover-r2)"; claim && pass "5 a takeover of the issue is claimed" || fail "5 takeover: $(cat "$T/out" "$T/err")"
q "$(row $P1 1 claude:lane-p1)"; claim && pass "5 a priority-1 row is claimed" || fail "5 p1: $(cat "$T/out" "$T/err")"
q "$(row $R 2 claude:lane-x '.state = "acked"')"; claim && pass "5 a row its placer acked is not judged again" || fail "5 acked: $(cat "$T/out" "$T/err")"
q "$(row $P1 1 claude:lane-p1)" "$(row $R 2 claude:lane-x)"
claim && fail "5 CONTROL a startable priority-1 row: the priority-2 row claimed" || pass "5 CONTROL a startable priority-1 row: the priority-2 row is refused"
says "5 ... naming it" "PRIO-01 first, priority-1 row(s) not started: 11110000" 1
open '{}'; q "$(row $R 2 claude:lane-x)"; claim && pass "5 the hub says no p1_open: claimed" || fail "5 unread: $(cat "$T/out" "$T/err")"
touch "$T/down"; claim && pass "5 the hub is down: the rows it has judge, claimed" || fail "5 down: $(cat "$T/out" "$T/err")"; rm -f "$T/down"
some; q "$(row $R 2 claude:lane-x)" "$(row $L 3 claude:lane-p1b)"
claim && fail "5 a priority 2 row queued: the priority-3 ask claimed" || pass "5 a priority 2 row queued: the priority-3 ask is refused"
says "5 ... by the barrier" "44440000 is priority 3: the priority barrier holds it" 1
q "$(row $R 2 claude:lane-x '.state = "acked"')" "$(row $L 3 claude:lane-p1b)"
claim && pass "5 the priority 2 row is placing, none queued: the priority-3 ask is claimed" || fail "5 p3: $(cat "$T/out" "$T/err")"

# 6
export SPAWN_QUEUE_SHARE=0
some; q "$(row $R 3 claude:c003-spl77-takeover-r2)"; queue table
[[ "$(sed -n 1p "$T/out")" == "PRIO-01: $LEFT" ]] && pass "6 the first line counts what is left, no hold" || fail "6 table: $(cat "$T/out" "$T/err")"
grep -q '1 (row: 3)' "$T/out" && pass "6 the takeover shows its priority and its row's own" || fail "6 prio: $(cat "$T/out")"
queue json; [[ "$(jq -c '[.p1_open.discussions, .p1_open.issues, .queue[0].priority, .queue[0].row_priority]' "$T/out")" == "[1,2,1,3]" ]] && pass "6 the JSON too" || fail "6 json: $(cat "$T/out" "$T/err")"
none; queue table; grep -q '^PRIO-01: no priority-1 discussion has an unfinished issue$' "$T/out" && pass "6 none left: it says so" || fail "6 none: $(cat "$T/out")"

# 7
alarm() {  # WAIT_REASON
  rm -f "$T"/asks/.place.seat-alarm* "$T/sent"; printf '%s\t1765000000\t%s\n' "$R" "$1" >"$T/asks/.place.wait"
  printf '%s\t%s\t%(%s)T\n' "$R" "$(( $(date +%s) - 3600 ))" -1 >"$T/asks/.place.seat-held"
  row $R 3 claude:a-reviewer ".flag = \"bypass\" | .flag_msg = \"$GO\" | .wait_s = 3600" | jq -c '[. + {position: 1, queue_len: 1}]' >"$T/a.json"
  SPAWN_PLACE_BARRIER=5 run eval '
    spl_spawn_after_held() { return 1; }; spl_spawn_place_seat_past() { return 1; }; spl_spawn_place_seat_what() { printf "reviews: X"; }
    spl_spawn_q_send() { echo "$5" >>"$T/sent"; }; spl_asks_alert_post() { echo post >>"$T/sent"; }
    spl_spawn_place_seat_alarm c-001@sat "$(cat "$T/a.json")"'
}
alarm "PRIO-01 first: $LEFT"; [[ ! -s "$T/sent" ]] && pass "7 a seat an old SPL-9515 wait line names raises no alarm" || fail "7 alarm: $(cat "$T/sent")"
alarm "pinned to boxa: box boxa DISK / 97%"; grep -q "review seat(s) held" "$T/sent" 2>/dev/null && pass "7 CONTROL another hold raises it" || fail "7 control: $(cat "$T/out" "$T/err")"

# 8
Z='{"discussions":0,"issues":0,"topics":[],"keys":[]}'
some; q "$(row $R 2 claude:lane-x)"
SPAWN_PLACE_P1_OPEN="$Z" queue table; [[ "$(sed -n 1p "$T/out")" == "PRIO-01: no priority-1 discussion has an unfinished issue" ]] && pass "8 the test seam under SPOOL_TEST=1" || fail "8 seam: $(cat "$T/out" "$T/err")"
SPOOL_TEST="" SPAWN_PLACE_P1_OPEN="$Z" queue table; [[ "$(sed -n 1p "$T/out")" == "PRIO-01: $LEFT" ]] && pass "8 outside a test the seam does nothing" || fail "8 no seam: $(cat "$T/out" "$T/err")"

# 9
AFTER='source "$PROJ_PATH/src/bash/run/spl-spawn-after.func.sh"; spl_spawn_after_state() { grep -q "^After:" "$1" && printf "held\twaiting on SPL-99999: not landed\n" || printf "free\tno After: line\n"; }'
printf '# Lane brief: lane-a2\nAfter: SPL-99999\n' >"$T/briefs/lane-a2.md"
none; fresh; q "$(row $R 2 claude:lane-x)" "$(row $L 3 claude:lane-p1b)"; PICK="no box" tick
says "9 a priority 2 row that can start, a priority 3 row: the priority 3 row is held (msg 4097729f)" "INFO priority barrier: ask 44440000 (priority 3) waits: a priority 1..2 ask is queued" 1
fresh; q "$(row $R 2 claude:lane-x)" "$(row $L 4 claude:lane-p1b)"; PICK="no box" tick
says "9 ... and a priority 4 row" "INFO priority barrier: ask 44440000 (priority 4) waits" 1
fresh; q "$(row $R 2 claude:lane-a2)" "$(row $L 3 claude:lane-p1b)"; PRE="$AFTER" tick
expect "9 a priority 2 row waiting on its After: line holds no priority 3 row (msg d02b43dd, A)" 4444
fresh; q "$(row $R 2 claude:lane-a2)" "$(row $L 5 claude:lane-p1b)"; PRE="$AFTER" tick
expect "9 ... nor a priority 5 row" 4444
fresh; printf '%s\t1765000000\t%s\n' "$R" "$CORD" >"$T/asks/.place.wait"
q "$(row $R 2 claude:lane-x)" "$(row $L 3 claude:lane-p1b)"; HELD=$R tick
expect "9 a priority 2 row on a cordon holds no priority 3 row (SPL-8402 test)" 4444
fresh; q "$(row $L 3 claude:lane-p1b)"; tick; expect "9 no priority 1 or 2 row queued: the priority 3 row starts" 4444
for lv in "3 4" "3 5" "4 5"; do  # msg 9edd5141: every level
  read -r lo hi <<<"$lv"
  fresh; q "$(row $R "$lo" claude:lane-x)" "$(row $L "$hi" claude:lane-p1b)"; PICK="no box" tick
  says "9 a priority $lo row that can start holds a priority $hi row" "INFO priority barrier: ask 44440000 (priority $hi) waits: a priority 1..$((hi - 1)) ask is queued" 1
  fresh; q "$(row $R "$lo" claude:lane-a2)" "$(row $L "$hi" claude:lane-p1b)"; PRE="$AFTER" tick
  expect "9 a priority $lo row waiting on its After: line holds no priority $hi row" 4444
done
fresh; q "$(row $R 3 claude:lane-x)" "$(row $L 4 claude:a-reviewer ".flag = \"bypass\" | .flag_msg = \"$GO\"")"; PICK="no box" tick
says "9 a priority 4 review seat waits behind a priority 3 row (SPL-9674)" "INFO priority barrier: ask 44440000 (priority 4) waits" 1
q "$(row $R 2 claude:lane-a2)" "$(row $L 3 claude:lane-p1b)"
run eval "$AFTER"'; spl_spawn_claim_p1 "$(cat "$T/q.json")" "$(jq -c ".[-1]" "$T/q.json")"' && pass "9 the claim: a priority 2 row on its After: line, the priority 3 ask is claimed" || fail "9 claim after: $(cat "$T/out" "$T/err")"

# 10
FULL='spl_spawn_place_no_room() { echo "agent windows 40 >= the ceiling 40"; }; spl_spawn_place_preempt_take() { return 1; }'
rows3=("$(row $L 3 claude:lane-p1b)" "$(row 55550000 3 claude:c003-y-r7)" "$(row 66660000 3 claude:c003-z-land)")
for s in c003-y-r7 c003-z-land; do printf '# Lane brief: %s\n' "$s" >"$T/briefs/$s.md"; done
fresh; q "$(row $R 2 claude:no-brief)" "${rows3[@]}"; tick
expect "10 a priority 2 head with no brief: handed over, and the priority 3 land row starts, one tick" "3333 6666"
says "10 ... the barrier holds no row" "INFO priority barrier" 0
fresh; q "$(row $R 2 claude:no-brief)" "${rows3[@]:0:2}"; tick; expect "10 ... the priority 3 review row" "3333 5555"
fresh; q "$(row $R 2 claude:no-brief)" "${rows3[0]}"; tick; expect "10 ... the priority 3 author row" "3333 4444"
fresh; q "$(row $R 2 "")" "${rows3[@]}"; tick; expect "10 a priority 2 head with no placement: the same" "3333 6666"
fresh; q "$(row $R 2 claude:no-brief)" "$(row $P1 2 claude:lane-x)" "${rows3[@]}"; tick; expect "10 a launchable priority 2 row behind it starts before the priority 3 rows" "3333 1111"
fresh; echo $R >"$T/asks/.place.handed"; q "$(row $R 2 claude:no-brief)" "${rows3[@]}"; tick
expect "10 handed before and back in line: not again, the priority 3 land row starts" 6666
fresh; q "$(row $R 2 claude:no-brief)"; tick; expect "10 CONTROL alone in line: handed over" 3333
fresh; q "$(row $R 2 claude:no-brief)" "${rows3[@]}"; PRE="$FULL" tick; expect "10 CONTROL no room: nothing moves" ""
fresh; PRE="$FULL"'; spl_spawn_place_fill() { SPAWN_PLACE_GAP_PICK="$(spl_spawn_place_fill_look "$1" "$2")"; }' tick
expect "10 ... but a box the fill starts on takes the land row, the head handed over" "3333 6666"
fresh; q "$(row $P1 1 claude:no-brief)" "$(row $P1B 1 claude:lane-p1b)"; tick; expect "10 CONTROL a priority 1 head with no brief: the launchable one starts alone, as before (SPL-9532)" 1112
q "$(row $R 2 claude:no-brief)" "${rows3[0]}"; claim && pass "10 the claim of the priority 3 ask passes" || fail "10 claim: $(cat "$T/out" "$T/err")"
q "$(row $R 2 claude:no-brief '.writer_box = "boxb"')" "${rows3[0]}"
claim && fail "10 CONTROL queued on another box: the priority 3 ask claimed" || pass "10 CONTROL queued on another box, its brief is there: the priority 3 ask is refused"

# 11
W='source "$PROJ_PATH/src/bash/run/spl-spawn-after.func.sh"; spl_spawn_after_state() { local a; spl_spawn_after_of_r "$1"; a="${REPLY%%$'"'\\t'"'*}"
  if [[ -z "$a" ]]; then printf "free\tno After: line\n"; elif [[ " ${LANDED:-} " == *" $a "* ]]; then printf "free\t$a landed\n"
  elif [[ " ${DELAY:-} " == *" $a "* ]]; then printf "held\twaiting on $a: landed 2026-01-01T00:00Z, placed after its 30 min delay (3 min left)\n"; else printf "held\twaiting on $a: not landed on origin/master\n"; fi; }
  spl_spawn_after_key() { spl_spawn_after_is_key "$1" && { echo "$1"; return 0; }; spl_spawn_place_brief_r "$1"; [[ -z "$REPLY" ]] || li_key_from_brief "$REPLY"; }
  spl_spawn_topic_paused() { [[ "$1" == "${PAUSED:-none}" ]] && { printf "HUM-10\t2026-01-01T00:00Z\towner\n"; return 0; }; return 1; }
  spl_spawn_place_after_hold() { local r out="[]"; while IFS= read -r r; do spl_spawn_after_held "$(jq -r .placement <<<"$r")" || out="$(jq -c --argjson r "$r" ". + [\$r]" <<<"$out")"; done < <(jq -c ".[]" <<<"$1"); printf %s "$out"; }'
b11() { printf '# Lane brief: %s\n%s\n' "$1" "${2:-}" >"$T/briefs/$1.md"; }
b11 one "After: SPL-500"; b11 one-chain "After: five-chain"; b11 five $'Issue: SPL-500'; b11 five-chain $'Issue: SPL-501\nAfter: SPL-400'
b11 four $'Issue: SPL-400'; b11 two; b11 loop-a "After: loop-b"; b11 loop-b "After: loop-a"; b11 one-loop "After: loop-a"; b11 one-slug "After: five"; b11 one-gone "After: gone"
ONE="$(row $P1 1 claude:one)"; TWO="$(row $R 2 claude:two)"; FIVE="$(row $L 5 claude:five '.issue_key = "SPL-500"')"
none; t11() { fresh; q "${@:2}"; PRE="$W" tick; expect "$1" "$WANT"; }
rm -f "$T/wrote"; WANT=4444 t11 "11 a priority 5 job a priority 1 row waits on starts before a waiting priority 2 row" "$ONE" "$TWO" "$FIVE"
[[ ! -s "$T/wrote" ]] && pass "11 ... nothing is written to the hub: its row keeps its 5" || fail "11 stored: $(cat "$T/wrote")"
WANT=4444 t11 "11 ... by its slug" "$(row $P1 1 claude:one-slug)" "$TWO" "$FIVE"
fresh; q "$ONE" "$TWO" "$FIVE"; PICK="no box" PRE="$W" tick
waits "11 ... with no room the priority 2 row is held, naming it" "PRIO-01 first: priority-1 row(s) not started: 44440000"
WANT=6666 t11 "11 a chain 1 -> 5 -> 4: the 4 starts first" "$(row $P1 1 claude:one-chain)" "$TWO" "$(row $L 5 claude:five-chain)" "$(row 66660000 4 claude:four '.issue_key = "SPL-400"')"
WANT=4444 t11 "11 two priority 1 rows wait on one 5" "$ONE" "$(row $P1B 1 claude:one-slug)" "$TWO" "$FIVE"
WANT=3333 t11 "11 CONTROL no priority 1 row waits on it (declined): the 2 first" "$TWO" "$FIVE"
WANT=3333 t11 "11 CONTROL a priority 2 row waits on it: its own number (not ordered)" "$(row $P1 2 claude:one)" "$TWO" "$FIVE"
export LANDED=SPL-500; WANT=1111 t11 "11 the blocker landed: the priority 1 row starts" "$ONE" "$TWO" "$FIVE"; unset LANDED
export DELAY=SPL-500; WANT=3333 t11 "11 ... and in its After-Delay a row of the same issue has its own number" "$ONE" "$TWO" "$FIVE"; unset DELAY
export PAUSED=$TOPIC; WANT=3333 t11 "11 the priority 1 row's discussion is paused: the 5 has its own number" "$(row $P1 1 claude:one ".discussion = \"$TOPIC\"")" "$TWO" "$FIVE"; unset PAUSED
WANT=3333 t11 "11 a loop of After: lines ends and holds nothing" "$(row $P1 1 claude:one-loop)" "$TWO" "$(row $L 5 claude:loop-a)" "$(row 66660000 5 claude:loop-b)"
WANT="4444 3333" t11 "11 a blocker with no placement: to the holder, the priority 2 row starts in the same tick" "$ONE" "$TWO" "$(row $L 5 "" '.issue_key = "SPL-500"')"
WANT="4444 3333" t11 "11 ... with no brief: the same" "$(row $P1 1 claude:one-gone)" "$TWO" "$(row $L 5 claude:gone)"
WANT="4444 1112" t11 "11 ... and beside a priority 1 row that can start" "$ONE" "$(row $P1B 1 claude:lane-p1b)" "$TWO" "$(row $L 5 "" '.issue_key = "SPL-500"')"
c11() { run eval "$W"'; spl_spawn_claim_p1 "$(cat "$T/q.json")" "$(jq -c ".[-1]" "$T/q.json")"'; }
q "$ONE" "$FIVE" "$TWO"; c11 && fail "11 the claim: the priority 2 ask claimed" || { grep -q "PRIO-01 first, priority-1 row(s) not started: 44440000" "$T/out" && pass "11 the claim refuses the priority 2 ask, naming the 5" || fail "11 claim: $(cat "$T/out" "$T/err")"; }
q "$ONE" "$TWO" "$FIVE"; c11 && pass "11 the claim takes the 5 while the priority 2 row is queued" || fail "11 claim 5: $(cat "$T/out" "$T/err")"
q "$ONE" "$(row $L 5 claude:gone '.issue_key = "SPL-500" | .writer_box = "boxb"')" "$TWO"; c11 && fail "11 the blocker on another box: the 2 claimed" || pass "11 the blocker is on another box, its brief there: it holds the priority 2 ask"
v11() { SPAWN_QUEUE_FORMAT=$1 SPAWN_QUEUE_ARCHIVED=0 SPAWN_QUEUE_PAUSED=0 run eval "$W; do_spl_spawn_queue"; }
q "$ONE" "$TWO" "$FIVE"; v11 table
says "11 the queue view says why" "44440000 counts as 1: ask 11110000 waits on it (its own priority: 5, SPL-9674)" 1
grep -q '1 (row: 5)' "$T/out" && pass "11 ... PRIO reads 1 (row: 5)" || fail "11 prio: $(cat "$T/out")"
q "$(row $P1 1 claude:one-slug)" "$(row 55550000 5 claude:x-r7 '.issue_key = "SPL-500"')" "$(row 66660000 5 claude:c003-spl500-takeover-r1)" "$(row 77770000 5 claude:x-land '.issue_key = "SPL-500"')" "$(row 88880000 5 claude:two '.issue_key = "SPL-500"')" "$(row 99990000 5 claude:y-r7 '.issue_key = "SPL-5"')"; v11 json
[[ "$(jq -r '[.queue[] | select(.counts_by) | .ask_id[0:4]] | join(" ")' "$T/out")" == "5555 6666 7777" ]] && pass "11 its review, takeover and LAND rows count as 1, another author row of the issue and another issue's review do not" || fail "11 rev: $(cat "$T/out" "$T/err")"

(( fails == 0 )) && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
