#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_report_lane_shares (SPL-8315) -- per part runs, PASS %, slot
#          waits, wait hours and p50 / p90 from the gate's PART lines inside a
#          window, then the box from sysstat over all samples and over the
#          samples a slot wait overlaps.
#   1. orc: 4 runs (3 PASS 100/200/300 s, 1 FAIL), 2 waited 1800 s each ->
#      runs 4, pass 75.0 %, waited 2, 1.00 h, p50 200, p90 300
#   2. PASS-cached / SKIP-untouched / NOT-RUN (SPL-9449) lines are not runs; a line outside the
#      window does not count at all
#   3. TOTAL sums every part's runs and waits
#   4. sysstat (sadf stubbed): 3 samples, 2 inside the window, one of them
#      overlaps a slot wait -> "all" averages 2, "waited" is that one
#   5. no sysstat dir -> the parts table alone, no box rows
#   6. an unreadable log or a bad window -> rc 2
#   RED CONTROL (2026-12-17): with the ran filter removed (cached and
#   skipped lines counted as runs) cases 1, 2, 3, 5 FAIL.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
# shellcheck source=../run/report-lane-shares.func.sh
. "$PROJ_ROOT/src/bash/run/report-lane-shares.func.sh"
fails=0
tmp_dir
check() { [[ "$3" == "$2" ]] && pass "$1" || fail "$1 -- want '$2', got '$3'"; }
row() { awk -v p="$1" '$1 == p { $1 = $1; print }' <<<"$2"; }

L="$T/pre-push.log"
cat >"$L" <<'EOF'
2026-12-01T00:00:00Z a PART orc PASS 999s tree=/x HEAD=1 tier=fast slot-wait=9999s
2026-12-10T01:00:00Z a PART orc PASS 100s tree=/x HEAD=1 tier=fast slot-wait=1800s
2026-12-10T02:00:00Z a PART orc PASS 300s tree=/x HEAD=1 tier=fast
2026-12-10T03:00:00Z a PART orc PASS 200s tree=/x HEAD=1 tier=fast slot-wait=1800s
2026-12-10T04:00:00Z a PART orc FAIL 50s tree=/x HEAD=1 tier=fast rc=1
2026-12-10T05:00:00Z a PART orc PASS-cached 0s tree=/x HEAD=1 tier=fast
2026-12-10T05:00:01Z a PART hygiene SKIP-untouched 0s tree=/x HEAD=1 tier=fast
2026-12-10T04:00:01Z a PART orc NOT-RUN 0s tree=/x HEAD=1 tier=fast stopped-after-FAIL=iac
2026-12-10T05:00:02Z a PART hygiene PASS 3s tree=/x HEAD=1 tier=fast
EOF
# sadf: one CSV per activity; three 10-min samples, 00:30 overlaps the orc
# wait that ended at 00:58:20 (01:00:00 - 100 s) and began 1800 s before it
mkdir -p "$T/sa" "$T/bin"; : >"$T/sa/sa10"
cat >"$T/bin/sadf" <<'EOF'
#!/bin/bash
a="${*: -1}"; [[ "${*: -2:1}" == -q ]] && a="q$a"
for t in "2026-12-09 23:50:00" "2026-12-10 00:30:00" "2026-12-10 06:00:00"; do
  case "$a" in
    -u) echo "box;600;$t UTC;-1;10;0;10;0;0;50.00" ;;
    -r) echo "box;600;$t UTC;1000;41943040;0;0;0;0;0;0;0;0;0" ;;
    qMEM) echo "box;600;$t UTC;0;0;0;0;2.00;0;0;0" ;;
    -S) echo "box;600;$t UTC;0;0;5.00;0;0" ;;
  esac
done
EOF
chmod +x "$T/bin/sadf"
export PATH="$T/bin:$PATH"
W=(LANE_SHARES_SINCE=2026-12-10T00:00:00Z LANE_SHARES_UNTIL=2026-12-10T23:59:59Z)

out="$(env "${W[@]}" LANE_SHARES_LOGS="$L" LANE_SHARES_SAR_DIR="$T/sa" bash -c ". '$PROJ_ROOT/src/bash/run/report-lane-shares.func.sh'; do_report_lane_shares")"
check "1. orc row" "orc 4 75.0 2 1.00 200 300" "$(row orc "$out")"
check "2. hygiene: 1 run, the skip is no run" "hygiene 1 100.0 0 0.00 3 3" "$(row hygiene "$out")"
check "3. TOTAL" "TOTAL 5 80.0 2 1.00" "$(row TOTAL "$out")"
check "4. all samples (00:30, 06:00 in the window)" "all 2 50.0 40.0 40.0 2.00 5.00" "$(row all "$out")"
check "4. the waited sample" "waited 1 50.0 40.0 40.0 2.00 5.00" "$(row waited "$out")"

out="$(env "${W[@]}" LANE_SHARES_LOGS="$L" LANE_SHARES_SAR_DIR="$T/none" bash -c ". '$PROJ_ROOT/src/bash/run/report-lane-shares.func.sh'; do_report_lane_shares")"
check "5. no sysstat: no box rows" "" "$(row all "$out")"
check "5. the parts table still" "orc 4 75.0 2 1.00 200 300" "$(row orc "$out")"

LANE_SHARES_LOGS="$T/missing.log" do_report_lane_shares >/dev/null 2>&1; check "6. unreadable log -> rc 2" 2 "$?"
LANE_SHARES_LOGS="$L" LANE_SHARES_SINCE=yesterday do_report_lane_shares >/dev/null 2>&1; check "6. bad window -> rc 2" 2 "$?"

[[ "$fails" -eq 0 ]] || { echo "report-lane-shares: $fails failure(s)"; exit 1; }
echo "report-lane-shares: all passed"
