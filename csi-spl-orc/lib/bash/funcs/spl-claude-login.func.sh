#!/bin/bash
#------------------------------------------------------------------------------
# The Claude login mode of this box, own or backup (SPL-5695, spec 060 add-on
# csi-spl-doc/specs/060-role-rotation/claude-account-failover.md section 4).
# do_spl_claude_login_mode writes one line to <login-check state>/login-mode:
#   <epoch> <own|backup> <own label> <backup label> <own pct> <own reset>
#   <backup pct> <second folder> <reason...>
# ("-" for an unknown value; a label is acct-<8 hex>, never an email or a
# token). The readers here use it only while it is LOGIN_MODE_MAX_AGE_S (180)
# old or younger: a mode action that stopped ticking means own, the safe side.
#   spl_claude_login_dir    the folder a new claude seat starts with (spawn,
#                           rotation): the second folder on backup, else ""
#   spl_claude_login_wk WK  WK (wk=<kind>:<pct>...) with claude's entry set to
#                           the ACTIVE login's %: the backup's on backup
#   spl_claude_login_scope  " acct=<own label>[ lm=backup]" for the BOX-0 row
#                           (its peer finds its backup's % by that label)
#------------------------------------------------------------------------------

declare -F spl_run_paths >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-run-paths.func.sh"

# The login-check state dir: LOGIN_STATE_DIR, else SPL_VAR_APP_DIR's
# agent-login-check (spl_run_paths); rc 1 and nothing when neither is known.
# Run from a watchdog code snapshot (<wd>/code/<sha>/, which holds .sha) it is
# the box's live dir, derived from the checkout the snapshot came from
# (DESK_CRON_SRC, else <wd>/starter.src), never one under the snapshot: the
# live probe is never there, so the SPL-5617 heal could not fire and every
# new sha failed its self-check on the missing probe (SPL-5919, 2026-11-18).
#
# SPL-9185: the source checkout may be a worktree of a PRIVATE clone that is
# not in the <base>/<org>/<app> shape (deb: ~/.spool/src-desk-cron, a
# worktree of ~/.spool/src), so the derived dir (<home>/../var/.spool/src/
# agent-login-check) is one nobody writes. No path rule links such a clone to
# the box checkout login-check runs from, so login-check publishes the dir it
# really writes (spl_claude_login_state_publish, each tick) in the watchdog's
# own dir, <wd>/login-state.dir, and a snapshot whose derived dir does not
# exist reads it there. Both sides derive the dir with this one function.
spl_claude_login_state_dir() {
  [[ -n "${LOGIN_STATE_DIR:-}" ]] && { echo "$LOGIN_STATE_DIR"; return 0; }
  local src d p
  src="$(_spl_claude_login_snapshot_src)"
  if [[ -n "$src" ]]; then
    d="$(unset SPL_VAR_APP_DIR; APP_PATH="$src" spl_run_paths 2>/dev/null && echo "$SPL_VAR_APP_DIR/agent-login-check")"
    if [[ -n "$d" ]]; then
      if [[ ! -d "$d" ]]; then
        p="$(_spl_claude_login_published "$(spl_main_checkout 2>/dev/null)")"
        [[ -n "$p" ]] && d="$p"
      fi
      echo "$d"; return 0
    fi
  fi
  spl_run_paths 2>/dev/null || return 1
  echo "$SPL_VAR_APP_DIR/agent-login-check"
}

# spl_claude_login_state_note <wd dir> -> the file login-check publishes its
# state dir in: <wd>/login-state.dir, next to starter.src.
spl_claude_login_state_note() { printf '%s/login-state.dir\n' "${1%/}"; }

# spl_claude_login_state_publish <state dir>: login-check's side. Writes
# <state dir> to the watchdog dir's note (WD_STATE_DIR, else
# ${LEASE_DIR:-$SPOOL_ROOT/dispatch}/wd, as the watchdog reads its
# starter.src) when it differs; temp + mv. Nothing when that dir does not
# exist (no watchdog on this spool root) or the dir is not absolute. rc 0.
spl_claude_login_state_publish() {
  local dir="${1%/}" wd f cur=""
  [[ "$dir" == /* ]] || return 0
  wd="${WD_STATE_DIR:-${LEASE_DIR:-${SPOOL_ROOT:-/var/spool-hub}/dispatch}/wd}"
  [[ -d "$wd" ]] || return 0
  f="$(spl_claude_login_state_note "$wd")"
  { IFS= read -r cur <"$f"; } 2>/dev/null || true
  [[ "$cur" == "$dir" ]] && return 0
  { printf '%s\n' "$dir" >"$f.tmp.$$" && mv -f "$f.tmp.$$" "$f"; } 2>/dev/null || rm -f "$f.tmp.$$" 2>/dev/null
  return 0
}

# _spl_claude_login_published <snapshot main checkout> -> the state dir
# login-check published in that snapshot's watchdog dir (<wd>/code/<sha> ->
# <wd>), when it is an absolute path with no '..' and a directory; else
# nothing.
_spl_claude_login_published() {
  local main="$1" p=""
  [[ "$main" == */code/* ]] || return 0
  { IFS= read -r p <"$(spl_claude_login_state_note "${main%/code/*}")"; } 2>/dev/null || true
  [[ "$p" =~ ^/[A-Za-z0-9._/-]+$ && "$p" != *"/.."* && -d "$p" ]] && printf '%s\n' "$p"
  return 0
}

# _spl_claude_login_snapshot_src: the checkout a watchdog code snapshot came
# from, when this tree is one (its main checkout holds a 40-hex .sha, as
# spl_rotate_seed_feat reads it); empty otherwise. The SPL_VAR_APP_DIR of the
# process is not used there: an earlier spl_run_paths keyed it by the snapshot.
_spl_claude_login_snapshot_src() {
  local main s src=""
  main="$(spl_main_checkout 2>/dev/null)" || return 0
  s="$(cat "$main/.sha" 2>/dev/null || true)"
  [[ "$s" =~ ^[0-9a-f]{40}$ ]] || return 0
  src="${DESK_CRON_SRC:-$(cat "${main%/code/*}/starter.src" 2>/dev/null || true)}"
  [[ -n "$src" && -d "$src" ]] && echo "$src"
  return 0
}

# The login-mode line (epoch first) while fresh, else nothing.
spl_claude_login_mode_line() {
  local at line now max="${LOGIN_MODE_MAX_AGE_S:-180}"
  read -r at line 2>/dev/null <"$(spl_claude_login_state_dir)/login-mode" || return 0
  now="${LOGIN_NOW:-$(date +%s)}"
  [[ "$at" =~ ^[0-9]+$ && "$max" =~ ^[0-9]+$ ]] && (( now - at <= max )) && echo "$at $line"
  return 0
}

spl_claude_login_dir() {
  local mode dir
  read -r _ mode _ _ _ _ _ dir _ <<<"$(spl_claude_login_mode_line)"
  [[ "$mode" == backup && "$dir" == /* ]] && echo "$dir"
  return 0
}

spl_claude_login_wk() {
  local wk="$1" mode bpct
  read -r _ mode _ _ _ _ bpct _ <<<"$(spl_claude_login_mode_line)"
  [[ "$mode" == backup && "$bpct" =~ ^[0-9]{1,3}$ ]] || { echo "$wk"; return 0; }
  wk="$(tr ',' '\n' <<<"$wk" | grep -v '^claude:' | paste -sd, -)"
  echo "claude:$bpct${wk:+,$wk}"
}

spl_claude_login_scope() {
  local mode own
  read -r _ mode own _ <<<"$(spl_claude_login_mode_line)"
  [[ "$own" =~ ^acct-[0-9a-f]{8}$ ]] || return 0
  printf ' acct=%s%s' "$own" "$([[ "$mode" == backup ]] && echo ' lm=backup')"
}
