#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9956 (spec 150 section 3.4.1; owner HUM-10, t1 2bd9d9df, msgs
#          d02b43dd, 9edd5141): a queued row hand-pinned to one box holds the
#          lower priorities on that box only. On 2026-12-29 rows pinned to two
#          full boxes held every priority 4 row of a third one at 17 % load.
#          One whole tick on the real queue, barrier, pin hold, failed hold and
#          box choice; the box pick, the hub and the launch are stubs.
#   1. a priority 2 row pinned to box-a, which is over its high mark, or
#      throttled: the priority 4 row starts on box-b. RED on 7fd169ad94:
#      nothing starts. CONTROL: box-a cordoned, green on both
#   2. box-a has room: the pinned 2 starts there first; the next tick's 4
#      goes to box-b; with the 2 held back by its launcher too, never to box-a;
#      with box-b full the 4 waits and says why
#   3. a 4 pinned to box-a waits behind the 2 pinned there, one pinned to
#      box-b starts; the barrier line names the 2 for the first only
#   4. CONTROL: a 2 with no pin that can start holds the 4 everywhere, and the
#      line names it, not a 2 pinned elsewhere
#   5. two 2s pinned to two full boxes: the 4 goes to the third box
#   6. a pinned priority 1 row holds a 2 pinned to its box, and no 2 elsewhere;
#      one with no pin still holds every row
#   7. the hand claim refuses the rows the placer holds, and no other
#   8. a reviewed priority 3 landing passes a queued 2, but no 1 pinned to its
#      box: held there and refused by the claim, with no pin it starts elsewhere.
#      RED on df73cabbd8. CONTROL: on another box, or with no pinned 1, it starts
#   9. this box at its window ceiling, the 2 pinned to the least loaded box: a 4
#      of any vendor starts on the next one. RED on df73cabbd8 for agy, mistral
#  10. SPL-9990 (spec 157 4.19.10 J3), env.box.intake order_here on, the own run of
#      box-c: a row that cannot start there holds nothing there; one that can goes
#      first; of one priority the pinned rows first; the claim judges the same.
#      CONTROL: off, as before
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT="${PLACE_PROJ_ROOT:-$(cd "$TEST_DIR/../../.." && pwd)}"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1: took '$(cat "$T/took" 2>/dev/null)' $(tail -c 900 "$T/out" 2>/dev/null)"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
mkdir -p "$T/asks" "$T/spool" "$T/briefs"
export SPOOL_TEST=1

row() {  # ID PRIO [SLUG]: a queued row with its brief here
  local s="${3:-lane-$1}"
  echo "# Lane brief: x" >"$T/briefs/$s.md"
  jq -n -c --arg i "$1" --argjson p "$2" --arg s "$s" '{ask_id: $i, state: "queued", class: "bug", priority: $p, placement: "claude:\($s)", enqueued_at: $i}'
}
q() { printf '%s\n' "$@" | jq -s -c 'to_entries | map(.value + {position: (.key + 1), queue_len: 9})' >"$T/q.json"; }
box() { printf 'BOX %s  load5 %s  cpus 10  %s0%%  x  band 70..90 (box)%s  idle 60%% mem 40 GB\n' "$1" "$2" "$2" "${3:-}"; }  # NAME LOAD5 [MARK]

run() {  # CMD: in the placer's shell on box-c
  : >"$T/took"
  env SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$T/asks" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" SPAWN_PLACE_BRIEF_DIR="$T/briefs" T="$T" ASKS_BOX=box-c \
    SPAWN_PLACE_BOXES="box-a box-b box-c" SPAWN_SHARE_DISPATCH=c-002@box-c SPAWN_PLACE_P1_OPEN='{"discussions":0,"issues":0,"topics":[],"keys":[]}' bash -c '
    do_log() { printf "%s\n" "$*"; }
    for f in features/spawn-agents/lib/spool-env.inc features/spawn-agents/lib/spool-asks.inc; do source "$PROJ_PATH/src/bash/$f.sh"; done
    for f in queue share after place claim; do source "$PROJ_PATH/src/bash/run/spl-spawn-$f.func.sh"; done
    spl_ww_state() { :; }; spl_ww_ask_held_r() { return 1; }; spl_spawn_paused_why() { return 1; }; spl_spawn_after_li() { :; }
    spl_spawn_q_rows() { cat "$T/q.json"; }; spl_spawn_q_raw() { return 1; }; spl_spawn_share() { return 1; }; spl_lane_spool() { :; }
    spl_box_cordon_says() { echo "$1 is CORDONED (until later)"; }
    for f in group_feed brief_fetch brief_missing_warn place_supply place_seat_alarm after_alarm place_dark_alarm place_band_sample; do eval "spl_spawn_$f() { :; }"; done
    for f in replied_close acked_free stalled seat_take preempt_take; do eval "spl_spawn_place_$f() { return 1; }"; done
    [[ -z "${OH:-}" ]] || spl_spawn_after_judge() { grep -q "^After: " "$1" && [[ ! -e "$T/landed" ]] && printf "held\twaiting on x-1: not landed\n" || printf "free\tlanded\n"; }
    for f in paused review_vendor agy away dark $([[ -n "${OH:-}" ]] || echo after); do eval "spl_spawn_place_${f%_hold}$([[ $f == review_vendor ]] || echo _hold)() { printf %s \"\$1\"; }"; done
    spl_spawn_place_windows() { echo "${WIN:-3}"; }; spl_spawn_place_agy_state() { printf "box-%s\tin\t\n" a b c; }; spl_spawn_place_seats() { echo "[]"; }; spl_spawn_place_gap_hold() { return 1; }
    spl_spawn_place_pick_out() {  # the first box with room that is not left out, as the real pick names it
      local b x=" ${SPAWN_PLACE_LEAVE_OUT:-} "; cat "$T/pick"
      b="$(awk -v x="$x" "!/not picked|CORDONED/ && \$4 < 9 && !index(x, \" \" \$2 \" \") { print \$2; exit }" "$T/pick")"; echo "pick=${b:-hold} reason=test"; }
    spl_spawn_place_take() {
      local i b; i="$(jq -r .ask_id <<<"$2")"; [[ " ${HOLD10:-} " != *" $i "* ]] || return 10
      spl_spawn_place_full_box "$2" || return 10; b="$REPLY"
      [[ -n "$b" ]] || b="$(spl_spawn_place_gap_box "$2")" || return 10
      echo "$i $b" >>"$T/took"; }
    eval "$1"' _ "$1" >"$T/out" 2>&1
}
tick() { rm -f "$T/asks/.place.wait"; run 'spl_spawn_place_tick c-001@box-c'; run 'spl_spawn_place_tick c-001@box-c'; }  # two: a hold is read one tick later
is() { if [[ "$(cat "$T/took")" == "$2" ]]; then pass "$1"; else fail "$1 (want '$2')"; fi; }  # NAME WANT
A2="$(row a2 2 hand-box-a-two)"; B2="$(row b2 2 hand-box-b-two)"; P4="$(row p4 4)"; A4="$(row a4 4 hand-box-a-four)"; B4="$(row b4 4 hand-box-b-four)"; N2="$(row n2 2)"

# 1. box-a takes no start -----------------------------------------------------------
q "$A2" "$P4"
{ box box-a 10; box box-b 1; } >"$T/pick"; tick; is "1. the 2 is pinned to box-a, over its high mark: the 4 starts on box-b" "p4 box-b"
{ box box-a 1 "  HW THROTTLE cpu: not picked"; box box-b 1; } >"$T/pick"; tick; is "1. ... box-a throttled: the 4 starts on box-b" "p4 box-b"
{ box box-a 1 "  CORDONED (until later)"; box box-b 1; } >"$T/pick"; tick; is "1. CONTROL box-a cordoned: the 4 starts on box-b" "p4 box-b"

# 2. box-a has room -----------------------------------------------------------------
{ box box-a 1; box box-b 2; } >"$T/pick"
tick; is "2. box-a has room: the pinned 2 starts there first" "a2 box-a"
HOLD10=a2 tick; is "2. the 2 is held by its launcher: the 4 starts on box-b, never on box-a" "p4 box-b"
{ box box-a 1; box box-b 10; } >"$T/pick"; HOLD10=a2 tick; is "2. box-b full: the 4 waits, not on box-a" ""
grep -q $'^p4\t.*\tit stays off box-a, where a pinned row of a higher priority goes first (SPL-9956), and no other box has room$' "$T/asks/.place.wait" &&
  pass "2. ... and its wait line says why" || fail "2. wait: $(cat "$T/asks/.place.wait")"

# 3. lower rows with a pin ----------------------------------------------------------
{ box box-a 1; box box-b 1; } >"$T/pick"; q "$A2" "$A4" "$B4"
HOLD10=a2 tick; is "3. the 4 pinned to box-a waits behind the 2 there, the 4 pinned to box-b starts" "b4 box-b"
grep -q "INFO priority barrier: ask a4 (priority 4) waits for box-a, where a pinned row of a higher priority goes first (SPL-9956): a2 (priority 2)" "$T/out" && ! grep -q "priority barrier.*b4" "$T/out" &&
  pass "3. ... and the line names the 2 for the 4 of box-a only" || fail "3. line"

# 4. a 2 with no pin ----------------------------------------------------------------
{ box box-a 10; box box-b 1; } >"$T/pick"; q "$A2" "$N2" "$P4" "$B4"
HOLD10=n2 tick; is "4. CONTROL a 2 with no pin that can start holds the 4s everywhere" ""
grep -q "priority barrier.*n2 (priority 2" "$T/out" && ! grep -q "priority barrier.*a2 (priority 2" "$T/out" &&
  pass "4. ... and the line names it, not the 2 pinned to box-a" || fail "4. line"

# 5. two pinned rows on two boxes ---------------------------------------------------
{ box box-a 10; box box-b 10; box box-c 1; } >"$T/pick"; q "$A2" "$B2" "$P4" "$B4"
tick; is "5. 2s pinned to two full boxes: the 4 starts on the third" "p4 box-c"

# 6. priority 1 ---------------------------------------------------------------------
{ box box-a 1; box box-b 1; } >"$T/pick"; A1="$(row a1 1 hand-box-a-one)"
q "$A1" "$A2" "$B2"; HOLD10=a1 tick; is "6. a pinned 1 holds the 2 pinned to its box, not the 2 of box-b" "b2 box-b"
q "$A1" "$N2"; HOLD10=a1 tick; is "6. ... a 2 with no pin starts on box-b" "n2 box-b"
q "$(row n1 1)" "$B2"; HOLD10=n1 tick; is "6. CONTROL a 1 with no pin holds every 2" ""

# 7. the claim ----------------------------------------------------------------------
claim() { run "spl_spawn_claim_p1 \"\$(cat \"\$T/q.json\")\" '$1' && echo CLAIM-OK"; grep -q '^CLAIM-OK' "$T/out"; }
q "$A2" "$P4" "$A4" "$B4"
claim "$P4" && claim "$B4" && pass "7. the claim takes the 4s that can run on another box" || fail "7. claim other"
! claim "$A4" && grep -q "claim refused ask a4 is priority 4" "$T/out" && pass "7. the claim refuses the 4 pinned to box-a" || fail "7. claim box-a"
q "$A1" "$A2" "$B2"
claim "$B2" && ! claim "$A2" && pass "7. a pinned 1: the claim takes the 2 of box-b, refuses the 2 of box-a" || fail "7. claim p1"
q "$N2" "$P4"
! claim "$P4" && pass "7. CONTROL a 2 with no pin refuses the 4" || fail "7. claim control"

# 8. a reviewed landing of priority 3 (SPL-9747) -------------------------------------
{ box box-a 1; box box-b 10; } >"$T/pick"
L3A="$(row l3a 3 hand-box-a-l3-land)"; L3B="$(row l3b 3 hand-box-b-l3-land)"; L3="$(row l3 3 l3-land)"
for s in hand-box-a-l3-land hand-box-b-l3-land l3-land; do echo "PASS, holder GO 0123456789" >>"$T/briefs/$s.md"; done
q "$A1" "$B2" "$L3A"; HOLD10=a1 tick; is "8. a 1 and a landing pinned to box-a, a 2 queued: the landing waits" ""
! claim "$L3A" && grep -q "claim refused ask l3a is priority 3" "$T/out" && pass "8. ... and the claim refuses it" || fail "8. claim box-a"
q "$A1" "$L3A"; HOLD10=a1 tick; is "8. ... with no 2 queued it waits too" ""
{ box box-a 1; box box-b 2; } >"$T/pick"
q "$A1" "$B2" "$L3"; HOLD10="a1 b2" tick; is "8. a landing with no pin starts on box-b, never on box-a" "l3 box-b"
q "$A1" "$B2" "$L3B"; HOLD10="a1 b2" tick; is "8. CONTROL a landing pinned to box-b starts there" "l3b box-b"
claim "$L3B" && pass "8. CONTROL ... and the claim takes it" || fail "8. claim box-b"
q "$N2" "$L3A"; HOLD10=n2 tick; is "8. CONTROL no pinned 1: the landing of box-a passes the 2" "l3a box-a"

# 9. this box at its window ceiling (SPL-9352) ----------------------------------------
{ box box-a 1; box box-b 2; } >"$T/pick"
for v in agy mistral claude; do
  q "$A2" "${P4/claude:/$v:}"; WIN=40 HOLD10=a2 tick; is "9. box-c is full: the 4 for $v starts on box-b, not box-a" "p4 box-b"
done

# 10. the order of one box (SPL-9990) --------------------------------------------------
export OH=1 SPAWN_PLACE_ANY_ROW=1 SPAWN_PLACE_CNF="$T/cnf.yaml" SPL_PRIVATE_CNF="$T/none.yaml" SPL_PRIVATE_WARN=0
sw() { export SPAWN_PLACE_ORDER_HERE="${1:-}"; printf 'env: {box: {intake: {per_box: {box-c: {order_here: %s}}}}}\n' "$([[ -n "${1:-}" ]] && echo true || echo false)" >"$T/cnf.yaml"; }
own() { rm -f "$T/asks/.place.wait"; run 'spl_spawn_place_tick c-001@box-c home'; run 'spl_spawn_place_tick c-001@box-c home'; }
{ box box-a 1; box box-b 1; box box-c 1; } >"$T/pick"
W1="$(row w1 1)"; printf 'After: x-1\n' >>"$T/briefs/lane-w1.md"; N1="$(row n1 1)"; P3="$(row p3 3)"; P5="$(row p5 5)"
F2="$(row f2 2 | jq -c '.writer_box = "box-b"')"; rm "$T/briefs/lane-f2.md"  # its brief is on box-b only
C3="$(row c3 3 hand-box-c-three)"; R3="$(row r3 3 x-r7-reviewer)"
sw 1
q "$W1" "$A2" "$P3"; own; is "10. a 1 waits on its After:, a 2 is pinned to box-a: the 3 starts" "p3 box-c"
q "$F2" "$P3"; own; is "10. a 2 whose brief is on another box holds nothing here" "p3 box-c"
q "$W1" "$F2" "$P3" "$P5"; HOLD10=p3 own; is "10. ... nor does a 3 its launcher held: the 5 starts" "p5 box-c"
q "$P3" "$N1" "$N2"; own; is "10. a 1 that can start goes first" "n1 box-c"
q "$P3" "$N2"; own; is "10. ... then the 2, before the 3" "n2 box-c"
q "$P3" "$C3"; own; is "10. of one priority the pinned row goes before an older one with no pin" "c3 box-c"
q "$R3" "$C3"; own; is "10. ... also before a review with no pin" "c3 box-c"
q "$P3" "$R3"; own; is "10. ... with no pin the review goes before new work" "r3 box-c"
q "$C3" "$N2"; own; is "10. a 2 with no pin goes before a pinned 3" "n2 box-c"
q "$(row c1 1 hand-box-c-one)" "$(jq -c '.class = "ci"' <<<"$P5")"; own; is "10. trunk red goes before a pinned 1" "p5 box-c"
{ box box-a 1; box box-b 1; box box-c 10; } >"$T/pick"; q "$N1" "$P3"; own; is "10. no room: nothing starts" ""
q "$N1" "$P3"; ! claim "$P3" && grep -q "ask p3 is priority 3: what can start on box-c goes first there: n1 (priority 1, claude:lane-n1) (SPL-9990)" "$T/out" &&
  pass "10. the claim refuses a 3 while a 1 waits for room here" || fail "10. claim room"
rm -f "$T/asks/.place.wait"; q "$W1" "$A2" "$F2" "$P3"; claim "$P3" && pass "10. the claim takes the 3 when no higher row can start here" || fail "10. claim free"
printf 'w1\t1\theld: waiting on x-1: not landed\n' >"$T/asks/.place.wait"; touch "$T/landed"
! claim "$P3" && pass "10. the 1 landed its After: since the tick: the claim refuses the 3" || fail "10. claim landed"
claim "$(jq -c '.state = "acked"' <<<"$P3")" && pass "10. ... a row the placer holds is not judged again" || fail "10. claim acked"
q "$N1" "$P3"; printf 'n1\t1\tits start failed on box-c 2 min ago\n' >"$T/asks/.place.wait"
claim "$P3" && pass "10. the 1 failed to start here: the claim takes the 3" || fail "10. claim failed start"
printf 'n1\t1\tno box to start claude on: x\n' >"$T/asks/.place.wait"; claim "$P3" && pass "10. no CLI for the 1 here: the claim takes the 3" || fail "10. claim cli"
rm -f "$T/asks/.place.wait"; q "$N1" "$B4"; ! claim "$B4" && pass "10. a row pinned to another box: the claim judges it as before" || fail "10. claim far"
q "$(jq -c '.filed_priority = 4' <<<"$N2")" "$P3"; claim "$P3" && pass "10. a 4 that counts as 2 by its waiting time refuses no 3 (SPL-9908)" || fail "10. claim aged"
q "$P3" "$(jq -c '.filed_priority = 4' <<<"$N2")"; { box box-c 1; } >"$T/pick"; own; is "10. ... but it goes first in the order" "n2 box-c"
sw; { box box-a 1; box box-b 1; box box-c 1; } >"$T/pick"
q "$F2" "$P3"; own; is "10. CONTROL off: the 2 holds the 3" ""
q "$P3" "$C3"; own; is "10. CONTROL off: the older 3 first" "p3 box-c"
q "$F2" "$P3"; ! claim "$P3" && pass "10. CONTROL off: the claim refuses the 3" || fail "10. claim off"

echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
