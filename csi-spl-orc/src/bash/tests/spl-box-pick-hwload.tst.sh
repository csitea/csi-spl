#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9075 - spawn admission by the box's hardware load (spec 122
#          section 15.6, cnf env.box.hwload, lib/bash/funcs/spl-box-hwload.func.sh),
#          offline: a stubbed hub, a stubbed hwload, a synthetic cnf.
#          1. OFF is today's pick byte for byte: no key, enabled: false and
#             HWLOAD_ENABLED=0 over enabled: true print the same lines.
#          2. THROTTLE on this box: not picked, the other box takes the lane
#             (RED CONTROL: off, this box, first in order, takes it).
#          3. HOLD on this box: not picked for a new lane; a logged review
#             seat passes it.  4. THROTTLE holds a review seat too.
#          5. SCALE_UP: admitted, the pick is today's.
#          6. another box by the hw= of its BOX-0 row; an old hw= is no reading.
#          7. every box held -> pick=hold naming each.
#          8. a missing hwload: one WARN line with the reason, today's rule.
#          9. a failing hwload: one WARN line with its error, today's rule.
#          10. hwload runs with -n/-every and the cnf's PSI marks (5 / 15 kept).
#          11. the cache: a reading younger than max_age_s is not taken again.
#          12. the BOX-0 row carries hw= from the cache.
#          13. a bad cnf value is FATAL; 14. the live cnf reads 5.0 / 15.0.
#          15. hwload builds from source with build.sh SPOOL_BUILD_PKG.
#          16. the install path (HWLOAD_BIN unset, stubbed spl_host_spool_verdict
#              / _build): build -> SPOOL_BUILD_PKG=./cmd/hwload into
#              $SPL_STATE_DIR/bin/hwload; keep -> no build; refuse -> no build,
#              one WARN naming the verdict; no SPL_STATE_DIR / no verdict
#              function -> one WARN each.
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
  lane) cat "$LANES" ;;
esac
STUB
# the hwload stub: logs its argv, prints HW_LINES (or fails with HW_RC)
cat >"$T/bin/hwload" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$HW_LOG"
[[ "${HW_RC:-0}" == 0 ]] || { echo "hwload: open /proc/pressure/memory: permission denied" >&2; exit "$HW_RC"; }
printf '%s\n' "${HW_LINES:-}"
STUB
chmod +x "$T/bin/hub" "$T/bin/hwload"
echo '{"rows":[]}' >"$T/beats.json"
echo '{"low":50,"high":75,"box_order":["box-a","box-b"],"boxes":{},"source":"hub"}' >"$T/target.json"
jq -nc '{rows: [{box: "box-a", at: "2026-12-22T10:00:00Z", load5: 1, cpus: 32, mem_avail_kb: 60000000, disks: []},
               {box: "box-b", at: "2026-12-22T10:00:00Z", load5: 10, cpus: 32, mem_avail_kb: 60000000, disks: []}], hours: []}' >"$T/stats.json"
NOW=$(date +%s)
# lanes [BOX_B_HW_SCOPE]: no live lanes; box-b's BOX-0 row with that hw= (none = no row)
lanes() {
  jq -nc --arg hw "${1:-}" '{fleet: "main", lanes: (if $hw == "" then [] else
    [{agent_id: "BOX-0", agent_box: "box-b", state: "live", age_s: 30, scope: "mem_kb=60000000 \($hw) live="}] end)}' >"$T/lanes.json"
}
# cnf [HWLOAD flow map]
cnf() {
  printf 'env:\n  box:\n    fleet_load:\n      box_order: [box-a, box-b]\n' >"$T/cnf.yaml"
  [[ -z "${1:-}" ]] || printf '    hwload: %s\n' "$1" >>"$T/cnf.yaml"
}
line() {  # ACTION PCT [PSI_MEM]
  printf '{"hw_load_pct":%s,"cpu_pct":%s,"ram_pct":10,"psi_cpu_avg10":0.5,"psi_mem_avg10":%s,"action":"%s"}' "$2" "$2" "${3:-0}" "$1"
}
run() {
  rm -f "$T/hwload.json"
  env SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=box-a LANE_BOX=box-a LANE_FLEET=main LANE_HUB_CMD="$T/bin/hub" BEATS="$T/beats.json" \
    TARGET="$T/target.json" STATS="$T/stats.json" LANES="$T/lanes.json" BOX_PICK_CNF="${CNF:-$T/cnf.yaml}" \
    HWLOAD_BIN="${HWBIN-$T/bin/hwload}" HWLOAD_CACHE="$T/hwload.json" HW_LOG="$T/hw.log" \
    LANE_CI_CMD="echo 0" LANE_QUOTA_CMD="echo" PROJ_PATH=/x/csi-spl-orc APP_PATH=/x "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { command -v "$1" >/dev/null; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-box-pick.func.sh"
    do_spl_box_pick' 2>&1
}
want() {
  if grep -q "^pick=$2 " <<<"$out" && { [[ -z "${3:-}" ]] || grep -qE -- "$3" <<<"$out"; }; then pass "$1"; else fail "$1: $out"; fi
}
ON='{enabled: true, n: 3, every_s: 2}'

# 1. OFF = today's pick, byte for byte, over each action and both rows
n=0 diff=0
for act in "SCALE_UP 40" "HOLD 77" "THROTTLE 90"; do for bhw in "" "hw=THROTTLE:91@$NOW" "hw=HOLD:80@$NOW"; do
  set -- $act; lanes "$bhw"
  cnf; a="$(run HW_LINES="$(line "$1" "$2")")"
  cnf '{enabled: false}'; b="$(run HW_LINES="$(line "$1" "$2")")"
  cnf "$ON"; c="$(run HW_LINES="$(line "$1" "$2")" HWLOAD_ENABLED=0)"
  n=$((n + 1)); [[ "$a" == "$b" && "$a" == "$c" ]] || { diff=$((diff + 1)); echo "  differs: $act / $bhw"; }
  grep -qE 'HW |hwload' <<<"$a" && diff=$((diff + 1))
done; done
rm -f "$T/hw.log"; cnf; run HW_LINES="$(line THROTTLE 90)" >/dev/null
((diff == 0 && n == 9)) && [[ ! -e "$T/hw.log" ]] &&
  pass "1. OFF: no key, enabled: false and HWLOAD_ENABLED=0 print the same lines, none naming HW, hwload never runs (n = $n)" ||
  fail "1. OFF differs in $diff of $n cases (or hwload ran)"

# 2. THROTTLE on box-a (this box, first in order, 3 % load)
lanes "hw=SCALE_UP:40@$NOW"
cnf; out="$(run HW_LINES="$(line THROTTLE 90 19.2)")"; want "2. RED CONTROL off: box-a, first in order, takes the lane" box-a
cnf "$ON"; out="$(run HW_LINES="$(line THROTTLE 90 19.2)")"
want "2. on: box-a THROTTLE is not picked, box-b takes it" box-b '^BOX box-a .*  HW THROTTLE \(memory pressure 19\.2 > 5, hw_load 90%, psi mem 19\.2 cpu 0\.5\): not picked'

# 3. HOLD: a new lane no, a logged review seat yes
out="$(run HW_LINES="$(line HOLD 77)")"
want "3. on: box-a HOLD is not picked for a new lane" box-b 'HW HOLD \(hw_load 77%, psi mem 0 cpu 0\.5\), no lane beyond the running count: not picked'
out="$(run HW_LINES="$(line HOLD 77)" BOX_PICK_REVIEW_SEAT=1)"
want "3. on: a logged review seat passes HOLD" box-a
grep -q 'HW HOLD' <<<"$out" && fail "3. the seat's BOX line names HOLD: $out" || pass "3. the seat's BOX line holds nothing"

# 4. THROTTLE holds a review seat too
out="$(run HW_LINES="$(line THROTTLE 88)" BOX_PICK_REVIEW_SEAT=1)"
want "4. on: THROTTLE holds a review seat too" box-b 'HW THROTTLE'

# 5. SCALE_UP: today's pick
cnf; a="$(run)"; cnf "$ON"; out="$(run HW_LINES="$(line SCALE_UP 40)")"
[[ "$out" == "$a" ]] && pass "5. on: SCALE_UP everywhere is today's pick, line for line" || fail "5. SCALE_UP differs:
$a
---
$out"

# 6. another box by its BOX-0 hw=
lanes "hw=THROTTLE:91@$NOW"; out="$(run HW_LINES="$(line THROTTLE 90)")"
want "6. on: both THROTTLE (box-b by its BOX-0 row) -> hold" hold 'box-b HW THROTTLE \(hw_load 91%\)'
lanes "hw=THROTTLE:86@$NOW hwby=cpu:15.4>15"; out="$(run HW_LINES="$(line THROTTLE 90)")"
want "6. on: box-b's hwby= names the mark that holds it (SPL-9377)" hold 'box-b HW THROTTLE \(cpu pressure 15\.4 > 15, hw_load 86%\)'
lanes "hw=THROTTLE:91@$((NOW - 901))"; out="$(run HW_LINES="$(line THROTTLE 90)")"
want "6. on: box-b's hw= 901 s old is no reading: today's rule, it takes the lane" box-b \
  '^WARN hwload: box box-b has no hw= reading in its BOX-0 row younger than the cnf.s remote_max_age_s: judged by today.s rule$'
lanes ""; out="$(run HW_LINES="$(line THROTTLE 90)")"
want "6. on: box-b with no BOX-0 row: WARN, today's rule" box-b '^WARN hwload: box box-b has no hw= reading'

# 7. every box held
lanes "hw=HOLD:80@$NOW"; out="$(run HW_LINES="$(line HOLD 79)")"
want "7. on: every box HOLD -> hold naming each" hold \
  '^pick=hold reason=every box with a sample is held by its disk or its own per-box limits \(box-a HW HOLD \(hw_load 79%.*box-b HW HOLD \(hw_load 80%\)'

# 8. missing binary
lanes "hw=SCALE_UP:40@$NOW"; out="$(HWBIN="$T/bin/none" run)"
want "8. a missing hwload: today's rule, box-a takes the lane" box-a
[[ "$(grep -c '^WARN hwload:' <<<"$out")" == 1 ]] && grep -q "^WARN hwload: HWLOAD_BIN $T/bin/none is not executable: box box-a is judged by today's rule$" <<<"$out" &&
  pass "8. one WARN line names the missing binary" || fail "8. WARN: $out"

# 9. failing binary
out="$(run HW_RC=1)"
want "9. a failing hwload: today's rule, box-a takes the lane" box-a \
  "^WARN hwload: $T/bin/hwload failed \(rc 1\): hwload: open /proc/pressure/memory: permission denied: box box-a is judged by today's rule$"
out="$(run HW_LINES='{"action":"MAYBE"}')"
want "9. an unknown action is a failure, never an admit" box-a 'failed \(rc 0\)'

# 10. the call: n, every, the PSI marks
rm -f "$T/hw.log"; cnf "$ON"; run HW_LINES="$(line SCALE_UP 40)" >/dev/null
[[ "$(cat "$T/hw.log")" == "-n 3 -every 2s -psi-mem-max 5 -psi-cpu-max 15" ]] && pass "10. hwload -n 3 -every 2s with the default PSI marks 5 / 15" ||
  fail "10. argv: $(cat "$T/hw.log")"
rm -f "$T/hw.log"; cnf '{enabled: true, n: 4, every_s: 5, psi_mem_max: 7.5, psi_cpu_max: 20}'; run HW_LINES="$(line SCALE_UP 40)" >/dev/null
[[ "$(cat "$T/hw.log")" == "-n 4 -every 5s -psi-mem-max 7.5 -psi-cpu-max 20" ]] && pass "10. the cnf's n, every_s and PSI marks reach hwload" ||
  fail "10. argv: $(cat "$T/hw.log")"

# 11. the cache; its ages count from here: on a loaded box cases 1..10 took over 50 s
NOW=$(date +%s)
cnf "$ON"
pick_cached() {  # CACHE_LINE -> the pick, hwload's calls in $T/hw.log
  rm -f "$T/hw.log"; printf '%s\n' "$1" >"$T/hwload.json"
  env SPOOL_ROOT="$T/spool" LANE_BOX=box-a LANE_FLEET=main LANE_HUB_CMD="$T/bin/hub" BEATS="$T/beats.json" TARGET="$T/target.json" \
    STATS="$T/stats.json" LANES="$T/lanes.json" BOX_PICK_CNF="$T/cnf.yaml" HWLOAD_BIN="$T/bin/hwload" HWLOAD_CACHE="$T/hwload.json" \
    HW_LOG="$T/hw.log" HW_LINES="$(line SCALE_UP 40)" LANE_CI_CMD="echo 0" LANE_QUOTA_CMD="echo" PROJ_PATH=/x/csi-spl-orc APP_PATH=/x bash -c '
    do_log() { echo "$*"; }; do_require_bin() { command -v "$1" >/dev/null; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-box-pick.func.sh"; do_spl_box_pick' 2>&1
}
out="$(pick_cached "$(line THROTTLE 90 | jq -c --argjson at "$(($(date +%s) - 10))" '. + {at: $at}')")"
[[ ! -e "$T/hw.log" ]] && grep -q '^pick=box-b ' <<<"$out" && pass "11. a 10 s old cached THROTTLE is used, hwload not run" || fail "11. fresh cache: $out"
out="$(pick_cached "$(line THROTTLE 90 | jq -c --argjson at "$(($(date +%s) - 61))" '. + {at: $at}')")"
[[ -s "$T/hw.log" ]] && grep -q '^pick=box-a ' <<<"$out" && jq -e '.action == "SCALE_UP" and (.at | type == "number")' "$T/hwload.json" >/dev/null &&
  pass "11. a 61 s old cache is read again and the new reading cached" || fail "11. stale cache: $out"

# 12. the BOX-0 row carries hw= from the cache
sc="$(HWLOAD_CACHE="$T/hwload.json" bash -c 'source "'"$PROJ_ROOT"'/lib/bash/funcs/spl-box-hwload.func.sh"; spl_box_hwload_scope')"
[[ "$sc" =~ ^\ hw=SCALE_UP:40@[0-9]+$ ]] && pass "12. the BOX-0 scope part is '$sc'" || fail "12. scope '$sc'"
sc="$(HWLOAD_CACHE="$T/none.json" bash -c 'source "'"$PROJ_ROOT"'/lib/bash/funcs/spl-box-hwload.func.sh"; spl_box_hwload_scope')"
[[ -z "$sc" ]] && pass "12. no cache: no hw= in the row" || fail "12. no cache: '$sc'"
sc="$(env -u HWLOAD_CACHE SPOOL_ROOT="$T/spool" bash -c 'source "'"$PROJ_ROOT"'/lib/bash/funcs/spl-box-hwload.func.sh"; spl_box_hwload_cache')"
[[ "$sc" == "$T/spool/.hwload/hwload.json" ]] && pass "12. the cache defaults under the caller's SPOOL_ROOT (a test never reads the box's)" || fail "12. cache path '$sc'"
grep -q '\\(\$hw) live=' "$PROJ_ROOT/src/bash/run/spl-lane-map.func.sh" && grep -q 'washw' "$PROJ_ROOT/src/bash/run/spl-lane-map.func.sh" &&
  pass "12. spl_lane_box_report writes hw= before live= and republishes on an action change" || fail "12. spl_lane_box_report has no hw="

# 13. a bad value is FATAL
for bad in '{enabled: true, n: 0}' '{enabled: true, every_s: 1.5}' '{enabled: true, psi_mem_max: -1}' '[1]'; do
  cnf "$bad"; out="$(run HW_LINES="$(line SCALE_UP 40)")"
  grep -q '^FATAL cnf env.box.hwload' <<<"$out" && ! grep -q '^pick=' <<<"$out" && pass "13. FATAL on $bad" || fail "13. $bad: $out"
done
cnf "$ON"; out="$(run HWLOAD_ENABLED=yes)"; grep -q '^FATAL HWLOAD_ENABLED must be 1 or 0' <<<"$out" && pass "13. FATAL on HWLOAD_ENABLED=yes" || fail "13. HWLOAD_ENABLED: $out"

# 14. the live cnf
live="$(bash -c 'do_log() { echo "$*"; }; source "'"$PROJ_ROOT"'/lib/bash/funcs/spl-box-hwload.func.sh"; spl_box_hwload_cnf "'"$REPO_ROOT"'/csi-spl-cnf/csi-spl/all.env.yaml"')"
jq -e '.psi_mem_max == 5 and .psi_cpu_max == 15 and .n >= 1' >/dev/null 2>&1 <<<"$live" &&
  pass "14. the live cnf reads: $live" || fail "14. live cnf: $live"

# 15. hwload builds from source (build.sh SPOOL_BUILD_PKG), and a bad package is refused
if command -v go >/dev/null 2>&1 || [[ -x /usr/local/go/bin/go ]]; then
  if SPOOL_BUILD_PKG=./cmd/hwload bash "$REPO_ROOT/csi-spl-api/src/bash/build.sh" "$T/hwload-built" >/dev/null 2>&1 &&
    [[ "$("$T/hwload-built" -n 0 2>&1)" == *psi-mem-max* ]]; then pass "15. build.sh SPOOL_BUILD_PKG=./cmd/hwload builds hwload with its PSI flags"
  else fail "15. build.sh did not build hwload"; fi
else echo "SKIP: 15. no go toolchain"; fi
out="$(SPOOL_BUILD_PKG=../x bash "$REPO_ROOT/csi-spl-api/src/bash/build.sh" "$T/x" 2>&1)"; rc=$?
((rc == 2)) && grep -q 'SPOOL_BUILD_PKG must be ./cmd/<name>' <<<"$out" && pass "15. a package outside ./cmd is refused (rc 2)" || fail "15. rc $rc: $out"

# 16. the install path: HWLOAD_BIN unset, spl_host_spool_verdict / _build
# stubbed (VERDICT, the build logged and the stub copied in), the reading
# through spl_box_hwload_read as the pick and the cron take it
mkdir -p "$T/app/csi-spl-api/src/bash" && : >"$T/app/csi-spl-api/src/bash/build.sh"
inst() {  # VERDICT [VAR=value ...] -> the output; the builds in $T/build.log
  rm -rf "$T/state" "$T/build.log" "$T/inst.json"
  env -u HWLOAD_BIN -u SPL_ORG_APP SPL_STATE_DIR="$T/state" APP_PATH="$T/app" PROJ_PATH="$T/app/csi-spl-orc" VERDICT="$1" \
    HWLOAD_CACHE="$T/inst.json" HW_LOG="$T/hw.log" HW_LINES="$(line SCALE_UP 40)" LANE_BOX=box-a STUB="$T/bin/hwload" \
    BUILD_LOG="$T/build.log" "${@:2}" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "'"$PROJ_ROOT"'/lib/bash/funcs/spl-box-hwload.func.sh"
    spl_host_spool_verdict() { echo "$VERDICT"; }
    spl_host_spool_build() { echo "SPOOL_BUILD_PKG=${SPOOL_BUILD_PKG:-} $*" >>"$BUILD_LOG"; cp "$STUB" "$2"; }
    eval "${PRE:-}"
    spl_box_hwload_read "{\"n\":1,\"every_s\":1,\"max_age_s\":60,\"psi_mem_max\":5,\"psi_cpu_max\":15}"' 2>&1
}
out="$(inst "build no binary yet")"
[[ "$(cat "$T/build.log" 2>/dev/null)" == "SPOOL_BUILD_PKG=./cmd/hwload $T/app/csi-spl-api/src/bash/build.sh $T/state/bin/hwload" ]] &&
  jq -e '.action == "SCALE_UP"' >/dev/null 2>&1 <<<"$out" && [[ -x "$T/state/bin/hwload" ]] &&
  pass "16a. verdict build: build.sh with SPOOL_BUILD_PKG=./cmd/hwload into \$SPL_STATE_DIR/bin/hwload, then read" ||
  fail "16a. build: $(cat "$T/build.log" 2>&1) / $out"
out="$(inst "keep built from abc123456789" PRE='mkdir -p "$SPL_STATE_DIR/bin" && cp "$STUB" "$SPL_STATE_DIR/bin/hwload"')"
[[ ! -e "$T/build.log" ]] && jq -e '.action == "SCALE_UP"' >/dev/null 2>&1 <<<"$out" &&
  pass "16b. verdict keep: no build, the kept binary reads" || fail "16b. keep: $(cat "$T/build.log" 2>&1) / $out"
out="$(inst "refuse this tree's abc123456789 is not on origin/master (/x, a lane branch): it never replaces the shared binary")"
[[ ! -e "$T/build.log" && "$(grep -c '^WARN' <<<"$out")" == 1 ]] &&
  grep -qx "WARN hwload: no hwload at $T/state/bin/hwload (this tree's abc123456789 is not on origin/master (/x, a lane branch): it never replaces the shared binary; build rc 0): box box-a is judged by today's rule" <<<"$out" &&
  pass "16c. verdict refuse: no build, one WARN naming the verdict" || fail "16c. refuse: $(cat "$T/build.log" 2>&1) / $out"
out="$(inst "build no binary yet" SPL_STATE_DIR=)"
[[ ! -e "$T/build.log" && "$(grep -c '^WARN' <<<"$out")" == 1 ]] &&
  grep -qx "WARN hwload: no SPL_STATE_DIR to install hwload in: box box-a is judged by today's rule" <<<"$out" &&
  pass "16d. no SPL_STATE_DIR: no build, one WARN" || fail "16d. no state dir: $(cat "$T/build.log" 2>&1) / $out"
out="$(inst "build no binary yet" PRE='unset -f spl_host_spool_verdict')"
[[ ! -e "$T/build.log" && "$(grep -c '^WARN' <<<"$out")" == 1 ]] &&
  grep -qx "WARN hwload: spl_host_spool_verdict is not loaded: box box-a is judged by today's rule" <<<"$out" &&
  pass "16d. spl_host_spool_verdict not loaded: no build, one WARN" || fail "16d. no verdict: $(cat "$T/build.log" 2>&1) / $out"

echo "spl-box-pick-hwload: $fails failure(s)"
exit $((fails > 0))
