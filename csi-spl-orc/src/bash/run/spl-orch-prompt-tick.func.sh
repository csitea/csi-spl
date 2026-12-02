#!/bin/bash
#------------------------------------------------------------------------------
# @description TEMPORARY (SPL-7089, owner HUM-10 t1 a344d18a msgs 2f262166 and
# @description 3cb3d632): every 2 hours the box cron row orch-prompt-tick sends
# @description the Qto prompt doc "Orchestrator: 2-hourly spawn-queue review"
# @description (workspace /prompts/sys) to the CURRENT orch lease holder, as
# @description ONE spool task on a fixed task id. Its lasting replacement is a
# @description spec 187 scheduled task that fires a prompt (SPL-2398); how to
# @description switch this off: csi-spl-doc/specs/187-scheduled-tasks-activities/orch-prompt-tick.md.
# @description The holder is the fleet lease mirror $SPOOL_ROOT/dispatch/lease.orch
# @description ("<ID>@<box> <epoch>"). Only the box it names sends, and only
# @description while the mirror is fresh, so the fleet sends one prompt per
# @description tick, never one per box. Off when lease.conf says ORCH_PROMPT_TICK=0.
# @description The doc is read with do_spl_desk_doctree export under the
# @description holder's seat; an empty export is refused, nothing sent. The
# @description send is no ask (--no-ask): a prompt every 2 h must not pile up
# @description open asks. One log line per run. Dry run unless DRY_RUN=0: it
# @description still reads the doc, and prints the send instead of sending.
# @param ORCH_PROMPT_DOC (optional) - the prompt doc id, default be6e6b23-420f-4866-b83a-8f3b9d6743c5
# @param ORCH_PROMPT_TASK (optional) - the task id of every send, default orch-2h-queue-review
# @param ORCH_PROMPT_LEASE_MAX_AGE (optional) - seconds a lease.orch stays fresh, default 180
# @param ORCH_PROMPT_ENV (optional) - the hub env of the doc, default LEASE_ENV of lease.conf
# @param ORCH_PROMPT_TENANT (optional) - the doc's workspace, default LEASE_TENANT of lease.conf
# @param ORCH_PROMPT_BOX (optional) - this machine's box id, default spl_desk_box_default
# @param ORCH_PROMPT_EXPORT_CMD (optional, tests) - prints the doc instead of the doctree export
# @param ORCH_PROMPT_SEND (optional, tests) - the send script, default spool-send.sh of this tree
# @param ORCH_PROMPT_NOW (optional, tests) - the clock, epoch seconds
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ./run -a do_spl_orch_prompt_tick
# @example DRY_RUN=0 ./run -a do_spl_orch_prompt_tick
#------------------------------------------------------------------------------
do_spl_orch_prompt_tick() {
  local dry="${DRY_RUN:-1}" doc="${ORCH_PROMPT_DOC:-be6e6b23-420f-4866-b83a-8f3b9d6743c5}"
  local task="${ORCH_PROMPT_TASK:-orch-2h-queue-review}" holder id body rc=0 out
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
  [[ "$(_spl_opt_conf ORCH_PROMPT_TICK)" != 0 ]] ||
    { do_log "INFO orch-prompt-tick: off (ORCH_PROMPT_TICK=0 in lease.conf), nothing sent"; return 0; }
  holder="$(_spl_opt_holder)" || return 0
  id="${holder%@*}"
  body="$(mktemp)" || return 1
  if ! _spl_opt_body "$doc" "$id" >"$body"; then
    rm -f "$body"; return 1
  fi
  if [[ "$dry" == 1 ]]; then
    do_log "OK orch-prompt-tick: DRY_RUN would: spool-send.sh --from $id --to $id --kind task --task $task --no-ask --body-file <doc $doc, $(wc -c <"$body") bytes>"
    rm -f "$body"; return 0
  fi
  out="$(SPOOL_ROOT="$SPOOL_ROOT" SPOOL_ASKS=0 SPOOL_BIN="${SPL_SPOOL:-${SPOOL_BIN:-}}" \
    bash "${ORCH_PROMPT_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}" \
    --from "$id" --to "$id" --kind task --task "$task" --no-ask --body-file "$body" 2>&1 7>&- 8>&-)" || rc=$?
  rm -f "$body"
  # spool-send.sh: 1-9 = delivered, only the poke did not ring
  if (( rc >= 10 || rc == 2 )); then
    do_log "FATAL orch-prompt-tick: the prompt did NOT reach $holder (spool-send exit $rc): $(tr '\n' ' ' <<<"$out" | cut -c1-300)"
    return 1
  fi
  do_log "OK orch-prompt-tick: doc $doc sent to $holder on task $task, msg $(sed -n 's/.*"msg_id" *: *"\([^"]*\)".*/\1/p;T;q' <<<"$out")"
}

# One KEY=value of lease.conf, read, never sourced; the env wins.
_spl_opt_conf() {
  local k="$1"
  [[ -n "${!k:-}" ]] && { printf '%s' "${!k}"; return 0; }
  sed -n "s/^$k=\([A-Za-z0-9@-]*\)\$/\1/p" "$SPOOL_ROOT/dispatch/lease.conf" 2>/dev/null | tail -1
}

# The holder "<ID>@<box>" when this box is to send, else exit 1 with one INFO
# line: no mirror, nobody holds it, a stale mirror, or another box holds it.
_spl_opt_holder() {
  local f="$SPOOL_ROOT/dispatch/lease.orch" h="" at="" now box max="${ORCH_PROMPT_LEASE_MAX_AGE:-180}"
  read -r h at _ <"$f" 2>/dev/null ||
    { do_log "INFO orch-prompt-tick: no $f (no fleet lease here), nothing sent" >&2; return 1; }
  [[ "$h" =~ ^[a-z]-[0-9]{3}@[a-z0-9][a-z0-9-]{0,31}$ ]] ||
    { do_log "INFO orch-prompt-tick: nobody holds the orch role ('${h:0:60}'), nothing sent" >&2; return 1; }
  now="${ORCH_PROMPT_NOW:-$(date +%s)}"
  if ! [[ "$at" =~ ^[0-9]+$ ]] || (( now - at > max )); then
    do_log "INFO orch-prompt-tick: lease.orch ($h) is older than ${max}s, nothing sent" >&2; return 1
  fi
  box="${ORCH_PROMPT_BOX:-$(spl_desk_box_default)}"
  [[ "${h##*@}" == "$box" ]] ||
    { do_log "INFO orch-prompt-tick: the orch role is held on ${h##*@} ($h): its box sends, not ${box:-this one}" >&2; return 1; }
  printf '%s' "$h"
}

# The message body: one header line, then the doc export. 1 (logged) when the
# export fails or holds nothing but blanks.
_spl_opt_body() {
  local doc="$1" seat="$2" text
  if [[ -n "${ORCH_PROMPT_EXPORT_CMD:-}" ]]; then
    text="$($ORCH_PROMPT_EXPORT_CMD "$doc")" || { do_log "FATAL orch-prompt-tick: the export of doc $doc failed, nothing sent" >&2; return 1; }
  else
    text="$(ENV="${ORCH_PROMPT_ENV:-$(_spl_opt_conf LEASE_ENV)}" TENANT_ID="${ORCH_PROMPT_TENANT:-$(_spl_opt_conf LEASE_TENANT)}" \
      DESK_AGENT="$seat" DOCTREE_ARGS="export $doc" do_spl_desk_doctree 2>/dev/null)" ||
      { do_log "FATAL orch-prompt-tick: the export of doc $doc failed (seat $seat), nothing sent" >&2; return 1; }
  fi
  [[ -n "${text//[[:space:]]/}" ]] || { do_log "FATAL orch-prompt-tick: the export of doc $doc is empty, nothing sent" >&2; return 1; }
  printf 'Scheduled prompt (box cron orch-prompt-tick, every 2 h, TEMPORARY until spec 187 / SPL-2398): Qto doc %s\n\n%s\n' "$doc" "$text"
}
