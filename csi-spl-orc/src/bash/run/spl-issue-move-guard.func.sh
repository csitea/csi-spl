#!/bin/bash
# The guards (TO_EPIC, the run lock, the exit traps) and the create-once step of do_spl_issue_move (spl-issue-move.func.sh, SPL-10083), split
# out whole (lint-new-sh-cap: 100 logic lines a new script). The JSON side:
# csi-spl-orc/src/bash/scripts/issue-move.py.

# sim_to_epic_ok: TO_EPIC is empty or an issue key.
sim_to_epic_ok() { [[ -z "${TO_EPIC:-}" || "$TO_EPIC" =~ ^[A-Za-z][A-Za-z0-9]{0,9}-[1-9][0-9]*$ ]] || { do_log "FATAL refused, nothing moved: TO_EPIC must be an issue key of $SIM_TO_TENANT like CSI-12, got: '$TO_EPIC'"; return 1; }; }

# sim_to_epic_check: TO_EPIC, read in TO_TENANT before any write, is an open
# epic or feature (the hub's --epic takes both); else refused in one line.
sim_to_epic_check() {
  [[ -n "${TO_EPIC:-}" ]] || return 0
  local out why
  out="$(sim_hub TO get --ref "$TO_EPIC" 2>&1)" ||
    { do_log "FATAL refused, nothing moved: TO_EPIC $TO_EPIC could not be read in $SIM_TO_TENANT (no such issue, or the hub did not answer): $(tail -1 <<<"$out" | cut -c1-200)"; return 1; }
  why="$(sim_py target-epic "$TO_EPIC" <<<"$out")" ||
    { do_log "FATAL refused, nothing moved: TO_EPIC $TO_EPIC in $SIM_TO_TENANT is $why; it must be an open epic or feature"; return 1; }
}

# sim_lock: a DRY_RUN=0 run holds <journal>.lock for its whole run, so two
# runs at once make no two copies; the second is refused before it reads.
sim_lock() {
  (( SIM_DRY )) && return 0
  local f="$SIM_JOURNAL.lock"
  mkdir -p "${f%/*}" 2>/dev/null
  exec {SIM_LOCK_FD}>>"$f" || { do_log "FATAL refused, nothing moved: cannot open the move lock $f"; return 1; }
  flock -n "$SIM_LOCK_FD" || { do_log "FATAL refused, nothing moved: another do_spl_issue_move with DRY_RUN=0 holds $f; run again when it has ended"; return 1; }
}

# sim_traps_set: SIM_TMP (issue text) and the lock go on every exit path, a
# TERM, INT or HUP included; sim_end restores the caller's traps and runs the
# caller's EXIT trap when the shell exits here.
sim_traps_set() {
  SIM_PREV_TRAPS="$(trap -p EXIT TERM INT HUP)"
  trap 'sim_end; sim_prev_exit' EXIT
  trap 'exit 143' TERM; trap 'exit 130' INT; trap 'exit 129' HUP
}

# sim_end: the temp dir and the lock go, the caller's traps come back.
sim_end() {
  if [[ -n "${SIM_TMP:-}" ]]; then rm -rf "$SIM_TMP"; fi
  if [[ -n "${SIM_LOCK_FD:-}" ]]; then exec {SIM_LOCK_FD}>&-; fi
  SIM_TMP="" SIM_LOCK_FD=""
  trap - EXIT TERM INT HUP
  eval "${SIM_PREV_TRAPS:-}"
}

# sim_prev_exit: run the caller's EXIT trap (sim_end put it back).
sim_prev_exit() {
  local t; t="$(trap -p EXIT)"
  [[ -n "$t" ]] || return 0
  eval "set -- $t"; eval "$3"
}

# sim_create_once KEY EPIC STEP -> the new key. STEP creating: an earlier run
# stopped between its create and the create's journal row; the copy it made
# is looked up in TO (its description's first line) before any create. A
# create writes its `creating` row first. rc 1: refused, one FATAL line.
sim_create_once() {
  local new out
  if [[ "$3" == creating ]]; then
    out="$(sim_hub TO list --discussion "$(sim_discussion "$1")" --status eval,todo,wip,diss,blocked,onhold,qas,done --limit 500 2>&1)" ||
      { do_log "FATAL $1: an earlier run stopped in its create in $SIM_TO_TENANT, and the list that finds that copy failed ($(tail -1 <<<"$out" | cut -c1-200)); nothing created. Run again" >&2; return 1; }
    if new="$(sim_py copy "$SIM_FROM_TENANT" "$1" <<<"$out")"; then
      do_log "INFO $1: $new is the copy a stopped run created: no second create" >&2
      sim_journal_put "$1" "$new" created 0 || return 1
      printf '%s' "$new"; return 0
    fi
  fi
  sim_journal_put "$1" - creating 0 || return 1
  new="$(sim_create "$1" "$2")" || return 1
  sim_journal_put "$1" "$new" created 0 || return 1
  printf '%s' "$new"
}
