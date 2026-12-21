#!/bin/bash
# shellcheck disable=SC2034 # the SLI_* and LANE_ISSUE_* globals are read by spl-lane-issue.func.sh
# do_spl_lane_issue LANE_ISSUE_OP=enqueue (SPL-8780; owner HUM-10, t1
# 2d3c710f msg 03e81620: "a lane should not start without an issue , which
# should be at least spec creation issue"): the issue of a queued spawn row,
# filed when the row is queued, not hours later when it is placed. The same
# create as a placement's (spl_lane_issue_place with no key: the card, the
# epic + spec guard, the class label, the discussion link), but no lane exists
# yet: status todo, no --assignee (the hub gives it its reporter, the filing
# desk, who holds it until the lane is placed; spl_lane_issue_keeper then lets
# the lane take it), and the brief's `Priority: <1..5>` as its priority.
# Caller: spl_spawn_q_issue_file (spl-spawn-queue-issue.func.sh), which writes
# the key into the brief under its lock.

# spl_lane_issue_enqueue ROOT ID DRY: files the issue of BRIEF, the row placed
# as LANE_ISSUE_PLACEMENT (<vendor>:<slug>), asked by the dispatcher ID. The
# result line on stdout: "issue-filed<TAB><key><TAB><topic it links>". A brief
# that names a key already files nothing.
spl_lane_issue_enqueue() {
  local id="$2" brief="${BRIEF:-}" key topic topic0 title desc out rc=0
  SLI_DRY="$3" SLI_ROW="${LANE_ISSUE_PLACEMENT:-}"; SLI_ROW="${SLI_ROW#*:}"
  [[ "$SLI_ROW" =~ ^[a-z0-9][a-z0-9._-]{0,63}$ ]] || { do_log "FATAL LANE_ISSUE_PLACEMENT must be the queued row's <vendor>:<slug>, got: '${LANE_ISSUE_PLACEMENT:-}'"; return 1; }
  [[ -s "$brief" && -r "$brief" ]] || { do_log "FATAL no readable BRIEF to file the queued row's issue from: '$brief'"; return 1; }
  if key="$(li_key_from_brief "$brief")"; then do_log "OK brief $brief names $key already: nothing filed"; return 0; fi
  title="$(spl_lane_issue_title "$brief")"
  [[ -n "$title" ]] || { do_log "FATAL the brief $brief has no heading to title the issue with"; return 1; }
  if [[ -n "${SLI_WS:-}" ]]; then
    SLI_SPEC="${LANE_ISSUE_SPEC:-}" SLI_EPIC="${LANE_ISSUE_EPIC:-$(li_epic_from_brief "$brief")}"
  else
    spl_lane_issue_guard "${LANE_ISSUE_SPEC:-$(li_spec_from_file "$brief")}" "${LANE_ISSUE_EPIC:-$(li_epic_from_brief "$brief")}" || return 1
  fi
  topic="${LANE_ISSUE_TOPIC:-$(spl_lane_issue_topic "$brief")}"; topic0="$topic"
  topic="${topic:-$(spl_lane_issue_default_topic)}"
  SLI_ORIGIN="$(li_origin_from_brief "$brief" "")"
  desc="$(mktemp)" || return 1
  { spl_lane_issue_card '<new>' "$topic" "$brief" 'queued; the lane starts from its brief when a box has room'
    spl_lane_issue_attrs "$brief" "$topic" "$title"
    awk 'NR > 1 && /^## / { exit } NR > 1 { n += length($0) + 1; if (n > 1500) exit; print }' "$brief"
    printf '\n- Queued as: %s, by %s\n' "$LANE_ISSUE_PLACEMENT" "$id"
    [[ "$topic" =~ ^[0-9a-f]{8}-[0-9a-f-]{27}$ ]] && printf -- '- Topic: %s\n' "$(spl_lane_issue_link "$topic")"
  } >"$desc"
  grep -qiE '^Kind:[[:space:]]*answer[[:space:]]*$' "$brief" && LANE_ISSUE_ANSWER=1
  SLI_PRIO="$(grep -m1 -oE '^Priority:[[:space:]]*[1-5]([^0-9]|$)' "$brief" | grep -oE '[1-5]' | sed -n 1p)"
  out="$(spl_lane_issue_file todo "$title" "$desc" "$brief")" || rc=$?
  key="${out%%$'\t'*}"; [[ -n "${out#*$'\t'}" ]] && topic="${out#*$'\t'}"
  if (( rc == 0 )); then
    # the key first: a card update or a post that hangs must not lose it
    (( SLI_DRY )) || printf 'issue-filed\t%s\t%s\n' "$key" "$topic"
    spl_lane_issue_keyed "$key" "$desc" "$topic"
    spl_lane_issue_post "$key" "$topic" "$title" queued
    spl_lane_issue_more_topics "$key" "$brief" "$topic" "$topic0"
  fi
  rm -f "$desc"
  (( rc == 0 )) || return 1
  if (( SLI_DRY )); then do_log "OK DRY_RUN the queued row $SLI_ROW -> a new issue (todo) '$title'; nothing filed"; return 0; fi
  do_log "OK the queued row $SLI_ROW carries issue $key (todo)"
}

# spl_lane_issue_drop ROOT ID DRY (LANE_ISSUE_OP=drop; SPL-8780 R7 W1): the
# queued row of BRIEF was declined or dropped before any lane took it
# (do_spl_ask_close ASK_STATE=declined, a work group's decline), so the issue
# filed for it at the enqueue ends: diss, a comment naming the row, ID and
# LANE_ISSUE_REASON. Only a key the enqueue filed (`Issue-Filed: at the
# enqueue`) and only while that issue is still todo: a key the brief brought,
# or one a placed lane took (wip and on), is not the row's to end. A park
# (spl_park_decline) never comes here: a restore queues the row again.
spl_lane_issue_drop() {
  local id="$2" brief="${BRIEF:-}" key why cur
  SLI_DRY="$3" SLI_BY=""
  why="$(printf '%s' "${LANE_ISSUE_REASON:-}" | tr '\t\n\r' '   ' | sed 's/^ *//; s/ *$//')"
  [[ -n "$why" ]] || { do_log "FATAL LANE_ISSUE_REASON must say why the queued row was dropped"; return 1; }
  [[ -s "$brief" && -r "$brief" ]] || { do_log "FATAL no readable BRIEF of the dropped row: '$brief'"; return 1; }
  key="$(li_key_from_brief "$brief")" && li_filed_at_enqueue "$brief" ||
    { do_log "OK brief $brief names no issue filed at its enqueue: nothing to end"; return 0; }
  cur="$(spl_lane_issue_status "$key")"
  if (( ! SLI_DRY )) && [[ "${cur%% *}" != todo ]]; then
    do_log "OK $key is ${cur:-unread on the hub}, not todo: a lane took it or it ended, left as it is"; return 0
  fi
  spl_lane_issue_close "$key" diss "Queued row ${LANE_ISSUE_PLACEMENT:-of $brief} dropped before placement by $id: $why" || return 1
  if (( SLI_DRY )); then do_log "OK DRY_RUN $key -> diss (its queued row was dropped); nothing written"; return 0; fi
  do_log "OK $key -> diss: its queued row was dropped before placement: $why"
}

# spl_lane_issue_title BRIEF -> the title of the issue filed from it, at most
# 200 characters: the text its `Issue-Note: ... ("<title>")` line quotes, else
# its first heading without "Brief:". A specs_and_docs brief
# whose title says it writes a spec is a spec-creation issue, and says so.
spl_lane_issue_title() {
  local t
  t="$(grep -m1 -E '^Issue-Note:' "$1" | sed -nE 's/^[^(]*\("(.*[^[:space:]].*)"\).*$/\1/p')"
  [[ -n "$t" ]] || t="$(grep -m1 -E '^#+ ' "$1" | sed -E 's/^#+ +//; s/^Brief: *//')"
  if grep -qE '^Kind:[[:space:]]*specs_and_docs([^A-Za-z_]|$)' "$1" &&
    grep -qiE '(^|[^a-z])(write|draft|create|author|new) (the |a |an )?(new |git )?spec([^a-z]|$)' <<<"$t"; then
    t="Spec creation: $t"
  fi
  printf '%s' "$t" | tr '\t' ' ' | cut -c1-200
}
