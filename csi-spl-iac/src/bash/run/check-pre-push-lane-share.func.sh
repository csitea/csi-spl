#!/bin/bash
# Lane shares (SPL-8315, spec 206 F10): with the switch ON, a gate slot part
# takes no gate slot. It runs in its own transient cgroup v2 scope,
# spool-part-<part>-<pid>.scope in spool-lanes.slice, made by the system
# manager (root, sudo -n) with the part's subshell as its one process, and the
# kernel shares the box: CPUWeight, a CPU cap (CPUQuota, % of the box's CPUs),
# MemoryHigh / MemoryMax (% of RAM) and IOWeight, from cnf
# env.prepush.lane_share. The slice itself gets slice_cpu_weight (gate parts
# above user.slice, where the agents run) and slice_mem_max_pct (all parts
# together). A box-level guard stays: no part starts while PSI memory full
# avg10 is over guard_psi_mem_full_avg10 or MemAvailable is under
# guard_mem_avail_gb; it polls every guard_poll_s, and past guard_wait_max_s
# the part is refused as a slot part is (rc 3, SLOT-BUSY). The guard wait is
# reported as the part's slot-wait, so the PART lines stay comparable.
#
# Measured before it (do_report_lane_shares, 2026-12-10..12-17, n = 10821 and
# 15217 PART lines): lanes waited 57 h for a slot on one box and 690 h on the
# other, with 36..45 GB of 62 available while they waited; CPU was 8.6..14.7 %
# idle then, so the shares trade slot wait for shared CPU.
#
# The switch, first set one wins: PRE_PUSH_LANE_SHARES (on|off, one run),
# SPOOL_BOX_LANE_SHARES in the box's box.env (a box id is estate data),
# cnf env.prepush.lane_shares_by_box.<box>, cnf env.prepush.lane_shares,
# off. OFF is the gate as before: _pp_ls_take returns 1 and the slot code
# runs, _pp_ls_wrap runs the part in the gate's own shell.
# ON is not taken (the slot code runs) in CI, under a part that already
# holds a slot or a share (SPL_GATE_SLOT_HELD: the part's own suite), inside
# a test (_gs_in_test, whatever set the switch; LANE_SHARE_TEST=1 is the
# lane-share test's own opt-in), or when root cannot make a scope (no sudo
# -n, no busctl, no cgroup v2: a WARN). A part's subshell drops
# PRE_PUSH_LANE_SHARES and LANE_SHARE_TEST, so the suite it runs never
# inherits them: a live run with PRE_PUSH_LANE_SHARES=on, 2026-12-17, had
# its iac part's own gate tests make real scopes and FAIL (n=1).
# Test: csi-spl-iac/src/bash/tests/check-pre-push-lane-share.tst.sh

_PP_LS_ACTIVE=""
_pp_ls_switch() {  # -> on|off
  local v="${PRE_PUSH_LANE_SHARES:-}" f k cnf box here
  if [[ -n "$v" ]]; then echo "$v"; return 0; fi
  [[ "${GITHUB_ACTIONS:-}" == true || "${SPOOL_TEST:-}" == 1 ]] && { echo off; return 0; }
  f="${SPOOL_BOX_ENV:-${SPOOL_LIVE_ROOT:-/var/spool-hub}/box.env}"
  if [[ -r "$f" ]]; then
    while IFS='=' read -r k v || [[ -n "$k" ]]; do
      [[ "${k#export }" == SPOOL_BOX_LANE_SHARES ]] || continue
      v="${v%$'\r'}"; v="${v//[\"\']/}"; [[ -n "$v" ]] && { echo "$v"; return 0; }
    done <"$f"
  fi
  here="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && cd ../../../.. && pwd)"
  cnf="${PRE_PUSH_BUDGET_CNF:-$here/csi-spl-cnf/csi-spl/all.env.yaml}"
  box="$( (. "$here/csi-spl-orc/lib/bash/funcs/spl-desk-box.func.sh" && spl_box_name) 2>/dev/null)"
  awk -v box="$box" '
    /^[^ #]/ { e = ($0 ~ /^env:/); p = 0; next }
    e && /^  [^ #]/ { p = ($0 ~ /^  prepush:/); m = 0; next }
    p && /^    lane_shares_by_box:/ { m = 1; s = $0; sub(/^[^:]*:/, "", s); gsub(/[{} \t]/, "", s)
      n = split(s, kv, ","); for (i = 1; i <= n; i++) { split(kv[i], a, ":"); if (box != "" && a[1] == box) by = a[2] }; next }
    p && m && /^      [^ #]/ { s = $0; gsub(/[ \t"]/, "", s); split(s, a, ":"); if (box != "" && a[1] == box) by = a[2]; next }
    p && /^    [^ #]/ { m = 0 }
    p && /^    lane_shares:/ { d = $2 }
    END { print (by != "" ? by : (d != "" ? d : "off")) }' "$cnf" 2>/dev/null || echo off
}

_pp_ls_val() {  # <key> <default> -> cnf env.prepush.lane_share.<key>, else the default
  local k v out="$2"
  while read -r k v; do [[ "$k" == "$1" ]] && out="$v"; done < <(_pp_budget_table "$(_pp_budget_cnf)" lane_share)
  echo "$out"
}

# <part> -> 0 = run it under a share, no slot; 1 = OFF or unusable, take a
# slot as before; 3 = the memory guard refused it (as a slot refusal)
_pp_ls_take() {
  _PP_LS_ACTIVE=""
  [[ -z "${SPL_GATE_SLOT_HELD:-}" ]] || return 1
  [[ "$(_pp_ls_switch)" == on ]] || return 1
  if ! declare -F _gs_in_test >/dev/null; then
    # shellcheck source=../../../lib/bash/funcs/gate-slot.func.sh
    . "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && cd ../../.. && pwd)/lib/bash/funcs/gate-slot.func.sh"
  fi
  [[ "${LANE_SHARE_TEST:-}" == 1 ]] || ! _gs_in_test || return 1
  _pp_ls_usable || return 1
  _pp_ls_guard "$1" || return 3
  _PP_LS_ACTIVE="$1"
  return 0
}
_pp_ls_drop() { _PP_LS_ACTIVE=""; }

_pp_ls_usable() {  # once per run: root can make a scope here
  if [[ -z "${_PP_LS_USABLE:-}" ]]; then
    _PP_LS_USABLE=no
    if [[ "$(stat -fc %T "${LANE_SHARE_CGROUP_ROOT:-/sys/fs/cgroup}" 2>/dev/null)" != cgroup2fs ]]; then
      echo "pre-push: WARN lane shares are on but this box has no cgroup v2 -- gate slots as before"
    elif ! command -v busctl >/dev/null 2>&1 || ! sudo -n true 2>/dev/null; then
      echo "pre-push: WARN lane shares are on but busctl or sudo -n is missing -- gate slots as before"
    else
      _PP_LS_USABLE=yes
      sudo -n systemctl set-property --runtime spool-lanes.slice "CPUWeight=$(_pp_ls_val slice_cpu_weight 200)" \
        "MemoryMax=$(_pp_ls_val slice_mem_max_pct 70)%" >/dev/null 2>&1 \
        || echo "pre-push: WARN spool-lanes.slice limits not set -- each part keeps its own"
    fi
  fi
  [[ "$_PP_LS_USABLE" == yes ]]
}

# The box guard: wait while memory is short; its wait is the part's slot-wait
_pp_ls_guard() {  # <part>
  local psi_max gb_min max poll t0="$SECONDS" said=0 psi avail
  psi_max="$(_pp_ls_val guard_psi_mem_full_avg10 10)"; gb_min="$(_pp_ls_val guard_mem_avail_gb 8)"
  max="${SPL_GATE_SLOT_WAIT_MAX:-$(_pp_ls_val guard_wait_max_s 3600)}"; poll="$(_pp_ls_val guard_poll_s 5)"
  [[ -z "${_PP_SLOT_REFUSED:-}" ]] || { _PP_SLOT_WAIT=0; return 1; }  # one refusal per run, as the slots
  while :; do
    psi="$(awk '$1 == "full" { sub(/avg10=/, "", $2); print int($2) }' "${LANE_SHARE_PSI_MEM:-/proc/pressure/memory}" 2>/dev/null)"
    avail="$(awk '$1 == "MemAvailable:" { print int($2 / 1048576) }' "${LANE_SHARE_MEMINFO:-/proc/meminfo}" 2>/dev/null)"
    (( ${psi:-0} <= psi_max && ${avail:-$gb_min} >= gb_min )) && break
    if (( SECONDS - t0 >= max )); then
      _PP_SLOT_WAIT=$(( SECONDS - t0 )); _PP_WAIT_SUM=$(( ${_PP_WAIT_SUM:-0} + _PP_SLOT_WAIT )); _PP_SLOT_REFUSED=1
      return 1
    fi
    (( said++ )) || echo "pre-push: $1 waits for memory: PSI memory full avg10 ${psi:-?} % (max $psi_max), MemAvailable ${avail:-?} GB (min $gb_min) -- cnf env.prepush.lane_share.guard_*"
    sleep "$poll"
  done
  # no sleep, no wait: SECONDS can tick over between t0 and here (SPL-9100)
  _PP_SLOT_WAIT=0; (( said )) && _PP_SLOT_WAIT=$(( SECONDS - t0 )); _PP_WAIT_SUM=$(( ${_PP_WAIT_SUM:-0} + _PP_SLOT_WAIT ))
  return 0
}

# <fn> <args...>: OFF runs it here, as before; ON runs it in a subshell that
# first moves itself into its own scope (a failed move: a WARN, it still runs)
_pp_ls_wrap() {
  [[ -n "$_PP_LS_ACTIVE" ]] || { "$@"; return; }
  ( _pp_ls_enter "$_PP_LS_ACTIVE"; export SPL_GATE_SLOT_HELD=share
    unset PRE_PUSH_LANE_SHARES LANE_SHARE_TEST; "$@" )
}
_pp_ls_enter() {  # <part>: moves this subshell ($BASHPID) into a new scope
  local pid="$BASHPID" ncpu mem unit i
  ncpu="$(nproc 2>/dev/null || echo 1)"
  # kB from awk as printed, bytes in bash: mawk prints a product over 2^31 as
  # 6.71089e+10 and its printf %d clamps it to 2147483647 (SPL-9100)
  mem="$(awk '$1 == "MemTotal:" { print $2 }' "${LANE_SHARE_MEMINFO:-/proc/meminfo}" 2>/dev/null)"
  [[ "$mem" =~ ^[0-9]+$ ]] && mem=$(( mem * 1024 )) || mem=0
  unit="spool-part-${1//[^a-z0-9-]/-}-$pid.scope"
  sudo -n busctl call org.freedesktop.systemd1 /org/freedesktop/systemd1 org.freedesktop.systemd1.Manager \
    StartTransientUnit 'ssa(sv)a(sa(sv))' "$unit" fail 7 PIDs au 1 "$pid" Slice s spool-lanes.slice \
    CPUWeight t "$(_pp_ls_val cpu_weight 100)" \
    CPUQuotaPerSecUSec t "$(( ncpu * $(_pp_ls_val cpu_pct 50) * 10000 ))" \
    MemoryHigh t "$(( ${mem:-0} * $(_pp_ls_val mem_high_pct 20) / 100 ))" \
    MemoryMax t "$(( ${mem:-0} * $(_pp_ls_val mem_max_pct 30) / 100 ))" \
    IOWeight t "$(_pp_ls_val io_weight 100)" 0 >/dev/null 2>&1 \
    || { echo "pre-push: WARN $1: no scope ($unit refused) -- it runs without its share limits"; return 0; }
  for (( i = 0; i < ${LANE_SHARE_ENTER_TRIES:-30}; i++ )); do
    grep -q "/$unit\$" "/proc/$pid/cgroup" 2>/dev/null && { echo "pre-push: $1 runs in its lane share $unit (no gate slot)"; return 0; }
    sleep 0.1
  done
  echo "pre-push: WARN $1: $unit did not take this process within 3 s -- it runs without its share limits"
}
