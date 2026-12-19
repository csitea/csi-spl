#!/usr/bin/env bash
# spool_env_resolve in a seat: the box user and its tmux socket survive the
# `su --pty - <agent user>` hop (SPL-8622).
#
# Why: a seat's CLI starts in the agent user's login shell, which drops
# SPOOL_BOX_USER and SPOOL_TMUX_SOCKET. spool_env_resolve then took the spool
# root's owner, and on a box where that root is not the box user's it fell
# back to the caller: the agent user and its own empty tmux. spool-send.sh
# found the caller in no pane of that server and refused every send from the
# seat ("tmux, in no pane of its own"; found 2026-12-19, msg 93f571fd).
#
#   1. the launch line carries both under seat names, and resolve takes them
#   2. a seat started before that: the box user is the owner of the directory
#      of its <KIND>_TMUX_SOCK, and that socket is the one
#   3. controls: explicit values win, no seat vars keeps the spool root's
#      owner, and SPOOL_TEST=1 ignores the seat vars (a test keeps its sandbox)
#
# The owners are faked with a `stat` function: a test cannot chown.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox

SOCKDIR="$T_TMP/tmux-box"; mkdir -p "$SOCKDIR"
ROOT="$T_TMP/agent-owned-root"; mkdir -p "$ROOT"
export STAT_FAKE_SOCKDIR="$SOCKDIR" STAT_FAKE_ROOT="$ROOT"

# A seat env: the sandbox's own values and the test flag gone, as after su -.
resolve() {  # VAR=VALUE... -> "<box user>|<socket>"
  env -u SPOOL_BOX_USER -u SPOOL_TMUX_SOCKET -u SPOOL_TEST -u SPOOL_BOX_ENV \
    -u SPOOL_FLEET_ROOT SPOOL_ROOT="$ROOT" SPOOL_ENV_NO_BINS=1 "$@" bash -c '
    stat() { case "${*: -1}" in
      "$STAT_FAKE_SOCKDIR") echo boxuser ;; "$STAT_FAKE_ROOT") echo agentuser ;;
      *) command stat "$@" ;; esac; }
    . "$1/lib/spool-env.inc.sh"; spool_env_resolve >/dev/null 2>&1
    printf "%s|%s" "$SPOOL_BOX_USER" "$SPOOL_TMUX_SOCKET"' _ "$T_FEAT"
}

# --- 1 ---------------------------------------------------------------------------
eq "1. a seat with SPOOL_SEAT_BOX_USER and SPOOL_SEAT_TMUX_SOCKET resolves both" \
  "boxuser|$SOCKDIR/default" \
  "$(resolve SPOOL_SEAT_BOX_USER=boxuser SPOOL_SEAT_TMUX_SOCKET="$SOCKDIR/default")"
eq "1. ... the carried user wins over the socket dir's owner" \
  "carried|$SOCKDIR/default" \
  "$(resolve SPOOL_SEAT_BOX_USER=carried SPOOL_SEAT_TMUX_SOCKET="$SOCKDIR/default")"

# --- 2 ---------------------------------------------------------------------------
eq "2. an older claude seat: CLE_TMUX_SOCK names the socket, its dir's owner the box user" \
  "boxuser|$SOCKDIR/default" "$(resolve CLE_TMUX_SOCK="$SOCKDIR/default")"
eq "2. ... and a mistral seat (MISTRAL_TMUX_SOCK, no legacy prefix)" \
  "boxuser|$SOCKDIR/default" "$(resolve MISTRAL_TMUX_SOCK="$SOCKDIR/default")"
eq "2. ... an empty pane var is skipped" \
  "boxuser|$SOCKDIR/default" "$(resolve AGY_TMUX_SOCK= CLE_TMUX_SOCK="$SOCKDIR/default")"

# --- 3 ---------------------------------------------------------------------------
eq "3. CONTROL: an explicit SPOOL_BOX_USER and SPOOL_TMUX_SOCKET win" \
  "pinned|/pinned/sock" \
  "$(resolve SPOOL_BOX_USER=pinned SPOOL_TMUX_SOCKET=/pinned/sock SPOOL_SEAT_BOX_USER=boxuser SPOOL_SEAT_TMUX_SOCKET="$SOCKDIR/default")"
got="$(resolve)"
eq "3. CONTROL: no seat vars keeps the spool root's owner (the old guess)" agentuser "${got%%|*}"
got="$(resolve SPOOL_TEST=1 SPOOL_SEAT_BOX_USER=boxuser SPOOL_SEAT_TMUX_SOCKET="$SOCKDIR/default")"
eq "3. CONTROL: under SPOOL_TEST=1 the seat vars are ignored (sandbox socket)" \
  "agentuser|$ROOT/.spool-test-no-tmux.sock" "$got"

t_done
