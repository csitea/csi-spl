#!/usr/bin/env bash
# profiles-relaunch.sh — start every registered named browser profile on its
# CDP port, with its sign-ins intact (SPL-9074). Run by
# do_spl_browser_profiles_relaunch, and after a reboot by the box cron row
# browser-profiles-boot. Runs as the desktop user who owns the profiles.
#
# Why (measured on the box 2026-12-22, n=2 per case): a named profile lives on
# disk and survives a reboot, but the browser a seat started by hand on a CDP
# port does not come back, and the way it is started again decides whether
# its sign-ins do. Chromium seals cookies with the desktop keyring's key (v11)
# when it starts inside the desktop session, and with its built-in key (v10)
# when it starts outside it (no session bus or desktop env, e.g. from sudo or
# cron) or with --password-store=basic. A v11 profile opened the second way
# cannot unseal its cookies and DELETES them: the owner signs in again. So
# every start here pins --password-store, and a profile holding v11 cookies
# starts only once the owner's login keyring is unlocked.
#
# The registry, one row per profile, blank-separated, '#' comments:
#   <profile> <port> <headless|visible> [auto|basic|libsecret] [url ...]
#   profile  dir name under MCP_BOT_HOME (cr-<what>-<agent id>)
#   port     its CDP port, 127.0.0.1 only; refused when another process holds it
#   mode     visible opens a window only with MCP_BOT_OWNER_BROWSER=1 in the
#            env (SPL-8422: never steal the owner's focus); else headless
#   store    auto (default): libsecret when the profile holds any v11 cookie,
#            else basic. basic on a v11 profile is refused (it deletes them).
#
# One line per row: UP (already running), START, PLAN (dry run), STOP,
# WAIT (keyring locked or no desktop yet), REFUSE, FAIL. Never a cookie,
# token or page.
#
# Env: MCP_BOT_HOME (~/.local/mcp-bot), MCP_BOT_PROFILES (<home>/profiles.tsv),
#   MCP_BOT_CHROMIUM_BIN (/usr/bin/chromium), MCP_BOT_OWNER_BROWSER (0),
#   MCP_BOT_WAYLAND_DISPLAY (wayland-0), MCP_BOT_BUS (<XDG_RUNTIME_DIR>/bus),
#   MCP_BOT_GDBUS (gdbus), PROFILES_ONLY (comma list of profiles),
#   PROFILES_RESTART (0; 1 stops the running browser of PROFILES_ONLY first),
#   PROFILES_WAIT_SEC (0: how long to wait for WAIT rows), PROFILES_POLL_SEC
#   (30), PROFILES_UP_SEC (30: how long a start may take), DRY_RUN (1).
# Exit: 0 every row up (or planned), 1 a row refused or failed, 2 usage,
#   4 rows still waiting for the keyring or the desktop.
set -uo pipefail

PR_HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
log() { printf 'INFO %s\n' "$*" >&2; }
# shellcheck source=../lib/headless.inc.sh
. "$PR_HERE/../lib/headless.inc.sh"

PR_HOME="${MCP_BOT_HOME:-$HOME/.local/mcp-bot}"
PR_REG="${MCP_BOT_PROFILES:-$PR_HOME/profiles.tsv}"
PR_BIN="${MCP_BOT_CHROMIUM_BIN:-/usr/bin/chromium}"
PR_RUNDIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
PR_BUS="${MCP_BOT_BUS:-$PR_RUNDIR/bus}"
PR_WAYLAND="${MCP_BOT_WAYLAND_DISPLAY:-wayland-0}"
PR_GDBUS="${MCP_BOT_GDBUS:-gdbus}"
PR_DRY="${DRY_RUN:-1}"
PR_ONLY="${PROFILES_ONLY:-}"
PR_RESTART="${PROFILES_RESTART:-0}"
PR_WAIT="${PROFILES_WAIT_SEC:-0}"
PR_POLL="${PROFILES_POLL_SEC:-30}"
PR_UP_SEC="${PROFILES_UP_SEC:-30}"

say() { local k="$1"; shift; printf '%-6s %s\n' "$k" "$*"; }

# _running_pid DIR -> the pid of the browser that holds DIR (its SingletonLock
# names <host>-<pid> and that pid runs with --user-data-dir=DIR), else nothing
_running_pid() {
  local dir="$1" link pid
  link=$(readlink "$dir/SingletonLock" 2>/dev/null) || return 0
  pid="${link##*-}"
  [[ "$pid" =~ ^[0-9]+$ ]] && [ -r "/proc/$pid/cmdline" ] || return 0
  grep -qxF -- "--user-data-dir=$dir" <<< "$(tr '\0' '\n' < "/proc/$pid/cmdline" 2>/dev/null)" && echo "$pid"
  return 0
}

# _keyring_open -> rc 0 when the session bus answers and the login keyring is
# unlocked; reads the lock state only
_keyring_open() {
  local out
  [ -S "$PR_BUS" ] || return 1
  out=$(DBUS_SESSION_BUS_ADDRESS="unix:path=$PR_BUS" timeout 5 "$PR_GDBUS" call --session \
    --dest org.freedesktop.secrets --object-path /org/freedesktop/secrets/collection/login \
    --method org.freedesktop.DBus.Properties.Get org.freedesktop.Secret.Collection Locked 2>/dev/null) || return 1
  [[ "$out" == *false* ]]
}

# _store ROW_STORE DIR -> basic|libsecret on stdout; rc 1 + reason when refused
_store() {
  local want="$1" dir="$2" have
  have=basic
  if [ -d "$dir" ]; then
    have=$(python3 "$PR_HERE/cookie-store.py" "$dir") || { echo "cannot read its cookie store"; return 1; }
    [ "$have" = empty ] && have=basic
  fi
  case "$want" in
    auto|"") echo "$have" ;;
    libsecret) echo libsecret ;;
    basic)
      [ "$have" = basic ] || { echo "store basic on a profile with keyring-sealed cookies would delete them"; return 1; }
      echo basic ;;
    *) echo "bad store '$want'"; return 1 ;;
  esac
}

# _wait_up DIR PORT -> rc 0 once the profile's browser runs and its port listens
_wait_up() {
  local dir="$1" port="$2" i
  for ((i = 0; i < PR_UP_SEC * 5; i++)); do
    if [ -n "$(_running_pid "$dir")" ] && ! bash "$PR_HERE/cdp-port.sh" "$port" >/dev/null 2>&1; then
      return 0
    fi
    sleep 0.2
  done
  return 1
}

# _launch NAME DIR PORT HEADLESS STORE URL... -> START or FAIL line
_launch() {
  local name="$1" dir="$2" port="$3" headless="$4" store="$5" lg
  shift 5
  local pstore=basic
  [ "$store" = libsecret ] && pstore=gnome-libsecret
  local e=(env -u DBUS_SESSION_BUS_ADDRESS -u XDG_CURRENT_DESKTOP -u DESKTOP_SESSION
           -u WAYLAND_DISPLAY -u DISPLAY XDG_RUNTIME_DIR="$PR_RUNDIR")
  [ "$store" = libsecret ] && e+=(DBUS_SESSION_BUS_ADDRESS="unix:path=$PR_BUS")
  local a=(--user-data-dir="$dir" --remote-debugging-port="$port" --remote-debugging-address=127.0.0.1
           --password-store="$pstore" --no-first-run --no-default-browser-check)
  if [ "$headless" = 1 ]; then a+=(--headless=new)
  else e+=(WAYLAND_DISPLAY="$PR_WAYLAND"); a+=(--ozone-platform=wayland); fi
  mkdir -p "$PR_HOME/run"
  lg="$PR_HOME/run/relaunch-$name.log"
  setsid nohup "${e[@]}" "$PR_BIN" "${a[@]}" "$@" >"$lg" 2>&1 </dev/null &
  if _wait_up "$dir" "$port"; then
    say START "$name port=$port pid=$(_running_pid "$dir") store=$store headless=$headless"
    return 0
  fi
  say FAIL "$name port=$port: not up after ${PR_UP_SEC}s (log $lg)"
  return 1
}

# _stop NAME DIR PID -> rc 0 once that profile's browser is gone
_stop() {
  local name="$1" dir="$2" pid="$3" i
  if [ "$PR_DRY" != 0 ]; then say PLAN "$name: would stop pid $pid"; return 0; fi
  kill "$pid" 2>/dev/null
  for ((i = 0; i < PR_UP_SEC; i++)); do
    if [ -z "$(_running_pid "$dir")" ]; then say STOP "$name pid=$pid"; return 0; fi
    sleep 1
  done
  say FAIL "$name: pid $pid still runs after ${PR_UP_SEC}s"
  return 1
}

_selected() { [ -z "$PR_ONLY" ] || [[ ",$PR_ONLY," == *",$1,"* ]]; }

# _row LINE N -> rc 0 up, started or planned; 1 refused or failed; 10 waiting
_row() {
  local f name port mode dir st pid msg headless=1
  read -r -a f <<< "$1"
  name="${f[0]:-}" port="${f[1]:-}" mode="${f[2]:-}"
  if ! [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || ! [[ "$port" =~ ^[0-9]{1,5}$ ]] ||
     [ "$port" -lt 1 ] || [ "$port" -gt 65535 ] || ! [[ "$mode" =~ ^(headless|visible)$ ]]; then
    say REFUSE "$PR_REG line $2: want '<profile> <port> <headless|visible> [store] [url ...]'"
    return 1
  fi
  _selected "$name" || return 0
  dir="$PR_HOME/$name"
  [ "$mode" = visible ] && headless=$(_mcp_bot_headless 0)
  st=$(_store "${f[3]:-auto}" "$dir") || { say REFUSE "$name: $st"; return 1; }
  pid=$(_running_pid "$dir")
  if [ -n "$pid" ] && [ "$PR_RESTART" != 1 ]; then say UP "$name port=$port pid=$pid (already running)"; return 0; fi
  if [ "$st" = libsecret ] && ! _keyring_open; then
    say WAIT "$name: its cookies are sealed with the login keyring, which is locked or has no session bus yet (a start now would delete them)"
    return 10
  fi
  if [ "$headless" = 0 ] && [ ! -S "$PR_RUNDIR/$PR_WAYLAND" ]; then
    say WAIT "$name: a window was asked for and no desktop session runs yet"
    return 10
  fi
  if [ -n "$pid" ]; then _stop "$name" "$dir" "$pid" || return 1; fi
  if [ "$PR_DRY" != 0 ]; then say PLAN "$name: would start port=$port store=$st headless=$headless"; return 0; fi
  msg=$(bash "$PR_HERE/cdp-port.sh" "$port" 2>&1 >/dev/null) || { say REFUSE "$name: ${msg#ERROR: cdp-port: }"; return 1; }
  _launch "$name" "$dir" "$port" "$headless" "$st" "${f[@]:4}"
}

# _rows_pass -> runs every row of PR_ROWS; the waiting ones go to PR_ROWS again
_rows_pass() {
  local r rc=0 left=()
  for r in "${PR_ROWS[@]}"; do
    _row "${r#*$'\t'}" "${r%%$'\t'*}"
    case $? in 0) ;; 10) left+=("$r") ;; *) rc=1 ;; esac
  done
  PR_ROWS=(${left[@]+"${left[@]}"})
  return "$rc"
}

main() {
  local line n=0 rc=0 deadline
  case "$PR_DRY:$PR_RESTART" in [01]:[01]) ;; *) say REFUSE "DRY_RUN and PROFILES_RESTART take 0 or 1"; return 2 ;; esac
  if [ "$PR_RESTART" = 1 ] && [ -z "$PR_ONLY" ]; then
    say REFUSE "PROFILES_RESTART=1 needs PROFILES_ONLY (it stops those browsers)"; return 2
  fi
  if ! [[ "$PR_WAIT$PR_UP_SEC" =~ ^[0-9]+$ && "$PR_POLL" =~ ^[1-9][0-9]*$ ]]; then
    say REFUSE "PROFILES_WAIT_SEC, PROFILES_POLL_SEC and PROFILES_UP_SEC take whole seconds"; return 2
  fi
  if [ ! -r "$PR_REG" ]; then say NONE "no registry $PR_REG: nothing to relaunch"; return 0; fi
  PR_ROWS=()
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] || PR_ROWS+=("$n"$'\t'"$line")
  done < "$PR_REG"
  _rows_pass || rc=1
  deadline=$((SECONDS + PR_WAIT))
  while [ "${#PR_ROWS[@]}" -gt 0 ] && [ "$PR_DRY" = 0 ] && [ "$SECONDS" -lt "$deadline" ]; do
    sleep "$PR_POLL"
    _rows_pass || rc=1
  done
  [ "${#PR_ROWS[@]}" -gt 0 ] && [ "$rc" = 0 ] && rc=4
  say DONE "rows=$n waiting=${#PR_ROWS[@]} rc=$rc"
  return "$rc"
}

main "$@"
