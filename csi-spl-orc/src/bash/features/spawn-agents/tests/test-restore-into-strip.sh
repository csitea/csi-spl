#!/usr/bin/env bash
# SPL-8341: an agent restored into its window's notice strip keeps its window
# at the next message. The seat's own pane was killed (the login check does
# that), the strip kept the window; the restore resumed the agent in the
# strip's pane with the strip's marks still on, and the next message took that
# pane for an old bottom bar and killed it. Two seats ran on with no window on
# 2026-12-17. Stub CLIs (argv0 grok) behind a relay in their own session, a
# private tmux server and spool root.
#   1. the restore takes the strip's pane and takes all four marks off
#   2. two messages in a row leave that pane and the CLI; the first splits a
#      strip of its own, the second uses it
#   3. with a strip beside it, the agent's own pane is the dead pane
#   4. a seat restored before this fix (marks still on) survives two messages
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
# shellcheck source=../../../tests/wait-event.inc.sh
. "$T_REPO/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
t_sandbox
PIDS="$T_TMP/pids"; mkdir -p "$PIDS"
finish() {
  local f p
  for f in "$PIDS"/*; do
    [ -e "$f" ] || continue
    p="$(cat "$f")"; [ -n "$p" ] && kill -KILL "$p" 2>/dev/null
  done
  t_cleanup
}
trap finish EXIT
t_tmux
cat >"$T_TMP/relay.sh" <<'EOS'
#!/usr/bin/env bash
SPOOL_AGENT_ID="$1" setsid bash -c 'trap "" HUP; echo "$$" >"$1"; exec -a grok sleep 600' _ "$PIDS/$1" &
wait
EOS
. "$T_FEAT/lib/spool-env.inc.sh"
. "$T_FEAT/lib/spool-notify.inc.sh"
. "$T_FEAT/lib/spool-poke-queue.inc.sh"
. "$T_FEAT/lib/agent-identity.inc.sh"
# shellcheck source=../../../run/spl-agent-identity-restore.func.sh
PROJ_PATH="$T_REPO/csi-spl-orc" . "$T_REPO/csi-spl-orc/src/bash/run/spl-agent-identity-restore.func.sh"
spool_env_resolve
# shellcheck disable=SC2034  # the poke library reads it
SPOOL_TM=(tmux -S "$SPOOL_TMUX_SOCKET")
ai_tmux() { tmux -S "$SPOOL_TMUX_SOCKET" "$@"; }

runs() { ! pid_gone "$(cat "$PIDS/$1")"; }
marks() { ai_tmux show-options -p -t "$1" | grep -c spool_notices; }
has_pane() { ai_tmux list-panes -a -F '#{pane_id}' | grep -xF -- "$1" >/dev/null; }
resume_cmd() { printf "env PIDS='%s' SPOOL_ROOT='%s' bash '%s' %s" "$PIDS" "$SPOOL_ROOT" "$T_TMP/relay.sh" "$1"; }
seat_in_strip() {  # ID -> STRIP: its own pane gone, only the strip left
  mkdir -p "$SPOOL_ROOT/$1"  # a seat has its folder first
  local own; own="$(t_window "$1" 'sleep 600')"
  STRIP="$(spool_show_notice_pane "$1" "$own")"
  ai_tmux kill-pane -t "$own"
}

# --- 1. the restore -----------------------------------------------------------------
seat_in_strip g-531
check "1. the window is left with its strip, marked" test -n "$STRIP" -a "$(marks "$STRIP")" -eq 4
eq "1. that strip is the pane the restore takes" "$STRIP" "$(_ai_dead_pane g-531)"
eq "1. ...the agent is started in it" "$STRIP" "$(_ai_restore_window t g-531 "$STRIP" "$(resume_cmd g-531)")"
check "1. ...and runs" wait_event 10 test -s "$PIDS/g-531"
eq "1. ...and the pane carries none of the marks" 0 "$(marks "$STRIP")"

# --- 2. two messages in a row -----------------------------------------------------------
new="$(spool_show_notice_pane g-531 "$STRIP")"
check "2. a message leaves the agent's pane" has_pane "$STRIP"
check "2. ...and its CLI" runs g-531
check "2. ...and splits a strip of its own" test -n "$new" -a "$new" != "$STRIP"
eq "2. a second message uses that strip" "${new:-none}" "$(spool_show_notice_pane g-531 "$STRIP")"
check "2. ...and leaves the agent's pane" has_pane "$STRIP"
check "2. ...and its CLI" runs g-531

# --- 3. both panes there -----------------------------------------------------------------
eq "3. the agent's own pane is taken, not the strip" "$STRIP" "$(_ai_dead_pane g-531)"

# --- 4. a seat restored before this fix -----------------------------------------------------
seat_in_strip g-532
ai_tmux respawn-pane -k -t "$STRIP" "$(resume_cmd g-532)"
wait_event 10 test -s "$PIDS/g-532"
check "4. its pane still carries the marks" test "$(marks "$STRIP")" -eq 4
spool_show_notice_pane g-532 "$STRIP" >/dev/null
check "4. a message leaves its pane" has_pane "$STRIP"
eq "4. ...and takes the marks off" 0 "$(has_pane "$STRIP" && marks "$STRIP")"
spool_show_notice_pane g-532 "$STRIP" >/dev/null
check "4. a second message leaves it too" has_pane "$STRIP"
check "4. ...and its CLI" runs g-532
t_done
