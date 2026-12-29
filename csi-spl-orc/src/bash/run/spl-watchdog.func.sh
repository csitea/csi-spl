#!/bin/bash
#------------------------------------------------------------------------------
# @description The box watchdog of spec 093 section 6: one loop per box, no
# @description model call. Every WD_TICK s it walks every local agent (a tmux
# @description window named <id>[@<this box>], or a process carrying
# @description SPOOL_AGENT_ID), fills its context dir once, runs each
# @description situation script features/watchdog/situations/s<N>.sh under
# @description `timeout WD_SCRIPT_TIMEOUT` (a hung script costs one script one
# @description tick, never the tick: FR-014), debounces the hits (6.1), applies
# @description the guards of 6.2 and the limits of 6.3, writes the verdict
# @description <spool root>/dispatch/wd.<id> ("HIT <code> <epoch>" or "OK <epoch>")
# @description for the able check, prints one verdict line per agent and
# @description acts: S1 rings at 120 s and takes over at 240 s, S2 never
# @description restarts (a login: ONE note while login-check can restore the
# @description seat, ONE blocker to the orchestrator once it failed; kind=auth:
# @description ONE blocker to the dispatcher, "login required (agy)" for agy
# @description and "API key refused" for the others; a usage
# @description limit: ONE blocker to the orchestrator naming the reset, ONE
# @description wake once its reset + WD_LIMIT_GRACE passed, and S1 does not
# @description take the seat over until 2 x WD_JOB_WAIT after that; a harness
# @description that EXITED on its limit, S2 and S3 together, is S2 until the
# @description reset + WD_LIMIT_GRACE and S3 from then, SPL-3979), S3 takes
# @description over, S4 (a tool call past its cap, or a grok permission
# @description prompt open past WD_GROK_PERM_MAX) Escape then takeover, S5
# @description Escape + note then takeover,
# @description S6 clears a poke-shaped box and re-pokes, S7 Escape once (the
# @description default-mode offer: bypass settings re-asserted + takeover,
# @description "No, keep bypass permissions" as the fallback), S8 reports the
# @description hook GAP once, S10 (SPL-9090, a harness pid in no tmux pane)
# @description reports ONCE to the orchestrator and never stops it, S9 (spec 102 8, stuck: a keystroke that never
# @description reached the model) sends the orchestrator the scrubbed pane
# @description once, then takes over; an unpoked unread inbox file is poked
# @description once (S9's POKE line). A takeover is do_spl_agent_restart
# @description (spec 102 4.1, T008), started detached; past
# @description RESTART_MAX_PER_HOUR restarts of an id in an hour (ONE counter,
# @description <id>/lifetime/restarts) the id is held out until the admin
# @description clears <id>/lifetime/heldout. DRY_RUN=1 (the default) writes
# @description the verdicts and only prints the actions.
# @description Spec 102 10.4.1 (T023a): up to 3 instances run at once
# @description (WD_INST 1..3), each under its own run.<inst>.lock with its own
# @description scratch (tick.<inst>/, ctx.<inst>/, last.tick.<inst>,
# @description resume.<inst>, heartbeat.<inst>.json); every agent is judged
# @description under <id>.judge.lock (flock -n), once per tick period by the
# @description pool, so the per-agent state (<id>.hits, .ep.*, the since
# @description files, s9.poked) is written by one instance at a time. The
# @description watchdog never takes the T003 id lock: the detached restart does.
# @description Spec 102 10.4.2 (T023b): at its tick start an instance checks
# @description its two peers and the crontab starter (spl-wd-peers.func.sh);
# @description every start goes through spl_wd_inst_start
# @description (spl-wd-inst-start.func.sh).
# @description Spec 102 10.4.4 (T025): after its peer checks an instance
# @description rolls out new desk-cron code by exec (spl-wd-self-update.func.sh).
# @param WD_INST / INSTANCE (optional) - this loop's instance 1..3; empty = the one 093 loop (run.lock, tick/, ctx/)
# @param WD_INST_START (optional) - instances to start detached when missing ("1 2 3"), then return: the cron entry (spl_wd_inst_start)
# @param WD_PEERS (optional) - 1 (default; 0 under SPOOL_TEST=1): an instance checks its peers and the crontab starter
# @param WD_JUDGE_LOCK (optional) - 1 (default); 0 drops the judge lock (the tests' control only)
# @param WD_TICKS (optional) - ticks to run, default 0 = forever (the loop); 1 = one proof tick
# @param WD_TICK (optional) - seconds per tick, default 30
# @param WD_LOCK_WAIT (optional) - seconds a starting loop waits for its run.<inst>.lock (a peer's probe holds it for an instant), default 3
# @param DRY_RUN (optional) - 1 (default): no key, ring, note or takeover; 0: act
# @param WD_SCRIPT_TIMEOUT (optional) - seconds per situation script, default 5
# @param WD_START_GRACE (optional) - seconds after a session start, the opening of a pane with no harness yet, or a box resume with no situation, default 180
# @param RESTART_MAX_PER_HOUR (optional) - restarts per id per rolling hour, default 3 (spec 102 6.1)
# @param WD_TAKEOVER_MAX (optional) - do_spl_wd_takeover's own limit (a seat's request), default 2
# @param WD_BOOT_S3_WAIT (optional) - seconds after a boot a takeover (S3 and the rest, not the boot pass's own) waits for the boot pass, default 3600
# @param WD_TAKEOVER_RETRY (optional) - seconds after an S3 takeover whose session is dead again before it is retried, default WD_START_WAIT + WD_START_GRACE (300)
# @param WD_LIMIT_GRACE (optional) - seconds past a usage limit's reset before the ONE wake of a seat still on its limit, default 120
# @param WD_LIMIT_BACKOFF (optional) - seconds a usage limit with no readable reset time is waited out before that wake, default 3600
# @param WD_JOBS (optional) - agents checked at once, default 8
# @param WD_S1_TOOL_CAP (optional) - seconds a running tool call (heartbeat tool + tool_since) holds S1, default 900
# @param WD_TURN_ERR_WAIT (optional) - seconds with no progress after a grok turn that ended on an error (events.jsonl turn_ended outcome error) before S1 hits; it rings, and takes over at 2 x WD_JOB_WAIT, default WD_JOB_WAIT
# @param WD_GROK_PERM_MAX (optional) - seconds a grok permission prompt may stay open before S4 hits, default cnf env.box.grok_cli.permission_prompt_max_sec, else 180
# @param WD_SITUATIONS (optional) - the situation scripts dir (tests)
# @param WD_ONE_PROC (optional) - 1 (default): an agent's situation scripts run in one bash (features/watchdog/run-situations.sh); 0: one bash each
# @param WD_ONLY (optional) - space-separated ids: check only these (a drill on scratch ids next to the live loop)
# @param WD_STATE_DIR (optional) - the state dir (lock, debounces, ctx), default <spool root>/dispatch/wd; another one runs beside the live loop
# @param WD_LOGIN_HEAL_GRACE (optional) - s login-check gets to restore a seat on a login screen, default 900
# @param WD_S2_LOGIN_STALE (optional) - s a transcript or heartbeat login error stays an S2 kind=login verdict by itself, default 1800; older (or older than the harness process), the pane now decides (SPL-9182)
# @param WD_LOGIN_RELAPSE (optional) - s after a restore in which the same screen means the restore did not hold, default 3600
# @param LOGIN_STATE_DIR (optional) - login-check's state dir, default spl_claude_login_state_dir (<SPL_VAR_APP_DIR>/agent-login-check)
# @param WD_PS_CMD / WD_SEND / WD_TAKEOVER_CMD / ROTATE_TMUX (optional) - seams for the tests: ps, spool-send.sh, the restart, tmux
# @example WD_TICKS=1 ./run -a do_spl_watchdog
# @example DRY_RUN=0 ./run -a do_spl_watchdog
# @example WD_ONLY="c-981 c-982" WD_STATE_DIR=/var/tmp/wd-drill DRY_RUN=0 WD_TICKS=20 ./run -a do_spl_watchdog
# @example WD_INST_START="1 2 3" ./run -a do_spl_watchdog
#------------------------------------------------------------------------------
declare -F spl_rotate_conf >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-rotate-lib.func.sh"
declare -F spl_wd_log_rotate >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-wd-ensure.func.sh"
declare -F spl_wd_peers >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-wd-peers.func.sh"
declare -F _lc_foot >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-agent-login-check.func.sh"
declare -F spl_wd_self_update >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-wd-self-update.func.sh"
declare -F spl_work_window_lane_why >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-work-windows.func.sh"
declare -F spl_wd_orch_outcome >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-wd-orch-outcome.func.sh"
declare -F spl_gate_re >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-gate-re.func.sh"
declare -F spl_wd_go_gather >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-wd-go-gather.func.sh"

# _spl_wd_deps: SPL_WD_RUN_DIR and spl_role_seat, the role seat ids in their
# live vendor letter (SPL-1695), set on the first call, not at source time,
# so the ./run loader keeps this file lazy (spec 027, p8-01)
_spl_wd_deps() {
  [[ -n "${SPL_WD_RUN_DIR:-}" ]] || SPL_WD_RUN_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  declare -F spl_role_seat >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../features/spawn-agents/lib/spool-env.inc.sh"
  return 0
}

do_spl_watchdog() {
  _spl_wd_deps
  if [[ -n "${WD_INST_START:-}" ]]; then
    local i rc=0
    for i in $WD_INST_START; do spl_wd_inst_start "$i" || rc=1; done
    return "$rc"
  fi
  spl_wd_init || return 1
  local n=0 t0 left
  if [[ -z "$WD_INST" && -f "$WD_DIR/run.1.lock" ]] && ! flock -n "$WD_DIR/run.1.lock" true; then
    do_log "INFO watchdog instance 1 runs on this box: no 093 loop beside it ($WD_DIR/run.1.lock)"
    return 0
  fi
  # an instance that self-updated (exec, 10.4.4) still holds its lock on fd 7
  [[ -n "${WD_UPD_EXEC:-}" ]] && flock -n 7 2>/dev/null || exec 7>>"$WD_DIR/run$WD_SFX.lock"
  # SPL-8936: a forever loop waits WD_LOCK_WAIT s, not 0: a peer's probe
  # (flock -n, spl_wd_peer_state) holds a free lock for an instant, and a
  # loop that met it exited "already runs" and stayed dead under a dry peer.
  # A live instance holds the lock for good, so a second loop still exits.
  if ! flock -w "$(( WD_TICKS > 0 ? WD_TICK : WD_LOCK_WAIT ))" 7; then
    do_log "INFO watchdog${WD_INST:+ instance $WD_INST} already runs on this box ($WD_DIR/run$WD_SFX.lock)"
    return 0
  fi
  echo "$$" > "$WD_DIR/run$WD_SFX.pid"
  while :; do
    # SPL-4566: a loop a test started ends with that test
    spl_test_owner_gone && { do_log "INFO watchdog${WD_INST:+ instance $WD_INST}: its test is gone (SPL_TEST_OWNER=$SPL_TEST_OWNER) - stop"; break; }
    t0="$(date +%s)"
    spl_wd_keeper_lock
    spl_wd_tick
    n=$((n + 1))
    if (( WD_TICKS > 0 && n >= WD_TICKS )); then break; fi
    left=$(( WD_TICK - ($(date +%s) - t0) ))
    if (( left > 0 )); then spl_wd_upd_sleep "$left"; fi
  done
  return 0
}

# Instance 1 also holds the 093 keeper's run.lock (fd 9) and writes its
# run.pid and last.tick, so do_spl_wd_ensure reads it as the box's loop and
# starts no second one; retried every tick while a 093 loop still holds it.
spl_wd_keeper_lock() {
  [[ "$WD_INST" == 1 && -z "${WD_KEEPER_HELD:-}" ]] || return 0
  exec 9>>"$WD_DIR/run.lock"
  if flock -n 9; then
    WD_KEEPER_HELD=1
    echo "$$" > "$WD_DIR/run.pid"
  else
    exec 9>&-
  fi
  return 0
}

spl_wd_init() {
  _spl_wd_deps
  local env_bin="${SPOOL_BIN:-}"
  spl_rotate_conf || return 1
  WD_DIR="${WD_STATE_DIR:-$LEASE_DIR/wd}"
  WD_LOG="$LEASE_DIR/wd.log"
  WD_SITUATIONS="${WD_SITUATIONS:-$SPL_WD_RUN_DIR/../features/watchdog/situations}"
  WD_INST="${WD_INST:-${INSTANCE:-}}"
  [[ -z "$WD_INST" || "$WD_INST" =~ ^[1-3]$ ]] || { do_log "FATAL WD_INST (INSTANCE) must be 1, 2 or 3, got: '$WD_INST'"; return 1; }
  WD_SFX="${WD_INST:+.$WD_INST}"
  WD_CODE_SHA="$(spl_wd_code_sha "$SPL_WD_RUN_DIR")"
  WD_SHA="${WD_CODE_SHA:0:9}"
  WD_TICK_SEQ=0 WD_PROGRESS_SEQ=0
  : "${WD_TICKS:=0}" "${WD_TICK:=30}" "${WD_SCRIPT_TIMEOUT:=5}" "${WD_START_GRACE:=180}" "${WD_LOCK_WAIT:=3}"
  : "${WD_TAKEOVER_MAX:=2}" "${WD_JOBS:=8}" "${WD_JOB_WAIT:=120}" "${WD_LOOP_N:=5}" "${RESTART_MAX_PER_HOUR:=3}" "${WD_S1_TOOL_CAP:=900}" "${WD_TURN_ERR_WAIT:=$WD_JOB_WAIT}"
  local k
  for k in WD_TICKS WD_TICK WD_LOCK_WAIT WD_SCRIPT_TIMEOUT WD_START_GRACE WD_TAKEOVER_MAX WD_JOBS WD_JOB_WAIT WD_LOOP_N RESTART_MAX_PER_HOUR WD_S1_TOOL_CAP WD_TURN_ERR_WAIT; do
    [[ "${!k}" =~ ^[0-9]+$ ]] || { do_log "FATAL $k must be a whole number, got: '${!k}'"; return 1; }
  done
  k="${WD_START_WAIT:-120}"; [[ "$k" =~ ^[0-9]+$ ]] || k=120
  : "${WD_TAKEOVER_RETRY:=$(( k + WD_START_GRACE ))}"
  [[ "$WD_TAKEOVER_RETRY" =~ ^[0-9]+$ ]] || { do_log "FATAL WD_TAKEOVER_RETRY must be a whole number, got: '$WD_TAKEOVER_RETRY'"; return 1; }
  (( WD_TICK > 0 && WD_JOBS > 0 && WD_SCRIPT_TIMEOUT > 0 )) ||
    { do_log "FATAL WD_TICK, WD_JOBS and WD_SCRIPT_TIMEOUT must be at least 1"; return 1; }
  [[ -d "$WD_SITUATIONS" ]] || { do_log "FATAL no situation scripts in $WD_SITUATIONS"; return 1; }
  WD_FROM="${WD_FROM:-${LEASE_ORCH:-$(spl_role_seat 1)}}"
  WD_SEND="${WD_SEND:-$ROTATE_SEND}"
  WD_BOX="${ROTATE_BOX:-}"
  declare -F spl_wd_grok_perm_max >/dev/null || source "$SPL_WD_RUN_DIR/spl-wd-grok-perm.func.sh"
  WD_GROK_PERM_MAX="$(spl_wd_grok_perm_max)"
  export WD_JOB_WAIT WD_LOOP_N WD_BOX WD_S1_TOOL_CAP WD_GROK_PERM_MAX WD_TURN_ERR_WAIT
  mkdir -p "$WD_DIR/ctx$WD_SFX" || { do_log "FATAL cannot create $WD_DIR"; return 1; }
  spl_wd_peers_conf || return 1
  spl_wd_upd_conf || return 1
  spl_wd_go_bin "$env_bin"
  return 0
}

# ---- one tick ------------------------------------------------------------------

spl_wd_tick() {
  local now last tick="$WD_DIR/tick$WD_SFX" id pid pane
  spl_wd_tick_t0
  now="$(spl_lease_now)"
  last="$(spl_wd_upd_last "$(cat "$WD_DIR/last.tick$WD_SFX" 2>/dev/null || true)")"
  spl_wd_resume "$now" "$last"
  echo "$now" > "$WD_DIR/last.tick$WD_SFX"
  if [[ -n "${WD_KEEPER_HELD:-}" ]]; then echo "$now" > "$WD_DIR/last.tick"; fi
  WD_TICK_SEQ=$((WD_TICK_SEQ + 1))
  # shellcheck disable=SC2034 # read by spl_wd_peers (spl-wd-peers.func.sh)
  WD_HB_OK=1
  spl_wd_heartbeat start
  WD_BOX_BUSY=""
  if [[ -e "$SPOOL_ROOT/peer/restart.lock" ]] && ! flock -n "$SPOOL_ROOT/peer/restart.lock" true; then
    WD_BOX_BUSY="a restart holds peer/restart.lock"
  fi
  if WD_DOWN="$(spl_wd_shutting_down)"; then
    spl_wd_log "SKIP shutdown in progress ($WD_DOWN): no takeover, no handoff, no job, no peer check, no self-update this tick"
    spl_wd_heartbeat "done"; spl_wd_log_trim; return 0
  fi
  # peers only from a judge that wrote its heartbeat and did not just resume (10.4.2)
  [[ "$last" =~ ^[0-9]+$ ]] || last="$now"
  spl_wd_peers "$now" "$(( now - last ))"; spl_wd_step peers
  # desk-cron moved: the rolling restart of 10.4.4 (may exec into the new code)
  spl_wd_self_update "$now"; spl_wd_step update
  rm -rf "$tick" && mkdir -p "$tick"
  spl_wd_ps > "$tick/ps"; spl_wd_step ps
  spl_wd_tmux_lists "$tick"; spl_wd_step tmux
  spl_wd_agents "$tick" > "$tick/agents"; spl_wd_step agents
  spl_wd_fence "$now" "$tick"; spl_wd_step fence
  spl_wd_boot "$now" "$tick"; spl_wd_step boot
  # SPL-1717: the orchestrator role judged by its output (spl-wd-orch-outcome.func.sh)
  spl_wd_orch_outcome "$now"; spl_wd_step orch
  # SPL-8806: the agents' file reads, one Go call for the tick (spl-wd-go-gather.func.sh)
  spl_wd_go_gather "$now" "$tick"; spl_wd_step gather
  spl_wd_one_probe
  spl_wd_heartbeat agents
  # named pids only: a bare `wait` also waits for ./run's tee process substitutions
  local -a jp=()
  while IFS=$'\t' read -r id pid pane; do
    while (( $(spl_wd_running "${jp[@]}") >= WD_JOBS )); do sleep 0.2; done
    spl_wd_one "$id" "$pid" "$pane" "$now" "$tick" > "$tick/out.$id" 2>>"$tick/err" &
    jp+=("$!")
    spl_wd_heartbeat agents
  done < "$tick/agents"
  if (( ${#jp[@]} )); then wait "${jp[@]}" 2>/dev/null || true; fi
  spl_wd_step judge
  spl_wd_heartbeat "done"
  while IFS=$'\t' read -r id _; do
    cat "$tick/out.$id" 2>/dev/null || true
  done < "$tick/agents" | tee -a "$WD_LOG.tmp.$$" || true
  if [[ -f "$WD_LOG.tmp.$$" ]]; then
    sed "s/^/$(date -u -d "@$now" +%FT%TZ) /" "$WD_LOG.tmp.$$" >> "$WD_LOG"
    rm -f "$WD_LOG.tmp.$$"
  fi
  spl_wd_log_trim
  # the first tick after a self-update exec is its self-check (10.4.4)
  spl_wd_upd_checked "$tick" "$now"; spl_wd_step log
  spl_wd_tick_slow "$now"
  return 0
}

# spl_wd_shutting_down: prints why and returns 0 while the box goes down
# (SPL-7374). The weekly box restart's reboot at 02:36:11Z left 8 bare
# shells; the next tick confirmed S3 and took all 8 over at 02:36:46Z, mid
# power-off. systemd reports `stopping` from the moment a reboot, poweroff or
# halt job is queued until the end, whatever started it (box-restart, a
# human, an upgrade), and the call is one local query. box-restart.out is not
# used: its snapshot stays open through the boot restore, which must run.
# Unknown (no systemd, a hung call): not shutting down, the tick runs.
# WD_SYSTEM_STATE_CMD is the test seam.
spl_wd_shutting_down() {
  local st
  # shellcheck disable=SC2086 # the seam is a command line
  st="$(timeout "${WD_SYSTEM_STATE_TIMEOUT:-3}" ${WD_SYSTEM_STATE_CMD:-systemctl is-system-running} 2>/dev/null)" || true
  [[ "$st" == stopping ]] || return 1
  echo "systemctl is-system-running: stopping"
}

# spl_wd_resume NOW LAST: a box back from suspend or power loss: every age
# looks huge (6.2). The debounces reset per agent, in its skip, under its
# judge lock (10.4.1). A gap over WD_GAP_KEEP_S (600) also appends one line
# to <WD_DIR>/gap.log, kept to its last WD_GAP_LOG_MAX (500) lines: wd.log
# rotates daily and beat.log holds about 5.5 h, so a long freeze left no
# record a day later (SPL-4628). The line names no cause: none is known here.
spl_wd_resume() {
  local now="$1" last="$2" boot
  [[ "$last" =~ ^[0-9]+$ ]] && (( now - last > 3 * WD_TICK )) || return 0
  echo "$now" > "$WD_DIR/resume$WD_SFX"
  echo "$((now - last))" > "$WD_DIR/resume$WD_SFX.gap"
  spl_wd_log "RESUME${WD_INST:+ instance $WD_INST} tick gap $((now - last))s: debounces and graces reset"
  (( now - last > ${WD_GAP_KEEP_S:-600} )) || return 0
  boot="$(cat "${WD_BOOT_ID_FILE:-/proc/sys/kernel/random/boot_id}" 2>/dev/null)" || boot=""
  spl_wd_kept_log "$WD_DIR/gap.log" "${WD_GAP_LOG_MAX:-500}" \
    "GAP ${WD_INST:--} from=$(spl_wd_iso "$last") to=$(spl_wd_iso "$now") s=$((now - last)) boot=${boot:--}: no tick ran"
}

# ---- beat.log: the beat and slow-tick record (SPL-3197, diagnostic only) --------
# <WD_DIR>/beat.log, kept to its last WD_BEAT_LOG_MAX (2000) lines, one line
# per beat and per tick that ran past WD_TICK; how to read a gap:
# csi-spl-doc/doc/md/box-beat-gaps.md. A failed write is ignored.

# WD_US: the clock in microseconds (EPOCHREALTIME, a comma in some
# locales); set, not printed, so a tick's steps cost no fork.
spl_wd_us() { local t="${EPOCHREALTIME/,/.}"; WD_US="${t/./}"; }
# spl_wd_iso EPOCH[.FRACTION]: UTC, milliseconds.
spl_wd_iso() { date -u -d "@${1/,/.}" +%FT%T.%3NZ; }

spl_wd_beat_log() { spl_wd_kept_log "$WD_DIR/beat.log" "${WD_BEAT_LOG_MAX:-2000}" "$*"; }

# spl_wd_kept_log FILE MAX LINE: LINE appended, FILE kept to its last MAX lines.
spl_wd_kept_log() {
  local f="$1" max="$2" n tmp
  { echo "$3" >> "$f"; } 2>/dev/null || return 0
  n="$({ wc -l < "$f"; } 2>/dev/null)" || return 0
  (( n > max )) || return 0
  # named here: a $BASHPID in tail's redirection expands in tail's own fork
  tmp="$f.$BASHPID"
  tail -n "$max" "$f" > "$tmp" 2>/dev/null && mv -f "$tmp" "$f" 2>/dev/null
  rm -f "$tmp"
  return 0
}

# The tick's step times: spl_wd_tick_t0 at its start, spl_wd_step NAME after
# each step, spl_wd_tick_slow NOW at its end (a line only past WD_TICK).
spl_wd_tick_t0() { spl_wd_us; WD_TICK_T0="$WD_US"; WD_STEP_T="$WD_US"; WD_STEPS=""; }
spl_wd_step() {
  spl_wd_us
  WD_STEPS+=" $1=$(( (WD_US - ${WD_STEP_T:-$WD_US}) / 1000 ))"; WD_STEP_T="$WD_US"
}
spl_wd_tick_slow() {
  spl_wd_us
  local ms=$(( (WD_US - ${WD_TICK_T0:-$WD_US}) / 1000 ))
  (( ms > WD_TICK * 1000 )) || return 0
  spl_wd_beat_log "TICK ${WD_INST:--} tick=$(spl_wd_iso "$1") ms=$ms${WD_STEPS:-}"
}

# How many of <pid>... still run.
spl_wd_running() {
  local p n=0
  for p in "$@"; do if kill -0 "$p" 2>/dev/null; then n=$((n + 1)); fi; done
  echo "$n"
}

spl_wd_log() { echo "$(date -u +%FT%TZ) $*" >> "$WD_LOG"; }

# spl_wd_heartbeat PHASE: <WD_DIR>/heartbeat<.inst>.json (spec 102 10.4.2),
# written at the tick start and as each agent is started, so a long tick
# under load still shows progress; atomically. A failed write (ENOSPC)
# clears WD_HB_OK: this instance then judges no peer this tick.
# WD_HB_SINK replaces the file (tests: /dev/full).
spl_wd_heartbeat() {
  local f="$WD_DIR/heartbeat$WD_SFX.json" now
  now="$(spl_lease_now)"
  WD_PROGRESS_SEQ=$((WD_PROGRESS_SEQ + 1))
  if printf '{"instance": %s, "pid": %s, "ts": %s, "tick_seq": %s, "tick_phase": "%s", "last_progress_ts": %s, "progress_seq": %s, "status": "ok", "git_sha": "%s"}\n' \
    "${WD_INST:-0}" "$$" "$now" "$WD_TICK_SEQ" "$1" "$now" "$WD_PROGRESS_SEQ" "$WD_SHA" > "${WD_HB_SINK:-$f.tmp.$$}" 2>/dev/null &&
    { [[ -n "${WD_HB_SINK:-}" ]] || mv -f "$f.tmp.$$" "$f" 2>/dev/null; }; then
    return 0
  fi
  rm -f "$f.tmp.$$" 2>/dev/null || true
  # shellcheck disable=SC2034 # read by spl_wd_peers (spl-wd-peers.func.sh)
  WD_HB_OK=0
  spl_wd_log "HEARTBEAT${WD_INST:+ instance $WD_INST} cannot write $f (disk full?)" 2>/dev/null || true
  return 0
}

# wd.log keeps a day or two: spl_wd_log_rotate copies it to wd.log.1 once a
# day (WD_LOG_KEEP) or past WD_LOG_MAX_BYTES. A line cap held about an hour on
# a busy box (5000 lines; 2026-10-06: ~5000/h on one box, ~600/h on another).
spl_wd_log_trim() {
  spl_wd_log_rotate "$WD_LOG" "$(spl_lease_now)"
}

# tmux, bounded: a hung server costs one call 5 s. ROTATE_TMUX replaces it in tests.
# Fds 5..9 (the watchdog's locks) closed: a call that starts the server (the
# boot pass's new-session) hands it every open fd for good, and a server that
# held boot.lock stopped every later boot pass (sat drill 4, 2026-10-09).
spl_wd_tmux() {
  if [[ -n "${ROTATE_TMUX:-}" ]]; then
    timeout -k 1 5 "$ROTATE_TMUX" "$@" 5>&- 6>&- 7>&- 8>&- 9>&-
    return
  fi
  spool_tmux_argv
  timeout -k 1 5 "${SPOOL_TM[@]}" "$@" 5>&- 6>&- 7>&- 8>&- 9>&-
}

# new-session, which may start the server: never in a lane's scope
# (tmux-server-scope.inc.sh, SPL-8342). The fds closed as in spl_wd_tmux.
spl_wd_tmux_new_session() {
  local -a wd_hop=() wd_tm=()
  # shellcheck source=../features/spawn-agents/lib/tmux-server-scope.inc.sh
  declare -F tmux_server_new_session >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../features/spawn-agents/lib/tmux-server-scope.inc.sh" || return 1
  if [[ -n "${ROTATE_TMUX:-}" ]]; then wd_tm=("$ROTATE_TMUX")
  else
    spool_tmux_argv
    wd_tm=("${SPOOL_TM[@]}")
    if [[ "${wd_tm[0]}" == sudo ]]; then wd_hop=(sudo -n "${wd_tm[@]:1:2}"); wd_tm=("${wd_tm[@]:3}"); fi
  fi
  tmux_server_new_session "${wd_hop[@]}" -- timeout -k 1 5 "${wd_tm[@]}" -- new-session "$@" 5>&- 6>&- 7>&- 8>&- 9>&-
}

# "pid ppid etimes comm" for every process. WD_PS_CMD replaces ps in tests.
# mistral's vibe renames itself "Vibe CLI" (two words): its comm reads vibe
# here, so every reader of the dump keeps one word per field (spec 110 T013b).
# Its compiled front end is named "vibe-rs" (m-382 2026-12-29, SPL-9146): vibe
# too. This is the ONE list of vibe's names: every reader below knows "vibe".
spl_wd_ps() {
  local -a cmd=(ps -e -o "pid=,ppid=,etimes=,comm=")
  # shellcheck disable=SC2206 # a command line, split on purpose
  [[ -n "${WD_PS_CMD:-}" ]] && cmd=($WD_PS_CMD)
  "${cmd[@]}" 2>/dev/null | awk '{c = (($4 == "Vibe" && $5 == "CLI" && NF == 5) || $4 == "vibe-rs") ? "vibe" : $4; print $1, $2, $3, c}' || true
}

# ---- the reboot path (spec 102 10.1, T014) -------------------------------------

# spl_wd_boot NOW TICK: once per boot of this box, restart every agent that
# ran here when the box went down, cause `reboot`, through spl_wd_takeover
# (do_spl_agent_restart: a new session from the handoff, never a --resume).
# Restarted: an open registry row, not done (4.3), running_box this box
# (10.2), and seen running: its verdict dispatch/wd.<id> written at most
# WD_BOOT_SEEN s (900) before the last verdict of the previous boot. An open
# row alone is no proof (sat 2026-10-07: 110 open rows with a worktree and
# no done marker, 9 of them running). A boot is /proc/stat's btime (60 s
# either way) against <WD_DIR>/boot.seen, the last boot handled; no
# boot.seen (this code's first run) acts only on a boot younger than
# WD_BOOT_RECENT s (1800), else records the baseline. It waits out
# WD_START_GRACE after the boot and the resume (the restart's own resume
# grace refuses earlier). Left alone: an id with a window or a process (the
# old boot restore or a peer brought it back). A fenced box (10.2: T017's
# spl_wd_box_fenced, when it exists) starts nothing and retries. One instance at
# a time (boot.lock); the restarts queued (spl_wd_boot_queue), each under its
# judge lock (held: the next tick); each id done once per boot (boot.d/<id> =
# the btime) when it is back or judged; boot.seen once none waits.
# WD_BOOT=0 turns it off.
spl_wd_boot() {
  [[ "${WD_BOOT:-1}" != 0 ]] || return 0
  local bt seen
  bt="$(spl_wd_boot_time)"
  [[ "$bt" =~ ^[0-9]+$ ]] || return 0
  seen="$(cat "$WD_DIR/boot.seen" 2>/dev/null || true)"
  if [[ "$seen" =~ ^[0-9]+$ ]] && (( bt - seen <= 60 && seen - bt <= 60 )); then return 0; fi
  (
    flock -w 5 5 || exit 0
    spl_wd_boot_pass "$1" "$2" "$bt" "$seen"
  ) 5>>"$WD_DIR/boot.lock"
  return 0
}

# The box's boot time in epoch s: btime of <proc root>/stat; WD_BOOT_TIME (tests).
spl_wd_boot_time() {
  if [[ -n "${WD_BOOT_TIME:-}" ]]; then echo "$WD_BOOT_TIME"; return 0; fi
  awk '$1 == "btime" {print $2; exit}' "${LEASE_PROC_ROOT:-/proc}/stat" 2>/dev/null || true
}

spl_wd_boot_pass() {
  local now="$1" tick="$2" bt="$3" seen="$4" snap last r at
  at="$(date -u -d "@$bt" +%FT%TZ)"
  snap="$WD_DIR/boot.$bt.seen"
  # who ran here before the boot: taken before any verdict of this boot is written
  [[ -f "$snap" ]] || spl_wd_boot_snap "$bt" > "$snap"
  last="$(awk '$1 > m {m = $1} END {if (m) print m}' "$snap")"
  if [[ -z "$seen" ]] && { [[ -z "$last" ]] || (( now - bt > ${WD_BOOT_RECENT:-1800} )); }; then
    spl_wd_boot_seen "$bt" "BOOT $at baseline: recorded, nothing started (no boot.seen; boot $((now - bt))s ago, ${last:+a }${last:-no} verdict before it)"
    return 0
  fi
  if [[ -z "$last" ]]; then spl_wd_boot_seen "$bt" "BOOT $at: no verdict before the boot, nothing ran here"; return 0; fi
  r="$(cat "$WD_DIR/resume$WD_SFX" 2>/dev/null || true)"
  [[ "$r" =~ ^[0-9]+$ ]] && (( r > bt )) || r="$bt"
  if (( now - r < WD_START_GRACE )); then spl_wd_boot_wait "$bt" "BOOT $at: waits $(( WD_START_GRACE - now + r ))s (start and resume grace)"; return 0; fi
  if declare -F spl_wd_box_fenced >/dev/null && spl_wd_box_fenced; then
    spl_wd_log "BOOT $at fenced (102 10.2): nothing started; retried next tick"; return 0
  fi
  [[ "${DRY_RUN:-1}" == 1 ]] || mkdir -p "$WD_DIR/boot.d" "$WD_DIR/boot.q" || return 0
  spl_wd_boot_queue "$now" "$tick" "$bt" "$at" "$snap" "$last"
}

# spl_wd_boot_wait BT LINE: LINE on stdout every tick and in wd.log once per
# boot (boot.<bt>.wait), so wd.log tells a pass that waits from one that never
# ran (box reboot 2026-10-09: 3 min with no BOOT line, the wait only in run.*.out).
spl_wd_boot_wait() {
  echo "$2"
  [[ -e "$WD_DIR/boot.$1.wait" ]] && return 0
  spl_wd_log "$2; logged once per boot, retried every tick"
  [[ "${DRY_RUN:-1}" == 1 ]] || : > "$WD_DIR/boot.$1.wait" 2>/dev/null || true
  return 0
}

# spl_wd_boot_queue NOW TICK BT AT SNAP LAST: the boot's restarts as a queue
# (sat drill 2, 2026-10-08: 11 started at once, 8 refused by the pass's own
# slots and its own rotate.hold, all logged "started"). Seats first, one at a
# time; a role seat (001..003) holds rotate.hold, so nothing else starts in
# its pass, and nothing starts while any rotate.hold stands; a lane only
# into a free peer/restart.slot.1..RESTART_SLOTS. A started id waits in
# boot.q/<id> until it runs (back) or its attempt ends: refused or its spawn
# failed (its restart.<id>.out) or not back in WD_BOOT_BACK_WAIT s (1200);
# then it is started again, WD_BOOT_TRIES (3) times at most, then reported
# failed. Before its first start the box user's tmux server and session exist
# (spl_wd_boot_tmux; sat drill 3, 2026-10-09: no server after the boot, 0 of
# 7 back). boot.seen once none waits, with boot.result (spl_wd_boot_result).
spl_wd_boot_queue() {
  local now="$1" tick="$2" bt="$3" at="$4" snap="$5" last="$6" id why st out rc
  local n=0 ref=0 q=0 fly=0 back=0 lanes stop="" seat=1 tm="" failed=""
  local WD_BOOT_EXPECTED
  WD_BOOT_EXPECTED="$(spl_wd_expected)"
  lanes="$(spl_wd_boot_free_lanes)"
  spl_wd_boot_slot_free 0 || seat=""
  stop="$(spl_wd_boot_hold "$bt" "$at")"
  while read -r id; do
    [[ "$(cat "$WD_DIR/boot.d/$id" 2>/dev/null || true)" == "$bt" ]] && continue
    why="$(spl_wd_boot_why "$id" "$tick" "$snap" "$last")"
    if [[ -n "$why" ]]; then
      if [[ -f "$WD_DIR/boot.q/$id" ]]; then spl_wd_log "BOOT $at $id back: $why"; back=$((back + 1)); spl_wd_boot_tally "$bt" back
      else spl_wd_log "BOOT $at $id left alone: $why"; fi
      spl_wd_boot_done "$id" "$bt"; continue
    fi
    st="$(spl_wd_boot_attempt "$id" "$bt" "$now" "$at")"
    if [[ "$st" == fly ]]; then fly=$((fly + 1)); continue; fi
    [[ "$st" != refused* ]] || { ref=$((ref + 1)); spl_wd_boot_tally "$bt" refused; }
    if [[ "$st" == *spent ]]; then failed="$failed $id"; spl_wd_boot_done "$id" "$bt"; continue; fi
    if [[ -n "$stop" ]]; then q=$((q + 1)); continue; fi
    if spl_wd_boot_seat "$id"; then [[ -n "$seat" ]] || { q=$((q + 1)); continue; }
    elif (( lanes < 1 )); then q=$((q + 1)); continue; fi
    [[ -n "$tm" ]] || { spl_wd_boot_tmux "$at" && tm=ok || tm=no; }
    if [[ "$tm" == no ]]; then q=$((q + 1)); continue; fi
    rc=0; out="$(spl_wd_boot_start "$id" "$bt" "$now" "$at")" || rc=$?
    spl_wd_log "BOOT $at $id: $out"
    case "$rc" in
      0) n=$((n + 1)); spl_wd_boot_tally "$bt" started ;;
      1) q=$((q + 1)); continue ;;
      *) ref=$((ref + 1)); spl_wd_boot_tally "$bt" refused; failed="$failed $id"; spl_wd_boot_done "$id" "$bt"; continue ;;
    esac
    if spl_wd_boot_seat "$id"; then seat=""; spl_wd_is_role_seat "$id" && stop="its restart of $id holds rotate.hold"
    else lanes=$((lanes - 1)); fi
  done < <(spl_wd_boot_ids | spl_wd_boot_order)
  if (( n + q + fly == 0 )); then
    # the done line and boot.result count the whole boot, every tick of it
    if [[ "${DRY_RUN:-1}" != 1 ]]; then
      n="$(spl_wd_boot_tally_n "$bt" started)"; ref="$(spl_wd_boot_tally_n "$bt" refused)"; back="$(spl_wd_boot_tally_n "$bt" back)"
    fi
    spl_wd_boot_result "$bt" "$at" "$back" "$failed"
    spl_wd_boot_seen "$bt" "BOOT $at done: $n restart(s) started, $ref refused, $back back${failed:+, failed:$failed} (cause reboot)"
  else
    spl_wd_log "BOOT $at: $n started, $ref refused, $q queued${stop:+ ($stop)}, $fly in flight, $back back (cause reboot); retried next tick"
  fi
  return 0
}

# spl_wd_boot_tmux AT: the box user's tmux server and a session before the
# first restart of the pass; nothing else creates them after a boot (the old
# @reboot restore did). Created at WD_BOOT_TMUX_SIZE (250x60) with that
# default-size: a detached session is 80x24 otherwise and every agent window
# wraps there. 1: none and none could be made (the pass retries next tick).
spl_wd_boot_tmux() {
  local sz="${WD_BOOT_TMUX_SIZE:-250x60}" sess="${WD_BOOT_TMUX_SESSION:-main}" sock
  spl_wd_tmux has-session 2>/dev/null && return 0
  [[ "$sz" =~ ^[0-9]+x[0-9]+$ ]] || sz=250x60
  if [[ "${DRY_RUN:-1}" == 1 ]]; then spl_wd_log "BOOT $1: no tmux server: would create session '$sess' (${sz})"; return 0; fi
  if [[ -z "${ROTATE_TMUX:-}" ]]; then
    sock="${SPOOL_TMUX_SOCKET:-}"
    if [[ -z "$sock" ]]; then :
    elif [[ "$(id -un)" == "${SPOOL_BOX_USER:-}" ]]; then mkdir -p "${sock%/*}" 2>/dev/null && chmod 700 "${sock%/*}" 2>/dev/null
    else sudo -n -u "$SPOOL_BOX_USER" sh -c 'mkdir -p "$1" && chmod 700 "$1"' _ "${sock%/*}" 2>/dev/null; fi
  fi
  if spl_wd_tmux_new_session -d -s "$sess" -x "${sz%x*}" -y "${sz#*x}" 2>/dev/null && spl_wd_tmux has-session -t "=$sess" 2>/dev/null; then
    spl_wd_tmux set-option -g default-size "$sz" 2>/dev/null || true
    spl_wd_log "BOOT $1: no tmux server after the boot: session '$sess' created (${sz})${TMUX_SERVER_NOTE:+; $TMUX_SERVER_NOTE}"; return 0
  fi
  spl_wd_log "BOOT $1: no tmux server, and session '$sess' could not be created: nothing started; retried next tick${TMUX_SERVER_NOTE:+; $TMUX_SERVER_NOTE}"
  return 1
}

# spl_wd_boot_result BT AT BACK FAILED: <WD_DIR>/boot.result, "<bt> back=<n>
# failed=<n>[ <ids>]", the drill's verdict (do_spl_agent_boot_restore_install_cron
# BOOT_CRON_ACTION=retire needs one with back >= 1 and failed=0). A boot with a
# failed id removes the boot restore's retired marker (spl_wd_boot_retired):
# the fallback line may be installed again (sat drill 3, 2026-10-09).
spl_wd_boot_result() {
  local -a fl; read -ra fl <<<"$4"
  local r="$1 back=$3 failed=${#fl[@]}${4}" m
  [[ "${DRY_RUN:-1}" == 1 ]] && return 0
  echo "$r" > "$WD_DIR/boot.result"
  (( ${#fl[@]} > 0 )) || return 0
  m="$(spl_wd_boot_retired)"
  [[ -e "$m" ]] || return 0
  if rm -f "$m" 2>/dev/null; then spl_wd_log "BOOT $2: ${#fl[@]} failed: the retired marker $m removed (the boot restore may be installed again)"
  else spl_wd_log "BOOT $2: ${#fl[@]} failed, and the retired marker $m could not be removed"; fi
}

# The boot restore's retired marker: <BOOT_CRON_LOG_DIR>/retired, by default
# <SPL_VAR_APP_DIR>/agent-boot-restore/retired (spl_run_paths, as the
# install-cron action). No dir derived: prints nothing (no marker to read).
spl_wd_boot_retired() {
  local d="${BOOT_CRON_LOG_DIR:-}"
  if [[ -z "$d" ]]; then
    declare -F spl_var_app_subdir >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/bash/funcs/spl-run-paths.func.sh"
    spl_var_app_subdir d agent-boot-restore || return 0
  fi
  echo "$d/retired"
}

# Seats first (their order), then the lanes.
spl_wd_boot_order() {
  local -a ids; local id
  mapfile -t ids
  for id in "${ids[@]}"; do spl_wd_boot_seat "$id" && echo "$id"; done
  for id in "${ids[@]}"; do spl_wd_boot_seat "$id" || echo "$id"; done
  return 0
}

# A role seat id, 001-003 in any vendor letter (spl_is_role_seat).
spl_wd_is_role_seat() {
  declare -F spl_is_role_seat >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  spl_is_role_seat "$1"
}

# A seat restarts in slot 0 (do_spl_agent_restart's spl_ars_is_seat): 001..004, an expected seat.
# The pass reads the expected seats once (WD_BOOT_EXPECTED, spl_wd_boot_queue):
# spl_wd_expected walks every agents/*.json, ~0.9 s on a desk box (386 files),
# and the order alone asks twice per registry id (SPL-1992: a desk box 2026-10-15,
# ~800 ids = ~24 min a pass; the peers killed it as hung at 180 s, so no
# pass ever ended, and the pre-flight proof tick hit 20 s for 30 min after
# the boot: 3 correct commits quarantined, 5 rollouts halted).
spl_wd_boot_seat() {
  [[ "$1" =~ -00[1-4]$ ]] && return 0
  [[ -n "${WD_BOOT_EXPECTED+x}" ]] || { grep -qx -- "$1" <<<"$(spl_wd_expected)"; return; }
  [[ $'\n'"$WD_BOOT_EXPECTED"$'\n' == *$'\n'"$1"$'\n'* ]]
}

# spl_wd_boot_slot_free N: peer/restart.slot.<N> is not held by a restart.
spl_wd_boot_slot_free() {
  local f="${PEER_DIR:-$SPOOL_ROOT/peer}/restart.slot.$1"
  [[ ! -e "$f" ]] || flock -n "$f" true 2>/dev/null
}

# The free lane slots (1..RESTART_SLOTS, default 4) right now.
spl_wd_boot_free_lanes() {
  local n c=0
  for (( n = 1; n <= ${RESTART_SLOTS:-4}; n++ )); do spl_wd_boot_slot_free "$n" && c=$((c + 1)); done
  echo "$c"
}

# spl_wd_boot_hold BT AT: why nothing starts this pass (a rotate.hold), empty
# when free. A hold written before the boot BT died with the box: removed.
spl_wd_boot_hold() {
  local h="$LEASE_DIR/rotate.hold" hid ht
  [[ -s "$h" ]] || return 0
  read -r hid ht _ < "$h" || true
  if [[ "$ht" =~ ^[0-9]+$ ]] && (( ht < $1 )); then
    spl_wd_log "BOOT $2: rotate.hold names ${hid:-?} from before the boot: its run died with the box"
    if [[ "${DRY_RUN:-1}" != 1 ]]; then rm -f "$h"; return 0; fi
  fi
  echo "rotate.hold names ${hid:-?}"
}

# spl_wd_boot_attempt ID BT NOW AT: the state of <id>'s last start of this
# boot (boot.q/<id> = "<bt> <started> <tries> <out offset>"): new (none),
# fly (running), refused / failed (its restart.<id>.out: a REFUSED line, or a
# RS-SPAWN / DONE FAIL line) / late (not back in WD_BOOT_BACK_WAIT): start it
# again, with " spent" when WD_BOOT_TRIES are used (given up). A failed spawn
# is never in flight (sat drill 3: 7 "in flight" for good after a FAIL).
spl_wd_boot_attempt() {
  local id="$1" bt="$2" now="$3" at="$4" f="$WD_DIR/boot.q/$1" b="" t="" k="" o="" out line sz st=late
  read -r b t k o 2>/dev/null < "$f" || true
  [[ "$b" == "$bt" && "$t" =~ ^[0-9]+$ && "$k" =~ ^[0-9]+$ && "$o" =~ ^[0-9]+$ ]] || { echo new; return 0; }
  out="$WD_DIR/restart.$id.out"
  sz="$(stat -c %s "$out" 2>/dev/null || echo 0)"
  line="$(tail -c +$(( o + 1 )) "$out" 2>/dev/null | grep -m1 -E "^REFUSED $id:| (RS-SPAWN|DONE) FAIL " || true)"
  if [[ "$line" == "REFUSED $id:"* ]]; then
    st=refused
    echo "$bt $t $k $sz" > "$f"
    spl_wd_log "BOOT $at $id refused (try $k): ${line#REFUSED "$id": }"
  elif [[ -n "$line" ]]; then
    st=failed
    echo "$bt $t $k $sz" > "$f"
    spl_wd_log "BOOT $at $id failed (try $k): ${line:0:300}"
  elif (( now - t < ${WD_BOOT_BACK_WAIT:-1200} )); then echo fly; return 0
  else spl_wd_log "BOOT $at $id not back $(( now - t ))s after try $k"; fi
  if (( k >= ${WD_BOOT_TRIES:-3} )); then spl_wd_log "BOOT $at $id given up: not back after $k tries (failed)"; st="$st spent"; fi
  echo "$st"
}

# spl_wd_boot_tally BT WHAT: one started / refused / back of the boot BT in
# <WD_DIR>/boot.<bt>.tally; spl_wd_boot_tally_n BT WHAT counts them. The done
# line counted its own tick only (sat drill 7: "0 started, 0 refused, 0 back"
# with 6 back).
spl_wd_boot_tally() {
  [[ "${DRY_RUN:-1}" == 1 ]] || echo "$2" >> "$WD_DIR/boot.$1.tally" 2>/dev/null || true
}
spl_wd_boot_tally_n() {
  [[ -f "$WD_DIR/boot.$1.tally" ]] || { echo 0; return 0; }
  grep -cx "$2" "$WD_DIR/boot.$1.tally" || true
}

# spl_wd_boot_done ID BT: <id> is handled for this boot.
spl_wd_boot_done() {
  [[ "${DRY_RUN:-1}" == 1 ]] && return 0
  echo "$2" > "$WD_DIR/boot.d/$1"
  rm -f "$WD_DIR/boot.q/$1"
}

# "<verdict mtime> <id>" per dispatch/wd.<id> written before the boot BT.
# One stat for all: a stat per file cost ~10 s of a fresh pass (SPL-1992:
# a desk box, 943 verdicts; the pre-flight's proof tick takes this snapshot anew).
spl_wd_boot_snap() {
  local -a fs=()
  local f
  for f in "$LEASE_DIR"/wd.[acgqm]-[0-9][0-9][0-9]; do [[ -f "$f" ]] && fs+=("$f"); done
  (( ${#fs[@]} )) || return 0
  stat -c '%Y %n' -- "${fs[@]}" 2>/dev/null |
    awk -v bt="$1" '$1 ~ /^[0-9]+$/ && $1 < bt {n = $2; sub(/.*\/wd\./, "", n); print $1, n}' || true
  return 0
}

# spl_wd_boot_seen BT LINE: the boot is handled; older snapshots go.
spl_wd_boot_seen() {
  spl_wd_log "$2"
  [[ "${DRY_RUN:-1}" == 1 ]] && return 0
  echo "$1" > "$WD_DIR/boot.seen"
  find "$WD_DIR" -maxdepth 1 \( -name 'boot.*.seen' ! -name "boot.$1.seen" -o -name 'boot.*.tally' -o -name 'boot.*.wait' \) -delete 2>/dev/null || true
  return 0
}

# The ids of the open registry rows of this box (<id> or <id>@<this box>).
spl_wd_boot_ids() {
  awk -F'\t' -v b="$ROTATE_BOX" -v t="${SPOOL_BOX_TAG:-}" '{i = $1; h = ""; if (i ~ /@/) {h = i; sub(/^[^@]*@/, "", h); sub(/@.*/, "", i)}
    if (h == "" || h == b || h == t) print i}' "$SPOOL_ROOT/registry.tsv" 2>/dev/null | grep -xE '[acgqm]-[0-9]{3}' | sort -u || true
}

# Why <id> is not restarted by this boot; nothing when it is. An m- seat runs
# only with its vibe: spl_wd_agents falls back to a node/bun carrying the id,
# and a node child outlives a dead Vibe CLI (sat drill 6, 2026-10-09: m-629
# "back" with no vibe). The other kinds keep any process that carries the id.
spl_wd_boot_why() {
  local id="$1" tick="$2" snap="$3" last="$4" rd rb ctx m start
  if awk -F'\t' -v i="$id" -v ps="$tick/ps" 'FILENAME == ps { split($0, a, " "); c[a[1]] = a[4]; next }
      $1 == i && $2 != "-" && (i !~ /^m-/ || c[$2] == "vibe") {f = 1} END {exit !f}' "$tick/ps" "$tick/agents"; then
    echo "it runs (a process carries it)"; return 0
  fi
  rd="$(awk -F'\t' -v i="$id" '$1 == i {d = $4} END {print d}' "$SPOOL_ROOT/registry.tsv" 2>/dev/null || true)"
  if [[ "$rd" == /* && ! -d "$rd" ]]; then echo "done: its workdir $rd is gone"; return 0; fi
  ctx="$WD_DIR/ctx$WD_SFX/boot.$id"
  rm -rf "$ctx" && mkdir -p "$ctx"
  spl_wd_lifetime "$id" "$ctx"
  start="$(cat "$ctx/session_start" 2>/dev/null || true)"; [[ "$start" =~ ^[0-9]+$ ]] || start=0
  if [[ -s "$ctx/done" ]] && (( $(cat "$ctx/done") >= start )); then echo "done: lifetime/done is newer than the session start"; return 0; fi
  if [[ -e "$SPOOL_ROOT/$id/lifetime/heldout" ]]; then echo "held out until the admin clears it"; return 0; fi
  # closed by its work window (spec 166 B10, SPL-7327): the restart's gate
  # refuses it (spl_wd_skip), so a start here was refused, retried and given
  # up as failed; do_spl_work_window_lanes restores it at the open edge
  if m="$(spl_work_window_lane_why "$id")"; then echo "work window: $m"; return 0; fi
  # paused for a priority 1 ask (spec 150 3.4.1, row B16b): its resume restores it
  if [[ -f "$SPOOL_ROOT/$id/lifetime/paused.json" ]]; then echo "paused for a priority 1 ask ($SPOOL_ROOT/$id/lifetime/paused.json)"; return 0; fi
  rb="$(spl_wd_boot_running_box "$id")"
  if [[ -n "$rb" && "$rb" != "$ROTATE_BOX" && "$rb" != "${SPOOL_BOX_TAG:-}" ]]; then echo "running_box is $rb, not this box"; return 0; fi
  m="$(awk -v i="$id" '$2 == i {print $1; exit}' "$snap")"
  if [[ ! "$m" =~ ^[0-9]+$ ]]; then echo "not running here at the boot (no verdict before it)"; return 0; fi
  if (( last - m > ${WD_BOOT_SEEN:-900} )); then
    echo "not running here at the boot (its last verdict $(( last - m ))s before the box's last one)"; return 0
  fi
  return 0
}

# The box a lane runs on (10.2): T018's spl_lane_running_box when it exists,
# else <id>/lifetime/running_box, else the box of its session.json; empty =
# this box.
spl_wd_boot_running_box() {
  local lt="$SPOOL_ROOT/$1/lifetime" b=""
  if declare -F spl_lane_running_box >/dev/null; then spl_lane_running_box "$1"; return 0; fi
  read -r b 2>/dev/null < "$lt/running_box" || true
  [[ -n "$b" ]] || b="$(jq -r '.box // empty' "$lt/session.json" 2>/dev/null || true)"
  echo "$b"
}

# spl_wd_boot_start ID BT NOW AT: the restart under the id's judge lock
# (exit 1: held, the next tick; exit 2: not started). Started: boot.q/<id>
# (spl_wd_boot_attempt). WD_BOOT_ID lists the windowless id for the
# restart's gate (spl_wd_agents); the S3 takeover flag keeps a dead seat's
# S3 from a second restart of the same boot.
spl_wd_boot_start() {
  local id="$1" bt="$2" now="$3" at="$4" out rc=0 k=0 o
  if [[ "${DRY_RUN:-1}" == 1 ]]; then echo "would restart (cause reboot)"; return 0; fi
  read -r _ _ k _ 2>/dev/null < "$WD_DIR/boot.q/$id" || true
  [[ "$k" =~ ^[0-9]+$ ]] || k=0
  (
    exec 6>>"$WD_DIR/$id.judge.lock"
    flock -n 6 || { echo "its judge lock is held: next tick"; exit 1; }
    o="$(stat -c %s "$WD_DIR/restart.$id.out" 2>/dev/null || echo 0)"
    out="$(WD_BOOT_ID="$id" spl_wd_takeover "$id" reboot "boot $at" 5>&-)" || rc=$?
    if (( rc != 0 )); then echo "not started: ${out:-takeover exit $rc}"; exit 2; fi
    echo "$bt $now $(( k + 1 )) $o" > "$WD_DIR/boot.q/$id"
    echo "$now" > "$WD_DIR/$id.ep.S3.takeover"; echo "restart started, try $(( k + 1 )) (cause reboot)"
  )
}

# The id spl_wd_boot_start is restarting (WD_BOOT_ID), for the restart's
# gate: a lane after a boot has no window and no process.
spl_wd_boot_listed() {
  [[ "${WD_BOOT_ID:-}" =~ ^[acgqm]-[0-9]{3}$ ]] && echo "$WD_BOOT_ID"
  return 0
}

# ---- who is checked -------------------------------------------------------------

# "<id>\t<pid>\t<pane>" for every local agent: a window named <id> or
# <id>@<this box> (a "<tag>: " prefix allowed), and every process that carries
# SPOOL_AGENT_ID. pid is the harness process (a claude/grok/agy/qwen/vibe comm
# first, else the lowest node/bun), "-" when none; pane "-" when none. The
# expected seats of spl_wd_expected are listed too, with neither.
spl_wd_agents() {
  local tick="$1" re='^([acgqm]-[0-9]{3}|(CLE|GRK|AGY|QWN)-[0-9]+)$'
  local pane name id box
  : > "$tick/win"
  while IFS=$'\t' read -r pane _ _ name _; do
    [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*:\  ]] && name="${name#*: }"
    name="${name%% *}"
    id="${name%%@*}"; box=""
    [[ "$name" == *@* ]] && box="${name#*@}"
    [[ "$id" =~ $re ]] || continue
    [[ -z "$box" || "$box" == "${SPOOL_BOX_TAG:-}" || "$box" == "$ROTATE_BOX" ]] || continue
    printf '%s\t%s\n' "$id" "$pane" >> "$tick/win"
  done < "$tick/panes"
  spl_wd_proc_ids "$tick" > "$tick/procs"
  { spl_wd_expected; spl_wd_boot_listed; spl_wd_fence_listed "$(spl_lease_now 2>/dev/null || date +%s)"; } > "$tick/expected"
  awk -F'\t' -v w="$tick/win" -v x="$tick/expected" '
    FILENAME == w { if (!($1 in wp)) { wp[$1] = $2; ids[$1] = 1 } ; next }
    FILENAME == x { ids[$1] = 1; next }
    { if (!($2 in pid)) { pid[$2] = $1; ids[$2] = 1 } }
    END { for (i in ids) {
            p = (i in pid) ? pid[i] : "-"; w = (i in wp) ? wp[i] : "-"
            # an id names files: a SPOOL_AGENT_ID of any other shape is not checked
            if (i ~ /^[A-Za-z][A-Za-z0-9-]*$/) print i "\t" p "\t" w } }' "$tick/win" "$tick/expected" "$tick/procs" |
    sort | spl_wd_only > "$tick/agents.raw"
  spl_wd_pane_of_pids "$tick"
}

# The seats this box expects to run, one id per line (spec 102 4.3): the
# role ids of lease.conf (orch, master, failover), the ids of peer/seats and
# the seat records <spool root>/agents/<role id>.json of this box. A seat
# whose sessions died and whose window closed has neither a window nor a
# process: without this list it is never checked again (sat, 2026-10-06,
# 13 h). Lane ids are never listed: a lane that finished is not resurrected;
# the one exception is a lane the fence TERMed (spl_wd_fence_listed).
spl_wd_expected() {
  local f sn
  {
    printf '%s\n' "${LEASE_ORCH:-}" "${LEASE_MASTER:-}" "${LEASE_FAILOVER:-}"
    awk '$1 !~ /^#/ && NF {print $1}' "$SPOOL_ROOT/peer/seats" 2>/dev/null || true
    for f in "$SPOOL_ROOT"/agents/*.json; do
      [[ -f "$f" ]] && spl_wd_is_role_seat "$(basename "$f" .json)" || continue
      sn="$(jq -r '.session_name // empty' "$f" 2>/dev/null || true)"
      [[ "$sn" != *@* || "${sn#*@}" == "$ROTATE_BOX" || "${sn#*@}" == "${SPOOL_BOX_TAG:-}" ]] && basename "$f" .json
    done
  } | grep -xE '[acgqm]-[0-9]{3}' | sort -u || true
}

# The agent lines whose id is in WD_ONLY; all of them when it is empty.
spl_wd_only() {
  if [[ -z "${WD_ONLY:-}" ]]; then cat; return 0; fi
  awk -F'\t' -v only=" ${WD_ONLY//,/ } " 'index(only, " " $1 " ")'
}

# The pane of an agent found by its process only: the pane whose pane_pid is
# the pid or one of its ancestors (the ps dump's ppid chain).
spl_wd_pane_of_pids() {
  local tick="$1"
  cut -f1,2 "$tick/panes" > "$tick/panepids"
  awk -F'\t' -v OFS='\t' -v ps="$tick/ps" -v pp_="$tick/panepids" '
    FILENAME == ps { split($0, a, " "); pp[a[1]] = a[2]; next }
    FILENAME == pp_ { pane[$2] = $1; next }
    { if ($3 == "-" && $2 != "-") {
        p = $2
        for (k = 0; k < 64 && p > 1; k++) { if (p in pane) { $3 = pane[p]; break }; p = pp[p] }
      }
      print $1, $2, $3 }' "$tick/ps" "$tick/panepids" "$tick/agents.raw"
}

# spl_wd_pid_pane PID TICK: the pane whose pane_pid is PID or one of its
# ancestors (the ps dump's ppid chain); nothing when no pane holds it. S3
# reads it: a pid under ANOTHER pane than the one judged is a live session
# there, never a job the judged pane's ended session left behind.
spl_wd_pid_pane() {
  awk -F'\t' -v p0="$1" -v ps="$2/ps" '
    FILENAME == ps { split($0, a, " "); pp[a[1]] = a[2]; next }
    { pane[$2] = $1 }
    END { p = p0; for (k = 0; k < 64 && p > 1; k++) { if (p in pane) { print pane[p]; exit }; p = pp[p] } }' "$2/ps" "$2/panes"
}

# "<pid>\t<id>" per agent id: the harness process carrying SPOOL_AGENT_ID=<id>.
# Another user's environ goes through the owner hop (proc-owner.inc.sh).
spl_wd_proc_ids() {
  local tick="$1" root="${LEASE_PROC_ROOT:-/proc}" pid comm e
  local -a env other=()
  {
    while read -r pid _ _ comm; do
      case "$comm" in claude|grok|agy|qwen|vibe|node|bun) ;; *) continue ;; esac
      if [[ -r "$root/$pid/environ" ]]; then
        env=(); { mapfile -d '' -t env < "$root/$pid/environ"; } 2>/dev/null || continue
        for e in "${env[@]}"; do
          [[ "$e" == SPOOL_AGENT_ID=* ]] && { echo "$pid ${e#SPOOL_AGENT_ID=}"; break; }
        done
      else
        other+=("$pid")
      fi
    done < "$tick/ps"
    if (( ${#other[@]} )) && declare -F spool_proc_env_get >/dev/null; then
      spool_proc_env_get "$root" SPOOL_AGENT_ID "${other[@]}" 2>/dev/null || true
    fi
  } | awk -v ps="$tick/ps" 'FILENAME == ps { c[$1] = $4; next }
      $2 != "" { r = (c[$1] ~ /^(claude|grok|agy|qwen|vibe)$/) ? 0 : 1; print r, $1, $2 }' "$tick/ps" - |
    sort -k1,1n -k2,2n | awk '!seen[$3]++ { print $2 "\t" $3 }'
}

# ---- one agent -------------------------------------------------------------------

# Check one agent and print its verdict line, under its judge lock (spec 102
# 10.4.1): <WD_DIR>/<id>.judge.lock, flock -n on fd 6 for the whole check, so
# its state files (.hits, .ep.*, the since files, s9.poked, s9.reported) and
# its actions have one writer. Held by a peer instance, or judged by another
# instance less than WD_TICK - 5 s ago (<id>.judged "<epoch> <inst>"): no
# line, the peer's verdict stands. Children that may outlive the check close
# fd 6. The T003 id lock is not taken here: the detached restart takes it.
spl_wd_one() {
  local id="$1" pid="$2" pane="$3" now="$4" tick="$5" ctx skip line jt="" ji=""
  if [[ "${WD_JUDGE_LOCK:-1}" != 0 ]]; then
    exec 6>>"$WD_DIR/$id.judge.lock"
    flock -n 6 || spl_wd_upd_lock_wait 6 || return 0
    read -r jt ji 2>/dev/null < "$WD_DIR/$id.judged" || true
    if [[ "$jt" =~ ^[0-9]+$ && "$ji" != "${WD_INST:-0}" ]] && (( now - jt < WD_TICK - 5 )) && ! spl_wd_upd_force "$id"; then return 0; fi
  fi
  ctx="$WD_DIR/ctx$WD_SFX/$id"
  spl_wd_go_ready "$ctx" "$now" || { rm -rf "$ctx" && mkdir -p "$ctx"; }
  [[ "$pid" == - ]] && pid=""
  [[ "$pane" == - ]] && pane=""
  spl_wd_gather "$id" "$pid" "$pane" "$now" "$tick" "$ctx"
  # S10 (SPL-9090): a failed list-panes is no proof that the pane is gone
  if [[ -e "$tick/tmux_down" ]]; then echo 1 > "$ctx/tmux_down"; else rm -f "$ctx/tmux_down"; fi
  skip="$(spl_wd_skip "$id" "$pid" "$now" "$tick" "$ctx")"
  if [[ -n "$skip" ]]; then
    rm -f "$WD_DIR/$id.hits"
    spl_wd_verdict "$id" OK "$now"
    spl_wd_judged "$id" "$now"
    echo "$id SKIP $skip"
    return 0
  fi
  spl_wd_run_scripts "$id" "$pid" "$pane" "$ctx"
  line="$(spl_wd_judge "$id" "$pid" "$pane" "$now" "$ctx")"
  spl_wd_judged "$id" "$now"
  echo "$id $line"
  return 0
}

spl_wd_judged() { printf '%s %s\n' "$2" "${WD_INST:-0}" > "$WD_DIR/$1.judged"; }

# Every situation script at once, each under `timeout`: the agent costs at
# most WD_SCRIPT_TIMEOUT s whatever hangs (FR-014). An id with neither a
# pane nor a process (an expected seat, spl_wd_expected) runs S3 alone: a
# dead seat is S3's gone pane, and a waiting inbox (S1) or a stale login
# (S2) of a seat that is not running on this box is no reason to start one.
spl_wd_run_scripts() {
  local id="$1" pid="$2" pane="$3" ctx="$4" s n
  local -a sp=()
  spl_wd_one_run "$@" && return 0
  for s in "$WD_SITUATIONS"/s[0-9]*.sh; do
    [[ -f "$s" ]] || continue
    [[ -z "$pid$pane" && "${s##*/}" != s3.sh ]] && continue
    n="${s##*/}"; n="${n%.sh}"
    ( WD_CTX="$ctx" timeout -k 1 "$WD_SCRIPT_TIMEOUT" bash "$s" "$id" "${pid:--}" "${pane:--}" \
        > "$ctx/out.$n" 2>/dev/null 6>&- 7>&- 9>&- || true ) &
    sp+=("$!")
  done
  if (( ${#sp[@]} )); then wait "${sp[@]}" 2>/dev/null || true; fi
  return 0
}

# spl_wd_one_run ID PID PANE CTX: every script of spl_wd_run_scripts in one
# bash (features/watchdog/run-situations.sh, SPL-9424), under the same one
# timeout. 1, and the scripts run one bash each as before: WD_ONE_PROC=0, a
# runner that did not answer the tick's probe, or one that failed (wd.log
# names it). A timeout is no failure: only the hung script has no verdict.
spl_wd_one_run() {
  local id="$1" pid="$2" pane="$3" ctx="$4" s rc=0
  local -a sn=()
  [[ "${WD_ONE:-}" == 1 ]] || return 1
  for s in "$WD_SITUATIONS"/s[0-9]*.sh; do
    [[ -f "$s" ]] || continue
    [[ -z "$pid$pane" && "${s##*/}" != s3.sh ]] && continue
    s="${s##*/}"; sn+=("${s%.sh}")
  done
  (( ${#sn[@]} )) || return 0
  WD_CTX="$ctx" WD_S7_WORDS="${WD_S7_WORDS:-}" timeout -k 1 "$WD_SCRIPT_TIMEOUT" bash "$WD_ONE_RUN" \
    "$WD_SITUATIONS" "$id" "${pid:--}" "${pane:--}" "${sn[@]}" </dev/null >/dev/null 2>&1 6>&- 7>&- 9>&- || rc=$?
  (( rc == 0 || rc == 124 || rc == 137 )) && return 0
  spl_wd_log "ONE${WD_INST:+ instance $WD_INST} $id: run-situations.sh rc=$rc, one bash per script this tick"
  return 1
}

# spl_wd_one_probe: WD_ONE=1 when the runner answers, asked once a tick (a
# self-update may bring another one), and WD_S7_WORDS for s7.sh: every title
# of the lease's own modal list and its blocking screens, as one ERE. Empty,
# and s7 reads every screen in full, when a caller replaced either list or
# the lib, or an entry is anchored (the words are matched on the whole screen).
spl_wd_one_probe() {
  local w l
  WD_ONE=0 WD_S7_WORDS=""
  WD_ONE_RUN="${WD_ONE_RUN:-$SPL_WD_RUN_DIR/../features/watchdog/run-situations.sh}"
  [[ "${WD_ONE_PROC:-1}" != 0 ]] || return 0
  [[ "$(timeout -k 1 5 bash "$WD_ONE_RUN" --probe 2>/dev/null </dev/null 6>&- 7>&- 9>&-)" == "wd-situations 1" ]] || return 0
  WD_ONE=1
  [[ -z "${LEASE_MODAL_RES+x}${LEASE_BLOCK_RE:-}${WD_LEASE_LIB:-}" ]] || return 0
  w="$LEASE_BLOCK_RE_DEFAULT"
  while IFS= read -r l; do w+="|${l%%$'\t'*}"; done < <(spl_lease_modal_res)
  [[ "$w" == *[\^\$]* ]] || WD_S7_WORDS="$w"
}

# spl_wd_tmux_lists TICK: <tick>/panes, one line per pane "<pane>\t<pane pid>\t
# <session>\t<window name>\t<fg command>\t<window id>", and <tick>/clients,
# one line per client "<session> <activity epoch> <window id>": the window the
# client shows NOW, which the human guard compares (spec 102 3, the R3 note).
spl_wd_tmux_lists() {
  # <tick>/tmux_down when list-panes failed: S10 then judges no missing pane
  rm -f "$1/tmux_down"
  spl_wd_tmux list-panes -a -F '#{pane_id}	#{pane_pid}	#{session_id}	#{window_name}	#{pane_current_command}	#{window_id}' \
    > "$1/panes" 2>/dev/null || echo 1 > "$1/tmux_down"
  spl_wd_tmux list-clients -F '#{session_id} #{client_activity} #{window_id}' > "$1/clients" 2>/dev/null || true
}

# The context dir of one agent (situations/lib.inc.sh names the files): its
# file reads, done by the tick's Go call when it prepared CTX (SPL-8806,
# spl-wd-go-gather.func.sh), else here; then the live reads.
spl_wd_gather() {
  if spl_wd_go_ready "$6" "$4"; then spl_wd_go_fix "$6"; else spl_wd_gather_files "$@"; fi
  spl_wd_gather_live "$@"
}

# The file reads of spl_wd_gather: no tmux, no other user (but the rundir
# check), no state file. `spool watchdog gather` (internal/wdgather) is their
# Go twin; a change here is made there too (wd-go-gather.tst.sh compares them).
spl_wd_gather_files() {
  local id="$1" pid="$2" pane="$3" now="$4" tick="$5" ctx="$6" ppid sess win act rundir
  echo "$now" > "$ctx/now"
  # SPL-4015 (orch panel row B2): the heartbeat and its log are read only when
  # heartbeat.json is THIS process's (.id = ID, .pid = the pid judged); a
  # c-001 session writing into g-001's dir through a letter link made its
  # beats read as g-001's. No pid judged = no heartbeat (S3 reads none).
  if [[ -n "$pid" ]] && jq -e --arg i "$id" --arg p "$pid" '.id == $i and (.pid | tostring) == $p' \
      "$SPOOL_ROOT/$id/heartbeat.json" >/dev/null 2>&1; then
    cp "$SPOOL_ROOT/$id/heartbeat.json" "$ctx/heartbeat" 2>/dev/null || true
    tail -n 200 "$SPOOL_ROOT/$id/heartbeat.log" > "$ctx/hblog" 2>/dev/null || true
  fi
  # S9 (spec 102 8.1): what was typed into the pane, and when the model got a prompt
  tail -n 50 "$SPOOL_ROOT/$id/lifetime/input.log" > "$ctx/input_log" 2>/dev/null || true
  cp "$SPOOL_ROOT/peer/$id/held" "$ctx/held" 2>/dev/null || true
  if awk -v i="$id" '$1 == i {f = 1} END {exit !f}' "$SPOOL_ROOT/peer/seats" 2>/dev/null; then echo "$id" > "$ctx/seat"; fi
  spl_wd_inbox "$SPOOL_ROOT/$id/inbox" > "$ctx/inbox"
  rundir="$(awk -F'\t' -v i="$id" '$1 == i {d = $4} END {print d}' "$SPOOL_ROOT/registry.tsv" 2>/dev/null || true)"
  # a dir in the agent user's closed home is not gone: asked as that user (SPL-7926)
  if [[ "$rundir" == /* && ! -d "$rundir" ]] && ! spl_rotate_as_agent test -d "$rundir" 2>/dev/null; then echo "$rundir" > "$ctx/rundir_gone"; fi
  spl_wd_lifetime "$id" "$ctx"
  if [[ -n "$pid" ]]; then
    awk -v p="$pid" '$1 == p {print $3}' "$tick/ps" > "$ctx/proc_age"
    awk -v p="$pid" '$1 == p {print $4}' "$tick/ps" > "$ctx/proc_comm"
    spl_wd_pid_pane "$pid" "$tick" > "$ctx/proc_pane"
    spl_wd_gate_run "$pid" "$tick/ps" > "$ctx/gate"
  fi
  [[ -n "$pane" ]] || return 0
  IFS=$'\t' read -r ppid sess win < <(awk -F'\t' -v p="$pane" '$1 == p {print $2 "\t" $3 "\t" $6}' "$tick/panes") || true
  awk -F'\t' -v p="$pane" '$1 == p {print $5}' "$tick/panes" > "$ctx/fg"
  [[ -n "${ppid:-}" ]] && spl_wd_tree "$ppid" "$tick/ps" > "$ctx/tree"
  # the human guard: only a client showing THIS window counts, not one
  # anywhere in its session (a box whose fleet windows share the owner's session).
  # A line without a window id (an older capture) counts on its session.
  act="$(awk -v s="${sess:-none}" -v w="${win:-}" '$1 == s && (w == "" || $3 == "" || $3 == w) && $2 > m {m = $2} END {print m + 0}' "$tick/clients")"
  if (( act > 0 )); then echo $(( now - act )) > "$ctx/client_age"; fi
  # S6 (SPL-7645): per-pane last-poke stamp so s6.sh can prove a folded paste is ours
  cp "$SPOOL_ROOT/.poke-lock/pane-${pane//[^A-Za-z0-9._-]/_}.last" "$ctx/last_poke" 2>/dev/null || true
  return 0
}

# spl_wd_grok_files "<perm>\t<err>" CTX: grok_perm and grok_turn_err, each
# empty for "none" or an unread session (no "none" line).
spl_wd_grok_files() {
  local p="${1%%$'\t'*}" e=""
  [[ "$1" == *$'\t'* ]] && e="${1#*$'\t'}"
  [[ "$p" == none ]] && p=""
  [[ "$e" == none ]] && e=""
  printf '%s' "${p:+$p$'\n'}" > "$2/grok_perm"
  printf '%s' "${e:+$e$'\n'}" > "$2/grok_turn_err"
}

# The live reads of spl_wd_gather, after its file reads, under the agent's
# judge lock: the idle wait, the transcript, the OS user, the grok prompt,
# the pane, the input box and the since files (per-agent state, 10.4.1).
spl_wd_gather_live() {
  local id="$1" pid="$2" pane="$3" now="$4" ctx="$6" comm=""
  spl_wd_idle_wait "$id" "$ctx"
  if [[ -n "$pid" ]]; then
    spl_wd_transcript "$pid" > "$ctx/transcript"
    spl_rotate_user "$pid" > "$ctx/user" 2>/dev/null || true
    # S4's grok permission prompt (SPL-8612): "<epoch> <tool>" of an open
    # one; S1's error-ended turn (SPL-8850): the epoch its run began. One
    # read; the comm read above, no extra fork for any other harness
    { read -r comm < "$ctx/proc_comm"; } 2>/dev/null || true
    if [[ "$comm" == grok ]]; then
      declare -F spl_wd_grok_read >/dev/null || source "${BASH_SOURCE[0]%/*}/spl-wd-grok-perm.func.sh"
      comm="$(spl_wd_grok_read "$pid")"
      spl_wd_grok_files "$comm" "$ctx"
    fi
  fi
  [[ -n "$pane" ]] || return 0
  spl_wd_tmux capture-pane -p -t "$pane" > "$ctx/pane" 2>/dev/null || rm -f "$ctx/pane"
  if [[ -s "$ctx/pane" ]]; then
    spl_wd_since "$id" s9pane "$(timeout -k 1 "$WD_SCRIPT_TIMEOUT" bash "$WD_SITUATIONS/s9.sh" --norm 2>/dev/null < "$ctx/pane" 6>&- 7>&- 9>&- || true)" "$now" "$ctx/pane_age"
  fi
  spl_wd_since "$id" spin "$(grep -v '^[[:space:]]*$' "$ctx/pane" 2>/dev/null | tail -n 12 |
    grep -oE -- '…[[:space:]]*\([0-9][^)]*\)' | tail -1 | grep -oE '\(.*\)' || true)" "$now" "$ctx/spin_age"
  # shellcheck disable=SC2317 # called by spl_rotate_input
  ( spl_rotate_tmux() { spl_wd_tmux "$@"; }; spl_rotate_input "$pane" ) > "$ctx/input" 2>/dev/null || : > "$ctx/input"
  spl_wd_since "$id" input "$(cat "$ctx/input")" "$now" "$ctx/input_age"
  return 0
}

# S3's done or died (spec 102 4.3): the mtime of lifetime/done and
# lifetime/rebirth, the session start (session.json's `started`, else its
# mtime) and the pane of an open registry row ("-" when it names none).
spl_wd_lifetime() {
  local id="$1" ctx="$2" lt="$SPOOL_ROOT/$1/lifetime" f s
  for f in "done" rebirth; do
    [[ -f "$lt/$f" ]] && { stat -c %Y "$lt/$f" > "$ctx/$f" 2>/dev/null || true; }
  done
  if [[ -f "$lt/session.json" ]]; then
    s="$(jq -r '.started // empty' "$lt/session.json" 2>/dev/null || true)"
    s="$(date -u -d "${s:-x}" +%s 2>/dev/null || stat -c %Y "$lt/session.json" 2>/dev/null || true)"
    [[ -n "$s" ]] && echo "$s" > "$ctx/session_start"
  fi
  awk -F'\t' -v i="$id" '$1 == i {p = ($3 == "" ? "-" : $3); f = 1} END {if (f) print p}' \
    "$SPOOL_ROOT/registry.tsv" > "$ctx/registry_open" 2>/dev/null || true
  return 0
}

# S1's idle waits (SPL-3737), read only for an idle heartbeat and not for a
# seat of peer/seats (S1 judges those by their held set): <ctx>/standing when
# ID is a standing seat (spl_lane_standing, the lane rotation's marker), else
# <ctx>/result_wait "<epoch> <task_id> <to>" when its newest result to another
# agent (the newest WD_OUTBOX_SCAN (20) outbox files) is newer than every job
# it received since (inbox, archive): a lane idling for its verdict.
spl_wd_idle_wait() {
  local id="$1" ctx="$2" d="$SPOOL_ROOT/$1" f r=""
  [[ ! -e "$ctx/seat" && "$(jq -r '.state // empty' "$ctx/heartbeat" 2>/dev/null)" == idle ]] || return 0
  declare -F spl_lane_standing >/dev/null || { _spl_wd_deps; source "$SPL_WD_RUN_DIR/spl-lane-rotate.func.sh"; }
  if spl_lane_standing "$id"; then : > "$ctx/standing"; return 0; fi
  [[ -d "$d/outbox" ]] || return 0
  while read -r _ f; do
    [[ "$(jq -r --arg me "$id" '.kind == "result" and ((.to // "") | sub("@.*"; "")) != $me' "$d/outbox/$f" 2>/dev/null)" == true ]] && { r="$d/outbox/$f"; break; }
  done < <(find "$d/outbox" -maxdepth 1 -type f -name '*.json' -printf '%T@ %f\n' 2>/dev/null | sort -rn | sed -n "1,${WD_OUTBOX_SCAN:-20}p")
  [[ -n "$r" ]] || return 0
  spl_wd_job_after "$id" "$r" && return 0
  jq -r --arg t "$(stat -c %Y "$r")" '"\($t) \(.task_id // "-") \(.to // "-")"' "$r" > "$ctx/result_wait" 2>/dev/null || rm -f "$ctx/result_wait"
  return 0
}

# spl_wd_job_after ID FILE: 0 when ID's inbox or archive holds a job newer
# than FILE: not a note (or a kind that routes as one, SPOOL_NOTE_KINDS, spec
# 033 K.3) and not its own (S1's rule; one that does not parse counts as a job).
spl_wd_job_after() {
  local f
  { [[ -n "${SPOOL_NOTE_KINDS:-}" ]] && declare -F spool_kind_in >/dev/null; } || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../features/spawn-agents/lib/spool-env.inc.sh"
  while IFS= read -r -d '' f; do
    [[ "$(jq -r --arg me "$1" --arg nk "$SPOOL_NOTE_KINDS" '(.kind as $k | $nk | split("|") | any(. == $k)) or ((.from // "") | sub("@.*"; "")) == $me' "$f" 2>/dev/null)" == true ]] || return 0
  done < <(find "$SPOOL_ROOT/$1/inbox" "$SPOOL_ROOT/$1/archive" -maxdepth 1 -type f -name '*.json' -newer "$2" -print0 2>/dev/null)
  return 1
}

# "<mtime epoch> <file> <kind> <from>" per <dir>/*.json, one jq for the
# whole inbox; a file that does not parse reads "- -" (S1 counts it as a job).
spl_wd_inbox() {
  local dir="$1" q f
  local -a fs=()
  q='[.kind, .from] | map(. // "-" | tostring | gsub("[[:space:]]"; "") | if . == "" then "-" else . end)
    | "\(input_filename | sub(".*/"; "")) \(join(" "))"'
  mapfile -t fs < <(find "$dir" -maxdepth 1 -type f -name '*.json' 2>/dev/null)
  (( ${#fs[@]} )) || return 0
  {
    # a file that does not parse stops jq: then one jq per file
    jq -r "$q" "${fs[@]}" 2>/dev/null ||
      for f in "${fs[@]}"; do jq -r "$q" "$f" 2>/dev/null || true; done
    echo "--"
    find "$dir" -maxdepth 1 -type f -name '*.json' -printf '%T@ %f\n' 2>/dev/null | sed 's/\.[0-9]* / /'
  } | awk '$0 == "--" {m = 1; next} !m {k[$1] = $2 " " $3; next}
      {print $1, $2, (($2 in k) ? k[$2] : "- -")}'
  return 0
}

# The transcript tail of <pid> (LEASE_TRANSCRIPT_CMD replaces it), bounded.
spl_wd_transcript() {
  ( spl_lease_transcript_tail "$1" ) 2>/dev/null | tail -n "${LEASE_TRANSCRIPT_TAIL:-400}" || true
}

# The comm of every process under <pid> (the pane's tree), from the ps dump.
spl_wd_tree() {
  awk -v root="$1" '{ pp[$1] = $2; c[$1] = $4 }
    END { for (p in pp) { q = p
            for (k = 0; k < 64 && q > 1; k++) { if (q == root) { print c[p]; break }; q = pp[q] } } }' "$2" | sort -u
}

# spl_wd_gate_run PID PS: "<pid> <command line>" (cut to 160) of the first
# process under PID whose command line matches spl_wd_gate_re (the pre-push
# gate, a module suite, review-ready, a push), nothing when none; the
# situations read it as `gate` (wd_gate: it holds the tool caps, SPL-7950).
# PS is the tick's ps dump; each command line is read from /proc
# (LEASE_PROC_ROOT) with no fork per process.
spl_wd_gate_run() {
  local root="${LEASE_PROC_ROOT:-/proc}" re d cl
  local -a a
  re="$(spl_wd_gate_re)"
  while read -r d; do
    a=()
    { mapfile -d '' -t a < "$root/$d/cmdline"; } 2>/dev/null || continue
    cl="${a[*]}"; cl="${cl//[$'\n\r']/ }"
    [[ "$cl" =~ $re ]] && { echo "$d ${cl:0:160}"; return 0; }
  done < <(awk -v root="$1" '{ pp[$1] = $2 }
    END { for (p in pp) { q = pp[p]
            for (k = 0; k < 64 && q > 1; k++) { if (q == root) { print p; break }; q = pp[q] } } }' "$2" 2>/dev/null)
  return 0
}

# How long <id>'s <what> has held <text>: state <WD_DIR>/<id>.<what> keeps
# "<since epoch>\t<text hash>"; the age goes to <out>, nothing for empty text.
spl_wd_since() {
  local id="$1" what="$2" text="$3" now="$4" out="$5" f h since="" old=""
  f="$WD_DIR/$id.$what"
  if [[ -z "$text" ]]; then rm -f "$f"; return 0; fi
  h="$(printf '%s' "$text" | cksum | cut -d' ' -f1)"
  if [[ -f "$f" ]]; then IFS=$'\t' read -r since old < "$f" || true; fi
  if [[ "$old" != "$h" || ! "$since" =~ ^[0-9]+$ ]]; then
    since="$now"
    printf '%s\t%s\n' "$now" "$h" > "$f"
  fi
  echo $(( now - since )) > "$out"
  return 0
}

# spl_wd_pane_age ID TICK: the age in s of the process <id>'s pane was opened
# with (etimes of its pane_pid in the tick's ps dump), nothing when unknown.
# It is the moment of a spawn or a restart: both open a new window. The
# registry row is no such stamp: the launcher writes it seconds after the
# window opens, and S3 hit a-818 in between (SPL-9824). It belongs to the
# window, so a reused id never inherits an earlier life's.
spl_wd_pane_age() {
  awk -F'\t' -v i="$1" -v ps="$2/ps" -v ag="$2/agents" '
    FILENAME == ps { split($0, a, " "); age[a[1]] = a[3]; next }
    FILENAME == ag { if ($1 == i) pane = $3; next }
    $1 == pane { print age[$2]; exit }' "$2/ps" "$2/agents" "$2/panes" 2>/dev/null || true
}

# Why <id> is out of the situations this tick (6.2); nothing when it is checked.
spl_wd_skip() {
  local id="$1" pid="$2" now="$3" tick="$4" ctx="$5" hid ht r age st hbt
  if [[ -s "$LEASE_DIR/rotate.hold" ]]; then
    read -r hid ht _ < "$LEASE_DIR/rotate.hold" || true
    if [[ "$hid" == "$id" && "$ht" =~ ^[0-9]+$ ]] && (( now - ht < ${ROTATE_HOLD_MAX:-1800} )); then
      echo "rotation: rotate.hold names it"; return 0
    fi
  fi
  # closed by its work window (spec 166 B10): no situation, takeover or
  # restart until do_spl_work_window_lanes restores it at the open edge
  r="$(spl_work_window_lane_why "$id")" && { echo "work window: $r"; return 0; }
  r="$(spl_wd_rotating "$id" "$now")"
  if [[ -n "$r" ]]; then echo "rotation: $r"; return 0; fi
  age="$(cat "$ctx/proc_age" 2>/dev/null || true)"
  if [[ "$age" =~ ^[0-9]+$ ]] && (( age < WD_START_GRACE )); then
    echo "start grace: session ${age}s old"; return 0
  fi
  if [[ -z "$pid" ]]; then
    age="$(spl_wd_pane_age "$id" "$tick")"
    if [[ "$age" =~ ^[0-9]+$ ]] && (( age < WD_START_GRACE )); then
      echo "start grace: pane ${age}s old, no harness process yet"; return 0
    fi
  fi
  st="$(jq -r '.state // empty' "$ctx/heartbeat" 2>/dev/null || true)"
  hbt="$(jq -r '.ts // empty' "$ctx/heartbeat" 2>/dev/null || true)"
  hbt="$(date -u -d "${hbt:-x}" +%s 2>/dev/null || true)"
  if [[ "$st" == starting && "$hbt" =~ ^[0-9]+$ ]] && (( now - hbt < WD_START_GRACE )); then
    echo "start grace: SessionStart $((now - hbt))s ago"; return 0
  fi
  r="$(cat "$WD_DIR/resume$WD_SFX" 2>/dev/null || true)"
  if [[ "$r" =~ ^[0-9]+$ ]] && (( now - r < WD_START_GRACE )); then
    echo "resume grace: box back $((now - r))s ago"; return 0
  fi
  return 0
}

# The phase of a rotation or takeover of <id> still in flight: the last
# rotate.log line whose run id ends in -<id>, when it is not final and is
# younger than 15 min. Read under the judge lock: a restart one instance
# started is seen by the next judge, which does not start another.
# Only the last WD_ROTATE_TAIL lines (default 5000) are read (SPL-8964):
# rotate.log is never rotated (35 MB on one box) and this runs once per lane
# per tick. A line older than 15 min is ignored anyway, and 5000 lines in
# 15 min is 5.5 lines/s, far above any measured rate (busiest hour on one
# box: 63 lines). When the id's last line is in the window it is the same line
# the whole-file read finds; when it is not, it is too old to count.
spl_wd_rotating() {
  local id="$1" now="$2" ts rid phase res t n="${WD_ROTATE_TAIL:-5000}"
  [[ -f "$ROTATE_LOG" ]] || return 0
  [[ "$n" =~ ^[1-9][0-9]*$ ]] || n=5000
  read -r ts rid phase res _ < <(tail -n "$n" "$ROTATE_LOG" 2>/dev/null |
    awk -v s="-$id" 'substr($2, length($2) - length(s) + 1) == s {l = $0} END {print l}') || return 0
  [[ -n "${rid:-}" ]] || return 0
  case "$phase" in DONE|FAIL|ABORT|ALERT) return 0 ;; esac
  [[ "$res" == FAIL ]] && return 0
  t="$(date -u -d "$ts" +%s 2>/dev/null || true)"
  [[ "$t" =~ ^[0-9]+$ ]] && (( now - t < 900 )) && echo "$rid $phase $res"
  return 0
}

# ---- verdicts ----------------------------------------------------------------------

# The debounce of a code in ticks (6.1): S2, S3, S8 and S10 2, the rest 1
# (S1 and S6 carry their own age). S10's 2: a pane closing while its
# harness exits is one tick of a pid with no pane, not an agent outside tmux.
spl_wd_need() { case "$1" in S2|S3|S8|S10) echo 2 ;; *) echo 1 ;; esac; }

# spl_wd_confirmed FILE: WD_CONF[<code>] = the evidence of the first
# "<code>\t<evidence>[\t...]" line per code (awk -F'\t' $1, $2), read once
# per agent instead of two awk per code (SPL-7550).
spl_wd_confirmed() {
  local l c
  declare -gA WD_CONF=()
  [[ -f "$1" && -r "$1" ]] || return 0
  while IFS= read -r l || [[ -n "$l" ]]; do
    c="${l%%$'\t'*}"
    [[ -n "$c" && -z "${WD_CONF[$c]+x}" ]] || continue
    if [[ "$l" == *$'\t'* ]]; then l="${l#*$'\t'}"; WD_CONF[$c]="${l%%$'\t'*}"; else WD_CONF[$c]=""; fi
  done < "$1"
  return 0
}

# spl_wd_order_wait CTX: 0, printing "waits on an order: <its last 80
# chars>", when the transcript's last completed claude turn (no prompt after
# it) ENDS waiting on an order, a GO or an ACCEPTED: an idle seat that said it
# waits is not stuck (SPL-9180; deb 2026-12-22, 147 S9 "would takeover"
# verdicts on c-040, holding on c-001's order for a release GO). The signal,
# read off 939 end_turn texts of one box's lane transcripts (147 match): its last
# 600 chars hold a wait word (wait, idle, on hold, holding on, until, once,
# when, only after, "no ACCEPTED") AND an order word (ACCEPTED, GO / Go,
# "your/the/a/'s go", go-ahead, order, send-back). Or one sentence of them in
# the first person (I, me, my) waits on the holder's word (a wait word but
# once / when, and "the holder / orchestrator / owner asked / told / paused" or
# "asked / told / paused by" one) or on a landing (until, once, when, only
# after, wait for, hold for, then "SPL-<n> lands / to land / has landed / is on
# master"): SPL-9318, deb 2026-12-23, 56 "would takeover" on c-110. Or, SPL-9403
# (deb 2026-12-24, c-238 and c-266), one sentence of them in which I wait for a
# message, ping, reply, answer, GO or RELEASE of an agent id (peer), for a spool
# message or poke (peer), or hold / stand by / am paused "for" an order word
# (holding; "Holding for the GO" with no I counts). Somebody else's wait ("the
# page is empty until SPL-1 lands", "I told c-1 to hold until c-2 answers") is
# no order wait. Any other last turn, or a turn the model is still in, keeps S9.
spl_wd_order_wait() {
  [[ -s "$1/transcript" ]] || return 1
  local out
  out="$(jq -Rrn '
    def role: "(dispatch holder|holder|orchestrator|owner)";
    def asked: test("\\b(until|wait(s|ing)?|idle|on hold|hold(s|ing)? on|only after)\\b"; "i")
      and test("\\b" + role + " (has |had )?(asked|told|paused)\\b|\\b(asked|told|paused) by the " + role + "\\b"; "i");
    def landing: test("\\b(until|once|when|only after|(wait|hold)(s|ing)? (for|on))\\b[^,;:]{0,40}\\bSPL-[0-9]+\\b[^,;:]{0,30}\\b(lands|to land|has landed|is on (origin/)?master)\\b"; "i");
    def id: "[acgmqou]-[0-9]{3}(@[A-Za-z0-9-]+)?";
    def mine: "\\bI\\b((?!\\b([acgmqou]-[0-9]{3}|told|asked)\\b)[^,;:]){0,80}\\b(until|only after|wait(ing)? (for|on)|hold(ing)? (for|on))\\b[^,;:]{0,40}\\b";
    def word: "(message|ring|poke|ping|note|reply|answer|word|go|release)";
    def does: "(messages|rings|pokes|pings|writes|replies|answers|releases|tells)";
    def poke: "spool (message|poke)";
    def peer: test(mine + "(" + poke + "|" + id + "(\u0027s [^,;:]{0,20}\\b" + word + "| " + does + "| to (message|ring|poke|ping|write|reply|answer|release|tell))|" + word + "\\b[^,;:]{0,20}\\bfrom " + id + ")\\b"; "i")
      or test("\\b(once|when) ((a|the next) " + poke + " (arrives|comes)|" + id + " " + does + ")\\b[^;:]{0,30}\\bI\\b|\\bI\\b[^,;:]{0,60}\\b(once|when) (a|the next) " + poke + " (arrives|comes)\\b"; "i")
      or test("\\bI\\b(\u0027ve| have)?( also)? asked " + id + " to (message|ring|poke|ping|tell|notify|wake) me\\b[^,;:]{0,20}(?<!at )\\b(when|once|as soon as|after)\\b"; "i");
    def order: test("\\b(ACCEPTED|RELEASE)\\b|\\bG[Oo]\\b|(?i:(your|the|a|\u0027s) go\\b|\\bgo-ahead\\b|\\border\\b|\\bsend-back\\b)");
    def holding: order and test("(\\bI\\b((?!\\b([acgmqou]-[0-9]{3}|told|asked)\\b)[^,;:]){0,40}|^\\W*(still )?)\\b(hold(ing)?|stand(ing)? by|on standby|paused|parked) for\\b"; "i");
    def own_wait: any(splits("(?<=[.!?])\\s+|\\n+"); holding or peer or (test("\\b(I|[Mm]e|[Mm]y)\\b") and (asked or landing)));
    [inputs | fromjson? // empty | select(type == "object")
      | select((.type == "assistant" and .grok == null and .agy == null and .isApiErrorMessage != true)
        or (.type == "user" and .isMeta != true and (((.message.content | type) == "string"
          and (.message.content | test("^<(command-name|local-command-)") | not))
          or any(.message.content[]?; type == "object" and .type == "text"))))] | last // empty
    | select(.type == "assistant" and .message.stop_reason == "end_turn")
    | [.message.content[]? | select(type == "object") | .text // empty] | join(" ") | .[-600:]
    | select(own_wait or (test("(?i:\\b(wait(s|ed|ing)?|idle|on hold|hold(s|ing)? on|until|once|when|only after)\\b)|\\b[Nn]o (ACCEPTED|GO)\\b")
      and test("\\bACCEPTED\\b|\\bG[Oo]\\b|(?i:(your|the|a|'\''s) go\\b|\\bgo-ahead\\b|\\border\\b|\\bsend-back\\b)")))
    | "waits on an order: " + (gsub("\\s+"; " ") | .[-80:])' "$1/transcript" 2>/dev/null)" || return 1
  [[ -n "$out" ]] && printf '%s' "$out"
}

# Debounce, verdict file, act; prints the rest of the agent's verdict line.
# A pending S2 holds S9 for its tick: S2 never restarts (093 8.1), but it
# confirms in 2 ticks and S9 in 1, so the restart came first (c-205
# 2026-10-24, 15 ticks of "pending S2 1/2: kind=limit", SPL-3278). It holds S1
# the same way: a restart repairs no login (SPL-9146); an S2 that is gone in
# the next tick holds nothing, S1 acts then. A last
# turn that ends waiting on an order holds a confirmed S9 (spl_wd_order_wait).
spl_wd_judge() {
  local id="$1" pid="$2" pane="$3" now="$4" ctx="$5" code ev cnt need main="" mainev="" pend="" extra="" act s2pend="" s10pend=""
  # The order a verdict is picked in when several situations hit. S8 is never
  # the verdict: a silent hook is not a stuck agent (6.1). S7 before S9: a known
  # dialog gets its answer in one tick, S9 is the net for the rest (102 8.2).
  # S10 first (SPL-9090): an agent in no pane is reported, never rung, keyed
  # or taken over by another code: the retire is a human's or c-001's.
  local WD_ORDER="S10 S3 S2 S7 S4 S5 S9 S1 S6"
  cat "$ctx"/out.s* 2>/dev/null | grep -E '^HIT S[0-9]+( |$)' | sort -u > "$ctx/hits" || true
  : > "$WD_DIR/$id.hits.new.$BASHPID"
  while read -r _ code ev; do
    cnt="$(awk -v c="$code" '$1 == c {print $2}' "$WD_DIR/$id.hits" 2>/dev/null || true)"
    cnt=$(( ${cnt:-0} + 1 ))
    echo "$code $cnt" >> "$WD_DIR/$id.hits.new.$BASHPID"
    need="$(spl_wd_need "$code")"
    if (( cnt < need )); then pend+=" (pending $code $cnt/$need: $ev)"; [[ "$code" == S2 ]] && s2pend=1; [[ "$code" == S10 ]] && s10pend=1; continue; fi
    printf '%s\t%s\n' "$code" "$ev" >> "$ctx/confirmed"
  done < "$ctx/hits"
  mv -f "$WD_DIR/$id.hits.new.$BASHPID" "$WD_DIR/$id.hits"
  spl_wd_episodes_end "$id" "$ctx/hits"
  spl_wd_limit_dead "$id" "$now" "$ctx"
  spl_wd_confirmed "$ctx/confirmed"
  if [[ -n "${WD_CONF[S9]+x}" ]] && ev="$(spl_wd_order_wait "$ctx")"; then
    unset 'WD_CONF[S9]'; pend+=" (S9 held: last turn $ev)"
  fi
  # A pending S10 holds every other code for its tick: no ring or takeover
  # of an agent that may be outside tmux (SPL-9090)
  [[ -n "$s10pend" ]] && WD_ORDER=""
  for code in $WD_ORDER; do
    [[ -n "$s2pend" && ( "$code" == S9 || "$code" == S1 ) ]] && continue
    if [[ -n "${WD_CONF[$code]+x}" ]]; then
      main="$code"; mainev="${WD_CONF[$code]}"; break
    fi
  done
  if [[ -n "$main" ]]; then
    spl_wd_verdict "$id" "HIT $main" "$now"
    act="$(spl_wd_act "$id" "$main" "$mainev" "$pane" "$now" "$ctx")"
    printf 'HIT %s %s%s' "$main" "$mainev" "${act:+ -> $act}"
  else
    spl_wd_verdict "$id" OK "$now"
    printf 'OK'
  fi
  ev="${WD_CONF[S8]:-}"
  if [[ -n "$ev" ]]; then
    act="$(spl_wd_act "$id" S8 "$ev" "$pane" "$now" "$ctx")"
    extra=" (S8 $ev${act:+ -> $act})"
  fi
  act="$(spl_wd_s9_pokes "$id" "$now" "$ctx")"
  printf '%s%s%s\n' "$extra" "$pend" "${act:+ (S9 $act)}"
  return 0
}

# A harness that EXITED on its usage limit (SPL-3979): S3 (no harness) and
# S2 kind=limit hit together, because the dead session's transcript still
# ends on the limit error. Until the reset + WD_LIMIT_GRACE S2 is the
# verdict (it records the reset; a takeover then is refused by the restart's
# vendor gate). Past it S3 is: a restore in place, and this tick's out.s2 is
# emptied, else the restart's own-limit gate (spl_ars_own_limit) reads the
# stale transcript as a live limit and refuses every takeover for good (one
# box 2026-10-27: 9 lanes left on a bare shell past the reset). The box's
# login probe ok since the limit was marked (spl_wd_limit_healed) ends it
# before the reset too: a dead seat with a stale banner is restarted.
spl_wd_limit_dead() {
  local id="$1" now="$2" ctx="$3" c="$3/confirmed" r over
  grep -q '^S3'$'\t' "$c" 2>/dev/null && grep -q '^HIT S2 kind=limit' "$ctx/hits" 2>/dev/null || return 0
  r="$(cat "$WD_DIR/$id.ep.S2.reset" 2>/dev/null || true)"; r="${r%b}"
  if [[ "$r" =~ ^[0-9]+$ ]] && (( now >= r + ${WD_LIMIT_GRACE:-120} )); then over="reset $(date -u -d "@$r" +%FT%TZ)"
  elif spl_wd_limit_healed "$id" "$now"; then over="login probe ok"
  else
    awk -F'\t' '$1 != "S3"' "$c" > "$c.tmp" && mv -f "$c.tmp" "$c"; return 0
  fi
  awk -F'\t' -v OFS='\t' -v o="$over" '$1 == "S2" {next} $1 == "S3" {$2 = "limit over (" o ") and no harness: " $2} {print}' "$c" > "$c.tmp" && mv -f "$c.tmp" "$c"
  : > "$ctx/out.s2"
}

# spl_wd_limit_healed ID NOW: 0 when the box's login probe has said ok since
# ID's limit was marked (the mtime of <WD_DIR>/<id>.ep.S2.reset, else of
# <id>.limit): the limit is over before its reset (SPL-5617, sat 2026-11-14:
# login-check's probe ok at 18:22Z, the stamps said 11-19). 1 otherwise.
spl_wd_limit_healed() {
  local f="$WD_DIR/$1.ep.S2.reset" t
  [[ -e "$f" ]] || f="$WD_DIR/$1.limit"
  t="$(stat -c %Y "$f" 2>/dev/null)" || return 1
  spl_lc_login_ok_after "$t" "$2"
}

# <spool root>/dispatch/wd.<id>: "HIT <code> <epoch>" or "OK <epoch>", atomically.
spl_wd_verdict() {
  local f="$LEASE_DIR/wd.$1"
  printf '%s %s\n' "$2" "$3" > "$f.tmp.$$" && mv -f "$f.tmp.$$" "$f"
  return 0
}

# A code that no longer hits ends its episode: its once-flags and counters go.
spl_wd_episodes_end() {
  local id="$1" hits="$2" f code
  for f in "$WD_DIR/$id".ep.S*; do
    [[ -e "$f" ]] || continue
    code="${f#"$WD_DIR/$id".ep.}"; code="${code%%.*}"
    grep -qE "^HIT $code( |$)" "$hits" || rm -f "$f"
  done
  return 0
}

# ---- actions ------------------------------------------------------------------------

# Why the watchdog may not act on <id> now; nothing when it may (6.2, 6.3).
# WD_GATE_NO_HUMAN=1 (the hard end, spec 102 R3) skips the human guards.
# The client guard reads ctx/client_age: a client whose CURRENT window is the
# agent's window (spl_wd_gather), so an owner typing in another window of the
# same session blocks nothing. A rebirth or a died session (S3) has no harness
# left to guard, but its restart still renames and closes that window and
# spawns next to it: the same window check (and a .human-hold) holds it.
# A hold of spec 102 6.1 (<id>/lifetime/heldout) never expires; the hour of
# a hold do_spl_wd_takeover wrote (<WD_DIR>/<id>.heldout) still does.
spl_wd_gate() {
  local id="$1" now="$2" ctx="$3" h c
  if [[ -z "${WD_GATE_NO_HUMAN:-}" ]]; then
    h="$(cat "$SPOOL_ROOT/$id/.human-hold" 2>/dev/null || true)"
    if [[ "$h" =~ ^[0-9]+$ ]] && (( h > now )); then echo "human hold for $(( (h - now + 59) / 60 )) min"; return 0; fi
    c="$(cat "$ctx/client_age" 2>/dev/null || true)"
    if [[ "$c" =~ ^[0-9]+$ ]] && (( c <= ${WD_HUMAN_IDLE:-120} )); then echo "a human client was active ${c}s ago"; return 0; fi
  fi
  if [[ -z "${WD_GATE_NO_HELDOUT:-}" && -e "$SPOOL_ROOT/$id/lifetime/heldout" ]]; then
    echo "held out until the admin clears it ($(head -c 120 "$SPOOL_ROOT/$id/lifetime/heldout" 2>/dev/null || true))"; return 0
  fi
  h="$(cat "$WD_DIR/$id.heldout" 2>/dev/null || true)"
  if [[ -z "${WD_GATE_NO_HELDOUT:-}" && "$h" =~ ^[0-9]+$ ]] && (( now - h < 3600 )); then
    echo "held out after $WD_TAKEOVER_MAX takeovers in an hour"; return 0
  fi
  if [[ -n "${WD_BOX_BUSY:-}" ]]; then echo "$WD_BOX_BUSY"; return 0; fi
  if [[ "${DRY_RUN:-1}" == 1 ]]; then echo "dry run"; return 0; fi
  return 0
}

# spl_wd_auth_body ID EV PANE CTX: the kind=auth blocker. agy (id a-, or a
# registry harness of agy) has no API key: the banner is a missing login
# (spec 132 section 7). Every other vendor's kind=auth is a refused key.
spl_wd_auth_body() {
  local id="$1" ev="$2" pane="$3" ctx="$4" cause fix
  cause="its API key is refused"
  fix="a restart does not fix a dead key. The owner re-keys"
  if [[ "$(spl_wd_harness "$id")" == agy || "${id:0:2}" == a- ]]; then
    cause="login required (agy)"
    fix="a restart does not fix a missing login. The owner logs in"
  fi
  printf '%s\n' "WATCHDOG (110 2.5, S2 kind=auth): $id cannot act, $cause: ${ev#kind=auth }. Harness $(spl_wd_harness "$id"), OS user $(spl_wd_user "$ctx"), box $ROTATE_BOX, pane ${pane:-none}. No restart: $fix; lane-mix skips this kind until then."
}

# Act on one confirmed code; prints what was done (or would be).
spl_wd_act() {
  local id="$1" code="$2" ev="$3" pane="$4" now="$5" ctx="$6" age out
  case "$code" in
    S1) age="${ev#age=}"; age="${age%% *}"
        # no progress signal at all (no heartbeat, no readable transcript):
        # "no progress" is unproven, so a ring, never a takeover
        if out="$(spl_wd_s1_limit "$id" "$age" "$now" "$ctx")"; then echo "$out"
        elif (( age >= 2 * WD_JOB_WAIT )) && [[ " $ev " != *" prog=unknown "* ]]; then spl_wd_once "$id" S1 takeover "$now" "$ctx" spl_wd_takeover "$id" S1 "$ev"
        else spl_wd_once "$id" S1 ring "$now" "$ctx" spl_wd_ring "$id"; fi ;;
    S2) if [[ "$ev" == kind=auth* ]]; then
          spl_wd_once "$id" S2 auth "$now" "$ctx" spl_wd_send "$(spl_wd_dispatcher)" alarm "$id" \
            "$(spl_wd_auth_body "$id" "$ev" "$pane" "$ctx")"
        elif [[ "$ev" == kind=login* ]]; then
          spl_wd_s2_login "$id" "$ev" "$pane" "$now" "$ctx"
        else spl_wd_s2_limit "$id" "$ev" "$pane" "$now" "$ctx"; fi ;;
    S3) spl_wd_once "$id" S3 takeover "$now" "$ctx" spl_wd_takeover "$id" S3 "$ev" ;;
    S4) spl_wd_s4 "$id" "$ev" "$pane" "$now" "$ctx" ;;
    S5) spl_wd_s5 "$id" "$ev" "$pane" "$now" "$ctx" ;;
    S6) if [[ "$ev" == poke=1* ]]; then spl_wd_once "$id" S6 repoke "$now" "$ctx" spl_wd_repoke "$id" "$pane"
        else echo "not poke-shaped: left alone"; fi ;;
    S7) if [[ "$ev" == modal=2* ]]; then spl_wd_s7_offer "$id" "$ev" "$pane" "$now" "$ctx" | paste -sd ';' -
        elif [[ "$ev" == modal=1* && ! -e "$WD_DIR/$id.ep.S7.esc" ]]; then spl_wd_once "$id" S7 esc "$now" "$ctx" spl_wd_key "$pane" Escape
        else spl_wd_once "$id" S7 note "$now" "$ctx" spl_wd_send peers note "$id" "WATCHDOG (093 S7): $id is blocked by a dialog (${ev#modal=? }) and is not able."; fi ;;
    S9) spl_wd_s9 "$id" "$ev" "$pane" "$now" "$ctx" | paste -sd ';' - ;;
    S10) spl_wd_once "$id" S10 report "$now" "$ctx" spl_wd_send orchestrator alarm "$id" \
          "WATCHDOG (093 S10): $id runs outside tmux on box $ROTATE_BOX: $ev. No agent runs where the admins cannot see it (SPL-8335). The watchdog reports only and stops nothing: retire it with tmux-close-window.sh --agent $id --retire (it refuses while the worktree holds unpushed work)." ;;
    S8) spl_wd_once "$id" S8 gap "$now" "$ctx" spl_wd_send peers note "$id" \
          "WATCHDOG (093 S8): GAP $id - its hook is silent ($ev). Progress is read from its transcript until spool-agent-hook.sh runs for it." ;;
  esac
  return 0
}

# S2 kind=login (SPL-5153): login-check (do_spl_agent_login_check) restores a
# stuck claude seat by itself, so ONE note says it is on it; ONE blocker asks
# for a human only when spl_wd_login_human finds it failed or gave up. Two
# tags, so the note of an episode does not use up its blocker.
spl_wd_s2_login() {
  local id="$1" ev="$2" pane="$3" now="$4" ctx="$5" why head
  head="WATCHDOG (093 S2): $id cannot act, a login or access screen: ${ev#kind=login }. Harness $(spl_wd_harness "$id"), OS user $(spl_wd_user "$ctx"), box $ROTATE_BOX, pane ${pane:-none}."
  if why="$(spl_wd_login_human "$id" "$ev" "$now")"; then
    spl_wd_once "$id" S2 dm "$now" "$ctx" spl_wd_send orchestrator alarm "$id" \
      "$head A restart does not fix a login: a human runs /login in that pane. Why a human: $why."
  else
    spl_wd_once "$id" S2 lc "$now" "$ctx" spl_wd_send orchestrator note "$id" \
      "$head login-check is on it: it restores this seat by itself. No human needed unless a blocker follows (at the latest in ${WD_LOGIN_HEAL_GRACE:-900}s)."
  fi
}

# spl_wd_login_human ID EV NOW: prints why this login screen needs a human,
# and returns 0; non-zero while login-check can still heal it. Read from
# login-check's own state: <state>/probe ("<epoch> <verdict>", rewritten every
# tick while a pane is stuck) and <state>/restored.<id> (its last restore).
# Anything unproven calls the human: a real expired login is never hidden.
spl_wd_login_human() {
  local id="$1" ev="$2" now="$3" dir grace="${WD_LOGIN_HEAL_GRACE:-900}"
  local h at="" verdict="" f="$WD_DIR/$1.ep.S2.lc_since" since
  h="$(spl_wd_harness "$id")"
  [[ "$h" == claude || "$h" == unknown ]] || { echo "login-check covers claude seats only (this one is $h)"; return 0; }
  grep -qiE "$(_lc_foot_re login)" <<<"$ev" || { echo "login-check does not act on this screen"; return 0; }
  declare -F spl_claude_login_state_dir >/dev/null ||
    source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/bash/funcs/spl-claude-login.func.sh"
  dir="$(spl_claude_login_state_dir)" || { echo "the login-check state dir cannot be derived (set LOGIN_STATE_DIR)"; return 0; }
  { read -r at verdict _ < "$dir/probe"; } 2>/dev/null || true
  [[ "$at" =~ ^[0-9]+$ ]] || { echo "login-check has not run on this box"; return 0; }
  (( now - at <= grace )) || { echo "login-check last ran $(( now - at ))s ago"; return 0; }
  [[ "$verdict" == ok ]] || { echo "this box's login is ${verdict:-unknown}: login-check leaves the seat as it is"; return 0; }
  at="$(cat "$dir/restored.$id" 2>/dev/null || true)"
  if [[ "$at" =~ ^[0-9]+$ ]] && (( now - at >= grace && now - at < ${WD_LOGIN_RELAPSE:-3600} )); then
    echo "login-check restored it $(( now - at ))s ago and that did not hold"; return 0
  fi
  [[ -e "$f" ]] || echo "$now" > "$f"
  since="$(cat "$f" 2>/dev/null || true)"
  [[ "$since" =~ ^[0-9]+$ ]] && (( since <= now )) || { echo "the watchdog cannot read how long this seat has been stuck"; return 0; }
  (( now - since >= grace )) || return 1
  echo "login-check did not restore it in $(( now - since ))s"
}

# S2 kind=limit (093 S2: "out until the reset + 120 s, then back by
# itself"): a parked seat comes back only when something types into it
# (one box, 2026-10-08: 2.5 h idle after the 22:50Z reset). The banner's reset
# time is read ONCE per episode into <WD_DIR>/<id>.ep.S2.reset (the episode's
# end clears it) and kept in <WD_DIR>/<id>.limit past it, for S1
# (spl_wd_s1_limit); ONE blocker to the orchestrator names the seat and the
# reset. From reset + WD_LIMIT_GRACE on, a seat still on its limit gets ONE
# wake, S6's shape: C-c a box holding text, then ring. A dialog on the screen
# (an S7 hit) is never typed into. No reset time readable: the reset is the
# episode start + WD_LIMIT_BACKOFF (3600), and one wd.log line names the text.
# The box's login probe ok since the episode began (spl_wd_limit_healed) is
# the same as past the reset: the ONE wake, before the reset (SPL-5617).
spl_wd_s2_limit() {
  local id="$1" ev="$2" pane="$3" now="$4" ctx="$5" f="$WD_DIR/$1.ep.S2.reset" r txt b=""
  if [[ ! -e "$f" ]]; then
    r="$(spl_wd_limit_reset "$ev" "$now")"
    txt="$(grep -oiE '(resets|automatically)[^·]*' "$ctx/pane" 2>/dev/null | tail -n 1 || true)"
    [[ -n "$r" ]] || r="$(spl_wd_limit_reset "$txt" "$now")"
    if [[ -z "$r" ]]; then
      r="$(( now + ${WD_LIMIT_BACKOFF:-3600} ))b"
      spl_wd_log "LIMIT-RESET-UNREAD $id: no reset time in '$ev'${txt:+ / pane '$txt'}; back-off ${WD_LIMIT_BACKOFF:-3600}s"
    fi
    echo "$r" > "$f"; echo "${r%b}" > "$WD_DIR/$id.limit"
  fi
  r="$(cat "$f" 2>/dev/null || true)"
  [[ "$r" == *b ]] && { r="${r%b}"; b=" (back-off: no reset time read)"; }
  [[ "$r" =~ ^[0-9]+$ ]] || return 0
  txt="$(spl_wd_once "$id" S2 blocker "$now" "$ctx" spl_wd_send orchestrator alarm "$id" \
    "WATCHDOG (093 S2 kind=limit): $id is on its usage limit until $(date -u -d "@$r" +%FT%TZ)$b: ${ev#kind=limit }. Harness $(spl_wd_harness "$id"), OS user $(spl_wd_user "$ctx"), box $ROTATE_BOX, pane ${pane:-none}. No restart: a restart hits the same limit. The watchdog waits, wakes it once ${WD_LIMIT_GRACE:-120}s past the reset, and holds S1 until then.")"
  if (( now < r + ${WD_LIMIT_GRACE:-120} )) && ! spl_wd_limit_healed "$id" "$now"; then
    echo "not able until the reset $(date -u -d "@$r" +%FT%TZ)$b + ${WD_LIMIT_GRACE:-120}s; no restart; $txt"; return 0
  fi
  if grep -q '^HIT S7' "$ctx/hits" 2>/dev/null; then echo "past the reset, a dialog is up: no wake (S7)"; return 0; fi
  spl_wd_once "$id" S2 wake "$now" "$ctx" spl_wd_limit_wake "$id" "$pane" "$ctx"
}

# spl_wd_s1_limit ID AGE NOW CTX: 0 when a usage limit excuses an S1 wait
# (c-001 / c-817 2026-10-10: S2 held them all through the limit, then the
# banner went at the reset and S1 took both over within 30 s, its job aged
# 3374 s across the limit window). The job's wait counts from the reset +
# WD_LIMIT_GRACE (<WD_DIR>/<id>.limit), so the takeover waits 2 x
# WD_JOB_WAIT past it; a job that arrived after that counts as usual. It
# acts and prints the verdict: before that point no action, after it a ring
# (once). 1: no limit excuses the wait, nothing done.
# A stale stamp excuses nothing (SPL-5617; c-001@sat 2026-11-14 07:21Z,
# stamp 11-10T16:20Z, reset days away): before the reset it excuses only
# while the stamp is not older than the harness process (CTX/proc_age: the
# seat restarted since) and the box's login probe has not said ok since it
# (spl_wd_limit_healed). Past the reset the window is as before.
spl_wd_s1_limit() {
  local id="$1" age="$2" now="$3" ctx="$4" r end t p
  r="$(cat "$WD_DIR/$id.limit" 2>/dev/null || true)"
  [[ "$r" =~ ^[0-9]+$ && "$age" =~ ^[0-9]+$ ]] || return 1
  end=$(( r + ${WD_LIMIT_GRACE:-120} ))
  (( now - end < 2 * WD_JOB_WAIT && age > now - end )) || return 1
  if (( now < r )); then
    t="$(stat -c %Y "$WD_DIR/$id.limit" 2>/dev/null)" || return 1
    p="$(cat "$ctx/proc_age" 2>/dev/null || true)"
    [[ "$p" =~ ^[0-9]+$ ]] && (( t < now - p )) && return 1
    spl_wd_limit_healed "$id" "$now" && return 1
  fi
  if (( now < end )); then
    echo "on its usage limit until $(date -u -d "@$r" +%FT%TZ) + ${WD_LIMIT_GRACE:-120}s: no ring, no restart"
  else
    echo "usage limit ended $(( now - end ))s ago, waits from then: $(spl_wd_once "$id" S1 ring "$now" "$ctx" spl_wd_ring "$id"), no takeover before $(( 2 * WD_JOB_WAIT ))s"
  fi
}

spl_wd_limit_wake() { if [[ -s "$3/input" ]]; then spl_wd_repoke "$1" "$2"; else spl_wd_ring "$1"; fi; }

# spl_wd_limit_reset TEXT NOW: the epoch of "resets [Oct 10,] [at] 1[:50]am
# [(Europe/Helsinki)]" (or "automatically at ..."); nothing when unreadable.
# No zone named: the box's own (the harness renders in its local zone); an
# unknown zone is unreadable, never a guess. A bare time is the occurrence
# nearest NOW (within 12 h: a banner left on screen past its reset reads as
# past); a dated one is this year's, or next year's once 180 days past.
# agy's "Resets in 13h53m38s" (SPL-3022) is relative: NOW plus it. Read once
# per episode, on the first tick that sees the banner, so a banner older than
# that tick reads late by its age, never early.
spl_wd_limit_reset() {
  local rel='resets[[:space:]]+in[[:space:]]+(([0-9]+)d)?[[:space:]]*(([0-9]+)h)?[[:space:]]*(([0-9]+)m)?[[:space:]]*(([0-9]+)s)?'
  if [[ "${1,,}" =~ $rel && -n "${BASH_REMATCH[2]}${BASH_REMATCH[4]}${BASH_REMATCH[6]}${BASH_REMATCH[8]}" ]]; then
    echo $(( $2 + 10#${BASH_REMATCH[2]:-0} * 86400 + 10#${BASH_REMATCH[4]:-0} * 3600 + 10#${BASH_REMATCH[6]:-0} * 60 + 10#${BASH_REMATCH[8]:-0} ))
    return 0
  fi
  local re='(resets|automatically)[[:space:]]+(at[[:space:]]+)?(([a-z]{3})[a-z]*\.?[[:space:]]+([0-9]{1,2}),?[[:space:]]+(at[[:space:]]+)?)?([0-9]{1,2})(:([0-9]{2}))?[[:space:]]*([ap])\.?m([^(a-z]*\(([A-Za-z_]+(/[A-Za-z0-9_+-]+)*)\))?'
  local now="$2" nc=0 hit="" mon day h m tz d c
  shopt -q nocasematch || { shopt -s nocasematch; nc=1; }
  [[ "$1" =~ $re ]] && hit=1
  (( nc )) && shopt -u nocasematch
  [[ -n "$hit" ]] || return 0
  mon="${BASH_REMATCH[4]}" day="${BASH_REMATCH[5]}" h="${BASH_REMATCH[7]}" m="${BASH_REMATCH[9]:-00}" tz="${BASH_REMATCH[12]}"
  (( 10#$h >= 1 && 10#$h <= 12 && 10#$m <= 59 )) || return 0
  h=$(( 10#$h % 12 )); [[ "${BASH_REMATCH[10],,}" == p ]] && h=$(( h + 12 ))
  if [[ -n "$tz" && ! -f "${TZDIR:-/usr/share/zoneinfo}/$tz" ]]; then return 0; fi
  [[ -n "$tz" ]] || tz="${TZ:-:/etc/localtime}"
  if [[ -n "$mon" ]]; then
    d="$(TZ="$tz" date -d "@$now" +%Y)"
    c="$(TZ="$tz" date -d "$mon $day $d $h:$m" +%s 2>/dev/null)" || return 0
    if (( c < now - 180 * 86400 )); then c="$(TZ="$tz" date -d "$mon $day $((d + 1)) $h:$m" +%s)"; fi
  else
    d="$(TZ="$tz" date -d "@$now" +%F)"
    c="$(TZ="$tz" date -d "$d $h:$m" +%s 2>/dev/null)" || return 0
    if (( c > now + 43200 )); then d="$(TZ=UTC date -d "$d -1 day" +%F)"
    elif (( c <= now - 43200 )); then d="$(TZ=UTC date -d "$d +1 day" +%F)"; fi
    c="$(TZ="$tz" date -d "$d $h:$m" +%s)"
  fi
  echo "$c"
}

# spl_wd_once ID CODE TAG NOW CTX CMD...: run CMD once per episode of CODE,
# unless the gate says no ("would TAG (why)"). The flag
# <WD_DIR>/<id>.ep.<code>.<tag> holds the epoch it ran at. One exception: an
# S3 takeover WD_TAKEOVER_RETRY s ago whose fresh session is dead again
# (S3 still confirmed past the start wait and the grace) failed, and is
# retried in the same episode; spl_wd_takeover's hourly cap bounds it and
# sends the orchestrator the blocker (sat 2026-10-06: 13 h of "done ago").
spl_wd_once() {
  local id="$1" code="$2" tag="$3" now="$4" ctx="$5" f why t
  shift 5
  f="$WD_DIR/$id.ep.$code.$tag"
  if [[ -e "$f" ]]; then
    t="$(cat "$f" 2>/dev/null || true)"; [[ "$t" =~ ^[0-9]+$ ]] || t="$now"
    if [[ "$code.$tag" != S3.takeover ]] || (( now - t < WD_TAKEOVER_RETRY )); then echo "$tag done $(( now - t ))s ago"; return 0; fi
    rm -f "$f"
    spl_wd_log "TAKEOVER-FAILED $id S3: still no live session $(( now - t ))s after the takeover; retry"
  fi
  why="$(spl_wd_gate "$id" "$now" "$ctx")"
  if [[ -n "$why" ]]; then echo "would $tag ($why)"; return 0; fi
  local out
  if out="$("$@")"; then echo "$now" > "$f"; echo "$tag"; else echo "$tag not done${out:+: $out}"; fi
  return 0
}

# S9 (spec 102 8.2), an unknown screen that swallowed what was typed: nothing
# is typed into it. The pane, scrubbed, goes to <WD_DIR>/<id>.s9.pane and its
# path to the orchestrator ONCE, then a takeover (do_spl_agent_restart
# CAUSE=S9). The same pane reported less than WD_NOTE_DEBOUNCE s (300) ago
# (<id>/lifetime/s9.reported "<epoch> <pane cksum>") is not reported again.
spl_wd_s9() {
  local id="$1" ev="$2" pane="$3" now="$4" ctx="$5"
  spl_wd_once "$id" S9 snapshot "$now" "$ctx" spl_wd_s9_snapshot "$id" "$ev" "$pane" "$ctx"
  spl_wd_once "$id" S9 takeover "$now" "$ctx" spl_wd_takeover "$id" S9 "$ev"
}

spl_wd_s9_snapshot() {
  local id="$1" ev="$2" pane="$3" ctx="$4" f="$WD_DIR/$1.s9.pane" r="$SPOOL_ROOT/$1/lifetime/s9.reported" h now rt="" rh=""
  now="$(cat "$ctx/now")"
  h="$(cksum < "$ctx/pane" | cut -d' ' -f1)"
  read -r rt rh 2>/dev/null < "$r" || true
  if [[ "$rh" == "$h" && "$rt" =~ ^[0-9]+$ ]] && (( now - rt < ${WD_NOTE_DEBOUNCE:-300} )); then
    echo "this pane was reported $(( now - rt ))s ago"; return 1
  fi
  if ! timeout -k 1 "$WD_SCRIPT_TIMEOUT" bash "$WD_SITUATIONS/s9.sh" --scrub 2>/dev/null < "$ctx/pane" > "$f.tmp.$$" 6>&- 7>&- 9>&-; then
    rm -f "$f.tmp.$$"; echo "no snapshot"; return 1
  fi
  mv -f "$f.tmp.$$" "$f"
  spl_wd_send orchestrator note "$id" \
    "WATCHDOG (102 S9): $id is stuck: what was typed into its pane never reached the model ($ev). The screen is not a known dialog; nothing was typed into it. Pane snapshot (scrubbed): $f. Box $ROTATE_BOX, pane ${pane:-none}. A takeover follows." || return 1
  mkdir -p "${r%/*}" 2>/dev/null && printf '%s %s\n' "$now" "$h" > "$r" 2>/dev/null
  return 0
}

# S9's POKE lines: an unread inbox file nobody poked is poked ONCE (102 8.1;
# the poke is what starts S9's window). <WD_DIR>/<id>.s9.poked keeps the
# files poked, pruned to those still in the inbox. A poke recorded in
# <id>/lifetime/input.log less than 60 s ago (by any sender) means no poke
# now. Prints what was done.
spl_wd_s9_pokes() {
  local id="$1" now="$2" ctx="$3" f="$WD_DIR/$1.s9.poked" new why x t
  grep -q '^POKE ' "$ctx/out.s9" 2>/dev/null || return 0
  touch "$f"
  while read -r x; do
    if [[ -e "$SPOOL_ROOT/$id/inbox/$x" ]]; then echo "$x"; fi
  done < "$f" > "$f.tmp.$$"
  mv -f "$f.tmp.$$" "$f"
  new="$(awk '$1 == "POKE" && $2 != "" { print $2 }' "$ctx/out.s9" | grep -vxF -f "$f" || true)"
  [[ -n "$new" ]] || return 0
  t="$(tail -n 1 "$SPOOL_ROOT/$id/lifetime/input.log" 2>/dev/null | cut -d' ' -f1)"
  t="$(date -u -d "${t:-x}" +%s 2>/dev/null || true)"
  if [[ "$t" =~ ^[0-9]+$ ]] && (( now - t < 60 )); then echo "a poke was recorded $(( now - t ))s ago: none now"; return 0; fi
  why="$(spl_wd_gate "$id" "$now" "$ctx")"
  if [[ -n "$why" ]]; then echo "would poke an unpoked inbox file ($why)"; return 0; fi
  spl_wd_ring "$id"
  echo "$new" >> "$f"
  echo "poked once: an unread inbox file nobody poked"
}

# S4: Escape once; still in the call 60 s later: takeover.
spl_wd_s4() {
  local id="$1" ev="$2" pane="$3" now="$4" ctx="$5" t
  t="$(cat "$WD_DIR/$id.ep.S4.esc" 2>/dev/null || true)"
  if [[ "$t" =~ ^[0-9]+$ ]] && (( now - t >= 60 )); then
    spl_wd_once "$id" S4 takeover "$now" "$ctx" spl_wd_takeover "$id" S4 "$ev"
  else
    spl_wd_once "$id" S4 esc "$now" "$ctx" spl_wd_key "$pane" Escape
  fi
}

# S5: the hook warned at WD_LOOP_N repeats; WD_LOOP_N more: Escape and a note
# to the peers; WD_LOOP_N more again: takeover. Repeats are counted per call
# (<WD_DIR>/<id>.ep.S5.n: "<count> <last call ts>").
spl_wd_s5() {
  local id="$1" ev="$2" pane="$3" now="$4" ctx="$5" f n last sig res cnt=0 lts="" new
  f="$WD_DIR/$id.ep.S5.n"
  n="$(grep -oE 'n=[0-9]+' <<<"$ev" | sed -n 1p)"; n="${n#n=}"
  last="$(grep -oE 'last=[^ ]+' <<<"$ev" | sed -n 1p)"; last="${last#last=}"
  sig="$(grep -oE 'sig=[^ ]+' <<<"$ev" | sed -n 1p)"; sig="${sig#sig=}"
  res="$(grep -oE 'res=[^ ]+' <<<"$ev" | sed -n 1p)"; res="${res#res=}"
  if [[ -f "$f" ]]; then read -r cnt lts < "$f" || true; fi
  if [[ -z "$lts" ]]; then cnt="${n:-0}"
  elif [[ "$last" != "$lts" ]]; then
    new="$(jq --arg s "$sig" --arg r "$res" --arg t "$lts" \
      '[(.calls // [])[] | select(.sig == $s and .res == $r and .ts > $t)] | length' "$ctx/heartbeat" 2>/dev/null || echo 1)"
    cnt=$(( cnt + ${new:-1} ))
  fi
  echo "$cnt $last" > "$f"
  if (( cnt >= 3 * WD_LOOP_N )); then
    spl_wd_once "$id" S5 takeover "$now" "$ctx" spl_wd_takeover "$id" S5 "$ev"
  elif (( cnt >= 2 * WD_LOOP_N )); then
    spl_wd_once "$id" S5 esc "$now" "$ctx" spl_wd_s5_esc "$id" "$pane" "$cnt"
  else
    echo "the hook warned ($cnt repeats)"
  fi
}

spl_wd_s5_esc() {
  spl_wd_key "$2" Escape &&
    spl_wd_send peers note "$1" "WATCHDOG (093 S5): $1 repeated the same call with the same result $3 times; Escape was sent once."
}

# S7 modal=2, "Make auto mode your default permission mode?". The owner allows
# bypassPermissions only (t1 4a1966d8): "The watchdog should change all of the
# settings to this most permissive mode, kill that non-starting orchestrator,
# and start a new one with the most permissive mode and dangerous skip
# permissions on." So: (1) the agent user's settings.json gets bypass back,
# (2) a takeover (spawn-claude.sh: --dangerously-skip-permissions), and only
# when the takeover is refused, or the dialog outlives it by WD_S7_FALLBACK s
# (300), (3) the answer "No, keep bypass permissions".
spl_wd_s7_offer() {
  local id="$1" ev="$2" pane="$3" now="$4" ctx="$5" f out t
  spl_wd_once "$id" S7 settings "$now" "$ctx" spl_wd_s7_settings "$(spl_wd_user "$ctx")" "$now"
  f="$WD_DIR/$id.ep.S7.takeover"
  if [[ ! -e "$f" ]]; then
    out="$(spl_wd_once "$id" S7 takeover "$now" "$ctx" spl_wd_takeover "$id" S7 "$ev")"
    echo "$out"
    [[ "$out" == takeover || "$out" == would* ]] && return 0
  else
    t="$(cat "$f" 2>/dev/null || echo "$now")"
    if (( now - t < ${WD_S7_FALLBACK:-300} )); then echo "takeover started $(( now - t ))s ago"; return 0; fi
  fi
  # held out bars takeovers, not the answer that keeps bypass
  WD_GATE_NO_HELDOUT=1 spl_wd_once "$id" S7 no "$now" "$ctx" spl_wd_s7_no "$id" "$pane"
}

# permissions.defaultMode = bypassPermissions and skipDangerousModePermission-
# Prompt = true in <user>'s ~/.claude/settings.json (other keys kept), written
# as that user, the old file kept as settings.json.bak-wd-<epoch>.
# WD_SETTINGS_HOME replaces the home (tests: no sudo).
spl_wd_s7_settings() {
  local user="$1" now="$2" home f
  local -a as=()
  [[ "$user" == unknown || -z "$user" ]] && user="${SPOOL_AGENT_USER:-$(id -un)}"
  home="${WD_SETTINGS_HOME:-$(getent passwd "$user" | cut -d: -f6)}"
  [[ -n "$home" && -d "$home" ]] || { echo "no home for $user"; return 1; }
  f="$home/.claude/settings.json"
  if jq -e '.permissions.defaultMode == "bypassPermissions" and .skipDangerousModePermissionPrompt == true' "$f" >/dev/null 2>&1; then return 0; fi
  [[ -z "${WD_SETTINGS_HOME:-}" && "$user" != "$(id -un)" ]] && as=(sudo -n -u "$user")
  # shellcheck disable=SC2016 # expanded by the inner bash
  "${as[@]}" bash -c 'f="$1"; mkdir -p "${f%/*}" || exit 1
    if [ -f "$f" ]; then cp -p "$f" "$f.bak-wd-$2" || exit 1; fi
    { if [ -s "$f" ]; then cat "$f"; else echo "{}"; fi; } |
      jq ".permissions.defaultMode = \"bypassPermissions\" | .skipDangerousModePermissionPrompt = true" > "$f.tmp.$$" &&
      mv -f "$f.tmp.$$" "$f"' _ "$f" "$now" || { echo "settings not written: $f"; return 1; }
  spl_wd_log "S7 SETTINGS $user $f: defaultMode=bypassPermissions skipDangerousModePermissionPrompt=true"
  return 0
}

# The fallback: "No, keep bypass permissions". Never Escape, never Yes: Down
# while s7.sh reads the cursor on Yes, then Enter only once it reads the
# cursor on No, from a fresh capture each time.
spl_wd_s7_no() {
  local id="$1" pane="$2" cur _
  for _ in 1 2 3; do
    cur="$(spl_wd_s7_cursor "$id" "$pane")"
    case "$cur" in
      no) spl_wd_key "$pane" Enter; return ;;
      yes) spl_wd_key "$pane" Down || return 1; sleep "${WD_KEY_WAIT:-0.5}" ;;
      *) echo "cursor ${cur:-gone}, no key"; return 1 ;;
    esac
  done
  echo "cursor never reached No"
  return 1
}

# yes|no|? from s7.sh on a fresh capture of <pane>; nothing when it is gone.
spl_wd_s7_cursor() {
  local d out
  d="$(mktemp -d)"
  spl_wd_tmux capture-pane -p -t "$2" > "$d/pane" 2>/dev/null || true
  out="$(WD_CTX="$d" timeout -k 1 "$WD_SCRIPT_TIMEOUT" bash "$WD_SITUATIONS/s7.sh" "$1" act "$2" 2>/dev/null 6>&- 7>&- 9>&- || true)"
  rm -rf "$d"
  [[ "$out" =~ ^HIT\ S7\ modal=2\ cursor=([a-z?]+) ]] && echo "${BASH_REMATCH[1]}"
  return 0
}

# ---- the outside world (seams: ROTATE_TMUX, WD_SEND, WD_TAKEOVER_CMD) ---------------

spl_wd_key() {
  [[ -n "$1" ]] || return 1
  spl_wd_tmux send-keys -t "$1" "$2" >/dev/null 2>&1
}

spl_wd_ring() {
  bash "$WD_SEND" --poke-only --from "$WD_FROM" --to "$1" >/dev/null 2>&1 6>&- 7>&- 8>&- 9>&-
  return 0
}

# S6: empty the whole box (C-c: every row, spl_rotate_type's rule), then ring.
# Only on a raw pane tty (spl_rotate_tty_raw): on a cooked one C-c is SIGINT
# to su --pty and ends the seat (c-893 2026-12-08). Then no key, no ring, the
# message stays in the inbox, and 1 with the reason (spl_wd_once retries).
spl_wd_repoke() {
  if ! spl_rotate_tty_raw "$2"; then
    echo "pane ${2:-none} tty is not raw (isig set, or unreadable): no C-c, no ring, the message stays in the inbox"
    return 1
  fi
  spl_wd_key "$2" C-c && spl_wd_ring "$1"
}

# spl_wd_send TO KIND ID BODY: a spool message on task wd-<id>. spool-send.sh
# 1-9 = delivered (only the poke did not ring); 10+ or 2 = not delivered.
# SPL_WD_SEND_RC keeps the rc for a caller that logs the failure.
# KIND alarm (RCA 8c64225e A1.3): sent as a note, never a blocker, so the hub
# files no SPL-2394 issue for it; to the orchestrator it is still an ask
# (--ask blocker: journaled under $SPOOL_ROOT/asks/ and re-raised).
spl_wd_send() {
  local rc=0 kind="$2" ask=()
  if [[ "$kind" == alarm ]]; then kind=note; [[ "$1" == orchestrator ]] && ask=(--ask blocker); fi
  bash "$WD_SEND" --from "$WD_FROM" --to "$1" --kind "$kind" "${ask[@]}" --task "wd-$3" --body "$4" >/dev/null 2>&1 6>&- 7>&- 8>&- 9>&- || rc=$?
  SPL_WD_SEND_RC=$rc
  (( rc < 10 && rc != 2 ))
}

# Who gets a dead-key blocker (spec 110 2.5): the dispatch lease holder
# (<LEASE_DIR>/lease "<ID>[@<box>] <epoch>"), else the orchestrator.
spl_wd_dispatcher() {
  local h=""
  { read -r h _ < "$LEASE_DIR/lease"; } 2>/dev/null || true
  if [[ "$h" =~ ^[A-Za-z0-9][A-Za-z0-9-]*(@[a-z0-9][a-z0-9-]*)?$ && "${h%@*}" != none ]]; then echo "$h"; else echo orchestrator; fi
}

spl_wd_harness() { awk -F'\t' -v i="$1" '$1 == i {k = $2} END {print (k == "" ? "unknown" : k)}' "$SPOOL_ROOT/registry.tsv" 2>/dev/null || echo unknown; }
spl_wd_user() { local u; u="$(cat "$1/user" 2>/dev/null || true)"; echo "${u:-unknown}"; }

# A takeover is the one restart path, do_spl_agent_restart (spec 102 4.1,
# T008), started detached; WD_TAKEOVER_CMD replaces it. CAUSE is the code,
# `rebirth` for an S3 hit that carries the rebirth marker. ONE counter (6.1):
# the restarts of the last hour in <id>/lifetime/restarts, written by the
# restart; at RESTART_MAX_PER_HOUR the id is held out (no expiry) and the
# orchestrator gets ONE blocker naming the verdicts.
spl_wd_takeover() {
  local id="$1" code="$2" ev="$3" now n cause
  if [[ -e "$WD_DIR/held" && ! -e "$WD_DIR/fenced" ]]; then echo "held: the hub answers but acks no beat; this box starts nothing (SPL-2529)"; return 1; fi
  if spl_wd_box_fenced; then echo "fenced: this box starts nothing (spec 102 10.2)"; return 1; fi
  now="$(spl_lease_now)"
  if spl_wd_paused_refuse "$id" "$code" "$now"; then return 1; fi
  if [[ "$code" != reboot ]]; then
    local wb; wb="$(spl_wd_boot_pending "$id" "$now")"
    if [[ -n "$wb" ]]; then echo "$wb"; return 1; fi
  fi
  n="$(spl_wd_restarts_n "$id" "$now")"
  if (( n >= RESTART_MAX_PER_HOUR )); then
    spl_wd_hold_out "$id" "$now" "$n restarts in the last hour, then $code again ($ev)"
    spl_wd_send orchestrator alarm "$id" "WATCHDOG (102 6.1): $id was restarted $n times in the last hour and hit $code again ($ev); it is held out of the watchdog until the admin clears $SPOOL_ROOT/$id/lifetime/heldout. Recent verdicts: $(grep " $id HIT " "$WD_LOG" 2>/dev/null | tail -n 2 | cut -c1-200 | tr '\n' ';')" || true
    echo "held out: $n restarts in the last hour"
    return 1
  fi
  if [[ -z "${WD_TAKEOVER_CMD:-}" ]] && ! declare -F do_spl_agent_restart >/dev/null; then
    if [[ ! -e "$WD_DIR/$id.ep.$code.want" ]]; then
      echo "$now" > "$WD_DIR/$id.ep.$code.want"
      spl_wd_log "WANT-RESTART $id $code $ev (do_spl_agent_restart is not on this tree yet)"
    fi
    echo "do_spl_agent_restart is not on this tree yet"
    return 1
  fi
  cause="$code"
  [[ "$code" == S3 && "$ev" == rebirth:* ]] && cause=rebirth
  spl_wd_log "TAKEOVER $id $code $ev (do_spl_agent_restart CAUSE=$cause)"
  # shellcheck disable=SC2086 # a command line, split on purpose
  ( ID="$id" CAUSE="$cause" REASON="$code" WD_EVIDENCE="$ev" setsid ${WD_TAKEOVER_CMD:-$ROTATE_RUN -a do_spl_agent_restart} \
      >> "$WD_DIR/restart.$id.out" 2>&1 < /dev/null 6>&- 7>&- 8>&- 9>&- & )
  return 0
}

# spl_wd_paused_refuse ID CODE NOW: rc 0 (and why, on stdout) when ID's
# discussion is paused: no restart of any cause, the pause's
# do_spl_paused_seats_free closes the lane (spec 179 5.2 row 6, SPL-7358:
# c-693 2026-12-04 08:32Z S3 and c-752 20:22Z S9 were restarted on a
# paused topic). Logged once per id and code. The hub silent: rc 1, the
# restart runs as before (the same fail-open as the rotation's check).
spl_wd_paused_refuse() {
  local id="$1" code="$2" now="$3" why f
  declare -F spl_wwl_paused >/dev/null ||
    source "$(dirname "${BASH_SOURCE[0]}")/spl-work-window-lanes.func.sh" || return 1
  why="$(spl_wwl_paused "$id")" || return 1
  f="$WD_DIR/$id.ep.$code.paused"
  [[ -e "$f" ]] || { echo "$now" > "$f"; spl_wd_log "PAUSED-NO-RESTART $id $code: $why; the pause (do_spl_paused_seats_free) closes it"; }
  echo "paused: $why: not restarted, the pause closes it (spec 179)"
  return 0
}

# spl_wd_boot_pending ID NOW: why a takeover of <id> waits for the boot
# pass; nothing when it may run. Before the pass has handled the CURRENT boot
# (boot.seen = btime) or <id> (boot.d/<id> = btime) no restart but its own
# runs: the tmux server is not up yet, and the restart's failed spawn still
# counted in lifetime/restarts (sat drill 7, 2026-10-09, n=1: c-001..c-003's
# S3 failed 3 times before the pass, its restarts read "REBORN #2"). Nothing
# was started, so nothing is counted; the next tick asks again. Waits at most
# WD_BOOT_S3_WAIT s (3600) after the boot; WD_BOOT=0: no wait.
spl_wd_boot_pending() {
  local id="$1" now="$2" bt seen
  [[ "${WD_BOOT:-1}" != 0 ]] || return 0
  bt="$(spl_wd_boot_time)"
  [[ "$bt" =~ ^[0-9]+$ ]] && (( now >= bt && now - bt < ${WD_BOOT_S3_WAIT:-3600} )) || return 0
  seen="$(cat "$WD_DIR/boot.seen" 2>/dev/null || true)"
  if [[ "$seen" =~ ^[0-9]+$ ]] && (( bt - seen <= 60 && seen - bt <= 60 )); then return 0; fi
  [[ "$(cat "$WD_DIR/boot.d/$id" 2>/dev/null || true)" == "$bt" ]] && return 0
  echo "waits for the boot pass of $(date -u -d "@$bt" +%FT%TZ) (not counted; retried next tick)"
}

# spl_wd_restarts_n ID NOW: the restarts of <id> in the rolling hour, from the
# ONE counter <id>/lifetime/restarts ("<epoch> <cause>" per restart, written
# by do_spl_agent_restart); older lines are pruned. A restart the box caused
# (cause reboot or box-down, or a third field box-event: the S3 restart of a
# lane the fence TERMed, SPL-4359) is kept in the file but not counted: the
# agent did nothing wrong (one box 2026-10-30, one DNS outage held c-423 out).
spl_wd_restarts_n() {
  local f="$SPOOL_ROOT/$1/lifetime/restarts"
  [[ -f "$f" ]] || { echo 0; return 0; }
  awk -v n="$2" '$1 + 3600 > n' "$f" > "$f.tmp.$$" 2>/dev/null && mv -f "$f.tmp.$$" "$f" 2>/dev/null || true
  awk -v n="$2" '$1 + 3600 > n && $2 != "reboot" && $2 != "box-down" && $3 != "box-event"' "$f" 2>/dev/null | grep -c . || true
}

# spl_wd_hold_out ID NOW WHY: the hold of 6.1, <id>/lifetime/heldout. It does
# not expire (the admin clears it). <WD_DIR>/<id>.heldout too: the reaper
# reads that one.
spl_wd_hold_out() {
  local d="$SPOOL_ROOT/$1/lifetime"
  mkdir -p "$d" 2>/dev/null || true
  printf '%s %s\n' "$(date -u -d "@$2" +%FT%TZ)" "$3" > "$d/heldout" 2>/dev/null || true
  echo "$2" > "$WD_DIR/$1.heldout" 2>/dev/null || true
  spl_wd_log "HELDOUT $1: $3"
  spl_wd_journal_f2 "$1" watchdog
  return 0
}

# spl_wd_journal_f2 ID SOURCE [TASK]: closes the id's try in the tries
# journal (spec 115 section 6, F2 stuck) with one `fail:F2` row, the format
# spawn-window.sh writes (`task_id kind vendor id start_epoch outcome
# source`), under the same flock on $SPOOL_ROOT/dispatch/attempts.tsv.
# task_id, kind, vendor and start are copied from the id's last row there or
# in <id>/attempts.tsv (do_spl_lane_mix_journal reads both); no row: TASK
# (else "-"), kind "-", the vendor of the id's letter, now. A last row that
# already failed is left alone. Callers: the hold of 6.1 (source watchdog)
# and do_spl_lane_restart's split refusal (source lane-restart); one takeover
# and an S2 verdict never get here. A journal that cannot be written is one
# wd.log line, never a changed result.
spl_wd_journal_f2() {
  local id="$1" src="$2" f="$SPOOL_ROOT/dispatch/attempts.tsv" row t k v s o
  row="$(cat "$f" "$SPOOL_ROOT/$id/attempts.tsv" 2>/dev/null | awk -F'\t' -v i="$id" 'NF >= 6 && $4 == i {r = $1 "\t" $2 "\t" $3 "\t" $5 "\t" $6} END {print r}' || true)"
  IFS=$'\t' read -r t k v s o <<<"$row" || true
  [[ "$o" != fail:* ]] || return 0
  if [[ -z "$row" ]]; then
    t="${3:--}" k=- s="$(spl_lease_now)"
    case "${id:0:2}" in c-) v=claude ;; g-) v=grok ;; a-) v=agy ;; q-) v=qwen ;; m-) v=mistral ;; *) v=- ;; esac
  fi
  { mkdir -p "${f%/*}" && (
      flock -w 10 9 || exit 1
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$t" "$k" "$v" "$id" "$s" fail:F2 "$src" >&9
    ) 9>>"$f"; } 2>/dev/null || { spl_wd_log "WARN $id: no fail:F2 row in $f"; } 2>/dev/null || true
  return 0
}

# ---- the box beat and the fence (spec 102 10.2, T017) ---------------------------
# Every tick beats the hub (`spool box-beat put --pid <loop pid>`, rdb 0147);
# its answer is the ack, kept in <WD_DIR>/beat.ack (epoch) and beat.down_min
# (the hub's box_down_min). No ack for box_down_min -> FENCED: <WD_DIR>/fenced
# exists, spl_wd_takeover starts nothing, every LANE of this box is TERMed
# once after its wip push (the seats keep running) and the orchestrator gets
# ONE note. The next ack lifts it. A box with no hub (no fleet in lease.conf)
# or WD_BEAT=0 never beats and is never fenced. Seams: WD_BEAT_CMD (the hub
# call: `<cmd> put --pid <pid>`), WD_WIP_CMD (the wip push), WD_KILL_CMD,
# WD_HUB_PROBE_CMD (the liveness probe).
# HELD, not fenced (SPL-2529): when the fence is due but the hub answers its
# liveness probe (spl_wd_hub_reachable), this box has its network; the hub's
# beat path (its DB) is what fails, and then every box would fence. Sat
# 2026-10-18 07:00-07:11Z, a planned prd DB apply: /version 200, every beat
# timed out, the fence TERMed ~25 lanes and the watchdog restarted them all.
# A held box (<WD_DIR>/held) starts nothing and TERMs no lane; the next ack
# lifts it; the probe failing as well fences as before.
# One WD_DIR, up to three instances (SPL-2599): every change of the fence
# state runs under <WD_DIR>/fence.lock (spl_wd_fence_locked), and the fence
# pass re-checks there, before `fenced` and before each lane, that the box is
# still fenced and the fence still due. Sat 2026-10-18 07:11Z without it:
# instances 3 and 2 unfenced, a third instance mid pass re-fenced 11 lanes,
# and every UNFENCED wip retry ran twice, once per instance.

# spl_wd_fence NOW TICK: the tick's one call (after its agents are listed).
spl_wd_fence() {
  local now="$1" tick="$2" id pid _pane
  spl_wd_beat "$now"
  if ! spl_wd_fence_due "$now"; then
    [[ -e "$WD_DIR/fenced" || -e "$WD_DIR/held" ]] && spl_wd_unfence "$now"
    return 0
  fi
  if [[ ! -e "$WD_DIR/fenced" ]] && spl_wd_hub_reachable; then
    if ( set -C; echo "$now" > "$WD_DIR/held" ) 2>/dev/null; then
      spl_wd_log "HELD${WD_INST:+ instance $WD_INST}: no beat ack for $(( now - $(spl_wd_beat_ack) ))s (box_down_min $(spl_wd_down_min)), but the hub answers its liveness probe: its beat path fails, not this box's network; this box starts nothing and TERMs no lane"
    fi
    return 0
  fi
  local new
  new="$(spl_wd_fence_locked spl_wd_fence_start "$now")" || return 0
  [[ "$new" == new && "${DRY_RUN:-1}" == 0 ]] && spl_wd_fence_notice "$now"
  local -a jp=()
  local rc
  while IFS=$'\t' read -r id pid _pane; do
    spl_wd_fence_is_seat "$id" && continue
    rc=0; spl_wd_fence_locked spl_wd_fence_claim "$now" "$id" || rc=$?
    (( rc == 2 )) && break
    (( rc == 0 )) || continue
    spl_wd_fence_lane "$id" "$(spl_wd_fence_pid "$id" "$pid" "$tick")" "$now" &
    jp+=("$!")
  done < "$tick/agents"
  if (( ${#jp[@]} )); then wait "${jp[@]}" 2>/dev/null || true; fi
  return 0
}

# spl_wd_fence_notice NOW: the FENCED note to the orchestrator. An
# orchestrator on another box is reached through the hub relay, which is as
# dead as the beat when the uplink is gone (one box 2026-10-26 02:58-06:51Z:
# 8 lanes TERMed, no note anywhere, SPL-3774). Not delivered -> logged, and
# the body appended to <WD_DIR>/fence.notice.pending for spl_wd_unfence_notice.
spl_wd_fence_notice() {
  local body
  body="FENCED (spec 102 10.2): box ${WD_BOX:-?} has had no beat ack from the hub for box_down_min ($(spl_wd_down_min) min). It starts nothing and TERMs its lanes after their wip push; seats keep running. It lifts at the next ack."
  spl_wd_send orchestrator note "fence-${WD_BOX:-box}" "$body" && return 0
  spl_wd_log "FENCED: the note to the orchestrator was not delivered (spool-send rc=${SPL_WD_SEND_RC:-?}); kept in fence.notice.pending for UNFENCED"
  printf '%s %s\n' "$(date -u -d "@$1" +%FT%TZ)" "$body" >> "$WD_DIR/fence.notice.pending" 2>/dev/null ||
    spl_wd_log "FENCED: fence.notice.pending could not be written"
  return 0
}

# spl_wd_unfence_notice NOW FENCE_AT LANES: only when a FENCED note was not
# delivered (fence.notice.pending): ONE note to the orchestrator with the
# fence's duration, the lanes it TERMed, the last dial error class and the
# held text. The file is removed only when this note is delivered.
spl_wd_unfence_notice() {
  local f="$WD_DIR/fence.notice.pending" now="$1" at="$2" dur="unknown" body
  [[ -s "$f" ]] || return 0
  [[ "$at" =~ ^[0-9]+$ ]] && (( at > 0 )) && dur="$(( now - at )) s, $(date -u -d "@$at" +%FT%TZ) to $(date -u -d "@$now" +%FT%TZ)"
  body="UNFENCED (spec 102 10.2): box ${WD_BOX:-?} was fenced $dur; lanes TERMed: ${3:-none}; last dial error: $(spl_wd_dial_class "${at:-0}"). The FENCED note was not delivered then: $(tr '\n' ' ' < "$f")"
  if spl_wd_send orchestrator note "fence-${WD_BOX:-box}" "$body"; then
    rm -f "$f"; spl_wd_log "UNFENCED: the held FENCED note was sent to the orchestrator"; return 0
  fi
  spl_wd_log "UNFENCED: the held FENCED note was not delivered either (spool-send rc=${SPL_WD_SEND_RC:-?}); fence.notice.pending kept"
}

# spl_wd_dial_class SINCE: the class of the newest failed hub dial in
# <LEASE_DIR>/dial.log (spl_fleet_dial_log) stamped at or after the epoch
# SINCE, with its error text: no-resolver (the local resolver refused, :53),
# dns-timeout, dns, tcp, timeout (rc 124) or other; "none logged".
spl_wd_dial_class() {
  local l c since
  since="$(date -u -d "@$1" +%FT%TZ 2>/dev/null)" || since=""
  l="$(awk -v s="$since" '$1 >= s && $3 != "rc=0" { x = $0 } END { print x }' "${LEASE_DIR:-/nonexistent}/dial.log" 2>/dev/null)"
  [[ -n "$l" ]] || { echo "none logged"; return 0; }
  case "${l#* :: }" in
    *:53*refused*) c=no-resolver ;;
    *lookup*timeout*) c=dns-timeout ;;
    *lookup*|*"no such host"*) c=dns ;;
    *"dial tcp"*|*refused*|*reset*|*unreachable*) c=tcp ;;
    *) if [[ "$l" == *" rc=124 "* ]]; then c=timeout; else c=other; fi ;;
  esac
  echo "$c ($(cut -c1-160 <<<"${l#* :: }"))"
}

# spl_wd_fence_locked FN ARGS: FN in a subshell under <WD_DIR>/fence.lock
# (WD_FENCE_LOCK_WAIT s, 10; no lock -> 1). SPL_WD_FENCE_NOLOCK=1 skips the
# lock and the re-checks (the code before SPL-2599: the test's RED control).
spl_wd_fence_locked() {
  [[ "${SPL_WD_FENCE_NOLOCK:-}" == 1 ]] && { "$@"; return; }
  ( flock -w "${WD_FENCE_LOCK_WAIT:-10}" 5 || exit 1; "$@" ) 5>>"$WD_DIR/fence.lock"
}

# spl_wd_fence_still NOW: 0 while the box is fenced and the fence still due
# (an ack another instance got since this pass began lifts it).
spl_wd_fence_still() {
  [[ "${SPL_WD_FENCE_NOLOCK:-}" == 1 ]] && return 0
  [[ -e "$WD_DIR/fenced" ]] && spl_wd_fence_due "$1"
}

# spl_wd_fence_claim NOW ID: 0 when this pass fences the lane, 1 when an
# earlier pass did (fence.term.<id>), 2 when the fence lifted: the pass stops.
spl_wd_fence_claim() {
  spl_wd_fence_still "$1" || return 2
  ( set -C; echo "$1" > "$WD_DIR/fence.term.$2" ) 2>/dev/null || return 1
  return 0
}

# spl_wd_fence_start NOW: under the fence lock. 1 when the fence is no longer
# due (another instance's ack); else `fenced`, and "new" printed (with the
# FENCED line) when this call created it.
spl_wd_fence_start() {
  [[ "${SPL_WD_FENCE_NOLOCK:-}" == 1 ]] || spl_wd_fence_due "$1" || return 1
  ( set -C; echo "$1" > "$WD_DIR/fenced" ) 2>/dev/null || return 0
  spl_wd_log "FENCED${WD_INST:+ instance $WD_INST}: no beat ack for $(( $1 - $(spl_wd_beat_ack) ))s (box_down_min $(spl_wd_down_min)): this box starts nothing and stops its lanes"
  echo new
}

# spl_wd_unfence: the fence lifts, once: the instance that takes the fence
# state under the lock (spl_wd_unfence_take) lifts it, another finds nothing.
# The lanes whose fence wip push failed (fence.wipfail.<id>: origin was as
# unreachable as the hub, a Wi-Fi outage on the PC box 2026-10-16: 8 of 8
# rc=1) get it once more, now that the network is back.
# A lane the fence TERMed that was already done (spl_wd_unfence_done) gets
# lifetime/done, so S3 and do_spl_agent_restart's done check (spec 102 4.3)
# never revive it (SPL-3669: one box 2026-10-26, a lane ACCEPTED and idle
# since 02:49Z, TERMed by the 02:58Z fence, restarted after the unfence).
# Every other lane the fence TERMed gets <WD_DIR>/fence.restart.<id>
# ("<fence epoch> <unfence epoch>", SPL-4359): its S3 restart is the box's
# doing, and do_spl_agent_restart counts it toward neither task_restart_max
# nor the hourly limit (spl_ars_box_event), then removes the marker. A dry
# run writes no marker.
spl_wd_unfence() {
  local took id why at now="${1:-$(date +%s)}"
  local -a jp=() ids=() terms=() tl=()
  took="$(spl_wd_fence_locked spl_wd_unfence_take)" || return 0
  if [[ "$took" == held ]]; then
    spl_wd_log "UNHELD${WD_INST:+ instance $WD_INST}: the hub acked this box's beat again; starts resume"
    return 0
  fi
  mapfile -t tl <<<"$took"
  read -r _ at <<<"${tl[0]}"
  read -r -a ids <<<"${tl[1]:-}"
  read -r -a terms <<<"${tl[2]:-}"
  for id in "${ids[@]}"; do
    ( rc=0; spl_wd_fence_wip "$id" || rc=$?
      spl_wd_log "UNFENCED $id: wip push retried, rc=$rc" ) &
    jp+=("$!")
  done
  if (( ${#jp[@]} )); then wait "${jp[@]}" 2>/dev/null || true; fi
  for id in "${terms[@]}"; do
    why="$(spl_wd_unfence_done "$id" "$at")"
    if [[ -z "$why" ]]; then
      [[ "${DRY_RUN:-1}" != 0 ]] || echo "${at:-0} $now" > "$WD_DIR/fence.restart.$id" 2>/dev/null || true
      continue
    fi
    if [[ "${DRY_RUN:-1}" == 0 ]] && ! { mkdir -p "$SPOOL_ROOT/$id/lifetime" && touch "$SPOOL_ROOT/$id/lifetime/done"; } 2>/dev/null; then
      spl_wd_log "UNFENCED $id: done ($why), but lifetime/done could not be written"; continue
    fi
    spl_wd_log "UNFENCED $id: skipped, done ($why)"
  done
  [[ "${DRY_RUN:-1}" == 0 ]] && spl_wd_unfence_notice "$now" "$at" "${terms[*]}"
  [[ "${SPL_WD_FENCE_NOLOCK:-}" == 1 ]] && rm -f "$WD_DIR/fenced" "$WD_DIR/held" "$WD_DIR"/fence.term.* "$WD_DIR"/fence.wipfail.*
  spl_wd_log "UNFENCED${WD_INST:+ instance $WD_INST}: the hub acked this box's beat again; restarts resume"
}

# spl_wd_unfence_take: under the fence lock. Prints three lines, "fenced
# <fence epoch>", the lanes to retry (fence.wipfail.<id>) and the lanes the
# fence TERMed (fence.term.<id>), or "held", and removes that state; 1 when
# another instance already lifted it.
spl_wd_unfence_take() {
  local f at="" wip="" term=""
  if [[ ! -e "$WD_DIR/fenced" ]]; then
    [[ -e "$WD_DIR/held" || "${SPL_WD_FENCE_NOLOCK:-}" == 1 ]] || return 1
    rm -f "$WD_DIR/held"; echo held; return 0
  fi
  read -r at 2>/dev/null < "$WD_DIR/fenced" || true
  for f in "$WD_DIR"/fence.wipfail.*; do [[ -e "$f" ]] && wip+=" ${f##*/fence.wipfail.}"; done
  for f in "$WD_DIR"/fence.term.*; do [[ -e "$f" ]] && term+=" ${f##*/fence.term.}"; done
  [[ "${SPL_WD_FENCE_NOLOCK:-}" == 1 ]] || rm -f "$WD_DIR/fenced" "$WD_DIR/held" "$WD_DIR"/fence.term.* "$WD_DIR"/fence.wipfail.*
  printf 'fenced %s\n%s\n%s\n' "${at:-0}" "${wip# }" "${term# }"
}

# spl_wd_unfence_done ID FENCE_AT: why the fenced lane ID is done, nothing
# when it is not: retired (spl_ars_retired, the restart's own check), or its
# session had stopped (heartbeat.json state idle, its ts not after FENCE_AT)
# and it holds an ACCEPTED newer than any REJECT (spl_lane_rotate_accepted,
# the lane rotation's check). A lane busy at the fence is restarted as before.
spl_wd_unfence_done() {
  local id="$1" at="$2" st ts e
  declare -F spl_ars_retired >/dev/null || { _spl_wd_deps; source "$SPL_WD_RUN_DIR/spl-agent-restart.func.sh"; }
  declare -F spl_lane_rotate_accepted >/dev/null || { _spl_wd_deps; source "$SPL_WD_RUN_DIR/spl-lane-rotate.func.sh"; }
  if spl_ars_retired "$id"; then echo "retired: registry.retired.tsv, no open registry row"; return 0; fi
  read -r st ts < <(jq -r '[.state // "-", .ts // "-"] | join(" ")' "$SPOOL_ROOT/$id/heartbeat.json" 2>/dev/null) || return 0
  [[ "$st" == idle && "$at" =~ ^[0-9]+$ ]] || return 0
  e="$(date -u -d "$ts" +%s 2>/dev/null)" || return 0
  (( e <= at )) || return 0
  spl_lane_rotate_accepted "$id" || return 0
  echo "stopped $ts, before the fence at $(date -u -d "@$at" +%FT%TZ), and ACCEPTED"
}

# spl_wd_box_fenced: 0 while this box is fenced or held (spl_wd_takeover's
# and the boot path's gate).
spl_wd_box_fenced() { [[ -e "$WD_DIR/fenced" || -e "$WD_DIR/held" ]]; }

# spl_wd_fence_why: why this box starts nothing, printed, rc 0, while it is
# fenced or held; nothing, rc 1, otherwise. The state dir is WD_DIR, else what
# spl_wd_init would set (WD_STATE_DIR, else LEASE_DIR/wd), so a caller that
# never ran spl_wd_init reads the same files: the lane and the orch rotation
# gate on it (SPL-6638: one box's fence, 2026-11-07, rotation started role
# sessions at 06:15Z and 06:26Z on the fenced box). Spec 102 10.2: a fenced
# box starts nothing, role seats included.
spl_wd_fence_why() {
  local d="${WD_DIR:-${WD_STATE_DIR:-${LEASE_DIR:-${SPOOL_ROOT:-}/dispatch}/wd}}" at=""
  if [[ -e "$d/fenced" ]]; then
    read -r at 2>/dev/null < "$d/fenced" || true
    [[ "$at" =~ ^[0-9]+$ ]] && at=" since $(date -u -d "@$at" +%FT%TZ)" || at=""
    echo "fenced${at}: no beat ack from the hub, this box starts nothing (spec 102 10.2)"; return 0
  fi
  [[ -e "$d/held" ]] || return 1
  echo "held: the hub answers but acks no beat, this box starts nothing (SPL-2529)"
}

# spl_wd_fence_listed NOW: the lanes the last fence TERMed that are still due
# their restart: a <WD_DIR>/fence.restart.<id> written at UNFENCED no older
# than WD_FENCE_RESTART_TTL (3600) s, the window spl_ars_box_event reads.
# spl_wd_agents lists them, so S3 judges a lane whose window closed with the
# TERM (SPL-6638: c-939 at one box's fence of 2026-11-07, no window and no
# process, so never judged: no restart while 19 others got theirs). The
# restart removes the marker when it is DONE OK.
spl_wd_fence_listed() {
  local now="$1" f at un
  [[ "$now" =~ ^[0-9]+$ ]] || return 0
  for f in "$WD_DIR"/fence.restart.*; do
    [[ -f "$f" ]] || continue
    at="" un=""; read -r at un 2>/dev/null < "$f" || true
    [[ "$un" =~ ^[0-9]+$ ]] && (( now >= un && now - un < ${WD_FENCE_RESTART_TTL:-3600} )) || continue
    echo "${f##*/fence.restart.}"
  done | grep -xE '[acgqm]-[0-9]{3}' || true
}

# spl_wd_hub_reachable: 0 when the hub answers its liveness probe within
# WD_HUB_PROBE_TIMEOUT (5) s: WD_HUB_PROBE_CMD, else GET <SPL_HUB_URL>/version
# (the hub's own answer; it needs no DB). No hub URL -> 1 (fence as before).
spl_wd_hub_reachable() {
  if [[ -n "${WD_HUB_PROBE_CMD:-}" ]]; then
    timeout -k 1 "${WD_HUB_PROBE_TIMEOUT:-5}" "$WD_HUB_PROBE_CMD" >/dev/null 2>&1 < /dev/null 6>&- 7>&- 8>&- 9>&-
    return
  fi
  [[ -n "${SPL_HUB_URL:-}" ]] || return 1
  curl -fsS -o /dev/null --max-time "${WD_HUB_PROBE_TIMEOUT:-5}" "${SPL_HUB_URL%/}/version" < /dev/null 6>&- 7>&- 8>&- 9>&- 2>/dev/null
}

# spl_wd_fence_wip ID: the lane's wip push, bounded by WD_FENCE_WIP_TIMEOUT
# (origin may be as far away as the hub); its rc.
spl_wd_fence_wip() {
  # shellcheck disable=SC2086 # a command line, split on purpose
  ID="$1" DRY_RUN=0 timeout -k 5 "${WD_FENCE_WIP_TIMEOUT:-60}" ${WD_WIP_CMD:-$ROTATE_RUN -a do_spl_lane_wip_push} \
    >> "$WD_DIR/fence.$1.out" 2>&1 < /dev/null 6>&- 7>&- 8>&- 9>&-
}

# spl_wd_fence_lane ID PID NOW: the wip push (a failure is kept for the retry
# at UNFENCED), then TERM, checked WD_FENCE_TERM_WAIT (10) s later; a fence
# lifted during the push TERMs nothing. DRY_RUN=1 only logs.
spl_wd_fence_lane() {
  local id="$1" pid="$2" rc=0 i
  if [[ "${DRY_RUN:-1}" != 0 ]]; then
    spl_wd_log "FENCE-DRY $id: would push its wip ref, then TERM pid $pid"; return 0
  fi
  spl_wd_fence_wip "$id" || rc=$?
  if ! spl_wd_fence_still "$3"; then
    spl_wd_log "FENCE $id: wip push rc=$rc; the fence lifted meanwhile, no TERM"; return 0
  fi
  (( rc == 0 )) || echo "$rc" > "$WD_DIR/fence.wipfail.$id"
  if [[ ! "$pid" =~ ^[0-9]+$ ]]; then
    spl_wd_log "FENCE $id: wip push rc=$rc; no agent process to TERM"; return 0
  fi
  spl_wd_fence_kill "$pid"
  spl_wd_log "FENCE $id: wip push rc=$rc, TERM pid $pid"
  for (( i = 0; i < ${WD_FENCE_TERM_WAIT:-10} * 5; i++ )); do
    spl_wd_pid_alive "$pid" || return 0
    sleep 0.2
  done
  spl_wd_pid_alive "$pid" && spl_wd_log "FENCE $id: pid $pid still alive after TERM"
  return 0
}

# spl_wd_fence_kill PID: TERM it; refused (EPERM: the watchdog runs as the
# box user, an agent as SPOOL_AGENT_USER) -> as the pid's owner through the
# owner hop (proc-owner.inc.sh). Without that hop every fence TERM of
# 2026-10-15 (sat) and 2026-10-16 (PC) was refused and logged as sent.
spl_wd_fence_kill() {
  ${WD_KILL_CMD:-kill} -TERM "$1" 2>/dev/null && return 0
  [[ -z "${WD_KILL_CMD:-}" ]] && declare -F spool_proc_as_owner >/dev/null &&
    spool_proc_as_owner "${LEASE_PROC_ROOT:-/proc}" "$1" kill -TERM "$1"
  return 0
}

# spl_wd_pid_alive PID: 0 while it runs (a zombie has stopped). ps, not
# kill -0: that is refused for another user's live pid.
spl_wd_pid_alive() {
  local s
  s="$(ps -o stat= -p "$1" 2>/dev/null)" || return 1
  [[ -n "$s" && "$s" != Z* ]]
}

# spl_wd_fence_pid ID PID TICK: the pid the fence may TERM, "-" for none:
# the row's pid when its comm is the agent CLI (vibe for an m- lane, else
# claude/grok/agy/qwen/vibe), else that CLI below it (a wrapper row), else
# none. A node/bun fallback row is a child or a stranger: one box's fences
# 2026-10-11, m-834's TERM hit an npx node, m-874's a dev server, both agents
# ran on; sat 2026-10-15, c-973's row was an orphan `node serve.mjs`.
spl_wd_fence_pid() {
  local id="$1" pid="$2" tick="$3" re='^(claude|grok|agy|qwen|vibe)$'
  [[ "$id" == m-* ]] && re='^vibe$'
  if [[ "$pid" =~ ^[0-9]+$ ]]; then
    pid="$(awk -v p="$pid" -v re="$re" '
      { pp[$1] = $2; c[$1] = $4; if ($4 ~ re) cli[++n] = $1 }
      END { if (c[p] ~ re) { print p; exit }
            for (i = 1; i <= n; i++) { q = pp[cli[i]]
              for (k = 0; k < 16 && q > 1; k++) { if (q == p) { print cli[i]; exit }; q = pp[q] } } }' \
      "$tick/ps" 2>/dev/null)"
  fi
  echo "${pid:--}"
}

# A seat never moves (10.2): ids 001..004, a peer seat, an expected seat, a
# standing seat (spl_wd_standing_seat).
spl_wd_fence_is_seat() {
  spl_wd_standing_seat "$1" && return 0
  if declare -F spl_ars_is_seat >/dev/null; then spl_ars_is_seat "$1"; return; fi
  [[ "$1" =~ -00[1-4]$ ]]
}

# spl_wd_standing_seat ID: 0 when ID is a standing seat spawned as a lane id
# (a topic or workspace seat): spl_lane_standing, the one rule of
# spl_seat_standing (SPL-5577): lifetime/standing, the brief's standing
# markers, or its own heading opening "# Seat brief". One box 2026-11-11
# 05:04Z: the fence TERMed 5 such seats as lanes (SPL-5326).
spl_wd_standing_seat() {
  declare -F spl_lane_standing >/dev/null || { _spl_wd_deps; source "$SPL_WD_RUN_DIR/spl-lane-rotate.func.sh"; }
  spl_lane_standing "$1"
}

# spl_wd_beat NOW: one beat, bounded by WD_BEAT_TIMEOUT (10 s). An answer
# with "ok": true is the ack. The first beat of a box with no ack yet starts
# the clock (a box that never reached the hub is fenced box_down_min later).
# Every beat appends BEAT <inst> tick= sent= ack=<time|none> ms= to beat.log;
# a beat with no ack adds why (SPL-4017): rc= the call's exit code, err= its
# first stderr line and ip= the address it dialled (spl_wd_beat_err). One
# box 2026-10-28 06:50-07:19Z: 30 min of 40 ms fails, fenced, 9 lanes TERMed,
# and wd.log said only "no answer".
spl_wd_beat() {
  local now="$1" out dm t0 t1 ack=none rc=0 ef="$WD_DIR/beat.err.$$" why=""
  spl_wd_beat_on || return 0
  [[ -w "$WD_DIR" ]] || ef=""
  t0="${EPOCHREALTIME/,/.}"
  out="$(spl_wd_beat_call 2>"${ef:-/dev/null}")" || { rc=$?; out=""; }
  t1="${EPOCHREALTIME/,/.}"
  if jq -e '.ok == true' >/dev/null 2>&1 <<<"$out"; then ack="$(spl_wd_iso "$t1")"; else why="$(spl_wd_beat_err "$rc" "$ef")"; fi
  [[ -z "$ef" ]] || rm -f "$ef"
  spl_wd_beat_log "BEAT ${WD_INST:--} tick=$(spl_wd_iso "$now") sent=$(spl_wd_iso "$t0") ack=$ack ms=$(( (${t1/./} - ${t0/./}) / 1000 ))${why:+ $why}"
  if [[ "$ack" != none ]]; then
    echo "$now" > "$WD_DIR/beat.ack.$$" && mv -f "$WD_DIR/beat.ack.$$" "$WD_DIR/beat.ack"
    dm="$(jq -r '.box_down_min // empty' 2>/dev/null <<<"$out")"
    if [[ "$dm" =~ ^[0-9]+$ ]] && (( dm >= 1 )); then
      echo "$dm" > "$WD_DIR/beat.down_min.$$" && mv -f "$WD_DIR/beat.down_min.$$" "$WD_DIR/beat.down_min"
    fi
  else
    spl_wd_log "BEAT${WD_INST:+ instance $WD_INST}: no ack from the hub ($(head -c 160 <<<"${out:-no answer}" | tr '\n' ' ')) $why"
    [[ -s "$WD_DIR/beat.ack" ]] || echo "$now" > "$WD_DIR/beat.ack"
  fi
  return 0
}

# spl_wd_beat_err RC ERRFILE: "rc=<n> err=<first stderr line> [ip=<addr>]".
# err is one line cut to 160 bytes, a Bearer/Basic credential and an
# Authorization, token, key, secret or password value masked (***). ip is
# the address of Go's "dial tcp <addr>:<port>" (the spool binary's connect
# error), so a failed IPv6 connect shows as one; a timeout (rc 124) has no
# stderr, so err=- and no ip.
spl_wd_beat_err() {
  local e ip=""
  e="$(head -n 1 "$2" 2>/dev/null | tr -d '\r' | sed -E \
    -e 's/(Bearer|Basic)[[:space:]]+[^[:space:]"]+/\1 ***/Ig' \
    -e 's/(Authorization"?[:=][[:space:]]*"?)[^*[:space:]"][^[:space:]"]*/\1***/Ig' \
    -e 's/((token|key|secret|password)"?[=:][[:space:]]*"?)[^*[:space:]"&,]+/\1***/Ig')"
  [[ "$e" =~ dial\ tcp[46]?\ \[?([0-9A-Fa-f:.]*[0-9A-Fa-f])\]?:[0-9]+ ]] && ip=" ip=${BASH_REMATCH[1]}"
  e="$(head -c 160 <<<"$e")"
  echo "rc=$1 err=${e:--}$ip"
}

# On when the beat has a hub: WD_BEAT_CMD, or the lane map's hub (lease.conf
# fleet), read once per loop and retried every 20 ticks while missing.
spl_wd_beat_on() {
  [[ "${WD_BEAT:-1}" != 0 ]] || return 1
  [[ -n "${WD_BEAT_CMD:-}" ]] && return 0
  [[ "${WD_BEAT_MODE:-}" == hub ]] && return 0
  if [[ -n "${WD_BEAT_MODE:-}" ]] && (( WD_TICK_SEQ % 20 != 1 )); then return 1; fi
  WD_BEAT_MODE=off
  declare -F spl_lane_init >/dev/null || return 1
  if spl_lane_init >/dev/null 2>&1 6>&- && [[ "${LANE_MODE:-}" == hub ]]; then WD_BEAT_MODE=hub; return 0; fi
  return 1
}

spl_wd_beat_call() {
  if [[ -n "${WD_BEAT_CMD:-}" ]]; then
    timeout -k 1 "${WD_BEAT_TIMEOUT:-10}" "$WD_BEAT_CMD" put --pid "$$" 6>&- 7>&- 8>&- 9>&-
    return
  fi
  LANE_TIMEOUT="${WD_BEAT_TIMEOUT:-10}" spl_lane_spool box-beat put --pid "$$" 6>&- 7>&- 8>&- 9>&-
}

spl_wd_beat_ack() { local a; a="$(cat "$WD_DIR/beat.ack" 2>/dev/null)"; [[ "$a" =~ ^[0-9]+$ ]] && echo "$a" || echo ""; }

# box_down_min: WD_BOX_DOWN_MIN, else the hub's (beat.down_min), else 2.
spl_wd_down_min() {
  local m="${WD_BOX_DOWN_MIN:-$(cat "$WD_DIR/beat.down_min" 2>/dev/null)}"
  [[ "$m" =~ ^[0-9]+$ ]] && (( m >= 1 )) || m=2
  echo "$m"
}

# spl_wd_fence_due NOW: 0 when the beat is on and its last ack is
# box_down_min or more old. A box back from a suspend (SPL-2257: the PC box slept
# 19:53:41-20:01:10Z 2026-10-16; its tick gap of 410 s set resume at
# 20:01:14Z, the fence TERMed 11 lanes from 20:01:16Z and the hub acked at
# 20:01:32Z) gets WD_FENCE_RESUME_GRACE s (180) after that resume to re-beat
# before it is fenced: its ack is old because the box slept, not because the
# hub is gone. A box fenced before it slept stays fenced until an ack.
spl_wd_fence_due() {
  local ack r g="${WD_FENCE_RESUME_GRACE:-180}" f="$WD_DIR/resume$WD_SFX"
  spl_wd_beat_on || return 1
  ack="$(spl_wd_beat_ack)"
  [[ -n "$ack" ]] || return 1
  (( $1 - ack >= $(spl_wd_down_min) * 60 )) || return 1
  [[ -e "$WD_DIR/fenced" ]] && return 0
  r="$(cat "$f" 2>/dev/null || true)"
  if [[ "$r" =~ ^[0-9]+$ && "$g" =~ ^[0-9]+$ ]] && (( r > ack && $1 - r < g )); then
    if [[ "$(cat "$f.held" 2>/dev/null)" != "$r" ]]; then
      echo "$r" > "$f.held"
      spl_wd_log "RESUME detected${WD_INST:+ instance $WD_INST} (slept $(cat "$f.gap" 2>/dev/null || echo '?')s), fence held for ${g}s: no beat ack for $(( $1 - ack ))s"
    fi
    return 1
  fi
  return 0
}
