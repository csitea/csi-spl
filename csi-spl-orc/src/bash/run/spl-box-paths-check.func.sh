#!/bin/bash
#------------------------------------------------------------------------------
# @description Report every path of this box that is not the fleet's one path
# @description for it (SPL-9202, spec 058 section 11.7; owner HUM-10, t1
# @description db3b180a, msg 66c3de08: "unify the paths used as much as possible
# @description and keep them as simple as possi ble"). Report only: it changes
# @description nothing, and a finding is a line, never a failure. The one path
# @description of each root, the same on every box:
# @description   code      /opt/<org>/<app>
# @description   worktrees /opt/<org>/<app>-wt
# @description   state     /var/<org>/<app>
# @description   spool     /var/<org>/<app>/spool/bin/spool
# @description Read: what spl_run_paths and spl_spool_bin answer here (so box.env,
# @description the cnf row and the tree this runs from), then, for each OS user of
# @description box.env and the running one (home from getent), the checkouts in
# @description <home>/.spool, the spool in <home>/.local/bin, the per-env spool
# @description copies of the cloud state, and the code trees the crontab runs from.
# @description One line each: OK, OTHER <what> <path> (want <path>), or UNREAD
# @description when this user may not read it: UNREAD is never counted as OK.
# @description On another box: box-exec.sh --box <box> box-paths.
# @param BOX_PATHS_ROOT (optional, tests) - a dir that stands in for / of the wanted paths
# @param BOX_PATHS_USERS (optional) - the OS users to read, space separated, default those of box.env and the running one
# @param BOX_PATHS_HOMES (optional, tests) - "<user>=<home> ..." instead of getent
# @param BOX_PATHS_CRONTAB (optional, tests) - the crontab binary, default crontab
# @return 0 the report was printed, whatever it found; 1 this box's paths cannot be derived
# @example ./run -a do_spl_box_paths_check
#------------------------------------------------------------------------------
do_spl_box_paths_check() {
  local app org root="${BOX_PATHS_ROOT:-}" code state u h n_other=0 n_unread=0 users
  app="$(basename "$PROJ_PATH")"; app="${app%-orc}"; org="${app%%-*}"
  declare -F spl_run_paths >/dev/null || source "$PROJ_PATH/lib/bash/funcs/spl-run-paths.func.sh" || return 1
  code="${root}/opt/$org/$app"; state="${root}/var/$org/$app"
  # the box's own answer, not one a caller exported
  unset SPL_ORG_DIR SPL_VAR_APP_DIR SPL_VAR_ORG_DIR SPL_WT_ROOT SPL_WT_ROOTS SPL_DESK_DIR
  spl_run_paths || { do_log "FATAL box-paths: this box's paths cannot be derived (named above)"; return 1; }
  _bpc_is code "${SPL_DESK_DIR%-desk-cron}" "$code"
  _bpc_is worktrees "$SPL_WT_ROOT" "$code-wt"
  _bpc_is state "$SPL_VAR_APP_DIR" "$state"
  _bpc_is spool "$(SPOOL_BIN='' spl_spool_bin)" "$state/spool/bin/spool"
  users="${BOX_PATHS_USERS:-$(_bpc_users)}"
  for u in $users; do
    h="$(_bpc_home "$u")"
    if [[ -z "$h" ]]; then _bpc_unread "home of $u"
    else
      _bpc_checkouts "$u" "$h" "$code"
      _bpc_spools "$u" "$h" "$app" "$state/spool/bin/spool"
    fi
    _bpc_crontab "$u" "$app" "$code"
  done
  if ((n_other + n_unread)); then echo "box-paths: OTHER $n_other, UNREAD $n_unread (report only, nothing changed)"
  else echo "box-paths: OK every path is the fleet's"; fi
}

# _bpc_is <what> <path> <want>: one OK or OTHER line, counted in the caller's
# n_other (the counters are the action's locals).
_bpc_is() {
  if [[ "$2" == "$3" ]]; then echo "OK $1 $2"; return 0; fi
  n_other=$((n_other + 1)); echo "OTHER $1 $2 (want $3)"
}
_bpc_unread() { n_unread=$((n_unread + 1)); echo "UNREAD $1"; }

# _bpc_users: the running user, the owner of the spool root (the box user when
# box.env names none, as spool-env.inc.sh) and the OS users box.env names.
_bpc_users() {
  local k
  { id -un; stat -c %U "${SPOOL_LIVE_ROOT:-${SPOOL_ROOT:-/var/spool-hub}}" 2>/dev/null | grep -vE '^(root|UNKNOWN)$'
    for k in SPOOL_BOX_USER SPOOL_AGENT_USER SPOOL_DESK_USER SPOOL_GIT_USER; do
      (unset "$k"; SPOOL_LIVE_ROOT="${SPOOL_LIVE_ROOT:-${SPOOL_ROOT:-/var/spool-hub}}" spl_box_key "$k"); echo
    done; } | awk 'NF && !seen[$0]++' | paste -sd' '
}

_bpc_home() {
  local p
  if [[ -n "${BOX_PATHS_HOMES:-}" ]]; then
    for p in $BOX_PATHS_HOMES; do [[ "${p%%=*}" == "$1" ]] && { echo "${p#*=}"; return 0; }; done
    return 0
  fi
  getent passwd "$1" | cut -d: -f6
}

# _bpc_as <user> <cmd...>: as that user; a user this one may not become: rc 1.
_bpc_as() {
  local u="$1"; shift
  if [[ "$u" == "$(id -un)" || -n "${BOX_PATHS_HOMES:-}" ]]; then "$@"; else sudo -n -u "$u" "$@"; fi
}

# _bpc_checkouts <user> <home> <code>: a clone or worktree right under
# <home>/.spool is a second code root.
_bpc_checkouts() {
  local out d
  out="$(_bpc_as "$1" sh -c '[ -d "$1" ] || exit 0; [ -r "$1" ] && [ -x "$1" ] || exit 9
    for d in "$1"/*/; do [ -e "$d.git" ] && printf "%s\n" "${d%/}"; done; exit 0' _ "$2/.spool" 2>/dev/null)" ||
    { _bpc_unread "$2/.spool"; return 0; }
  while IFS= read -r d; do [[ -z "$d" ]] || _bpc_is checkout "$d" "$3"; done <<<"$out"
}

# _bpc_spools <user> <home> <app> <want>: the spool the user's PATH finds and
# the per-env copies; a link to the one copy is that copy.
_bpc_spools() {
  local out l
  out="$(_bpc_as "$1" sh -c '[ ! -e "$1" ] || [ -x "$1" ] || exit 9
    for f in "$1/bin/spool" "$1/share/$2/cloud"/*/bin/spool; do
      [ -e "$f" ] && printf "%s\t%s\n" "$f" "$(readlink -f "$f")"; done; exit 0' _ "$2/.local" "$3" 2>/dev/null)" ||
    { _bpc_unread "$2/.local"; return 0; }
  while IFS= read -r l; do
    [[ -n "$l" ]] || continue
    if [[ "${l#*$'\t'}" == "$(readlink -m "$4")" ]]; then _bpc_is "spool-copy ${l%%$'\t'*} ->" "$4" "$4"
    else _bpc_is spool-copy "${l%%$'\t'*}" "$4"; fi
  done <<<"$out"
}

# _bpc_crontab <user> <app> <code>: each code tree a live crontab line runs
# from, once: the one clone and its -desk-cron worktree are the fleet's.
_bpc_crontab() {
  local cron="${BOX_PATHS_CRONTAB:-crontab}" out rc=0 t
  out="$(_bpc_as "$1" env LC_ALL=C "$cron" -l 2>&1)" || rc=$?
  if ((rc)); then
    [[ "$out" == *"no crontab for"* ]] || _bpc_unread "crontab of $1"
    return 0
  fi
  while IFS= read -r t; do
    [[ -n "$t" ]] || continue
    if [[ "$t" == "$3-desk-cron" ]]; then _bpc_is "crontab of $1" "$t" "$t"
    else _bpc_is "crontab of $1" "$t" "$3"; fi
  done < <(grep -vE '^[[:space:]]*(#|$)' <<<"$out" |
    grep -oE "/[A-Za-z0-9._/-]*/$2-(orc|utl|iac|api|wui)/src/" | sed -E "s#/$2-(orc|utl|iac|api|wui)/src/\$##" | sort -u)
}
