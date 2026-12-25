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
#      own agents_live is not judged; every box full -> hold; a sample with no
#      agents_live is not proven full, its BOX line says so (N1)
#   5. W1 spl_spawn_place_pin_full: both ceiling marks are full
#   6. W2 the tick: the full box is known before review_vendor, pin_hold and
#      agy_box_hold; rows that can start only here leave the line first, each
#      with its .place.wait line (b: no try spent on them; c: the gap skip
#      never sees them); spl_spawn_place_full_hold
#   7. W2a an agy row's alternative box is never the full one
#   8. W3 a review seat's retry after exit 10 or 13 names a box that is not
#      full, or holds (rc 10); a launch with no box while full is held. Each
#      launch that names a box first asks the pick once: the last look (SPL-9529)
# RED control: run it on an origin/master tree (git archive): 1..8 fail; on
# the round 1 head 8a21b66360: 4 N1, 5, 6, 7 and 8 fail.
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

stats 3 null 3; out="$(bp BOX_PICK_FULL=box-a)"
grep -q '^pick=box-b ' <<<"$out" && grep -q 'BOX box-b .*AGENTS unknown (no agents_live in its sample): the window ceiling is not judged' <<<"$out" &&
  ! grep -q 'BOX box-c .*AGENTS unknown' <<<"$out" && pass "4 N1 box-b's sample has no agents_live -> not proven full: picked, its BOX line says so" || fail "4 N1: $(tail -4 <<<"$out")"

# 5. W1: spl_spawn_place_pin_full knows both ceiling marks -------------------------
for l in "BOX box-b  load5 1  cpus 32  3%  under  band 50..75 (fleet)  AGENTS 40 >= the ceiling 40: not picked" \
  "BOX box-b  load5 1  cpus 32  3%  under  band 50..75 (fleet)  WINDOWS at the ceiling 40 on this box: not picked"; do
  out="$(place 'spl_spawn_place_pin_full box-b "$L"; echo " rc=$?"' L="$l")"
  [[ "$out" == "box box-b ${l#*(fleet)  } rc=0" ]] && pass "5 W1 pin_full: '${l#*(fleet)  }' -> full (rc 0, the reason)" || fail "5 W1 '${l#*(fleet)  }': '$out'"
done
out="$(place 'spl_spawn_place_pin_full box-b "$L"; echo " rc=$?"' L="BOX box-b  load5 1  cpus 32  3%  under  band 50..75 (fleet)  AGENTS unknown (no agents_live in its sample): the window ceiling is not judged")"
[[ "$out" == " rc=1" ]] && pass "5 CONTROL W1 pin_full: AGENTS unknown is not full (rc 1)" || fail "5 W1 unknown: '$out'"

# 6. W2: the tick knows the full box before its holds ------------------------------
# the pick for the tick: BOX lines, this box marked when BOX_PICK_FULL names it
cat >"$T/pick2" <<'STUB'
#!/usr/bin/env bash
echo "full=${BOX_PICK_FULL:-} kind=${BOX_PICK_KIND:-}" >>"$T/asked"
m=""; [ "${BOX_PICK_FULL:-}" = box-a ] && m="  WINDOWS at the ceiling 40 on this box: not picked"
[ "${BOX_PICK_KIND:-}" = codex ] && [ -n "$m" ] && { echo "pick=nokind reason=no box but box-a has a codex CLI"; exit 0; }
echo "BOX box-a  load5 1  cpus 32  3%  under  band 50..75 (fleet)$m"
echo "BOX box-b  load5 1  cpus 32  3%  under  band 50..75 (fleet)"
if [ "${BOX_PICK_FULL:-}" = box-a ]; then [ "$PICK_FULL" = none ] || echo "pick=$PICK_FULL"; else echo "pick=$PICK"; fi
STUB
chmod +x "$T/pick2"
rows6='[]'
for i in 1 2 3 4 5; do
  rows6="$(jq -c --arg i "$i" '. + [{ask_id: "a1b2c3d\($i)-0000-0000-0000-00000000000\($i)", state: "queued", priority: 3, position: ($i | tonumber), queue_len: 6, placement: "claude:hand-box-a-x\($i)"}]' <<<"$rows6")"
done
rows6="$(jq -c '. + [{ask_id: "f1f1f1f1-0000-0000-0000-000000000006", state: "queued", priority: 3, position: 6, queue_len: 6, placement: "claude:c003-free"}]' <<<"$rows6")"
printf '%s' "$rows6" >"$T/rows6.json"
tick='pt() { local n="$1"; shift; for f in "$@"; do eval "$f() { echo \"$f \${SPAWN_PLACE_FULL_HERE:-none}\" >>\"\$T/order\"; printf \"%s\" \"\${$n}\"; }"; done; }
  pt 1 spl_spawn_place_after_hold spl_spawn_place_paused_hold spl_spawn_place_work_window_hold spl_spawn_place_home_hold spl_spawn_place_review_vendor spl_spawn_place_agy_hold \
    spl_spawn_place_away_hold spl_spawn_place_agy_box_hold spl_spawn_place_dark_hold spl_spawn_place_line
  pt 2 spl_spawn_place_p1_hold spl_spawn_place_tier_line spl_spawn_place_p1_pass_line
  spl_ww_state() { :; }; spl_spawn_group_feed() { :; }; spl_spawn_q_rows() { cat "$T/rows6.json"; }; spl_spawn_brief_fetch() { :; }
  spl_spawn_brief_missing_warn() { :; }; spl_spawn_place_replied_close() { return 1; }; spl_spawn_place_stalled() { return 1; }
  spl_spawn_q_p1_r() { SPL_SPAWN_P1_EXEMPT=""; }; spl_spawn_place_barrier() { :; }; spl_spawn_place_p1_stuck_ids() { :; }; spl_spawn_place_prio_exempt() { :; }
  spl_spawn_place_supply() { :; }; spl_spawn_place_mark() { jq -c "[.[] | . + {_l: true, _h: false}]" <<<"$1"; }
  spl_spawn_place_seat_alarm() { :; }; spl_spawn_after_alarm() { :; }; spl_spawn_place_dark_alarm() { :; }; spl_spawn_place_band_sample() { :; }
  spl_spawn_place_seats() { echo "[]"; }; spl_spawn_place_band() { printf "%s" "$1"; }
  spl_spawn_place_seat_take() { return 1; }; spl_spawn_place_preempt_take() { return 1; }
  spl_spawn_place_gap_skip() { echo "GAPSKIP head=$(jq -r .ask_id[0:8] <<<"$1") lead=$(jq -r "[.[].ask_id[0:8]] | join(\",\")" <<<"$2")"; return 1; }
  spl_spawn_place_take() { echo "TAKE $(jq -r "\"\(.ask_id[0:8]) \(._b // \"-\")\"" <<<"$2")"; [[ "$(jq -r .placement <<<"$2")" != *hand-box-a-* ]] || return 10; }
  spl_spawn_place_tick c-001@box-a'
: >"$T/order"; rm -f "$A/.place.wait"
out="$(WINDOWS=40 place "$tick" SPAWN_PLACE_PICK_CMD="$T/pick2" SPAWN_PLACE_BOXES="box-a box-b" PICK="box-a reason=idle")"
o="$(awk '$1 ~ /review_vendor|agy_box_hold/ { print $1 "=" $2 }' "$T/order" | paste -sd' ')"
[[ "$o" == "spl_spawn_place_review_vendor=box-a spl_spawn_place_agy_box_hold=box-a" ]] &&
  pass "6 W2 the full box is known to review_vendor and agy_box_hold (and pin_hold, between them)" || fail "6 W2 order: '$o'"
[[ "$(grep -c '^TAKE' <<<"$out")" == 1 ]] && grep -q '^TAKE f1f1f1f1 box-b$' <<<"$out" &&
  pass "6 W2b five rows pinned to the full box leave the line first: the free row is taken, on box-b, at the first try" || fail "6 W2b: $(grep -E 'TAKE|hold' <<<"$out" | tr '\n' '|')"
[[ "$(grep -c 'pinned to box-a: box box-a WINDOWS at the ceiling 40 on this box: not picked' "$A/.place.wait" 2>/dev/null)" == 5 ]] &&
  pass "6 W2b each of the five has its .place.wait reason" || fail "6 W2b wait: $(cut -f1,3 "$A/.place.wait" 2>/dev/null | tr '\n' '|')"
rm -f "$A/.place.wait"
out="$(WINDOWS=40 place "spl_spawn_place_gap_hold() { printf 'the last placement started under 3 min ago'; }; $tick" SPAWN_PLACE_PICK_CMD="$T/pick2" SPAWN_PLACE_BOXES="box-a box-b" PICK="box-a reason=idle")"
grep -q '^GAPSKIP head=f1f1f1f1 lead=f1f1f1f1$' <<<"$out" && pass "6 W2c in the gap, the gap skip sees no row pinned to the full box" || fail "6 W2c: $(grep -E 'GAPSKIP|hold' <<<"$out" | tr '\n' '|')"
out="$(WINDOWS=39 place "$tick" SPAWN_PLACE_PICK_CMD="$T/pick2" SPAWN_PLACE_BOXES="box-a box-b" PICK="box-a reason=idle")"
grep -q '^TAKE a1b2c3d1 -$' <<<"$out" && pass "6 CONTROL W2 39 windows: the pinned head is taken as before" || fail "6 39: $(grep TAKE <<<"$out" | tr '\n' '|')"
fh='spl_spawn_place_seats() { echo "[]"; }; spl_spawn_place_full_hold "$R" 2>/dev/null | jq -c "[.[] | {a: .ask_id[0:8], b: (._b // \"-\")}]"'
out="$(place "$fh" R="$(jq -c '[.[] | . + {_l: true}] | .[0]._b = "box-a" | .[1].placement = "claude:c003-y" | .[2].placement = "grok:c003-z"' <<<"$rows6")" \
  SPAWN_PLACE_FULL_HERE=box-a SPAWN_PLACE_PICK_CMD="$T/pick2" SPAWN_PLACE_BOXES="box-a box-b" PICK_FULL=box-b)"
[[ "$out" == '[{"a":"a1b2c3d2","b":"box-b"},{"a":"a1b2c3d3","b":"box-b"},{"a":"f1f1f1f1","b":"box-b"}]' ]] &&
  pass "6 W2 full_hold: held here (_b) and pinned here (x2) leave the line; the unpinned rows, any vendor, carry box-b" || fail "6 full_hold: '$out'"
out="$(place "$fh" R="$(jq -c '[.[] | . + {_l: true}] | .[5:] | .[0].placement = "codex:c003-free"' <<<"$rows6")" SPAWN_PLACE_FULL_HERE=box-a SPAWN_PLACE_PICK_CMD="$T/pick2")"
[[ "$out" == '[]' ]] && grep -q 'this box is full: box-a is at its agent window ceiling 40 and the load pick with this box left out says nokind' "$A/.place.wait" &&
  pass "6 W2 full_hold: a vendor no other box takes leaves the line, its reason in .place.wait" || fail "6 full_hold nokind: '$out'"
rm -f "$A/.place.wait"
out="$(place "$fh" R="$(jq -c '[.[] | . + {_l: true}]' <<<"$rows6")" SPAWN_PLACE_FULL_HERE=box-a SPAWN_PLACE_PICK_CMD="$T/pick2" PICK_FULL="box-a reason=x")"
[[ "$(jq length <<<"$out")" == 6 && ! -s "$A/.place.wait" ]] &&
  pass "6 CONTROL full_hold: no other box has room -> the rows as they are, the window hold holds the line as before" || fail "6 full_hold no other: '$out'"
out="$(place "$fh" R="$(jq -c '[.[] | . + {_l: true}] | .[5:]' <<<"$rows6")" SPAWN_PLACE_PICK_CMD="$T/pick2")"
[[ "$out" == '[{"a":"f1f1f1f1","b":"-"}]' && -z "$(asked)" ]] && pass "6 CONTROL full_hold: not full -> the rows as they are, no pick" || fail "6 full_hold not full: '$out'"

# 7. W2a: an agy row on a full box -------------------------------------------------
st=$'box-a\tin\t\nbox-b\tin\t\nbox-c\tout\tagy on box-c is at its quota limit until x'
out="$(place 'spl_spawn_place_agy_target "$ST" "" "$P"; echo "rc=$?"' ST="$st" SPAWN_PLACE_FULL_HERE=box-a \
  P=$'BOX box-a  load5 1  cpus 32  3%  under  band 50..75 (fleet)  WINDOWS at the ceiling 40 on this box: not picked\nBOX box-b  load5 1  cpus 32  3%  under  band 50..75 (fleet)\npick=box-c reason=idle')"
[[ "$out" == $'box-b\tagy on box-c is at its quota limit until x\nrc=0' ]] && pass "7 W2a agy target out, this box full -> box-b, never this box" || fail "7 W2a: '$out'"
out="$(place 'spl_spawn_place_agy_target "$ST" "" "$P"; echo "rc=$?"' ST="$st" P=$'BOX box-a  load5 1  cpus 32  3%  under  band 50..75 (fleet)\npick=box-c reason=idle')"
[[ "$out" == $'box-a\tagy on box-c is at its quota limit until x\nrc=0' ]] && pass "7 CONTROL W2a not full -> this box first, as before" || fail "7 not full: '$out'"

# 8. W3: a review seat's retry on a full box ---------------------------------------
echo "# Lane brief: review" >"$T/briefs/c003-x-reviewer.md"
cat >"$T/launch" <<'STUB'
#!/usr/bin/env bash
echo "LAUNCH $1 box=[${SPAWN_BOX:-}]" >>"$T/asked"
if [ "$1" = claude ]; then
  if [ "$RC" = 10 ]; then echo "spawn-window: HOLD x: waiting: claude weekly 95% >= 90% on every box: queue the lane, spawn nothing" >&2; exit 10; fi
  echo "spawn-window: REFUSED x: no box has the claude CLI; nothing was spawned" >&2; exit 13
fi
echo "g-123@box-b %9"
STUB
chmod +x "$T/launch"
lr='spl_spawn_place_seats() { echo "[]"; }; spl_spawn_place_ask_topic() { :; }; spl_spawn_place_asker() { echo x; }; spl_spawn_q_op() { echo "QUEUE $1" >>"$T/asked"; }
  spl_spawn_place_review_any() { return 0; }; spl_spawn_place_review_pick() { echo grok; }; spl_spawn_place_review_precedence() { echo "claude grok"; }
  spl_spawn_place_gap_arm() { :; }; spl_spawn_placed_close() { :; }; spl_review_notify_placed() { :; }; spl_spawn_after_launched() { :; }; spl_spawn_place_dark_clear() { :; }
  spl_spawn_place_launch c-001@box-a "$R" claude c003-x-reviewer "$T/briefs/c003-x-reviewer.md" box-b; echo "rc=$?"'
rrow="$(jq -c '.placement = "claude:c003-x-reviewer"' <<<"$row")"
for rc in 10 13; do
  out="$(place "$lr" R="$rrow" RC="$rc" SPAWN_PLACE_LAUNCH_CMD="$T/launch" SPAWN_PLACE_FULL_HERE=box-a PICK_FULL="box-b reason=idle")"
  [[ "$(asked)" == "full=box-a kind=claude|LAUNCH claude box=[box-b]|full=box-a kind=grok|full=box-a kind=grok|LAUNCH grok box=[box-b]" ]] && grep -q '^rc=0$' <<<"$out" &&
    pass "8 W3 exit $rc: the retry as grok names box-b, the pick without this full box" || fail "8 W3 $rc: asked '$(asked)' $(tail -2 <<<"$out" | tr '\n' '|')"
  out="$(place "$lr" R="$rrow" RC="$rc" SPAWN_PLACE_LAUNCH_CMD="$T/launch" SPAWN_PLACE_FULL_HERE=box-a PICK_FULL="box-a reason=x")"
  [[ "$(asked)" == "full=box-a kind=claude|LAUNCH claude box=[box-b]|full=box-a kind=grok|QUEUE queue" ]] && grep -q '^rc=10$' <<<"$out" && grep -q 'grok has no box but box-a, which is at its agent window ceiling: held (SPL-9352)' <<<"$out" &&
    pass "8 W3 exit $rc: no other box for grok -> held (rc 10), no launch with no box" || fail "8 W3 $rc held: asked '$(asked)' $(tail -3 <<<"$out" | tr '\n' '|')"
done
out="$(place "$lr" R="$rrow" RC=10 SPAWN_PLACE_LAUNCH_CMD="$T/launch")"
[[ "$(asked)" == "full= kind=claude|LAUNCH claude box=[box-b]|LAUNCH grok box=[]" ]] && pass "8 CONTROL W3 not full: the retry as before, the launcher picks" || fail "8 not full: asked '$(asked)'"
out="$(place 'spl_spawn_place_seats() { echo "[]"; }; spl_spawn_q_op() { echo "QUEUE $1" >>"$T/asked"; }
  spl_spawn_place_launch c-001@box-a "$R" claude c003-x x.md ""; echo "rc=$?"' R="$row" SPAWN_PLACE_LAUNCH_CMD="$T/launch" SPAWN_PLACE_FULL_HERE=box-a)"
[[ "$(asked)" == "QUEUE queue" ]] && grep -q '^rc=10$' <<<"$out" && pass "8 W3 the last guard: a launch with no box while this box is full -> held, nothing launched" || fail "8 guard: asked '$(asked)' $(tail -2 <<<"$out" | tr '\n' '|')"

echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
