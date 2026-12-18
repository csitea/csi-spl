#!/usr/bin/env bash
# t-home-pane.sh TEST_PID SOCKET - the home pane of t_tmux (lib.inc.sh): the
# placeholder that keeps a test's private tmux server up, and that ends it
# once the test is gone without its EXIT trap (SPL-8400).
#
# Why: a gate's `timeout -k` ends a test with SIGKILL; its t_cleanup never
# runs and the server sits in its own session, out of the gate's process
# group. Its home `sleep 600` pane, a notice strip and that strip's `tail`
# lived on (c-054 3924c02f, 2026-12-18). While the test lives, this pane only
# waits; t_cleanup reaps it with the rest of the server. Once TEST_PID is gone
# (a zombie counts as gone; a pid that now runs another process is told apart
# by its start time), it reaps the server and every process the server's
# panes started, by pid (lib/tmux-server-reap.inc.sh), sparing only itself.
set -uo pipefail
pid="$1" sock="$2"
# "<start ticks>" of a live PID; nothing for a gone pid or a zombie
start_of() {
  local s; s="$(cat "/proc/$1/stat" 2>/dev/null)" || return 1; s="${s##*) }"
  [[ "${s%% *}" != Z ]] && cut -d' ' -f20 <<<"$s"
}
born="$(start_of "$pid")"
while [ -n "$born" ] && [ "$(start_of "$pid")" = "$born" ]; do sleep 1; done
trap '' HUP TERM
# shellcheck source=../../lib/tmux-server-reap.inc.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../lib/tmux-server-reap.inc.sh"
tmux_server_reap "$sock" >/dev/null
