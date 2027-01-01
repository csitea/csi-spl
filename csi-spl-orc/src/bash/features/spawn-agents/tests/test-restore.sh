#!/usr/bin/env bash
# test-restore.sh — the six restore adapters (specs/048, SPL-1160), rendered
# with RESTORE_PRINT=1 so nothing is launched.
#
#   1. each kind resumes with its own flags, through spool-harness --as <ID>,
#      exporting its <PREFIX>_TMUX_PANE, SPOOL_ROOT and the agent id
#   2. claude's kick: a lane worktree gets the worker kick (closing steps), a
#      main checkout on its trunk, an orchestrator id and a non-git dir get the
#      neutral one (no git step); restore-claude-plain adds no kick
#   3. agy / qwen pass a kick after --prompt-interactive, grok positionally
#   4. refusals: a non-id title, a missing dir, no session id
#   5. agent-top counts a restored pane (restore-<kind>.sh <ID> in its argv) as
#      a live agent of that kind, not as ended
#   6. mistral (specs/110 T007): vibe --auto-approve --resume <id> under
#      spawn-mistral.sh's own exec prefix and --max-price; the control, an m-
#      id with no session, plans --continue; a non-dollar cap is refused
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
t_agy_stub
unset TMUX TMUX_PANE
export RESTORE_PRINT=1 CLAUDE_BIN=claude GROK_BIN=grok AGY_BIN=agy QWEN_BIN=qwen MISTRAL_BIN=vibe
r() { bash "$T_SCRIPTS/restore-$1.sh" "${@:2}" 2>&1; }
D="$T_TMP/plain"; mkdir -p "$D"

# --- 1 + 3 ---------------------------------------------------------------------
out="$(r grok GRK-07 "$D" s-1 'go on')"
has "1. grok resumes by session with both permission flags" "'grok' --dangerously-skip-permissions --permission-mode bypassPermissions --resume s-1" "$out"
has "1. through spool-harness --as the id" "spool-harness.sh' --as 'GRK-07' --" "$out"
has "1. ...with the terminal mirror (specs/036)" "spool-harness.sh' --as 'GRK-07' --mirror -- " "$out"
has "1. exports its pane var, SPOOL_ROOT and the id" "export GRK_TMUX_PANE='' GRK_TMUX_SOCK='' SPOOL_ROOT='$SPOOL_ROOT' SPOOL_AGENT_ID='GRK-07'" "$out"
has "1. carries the box user and socket across the su hop (SPL-8622)" "SPOOL_SEAT_BOX_USER='$SPOOL_BOX_USER' SPOOL_SEAT_TMUX_SOCKET='$SPOOL_TMUX_SOCKET'" "$out"
has "3. grok takes the kick pointer positionally" "s-1 \"Read and follow your restore note: $SPOOL_ROOT/GRK-07/lifetime/kick.txt\"" "$out"
has "3. ... the kick itself is in the plan, not the command" "KICK-BEGIN $SPOOL_ROOT/GRK-07/lifetime/kick.txt
go on" "$out"
out="$(r agy AGY-08 "$D" c-2 hi)"
has "1+3. agy resumes by conversation on the cnf default model (SPL-7081), kick after --prompt-interactive" "'agy' --dangerously-skip-permissions --model 'gemini-4-hydrogen-high' --conversation c-2 --prompt-interactive \"Read and follow your restore note: $SPOOL_ROOT/AGY-08/lifetime/kick.txt\"" "$out"
eq "1. ... one --model only" 1 "$(grep -o -- "--model " <<<"$out" | wc -l | tr -d ' ')"
has "1+3. qwen: --yolo --resume, kick after --prompt-interactive" "'qwen' --yolo --resume q-3 --prompt-interactive \"Read and follow your restore note: $SPOOL_ROOT/QWN-09/lifetime/kick.txt\"" "$(r qwen QWN-09 "$D" q-3 hi)"
hasnt "3. no kick given, none passed" "prompt-interactive" "$(r qwen QWN-09 "$D" q-3)"
has "1. qwen resumes with umask 077 (SPL-1999)" "--mirror --umask '077' -- 'qwen'" "$(r qwen QWN-09 "$D" q-3)"
hasnt "1. CONTROL: grok keeps the harness umask" "--umask" "$(r grok GRK-07 "$D" s-1)"

# --- 2. claude kicks ------------------------------------------------------------------
git init -q --bare "$T_TMP/o.git"
git init -q "$T_TMP/main" && git -C "$T_TMP/main" -c user.name=FirstName\ LastName -c user.email=dev@example.com commit -q --allow-empty -m init
git -C "$T_TMP/main" branch -M master
git -C "$T_TMP/main" worktree add -q -b CLE-10-x "$T_TMP/wt" master
echo brief >"$T_TMP/brief.md"
out="$(r claude CLE-10 "$T_TMP/wt" sid-a "$T_TMP/brief.md")"
has "2. claude resumes by session, named after the id" "'claude' --name 'CLE-10' --dangerously-skip-permissions --resume sid-a" "$out"
has "2. restore-claude starts through the mirror (specs/036)" "spool-harness.sh' --as 'CLE-10' --mirror -- 'claude' --name 'CLE-10' --dangerously-skip-permissions --resume sid-a" "$out"
has "2. a lane worktree gets the worker kick" "tear down this worktree" "$out"
has "2. ... re-pointing at the brief" "Re-read your task brief at $T_TMP/brief.md" "$out"
has "2. a main checkout on master gets the neutral kick" "implies NO git step" "$(r claude CLE-11 "$T_TMP/main" sid-b)"
has "2. an orchestrator id gets the neutral kick" "implies NO git step" "$(r claude CLE-00 "$T_TMP/wt" sid-c)"
has "2. a non-git dir gets the neutral kick" "implies NO git step" "$(r claude CLE-12 "$D" sid-d)"
# the cause (RESTORE_CAUSE, SPL-8862); the whole path: test-agent-identity-restore-cause.sh
out="$(RESTORE_CAUSE=login-renewal r claude CLE-10 "$T_TMP/wt" sid-a)"
has "2. the worker kick names the cause" "this session was stopped because the login of this box was renewed, and has just been resumed in the same worktree ($T_TMP/wt, branch CLE-10-x). Before doing" "$out"
hasnt "2. ... and no tmux server" "tmux server" "$out"
has "2. an orchestrator id: the cause too" "this session was killed when the box and its tmux server restarted, and has just been resumed in $T_TMP/wt. This is not" "$(RESTORE_CAUSE=machine-start r claude CLE-00 "$T_TMP/wt" sid-c)"
has "2. no cause: the neutral sentence" "this session was stopped and has just been resumed in the same" "$(r claude CLE-10 "$T_TMP/wt" sid-a)"
out="$(RESTORE_CAUSE='sun spots' r claude CLE-10 "$T_TMP/wt" sid-a)"
has "2. an unknown cause: neutral" "this session was stopped and has" "$out"
hasnt "2. ... its text never in the note" "sun spots" "$out"
has "2. a fresh role seat names it" "FRESH START: this seat was killed when the box and its tmux server restarted, and no session of the role seat c-003" "$(RESTORE_CAUSE=machine-start r claude c-003 "$T_TMP/main" -)"
for k in codex:o-010 mistral:m-010; do
  has "2. ${k%:*} says the same" "this session was found stuck or ended by the login check, and has" "$(SPOOL_VENDOR_CLIS_CMD="echo codex,mistral" SPOOL_MISTRAL_MAX_PRICE=3.50 RESTORE_CAUSE=login-check r "${k%:*}" "${k#*:}" "$T_TMP/wt" s-1)"
done
out="$(r claude-plain CLE-13 "$D" sid-e)"
hasnt "2. restore-claude-plain adds no kick" "SESSION RESTORED" "$out"
has "2. ... and still resumes the session" "--resume sid-e" "$out"
has "2. restore-claude-plain starts through the mirror, resume + auto kept" "spool-harness.sh' --as 'CLE-13' --mirror -- 'claude' --name 'CLE-13' --dangerously-skip-permissions --resume sid-e" "$out"
SPOOL_BOX_TAG=tbx has "2. the claude session name is <ID>@<box> (specs/058)" "--name 'CLE-13@tbx'" "$(SPOOL_BOX_TAG=tbx r claude-plain CLE-13 "$D" sid-e)"

# --- 4. refusals --------------------------------------------------------------------------
r grok "not an id" "$D" s >/dev/null; eq "4. a non-id title is refused" 1 "$?"
r grok GRK-07 "$T_TMP/nope" s >/dev/null; eq "4. a missing dir is refused" 1 "$?"
r grok GRK-07 "$D" >/dev/null; eq "4. no session id is refused" 1 "$?"

# --- 6. mistral ---------------------------------------------------------------------------
out="$(SPOOL_MISTRAL_MAX_PRICE=3.50 r mistral m-007 "$D" s-7 'go on')"
has "6. mistral resumes by session: vibe --auto-approve --resume <id>" "'vibe' --auto-approve --max-price 3.50 --resume s-7 \"Read and follow your restore note: $SPOOL_ROOT/m-007/lifetime/kick.txt\"" "$out"
has "6. ... through spool-harness --as the id, with the mirror" "spool-harness.sh' --as 'm-007' --mirror -- 'vibe'" "$out"
has "6. ... exporting MISTRAL_TMUX_PANE (no legacy prefix)" "export MISTRAL_TMUX_PANE='' MISTRAL_TMUX_SOCK='' SPOOL_ROOT='$SPOOL_ROOT' SPOOL_AGENT_ID='m-007'" "$out"
has "6. ... under env -u MISTRAL_API_KEY, before the harness" "&& exec env -u MISTRAL_API_KEY VIBE_ENABLE_TELEMETRY=false" "$out"
pfx="$(sed -n "s/^SPAWN_EXEC_PREFIX=\"\(.*\)\"\$/\1/p" "$T_SCRIPTS/spawn-mistral.sh")"
has "6. ... the exec prefix is spawn-mistral.sh's, word for word" "exec ${pfx} bash '" "$out"
hasnt "6. ... and with a session, no --continue" "--continue" "$out"
has "6. ... raising vibe's bash timeout (specs/110 vibe-bash-timeout-sudo.md)" "VIBE_TOOLS__BASH__DEFAULT_TIMEOUT=840 " "$out"
out="$(SPOOL_MISTRAL_MAX_PRICE=3.50 r mistral m-008 "$D")"
has "6. control: an m- id with no session plans --continue" "'vibe' --auto-approve --max-price 3.50 --continue" "$out"
hasnt "6. ... and no --resume" "--resume" "$out"
has "6. ... so does a '-' session (the identity map's no-value)" "--max-price 3.50 --continue" "$(SPOOL_MISTRAL_MAX_PRICE=3.50 r mistral m-008 "$D" -)"
has "6. the cap defaults to cnf env.box.mistral_vibe.max_price" "--max-price " "$(r mistral m-007 "$D" s-7)"
SPOOL_MISTRAL_MAX_PRICE=lots r mistral m-007 "$D" s-7 >/dev/null; eq "6. a cap that is not a dollar amount is refused" 1 "$?"
r qwen q-009 "$D" >/dev/null; eq "6. qwen still refuses a missing session id" 1 "$?"
# the seat's own worktree gets spawn-mistral.sh's SPAWN_AGENT_ACL (rwX) back
if command -v setfacl >/dev/null 2>&1; then
  mkdir -p "$T_TMP/repo-wt/m-011"
  out="$(SPOOL_AGENT_USER=nobody SPOOL_MISTRAL_MAX_PRICE=3.50 r mistral m-011 "$T_TMP/repo-wt/m-011" s-1)"
  has "6. its own worktree <repo>-wt/<ID> gets rwX for the agent user again" "INFO m-011: setfacl -R -m u:nobody:rwX (+ default) $T_TMP/repo-wt/m-011" "$out"
  hasnt "6. control: a dir that is not <repo>-wt/<ID> is never touched" "setfacl" "$(SPOOL_AGENT_USER=nobody SPOOL_MISTRAL_MAX_PRICE=3.50 r mistral m-012 "$T_TMP/repo-wt/m-011" s-1)$(SPOOL_AGENT_USER=nobody SPOOL_MISTRAL_MAX_PRICE=3.50 r mistral m-007 "$D" s-1)"
  hasnt "6. control: an agent that is the box user needs no ACL" "setfacl" "$(SPOOL_MISTRAL_MAX_PRICE=3.50 r mistral m-011 "$T_TMP/repo-wt/m-011" s-1)"
else
  echo "SKIP 6. the mistral worktree ACL: no setfacl on this box"
fi

# --- 5. agent-top sees a restored agent ---------------------------------------------------------
t_tmux
t_window 'tbx: CLE-14 restored' "bash -c \"printf '%s\\\\n' 'esc to interrupt'; exec -a 'restore-claude.sh CLE-14' sleep 600\"" >/dev/null
sleep 0.4
row="$(XDG_CONFIG_HOME="$T_TMP/cfg" bash "$T_SCRIPTS/agent-top.sh" | awk '$1=="CLE-14"{print $2, $3}')"
eq "5. agent-top reads a restored pane as a live claude agent" "claude busy" "$row"
# a session restorer that runs no restore-*.sh: the id the run-as hop exports
t_window 'tbx: CLE-15 other' "bash -c \"printf '%s\\\\n' 'esc to interrupt'; exec -a 'su - agent -c export MCP_BOT_AGENT_ID=\\\"CLE-15\\\"; exec /opt/x/bin/claude --resume s' sleep 600\"" >/dev/null
sleep 0.4
row="$(XDG_CONFIG_HOME="$T_TMP/cfg" bash "$T_SCRIPTS/agent-top.sh" | awk '$1=="CLE-15"{print $2, $3}')"
eq "5. ... and one whose hop exports MCP_BOT_AGENT_ID, kind from the CLI binary" "claude busy" "$row"
t_done
