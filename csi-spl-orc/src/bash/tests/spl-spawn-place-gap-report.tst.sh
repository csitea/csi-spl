#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_spawn_place_gap_report (SPL-8608) counts the placer's
# launch-gap minutes from a fixture cron log; nothing live is read.
#   1. a timed line in the window counts under the window, one minute each,
#      split floor / cap and local / remote by the placed lane's box
#   2. a timed line before the window is not counted
#   3. a line with no time (the log before SPL-8608) counts under untimed,
#      a line naming no lane as unknown
#   4. the remote cap minutes per vendor (by the lane id's letter)
#   5. PLACED counts each `OK ask ... placed:` line, local and remote
#   6. a hold line of another kind (a brief not here) is no gap minute
#   7. bad input is refused: SPAWN_PLACE_GAP_HOURS 0, a missing log
#   8. a floor line that follows the lane's box cordon (SPL-8828) is a floor
#      minute too
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0

NOW=1797713400 L="$T/cron.out"
at() { date -u -d "@$((NOW - $1 * 60))" +%Y-%m-%dT%H:%M:%SZ; }
{
  echo "INFO hold: the last placement started under 3 min ago (the floor); ask 11111111 stays position 1 of 5"
  echo "INFO hold: the last placement started under 10 min ago and its lane has no heartbeat or token-burn progress since; ask 11111111 stays position 1 of 5"
  echo "INFO hold: the last placement started under 10 min ago and g-001@box-b has no heartbeat or token-burn progress since; ask 11111111 stays position 1 of 5"
  echo "OK ask 22222222 placed: g-001@box-b"
  echo "INFO hold: the last placement started under 3 min ago (the floor), its lane g-002@box-b; ask 33333333 stays position 1 of 5; at $(at 1500)"
  echo "INFO hold: the last placement started under 3 min ago (the floor), its lane g-002@box-b; ask 33333333 stays position 1 of 5; at $(at 50)"
  echo "INFO hold: the last placement started under 3 min ago (the floor), its lane g-002@box-b; ask 33333333 stays position 1 of 5; at $(at 49)"
  echo "INFO hold: the last placement started under 10 min ago and g-002@box-b has no heartbeat or token-burn progress since; ask 33333333 stays position 1 of 5; at $(at 48)"
  echo "INFO hold: the last placement started under 10 min ago and c-003@box-b has no heartbeat or token-burn progress since; ask 33333333 stays position 1 of 5; at $(at 40)"
  echo "INFO hold: the last placement started under 3 min ago (the floor), its lane c-004@box-a; ask 44444444 stays position 1 of 5; at $(at 20)"
  echo "INFO hold: the last placement started under 2 min ago (the floor) of the cordon on box-b, its lane c-005@box-b; ask 44444444 stays position 1 of 5; at $(at 10)"
  echo "INFO hold: the last placement started under 10 min ago and c-004@box-a has no heartbeat or token-burn progress since; ask 44444444 stays position 1 of 5; at $(at 17)"
  echo "INFO hold: ask 55555555: its brief x.md is not under /var/spool-hub/dispatch/briefs on box-a: it stays queued"
  echo "OK ask 66666666 placed: c-004@box-a"
} >"$L"
run() { env SPAWN_PLACE_GAP_LOG="$L" SPAWN_PLACE_GAP_BOX=box-a SPAWN_PLACE_GAP_NOW="$NOW" "$@" \
  bash -c 'do_log() { echo "$*" >&2; }; source "'"$PROJ_ROOT"'/src/bash/run/spl-spawn-place-gap-report.func.sh"; do_spl_spawn_place_gap_report' 2>&1; }
out="$(run)"
has() { grep -qx "$1" <<<"$out"; }
has "GAP 24h floor remote 3" && has "GAP 24h floor local 1" && has "GAP 24h cap remote 2" && has "GAP 24h cap local 1" &&
  pass "1. timed lines in the window: one minute each, floor/cap x local/remote" || fail "1. window: $out"
! has "GAP 24h floor remote 4" && pass "2. a timed line 25 h ago is not counted" || fail "2. old line: $out"
has "GAP untimed floor unknown 1" && has "GAP untimed cap unknown 1" && has "GAP untimed cap remote 1" &&
  pass "3. lines with no time count under untimed; no lane named: unknown" || fail "3. untimed: $out"
has "GAP_VENDOR 24h cap remote grok 1" && has "GAP_VENDOR 24h cap remote claude 1" && has "GAP_VENDOR untimed cap remote grok 1" &&
  pass "4. remote cap minutes per vendor" || fail "4. vendor: $out"
has "PLACED local 1" && has "PLACED remote 1" && pass "5. placements by box" || fail "5. placed: $out"
has "GAP 24h floor remote 3" && pass "8. SPL-8828: a floor line of the lane's box cordon counts as a floor minute" || fail "8. cordon floor: $out"
[[ "$(grep -c '^GAP ' <<<"$out")" == 12 ]] && ! grep -q 'brief' <<<"$out" &&
  pass "6. another kind of hold is no gap minute (12 GAP lines, every count named)" || fail "6. lines: $out"
out="$(run SPAWN_PLACE_GAP_HOURS=0)"; rc=$?
[[ $rc != 0 && "$out" == *"SPAWN_PLACE_GAP_HOURS must be whole hours"* ]] && pass "7. hours 0: refused" || fail "7. hours: rc=$rc $out"
out="$(run SPAWN_PLACE_GAP_LOG="$T/none")"; rc=$?
[[ $rc != 0 && "$out" == *"is not readable"* ]] && pass "7. a missing log: refused" || fail "7. log: rc=$rc $out"

echo "spl-spawn-place-gap-report: $fails failure(s)"
exit "$fails"
