#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-7641 item A — per-core lane cap (env.box.lanes_per_core x nproc)
#          in do_spl_box_pick and spl-spawn-place.
#          Uses a stubbed nproc (feeding spl_lane_box_sample -> box_stats.cpus)
#          and a stubbed hub lane registry (LANES).
#          1. Under cap: live lanes < lanes_per_core x nproc -> picked; BOX-0,
#             done rows and stale rows (>= LANE_RECENT_S) do not count.
#          2. At cap on first box: skipped with count on its BOX line, lane
#             spills over to the next box with room.
#          3. Every box at cap: pick=hold naming every box's live/cap count
#             and lanes_per_core.
#          4. Fractional env.box.lanes_per_core (0.5) from cnf, plus live cnf
#             all.env.yaml / dev.env.json / prd.env.json parity check (by value).
#          5. BOX_PICK_LANES_PER_CORE override (0 disables; bad value FATAL).
#          6. Review seat bypass (BOX_PICK_REVIEW_SEAT=1 + review_seat_overflow_pct):
#             passes the per-core lane cap and keeps the CPU overflow bypass.
#          7. Mixed hold: one box at lane cap, another past CPU overflow ->
#             pick=hold naming both overflow and the capped box's count.
#          8. spl-spawn-place: spl_spawn_place_pin_full holds a plain pinned
#             row on AT LANE CAP; spl_spawn_place_seat_past lets a logged
#             review seat pass a per-core lane cap hold; hold class is lane cap.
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
mkdir -p "$T/bin" "$T/spool" "$T/briefs"

# Stubbed nproc reading from $T/nproc.val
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

printf 'env:\n  box:\n    lanes_per_core: 1.0\n    fleet_load:\n      box_order: [box-a, box-b]\n      review_seat_overflow_pct: 300\n' >"$T/cnf.yaml"
printf '{"low":50,"high":75,"box_order":["box-a","box-b"],"boxes":{},"source":"hub"}\n' >"$T/target.json"
printf '1.00 1.00 1.00 1/100 1000\n' >"$T/loadavg"
printf 'MemTotal: 65536000 kB\nMemAvailable: 50000000 kB\nSwapTotal: 8000000 kB\nSwapFree: 8000000 kB\n' >"$T/meminfo"

# Build box-a stats row using spl_lane_box_sample with stubbed nproc on PATH.
make_stats() { # BOX_A_LOAD BOX_A_NPROC BOX_B_LOAD BOX_B_CPUS
  local a_row
  printf '%s\n' "$2" >"$T/nproc.val"
  printf '%s %s %s 1/100 1000\n' "$1" "$1" "$1" >"$T/loadavg"
  a_row="$(PATH="$T/bin:$PATH" NPROC_FILE="$T/nproc.val" LANE_BOX=box-a \
    LANE_LOADAVG="$T/loadavg" LANE_MEMINFO="$T/meminfo" LANE_DF_CMD="echo" bash -c '
      source "'"$PROJ_ROOT"'/src/bash/run/spl-lane-map.func.sh"
      spl_lane_box_sample "[]"
    ')"
  jq -nc --argjson a "$a_row" --argjson bl "$3" --argjson bc "$4" \
    '{since:"15m", rows:[($a + {at:"2026-12-10T06:00:00Z"}), {box:"box-b", at:"2026-12-10T06:00:00Z", load5:$bl, cpus:$bc}], hours:[]}' \
    >"$T/stats.json"
}

# Build stubbed hub lane registry with NA live lanes on box-a, NB live lanes on box-b,
# plus optional EXTRA raw JSON entries (done, BOX-0, stale).
make_lanes() { # NA NB [EXTRA_JSON]
  local na="$1" nb="$2" extra="${3:-[]}"
  jq -nc --argjson na "$na" --argjson nb "$nb" --argjson ex "$extra" '
    {fleet:"main", lanes:(
      [range(1; $na + 1) | {agent_id:"c-\(100 + .)", agent_box:"box-a", state:"live", age_s:60}]
      + [range(1; $nb + 1) | {agent_id:"c-\(200 + .)", agent_box:"box-b", state:"live", age_s:60}]
      + $ex
    )}' >"$T/lanes.json"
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

# 1. Under cap (3/4 task lanes on box-a, plus role seats c-001/c-003/g-002, standing Seat brief seats,
#    BOX-0, duplicate id, done and stale live rows) -> box-a (none of those inflate the lane cap)
make_stats 1.0 4 1.0 8
make_lanes 3 0 '[
  {"agent_id":"BOX-0","agent_box":"box-a","state":"live","age_s":10,"scope":"mem_kb=1"},
  {"agent_id":"c-001","agent_box":"box-a","state":"live","age_s":20,"scope":"role c-001 (rotation 1)"},
  {"agent_id":"c-003","agent_box":"box-a","state":"live","age_s":20,"scope":"seat c-003 (restart 1)"},
  {"agent_id":"g-002","agent_box":"box-a","state":"live","age_s":20,"scope":""},
  {"agent_id":"c-028","agent_box":"box-a","state":"live","age_s":20,"scope":"Seat brief: standing topic seat"},
  {"agent_id":"c-040","agent_box":"box-a","state":"live","age_s":20,"scope":"seat c-040 (restart 2)"},
  {"agent_id":"c-101","agent_box":"box-a","state":"live","age_s":30,"scope":"Lane brief: duplicate"},
  {"agent_id":"c-190","agent_box":"box-a","state":"done","age_s":10,"scope":"Lane brief: done"},
  {"agent_id":"c-191","agent_box":"box-a","state":"live","age_s":9000,"scope":"Lane brief: stale"}
]'
out="$(run_pick)"
if [[ "$(pick_of "$out")" == box-a ]] && ! grep -q 'AT LANE CAP' <<<"$out"; then
  pass "1. box-a at 3/4 task lanes (ignoring role seats, Seat brief standing seats, BOX-0, dup, done, stale) -> pick=box-a"
else
  fail "1. under cap: $out"
fi

# 2. At cap on box-a (4/4 via stubbed nproc=4) -> spills over to box-b (3/8)
make_lanes 4 3
out="$(run_pick)"
if [[ "$(pick_of "$out")" == box-b ]] \
  && grep -q '^BOX box-a .*lanes 4/4 (cap 1\.0/core), AT LANE CAP: not picked$' <<<"$out"; then
  pass "2. box-a at 4/4 (1.0 x stubbed nproc 4) -> skipped with count, pick=box-b"
else
  fail "2. spillover: $out"
fi

# 3. Every box at cap (box-a 4/4, box-b 8/8) -> pick=hold naming both counts
make_lanes 4 8
out="$(run_pick)"; rc=$?
if [[ $rc -eq 0 && "$(pick_of "$out")" == hold ]] \
  && grep -q 'per-core lane cap (box-a 4/4, box-b 8/8; lanes_per_core 1\.0)' <<<"$out"; then
  pass "3. every box at cap (4/4, 8/8) -> pick=hold naming counts and lanes_per_core"
else
  fail "3. all capped (rc=$rc): $out"
fi

# 4. Fractional env.box.lanes_per_core (0.5) from cnf: nproc=4 -> cap=2
printf 'env:\n  box:\n    lanes_per_core: 0.5\n    fleet_load:\n      box_order: [box-a, box-b]\n' >"$T/cnf-half.yaml"
make_lanes 2 4
out="$(run_pick BOX_PICK_CNF="$T/cnf-half.yaml")"
if [[ "$(pick_of "$out")" == hold ]] \
  && grep -q 'per-core lane cap (box-a 2/2, box-b 4/4; lanes_per_core 0\.5)' <<<"$out"; then
  pass "4a. cnf lanes_per_core=0.5 (nproc=4 -> cap 2, nproc=8 -> cap 4) holds at 2/2 and 4/4"
else
  fail "4a. cnf 0.5: $out"
fi
make_lanes 1 4
out="$(run_pick BOX_PICK_CNF="$T/cnf-half.yaml")"
if [[ "$(pick_of "$out")" == box-a ]]; then
  pass "4b. cnf lanes_per_core=0.5 with box-a at 1/2 -> pick=box-a"
else
  fail "4b. cnf 0.5 under: $out"
fi
# 4c. The three cnf files hold the number 1, compared by value: the yq that renders
#     <env>.env.json may print 1.0 as 1. Empty, null, text or another number fails.
cnf_lanes_ok() { # CNF_DIR -> rc 0 when all three are 1; prints the raw values
  local all dev prd v
  all="$(yq -r '.env.box.lanes_per_core // ""' "$1/all.env.yaml")"
  dev="$(jq -r '.env.box.lanes_per_core // ""' "$1/dev.env.json")"
  prd="$(jq -r '.env.box.lanes_per_core // ""' "$1/prd.env.json")"
  echo "all=$all dev=$dev prd=$prd"
  for v in "$all" "$dev" "$prd"; do
    [[ "$v" =~ ^[0-9]+(\.[0-9]+)?$ ]] && jq -en "$v == 1" >/dev/null || return 1
  done
}
CNF_LIVE="$REPO_ROOT/csi-spl-cnf/csi-spl"
if vals="$(cnf_lanes_ok "$CNF_LIVE")"; then
  pass "4c. live cnf all.env.yaml and rendered dev / prd carry env.box.lanes_per_core 1 ($vals)"
else
  fail "4c. cnf values: $vals"
fi
# 4d. The same check on a copy of the cnf with another dev value: 1, 1.0, 1.00 pass, the rest fail
mkdir -p "$T/cnf4"
cp "$CNF_LIVE/all.env.yaml" "$CNF_LIVE/prd.env.json" "$T/cnf4/"
for c in 1:ok 1.0:ok 1.00:ok 0.5:bad 2:bad 10:bad '"":bad' null:bad '"null":bad' '"one":bad' missing:bad; do
  v="${c%:*}"; got=bad
  if [[ "$v" == missing ]]; then echo '{"env":{"box":{}}}'; else echo "{\"env\":{\"box\":{\"lanes_per_core\":$v}}}"; fi >"$T/cnf4/dev.env.json"
  vals="$(cnf_lanes_ok "$T/cnf4")" && got=ok
  if [[ "$got" == "${c##*:}" ]]; then pass "4d. dev lanes_per_core $v -> $got"; else fail "4d. dev lanes_per_core $v -> $got: $vals"; fi
done

# 5. BOX_PICK_LANES_PER_CORE override (0 disables; invalid refused)
make_lanes 4 8
out="$(run_pick BOX_PICK_LANES_PER_CORE=0)"
if [[ "$(pick_of "$out")" == box-a ]]; then
  pass "5a. CONTROL BOX_PICK_LANES_PER_CORE=0 disables the per-core cap -> pick=box-a"
else
  fail "5a. disable override: $out"
fi
out="$(run_pick BOX_PICK_LANES_PER_CORE=bogus 2>&1)"; rc=$?
if [[ $rc -ne 0 && "$out" == *"FATAL BOX_PICK_LANES_PER_CORE"* ]]; then
  pass "5b. invalid BOX_PICK_LANES_PER_CORE is refused (rc=$rc)"
else
  fail "5b. invalid override (rc=$rc): $out"
fi

# 6. Review seat bypass in do_spl_box_pick (BOX_PICK_REVIEW_SEAT=1 + review_seat_overflow_pct)
make_stats 1.0 4 1.0 8
make_lanes 4 8
out="$(run_pick BOX_PICK_REVIEW_SEAT=1)"
if [[ "$(pick_of "$out")" == box-a ]] && ! grep -q 'AT LANE CAP' <<<"$out"; then
  pass "6a. BOX_PICK_REVIEW_SEAT=1 bypasses per-core lane cap on 4/4, 8/8 -> pick=box-a"
else
  fail "6a. review bypass: $out"
fi
# Review seat still respects CPU overflow until BOX_PICK_OVERFLOW=300 (review_seat_overflow_pct)
make_stats 6.4 4 16.0 8  # box-a 160% (>= 150% overflow, < 225% seat overflow at 300%), box-b 200%
make_lanes 4 8
out200="$(run_pick BOX_PICK_REVIEW_SEAT=1 BOX_PICK_OVERFLOW=200)"
out300="$(run_pick BOX_PICK_REVIEW_SEAT=1 BOX_PICK_OVERFLOW=300)"
if [[ "$(pick_of "$out200")" == hold && "$(pick_of "$out300")" == box-a ]]; then
  pass "6b. review seat at 160% CPU holds at BOX_PICK_OVERFLOW=200 and places at 300 (review_seat_overflow_pct)"
else
  fail "6b. review overflow: 200=$out200 | 300=$out300"
fi

# 7. Mixed holds:
# 7a. box-a at lane cap (low CPU), box-b under lane cap (past CPU overflow)
make_stats 1.0 4 12.8 8  # box-a 25%, box-b 160% (>= 150% overflow)
make_lanes 4 2
out="$(run_pick)"
if [[ "$(pick_of "$out")" == hold ]] \
  && grep -q 'overflow mark (200% of its high)' <<<"$out" \
  && grep -q 'per-core lane cap (box-a 4/4)' <<<"$out"; then
  pass "7a. mixed hold (box-a 4/4 lane cap, box-b past CPU overflow) names both overflow and box-a 4/4"
else
  fail "7a. mixed hold: $out"
fi
# 7b. every box at lane cap AND box-b also past CPU overflow -> hold reason names BOTH (W2)
make_stats 1.0 4 16.0 8  # box-a 25%, box-b 200% (>= 150% overflow)
make_lanes 4 8
out="$(run_pick)"
if [[ "$(pick_of "$out")" == hold ]] \
  && grep -q 'per-core lane cap (box-a 4/4, box-b 8/8; lanes_per_core 1\.0); also past overflow mark (200% of high): box-b 200% >= 150%' <<<"$out"; then
  pass "7b. all boxes at lane cap with box-b also past CPU overflow names both lane cap and box-b 200% >= 150%"
else
  fail "7b. all-capped + overflow: $out"
fi

# 8. spl-spawn-place integration (pin_full, seat_past, hold_class)
printf '# Lane brief: R7 reviewer for SPL-7641, review only\n' >"$T/briefs/r7-reviewer.md"
printf '# Lane brief: plain coding task\n' >"$T/briefs/plain-task.md"
cat >"$T/bin/pick-seat" <<'STUB'
#!/usr/bin/env bash
if [ "${BOX_PICK_REVIEW_SEAT:-0}" = 1 ] && [ "${BOX_PICK_OVERFLOW:-200}" -ge 300 ]; then
  echo "BOX box-a  load5 1.0  cpus 4  25%  under  band 50..75 (fleet)  <- pick"
  echo "pick=box-a reason=box-a is the first box in order below its low mark (25% < 50%)"
else
  echo "BOX box-a  load5 1.0  cpus 4  25%  under  band 50..75 (fleet)  lanes 4/4 (cap 1.0/core), AT LANE CAP: not picked"
  echo "pick=hold reason=every box with a sample is at its per-core lane cap (box-a 4/4; lanes_per_core 1.0): queue the lane, spawn nothing"
fi
STUB
chmod +x "$T/bin/pick-seat"

out8="$(env SPOOL_ROOT="$T/spool" SPAWN_PLACE_BRIEF_DIR="$T/briefs" SPAWN_PLACE_CNF="$T/cnf.yaml" \
  SPAWN_PLACE_PICK_CMD="$T/bin/pick-seat" PROJ_PATH="$PROJ_ROOT" APP_PATH="$REPO_ROOT" bash -c '
  set -uo pipefail
  do_log() { echo "$*" >&2; }
  source "'"$PROJ_ROOT"'/src/bash/run/spl-spawn-place.func.sh"
  spl_spawn_place_agy_not_in() { return 0; }
  why="the fleet load target says hold reason=every box with a sample is at its per-core lane cap (box-a 4/4; lanes_per_core 1.0): queue the lane, spawn nothing"
  pin_out="BOX box-a  load5 1.0  cpus 4  25%  under  band 50..75 (fleet)  lanes 4/4 (cap 1.0/core), AT LANE CAP: not picked"
  echo "PIN=$(spl_spawn_place_pin_full box-a "$pin_out" || echo FREE)"
  echo "CLS=$(spl_spawn_place_hold_class "$why")"
  echo "SEAT=$(spl_spawn_place_seat_past claude:r7-reviewer "$why" || echo HELD)"
  echo "PLAIN=$(spl_spawn_place_seat_past claude:plain-task "$why" || echo HELD)"
')"
if grep -q '^PIN=box box-a lanes 4/4 (cap 1\.0/core), AT LANE CAP: not picked$' <<<"$out8" \
  && grep -q '^CLS=lane cap$' <<<"$out8" \
  && grep -q '^SEAT=box-a ' <<<"$out8" \
  && grep -q '^PLAIN=HELD$' <<<"$out8"; then
  pass "8. spl-spawn-place: pin_full holds AT LANE CAP, hold_class=lane cap, review seat bypasses via review_seat_overflow_pct, plain task held"
else
  fail "8. spl-spawn-place: $out8"
fi

echo "spl-box-pick-lanes-per-core: $fails failure(s)"
[[ "$fails" -eq 0 ]]
