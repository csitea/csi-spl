#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_lane_phase_report (SPL-8958, spec 206 F4): per phase of the
#          fleet lane map, the count of open lanes and the p50 / max time in
#          phase (phase_age_s, rdb 0412). Read-only. The hub is a stub that
#          answers a lane list with fixture rows and logs each call.
#   1. the counts and times: 3 build (60, 600, 1200 s), 2 wait-gate (300,
#      3120 s), 1 wait-review (no phase_age_s: an older hub), 1 landed; a
#      done row, a BOX-0 load row, a role seat c-002 and a "role " rotation
#      row are not counted. p50 is the lower median, max the largest;
#      wait-review counts 1 with no time ("-"); wait-go and wait-land read 0.
#      A row with no phase reads build.
#   2. the table: one line per phase in the flow's order, times in minutes
#   3. read-only: the hub got one call, a list (--state live), never a put
#   4. no fleet: exit 0, no hub call; the hub down: exit 2; a bad
#      LANE_REPORT_FORMAT: exit 1, no hub call
#   5. a phase the report does not know (from a newer hub) is listed after
#      the known ones, not dropped
#   RED CONTROL: before this commit there is no action (exit 127 /
#   "No such file"); a report that counts every row (no lane filter)
#   reads 10 lanes, build 6, in cases 1 and 2.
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
unset SPOOL_AGENT_ID
mkdir -p "$T/bin" "$T/spool"
REPORT="${LANE_REPORT_LIB:-$PROJ_ROOT/src/bash/run/spl-lane-phase-report.func.sh}"

cat >"$T/bin/hub" <<'STUB'
#!/usr/bin/env bash
[ "${HUB_DOWN:-0}" = 1 ] && { echo "dial: connection refused" >&2; exit 1; }
shift
echo "$*" >>"$HUB_CALLS"
cat "$HUB_ROWS"
STUB
chmod +x "$T/bin/hub"

r() { # <agent> <phase|-> <age|-> [state] [scope]
  jq -n -c --arg a "$1" --arg p "$2" --arg g "$3" --arg s "${4:-live}" --arg sc "${5:-a lane}" '
    {agent_id:$a, agent_box:"box-a", state:$s, scope:$sc}
    + (if $p == "-" then {} else {phase:$p} end)
    + (if $g == "-" then {} else {phase_age_s:($g | tonumber)} end)'
}
rows=(
  "$(r c-101 build 60)" "$(r c-102 build 1200)" "$(r c-103 - 600)"
  "$(r c-104 wait-gate 3120)" "$(r c-105 wait-gate 300)"
  "$(r c-106 wait-review -)" "$(r c-107 landed 30)"
  "$(r c-108 build 9999 "done")" "$(r BOX-0 build 5)" "$(r c-002 build 7)" "$(r c-109 build 8 live 'role c-109 (rotation r1)')"
)
printf '{"fleet":"main","lanes":[%s]}\n' "$(IFS=,; echo "${rows[*]}")" >"$T/rows.json"

on() {
  env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=box-desk LANE_HUB_CMD="$T/bin/hub" HUB_ROWS="$T/rows.json" \
    HUB_CALLS="$T/calls" LANE_PANES_CMD=false LANE_HUB_BACKOFF=0 LANE_HUB_TRIES=1 "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-lane-map.func.sh"
    source "'"$REPORT"'"
    do_spl_lane_phase_report' 2>&1
}

# 1. counts and times
: >"$T/calls"
out="$(on LANE_FLEET=main LANE_REPORT_FORMAT=json)"; rc=$?
got="$(jq -c '[.lanes, (.phases[] | [.phase, .count, .p50_s, .max_s])]' <<<"$out" 2>/dev/null)"
want='[7,["build",3,600,1200],["wait-gate",2,300,3120],["wait-review",1,null,null],["wait-go",0,null,null],["wait-land",0,null,null],["landed",1,30,30]]'
[[ $rc == 0 && "$got" == "$want" ]] &&
  pass "1. 7 lanes: build 3 (p50 10m, max 20m), wait-gate 2 (5m, 52m), wait-review 1 untimed, landed 1; done, BOX-0, role seat and rotation rows left out" ||
  fail "1. rc=$rc got=$got want=$want out=$out"

# 2. the table
out="$(on LANE_FLEET=main)"; rc=$?
l_gate="$(grep '^wait-gate ' <<<"$out" | tr -s ' ')"
l_rev="$(grep '^wait-review ' <<<"$out" | tr -s ' ')"
[[ $rc == 0 && "$out" == *"fleet main: 7 open lane(s)"* && "$l_gate" == "wait-gate 2 5m 52m" && "$l_rev" == "wait-review 1 - -" \
   && "$(grep -E '^(build|wait-gate|wait-review|wait-go|wait-land|landed) ' <<<"$out" | awk '{print $1}' | paste -sd' ')" == "build wait-gate wait-review wait-go wait-land landed" ]] &&
  pass "2. the table: the flow's order, minutes, '-' for no time" || fail "2. rc=$rc out=$out"

# 3. read-only
[[ "$(wc -l <"$T/calls" | tr -d ' ')" == 2 && "$(grep -c -- '--state live' "$T/calls")" == 2 && "$(grep -c -- '--agent' "$T/calls")" == 0 ]] &&
  pass "3. read-only: two runs, two list calls (--state live), no put" || fail "3. calls: $(cat "$T/calls")"

# 4. no fleet, hub down, bad format
: >"$T/calls"
out="$(on)"; rc=$?
[[ $rc == 0 && "$out" == *"no fleet"* && ! -s "$T/calls" ]] && pass "4a. no fleet: exit 0, no hub call" || fail "4a. rc=$rc out=$out"
out="$(on LANE_FLEET=main HUB_DOWN=1)"; rc=$?
[[ $rc == 2 && "$out" == *"did not answer"* ]] && pass "4b. the hub down: exit 2" || fail "4b. rc=$rc out=$out"
out="$(on LANE_FLEET=main LANE_REPORT_FORMAT=csv)"; rc=$?
[[ $rc == 1 && "$out" == *"FATAL LANE_REPORT_FORMAT"* && ! -s "$T/calls" ]] && pass "4c. a bad format: exit 1, no hub call" || fail "4c. rc=$rc out=$out"

# 5. an unknown phase is listed, not dropped
printf '{"fleet":"main","lanes":[%s,%s]}\n' "$(r c-201 build 60)" "$(r c-202 wait-moon 120)" >"$T/rows.json"
out="$(on LANE_FLEET=main LANE_REPORT_FORMAT=json)"; rc=$?
[[ $rc == 0 && "$(jq -c '.phases[-1] | [.phase, .count, .max_s]' <<<"$out")" == '["wait-moon",1,120]' && "$(jq '.lanes' <<<"$out")" == 2 ]] &&
  pass "5. a phase from a newer hub is listed last, with its count and time" || fail "5. rc=$rc out=$out"

echo
if (( fails == 0 )); then echo "ALL PASS"; exit 0; fi
echo "$fails FAILED"; exit 1
