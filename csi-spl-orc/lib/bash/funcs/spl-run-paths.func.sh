#!/bin/bash
#------------------------------------------------------------------------------
# @description The box paths an action needs, derived at run time from where
# @description this tree sits, never written in code or in the cnf (owner
# @description HUM-10, t1 #refactoring: "There should be no paths in the
# @description configuration files"; SPL-5527, spec 011).
# @description run.sh (do_set_vars) derives APP_PATH, ORG_PATH, BASE_PATH and
# @description VAR_DIR from the real path of ./run. In an agent worktree
# @description (<org dir>/<app>-wt/<id>) those read one level off, so these
# @description helpers start from the MAIN checkout of the repo (the parent
# @description of git's common dir), the same answer in every worktree:
# @description   spl_main_checkout  <base>/<org>/<app>, the shared clone
# @description   SPL_ORG_DIR        <base>/<org>, the org's repos
# @description   SPL_VAR_APP_DIR    <var>/<org>/<app>, state and logs
# @description   SPL_VAR_ORG_DIR    <var>/<org>, the org's state
# @description   SPL_WT_ROOT        the root NEW lane worktrees go to: this
# @description                      box's cnf env.box.lane_wt_root_by_box
# @description                      row (spl_wt_root_cnf, SPL-8353), else
# @description                      <main checkout>-wt
# @description   SPL_WT_ROOTS       every root a lane worktree may sit under,
# @description                      colon separated: SPL_WT_ROOT, then
# @description                      <main checkout>-wt when it differs (the
# @description                      lanes made before the row; spl_wt_roots)
# @description   SPL_DESK_DIR       <main checkout>-desk-cron
# @description One box.env key per root (SPL-9202, spec 058 section 11.7), an
# @description absolute path, else a FATAL: SPL_CODE_ROOT is the shared clone
# @description every path above starts from (spl_code_root), SPL_WT_ROOT the
# @description lane worktrees' root (it wins over the cnf row), SPL_VAR_APP_DIR
# @description the state, SPOOL_SHARED_BIN the spool binary (spl_spool_bin).
# @description With no key a box keeps the paths it had.
# @description <var>/<org>/<app> is this box's SPL_VAR_APP_DIR of box.env when
# @description it names one; else run.sh's rule <base>/../var for a tree in the
# @description canonical layout <root>/opt/<org>/<app>; else, for a checkout
# @description anywhere else (a home, SPL-9201), /var/<org>/<app> with the names
# @description taken from the module dirs, never from the path (spl_state_dir).
# @description A cnf value carries the
# @description tokens ${SPL_ORG_DIR} / ${SPL_VAR_APP_DIR}; its reader expands
# @description them with spl_cnf_path_expand (a literal replace, never eval).
# @description Each SPL_* var keeps an env override of the same name.
# @example spl_run_paths && echo "$SPL_WT_ROOT"
#------------------------------------------------------------------------------

# _spl_run_paths_top -> the checkout this file sits in
# (<top>/csi-spl-orc/lib/bash/funcs): the last resort of spl_main_checkout,
# so a script that sources an action without ./run (a cron such as
# file-stream-follow-cron.sh) still derives every path. SPL_RUN_PATHS_TOP
# set (even empty) overrides it. -P resolves symlinks, as run.sh's abs_path
# does. A function, not a top-level assignment: a file with only
# definitions gets lazy stubs from the orc ./run index (spec 027,
# run-eager-files.tst.sh); BASH_SOURCE[0] in a function is its own file.
_spl_run_paths_top() {
  if [[ -n "${SPL_RUN_PATHS_TOP+x}" ]]; then printf '%s\n' "$SPL_RUN_PATHS_TOP"; return 0; fi
  (cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." 2>/dev/null && pwd -P)
}

# spl_main_checkout -> the main checkout of the git tree whose top is
# dir = APP_PATH, else PROJ_PATH/.. (run.sh's PROJ_PATH is
# <top>/csi-spl-<module>), else the checkout this file sits in. dir itself
# when dir/.git is a directory; for a worktree (dir/.git is a file "gitdir:
# <main>/.git/worktrees/<id>", absolute or relative to dir) its shared
# clone. Read from the file, no git call: git refuses a tree another user
# owns. rc 1 only when no dir is known at all.
spl_main_checkout() {
  local d g
  if [[ -n "${APP_PATH:-}" ]]; then d="$APP_PATH"
  elif [[ -n "${PROJ_PATH:-}" ]]; then d="${PROJ_PATH%/}/.."
  else d="$(_spl_run_paths_top)"; fi
  [[ -n "$d" ]] || return 1
  d="${d%/}"
  [[ "$d" == */.. ]] && d="$(cd "$d" 2>/dev/null && pwd -P)"
  [[ -n "$d" ]] || return 1
  if [[ -f "$d/.git" ]]; then
    IFS= read -r g <"$d/.git" 2>/dev/null || g=""
    g="${g#gitdir: }"
    [[ -n "$g" && "$g" != /* ]] && g="$d/$g"
    [[ "$g" == /*/.git/worktrees/* ]] && { g="${g%%/.git/worktrees/*}"; printf '%s\n' "$(cd "$g" 2>/dev/null && pwd -P || printf '%s' "$g")"; return 0; }
  fi
  printf '%s\n' "$d"
}

# spl_path_key <KEY>: the path box.env gives KEY, no trailing slash; nothing
# when it has no such line. The file only, never the environment: an exported
# SPL_* of another tree must not answer for this box. A value that is not an
# absolute path is a FATAL, rc 1.
spl_path_key() {
  local v
  declare -F spl_box_key >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-cloud-cnf.func.sh"
  v="$(unset "$1"; SPOOL_LIVE_ROOT="${SPOOL_LIVE_ROOT:-${SPOOL_ROOT:-/var/spool-hub}}" spl_box_key "$1")"
  [[ -n "$v" ]] || return 0
  [[ "$v" =~ ^/[A-Za-z0-9._/-]+$ && "$v" != *"/.."* ]] ||
    { echo "FATAL box config $1 must be an absolute path, got '$v'" >&2; return 1; }
  printf '%s\n' "${v%/}"
}

# spl_code_root <main> -> the box's one shared clone: SPL_CODE_ROOT of box.env,
# else <main>, the main checkout of the running tree. A key that names no
# checkout is a FATAL, rc 1: every root below would follow it.
spl_code_root() {
  local v
  v="$(spl_path_key SPL_CODE_ROOT)" || return 1
  [[ -z "$v" || -e "$v/.git" ]] || { echo "FATAL box config SPL_CODE_ROOT is no git checkout: '$v'" >&2; return 1; }
  printf '%s\n' "${v:-${1%/}}"
}

# spl_spool_bin [candidate...] -> the spool binary to run: SPOOL_BIN of the
# environment, SPOOL_SHARED_BIN of box.env (the box's one copy), the first
# executable candidate (what the caller ran before the key), the spool on PATH,
# ~/.local/bin/spool, else the bare name. A key that names nothing executable
# is one WARN, and the next in the order is taken.
spl_spool_bin() {
  local v
  [[ -n "${SPOOL_BIN:-}" ]] && { printf '%s\n' "$SPOOL_BIN"; return 0; }
  v="$(spl_path_key SPOOL_SHARED_BIN)" || v=""
  [[ -z "$v" || -x "$v" ]] || echo "WARN box config SPOOL_SHARED_BIN is not executable: '$v'" >&2
  for v in "$v" "$@" "$(command -v spool 2>/dev/null)" "${HOME:-}/.local/bin/spool"; do
    [[ -n "$v" && -x "$v" ]] && { printf '%s\n' "$v"; return 0; }
  done
  printf 'spool\n'
}

# spl_state_dir <main> -> <var>/<org>/<app> of the main checkout <main>, the
# order as in the header. A box.env value that is not an absolute path is a
# FATAL, rc 1: a wrong state dir is worse than none. The /var default is the
# live box's: a test (SPOOL_TEST=1) and a CI runner (GITHUB_ACTIONS), which is
# no box, never get it and keep the path rule.
# SPL_VAR_ROOT stands in for /var.
spl_state_dir() {
  local main="${1%/}" org base v app=""
  org="${main%/*}"; base="${org%/*}"
  v="$(spl_path_key SPL_VAR_APP_DIR)" || return 1
  [[ -z "$v" ]] || { printf '%s\n' "$v"; return 0; }
  if [[ "$base" != */opt && ( "${SPOOL_TEST:-}${GITHUB_ACTIONS:-}" == "" || -n "${SPL_VAR_ROOT:-}" ) ]]; then
    for app in "$main"/*-orc; do [[ -d "$app" ]] && break; app=""; done
    app="${app##*/}"; app="${app%-orc}"
  fi
  if [[ -n "$app" ]]; then printf '%s/%s/%s\n' "${SPL_VAR_ROOT:-/var}" "${app%%-*}" "$app"
  else printf '%s\n' "${base%/*}/var/${org##*/}/${main##*/}"; fi
}

# spl_run_paths: export SPL_ORG_DIR, SPL_VAR_APP_DIR, SPL_VAR_ORG_DIR
# (<var>/<org>, org state), SPL_WT_ROOT, SPL_WT_ROOTS and SPL_DESK_DIR (one
# already set is kept; an SPL_WT_ROOT from the env is the only root, so a
# test's own root never reads the box's lanes). rc 1 when no tree is known.
spl_run_paths() {
  local main st wt=""
  main="$(spl_main_checkout)" && main="$(spl_code_root "$main")" || return 1
  : "${SPL_ORG_DIR:=${main%/*}}"
  if [[ -z "${SPL_VAR_APP_DIR:-}" || -z "${SPL_VAR_ORG_DIR:-}" ]]; then
    st="$(spl_state_dir "$main")" || return 1
    : "${SPL_VAR_APP_DIR:=$st}"
    : "${SPL_VAR_ORG_DIR:=${st%/*}}"
  fi
  if [[ -z "${SPL_WT_ROOT:-}" ]]; then
    wt="$(spl_wt_roots "$main")" || return 1
    SPL_WT_ROOT="${wt%%$'\n'*}"
    SPL_WT_ROOTS="${wt//$'\n'/:}"
  fi
  # an SPL_WT_ROOTS that does not start with SPL_WT_ROOT came from another
  # tree or env: the one root then is SPL_WT_ROOT
  [[ "${SPL_WT_ROOTS:-}" == "$SPL_WT_ROOT" || "${SPL_WT_ROOTS:-}" == "$SPL_WT_ROOT:"* ]] || SPL_WT_ROOTS="$SPL_WT_ROOT"
  : "${SPL_DESK_DIR:=${main}-desk-cron}"
  export SPL_ORG_DIR SPL_VAR_APP_DIR SPL_VAR_ORG_DIR SPL_WT_ROOT SPL_WT_ROOTS SPL_DESK_DIR
}

# spl_wt_root_cnf <main> -> this box's root for NEW lane worktrees of the main
# checkout <main>: SPL_WT_ROOT of box.env (SPL-9202), else the box's cnf row
# (spl_wt_root_row). Nothing for a repo with no csi-spl-cnf: the key is this
# app's root, not another repo's. A bad key: FATAL, rc 1.
spl_wt_root_cnf() {
  local v
  [[ -n "${1%/}" && -r "${1%/}/csi-spl-cnf/csi-spl/all.env.yaml" ]] || return 0
  v="$(spl_path_key SPL_WT_ROOT)" || return 1
  if [[ -n "$v" ]]; then printf '%s\n' "$v"; else spl_wt_root_row "$1"; fi
}

# spl_wt_root_row <main> -> this box's cnf row (SPL-8353: a box whose / fills
# with lanes puts them on another disk): the row of cnf
# env.box.lane_wt_root_by_box in <main>'s own
# csi-spl-cnf/csi-spl/all.env.yaml whose key is this box's tag,
# box-<first 8 hex of sha256(box name)> (a box the public repo may not name,
# as env.prepush.land_concurrency_by_box), else its box name (spl_box_name).
# The value is a token form: ${SPL_VAR_APP_DIR} and ${SPL_ORG_DIR} expand for
# <main>, so ${SPL_VAR_APP_DIR}-wt is <var>/<org>/<app>-wt, the same
# <base>/<org>/<app>-wt/<id> shape run.sh and resolve-oap read. Prints
# nothing (the root stays <main>-wt) with no cnf file, no row, or a value that
# is not an absolute path once expanded (that one with a WARN on stderr).
spl_wt_root_row() {
  local main="${1%/}" f box tag v st tv='${SPL_VAR_APP_DIR}' to='${SPL_ORG_DIR}'
  f="$main/csi-spl-cnf/csi-spl/all.env.yaml"
  [[ -n "$main" && -r "$f" ]] || return 0
  declare -F spl_box_name >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-desk-box.func.sh" 2>/dev/null || return 0
  box="$(spl_box_name)"; [[ -n "$box" ]] || return 0
  tag="$(printf '%s' "$box" | sha256sum)"; tag="box-${tag:0:8}"
  v="$(awk -v b="$box" -v t="$tag" '
    /^[^ #]/ { e = ($0 ~ /^env:/); x = 0; m = 0; next }
    e && /^  [^ #]/ { x = ($0 ~ /^  box:/); m = 0; next }
    !x || /^[ ]*(#.*)?$/ { next }
    /^    [^ ]/ { m = ($0 ~ /^    lane_wt_root_by_box:[ ]*(#.*)?$/); next }
    m && /^      [^ ]/ {
      l = $0; sub(/[ ]+#.*$/, "", l); sub(/^[ ]+/, "", l)
      k = l; sub(/:.*/, "", k); gsub(/["\047]/, "", k)
      w = l; sub(/^[^:]*:[ ]*/, "", w); gsub(/["\047]/, "", w); sub(/[ ]+$/, "", w)
      if (k == t) tv = w; else if (k == b) bv = w }
    END { print (tv != "" ? tv : bv) }' "$f" 2>/dev/null)"
  [[ -n "$v" ]] || return 0
  if [[ "$v" == *"$tv"* ]]; then st="$(spl_state_dir "$main")" || return 0; v="${v//"$tv"/$st}"; fi
  v="${v//"$to"/${main%/*}}"
  v="${v%/}"
  if [[ ! "$v" =~ ^/[A-Za-z0-9._/-]+$ || "$v" == *"/.."* || "$v" == "$main" ]]; then
    echo "WARN cnf env.box.lane_wt_root_by_box for this box is not an absolute path once expanded ('$v'): new lane worktrees stay under $main-wt" >&2
    return 0
  fi
  printf '%s\n' "$v"
}

# spl_wt_roots <main> -> every root a lane worktree of <main> may sit under,
# one per line, each once: the root of new lanes (spl_wt_root_cnf) first, then
# the box's cnf row and <main>-wt, where the lanes made before the key or the
# row stay until the disk sweep removes them.
spl_wt_roots() {
  local main="${1%/}" r row=""
  [[ -n "$main" ]] || return 1
  r="$(spl_wt_root_cnf "$main")" || return 1
  [[ -z "$r" ]] || row="$(spl_wt_root_row "$main" 2>/dev/null)"
  printf '%s\n' "$r" "$row" "$main-wt" | awk 'NF && !seen[$0]++'
}

# spl_var_app_subdir <var> <sub>: set <var> (the caller's) to
# $SPL_VAR_APP_DIR/<sub> (spl_run_paths). rc 1, <var> untouched, when no
# dir is known; the caller says what that means (FATAL, or nothing to read).
spl_var_app_subdir() {
  [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || return 1
  spl_run_paths && [[ -n "${SPL_VAR_APP_DIR:-}" ]] || return 1
  printf -v "$1" '%s/%s' "$SPL_VAR_APP_DIR" "$2"
}

# spl_cnf_path_expand < lines -> the lines with each ${SPL_ORG_DIR} and
# ${SPL_VAR_APP_DIR} token of a cnf value replaced by its derived value
# (spl_run_paths). A literal replace: no other $ in a value is touched; a
# token that cannot be derived stays, so an absolute-path check refuses it.
spl_cnf_path_expand() {
  spl_run_paths 2>/dev/null || true
  local l o='${SPL_ORG_DIR}' v='${SPL_VAR_APP_DIR}'
  while IFS= read -r l || [[ -n "$l" ]]; do
    [[ -n "${SPL_ORG_DIR:-}" ]] && l="${l//"$o"/$SPL_ORG_DIR}"
    [[ -n "${SPL_VAR_APP_DIR:-}" ]] && l="${l//"$v"/$SPL_VAR_APP_DIR}"
    printf '%s\n' "$l"
  done
}
