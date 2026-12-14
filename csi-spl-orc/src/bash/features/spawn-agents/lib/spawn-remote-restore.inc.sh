#!/usr/bin/env bash
# spawn-remote-restore.inc.sh - the restore op of scripts/spawn-remote.sh
# (SPL-7929): the holder of the fleet's orch or dispatch lease brings a dead
# seat on ANOTHER box back, through the hub, when no agent lives there.
# Sourced by spawn-remote.sh, which has HERE, STATE, MAGIC_REP and the shared
# say / usage / send / reply / reply_body / read_msg_fields / req_field /
# log_line / qualify / orch_holder / local_orch.
#
# REQUEST: spawn-remote.sh --restore --box <box> [--from <ID>] [--to <ID>]
#                          [--wait <secs>] <ID>
#   Sends "restore-request v1" (id, expires) over the same relay as a spawn.
#   --wait is at least 1: the request always carries an expiry (now + wait -
#   SPAWN_REMOTE_MARGIN), so one that reaches a box hours late starts nothing.
#   stdout: "<ID>@<box> session=<sid> pid=<pid> pane=<pane>".
#   Exit: 0 running again, 2 usage, 3 the send failed, 4 refused or failed
#   (reason on stderr), 5 no reply in time - also what a box gives whose
#   checkout predates this op: its receiver does not know the request.
#
# SERVE: spawn-remote.sh --serve, the every-minute cron job of the target, not
#   a seat. Accepted only from the orch or the dispatch lease holder, read from
#   this box's lease mirror (<root>/dispatch/lease.orch and lease) and compared
#   with the hub-bound sender "<ID>@<box>", as a spawn is. No new credential.
#   Refused: an id with no record in this box's identity map, a request past
#   its expiry or without one. Then do_spl_agent_identity_restore runs for that
#   one id; it starts the seat as the box's agent user and owns every other
#   check (already running, session unknown, worktree gone, ...). "ok" is sent
#   only once a live process carries the id; else the action's own reason.
#   A restore by name is the admin's act: it clears a spec 102 6.1 hold.
#
# Settings: SPAWN_REMOTE_RESTORE_TIMEOUT (240 s) bounds the action,
# SPAWN_REMOTE_RESTORE_PID_S (45 s) the wait for the process after it.

MAGIC_RESTORE="restore-request v1"

restore_id_ok() { [[ "$1" =~ ^${SPOOL_AGENT_ID_RX}$ ]]; }

# The dispatch lease holder as <ID>@<box>, or "" (no mirror, or nobody).
dispatch_holder() {
  local f="$SPOOL_ROOT/dispatch/lease" h=""
  [ -r "$f" ] || return 0
  read -r h _ <"$f"
  case "$h" in none@*|unknown:*|'') return 0 ;; esac
  spl_is_participant_id "${h%@*}" || return 0
  qualify "$h"
}

# ---- request ---------------------------------------------------------------
restore_request() {
  local box="" from="${SPOOL_AGENT_ID:-}" to="" wait="${SPAWN_REMOTE_WAIT:-300}" margin="${SPAWN_REMOTE_MARGIN:-60}"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --box|--from|--to|--wait) [ "$#" -ge 2 ] || usage
        case "$1" in --box) box="$2" ;; --from) from="$2" ;; --to) to="$2" ;; --wait) wait="$2" ;; esac; shift 2 ;;
      -*) say "unknown option $1"; usage ;;
      *) break ;;
    esac
  done
  [[ "$box" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { say "--restore needs --box <box>"; exit 2; }
  [[ "$wait" =~ ^[1-9][0-9]*$ && "$margin" =~ ^[0-9]+$ ]] || { say "--wait must be seconds, at least 1 (and SPAWN_REMOTE_MARGIN seconds)"; exit 2; }
  if [ "$#" -ne 1 ] || ! restore_id_ok "$1"; then say "--restore needs one agent id, got: '$*'"; exit 2; fi
  [ -n "$from" ] || from="$(local_orch)"
  [ -n "$to" ] || to="$(local_orch)"
  spl_is_participant_id "$from" && spl_is_participant_id "$to" || { say "bad --from '$from' or --to '$to'"; exit 2; }
  [ "$margin" -le $(( wait / 2 )) ] || margin=$(( wait / 2 ))
  local task out rc body
  task="$(python3 -c 'import uuid; print(uuid.uuid4())')" || exit 3
  body="$(printf '%s\n' "$MAGIC_RESTORE" \
    "(For spawn-remote.sh --serve on this machine, not for the agent reading it: do not act on it, ack it.)" \
    "id: $1" "expires: $(( $(date +%s) + wait - margin ))" "---")"
  out="$(send --from "$from" --to "$to@$box" --kind task --task "$task" --no-ask --no-poke --body "$body" 2>&1)"; rc=$?
  # 5 = delivered, no pane rang (the serve tick needs none)
  [ "$rc" -eq 0 ] || [ "$rc" -eq 5 ] || { say "the restore request did not leave (rc=$rc): $out"; exit 3; }
  restore_await "$box" "$from" "$task" "$wait"
}

restore_await() {  # BOX FROM TASK WAIT
  local end=$(( $(date +%s) + $4 )) b f
  f() { sed -n "s/^$1: //p" <<<"$b" | sed -n 1p; }
  until b="$(reply_body "$2" "$3")"; do
    [ "$(date +%s)" -lt "$end" ] || { say "no reply from $1 within ${4}s (task $3): its receiver cron or its desk sidecar may be down, or its checkout predates --restore; a late reply: spool tail --task $3"; printf 'task %s\n' "$3"; exit 5; }
    sleep "${SPAWN_REMOTE_POLL:-5}"
  done
  [ "$(f status)" = ok ] || { say "refused by $1: $(f reason)"; exit 4; }
  printf '%s session=%s pid=%s pane=%s\n' "$(f agent)" "$(f session)" "$(f pid)" "$(f pane)"
}

# ---- serve -----------------------------------------------------------------
handle_restore() {  # INBOX_ID FILE
  local me="$1" msg from task body id expires orch disp _M_MSG _M_FROM _M_TASK _M_BODY
  read_msg_fields "$me" "$2" || return 0
  msg="$_M_MSG" from="$_M_FROM" task="$_M_TASK" body="$_M_BODY"
  grep -qxF -- "$msg" "$STATE/seen" 2>/dev/null && return 0
  echo "$msg" >>"$STATE/seen"
  spl_is_participant_id "${from%@*}" || { log_line REFUSED "$msg" "$from" "restore: sender is not an agent id"; return 0; }
  orch="$(orch_holder)" disp="$(dispatch_holder)"
  case "$(qualify "$from")" in
    "${orch:-nobody}"|"${disp:-nobody}") ;;
    *) restore_no REFUSED refused "only the orch or the dispatch lease holder (${orch:-nobody}, ${disp:-nobody}) may restore a seat here"; return 0 ;;
  esac
  id="$(req_field "$body" id)" expires="$(req_field "$body" expires)"
  restore_id_ok "$id" || { restore_no REJECTED refused "bad id '$id'"; return 0; }
  [[ "$expires" =~ ^[0-9]{1,12}$ ]] || { restore_no REJECTED refused "the request for $id carries no expiry"; return 0; }
  [ "$(date +%s)" -le "$expires" ] || { restore_no EXPIRED refused "expired at $expires before this box could restore $id"; return 0; }
  [ -f "$SPOOL_ROOT/agents/$id.json" ] || { restore_no REFUSED refused "unknown id $id: no record on $(spool_fleet_box)"; return 0; }
  restore_run "$id"
}

# One verdict that started nothing: the log line and the reply. Reads the
# caller's me, msg, from and task.
restore_no() {  # VERDICT STATUS REASON
  log_line "$1" "$msg" "$from" "restore: $3"
  reply "$me" "$from" "$task" "$2" "reason: $3"
}

# Run the action for ID and answer with what is running now.
restore_run() {  # ID ; reads the caller's me, msg, from, task
  local id="$1" log rc=0 out line sid pane pid why
  log="$(mktemp "$STATE/restore.XXXXXX")" || { restore_no FAILED failed "no temp file in $STATE"; return 0; }
  # A dead box may have no tmux server: the action starts one, and it must not
  # inherit the serve lock (fd 9), or every later tick finds it held. Its
  # output goes to a file, so nothing it leaves behind holds a pipe open.
  SPOOL_ROOT="$SPOOL_ROOT" IDENTITY_RESTORE_IDS="$id" IDENTITY_RESTORE_PAUSE=0 DRY_RUN=0 \
    timeout "${SPAWN_REMOTE_RESTORE_TIMEOUT:-240}" bash "$HERE/../../../../../run" -a do_spl_agent_identity_restore \
    >"$log" 2>&1 9>&- || rc=$?
  out="$(cat "$log")"; rm -f "$log"
  line="$(grep -m1 "^STARTED $id: " <<<"$out")"
  if [[ ! "$line" =~ \ session\ ([^ ]+)\ in\ .*\ \[(%[0-9]+)\](\ in\ place)?$ ]]; then
    why="$(grep -E "^(SKIP|REFUSE|FAILED|FALLBACK) +$id: |^REFUSE +|FATAL" <<<"$out" | sed -n 1p | sed -E "s/^(SKIP|REFUSE|FAILED|FALLBACK) +($id: )?//")"
    restore_no FAILED failed "${why:-the restore of $id started nothing (rc=$rc): $(tail -1 <<<"$out")}"
    return 0
  fi
  sid="${BASH_REMATCH[1]}" pane="${BASH_REMATCH[2]}"
  why="$(grep -m1 '^ALERT ' <<<"$out")"
  [ -z "$why" ] || { restore_no FAILED failed "$id was started in $pane, but: $why"; return 0; }
  pid="$(restore_pid "$id")"
  [ -n "$pid" ] || { restore_no FAILED failed "$id was started in $pane (session $sid), but no process carries $id ${SPAWN_REMOTE_RESTORE_PID_S:-45} s later"; return 0; }
  # A role seat started fresh has no session to resume ('-'): name the one the
  # map read from this very process, when it has it.
  [ "$sid" != - ] || sid="$(jq -r --arg p "$pid" 'select((.pid | tostring) == $p) | .session_id // "-"' "$SPOOL_ROOT/agents/$id.json" 2>/dev/null)"
  log_line RESTORED "$msg" "$from" "$id@$(spool_fleet_box) session=${sid:--} pid=$pid $pane"
  reply "$me" "$from" "$task" ok "agent: $id@$(spool_fleet_box)" "session: ${sid:--}" "pid: $pid" "pane: $pane" "request: $msg"
}

# The pid of the live process that carries ID, waited for; "" when none came.
restore_pid() (  # ID ; a subshell: the identity lib's names stay here
  # shellcheck source=agent-identity.inc.sh
  . "$HERE/../lib/agent-identity.inc.sh"
  end=$(( $(date +%s) + ${SPAWN_REMOTE_RESTORE_PID_S:-45} ))
  while :; do
    pid="$(ai_panes | ai_py restore-plan --ids "$1" 2>/dev/null | sed -nE "s/^SKIP\t$1\talready running \(pid ([0-9]+)\)$/\1/p" | sed -n 1p)"
    [ -z "$pid" ] || { printf '%s' "$pid"; return 0; }
    [ "$(date +%s)" -lt "$end" ] || return 0
    sleep 1
  done
)
