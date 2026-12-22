#!/usr/bin/env bash
# profiles-to-basic.sh — one-shot switch of the named browser profiles from
# the desktop keyring store to Chromium's built-in key, keeping their
# sign-ins (SPL-9074). Run by do_spl_browser_profiles_to_basic, as the
# desktop user who owns the profiles, while the desktop session is unlocked.
#
# Why: the owner runs every agent profile without the keyring (HUM-10, t1
# a5cb0407, msgs ae09d7c9 and 600288e5; poll 592e7bbb answer A: "switch all
# of them now, I sign in once more where asked"). A profile whose cookies are
# sealed with the keyring's key (v11) loses them when it is opened with
# --password-store=basic; profile-to-basic.py re-seals them with the built-in
# key (v10) first (measured on scratch profiles 2026-12-22: n=2 kept 2 of 2
# cookies across two basic starts; the unmigrated control kept 0 of 2).
#
# For each profile (PROFILES_ONLY, else every cr-* dir under MCP_BOT_HOME):
#   BASIC    nothing sealed with the keyring: nothing to do (a profile with
#            no cookie at all prints no line; DONE counts it as empty)
#   PLAN     dry run: would re-seal it
#   MIGRATE  re-sealed: hosts before, hosts a basic start reads after
#   SKIP     its browser runs: stop it once its seat is idle, then run again;
#            a profile registered in profiles.tsv is restarted, re-sealed and
#            started basic by do_spl_browser_profiles_relaunch with
#            PROFILES_ONLY=<it> PROFILES_RESTART=1
#   WAIT     the login keyring is locked or has no session bus
#   SIGNIN   rows that did not unseal with the keyring's key (rc 5): the
#            owner signs in once more
#   FAIL     any other re-seal failure (a crash, a store it cannot read, a
#            missing python module): nothing re-sealed, run again once fixed
# Counts and names only, never a cookie, a host or a key.
#
# Env: MCP_BOT_HOME (~/.local/mcp-bot), MCP_BOT_BUS (<XDG_RUNTIME_DIR>/bus),
#   PROFILES_ONLY (comma list), DRY_RUN (1), MCP_BOT_TO_BASIC (the re-seal
#   command, default profile-to-basic.py; the tests stub it).
# Exit: 0 done (or planned), 1 a profile skipped, failed or needs a sign-in, 2 usage,
#   4 the keyring was locked.
set -uo pipefail

TB_HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
TB_HOME="${MCP_BOT_HOME:-$HOME/.local/mcp-bot}"
TB_BUS="${MCP_BOT_BUS:-${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/bus}"
TB_DRY="${DRY_RUN:-1}"
TB_ONLY="${PROFILES_ONLY:-}"
TB_EMPTY=0
read -r -a MCP_BOT_TO_BASIC <<< "${MCP_BOT_TO_BASIC:-python3 $TB_HERE/profile-to-basic.py}"

say() { local k="$1"; shift; printf '%-7s %s\n' "$k" "$*"; }

# _runs DIR -> the pid of the browser that holds DIR, else nothing
_runs() {
  local link pid
  link=$(readlink "$1/SingletonLock" 2>/dev/null) || return 0
  pid="${link##*-}"
  [[ "$pid" =~ ^[0-9]+$ ]] && [ -r "/proc/$pid/cmdline" ] || return 0
  grep -qxF -- "--user-data-dir=$1" <<< "$(tr '\0' '\n' < "/proc/$pid/cmdline" 2>/dev/null)" && echo "$pid"
  return 0
}

# _one NAME -> rc 0 basic or migrated, 1 skipped or sign-in, 4 keyring locked
_one() {
  local name="$1" dir="$TB_HOME/$1" before after pid rc
  [ -d "$dir" ] || { say SKIP "$name: no such profile"; return 1; }
  before=$("${MCP_BOT_TO_BASIC[@]}" "$dir") || { say SKIP "$name: cannot read its stores"; return 1; }
  if [[ "$before" == *store=empty* ]]; then TB_EMPTY=$((TB_EMPTY + 1)); return 0; fi
  if [[ "$before" != *store=libsecret* ]]; then say BASIC "$name $before"; return 0; fi
  pid=$(_runs "$dir")
  if [ -n "$pid" ]; then
    say SKIP "$name: its browser runs (pid $pid); stop it once its seat is idle, then run again"
    return 1
  fi
  if [ "$TB_DRY" != 0 ]; then say PLAN "$name: would re-seal ($before)"; return 0; fi
  after=$(DBUS_SESSION_BUS_ADDRESS="unix:path=$TB_BUS" "${MCP_BOT_TO_BASIC[@]}" "$dir" --apply 2>&1)
  rc=$?
  case $rc in
    0) say MIGRATE "$name before: $before | after: $after"; return 0 ;;
    4) say WAIT "$name: the login keyring is locked or has no session bus"; return 4 ;;
    5) say SIGNIN "$name: rc 5, nothing re-sealed; a basic start drops its keyring rows, the owner signs in once more ($after)"
       return 1 ;;
    *) say FAIL "$name: the re-seal failed (rc $rc), nothing re-sealed; fix it and run again, its sign-ins stay on disk ($(tail -n 1 <<< "$after"))"
       return 1 ;;
  esac
}

main() {
  local names=() n rc=0 one d
  case "$TB_DRY" in 0|1) ;; *) say REFUSE "DRY_RUN takes 0 or 1"; return 2 ;; esac
  if [ -n "$TB_ONLY" ]; then
    IFS=, read -r -a names <<< "$TB_ONLY"
  else
    for d in "$TB_HOME"/cr-*; do [ -d "$d" ] && names+=("${d##*/}"); done
  fi
  for n in ${names[@]+"${names[@]}"}; do
    [[ "$n" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || { say REFUSE "bad profile name '$n'"; return 2; }
    _one "$n"; one=$?
    [ "$one" = 4 ] && rc=4
    [ "$one" = 1 ] && [ "$rc" = 0 ] && rc=1
  done
  say DONE "profiles=${#names[@]} empty=$TB_EMPTY rc=$rc"
  return "$rc"
}

main "$@"
