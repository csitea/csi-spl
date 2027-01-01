#!/usr/bin/env bash
# test-agent-identity-restore-cause.sh — a restored seat's note names why it
# was down (SPL-8862): on 2026-12-31 seats restarted for a login renewal were
# told "the box tmux server restarted". The whole path runs: the caller, the
# identity restore, a pane of a private tmux server, the real restore-claude.sh
# and a stub claude; the note is read from lifetime/kick.txt.
#
#   1. a login renewal, a login check, a boot, a restore by hand: each its own
#      sentence; a stuck seat of the resume: the login check's
#   2. no cause, an unknown word, shell text: the neutral sentence; a cause in
#      the tmux server's own environment does not reach the note
#   3. two ids in one restore: one cause for both; a second restore with
#      another cause leaves no old one over
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
. "$T_REPO/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
t_sandbox
unset TMUX TMUX_PANE BOX_TAG IDENTITY_RESTORE_CAUSE RESTORE_CAUSE LOGIN_RESTORE_CMD
H="$T_TMP/home"; W="$T_TMP/wt"; B="$T_TMP/claude"
mkdir -p "$H/.claude/sessions" "$SPOOL_ROOT/agents" "$T_TMP/state"
printf '#!/bin/sh\necho x >> "%s/ran"\n' "$T_TMP" > "$B"; chmod +x "$B"
export CLAUDE_BIN="$B" AI_TRANSCRIPT_HOME="$H" AI_OWNER_HOP=0 LOGIN_RESTORE_PAUSE=0 IDENTITY_RESTORE_PAUSE=0 IDENTITY_RESTORE_SETTLE=0
export IDENTITY_RESTORE_SINCE=2026-10-01T03:00:00Z IDENTITY_RESTORE_SESSION=t BOOT_RESTORE_WAIT_SEC=0
export RESTORE_CAUSE=by-hand; t_tmux; unset RESTORE_CAUSE   # the server's environment holds a stale cause

seat() {  # ID
  local p; p="$H/.claude/projects/$(printf '%s' "$W/$1" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$W/$1" "$p"; printf '{"type":"agent-name","agentName":"%s"}\n' "$1" > "$p/s-$1.jsonl"
  jq -n --arg i "$1" --arg w "$W/$1" '{v: 1, id: $i, kind: "claude", session_id: ("s-" + $i), worktree: $w, title: "t", user: null,
    pid: 4000000, proc_start: "1", tmux_session: "t", window_id: "@9", pane_id: "%99", alive: true,
    updated_at: "2026-10-01T02:00:00Z"}' > "$SPOOL_ROOT/agents/$1.json"
}
# run CODE [VAR=..]: fresh records, then CODE in a shell with the actions
# loaded, then wait until the stub claude ran once per start: its note is
# written before it. Windows of an earlier run are closed first (KEEP=1: the
# earlier note stays)
run() {
  local code="$1" out n; shift
  tmux -S "$SPOOL_TMUX_SOCKET" kill-window -a -t t 2>/dev/null; rm -f "$T_TMP/ran"
  [ -n "${KEEP:-}" ] || rm -f "$SPOOL_ROOT"/c-8*/lifetime/kick.txt
  seat c-811; seat c-812
  out="$(env PROJ_PATH="$T_REPO/csi-spl-orc" "$@" bash -c 'set -uo pipefail; do_log() { echo "$*"; }
    for a in identity-restore boot-restore login-check; do . "$PROJ_PATH/src/bash/run/spl-agent-$a.func.sh"; done
    . "$PROJ_PATH/src/bash/run/spl-auth-replica-resume.func.sh"
    _arr_ready() { :; }; LC_NOTE=(); LC_WARN=(); LC_RESTORED=0; LC_FAILED=0; ARR_DONE=""; LC_STATE="'"$T_TMP/state"'"
    '"$code" 2>&1)"
  n="$(grep -c 'STARTED c-8' <<<"$out")"
  wait_event 30 ran "$n" || nok "$code: $n started, not all ran: $out"
}
ran() { [ "$(wc -l 2>/dev/null < "$T_TMP/ran" || echo 0)" -ge "$1" ]; }
note() { cat "$SPOOL_ROOT/$1/lifetime/kick.txt" 2>/dev/null; }
says() { has "$1" "SESSION RESTORED: this session was $2 has just been resumed in $W/$3. This is not an agent worktree" "$(note "$3")"; }
REN="stopped because the login of this box was renewed, and" CHK="found stuck or ended by the login check, and"
BOOT="killed when the box and its tmux server restarted, and" HAND="stopped and then restored by hand, and"
ID=do_spl_agent_identity_restore

run '_arr_restore c-811 changed'; says "1. a login renewal" "$REN" c-811
hasnt "1. ... and no tmux server" "tmux server" "$(note c-811)"
run '_arr_restore c-811 limit'; says "1. a stuck seat of the resume: the login check" "$CHK" c-811
run '_lc_restore c-811'; says "1. the login check" "$CHK" c-811
run 'DRY_RUN=0 do_spl_agent_boot_restore'; says "1. control: a machine start still says so" "$BOOT" c-811
run $ID DRY_RUN=0 IDENTITY_RESTORE_IDS=c-811 IDENTITY_RESTORE_CAUSE=by-hand; says "1. a restore by hand" "$HAND" c-811

run '_arr_restore c-811'; says "2. a seat an earlier run stopped: neutral" "stopped and" c-811
run $ID DRY_RUN=0 IDENTITY_RESTORE_IDS=c-811; says "2. no cause: neutral, not the server's stale one" "stopped and" c-811
run $ID DRY_RUN=0 IDENTITY_RESTORE_IDS=c-811 IDENTITY_RESTORE_CAUSE=sunspots; says "2. an unknown word: neutral" "stopped and" c-811
run $ID DRY_RUN=0 IDENTITY_RESTORE_IDS=c-811 IDENTITY_RESTORE_CAUSE="by-hand; touch $T_TMP/pwned"; says "2. shell text: neutral" "stopped and" c-811
check "2. ... and not run" test ! -e "$T_TMP/pwned"

run $ID DRY_RUN=0 IDENTITY_RESTORE_IDS="c-811 c-812" IDENTITY_RESTORE_CAUSE=login-renewal
says "3. two ids, one cause (1)" "$REN" c-811; says "3. two ids, one cause (2)" "$REN" c-812
KEEP=1 run $ID DRY_RUN=0 IDENTITY_RESTORE_IDS=c-812 IDENTITY_RESTORE_CAUSE=login-check
says "3. a second restore, another cause: only the new one" "$CHK" c-812
t_done
