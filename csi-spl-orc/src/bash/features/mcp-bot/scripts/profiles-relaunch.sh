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
# or with its built-in key (v10, --password-store=basic); a v11 cookie opened
# under basic cannot be unsealed and is DELETED. The owner runs every profile
# without the keyring (HUM-10, t1 a5cb0407, msgs ae09d7c9 and 600288e5: "once
# I am in the ui desktop it MEANS I have authenticated"), so every start here
# is --password-store=basic, with no session bus: no keyring, no wait for it.
# A profile that still holds v11 rows is first re-sealed to v10
# (profile-to-basic.py, which reads the keyring's key once, while the desktop
# session is unlocked); only then is it started.
#
# The registry, one row per profile, blank-separated, '#' comments:
#   <profile> <port> <headless|visible> [basic] [account=<label>] [url ...]
#   profile  dir name under MCP_BOT_HOME (cr-<what>-<agent id>)
#   port     its CDP port, 127.0.0.1 only; refused when another process holds it
#   mode     visible opens a window only with MCP_BOT_OWNER_BROWSER=1 in the
#            env (SPL-8422: never steal the owner's focus); else headless
#   basic    the store, the only one (auto is read as basic; libsecret is
#            refused: the keyring store was dropped, owner ae09d7c9)
#   account  the Google account the profile is signed in to: one profile per
#            account (the doc, section 4b)
#
# One line per row: UP (already running), START, PLAN (dry run), STOP,
# MIGRATE (v11 rows re-sealed as v10), SIGNIN (a row that did not unseal with
# the keyring's key: its whole file stays v11, so the start drops every v11
# row of that file; started anyway, the owner signs in once more), WAIT (v11
# rows and the keyring locked, or a window asked for and no desktop yet),
# REFUSE, FAIL (also a re-seal that failed otherwise, or a cookie store that
# cannot be read: never started, the sign-ins stay on disk).
# Never a cookie, token or page.
#
# Env: MCP_BOT_HOME (~/.local/mcp-bot), MCP_BOT_PROFILES (<home>/profiles.tsv),
#   MCP_BOT_CHROMIUM_BIN (/usr/bin/chromium), MCP_BOT_OWNER_BROWSER (0),
#   MCP_BOT_WAYLAND_DISPLAY (wayland-0), MCP_BOT_BUS (<XDG_RUNTIME_DIR>/bus:
#   read by the migration only), PROFILES_ONLY (comma list of profiles),
#   PROFILES_RESTART (0; 1 stops the running browser of PROFILES_ONLY first),
#   PROFILES_WAIT_SEC (0: how long to wait for WAIT rows), PROFILES_POLL_SEC
#   (30), PROFILES_UP_SEC (30: how long a start may take), DRY_RUN (1),
#   MCP_BOT_TO_BASIC (the re-seal command, default profile-to-basic.py; the
#   tests stub it).
# Exit: 0 every row up (or planned), 1 a row refused or failed, 2 usage,
#   4 rows still waiting.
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
PR_DRY="${DRY_RUN:-1}"
PR_ONLY="${PROFILES_ONLY:-}"
PR_RESTART="${PROFILES_RESTART:-0}"
PR_WAIT="${PROFILES_WAIT_SEC:-0}"
PR_POLL="${PROFILES_POLL_SEC:-30}"
PR_UP_SEC="${PROFILES_UP_SEC:-30}"
read -r -a MCP_BOT_TO_BASIC <<< "${MCP_BOT_TO_BASIC:-python3 $PR_HERE/profile-to-basic.py}"

say() { local k="$1"; shift; printf '%-7s %s\n' "$k" "$*"; }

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

# _listens PORT -> rc 0 when something listens on PORT (cdp-port.sh exit 2)
_listens() { ! bash "$PR_HERE/cdp-port.sh" "$1" >/dev/null 2>&1; }

# _v11 NAME DIR -> sets PR_V11 (1 when the profile still holds keyring-sealed
# cookies); rc 1 + FAIL when its store cannot be read: that is not "no v11"
# (cookie-store.py: libsecret, basic, empty; exit 3 unreadable)
_v11() {
  local st rc
  PR_V11=0
  [ -d "$2" ] || return 0
  st=$(python3 "$PR_HERE/cookie-store.py" "$2" 2>/dev/null)
  rc=$?
  case $rc:$st in
    0:libsecret) PR_V11=1 ;;
    0:basic|0:empty) ;;
    *) say FAIL "$1: its cookie store cannot be read (cookie-store.py rc $rc); not started, a basic start could delete its sign-ins"
       return 1 ;;
  esac
}

# _migrate NAME DIR -> rc 0 re-sealed (or SIGNIN), 10 keyring locked: WAIT,
# 1 any other failure: FAIL, no start. Only rc 5 (a v11 row did not unseal
# with the keyring's key) is the owner's "sign in once more" (poll 592e7bbb
# answer A); a crash, a store it cannot read (3), a browser it sees running
# (2) or a missing python module (6) keeps the rows on disk for a retry.
_migrate() {
  local name="$1" dir="$2" out rc
  out=$(DBUS_SESSION_BUS_ADDRESS="unix:path=$PR_BUS" "${MCP_BOT_TO_BASIC[@]}" "$dir" --apply 2>&1)
  rc=$?
  case $rc in
    0) say MIGRATE "$name $out" ;;
    4) say WAIT "$name: it holds keyring-sealed cookies and the login keyring is locked or has no session bus; a basic start now would delete them"
       return 10 ;;
    5) say SIGNIN "$name: a v11 row did not unseal with the keyring's key (rc 5), so nothing in its file was re-sealed and this start drops every v11 row of that file; the owner signs in once more ($out)" ;;
    *) say FAIL "$name: the re-seal failed (rc $rc); not started, its keyring-sealed sign-ins stay on disk ($(tail -n 1 <<< "$out"))"
       return 1 ;;
  esac
  return 0
}

# _wait_up DIR PORT -> rc 0 once the profile's browser runs and its port listens
_wait_up() {
  local dir="$1" port="$2" i
  for ((i = 0; i < PR_UP_SEC * 5; i++)); do
    if [ -n "$(_running_pid "$dir")" ] && _listens "$port"; then return 0; fi
    sleep 0.2
  done
  return 1
}

# _launch NAME DIR PORT HEADLESS URL... -> START or FAIL line; always basic,
# never the session bus or the desktop env (Chromium would pick the keyring)
_launch() {
  local name="$1" dir="$2" port="$3" headless="$4" lg
  shift 4
  local e=(env -u DBUS_SESSION_BUS_ADDRESS -u XDG_CURRENT_DESKTOP -u DESKTOP_SESSION
           -u WAYLAND_DISPLAY -u DISPLAY XDG_RUNTIME_DIR="$PR_RUNDIR")
  local a=(--user-data-dir="$dir" --remote-debugging-port="$port" --remote-debugging-address=127.0.0.1
           --password-store=basic --no-first-run --no-default-browser-check)
  if [ "$headless" = 1 ]; then a+=(--headless=new)
  else e+=(WAYLAND_DISPLAY="$PR_WAYLAND"); a+=(--ozone-platform=wayland); fi
  mkdir -p "$PR_HOME/run"
  lg="$PR_HOME/run/relaunch-$name.log"
  setsid nohup "${e[@]}" "$PR_BIN" "${a[@]}" "$@" >"$lg" 2>&1 </dev/null &
  if _wait_up "$dir" "$port"; then
    say START "$name port=$port pid=$(_running_pid "$dir") store=basic headless=$headless"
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

# _opts TOKEN... -> sets PR_URLS, PR_ACCOUNT; rc 1 + reason on a bad store
_opts() {
  local t
  PR_URLS=() PR_ACCOUNT=""
  for t in "$@"; do
    case "$t" in
      basic|auto) ;;
      libsecret) echo "store libsecret was dropped: every profile runs basic (owner ae09d7c9)"; return 1 ;;
      account=*) PR_ACCOUNT="${t#account=}" ;;
      *) PR_URLS+=("$t") ;;
    esac
  done
}

# _row LINE N -> rc 0 up, started or planned; 1 refused or failed; 10 waiting
_row() {
  local f name port mode dir pid msg headless=1
  read -r -a f <<< "$1"
  name="${f[0]:-}" port="${f[1]:-}" mode="${f[2]:-}"
  if ! [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || ! [[ "$port" =~ ^[0-9]{1,5}$ ]] ||
     [ "$port" -lt 1 ] || [ "$port" -gt 65535 ] || ! [[ "$mode" =~ ^(headless|visible)$ ]]; then
    say REFUSE "$PR_REG line $2: want '<profile> <port> <headless|visible> [basic] [account=<label>] [url ...]'"
    return 1
  fi
  _selected "$name" || return 0
  msg=$(_opts "${f[@]:3}") || { say REFUSE "$name: $msg"; return 1; }
  _opts "${f[@]:3}"
  dir="$PR_HOME/$name"
  [ "$mode" = visible ] && headless=$(_mcp_bot_headless 0)
  pid=$(_running_pid "$dir")
  if [ -n "$pid" ] && [ "$PR_RESTART" != 1 ]; then
    if _listens "$port"; then say UP "$name port=$port pid=$pid (already running)"; return 0; fi
    say REFUSE "$name: its browser runs (pid $pid) but nothing listens on port $port: started by hand on another port?"
    return 1
  fi
  _v11 "$name" "$dir" || return 1
  if [ "$headless" = 0 ] && [ ! -S "$PR_RUNDIR/$PR_WAYLAND" ]; then
    say WAIT "$name: a window was asked for and no desktop session runs yet"
    return 10
  fi
  if [ -n "$pid" ]; then _stop "$name" "$dir" "$pid" || return 1; _v11 "$name" "$dir" || return 1; fi
  if [ "$PR_DRY" != 0 ]; then
    msg=""; [ "$PR_V11" = 1 ] && msg=" after re-sealing its v11 rows"
    say PLAN "$name: would start port=$port store=basic headless=$headless$msg${PR_ACCOUNT:+ account=$PR_ACCOUNT}"
    return 0
  fi
  msg=$(bash "$PR_HERE/cdp-port.sh" "$port" 2>&1 >/dev/null) || { say REFUSE "$name: ${msg#ERROR: cdp-port: }"; return 1; }
  if [ "$PR_V11" = 1 ]; then _migrate "$name" "$dir" || return $?; fi
  _launch "$name" "$dir" "$port" "$headless" ${PR_URLS[@]+"${PR_URLS[@]}"}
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
