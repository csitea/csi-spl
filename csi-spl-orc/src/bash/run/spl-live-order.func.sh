#!/bin/bash
#------------------------------------------------------------------------------
# @description Send one order to all live agents of the fleet (SPL-9519; owner
# @description HUM-10, t1 587aedf5, msg 6769a975: "Codify this list creation").
# @description The recipients come ONLY from do_spl_live_agents (every box, the
# @description union of windows, processes and lane rows), never from a list
# @description made by hand, then the filters: LIVE_ORDER_BOX, LIVE_ORDER_VENDOR,
# @description LIVE_ORDER_BELOW_PRIO (priority number above N: less urgent than
# @description N; an agent with no read priority is not taken by this filter)
# @description and LIVE_ORDER_SEATS=0 (no role seat). A lane row whose box read
# @description its windows and processes and names neither is `gone`: listed,
# @description not sent.
# @description DRY RUN BY DEFAULT: prints each recipient and what would be sent.
# @description DRY_RUN=0 sends in waves of at most the cnf
# @description env.box.live_order_wake_max seats (each send rings the seat's
# @description pane: on 2026-12-25 waking 17 seats at once took sat's load to
# @description 47); the next wave starts when every seat of this one answered
# @description on LIVE_ORDER_TASK, or after LIVE_ORDER_ANSWER_S. An answer is a
# @description message from the seat on that task in the sender's inbox or
# @description archive. It prints one line per agent: sent or not sent (why),
# @description answered or not answered. A list that is not complete (a box or
# @description source unread, do_spl_live_agents exit 2) is refused for a send
# @description unless LIVE_ORDER_PARTIAL=1, and the missing parts are named.
# @description Exit: 0 every recipient sent and answered (dry run: the list is
# @description complete), 2 the list is incomplete, 3 a recipient was not sent
# @description or did not answer, 1 refused.
# @param LIVE_ORDER_BODY (optional) - the order's text; this or LIVE_ORDER_BODY_FILE is needed
# @param LIVE_ORDER_BODY_FILE (optional) - a file holding the order's text
# @param LIVE_ORDER_TASK (optional) - the task id every send and answer carries; needed with DRY_RUN=0
# @param LIVE_ORDER_FROM (optional) - the sender's agent id, default AGENT_ID; needed with DRY_RUN=0
# @param LIVE_ORDER_KIND (optional) - the message kind, default note
# @param LIVE_ORDER_BOX (optional) - only these boxes, comma separated
# @param LIVE_ORDER_VENDOR (optional) - only these vendors (claude, grok, agy, qwen, mistral, codex, cursor), comma separated
# @param LIVE_ORDER_BELOW_PRIO (optional) - only agents whose priority number is above N (1..5)
# @param LIVE_ORDER_SEATS (optional) - 1 (default) role seats too, 0 none
# @param LIVE_ORDER_PARTIAL (optional) - 1 sends on an incomplete list (the missing parts are still named and the exit is 2)
# @param LIVE_ORDER_WAKE_MAX (optional) - lowers the cnf wave size for this run; never raises it
# @param LIVE_ORDER_ANSWER_S (optional) - seconds a wave waits for its answers, default 180
# @param LIVE_ORDER_CNF (optional) - the cnf file, default <app>-cnf/<org-app>/all.env.yaml
# @param LIVE_ORDER_SEND_CMD (optional, tests) - replaces spool-send.sh: gets its arguments
# @param LIVE_ORDER_ANSWERED_CMD (optional, tests) - replaces the answer read: gets `<id>@<box> <task>`, exit 0 answered
# @param DRY_RUN (optional) - 1 (default) prints the recipients, 0 sends
# @example LIVE_ORDER_BODY='pause: finish your command, start nothing new' ./run -a do_spl_live_order
# @example LIVE_ORDER_BOX=sat LIVE_ORDER_BELOW_PRIO=2 LIVE_ORDER_BODY_FILE=/tmp/o.md ./run -a do_spl_live_order
# @example DRY_RUN=0 LIVE_ORDER_TASK=<uuid> LIVE_ORDER_FROM=c-002 LIVE_ORDER_BODY_FILE=/tmp/o.md ./run -a do_spl_live_order
#------------------------------------------------------------------------------

do_spl_live_order() {
  local dry="${DRY_RUN:-1}" body doc rc=0 max picked
  # sourced on the first call, never at load time: no eager file (run-eager-files.tst.sh)
  declare -F spl_live_agents_doc >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-live-agents.func.sh"
  declare -F spl_is_agent_id >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  [[ "$dry" =~ ^[01]$ ]] || { do_log "FATAL DRY_RUN must be 0 or 1"; return 1; }
  body="$(spl_live_order_body)" || return 1
  spl_live_order_filters_ok || return 1
  max="$(spl_live_order_wake_max)" || return 1
  if [[ "$dry" == 0 ]]; then
    [[ "${LIVE_ORDER_TASK:-}" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$ ]] || { do_log "FATAL DRY_RUN=0 needs LIVE_ORDER_TASK (the task every send and answer carries)"; return 1; }
    spl_is_agent_id "${LIVE_ORDER_FROM:-${AGENT_ID:-}}" || { do_log "FATAL DRY_RUN=0 needs LIVE_ORDER_FROM (or AGENT_ID): the sender's agent id"; return 1; }
  fi
  doc="$(spl_live_agents_doc)" || { do_log "FATAL the live agent list could not be built: nothing sent"; return 1; }
  if [[ "$(jq -r .complete <<<"$doc")" != true ]]; then
    rc=2
    do_log "WARN the live agent list is INCOMPLETE: $(jq -r '.failed | join("; ")' <<<"$doc")"
    if [[ "$dry" == 0 && "${LIVE_ORDER_PARTIAL:-0}" != 1 ]]; then
      do_log "FATAL refused: an order to all agents on an incomplete list misses agents; nothing sent (LIVE_ORDER_PARTIAL=1 sends to the agents that were read)"
      return 1
    fi
  fi
  picked="$(spl_live_order_pick "$doc")" || return 1
  do_log "INFO $(jq length <<<"$picked") recipient(s) from do_spl_live_agents, waves of at most $max"
  if [[ "$dry" == 1 ]]; then
    jq -r '.[] | "\(.agent) \(if .gone then "would not send: gone (its box reads no window and no process for it)" else "would send" end)\(if .flag != "" then " [\(.flag)]" else "" end)"' <<<"$picked"
    do_log "INFO DRY_RUN=1: nothing sent. The order:"; printf '%s\n' "$body"
    return "$rc"
  fi
  spl_live_order_send "$picked" "$body" "$max" || { (( rc == 0 )) && rc=3; }
  return "$rc"
}

# The order's text: LIVE_ORDER_BODY, else LIVE_ORDER_BODY_FILE; never empty.
spl_live_order_body() {
  local b="${LIVE_ORDER_BODY:-}"
  if [[ -z "$b" && -n "${LIVE_ORDER_BODY_FILE:-}" ]]; then
    [[ -r "$LIVE_ORDER_BODY_FILE" ]] || { do_log "FATAL cannot read LIVE_ORDER_BODY_FILE $LIVE_ORDER_BODY_FILE"; return 1; }
    b="$(cat "$LIVE_ORDER_BODY_FILE")"
  fi
  [[ -n "${b//[[:space:]]/}" ]] || { do_log "FATAL no order: set LIVE_ORDER_BODY or LIVE_ORDER_BODY_FILE"; return 1; }
  printf '%s' "$b"
}

spl_live_order_filters_ok() {
  local v
  [[ -z "${LIVE_ORDER_BOX:-}" || "$LIVE_ORDER_BOX" =~ ^[a-z0-9][a-z0-9-]{0,31}(,[a-z0-9][a-z0-9-]{0,31})*$ ]] ||
    { do_log "FATAL LIVE_ORDER_BOX must be box ids, comma separated, got '$LIVE_ORDER_BOX'"; return 1; }
  local vs="${LIVE_ORDER_VENDOR:-}"
  for v in ${vs//,/ }; do
    [[ "$v" =~ ^(claude|grok|agy|qwen|mistral|codex|cursor)$ ]] || { do_log "FATAL LIVE_ORDER_VENDOR: unknown vendor '$v'"; return 1; }
  done
  [[ -z "${LIVE_ORDER_BELOW_PRIO:-}" || "$LIVE_ORDER_BELOW_PRIO" =~ ^[1-5]$ ]] || { do_log "FATAL LIVE_ORDER_BELOW_PRIO must be 1..5"; return 1; }
  [[ "${LIVE_ORDER_SEATS:-1}" =~ ^[01]$ ]] || { do_log "FATAL LIVE_ORDER_SEATS must be 0 or 1"; return 1; }
  if [[ -n "${LIVE_ORDER_BELOW_PRIO:-}" && "${LIVE_AGENTS_PRIO:-1}" == 0 ]]; then
    do_log "FATAL LIVE_ORDER_BELOW_PRIO needs the priorities: LIVE_AGENTS_PRIO=0 reads none"; return 1
  fi
}

# The wave size: cnf env.box.live_order_wake_max (a whole number >= 1), lowered
# by LIVE_ORDER_WAKE_MAX, never raised by it.
spl_live_order_wake_max() {
  local cnf="${LIVE_ORDER_CNF:-}" n o
  if [[ -z "$cnf" ]]; then
    [[ "$(basename "${PROJ_PATH:-}")" =~ ^([a-z]+-[a-z]+)-orc$ ]] || { do_log "FATAL cannot read <org>-<app> from PROJ_PATH '${PROJ_PATH:-}'"; return 1; }
    cnf="${APP_PATH:-$(dirname "$PROJ_PATH")}/${BASH_REMATCH[1]}-cnf/${BASH_REMATCH[1]}/all.env.yaml"
  fi
  [[ -r "$cnf" ]] || { do_log "FATAL no cnf $cnf"; return 1; }
  n="$(yq -r '.env.box.live_order_wake_max // ""' "$cnf" 2>/dev/null)"
  [[ "$n" =~ ^[1-9][0-9]*$ ]] || { do_log "FATAL cnf env.box.live_order_wake_max must be a whole number >= 1 in $cnf, got '$n'"; return 1; }
  o="${LIVE_ORDER_WAKE_MAX:-}"
  if [[ -n "$o" ]]; then
    [[ "$o" =~ ^[1-9][0-9]*$ ]] || { do_log "FATAL LIVE_ORDER_WAKE_MAX must be a whole number >= 1"; return 1; }
    (( o < n )) && n="$o"
  fi
  echo "$n"
}

# The recipients: the list's agents through the filters, each marked gone when
# only a lane row names it and its box read windows and processes.
spl_live_order_pick() {  # DOC
  jq -c --arg boxes "${LIVE_ORDER_BOX:-}" --arg vendors "${LIVE_ORDER_VENDOR:-}" --arg below "${LIVE_ORDER_BELOW_PRIO:-}" \
    --arg seats "${LIVE_ORDER_SEATS:-1}" '
    (.boxes | map({key: .box, value: .}) | from_entries) as $bk
    | ($boxes | split(",") | map(select(length > 0))) as $bx | ($vendors | split(",") | map(select(length > 0))) as $vx
    | [.agents[]
        | select(.box as $b | ($bx | length) == 0 or ($bx | index($b)) != null)
        | select(.vendor as $v | ($vx | length) == 0 or ($vx | index($v)) != null)
        | select($below == "" or (.prio != null and .prio > ($below | tonumber)))
        | select($seats == "1" or (.role_seat | not))
        | . + {gone: (.seen == ["lanes"] and ($bk[.box].windows // "") == "ok" and ($bk[.box].procs // "") == "ok")}]' <<<"$1"
}

# Send to PICKED in waves of MAX; one line per agent. 0 when every non-gone
# recipient was sent and answered.
spl_live_order_send() {  # PICKED BODY MAX
  local -a ids=() wave=()
  local i bad=0 a
  mapfile -t ids < <(jq -r '.[] | select(.gone | not) | .agent' <<<"$1")
  jq -r '.[] | select(.gone) | "\(.agent) not sent: gone (its box reads no window and no process for it)"' <<<"$1"
  for (( i = 0; i < ${#ids[@]}; i += $3 )); do
    wave=("${ids[@]:i:$3}")
    do_log "INFO wave $(( i / $3 + 1 )): ${wave[*]}"
    spl_live_order_wave "$2" "${wave[@]}" || bad=1
  done
  return "$bad"
}

# One wave: send to each, then wait for their answers (LIVE_ORDER_ANSWER_S).
spl_live_order_wave() {  # BODY AGENT@BOX...
  local body="$1" a out until n rc bad=0
  shift
  local -A sent=() answered=()
  for a in "$@"; do
    rc=0; out="$(spl_live_order_send_one "$a" "$body" 2>&1)" || rc=$?
    if (( rc == 0 || (rc > 0 && rc < 10 && rc != 8) )); then sent[$a]=1; else echo "$a not sent: exit $rc, $(tail -1 <<<"$out")"; bad=1; fi
  done
  until=$(( SECONDS + ${LIVE_ORDER_ANSWER_S:-180} ))
  while :; do
    n=0
    for a in "${!sent[@]}"; do
      [[ -n "${answered[$a]:-}" ]] || ! spl_live_order_answered "$a" || answered[$a]=1
      [[ -n "${answered[$a]:-}" ]] && n=$((n + 1))
    done
    (( n == ${#sent[@]} || SECONDS >= until )) && break
    sleep "${LIVE_ORDER_POLL_S:-5}"
  done
  for a in "$@"; do
    [[ -n "${sent[$a]:-}" ]] || continue
    if [[ -n "${answered[$a]:-}" ]]; then echo "$a sent, answered"; else echo "$a sent, not answered in ${LIVE_ORDER_ANSWER_S:-180} s"; bad=1; fi
  done
  return "$bad"
}

# Exit codes of spool-send.sh: below 10 the file was written (only the pane was
# left alone), except 8, the box guard's refusal.
spl_live_order_send_one() {  # AGENT@BOX BODY
  local -a args=(--from "${LIVE_ORDER_FROM:-${AGENT_ID:-}}" --to "$1" --kind "${LIVE_ORDER_KIND:-note}" --task "$LIVE_ORDER_TASK" --body "$2")
  if [[ -n "${LIVE_ORDER_SEND_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    $LIVE_ORDER_SEND_CMD "${args[@]}"; return
  fi
  bash "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/scripts/spool-send.sh" "${args[@]}"
}

# 0 when AGENT@BOX sent a message on LIVE_ORDER_TASK into the sender's inbox
# or archive (a local agent's from is its bare id, another box's <id>@<box>).
spl_live_order_answered() {  # AGENT@BOX
  if [[ -n "${LIVE_ORDER_ANSWERED_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    $LIVE_ORDER_ANSWERED_CMD "$1" "$LIVE_ORDER_TASK"; return
  fi
  local me="${LIVE_ORDER_FROM:-${AGENT_ID:-}}" id="${1%%@*}" f
  for f in "${SPOOL_ROOT:-/var/spool-hub}/$me"/{inbox,archive}/*"--$id"*; do
    [[ -r "$f" ]] || continue
    jq -e --arg t "$LIVE_ORDER_TASK" --arg id "$id" --arg full "$1" \
      '.task_id == $t and (.from == $id or .from == $full)' "$f" >/dev/null 2>&1 && return 0
  done
  return 1
}
