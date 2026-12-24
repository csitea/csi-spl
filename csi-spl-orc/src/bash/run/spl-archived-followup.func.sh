#!/bin/bash
#------------------------------------------------------------------------------
# @description Declined rows only since SPL-5284: issues follow their discussion at
# @description archive time in the hub (spec 041 archive-releases-work.md, section
# @description "An issue follows its discussion"), so this run drops every issue line
# @description it reads and carries on only the queue rows the placer declined
# @description because of the archive (holder c-002, R7 c-574 W2: the owner asked for
# @description that carry-over, msg 51465f86). ARCHIVED_FOLLOWUP_ISSUES=1 brings the
# @description old issue move back, for a hand run or a test.
# @description What an archived discussion left undone goes on in a new
# @description discussion, by code (SPL-4955; owner HUM-10, msg 51465f86: "if
# @description there is somethign else to be done to create an additional
# @description discussion to complete the tasks on the archived discussion if
# @description there were any"). One read-only operator-scope query lists, for
# @description each topic archived since this box's first run (forward-only:
# @description the older archives are left alone):
# @description   an unfinished issue: linked to the topic, status eval, todo, wip,
# @description     blocked or onhold, not archived, not level 1 (epic, feature),
# @description     no `answer` label, not a standing seat's or a reviewer seat's own
# @description     issue, and every other discussion it links is archived too.
# @description     Never for the workspace's default discussion
# @description   a queue row the placer declined because of the archive in the
# @description     last hour (do_spl_spawn_place), bound by its discussion or by
# @description     its topic, in full or as 8 hex or dispatch-<topic8>
# @description     and not parked (SPL-7085: a parked row waits for the put-back
# @description     of its topic, do_spl_archived_queue_park, and goes on nowhere else)
# @description Each such topic gets ONE new discussion in its channel, as the
# @description dispatch lease holder's id, naming the archived topic and listing
# @description what was left; each issue is linked to it, then unlinked from the
# @description archived one, so a re-run finds nothing more. <state dir>/journal.tsv
# @description keeps the new discussion of a topic, so a crash between the post
# @description and the links never posts twice; a row declined after that post is
# @description added to that discussion once (rows.seen). A post that fails is
# @description named in ONE blocker to the orchestrator, and retried next run.
# @description A FINAL blocker (a priority copy refused for good, a move refused
# @description not_found) whose send fails is kept in <state dir>/blocker.pending
# @description (tenant, topic, tag, base64 body), and each run sends it first until
# @description it goes, then its key joins failed.keys (SPL-5849: the copy or issue
# @description had already left every other file, so its only record was lost). Any
# @description other blocker is not kept: its topic is read again next run, and that
# @description run builds its blocker afresh.
# @description The new discussion takes the archived one's stored priority, when it
# @description has one (SPL-5147: its re-homed queue rows keep their place). The hub
# @description copies it (do_spl_topic_inherit_priority); a failed copy is a WARN, a
# @description failed run and ONE blocker, the issues still move, and the copy is kept
# @description in <state dir>/inherit.pending and tried again every run until it takes;
# @description a final refusal (not archived, not live, not its follow-up) is dropped
# @description from it after its blocker (R7 c-714 W2). A `not_found` is retried (the
# @description hub may not have stored the follow-up yet) on at most
# @description ARCHIVED_FOLLOWUP_PRIORITY_RUNS later runs, counted in the row's 4th
# @description column (a 3-column row counts 0): past that bound it is a final refusal,
# @description one `refused for good` WARN and ONE blocker naming the hub's answer
# @description (SPL-5818: one copy failed the cron every 5 minutes for 6 days). A
# @description rollback past SPL-5818 strips column 4 from inherit.pending first: the
# @description older reader takes it as part of the follow-up's id.
# @description A deleted issue is not work left (SPL-5244). A move the hub refuses
# @description `not_found (no such issue)` is final: ONE blocker under the key
# @description move:<ref> in failed.keys, and later runs skip that issue. A follow-up
# @description that is itself archived and followed up is not a target: the issues go
# @description to the last discussion of the chain journal.tsv keeps (no hub read),
# @description which takes no priority again (its own hop did).
# @description Test workspaces are skipped.
# @description What counts as archived is the hub's own rule (store.TopicArchived,
# @description the source_not_archived check of the priority copy): a row of the
# @description topic carries archived_at, and the hub stamps only a topic's opening
# @description card (not_a_card for any other message) or a whole channel. An
# @description archive is followed up only once it has held ARCHIVED_FOLLOWUP_SETTLE_MIN
# @description minutes: a person who archives and puts the topic back at once has no
# @description follow-up (SPL-5259: csi-rel 637bfd01 was archived at 11:25:18Z, its
# @description follow-up posted at 11:25:39Z, the card restored at 11:25:41Z). A topic
# @description put back is read live again on the next run, so nothing is posted.
# @description One box acts for a topic: the holder's, when the hub's roster has the
# @description holder's id on it in that workspace, else the first box by name that
# @description has. The desk may be under another user's state root of that box, 0700
# @description (measured 2026-11-07 on one box: t1 under the box user's, two others
# @description only under the agent user's): the box finds the user whose root holds
# @description the live seat (a non-empty pinned, not a stub) and runs the post, the
# @description reply and the links as that user.
# @description With no such box, or no desk on the box the roster names under any
# @description user, the holder's machine or that box names it in ONE blocker and
# @description posts nothing (a desk is seated with the workspace's root key).
# @description A channel the box map holds (channel-rules.tsv: no-auto-post, also a
# @description workspace's * row, or a sole seat that is not the holder here, or a map
# @description that cannot be read, or a malformed column 7): no post, no reply, no
# @description link change, ONE blocker that lists what was left, with its own key, so
# @description an earlier blocker of the topic does not swallow it (SPL-4955; nothing
# @description posts on its own there). A map that is missing or cannot be read is
# @description an ALARM in the log and in the blocker (SPL-5146). A topic already
# @description followed up has a blocker that names its follow-up.
# @description Dry run unless DRY_RUN=0: the plan, nothing posted or linked.
# @param ENV (optional) - dev or prd, default lease.conf LEASE_ENV
# @param DRY_RUN (optional) - 1 (default) or 0
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param ARCHIVED_FOLLOWUP_SETTLE_MIN (optional) - minutes an archive holds before it is followed up, default 10 (0..1440)
# @param ARCHIVED_FOLLOWUP_ISSUES (optional) - 0 (default): declined rows only; 1: the issues move too (before SPL-5284)
# @param ARCHIVED_FOLLOWUP_STATE_DIR (optional) - since, journal.tsv, rows.seen, failed.keys, inherit.pending, blocker.pending; default <spool root>/dispatch/archived-followup
# @param ARCHIVED_FOLLOWUP_ROWS_FILE (optional, tests) - read the rows from this file, not the hub DB
# @param ARCHIVED_FOLLOWUP_POST_CMD (optional, tests) - replaces do_spl_desk_post: TENANT_ID, DESK_AGENT, DESK_CHANNEL, DESK_ORIGIN, DESK_BODY_FILE in its env, prints its JSON line
# @param ARCHIVED_FOLLOWUP_REPLY_CMD (optional, tests) - replaces do_spl_desk_reply: TENANT_ID, DESK_AGENT, DESK_TASK, DESK_TO, DESK_BODY_FILE in its env
# @param ARCHIVED_FOLLOWUP_LINK_CMD (optional, tests) - replaces do_spl_issue_link: TENANT_ID, DESK_AGENT, ISSUE_REF, ISSUE_DISCUSSION, MODE in its env
# @param ARCHIVED_FOLLOWUP_SEND (optional, tests) - the sender script, default spool-send.sh
# @param ARCHIVED_FOLLOWUP_PRIORITY_CMD (optional, tests) - replaces do_spl_topic_inherit_priority: TENANT_ID, DESK_AGENT, PRIORITY_FROM, PRIORITY_TO in its env
# @param ARCHIVED_FOLLOWUP_PRIORITY_RUNS (optional) - later runs a pending copy the hub answers not_found is tried on before it is refused for good, default 12 (an hour of the 5-minute cron; 1..9999)
# @param ARCHIVED_FOLLOWUP_PRIORITY_WAIT (optional, tests) - seconds between tries while the hub has not stored the new discussion, default 3
# @param SPL_DESK_AS_CMD (optional, tests) - replaces `sudo -n -u`, as in spl_desk_moved_to
# @example ./run -a do_spl_archived_followup
# @example DRY_RUN=0 ./run -a do_spl_archived_followup
#------------------------------------------------------------------------------
do_spl_archived_followup() {
  local dry=1 dir since tmp key rc=0 tenant topic
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  spl_lease_init ro || return 1
  spl_lease_conf
  export ENV="${ENV:-${LEASE_ENV:-}}"
  dir="${ARCHIVED_FOLLOWUP_STATE_DIR:-$LEASE_DIR/archived-followup}"
  if [[ ! -s "$dir/since" ]]; then
    ((dry)) && { do_log "INFO DRY_RUN first run on this box: it would start from now, nothing older is followed up"; return 0; }
    mkdir -p "$dir" && date -u +%Y-%m-%dT%H:%M:%SZ >"$dir/since" || { do_log "FATAL cannot write $dir/since"; return 1; }
    do_log "OK first run on this box: archives from $(cat "$dir/since") on are followed up, nothing older"
    return 0
  fi
  since="$(cat "$dir/since")"
  # No leading zero: bash would read 02640 as octal 1440, psql as decimal 2640.
  [[ "${ARCHIVED_FOLLOWUP_SETTLE_MIN:-10}" =~ ^(0|[1-9][0-9]{0,3})$ ]] && (( ${ARCHIVED_FOLLOWUP_SETTLE_MIN:-10} <= 1440 )) ||
    { do_log "FATAL ARCHIVED_FOLLOWUP_SETTLE_MIN must be 0..1440 minutes, got ${ARCHIVED_FOLLOWUP_SETTLE_MIN:-}"; return 1; }
  [[ "${ARCHIVED_FOLLOWUP_PRIORITY_RUNS:-12}" =~ ^[1-9][0-9]{0,3}$ ]] ||
    { do_log "FATAL ARCHIVED_FOLLOWUP_PRIORITY_RUNS must be 1..9999 runs, got ${ARCHIVED_FOLLOWUP_PRIORITY_RUNS:-}"; return 1; }
  LH=""; spl_lease_read || true
  AFU_AGENT="$(spl_lease_holder_id)"
  [[ -n "$AFU_AGENT" && "$AFU_AGENT" != none ]] || { do_log "INFO nobody holds the dispatch lease: nothing followed up"; return 0; }
  AFU_BOX="${LEASE_MACHINE:-$(spl_desk_box_default)}"
  AFU_HOLDER_BOX="$AFU_BOX"
  [[ "$LH" == *@* ]] && AFU_HOLDER_BOX="${LH##*@}"
  spl_afu_pending "$dir" "$dry" || rc=1
  tmp="$(mktemp -d)" || return 1
  if ! spl_afu_rows "$tmp/rows" "$since"; then
    rm -rf "$tmp"
    spl_lease_remote && { do_log "WARN this box could not read the archived topics; the holder's box $AFU_HOLDER_BOX reports its own"; return 0; }
    return 1
  fi
  AFU_DONE=" "
  while IFS=$'\t' read -r tenant topic; do
    [[ -n "$topic" ]] || continue
    spl_test_workspace "$tenant" && continue
    spl_afu_topic "$tmp" "$tenant" "$topic" "$dir" "$dry" || rc=1
  done < <(cut -f2,3 "$tmp/rows" | sort -u)
  key="$(cut -f2,3 "$tmp/rows" | sort -u | grep -c .)"
  do_log "OK $key archived topic(s) read since $since"
  rm -rf "$tmp"
  return "$rc"
}

# spl_afu_topic TMP TENANT TOPIC DIR DRY: one archived topic's new discussion
# and its issues' move. An issue moved for another topic this run is left out.
spl_afu_topic() {
  local tmp="$1" tenant="$2" topic="$3" dir="$4" dry="$5" new ref rc=0 line seated poster why hops
  awk -F'\t' -v t="$tenant" -v k="$topic" '$2 == t && $3 == k' "$tmp/rows" >"$tmp/one"
  : >"$tmp/keep"
  while IFS= read -r line; do
    ref="$(cut -f6 <<<"$line")"
    if [[ "$line" == issue$'\t'* && "$AFU_DONE" == *" $tenant:$ref "* ]]; then continue; fi
    if [[ "$line" == issue$'\t'* ]] && grep -qxF "$tenant"$'\t'"$topic"$'\t'"move:$ref" "$dir/failed.keys" 2>/dev/null; then continue; fi
    if [[ "$line" == row$'\t'* ]] && grep -qxF "$tenant"$'\t'"$topic"$'\t'"$ref" "$dir/rows.seen" 2>/dev/null; then continue; fi
    printf '%s\n' "$line" >>"$tmp/keep"
  done <"$tmp/one"
  [[ -s "$tmp/keep" ]] || return 0
  seated="$(cut -f9 "$tmp/keep" | sed -n 1p)"
  poster="$(spl_afu_poster_box "$seated")"
  if [[ "$poster" != "$AFU_BOX" ]]; then
    do_log "INFO $tenant topic $topic: box $poster follows it up (roster of $AFU_AGENT in $tenant: ${seated:-no box})"
    return 0
  fi
  IFS=$'\t' read -r hops new < <(spl_afu_chain "$tenant" "$topic" "$dir")
  if why="$(spl_afu_channel_held "$tenant" "$(cut -f4 "$tmp/keep" | sed -n 1p)")"; then
    if ((dry)); then do_log "WOULD name $tenant topic $topic in a blocker, no post: $why"; return 0; fi
    spl_afu_blocker "$tenant" "$topic" "$dir" "$why" "$(spl_afu_held_body "$tenant" "$topic" "$new" "$why" "$tmp/keep")"
    return 0
  fi
  if ! spl_afu_desk_seated "$tenant"; then
    why="no desk for $AFU_AGENT on $AFU_BOX in $tenant under any user of this box, a stub with no pinned key is none (roster: ${seated:-no box}): do_spl_desk_up seats one with the workspace's root key"
    if ((dry)); then do_log "WOULD name $tenant topic $topic in a blocker: $why"; return 0; fi
    spl_afu_blocker "$tenant" "$topic" "$dir" "$why"
    return 0
  fi
  if ((dry)); then
    do_log "WOULD follow up $tenant topic $topic from $AFU_BOX${AFU_DESK_USER:+ as $AFU_DESK_USER} in ${new:-a new discussion}:"$'\n'"$(cut -f1,6-8 "$tmp/keep")"
    return 0
  fi
  if [[ -z "$new" ]]; then
    new="$(spl_afu_post "$tmp" "$tenant" "$topic")" || { spl_afu_blocker "$tenant" "$topic" "$dir" "$new"; return 1; }
    printf '%s\t%s\t%s\n' "$tenant" "$topic" "$new" >>"$dir/journal.tsv" || do_log "WARN journal not written: $topic -> $new"
    do_log "OK $tenant topic $topic: its work left goes on in $new"
    spl_afu_rows_seen "$tmp/keep" "$dir"
  elif grep -q $'^row\t' "$tmp/keep"; then
    spl_afu_late_rows "$tmp" "$tenant" "$topic" "$new" "$dir" || rc=1
  fi
  if (( ${hops:-0} <= 1 )) && ! spl_afu_inherit "$tenant" "$topic" "$new"; then
    rc=1
    spl_afu_inherit_failed "$tenant" "$topic" "$new" "$dir"
  fi
  while IFS= read -r line; do
    ref="$(cut -f6 <<<"$line")"
    AFU_DONE+="$tenant:$ref "
    if spl_afu_link "$tenant" "$ref" "$new" link && spl_afu_link "$tenant" "$ref" "$topic" unlink; then
      do_log "OK $ref moved from $topic to $new"
    elif [[ "$AFU_LINK_OUT" == *"not_found (no such issue)"* ]]; then
      spl_afu_move_final "$tenant" "$topic" "$ref" "$new" "$dir"; rc=1
    else
      do_log "WARN $ref was not moved to $new: the next run tries again"; rc=1
    fi
  done < <(grep $'^issue\t' "$tmp/keep")
  return "$rc"
}

# spl_afu_inherit TENANT TOPIC NEW: NEW takes TOPIC's stored priority. A desk post
# reaches the hub through its sidecar, so a NEW the hub does not have yet is tried
# again, a few seconds; any other refusal is final for this run. AFU_INHERIT_OUT:
# the hub's last answer.
spl_afu_inherit() {
  local try out
  AFU_INHERIT_OUT=""
  for try in 1 2 3 4 5; do
    if [[ -n "${ARCHIVED_FOLLOWUP_PRIORITY_CMD:-}" ]]; then
      out="$(TENANT_ID="$1" DESK_AGENT="$AFU_AGENT" PRIORITY_FROM="$2" PRIORITY_TO="$3" $ARCHIVED_FOLLOWUP_PRIORITY_CMD 2>&1)"
    else
      out="$(spl_afu_run do_spl_topic_inherit_priority TENANT_ID="$1" DESK_AGENT="$AFU_AGENT" DESK_BOX="$AFU_BOX" PRIORITY_FROM="$2" PRIORITY_TO="$3" 2>&1)"
    fi && return 0
    [[ "$out" == *not_found* && $try -lt 5 ]] || break
    sleep "${ARCHIVED_FOLLOWUP_PRIORITY_WAIT:-3}"
  done
  AFU_INHERIT_OUT="$out"
  do_log "WARN $1 topic $2: $3 did not take its priority: $(spl_afu_why)"
  return 1
}

# spl_afu_why: the hub's answer in one line, not the trailer ./run adds to a failed
# action ("ERROR Action failed", "FATAL Command ... failed at line"): the first
# FATAL above it (spl_desk_issue_run's, with the spool error), else its last line.
spl_afu_why() {
  local body why
  body="$(grep -vE "^(ERROR Action failed with status|FATAL Command '[^']*' failed at line)" <<<"${AFU_INHERIT_OUT:-}")"
  why="$(grep -m1 'FATAL ' <<<"$body")" || why="$(grep . <<<"$body" | tail -1)"
  cut -c1-200 <<<"${why:-${AFU_INHERIT_OUT:-no answer}}" | tail -1
}

# spl_afu_final_refusal [TRIES]: 0 when the hub's last answer will not change on a
# retry. TRIES: the later runs a pending copy got not_found on; past
# ARCHIVED_FOLLOWUP_PRIORITY_RUNS a not_found is final too.
spl_afu_final_refusal() {
  [[ "${AFU_INHERIT_OUT:-}" =~ (source_not_archived|target_not_live|not_followup|bad_issue) ]] && return 0
  [[ -n "${1:-}" && "${AFU_INHERIT_OUT:-}" == *not_found* ]] && (( $1 >= ${ARCHIVED_FOLLOWUP_PRIORITY_RUNS:-12} ))
}

# spl_afu_inherit_failed TENANT TOPIC NEW DIR: the issues move anyway and the next
# run finds no row of TOPIC, so the copy is journalled in inherit.pending (unless
# final) and named in ONE blocker.
spl_afu_inherit_failed() {
  local why next="the next run tries again" keep=""
  why="$(spl_afu_why)"
  if spl_afu_final_refusal; then next="the hub refused it for good, nothing tries again" keep=keep
  elif ! awk -F'\t' -v k="$1"$'\t'"$2"$'\t'"$3" '$1 FS $2 FS $3 == k { f = 1 } END { exit !f }' "$4/inherit.pending" 2>/dev/null; then
    printf '%s\t%s\t%s\n' "$1" "$2" "$3" >>"$4/inherit.pending" || do_log "WARN inherit.pending not written: $2 -> $3"
  fi
  spl_afu_blocker "$1" "$2" "$4" "$why" "**BLOCKER** archived discussion /t/$2 ($1): its follow-up /t/$3 did not take its priority: $why. The issues moved there; $next. Action do_spl_archived_followup (SPL-5147)." inherit $keep
}

# spl_afu_pending DIR DRY: first the final blockers of blocker.pending are sent
# again (spl_afu_blocker_pending); then each copy of inherit.pending is tried again;
# one that takes, or is refused for good (a not_found past its bound included),
# leaves the file. Column 4 counts the later runs that got not_found; a 3-column row
# reads 0.
spl_afu_pending() {
  local dir="$1" dry="$2" tenant topic new tries rc=0
  spl_afu_blocker_pending "$dir" "$dry" || rc=1
  [[ -s "$dir/inherit.pending" ]] || return "$rc"
  : >"$dir/inherit.pending.next" || return 1
  while IFS=$'\t' read -r tenant topic new tries; do
    [[ -n "$new" ]] || continue
    [[ "${tries:-}" =~ ^[0-9]{1,9}$ ]] || tries=0
    if ((dry)); then
      do_log "WOULD try again: $tenant follow-up $new takes the priority of $topic"
      printf '%s\t%s\t%s\t%s\n' "$tenant" "$topic" "$new" "$tries" >>"$dir/inherit.pending.next"; continue
    fi
    if ! spl_afu_desk_seated "$tenant"; then
      do_log "WARN $tenant follow-up $new: no desk for $AFU_AGENT on $AFU_BOX, its priority copy waits"
    elif spl_afu_inherit "$tenant" "$topic" "$new"; then
      do_log "OK $tenant topic $topic: its follow-up $new took its priority on a later run"; continue
    else
      [[ "$AFU_INHERIT_OUT" == *not_found* ]] && tries=$((tries + 1))
      if spl_afu_final_refusal; then do_log "WARN $tenant follow-up $new: refused for good, no more tries"; continue
      elif spl_afu_final_refusal "$tries"; then spl_afu_pending_final "$tenant" "$topic" "$new" "$dir" "$tries" || rc=1; continue; fi
    fi
    rc=1
    printf '%s\t%s\t%s\t%s\n' "$tenant" "$topic" "$new" "$tries" >>"$dir/inherit.pending.next"
  done <"$dir/inherit.pending"
  mv "$dir/inherit.pending.next" "$dir/inherit.pending" || return 1
  return "$rc"
}

# spl_afu_pending_final TENANT TOPIC NEW DIR TRIES: a pending copy the hub answered
# not_found past its bound leaves the file with one WARN and ONE blocker naming the
# hub's answer. The other final answers keep their WARN only (as before SPL-5818).
spl_afu_pending_final() {
  local why
  why="$(spl_afu_why)"
  do_log "WARN $1 follow-up $3: refused for good, no more tries: $why"
  spl_afu_blocker "$1" "$2" "$4" "$why" "**BLOCKER** archived discussion /t/$2 ($1): its follow-up /t/$3 never took its priority: $why, after $5 later run(s) of not_found (bound ARCHIVED_FOLLOWUP_PRIORITY_RUNS=${ARCHIVED_FOLLOWUP_PRIORITY_RUNS:-12}). The hub refused it for good, nothing tries again. Action do_spl_archived_followup (SPL-5818)." inherit-final keep
}

# spl_afu_poster_box SEATED -> the one box that acts for a topic. SEATED: the
# boxes of the hub's roster with the holder's id in the workspace, sorted, so
# every box reads the same answer. None: the holder's, which names it.
spl_afu_poster_box() {
  if [[ -z "$1" || ",$1," == *",$AFU_HOLDER_BOX,"* ]]; then printf '%s' "$AFU_HOLDER_BOX"
  else printf '%s' "${1%%,*}"; fi
}

# spl_afu_channel_held TENANT CHANNEL: 0 and why, when nothing posts on its own in
# that channel (the box map, channel-rules.inc.sh). 1 = free. Fails closed.
spl_afu_channel_held() {
  local rc seat fault
  declare -F cr_no_auto_post >/dev/null ||
    source "$PROJ_PATH/src/bash/features/spawn-agents/lib/channel-rules.inc.sh" ||
    { echo "the channel rules lib cannot be read"; return 0; }
  rc=0; cr_no_auto_post "$1" "$2" || rc=$?
  (( rc == 0 )) && { echo "the box map holds #$2 of $1 from automatic posts"; return 0; }
  if (( rc == 2 )); then
    fault="$(cr_map_fault)"
    if [[ -n "$fault" ]]; then echo "ALARM this box's channel rules map, $(cr_map), is $fault, so #$2 of $1 reads as held"
    else echo "this box cannot tell the rule of #$2 of $1 from its channel rules map, $(cr_map)"; fi
    return 0
  fi
  rc=0; seat="$(cr_sole_seat "$1" "$2" 2>/dev/null)" || rc=$?
  (( rc == 2 )) && { echo "cannot tell the sole seat of #$2 of $1"; return 0; }
  (( rc == 0 )) && [[ "$seat" != "$AFU_AGENT@$AFU_BOX" ]] && { echo "#$2 of $1 has a sole seat, $seat"; return 0; }
  return 1
}

# spl_afu_held_body TENANT TOPIC NEW WHY ROWS: the blocker of a held topic. NEW:
# the follow-up it already has, which gets nothing more.
spl_afu_held_body() {
  local head="left work, and no follow-up is posted"
  [[ -z "$3" ]] || head="already has its follow-up, /t/$3, and what it left since is not added there"
  printf '%s' "**BLOCKER** archived discussion /t/$2 ($1) $head: $4. Nothing was posted or linked, and this is not repeated. What was left, for a person or the channel's seat to carry: $(spl_afu_left "$5"). Action do_spl_archived_followup (SPL-4955)."
}

# spl_afu_left ROWS: what a topic left, on one line, at most 20 items.
spl_afu_left() {
  awk -F'\t' 'NR <= 20 { printf "%s%s (%s): %s", (NR > 1 ? "; " : ""), $6, $7, substr($8, 1, 120) } END { if (NR > 20) printf "; and %d more", NR - 20 }' "$1"
}

# spl_afu_desk_seated TENANT: 0 when a user of this box has the holder's desk
# there, in every root of spl_desk_roots. A seat with no pinned key is a stub
# (SPL-4699), the hub refuses it: bad_sig, so it is no desk. AFU_DESK_USER: that
# user when it is not this one; a root the caller cannot enter is read as in
# spl_desk_moved_to.
spl_afu_desk_seated() {
  local me l u d
  local -a as=() roots=() live=()
  AFU_DESK_USER=""
  me="$(id -un)"
  [[ -n "${SPL_STATE_DIR:-}" ]] || do_spl_desk_cnf >/dev/null 2>&1
  read -r -a as <<<"${SPL_DESK_AS_CMD:-sudo -n -u}"
  mapfile -t roots < <(spl_desk_roots)
  for l in "${roots[@]}"; do
    u="${l%%$'\t'*}" d="${l#*$'\t'}/desk/$1/$AFU_BOX"
    live=(test -s "$d/pinned" -a -d "$d/spool/$AFU_AGENT")
    if [[ "$u" == "$me" ]]; then
      "${live[@]}" && return 0
    elif "${live[@]}" 2>/dev/null || "${as[@]}" "$u" "${live[@]}" </dev/null 2>/dev/null; then
      AFU_DESK_USER="$u"; return 0
    fi
  done
  return 1
}

# spl_afu_run ACTION VAR=value...: a desk action, as the user who has the desk.
spl_afu_run() {
  local action="$1" k
  shift
  if [[ -z "${AFU_DESK_USER:-}" ]]; then
    ( cd "$PROJ_PATH" && env "$@" DRY_RUN=0 timeout 120 ./run -a "$action" </dev/null )
    return
  fi
  local -a as=() pass=(HOME="$(getent passwd "$AFU_DESK_USER" 2>/dev/null | cut -d: -f6)" PATH="$PATH" ENV="$ENV")
  read -r -a as <<<"${SPL_DESK_AS_CMD:-sudo -n -u}"
  for k in SPOOL_ROOT SPOOL_TEST SPOOL_BOX_ENV SPL_PRIVATE_CNF; do
    [[ -n "${!k:-}" ]] && pass+=("$k=${!k}")
  done
  "${as[@]}" "$AFU_DESK_USER" -- env "${pass[@]}" "$@" DRY_RUN=0 bash -c 'cd "$1" && exec timeout 120 ./run -a "$2"' _ "$PROJ_PATH" "$action" </dev/null
}

# spl_afu_rows_seen ROWS DIR: its queue rows are listed in the new discussion.
spl_afu_rows_seen() {
  awk -F'\t' -v OFS='\t' '$1 == "row" { print $2, $3, $6 }' "$1" >>"$2/rows.seen" || do_log "WARN rows.seen not written"
}

# spl_afu_late_rows TMP TENANT TOPIC NEW DIR: rows declined after the follow-up
# was posted are added to it, once. A reply names a human: the archived topic's
# last. With none the row stays with the note its sender and the holder had.
spl_afu_late_rows() {
  local tmp="$1" tenant="$2" topic="$3" new="$4" dir="$5" human
  human="$(cut -f10 "$tmp/keep" | sed -n 1p)"
  if [[ -z "$human" ]]; then
    do_log "WARN $tenant topic $topic has no human to answer: its late row reaches only its sender and the holder"
    spl_afu_rows_seen "$tmp/keep" "$dir"
    return 0
  fi
  { printf 'From archived discussion /t/%s.\n' "$topic"; spl_afu_body_rows "$tmp/keep"; } >"$tmp/reply.md"
  if [[ -n "${ARCHIVED_FOLLOWUP_REPLY_CMD:-}" ]]; then
    TENANT_ID="$tenant" DESK_AGENT="$AFU_AGENT" DESK_TASK="$new" DESK_TO="$human" DESK_BODY_FILE="$tmp/reply.md" $ARCHIVED_FOLLOWUP_REPLY_CMD >/dev/null 2>&1
  else
    spl_afu_run do_spl_desk_reply TENANT_ID="$tenant" DESK_AGENT="$AFU_AGENT" DESK_BOX="$AFU_BOX" DESK_TASK="$new" DESK_TO="$human" DESK_BODY="$(cat "$tmp/reply.md")" DESK_KIND=note >/dev/null 2>&1
  fi || { do_log "WARN $tenant topic $topic: its late row was not added to $new: the next run tries again"; return 1; }
  spl_afu_rows_seen "$tmp/keep" "$dir"
  do_log "OK $tenant topic $topic: its late row is added to $new"
}

# spl_afu_post TMP TENANT TOPIC -> the new discussion's id. Posts in the
# archived topic's channel, that topic its DESK_ORIGIN (SPL-9433), so it starts at
# its priority; spl_afu_inherit still copies it when it did not. Prints why on failure.
spl_afu_post() {
  local tmp="$1" tenant="$2" topic="$3" channel out new
  channel="$(cut -f4 "$tmp/keep" | sed -n 1p)"
  [[ -n "$channel" ]] || { echo "the topic has no channel"; return 1; }
  spl_afu_body "$tmp/keep" "$topic" >"$tmp/body.md"
  if [[ -n "${ARCHIVED_FOLLOWUP_POST_CMD:-}" ]]; then
    out="$(TENANT_ID="$tenant" DESK_AGENT="$AFU_AGENT" DESK_CHANNEL="$channel" DESK_ORIGIN="$topic" DESK_BODY_FILE="$tmp/body.md" $ARCHIVED_FOLLOWUP_POST_CMD 2>&1)"
  else
    out="$(spl_afu_run do_spl_desk_post TENANT_ID="$tenant" DESK_AGENT="$AFU_AGENT" DESK_BOX="$AFU_BOX" DESK_CHANNEL="$channel" DESK_ORIGIN="$topic" DESK_BODY="$(cat "$tmp/body.md")" DESK_KIND=note 2>&1)"
  fi
  new="$(grep -E '^\{' <<<"$out" | tail -1 | jq -r '.send.task_id // empty' 2>/dev/null)"
  [[ "$new" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || { tail -1 <<<"$out" | cut -c1-200; return 1; }
  printf '%s' "$new"
}

# spl_afu_body ROWS TOPIC: the new discussion's text, at most 40 lines of work.
# Its title (owner HUM-10, 2026-12-03): leftover from "<the archived discussion's title>",
# that title being column 11, the opening of its first message as the WUI shows it.
spl_afu_body() {
  local title; title="$(cut -f11 "$1" | sed -n 1p)"
  printf '## leftover from "%s"\n\n' "${title:-an archived discussion}"
  printf 'Discussion /t/%s was archived at %s with work not finished. It goes on here.\n' "$2" "$(cut -f5 "$1" | sed -n 1p)"
  if grep -q $'^issue\t' "$1"; then
    printf '\n**Issues moved here**\n\n'
    awk -F'\t' '$1 == "issue" && ++n <= 40 { printf "- %s (%s): %s\n", $6, $7, $8 } END { if (n > 40) printf "- and %d more\n", n - 40 }' "$1"
  fi
  spl_afu_body_rows "$1"
}

spl_afu_body_rows() {
  if grep -q $'^row\t' "$1"; then
    printf '\n**Queued work that was not placed**\n\n'
    awk -F'\t' '$1 == "row" && ++n <= 40 { printf "- ask %s: %s\n", $6, $8 } END { if (n > 40) printf "- and %d more\n", n - 40 }' "$1"
  fi
}

# spl_afu_link TENANT REF DISCUSSION MODE: the hub's issue link or unlink.
# AFU_LINK_OUT: the hub's answer.
spl_afu_link() {
  if [[ -n "${ARCHIVED_FOLLOWUP_LINK_CMD:-}" ]]; then
    AFU_LINK_OUT="$(TENANT_ID="$1" DESK_AGENT="$AFU_AGENT" ISSUE_REF="$2" ISSUE_DISCUSSION="$3" MODE="$4" $ARCHIVED_FOLLOWUP_LINK_CMD 2>&1)"
    return
  fi
  AFU_LINK_OUT="$(spl_afu_run do_spl_issue_link TENANT_ID="$1" DESK_AGENT="$AFU_AGENT" DESK_BOX="$AFU_BOX" ISSUE_REF="$2" ISSUE_DISCUSSION="$3" MODE="$4" 2>&1)"
}

# spl_afu_move_final TENANT TOPIC REF NEW DIR: the hub has no such issue (deleted or
# archived since the read), so no run will move it: ONE blocker, key move:REF, which
# the next run reads to skip it (SPL-5244).
spl_afu_move_final() {
  local why
  why="$(AFU_INHERIT_OUT="$AFU_LINK_OUT" spl_afu_why)"
  do_log "WARN $3 was not moved to $4, refused for good: $why; nothing tries again"
  spl_afu_blocker "$1" "$2" "$5" "$why" "**BLOCKER** archived discussion /t/$2 ($1): $3 could not be moved to its follow-up /t/$4: $why. The hub has no such issue (deleted or archived since), so nothing tries again. Action do_spl_archived_followup (SPL-5244)." "move:$3" keep
}

# spl_afu_chain TENANT TOPIC DIR -> "<hops>\t<follow-up>" from journal.tsv: TOPIC's
# follow-up, and while that one was archived and followed up too, its follow-up
# (SPL-5244). 0 and empty: none yet. A cycle or 20 hops ends the walk.
spl_afu_chain() {
  awk -F'\t' -v t="$1" -v k="$2" '$1 == t { m[$2] = $3 }
    END { c = k; seen[c] = 1
      for (h = 0; h < 20 && (c in m) && !(m[c] in seen); h++) { c = m[c]; seen[c] = 1 }
      printf "%d\t%s\n", h, (h ? c : "") }' "$3/journal.tsv" 2>/dev/null || printf '0\t\n'
}

# spl_afu_blocker TENANT TOPIC DIR WHY [BODY [TAG [keep]]]: ONE blocker to the
# orchestrator per topic (failed.keys), so a topic that keeps failing does not repeat
# every run. A BODY has its own key, TAG (default held: it lists what was left;
# inherit: a priority copy that failed). 1 when the send fails. keep: a final
# blocker, the only record left: a failed send keeps it in blocker.pending, which
# each run sends first (SPL-5849). Without keep the next run that reads the topic
# builds the blocker again; a non-final copy's blocker is not (its copy is retried).
spl_afu_blocker() {
  local k="$1"$'\t'"$2" tag=- body
  [[ -z "${5:-}" ]] || { tag="${6:-held}"; k+=$'\t'"$tag"; }
  if [[ "$tag" == inherit* || "$tag" == move:* ]]; then :
  elif [[ -n "${5:-}" ]]; then do_log "WARN $1 topic $2: held, nothing posted or linked: $4"
  else do_log "WARN $1 topic $2: no follow-up discussion: $4"; fi
  grep -qxF "$k" "$3/failed.keys" 2>/dev/null && return 0
  body="${5:-**BLOCKER** archived discussion /t/$2 ($1) left work, and its follow-up discussion could not be posted as $AFU_AGENT: $4. The next run tries again; action do_spl_archived_followup (SPL-4955).}"
  spl_afu_blocker_send "$3" "$k" "$body" && return 0
  if [[ "${7:-}" != keep ]]; then
    [[ "$tag" == inherit ]] && do_log "WARN the blocker to the orchestrator was not sent: its copy waits in inherit.pending, the blocker is not sent again" ||
      do_log "WARN the blocker to the orchestrator was not sent; the next run reads the topic again and tries again"
  elif spl_afu_blocker_keep "$3" "$1" "$2" "$tag" "$body"; then
    do_log "WARN the blocker to the orchestrator was not sent: it waits in blocker.pending, and each run sends it first until it goes"
  fi
  return 1
}

# spl_afu_blocker_send DIR KEY BODY: the blocker to the orchestrator; once it is
# sent, KEY joins failed.keys. 1 when the send fails.
spl_afu_blocker_send() {
  local send="${ARCHIVED_FOLLOWUP_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" bash "$send" --from "$(spl_role_seat 1)" --to orchestrator --kind blocker --task archived-followup \
    --body "$3" </dev/null >/dev/null 2>&1 8>&- 9>&- || return 1
  printf '%s\n' "$2" >>"$1/failed.keys"
}

# spl_afu_blocker_keep DIR TENANT TOPIC TAG BODY: one row of blocker.pending per
# key (TAG - for a blocker with no BODY), the body in base64 (it may hold newlines).
spl_afu_blocker_keep() {
  awk -F'\t' -v t="$2" -v k="$3" -v g="$4" '$1 == t && $2 == k && $3 == g { f = 1 } END { exit !f }' "$1/blocker.pending" 2>/dev/null && return 0
  printf '%s\t%s\t%s\t%s\n' "$2" "$3" "$4" "$(printf '%s' "$5" | base64 -w0)" >>"$1/blocker.pending" && return 0
  do_log "ALARM blocker.pending not written: the blocker of $2 topic $3 ($4) is lost"
  return 1
}

# spl_afu_blocker_pending DIR DRY: each blocker of blocker.pending is sent again; one
# that goes (or whose key is already in failed.keys) leaves the file. 1 when one
# still fails. A dry run names them, sends nothing and changes no file.
spl_afu_blocker_pending() {
  local dir="$1" dry="$2" tenant topic tag b64 k rc=0
  [[ -s "$dir/blocker.pending" ]] || return 0
  if ((dry)); then
    cut -f1-3 "$dir/blocker.pending" | while IFS=$'\t' read -r tenant topic tag; do do_log "WOULD send again: the blocker of $tenant topic $topic ($tag)"; done
    return 0
  fi
  : >"$dir/blocker.pending.next" || return 1
  while IFS=$'\t' read -r -u 3 tenant topic tag b64; do
    [[ -n "$b64" ]] || continue
    k="$tenant"$'\t'"$topic"; [[ "$tag" == - ]] || k+=$'\t'"$tag"
    grep -qxF "$k" "$dir/failed.keys" 2>/dev/null && continue
    if spl_afu_blocker_send "$dir" "$k" "$(base64 -d <<<"$b64")"; then
      do_log "OK $tenant topic $topic: its blocker ($tag) went to the orchestrator on a later run"; continue
    else do_log "WARN $tenant topic $topic: its blocker ($tag) was not sent again, it waits in blocker.pending"; rc=1; fi
    printf '%s\t%s\t%s\t%s\n' "$tenant" "$topic" "$tag" "$b64" >>"$dir/blocker.pending.next"
  done 3<"$dir/blocker.pending"
  mv "$dir/blocker.pending.next" "$dir/blocker.pending" || return 1
  return "$rc"
}

# spl_afu_work_left ROWS: drops a reviewer seat's issue. Its brief reviews work
# that has its own issue, so it has nothing to continue (SPL-4238, SPL-4303:
# "Seat brief: R7 review of spec 155"). Only the brief's own heading counts: a
# bug about the review gate is work.
spl_afu_work_left() {
  awk -F'\t' '!($1 == "issue" && tolower($8) ~ /^(seat|lane) brief: *r7 review/)' "$1" >"$1.left" && mv "$1.left" "$1"
}

# spl_afu_rows_only ROWS: drops every issue line unless ARCHIVED_FOLLOWUP_ISSUES=1
# (SPL-5284: the hub closed them at archive time; only the declined rows go on).
spl_afu_rows_only() {
  [[ "${ARCHIVED_FOLLOWUP_ISSUES:-0}" == 1 ]] && return 0
  awk -F'\t' '$1 != "issue"' "$1" >"$1.rows" && mv "$1.rows" "$1"
}

# spl_afu_rows OUT SINCE: kind, tenant, topic, channel, archived at, ref, status,
# text, the boxes of the roster with the holder's id there, the topic's last
# human; tab separated, read-only.
spl_afu_rows() {
  if [[ -n "${ARCHIVED_FOLLOWUP_ROWS_FILE:-}" ]]; then
    cp "$ARCHIVED_FOLLOWUP_ROWS_FILE" "$1" || { do_log "FATAL cannot read ARCHIVED_FOLLOWUP_ROWS_FILE $ARCHIVED_FOLLOWUP_ROWS_FILE"; return 1; }
    spl_afu_work_left "$1" && spl_afu_rows_only "$1"
    return
  fi
  do_require_bin yq psql || return 1
  do_spl_cloud_cnf || return 1
  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  spl_via_proxy _spl_afu_read "$1" "$2" "$AFU_AGENT" "${ARCHIVED_FOLLOWUP_SETTLE_MIN:-10}" || { do_log "FATAL could not read the archived topics of $ENV"; return 1; }
  spl_afu_work_left "$1" && spl_afu_rows_only "$1"
}

# The one statement: OUT SINCE AGENT [SETTLE minutes, default 10]. A topic is
# archived as the hub reads it (a row of it carries archived_at: its opening
# card, or its channel's archive), and only once its first stamp is SETTLE
# minutes old (SPL-5259). messages_archived holds only archived rows, so a is small.
_spl_afu_read() {
  PGOPTIONS='-c default_transaction_read_only=on' spl_pg_env "$SPL_PROXY_DSN" \
    psql -X -q -At -F $'\t' -v ON_ERROR_STOP=1 -v since="$2" -v agent="$3" -v settle="${4:-10}" >/dev/null <<SQL
BEGIN READ ONLY;
SET LOCAL app.rls_scope = 'operator';
\\o $1
WITH a AS MATERIALIZED (
  SELECT tenant_id, task_id, min(archived_at) AS at, max(channel) AS channel FROM messages
   WHERE archived_at > :'since'::timestamptz AND task_id IS NOT NULL GROUP BY 1, 2
  HAVING min(archived_at) <= now() - make_interval(mins => :'settle'::int)),
b AS MATERIALIZED (
  SELECT a.*, coalesce((SELECT string_agg(r.box_id, ',' ORDER BY r.box_id) FROM roster r WHERE r.tenant_id = a.tenant_id AND r.agent_id = :'agent'), '') AS seated,
         coalesce((SELECT m.from_id FROM messages m WHERE m.tenant_id = a.tenant_id AND m.task_id = a.task_id AND m.from_id LIKE 'HUM-%' ORDER BY m.ts DESC LIMIT 1), '') AS human,
         coalesce((SELECT left(btrim(regexp_replace(m.body, '[\s#*]+', ' ', 'g')), 100) FROM messages m WHERE m.tenant_id = a.tenant_id AND m.task_id = a.task_id ORDER BY m.ts LIMIT 1), '') AS title
    FROM a)
SELECT 'issue', a.tenant_id, a.task_id, coalesce(a.channel, ''), to_char(a.at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
       coalesce(c.prefix, 'SPL') || '-' || i.number, i.status, translate(i.title, E'\t\n\r', '   '), a.seated, a.human, a.title
  FROM b a JOIN issue_discussions d ON d.tenant_id = a.tenant_id AND d.task_id = a.task_id
  JOIN issues i ON i.tenant_id = d.tenant_id AND i.number = d.number
  LEFT JOIN issue_counters c ON c.tenant_id = i.tenant_id
 WHERE a.task_id <> issue_discussion_default(a.tenant_id) AND i.archived_at IS NULL AND i.deleted_at IS NULL
   AND i.status IN ('eval', 'todo', 'wip', 'blocked', 'onhold') AND i.kind NOT IN ('epic', 'feature')
   AND NOT ('answer' = ANY (i.labels))
   AND i.title !~* 'standing .*seat'
   AND NOT EXISTS (SELECT 1 FROM issue_discussions o WHERE o.tenant_id = d.tenant_id AND o.number = d.number AND o.task_id <> d.task_id
        AND NOT EXISTS (SELECT 1 FROM messages z WHERE z.tenant_id = o.tenant_id AND z.task_id = o.task_id AND z.archived_at IS NOT NULL))
UNION ALL
SELECT 'row', a.tenant_id, a.task_id, coalesce(a.channel, ''), to_char(a.at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
       left(f.ask_id, 8), f.state, translate(left(f.summary, 300), E'\t\n\r', '   '), a.seated, a.human, a.title
  FROM b a JOIN fleet_asks f ON f.discussion::text IN (a.task_id::text, left(a.task_id::text, 8)) OR f.topic IN (a.task_id::text, 'dispatch-' || left(a.task_id::text, 8))
 WHERE f.state = 'declined' AND f.reason LIKE 'discussion archived%' AND f.reason NOT LIKE '%parked (SPL-7085)%' AND f.updated_at > now() - interval '1 hour';
\\o
COMMIT;
SQL
}
