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
#   spl_wd_go_bin       ENV_BIN: the SPOOL_BIN the watchdog calls (SPL-9023)
#   spl_wd_go_ok        0 when SPOOL_BIN answers `watchdog probe` with
#                       "wd-gather 1"; probed on the first tick, again every
#                       WD_GO_REPROBE ticks (20) while it does not (the box
#                       spool is rebuilt from source after the code lands).
#                       WD_GO_GATHER=0 keeps the bash path. Off: ONE wd.log
#                       line with the binary, where it came from and why,
#                       again only when that reason changes.
#   spl_wd_go_gather    NOW TICK: the one call, bounded by WD_SCRIPT_TIMEOUT
#   spl_wd_go_ready     CTX NOW: 0 when the call prepared CTX this tick
#   spl_wd_go_fix       CTX: the two answers Go leaves to bash (.rundir_check:
#                       a dir asked as the agent user; .started: date -d)
#------------------------------------------------------------------------------

# spl_wd_go_bin ENV_BIN (SPL-9023): the watchdog runs from a snapshot,
# <wd dir>/code/<sha>/, that carries no csi-spl-api (spl_wd_upd_paths), so
# spool_env_resolve there found no build and fell back to the spool on PATH
# or ~/.local/bin/spool: on a box where that one was old, `watchdog probe`
# said `unknown command "watchdog"` and the Go gather stayed off, silently;
# rebuilding the source checkout's binary could not reach it. The order now:
#   1. ENV_BIN, the SPOOL_BIN the watchdog was started with (an operator's)
#   2. the source checkout's build (spl_wd_upd_src: WD_UPD_SRC, DESK_CRON_SRC,
#      <wd dir>/starter.src), when it is current (_spool_bin_stale)
#   3. what spool_env_resolve chose: the code tree's own build, or a fallback
# WD_GO_BIN_FROM says which, for the GO off line of spl_wd_go_ok.
spl_wd_go_bin() {
  local src built
  if [[ -n "$1" ]]; then SPOOL_BIN="$1"; WD_GO_BIN_FROM="the environment"; return 0; fi
  src="$(spl_wd_upd_src)"
  built="${src:+$src/csi-spl-api/src/go/spool-hub-api/bin/spool}"
  if [[ -n "$built" && -x "$built" ]]; then
    # the checkout is the starter's, owned by another user: name it safe for this git call only
    if GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0="$src" \
        SPOOL_BIN_STALE_WARN=0 _spool_bin_stale "$src" "$built"; then
      WD_GO_BIN_FROM="a fallback: the source checkout's $built is older than its sources"
    else
      SPOOL_BIN="$built"; WD_GO_BIN_FROM="the source checkout $src"; return 0
    fi
  else
    WD_GO_BIN_FROM="a fallback: no build in the source checkout ${src:-(none: no WD_UPD_SRC, DESK_CRON_SRC or starter.src)}"
  fi
  [[ "${SPOOL_BIN:-}" == */csi-spl-api/src/go/spool-hub-api/bin/spool ]] && WD_GO_BIN_FROM="the code tree's build"
  return 0
}

spl_wd_go_ok() {
  if [[ "${WD_GO_GATHER:-1}" == 0 ]]; then spl_wd_go_off "WD_GO_GATHER=0"; return 1; fi
  [[ "${WD_GO:-}" == 1 ]] && return 0
  [[ -z "${WD_GO:-}" ]] || (( WD_TICK_SEQ % ${WD_GO_REPROBE:-20} == 0 )) || return 1
  local p rc=0
  p="$(GOMAXPROCS=1 timeout -k 1 5 "${SPOOL_BIN:-spool}" watchdog probe 2>&1 5>&- 6>&- 7>&- 9>&-)" || rc=$?
  if [[ $'\n'"$p"$'\n' == *$'\n'"wd-gather 1"$'\n'* ]]; then WD_GO=1; WD_GO_WHY=""; return 0; fi
  WD_GO=0
  p="${p%%$'\n'*}"
  spl_wd_go_off "${SPOOL_BIN:-spool} (${WD_GO_BIN_FROM:-as resolved}) answered \`watchdog probe\` with rc=$rc: ${p:0:160}"
  return 1
}

# spl_wd_go_off WHY: the one wd.log line for a Go path that is off, again
# only when WHY changes (a reprobe every WD_GO_REPROBE ticks repeats none)
spl_wd_go_off() {
  [[ "$1" == "${WD_GO_WHY:-}" ]] && return 0
  WD_GO_WHY="$1"
  spl_wd_log "GO${WD_INST:+ instance $WD_INST} off, the bash gather path runs: $1"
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
