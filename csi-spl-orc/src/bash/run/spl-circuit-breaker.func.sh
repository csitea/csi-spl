#!/bin/bash
#------------------------------------------------------------------------------
# @description The lane circuit breaker (spec 208 part 6, SPL-9253; owner
# @description HUM-10, e2b17b80 msg 878600e1 B: "Circuit breaker: same error 2
# @description times in one lane, stop and post you a failure summary").
# @description The pre-push gate (csi-spl-iac check-pre-push.func.sh) sources
# @description this file and, for a lane (AGENT_ID, or SPL_CB_AGENT from the
# @description push worker, with a $SPOOL_ROOT/<id> dir), records each run:
# @description   counted FAIL  a part's own break: trunk green, or trunk red
# @description                 with NEW items, or an unparseable red.
# @description   INCONCLUSIVE  test files killed on their per-test cap, which
# @description                 trunk finished (SPL-8278): its own count, one
# @description                 per part; it neither raises nor clears the
# @description                 count of real failures, nor they this one.
# @description   not counted   any other timeout, a slot wait, a run budget,
# @description                 a missing tool, rc 127, an interrupted run.
# @description   PASS          the whole gate passed: both counts are cleared.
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
# @description The 3rd INCONCLUSIVE with the same agent, part and killed files,
# @description no passed gate between, stops the lane the same way; its summary
# @description says it is a timeout and not a proven break, with the cap,
# @description trunk's time and the load of the last 3 runs.
# @description Another signature starts at 1 again. State:
# @description $SPOOL_ROOT/<id>/circuit-breaker.tsv (sig count sent ts), and on
# @description an INCONCLUSIVE row two more columns: timeout, its last 3 runs.
# @description This action shows or clears both counts (after the holder's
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

# spl_cb_timeout_row <agent> <part> <INCONCLUSIVE detail>: "<signature>TAB<run>",
# the run as the gate wrote it: "f tree>Cs trunk=Ns/Cs[; ...] load1=L nproc=P"
spl_cb_timeout_row() {
  local run="${3#*-green }" files
  files="$(tr ';' '\n' <<<"$run" | sed -n 's/^ *\([^ ]*\) tree>.*/\1/p' | sort -u | paste -sd, -)"
  printf '%s:%s:timeout:%s\t%s\n' "$1" "$2" "${files:-unnamed}" "${run//$'\t'/ }"
}

# spl_cb_record <agent> pass|fail [<signature> <tail file> [<timeout rows>]]:
# rc 0, or 42 when <signature> failed twice in a row or a timeout row (one per
# line, spl_cb_timeout_row) came 3 times in a row (the summary is sent once);
# _SPL_CB_WHY then says which. One writer at a time: a flock on the lane's
# dir, never held by what it starts.
spl_cb_record() {
  local d
  _SPL_CB_WHY=""
  d="$(spl_cb_dir "$1")" || return 0
  _spl_cb_usable "$d" || return 0
  {
    flock -w 60 9 || { do_log "WARN circuit breaker: $d is locked by another run: this gate run is not counted"; return 0; }
    _spl_cb_record "$d" "$@"
  } 9<"$d"
}
_spl_cb_record() {  # <lane dir> <spl_cb_record's args>
  local d="$1" agent="$2" verdict="$3" sig="${4:-}" tail="${5:-}" st="$1/circuit-breaker.tsv" fsig="" tsigs="" tsig run
  if [[ "$verdict" == pass ]]; then rm -f "$st"; return 0; fi
  [[ -n "$sig" ]] && _spl_cb_count "$st" "$sig" && fsig="$sig"
  while IFS=$'\t' read -r tsig run; do
    [[ -n "$tsig" ]] && _spl_cb_count "$st" "$tsig" "$run" && tsigs+="${tsigs:+;}$tsig"
  done <<<"${6:-}"
  [[ -n "$fsig$tsigs" ]] || return 0
  [[ -n "$fsig" ]] && _SPL_CB_WHY="the same failure twice in a row ($fsig)"
  [[ -n "$tsigs" ]] && _SPL_CB_WHY+="${_SPL_CB_WHY:+ and }the same test files timed out 3 times in a row ($tsigs), a timeout and not a proven break"
  if [[ -n "$(_spl_cb_due "$st")" ]]; then
    _spl_cb_report "$d" "$agent" "$fsig" "$tail"
    spl_cb_send "$agent" "$d/circuit-breaker.summary.md" 9<&- && _spl_cb_mark_sent "$st"
  fi
  return 42
}

# _spl_cb_count <state> <signature> [<run>]: counts one failure, or with <run>
# one timeout; 0 when the lane tripped (2 failures, 3 timeouts in a row). There
# is one failure row, first, and one timeout row per part; the rest is kept.
_spl_cb_count() {
  local st="$1" sig="$2" runs="${3:-}" kind="" key="" n=1 sent=0 now keep="" osig on osent ots okind oruns
  [[ -n "$runs" ]] && kind=timeout && key="${sig%%:timeout:*}:timeout:"
  if [[ -s "$st" ]]; then
    while IFS=$'\t' read -r osig on osent ots okind oruns; do
      if [[ "$okind" != "$kind" || "$osig" != "$key"* ]]; then
        keep+="$osig"$'\t'"$on"$'\t'"$osent"$'\t'"$ots${okind:+$'\t'$okind$'\t'$oruns}"$'\n'
      elif [[ "$osig" == "$sig" && "$on" =~ ^[0-9]+$ ]]; then
        n=$((on + 1)) sent="$osent" runs="${oruns:+$oruns | }$runs"
      fi
    done <"$st"
  fi
  while [[ "$runs" == *" | "*" | "*" | "* ]]; do runs="${runs#* | }"; done
  TZ=UTC printf -v now '%(%FT%TZ)T' -1
  keep+="$sig"$'\t'"$n"$'\t'"$sent"$'\t'"$now${kind:+$'\t'$kind$'\t'$runs}"$'\n'
  printf '%s' "$keep" | LC_ALL=C sort -s -t $'\t' -k5,5 | _spl_cb_put "$st"
  if [[ -n "$kind" ]]; then (( n >= 3 )); else (( n >= 2 )); fi
}

# _spl_cb_put <state>: stdin replaces the state whole; always 0
_spl_cb_put() { cat >"$1.tmp.$$" 2>/dev/null && mv -f "$1.tmp.$$" "$1" 2>/dev/null; return 0; }

# _spl_cb_due <state>: the rows that tripped and whose summary is not sent
_spl_cb_due() {
  [[ -s "$1" ]] && awk -F'\t' '$2 ~ /^[0-9]+$/ && $3 == 0 && $2 >= ($5 == "timeout" ? 3 : 2)' "$1" 2>/dev/null
}
_spl_cb_mark_sent() {  # <state>: every tripped row is sent
  awk -F'\t' -v OFS='\t' '$2 ~ /^[0-9]+$/ && $2 >= ($5 == "timeout" ? 3 : 2) { $3 = 1 } 1' "$1" | _spl_cb_put "$1"
}

# _spl_cb_report <lane dir> <agent> <failure signature of this run, or none>
# <tail file>: writes the one summary file: the failure's part, then one part
# per timeout, for every row that is due. A failure that tripped in an earlier
# run and was not sent keeps the part that run wrote.
_spl_cb_report() {
  local sum="$1/circuit-breaker.summary.md" sig kind runs text="" part
  while IFS=$'\t' read -r sig _ _ _ kind runs; do
    if [[ -z "$kind" && "$sig" != "$3" ]]; then
      part="$(sed '/^CIRCUIT-BREAKER-TRIPPED .* TIMED OUT /,$d' "$sum" 2>/dev/null)"
    else
      part="$(spl_cb_summary "$2" "$sig" "$4" "$runs")"
    fi
    text+="${text:+$'\n\n'}$part"
  done <<<"$(_spl_cb_due "$1/circuit-breaker.tsv")"
  printf '%s\n' "$text" >"$sum"
}

# _spl_cb_unsent <lane dir>: 0 when the lane tripped and its summary is kept, not sent
_spl_cb_unsent() {
  [[ -s "$1/circuit-breaker.summary.md" && -n "$(_spl_cb_due "$1/circuit-breaker.tsv")" ]]
}

# spl_cb_send_kept <agent>: sends a kept summary, once; called by the lane's own
# PUSH_CMD=status (do_spl_push_master), which runs in its window. Always rc 0.
spl_cb_send_kept() {
  local d
  d="$(spl_cb_dir "$1")" && _spl_cb_unsent "$d" && _spl_cb_usable "$d" || return 0
  {
    flock -w 60 9 && _spl_cb_unsent "$d" || return 0
    spl_cb_send "$1" "$d/circuit-breaker.summary.md" 9<&- || return 0
    _spl_cb_mark_sent "$d/circuit-breaker.tsv"
  } 9<"$d"
  do_log "OK circuit breaker: the failure summary of $1 is sent to the dispatch holder; wait for its answer"
}

# _spl_cb_brief <lifetime dir> <Key>: the first word of the brief's "<Key>: " line
_spl_cb_brief() {
  sed -n "s/^$2: *\([^ ]*\).*/\1/p" "$1/brief.md" 2>/dev/null | sed -n 1p
}

# spl_cb_summary <agent> <signature> <tail file> [<timeout runs>]: the summary of
# one failure, or with <timeout runs> of one timeout (its runs instead of the
# log lines), redacted whole by the one redaction pass (spool_redact.py); a
# redaction that cannot run withholds them, never sends them raw
spl_cb_summary() {
  local life="${SPOOL_ROOT:-/var/spool-hub}/$1/lifetime" issue parts body red why proof
  issue="$(head -n 1 "$life/issue" 2>/dev/null)"; [[ -n "$issue" ]] || issue="$(_spl_cb_brief "$life" Issue)"
  parts="$(tr ';' '\n' <<<"$2" | cut -d: -f2 | sort -u | paste -sd, -)"
  why="$1 failed the pre-push gate twice in a row with the same error and stops retrying."
  proof="Last 20 output lines of the failing part:

$(tail -n 20 "${3:-/dev/null}" 2>/dev/null | sed 's/^/    /')"
  if [[ -n "${4:-}" ]]; then
    why="$1 TIMED OUT in the pre-push gate 3 times in a row on the same test files and stops retrying.

This is a timeout, not a proven break: the files were killed on their per-test cap, no assertion failed, and trunk finished them each time. Either this change made them too slow, or the box was loaded; the load of each run is below."
    proof="The last 3 runs (tree> is the cap the file was killed on, trunk= is trunk's time of that cap, load1 is the box load on nproc cores):

$(sed 's/^/- /; s/ | /\n- /g' <<<"$4")"
  fi
  body="CIRCUIT-BREAKER-TRIPPED (spec 208 part 6, owner 878600e1 B): $why

- agent: $1
- task: $(_spl_cb_brief "$life" Task)
- issue: ${issue:--}
- topic: $(_spl_cb_brief "$life" Topic)
- part: ${parts:--}
- signature: \`$2\`

$proof

The lane waits for your answer; \`CB_AGENT=$1 CB_CMD=reset ./run -a do_spl_circuit_breaker\` (csi-spl-orc) lets it retry."
  if red="$(python3 "${SPL_CB_REDACT:-$(_spl_cb_home)/../features/spawn-agents/lib/spool_redact.py}" <<<"$body" 2>/dev/null)" && [[ -n "$red" ]]; then
    printf '%s\n' "$red"
  else
    printf '%s\n' "${body%%"$proof"*}(the log lines are withheld: the redaction pass could not run)"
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
# _PP_CB_SIGS, _PP_CB_TMOS (the INCONCLUSIVE rows), _PP_CB_TAIL, _PP_CB_TAILF,
# and exports its local SPL_CB_NESTED
_pp_cb_setup() {
  _PP_CB_LANE="" _PP_CB_SIGS="" _PP_CB_TMOS="" _PP_CB_TAIL="" _PP_CB_TAILF=""
  [[ -z "${SPL_CB_NESTED:-}" ]] || return 0
  export SPL_CB_NESTED=1
  spl_cb_dir "${AGENT_ID:-${SPL_CB_AGENT:-}}" >/dev/null || return 0
  _PP_CB_LANE="${AGENT_ID:-${SPL_CB_AGENT:-}}"
}
# _pp_cb_note <part> <detail> [FAIL|INCONCLUSIVE]: a counted FAIL adds its item
# and its tail, an INCONCLUSIVE its timeout row
_pp_cb_note() {
  if [[ "${3:-FAIL}" == INCONCLUSIVE ]]; then _PP_CB_TMOS+="$(spl_cb_timeout_row "$_PP_CB_LANE" "$1" "$2")"$'\n'; return 0; fi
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
  elif [[ -n "${_PP_CB_SIGS:-}${_PP_CB_TMOS:-}" ]]; then spl_cb_record "$_PP_CB_LANE" fail "${_PP_CB_SIGS:-}" "${_PP_CB_TAILF:-}" "${_PP_CB_TMOS:-}" || rc=$?
  fi
  [[ -n "${_PP_CB_TAILF:-}" ]] && rm -f "$_PP_CB_TAILF"
  if [[ "$rc" == 42 ]]; then
    d="$(spl_cb_dir "$_PP_CB_LANE")" told="the dispatch holder has your failure summary; wait for its answer"
    _spl_cb_unsent "$d" && told="your failure summary is NOT sent yet, it is kept in $d/circuit-breaker.summary.md: your next PUSH_CMD=status call (do_spl_push_master, from your window) sends it; then wait for the dispatch holder's answer"
    do_log "FATAL pre-push: CIRCUIT-BREAKER-TRIPPED (rc 42): $_SPL_CB_WHY -- STOP retrying: $told (spec 208 part 6)"
    return 42
  fi
  return "$1"
}
