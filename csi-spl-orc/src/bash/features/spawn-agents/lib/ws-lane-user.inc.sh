#!/usr/bin/env bash
# ws-lane-user.inc.sh - an agy lane of a customer's workspace runs on that
# workspace's own agy sign-in or not at all (spec 159 5.3, SPL-10374). Sourced
# by spawn-core.inc.sh and restore-core.inc.sh, after spool-env.inc.sh.
#
# agy reads its login from the HOME of the user it runs as, and a launcher
# takes that user from SPOOL_AGENT_USER. On a fleet box that is the fleet's
# agent user, so a lane with a `Workspace: <W>` line ran on the fleet's login.
# ws_lane_user names the OS user such a lane starts as (SPL-10381), from the
# box's binding below; ws_lane_refusal then judges the start, whoever set the
# user: a start with the wrong one is refused.
#
# "Hosted on this box" is the box's own binding, never a brief's word:
#   <fleet_workspace_base>/<W>/claim names W, its home is <that dir>/<W>
#     (do_spl_fleet_ws_host)
#   <workspace_base>/claim names W, its home is <workspace_base>/<W>
#     (do_spl_box_workspace_setup, a private VM)
# and W's OS user is the owner of that home.

# _wlu_bases: sets WLU_WB (workspace_base) and WLU_FB (fleet_workspace_base);
# 1 = they do not read. Under SPOOL_TEST=1 the cnf is never read, only
# SPL_WS_BASE and SPL_FLEET_WS_BASE.
_wlu_bases() {
  local PROJ_PATH APP_PATH
  PROJ_PATH="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../../.." && pwd)" || return 1
  # shellcheck disable=SC2034  # read by spl_box_ws_cnf
  APP_PATH="${PROJ_PATH%/*}"
  # shellcheck source=../../../../../lib/bash/funcs/spl-box-workspace.func.sh
  . "$PROJ_PATH/lib/bash/funcs/spl-box-workspace.func.sh" || return 1
  WLU_WB="$(spl_box_ws_base)" WLU_FB="${SPL_FLEET_WS_BASE:-}"
  [ "${SPOOL_TEST:-}" = 1 ] && return 0
  [ -n "$WLU_FB" ] || WLU_FB="$(spl_box_ws_cnf fleet_workspace_base)"
  # a private VM has no yq: its claim under SPL_WS_BASE is enough
  { [ -n "$WLU_WB" ] && [ -n "$WLU_FB" ]; } || [ -s "${WLU_WB:-/nonexistent}/claim" ]
}

# _wlu_hosted: "<workspace> <OS user> <home>" per workspace hosted here.
_wlu_hosted() {
  local c w h
  for c in ${WLU_WB:+"$WLU_WB/claim"} ${WLU_FB:+"$WLU_FB"/*/claim}; do
    [ -s "$c" ] || continue
    w="$(head -n 1 "$c" | tr -d '[:space:]')" h="${c%/claim}/$w"
    printf '%s %s %s\n' "$w" "$(stat -c %U "$h" 2>/dev/null || echo '?')" "$h"
  done
}

# ws_lane_hash WORKSPACE: how a box's load row names a workspace, 12 hex digits
# of its slug's sha256: everyone who reads the lane map reads that row.
ws_lane_hash() { printf '%s' "$1" | sha256sum | cut -c1-12; }

# ws_lane_report: the workspaces hosted here, for that row (SPL-10382):
# "<hash>:<y|n|?>,..." by their agy sign-in, "-" = none. "?" = no answer; alone
# in the list: a claim or its directory does not read. About 10 s at most.
ws_lane_report() {
  local WLU_WB="" WLU_FB="" d w u h a out="" lost="" end=$((SECONDS + 6))
  _wlu_bases || { echo '?'; return 0; }
  for d in ${WLU_WB:+"$WLU_WB"} ${WLU_FB:+"$WLU_FB" "$WLU_FB"/*}; do
    [ ! -d "$d" ] || { [ -r "$d" ] && [ -x "$d" ]; } || lost=',?'
    [ ! -e "$d/claim" ] || { [ -s "$d/claim" ] && [ -r "$d/claim" ]; } || lost=',?'
  done
  while read -r w u h; do
    [[ "$w" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { lost=',?'; continue; }
    a='?'; [ "$SECONDS" -ge "$end" ] || a="$(_wlu_signed_in "$u" "$h")"
    out+=",$(ws_lane_hash "$w"):$a"
  done < <(_wlu_hosted 2>/dev/null)
  out+="$lost"; out="${out#,}"
  printf '%s\n' "${out:--}"
}

# _wlu_signed_in USER HOME: y, n or "?". It looks for the login files as USER
# and reads none; no login shell, no agy, so nothing signs in or refreshes.
_wlu_signed_in() {
  local r; local -a as=(sudo -n -H -u "$1")
  # shellcheck source=agy-login.inc.sh
  . "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/agy-login.inc.sh" || { echo '?'; return 0; }
  [ "$1" != "$(id -un)" ] || as=()
  # shellcheck disable=SC2016  # the positionals expand in the inner shell
  r="$(timeout -k 1 3 "${as[@]}" sh -c '[ "$HOME" = "$1" ] || exit 1; if (eval "$2") >/dev/null; then echo y; else echo n; fi' \
    _ "$2" "$(spool_agy_login_sh)" </dev/null 2>/dev/null)"
  case "$r" in y|n) echo "$r" ;; *) echo '?' ;; esac
}

# ws_lane_refusal KIND TENANT: 0 = this start may go on. 1 = refused, the
# reason on stdout. TENANT is the lane's workspace ("" = the brief names none:
# then the spool root's own, SPOOL_FLEET_TENANT). Only agy is judged.
ws_lane_refusal() {
  local t="${2:-}" au="${SPOOL_AGENT_USER:-}" WLU_WB="" WLU_FB="" all w u h user="" home="" out
  [ "$1" = agy ] || return 0
  if ! _wlu_bases; then
    [ -n "$t" ] || return 0
    echo "the workspaces hosted on this box do not read (cnf env.box), so a lane of workspace '$t' cannot be given its own agy sign-in"; return 1
  fi
  t="${t:-${SPOOL_FLEET_TENANT:-}}" all="$(_wlu_hosted)"
  while read -r w u h; do
    [ -n "$w" ] && [ "$w" = "$t" ] && user="$u" home="$h"
  done <<<"$all"
  if [ -z "$user" ]; then
    while read -r w u h; do
      [ -n "$w" ] && [ "$u" = "$au" ] || continue
      echo "'$au' is the OS user of workspace '$w': a lane of '${t:-no workspace}' never runs on that workspace's agy sign-in"; return 1
    done <<<"$all"
    return 0
  fi
  if [ "$user" != "$au" ]; then
    echo "workspace '$t' is hosted on this box: its agy lane runs as its own OS user '$user', never as '${au:-?}' on another agy sign-in"; return 1
  fi
  # asked as the launch asks it: that user's login shell and its HOME
  out="$(spool_agent_exec "echo wlu-home=\"\$HOME\"; { $(spool_agy_login_probe); } >/dev/null && echo wlu-login=yes" </dev/null 2>/dev/null)"
  if ! grep -qxF "wlu-home=$home" <<<"$out"; then
    echo "a login shell of '$au' does not have the home of workspace '$t' ($home), so agy would read another sign-in"; return 1
  fi
  grep -qx 'wlu-login=yes' <<<"$out" && return 0
  echo "workspace '$t' has no agy sign-in on this box: a person of the workspace signs in to agy first; no other sign-in is used"; return 1
}

# ws_lane_user KIND TENANT: "<OS user> <home>" when an agy lane whose brief
# names TENANT starts as that workspace's user here; 1 = the user stays. A
# start already set to ANOTHER hosted workspace's user is not moved: refused.
ws_lane_user() {
  local WLU_WB="" WLU_FB="" w u h own=""
  { [ "$1" = agy ] && [ -n "${2:-}" ] && _wlu_bases; } || return 1
  while read -r w u h; do
    if [ "$w" = "$2" ]; then own="$u $h"; elif [ "$u" = "${SPOOL_AGENT_USER:-}" ]; then return 1; fi
  done < <(_wlu_hosted)
  [[ "$own" =~ ^[a-z_][a-z0-9_-]{0,31}\ / && "$own" != root\ * ]] || return 1
  printf '%s\n' "$own"
}

# ws_lane_tenant ID: the workspace of a lane that ran: the brief it was started
# with, else the one its issue was filed in; nothing when neither names one.
ws_lane_tenant() {
  local d="${SPOOL_ROOT}/$1"
  wr_tenant_of_brief "$d/lifetime/brief.md" || wr_tenant_of_brief "$d/brief.md" ||
    cut -f1 "$d/lifetime/issue-tenant" 2>/dev/null | sed -n 1p
}

# ws_lane_bin: the agy that the workspace's user runs, nothing when it has none.
# Its home is closed to the box user, so that user's own login shell looks.
ws_lane_bin() {
  # shellcheck disable=SC2016  # $HOME and $PATH are the hop's
  spool_agent_exec 'PATH="$HOME/.local/bin:$PATH"; command -v agy' </dev/null 2>/dev/null | grep '^/' | tail -n 1
}

# ws_lane_put SRC DST FILE...: the lane's dirs DST/{inbox,outbox,archive,lifetime}
# in the workspace's own spool root, and the FILEs of SRC that exist copied to
# DST/lifetime, all made by the workspace's user. It cannot enter the fleet's
# spool root, and opening that one would show it every other lane.
ws_lane_put() {
  local src="$1" dst="$2" f; local -a fs=(); shift 2
  for f in "$@"; do [ -r "$src/$f" ] && fs+=("$f"); done
  [ "${#fs[@]}" -gt 0 ] || return 1
  # shellcheck disable=SC2016  # $1 expands in the inner shell
  (set -o pipefail; tar -C "$src" -cf - -- "${fs[@]}" | spool_as_agent sh -c \
    'umask 077 && cd / && mkdir -p "$1/inbox" "$1/outbox" "$1/archive" "$1/lifetime" && tar -C "$1/lifetime" -xf -' _ "$dst")
}

# ws_lane_worktree WORKDIR HOME ID BRANCH LIVE REUSE: where the session runs,
# five lines: dir, main checkout, branch, trunk, worktree (the last four empty
# for a dir that is no git checkout with an origin: it runs in it). The workspace's user makes the
# worktree, beside its own checkout in HOME; a checkout outside HOME is refused
# (1, the reason on stdout): it is another's tree. LIVE=0 makes nothing.
ws_lane_worktree() {
  # shellcheck disable=SC2016  # the positionals expand in the inner shell
  spool_as_agent env LC_ALL=C GIT_TERMINAL_PROMPT=0 bash -c '
    no() { echo "$*"; exit 1; }
    cd -- "$1" 2>/dev/null || no "the workspace user cannot enter $1"
    if ! c="$(git rev-parse --path-format=absolute --git-common-dir 2>&1)"; then
      case "$c" in *"not a git repository"*) printf "%s\n\n\n\n\n" "$PWD"; exit 0 ;; esac
      no "git refuses $1: $c"
    fi
    top="$(cd "${c%/.git}" && pwd -P)"; home="$(cd "$2" && pwd -P)" || no "no home $2"
    case "$top" in "$home"/?*) ;; *) no "the checkout $top is outside the home of the workspace ($home): name a checkout of the workspace" ;; esac
    git -C "$top" remote get-url origin >/dev/null 2>&1 || { printf "%s\n\n\n\n\n" "$PWD"; exit 0; }
    def="$(git -C "$top" symbolic-ref --quiet --short refs/remotes/origin/HEAD)"; def="${def#origin/}"; def="${def:-master}"
    wt="$top-wt/$3" br="$4"
    if [ -e "$wt" ]; then
      [ "$6" = 1 ] || no "$wt is already there"
      br="$(git -C "$wt" rev-parse --abbrev-ref HEAD)" || no "$wt is no worktree"
    elif [ "$5" = 1 ]; then
      timeout 60 git -C "$top" fetch -q origin "$def" >/dev/null 2>&1 </dev/null || echo "WARN: fetch in $top failed: the worktree starts from the last fetched origin/$def" >&2
      out="$(git -C "$top" worktree add -q -b "$br" "$wt" "origin/$def" 2>&1)" || no "git worktree add: $out"
    fi
    printf "%s\n" "$wt" "$top" "$br" "$def" "$wt"' _ "$@"
}
