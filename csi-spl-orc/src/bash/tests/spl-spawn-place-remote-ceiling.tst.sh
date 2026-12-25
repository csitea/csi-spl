#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9352 (owner HUM-10, 2026-12-18: "each box should be to the max"):
#          the agent window ceiling holds only the box it counts. A full window
#          count on this box no longer stops rows another box can take.
#   1. spl_spawn_place_no_room: 40 windows here, the pick without this box
#      (BOX_PICK_FULL) names box-b -> room; it names this box, holds, says
#      nokind or nothing -> the window hold as before; a home placer -> the
#      window hold; 39 windows -> the pick is asked without BOX_PICK_FULL
#   2. spl_spawn_place_full_box: not full -> no box; full -> the pick's other
#      box, a hold box (_b) or a pin of another box; this box by pin, by _b or
#      by the pick, or no box -> held
#   3. spl_spawn_place_take: full here -> the launch goes to box-b (SPAWN_BOX),
#      a row pinned here waits (10) before any ack; not full -> as before
#   4. do_spl_box_pick: BOX_PICK_FULL keeps this box out; another box whose
#      sample's agents_live is at SPOOL_AGENT_CEILING is kept out, this box's
#      own agents_live is not judged; every box full -> hold
# RED control: run it on an origin/master tree (git archive): 1, 2, 3 and 4 fail.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
for b in jq yq; do command -v "$b" >/dev/null || { echo "FAIL: $b is required"; exit 1; }; done
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
export SPOOL_TEST=1
A="$T/asks"; mkdir -p "$A" "$T/spool" "$T/briefs" "$T/bin"
# the load pick: PICK, or PICK_FULL when a full box is left out; logs what it was asked
cat >"$T/pick" <<'STUB'
#!/usr/bin/env bash
echo "full=${BOX_PICK_FULL:-} kind=${BOX_PICK_KIND:-}" >>"$T/asked"
if [ -n "${BOX_PICK_FULL:-}" ]; then [ "$PICK_FULL" = none ] || echo "pick=$PICK_FULL"; else echo "pick=$PICK"; fi
STUB
chmod +x "$T/pick"

# place CODE [env...]: CODE run with the real placer functions, the pick stubbed
place() {
  local code="$1"; shift; : >"$T/asked"
  env SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$A" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" T="$T" ASKS_BOX=box-a LANE_BOX=box-a \
    SPAWN_PLACE_BRIEF_DIR="$T/briefs" SPAWN_PLACE_WINDOWS_CMD="echo ${WINDOWS:-12}" PICK="${PICK:-box-b reason=idle}" \
    PICK_FULL="${PICK_FULL:-box-b reason=idle}" SPAWN_PLACE_PICK_CMD="$T/pick" "$@" bash -c '
    do_log() { printf "%s\n" "$*"; }
    source "$1/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
    source "$1/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    source "$1/src/bash/run/spl-spawn-queue.func.sh"
    source "$1/src/bash/run/spl-spawn-place.func.sh"
    spl_spawn_place_gap_hold() { return 1; }
    eval "$2"' _ "$PROJ_ROOT" "$code" 2>&1
}
asked() { paste -sd'|' "$T/asked"; }
row='{"ask_id":"a1b2c3d4-0000-0000-0000-000000000001","state":"queued","priority":3,"placement":"claude:c003-x"}'

# 1. no_room ---------------------------------------------------------------------
out="$(WINDOWS=40 place 'spl_spawn_place_no_room && echo HOLD || echo "ROOM $SPAWN_PLACE_ROOM"')"
[[ "$out" == "ROOM windows 40/40, this box full, load pick box-b reason=idle" && "$(asked)" == "full=box-a kind=" ]] &&
  pass "1 40 windows here, the pick without this box names box-b -> room" || fail "1 full, box-b: '$out' asked '$(asked)'"
for p in "box-a reason=idle" "hold reason=every box full" "nokind reason=x" none; do
  out="$(WINDOWS=40 PICK_FULL="$p" place 'spl_spawn_place_no_room && echo " HOLD" || echo ROOM')"
  [[ "$out" == "agent windows 40 >= the ceiling 40 HOLD" ]] && pass "1 CONTROL 40 windows here, the pick names '$p' (none: no pick line) -> the window hold" ||
    fail "1 full, '$p': '$out'"
done
out="$(WINDOWS=40 place 'spl_spawn_place_no_room && echo " HOLD" || echo ROOM' SPAWN_PLACE_ONLY_BOX=box-a)"
[[ "$out" == "agent windows 40 >= the ceiling 40 HOLD" && -z "$(asked)" ]] && pass "1 CONTROL a home placer, 40 windows -> the window hold, no pick" || fail "1 home: '$out' asked '$(asked)'"
out="$(WINDOWS=39 place 'spl_spawn_place_no_room && echo HOLD || echo "ROOM $SPAWN_PLACE_ROOM"')"
[[ "$out" == "ROOM windows 39/40, load pick box-b reason=idle" && "$(asked)" == "full= kind=" ]] && pass "1 39 windows -> room, the pick asked as before" || fail "1 39: '$out' asked '$(asked)'"
out="$(WINDOWS=40 place 'SPAWN_PLACE_FULL_HERE="$(spl_spawn_place_full_here)"; echo "[$SPAWN_PLACE_FULL_HERE]"')$(WINDOWS=39 place 'echo "[$(spl_spawn_place_full_here)]"')"
[[ "$out" == "[box-a][]" ]] && pass "1 spl_spawn_place_full_here: 40 -> box-a, 39 -> nothing" || fail "1 full_here: '$out'"

# 2. full_box --------------------------------------------------------------------
fb() { place 'spl_spawn_place_full_box "$R"; echo "$?[$REPLY]"' R="$1" "${@:2}"; }
[[ "$(fb "$row")" == "0[]" && -z "$(asked)" ]] && pass "2 not full -> no box, no pick" || fail "2 not full: '$(fb "$row")'"
[[ "$(fb "$row" SPAWN_PLACE_FULL_HERE=box-a)" == "0[box-b]" && "$(asked)" == "full=box-a kind=claude" ]] && pass "2 full -> the pick for its vendor without this box: box-b" || fail "2 full: '$(fb "$row" SPAWN_PLACE_FULL_HERE=box-a)' asked '$(asked)'"
[[ "$(fb "$(jq -c '._b = "box-c"' <<<"$row")" SPAWN_PLACE_FULL_HERE=box-a)" == "0[box-c]" ]] && pass "2 full, a hold box box-c -> box-c" || fail "2 _b"
[[ "$(fb "$(jq -c '.placement = "claude:hand-box-c-x"' <<<"$row")" SPAWN_PLACE_FULL_HERE=box-a SPAWN_PLACE_BOXES=box-c)" == "0[box-c]" ]] && pass "2 full, pinned to box-c -> box-c" || fail "2 pin c"
[[ "$(fb "$(jq -c '.placement = "claude:hand-box-a-x"' <<<"$row")" SPAWN_PLACE_FULL_HERE=box-a SPAWN_PLACE_BOXES="box-a box-c")" == "1[]" ]] && pass "2 full, pinned here -> held" || fail "2 pin here"
[[ "$(fb "$(jq -c '._b = "box-a"' <<<"$row")" SPAWN_PLACE_FULL_HERE=box-a)" == "1[]" ]] && pass "2 full, its hold box is this one -> held" || fail "2 _b here"
[[ "$(fb "$row" SPAWN_PLACE_FULL_HERE=box-a PICK_FULL="hold reason=x")" == "1[]" ]] && pass "2 full, the pick holds -> held" || fail "2 pick hold"
[[ "$(fb "$row" SPAWN_PLACE_FULL_HERE=box-a PICK_FULL="box-a reason=x")" == "1[]" ]] && pass "2 full, the pick names this box -> held" || fail "2 pick here"

# 3. take ------------------------------------------------------------------------
echo "# brief" >"$T/briefs/c003-x.md"
take='spl_spawn_place_drop_archived() { return 1; }; spl_spawn_place_paused_hold() { printf "%s" "$1"; }
  spl_spawn_q_issue_reuse() { :; }; spl_spawn_place_epic_closed() { :; }; spl_spawn_place_origin_closed() { :; }; spl_spawn_place_no_links() { :; }
  spl_spawn_place_unclaimed() { echo ACKED >>"$T/asked"; }; spl_spawn_q_op() { :; }; spl_spawn_place_still_ours() { :; }
  spl_spawn_place_vendor() { echo claude; }; spl_spawn_place_category() { :; }
  spl_spawn_place_launch() { echo "LAUNCH box=[$6]"; }
  spl_spawn_place_take c-001@box-a "$R"; echo "rc=$?"'
out="$(place "$take" R="$row" SPAWN_PLACE_FULL_HERE=box-a)"
grep -q '^LAUNCH box=\[box-b\]$' <<<"$out" && pass "3 full here -> the launch goes to box-b" || fail "3 full: $out"
out="$(place "$take" R="$(jq -c '.placement = "claude:hand-box-a-x"' <<<"$row")" SPAWN_PLACE_FULL_HERE=box-a SPAWN_PLACE_BOXES="box-a box-c")"
grep -q '^rc=10$' <<<"$out" && ! grep -q LAUNCH <<<"$out" && ! grep -q ACKED "$T/asked" && grep -q "box-a is at its agent window ceiling and no other box takes this row (SPL-9352)" <<<"$out" &&
  pass "3 full here, a row pinned here -> 10 before the ack, nothing launched" || fail "3 pinned here: $out"
out="$(place "$take" R="$row")"
grep -q '^LAUNCH box=\[\]$' <<<"$out" && pass "3 CONTROL not full -> the launch as before (the launcher picks)" || fail "3 not full: $out"

# 4. do_spl_box_pick -------------------------------------------------------------
cat >"$T/bin/hub" <<'STUB'
#!/usr/bin/env bash
case "$1" in fleet-load) cat "$T/target.json" ;; box-stats) cat "$T/stats.json" ;; box-beat) echo '{"rows":[]}' ;; lane) echo '{"lanes":[]}' ;; esac
STUB
chmod +x "$T/bin/hub"
echo '{"low":50,"high":75,"box_order":["box-a","box-b","box-c"],"boxes":{},"source":"hub"}' >"$T/target.json"
printf 'env:\n  box:\n    fleet_load:\n      box_order: [box-a, box-b, box-c]\n' >"$T/cnf.yaml"
stats() {  # AGENTS_A AGENTS_B AGENTS_C: all idle, 32 cores
  jq -nc --argjson a "$1" --argjson b "$2" --argjson c "$3" '{rows: [["box-a", $a], ["box-b", $b], ["box-c", $c]]
    | map({box: .[0], at: "2026-12-25T10:00:00Z", load5: 1, cpus: 32, mem_avail_kb: 60000000, disks: [], agents_live: .[1]}), hours: []}' >"$T/stats.json"
}
bp() {
  env T="$T" SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=box-a LANE_BOX=box-a LANE_FLEET=main LANE_HUB_CMD="$T/bin/hub" BOX_PICK_CNF="$T/cnf.yaml" \
    SPL_PRIVATE_CNF="$T/none.yaml" SPL_PRIVATE_WARN=0 LOGIN_STATE_DIR="$T/login" LANE_CI_CMD="echo 0" LANE_QUOTA_CMD="echo" \
    PROJ_PATH=/x/csi-spl-orc APP_PATH=/x "$@" bash -c '
    do_log() { echo "$*"; }; do_require_bin() { command -v "$1" >/dev/null; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-box-pick.func.sh"; do_spl_box_pick' 2>&1
}
stats 45 3 3; out="$(bp)"
grep -q '^pick=box-a ' <<<"$out" && pass "4 CONTROL this box's own agents_live (45) is not judged: picked" || fail "4 here: $(tail -3 <<<"$out")"
out="$(bp BOX_PICK_FULL=box-a)"
grep -q '^pick=box-b ' <<<"$out" && grep -q 'BOX box-a .*WINDOWS at the ceiling 40 on this box: not picked' <<<"$out" && pass "4 BOX_PICK_FULL=box-a -> box-b" || fail "4 full: $(tail -4 <<<"$out")"
stats 3 40 3; out="$(bp BOX_PICK_FULL=box-a)"
grep -q '^pick=box-c ' <<<"$out" && grep -q 'BOX box-b .*AGENTS 40 >= the ceiling 40: not picked' <<<"$out" && pass "4 box-b's sample at 40 agents -> box-c" || fail "4 b full: $(tail -4 <<<"$out")"
stats 3 39 3; out="$(bp BOX_PICK_FULL=box-a)"
grep -q '^pick=box-b ' <<<"$out" && pass "4 CONTROL box-b at 39 agents -> box-b" || fail "4 b 39: $(tail -4 <<<"$out")"
stats 3 41 50; out="$(bp BOX_PICK_FULL=box-a BOX_PICK_REVIEW_SEAT=1)"
grep -q '^pick=hold ' <<<"$out" && pass "4 every box at its ceiling -> hold, a review seat too" || fail "4 all full: $(tail -4 <<<"$out")"
stats 3 12 3; out="$(bp BOX_PICK_FULL=box-a SPOOL_AGENT_CEILING=12)"
grep -q '^pick=box-c ' <<<"$out" && pass "4 SPOOL_AGENT_CEILING=12: box-b at 12 -> box-c" || fail "4 ceil env: $(tail -4 <<<"$out")"

echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
