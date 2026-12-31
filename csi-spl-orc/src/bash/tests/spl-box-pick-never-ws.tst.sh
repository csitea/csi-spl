#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8884 - a workspace whose lanes never run on a box (owner rule,
#          c-001 ruling f90ad39b: no csitea row on one named box; a-769, c-774
#          and c-800 were placed there on 2026-12-21), offline: a stubbed hub,
#          a synthetic cnf and private overlay.
#          1. spl_brief_workspaces reads the slugs the dispatch briefs write on
#             their Channel:, Workspace:, Topic:, Discussion: and Ask-Topic:
#             lines; a brief with none prints none.
#          2. spl_box_limits takes never_workspaces from the cnf (a list) and
#             the overlay (comma separated); a bad value is LIMITS, never ignored.
#          3. do_spl_box_pick: box-a, the only box with room, never runs
#             workspace ws-x -> a lane of ws-x holds (RED on the old pick: it
#             picked box-a), with room on box-b it goes there; a lane of
#             another workspace, or with none, still lands on box-a.
#          4. a review seat and the every-box-degraded fallback skip it too.
#          5. spl-spawn-place: given a pick that read BOX_PICK_WORKSPACES, a
#             row pinned to that box waits with the reason, hold class
#             "workspace box rule". The placer itself never sets it (one pick
#             serves all its rows): spawn-window holds such a row (SPL-9042).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
REPO_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
for b in jq yq; do command -v "$b" >/dev/null || { echo "FAIL: $b is required"; exit 1; }; done
T=$(mktemp -d)
export LOGIN_STATE_DIR="$T/login-state"
export SPL_PRIVATE_CNF="$T/no-overlay.yaml" SPL_PRIVATE_WARN=0
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/spool"
cat >"$T/bin/hub" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  fleet-load) cat "$TARGET" ;;
  box-stats) cat "$STATS" ;;
  box-beat) cat "$BEATS" ;;
  lane) echo '{"fleet":"main","lanes":[]}' ;;
esac
STUB
chmod +x "$T/bin/hub"
echo '{"rows":[]}' >"$T/beats.json"
echo '{"low":50,"high":75,"box_order":["box-a","box-b"],"boxes":{},"source":"hub"}' >"$T/target.json"
cnf() {
  printf 'env:\n  box:\n    fleet_load:\n      box_order: [box-a, box-b]\n' >"$T/cnf.yaml"
  [[ -z "${1:-}" ]] || printf '    pick:\n      per_box: %s\n' "$1" >>"$T/cnf.yaml"
}
# stats B_LOAD5: box-a idle, box-b at B_LOAD5 on 32 cores (100 = past every mark)
stats() {
  printf '{"rows":[{"box":"box-a","at":"2026-12-21T13:30:00Z","load5":1,"cpus":32,"mem_avail_kb":60000000,"disks":[]},{"box":"box-b","at":"2026-12-21T13:30:00Z","load5":%s,"cpus":32,"mem_avail_kb":60000000,"disks":[]}],"hours":[]}\n' "$1" >"$T/stats.json"
}
run() {
  env SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=box-desk LANE_FLEET=main LANE_HUB_CMD="$T/bin/hub" BEATS="$T/beats.json" \
    TARGET="$T/target.json" STATS="$T/stats.json" BOX_PICK_CNF="$T/cnf.yaml" \
    LANE_CI_CMD="echo 0" LANE_QUOTA_CMD="echo" PROJ_PATH=/x/csi-spl-orc APP_PATH=/x "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { command -v "$1" >/dev/null; }
    source "'"$PROJ_ROOT"'/lib/bash/funcs/spl-box-limits.func.sh"
    source "'"$PROJ_ROOT"'/src/bash/run/spl-box-pick.func.sh"
    do_spl_box_pick' 2>&1
}
want() {
  if grep -q "^pick=$2 " <<<"$out" && { [[ -z "${3:-}" ]] || grep -qE -- "$3" <<<"$out"; }; then pass "$1"; else fail "$1: $out"; fi
}
lib() { bash -c 'do_log() { echo "$*"; }; source "'"$PROJ_ROOT"'/lib/bash/funcs/spl-box-limits.func.sh"; '"$1"; }

# 1. the brief's workspaces
U=2405a5ac-0f15-457a-85ae-afc6b969cd64
printf '%s\n' "# Lane brief" "Topic: $U (ws-x, the owner's; context only, you post in NO topic)" \
  "Discussion: $U" "Ask-Topic: $U" >"$T/b1.md"
printf '%s\n' "**Topic:** ws-x #laskut $U" "Discussion: 2f3a67c7-a4c2-40e5-a800-abc19644f680 (owner HUM-10, workspace ws-y)." \
  "Topic: ffd2de5f (prd ws-z; context)" "Discussion: ws-w $U (HUM-10's ask)" "Topic: $U (owner HUM-10, ws-v)" \
  "Channel: ws-u #chan" "Workspace: ws-t" "Topic: $U (t1 #spool-hub-bugs; context)" >"$T/b2.md"
printf '%s\n' "# Lane brief" "Topic: dispatch-r47" "Some text naming ws-x in prose" >"$T/b3.md"
got="$(lib "spl_brief_workspaces $T/b1.md | paste -sd' '")"
[[ "$got" == ws-x ]] && pass "1a. Topic: <uuid> (ws-x, ...) -> ws-x, once" || fail "1a. got '$got'"
got=" $(lib "spl_brief_workspaces $T/b2.md | paste -sd' '") "; n=0
for w in ws-x ws-y ws-z ws-w ws-v ws-u ws-t t1; do [[ "$got" == *" $w "* ]] && n=$((n + 1)); done
[[ $n == 8 ]] && pass "1b. every written form is read (8 of 8)" || fail "1b. $n of 8: '$got'"
got="$(lib "spl_brief_workspaces $T/b3.md; spl_brief_workspaces $T/none.md")"
[[ -z "$got" ]] && pass "1c. no workspace line, or no brief -> none (prose is not read)" || fail "1c. got '$got'"

# 2. the limits
cnf '{box-a: {never_workspaces: [ws-x]}}'
got="$(lib "spl_box_limits $T/cnf.yaml")"
[[ "$(jq -c '."box-a".never_workspaces' <<<"$got")" == '["ws-x"]' ]] && pass "2a. cnf never_workspaces is read" || fail "2a. $got"
printf 'box_pick:\n  - box-a never_workspaces=ws-x,ws-q min_idle_pct=20\n' >"$T/ov.yaml"; cnf
got="$(SPL_PRIVATE_CNF="$T/ov.yaml" lib "spl_box_limits $T/cnf.yaml")"
[[ "$(jq -c '."box-a".never_workspaces' <<<"$got")" == '["ws-x","ws-q"]' ]] && pass "2b. the overlay's comma list is read" || fail "2b. $got"
got="$(lib "spl_box_ws_never '$got' box-a 't1,ws-q'"; echo "rc=$?")"
[[ "$got" == $'ws-q\nrc=0' ]] && pass "2c. spl_box_ws_never names the listed workspace" || fail "2c. $got"
got="$(lib "spl_box_ws_never '{\"box-a\":{\"never_workspaces\":[\"ws-x\"]}}' box-b ws-x; spl_box_ws_never '{}' box-a ws-x; spl_box_ws_never '{\"box-a\":{\"never_workspaces\":[\"ws-x\"]}}' box-a ''"; echo "rc=$?")"
[[ "$got" == rc=1 ]] && pass "2d. another box, no limits, no workspace -> not refused" || fail "2d. $got"
n=0
for v in '[WS_X]' '[]' 'ws-x' '[ws x]'; do
  cnf "{box-a: {never_workspaces: $v}}"
  [[ "$(lib "spl_box_limits $T/cnf.yaml" | jq -r '."box-a".bad // ""')" == *never_workspaces* ]] && n=$((n + 1)) || echo "  2e '$v'"
done
[[ $n == 4 ]] && pass "2e. 4 of 4 bad never_workspaces values are LIMITS, never ignored" || fail "2e. $n of 4"

place() { env PROJ_PATH="$PROJ_ROOT" APP_PATH="$REPO_ROOT" SPOOL_ROOT="$T/spool" L="$1" bash -c '
    do_log() { echo "$*" >&2; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-spawn-place.func.sh"
    spl_spawn_place_pin_full box-a "$L" || echo FREE'; }

# 3. the pick: box-a idle, box-b past every mark
stats 100; cnf '{box-a: {never_workspaces: [ws-x]}}'
out="$(run BOX_PICK_WORKSPACES=ws-x)"
want "3a. RED control: box-a, the only box with room, never runs ws-x -> hold, not box-a" hold \
  '^BOX box-a .*  WORKSPACE ws-x never runs here: not picked'
cnf '{box-a: {never_workspaces: [ws-x]}, box-b: {never_workspaces: [ws-x]}}'; out="$(run BOX_PICK_WORKSPACES=ws-x)"
want "3a2. every box refuses ws-x -> the hold names each" hold 'held by its disk or its own per-box limits \(box-a WORKSPACE ws-x never runs here, box-b WORKSPACE ws-x never runs here\)'
cnf '{box-a: {never_workspaces: [ws-x]}}'
out="$(run BOX_PICK_WORKSPACES='t1,ws-x')"; want "3b. one of several workspaces listed is enough" hold
out="$(run BOX_PICK_WORKSPACES=t1)"; want "3c. CONTROL another workspace's lane still lands on box-a" box-a
out="$(run)"; want "3d. CONTROL no workspace -> box-a, as before" box-a
! grep -q WORKSPACE <<<"$out" && pass "3e. no workspace: no WORKSPACE text" || fail "3e. $out"
stats 1; out="$(run BOX_PICK_WORKSPACES=ws-x)"; want "3f. with room on box-b the ws-x lane goes there" box-b
# SPL-9384: "?" = the workspace is unknown
stats 100; out="$(run BOX_PICK_WORKSPACES='t1,?')"
want "3g. an unknown workspace -> box-a, which has a list, is held" hold '^BOX box-a .*  WORKSPACE unknown never runs here: not picked'
got="$(place "$out")"; [[ "$got" == "box box-a WORKSPACE unknown never runs here: not picked" ]] && pass "3h. a row pinned to it waits with that reason" || fail "3h. $got"
stats 1; out="$(run BOX_PICK_WORKSPACES='?')"; want "3i. ... with room on box-b, which has none, it goes there" box-b
cnf; stats 100; out="$(run BOX_PICK_WORKSPACES='?')"; want "3j. CONTROL no box has a list -> box-a, as before" box-a
cnf '{box-a: {never_workspaces: [ws-x]}}'

# 4. review seats and the degraded fallback
stats 100; out="$(run BOX_PICK_WORKSPACES=ws-x BOX_PICK_REVIEW_SEAT=1 BOX_PICK_OVERFLOW=300)"
want "4a. a review seat does not pass it" hold
now=$(date +%s)
jq -nc --argjson n "$now" '{rows:[{box:"box-a",beat_at:($n-500|todate)},{box:"box-b",beat_at:($n-500|todate)},{box:"box-c",beat_at:($n|todate)}]}' >"$T/beats.json"
stats 1; out="$(run BOX_PICK_WORKSPACES=ws-x)"; want "4b. every box degraded: the fallback still skips box-a" box-b 'every box with a load sample is degraded'
echo '{"rows":[]}' >"$T/beats.json"

# 5. the placer
cls() { env PROJ_PATH="$PROJ_ROOT" APP_PATH="$REPO_ROOT" SPOOL_ROOT="$T/spool" W="$1" bash -c 'do_log() { :; }; source "'"$PROJ_ROOT"'/src/bash/run/spl-spawn-place.func.sh"; spl_spawn_place_hold_class "$W"'; }
stats 1; out="$(run BOX_PICK_WORKSPACES=ws-x)"; got="$(place "$out")"
[[ "$got" == "box box-a WORKSPACE ws-x never runs here: not picked" ]] && pass "5a. given a pick that read the workspace (the placer's own never does), a row pinned to the box waits with the reason" || fail "5a. $got"
out="$(run BOX_PICK_WORKSPACES=t1)"; got="$(place "$out")"
[[ "$got" == FREE ]] && pass "5b. CONTROL another workspace's pinned row is free" || fail "5b. $got"
[[ "$(cls 'pinned to box-a: box box-a WORKSPACE ws-x never runs here: not picked')" == "workspace box rule" && \
   "$(cls 'workspace ws-x never runs on box-a (its never_workspaces; SPL-8884)')" == "workspace box rule" ]] &&
  pass "5c. the hold class is 'workspace box rule'" || fail "5c. hold class"

echo "spl-box-pick-never-ws: $fails failure(s)"
[[ "$fails" -eq 0 ]]
