#!/bin/bash
#------------------------------------------------------------------------------
# @description PRIORITY TRIAGE SHIFT (SPL-9556; owner HUM-10, 2026-12-25). READ
# @description THIS BEFORE YOU RUN IT: it is printed at the start of every run.
# @description
# @description WHAT IT IS FOR. Too much is at priority 1, so 1 says nothing.
# @description The owner names the issues that stay at 1 (the keep list); every
# @description other priority moves down one, in every workspace.
# @description
# @description WHAT IT CHANGES, in ONE transaction, each thing once:
# @description  issues   the kept ones are at 1; every other open issue goes
# @description           1->2, 2->3, 3->4, 4->5; 5 stays 5, 0 (none) stays 0
# @description  topics   the same shift. A discussion stays at 1 only when ALL
# @description           its open issues are kept; one that holds others too is
# @description           split: it shifts, its kept issues get their own 1.
# @description           An archived discussion is not written
# @description  rows     a waiting queue row ranks as its issue does, also a
# @description           review, takeover or landing row and one held by its
# @description           After:. A row at its own 5 stays 5
# @description Role seats (001-003) and ci rows are not touched. No lane is
# @description paused or stopped: each live or paused lane gets a note with its
# @description new priority, and started work goes on.
# @description Before the commit it reads back: the open issues at 1 are the
# @description keep list and no waiting row of another issue ranks 1, or it
# @description names what is wrong and commits nothing.
# @description
# @description HOW. 1) DRY_RUN=1 (the default) is the trial: it runs every write
# @description and rolls back; READ its LEVEL, KEEP, SPLIT and RANK1 lines.
# @description 2) DRY_RUN=0 only on the OWNER's order, by his msg id, with the
# @description same keep list within UNSTUCK_PLAN_MAX_MIN (60) minutes of the
# @description trial; refused when the counts moved since. An unknown, closed or
# @description doubled key refuses the run and is named. 3) The same inputs
# @description again resend only the notes that failed. 4) Undo:
# @description do_spl_unstuck_the_queue_undo with the run id it prints.
# @description Backups, ledger and the limit of 3 open runs are shared with
# @description do_spl_unstuck_the_queue, which pins ONE issue instead.
# @param ENV (required) - dev or prd
# @param TRIAGE_KEEP (optional) - the keys that stay at 1, by space, comma or line; this or TRIAGE_KEEP_FILE is needed
# @param TRIAGE_KEEP_FILE (optional) - a file with the keys, one per line
# @param TRIAGE_OWNER_MSG (required) - the owner's msg id (uuid) that ordered it; the writer of every row
# @param DRY_RUN (optional) - 1 (default): the trial, nothing written; 0 writes
# @param AGENT_ID (optional) - the sender of the notes; needed with DRY_RUN=0
# @param UNSTUCK_PLAN_MAX_MIN (optional) - minutes a trial stays valid for DRY_RUN=0, default 60
# @param SPL_PROXY_PORT (optional) - local proxy port, default: a free port
# @example ENV=prd TRIAGE_KEEP_FILE=keep.txt TRIAGE_OWNER_MSG=<uuid> ./run -a do_spl_priority_triage_shift
#------------------------------------------------------------------------------
do_spl_priority_triage_shift() {
  declare -F _spl_unstuck_main >/dev/null || source "$PROJ_PATH/src/bash/run/spl-unstuck-the-queue.func.sh"
  _spl_unstuck_banner "$PROJ_PATH/src/bash/run/spl-priority-triage-shift.func.sh"
  do_require_bin psql jq flock || return 1
  local owner_msg="${TRIAGE_OWNER_MSG:-}" dry=1 keep dir rc=0
  _spl_triage_keep_r || return 1; keep="$REPLY"
  [[ "$owner_msg" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] ||
    { do_log "FATAL TRIAGE_OWNER_MSG must be the owner's msg id (a uuid), got: '$owner_msg'"; return 1; }
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  (( dry )) || [[ "${AGENT_ID:-}" =~ ^[a-zA-Z]+-[0-9]+$ ]] ||
    { do_log "FATAL DRY_RUN=0 needs AGENT_ID (your id: the sender of the notes)"; return 1; }
  dir="$(_spl_unstuck_dir)"
  mkdir -p "$dir" || { do_log "FATAL cannot create the ledger dir $dir"; return 1; }
  exec {SPL_UNSTUCK_FD}>>"$dir/.lock" || return 1
  flock -n "$SPL_UNSTUCK_FD" || { do_log "FATAL another unstuck or triage run holds $dir/.lock: refused"; exec {SPL_UNSTUCK_FD}>&-; return 1; }
  SPL_UNSTUCK_KEY="$keep" SPL_UNSTUCK_AGAIN="the same command with AGENT_ID=<your id> DRY_RUN=0" \
    _spl_unstuck_main "$keep" "$owner_msg" "$dry" "$dir" || rc=$?
  exec {SPL_UNSTUCK_FD}>&-
  return "$rc"
}

# REPLY = the keep list as +SPL-1+SPL-2, sorted, so the same list in another
# order is the same run. A word that is no key, or a doubled key, is refused.
_spl_triage_keep_r() {
  local raw="${TRIAGE_KEEP:-}" keys=() k dup
  if [[ -n "${TRIAGE_KEEP_FILE:-}" ]]; then
    [[ -z "$raw" ]] || { do_log "FATAL give TRIAGE_KEEP or TRIAGE_KEEP_FILE, not both"; return 1; }
    raw="$(cat -- "$TRIAGE_KEEP_FILE")" || { do_log "FATAL TRIAGE_KEEP_FILE cannot be read: $TRIAGE_KEEP_FILE"; return 1; }
  fi
  read -r -d '' -a keys <<<"${raw//,/ }" || true
  (( ${#keys[@]} )) || { do_log "FATAL the keep list is empty: name the issues that stay at 1 in TRIAGE_KEEP or TRIAGE_KEEP_FILE"; return 1; }
  for k in "${keys[@]}"; do
    [[ "$k" =~ ^[A-Z][A-Z0-9]{0,9}-[1-9][0-9]{0,8}$ ]] || { do_log "FATAL the keep list holds '$k', which is no issue key like SPL-123"; return 1; }
  done
  dup="$(printf '%s\n' "${keys[@]}" | sort | uniq -d | paste -sd' ')"
  [[ -z "$dup" ]] || { do_log "FATAL the keep list names a key twice: $dup"; return 1; }
  REPLY="$(printf '%s\n' "${keys[@]}" | sort -V | sed 's/^/+/' | tr -d '\n')"
}

# The run's lines, for the person who reads it.
_spl_triage_report() {  # OUT
  awk -F'\t' '
    $1 == "KEEP"   { printf "KEEP  %s stays at 1 (now %s): %s\n", $2, $3, $4 }
    $1 == "SPLIT"  { printf "SPLIT discussion %s/%s goes %s -> %s; its kept issue(s) get their own 1: %s; %s other open issue(s) shift\n", $2, $3, $4, $5, $6, $7 }
    $1 == "MOVED"  { printf "MOVED %s open issue(s) move, %s stay\n", $2, $3 }
    $1 == "LEVEL"  { printf "LEVEL priority %s: %s open issue(s) before, %s after\n", $2, $3, $4 }
    $1 == "RANK1"  { printf "RANK1 row %s (%s) of %s ranks 1 afterwards: %s\n", $2, $3, $4, $5 }
    $1 == "P1LEFT" { printf "REFUSED read-back: %s %s\n", $2, $3 }
    $1 == "PLAN"   { split($2, a, ","); printf "PLAN  kept=%s 1->2=%s 2->3=%s 3->4=%s 4->5=%s discussions=%s split=%s queue rows=%s\n", a[1], a[2], a[3], a[4], a[5], a[6], a[7], a[8] }
    $1 == "LEDGER_DONE" { printf "LEDGER run of %s closes: none of its issues is open\n", $2 }
    $1 == "DONE"   { printf "DONE  %s: %s\n", $2, $3 }
    $1 == "TELL"   { n++ }
    END { printf "TELL  %d live or paused lane agent(s) get a note; none is paused by it\n", n }' <<<"$1"
  grep -E '^(psql:|ERROR)' <<<"$1" || true
}

# The words of a triage run's notes, one line each: head, step, queue (_spl_unstuck_tell).
_spl_triage_note() {  # KEY MSG
  local n="${1//[^+]/}"
  printf '%s\n' "FLEET PRIORITY SHIFT: ${#n} issue(s) stay at priority 1, every other open priority moved down one (owner msg $2)." \
    " This pauses nothing: work you started goes on, as your brief says." \
    "The issues at 1: $(tr '+' ' ' <<<"${1#+}")"
}
