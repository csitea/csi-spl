#!/usr/bin/env bash
# test-restore-exit-shell.sh — a restored agent whose CLI exits leaves a bare
# `bash --norc`; nothing is typed into it as a command (SPL-7911). The real
# restore-claude-plain.sh runs a stub claude on a private tmux server, in the
# `sh -c '<launcher>; ...'` shape tmux gives a compound window command.
#
#   1. the CLI exits (rc 0): the poke is skipped (exit 7) and agent-watch.sh
#      says EXITED and does not nudge
#   2. the CLI exits and leaves a child on the pane's tty: the same
#   3. control: the same stub still running, with such a child, is poked and
#      nudged as before
#   4. control: a CLI started by hand at the bare prompt is poked again: the
#      check reads the prompt itself, no mark has to be cleared
#   Red control: the tree before SPL-7911 -> the agent-watch rows of 1 and 2
#   and the poke rows of 2 fail.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
. "$T_REPO/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
t_sandbox
unset SPOOL_HUB_URL SPOOL_BOX_ID
export SPOOL_HARNESS_SIDECAR=off HISTFILE="$T_TMP/hist" CLAUDE_BIN="$T_TMP/bin/claude"
mkdir -p "$T_TMP/bin" "$T_TMP/d"
# STUB_CHILD=1 leaves a child on the tty, STUB_STAY=1 keeps the CLI running.
cat >"$CLAUDE_BIN" <<'STUB'
#!/usr/bin/env bash
[ "${STUB_CHILD:-0}" = 1 ] && { sleep 600 & echo "$!" >>"${STUB_CHILDREN:?}"; }
[ "${STUB_STAY:-0}" = 1 ] || exit 0
printf 'stub up\n❯ \n'
while read -r _; do :; done
STUB
chmod +x "$CLAUDE_BIN"
# Each child is ended by its pid when the test exits: the one of c-902
# outlives its CLI and the tmux server, carrying SPOOL_AGENT_ID=c-902, and for
# 10 min turned spl-registry-dead-sweep.tst.sh red on the box (SPL-9347).
export STUB_CHILDREN="$T_TMP/stub-children"; : >"$STUB_CHILDREN"
end_children() { local p; while read -r p; do kill "$p" 2>/dev/null; done <"$STUB_CHILDREN"; }
trap end_children EXIT

screen() { tmux -S "$SPOOL_TMUX_SOCKET" capture-pane -p -J -t "$1"; }
shows() { grep -qF -- "$2" <<<"$(screen "$1")"; }
at_prompt() { grep -qE '^bash-[0-9.]+[$#]' <<<"$(screen "$1")"; }
start() {  # ID STUB_ENV -> pane id
  mkdir -p "$SPOOL_ROOT/$1/inbox"; echo '{}' >"$SPOOL_ROOT/$1/inbox/a.json"
  t_window "$1 lane" "env $2 bash $T_SCRIPTS/restore-claude-plain.sh $1 $T_TMP/d sid-1; :"
}
poke() { out="$(bash "$T_SCRIPTS/spool-notify.sh" --to "$1" --from c-001 --kind note --body "hello $1" 2>&1)"; rc=$?; }
watch() { bash "$T_SCRIPTS/agent-watch.sh" --once 2>&1; }

t_tmux
P1="$(start c-901 STUB_CHILD=0)"; P2="$(start c-902 STUB_CHILD=1)"
P3="$(start c-903 'STUB_STAY=1 STUB_CHILD=1')"
check "1. the pane is left at a bash prompt" wait_event 30 at_prompt "$P1"
check "2. ... also with a child left on its tty" wait_event 30 at_prompt "$P2"
check "3. control: the running CLI is up" wait_event 30 shows "$P3" "stub up"
tty2="$(tmux -S "$SPOOL_TMUX_SOCKET" display -p -t "$P2" '#{pane_tty}')"
has "2. the fixture: the left child is on the pane's tty" sleep "$(ps -t "${tty2#/dev/}" -o comm=)"

poke c-901; eq "1. the poke is skipped, exit 7" 7 "$rc"
poke c-902; eq "2. the poke is skipped, exit 7" 7 "$rc"
has "2. ... naming the bare prompt" "is at a bare shell prompt; the agent has exited" "$out"
poke c-903; eq "3. control: the running CLI is poked" 0 "$rc"
check "3. ... the line is in its pane" wait_event 10 shows "$P3" ": 'SPOOL c-903: note from c-001"

w="$(watch)"
has "1. agent-watch reports EXITED" "EXITED c-901 ($P1)" "$w"
has "2. agent-watch reports EXITED" "EXITED c-902 ($P2)" "$w"
hasnt "1. ... and does not nudge" "MAIL  c-901" "$w"
hasnt "2. ... and does not nudge" "MAIL  c-902" "$w"
hasnt "1. no line was typed into the shell" ": 'SPOOL" "$(screen "$P1")"
hasnt "2. no line was typed into the shell" ": 'SPOOL" "$(screen "$P2")"

P4="$(start c-904 'STUB_STAY=1 STUB_CHILD=1')"
wait_event 30 shows "$P4" "stub up"
has "3. control: agent-watch still nudges a running CLI" "MAIL  c-904 ($P4) idle with 1 unread -> nudged" "$(watch)"

tmux -S "$SPOOL_TMUX_SOCKET" send-keys -t "$P2" "STUB_STAY=1 $CLAUDE_BIN" Enter
check "4. a CLI is started by hand at the bare prompt" wait_event 30 shows "$P2" "stub up"
poke c-902; eq "4. ... and it is poked again" 0 "$rc"
t_done
