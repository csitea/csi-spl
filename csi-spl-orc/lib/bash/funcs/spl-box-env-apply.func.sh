#!/bin/bash
#------------------------------------------------------------------------------
# spl_box_env_apply: the box-level settings a desk action needs on a box whose
# layout is not the default one, read from the box config instead of typed by
# hand on every run (SPL-7870). A fleet box that keeps its own spool root and
# workspace base in its home needed four values set by hand before any desk
# action did the right thing; without SPL_WS_BASE a run read the cnf base's
# claim and treated the box as another workspace's.
#   SPL_WS_BASE        the workspace claim base (spl_box_ws_base)
#   SPOOL_TMUX_SOCKET  the tmux socket the live agents run on
#   SPOOL_FLEET_ROOT   the harness spool root a cross-box DM is copied into
#   SPL_GO_BIN         a dir holding the `go` the spool build uses: put first
#                      on PATH (the box's default go may be too old)
# Each is read with spl_box_key (the environment, else $SPOOL_BOX_ENV, else
# <live spool root>/box.env; under SPOOL_TEST=1 only a named SPOOL_BOX_ENV).
# A value set in the environment always wins and is not logged; one taken from
# the file is exported and logged once. A leading ~/ is the caller's $HOME.
# A value that is not an absolute path, or an SPL_GO_BIN with no executable
# `go`, is a FATAL: a wrong base is worse than none.
# The keys are written with box-config.sh (SPOOL_BOX_ENV_KEYS).
#------------------------------------------------------------------------------
spl_box_env_apply() {
  local k v from
  for k in SPL_WS_BASE SPOOL_TMUX_SOCKET SPOOL_FLEET_ROOT SPL_GO_BIN; do
    from="environment"; [[ -n "${!k:-}" ]] || from="box config"
    v="$(spl_box_key "$k")"
    [[ -n "$v" ]] || continue
    [[ "$v" == \~/* ]] && v="$HOME/${v#\~/}"
    [[ "$v" == /* ]] || { do_log "FATAL box config $k must be an absolute path, got: '$v'"; return 1; }
    if [[ "$k" == SPL_GO_BIN ]]; then
      [[ -x "$v/go" ]] || { do_log "FATAL box config SPL_GO_BIN=$v holds no executable go"; return 1; }
      [[ ":$PATH:" == ":$v:"* ]] || PATH="$v:$PATH"
      export PATH
    fi
    printf -v "$k" '%s' "$v"
    export "${k?}"
    [[ "$from" == "box config" ]] && do_log "INFO $k=$v (box config ${SPOOL_BOX_ENV:-box.env})"
  done
  return 0
}
