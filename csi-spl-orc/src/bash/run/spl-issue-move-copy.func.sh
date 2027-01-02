#!/bin/bash
# The write steps of do_spl_issue_move (SPL-10083 part 3): the run lock, the
# journal, the copy of one issue in TO_TENANT. The old issue is written in
# spl-issue-move-close.func.sh only.

# sim_lock: held until the run ends; a second run is refused before it reads.
sim_lock() {
  SIM_JOURNAL="$SIM_ROOT/dispatch/issue-moves.tsv"
  exec {SIM_LOCK_FD}>>"$SIM_JOURNAL.lock" && flock -n "$SIM_LOCK_FD" ||
    { do_log "FATAL refused: another do_spl_issue_move with DRY_RUN=0 holds $SIM_JOURNAL.lock (or it cannot be opened); run again when it has ended"; return 1; }
}

# sim_journal KEY STEP NEW N DISCUSSION: one row, `-` for an empty value. STEP:
# creating (BEFORE the create), created, comment (N are on the copy), copied,
# noted, closed (the old issue).
sim_journal() {
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$SIM_FROM_ENV/$SIM_FROM_TENANT" \
    "$1" "$SIM_TO_ENV/$SIM_TO_TENANT" "$2" "$3" "$4" "$5" >>"$SIM_JOURNAL" ||
    { do_log "FATAL $1: no row could be written to $SIM_JOURNAL: stopped before the next step; run again to resume" >&2; return 1; }
}

# sim_journal_get KEY -> "STEP NEW N DISCUSSION", tab separated, of its last row.
sim_journal_get() {
  awk -F'\t' -v f="$SIM_FROM_ENV/$SIM_FROM_TENANT" -v k="$1" -v t="$SIM_TO_ENV/$SIM_TO_TENANT" \
    'NF == 8 && $2 == f && $3 == k && $4 == t { r = $5 "\t" $6 "\t" $7 "\t" $8 } END { if (r) print r }' "$SIM_JOURNAL" 2>/dev/null
}

# sim_find KEY -> the key of KEY's copy in TO_TENANT, "" for none; rc 1: not
# known. It reads EVERY issue there (archived too, no limit, no discussion).
sim_find() {
  local out
  out="$(sim_hub TO list --status non-archived,archived 2>/dev/null)" && sim_py copy-of "$SIM_FROM_TENANT" "$1" <<<"$out" ||
    { do_log "FATAL refused: $1: the issues of $SIM_TO_TENANT could not be listed, so a copy made before cannot be ruled out; nothing created" >&2; return 1; }
}

# sim_discussion KEY -> the topic the copy links: the first topic the old issue
# names that TO_TENANT holds posts of, else TO_TENANT's backlog topic.
sim_discussion() {
  local t out
  for t in $(sim_py topics "$SIM_TMP/$1.json"); do
    out="$(sim_tail TO "$t" 2>/dev/null)" || { do_log "FATAL refused: $1: topic $t could not be asked for in $SIM_TO_TENANT; nothing created" >&2; return 1; }
    [[ "$out" != '{'* ]] || { printf '%s' "$t"; return 0; }
  done
  declare -F spl_lane_issue_default_topic >/dev/null || . "$PROJ_PATH/src/bash/run/spl-lane-issue.func.sh" || return 1
  TENANT_ID="$SIM_TO_TENANT" spl_lane_issue_default_topic
}

# sim_epic KEY -> the epic its copy hangs under: none for an epic or a feature,
# else TO_EPIC, else the copy of its own epic; rc 1: that one is not copied.
sim_epic() {
  local ep new
  if sim_is_epic "$1"; then return 0; fi
  ep="$(sim_py field "$SIM_TMP/$1.json" epic)"
  if [[ -n "${TO_EPIC:-}" || -z "$ep" ]]; then printf '%s' "${TO_EPIC:-}"; return 0; fi
  new="$(sim_journal_get "$ep" | cut -f2)"
  [[ -n "$new" && "$new" != - ]] && printf '%s' "$new"
}

# sim_create KEY DISCUSSION EPIC -> the new key. It has its status from the start:
# an update to done would close its epic there (SPL-1729). People or labels TO_TENANT does not
# know are left out in a second try; the description names them.
sim_create() {
  local out="" try args=()
  sim_py desc "$SIM_TMP/$1.json" "$SIM_FROM_TENANT" "$SIM_TMP/$1.desc" || return 1
  for try in full bare; do
    mapfile -d '' -t args < <(sim_py create-args "$SIM_TMP/$1.json" "$try" "$3")
    if out="$(sim_hub TO create --discussions "$2" --description-file "$SIM_TMP/$1.desc" "${args[@]}" 2>&1)"; then
      sim_py newkey <<<"$out" && return 0
      break
    fi
    [[ "$try" == full && "$out" =~ (bad_assignee|bad_reviewer|unknown_label) ]] || break
    do_log "WARN $1: $SIM_TO_TENANT refused its people or labels (${BASH_REMATCH[1]}): created without them, its description names them" >&2
  done
  do_log "FATAL $1: the create in $SIM_TO_TENANT failed ($(tail -1 <<<"$out" | cut -c1-300)); if it was made after all, the next run finds it" >&2
  return 1
}

# sim_comments KEY NEW N DISCUSSION: every comment the copy does not hold yet,
# oldest first: N by the journal, or more when a run stopped before a row.
sim_comments() {
  local k="$1" new="$2" i="$3" total seen task out
  total="$(sim_py count "$SIM_TMP/$k.comments")"
  out="$(sim_hub TO get --ref "$new" 2>/dev/null)" && sim_py issue "$SIM_TMP/$k.new" "$new" <<<"$out" &&
    task="$(sim_py field "$SIM_TMP/$k.new" task_id)" && [[ -n "$task" ]] && sim_tail TO "$task" >"$SIM_TMP/$k.new.tail" 2>/dev/null &&
    seen="$(sim_py copied "$SIM_TMP/$k.new.tail" "$k")" ||
    { do_log "FATAL $k -> $new: the comments $new holds already could not be read; none was sent. Run again to resume"; return 1; }
  for (( i = seen > i ? seen : i; i < total; i++ )); do
    sim_py comment "$SIM_TMP/$k.comments" "$i" "$k" "$SIM_TMP/$k.body" && out="$(sim_hub TO comment --ref "$new" --body-file "$SIM_TMP/$k.body" 2>&1)" ||
      { do_log "FATAL $k -> $new: comment $((i + 1)) of $total failed ($(tail -1 <<<"$out" | cut -c1-200)); the copy holds the $i before it. Run again to resume"; return 1; }
    sim_journal "$k" comment "$new" "$((i + 1))" "$4" || return 1
  done
}

# sim_copy KEY: the copy of the issue sim_read proved, resumed by its journal row.
sim_copy() {
  local k="$1" step="" new=- n=0 disc=- epic found st out
  IFS=$'\t' read -r step new n disc < <(sim_journal_get "$k") || { new=-; n=0; disc=-; }
  if [[ "$(sim_py field "$SIM_TMP/$k.json" archived)" == True ]]; then
    do_log "FATAL refused: $k is archived in $SIM_FROM_TENANT, where the hub takes no note on it: unarchive it first; nothing written"; return 1
  fi
  epic="$(sim_epic "$k")" ||
    { do_log "FATAL refused: $k hangs under $(sim_py field "$SIM_TMP/$k.json" epic) in $SIM_FROM_TENANT, which has no copy: move it too, or name an epic of $SIM_TO_TENANT with TO_EPIC; nothing written"; return 1; }
  if [[ "$new" == - ]]; then
    found="$(sim_find "$k")" || return 1
    if [[ -n "$found" && -z "$step" ]]; then
      do_log "FATAL refused: $k has a copy in $SIM_TO_TENANT already, $found, and $SIM_JOURNAL has no row of it: resume on the box that made it; nothing written"; return 1
    fi
    if [[ -z "$found" ]]; then
      [[ "$disc" != - ]] || disc="$(sim_discussion "$k")" || return 1
      sim_journal "$k" creating - 0 "$disc" && found="$(sim_create "$k" "$disc" "$epic")" || return 1
    fi
    new="$found"; sim_journal "$k" created "$new" 0 "$disc" || return 1
  fi
  sim_comments "$k" "$new" "$n" "$disc" || return 1
  st="$(sim_py field "$SIM_TMP/$k.json" status)"
  [[ "$(sim_py field "$SIM_TMP/$k.new" status)" == "$st" ]] || out="$(sim_hub TO update --ref "$new" --status "$st" 2>&1)" ||
    { do_log "FATAL $k -> $new: status $st refused ($(tail -1 <<<"$out" | cut -c1-200)); the copy and its comments are there. Run again to resume"; return 1; }
  sim_journal "$k" copied "$new" "$(sim_py count "$SIM_TMP/$k.comments")" "$disc"
}
