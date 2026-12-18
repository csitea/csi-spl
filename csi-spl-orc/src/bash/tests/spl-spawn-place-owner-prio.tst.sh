#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-5524 (spec 157 section 4.1, csitea weekly item 10). A topic
#          at priority 1 (the chooser, a prio:N token or the issue field; the
#          owner's prio word is retired, spec 150 B14, SPL-6622) makes its
#          queued ask the queue's head; the placer then takes a priority
#          1 head as it is, ahead of the class bands and a review seat.
#   1. a priority 1 feature head, bug UNDER its band, a review seat queued:
#      the head is placed, "INFO priority 1 head" logged (RED on
#      origin/master: the band pick takes the bug), and ONE bypass.tsv line
#      (time, ask, prio1:<priority_by>, the holder; spec 153 C119, RED
#      before Q1: no line); picked again (a held head), still one line
#   2. CONTROL: the same rows at priority 3 -> the review seat (priority 3)
#      is picked, as before; with no seat the priority 3 head is taken in
#      queue order, no band jump (spec 150 B15b, Q6 = A; RED before: the
#      band pick took the bug under its band)
#   3. a priority 2 head is taken ahead of the bands (spec 150 B15b, C411;
#      RED before: it went through the bands)
#   4. SPL-8441: a lander (-land slug, brief with an `R7 PASS` or a
#      `Reviewed-Head:` line) on a priority 3 discussion is picked before a
#      priority 2 new feature head (RED on origin/master: the priority 2
#      head); CONTROLS: a -land slug whose brief names no PASS, and a
#      non-lander bug on the same discussion, are not picked; a logged
#      review seat still goes first
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export SPOOL_TEST=1
GO=994f2257-8ad1-4010-88c8-4f0a16230937

# A share: refactor 30% ok, bug 10% UNDER, feature 60% ok.
jq -n -c '{known: 10, unknown: 0, lanes: [], bypasses: [],
  by: {refactor: {n: 3, pct: 30, lo: 20, hi: 30, verdict: "ok"}, bug: {n: 1, pct: 10, lo: 20, hi: 30, verdict: "UNDER"},
       feature: {n: 6, pct: 60, lo: 40, hi: 100, verdict: "ok"}}}' >"$T/share.json"
# rows PRIO: a feature head at PRIO, a bug at 2, a logged review seat at 3.
rows() {
  jq -n -c --argjson p "$1" '[
    {ask_id: "f0000000-0", state: "queued", class: "feature", position: 1, priority: $p, priority_by: "HUM-10", placement: "claude:owner-prio-word"},
    {ask_id: "b0000000-0", state: "queued", class: "bug", position: 2, priority: 3, placement: "claude:a-bug"},
    {ask_id: "s0000000-0000-4000-8000-000000000001", state: "queued", class: "bug", position: 3, priority: 3, placement: "agy:x-reviewer"}]'
}
mkdir -p "$T/asks" "$T/spool"
printf '2026-11-14T00:00:00Z\ts0000000-0000-4000-8000-000000000001\t%s\tc-001@sat\tseat\n' "$GO" >"$T/asks/bypass.tsv"
# run FN ARGS...: FN from the placer, with stubs; stdout to $T/out, stderr to $T/err.
run() {
  env SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$T/asks" PROJ_PATH="$PROJ_ROOT" SPAWN_SHARE_DISPATCH=c-002@sat RHYTHM_NOW=2026-01-15T12:00Z \
    SPL_SPAWN_REVIEW_SEAT_GO="$GO" SHARE="$T/share.json" bash -c '
    do_log() { printf "%s\n" "$*"; }
    source "$1/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    source "$1/src/bash/run/spl-spawn-share.func.sh"
    source "$1/src/bash/run/spl-spawn-place.func.sh"
    spl_spawn_share() { cat "$SHARE"; }
    shift; "$@"' _ "$PROJ_ROOT" "$@" >"$T/out" 2>"$T/err"
}
picked() { jq -r .ask_id "$T/out" 2>/dev/null; }
# prio1_lines: the bypass log lines of the priority 1 head.
prio1_lines() { awk -F'\t' '$2 == "f0000000-0" && $3 ~ /^prio1:/' "$T/asks/bypass.tsv"; }

# 1. priority 1 head
r="$(rows 1)"
run spl_spawn_place_band "$(jq -c '.[0]' <<<"$r")" "$r" c-007@sat
if [[ "$(picked)" == f0000000-0 ]] && grep -q "INFO priority 1 head: ask f0000000 (feature claude:owner-prio-word) is placed first, ahead of the bands" "$T/err" &&
   ! grep -q "band pick\|review-seat pick" "$T/err"; then
  pass "1 a priority 1 feature head is placed first: ahead of the bug under its band and the review seat"
else fail "1 priority 1 head: out $(head -c 200 "$T/out") | err $(head -c 400 "$T/err")"; fi
l="$(prio1_lines)"
[[ "$(grep -c . <<<"$l")" == 1 ]] && awk -F'\t' '$1 ~ /^20[0-9-]+T[0-9:]+Z$/ && $3 == "prio1:HUM-10" && $4 == "c-007@sat" { ok = 1 } END { exit !ok }' <<<"$l" &&
  pass "1 the priority 1 pick writes one bypass.tsv line: time, ask, prio1:HUM-10, the holder (C119)" ||
  fail "1 bypass line: '$l' | log $(tail -n 2 "$T/asks/bypass.tsv")"
run spl_spawn_place_band "$(jq -c '.[0]' <<<"$r")" "$r" c-007@sat
[[ "$(picked)" == f0000000-0 && "$(prio1_lines | grep -c .)" == 1 ]] &&
  pass "1 the same head picked again (held by the launcher): still one bypass line" ||
  fail "1 repeat pick: $(prio1_lines | grep -c .) line(s)"

# 2. CONTROL: priority 3, the bands decide (the review seat first, then the bug)
r="$(rows 3)"
run spl_spawn_place_band "$(jq -c '.[0]' <<<"$r")" "$r"
[[ "$(picked)" == s0000000-0000-4000-8000-000000000001 ]] && ! grep -q "priority 1 head" "$T/err" &&
  pass "2 CONTROL: the same head at priority 3 -> the review seat is picked, as before" ||
  fail "2 control: out $(head -c 200 "$T/out") | err $(head -c 400 "$T/err")"
r="$(rows 3 | jq -c '[.[] | select(.placement != "agy:x-reviewer")]')"
run spl_spawn_place_band "$(jq -c '.[0]' <<<"$r")" "$r"
[[ "$(picked)" == f0000000-0 ]] && grep -q "INFO priority 3 head: ask f0000000 .* in queue order, no band jump" "$T/err" && ! grep -q "band pick" "$T/err" &&
  pass "2b no seat, priority 3 -> the head is taken in queue order, the bug under its band does not jump it (Q6 = A)" ||
  fail "2b priority 3 FIFO: out $(head -c 200 "$T/out") | err $(head -c 400 "$T/err")"

# 3. priority 2: ahead of the bands and of priority 3..5
r="$(rows 2 | jq -c '[.[] | select(.placement != "agy:x-reviewer")]')"
run spl_spawn_place_band "$(jq -c '.[0]' <<<"$r")" "$r"
[[ "$(picked)" == f0000000-0 ]] && grep -q "INFO priority 2 head: ask f0000000" "$T/err" && ! grep -q "band pick" "$T/err" &&
  pass "3 a priority 2 head is placed ahead of the bands (C411)" || fail "3 priority 2: out $(head -c 200 "$T/out") | err $(head -c 400 "$T/err")"
r="$(rows 2)"
run spl_spawn_place_band "$(jq -c '.[0]' <<<"$r")" "$r"
[[ "$(picked)" == s0000000-0000-4000-8000-000000000001 ]] &&
  pass "3 a logged priority 3 review seat keeps its place ahead of a priority 2 head (C411)" || fail "3 seat vs priority 2: out $(head -c 200 "$T/out")"

# 4. SPL-8441: a lander of a PASSed review, on a priority 3 discussion
B="$T/spool/dispatch/briefs"; mkdir -p "$B"
printf '# land SPL-8353\n\nR7 PASS by g-101@sat on 1a2b3c4d5e6f\n' >"$B/c003-spl8353-land.md"
printf '# land SPL-8170\n\nReviewed-Head: 0f8586d2aa11\n' >"$B/c003-spl8170-r2-land.md"
printf '# land SPL-8344, review not done yet\n\nIssue: SPL-8344\n' >"$B/c003-spl8344-land.md"
lrows() {  # LANDER_SLUG
  jq -n -c --arg l "claude:$1" '[
    {ask_id: "f0000000-0", state: "queued", class: "feature", position: 1, priority: 2, placement: "claude:new-feature"},
    {ask_id: "b0000000-0", state: "queued", class: "bug", position: 2, priority: 3, discussion: "d3", placement: "claude:same-disc-bug"},
    {ask_id: "l0000000-0", state: "queued", class: "bug", position: 3, priority: 3, discussion: "d3", placement: $l}]'
}
r="$(lrows c003-spl8353-land)"
run spl_spawn_place_band "$(jq -c '.[0]' <<<"$r")" "$r"
[[ "$(picked)" == l0000000-0 ]] && grep -q "INFO lander pick: ask l0000000 (bug claude:c003-spl8353-land, priority 3, queue position 3)" "$T/err" &&
  pass "4 a priority 3 lander (R7 PASS line) is picked before a priority 2 new feature head (SPL-8441)" ||
  fail "4 lander R7 PASS: out $(head -c 200 "$T/out") | err $(head -c 400 "$T/err")"
r="$(lrows c003-spl8170-r2-land)"
run spl_spawn_place_band "$(jq -c '.[0]' <<<"$r")" "$r"
[[ "$(picked)" == l0000000-0 ]] &&
  pass "4 a lander whose brief has a Reviewed-Head: line is picked the same way" ||
  fail "4 lander Reviewed-Head: out $(head -c 200 "$T/out") | err $(head -c 400 "$T/err")"
r="$(lrows c003-spl8344-land)"
run spl_spawn_place_band "$(jq -c '.[0]' <<<"$r")" "$r"
[[ "$(picked)" == f0000000-0 ]] && ! grep -q "lander pick" "$T/err" &&
  pass "4 CONTROL: a -land slug whose brief names no PASSed review keeps its place behind the priority 2 head" ||
  fail "4 control no PASS: out $(head -c 200 "$T/out") | err $(head -c 400 "$T/err")"
r="$(lrows c003-spl8353-land | jq -c '[.[] | select(.ask_id != "l0000000-0")]')"
run spl_spawn_place_band "$(jq -c '.[0]' <<<"$r")" "$r"
[[ "$(picked)" == f0000000-0 ]] && ! grep -q "lander pick" "$T/err" &&
  pass "4 CONTROL: a non-lander on the same priority 3 discussion is not picked before the priority 2 head" ||
  fail "4 control non-lander: out $(head -c 200 "$T/out") | err $(head -c 400 "$T/err")"
r="$(lrows c003-spl8353-land | jq -c '. + [{ask_id: "s0000000-0000-4000-8000-000000000001", state: "queued", class: "bug", position: 4, priority: 3, placement: "agy:x-reviewer"}]')"
run spl_spawn_place_band "$(jq -c '.[0]' <<<"$r")" "$r"
[[ "$(picked)" == s0000000-0000-4000-8000-000000000001 ]] &&
  pass "4 a logged review seat still goes before the lander" || fail "4 seat vs lander: out $(head -c 200 "$T/out")"
r="$(lrows c003-spl8353-land | jq -c 'map(if .ask_id == "l0000000-0" then . + {_l: false} else . end)')"
run spl_spawn_place_band "$(jq -c '.[0]' <<<"$r")" "$r"
[[ "$(picked)" == f0000000-0 ]] &&
  pass "4 a lander the placer cannot launch (_l false) is not picked" || fail "4 lander _l false: out $(head -c 200 "$T/out")"

echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
