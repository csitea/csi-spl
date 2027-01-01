#!/usr/bin/env bash
# test-agent-identity-restore-agy.sh — an agy seat comes back after a reboot
# (SPL-10376). After a box boot three agy reviewers stayed down: a fresh agy
# has no conversation flag in its argv, so each record had session_id null.
#
#   1. record: two seats started in the same minute each get their OWN
#      conversation; a seat resumed with --conversation keeps that one
#   2. no guess, the record stays null: the folder's row names a conversation
#      with another seat's seed, one from before the process started (an id
#      used again), one with no seed prompt, one whose path only starts alike,
#      or the worktree is deleted
#   3. a pass that cannot read the store keeps what an earlier pass read
#   4. restore-plan holds both seats; a seat with no session, and a retired
#      (finished) one, do not come back; the action's dry run plans them
#   5. restore-agy.sh with no kick tells the seat its background commands are
#      dead; a kick it is given is passed as it is
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
t_agy_stub
unset TMUX TMUX_PANE SPOOL_BOX_TAG BOX_TAG SPOOL_AGENT_ID MCP_BOT_AGENT_ID
P="$T_TMP/proc"; H="$T_TMP/home"; W="$T_TMP/wt"; G="$H/.gemini/antigravity-cli"
mkdir -p "$P" "$T_TMP/proc-after-boot" "$G/cache" "$W" "$SPOOL_ROOT/agents"
export AI_PROC_ROOT="$P" AI_PANES_FILE="$T_TMP/panes" IDENTITY_RESTORE_LANE_ROW=0
ME="$(id -un)"; export AI_TRANSCRIPT_HOME_MAP="$ME:$H" IDENTITY_RESTORE_USER="$ME"
. "$T_FEAT/lib/agent-identity.inc.sh"
BT=1760745600 TCK="$(getconf CLK_TCK)"
printf 'btime %s\n' "$BT" > "$P/stat"; : > "$AI_PANES_FILE"; echo '{}' > "$G/cache/last_conversations.json"

proc() {  # PID START-SEC ID [ARGS...]
  local pid="$1" start=$(( $2 * TCK )) id="$3"; shift 3
  mkdir -p "$P/$pid" "$W/$id"
  printf '%s\0' agy --dangerously-skip-permissions "$@" > "$P/$pid/cmdline"
  printf 'SPOOL_AGENT_ID=%s\0HOME=%s\0' "$id" "$H" > "$P/$pid/environ"
  ln -sfn "$W/$id" "$P/$pid/cwd"
  printf '%s (agy) S 1 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 %s 0\n' "$pid" "$start" > "$P/$pid/stat"
  printf 'Uid:\t%s\t%s\t%s\t%s\n' "$(id -u)" "$(id -u)" "$(id -u)" "$(id -u)" > "$P/$pid/status"
}
conv() {  # FOLDER-ID CONV CREATED-SEC TEXT: a conversation, and the folder's row for it
  local d="$G/brain/$2/.system_generated/logs" c="$G/cache/last_conversations.json"
  mkdir -p "$d"
  jq -nc --arg t "$(date -u -d "@$((BT + $3))" +%FT%TZ)" --arg x "$4" \
    '{type: "USER_INPUT", created_at: $t, content: "<USER_REQUEST>\n\($x)\n</USER_REQUEST>"}' > "$d/transcript_full.jsonl"
  jq --arg w "$W/$1" --arg c "$2" '.[$w] = $c' "$c" > "$c.new" && mv "$c.new" "$c"
}
seed() { echo "Read and follow your seed: $SPOOL_ROOT/$1/lifetime/prompt.txt"; }
sid() { jq -r '.session_id' "$SPOOL_ROOT/agents/$1.json"; }

proc 101 1000 a-901; conv a-901 c-901 1003 "$(seed a-901)"
proc 102 1001 a-902; conv a-902 c-902 1003 "$(seed a-902)"
proc 103 1000 a-903 --conversation c-old; conv a-903 c-903 1003 "$(seed a-903)"
proc 104 1000 a-904; conv a-904 c-904 1003 "$(seed a-901)"
proc 105 1000 a-905; conv a-905 c-905 900 "$(seed a-905)"
proc 106 1000 a-906; conv a-906 c-906 1003 "hello"
proc 107 1000 a-907; conv a-907 c-907 1003 "$(seed a-907).bak"
proc 108 1000 a-908; conv a-908 c-908 1003 "$(seed a-908)"; ln -sfn "$W/a-908 (deleted)" "$P/108/cwd"
proc 109 1000 a-909; conv a-909 c-909 1003 "$(seed a-909)"

# --- 1..3 record -------------------------------------------------------------------
ai_record --apply >/dev/null
eq "1. two seats of one minute: the first has its own conversation" c-901 "$(sid a-901)"
eq "1. ... and the second its own" c-902 "$(sid a-902)"
eq "1. a seat resumed with --conversation keeps that one" c-old "$(sid a-903)"
eq "2. the row names a conversation of another seat: null" null "$(sid a-904)"
eq "2. a conversation older than the process: null" null "$(sid a-905)"
eq "2. no seed prompt: null" null "$(sid a-906)"
eq "2. a path that only starts like the seed: null" null "$(sid a-907)"
eq "2. a deleted worktree: null" null "$(sid a-908)"
mv "$G" "$G.off"; ai_record --apply >/dev/null; mv "$G.off" "$G"
eq "3. an unreadable store keeps the same process's conversation" c-901 "$(sid a-901)"

# --- 4 the restore -----------------------------------------------------------------
ai_py retire a-909 20260101T000000Z >/dev/null  # its verdict sent, its window closed
export AI_PROC_ROOT="$T_TMP/proc-after-boot"  # the boot: no process
plan="$(ai_py restore-plan --since 2000-01-01T00:00:00Z --agent-user "$ME" < /dev/null)"
has "4. the plan holds the first seat" "RESTORE	a-901	agy	$ME	c-901	$W/a-901	" "$plan"
has "4. ... and the second" "RESTORE	a-902	agy	$ME	c-902	$W/a-902	" "$plan"
has "4. control: a seat with no certain match is refused" "REFUSE	a-904	its session is unknown; not guessing one" "$plan"
hasnt "4. a finished, retired seat does not come back" "a-909" "$plan"
out="$(PROJ_PATH="$T_REPO/csi-spl-orc" DRY_RUN=1 bash -c 'do_log() { echo "$*"; }
  . "$PROJ_PATH/src/bash/run/spl-agent-identity-restore.func.sh"; do_spl_agent_identity_restore')"
has "4. the boot restore's dry run plans it" "RESTORE a-901: agy session c-901 in $W/a-901" "$out"

# --- 5 the kick --------------------------------------------------------------------
r() { RESTORE_PRINT=1 AGY_BIN=agy RESTORE_CAUSE=machine-start bash "$T_SCRIPTS/restore-agy.sh" a-901 "$W/a-901" c-901 "$@" 2>&1; }
git init -q -b a-901-x "$W/a-901"  # a commit: a branch with none reads as no branch
git -C "$W/a-901" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m x
out="$(r)"
has "5. no kick given: the seat still gets one" "--conversation c-901 --prompt-interactive \"Read and follow your restore note: $SPOOL_ROOT/a-901/lifetime/kick.txt\"" "$out"
has "5. ... that says its background commands are dead" "Every background command you started before is dead" "$out"
out="$(r 'go on')"
has "5. a given kick is passed as it is" "KICK-BEGIN $SPOOL_ROOT/a-901/lifetime/kick.txt
go on
KICK-END" "$out"

t_done
