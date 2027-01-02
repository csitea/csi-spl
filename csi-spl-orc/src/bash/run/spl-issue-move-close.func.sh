#!/bin/bash
# The end of do_spl_issue_move DRY_RUN=0 (SPL-10083 part 4): the note on every
# old issue, then their close, epics and features (the hub's IsEpic) last. The
# hub closes and archives an epic by itself when its last open issue closes
# (SPL-1729) and takes no comment on an archived issue, so nothing is closed
# before every key has its copy and its note.

sim_is_epic() { [[ "$(sim_py field "$SIM_TMP/$1.json" kind)" =~ ^(epic|feature)$ ]]; }
sim_step() { sim_journal_get "$1" | cut -f1; }

# sim_move KEYS: copy all (epics first), note all, close all (epics last). A
# key that fails goes to SIM_BAD; with one there, nothing is closed.
sim_move() {
  local k i all=() rest=()
  for k in "$@"; do
    if [[ "$(sim_step "$k")" == closed ]]; then
      printf '%s -> %s (moved already)\n' "$k" "$(sim_journal_get "$k" | cut -f2)"
    elif ! sim_get "$k"; then SIM_BAD+=("$k")
    elif sim_is_epic "$k"; then all+=("$k")
    else rest+=("$k"); fi
  done
  all+=("${rest[@]}")
  for k in "${all[@]}"; do
    [[ "$(sim_step "$k")" =~ ^(copied|noted)$ ]] || { sim_posts "$k" && sim_copy "$k"; } || SIM_BAD+=("$k")
  done
  for k in "${all[@]}"; do
    [[ "$(sim_step "$k")" != copied ]] || sim_note "$k" || SIM_BAD+=("$k")
  done
  if (( ${#SIM_BAD[@]} )); then
    do_log "FATAL no old issue was closed in $SIM_FROM_TENANT: ${SIM_BAD[*]} failed, see above. Run again to resume, or without it"; return 1
  fi
  for (( i = ${#all[@]} - 1; i >= 0; i-- )); do sim_close "${all[i]}" || SIM_BAD+=("${all[i]}"); done
}

# sim_note KEY: the one note, unless the old issue holds it already (a run
# stopped before its journal row).
sim_note() {
  local k="$1" new n disc out has line
  IFS=$'\t' read -r _ new n disc < <(sim_journal_get "$k")
  line="Moved to workspace $SIM_TO_TENANT as $new"
  sim_tail FROM "$(sim_py field "$SIM_TMP/$k.json" task_id)" >"$SIM_TMP/$k.tail" 2>/dev/null && has="$(sim_py noted "$SIM_TMP/$k.tail" "$line")" ||
    { do_log "FATAL $k -> $new: its posts could not be read, so a note made before cannot be ruled out; none was sent"; return 1; }
  (( has )) || out="$(sim_hub FROM comment --ref "$k" --body "$line" 2>&1)" ||
    { do_log "FATAL $k -> $new: the note was refused ($(tail -1 <<<"$out" | cut -c1-200)); the copy is complete, $k is as it was"; return 1; }
  sim_journal "$k" noted "$new" "$n" "$disc" && printf '%s -> %s\n' "$k" "$new"
}

# sim_close KEY: an open old issue goes to diss; one the hub closed or archived
# is closed already. An epic with open issues stays open: they are named, and
# --cascade is never sent, so the hub refuses too (epic_close_confirm).
sim_close() {
  local k="$1" new n disc out kids=""
  IFS=$'\t' read -r _ new n disc < <(sim_journal_get "$k")
  sim_get "$k" || return 1
  if [[ ! "$(sim_py field "$SIM_TMP/$k.json" status)" =~ ^(done|diss)$ && "$(sim_py field "$SIM_TMP/$k.json" archived)" != True ]]; then
    if sim_is_epic "$k"; then
      out="$(sim_hub FROM list --epic "$k" --status non-archived 2>/dev/null)" && kids="$(sim_py open-keys <<<"$out")" ||
        { do_log "FATAL $k: its open issues could not be listed; it has its note and stays open. Run again to close it"; return 1; }
      [[ -z "$kids" ]] || { do_log "WARN $k has its note and stays open in $SIM_FROM_TENANT: open issues are left under it: $kids"; return 0; }
    fi
    out="$(sim_hub FROM update --ref "$k" --status diss 2>&1)" ||
      { do_log "FATAL $k: the close was refused ($(tail -1 <<<"$out" | cut -c1-200)); it has its note. Run again to close it"; return 1; }
    [[ "$out" != *'"epic_closed"'* ]] || do_log "INFO $k was the last open issue of its epic in $SIM_FROM_TENANT: the hub closed and archived that epic"
  fi
  sim_journal "$k" closed "$new" "$n" "$disc" && do_log "OK $k is closed in $SIM_FROM_TENANT; it goes on as $new in $SIM_TO_TENANT"
}
