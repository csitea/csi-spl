#!/usr/bin/env bash
# SPL-8341: a start that leaves no tmux window is refused, and what it started
# is ended. A CLI sits behind a pty relay in its own session, so it outlives
# the window it was started in. Stub launchers and CLIs (argv0 grok), a private
# tmux server and spool root.
#   1. spawn-window: the window goes during the start, the CLI runs on: exit 4,
#      no "<ID> <PANE>" line, the CLI ended, the claim released
#   2. CONTROL: the window stays: exit 0, "<ID> <PANE>", the CLI runs
#   3. spawn-window kills a window (a refused spawn request): the CLI behind the
#      relay is ended with it
#   4. seat_window_or_end ends only what began at or after SINCE, and never a
#      CLI of the id that sits in another pane (a rotation's old window) or
#      one of another spool root
#   7. an agent restored into its window's notice strip keeps its window at the
#      next message (two seats lost theirs that way on 2026-12-17)
#   6. the identity restore names a started agent with no window FAILED and
#      ends it; one in its window stays
#   5. a launcher run in no pane is refused (restore-claude.sh, spawn-claude.sh)
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
# shellcheck source=../../../tests/wait-event.inc.sh
. "$T_REPO/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
t_sandbox
SW="$T_SCRIPTS/spawn-window.sh"
WD="$T_TMP/plain"; PIDS="$T_TMP/pids"; mkdir -p "$WD" "$T_TMP/bin" "$PIDS"
export RETIRE_LANE=0 SPOOL_ID_REAP_H=6 SPOOL_BIN=/opt/x/spool SPAWN_ASK_CLAIM=0 TCW_TREE_GRACE=2 SEAT_SETTLE=1
unset DRY_RUN SPAWN_MODEL SPAWN_MODEL_MAP SPAWN_TASK_KIND SPAWN_ASK_ID
printf 'env:\n  box:\n    agent_model:\n      default: {}\n      by_kind: {}\n' >"$T_TMP/model.yaml"
export SPOOL_AGENT_MODEL_CNF="$T_TMP/model.yaml"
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

# relay.sh ID TAG [ROOT]: a CLI of ID in its own session, deaf to HUP.
cat >"$T_TMP/relay.sh" <<'EOS'
#!/usr/bin/env bash
SPOOL_AGENT_ID="$1" SPOOL_ROOT="${3:-$SPOOL_ROOT}" setsid bash -c 'trap "" HUP; echo "$$" >"$1"; exec -a grok sleep 600' _ "$PIDS/$2" &
wait
EOS
# The stub launcher: starts the CLI, then does what $T_TMP/mode says.
cat >"$T_TMP/stub-launch.sh" <<EOS
#!/usr/bin/env bash
export PIDS="$PIDS" SPOOL_ROOT="$SPOOL_ROOT"
bash "$T_TMP/relay.sh" "\$1" "\$1" &
until [ -s "$PIDS/\$1" ]; do sleep 0.05; done
case "\$(cat "$T_TMP/mode")" in
  gone) tmux -S "$SPOOL_TMUX_SOCKET" kill-window -t "\$TMUX_PANE" ;;
  refused) mkdir -p "\${SPAWN_START_FILE%/*}"; echo "refused: a test" >"\$SPAWN_START_FILE" ;;
  *) mkdir -p "\${SPAWN_START_FILE%/*}"; echo launched >"\$SPAWN_START_FILE" ;;
esac
sleep 600
EOS
L="$(readlink -f "$T_SCRIPTS")/spawn-grok.sh"
REAL_TMUX="$(command -v tmux)"
cat >"$T_TMP/bin/tmux" <<EOS
#!/usr/bin/env bash
case " \$* " in
  *" new-window "*) c="\${@: -1}"; p='$L' r='$T_TMP/stub-launch.sh'; set -- "\${@:1:\$#-1}" "\${c//"\$p"/"\$r"}" ;;
esac
exec "$REAL_TMUX" "\$@"
EOS
chmod +x "$T_TMP/bin/tmux"
# SPAWN_ASK_ID makes spawn-window wait for the launcher's start line.
sw() { echo "$1" >"$T_TMP/mode"; PATH="$T_TMP/bin:$PATH" SPAWN_ASK_ID=0123abcd-0000-4000-8000-000000000000 SPAWN_START_CHECK=1 SPAWN_START_CHECK_WAIT=10 START_CHECK_POLL=0.2 bash "$SW" grok "$2" "$WD" 2>&1; }
runs() { ! pid_gone "$1"; }
cli() { cat "$PIDS/$1"; }

out="$(sw gone g-521)"; eq "1. no window left: exit 4" 4 "$?"
check "1. ...no '<ID> <PANE>' line" bash -c '! grep -qE "^g-521 %[0-9]+$" <<<"$1"' _ "$out"
has "1. ...the refusal says why" "left no tmux window" "$out"
check "1. ...the stub CLI had started" test -s "$PIDS/g-521"
check "1. ...and is ended" wait_event 10 pid_gone "$(cli g-521)"
check "1. ...the claim is released" test ! -d "$SPOOL_ROOT/g-521/inbox"

out="$(sw stay g-522)"; eq "2. CONTROL: the window stays: exit 0" 0 "$?"
check "2. ...'<ID> <PANE>' is printed" grep -qE '^g-522 %[0-9]+$' <<<"$out"
check "2. ...the CLI runs" runs "$(cli g-522)"

out="$(sw refused g-523)"; eq "3. a refused spawn request: exit 19" 19 "$?"
check "3. ...the CLI behind the relay is ended with its window" wait_event 10 pid_gone "$(cli g-523)"

# --- 4. what seat_window_or_end may end ---------------------------------------------
export PIDS
. "$T_FEAT/lib/seat-tree.inc.sh"
# shellcheck disable=SC2034
SPOOL_TM=(tmux -S "$SPOOL_TMUX_SOCKET")
loose() { setsid bash "$T_TMP/relay.sh" "$@" </dev/null >/dev/null 2>&1 & disown; wait_event 10 test -s "$PIDS/$2"; }
loose g-524 older
t_window "old g-524" "env PIDS='$PIDS' SPOOL_ROOT='$SPOOL_ROOT' bash '$T_TMP/relay.sh' g-524 inpane" >/dev/null
wait_event 10 test -s "$PIDS/inpane"
loose g-524 otherroot "$T_TMP/other-root"
seat_window_or_end g-524 %9999 "$(( $(date +%s) + 60 ))" 2>/dev/null; eq "4. a pane tmux does not have: 1" 1 "$?"
check "4. ...a CLI from before SINCE runs on" runs "$(cli older)"
seat_window_or_end g-524 %9999 0 2>/dev/null
check "4. ...one begun since is ended" wait_event 10 pid_gone "$(cli older)"
check "4. ...one in another pane runs on" runs "$(cli inpane)"
check "4. ...one of another spool root runs on" runs "$(cli otherroot)"

# --- 5. a launcher in no pane ----------------------------------------------------------
out="$(env -u TMUX_PANE SPOOL_NEED_WINDOW=1 CLAUDE_BIN=/bin/false bash "$T_SCRIPTS/restore-claude.sh" c-525 "$WD" 0000 </dev/null 2>&1)"
has "5. restore-claude.sh in no pane is refused" "runs in no tmux window" "$out"
hasnt "5. ...and starts nothing" "RESTORING" "$out"
out="$(env -u TMUX_PANE SPOOL_NEED_WINDOW=1 SPAWN_TEST_SANDBOX=0 CLAUDE_BIN=/bin/false bash "$T_SCRIPTS/spawn-claude.sh" c-526 "$WD" </dev/null 2>&1)"
has "5. spawn-claude.sh in no pane is refused" "runs in no tmux window" "$out"
check "5. ...and claims nothing" test ! -d "$SPOOL_ROOT/c-526"

# --- 6. the identity restore's last step ---------------------------------------------------
# shellcheck source=../../../run/spl-agent-identity-restore.func.sh
PROJ_PATH="$T_REPO/csi-spl-orc" . "$T_REPO/csi-spl-orc/src/bash/run/spl-agent-identity-restore.func.sh"
ai_tmux() { tmux -S "$SPOOL_TMUX_SOCKET" "$@"; }
_ai_rlog() { echo "$*" >>"$T_TMP/rlog"; }
loose g-527 lost
PANE="$(t_window "g-528" "env PIDS='$PIDS' SPOOL_ROOT='$SPOOL_ROOT' bash '$T_TMP/relay.sh' g-528 kept")"
wait_event 10 test -s "$PIDS/kept"
# shellcheck disable=SC2034  # _ai_restore_windows reads it
declare -A AI_STARTED_PANE=([g-527]=%9998 [g-528]="$PANE")
out="$(PROJ_PATH="$T_REPO/csi-spl-orc" _ai_restore_windows g-527 g-528)"; eq "6. one started agent with no window: counted" 1 "$?"
has "6. ...named FAILED" "FAILED  g-527: no tmux window after its start" "$out"
check "6. ...and ended" wait_event 10 pid_gone "$(cli lost)"
check "6. ...the one in its window runs" runs "$(cli kept)"
hasnt "6. ...and is not named" "g-528" "$out"

# --- 7. an agent restored into its window's notice strip ------------------------------------
# The seat's own pane was killed, the strip kept its window: the restore takes
# the strip's pane, and the next poke must not kill it as an old bar.
. "$T_FEAT/lib/spool-env.inc.sh"
. "$T_FEAT/lib/spool-notify.inc.sh"
. "$T_FEAT/lib/spool-poke-queue.inc.sh"
. "$T_FEAT/lib/agent-identity.inc.sh"
spool_env_resolve
# shellcheck disable=SC2034  # the poke library reads it
SPOOL_TM=(tmux -S "$SPOOL_TMUX_SOCKET")
ai_tmux() { tmux -S "$SPOOL_TMUX_SOCKET" "$@"; }
marks() { ai_tmux show-options -p -t "$1" | grep -c spool_notices; }
seat_in_strip() {  # ID -> STRIP: its own pane gone, only the strip left
  local own; own="$(t_window "$1" 'sleep 600')"
  STRIP="$(spool_show_notice_pane "$1" "$own")"
  tmux -S "$SPOOL_TMUX_SOCKET" kill-pane -t "$own"
}
resume_cmd() { printf "env PIDS='%s' SPOOL_ROOT='%s' bash '%s' %s %s" "$PIDS" "$SPOOL_ROOT" "$T_TMP/relay.sh" "$1" "$1"; }
has_pane() { tmux -S "$SPOOL_TMUX_SOCKET" list-panes -a -F '#{pane_id}' | grep -xF -- "$1" >/dev/null; }
seat_in_strip g-531
check "7. the window is left with its strip, marked" test -n "$STRIP" -a "$(marks "$STRIP")" -gt 0
eq "7. the strip is the window's only pane, so the restore's dead pane" "$STRIP" "$(_ai_dead_pane g-531)"
eq "7. ...the agent is started in it" "$STRIP" "$(_ai_restore_window t g-531 "$STRIP" "$(resume_cmd g-531)")"
wait_event 10 test -s "$PIDS/g-531"
eq "7. ...and carries none of the strip's marks" 0 "$(marks "$STRIP")"
new="$(spool_show_notice_pane g-531 "$STRIP")"
check "7. a message leaves the agent's pane" has_pane "$STRIP"
check "7. ...its CLI runs" runs "$(cli g-531)"
check "7. ...and gets a strip of its own" test -n "$new" -a "$new" != "$STRIP"
eq "7. a second message in a row uses that strip" "$new" "$(spool_show_notice_pane g-531 "$STRIP")"
check "7. ...and leaves the agent's pane" has_pane "$STRIP"
check "7. ...and its CLI" runs "$(cli g-531)"
eq "7. with a strip beside it the agent's own pane is the dead pane" "$STRIP" "$(_ai_dead_pane g-531)"
# A seat restored before this fix still carries the mark.
seat_in_strip g-532
ai_tmux respawn-pane -k -t "$STRIP" "$(resume_cmd g-532)"
wait_event 10 test -s "$PIDS/g-532"
spool_show_notice_pane g-532 "$STRIP" >/dev/null
check "7. a pane still marked, running the agent, survives the message" has_pane "$STRIP"
eq "7. ...all its marks are taken off" 0 "$(marks "$STRIP")"
spool_show_notice_pane g-532 "$STRIP" >/dev/null
check "7. ...and it survives a second message" has_pane "$STRIP"
t_done
