#!/bin/bash
#------------------------------------------------------------------------------
# @description Spec 193 4.7 O3 (row B7): check a lane brief's header lines
# @description before its placement is enqueued. A brief passes when it carries
# @description each of these, bare or bold (`**Kind:**`), in machine-readable form:
# @description   Issue:   `Issue: <KEY>`, or an `Issue-Note:` line, or a line
# @description            saying the spawn files it ("the spawn files it/this")
# @description   Epic:    `Epic: <KEY>`
# @description   Spec:    `Spec: csi-spl-doc/specs/<NNN-slug>`
# @description   Kind:    one of the keys of cnf env.box.agent_split_by_kind
# @description            (read from the cnf on each run, never a fixed list)
# @description   Topic:   `Topic:` or `Discussion:` naming a full uuid, its
# @description            8 hex, `topic <uuid>` or a `dispatch-<topic8>` task
# @description   Why:     `Why: <plain words>`, at least 8 words: what goes
# @description            wrong or is missing today, for whom, what changes
# @description            once done; it opens the issue the spawn files
# @description            (owner HUM-10, csitea 50e26cfe msg 5df9edad)
# @description   Blocker: optional; when there, `Blocker: <why>` with a reason
# @description            (SPL-7709: a blocker lane is never held by a work
# @description            window and places first); an empty one is refused
# @description Anything else is refused: rc 1 and one FATAL line per brief that
# @description names every missing or malformed field. Read-only: it writes
# @description nothing. BRIEF_HEADER_QUEUE=1 runs the check over the briefs of
# @description every row in the spawn queue (do_spl_spawn_queue) and prints one
# @description line per row plus a count; it measures, it refuses nothing (rc 0).
# @description do_spl_spawn_enqueue calls the same check for a SPAWN_PLACE brief
# @description (SPAWN_HEADER_CHECK, see spl-spawn-enqueue.func.sh).
# @param BRIEF_FILE (optional) - the brief to check (a path); one of BRIEF_FILE, BRIEF_SLUG or BRIEF_HEADER_QUEUE=1 is needed
# @param BRIEF_SLUG (optional) - a placement slug: its brief is found as the placer finds it (SPAWN_PLACE_BRIEF_DIR)
# @param BRIEF_HEADER_QUEUE (optional) - 1: check the brief of every queued or placing row and print the count
# @param BRIEF_HEADER_CNF (optional) - the cnf to read the kinds from, default <checkout>/csi-spl-cnf/csi-spl/all.env.yaml
# @param BRIEF_HEADER_ROWS_FILE (optional, tests) - a JSON array of queue rows instead of reading the hub
# @example BRIEF_FILE=/var/spool-hub/dispatch/briefs/c001-x.md ./run -a do_spl_brief_header_check
# @example BRIEF_SLUG=c001-s193-b7-orch-actions-brief-header ./run -a do_spl_brief_header_check
# @example BRIEF_HEADER_QUEUE=1 ./run -a do_spl_brief_header_check
#------------------------------------------------------------------------------

do_spl_brief_header_check() {
  local cnf brief
  cnf="$(spl_brief_header_cnf)"
  if [[ "${BRIEF_HEADER_QUEUE:-0}" == 1 ]]; then
    spl_brief_header_queue "$cnf"
    return
  fi
  brief="${BRIEF_FILE:-}"
  if [[ -z "$brief" && -n "${BRIEF_SLUG:-}" ]]; then
    declare -F spl_spawn_place_brief >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
    brief="$(SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" spl_spawn_place_brief "$BRIEF_SLUG")"
    [[ -n "$brief" ]] || { do_log "FATAL no brief for slug '$BRIEF_SLUG' under ${SPAWN_PLACE_BRIEF_DIR:-${SPOOL_ROOT:-/var/spool-hub}/dispatch/briefs}"; return 1; }
  fi
  [[ -n "$brief" ]] || { do_log "FATAL set BRIEF_FILE, BRIEF_SLUG or BRIEF_HEADER_QUEUE=1"; return 1; }
  spl_brief_header_refuse "$brief" "$cnf" || return 1
  do_log "OK brief $brief carries Issue, Epic, Spec, Kind, Topic and Why"
}

spl_brief_header_cnf() {
  printf '%s' "${BRIEF_HEADER_CNF:-${APP_PATH:-$(cd "$PROJ_PATH/.." && pwd)}/csi-spl-cnf/csi-spl/all.env.yaml}"
}

# The kinds of cnf env.box.agent_split_by_kind, one per line; rc 1 (and
# nothing) when the cnf or the key cannot be read: the caller fails closed.
spl_brief_header_kinds() {  # CNF
  local k
  [[ -r "$1" ]] || return 1
  k="$(yq -r '.env.box.agent_split_by_kind // {} | keys | .[]' "$1" 2>/dev/null)" || return 1
  [[ -n "$k" ]] || return 1
  printf '%s\n' "$k"
}

# The value after the first `<NAME>:` header line of BRIEF (bare, bold or a
# list item), trimmed of markdown marks; empty when there is no such line.
spl_brief_header_value() {  # BRIEF NAME
  local l v re="^[-*_ >]*$2[*_ ]*:[*_\` ]*(.*)\$"
  [[ -r "$1" ]] || return 0
  # bash's own regex, no process (SPL-7428: a sed|sed|sed per field)
  while IFS= read -r l || [[ -n "$l" ]]; do
    [[ "$l" =~ $re ]] || continue
    v="${BASH_REMATCH[1]}"
    while [[ "$v" == *[*_\`\ ] ]]; do v="${v%?}"; done
    printf '%s\n' "$v"; return 0
  done <"$1"
}

# One field's verdict line: "<Field>: malformed '<v>' (<want>)" when the line
# is there in the wrong form, else "<Field>: missing<hint>".
spl_brief_header_bad() {  # FIELD VALUE WANT [HINT]
  if [[ -n "$2" ]]; then echo "$1: malformed '${2:0:60}' (want $3)"; else echo "$1: missing${4:+ ($4)}"; fi
}

# Every missing or malformed field of BRIEF, one per line (none: rc 0).
spl_brief_header_missing() {  # BRIEF CNF
  local b="$1" v kinds key='[A-Z][A-Z0-9]{0,9}-[1-9][0-9]*' n=0
  local spec='csi-spl-doc/specs/[0-9]{3}-[a-z0-9]([a-z0-9-]*[a-z0-9])?'
  local topic='([0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}|[0-9a-f]{8})'
  [[ -r "$b" ]] || { echo "brief: unreadable"; return 1; }
  v="$(spl_brief_header_value "$b" Issue)"
  if ! [[ "$v" =~ ^$key([^0-9]|$) ]] && [[ -z "$(spl_brief_header_value "$b" Issue-Note)" ]] &&
     ! grep -qiE '\bspawn files (it|this|the)\b' "$b"; then
    spl_brief_header_bad Issue "$v" "<KEY>, e.g. SPL-123" "an 'Issue: <KEY>' line, or 'Issue-Note:' saying the spawn files it"; n=$((n + 1))
  fi
  v="$(spl_brief_header_value "$b" Epic)"
  [[ "$v" =~ ^$key([^0-9]|$) ]] || { spl_brief_header_bad Epic "$v" "SPL-<n>"; n=$((n + 1)); }
  v="$(spl_brief_header_value "$b" Spec)"
  [[ "$v" =~ ^$spec ]] || { spl_brief_header_bad Spec "$v" "csi-spl-doc/specs/<NNN-slug>"; n=$((n + 1)); }
  kinds="$(spl_brief_header_kinds "$2")" || { echo "Kind: cannot be checked: no env.box.agent_split_by_kind in cnf $2"; return 1; }
  v="$(grep -m1 -oE 'Kind:[*_ ]*[A-Za-z0-9_]+' "$b" | sed -E 's/^Kind:[*_ ]*//' | tr '[:upper:]' '[:lower:]')"
  grep -qxF -- "${v:-//}" <<<"$kinds" ||
    { spl_brief_header_bad Kind "$v" "one of: $(paste -sd' ' <<<"$kinds")" "one of: $(paste -sd' ' <<<"$kinds")"; n=$((n + 1)); }
  v="$(spl_brief_header_value "$b" Topic)"; [[ -n "$v" ]] || v="$(spl_brief_header_value "$b" Discussion)"
  [[ "$v" =~ ^(topic[[:space:]]+|dispatch-|/t/)?$topic([^0-9a-f-]|$) ]] ||
    { spl_brief_header_bad Topic "$v" "a uuid, its 8 hex or dispatch-<topic8>" "a 'Topic:' or 'Discussion:' line"; n=$((n + 1)); }
  spl_brief_header_why "$b" || n=$((n + 1))
  declare -F spl_ww_blocker_r >/dev/null || source "$PROJ_PATH/src/bash/run/spl-work-windows.func.sh"
  if spl_ww_blocker_r "$b" && [[ -z "$REPLY" ]]; then
    echo "Blocker: empty (want 'Blocker: <why>', a one-line reason, or no Blocker: line)"; n=$((n + 1))
  fi
  (( n == 0 ))
}

# The Why: field (owner HUM-10, csitea 50e26cfe msg 5df9edad): the brief's
# Why: paragraph (li_why_of_brief) with at least LI_WHY_MIN_WORDS words; else
# one verdict line, rc 1.
spl_brief_header_why() {  # BRIEF
  local w n
  # shellcheck source=../features/spawn-agents/lib/lane-issue.inc.sh
  declare -F li_why_of_brief >/dev/null || . "$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh" || return 1
  w="$(li_why_of_brief "$1")" ||
    { echo "Why: missing (a 'Why: <what goes wrong or is missing today, for whom, what changes once done>' line, plain words)"; return 1; }
  n="$(li_why_words "$w")"
  (( n >= LI_WHY_MIN_WORDS )) && return 0
  echo "Why: too short, $n word(s) (want at least $LI_WHY_MIN_WORDS plain words: what goes wrong today, for whom, what changes)"
  return 1
}

# The refusing form: one FATAL line naming every missing field, rc 1.
spl_brief_header_refuse() {  # BRIEF CNF [WHAT]
  local out
  out="$(spl_brief_header_missing "$1" "$2")" && return 0
  do_log "FATAL ${3:-brief header refused}: brief $1: $(paste -sd';' <<<"$out" | sed 's/;/; /g')" >&2
  return 1
}

# The queue's rows (JSON array): the test file, else the hub's queue.
spl_brief_header_rows() {
  if [[ -n "${BRIEF_HEADER_ROWS_FILE:-}" ]]; then cat "$BRIEF_HEADER_ROWS_FILE"; return; fi
  declare -F spl_spawn_q_rows >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-queue.func.sh"
  spl_spawn_q_init >&2 || return 1
  spl_spawn_q_rows
}

# BRIEF_HEADER_QUEUE=1: one line per queued or placing row, then the count.
spl_brief_header_queue() {  # CNF
  local rows place brief out n=0 bad=0 none=0
  spl_brief_header_kinds "$1" >/dev/null || { do_log "FATAL no env.box.agent_split_by_kind in cnf $1"; return 1; }
  rows="$(spl_brief_header_rows)" && jq -e 'type == "array"' <<<"$rows" >/dev/null 2>&1 ||
    { do_log "FATAL the spawn queue could not be read"; return 1; }
  declare -F spl_spawn_place_brief >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
  while IFS= read -r place; do
    n=$((n + 1))
    brief="$([[ -z "$place" ]] || SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" spl_spawn_place_brief "${place#*:}")"
    if [[ -z "$brief" ]]; then none=$((none + 1)); printf 'SKIP\t%s\tno placement brief (not checked at enqueue)\n' "${place:--}"; continue; fi
    if out="$(spl_brief_header_missing "$brief" "$1")"; then printf 'OK\t%s\n' "$place"
    else bad=$((bad + 1)); printf 'REFUSE\t%s\t%s\n' "$place" "$(paste -sd';' <<<"$out")"; fi
  done < <(jq -r '.[] | .placement // ""' <<<"$rows")
  printf 'TOTAL\trows=%d\twould_refuse=%d\tno_brief=%d\tok=%d\n' "$n" "$bad" "$none" "$((n - bad - none))"
}
