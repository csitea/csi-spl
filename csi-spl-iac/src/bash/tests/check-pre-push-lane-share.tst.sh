#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8315 (spec 206 F10) -- lane shares: with the switch ON a gate
#          slot part takes no gate slot; it runs in its own cgroup v2 scope
#          (sudo -n busctl StartTransientUnit, stubbed here) with the cnf
#          env.prepush.lane_share limits, behind a box memory guard. OFF is the
#          gate as before.
#   1. OFF (the cnf default): the only slot is held, the part waits and is
#      SLOT-BUSY at the cap; no sudo / busctl call; a part with a free slot
#      runs in the gate's own shell (a global it sets is still set after it)
#   2. ON (PRE_PUSH_LANE_SHARES=on): the only slot is held, the part runs at
#      once and PASSes; its PART line has no slot-wait=; it ran in a subshell
#      (the global it sets is not set after it) under SPL_GATE_SLOT_HELD=share,
#      and that marker is gone after it
#   3. ON: busctl got StartTransientUnit spool-part-<part>-<pid>.scope with
#      the part's own pid, Slice spool-lanes.slice and the cnf limits; the
#      slice got its CPUWeight and MemoryMax once per run
#   4. ON, the guard: MemAvailable 2 GB < 8 -> the part waits, is SLOT-BUSY at
#      the cap, does not run; a later part of the same run is refused at once
#   5. ON, the guard: PSI memory full avg10 50 > 10 -> SLOT-BUSY, not run
#   6. CONTROL: ON but sudo -n refuses -> a WARN and the slot code (waits)
#   7. CONTROL: ON under an outer holder (SPL_GATE_SLOT_HELD set) -> no scope
#   8. the switch: PRE_PUSH_LANE_SHARES wins, then box.env
#      SPOOL_BOX_LANE_SHARES, then cnf lane_shares_by_box.<box>, then cnf
#      lane_shares, then off; inside a test ON takes no share, from box.env
#      or from PRE_PUSH_LANE_SHARES (LANE_SHARE_TEST=1 is this file's opt-in),
#      and the part's suite does not inherit the switch (case 2)
#   9. the repo cnf ships lane_shares: off
#   RED CONTROL: against the gate before SPL-8315 (PP_ROOT=<a tree of
#   1c87d391fb's csi-spl-iac + csi-spl-cnf + csi-spl-orc/lib>), measured
#   2026-12-17: 25 of 38 checks FAIL (2 and 4 but one line each, 3, 5, 6's
#   WARN line, 8, 9); case 1, 7 and 6's slot fallback are controls and PASS
#   on both.
#   RED CONTROL of the test guard (the first commit's lane-share file,
#   before the fix): 2 FAIL, case 2 "the part's own suite does not inherit
#   the switch" and case 8 "PRE_PUSH_LANE_SHARES=on inside a test".
#------------------------------------------------------------------------------
# test-timeout: 120
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
unset SPL_GATE_SLOT_HELD SPL_GATE_SLOTS GITHUB_ACTIONS SPL_GATE_SLOT_CNF SPL_GATE_SLOT_WAIT_MAX SPL_GATE_SLOT_ON_MAX
unset PRE_PUSH_RUN_BUDGET PRE_PUSH_SLOT_ON_MAX PRE_PUSH_PART_TIMEOUT PRE_PUSH_BUDGET_CNF PRE_PUSH_SLOT_SKIP_P50 PRE_PUSH_LANE_SHARES
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
source "$APP_ROOT/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
PP_ROOT="${PP_ROOT:-$PROJ_ROOT}"
FUNC="$PP_ROOT/src/bash/run/check-pre-push.func.sh"
LIB="$PP_ROOT/lib/bash/funcs/gate-slot.func.sh"
fails=0
pids=()
tmp_dir
trap 'kill "${pids[@]}" 2>/dev/null; rm -rf "$T"' EXIT
export SPL_GATE_SLOT_DIR="$T/slots" SPL_GATE_SLOT_POLL=0.1 SPL_GATE_SLOTS=1 SPL_GATE_SLOT_WAIT_MAX=2
export SPOOL_TEST=1 SPOOL_BOX_ENV="$T/box.env" LANE_SHARE_ENTER_TRIES=1
# this file is a test: the lane-share code takes no share in a test unless it opts in
export LANE_SHARE_TEST=1
has() { [[ -e "$T/$1" ]]; }
check() { [[ "$3" == *"$2"* ]] && pass "$1" || fail "$1 -- want '$2' in: $3"; }
lacks() { [[ "$3" != *"$2"* ]] && pass "$1" || fail "$1 -- did not want '$2' in: $3"; }

# the cnf the gate reads: lane_shares off, the limits, a 1 s guard poll
cat >"$T/cnf.yaml" <<'EOF'
env:
  prepush:
    gate_slots: 1
    lane_shares: off
    lane_shares_by_box:
      boxa: on
    lane_share:
      cpu_weight: 100
      cpu_pct: 50
      mem_high_pct: 20
      mem_max_pct: 30
      io_weight: 100
      slice_cpu_weight: 200
      slice_mem_max_pct: 70
      guard_psi_mem_full_avg10: 10
      guard_mem_avail_gb: 8
      guard_poll_s: 1
      guard_wait_max_s: 3600
EOF
export PRE_PUSH_BUDGET_CNF="$T/cnf.yaml"
printf 'MemTotal:       65536000 kB\nMemAvailable:   40000000 kB\n' >"$T/meminfo.ok"
printf 'MemTotal:       65536000 kB\nMemAvailable:    2097152 kB\n' >"$T/meminfo.low"
printf 'some avg10=0.00 avg60=0.00 avg300=0.00 total=1\nfull avg10=0.00 avg60=0.00 avg300=0.00 total=1\n' >"$T/psi.ok"
printf 'some avg10=60.00 avg60=0.00 avg300=0.00 total=1\nfull avg10=50.00 avg60=0.00 avg300=0.00 total=1\n' >"$T/psi.high"
export LANE_SHARE_MEMINFO="$T/meminfo.ok" LANE_SHARE_PSI_MEM="$T/psi.ok"
: >"$T/box.env"

# sudo, busctl and systemctl log their argv; stat says cgroup2fs
stub sudo "[[ -e '$T/sudo.no' ]] && exit 1; [[ \"\$1\" == -n ]] && shift; echo \"SUDO \$*\" >>'$T/calls.log'; exec \"\$@\""
stub busctl "echo \"BUSCTL \$*\" >>'$T/calls.log'"
stub systemctl "echo \"SYSTEMCTL \$*\" >>'$T/calls.log'"
stub stat "[[ \"\$1\" == -fc ]] && { echo cgroup2fs; exit 0; }; exec /usr/bin/stat \"\$@\""
export PATH="$T/bin:$PATH"

do_log() { echo "LOG $*"; }
# shellcheck source=../run/check-pre-push.func.sh
. "$FUNC"
# shellcheck source=../../../lib/bash/funcs/gate-slot.func.sh
. "$LIB"
_pp_cache_has() { return 1; }; _pp_cache_add() { :; }
_pp_missing_tools() { :; }; _pp_key() { echo k; }; _pp_paths() { echo x; }
_pp_baseline_tree() { return 1; }
eval "$(declare -f _pp_verdict | sed '1s/^_pp_verdict/_pp_verdict_real/')"
_pp_verdict() { echo "VERDICT $*"; _pp_verdict_real "$@"; }
_PP_LOG="$T/pre-push.log" _PP_TOP="$T/tree" _PP_HEAD=deadbeef _PP_TIER="fast"
export PRE_PUSH_SLOT_PARTS="heavy"

# the part body: records where it ran and sets a global of the gate shell
_p_heavy() { echo "PART-PID=$BASHPID GATE-PID=$$ PART-HELD=${SPL_GATE_SLOT_HELD:-} PART-SWITCH=${PRE_PUSH_LANE_SHARES:-}/${LANE_SHARE_TEST:-}"; _PART_GLOBAL="set"; touch "$T/ran.$1"; }
_p_a() { _p_heavy a; }; _p_b() { _p_heavy b; }; _p_c() { _p_heavy c; }; _p_d() { _p_heavy d; }
_p_e() { _p_heavy e; }; _p_f() { _p_heavy f; }; _p_g() { _p_heavy g; }; _p_h() { _p_heavy h; }

run() {  # <label> <fn> -> its log, RESULT <failed>|<stat>, the global and marker after it
  local -a _PP_NAMES=() _PP_STAT=() _PP_SECS=(); local _PP_FAILED=0 _PP_BASE_WT=""
  _PART_GLOBAL=""
  _pp_run "$1" "$2" "$T/tree" nobase heavy 2>&1
  echo "RESULT $_PP_FAILED|${_PP_STAT[0]:-}"
  echo "AFTER-GLOBAL=${_PART_GLOBAL:-} AFTER-HELD=${SPL_GATE_SLOT_HELD:-} AFTER-ACTIVE=${_PP_LS_ACTIVE:-}"
}
fresh() { unset _PP_LS_USABLE; _PP_SLOT_REFUSED="" _PP_WAIT_SUM=0; : >"$T/calls.log"; }
mkdir -p "$T/tree"

# a holder of the only slot until $T/h.go appears
LIB="$LIB" D="$T" SPOOL_AGENT_ID=x-holder bash -c '
  . "$LIB"; gate_slot_acquire holder; touch "$D/h.in"
  while [[ ! -e "$D/h.go" ]]; do sleep 0.1; done; gate_slot_release' >"$T/holder.log" 2>&1 &
pids+=("$!")
wait_event 20 has h.in || fail "setup: the holder never got the slot"

# 1. OFF: the slot code, unchanged
fresh; out="$(run a _p_a)"
[[ ! -e "$T/ran.a" ]] && pass "1: OFF, slot held: the part did not run" || fail "1: it ran: $out"
check "1: OFF: SLOT-BUSY at the cap" "VERDICT heavy SLOT-BUSY" "$out"
[[ ! -s "$T/calls.log" ]] && pass "1: OFF: no sudo / busctl call" || fail "1: calls: $(cat "$T/calls.log")"

# 2 + 3. ON: no slot, its own scope
fresh; out="$(PRE_PUSH_LANE_SHARES=on run b _p_b)"
[[ -e "$T/ran.b" ]] && pass "2: ON, slot held: the part ran at once" || fail "2: it did not run: $out"
check "2: ON: it PASSes" "RESULT 0|PASS" "$out"
l2="$(grep ' PART heavy PASS ' "$T/pre-push.log" | tail -1)"
[[ -n "$l2" && "$l2" != *slot-wait=* ]] && pass "2: its PART line has no slot-wait=" || fail "2: PART line: ${l2:-<none>}"
ppid="$(sed -n 's/.*PART-PID=\([0-9]*\) GATE-PID=\([0-9]*\).*/\1 \2/p' <<<"$out")"
[[ -n "$ppid" && "${ppid% *}" != "${ppid#* }" ]] && pass "2: it ran in a subshell ($ppid)" || fail "2: pids: ${ppid:-<none>}"
check "2: the part sees SPL_GATE_SLOT_HELD=share" "PART-HELD=share" "$out"
check "2: no global, marker or share left after it" "AFTER-GLOBAL= AFTER-HELD= AFTER-ACTIVE=" "$out"
check "2: the part's own suite does not inherit the switch" "PART-SWITCH=/" "$out"
calls="$(cat "$T/calls.log")"
check "3: a transient scope with the part's own pid" "StartTransientUnit ssa(sv)a(sa(sv)) spool-part-heavy-${ppid% *}.scope fail 7 PIDs au 1 ${ppid% *} Slice s spool-lanes.slice" "$calls"
check "3: cpu weight 100, cap 50 % of the CPUs" "CPUWeight t 100 CPUQuotaPerSecUSec t $(( $(nproc) * 50 * 10000 ))" "$calls"
check "3: MemoryHigh 20 %, MemoryMax 30 % of RAM, IOWeight 100" "MemoryHigh t $(( 65536000 * 1024 * 20 / 100 )) MemoryMax t $(( 65536000 * 1024 * 30 / 100 )) IOWeight t 100 0" "$calls"
check "3: the slice gets its weight and memory cap" "systemctl set-property --runtime spool-lanes.slice CPUWeight=200 MemoryMax=70%" "$calls"
check "2: a busctl that moved nothing: a WARN, the part still ran" "did not take this process" "$out"

# 2c + 2d (SPL-9100): an awk like mawk 1.3.4 (prints an integer over 2^31 as
# %.6g), then an awk slow enough that SECONDS ticks over inside a guard that
# never waits; both deterministic, on $T/awk/bin ahead of the other stubs
REAL_AWK="$(command -v awk)"; mkdir -p "$T/awk/bin"
cat >"$T/awk/bin/awk" <<EOF_AWK
#!/usr/bin/env bash
[[ -e '$T/awk.slow' && "\$*" == *avg10=* ]] && sleep 1.1
'$REAL_AWK' "\$@" | while IFS= read -r l; do
  if [[ "\$l" =~ ^[0-9]{10,}\$ ]] && (( \${#l} > 10 || l > 2147483647 )); then printf '%.6g\n' "\$l"; else printf '%s\n' "\$l"; fi
done
EOF_AWK
chmod +x "$T/awk/bin/awk"
check "2c: the stub awk prints like mawk" "6.71089e+10" "$(PATH="$T/awk/bin:$PATH" awk 'BEGIN { print 65536000 * 1024 }')"
fresh; out="$(PATH="$T/awk/bin:$PATH" PRE_PUSH_LANE_SHARES=on run b _p_b)"
check "2c: under a mawk-style awk the part PASSes" "RESULT 0|PASS" "$out"
lacks "2c: no bash arithmetic error" "syntax error" "$out"
check "2c: MemoryHigh / MemoryMax in whole bytes" "MemoryHigh t $(( 65536000 * 1024 * 20 / 100 )) MemoryMax t $(( 65536000 * 1024 * 30 / 100 ))" "$(cat "$T/calls.log")"
fresh; touch "$T/awk.slow"; out="$(PATH="$T/awk/bin:$PATH" PRE_PUSH_LANE_SHARES=on run b _p_b)"; rm -f "$T/awk.slow"
check "2d: a guard read that crosses a second: the part PASSes" "RESULT 0|PASS" "$out"
l2="$(grep ' PART heavy PASS ' "$T/pre-push.log" | tail -1)"
[[ -n "$l2" && "$l2" != *slot-wait=* ]] && pass "2d: a guard that did not wait adds no slot-wait=" || fail "2d: PART line: ${l2:-<none>}"

# 1b. OFF with a free slot: the part runs in the gate's own shell
touch "$T/h.go"; wait_event 20 bash -c "! grep -q . '$T/slots/slot-1.who' || grep -q released '$T/slots/slot-1.who'" || true
fresh; out="$(run c _p_c)"
check "1: OFF, free slot: it PASSes" "RESULT 0|PASS" "$out"
check "1: OFF: it ran in the gate's own shell (its global is still set)" "AFTER-GLOBAL=set" "$out"
[[ ! -s "$T/calls.log" ]] && pass "1: OFF: no sudo / busctl call" || fail "1: calls: $(cat "$T/calls.log")"

# 4. the guard: memory short
fresh; out="$(LANE_SHARE_MEMINFO="$T/meminfo.low" PRE_PUSH_LANE_SHARES=on run d _p_d)"
[[ ! -e "$T/ran.d" ]] && pass "4: MemAvailable 2 GB < 8: the part did not run" || fail "4: it ran: $out"
check "4: it waited for memory" "waits for memory" "$out"
check "4: SLOT-BUSY at the cap" "VERDICT heavy SLOT-BUSY" "$out"
lacks "4: no scope made" "StartTransientUnit" "$(cat "$T/calls.log")"
out="$(_PP_SLOT_REFUSED=1; LANE_SHARE_MEMINFO="$T/meminfo.low" PRE_PUSH_LANE_SHARES=on run e _p_e)"
lacks "4: a later part of the same run is refused at once" "waits for memory" "$out"
check "4: and is SLOT-BUSY" "VERDICT heavy SLOT-BUSY" "$out"

# 5. the guard: PSI memory full
fresh; out="$(LANE_SHARE_PSI_MEM="$T/psi.high" PRE_PUSH_LANE_SHARES=on run f _p_f)"
[[ ! -e "$T/ran.f" ]] && pass "5: PSI memory full 50 > 10: the part did not run" || fail "5: it ran: $out"
check "5: SLOT-BUSY" "VERDICT heavy SLOT-BUSY" "$out"

# 6. CONTROL: no sudo -n -> the slot code (the slot is free now: it runs with it)
fresh; touch "$T/sudo.no"; out="$(PRE_PUSH_LANE_SHARES=on run g _p_g)"; rm -f "$T/sudo.no"
check "6: CONTROL a WARN names the missing sudo" "busctl or sudo -n is missing" "$out"
check "6: CONTROL it ran in the gate's shell, as with slots" "AFTER-GLOBAL=set" "$out"

# 7. CONTROL: an outer holder
fresh; out="$(SPL_GATE_SLOT_HELD=capped PRE_PUSH_LANE_SHARES=on run h _p_h)"
lacks "7: CONTROL under an outer holder: no scope" "StartTransientUnit" "$(cat "$T/calls.log")"
check "7: CONTROL it ran in the gate's shell" "AFTER-GLOBAL=set" "$out"

# 8. the switch
sw() { (unset SPOOL_TEST; SPOOL_DESK_BOX="$1" _pp_ls_switch); }
check "8: cnf default lane_shares: off" "off" "$(sw boxz)"
check "8: cnf lane_shares_by_box.boxa: on" "on" "$(sw boxa)"
echo SPOOL_BOX_LANE_SHARES=off >"$T/box.env"
check "8: box.env beats the cnf row" "off" "$(sw boxa)"
echo 'SPOOL_BOX_LANE_SHARES="on"' >"$T/box.env"
check "8: box.env on" "on" "$(sw boxz)"
check "8: PRE_PUSH_LANE_SHARES beats box.env" "off" "$(PRE_PUSH_LANE_SHARES=off sw boxz)"
(unset SPOOL_TEST LANE_SHARE_TEST; _pp_ls_take heavy); rc=$?
[[ "$rc" -eq 1 ]] && pass "8: box.env on inside a test: no share (rc 1)" || fail "8: _pp_ls_take rc $rc"
(unset LANE_SHARE_TEST; PRE_PUSH_LANE_SHARES=on _pp_ls_take heavy); rc=$?
[[ "$rc" -eq 1 ]] && pass "8: PRE_PUSH_LANE_SHARES=on inside a test: no share either (rc 1)" || fail "8: env on in a test: _pp_ls_take rc $rc"
: >"$T/box.env"

# 9. the repo cnf ships it off
check "9: the repo cnf: lane_shares: off" "off" "$(unset PRE_PUSH_BUDGET_CNF SPOOL_TEST; SPOOL_BOX_ENV=/nonexistent SPOOL_DESK_BOX=boxz _pp_ls_switch)"

[[ "$fails" -eq 0 ]] || { echo "check-pre-push-lane-share: $fails failure(s)"; exit 1; }
echo "check-pre-push-lane-share: all passed"
