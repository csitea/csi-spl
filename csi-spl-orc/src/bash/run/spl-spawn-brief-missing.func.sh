#!/usr/bin/env bash
#------------------------------------------------------------------------------
# SPL-8503: a queued spawn row's brief lives only in the briefs dir of the box
# that queued it (its writer_box), so a placer on another box reads no After:
# and no Issue: line for it. On 2026-12-18 that held the SPL-8241 R7 seats
# behind the priority-1 row that waited on them (spl_spawn_q_p1_pre found no
# key), about 1 h, until the briefs were copied by hand. On 2026-12-19 all 47
# queued rows had writer_box sat and none of their briefs was on deb.
#
# This file is the guard: it names those rows, so the orchestrator sees the gap
# before a stall. SPL-8520 (spl-spawn-brief-fetch.func.sh) since carries the
# brief as a hub blob and the key as the row's issue_key, and the tick fetches
# first; the guard runs after that fetch, so it names only what the fetch could
# not bring (a row queued before SPL-8520, a blob that did not come). The
# placer logs one WARN per such row (once per row, not per tick), and
# do_spl_spawn_queue and do_spl_orch_inbox list them.
# Helpers only, no action; sourced by spl-spawn-place.func.sh,
# spl-spawn-queue.func.sh and spl-orch-inbox.func.sh.
#------------------------------------------------------------------------------

# The rows of ROWS (asks JSON) that are queued, or acked off the queue, with a
# placement whose brief this box cannot read (spl_spawn_place_brief_r), one
# per line: "<ask_id>\t<writer_box>\t<slug>\t<priority>". Nothing when every
# brief is here or ROWS cannot be read. A row whose brief this box refuses
# (its never_workspaces, SPL-9386) is absent on purpose: not listed.
spl_spawn_brief_missing() {  # ROWS
  local id box slug prio skipped
  declare -F spl_spawn_place_brief_r >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
  declare -F spl_spawn_brief_skipped >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-brief-fetch.func.sh"
  skipped=$'\n'"$(spl_spawn_brief_skipped)"
  while IFS=$'\x1f' read -r id box slug prio; do
    [[ -n "$id" && -n "$slug" && "$skipped" != *$'\n'"$id"$'\t'* ]] || continue
    spl_spawn_place_brief_r "$slug"
    [[ -z "$REPLY" ]] || continue
    printf '%s\t%s\t%s\t%s\n' "$id" "${box:--}" "$slug" "$prio"
  done < <(jq -r '.[]? | select((.state == "queued" or (.state == "acked" and (.enqueued_at // "") != "")) and (.placement // "") != "")
    | [.ask_id, (.writer_box // ""), (.placement | sub("^[^:]*:"; "")), ((.priority // 3) | tostring)] | join("\u001f")' <<<"$1" 2>/dev/null)
  return 0
}

# One "BRIEF-MISSING <ask8> <slug> ..." line per row of spl_spawn_brief_missing
# ROWS, for the queue view and the orch inbox. Nothing when none is missing.
spl_spawn_brief_missing_lines() {  # ROWS
  local id box slug prio here="${ASKS_BOX:-this box}"
  while IFS=$'\t' read -r id box slug prio; do
    echo "BRIEF-MISSING ${id:0:8} $slug (priority $prio, queued on $box): no brief on $here, so a placer here reads no After: or Issue: line for it (SPL-8503)"
  done < <(spl_spawn_brief_missing "$1")
  return 0
}

# The placer's guard: one WARN per row whose brief is missing here, the first
# tick it is seen missing; the ids already warned are kept in
# <asks dir>/.place.brief-missing (rewritten each tick to the rows missing
# now, so a row whose brief arrives and goes again warns again).
spl_spawn_brief_missing_warn() {  # ROWS
  local f id box slug prio now=()
  f="$(spool_asks_dir)/.place.brief-missing"
  while IFS=$'\t' read -r id box slug prio; do
    now+=("$id")
    grep -qxF "$id" "$f" 2>/dev/null && continue
    do_log "WARN ask ${id:0:8} ($slug, priority $prio, queued on $box): its brief is not on ${ASKS_BOX:-this box}: the placer here reads no After: or Issue: line for it, so the PRIO-01 gate can exempt it as a prerequisite only by its hub issue_key, if it has one (SPL-8503)"
  done < <(spl_spawn_brief_missing "$1")
  if (( ${#now[@]} )); then printf '%s\n' "${now[@]}" >"$f" 2>/dev/null; else rm -f "$f"; fi
  return 0
}
