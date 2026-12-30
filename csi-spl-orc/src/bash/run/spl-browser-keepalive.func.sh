#!/bin/bash
#------------------------------------------------------------------------------
# @description Keep one signed-in browser tab alive (SPL-10112, owner order
# @description a5c54efc): every KEEPALIVE_INTERVAL seconds a TRUSTED click on a
# @description free spot of the tab, proof that the page received it, then F5;
# @description click only while the HOLD file is fresh. Never paused. One spool
# @description alert per fault. It drives one tab over the browser's DevTools
# @description port and never starts, closes, signs in or signs out a browser.
# @description KEEPALIVE_CMD: status (default; one line + the last ticks; exit 0
# @description healthy, 2 not), run (the loop, in the foreground), start / stop
# @description (a systemd user unit; dry run unless DRY_RUN=0).
# @description Page: csi-spl-doc/doc/md/browser-keepalive.md.
# @param KEEPALIVE_CMD (optional) - status (default), run, start or stop
# @param KEEPALIVE_NAME (optional) - names the unit and the state dir; default port-<KEEPALIVE_PORT>
# @param KEEPALIVE_PORT (optional) - the browser's DevTools port; needed by run and start
# @param KEEPALIVE_TAB (optional) - the tab id, or an address prefix that matches exactly one tab at start; needed by run and start
# @param KEEPALIVE_INSIDE (optional) - the address prefix of the signed-in pages; elsewhere no input, an alert; needed by run and start
# @param KEEPALIVE_HOLD (optional) - the HOLD file; touched less than KEEPALIVE_HOLD_MAX_AGE ago = click only, no F5; needed by run and start
# @param KEEPALIVE_ALERT_TO (optional) - the spool id the alerts go to, e.g. c-001@<box>; needed by run and start
# @param KEEPALIVE_ALERT_FROM (optional) - the spool id the alerts come from; default AGENT_ID; needed unless KEEPALIVE_ALERT_CMD
# @param KEEPALIVE_ALERT_TASK (optional) - the spool task of the alerts
# @param KEEPALIVE_ALERT_CMD (optional) - a command run as <cmd> <to> <body> in place of spool-send.sh (tests)
# @param KEEPALIVE_INTERVAL (optional) - seconds between ticks, default 60
# @param KEEPALIVE_LATE (optional) - a gap between ticks over this many seconds is alerted, default 90
# @param KEEPALIVE_HOLD_MAX_AGE (optional) - seconds a touched HOLD file stays fresh, default 120
# @param KEEPALIVE_WARN_RE (optional) - the session-warning text, a JS regex
# @param KEEPALIVE_CONTINUE_RE (optional) - its continue button's text, a JS regex
# @param KEEPALIVE_DIR (optional) - the state dir (log, state.json); default $XDG_STATE_HOME/csi-spl/browser-keepalive/<name>
# @param KEEPALIVE_STATUS_LINES (optional) - status: how many last log lines, default 5
# @param DRY_RUN (optional) - start / stop: 1 (default) prints the plan; 0 does it
# @example KEEPALIVE_NAME=portal ./run -a do_spl_browser_keepalive
# @example KEEPALIVE_CMD=start KEEPALIVE_PORT=9333 KEEPALIVE_TAB=<id> KEEPALIVE_INSIDE=https://<host>/app/ KEEPALIVE_HOLD=<file> KEEPALIVE_ALERT_TO=<holder>@<box> ./run -a do_spl_browser_keepalive
# @example KEEPALIVE_CMD=stop KEEPALIVE_NAME=portal DRY_RUN=0 ./run -a do_spl_browser_keepalive
#------------------------------------------------------------------------------

# _kpa_vars - the KEEPALIVE_* settings the engine reads, as NAME=value words.
_kpa_vars() {
  local v
  for v in KEEPALIVE_PORT KEEPALIVE_TAB KEEPALIVE_INSIDE KEEPALIVE_HOLD KEEPALIVE_ALERT_TO \
    KEEPALIVE_ALERT_FROM KEEPALIVE_ALERT_TASK KEEPALIVE_ALERT_CMD KEEPALIVE_INTERVAL KEEPALIVE_LATE \
    KEEPALIVE_HOLD_MAX_AGE KEEPALIVE_WARN_RE KEEPALIVE_CONTINUE_RE KEEPALIVE_DIR KEEPALIVE_SPOOL_SEND; do
    [[ -n "${!v:-}" ]] && printf '%s=%s\n' "$v" "${!v}"
  done
  return 0
}

# _kpa_need_run - fail fast when a setting the loop needs is missing.
_kpa_need_run() {
  local v missing=""
  for v in KEEPALIVE_PORT KEEPALIVE_TAB KEEPALIVE_INSIDE KEEPALIVE_HOLD KEEPALIVE_ALERT_TO; do
    [[ -n "${!v:-}" ]] || missing+=" $v"
  done
  [[ -n "${KEEPALIVE_ALERT_CMD:-}${KEEPALIVE_ALERT_FROM:-}" ]] || missing+=" KEEPALIVE_ALERT_FROM(or AGENT_ID)"
  [[ -z "$missing" ]] && return 0
  do_log "FATAL must be set for KEEPALIVE_CMD=${KEEPALIVE_CMD:-status}:$missing"
  return 1
}

# _kpa_status <name> <dir> <unit> - one line for the orchestrator's look, then
# the last ticks. Exit 0 healthy (a tick within KEEPALIVE_LATE, no fault, and
# a live loop: its unit active, or the pid of state.json alive and still the
# engine), 2 not. Review W2: a fresh state.json alone is not a running loop.
_kpa_status() {
  local name="$1" dir="$2" unit="$3" active line rc
  active=$(systemctl --user is-active "$unit" 2>/dev/null) || true
  line=$(python3 - "$dir/state.json" "$name" "${active:-unknown}" <<'PY'
import json, sys, time
path, name, unit = sys.argv[1:4]
try:
    s = json.load(open(path, encoding="utf-8"))
except (OSError, ValueError):
    print(f"keepalive {name} unit={unit} state=none (no tick yet: {path})")
    sys.exit(2)
age = int(time.time()) - int(s.get("epoch", 0))
faults = ",".join(s.get("faults") or []) or "none"
fresh = age <= float(s.get("late", 90))  # FRESH-CHECK
try:
    pid = int(s.get("pid") or 0)
    with open(f"/proc/{pid}/cmdline", "rb") as f:
        live = pid > 0 and b"spl-browser-keepalive" in f.read()
except (OSError, ValueError):
    live = False
live = live or unit == "active"
ok = fresh and faults == "none"
ok = ok and live  # LIVE-CHECK
print(f"keepalive {name} unit={unit} loop={'alive' if live else 'dead'} health={'ok' if ok else 'FAULT'} last={s.get('ts')} age={age}s "
      f"ticks={s.get('ticks')} faults={faults} | {s.get('line')}")
sys.exit(0 if ok else 2)
PY
  )
  rc=$?
  echo "$line"
  [[ -f "$dir/keepalive.log" ]] && tail -n "${KEEPALIVE_STATUS_LINES:-5}" "$dir/keepalive.log"
  return "$rc"
}

# _kpa_unit <start|stop> <unit> <engine> - the systemd user unit, as the live
# keep-alive units run; dry run unless DRY_RUN=0.
_kpa_unit() {
  local op="$1" unit="$2" engine="$3" dry="${DRY_RUN:-1}" plan
  local -a vars
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got '$dry'"; return 1; }
  if [[ "$op" == stop ]]; then
    plan="systemctl --user stop $unit"
    [[ "$dry" == 1 ]] && { do_log "INFO DRY_RUN would run: $plan (DRY_RUN=0 does it)"; return 0; }
    systemctl --user stop "$unit" || { do_log "FATAL could not stop $unit"; return 1; }
    do_log "OK stopped $unit"; return 0
  fi
  if systemctl --user is-active --quiet "$unit" 2>/dev/null; then
    do_log "FATAL $unit is already running: stop it first (KEEPALIVE_CMD=stop)"; return 1
  fi
  mapfile -t vars < <(_kpa_vars)
  plan="systemd-run --user --unit=$unit --collect -p Restart=on-abnormal -p RestartSec=5 /usr/bin/env ${vars[*]} python3 $engine"
  [[ "$dry" == 1 ]] && { do_log "INFO DRY_RUN would run: $plan (DRY_RUN=0 does it)"; return 0; }
  systemd-run --user --unit="$unit" --collect -p Restart=on-abnormal -p RestartSec=5 \
    /usr/bin/env "${vars[@]}" python3 "$engine" || { do_log "FATAL could not start $unit"; return 1; }
  do_log "OK started $unit; look: KEEPALIVE_NAME=${unit#spl-browser-keepalive-} ./run -a do_spl_browser_keepalive"
}

do_spl_browser_keepalive() {
  local cmd="${KEEPALIVE_CMD:-status}" name here engine dir unit
  here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  engine="$here/spl-browser-keepalive.py"
  name="${KEEPALIVE_NAME:-${KEEPALIVE_PORT:+port-$KEEPALIVE_PORT}}"
  [[ -n "$name" ]] || { do_log "FATAL KEEPALIVE_NAME (or KEEPALIVE_PORT) must be set"; return 1; }
  [[ "$name" =~ ^[A-Za-z0-9._-]+$ ]] || { do_log "FATAL KEEPALIVE_NAME '$name' may hold only letters, digits, . _ -"; return 1; }
  dir="${KEEPALIVE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/browser-keepalive/$name}"
  unit="spl-browser-keepalive-$name"
  export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
  export KEEPALIVE_DIR="$dir" KEEPALIVE_ALERT_FROM="${KEEPALIVE_ALERT_FROM:-${AGENT_ID:-}}"
  export KEEPALIVE_SPOOL_SEND="${KEEPALIVE_SPOOL_SEND:-$here/../features/spawn-agents/scripts/spool-send.sh}"
  case "$cmd" in
    status) _kpa_status "$name" "$dir" "$unit" ;;
    run)
      _kpa_need_run || return 1
      mkdir -p "$dir" || { do_log "FATAL cannot make $dir"; return 1; }
      python3 "$engine" ;;
    start)
      _kpa_need_run || return 1
      mkdir -p "$dir" || { do_log "FATAL cannot make $dir"; return 1; }
      _kpa_unit start "$unit" "$engine" ;;
    stop) _kpa_unit stop "$unit" "$engine" ;;
    *) do_log "FATAL KEEPALIVE_CMD must be status, run, start or stop, got '$cmd'"; return 1 ;;
  esac
}
