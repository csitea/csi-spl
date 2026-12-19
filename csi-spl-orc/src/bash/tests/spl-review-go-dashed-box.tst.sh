#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8603 (spec 206 F12, after SPL-8419): do_spl_review_go cut a
#          hand-<box>- placement prefix with [A-Za-z0-9._]+, so a box tag with
#          a dash (fixture box-with-dash, as on a real box) was cut at its
#          first dash: box "box", slug "with-dash-<slug>". The box is now the
#          placer's known box, longest first (spl_spawn_place_pin_r). The REAL
#          review-go and placer libraries are sourced; no hub, no network,
#          its own SPOOL_ROOT.
#   1. _spl_review_go_bare: hand-<dashed box>-<slug> -> <slug>; a known and an
#      unknown non-dashed box -> <slug> as before; an unknown dashed box keeps
#      the old cut (not invented); no prefix -> unchanged
#   2. _spl_review_go_slug_brief: the only brief hand-<dashed box>-<slug>.md
#      is <slug>'s; it is not with-dash-<slug>'s (that was a false hit)
#   3. _spl_review_go_siblings: a sibling seat placed as
#      hand-<dashed box>-<slug>, logged WAIT as <slug> (the window title),
#      has answered -> nothing waits; one with no WAIT line still waits;
#      a non-dashed box the same
#   4. _spl_review_go_never_placed: a declined ask placed
#      agy:hand-<dashed box>-<slug> -> unplaced; a non-dashed box the same;
#      an open one -> rc 1
#   REVIEW_GO_FUNC points the test at another copy of the library: the red
#   control runs it against the code before SPL-8603.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
RUN="$PROJ_ROOT/src/bash/run"
BOX=box-with-dash
SHA=0123456789abcdef0123456789abcdef01234567
export PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$T/spool" APP_PATH="$T/nocnf" SPAWN_PLACE_BOXES="$BOX,boxa"
unset LEASE_MACHINE SPOOL_DESK_BOX
do_log() { echo "$*" >&2; }
# shellcheck source=../run/spl-review-go.func.sh
source "${REVIEW_GO_FUNC:-$RUN/spl-review-go.func.sh}"
D="$SPOOL_ROOT/dispatch/briefs"; mkdir -p "$D"

# --- 1. the hand-<box>- cut ---------------------------------------------------------
for c in "hand-$BOX-c002-x-reviewer|c002-x-reviewer" "hand-boxa-c002-x-reviewer|c002-x-reviewer" \
  "hand-boxq-c002-x-reviewer|c002-x-reviewer" "hand-unk-dash-c002-x|dash-c002-x" "c002-x-reviewer|c002-x-reviewer"; do
  out="$(_spl_review_go_bare "${c%%|*}")"
  [[ "$out" == "${c#*|}" ]] && pass "1 bare ${c%%|*} -> ${c#*|}" || fail "1 bare ${c%%|*} -> '$out', want ${c#*|}"
done

# --- 2. the hand-placed brief of a slug ------------------------------------------------
printf 'x\n' >"$D/hand-$BOX-c002-x-grok-reviewer.md"
out="$(_spl_review_go_slug_brief c002-x-grok-reviewer)"
[[ "$out" == "$D/hand-$BOX-c002-x-grok-reviewer.md" ]] && pass "2 the only hand-$BOX-<slug>.md is <slug>'s brief" ||
  fail "2 slug_brief c002-x-grok-reviewer -> $out"
out="$(_spl_review_go_slug_brief with-dash-c002-x-grok-reviewer)"
[[ "$out" == "$D/with-dash-c002-x-grok-reviewer.md" ]] && pass "2 hand-$BOX-<slug>.md is not with-dash-<slug>'s brief" ||
  fail "2 slug_brief with-dash-c002-x-grok-reviewer -> $out"
rm -f "$D"/*.md

# --- 3. a sibling seat on a dashed box ---------------------------------------------------
_spl_review_go_slug() { echo c002-x-grok-reviewer; }
_spl_review_go_row() { printf 'c-222\tx\n'; }
_spl_review_go_gone() { return 1; }
LOG="$T/automation.log"
sib() {  # BOX: an own brief and a sibling hand-<BOX>- brief, both naming the sha
  rm -f "$D"/*.md
  printf 'own %s\n' "${SHA:0:12}" >"$D/c002-x-grok-reviewer.md"
  printf 'sibling %s\n' "${SHA:0:12}" >"$D/hand-$1-c002-x-agy-strings.md"
}
for b in "$BOX" boxa; do
  sib "$b"
  printf 'WAIT 2026-12-19T10:00:00Z m1 t1 c-222 a-445 %s c002-x-agy-strings\n' "$SHA" >"$LOG"
  out="$(_spl_review_go_siblings g-111 "$D/c002-x-grok-reviewer.md" c-222 "$SHA" "$LOG" c-001 2>/dev/null)"
  [[ -z "$out" ]] && pass "3 sibling hand-$b-c002-x-agy-strings logged WAIT as c002-x-agy-strings has answered" ||
    fail "3 sibling on $b with WAIT still waits: '$out'"
  : >"$LOG"
  out="$(_spl_review_go_siblings g-111 "$D/c002-x-grok-reviewer.md" c-222 "$SHA" "$LOG" c-001 2>/dev/null)"
  [[ "$out" == "hand-$b-c002-x-agy-strings" ]] && pass "3 sibling hand-$b-c002-x-agy-strings with no WAIT still waits" ||
    fail "3 sibling on $b, no WAIT: '$out'"
done
rm -f "$D"/*.md

# --- 4. a seat never placed -------------------------------------------------------------
spl_asks_init() { return 0; }
for c in "$BOX declined 0" "boxa dead 0" "$BOX queued 1"; do
  read -r b st want <<<"$c"
  ASKS='[{"ask_id":"11111111-2222-5333-a444-555555555551","state":"'"$st"'","placement":"agy:hand-'"$b"'-c002-x-mistral-reviewer"}]'
  spl_asks_hub_list() { echo "$ASKS"; }
  out="$(_spl_review_go_never_placed c002-x-mistral-reviewer 2>&1)"; rc=$?
  if (( want == 0 )); then
    (( rc == 0 )) && [[ "$out" == "unplaced: ask 11111111 $st" ]] && pass "4 a $st ask agy:hand-$b-<slug> -> unplaced" ||
      fail "4 $st on $b (rc $rc): $out"
  else
    (( rc == 1 )) && pass "4 a $st ask agy:hand-$b-<slug> -> may still be spawning (rc 1)" || fail "4 $st on $b (rc $rc): $out"
  fi
done

(( fails == 0 )) || { echo "FAILED: $fails"; exit 1; }
echo "OK: all passed"
