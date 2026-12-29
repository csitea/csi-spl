#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9951 (spec 157 4.24) - a new lane goes first to a box where few
#          gates wait, offline (a stubbed hub, a synthetic cnf, own slot dirs).
#          1. spl_box_gate_line counts live tickets only: a dead one, a reused
#             pid and a slot holder are not counted; "" for the box's real slot
#             dir under a test and for a dir it cannot read; 0 with no dir.
#          2. spl_lane_box_report publishes gw=<n> before the long lists, so the
#             500-character cut never drops it; not known = left out.
#          3. the pick: a line vs no line, under the mark, all with a line,
#             unknown, an old row, this box's own count, off, a bad value; never
#             a hold: the box with no line cannot take it; the free-CPU rule.
#          Each rule has its RED CONTROL: the same rows with the rule off.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
is() { if [[ "$2" == "$1" ]]; then pass "$3"; else fail "$3: want '$1', got '$2'"; fi; }
for b in jq yq; do command -v "$b" >/dev/null || { echo "FAIL: $b is required"; exit 1; }; done
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export LOGIN_STATE_DIR="$T/login-state" SPL_PRIVATE_CNF="$T/no-overlay.yaml" SPL_PRIVATE_WARN=0
unset SPL_GATE_SLOT_DIR SPL_GATE_SLOT_REAL_DIR BOX_PICK_GATE_LINE_MAX
mkdir -p "$T/spool" "$T/none" "$T/three"
start_of() { local s; s="$(cat "/proc/$1/stat")"; s="${s##*) }"; awk '{ print $20 }' <<<"$s"; }

# 1. the count
me="$$ $(start_of $$) c-201 gate"
bash -c : & dead=$!; wait "$dead"
for i in 1 2-p1 3-land; do echo "$me" >"$T/three/q-00000000000$i"; done
echo "$dead 12345 c-202 gate" >"$T/three/q-000000000004"
echo "$$ 1 c-203 a pid used again" >"$T/three/q-000000000005"
echo "$me" >"$T/three/slot-1.who"
count() { env "$@" bash -c 'source "'"$PROJ_ROOT"'/lib/bash/funcs/spl-box-gate-line.func.sh"; spl_box_gate_line' 2>&1; }
is 3 "$(count SPL_GATE_SLOT_DIR="$T/three")" "1. three live tickets of every class; a dead one, a reused pid and a holder are not counted"
[[ -e "$T/three/q-000000000004" ]] && pass "1. it removes no ticket" || fail "1. the dead ticket was removed"
is 0 "$(count SPL_GATE_SLOT_DIR="$T/none")" "1. an empty slot dir is 0"
is 0 "$(count SPL_GATE_SLOT_DIR="$T/absent")" "1. no slot dir yet is 0"
is "" "$(count SPL_GATE_SLOT_REAL_DIR="$T/three")" "1. the box's real slot dir is not read under a test"
if [[ "$(id -u)" != 0 ]]; then
  mkdir -m 000 "$T/shut"; is "" "$(count SPL_GATE_SLOT_DIR="$T/shut")" "1. a dir it cannot read is not known, not 0"
fi

# 2. the BOX-0 row
cat >"$T/laneshub" <<'STUB'
#!/usr/bin/env bash
while (($#)); do [[ "$1" == --scope ]] && printf '%s' "$2" >"$SCOPE_FILE"; shift; done
STUB
chmod +x "$T/laneshub"
report() {  # IDS_JSON [env...]
  local ids="$1"; shift; rm -f "$T/scope"
  env SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=box-a LANE_FLEET=main LANE_HUB_CMD="$T/laneshub" SCOPE_FILE="$T/scope" LANE_PANES_CMD=true \
    LANE_CI_CMD="echo 0" LANE_QUOTA_CMD=echo HWLOAD_ENABLED=0 PROJ_PATH=/x/csi-spl-orc IDS="$ids" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*" >&2; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-lane-map.func.sh"
    LANE_MODE=hub LANE_HUB_STATE=ok LANE_BOX=box-a LANE_FLEET=main
    spl_lane_box_report "[]" "$IDS" "[{\"box\":\"box-a\",\"mem_kb\":1,\"clis\":null,\"cordon\":{}}]"' >"$T/report.log" 2>&1
  cat "$T/scope" 2>/dev/null
}
s="$(report '["c-201"]' SPL_GATE_SLOT_DIR="$T/three")"
[[ "$s" == "mem_kb=1 gw=3 "*"live=c-201"* ]] && pass "2. the row carries gw=3" || fail "2. scope '$s' ($(cat "$T/report.log"))"
s="$(report "$(jq -nc '[range(200) | "c-\(200 + .)"]')" SPL_GATE_SLOT_DIR="$T/three")"
[[ ${#s} -eq 500 && "$s" == *" gw=3 "* ]] && pass "2. a row cut at 500 characters keeps it" || fail "2. cut (${#s}): '$s'"
s="$(report '["c-201"]')"
[[ "$s" == "mem_kb=1 "*"live=c-201"* && "$s" != *gw=* ]] && pass "2. not known: no gw=" || fail "2. unknown: '$s'"

# 3. the pick
cat >"$T/hub" <<'STUB'
#!/usr/bin/env bash
case "$1" in fleet-load) cat "$D/target" ;; box-stats) cat "$D/stats" ;; box-beat) echo '{"rows":[]}' ;; lane) cat "$D/lanes" ;; esac
STUB
chmod +x "$T/hub"
echo '{"low":50,"high":75,"box_order":["box-a","box-b"],"boxes":{},"source":"hub"}' >"$T/target"
cnf() { printf 'env:\n  box:\n%s    fleet_load:\n      box_order: [box-a, box-b]\n%s' "${1:+    gate_line_max: $1$'\n'}" "${2:+    pick:$'\n'      room: $2$'\n'}" >"$T/cnf.yaml"; }
stats() {  # A_LOAD5 A_CPU_PCT B_LOAD5 B_CPU_PCT, 32 cores each
  jq -nc --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --argjson al "$1" --argjson ac "$2" --argjson bl "$3" --argjson bc "$4" '
    {cpus: 32, at: $at, mem_avail_kb: 60000000, disks: []} as $c
    | {rows: [$c + {box: "box-a", load5: $al, cpu_pct: $ac}, $c + {box: "box-b", load5: $bl, cpu_pct: $bc}], hours: []}' >"$T/stats"
}
rows() {  # A_SCOPE B_SCOPE [AGE_S]
  jq -nc --arg a "$1" --arg b "$2" --argjson s "${3:-60}" '{agent_id: "BOX-0", state: "live", age_s: $s} as $r
    | {fleet: "main", lanes: [$r + {agent_box: "box-a", scope: $a}, $r + {agent_box: "box-b", scope: $b}]}' >"$T/lanes"
}
run() {
  out="$(env SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=box-desk LANE_FLEET=main LANE_HUB_CMD="$T/hub" D="$T" BOX_PICK_CNF="$T/cnf.yaml" \
    LANE_CI_CMD="echo 0" LANE_QUOTA_CMD=echo PROJ_PATH=/x/csi-spl-orc APP_PATH=/x "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { command -v "$1" >/dev/null; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-box-pick.func.sh"
    do_spl_box_pick' 2>&1)"
}
picks() { if grep -q "^pick=$1 " <<<"$out"; then pass "$2"; else fail "$2: $out"; fi; }
says() { if grep -qE -- "$1" <<<"$out"; then pass "$2"; else fail "$2: $out"; fi; }

stats 1 10 10 40; cnf 2
rows "mem_kb=1 gw=2 live=" "mem_kb=1 gw=1 live="
run; picks box-b "3. box-a, first in order, has 2 waiting gates: box-b takes the lane"
says '^BOX box-a .*  gate line 2 >= 2: after the boxes with fewer' "3. box-a's line names its gate line"
says '^pick=box-b .*; put after it: box-a gate line 2$' "3. the pick line names the box put back"
if grep -q '^BOX box-b .*gate line' <<<"$out"; then fail "3. box-b has one waiting gate only: $out"; else pass "3. 1 waiting gate is under the mark of 2"; fi
run BOX_PICK_GATE_LINE_MAX=0; picks box-a "3. RED CONTROL: with the rule off box-a takes it"
off="$out"; cnf; run; is "$off" "$out" "3. no key in the cnf is off"
if grep -q 'gate line' <<<"$off"; then fail "3. off names a gate line: $off"; else pass "3. off names no gate line"; fi

cnf 2; rows "mem_kb=1 gw=2 live=" "mem_kb=1 gw=9 live="
run; picks box-a "3. all with a line: the pick is as without the rule"
is "$(grep '^pick=' <<<"$off")" "$(grep '^pick=' <<<"$out")" "3. ... its pick line too"

rows "mem_kb=1 live=" "mem_kb=1 gw=0 live="
run; picks box-a "3. no gw= in box-a's row (an older one): as without the rule"
rows "mem_kb=1 gw=5 live=" "mem_kb=1 gw=0 live=" 1000
run; picks box-a "3. a row of 1000 s ago says nothing about the line now"

rows "mem_kb=1 gw=0 live=" "mem_kb=1 gw=0 live="
run SPOOL_DESK_BOX=box-a SPL_GATE_SLOT_DIR="$T/three"; picks box-b "3. this box is judged by its own live count, not its row"
rows "mem_kb=1 gw=5 live=" "mem_kb=1 gw=0 live="
run SPOOL_DESK_BOX=box-a SPL_GATE_SLOT_DIR="$T/none"; picks box-a "3. ... also when its line is gone since"

rows "mem_kb=1 gw=5 live=" "mem_kb=1 gw=0 live="
stats 1 10 60 40; run; picks box-a "3. never a hold: box-b is over its high mark while box-a is under its band (SPL-9730)"
stats 30 90 100 99; run; picks box-a "3. never a hold: box-b is past its overflow mark"

cnf 2 '{enabled: true, min_idle_pct: 15, min_avail_gb: 8}'
stats 1 10 10 40; run; picks box-b "3. with the free-CPU rule on the line goes before the idle share"
run BOX_PICK_GATE_LINE_MAX=0; picks box-a "3. RED CONTROL: off, the most idle box takes it"
stats 1 10 10 95; run; picks box-a "3. never a hold: box-b has no room"

run BOX_PICK_GATE_LINE_MAX=two; says '^FATAL .*gate_line_max must be a whole number' "3. a bad value is refused"
is 2 "$(yq -r '.env.box.gate_line_max' "$PROJ_ROOT/../csi-spl-cnf/csi-spl/all.env.yaml")" "3. the live cnf has the mark 2"

if ((fails > 0)); then echo "FAILED: $fails"; exit 1; fi
echo "ALL PASS"
