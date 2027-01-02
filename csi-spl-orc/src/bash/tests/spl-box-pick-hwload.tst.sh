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
#          17. SPL-9529: a row PINNED to a box reading HW THROTTLE holds in the
#              placer (the real spl_spawn_place_pin_hold on the real pick): a
#              review seat, a lane and a ci row. RED CONTROL: the parent lets
#              all three start (a-079, a-081 on 2026-12-25).
#          18. high load5, free CPU, no throttle: each kind still starts;
#              the last look before a launch holds a box cordoned or throttled
#              since the tick's read, and the launch line prints the load.
#          19. cpu pressure 18, 14, 18 a minute apart: held on each; 14, 14 ends it.
#          20. no review-seat mark in the cnf: a seat holds at the ordinary
#              mark, and keeps its pass of the free-capacity hold.
#          21. SPL-10455: a lane at its own memory limit is named in the log and
#              the load note, and is no reason of a cpu THROTTLE beside it.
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
# a HOLD, not a THROTTLE: since SPL-9529 one good reading ends no THROTTLE (19)
out="$(pick_cached "$(line HOLD 77 | jq -c --argjson at "$(($(date +%s) - 61))" '. + {at: $at}')")"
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

# 17-20. SPL-9529: the placer's pinned rows on the real pick
mkdir -p "$T/briefs"
printf '# Lane brief: R7 reviewer for SPL-1, review only\n' >"$T/briefs/r7-reviewer.md"
cat >"$T/bin/pick" <<STUB
#!/usr/bin/env bash
do_log() { echo "\$*"; }
do_require_bin() { command -v "\$1" >/dev/null; }
source "$PROJ_ROOT/src/bash/run/spl-box-pick.func.sh"
PROJ_PATH=/x/csi-spl-orc APP_PATH=/x do_spl_box_pick
STUB
chmod +x "$T/bin/pick"
placer() {  # BASH -> run in a shell with the placer loaded, box-a this box
  env SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=box-a LANE_BOX=box-a LANE_FLEET=main LANE_HUB_CMD="$T/bin/hub" BEATS="$T/beats.json" \
    TARGET="$T/target.json" STATS="$T/stats.json" LANES="$T/lanes.json" BOX_PICK_CNF="$T/cnf.yaml" SPAWN_PLACE_CNF="$T/cnf.yaml" \
    HWLOAD_BIN="$T/bin/hwload" HWLOAD_CACHE="$T/hwload.json" HW_LOG="$T/hw.log" LANE_CI_CMD="echo 0" LANE_QUOTA_CMD="echo" \
    SPAWN_PLACE_PICK_CMD="$T/bin/pick" SPAWN_PLACE_BRIEF_DIR="$T/briefs" PROJ_PATH="$PROJ_ROOT" APP_PATH="$REPO_ROOT" ASKS_BOX=box-a bash -c '
    do_log() { echo "$*"; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-spawn-place.func.sh"
    spl_spawn_place_wait() { :; }; spl_spawn_place_wait_keep() { :; }
    spl_spawn_place_boxes_load() { SPL_SPAWN_PLACE_BOXES=(box-a box-b); }
    spl_spawn_place_seats() { jq -c "[.[] | select(.ask_id == \"seat\")]" <<<"$1"; }
    spl_spawn_place_agy_not_in() { :; }
    '"$1" 2>"$T/err"
}
ROWS='[{"ask_id":"seat","state":"queued","_l":true,"placement":"claude:hand-box-a-r7-reviewer","class":"feature"},
  {"ask_id":"lane","state":"queued","_l":true,"placement":"claude:hand-box-a-fix-x","class":"bug"},
  {"ask_id":"ci","state":"queued","_l":true,"placement":"claude:hand-box-a-fix-ci","class":"ci"}]'
pins() { ROWS="$ROWS" placer 'spl_spawn_place_pin_hold "$ROWS"'; }
free() { jq -r '[.[].ask_id] | join(" ")' <<<"$1"; }
hot() {  # LOAD5 CPU_PCT of box-a, 16 cpus; box-b the same
  jq -nc --argjson l "$1" --argjson c "$2" '{hours: [], rows: [("box-a", "box-b") | {box: ., at: (now | todate), load5: $l, cpus: 16, cpu_pct: $c, mem_avail_kb: 60000000, disks: []}]}' >"$T/stats.json"
}
stall() { line "$1" "$2" | jq -c --argjson c "$3" '.psi_cpu_avg10 = $c'; }
cnf "$ON"; printf '    pick: {room: {enabled: true}}\n' >>"$T/cnf.yaml"; lanes "hw=SCALE_UP:40@$NOW"
hot 20 40; rm -f "$T/hwload.json"; out="$(HW_LINES="$(stall THROTTLE 86 51.2)" pins)"
[[ "$(free "$out")" == "" && "$(grep -c 'is pinned to box-a: box box-a HW THROTTLE (cpu pressure 51.2 > 15, .*: not picked; it stays queued' "$T/err")" == 3 ]] &&
  pass "17. a review seat, a lane and a ci row pinned to a throttled box all hold" || fail "17. let through: '$(free "$out")' / $(cat "$T/err")"
c="$(placer 'spl_spawn_place_hold_class "pinned to box-a: box box-a HW THROTTLE (hw_load 90%): not picked"')"
[[ "$c" == "hardware load" ]] && pass "17. the hold's class is hardware load" || fail "17. class: $c"
hot 40 40; rm -f "$T/hwload.json"; out="$(HW_LINES="$(stall SCALE_UP 40 3.1)" pins)"
[[ "$(free "$out")" == "seat lane ci" ]] && pass "18. load5 250 % of cores, CPU 60 % idle, no throttle: every kind still starts" || fail "18. '$(free "$out")' / $(cat "$T/err")"
look() {  # -> "held|go", the ask op and the hold or launch line
  placer 'spl_spawn_q_op() { echo "op $1 $2"; }; declare -F spl_spawn_place_last_look >/dev/null || { echo "no last look"; exit; }
    if spl_spawn_place_last_look c-001@box-a abcdefgh1 claude 1 200 box-a; then echo held; else echo go; spl_spawn_place_launch_note abcdefgh1 c-501@box-a ""; fi'
}
rm -f "$T/hwload.json"; o="$(HW_LINES="$(stall SCALE_UP 40 3.1)" look)"
grep -qE '^INFO ask abcdefgh started as c-501@box-a on this load: [0-9:]{8}Z load5 250% of cores, band 50\.\.75, idle 60%, hw SCALE_UP 40%, cpu pressure 3\.1, memory pressure 0, read [0-9]+ s ago$' <<<"$o" &&
  pass "18. the last look lets a free box go, the launch line prints the time and the load" || fail "18. look free: $o"
rm -f "$T/hwload.json"; o="$(HW_LINES="$(stall THROTTLE 86 51.2)" look)"
[[ "$o" == *"INFO hold: ask abcdefgh: box box-a HW THROTTLE (cpu pressure 51.2 > 15"*"read again before the launch"*held ]] &&
  pass "18. throttled since the tick's read: the last look holds the seat" || fail "18. look throttled: $o"
mkdir -p "$T/spool/dispatch/cordon"; echo "until=$(($(date +%s) + 3600)) by=test" >"$T/spool/dispatch/cordon/box-a"
rm -f "$T/hwload.json"; o="$(HW_LINES="$(stall SCALE_UP 40 3.1)" look)"; rm -rf "$T/spool/dispatch/cordon"
[[ "$o" == *"box box-a is CORDONED"*held ]] && pass "18. cordoned since the tick's read: held too" || fail "18. look cordoned: $o"
launch() {  # the real launch, its launcher a stub -> "rc N, launched|not launched"
  rm -f "$T/launched" "$T/hwload.json"; printf '#!/usr/bin/env bash\necho x >"%s"\nexit 10\n' "$T/launched" >"$T/bin/launch"; chmod +x "$T/bin/launch"
  SPAWN_PLACE_LAUNCH_CMD="$T/bin/launch" placer 'spool_asks_dir() { echo "$SPAWN_PLACE_BRIEF_DIR"; }; spl_spawn_q_op() { :; }; spl_spawn_place_asker() { :; }; spl_spawn_place_ask_topic() { :; }; spl_spawn_place_review_next() { return 1; }
    spl_spawn_place_launch c-001@box-a "{\"ask_id\":\"lane\",\"placement\":\"claude:hand-box-a-fix-x\"}" claude hand-box-a-fix-x "$SPAWN_PLACE_BRIEF_DIR/r7-reviewer.md" box-a >/dev/null; echo "rc $?"'
  [[ -e "$T/launched" ]] && echo launched || echo "not launched"
}
l1="$(HW_LINES="$(stall THROTTLE 86 51.2)" launch | paste -sd,)"; l2="$(HW_LINES="$(stall SCALE_UP 40 3.1)" launch | paste -sd,)"
[[ "$l1" == "rc 10,not launched" && "$l2" == "rc 10,launched" ]] && pass "18. the launch itself: throttled = the launcher is not run, free = it is" || fail "18. launch: throttled '$l1', free '$l2' / $(cat "$T/err")"
n="$(placer 'spl_spawn_place_launch_note abcdefgh1 c-502@box-b "spawn-window: load target: box-b has the most free CPU"')"
[[ "$n" == "INFO ask abcdefgh started as c-502@box-b on this load: box-b has the most free CPU" ]] && pass "18. an unpinned launch prints the launcher's pick" || fail "18. launch line: $n"

# 19. each step is one tick 61 s after the last: the kept reading is aged
rm -f "$T/hwload.json"; hot 10 40; got=""
for r in "THROTTLE 86 18" "SCALE_UP 40 14" "THROTTLE 86 18" "SCALE_UP 40 14" "SCALE_UP 40 14"; do
  set -- $r; out="$(HW_LINES="$(stall "$1" "$2" "$3")" pins)"; got+="$3:$([[ -z "$(free "$out")" ]] && echo hold || echo start) "
  jq -c '.at -= 61 | if .good_at then .good_at -= 61 else . end' "$T/hwload.json" >"$T/aged" && mv "$T/aged" "$T/hwload.json"
done
[[ "$got" == "18:hold 14:hold 18:hold 14:hold 14:start " ]] && pass "19. cpu pressure 18, 14, 18, 14, 14: $got" || fail "19. $got"
settle() { placer 'source "$PROJ_PATH/lib/bash/funcs/spl-box-hwload.func.sh"; spl_box_hwload_settle "{\"action\":\"SCALE_UP\",\"at\":'"$1"'}" "{\"remote_max_age_s\":900}" | jq -r .action'; }
echo '{"action":"THROTTLE","at":1000,"good_at":1000}' >"$T/hwload.json"
[[ "$(settle 1059) $(settle 1060) $(settle 1900)" == "THROTTLE SCALE_UP SCALE_UP" ]] && pass "19. the second good reading counts from 60 s on" || fail "19. $(settle 1059) $(settle 1060)"
echo '{"action":"THROTTLE","at":1000}' >"$T/hwload.json"
[[ "$(settle 1899) $(settle 1900)" == "THROTTLE SCALE_UP" ]] && pass "19. a THROTTLE kept 900 s ago holds nothing" || fail "19. old: $(settle 1899) $(settle 1900)"

# 20. a busy box (idle 5 %, no hwload reading): the load5 mark judges the seat
cnf; printf '    pick: {room: {enabled: true}}\n' >>"$T/cnf.yaml"
hot 28 95; o28="$(free "$(pins)")"; hot 20 95; o20="$(free "$(pins)")"
[[ "$o28" == "" && "$o20" == seat ]] && pass "20. no mark in the cnf: a seat holds at 175 % of cores (past 150), starts at 125 %" || fail "20. 175 %: '$o28', 125 %: '$o20'"
p="$(placer 'spl_spawn_place_seat_past claude:r7-reviewer "the fleet load target says hold reason=no box with a sample has free capacity (box-a)"')"
[[ "$p" == box-a* ]] && pass "20. it keeps its pass of the free-capacity hold (SPL-9429)" || fail "20. pass: '$p' / $(cat "$T/err")"
[[ "$(yq '.env.box.fleet_load | has("review_seat_overflow_pct")' "$REPO_ROOT/csi-spl-cnf/csi-spl/all.env.yaml")" == false ]] &&
  pass "20. the live cnf sets no review-seat mark" || fail "20. the live cnf still sets review_seat_overflow_pct"

# 21. a lane at its own memory limit (own_limit_lanes of hwload)
own() { line "$1" "$2" 20 | jq -c --argjson c "$3" '. + {psi_cpu_avg10: $c, own_limit_lanes: ["c-700"]}'; }
cnf "$ON"; lanes "hw=SCALE_UP:40@$NOW"
out="$(run HW_LINES="$(own SCALE_UP 40 1)")"
want "21. the box still takes the lane, one line names who stands at its limit" box-a \
  '^INFO hwload: lane c-700 stands at its own memory limit \(memory pressure 20\): not a stall of the box$'
n="$(HWLOAD_CACHE="$T/hwload.json" bash -c 'source "'"$PROJ_ROOT"'/lib/bash/funcs/spl-box-hwload.func.sh"; spl_box_hwload_note')"
[[ "$n" == *"memory pressure 20 (lane c-700 stands at its own memory limit), read"* ]] && pass "21. the load note names it" || fail "21. note: $n"
run HW_LINES="$(own THROTTLE 86 18 | jq -c '.cpu_pct = 40')" >/dev/null
jq -e '.by == "cpu:18>15" and .cpu_only == true' "$T/hwload.json" >/dev/null &&
  pass "21. cpu pressure beside it: the cpu mark alone is the reason" || fail "21. by: $(cat "$T/hwload.json")"
out="$(run HW_LINES="$(line THROTTLE 86 20 | jq -c '.lane_err = "memory.high: bad value"')")"
want "21. a lane scope that does not read: THROTTLE, one WARN says why" box-b '^WARN hwload: no lane can be named for memory pressure 20, .*: memory.high: bad value$'

echo "spl-box-pick-hwload: $fails failure(s)"
exit $((fails > 0))
