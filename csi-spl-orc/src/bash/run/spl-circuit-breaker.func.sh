#!/bin/bash
#------------------------------------------------------------------------------
# @description The lane circuit breaker (spec 208 part 6, SPL-9253; owner
# @description HUM-10, e2b17b80 msg 878600e1 B: "Circuit breaker: same error 2
# @description times in one lane, stop and post you a failure summary").
# @description The pre-push gate (csi-spl-iac check-pre-push.func.sh) sources
# @description this file and, for a lane (AGENT_ID, or SPL_CB_AGENT from the
# @description push worker, with a $SPOOL_ROOT/<id> dir), records each run:
# @description   counted FAIL  a part's own break: trunk green, or trunk red
# @description                 with NEW items, or an unparseable red. Never a
# @description                 timeout, a slot wait, a run budget, a missing
# @description                 tool, rc 127 or an interrupted run.
# @description   PASS          the whole gate passed: the state is cleared.
# @description The signature is <agent>:<part>:<failing items>, one per counted
# @description part, joined by ';'. The 1st failure keeps today's rc. The 2nd
# @description identical one in a row returns 42 (CIRCUIT-BREAKER-TRIPPED) and
# @description writes $SPOOL_ROOT/<id>/circuit-breaker.summary.md (agent, task,
# @description issue, topic, part, signature, the last 20 output lines, all
# @description through spool_redact.py); it goes ONCE, kind blocker, to the
# @description dispatch holder (role seat 3, spl_role_seat), who posts it to the
# @description owner. The push worker is detached and proves no lane to
# @description spool-send.sh (SPL-7850): its summary is kept (sent=0) and the
# @description lane's next PUSH_CMD=status call, from its window, sends it.
# @description Another signature starts at 1 again. State:
# @description $SPOOL_ROOT/<id>/circuit-breaker.tsv (sig count sent ts).
# @description This action shows or clears that state (after the holder's
# @description answer, CB_CMD=reset lets the lane retry).
# @param CB_AGENT (required) - the lane id, e.g. c-123
# @param CB_CMD (optional) - show|reset, default show
# @param SPOOL_ROOT (optional) - the spool root, default /var/spool-hub
# @example CB_AGENT=c-123 ./run -a do_spl_circuit_breaker
# @example CB_AGENT=c-123 CB_CMD=reset ./run -a do_spl_circuit_breaker
#------------------------------------------------------------------------------
do_spl_circuit_breaker() {
  local d
  d="$(spl_cb_dir "${CB_AGENT:-}")" || { do_log "FATAL circuit breaker: CB_AGENT '${CB_AGENT:-}' names no lane under ${SPOOL_ROOT:-/var/spool-hub}"; return 1; }
  case "${CB_CMD:-show}" in
    show) if [[ -s "$d/circuit-breaker.tsv" ]]; then cat "$d/circuit-breaker.tsv"; else echo "no failure recorded for $CB_AGENT"; fi ;;
    reset) rm -f "$d/circuit-breaker.tsv"; do_log "OK circuit breaker: $CB_AGENT reset, its next failure counts from 1" ;;
    *) do_log "FATAL circuit breaker: CB_CMD must be show or reset (got '${CB_CMD}')"; return 1 ;;
  esac
}

# _spl_cb_home: this file's dir (no top-level code: the orc loader keeps the
# file lazy, run-eager-files.tst.sh)
_spl_cb_home() { cd "$(dirname "${BASH_SOURCE[0]}")" && pwd; }

# spl_cb_dir <agent>: the lane's spool dir; 1 for no id or no such lane (a person)
spl_cb_dir() {
  [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$ && -d "${SPOOL_ROOT:-/var/spool-hub}/$1" ]] || return 1
  printf '%s' "${SPOOL_ROOT:-/var/spool-hub}/$1"
}

# spl_cb_counts <verdict detail>: 0 when a FAIL with this detail is the lane's
# own break (the gate's _pp_run_exec / _pp_compare details), 1 otherwise
spl_cb_counts() {
  [[ " $1 " =~ \ trunk=[^\ ]*-green\  || " $1 " == *" new="* || " $1 " == *" unparseable "* ]]
}

# spl_cb_item <agent> <part> <verdict detail>: one signature item
spl_cb_item() {
  local f
  f="$(sed -n 's/.*\(^\| \)failing=\([^ ]*\).*/\2/p' <<<"$3")"
  [[ -n "$f" ]] || f="$(awk '{ print $1 }' <<<"$3")"
  printf '%s:%s:%s' "$1" "$2" "${f:-unnamed}"
}

# _spl_cb_usable <lane dir>: 0 when the state can be read and written, else a WARN
_spl_cb_usable() {
  local st="$1/circuit-breaker.tsv"
  [[ -r "$1" && -w "$1" ]] && { [[ ! -e "$st" ]] || [[ -f "$st" && -r "$st" ]]; } && return 0
  do_log "WARN circuit breaker: $st cannot be read or written: this gate run is not counted"
  return 1
}

# spl_cb_record <agent> pass|fail [<signature> <tail file>]: rc 0, or 42
# when <signature> failed twice in a row (the summary is sent once). One
# writer at a time: a flock on the lane's dir, never held by what it starts.
spl_cb_record() {
  local d
  d="$(spl_cb_dir "$1")" || return 0
  _spl_cb_usable "$d" || return 0
  {
    flock -w 60 9 || { do_log "WARN circuit breaker: $d is locked by another run: this gate run is not counted"; return 0; }
    _spl_cb_record "$d" "$@"
  } 9<"$d"
}
_spl_cb_record() {  # <lane dir> <spl_cb_record's args>
  local d="$1" agent="$2" verdict="$3" sig="${4:-}" tail="${5:-}" st osig="" n=0 sent=0
  st="$d/circuit-breaker.tsv"
  if [[ "$verdict" == pass ]]; then rm -f "$st"; return 0; fi
  [[ -n "$sig" ]] || return 0
  [[ -s "$st" ]] && IFS=$'\t' read -r osig n sent _ <"$st"
  if [[ "$osig" == "$sig" && "$n" =~ ^[0-9]+$ ]]; then n=$((n + 1)); else n=1 sent=0; fi
  (( n >= 2 )) || { _spl_cb_write "$st" "$sig" "$n" 0; return 0; }
  if [[ "$sent" != 1 ]]; then
    spl_cb_summary "$agent" "$sig" "$tail" >"$d/circuit-breaker.summary.md" && spl_cb_send "$agent" "$d/circuit-breaker.summary.md" 9<&- && sent=1
  fi
  _spl_cb_write "$st" "$sig" "$n" "$sent"
  return 42
}

# _spl_cb_unsent <lane dir>: 0 when the lane tripped and its summary is kept, not sent
_spl_cb_unsent() {
  local n="" sent=""
  [[ -s "$1/circuit-breaker.summary.md" && -s "$1/circuit-breaker.tsv" ]] || return 1
  IFS=$'\t' read -r _ n sent _ 2>/dev/null <"$1/circuit-breaker.tsv"
  [[ "$n" =~ ^[0-9]+$ && "$sent" == 0 ]] && (( n >= 2 ))
}

# spl_cb_send_kept <agent>: sends a kept summary, once; called by the lane's own
# PUSH_CMD=status (do_spl_push_master), which runs in its window. Always rc 0.
spl_cb_send_kept() {
  local d sig n
  d="$(spl_cb_dir "$1")" && _spl_cb_unsent "$d" && _spl_cb_usable "$d" || return 0
  {
    flock -w 60 9 && _spl_cb_unsent "$d" || return 0
    spl_cb_send "$1" "$d/circuit-breaker.summary.md" 9<&- || return 0
    IFS=$'\t' read -r sig n _ <"$d/circuit-breaker.tsv"
    _spl_cb_write "$d/circuit-breaker.tsv" "$sig" "$n" 1
  } 9<"$d"
  do_log "OK circuit breaker: the failure summary of $1 is sent to the dispatch holder; wait for its answer"
}

_spl_cb_write() {  # <file> <sig> <count> <sent>
  local now; TZ=UTC printf -v now '%(%FT%TZ)T' -1
  printf '%s\t%s\t%s\t%s\n' "$2" "$3" "$4" "$now" >"$1.tmp.$$" 2>/dev/null && mv -f "$1.tmp.$$" "$1" 2>/dev/null
  return 0
}

# _spl_cb_brief <lifetime dir> <Key>: the first word of the brief's "<Key>: " line
_spl_cb_brief() {
  sed -n "s/^$2: *\([^ ]*\).*/\1/p" "$1/brief.md" 2>/dev/null | sed -n 1p
}

# spl_cb_summary <agent> <signature> <tail file>: the failure summary, redacted
# whole by the one redaction pass (spool_redact.py); a redaction that cannot
# run withholds the log lines, never sends them raw
spl_cb_summary() {
  local life="${SPOOL_ROOT:-/var/spool-hub}/$1/lifetime" issue parts body red
  issue="$(head -n 1 "$life/issue" 2>/dev/null)"; [[ -n "$issue" ]] || issue="$(_spl_cb_brief "$life" Issue)"
  parts="$(tr ';' '\n' <<<"$2" | cut -d: -f2 | sort -u | paste -sd, -)"
  body="CIRCUIT-BREAKER-TRIPPED (spec 208 part 6, owner 878600e1 B): $1 failed the pre-push gate twice in a row with the same error and stops retrying.

- agent: $1
- task: $(_spl_cb_brief "$life" Task)
- issue: ${issue:--}
- topic: $(_spl_cb_brief "$life" Topic)
- part: ${parts:--}
- signature: \`$2\`

Last 20 output lines of the failing part:

$(tail -n 20 "${3:-/dev/null}" 2>/dev/null | sed 's/^/    /')

The lane waits for your answer; \`CB_AGENT=$1 CB_CMD=reset ./run -a do_spl_circuit_breaker\` (csi-spl-orc) lets it retry."
  if red="$(python3 "${SPL_CB_REDACT:-$(_spl_cb_home)/../features/spawn-agents/lib/spool_redact.py}" <<<"$body" 2>/dev/null)" && [[ -n "$red" ]]; then
    printf '%s\n' "$red"
  else
    printf '%s\n' "${body%%Last 20 output lines*}(the log lines are withheld: the redaction pass could not run)"
  fi
}

# spl_cb_send <agent> <summary file>: one blocker to the dispatch holder:
# role seat 3 in its vendor's letter (spl_role_seat), which spool-send.sh
# resolves to the dispatch lease's current holder, any box (SPL-8894)
spl_cb_send() {
  local task to h err rc=0; h="$(_spl_cb_home)"
  task="$(_spl_cb_brief "${SPOOL_ROOT:-/var/spool-hub}/$1/lifetime" Task)"
  # an owner topic's uuid is refused between agents: its dispatch-<first 8> form
  [[ "$task" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] && task="dispatch-${task:0:8}"
  to="${SPL_CB_TO:-$( . "$h/../features/spawn-agents/lib/spool-env.inc.sh" >/dev/null 2>&1; spl_role_seat 3 2>/dev/null)}"
  [[ -n "$to" ]] || { do_log "WARN circuit breaker: no dispatch seat id (spl_role_seat 3): the summary of $1 is kept in $2, not sent"; return 1; }
  err="$(bash "${SPL_CB_SEND:-$h/../features/spawn-agents/scripts/spool-send.sh}" --from "$1" --to "$to" \
    --kind blocker ${task:+--task "$task"} --body "$(cat "$2")" 2>&1 >/dev/null)" || rc=$?
  # 5, 6, 7: delivered, only the pane was not rung (spool-send.sh exit codes)
  case "$rc" in 0|5|6|7) return 0 ;; esac
  do_log "WARN circuit breaker: the failure summary of $1 was not sent (rc $rc: $(tail -n 1 <<<"$err")); it is kept in $2"
  return 1
}

# --- the gate's side: called from csi-spl-iac check-pre-push.func.sh -------------------
# _pp_cb_setup: sets the caller's locals _PP_CB_LANE (empty = off: no lane,
# or a gate nested in a part of another gate: the iac suite's own gate runs),
# _PP_CB_SIGS, _PP_CB_TAIL, _PP_CB_TAILF, and exports its local SPL_CB_NESTED
_pp_cb_setup() {
  _PP_CB_LANE="" _PP_CB_SIGS="" _PP_CB_TAIL="" _PP_CB_TAILF=""
  [[ -z "${SPL_CB_NESTED:-}" ]] || return 0
  export SPL_CB_NESTED=1
  spl_cb_dir "${AGENT_ID:-${SPL_CB_AGENT:-}}" >/dev/null || return 0
  _PP_CB_LANE="${AGENT_ID:-${SPL_CB_AGENT:-}}"
}
# _pp_cb_note <part> <FAIL detail>: a counted FAIL adds its item and its tail
_pp_cb_note() {
  spl_cb_counts "$2" || return 0
  _PP_CB_SIGS+="${_PP_CB_SIGS:+;}$(spl_cb_item "$_PP_CB_LANE" "$1" "$2")"
  [[ -n "${_PP_CB_TAIL:-}" ]] || return 0
  [[ -n "${_PP_CB_TAILF:-}" ]] || _PP_CB_TAILF="$(mktemp "${TMPDIR:-/tmp}/csi-spl-cb-tail.XXXXXX" 2>/dev/null)" || return 0
  printf '%s\n' "$_PP_CB_TAIL" >"$_PP_CB_TAILF"
  return 0
}
# _pp_cb_end <gate rc>: the rc the gate returns (42 when tripped)
_pp_cb_end() {
  [[ -n "${_PP_CB_LANE:-}" ]] || return "$1"
  local rc=0 d told
  if [[ "$1" == 0 ]]; then spl_cb_record "$_PP_CB_LANE" pass
  elif [[ -n "${_PP_CB_SIGS:-}" ]]; then spl_cb_record "$_PP_CB_LANE" fail "$_PP_CB_SIGS" "$_PP_CB_TAILF" || rc=$?
  fi
  [[ -n "${_PP_CB_TAILF:-}" ]] && rm -f "$_PP_CB_TAILF"
  if [[ "$rc" == 42 ]]; then
    d="$(spl_cb_dir "$_PP_CB_LANE")" told="the dispatch holder has your failure summary; wait for its answer"
    _spl_cb_unsent "$d" && told="your failure summary is NOT sent yet, it is kept in $d/circuit-breaker.summary.md: your next PUSH_CMD=status call (do_spl_push_master, from your window) sends it; then wait for the dispatch holder's answer"
    do_log "FATAL pre-push: CIRCUIT-BREAKER-TRIPPED (rc 42): the same failure twice in a row ($_PP_CB_SIGS) -- STOP retrying: $told (spec 208 part 6)"
    return 42
  fi
  return "$1"
}
