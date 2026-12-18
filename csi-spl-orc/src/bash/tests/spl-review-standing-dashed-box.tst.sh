#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8419 (spec 206 F12, SPL-8329): a box tag with a dash
#          (box-with-dash, as on a real box) gets a standing reviewer seat.
#          Every place that tests a standing-seat box or slug took
#          [A-Za-z0-9._]+ only, so `up` refused the box and the placer never
#          saw its seat. The REAL placer and review-standing helpers are
#          sourced; no hub, no network, its own SPOOL_ROOT.
#   1. `up` (DRY_RUN=1) takes a dashed box and plans
#      hand-<box>-review-standing; a box with '/', a space, or empty is
#      still refused
#   2. the hub-seat select (spl_review_standing_hub_seats) lists a live lane
#      on branch <id>-hand-<dashed box>-review-standing; a branch with '/'
#      in the box is not a seat
#   3. the placer's review-seat tests (spl_spawn_place_seat_slug,
#      spl_spawn_place_review_seat and the jq select of
#      spl_spawn_place_seats) match hand-<dashed box>-review-standing, and
#      refuse '/' and a space in the box
#   4. a seat launched from hand-<dashed box>-review-standing joins the conf
#      (the hand-<box>- cut stopped at the box's first dash, so the rest,
#      "with-dash-review-standing", was no standing slug); a dashed box's
#      other slug does not join
#   REVIEW_STANDING_FUNC / SPAWN_PLACE_FUNC point the test at other copies of
#   the libraries: the red control runs it against the code before SPL-8419.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset AGENT_ID REVIEW_STANDING REVIEW_PAIR REVIEW_STANDING_HUB_SEATS
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
RUN="$PROJ_ROOT/src/bash/run"
BOX=box-with-dash
export PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$T/spool" APP_PATH="$T/nocnf" ASKS_BOX="$BOX" SPAWN_PLACE_BOXES="$BOX,boxa"
export REVIEW_STANDING_CNF="$T/none.yaml"
do_log() { echo "$*" >&2; }
# shellcheck source=../features/spawn-agents/lib/spool-env.inc.sh
source "$PROJ_ROOT/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
# shellcheck source=../features/spawn-agents/lib/spool-asks.inc.sh
source "$PROJ_ROOT/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
# shellcheck source=../run/spl-spawn-enqueue.func.sh
source "$RUN/spl-spawn-enqueue.func.sh"
# shellcheck source=../run/spl-spawn-place.func.sh
source "${SPAWN_PLACE_FUNC:-$RUN/spl-spawn-place.func.sh}"
# shellcheck source=../run/spl-spawn-after.func.sh
source "$RUN/spl-spawn-after.func.sh"
# shellcheck source=../run/spl-review-standing.func.sh
source "${REVIEW_STANDING_FUNC:-$RUN/spl-review-standing.func.sh}"
D="$SPOOL_ROOT/dispatch"; mkdir -p "$D/briefs"
TOPIC=feb11733-ec39-490e-a4eb-5ad415c24658

# --- 1. up: a dashed box is taken, '/', a space and empty are not ----------------
out="$(REVIEW_STANDING_CMD=up REVIEW_STANDING_BOX="$BOX" REVIEW_STANDING_TOPIC=$TOPIC AGENT_ID=c-002 DRY_RUN=1 do_spl_review_standing 2>&1)"; rc=$?
(( rc == 0 )) && [[ "$out" == *"PLAN would write"*"hand-$BOX-review-standing.md and queue claude:hand-$BOX-review-standing from c-002"* ]] &&
  pass "1 up DRY_RUN=1 with box $BOX plans hand-$BOX-review-standing" || fail "1 up $BOX (rc $rc): $out"
for bad in 'box/x' 'box x' ''; do
  out="$(REVIEW_STANDING_CMD=up REVIEW_STANDING_BOX="$bad" REVIEW_STANDING_TOPIC=$TOPIC AGENT_ID=c-002 DRY_RUN=1 do_spl_review_standing 2>&1)"; rc=$?
  (( rc != 0 )) && grep -q 'FATAL up needs REVIEW_STANDING_BOX' <<<"$out" && [[ "$out" != *"PLAN would"* ]] &&
    pass "1 up refuses box '$bad'" || fail "1 up box '$bad' (rc $rc): $out"
done

# --- 2. the hub-seat select -----------------------------------------------------------
printf '%s\n' '{"lanes":[' \
  '{"agent_id":"c-372","agent_box":"'"$BOX"'","state":"live","branch":"c-372-hand-'"$BOX"'-review-standing"},' \
  '{"agent_id":"c-373","agent_box":"'"$BOX"'","state":"live","branch":"c-373-hand-box/x-review-standing"},' \
  '{"agent_id":"c-374","agent_box":"'"$BOX"'","state":"live","branch":"c-374-hand-box x-review-standing"}]}' >"$T/lanes.json"
out="$(unset REVIEW_STANDING_HUB_SEATS; REVIEW_STANDING_LANES_CMD="cat $T/lanes.json" spl_review_standing_hub_seats 2>&1)"
[[ "$out" == "c-372@$BOX claude" ]] &&
  pass "2 the hub-seat select lists c-372 on branch c-372-hand-$BOX-review-standing, not a box with '/' or a space" ||
  fail "2 hub seats: $out"

# --- 3. the placer's review-seat tests ------------------------------------------------------
ok=1
spl_spawn_place_seat_slug "claude:hand-$BOX-review-standing" || { ok=0; echo "  seat_slug refused hand-$BOX-review-standing"; }
spl_spawn_place_review_seat "$D/briefs/hand-$BOX-review-standing.md" specs_and_docs || { ok=0; echo "  review_seat refused hand-$BOX-review-standing"; }
for bad in 'hand-box/x-review-standing' 'hand-box x-review-standing'; do
  spl_spawn_place_seat_slug "claude:$bad" && { ok=0; echo "  seat_slug took '$bad'"; }
  spl_spawn_place_review_seat "$D/briefs/$bad.md" specs_and_docs && { ok=0; echo "  review_seat took '$bad'"; }
done
(( ok )) && pass "3 seat_slug and review_seat take hand-$BOX-review-standing, refuse '/' and a space in the box" ||
  fail "3 placer review-seat tests"
A1=11111111-2222-5333-a444-555555555551 A2=11111111-2222-5333-a444-555555555552 A3=11111111-2222-5333-a444-555555555553
asks="$(spool_asks_dir)"
printf 'x\t%s\t%s\n' "$A1" "$SPL_SPAWN_REVIEW_SEAT_GO" "$A2" "$SPL_SPAWN_REVIEW_SEAT_GO" "$A3" "$SPL_SPAWN_REVIEW_SEAT_GO" >"$asks/bypass.tsv"
rows='[{"ask_id":"'"$A1"'","state":"queued","position":1,"placement":"claude:hand-'"$BOX"'-review-standing"},
{"ask_id":"'"$A2"'","state":"queued","position":2,"placement":"claude:hand-box/x-review-standing"},
{"ask_id":"'"$A3"'","state":"queued","position":3,"placement":"claude:hand-box x-review-standing"}]'
out="$(spl_spawn_place_seats "$rows" | jq -r '[.[].ask_id] | join(",")')"
[[ "$out" == "$A1" ]] &&
  pass "3 the placer's seat select (jq) keeps the bypassed hand-$BOX-review-standing row only" || fail "3 seats select: $out"

# --- 4. a launched seat joins the conf ------------------------------------------------------
rm -f "$D/review-standing.conf"
DRY_RUN=0 spl_spawn_after_standing "hand-$BOX-review-standing" "c-372@$BOX" 2>/dev/null
spl_spawn_after_launched "hand-$BOX-x-reviewer" "c-375@$BOX" "" 2>/dev/null
DRY_RUN=0 spl_spawn_after_standing "hand-$BOX-audit" "c-376@$BOX" 2>/dev/null
[[ "$(cat "$D/review-standing.conf" 2>/dev/null)" == "c-372@$BOX claude" ]] &&
  pass "4 a seat launched from hand-$BOX-review-standing joins the conf; the box's other slugs do not" ||
  fail "4 conf: $(cat "$D/review-standing.conf" 2>/dev/null)"

(( fails == 0 )) || { echo "FAILED: $fails"; exit 1; }
echo "OK: all passed"
