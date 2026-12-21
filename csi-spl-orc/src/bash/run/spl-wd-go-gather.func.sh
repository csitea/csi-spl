#!/bin/bash
#------------------------------------------------------------------------------
# The watchdog's file reads in Go (SPL-8806, spec 206 Go port slice 1). One
# tick of do_spl_watchdog over 8 agents forked 543 times in spl_wd_gather,
# its hottest path (wd-fork-budget sandbox, n=1, origin/master f1dea2eff0;
# csi-spl-doc/specs/206-delivery-throughput/wd-go-port-slice1.md). Its
# read-only half (spl_wd_gather_files) is `spool watchdog gather`, run ONCE
# a tick for every agent of <tick>/agents: one exec of the spool binary
# costs about 25 ms of CPU, so a call per agent would eat the gain.
#
# It writes each agent's ctx dir of this instance (ctx<.inst>/<id>, spec 102
# 10.4.1: the instance's own scratch) and ends it with .go = the tick's
# epoch. spl_wd_one then keeps that dir and runs only spl_wd_gather_live,
# under the agent's judge lock as before; the per-agent state files (the
# since files) stay there. No .go of this tick (no binary, an older one,
# a failed or timed-out call): the agent's bash path runs, unchanged.
#
#   spl_wd_go_ok        0 when SPOOL_BIN answers `watchdog probe` with
#                       "wd-gather 1"; probed on the first tick, again every
#                       WD_GO_REPROBE ticks (20) while it does not (the box
#                       spool is rebuilt from source after the code lands).
#                       WD_GO_GATHER=0 keeps the bash path.
#   spl_wd_go_gather    NOW TICK: the one call, bounded by WD_SCRIPT_TIMEOUT
#   spl_wd_go_ready     CTX NOW: 0 when the call prepared CTX this tick
#   spl_wd_go_fix       CTX: the two answers Go leaves to bash (.rundir_check:
#                       a dir asked as the agent user; .started: date -d)
#------------------------------------------------------------------------------

spl_wd_go_ok() {
  [[ "${WD_GO_GATHER:-1}" != 0 ]] || return 1
  [[ "${WD_GO:-}" == 1 ]] && return 0
  [[ -z "${WD_GO:-}" ]] || (( WD_TICK_SEQ % ${WD_GO_REPROBE:-20} == 0 )) || return 1
  local p
  p="$(GOMAXPROCS=1 timeout -k 1 5 "${SPOOL_BIN:-spool}" watchdog probe 2>/dev/null 5>&- 6>&- 7>&- 9>&-)" || p=""
  if [[ "$p" == "wd-gather 1" ]]; then WD_GO=1; return 0; fi
  WD_GO=0
  return 1
}

spl_wd_go_gather() {
  local now="$1" tick="$2" rc=0
  spl_wd_go_ok || return 0
  [[ -n "${WD_GO_GATE_RE+x}" ]] || WD_GO_GATE_RE="$(spl_wd_gate_re)"
  GOMAXPROCS=1 GOGC=off timeout -k 1 "$WD_SCRIPT_TIMEOUT" "$SPOOL_BIN" watchdog gather --tick "$tick" \
    --ctx-root "$WD_DIR/ctx$WD_SFX" --spool-root "$SPOOL_ROOT" --proc-root "${LEASE_PROC_ROOT:-/proc}" \
    --now "$now" --gate-re "$WD_GO_GATE_RE" 2>>"$tick/err" 5>&- 6>&- 7>&- 9>&- || rc=$?
  (( rc == 0 )) || spl_wd_log "GO${WD_INST:+ instance $WD_INST} watchdog gather rc=$rc: the bash reads for the agents it did not finish"
  return 0
}

spl_wd_go_ready() {
  local g=""
  { read -r g < "$1/.go"; } 2>/dev/null
  [[ -n "$g" && "$g" == "$2" ]]
}

spl_wd_go_fix() {
  local ctx="$1" v=""
  if [[ -f "$ctx/.rundir_check" ]]; then
    read -r v < "$ctx/.rundir_check" || true
    spl_rotate_as_agent test -d "$v" 2>/dev/null || echo "$v" > "$ctx/rundir_gone"
  fi
  if [[ -f "$ctx/.started" ]]; then
    read -r v < "$ctx/.started" || true
    v="$(date -u -d "${v:-x}" +%s 2>/dev/null)" && echo "$v" > "$ctx/session_start"
  fi
  return 0
}
