#!/usr/bin/env bash
# S10 (spec 093 6.1, SPL-9090): an agent outside tmux. A harness process
# carries the agent's id (SPOOL_AGENT_ID) and no pane of this box's tmux
# server holds it: no window is named for the id and no pane's process tree
# reaches the pid. The owner's rule (SPL-8335): no agent runs where the
# admins cannot see it in tmux. Found on c-993 (deb 2026-12-22, n=1): its
# pane %2030 closed, claude pid 184345 lived on reparented to pid 1, and the
# watchdog logged "c-993 OK" every 30 s, because S3 exits for a pid with no
# pane and no other situation reads a missing pane.
# Only a harness by its comm (claude, grok, agy, qwen, vibe, "Vibe CLI"): a
# node or bun job a session left behind is no agent (S3's "left behind").
# Not judged when the tick's `tmux list-panes` failed (ctx tmux_down): a hung
# or absent server would read every agent as windowless.
# The watchdog reports it ONCE per episode to the orchestrator and never
# stops the process: the retire stays a human or orchestrator step
# (tmux-close-window.sh --agent <id> --retire).
# Usage: s10.sh ID PID PANE (WD_CTX set; see lib.inc.sh)
# the scripts dir with no dirname fork (SPL-7550); "." for a bare name, as dirname
if [[ "$0" == */* ]]; then WD_SDIR="${0%/*}"; else WD_SDIR=.; fi
# shellcheck source=lib.inc.sh
. "${WD_SDIR:-/}/lib.inc.sh"
[[ -n "$WD_PID" && -z "$WD_PANE" ]] || exit 0
wd_has tmux_down && exit 0
comm="$(wd_f proc_comm)"
grep -qxE 'claude|grok|agy|qwen|vibe|Vibe CLI' <<<"$comm" || exit 0
u="$(wd_f user | head -n 1)" age="$(wd_f proc_age | head -n 1)"
echo "HIT S10 pid $WD_PID ($comm) carries $WD_ID and runs in no tmux pane of this box (OS user ${u:-unknown}, up ${age:-?}s)"
exit 0
