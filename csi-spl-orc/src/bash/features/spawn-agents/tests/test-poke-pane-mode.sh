#!/usr/bin/env bash
# test-poke-pane-mode.sh (SPL-10429): a poke into a pane that stands in a tmux
# mode (the window list, copy mode, ...) reaches the agent or is refused; it
# never says it rang when tmux swallowed the keys. 2027-01-02: one pane left in
# tree-mode lost every ring for 24 min, each reported as rung.
#
# A private tmux server; the agent is `cat`, which shows what it was given.
#   1. each mode, nobody looking: the mode is left and the line arrives
#   2. a human's message (the paste path) the same; tmux pastes through a mode, only
#      the Enter was lost
#   3. a client looks at the window: rc 6, the mode still on, nothing typed;
#      two clients, one of them looking: the same
#   4. a client of the same session on another window: rings
#   5. a mode that cannot be left: rc 6
#   6. a tmux without the client count: rc 6; without pane_in_mode: as before
#   7. a pane that closes between the check and the typing: rc 6, not "rang"
#   8. a pane in no mode costs no more tmux calls than before the check
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
# shellcheck source=../../../tests/wait-event.inc.sh
. "$T_FEAT/../../tests/wait-event.inc.sh"
t_sandbox
. "$T_FEAT/lib/spool-env.inc.sh"
. "$T_FEAT/lib/spool-notify.inc.sh"
SPOOL_ENV_NO_BINS=1 spool_env_resolve
t_tmux
export SPOOL_NOTIFY_ENTER_DELAY=0

# The ring's tmux, with one fault per FAULT. Every call is one line in CALLS.
export CALLS="$T_TMP/calls" FAULT=""
SHIM="$T_TMP/tmux-shim"
cat >"$SHIM" <<'SHIM'
#!/usr/bin/env bash
echo "$1" >>"$CALLS"
case "$FAULT:$1" in
  stuck:copy-mode)  exit 0 ;;
  closes:send-keys) tmux -S "$SPOOL_TMUX_SOCKET" kill-pane -t "$3" ;;
esac
a=("$@")
[ "$FAULT" = no-mode-field ] && a=("${a[@]/'#{pane_in_mode}'/}")
[ "$FAULT" = no-look-field ] && a=("${a[@]/'#{window_active_clients}'/}")
# A cap against a hang only: in copy mode with a client attached, the line's ":" opens tmux's goto
# prompt and send-keys waits for its answer for good.
exec timeout 20 tmux -S "$SPOOL_TMUX_SOCKET" "${a[@]}"
SHIM
chmod +x "$SHIM"
# shellcheck disable=SC2034  # read by the sourced lib
spool_tmux_argv() { SPOOL_TM=("$SHIM"); }

tm() { tmux -S "$SPOOL_TMUX_SOCKET" "$@"; }
mode_of() { tm display-message -p -t "$1" '#{pane_mode}'; }
in_mode() { [ "$(mode_of "$1")" = "$2" ]; }
shows() { [[ "$(tm capture-pane -p -J -t "$1")" == *"$2"* ]]; }
looked_at() { [ "$(tm display-message -p -t "$1" '#{window_active_clients}')" = "$2" ]; }

PANE=""
agent() {  # ID: PANE = a live agent pane on the alternate screen, idle composer
  mkdir -p "$SPOOL_ROOT/$1/inbox"
  PANE="$(t_window "$1" "printf '\\033[?1049h❯ \\n'; exec cat")"
  printf '%s\tclaude\t%s\t/x\t20260101T000000Z\n' "$1" "$PANE" >>"$SPOOL_ROOT/registry.tsv"
  wait_event 20 shows "$PANE" ❯ || nok "$1: the agent pane shows its prompt"
}
enter_mode() {  # MODE
  case "$1" in
    tree-mode)   tm choose-tree -t "$PANE" ;;
    copy-mode)   tm copy-mode -t "$PANE" ;;
    client-mode) tm choose-client -t "$PANE" ;;
    view-mode)   tm run-shell -t "$PANE" 'echo some output' ;;
    nested)      tm copy-mode -t "$PANE"; tm choose-tree -t "$PANE"; set -- tree-mode ;;
  esac
  wait_event 10 in_mode "$PANE" "$1" || nok "the pane stands in $1 (got '$(mode_of "$PANE")')"
}
OUT="" RC=0
poke() {  # ID [BODY FROM]: fills OUT and RC
  : >"$CALLS"
  spool_notify_poke "$1" ": 'SPOOL $1: note msg 00000001'" "${2:-}" "${3:-c-001}" >"$T_TMP/out" 2>&1; RC=$?
  OUT="$(cat "$T_TMP/out")"
}
got() {  # DESC TEXT: the agent was given TEXT (the tty's echo, then cat's own)
  if wait_event 10 shows "$PANE" "$2"; then ok "$1"; else nok "$1 (rc $RC, $OUT)"; fi
}
refused() {  # DESC ID MODE: refused, MODE still on, no keystroke sent
  eq "$1: rc 6" 6 "$RC"
  has "$1: the line names the mode" "poke: REFUSED - $2 pane $PANE stands in $3" "$OUT"
  eq "$1: the mode is still on" "$3" "$(mode_of "$PANE")"
  eq "$1: nothing was typed" 0 "$(grep -cE '^(send-keys|paste-buffer)$' "$CALLS")"
}
# A client: a pane of this same private server that attaches to SESSION.
client() {  # SESSION
  tm new-window -d -t viewers: "env -u TMUX TERM=xterm tmux -S '$SPOOL_TMUX_SOCKET' attach -t '$1'"
}

# --- 1, 2: nobody looks -------------------------------------------------------
tm new-session -d -s viewers -x 120 -y 40 'exec sleep 600'
tm new-session -d -s other 'exec sleep 600'
client other   # choose-client opens no list without a client
wait_event 20 looked_at other: 1 || nok "a client is attached to another session"
n=910
for m in tree-mode copy-mode client-mode view-mode nested; do
  n=$((n + 1)); agent "c-$n"; enter_mode "$m"; poke "c-$n"
  eq "1. $m, nobody looks: rc 0" 0 "$RC"
  got "1. $m: the agent got the line" "SPOOL c-$n: note"
  eq "1. $m: the mode was left" "" "$(mode_of "$PANE")"
done
agent c-920; enter_mode tree-mode; poke c-920 "please look at the build" HUM-9
eq "2. a human's message, tree-mode: rc 0" 0 "$RC"
got "2. ... the agent got the words" "please look at the build"

# --- 3, 4: a client in the agents' session ------------------------------------
agent c-930; enter_mode tree-mode
tm select-window -t "$PANE"; client t
wait_event 20 looked_at "$PANE" 1 || nok "3. a client looks at the window"
poke c-930; refused "3. a client looks" c-930 tree-mode
# a second client, in a grouped session that shows another window
tm new-session -d -s t2 -t t; tm select-window -t t2:home; client t2
wait_event 20 looked_at t2:home 1 || nok "3. a second client on another window"
poke c-930; refused "3. two clients, one looks" c-930 tree-mode
tm select-window -t t:home
wait_event 10 looked_at "$PANE" 0 || nok "4. nobody looks at the window any more"
poke c-930
eq "4. clients on another window of the session: rc 0" 0 "$RC"
got "4. ... the agent got the line" "SPOOL c-930: note"

# --- 5, 6, 7: faults ----------------------------------------------------------
agent c-940; enter_mode copy-mode
FAULT=stuck poke c-940; refused "5. a mode that cannot be left" c-940 copy-mode
FAULT=no-look-field poke c-940; refused "6. a tmux without the client count" c-940 copy-mode
agent c-941; FAULT=no-mode-field poke c-941
eq "6. a tmux without pane_in_mode: rc 0" 0 "$RC"
got "6. ... the agent got the line" "SPOOL c-941: note"
agent c-942; FAULT=closes poke c-942
eq "7. the pane closed before the typing: rc 6" 6 "$RC"
has "7. ... and says so" "poke: REFUSED - c-942 pane $PANE took no keystroke" "$OUT"

# --- 8 ------------------------------------------------------------------------
agent c-950; poke c-950
eq "8. no mode: the pane lookup, one read, the line, Enter" "list-panes capture-pane send-keys send-keys" "$(paste -sd' ' "$CALLS")"
eq "8. ... rc 0" 0 "$RC"

t_done
