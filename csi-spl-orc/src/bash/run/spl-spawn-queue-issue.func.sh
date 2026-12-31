#!/bin/bash
# No queued spawn row without an issue (SPL-8780; owner HUM-10, t1 2d3c710f
# msg 03e81620: "a lane should not start without an issue , which should be at
# least spec creation issue"). The functions that give a row its issue, shared
# by the enqueue (spl_spawn_q_enqueue), the placer (spl_spawn_place_take) and
# do_spl_spawn_queue_issue_backfill. The filing itself:
# do_spl_lane_issue LANE_ISSUE_OP=enqueue (spl-lane-issue-enqueue.func.sh).

# The files the functions below call, sourced once.
spl_spawn_q_issue_load() {
  declare -F li_filed_at_enqueue >/dev/null || . "$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh" >&2 || return 1
  declare -F spl_spawn_place_brief >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh" || return 1
  declare -F spl_spawn_brief_fetch_one >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-brief-fetch.func.sh" || return 1
  declare -F spl_spawn_q_enqueue_reopen >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-enqueue.func.sh" || return 1
  declare -F spl_lane_issue_title >/dev/null || source "$PROJ_PATH/src/bash/run/spl-lane-issue-enqueue.func.sh"
}

# spl_spawn_q_issue_locked CMD...: CMD in a subshell under the one lock of
# this box's briefs dir. Every read "has the brief a key?" and the write of
# the key filed for it go under it, so two enqueues at once file one issue. A
# dry run writes nothing, so it takes no lock.
spl_spawn_q_issue_locked() {
  local f="${SPAWN_PLACE_BRIEF_DIR:-$SPOOL_ROOT/dispatch/briefs}/.issue.lock"
  if (( ${SPL_SPAWN_Q_DRY:-0} )); then "$@"; return; fi
  mkdir -p "${f%/*}" 2>/dev/null
  [[ -e "$f" ]] || ( umask 0; : >>"$f" ) 2>/dev/null
  [[ -r "$f" ]] || { do_log "FATAL ask not queued: no lock file $f (SPL-8780)" >&2; return 1; }
  ( flock -w "${SPAWN_Q_ISSUE_LOCK_WAIT:-300}" 9 || { do_log "FATAL ask not queued: another enqueue held $f for ${SPAWN_Q_ISSUE_LOCK_WAIT:-300} s" >&2; exit 1; }
    "$@" ) 9<"$f"
}

# What an enqueue writes into its row's brief, all or nothing (SPL-8780): the
# After: line (spec 157 4.2), Issue-Role: shared (SPL-6167) and the issue. A
# refusal puts the brief back as it was. 3 = the ask is closed (SPL-10311).
spl_spawn_q_enqueue_brief() {  # ID BY PLACE BRIEF
  local undo="" rc=0 row
  if [[ -n "$4" ]] && (( ! ${SPL_SPAWN_Q_DRY:-0} )); then undo="$(mktemp)" && cp "$4" "$undo" || return 1; fi
  row="$(spl_spawn_q_row "$1")"
  spl_spawn_q_enqueue_after "$1" "$3" "$4" || rc=1  # spec 157 4.2: the dependent row
  if (( rc == 0 )); then
    [[ -z "$4" ]] || spl_spawn_q_enqueue_shared "$1" "$4"  # SPL-6167
    # a brief with no key: the hub's row may know it, the journal's keeps none
    if [[ -z "$4" ]] || ! li_key_from_brief "$4" >/dev/null; then
      row="$(spl_spawn_q_enqueue_row "$1")" || rc=$?
    fi
    (( rc )) || spl_spawn_q_issue "${row:-"{}"}" "$2" "$3" "$4" || rc=1
  fi
  if [[ -n "$undo" ]]; then
    (( rc == 0 )) || cmp -s "$undo" "$4" || cat "$undo" >"$4"
    rm -f "$undo"
  fi
  return "$rc"
}

# The waiting row of ask ID on stdout ({} = none), from one hub read of every
# state. 3 = the ask is closed: refused with the hub's own line before an issue
# is filed for it, else each retry files one more (SPL-10311). 1 = no answer.
spl_spawn_q_enqueue_row() {  # ID
  local row shut
  row="$(spl_asks_hub list --fleet "$LANE_FLEET" --role orch --all 2>"${ASKS_ERR:-/dev/null}")" &&
    row="$(jq -ec --arg i "$1" '.asks | arrays | first(.[] | select(.ask_id == $i)) // {}' <<<"$row" 2>/dev/null)" ||
    { do_log "FATAL ask not queued: the hub did not answer whether its row has an issue already (SPL-8780)" >&2; return 1; }
  # the open states: store.FleetAsk.Open
  shut="$(jq -r 'select(.ask_id and (.state | IN("open", "acked", "queued", "paused", "needs_owner") | not))
    | "already \(.state) by \(.closed_by // ""): \(.reason // "")"' <<<"$row")"
  [[ -z "$shut" ]] || { do_log "WARN ask ${1:0:8}: spool: hub refused: ask_closed ($shut)" >&2; return 3; }
  jq -c 'if .state == "queued" or (.state == "acked" and (.enqueued_at // "") != "") then . else {} end' <<<"$row"
}

# No queued row without an issue: 0 = BRIEF names the row's issue. The key it
# names; else SPAWN_Q_ROW_KEY (a work group's row) or the hub ROW's issue_key
# (a queued ask keeps its key); else one filed now, written into BRIEF as
# `Issue: <KEY>` + `Issue-Filed: at the enqueue`, which the placement links and
# never files again. One FATAL line and 1 when none can be filed. A placed row
# with no brief here passes only with a key on its row.
# Run it under spl_spawn_q_issue_locked. SPOOL_TEST=1 with no seam
# (SPAWN_Q_ISSUE_CMD) files nothing and lets the row pass, as li_hub_read.
spl_spawn_q_issue() {  # ROW BY PLACE BRIEF
  local out key topic no="FATAL ask not queued: no queued row without an issue (owner HUM-10, t1 2d3c710f msg 03e81620)"
  [[ -z "$4" ]] || ! li_key_from_brief "$4" >/dev/null || return 0
  key="$(spl_spawn_q_issue_row_key "$1")"
  if [[ -n "$key" ]]; then
    [[ -z "$4" ]] || (( ${SPL_SPAWN_Q_DRY:-0} )) || spl_spawn_q_issue_reuse "$1" "$4"
    return 0
  fi
  if [[ "${SPOOL_TEST:-}" == 1 && -z "${SPAWN_Q_ISSUE_CMD:-}" ]]; then return 0; fi
  [[ -n "$4" ]] || { do_log "$no: no brief ${3#*:}.md on this box to file one from: enqueue it on the box that has the brief" >&2; return 1; }
  if (( ${SPL_SPAWN_Q_DRY:-0} )); then
    do_log "DRY_RUN would file the issue of $3 (todo): $(spl_lane_issue_title "$4")" >&2; return 0
  fi
  [[ -w "$4" ]] || { do_log "$no: brief $4 is not writable, so the key of an issue filed for it would be lost" >&2; return 1; }
  out="$(spl_spawn_q_issue_file "$1" "$2" "$3" "$4")" || { do_log "$no, and none could be filed: $out" >&2; return 1; }
  IFS=$'\t' read -r key topic <<<"$out"
  { [[ -z "$(tail -c1 "$4")" ]] || printf '\n'
    printf 'Issue: %s\nIssue-Filed: at the enqueue%s\n' "$key" "${topic:+, topic $topic}"; } >>"$4" ||
    { do_log "$no: $key is filed but could not be written into $4: add the line 'Issue: $key' and enqueue again" >&2; return 1; }
  do_log "INFO $3 carries issue $key (todo), filed at the enqueue: Issue: $key in $4 (SPL-8780)" >&2
}

# The issue of ROW as its queue knows it: SPAWN_Q_ROW_KEY, else issue_key.
spl_spawn_q_issue_row_key() {  # ROW
  local k="${SPAWN_Q_ROW_KEY:-}"
  [[ -n "$k" ]] || k="$(jq -r '.issue_key // ""' <<<"$1" 2>/dev/null)"
  [[ ! "$k" =~ ^${LI_KEY_RE}$ ]] || printf '%s' "$k"
}

# ROW's key into a BRIEF that names none (an older copy of the brief, or one
# written again), with the Issue-Filed: line of the hub's copy when it has
# one. Callers: the enqueue, and the placer before it judges the row
# (spl_spawn_place_take), so the launch links that issue. Never fails.
spl_spawn_q_issue_reuse() {  # ROW BRIEF
  local key sha tmp mark=""
  spl_spawn_q_issue_load || return 0
  [[ -n "$2" ]] && ! li_key_from_brief "$2" >/dev/null || return 0
  key="$(spl_spawn_q_issue_row_key "$1")"; [[ -n "$key" ]] || return 0
  sha="$(jq -r '.brief_sha // ""' <<<"$1" 2>/dev/null)"
  if [[ "$sha" =~ ^[0-9a-f]{64}$ ]] && ! spl_spawn_brief_refused "$1" && tmp="$(mktemp -d)"; then  # SPL-9386
    ! spl_spawn_brief_fetch_one "$sha" "$tmp/b" >/dev/null || mark="$(grep -m1 '^Issue-Filed: at the enqueue' "$tmp/b")"
    rm -rf "$tmp"
  fi
  { [[ -z "$(tail -c1 "$2")" ]] || printf '\n'; printf 'Issue: %s\n%s' "$key" "${mark:+$mark$'\n'}"; } 2>/dev/null >>"$2" ||
    { do_log "WARN brief $2 takes no Issue: line: its row carries $key" >&2; return 0; }
  do_log "INFO brief $2 named no issue: its queued row's $key written into it (SPL-8780)" >&2
}

# File the issue of ROW, queued as PLACE from BRIEF by BY, as the desk user, as
# spawn-window.sh's sw_issue does at a placement -> "<key>\t<topic>" (no topic:
# it links the default discussion); or the reason on stdout and 1.
spl_spawn_q_issue_file() {  # ROW BY PLACE BRIEF
  local out rc=0 topic line key
  local -a where=() hop=()
  topic="$(spl_spawn_q_issue_topic "$1" "$4")"
  if [[ -n "${SPAWN_Q_ISSUE_CMD:-}" ]]; then
    out="$(AGENT_ID="${2%@*}" BRIEF="$4" LANE_ISSUE_PLACEMENT="$3" LANE_ISSUE_TOPIC="$topic" "$SPAWN_Q_ISSUE_CMD" 2>&1 </dev/null 9<&-)" || rc=$?
  else
    read -r -a where <<<"$(li_desk_where "$4")"  # env, workspace, desk box
    if li_desk_elsewhere "${where[@]}"; then echo "the desk of workspace ${where[1]} is on box ${where[2]}: enqueue it there, or put an existing 'Issue: <KEY>' line in the brief"; return 1; fi
    li_desk_hop hop "${where[@]}"
    out="$(timeout "${SPAWN_ISSUE_TIMEOUT:-120}" "${hop[@]}" env SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" AGENT_ID="${2%@*}" BRIEF="$4" \
      LANE_ISSUE_OP=enqueue LANE_ISSUE_PLACEMENT="$3" LANE_ISSUE_TOPIC="$topic" LANE_ISSUE_POST="${LANE_ISSUE_POST:-1}" LANE_ISSUE_KEY='' DRY_RUN=0 \
      bash "$PROJ_PATH/run" -a do_spl_lane_issue 2>&1 </dev/null 6>&- 9<&-)" || rc=$?
  fi
  # a key that was filed counts, whatever happened after it
  line="$(grep -m1 -E $'^issue-filed\t' <<<"$out")"
  IFS=$'\t' read -r _ key topic <<<"$line"
  if [[ "$key" =~ ^${LI_KEY_RE}$ ]]; then
    [[ "$topic" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || topic=""
    [[ "$topic" != "$(spl_spawn_q_issue_default_topic "$4")" ]] || topic=""
    printf '%s\t%s\n' "$key" "$topic"; return 0
  fi
  (( rc != 124 )) || { echo "do_spl_lane_issue timed out: look for a new issue of this title on the hub before you enqueue again"; return 1; }
  line="$(grep -E 'FATAL' <<<"$out" | grep -v 'failed at line' | tail -1 | cut -c1-400)"
  echo "${line:-do_spl_lane_issue exit $rc named no key}"; return 1
}

# The default discussion of the workspace BRIEF files in ("" when unknown).
spl_spawn_q_issue_default_topic() {  # BRIEF
  local -a where=()
  declare -F spl_lane_issue_default_topic >/dev/null || source "$PROJ_PATH/src/bash/run/spl-lane-issue.func.sh"
  read -r -a where <<<"$(li_desk_where "$1")"
  [[ -z "${where[1]:-}" ]] || TENANT_ID="${where[1]}" spl_lane_issue_default_topic
}

# The discussion a queued row's issue links: the one its brief names, else
# ASK_DISCUSSION or the ask's own, else the ask's topic when it is a hub topic.
spl_spawn_q_issue_topic() {  # ROW BRIEF
  li_discussion_named_in_brief "$2" && return 0
  if [[ -n "${ASK_DISCUSSION:-}" ]]; then printf '%s' "$ASK_DISCUSSION"; else spl_spawn_place_row_topic "$1"; fi
}

# A queued ROW declined or dropped before placement by BY for REASON
# (SPL-8780 R7 W1): the issue filed for it at the enqueue ends, diss, through
# do_spl_lane_issue LANE_ISSUE_OP=drop as the desk user, as
# spl_spawn_q_issue_file files it. Callers: do_spl_ask_close
# ASK_STATE=declined and a work group's decline (spl_spawn_group_tick); never
# a park (spl_park_decline), which a restore queues again. Only a row with a
# brief here (else the hub's copy) that says `Issue-Filed: at the enqueue`;
# the action ends the key only while it is todo. Never fails the decline: one
# WARN line. The test seam SPAWN_Q_ISSUE_DROP_CMD stands in for the action;
# under SPOOL_TEST=1 without it nothing is ended.
spl_spawn_q_issue_drop() {  # ROW BY REASON
  local place brief="" sha tmp="" out rc=0
  local -a where=() hop=()
  place="$(jq -r '.placement // ""' <<<"$1" 2>/dev/null)"
  [[ -n "$place" ]] || return 0
  spl_spawn_q_issue_load 2>/dev/null || return 0
  brief="$(spl_spawn_place_brief "${place#*:}")"
  if [[ -z "$brief" ]]; then
    sha="$(jq -r '.brief_sha // ""' <<<"$1")"
    [[ "$sha" =~ ^[0-9a-f]{64}$ ]] || return 0
    if spl_spawn_brief_refused "$1"; then  # SPL-9386
      do_log "WARN ask $(jq -r '.ask_id[0:8]' <<<"$1"): the issue filed for it at the enqueue, if any, is not ended here: its brief is kept off $ASKS_BOX: $REPLY" >&2
      return 0
    fi
    tmp="$(mktemp -d)" || return 0
    chmod 755 "$tmp"; brief="$tmp/${place#*:}.md"
    spl_spawn_brief_fetch_one "$sha" "$brief" >/dev/null && chmod 644 "$brief" || brief=""
  fi
  if [[ -n "$brief" ]] && li_filed_at_enqueue "$brief" && li_key_from_brief "$brief" >/dev/null; then
    if [[ -n "${SPAWN_Q_ISSUE_DROP_CMD:-}" ]]; then
      out="$(AGENT_ID="${2%@*}" BRIEF="$brief" LANE_ISSUE_PLACEMENT="$place" LANE_ISSUE_REASON="$3" "$SPAWN_Q_ISSUE_DROP_CMD" 2>&1 </dev/null)" || rc=$?
    elif [[ "${SPOOL_TEST:-}" != 1 ]]; then
      read -r -a where <<<"$(li_desk_where "$brief")"
      li_desk_hop hop "${where[@]}"
      out="$(timeout "${SPAWN_ISSUE_TIMEOUT:-120}" "${hop[@]}" env SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" AGENT_ID="${2%@*}" BRIEF="$brief" \
        LANE_ISSUE_OP=drop LANE_ISSUE_PLACEMENT="$place" LANE_ISSUE_REASON="$3" LANE_ISSUE_KEY='' DRY_RUN=0 \
        bash "$PROJ_PATH/run" -a do_spl_lane_issue 2>&1 </dev/null 6>&- 9<&-)" || rc=$?
    fi
    if (( rc )); then do_log "WARN $place: its enqueue-filed issue was not ended (diss): $(grep -E 'FATAL|WARN' <<<"$out" | tail -1 | cut -c1-300)" >&2
    else [[ -z "$out" ]] || do_log "INFO $place dropped: $(grep -E '^OK|OK ' <<<"$out" | tail -1 | cut -c1-300)" >&2; fi
  fi
  [[ -z "$tmp" ]] || rm -rf "$tmp"
  return 0
}
