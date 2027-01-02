#!/bin/bash
#------------------------------------------------------------------------------
# @description An archived discussion or issue leaves the spawn queue and its
# @description live lanes are closed; put back, its rows
# @description rejoin the BACK of their priority band (SPL-7085; owner HUM-10,
# @description t1 304a24f5, msg 0020748f: "once an issue is archvied ... it MUST
# @description be removed both from the queue and from the live status having
# @description lanes, and the resources it is occupying freed up, if
# @description un-archived, it would go at the back of the queue, based on it's
# @description prio"). Three passes, each a dry run unless DRY_RUN=0:
# @description PARK (the orch holder's box only, as the placer): a queued row
# @description whose topic is archived (the placer's read spl_spawn_topic_archived)
# @description or whose placement brief's `Issue:` key is archived on the hub
# @description (li_hub_read, its `archived` / `auto-closed` field) is declined
# @description with the placer's reason plus "parked (SPL-7085)", so the queue
# @description and Monitoring > Lanes drop it at once instead of at the head;
# @description its whole row goes to <asks dir>/.parked.jsonl (state parked)
# @description and its sender is told. do_spl_archived_followup carries no
# @description parked row (it waits for the un-archive instead).
# @description The placer's head check (spl_spawn_place_drop_archived, every
# @description tick) parks the same way, by topic or by Issue: key, so nothing
# @description is placed while archived between two runs of this action.
# @description Every journal write and its decline run under <asks dir>/.parked.lock
# @description (the placer and this action), one parked line per ask.
# @description RESTORE (same box): a parked row whose topic and key both read
# @description live again (a definite answer; a failed read restores nothing)
# @description is put again as a new ask (same sender, topic, discussion,
# @description summary) and enqueued with its placement, class and flag
# @description (urgent, or bypass with its owner message) through
# @description do_spl_spawn_enqueue: its time in line starts now, so it is
# @description the last of its priority band (the hub orders by priority,
# @description class, time in line). Its own dragged rank is not carried.
# @description The journal line turns restored and names the new ask. Its brief's issue done or diss (own or shared): not restored, the line turns finished with the key and state, its sender told once (SPL-10315).
# @description LANES (every box; ARCHIVED_PARK_ONLY=lanes runs this pass alone, on the 10 s
# @description tick archived-seats-tick-cron.sh): a live lane here whose open lane issue
# @description (<spool root>/<id>/lifetime/issue, no issue-end) is archived, by ONE hub
# @description read of this box (lane_op archived_issues; not known: one read per lane here, never on the tick), is
# @description CLOSED once the archive held spl_park_settle_sec, its work saved first (SPL-9613),
# @description unless that issue is done: a landing closed it and the epic's
# @description auto-close archived it, the lane waits for its ACCEPTED (SPL-7106);
# @description A role seat (001-003), a standing
# @description seat (spl_seat_standing, the one rule; not loaded: no lane is
# @description read) and a seat that answers a whole workspace
# @description (do_spl_archived_seats_free's rule) are skipped. One left open is named once per (id, key).
# @description A failed or too-old read parks, restores and names nothing (one WARN).
# @description An issue key is read in ITS workspace (SPL-7212): the brief's
# @description `Workspace:` line or the lane's lifetime/issue-tenant names it,
# @description read through its workspace map row (wr_row); a key with the
# @description fleet's own prefix (cnf env.hub.commit_issue_prefix) reads in
# @description the lease's. Any other key, or a workspace with no map row
# @description here, is a failed read: never read by its number in the lease's
# @description workspace (CSI-152 read as t1's archived 152 parked a live row).
# @param DRY_RUN (optional) - 1 (default) or 0
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param ARCHIVED_PARK_ONLY (optional) - lanes = the LANES pass only; default all three
# @param ARCHIVED_PARK_LOCK_WAIT (optional) - seconds to wait for the journal lock, default 30
# @param ARCHIVED_PARK_SETTLE_SEC (optional) - seconds an issue's archive holds before its lane is closed, default 30
# @param ARCHIVED_SEATS_CLOSE_CMD ARCHIVED_SEATS_SAVE_USER ARCHIVED_SEATS_STATE_DIR (optional) - as do_spl_archived_seats_free
# @param ARCHIVED_PARK_STATE_DIR (optional) - the lanes pass's named keys, default $XDG_STATE_HOME/csi-spl/archived-queue-park
# @param ARCHIVED_PARK_FROM (optional) - the blocker's sender, default the orch role seat (lease.conf LEASE_ORCH)
# @param ARCHIVED_PARK_SEND (optional, tests) - the sender script, default spool-send.sh
# @param ASKS_FLEET ASKS_ENV ASKS_TENANT ASKS_DESK_BOX ASKS_HUB_CMD (optional) - as do_spl_asks_open
# @param SPAWN_PLACE_ARCHIVED_CMD (optional, tests) - as do_spl_spawn_place: the topic archive read
# @param LI_HUB_STATUS_CMD (optional, tests) - as lane-issue.inc.sh: gets a key, prints do_spl_issue_status's answer
# @param ARCHIVED_PARK_FLEET_PREFIX ARCHIVED_PARK_FLEET_TENANT (optional) - the fleet's own issue prefix and workspace, default cnf env.hub.commit_issue_prefix / commit_issue_tenant
# @param SPOOL_WORKSPACE_REPOS_MAP (optional) - the workspace map, default <spool root>/workspace-repos.tsv
# @param LANE_PANES_CMD ARCHIVED_SEATS_DESKS_CMD (optional, tests) - as do_spl_archived_seats_free
# @example ./run -a do_spl_archived_queue_park
# @example DRY_RUN=0 ./run -a do_spl_archived_queue_park
# @example ARCHIVED_PARK_ONLY=lanes ./run -a do_spl_archived_queue_park
#------------------------------------------------------------------------------
do_spl_archived_queue_park() {
  local dry=1 rows holder rc=0
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  [[ "${ARCHIVED_PARK_ONLY:-lanes}" == lanes ]] || { do_log "FATAL ARCHIVED_PARK_ONLY must be lanes or empty, got $ARCHIVED_PARK_ONLY"; return 1; }
  spl_park_load || return 1
  spl_asks_init || return 1
  [[ "$LANE_MODE" == hub ]] || { do_log "INFO no fleet hub on this machine: nothing to park"; return 0; }
  [[ -z "${ARCHIVED_PARK_ONLY:-}" ]] || { spl_park_lanes "$dry"; return; }
  holder="$(spl_asks_holder)"
  if [[ -n "$holder" && "${holder##*@}" == "$ASKS_BOX" ]]; then
    if rows="$(spl_spawn_q_rows)"; then
      spl_park_idle_read "$rows"
      spl_park_rows "$holder" "$rows" "$dry" || rc=1
      spl_park_restore "$holder" "$dry" "$rows" || rc=1
    else
      do_log "WARN the hub did not answer the queue read: nothing parked or restored"
      rc=1
    fi
  else
    do_log "INFO the orch role is held on ${holder:-nobody}: its machine parks and restores the queue"
  fi
  spl_park_lanes "$dry" || rc=1
  return $rc
}

# The function files this action reads, each once.
spl_park_load() {
  local f lib="$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh"
  for f in spl-lane-map spl-asks-open spl-asks-tick spl-spawn-queue spl-spawn-place spl-spawn-enqueue spl-archived-seats-free; do
    # shellcheck source=/dev/null # a run file of this tree, named by the loop
    declare -F "do_${f//-/_}" >/dev/null || source "$PROJ_PATH/src/bash/run/$f.func.sh" || return 1
  done
  # shellcheck source=/dev/null # lane-issue.inc.sh, its path from PROJ_PATH
  declare -F li_hub_read >/dev/null || . "$lib" >&2 || return 1
}

# The journal of parked rows, one JSON object per line.
spl_park_journal() {
  printf '%s/.parked.jsonl' "$(spool_asks_dir)"
}

# Why ROW must leave the queue and its binding, "<why>\t<topic:T|issue:K>":
# rc 0 = archived (a definite answer on either binding), 1 = it stays (live,
# no binding), 2 = a read failed and nothing else archived it (one WARN; a
# doubt parks and restores nothing). Its topics are the placer's
# (spl_spawn_place_archive_topics, SPL-7213): the row's own, then the hub
# uuids on its brief's Topic:, Discussion: and Ask-Topic: lines (SPL-7234).
spl_park_why() {  # ROW
  local topic at rc doubt=0
  while IFS= read -r topic; do
    rc=0; at="$(spl_spawn_topic_archived "$topic")" || rc=$?
    case "$rc" in
      0) printf 'discussion archived: topic %s was archived at %s, so this row is not placed (SPL-4955); parked (SPL-7085): it rejoins the back of its priority band once the topic is put back\ttopic:%s' "$topic" "$at" "$topic"; return 0 ;;
      2|3) doubt=1; do_log "WARN ask $(jq -r '.ask_id[0:8]' <<<"$1"): the archive state of topic $topic could not be read: not parked" >&2 ;;
    esac
  done < <(spl_spawn_place_archive_topics "$1")
  rc=0; spl_park_issue_why "$1" || rc=$?
  (( rc == 1 && doubt )) && return 2
  return $rc
}

# The Issue: half of spl_park_why: rc 0 archived (prints why + bind), 1 live,
# gone or no key, 2 the hub read failed (one WARN).
spl_park_issue_why() {  # ROW
  local place brief="" key
  place="$(jq -r '.placement // ""' <<<"$1")"
  [[ -n "$place" ]] && brief="$(spl_spawn_place_brief "${place#*:}")"
  [[ -n "$brief" ]] || return 1
  # the placer calls this without spl_park_load: lane-issue.inc.sh loads here
  # shellcheck source=/dev/null # lane-issue.inc.sh, its path from PROJ_PATH
  declare -F li_key_from_brief >/dev/null || . "$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh" >&2 ||
    { do_log "WARN ask $(jq -r '.ask_id[0:8]' <<<"$1"): lane-issue.inc.sh could not be loaded, its issue state is unknown: not parked" >&2; return 2; }
  key="$(li_key_from_brief "$brief")" || return 1
  case "$(spl_park_key_state "$key" "$(wr_tenant_of_brief "$brief")")" in
    archived*|landed) printf 'issue archived: %s is archived on the hub, so this row is not placed; parked (SPL-7085): it rejoins the back of its priority band once the issue is put back\tissue:%s' "$key" "$key" ;;
    failed) do_log "WARN ask $(jq -r '.ask_id[0:8]' <<<"$1"): the hub state of its issue $key could not be read: not parked" >&2; return 2 ;;
    *) return 1 ;;
  esac
}

# The hub's state of issue KEY in its workspace (spl_park_key_ws; WORKSPACE as
# named by a brief or a lane): archived (then a tab and the archive's time, when
# the hub answers it), landed (archived with status done:
# a lane's landing closed it and its epic's auto-close archived the tree,
# SPL-7106), live, gone (not_found: deleted or never filed) or failed (no
# answer, one with no status line, or no workspace to read it in).
spl_park_key_state() {  # KEY [WORKSPACE]
  local out st at LI_WS_ROW="" LI_WS_TENANT=""
  spl_park_key_ws "$1" "${2:-}" || { echo failed; return 0; }
  out="$(li_hub_read "$1")"
  st="$(li_status_of "$1" <<<"$out")"
  if [[ -z "$st" ]]; then
    if grep -q 'not_found' <<<"$out"; then echo gone; else echo failed; fi
    return 0
  fi
  if at="$(awk -F'\t' -v k="$1" '$1 == "issue-status" && $2 == k && ($4 == "archived" || $4 == "auto-closed") { f = 1; a = $5 } END { print a; exit !f }' <<<"$out")"; then
    if [[ "$st" == "done" ]]; then echo landed; else printf 'archived%s\n' "${at:+$'\t'$at}"; fi
  else
    echo live
  fi
}

# Sets LI_WS_TENANT and LI_WS_ROW (the caller's locals, for li_hub_read) to
# KEY's workspace: WORKSPACE when one is named, else the fleet's own for a key
# of its prefix. The lease's workspace leaves both empty (the lease's read).
# rc 1, one WARN: another prefix with no workspace named, or a workspace with
# no valid map row here; the key is never read by its number in the lease's
# workspace (SPL-7212: CSI-152 answered as t1's 152, done and archived).
# shellcheck disable=SC2034 # LI_WS_ROW / LI_WS_TENANT: the caller's locals, read by li_hub_read
spl_park_key_ws() {  # KEY [WORKSPACE]
  local t="${2:-}" own pre lease rc=0
  IFS=$'\t' read -r own pre <<<"$(spl_park_fleet_ws)"
  lease="$(sed -n 's/^LEASE_TENANT=\([A-Za-z0-9_.-]*\)$/\1/p' "${SPOOL_ROOT:-/var/spool-hub}/dispatch/lease.conf" 2>/dev/null | tail -1)"
  lease="${lease:-$own}"
  [[ -z "$t" && -n "$pre" && "${1%%-*}" == "$pre" ]] && t="$own"
  if [[ -z "$t" ]]; then
    do_log "WARN issue $1: not the fleet's prefix (${pre:-unknown}) and no Workspace: names its workspace: its state is not read" >&2
    return 1
  fi
  [[ "$t" == "$lease" ]] && return 0
  LI_WS_ROW="$(wr_row "$t")" || rc=$?
  if (( rc != 0 )); then
    LI_WS_ROW=""
    do_log "WARN issue $1: its workspace $t has no valid row in $(wr_map) on this box: its state is not read" >&2
    return 1
  fi
  LI_WS_TENANT="$t"
}

# "<tenant>\t<prefix>" of the fleet's own issues: ARCHIVED_PARK_FLEET_TENANT /
# _PREFIX, else the cnf's env.hub.commit_issue_tenant / commit_issue_prefix.
spl_park_fleet_ws() {
  local f="$PROJ_PATH/../csi-spl-cnf/csi-spl/prd.env.json" t="${ARCHIVED_PARK_FLEET_TENANT:-}" p="${ARCHIVED_PARK_FLEET_PREFIX:-}"
  [[ -n "$t" ]] || t="$(jq -r '.env.hub.commit_issue_tenant // ""' "$f" 2>/dev/null)"
  [[ -n "$p" ]] || p="$(jq -r '.env.hub.commit_issue_prefix // ""' "$f" 2>/dev/null)"
  printf '%s\t%s\n' "$t" "$p"
}

# The workspace a parked journal LINE's brief names (its placement), or nothing.
spl_park_line_ws() {  # LINE
  local place brief
  place="$(jq -r '.placement // ""' <<<"$1")"
  [[ -n "$place" ]] && brief="$(spl_spawn_place_brief "${place#*:}")" && [[ -n "$brief" ]] || return 0
  wr_tenant_of_brief "$brief" || true
}

# SPL-10428: what every run finds unchanged, read at once: SPL_PARK_IDLE[<ask
# id>] for a queued row whose topics and issue all read live, and for a parked
# one whose own binding still reads archived. The two passes skip these. Only a
# definite answer counts: any other row (a change, a failed or missing answer,
# another workspace's issue) is read again alone, right before it is parked or
# restored, so nothing is done on this earlier read. Before, a run on the orch
# holder's box started a whole ./run per row, 24 of them, to find nothing new.
spl_park_idle_read() {  # ROWS
  local row id place bind brief key t j
  local -a parked=() ids=()
  local -A tops=() row_key=() state_of=() uniq=() gone=()
  declare -gA SPL_PARK_IDLE=()
  while IFS= read -r row; do
    spl_spawn_place_topics_r archive "$row"
    IFS=$'\x1f' read -r id place < <(jq -r '"\(.ask_id)\u001f\(.placement // "")"' <<<"$row")
    tops[$id]="${SPL_ROW_TOPICS[*]}" row_key[$id]="" brief=""
    [[ -z "$place" ]] || brief="$(spl_spawn_place_brief "${place#*:}")"
    [[ -n "$brief" ]] && key="$(li_key_from_brief "$brief")" && row_key[$id]="$(spl_park_lease_key "$key" "$brief")"
  done < <(jq -c '.[] | select(.state == "queued")' <<<"$1")
  j="$(spl_park_journal)"
  [[ ! -s "$j" ]] || while IFS=$'\x1f' read -r id bind place; do
    # parked and still in line (a crash between the two): both passes judge it
    [[ -z "${tops[$id]+x}" ]] || { unset "tops[$id]"; continue; }
    parked+=("$id") brief=""
    [[ "$bind" != topic:* ]] || { gone[$id]="${bind#topic:}"; continue; }
    [[ -z "$place" ]] || brief="$(spl_spawn_place_brief "${place#*:}")"
    gone[$id]="$(spl_park_lease_key "${bind#issue:}" "$brief")"
  done < <(jq -rs 'map(select(.state == "parked")) | unique_by(.ask_id) | .[] | "\(.ask_id)\u001f\(.bind)\u001f\(.placement // "")"' "$j")
  mapfile -t ids < <(printf '%s\n' "${tops[@]}" "${gone[@]}" | tr ' ' '\n' | grep -xE '[0-9a-f-]{8,36}')
  spl_spawn_topics_state archived "${ids[@]}"
  for t in "${!SPL_SPAWN_TOPICS_MEMO[@]}"; do state_of[$t]="${SPL_SPAWN_TOPICS_MEMO[$t]%%$'\t'*}"; done
  for key in "${row_key[@]}" "${gone[@]}"; do [[ "$key" != *-* || "$key" == *-*-* ]] || uniq[$key]=1; done
  spl_park_keys_read "${!uniq[@]}"
  for id in "${!tops[@]}"; do
    for t in ${tops[$id]} ${row_key[$id]}; do [[ "${state_of[$t]:-}" == 1 ]] || continue 2; done
    SPL_PARK_IDLE[$id]=1
  done
  for id in "${parked[@]}"; do [[ "${state_of[${gone[$id]:-other}]:-}" != 0 ]] || SPL_PARK_IDLE[$id]=1; done
}

# KEY when its state is read in the lease's workspace, "other" (never answered here) else.
spl_park_lease_key() {  # KEY BRIEF
  local LI_WS_ROW="" LI_WS_TENANT=""
  if spl_park_key_ws "$1" "$(wr_tenant_of_brief "$2")" 2>/dev/null && [[ -z "$LI_WS_ROW" ]]; then printf '%s' "$1"; else printf other; fi
}

# state_of[KEY] = 0 archived, 1 live (spl_park_idle_read's map) of every KEY, in one
# li_hub_read (ISSUE_STATUS_MORE). A key with no status line sets nothing.
spl_park_keys_read() {  # KEY...
  (( $# > 0 )) || return 0
  local first="$1" k a; shift
  while IFS=$'\t' read -r k a; do state_of[$k]="$a"; done < <(ISSUE_STATUS_MORE="$*" LI_HUB_TIMEOUT="${LI_HUB_TIMEOUT:-60}" li_hub_read "$first" |
    awk -F'\t' '$1 == "issue-status" && $3 ~ /^[a-z_]+$/ { print $2 "\t" (($4 == "archived" || $4 == "auto-closed") ? 0 : 1) }')
}

# PARK: each queued row of an archived topic or issue is declined and journaled.
spl_park_rows() {  # HOLDER ROWS DRY
  local id row res why bind id8 n=0 rc=0
  while IFS=$'\t' read -r id row; do
    [[ -z "${SPL_PARK_IDLE[$id]+x}" ]] || continue
    res="$(spl_park_why "$row")" || continue
    why="${res%$'\t'*}" bind="${res##*$'\t'}" id8="$(jq -r '.ask_id[0:8]' <<<"$row")"
    if (( $3 )); then do_log "WOULD park ask $id8 ($bind): $why"; n=$((n + 1)); continue; fi
    if spl_park_one "$1" "$row" "$why" "$bind"; then n=$((n + 1)); else rc=1; fi
  done < <(jq -r '.[] | select(.state == "queued") | "\(.ask_id)\t\(tojson)"' <<<"$2")
  do_log "OK $n queued row(s) $( (( $3 )) && echo 'to park (dry run)' || echo parked)"
  return $rc
}

# One park, under the journal lock (spl_park_locked): the journal line first
# (a crash after it leaves the row in line, its line parked: the next run
# declines it again, nothing is lost), then the decline, then the sender.
spl_park_one() {  # HOLDER ROW WHY BIND
  local id8 rc=0
  id8="$(jq -r '.ask_id[0:8]' <<<"$2")"
  spl_park_locked spl_park_decline "$1" "$2" "$3" "$4" || rc=$?
  case "$rc" in
    0) ;;
    4) do_log "INFO ask $id8 was parked by the placer meanwhile"; return 0 ;;
    *) do_log "WARN ask $id8: not parked, the next run tries again"; return 1 ;;
  esac
  spl_spawn_q_reply "$2" "$1" "parked, out of the queue: $3" || do_log "WARN ask $id8 is parked but its sender was not told"
  do_log "PARKED ask $id8 ($4)"
}

# CMD ARGS under <asks dir>/.parked.lock (ARCHIVED_PARK_LOCK_WAIT s; rc 1 when
# not taken): the placer and this action write the journal and decline only
# under it.
spl_park_locked() {  # CMD ARGS...
  local lock
  lock="$(spool_asks_dir)/.parked.lock"
  (
    flock -w "${ARCHIVED_PARK_LOCK_WAIT:-30}" 7 || { do_log "WARN the journal lock $lock was not free: nothing parked or turned" >&2; exit 1; }
    "$@"
  ) 7>>"$lock"
}

# Under the lock: the journal line (none added when ROW already has a parked
# one), then the decline. rc 0 parked, 4 the row was closed by another parker
# (its line stands), 1 no journal line or a failed decline (the line this call
# added turns failed; one already there stays parked, the row still in line).
spl_park_decline() {  # HOLDER ROW WHY BIND
  local id added=0 rc=0
  id="$(jq -r '.ask_id' <<<"$2")"
  if ! spl_park_has "$id"; then
    spl_park_journal_add "$2" "$3" "$4" || { do_log "WARN ask ${id:0:8}: the journal $(spl_park_journal) takes no line" >&2; return 1; }
    added=1
  fi
  spl_spawn_q_op decline "$id" "$1" "$3" >/dev/null || rc=$?
  (( rc == 0 )) && return 0
  (( rc == 3 && ! added )) && return 4
  (( added )) && spl_park_set "$id" failed ""
  do_log "WARN ask ${id:0:8}: the decline failed" >&2
  return 1
}

# 0 when ASK_ID has a parked line in the journal.
spl_park_has() {  # ASK_ID
  local j
  j="$(spl_park_journal)"
  [[ -s "$j" ]] && jq -e --arg i "$1" 'select(.ask_id == $i and .state == "parked")' "$j" >/dev/null 2>&1
}

# One parked line for ROW in the journal, with its class and flag (urgent, or
# bypass and its owner message), so a restore queues it as it was.
spl_park_journal_add() {  # ROW WHY BIND
  local j
  j="$(spl_park_journal)"
  jq -c --arg w "$2" --arg b "$3" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{ask_id, from, kind: (.kind // "task"), role: (.role // "orch"), topic: (.topic // ""), discussion: (.discussion // ""),
      summary: (.summary // ""), placement: (.placement // ""), class: (.class // ""), flag: (.flag // ""), flag_msg: (.flag_msg // ""),
      priority: (.priority // null), bind: $b, why: $w, parked_at: $at, state: "parked"}' <<<"$1" >>"$j" || return 1
  chmod g+w "$j" 2>/dev/null || true
}

# Sets the state (and the new ask) of ASK_ID's parked lines in the journal;
# KEY and ITS STATE (an end by a finished issue) are written too when given.
# Called under the journal lock.
spl_park_set() {  # ASK_ID STATE NEW_ASK [KEY ITS_STATE]
  local j tmp
  j="$(spl_park_journal)"
  tmp="$(mktemp "$j.XXXXXX")" || return 1
  chmod g+rw "$tmp" 2>/dev/null || true
  jq -c --arg i "$1" --arg s "$2" --arg n "$3" --arg k "${4:-}" --arg ks "${5:-}" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    'if .ask_id == $i and .state == "parked" then .state = $s | .new_ask = $n | .changed_at = $at
       | if $k != "" then .issue = $k | .issue_state = $ks else . end else . end' "$j" >"$tmp" &&
    mv "$tmp" "$j" || { rm -f "$tmp"; return 1; }
}

# 0 when every binding of a journal LINE reads live again, each a definite
# answer: its own binding, then both again through spl_park_why (a row parked
# by its topic may also name an archived key). A failed read on either keeps
# it parked.
spl_park_live_again() {  # LINE
  local bind rc=0 res
  bind="$(jq -r '.bind' <<<"$1")"
  case "$bind" in
    topic:*) spl_spawn_topic_archived "${bind#topic:}" >/dev/null || rc=$?
      (( rc == 0 || rc == 1 )) || do_log "WARN ask $(jq -r '.ask_id[0:8]' <<<"$1"): the archive state of ${bind} could not be read: stays parked" >&2
      (( rc == 1 )) || return 1 ;;
    issue:*) res="$(spl_park_key_state "${bind#issue:}" "$(spl_park_line_ws "$1")")"
      [[ "$res" == failed ]] && do_log "WARN ask $(jq -r '.ask_id[0:8]' <<<"$1"): the hub state of ${bind} could not be read: stays parked" >&2
      [[ "$res" == live ]] || return 1 ;;
    *) return 1 ;;
  esac
  rc=0; res="$(spl_park_why "$1")" || rc=$?
  case "$rc" in
    1) return 0 ;;
    0) do_log "INFO ask $(jq -r '.ask_id[0:8]' <<<"$1"): ${bind} is back, but ${res##*$'\t'} is still archived: stays parked" ;;
    *) do_log "INFO ask $(jq -r '.ask_id[0:8]' <<<"$1"): ${bind} is back, but its other binding could not be read: stays parked" ;;
  esac
  return 1
}

# RESTORE: each parked row that reads live again joins the back of its band.
# One per ask (the oldest line); a row whose old ask is still queued (a crash
# between journal and decline) is in line already: its line turns in_line.
spl_park_restore() {  # HOLDER DRY ROWS
  local j line id fin frc n=0 rc=0
  j="$(spl_park_journal)"
  [[ -s "$j" ]] || return 0
  while IFS=$'\t' read -r id line; do
    [[ -z "${SPL_PARK_IDLE[$id]+x}" ]] || continue
    ! spl_park_refused "$id" "$line" || { do_log "INFO ask ${id:0:8}: its restore was refused, the hub knows no discussion of it: stays parked, tried again within the hour or once its brief changes"; continue; }
    spl_park_live_again "$line" || continue
    if jq -e --arg i "$id" '.[] | select(.ask_id == $i and .state == "queued")' <<<"${3:-[]}" >/dev/null 2>&1; then
      (( $2 )) || spl_park_locked spl_park_set "$id" in_line "$id" || rc=1
      do_log "INFO ask ${id:0:8} is live again and still in line: nothing to restore"; continue
    fi
    frc=0; fin="$(spl_park_issue_finished "$line")" || frc=$?
    case "$frc" in
      0) spl_park_end "$1" "$line" "$fin" "$2" || rc=1; continue ;;
      2) continue ;;
    esac
    if (( $2 )); then do_log "WOULD restore ask ${id:0:8} ($(jq -r .bind <<<"$line")) at the back of its band"; n=$((n + 1)); continue; fi
    if ! spl_park_requeue "$1" "$line"; then rc=1; elif [[ -z "${SPAWN_ENQUEUE_PARKED:-}" ]]; then n=$((n + 1)); fi
  done < <(jq -rs 'map(select(.state == "parked")) | unique_by(.ask_id) | .[] | "\(.ask_id)\t\(tojson)"' "$j")
  do_log "OK $n parked row(s) $( (( $2 )) && echo 'to restore (dry run)' || echo restored)"
  return $rc
}

# 0 while the restore of journal LINE, refused as the hub knows no discussion of it,
# need not run again: its mark is under 60 min old and newer than its brief
# (SPL-10428: 2 such rows cost a whole enqueue each, every 5 min since 12-04).
spl_park_refused() {  # ASK_ID LINE
  local m brief age place
  m="$(spl_park_journal).refused.$1"
  [[ -f "$m" ]] && age=$(( $(date +%s) - $(stat -c %Y "$m" 2>/dev/null || echo 0) )) && (( age >= 0 && age < 3600 )) || return 1
  place="$(jq -r '.placement // ""' <<<"$2")"
  brief="$(spl_spawn_place_brief "${place#*:}")"
  [[ -n "$brief" && "$m" -nt "$brief" ]]
}

# "<key>\t<state>\t<own|shared>" when a journal LINE's brief names an issue
# that is done or diss on the hub (rc 0): its job is finished, own issue or
# shared (SPL-10315). rc 1: no brief, no key, an open or a gone issue; rc 2: the
# state could not be read (one WARN), the row stays parked.
# shellcheck disable=SC2034 # LI_WS_ROW / LI_WS_TENANT: set by spl_park_key_ws, read by li_hub_read
spl_park_issue_finished() {  # LINE
  local place brief key out="" st="" role=own LI_WS_ROW="" LI_WS_TENANT=""
  place="$(jq -r '.placement // ""' <<<"$1")"
  [[ -n "$place" ]] && brief="$(spl_spawn_place_brief "${place#*:}")" && [[ -n "$brief" ]] || return 1
  key="$(li_key_from_brief "$brief")" || return 1
  grep -qiE '^[-*_ >]*Issue[- ]Role[*_ ]*:[*_` ]*shared([^A-Za-z]|$)' "$brief" && role=shared
  spl_park_key_ws "$key" "$(wr_tenant_of_brief "$brief")" && out="$(li_hub_read "$key")" && st="$(li_status_of "$key" <<<"$out")"
  [[ -n "$st" ]] || ! grep -q 'not_found' <<<"$out" || return 1
  [[ -n "$st" ]] ||
    { do_log "WARN ask $(jq -r '.ask_id[0:8]' <<<"$1"): the status of its issue $key could not be read: stays parked" >&2; return 2; }
  case "$st" in done|diss) ;; *) return 1 ;; esac
  printf '%s\t%s\t%s\n' "$key" "$st" "$role"
}

# Under the lock: ASK_ID's parked line ends as finished with its issue (rc 4:
# another run turned it meanwhile, nothing to tell).
spl_park_finish() {  # ASK_ID KEY STATE
  spl_park_has "$1" || return 4
  spl_park_set "$1" finished "" "$2" "$3"
}

# A parked row whose issue is finished (FIN, spl_park_issue_finished) is not
# restored: its journal line ends, its sender is told once, one INFO line.
spl_park_end() {  # HOLDER LINE FIN DRY
  local id key st role rc=0
  id="$(jq -r '.ask_id' <<<"$2")"
  IFS=$'\t' read -r key st role <<<"$3"
  if (( $4 )); then do_log "WOULD end ask ${id:0:8}: its $role issue $key is $st on the hub, it is not restored"; return 0; fi
  spl_park_locked spl_park_finish "$id" "$key" "$st" || rc=$?
  (( rc != 4 )) || return 0
  (( rc == 0 )) || { do_log "WARN ask ${id:0:8}: its issue $key is $st, but its journal line did not turn: the next run tries again"; return 1; }
  spl_spawn_q_reply "$2" "$1" "not put back in the queue: its issue $key is $st on the hub, so its job is finished (SPL-10315)" ||
    do_log "WARN ask ${id:0:8} ended, but its sender was not told"
  do_log "INFO ask ${id:0:8} ended, not restored: its $role issue $key is $st on the hub (SPL-10315)"
}

# The new ask id of a restored row: v4-shaped from sha256(old id + parked_at),
# so a retry after a failed enqueue reuses the same ask.
spl_park_new_id() {  # ASK_ID PARKED_AT
  local h
  h="$(printf 'spl-park-restore:%s:%s' "$1" "$2" | sha256sum | cut -c1-32)"
  printf '%s-%s-4%s-8%s-%s' "${h:0:8}" "${h:8:4}" "${h:13:3}" "${h:17:3}" "${h:20:12}"
}

# One restore: the ask put again, then enqueued (its time in line is now). A
# new ask the hub parked (its discussion is archived, SPL-9351) ends the line
# as restored too: the hub holds it and the unarchive queues it, so a next run
# must not enqueue it again. SPAWN_ENQUEUE_PARKED tells the caller.
spl_park_requeue() {  # HOLDER LINE
  local id new disc out flag log at="$EPOCHSECONDS" rc=0
  id="$(jq -r '.ask_id' <<<"$2")"
  new="$(spl_park_new_id "$id" "$(jq -r '.parked_at' <<<"$2")")"
  disc="$(jq -r '.discussion // ""' <<<"$2")"
  if ! out="$(spl_asks_hub put --fleet "$LANE_FLEET" --id "$new" --kind "$(jq -r '.kind' <<<"$2")" --role "$(jq -r '.role' <<<"$2")" \
    --from "$(jq -r '.from' <<<"$2")" --topic "$(jq -r '.topic' <<<"$2")" ${disc:+--discussion "$disc"} \
    --summary "$(jq -r '.summary' <<<"$2")" 2>&1)"; then
    do_log "WARN ask ${id:0:8}: the hub did not take its restore ${new:0:8}: $(tail -1 <<<"$out" | cut -c1-200); stays parked"
    return 1
  fi
  flag="$(jq -r '.flag // ""' <<<"$2")"
  # its flag as it was; the brief's header was checked at its first enqueue; a
  # paused topic holds it (the placer) instead of leaving an open orphan ask
  log="$(mktemp)" || return 1
  ASK_ID="$new" SPAWN_CLASS="$(jq -r '.class' <<<"$2")" SPAWN_PLACE="$(jq -r '.placement' <<<"$2")" ASK_BY="$1" \
    SPAWN_URGENT="$([[ "$flag" == urgent ]] && echo 1 || echo 0)" SPAWN_BYPASS="$([[ "$flag" == bypass ]] && jq -r '.flag_msg // ""' <<<"$2")" \
    ASK_DISCUSSION='' SPAWN_HEADER_CHECK=off SPAWN_ALLOW_PAUSED_HOLD=1 do_spl_spawn_enqueue >"$log" 2>&1 || rc=$?
  cat "$log"; rm -f "$(spl_park_journal).refused.$id"
  ! { (( rc )) && grep -q 'not queued: no live discussion: no hub discussion' "$log"; } || touch -d "@$at" "$(spl_park_journal).refused.$id"  # a brief changed since then is newer
  rm -f "$log"
  if (( rc )); then
    do_log "WARN ask ${id:0:8}: its restore ${new:0:8} was not queued; stays parked, a later run tries again"
    return 1
  fi
  spl_park_locked spl_park_set "$id" restored "$new" || do_log "WARN ask ${id:0:8}: restored as ${new:0:8}, but the journal line did not turn"
  if [[ -n "${SPAWN_ENQUEUE_PARKED:-}" ]]; then
    do_log "PARKED ask ${id:0:8}, not back in the queue: its restore ${new:0:8} is held by the hub: $SPAWN_ENQUEUE_PARKED. The unarchive queues it"
    return 0
  fi
  do_log "RESTORED ask ${id:0:8} as ${new:0:8} at the back of its priority band"
}

# "<key>\t<spl_park_key_state's answer>" of lane ID's open lane issue, read in
# the lane's workspace (lifetime/issue-tenant); rc 1: it has no open one.
spl_park_lane_issue() {  # ROOT ID
  local d="$1/$2/lifetime" key ws=""
  [[ -s "$d/issue" && ! -e "$d/issue-end" ]] || return 1
  key="$(head -1 "$d/issue")"
  [[ -s "$d/issue-tenant" ]] && ws="$(cut -f1 "$d/issue-tenant" | sed -n 1p)"
  printf '%s\t%s\n' "$key" "$(spl_park_key_state "$key" "$ws")"
}

# The one wait (s) an issue's archive holds before its lane is closed (SPL-9613;
# the owner's 30 s). The pass runs on the 10 s tick: at most one tick more.
spl_park_settle_sec() {
  local s="${ARCHIVED_PARK_SETTLE_SEC:-30}"
  [[ "$s" =~ ^(0|[1-9][0-9]{0,4})$ ]] || { do_log "FATAL ARCHIVED_PARK_SETTLE_SEC must be 0..99999 seconds, got $s" >&2; return 1; }
  echo "$s"
}

# "<id>\t<key>\t<state>\t<at>", states as spl_park_key_state's, of the lanes of IDS
# (lines): the archived ones by the hub's one answer. A hub or CLI that does not
# know that read: one read per lane, not on the tick. rc 1: the read failed.
spl_park_lane_rows() {  # ROOT IDS
  local json id row
  json="$(spl_lane_hub --fleet "$LANE_FLEET" --archived-issues --box "$LANE_BOX" 2>&1)"
  if jq -e '.lanes | type == "array"' >/dev/null 2>&1 <<<"$json"; then
    jq -r --arg ids "$2" '($ids | split("\n")) as $here | .lanes[] | select(.agent_id | IN($here[]))
      | [.agent_id, .issue_key, (if .issue_status == "done" then "landed" else "archived" end), .issue_archived_at // ""] | @tsv' <<<"$json"
    return
  fi
  if [[ "$json" != *"flag provided but not defined: -archived-issues"* && "$json" != *"lane_op must be "* ]]; then
    do_log "WARN the hub did not answer the archived-issues read of $LANE_BOX: no lane closed. $(head -c 300 <<<"$json")" >&2; return 1
  fi
  do_log "INFO the hub or the spool CLI here does not know the archived-issues read: the 5-minute job reads each lane's issue" >&2
  [[ -z "${ARCHIVED_PARK_ONLY:-}" ]] || return 0
  while IFS= read -r id; do
    [[ -n "$id" ]] && row="$(spl_park_lane_issue "$1" "$id")" && printf '%s\t%s\n' "$id" "$row"
  done <<<"$2"
  return 0
}

# LANES, one pass at a time on a box: the tick and the 5-minute job hold
# different locks, and must not close the same lane at once.
spl_park_lanes() {  # DRY
  local dir
  # shellcheck source=/dev/null # the one standing-seat rule (SPL-5577), as spl_gc_standing loads it
  declare -F spl_seat_standing >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-lane-rotate.func.sh"
  declare -F spl_seat_standing >/dev/null || { do_log "WARN the standing-seat rule could not be loaded: no lane is read"; return 1; }
  dir="$(spool_asks_dir)" && [[ -n "$dir" ]] || { do_log "WARN no asks dir for the lanes lock: no lane is read"; return 1; }
  (
    flock -n 6 || { do_log "INFO another lanes pass runs on $LANE_BOX: this one closes nothing"; exit 0; }
    spl_park_lanes_pass "$1"
  ) 6>>"$dir/.lanes.$LANE_BOX.lock"
}

# The live lanes here whose open lane issue is archived are closed, once
# the archive has held; one that cannot be closed is named in one blocker.
spl_park_lanes_pass() {  # DRY
  local root="${SPOOL_ROOT:-/var/spool-hub}" live id ids rows key state at why settle named=""
  settle="$(spl_park_settle_sec)" || return 1
  live="$(spl_lane_live_here)"
  [[ "$live" != null ]] || { do_log "INFO no tmux server to read on $LANE_BOX: no lane closed"; return 0; }
  ids="$(jq -r '.[]' <<<"$live" | while IFS= read -r id; do spl_is_role_seat "$id" || echo "$id"; done)"
  rows="$(spl_park_lane_rows "$root" "$ids")" || return 1
  while IFS=$'\t' read -r id key state at; do
    [[ -n "$id" && ! -e "$root/$id/lifetime/issue-end" ]] || continue
    case "$state" in
      archived) ;;
      landed) do_log "INFO $id: its issue $key is done and archived by its landing, it waits for its ACCEPTED: not closed"; continue ;;
      failed) do_log "WARN $id: the hub state of its issue $key could not be read: not closed"; continue ;;
      *) continue ;;
    esac
    if spl_archived_seat_workspace_wide "$(spl_archived_seat_desks "$id")" || SPOOL_ROOT="$root" spl_seat_standing "$id" >/dev/null; then
      do_log "INFO $id: its issue $key is archived, but it answers a whole workspace or is a standing seat: never closed for it"; continue
    fi
    why="$(spl_park_lane_close "$root" "$id" "$key" "$at" "$settle" "$1")" || named+="$id"$'\t'"$key"$'\t'"$why"$'\n'
  done <<<"$rows"
  [[ -n "$named" ]] || { do_log "OK no live lane here is left open on an archived issue"; return 0; }
  spl_park_lanes_send "$(sort -u <<<"$named" | grep .)" "$1"
}

# One lane of issue KEY, archived AT, saved and closed as an archived topic's
# lane, with no onhold. Under SETTLE s it waits (rc 0); rc 1 + why: stays open.
# The save takes up to 300 s, so the issue is read again right before the close:
# another key or stamp, put back, ended or unread = not closed (rc 0). Stamps
# are compared in seconds: the list answers whole ones, the issue read fractions.
spl_park_lane_close() {  # ROOT ID KEY AT SETTLE DRY
  local at_s work key state at
  # date -d "" is today 00:00, so an empty stamp is asked first
  if [[ -z "$4" ]] || ! at_s="$(date -d "$4" +%s 2>/dev/null)"; then echo "the hub gives no time of the archive"; return 1; fi
  if (( $(date +%s) - at_s < $5 )); then
    do_log "INFO $2: its issue $3 was archived at $4, under $5 s ago: a later run closes it" >&2; return 0
  fi
  key="$(head -1 "$1/$2/lifetime/issue" 2>/dev/null)"
  [[ "$key" == "$3" ]] || { echo "the hub's lane row names $3, its own lifetime/issue names ${key:-no issue}"; return 1; }
  work="$(spl_archived_seat_work "$1" "$2")"
  [[ "$work" != save* ]] || work="$(spl_archived_seat_save "$1" "$2" "$3" "${work#save$'\t'}" "$6" 6>&-)"
  [[ "$work" == free ]] || { echo "${work#keep$'\t'}"; return 1; }
  if (( $6 )); then do_log "WOULD close $2 (issue $3, archived $4): tmux-close-window.sh --agent $2 --retire" >&2; return 0; fi
  IFS=$'\t' read -r key state at <<<"$(spl_park_lane_issue "$1" "$2")"
  if [[ "$key $state" != "$3 archived" || -z "$at" || "$(date -d "$at" +%s 2>/dev/null)" != "$at_s" ]]; then
    do_log "INFO $2: its issue $3 no longer reads archived at $4 right before the close: not closed, a later run decides" >&2; return 0
  fi
  spl_archived_seat_close "$1" "$2" >&2 6>&- || { echo "tmux-close-window.sh --agent $2 --retire failed"; return 1; }
  do_log "CLOSED $2 (issue $3, archived $4)" >&2
}

# One blocker naming the lanes of ROWS (id, key, why) not named before (state file).
spl_park_lanes_send() {  # ROWS DRY
  local dir f keys new body send
  dir="${ARCHIVED_PARK_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/archived-queue-park}"
  f="$dir/named.$LANE_BOX.keys"
  keys="$(cut -f1,2 <<<"$1" | sort -u)"
  new="$(comm -23 <(printf '%s\n' "$keys") <(sort -u "$f" 2>/dev/null))"
  [[ -n "$new" ]] || { do_log "INFO the lanes left open on archived issues were all named before: none sent"; return 0; }
  # shellcheck disable=SC2016 # the backticks are markdown
  body="$(printf '**BLOCKER** archived issue, lanes live on %s (SPL-7085): their issue is archived, but the code could not close them. Save the work named, then close each (`tmux-close-window.sh --agent <id> --retire` on %s) or leave it.\n\n' "$LANE_BOX" "$LANE_BOX"
    awk -F'\t' 'NR == FNR { n[$1 FS $2] = 1; next } ($1 FS $2) in n { printf "- %s, issue %s: %s\n", $1, $2, $3 }' <(printf '%s\n' "$new") <(printf '%s\n' "$1")
    printf '\nRule: csi-spl-doc/specs/041-spool-topic-archive-delete/archive-releases-work.md; action do_spl_archived_queue_park.\n')"
  if (( $2 )); then do_log "WOULD send the orchestrator this blocker:"$'\n'"$body"; return 0; fi
  send="${ARCHIVED_PARK_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  if SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" bash "$send" --from "${ARCHIVED_PARK_FROM:-$(spl_role_seat 1)}" --to orchestrator \
      --kind blocker --task archived-issue-lanes --body "$body" >/dev/null 2>&1 6>&- 8>&- 9>&-; then
    mkdir -p "$dir" && { printf '%s\n' "$keys"; cat "$f" 2>/dev/null || true; } | sort -u >"$f.tmp" && mv "$f.tmp" "$f"
    do_log "SENT the orchestrator one blocker: $(grep -c . <<<"$new") lane(s) on an archived issue"
  else
    do_log "WARN the blocker to the orchestrator was not sent; the next run tries again"
  fi
}
