#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 206 F4, row R14a (SPL-8184): the per-core lane cap of
#          do_spl_box_pick (spl_box_pick_lane_cap, SPL-7641) counts only the
#          lanes that build. A lane row's phase (rdb 0374, row R13) is build,
#          wait-review, wait-go or wait-land; a row with no phase reads build.
#          A stubbed nproc (4 cpus on box-a, so cap 4 at lanes_per_core 1.0)
#          and a stubbed hub lane registry.
#          1. RED CONTROL: box-a with 2 build lanes and 2 wait-go lanes (4
#             live rows): the pick does not hold box-a at its lane cap, its
#             line says lanes 2/4. On master (every live row counts) box-a
#             reads 4/4, AT LANE CAP, and the pick goes to box-b.
#          2. wait-review and wait-land count no more than wait-go; a row with
#             no phase (a hub before rdb 0374) counts as build: 4 such rows
#             hold box-a at 4/4.
#          3. the undo: BOX_PICK_COUNT_PHASE=all (or cnf
#             env.box.lane_cap_counts: all) counts every live lane again:
#             box-a 4/4, AT LANE CAP. BOX_PICK_COUNT_PHASE beats the cnf.
#          4. a bad BOX_PICK_COUNT_PHASE is refused (FATAL, rc != 0).
#          5. the counts object says which phases it counted (count: build).
#          6. landed (rdb 0400, SPL-8319: the lane's sha is on master, it
#             waits for its ACCEPTED) counts no more than the waits.
#          7. RED CONTROL (SPL-8319): the box's own max_lanes count ("now",
#             the BOX-0 row's live= ids, SPL-8040) skips the ids whose open
#             row is landed or waiting: 4 running, 2 of them landed / wait-go,
#             now = 2. On master it read 4 (every running id). With
#             BOX_PICK_COUNT_PHASE=all it reads 4 again.
#          8. wait-gate (SPL-8958: its gate waits for a box slot) counts as
#             build in the cap and in "now": no placement number moves. RED on
#             master: 2/4, now 1.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
REPO_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
command -v yq >/dev/null || { echo "FAIL: yq is required"; exit 1; }

T=$(mktemp -d)
export LOGIN_STATE_DIR="$T/login-state"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/spool"

cat >"$T/bin/nproc" <<'STUB'
#!/usr/bin/env bash
cat "${NPROC_FILE:?}"
STUB
chmod +x "$T/bin/nproc"
cat >"$T/bin/hub" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  fleet-load) cat "$TARGET" ;;
  box-stats) cat "$STATS" ;;
  box-beat) echo '{"rows":[]}' ;;
  lane) cat "$LANES" ;;
esac
STUB
chmod +x "$T/bin/hub"

printf 'env:\n  box:\n    lanes_per_core: 1.0\n    fleet_load:\n      box_order: [box-a, box-b]\n' >"$T/cnf.yaml"
printf 'env:\n  box:\n    lanes_per_core: 1.0\n    lane_cap_counts: all\n    fleet_load:\n      box_order: [box-a, box-b]\n' >"$T/cnf-all.yaml"
printf '{"low":50,"high":75,"box_order":["box-a","box-b"],"boxes":{},"source":"hub"}\n' >"$T/target.json"
printf 'MemTotal: 65536000 kB\nMemAvailable: 50000000 kB\nSwapTotal: 8000000 kB\nSwapFree: 8000000 kB\n' >"$T/meminfo"

# box-a: 4 cpus, load 1.0 (25%, below its low mark: first pick); box-b: 8 cpus, load 1.0
printf '4\n' >"$T/nproc.val"
printf '1.00 1.00 1.00 1/100 1000\n' >"$T/loadavg"
a_row="$(PATH="$T/bin:$PATH" NPROC_FILE="$T/nproc.val" LANE_BOX=box-a \
  LANE_LOADAVG="$T/loadavg" LANE_MEMINFO="$T/meminfo" LANE_DF_CMD="echo" bash -c '
    source "'"$PROJ_ROOT"'/src/bash/run/spl-lane-map.func.sh"
    spl_lane_box_sample "[]"
  ')"
jq -nc --argjson a "$a_row" '{since:"15m", rows:[($a + {at:"2026-12-10T06:00:00Z"}), {box:"box-b", at:"2026-12-10T06:00:00Z", load5:1.0, cpus:8}], hours:[]}' \
  >"$T/stats.json"

# lanes <phase>...: one live task lane on box-a per argument ("-" = a row with no phase field)
lanes() {
  local i=0 p rows=()
  for p in "$@"; do
    i=$((i + 1))
    if [[ "$p" == - ]]; then rows+=("{\"agent_id\":\"c-$((100 + i))\",\"agent_box\":\"box-a\",\"state\":\"live\",\"age_s\":60}")
    else rows+=("{\"agent_id\":\"c-$((100 + i))\",\"agent_box\":\"box-a\",\"state\":\"live\",\"age_s\":60,\"phase\":\"$p\"}"); fi
  done
  printf '{"fleet":"main","lanes":[%s]}\n' "$(IFS=,; echo "${rows[*]}")" >"$T/lanes.json"
}

run_pick() {
  env SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=box-desk LANE_FLEET=main LANE_HUB_CMD="$T/bin/hub" \
    TARGET="$T/target.json" STATS="$T/stats.json" LANES="$T/lanes.json" BOX_PICK_CNF="$T/cnf.yaml" \
    LANE_CI_CMD="echo 0" LANE_QUOTA_CMD="echo" PROJ_PATH="$PROJ_ROOT" APP_PATH="$REPO_ROOT" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { command -v "$1" >/dev/null; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-box-pick.func.sh"
    do_spl_box_pick'
}
pick_of() { grep '^pick=' <<<"$1" | sed 's/^pick=\([^ ]*\).*/\1/'; }
boxa() { grep '^BOX box-a ' <<<"$1"; }

# 1. RED CONTROL: 2 build + 2 wait-go on a 4-lane box
lanes build build wait-go wait-go
out="$(run_pick)"
if [[ "$(pick_of "$out")" == box-a ]] && ! grep -q 'AT LANE CAP' <<<"$out"; then
  pass "1. RED CONTROL: 2 build + 2 wait-go lanes on box-a (cap 4): the wait-go lanes do not count, pick=box-a"
else
  fail "1. a wait-go lane counts against the cap: $(boxa "$out") | $(grep '^pick=' <<<"$out")"
fi

# 2. wait-review / wait-land count as little; no phase field reads build
lanes build wait-review wait-land wait-go build
out="$(run_pick)"
[[ "$(pick_of "$out")" == box-a ]] && ! grep -q 'AT LANE CAP' <<<"$out" &&
  pass "2a. 2 build + wait-review + wait-land + wait-go (5 live rows) on a cap of 4: pick=box-a" ||
  fail "2a. waiting phases counted: $(boxa "$out") | $(grep '^pick=' <<<"$out")"
lanes - - - -
out="$(run_pick)"
[[ "$(pick_of "$out")" == box-b ]] && grep -q '^BOX box-a .*lanes 4/4 (cap 1\.0/core), AT LANE CAP: not picked$' <<<"$out" &&
  pass "2b. 4 rows with no phase field count as build: box-a 4/4 AT LANE CAP, pick=box-b" ||
  fail "2b. no-phase rows: $(boxa "$out") | $(grep '^pick=' <<<"$out")"
lanes build build build build wait-go
out="$(run_pick)"
[[ "$(pick_of "$out")" == box-b ]] && grep -q '^BOX box-a .*lanes 4/4 (cap 1\.0/core), AT LANE CAP: not picked$' <<<"$out" &&
  pass "2c. 4 build lanes still hold box-a at 4/4 (the extra wait-go lane is not counted)" ||
  fail "2c. build lanes: $(boxa "$out") | $(grep '^pick=' <<<"$out")"

# 3. the undo: count every live lane again
lanes build build wait-go wait-go
out="$(run_pick BOX_PICK_COUNT_PHASE=all)"
[[ "$(pick_of "$out")" == box-b ]] && grep -q '^BOX box-a .*lanes 4/4 (cap 1\.0/core), AT LANE CAP: not picked$' <<<"$out" &&
  pass "3a. BOX_PICK_COUNT_PHASE=all counts the wait-go lanes again: box-a 4/4, pick=box-b" ||
  fail "3a. undo by env: $(boxa "$out") | $(grep '^pick=' <<<"$out")"
out="$(run_pick BOX_PICK_CNF="$T/cnf-all.yaml")"
[[ "$(pick_of "$out")" == box-b ]] && grep -q 'lanes 4/4 (cap 1\.0/core), AT LANE CAP' <<<"$out" &&
  pass "3b. cnf env.box.lane_cap_counts: all counts every live lane" ||
  fail "3b. undo by cnf: $(boxa "$out") | $(grep '^pick=' <<<"$out")"
out="$(run_pick BOX_PICK_CNF="$T/cnf-all.yaml" BOX_PICK_COUNT_PHASE=build)"
[[ "$(pick_of "$out")" == box-a ]] && ! grep -q 'AT LANE CAP' <<<"$out" &&
  pass "3c. BOX_PICK_COUNT_PHASE=build beats the cnf's all" ||
  fail "3c. env over cnf: $(boxa "$out") | $(grep '^pick=' <<<"$out")"

# 4. a bad value is refused
out="$(run_pick BOX_PICK_COUNT_PHASE=waiting 2>&1)"; rc=$?
[[ $rc -ne 0 && "$out" == *"FATAL BOX_PICK_COUNT_PHASE"* ]] &&
  pass "4. BOX_PICK_COUNT_PHASE=waiting is refused (rc=$rc)" || fail "4. bad value (rc=$rc): $out"

# 5. the cap object names what it counted
lanes build wait-go
obj="$(env PROJ_PATH="$PROJ_ROOT" LANE_BOX_ROW_ID=BOX-0 bash -c '
  set -uo pipefail
  do_log() { echo "$*"; }
  source "'"$PROJ_ROOT"'/src/bash/run/spl-box-pick.func.sh"
  spl_box_pick_lane_cap "'"$T/cnf.yaml"'" "$(cat "'"$T/lanes.json"'")"' 2>&1)"
[[ "$(jq -c '{count, counts}' <<<"$obj" 2>/dev/null)" == '{"count":"build","counts":{"box-a":1}}' ]] &&
  pass "5. spl_box_pick_lane_cap: count=build, box-a counts 1 of 2 live rows" || fail "5. cap object: $obj"

# 6. landed gives the place back like the waits
lanes build build landed landed
out="$(run_pick)"
[[ "$(pick_of "$out")" == box-a ]] && ! grep -q 'AT LANE CAP' <<<"$out" &&
  pass "6. 2 build + 2 landed lanes on box-a (cap 4): landed does not count, pick=box-a" ||
  fail "6. landed counted: $(boxa "$out") | $(grep '^pick=' <<<"$out")"

# 7. the box's own max_lanes count ("now") skips landed and waiting lanes
row7() { printf '{"agent_id":"%s","agent_box":"box-a","state":"live","age_s":%s,"phase":"%s","scope":"%s"}' "$@"; }
printf '{"fleet":"main","lanes":[%s,%s,%s,%s,%s]}\n' "$(row7 BOX-0 30 build 'mem_kb=1 cli=claude live=c-101,c-102,c-103,c-104')" \
  "$(row7 c-101 60 build '')" "$(row7 c-102 60 build '')" "$(row7 c-103 60 landed '')" "$(row7 c-104 60 wait-go '')" >"$T/lanes.json"
now_of() {
  env PROJ_PATH="$PROJ_ROOT" LANE_BOX_ROW_ID=BOX-0 "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-box-pick.func.sh"
    spl_box_pick_lane_cap "'"$T/cnf.yaml"'" "$(cat "'"$T/lanes.json"'")"' 2>&1 | jq -c '.now' 2>/dev/null
}
got="$(now_of)"
[[ "$got" == '{"box-a":2}' ]] &&
  pass "7a. RED CONTROL: max_lanes count of 4 running (2 build, 1 landed, 1 wait-go): now box-a 2" ||
  fail "7a. the max_lanes count counts landed / waiting lanes: now $got, want {\"box-a\":2}"
got="$(now_of BOX_PICK_COUNT_PHASE=all)"
[[ "$got" == '{"box-a":4}' ]] &&
  pass "7b. BOX_PICK_COUNT_PHASE=all: now box-a 4 again (the undo)" || fail "7b. undo: now $got, want {\"box-a\":4}"

# 8. wait-gate counts as build
lanes build build wait-gate wait-gate
out="$(run_pick)"
[[ "$(pick_of "$out")" == box-b ]] && grep -q '^BOX box-a .*lanes 4/4 (cap 1\.0/core), AT LANE CAP: not picked$' <<<"$out" &&
  pass "8a. 2 build + 2 wait-gate: box-a 4/4 AT LANE CAP, pick=box-b" || fail "8a. $(boxa "$out") | $(grep '^pick=' <<<"$out")"
printf '{"fleet":"main","lanes":[%s,%s,%s,%s]}\n' "$(row7 BOX-0 30 build 'mem_kb=1 cli=claude live=c-101,c-102,c-103')" \
  "$(row7 c-101 60 build '')" "$(row7 c-102 60 wait-gate '')" "$(row7 c-103 60 wait-go '')" >"$T/lanes.json"
got="$(now_of)"
[[ "$got" == '{"box-a":2}' ]] && pass "8b. now counts build + wait-gate, not wait-go: 2" || fail "8b. now $got, want {\"box-a\":2}"

echo
if (( fails == 0 )); then echo "ALL PASS"; exit 0; fi
echo "$fails FAILED"; exit 1
