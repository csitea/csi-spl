#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_plan_rows_parallel_place (spec 193 4.7 O1, row B7) places
#          every row of a plan that can run now, in one sweep.
#   1. RED CONTROL: rows that share a path are never placed together: B2
#      (a/x.sh, also B1's) is HELD on row B1; B4 (docs/sub/f.md, under B3's
#      docs/) is HELD on row B3; disjoint B1 and B3 are placed
#   2. an after that is a row of the plan and has not landed holds the row
#      (B5 waits on B1); an after key that has landed frees it (B6, SPL-77)
#   3. a row whose own work has landed is LANDED and frees its paths (B0
#      landed, B6 shares its c/z.sh and is still placed)
#   4. lane-map.sh --check: exit 3 holds on the lane it names, exit 4
#      (unknown lanes) and exit 5 (LOCAL-ONLY) hold too, never free
#   5. DRY_RUN=1 (the default) enqueues nothing and prints each call;
#      DRY_RUN=0 enqueues exactly the free rows, in file order
#   6. a refused enqueue is FAILED, rc 1, and the rows after it still run
#   7. a malformed rows file (5 fields, a bad class, a bad ask id) refuses
#      before anything is placed; no PLAN_ROWS_FILE refuses (required)
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }
has() { [[ "$3" == *"$2"* ]] && pass "$1" || fail "$1" "no '$2' in: $3"; }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cat >"$T/lane-map" <<'EOF'
#!/usr/bin/env bash
p="$2"
case "$p" in
  *owned/*) echo "owned/q.sh: c-900@box c-900-other-lane (branch c-900-other-lane)"; exit 3 ;;
  *unknown/*) echo "unknown: c-901@box c-901-rotate has no files recorded; ask it or read its brief"; exit 4 ;;
  *local/*) echo "LOCAL-ONLY: the hub did not answer"; exit 5 ;;
esac
exit 0
EOF
cat >"$T/landed" <<EOF
#!/usr/bin/env bash
grep -qxF -- "\$1" "$T/landed.txt"
EOF
cat >"$T/enqueue" <<EOF
#!/usr/bin/env bash
printf '%s %s %s\n' "\$1" "\$2" "\$3" >>"$T/enqueued.txt"
[[ "\$3" != *refuse* ]] || { echo "FATAL ask not queued: planted refusal"; exit 1; }
EOF
chmod +x "$T/lane-map" "$T/landed" "$T/enqueue"
printf 's-b0\nSPL-77\n' >"$T/landed.txt"

{
  printf '# row\tplacement\tclass\task\tafter\tpaths\n'
  printf 'B0\tclaude:s-b0\tfeature\t00000000\t-\tc/z.sh\n'
  printf 'B1\tclaude:s-b1\tfeature\taaaaaaaa\t-\ta/x.sh,a/y.sh\n'
  printf 'B2\tclaude:s-b2\tfeature\tbbbbbbbb\t-\ta/x.sh\n'
  printf 'B3\tagy:s-b3\tfeature\tcccccccc\t-\tdocs/\n'
  printf 'B4\tclaude:s-b4\tbug\tdddddddd\t-\tdocs/sub/f.md\n'
  printf 'B5\tclaude:s-b5\tfeature\teeeeeeee\tB1\tb/z.sh\n'
  printf 'B6\tclaude:s-b6\tfeature\tffffffff\tSPL-77\tc/z.sh\n'
  printf 'B7\tclaude:s-b7\tfeature\t11111111\t-\towned/q.sh\n'
  printf 'B8\tclaude:s-b8\tfeature\t22222222\t-\tunknown/q.sh\n'
  printf 'B9\tclaude:s-b9\tfeature\t33333333\t-\tlocal/q.sh\n'
} >"$T/plan.tsv"

run_plan() {  # extra env...
  (cd "$PROJ_ROOT" && env PLAN_LANE_MAP_CMD="$T/lane-map" PLAN_LANDED_CMD="$T/landed" PLAN_ENQUEUE_CMD="$T/enqueue" \
    RUN_STDOUT_IS_DATA=1 "$@" ./run -a do_spl_plan_rows_parallel_place 2>&1)
}
line() { grep -P "^[A-Z]+\t$1\t" <<<"$2" | cut -f1,4; }

# 1-5 (dry run)
rm -f "$T/enqueued.txt"
out="$(run_plan PLAN_ROWS_FILE="$T/plan.tsv")"; rc=$?
[[ $rc == 0 ]] && pass "5. the dry run exits 0" || fail "5. dry run rc $rc" "$out"
[[ "$(line B2 "$out")" == $'HELD\twaits on row B1 (shares a/x.sh)' ]] && pass "1. RED CONTROL: B2 shares a/x.sh with B1: held on row B1" || fail "1. B2" "$out"
[[ "$(line B4 "$out")" == $'HELD\twaits on row B3 (shares docs/sub/f.md)' ]] && pass "1. B4 lies under B3's docs/: held on row B3" || fail "1. B4" "$out"
[[ "$(line B1 "$out" | cut -f1)" == PLACE && "$(line B3 "$out" | cut -f1)" == PLACE ]] && pass "1. disjoint B1 and B3 are placed" || fail "1. B1/B3" "$out"
[[ "$(line B5 "$out")" == $'HELD\twaits on B1 (not landed on origin/master)' ]] && pass "2. B5 waits on row B1, not landed" || fail "2. B5" "$out"
[[ "$(line B6 "$out" | cut -f1)" == PLACE ]] && pass "2+3. B6: after SPL-77 landed, its c/z.sh freed by landed B0: placed" || fail "2. B6" "$out"
[[ "$(line B0 "$out" | cut -f1)" == LANDED ]] && pass "3. B0's own work landed: LANDED" || fail "3. B0" "$out"
has "4. exit 3 holds on the lane it names" $'HELD\tB7\tclaude:s-b7\twaits on lane owned/q.sh: c-900@box c-900-other-lane' "$out"
has "4. exit 4 holds, naming the unknown lane" $'HELD\tB8\tclaude:s-b8\tlane map exit 4: lanes with no recorded files may own it, ask them first: c-901@box' "$out"
has "4. exit 5 holds" $'HELD\tB9\tclaude:s-b9\tlane map exit 5: LOCAL-ONLY' "$out"
has "5. the dry run prints the enqueue call" 'DRY_RUN=1: ASK_ID=aaaaaaaa SPAWN_CLASS=feature SPAWN_PLACE=claude:s-b1 ./run -a do_spl_spawn_enqueue' "$out"
has "5. the TOTAL" $'TOTAL\trows=10\tplace=3\theld=6\tlanded=1\tdry_run=1' "$out"
[[ ! -e "$T/enqueued.txt" ]] && pass "5. DRY_RUN=1 enqueued nothing" || fail "5. dry run enqueued" "$(cat "$T/enqueued.txt")"

# 5. DRY_RUN=0
out="$(run_plan PLAN_ROWS_FILE="$T/plan.tsv" DRY_RUN=0)"; rc=$?
want=$'aaaaaaaa feature claude:s-b1\ncccccccc feature agy:s-b3\nffffffff feature claude:s-b6'
[[ $rc == 0 && "$(cat "$T/enqueued.txt" 2>/dev/null)" == "$want" ]] && pass "5. DRY_RUN=0 enqueues exactly B1, B3, B6 in order" || fail "5. DRY_RUN=0 rc $rc" "$(cat "$T/enqueued.txt" 2>/dev/null) | $out"

# 6. a refused enqueue
rm -f "$T/enqueued.txt"
printf 'R1\tclaude:s-refuse\tfeature\t44444444\t-\tr/1.sh\nR2\tclaude:s-after\tfeature\t55555555\t-\tr/2.sh\n' >"$T/refuse.tsv"
out="$(run_plan PLAN_ROWS_FILE="$T/refuse.tsv" DRY_RUN=0)"; rc=$?
[[ $rc == 1 ]] && has "6. a refused enqueue is FAILED, rc 1" $'FAILED\tR1' "$out" && has "6. the next row still runs" $'PLACE\tR2\tclaude:s-after\tqueued (ask 55555555)' "$out" || fail "6. rc $rc" "$out"

# 7. malformed
rm -f "$T/enqueued.txt"
for bad in $'X\tclaude:s-x\tfeature\t66666666\t-' $'X\tclaude:s-x\tchore\t66666666\t-\tx' $'X\tclaude:s-x\tfeature\tnot-an-id\t-\tx'; do
  { printf 'B1\tclaude:s-b1\tfeature\taaaaaaaa\t-\ta/x.sh\n'; printf '%s\n' "$bad"; } >"$T/bad.tsv"
  out="$(run_plan PLAN_ROWS_FILE="$T/bad.tsv" DRY_RUN=0)"; rc=$?
  [[ $rc != 0 && ! -e "$T/enqueued.txt" ]] && grep -q 'FATAL .*bad.tsv line 2' <<<"$out" && pass "7. malformed line 2 refused, nothing placed ($(grep -o 'line 2: .*' <<<"$out" | cut -c1-50))" || fail "7. rc $rc" "$out"
done
out="$(run_plan)"; rc=$?
[[ $rc != 0 ]] && has "7. no PLAN_ROWS_FILE refuses" "PLAN_ROWS_FILE" "$out" || fail "7. no file rc $rc" "$out"

echo
[ "$fails" -eq 0 ] && { echo "ALL PASS"; exit 0; } || { echo "$fails FAILED"; exit 1; }
