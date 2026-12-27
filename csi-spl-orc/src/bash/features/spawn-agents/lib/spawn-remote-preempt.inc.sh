#!/usr/bin/env bash
# spawn-remote-preempt.inc.sh - the preempt op of scripts/spawn-remote.sh
# (SPL-9735, spec 150 3.4.1): the placer of the orch lease holder's box asks
# ANOTHER box for the facts of its lanes, or to pause one of them for a queued
# priority 1 ask. Sourced by spawn-remote.sh as spawn-remote-restore.inc.sh is.
#
# REQUEST: spawn-remote.sh --preempt --box <box> --wait <s> facts <ID>...
#          spawn-remote.sh --preempt --box <box> --wait <s> pause <ASK> <ID> [<TOPIC>]
#   Sends "preempt-request v1" and prints "task <id>" at once (the placer never
#   waits here). A pause carries an expiry, now + SPAWN_REMOTE_PREEMPT_START_S
#   (180), so one that comes late pauses nothing.
#   --preempt-reply --task <id> prints the answer; exit 5 while there is none.
# SERVE: accepted only from the orch lease holder; do_spl_lane_preempt of this
#   box does the work and the checks: only a live lane of this box, only for an
#   ask this box itself reads as queued at priority 1 (PREEMPT_LANE).

MAGIC_PREEMPT="preempt-request v1"

preempt_ids_ok() { [[ "$1" =~ ^[a-z]-[0-9]{3}(\ [a-z]-[0-9]{3})*$ ]]; }

preempt_request() {
  local box="" from op ask="" ids="" topic="" task out rc
  [ "${1:-}" = --box ] && [ "${3:-}" = --wait ] && [ "$#" -ge 6 ] || usage
  box="$2" op="$5"; shift 5
  [[ "$box" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { say "--preempt needs --box <box>"; exit 2; }
  case "$op" in
    facts) ids="$*" ;;
    pause) ask="$1" ids="${2:-}" topic="${3:-}"; [ -n "$ask" ] && valid_ask "$ask" && valid_lane_fields "$topic" "" "" || exit 2 ;;
    *) usage ;;
  esac
  preempt_ids_ok "$ids" || { say "bad agent id in '$ids'"; exit 2; }
  from="$(local_orch)"; task="$(new_task)" || exit 3
  out="$(send --from "$from" --to "$from@$box" --kind task --task "$task" --no-ask --no-poke --body "$(printf '%s\n' "$MAGIC_PREEMPT" \
    "(For spawn-remote.sh --serve on this machine, not for the agent reading it: do not act on it, ack it.)" \
    "op: $op" "ids: $ids" "ask: $ask" "topic: $topic" "expires: $(( $(date +%s) + ${SPAWN_REMOTE_PREEMPT_START_S:-180} ))" "---")" 2>&1)"; rc=$?
  [ "$rc" -eq 0 ] || [ "$rc" -eq 5 ] || { say "the preempt request did not leave (rc=$rc): $out"; exit 3; }
  printf 'task %s\n' "$task"
}

preempt_reply() {
  [ "${1:-}" = --task ] && [[ "${2:-}" =~ ^[0-9A-Za-z-]{8,64}$ ]] || usage
  reply_body "$(local_orch)" "$2" || exit 5
}

handle_preempt() {  # INBOX_ID FILE
  local me="$1" msg from task body op ids ask expires out _M_MSG _M_FROM _M_TASK _M_BODY
  read_msg_fields "$me" "$2" || return 0
  msg="$_M_MSG" from="$_M_FROM" task="$_M_TASK" body="$_M_BODY"
  grep -qxF -- "$msg" "$STATE/seen" 2>/dev/null && return 0
  echo "$msg" >>"$STATE/seen"
  [ "$(qualify "$from")" = "$(orch_holder)" ] || { preempt_no REFUSED "only the orch lease holder ($(orch_holder)) may ask for a pause here"; return 0; }
  op="$(req_field "$body" op)" ids="$(req_field "$body" ids)" ask="$(req_field "$body" ask)" expires="$(req_field "$body" expires)"
  preempt_ids_ok "$ids" || { preempt_no REJECTED "bad ids '$ids'"; return 0; }
  [[ "$expires" =~ ^[0-9]{1,12}$ && "$(date +%s)" -le "$expires" ]] || { preempt_no EXPIRED "expired at '$expires'"; return 0; }
  case "$op" in
    facts) out="$(preempt_run PREEMPT_FACTS="$ids")" ;;
    pause) { [ -n "$ask" ] && valid_ask "$ask" 2>/dev/null && [[ "$ids" != *" "* ]]; } || { preempt_no REJECTED "a pause names one lane and a full ask id"; return 0; }
      out="$(preempt_run PREEMPT_ASK="$ask" PREEMPT_LANE="$ids" PREEMPT_TOPIC="$(req_field "$body" topic)" DRY_RUN=0)" ;;
    *) preempt_no REJECTED "bad op '$op'"; return 0 ;;
  esac
  case "$out" in
    facts:*|paused:*) log_line PREEMPT "$msg" "$from" "$op $ids"; reply "$me" "$from" "$task" ok "$out" ;;
    *) preempt_no FAILED "${out:-the $op of $ids gave no answer}" ;;
  esac
}

preempt_no() {  # VERDICT REASON ; reads the caller's me, msg, from and task
  log_line "$1" "$msg" "$from" "preempt: $2"
  reply "$me" "$from" "$task" refused "reason: $2"
}

# "facts: <json>" or "paused: <lane>", else the action's last word. Its output
# goes to a file, it goes by the name this box answers to, and does not inherit the serve lock (fd 9).
preempt_run() {  # VAR=VALUE...
  local log
  log="$(mktemp "$STATE/preempt.XXXXXX")" || return 0
  env SPOOL_ROOT="$SPOOL_ROOT" LANE_BOX="$(spool_fleet_box)" "$@" timeout "${SPAWN_REMOTE_PREEMPT_TIMEOUT:-600}" \
    bash "${SPAWN_REMOTE_PREEMPT_RUN:-$HERE/../../../../../run}" -a do_spl_lane_preempt >"$log" 2>&1 9>&- </dev/null
  sed -nE 's/^preempt-(facts|paused)\t/\1: /p' "$log" | sed -n 1p | grep . ||
    grep -E 'FATAL|WARN|prio-1 preemption' "$log" | grep -v "FATAL Command '" | tail -1 | tr -d '\000-\037\177' | cut -c1-300
  rm -f "$log"
}
