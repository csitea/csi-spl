#!/usr/bin/env bash
# restore-core.inc.sh — the ONE resume launcher behind restore-claude.sh,
# restore-claude-plain.sh, restore-grok.sh, restore-agy.sh, restore-qwen.sh
# and restore-mistral.sh
# (ported from the frozen box engine, specs/048 SPL-1160).
#
# It RESUMES an interrupted agent session in a tmux window, in the directory it
# ran in: no new worktree, no fresh brief. Use it after the box or the tmux
# server restarted and the fleet died mid-flight. Like a spawn, the pane runs as
# the box user and the CLI as the agent user (spool_agent_exec), through
# spool-harness.sh, so the restored agent has its spool id and env again.
#
# An adapter declares, then calls restore_main "$@":
#   RESTORE_KIND        claude | grok | agy | qwen | mistral
#   RESTORE_ID_PREFIX   CLE | GRK | AGY | QWN (the <PREFIX>_TMUX_PANE it exports),
#                       or "" for a kind with no legacy prefix: the pane env
#                       name is then the kind's (MISTRAL_TMUX_PANE), as in spawn
#   RESTORE_BIN_VAR     CLAUDE_BIN | GROK_BIN | AGY_BIN | QWEN_BIN | MISTRAL_BIN
#   RESTORE_ARGS        a function: SESSION_ID -> the CLI args that resume it
#                       (the permission flags come from spool_claude_perm_flags)
#   RESTORE_KICK_FLAG   the flag before the kick pointer, or "" (positional); the
#                       kick itself goes to <spool root>/<id>/lifetime/kick.txt
#   RESTORE_KICK_MODE   brief (arg 4 is a brief file; the kick is composed:
#                       worker or neutral) | prompt (arg 4 is the kick itself)
# and MAY set (unset = nothing added, so the other kinds' lines stay byte-identical):
#   RESTORE_SID_OPTIONAL 1: an empty or '-' SESSION_ID is not refused;
#                       RESTORE_ARGS gets "" and resumes the directory's last
#                       session (mistral: --continue)
#   RESTORE_SID_FRESH   1: a '-' SESSION_ID (only '-', an empty one is still
#                       refused) is a role seat the identity restore found with
#                       no recorded session: RESTORE_ARGS gets "" and starts a
#                       NEW session, kicked to its <spool root>/<id>/handoff.md
#                       (claude, grok; SPL-2638)
#   RESTORE_EXEC_PREFIX words before spool-harness and the CLI, as spawn's
#                       SPAWN_EXEC_PREFIX (mistral: env -u MISTRAL_API_KEY ...)
#   RESTORE_EXTRA_FLAGS flags after the permission flags (mistral: --max-price N)
#   RESTORE_EXTRA_FLAGS_KEEP 1: RESTORE_EXTRA_FLAGS is ONLY the (checked)
#                       seat's record <spool root>/<id>/lifetime/launch/extra-flags,
#                       which its spawn wrote (claude: --mcp-config <file>, SPL-7686)
#   RESTORE_UMASK       the CLI's umask, passed as spool-harness --umask (qwen: 077)
#   RESTORE_NOBRIEF_CLAUSE the brief sentence of a brief-mode kick given no
#                       brief file (mistral: re-read the session's first message)
#
# The model (spec 184 row L3, owner Q4 "rot"): every restore re-resolves it
# from the setting in force (spool_agent_model; the task kind from
# SPAWN_TASK_KIND, else lifetime/category.json), never from lifetime/model.txt,
# which it rewrites as a record. The live check (spool_agent_models) refuses
# a model the CLI does not list, with one alert (spec 184 section 11). The words (spool_model_args) go
# after the extra flags, mistral's VIBE_ACTIVE_MODEL into RESTORE_EXEC_PREFIX.
# No model set: nothing added, the line stays byte-identical.
#
# Usage (every adapter): restore-<kind>.sh <TITLE> <RUNDIR> <SESSION_ID> [BRIEF_FILE|KICK]
# RESTORE_PRINT=1 prints the command instead of running it.
# RESTORE_CAUSE: why the seat was down, one word of _rs_cause, which the kick
# says; do_spl_agent_identity_restore passes it into the pane (SPL-8862).
set -uo pipefail
_RS_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=../lib/spool-env.inc.sh
. "$_RS_DIR/../lib/spool-env.inc.sh"
# shellcheck source=../lib/agent-dir.inc.sh
. "$_RS_DIR/../lib/agent-dir.inc.sh"
# shellcheck source=../lib/agent-state.inc.sh
. "$_RS_DIR/../lib/agent-state.inc.sh"
# shellcheck source=../lib/agent-models.inc.sh
. "$_RS_DIR/../lib/agent-models.inc.sh"
# shellcheck source=../lib/model-guard.inc.sh
. "$_RS_DIR/../lib/model-guard.inc.sh"
# shellcheck source=../lib/lane-mem.inc.sh
. "$_RS_DIR/../lib/lane-mem.inc.sh"
# shellcheck source=../lib/seat-tree.inc.sh
. "$_RS_DIR/../lib/seat-tree.inc.sh"
# shellcheck source=../lib/workspace-repo.inc.sh
. "$_RS_DIR/../lib/workspace-repo.inc.sh"
# shellcheck source=../lib/ws-lane-user.inc.sh
. "$_RS_DIR/../lib/ws-lane-user.inc.sh"

_rs_fail() { echo "ERROR: $*" >&2; [ "${RESTORE_PRINT:-0}" = 1 ] && exit 1; exec env HISTSIZE=-1 HISTFILESIZE=-1 BASHOPTS=histappend bash --norc; }

# _rs_cause: RESTORE_CAUSE as the words after "this session was" in a kick. A
# closed list: no cause or an unknown word is the neutral one, never a guess,
# and the word itself never reaches the note (SPL-8862).
_rs_cause() {
  case "${RESTORE_CAUSE:-}" in
    login-renewal) echo "stopped because the login of this box was renewed," ;;
    login-check)   echo "found stuck or ended by the login check," ;;
    machine-start) echo "killed when the box and its tmux server restarted," ;;
    by-hand)       echo "stopped and then restored by hand," ;;
    *)             echo "stopped" ;;
  esac
}

# The kick for a claude restore with RESTORE_KICK_MODE=brief. Only an agent in
# its own lane worktree gets the integration steps; an orchestrator (xxx-00,
# ORC) or a session outside a lane worktree (not a git work tree, or a main
# checkout on its trunk) is told nothing about git - the worker kick would be
# destructive there.
_rs_kick() {  # TITLE RUNDIR BRANCH BRIEF
  local title="$1" rundir="$2" branch="$3" brief="$4" gd cd kind=worker clause=""
  if [ -n "$brief" ] && [ -f "$brief" ]; then clause="Re-read your task brief at ${brief} to reload the full scope. "
  else clause="${RESTORE_NOBRIEF_CLAUSE:-}"; fi
  if agent_is_orc "$title" || [ "${title#ORC}" != "$title" ]; then kind=neutral
  else
    gd="$(spool_dir_git "$rundir" rev-parse --path-format=absolute --git-dir 2>/dev/null || true)"
    cd="$(spool_dir_git "$rundir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
    if [ -z "$gd" ]; then kind=neutral
    elif [ "$gd" = "$cd" ]; then case "$branch" in ""|HEAD|master|main) kind=neutral ;; esac
    fi
  fi
  if [ "$kind" = worker ]; then
    printf '%s' "SESSION RESTORED: this session was $(_rs_cause) and has just been resumed in the same worktree (${rundir}, branch ${branch}). Before doing anything else, re-establish ground truth, because your last in-context belief about the tree may be one step ahead of what actually landed on disk: run git status and git log --oneline -12 here, and re-check any file you were in the middle of editing. ${clause}Then read your spool inbox (spool recv). Then state a 3-line status (what is committed, what is still open, next step) and continue the work from there, all the way through the integration and closing steps you were originally given: rebase onto the trunk, re-run the module tests, fast-forward push, leak-gate the commit identity, then tear down this worktree. Keep working autonomously; do not ask for confirmation to continue."
  else
    printf '%s' "SESSION RESTORED: this session was $(_rs_cause) and has just been resumed in ${rundir}. This is not an agent worktree, so this restore implies NO git step: no rebase, no push, no worktree teardown. Before acting, re-check the state you were working with (your spool inbox, anything you were waiting on, the files you last touched) because your last in-context belief may be ahead of what actually happened. State a 3-line status (what is done, what is open, what you are waiting for), then continue only what was already in progress."
  fi
}

# The kick of a fresh role seat (RESTORE_SID_FRESH, '-'): no session to
# resume, so the new one reads, after the truth rule (SPL-7809: a new session
# has no seed of its own), the role handoff, then its brief (arg 4 when a
# file, else lifetime/brief.md) and its inbox.
_rs_fresh_kick() {  # TITLE RUNDIR ARG4
  local ho="$SPOOL_ROOT/$1/handoff.md" brief=""
  if [ -n "$3" ] && [ -f "$3" ]; then brief="$3"
  elif [ -s "$SPOOL_ROOT/$1/lifetime/brief.md" ]; then brief="$SPOOL_ROOT/$1/lifetime/brief.md"; fi
  printf '%s' "$(spool_truth_rule) FRESH START: this seat was $(_rs_cause) and no session of the role seat $1 was recorded, so this is a NEW session of that seat in $2, not a resume. First read your role handoff at ${ho}${brief:+, then your brief at ${brief}}, then your spool inbox (spool recv). State a 3-line status (what the role holds, what is open, what you are waiting for), then continue your role from there."
}

# _rs_clear_hold ID: spec 102 6.1, the hold "does not expire; the admin's
# restart clears it". A restore by hand (an adapter a person runs, or
# do_spl_agent_identity_restore with IDENTITY_RESTORE_IDS) IS that admin act:
# <id>/lifetime/heldout and <WD_DIR>/<id>.heldout go, one HOLD-CLEARED line in
# wd.log, so the next watchdog boot pass brings the id back (sat drill 4,
# 2026-10-09: three seats restored by hand in drill 3 stayed held out at the
# boot). The automatic identity restore sets RESTORE_KEEP_HOLD=1: no admin act.
_rs_clear_hold() {  # ID
  local lt="$SPOOL_ROOT/$1/lifetime/heldout" wd="${WD_STATE_DIR:-$SPOOL_ROOT/dispatch/wd}/$1.heldout" was res=OK
  [ "${RESTORE_KEEP_HOLD:-0}" = 1 ] && return 0
  [ -e "$lt" ] || [ -e "$wd" ] || return 0
  was="$(head -c 200 "$lt" 2>/dev/null | tr '\n' ' ')"
  rm -f "$lt" "$wd" 2>/dev/null || true
  if [ -e "$lt" ] || [ -e "$wd" ]; then res=FAIL; fi
  echo "$(date -u +%FT%TZ) HOLD-CLEARED $res $1: restored by hand (restore-${RESTORE_KIND}.sh as $(id -un)); was: ${was:-$wd only}" \
    >> "$SPOOL_ROOT/dispatch/wd.log" 2>/dev/null || true
  echo "hold of $1 cleared ($res): a restore by hand is the admin's clearing act (spec 102 6.1)"
}

# _rs_write_kick FILE KICK: the kick goes to a file and the CLI's argv carries
# only its path, as a spawn's seed does (c-698 2026-10-09: 'pkill -f' on a
# word in a prompt killed every seat whose argv held it).
_rs_write_kick() {  # FILE KICK
  local f="${SPOOL_ROOT}${1#"${RS_SROOT:-$SPOOL_ROOT}"}"  # the box's own copy
  mkdir -p "${f%/*}" 2>/dev/null && chmod 0775 "${f%/*}" 2>/dev/null
  printf '%s' "$2" 2>/dev/null > "$f" || return 1
  chmod 0664 "$f" 2>/dev/null || true
  [ "$f" = "$1" ] || ws_lane_put "${f%/*}" "${1%/lifetime/*}" "${1##*/}"
}

# _rs_mem ID: the lane's memory scope prefix (SPL-8044, lib/lane-mem.inc.sh)
# in RS_MEM_PREFIX, "" for no limit; a bad value refuses the restore.
_rs_mem() {  # ID
  RS_MEM_PREFIX="$(spool_lane_mem_prefix "$1")" || _rs_fail "lane memory limit: a bad value (see above)"
}

# _rs_model ID: the model this restore starts on, re-resolved from the setting
# in force (spec 184 row L3, owner Q4 "rot"): spool_agent_model with the task
# kind of SPAWN_TASK_KIND, else lifetime/category.json .work_kind. Never read
# from lifetime/model.txt, a record only (7.1.4). Live check (Q3 "liv", 4 step
# 3): a model the CLI's list (spool_agent_models) does not hold REFUSES the
# restore with one alert (spec 184 section 11, SPL-7759: it replaces "starts
# on the CLI default"); a vendor with no list (exit 4) skips the check; a
# full claude name passes on syntax alone (G8). Sets RS_MODEL (model or "")
# and RS_MODEL_FLAGS (spool_model_args, after the extra flags); mistral's
# VIBE_ACTIVE_MODEL goes onto RESTORE_EXEC_PREFIX instead.
_rs_model() {  # ID
  _rs_model_pick "$1"
  RS_MODEL_FLAGS="$(spool_model_args "$RESTORE_KIND" "$RS_MODEL")" || RS_MODEL_FLAGS=""
  [ -n "$RS_MODEL_FLAGS" ] || RS_MODEL=""  # a vendor with no model words (qwen, codex) starts on its default
  # agy's quota fallback (spec 184 10) already put its own --model in the extra
  # flags: it wins over the cnf default, one --model on the line
  case " ${RESTORE_EXTRA_FLAGS:-} " in *" --model "*) RS_MODEL_FLAGS=""; RS_MODEL="" ;; esac
  if [ "$RESTORE_KIND" = mistral ] && [ -n "$RS_MODEL_FLAGS" ]; then
    RESTORE_EXEC_PREFIX="${RESTORE_EXEC_PREFIX:-env} ${RS_MODEL_FLAGS}"; RS_MODEL_FLAGS=""
  fi
}

_rs_model_pick() {  # ID -> RS_MODEL
  local k="${SPAWN_TASK_KIND:-}" m list line
  RS_MODEL=""
  [ -n "$k" ] || k="$(jq -r '.work_kind // empty' "$SPOOL_ROOT/$1/lifetime/category.json" 2>/dev/null || true)"
  m="$(spool_agent_model "$RESTORE_KIND" "$k")" || m=""
  [ -n "$m" ] || return 0
  if list="$(spool_agent_models "$RESTORE_KIND" 2>/dev/null)"; then
    if ! grep -qxF -- "$m" <<<"$list" && ! { [ "$RESTORE_KIND" = claude ] && [[ "$m" == claude-* ]]; }; then
      # spec 184 section 11 (SPL-7759, owner 5d24fb2f): refused, never the CLI default
      line="$(spool_model_refusal "$RESTORE_KIND" "$m" "$list")"
      [ "${RESTORE_PRINT:-0}" = 1 ] || spool_model_alert "$1: $line" "$1"
      _rs_fail "$line"
    fi
  else
    echo "WARN the ${RESTORE_KIND} live model list is unread: ${m} is not checked before the start" >&2
  fi
  RS_MODEL="$m"
}

# _rs_model_watch ID PANE: spec 184 section 11 (SPL-7759): a detached
# model-call-watch.sh stops the restored seat at its first model call that
# does not run the model of this start (RS_MODEL, else agy's fallback
# --model in the extra flags). agy and claude only; SPAWN_MODEL_WATCH=0, no
# pane or no model: nothing.
_rs_model_watch() {  # ID PANE
  local m="${RS_MODEL:-}"
  case "$RESTORE_KIND" in agy|claude) ;; *) return 0 ;; esac
  [ "${SPAWN_MODEL_WATCH:-1}" != 0 ] && [ -n "${2:-}" ] || return 0
  [ -n "$m" ] || m="$(sed -nE "s/.*--model '([^']+)'.*/\1/p" <<<"${RESTORE_EXTRA_FLAGS:-}")"
  [ -n "$m" ] || return 0
  mkdir -p "$SPOOL_ROOT/$1/lifetime" 2>/dev/null
  MODEL_WATCH_SINCE="$(( $(date +%s) - 5 ))" setsid -f bash "$_RS_DIR/model-call-watch.sh" "$1" "$RESTORE_KIND" "$m" "$2" \
    </dev/null >>"$SPOOL_ROOT/$1/lifetime/model-watch.log" 2>&1 || true
}

# _rs_write_model ID: lifetime/model.txt, the model this restore started on or
# cli-default (spec 184 7.1.4). Non-fatal. With PANE it also starts the
# first-call watcher (_rs_model_watch).
_rs_write_model() {  # ID [PANE]
  mkdir -p "$SPOOL_ROOT/$1/lifetime" 2>/dev/null || true
  printf '%s\n' "${RS_MODEL:-cli-default}" 2>/dev/null > "$SPOOL_ROOT/$1/lifetime/model.txt" || true
  [ -z "${2:-}" ] || _rs_model_watch "$1" "$2"
}

# _rs_extra_flags ID: RESTORE_EXTRA_FLAGS_KEEP=1: the extra flags are the
# seat's record (lifetime/launch/extra-flags, SPL-7686) and nothing else; an
# inherited RESTORE_EXTRA_FLAGS is dropped, never trusted (R7 a-824 W3). A
# refused record fails the restore.
_rs_extra_flags() {  # ID
  [ "${RESTORE_EXTRA_FLAGS_KEEP:-0}" = 1 ] || return 0
  RESTORE_EXTRA_FLAGS="$(spool_extra_flags_read "$1")" || _rs_fail "the recorded extra flags of $1 ($(spool_extra_flags_file "$1")) are refused (above)"
}

_rs_kick_flag() {  # SID -> prints the kick flag and a space, or nothing
  # claude's --mcp-config is variadic: with recorded extra flags and no
  # --resume after them (a fresh seat, sid '-'), the kick would be read as one
  # more config file and claude exits; '--' ends the options (SPL-7718).
  local f="${RESTORE_KICK_FLAG:-}"
  [ -z "$f" ] && [ "$RESTORE_KIND" = claude ] && [ -n "${RESTORE_EXTRA_FLAGS:-}" ] && [ -z "${1:-}" ] && f="--"
  [ -n "$f" ] && printf '%s ' "$f"
  return 0
}

# An agent runs only in a tmux window (SPL-8341): no pane, no restore.
_rs_need_window() {
  local why
  [ "${RESTORE_PRINT:-0}" = 1 ] || why="$(seat_need_window)" || _rs_fail "$why"
}

# An agy seat of a workspace hosted on this box comes back on that workspace's
# own sign-in or not at all (lib/ws-lane-user.inc.sh, SPL-10374). RS_SROOT: the
# session's spool root, <home>/spool for such a seat as at its start (SPL-10383).
_rs_ws_lane() {  # ID
  local t why x
  t="$(ws_lane_tenant "$1")" RS_SROOT="$SPOOL_ROOT"
  why="$(ws_lane_refusal "$RESTORE_KIND" "$t")" || _rs_fail "$why"
  x="$(ws_lane_user "$RESTORE_KIND" "$t")" && [ "$SPOOL_ROOT" != "${x#* }/spool" ] || return 0
  RS_SROOT="${x#* }/spool"
  printf -v "$RESTORE_BIN_VAR" '%s' "$(ws_lane_bin)"
  [ -n "${!RESTORE_BIN_VAR}" ] || _rs_fail "'$SPOOL_AGENT_USER' has no agy CLI on this box"
}

# A RUNDIR closed to the box user counts when the agent user can enter it (SPL-7926).
restore_main() {
  local title="${1:-}" rundir="${2:-}" sid="${3:-}" arg4="${4:-}" bin_var bin branch kick="" kick_esc kick_file display cur args cmd stub pane sock pane_env fresh=""
  SPOOL_ENV_NO_BINS=0 spool_env_resolve; _rs_need_window
  spool_valid_id "$title" 2>/dev/null || _rs_fail "TITLE '${title}' is not an agent id (e.g. ${RESTORE_ID_PREFIX:-${RESTORE_KIND:0:1}}-07)"
  { [ -n "$rundir" ] && [ -d "$rundir" ]; } || spool_agent_dir "$rundir" >/dev/null || _rs_fail "RUNDIR '${rundir}' does not exist - the session cannot be restored in place; spawn it again"
  [ "$sid" = - ] && [ "${RESTORE_SID_FRESH:-0}" = 1 ] && { sid=""; fresh=1; }
  [ "$sid" = - ] && [ "${RESTORE_SID_OPTIONAL:-0}" = 1 ] && sid=""
  [ -n "$sid" ] || [ "${RESTORE_SID_OPTIONAL:-0}" = 1 ] || [ -n "$fresh" ] || _rs_fail "a session id is required"
  _rs_ws_lane "$title"; _rs_extra_flags "$title"
  pane_env="${RESTORE_ID_PREFIX:-${RESTORE_KIND^^}}"
  bin_var="$RESTORE_BIN_VAR"; bin="${!bin_var:-$RESTORE_KIND}"
  branch="$(spool_dir_git "$rundir" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
  case "$RESTORE_KICK_MODE" in
    brief)  kick="$(_rs_kick "$title" "$rundir" "$branch" "$arg4")" ;;
    prompt) kick="$arg4" ;;
  esac
  [ -n "$fresh" ] && kick="$(_rs_fresh_kick "$title" "$rundir" "$arg4")"
  display="$(an_decorate "$title")"

  # The restorer recreated the window under its SAVED name, which may predate
  # the box tag: give it the tag, keeping the title.
  pane="${TMUX_PANE:-}"; sock="${TMUX:-}"; sock="${sock%%,*}"
  if [ -n "$pane" ] && [ "${RESTORE_PRINT:-0}" != 1 ]; then
    cur="$(tmux -u list-panes -a -F '#{pane_id}	#{window_name}' 2>/dev/null | awk -F'\t' -v p="$pane" '$1 == p { sub(/^[^\t]*\t/, ""); print; exit }')"
    [ -n "$cur" ] && [ "$(an_decorate "$cur")" != "$cur" ] && tmux -u rename-window -t "$pane" "$(an_decorate "$cur")" 2>/dev/null
  fi

  _rs_model "$title"; _rs_mem "$title"
  args="$(spool_claude_perm_flags "$RESTORE_KIND")${RESTORE_EXTRA_FLAGS:+ ${RESTORE_EXTRA_FLAGS}}${RS_MODEL_FLAGS:+ ${RS_MODEL_FLAGS}} $("$RESTORE_ARGS" "$sid")" || _rs_fail "no permission flags for ${RESTORE_KIND}"
  [ "$RESTORE_KIND" = claude ] && args="--name '${display}' ${args}"
  cmd="export ${pane_env}_TMUX_PANE='${pane}' ${pane_env}_TMUX_SOCK='${sock}' SPOOL_ROOT='${RS_SROOT}' SPOOL_AGENT_ID='${title}' MCP_BOT_AGENT_ID='${title}' SPOOL_SEAT_BOX_USER='${SPOOL_BOX_USER}' SPOOL_SEAT_TMUX_SOCKET='${SPOOL_TMUX_SOCKET}' ${SPOOL_CLI_ENV}; cd '${rundir}' && exec ${RS_MEM_PREFIX:+${RS_MEM_PREFIX} }${RESTORE_EXEC_PREFIX:+${RESTORE_EXEC_PREFIX} }bash '${_RS_DIR}/spool-harness.sh' --as '${title}' --mirror ${RESTORE_UMASK:+--umask '${RESTORE_UMASK}' }-- '${bin}' ${args}"
  stub="$(spool_agent_cmd_text) -c 'cd \"${rundir}\" ; ${RESTORE_UMASK:+umask ${RESTORE_UMASK} ; }${RESTORE_EXEC_PREFIX:+${RESTORE_EXEC_PREFIX} }${bin##*/} ${args}'"
  kick_file="${RS_SROOT}/${title}/lifetime/kick.txt"
  if [ -n "$kick" ]; then spool_dq_escape kick_esc "Read and follow your restore note: ${kick_file}"; fi
  if [ "${RESTORE_PRINT:-0}" = 1 ]; then
    printf '%s\n' "${cmd}${kick:+ $(_rs_kick_flag "$sid")\"${kick_esc}\"}"
    [ -n "$kick" ] && printf 'KICK-BEGIN %s\n%s\nKICK-END\n' "$kick_file" "$kick"
    return 0
  fi

  _rs_clear_hold "$title"
  _rs_write_model "$title" "$pane"
  if [ -n "$kick" ] && ! _rs_write_kick "$kick_file" "$kick"; then
    echo "WARN ${title}: cannot write the kick to ${kick_file}; restoring without it" >&2
    kick=""
  fi
  history -s "$stub" 2>/dev/null || true
  echo "════════════════════════════════════════════════════════════════════"
  echo " RESTORING ${title} (${RESTORE_KIND})"
  echo "   dir      : ${rundir}${branch:+ (branch ${branch})}"
  if [ -n "$fresh" ]; then echo "   session  : <a new one, from the role handoff>"
  else echo "   session  : ${sid:-<the last one in this dir>}"; fi
  echo "   re-resume: ${stub}"
  echo "════════════════════════════════════════════════════════════════════"
  # A kick re-orients the restored session and keeps the TUI up. If this CLI
  # build refuses the kick together with a resume, come back without it rather
  # than let the window die.
  if [ -n "$kick" ]; then
    spool_agent_exec "${cmd} $(_rs_kick_flag "$sid")\"${kick_esc}\"" || spool_agent_exec "$cmd"
  else
    spool_agent_exec "$cmd"
  fi
  echo
  echo "════════════════════════════════════════════════════════════════════"
  echo " Restored ${RESTORE_KIND} session '${title}' ended. Pane kept open so the"
  echo " window stays visible. Up-arrow recalls: ${stub}"
  echo "════════════════════════════════════════════════════════════════════"
  local hist="${HISTFILE:-$HOME/.bash_history}"
  [ -n "$hist" ] && printf '%s\n' "$stub" >>"$hist" 2>/dev/null
  # --norc: the box user's ~/.bashrc may run `git config --global` (an identity
  # loader); a rotation kills this pane a second later and left a stale
  # ~/.gitconfig.lock that failed every agent's global git config (SPL-1898).
  # The env keeps it from cutting ~/.bash_history to 500 lines (SPL-3892).
  exec env HISTSIZE=-1 HISTFILESIZE=-1 BASHOPTS=histappend bash --norc
}
