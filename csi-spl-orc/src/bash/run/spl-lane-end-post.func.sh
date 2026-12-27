#!/bin/bash
#------------------------------------------------------------------------------
# @description Spec 206 F7, row R16: each lane ends with ONE post the owner can
# @description keep or overrule. On the machine that holds the dispatch lease,
# @description do_spl_accepted_close calls this after every run. It reads the
# @description lanes that ended since the last look:
# @description   - ACCEPTED: an `accepted-close ... action=accepted` line of
# @description     $SPOOL_ROOT/dispatch/automation.log
# @description   - ended with a reason: <lane>/lifetime/issue-end (the live dir
# @description     and .retired), written by LANE_ISSUE_OP=end
# @description and posts, as the dispatch holder's desk, one message in the
# @description topic the lane's brief names: the outcome, the sha, served on dev
# @description and prd (or no deploy), the issue link and a poll Keep / Overrule.
# @description A landed lane's post opens with **Live**, so do_spl_desk_reply
# @description proves its sha again before it sends (how-to-post.md rule 16).
# @description One post per lane: the record is
# @description $SPOOL_ROOT/dispatch/lane-end-post/<lane>.<KEY>.<generation>; the
# @description generation is a marker file in the lane's own lifetime dir, so a
# @description reused id starts its own record, and an ACCEPTED line counts only
# @description for the generation whose pushes.log holds its ranges. A lane that
# @description parked (blocked, onhold, diss) and is ACCEPTED later gets its
# @description landed post too, which says it replaces the first.
# @description The post goes to the newest person in the topic, else the first
# @description HUM-<n> the brief names. A failed send is tried again, 10 min
# @description apart, LANE_END_TRIES times; a topic where people talk to each
# @description other (exit 9) and the owner's quiet hours (exit 12) are waited out, up to LANE_END_WAIT_H hours. Every retry
# @description first looks for its own poll in the topic, so a send whose answer
# @description was lost is recorded, not repeated. A post given up or refused
# @description for good (exit 6, 8, 10) sends the holder one note. No post, one
# @description `skip` record: a lane on
# @description another lane's issue, secret-class work, a relay / owner channel,
# @description an unreadable brief (spl_lane_instr_lane_skip), a review seat, a
# @description lane of a workspace's own repo, a brief with no topic. The brief's
# @description title and the end's reason pass spl_lane_instr_clean (the secret
# @description and the hygiene scan) or are left out.
# @description An overrule (a HUM-<n>'s answer O to that poll, in that topic)
# @description files ONE follow-up issue under the lane's epic and spec, says so
# @description in the topic and sends the holder a note. Keep is only recorded.
# @description The answer is read from every dispatcher seat of this machine's
# @description desk: it lands with the seat that posted, and the lease may have
# @description moved since (SPL-8364). A seat dir it cannot read gets one WARN
# @description naming it, and the read window is not moved on, so the next run
# @description reads the same answers again (SPL-8435). So do one answer file
# @description it cannot read and a desk dir or spool root it cannot search (SPL-8448).
# @description The first live run posts nothing: it writes the start time, so
# @description lanes that ended before this action existed stay quiet.
# @description LANE_END_POST=0 turns it off. Dry run unless DRY_RUN=0.
# @description Rule: csi-spl-doc/doc/md/lane-issue-and-docs.md section 7.
# @param LANE_END_LANE (optional) - a lane on this box the holder ACCEPTED by hand: post its end now (its last pushes.log sha), also after a final refusal; the other lanes are not looked at
# @param LANE_END_POST (optional) - 1 (default) or 0 (off)
# @param LANE_END_TRIES (optional) - times a failing post or follow-up is tried, default 5
# @param LANE_END_RETRY_MIN (optional) - minutes between two tries, default 10
# @param LANE_END_WAIT_H (optional) - hours a post waits for a topic where people talk to each other or for the owner's quiet hours to end, default 24
# @param LANE_END_MAX_AGE_H (optional) - an end older than this many hours is never posted (a box that gets the lease back after days), default 72
# @param LANE_END_SEND (optional) - the sender script, default spawn-agents/scripts/spool-send.sh (tests)
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ./run -a do_spl_lane_end_post
# @example DRY_RUN=0 ./run -a do_spl_lane_end_post
# @example LANE_END_LANE=c-123 DRY_RUN=0 ./run -a do_spl_lane_end_post
#------------------------------------------------------------------------------
do_spl_lane_end_post() {
  do_require_bin python3 || return 1
  local dry="${DRY_RUN:-1}" one="${LANE_END_LANE:-}" root="${SPOOL_ROOT:-/var/spool-hub}" holder hop_to rows src lane ts ref life
  [[ "${LANE_END_POST:-1}" != 0 ]] || { do_log "INFO LANE_END_POST=0: no end posts"; return 0; }
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1"; return 1; }
  [[ -z "$one" || "$one" =~ ^[acgmq]-[0-9]{3}$ ]] || { do_log "FATAL LANE_END_LANE must be a bare lane id, got: '$one'"; return 1; }
  [[ "${LANE_END_TRIES:-5}" =~ ^[1-9][0-9]?$ && "${LANE_END_MAX_AGE_H:-72}" =~ ^[1-9][0-9]{0,3}$ &&
     "${LANE_END_RETRY_MIN:-10}" =~ ^(0|[1-9][0-9]{0,3})$ && "${LANE_END_WAIT_H:-24}" =~ ^(0|[1-9][0-9]{0,3})$ ]] ||
    { do_log "FATAL LANE_END_TRIES must be 1..99, LANE_END_MAX_AGE_H 1..9999, LANE_END_RETRY_MIN and LANE_END_WAIT_H 0..9999"; return 1; }
  spl_lease_init ro || return 1
  spl_lease_conf
  holder="$(_spl_accepted_close_holder)" || return 0
  ENV="${ENV:-${LEASE_ENV:-prd}}" TENANT_ID="${LEASE_TENANT:-${TENANT_ID:-}}"
  [[ -n "$TENANT_ID" ]] || { do_log "FATAL no LEASE_TENANT in $LEASE_DIR/lease.conf and no TENANT_ID"; return 1; }
  export ENV TENANT_ID
  DESK_BOX="${DESK_BOX:-${LEASE_DESK_BOX:-$(spl_desk_box_default)}}" DESK_AGENT="$holder"
  export DESK_BOX DESK_AGENT
  # the desk's inbox, its key and its issue calls belong to the desk's owner
  if hop_to="$(spl_desk_action_hop_to "$TENANT_ID" "$DESK_BOX")"; then
    spl_desk_action_hop do_spl_lane_end_post "$hop_to" "$TENANT_ID" "$DESK_BOX" "$holder" \
      LANE_END_LANE LANE_END_POST LANE_END_TRIES LANE_END_MAX_AGE_H LANE_END_RETRY_MIN LANE_END_WAIT_H LANE_END_SEND; return $?
  fi
  # shellcheck source=../features/spawn-agents/lib/lane-issue.inc.sh
  . "$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh" || return 1
  do_spl_desk_cnf >/dev/null || return 1
  LEP_DIR="$LEASE_DIR/lane-end-post" LEP_DRY="$dry" LEP_HOLDER="$holder"
  if [[ "$dry" == 0 ]]; then
    mkdir -p "$LEP_DIR/by-poll" || { do_log "FATAL cannot write $LEP_DIR"; return 1; }
    exec 8>"$LEP_DIR/lock"
    flock -n 8 || { do_log "INFO another lane-end-post run holds $LEP_DIR/lock - skipped"; return 0; }
  fi
  if [[ -n "$one" ]]; then
    rows="$(_spl_lane_end_hand "$root" "$one")" || return 1
  elif [[ "$dry" == 0 && ! -s "$LEP_DIR/since" ]]; then
    date -u +%Y-%m-%dT%H:%M:%SZ >"$LEP_DIR/since"
    do_log "OK first run: lanes that end from now on get an end post"; return 0
  else
    rows="$(_spl_lane_end_rows "$root" "$LEASE_DIR/automation.log" "$(_spl_lane_end_cut)")"
  fi
  while IFS=$'\t' read -r -u 6 src lane ts ref life; do
    [[ -n "$lane" ]] && _spl_lane_end_one "$src" "$lane" "$ref" "$life"
  done 6<<<"$rows"
  [[ -n "$one" ]] || _spl_lane_end_answers
  return 0
}

# spl_lane_end_post_tick DRY: do_spl_accepted_close's one call, in a subshell:
# whatever happens here never changes an ACCEPTED or its exit code. Not in a
# one-lane run, and not under SPOOL_TEST=1 unless the test asks (LANE_END_TEST=1).
spl_lane_end_post_tick() {
  [[ -z "${ACCEPT_AUTHOR:-}" || "${LANE_END_TEST:-}" == 1 ]] || return 0
  [[ "${SPOOL_TEST:-0}" != 1 || "${LANE_END_TEST:-}" == 1 ]] || return 0
  ( unset LANE_END_LANE; DRY_RUN="$1" do_spl_lane_end_post ) 7>&- || do_log "WARN the lane end posts failed (do_spl_lane_end_post); the ACCEPTED lines stand"
  return 0
}

# _spl_lane_end_cut: the oldest end to post, ISO UTC: the first live run's
# time or LANE_END_MAX_AGE_H ago, whichever is later.
_spl_lane_end_cut() {
  local since age
  since="$(cat "$LEP_DIR/since" 2>/dev/null)"
  age="$(date -u -d "-${LANE_END_MAX_AGE_H:-72} hours" +%Y-%m-%dT%H:%M:%SZ)"
  if [[ "$since" > "$age" ]]; then echo "$since"; else echo "$age"; fi
}

# _spl_lane_end_rows ROOT LOG CUT: one TSV row per ended lane at or after CUT:
# accepted <lane> <ts> <ranges> <life>, ended <lane> <ts> <status> <life>.
# The ACCEPTED rows come first: a lane with both gets the landed post. Their
# <life> is the generation that pushed the ranges, `-` when none here did.
_spl_lane_end_rows() {
  local root="$1" log="$2" cut="$3" l ts ranges f st t d
  while IFS=$'\t' read -r l ts ranges; do
    [[ -n "$l" ]] && printf 'accepted\t%s\t%s\t%s\t%s\n' "$l" "$ts" "$ranges" "$(_spl_lane_end_bound "$root" "$l" "$ranges")"
  done < <(awk -v c="$cut" '$2 == "accepted-close" && $4 == "action=accepted" && $1 >= c {
      a = r = ""
      for (i = 5; i <= NF; i++) { if ($i ~ /^author=/) a = substr($i, 8); if ($i ~ /^ranges=/) r = substr($i, 8) }
      if (a ~ /^[acgmq]-[0-9][0-9][0-9]$/ && r != "") print a "\t" $1 "\t" r }' "$log" 2>/dev/null)
  for f in "$root"/[acgmq]-[0-9]*/lifetime/issue-end "$root"/.retired/[acgmq]-[0-9]*/lifetime/issue-end; do
    [[ -r "$f" ]] || continue
    st="$(cut -f1 "$f" | sed -n 1p)" t="$(cut -f3 "$f" | sed -n 1p)"
    d="${f%/lifetime/issue-end}"; l="${d##*/}"; l="${l%%.*}"
    [[ "$st" =~ ^(done|diss|onhold|blocked)$ && "$t" =~ ^20[0-9-]+T[0-9:]+Z$ && "$l" =~ ^[acgmq]-[0-9]{3}$ ]] || continue
    [[ "$t" < "$cut" ]] || printf 'ended\t%s\t%s\t%s\t%s\n' "$l" "$t" "$st" "$d/lifetime"
  done
}

# _spl_lane_end_bound ROOT LANE RANGES -> the lifetime dir of the generation of
# LANE whose pushes.log holds one of RANGES (a range is pushed once), else `-`.
_spl_lane_end_bound() {
  local d
  for d in "$1/$2" "$1/.retired/$2".*; do
    awk -v r="$3" 'BEGIN { n = split(r, a, ","); for (i = 1; i <= n; i++) if (a[i] != "") w[a[i]] = 1 }
      $2 in w { f = 1; exit } END { exit !f }' "$d/lifetime/push-master/pushes.log" 2>/dev/null &&
      { printf '%s\n' "$d/lifetime"; return 0; }
  done
  echo -
}

# _spl_lane_end_pushed LIFE: 0 when the lane pushed commits to master.
_spl_lane_end_pushed() { grep -qE ' [0-9a-f]{40}\.\.[0-9a-f]{40}$' "$1/push-master/pushes.log" 2>/dev/null; }

# _spl_lane_end_hand ROOT LANE: the `hand` row of a lane the holder ACCEPTED
# itself (a lane Rule 2 did not judge): its ranges from its own pushes.log.
_spl_lane_end_hand() {
  local life ranges
  life="$(spl_lane_issue_life "$1" "$2")"
  ranges="$(awk '$2 ~ /^[0-9a-f]+\.\.[0-9a-f]+$/ { print $2 }' "$life/push-master/pushes.log" 2>/dev/null | paste -sd,)"
  [[ -n "$ranges" ]] || { do_log "FATAL $2 has no pushed range in $life/push-master/pushes.log: nothing landed here, nothing to post" >&2; return 1; }
  printf 'hand\t%s\t-\t%s\t%s\n' "$2" "$ranges" "$life"
}

# _spl_lane_end_one SRC LANE REF LIFE: the one post of a lane: its record dir,
# the skip rules, then the send. Always 0: the next lane goes on.
_spl_lane_end_one() {
  local src="$1" lane="$2" ref="$3" life="$4" d gen key mark rec why topic
  if [[ "$life" == - ]]; then
    rec="$LEP_DIR/$lane.unbound.${ref: -12}"
    [[ "$LEP_DRY" == 1 || -e "$rec/skip" ]] && return 0
    mkdir -p "$rec" && echo "no lane dir here pushed $ref" >"$rec/skip"
    _spl_lane_end_log "$lane.unbound" skip "why=no_lane_dir_here_pushed_its_ranges"; return 0
  fi
  d="${life%/lifetime}"; gen="${d##*/}"
  key="$(li_key_of_agent "${d%/*}" "$gen")" || { do_log "INFO $lane carries no issue key ($life): no end post"; return 0; }
  mark="$(_spl_lane_end_mark "$life")" || { do_log "WARN $lane $key: cannot write $life/end-post-gen: no end post, it could go twice"; return 0; }
  rec="$LEP_DIR/$lane.$key.$mark"
  if [[ "$src" == ended ]]; then
    [[ -d "$rec" ]] && return 0 # its landed post went, or is being tried
    rec+=.ended
  elif [[ "$(cat "$rec.ended/status" 2>/dev/null)" == "done" ]]; then return 0; fi
  [[ -e "$rec/post" || -e "$rec/skip" ]] && return 0
  if [[ "$src" != hand ]]; then
    [[ -e "$rec/refused" ]] && return 0
    (( $(date +%s) < $(cat "$rec/next" 2>/dev/null || echo 0) )) && return 0
  fi
  topic="$(spl_lane_issue_topic "$life/brief.md")"
  if why="$(_spl_lane_end_skip "${d%/*}" "$gen" "$key" "$topic")"; then
    [[ "$LEP_DRY" == 1 ]] && { echo "PLAN $lane $key: no end post: $why"; return 0; }
    mkdir -p "$rec" && printf '%s\n' "$why" >"$rec/skip"
    _spl_lane_end_log "$lane.$key" skip "why=${why// /_}"; return 0
  fi
  _spl_lane_end_send "$src" "$lane" "$key" "$ref" "$life" "$rec" "$topic"
  return 0
}

# _spl_lane_end_mark LIFE -> the lane generation's id, made on first sight and
# kept in its own lifetime dir, which a retirement moves whole.
_spl_lane_end_mark() {
  local f="$1/end-post-gen"
  if [[ ! -s "$f" ]]; then
    [[ "$LEP_DRY" == 1 ]] && { echo new; return 0; }
    od -An -N4 -tx1 /dev/urandom | tr -d ' \n' 2>/dev/null >"$f" || return 1
  fi
  grep -xE '[0-9a-f]{8}' "$f"
}

# _spl_lane_end_send SRC LANE KEY REF LIFE REC TOPIC: build the body and post
# it, or find the post of a try whose answer was lost.
_spl_lane_end_send() {
  local src="$1" lane="$2" key="$3" ref="$4" life="$5" rec="$6" topic="$7" body out="" rc=0 to="" poll=- seen
  body="$(_spl_lane_end_body "$src" "$lane" "$key" "$ref" "$life" "$rec")" || { out="FATAL no landed commit could be read"; rc=1; }
  if [[ "$LEP_DRY" == 1 ]]; then echo "PLAN $LEP_HOLDER posts $lane's end ($key) in topic $topic:"; printf '%s\n' "${body:-$out}"; return 0; fi
  mkdir -p "$rec" || return 0
  if (( rc == 0 )); then
    if seen="$(_spl_lane_end_seen "$topic" "$(grep -A1 -xF '```poll' <<<"$body" | tail -1)" "$(cat "$rec/sending" 2>/dev/null)")"; then
      read -r poll to <<<"$seen"
      [[ "$to" != - ]] || to="$(grep -oE '\bHUM-[1-9][0-9]*\b' "$life/brief.md" | sed -n 1p)"
    else out="FATAL topic $topic could not be read from the hub"; rc=1; fi
  fi
  if (( rc == 0 )) && [[ "$poll" == - ]]; then
    if [[ -z "$to" ]]; then out="FATAL no person wrote in the topic and the brief names none"; rc=6
    else
      [[ -s "$rec/sending" ]] || date -u +%Y-%m-%dT%H:%M:%SZ >"$rec/sending"
      out="$(DESK_TASK="$topic" DESK_TO="$to" DESK_KIND=result DESK_BODY="$body" DESK_BODY_FILE='' DESK_ACK=0 DRY_RUN=0 do_spl_desk_reply 2>&1 6<&- 8>&-)" || rc=$?
      (( rc == 0 )) && read -r poll topic < <(_spl_lane_end_sent "$topic" <<<"$out")
    fi
  fi
  (( rc == 0 )) || { _spl_lane_end_failed "$lane" "$key" "$rec" "$topic" "$rc" "$(grep -m 1 FATAL <<<"$out" | cut -c1-200)"; return 0; }
  # sent: the record is written whatever the answer said, so it never goes twice
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$poll" "$topic" "$lane" "$key" \
    "$(li_spec_from_file "$life/brief.md")" "$(li_epic_from_brief "$life/brief.md")" >"$rec/post"
  [[ "$src" == ended ]] && printf '%s\n' "$ref" >"$rec/status"
  if [[ "$poll" != - ]]; then printf '%s\n' "${rec##*/}" >"$LEP_DIR/by-poll/$poll"
  else _spl_lane_end_note "$topic" "lane-end-post (spec 206 R16): the end of $lane ($key) is posted, but the desk named no msg id: an overrule of it files no issue by itself. Act on it by hand."; fi
  _spl_lane_end_log "$lane.$key" sent "topic=$topic poll=$poll"
}

# _spl_lane_end_failed LANE KEY REC TOPIC RC WHY: try again later, or give up
# and tell the holder once. 9 (people talk to each other there) and 12 (the
# owner's quiet hours, SPL-9687) pass by themselves, so they wait by the clock; 6, 8 and 10 are refusals for good.
_spl_lane_end_failed() {
  local lane="$1" key="$2" rec="$3" topic="$4" rc="$5" why="$6" n="" act=refused since
  echo "$(( $(date +%s) + ${LANE_END_RETRY_MIN:-10} * 60 ))" >"$rec/next"
  case "$rc" in
    6|8|10) : ;;
    9|12) since="$(date -d "$(cat "$rec/sending")" +%s)"
       (( $(date +%s) - since < ${LANE_END_WAIT_H:-24} * 3600 )) && return 0
       act=gave-up ;;
    *) # a desk gate read the title or the reason as a claim: go without them
       (( rc == 1 )) && [[ "$why" == *'nothing was sent'* ]] && : >"$rec/plain"
       n="$(_spl_lane_end_tries "$rec/tries")"
       do_log "WARN $lane $key: the end post failed (rc $rc, try $n of ${LANE_END_TRIES:-5}): $why"
       (( n < ${LANE_END_TRIES:-5} )) && return 0
       act=gave-up ;;
  esac
  printf '%s\n' "$rc" >"$rec/refused"
  _spl_lane_end_log "$lane.$key" "$act" "topic=$topic rc=$rc${n:+ tries=$n}"
  _spl_lane_end_note "$topic" "lane-end-post (spec 206 R16): no end post for $lane ($key), $act with rc $rc${n:+ after $n tries}: $why. Post it when it can go: LANE_END_LANE=$lane DRY_RUN=0 ./run -a do_spl_lane_end_post (a landed lane), or by hand."
}

# _spl_lane_end_seen TOPIC QUESTION SINCE -> `<msg id> <HUM-n>` of the topic as
# the hub has it: the newest agent post since SINCE (ISO UTC, a first try's
# time; empty: none) that holds the poll QUESTION, and the newest person who
# wrote there; `-` for none. 1 when the topic cannot be read.
_spl_lane_end_seen() {
  local d out
  d="$(spl_desk_dir "$TENANT_ID" "$DESK_BOX")" || [[ $? -eq 1 ]] || return 1
  spl_host_spool >&2 || return 1
  out="$(spl_desk_spool "$d" "$DESK_BOX" "$TENANT_ID" "$SPL_HUB_URL" -- hub-tail --task "$1" --json 2>/dev/null 6<&- 8>&-)" || return 1
  python3 -c '
import json, re, sys
question, since = sys.argv[1:]
U = r"[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}"
rows = []
for l in sys.stdin:
    try:
        m = json.loads(l)
    except ValueError:
        continue
    if isinstance(m, dict):
        rows.append(m)
rows.sort(key=lambda m: str(m.get("ts", "")))
poll = who = "-"
for m in rows:
    frm, mid = str(m.get("from", "")), str(m.get("msg_id", ""))
    if re.fullmatch(r"HUM-[0-9]+", frm):
        who = frm
    elif since and str(m.get("ts", ""))[:19] >= since[:19] and question in str(m.get("body", "")).split("\n") and re.fullmatch(U, mid):
        poll = mid
print(poll, who)' "$2" "$3" <<<"$out"
}

# _spl_lane_end_skip ROOT GEN KEY TOPIC -> why the lane gets no end post, 0;
# 1 when it gets one. GEN is the lane's dir name under ROOT (a retired one
# is <id>.<utc> under .retired).
_spl_lane_end_skip() {
  local life="$1/$2/lifetime" t
  spl_lane_instr_lane_skip "$1" "$2" && return 0
  li_review_lane "$1" "$2" "$3" >/dev/null && { echo "a review seat"; return 0; }
  t="$(cut -f1 "$life/issue-tenant" 2>/dev/null | sed -n 1p)"
  [[ -n "$t" && "$t" != "$TENANT_ID" ]] && { echo "a lane of a workspace's own repo"; return 0; }
  [[ -n "$4" && "$4" != "$(spl_lane_issue_default_topic)" ]] || { echo "the brief names no topic"; return 0; }
  return 1
}

# _spl_lane_end_body SRC LANE KEY REF LIFE REC -> the post: outcome, sha,
# served, issue link, the poll. 1 when no landed commit can be read.
_spl_lane_end_body() {
  local src="$1" lane="$2" key="$3" ref="$4" life="$5" rec="$6" link sha served title why="" how q="result"
  link="[$key](${SPL_WUI_URL:-}/issues?issue=$key)"
  title="$(grep -m1 -E '^#+ ' "$life/brief.md" | sed -E 's/^#+ +//; s/^(Lane )?[Bb]rief: *//' | cut -c1-160)"
  if [[ "$src" == ended ]]; then
    why="$(cut -f2 "$life/issue-end" | sed -n 1p | cut -c1-300)" q="end"
    if _spl_lane_end_pushed "$life"; then
      if [[ "$ref" == "done" ]]; then printf '**Ended**: lane %s closed %s; its commits are on master.\n' "$lane" "$link"
      else printf '**Ended, part landed** (%s): lane %s has commits on master for %s and stopped the rest of its work.\n' "$ref" "$lane" "$link"; fi
    elif [[ "$ref" == "done" ]]; then
      printf '**Ended**: lane %s closed %s with no commit in this repository.\n' "$lane" "$link"
    else
      printf '**Ended without landing** (%s): lane %s stopped its work for %s.\n' "$ref" "$lane" "$link"
    fi
  else
    read -r sha served < <(_spl_lane_end_tip "$ref")
    [[ -n "$sha" ]] || return 1
    if [[ "$served" == yes ]]; then
      printf '**Live**: lane %s finished its work for %s. Commit `%s` is served on dev and prd.\n' "$lane" "$link" "${sha:0:12}"
    else
      printf '**Live**: lane %s finished its work for %s. Commit `%s` is on master; no deploy: it changes no hub or web UI code.\n' "$lane" "$link" "${sha:0:12}"
    fi
  fi
  [[ "$src" != ended && -e "$rec.ended/post" ]] && echo "This replaces the earlier post here that the lane had stopped."
  _spl_lane_end_quote "$rec" "$title"
  _spl_lane_end_quote "$rec" "${why:+Reason: $why}"
  how="its review PASS, its commits on master, CI and the deploy (ACCEPTED by spec 157 rule 2)"
  [[ "$src" == hand ]] && how="the commit on master and the deploy; the dispatch holder ACCEPTED the lane"
  [[ "$src" == ended ]] && how="the lane's own end record; the details are on the issue"
  printf 'checked: %s\nnot checked: the result by hand\n' "$how"
  printf '\n```poll\nKeep the %s of %s (%s)?\n(K) Keep\n(O) Overrule: file a follow-up issue\n```\n' "$q" "$lane" "$key"
}

# _spl_lane_end_quote REC TEXT: TEXT as one quoted line when it passes the
# secret and hygiene scans and no desk gate refused it before; else nothing.
_spl_lane_end_quote() {
  local t
  t="$(tr -d '`\r' <<<"$2" | tr '\t\n' '  ' | sed 's/ *$//')"
  [[ -n "$t" && ! -e "$1/plain" ]] && spl_lane_instr_clean "$t" && printf '> %s\n' "$t"
  return 0
}

# _spl_lane_end_tip RANGES -> `<sha> yes|no`: the newest commit of the lane's
# ranges (comma separated) that a hub or web UI build serves, else the newest
# one and `no` (no deploy). Nothing when no range can be read here.
_spl_lane_end_tip() {
  local wt="${LANE_WT:-$APP_PATH}" r c p tip=""
  local -a rs
  bash "${LANE_FETCH_SCRIPT:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/git-fetch-fresh.sh}" -C "$wt" \
    --remote "${LANE_REMOTE:-origin}" --branch "${LANE_BRANCH:-master}" >/dev/null 2>&1
  mapfile -t rs < <(tr ',' '\n' <<<"$1" | tac)
  for r in "${rs[@]}"; do
    [[ "$r" =~ ^[0-9a-f]{40}\.\.[0-9a-f]{40}$ ]] || continue
    git -C "$wt" rev-parse -q --verify "${r#*..}^{commit}" >/dev/null 2>&1 || continue
    tip="${tip:-${r#*..}}"
    [[ -n "$(_spl_served_components "$wt" "${r%..*}" "${r#*..}")" ]] || continue
    # the parent as a sha: the probe answers "cannot tell" = deploys for `$c^`
    while read -r c p _; do
      [[ -n "$(_spl_served_components "$wt" "${p:-$c}" "$c")" ]] && { echo "$c yes"; return 0; }
    done < <(git -C "$wt" rev-list --parents "$r")
  done
  [[ -n "$tip" ]] && echo "$tip no"
}

# _spl_lane_end_sent TOPIC, do_spl_desk_reply's output on stdin -> `<msg id>
# <topic>` of the post (`-` when the answer names no msg id).
_spl_lane_end_sent() {
  python3 -c '
import json, re, sys
U = r"[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}"
mid, topic = "-", sys.argv[1]
for l in sys.stdin:
    try:
        m = json.loads(l)
    except ValueError:
        continue
    if isinstance(m, dict) and isinstance(m.get("send"), dict):
        v = str(m["send"].get("msg_id", ""))
        mid = v if re.fullmatch(U, v) else "-"
        topic = str(m.get("task_id") or topic)
print(mid, topic)' "$1"
}

# _spl_lane_end_tries FILE: one more try counted, the count printed.
_spl_lane_end_tries() {
  local n
  n=$(( $(cat "$1" 2>/dev/null || echo 0) + 1 )); echo "$n" | tee "$1"
}

# _spl_lane_end_log ID ACTION FIELDS: one automation.log line.
_spl_lane_end_log() {
  printf '%s lane-end-post %s action=%s actor=%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" "$2" "$LEP_HOLDER" "$3" >>"$LEASE_DIR/automation.log"
}

# _spl_lane_end_note TOPIC TEXT: a spool note to the holder, on
# dispatch-<topic8>: never the owner topic's own id.
_spl_lane_end_note() {
  local send="${LANE_END_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" bash "$send" --from "${LEASE_ORCH:-$(spl_role_seat 1)}" --to "$LEP_HOLDER" \
    --kind note --task "dispatch-${1:0:8}" --body "$2" >/dev/null 2>&1 6<&- 8>&- || do_log "WARN could not send the holder $LEP_HOLDER a note"
}

# _spl_lane_end_answers: the people's answers to the end polls, read from the
# desk inbox and archive of every dispatcher seat here (spl_dispatch_seat_spools). A file is read once: only those written
# since the last look (2 min overlap); a seat dir it cannot read is named in a
# WARN and keeps that look where it was, so the next run reads the window again
# (SPL-8435); so do one answer file it cannot read and a desk dir or spool root
# it cannot search (SPL-8448). K is recorded; O is recorded as
# `overrule`, then every open overrule is filed, so a failed filing is tried
# again from its record, not from the inbox.
_spl_lane_end_answers() {
  local d poll topic msg from pick rec start u unread held=""
  local -a seats
  compgen -G "$LEP_DIR/by-poll/*" >/dev/null || return 0
  d="$(spl_desk_dir "$TENANT_ID" "$DESK_BOX")" || [[ $? -eq 1 ]] || return 0
  start="$(date +%s)"
  if [[ -e "$d" && ! -x "$d" ]]; then u="dir $d"; elif [[ -e "$d/spool" && ! -x "$d/spool" ]]; then u="spool root $d/spool"; else u=""; fi
  [[ -z "$u" ]] || { do_log "WARN cannot search the desk $u: answers.since kept, the next run reads the window again"; held=1; }
  mapfile -t seats < <(spl_dispatch_seat_spools "$d/spool" "$LEP_HOLDER")
  unread="$(_spl_lane_end_unreadable "${seats[@]}")"
  while IFS= read -r u; do
    [[ -n "$u" ]] && do_log "WARN cannot read the seat dir $u: answers.since kept, the next run reads the window again"
  done <<<"$unread"
  while IFS=$'\t' read -r poll topic msg from pick; do
    [[ -n "$poll" ]] || continue
    [[ "$poll" == '!' ]] && { do_log "WARN cannot read the answer file $topic: answers.since kept, the next run reads the window again"; held=1; continue; }
    rec="$LEP_DIR/$(cat "$LEP_DIR/by-poll/$poll")"
    [[ "$(cut -f2 "$rec/post")" == "$topic" && ! -e "$rec/overrule" ]] || continue
    [[ "$LEP_DRY" == 1 ]] && { echo "PLAN ${rec##*/}: $from answered $pick (msg $msg)"; continue; }
    if [[ "$pick" == O ]]; then printf '%s\t%s\n' "$msg" "$from" >"$rec/overrule"
    elif [[ ! -e "$rec/keep" ]]; then printf '%s\t%s\n' "$msg" "$from" >"$rec/keep"; _spl_lane_end_log "${rec##*/}" keep "from=$from msg=$msg"; fi
  done < <(_spl_lane_end_scan "$LEP_DIR/by-poll" "$(cat "$LEP_DIR/answers.since" 2>/dev/null || echo 0)" "${seats[@]}")
  [[ "$LEP_DRY" == 1 ]] && return 0
  [[ -n "$unread$held" ]] || echo "$(( start - 120 ))" >"$LEP_DIR/answers.since"
  for rec in "$LEP_DIR"/*/overrule; do
    rec="${rec%/overrule}"
    [[ -e "$rec/overrule" && ! -e "$rec/followup" && ! -e "$rec/followup-failed" ]] || continue
    (( $(date +%s) < $(cat "$rec/followup-next" 2>/dev/null || echo 0) )) || _spl_lane_end_followup "$rec"
  done
  return 0
}

# _spl_lane_end_unreadable SPOOL_DIR...: each seat dir, or its inbox or
# archive, that exists but cannot be listed, one per line. The scan skips it,
# so the answers in it would be passed over for good (SPL-8435).
_spl_lane_end_unreadable() {
  local s p
  for s in "$@"; do
    for p in "$s" "$s/inbox" "$s/archive"; do
      [[ "$p" == "$s" || -e "$p" ]] || continue
      [[ -r "$p" && -x "$p" ]] || { printf '%s\n' "$p"; break; }
    done
  done
  return 0
}

# _spl_lane_end_scan BY_POLL_DIR SINCE SPOOL_DIR...: one TSV row per person's
# answer K or O to a known end poll, oldest first: poll, topic, msg id, from,
# key; a message that several dirs hold is one row (the body: csi-spl-wui/src/utils/poll.mjs answerBody).
# A file in the window it cannot open is one row `!<TAB>path`, last (SPL-8448);
# one gone since the listing (moved to archive/) is not.
_spl_lane_end_scan() {
  python3 - "$@" <<'EOF_PY'
import json, os, re, sys
polls, since, spools = set(os.listdir(sys.argv[1])), float(sys.argv[2]), sys.argv[3:]
U = r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}"
BODY = re.compile(r"Poll:\s*(" + U + r")\s*\nAnswer:\s+([KO])(?:\s+—[^\n]*)?\s*")
rows, bad = set(), set()
for d in [os.path.join(s, sub) for s in spools for sub in ("inbox", "archive")]:
    try:
        entries = list(os.scandir(d))
    except OSError:
        continue
    for e in entries:
        try:
            if not e.name.endswith(".json") or e.stat().st_mtime < since:
                continue
            with open(e.path, encoding="utf-8") as f:
                m = json.load(f)
        except FileNotFoundError:
            continue
        except OSError:
            bad.add(e.path)
            continue
        except ValueError:
            continue
        if not isinstance(m, dict):
            continue
        b = BODY.fullmatch(str(m.get("body", "")))
        frm, task, mid = (str(m.get(k, "")) for k in ("from", "task_id", "msg_id"))
        if b and b.group(1) in polls and re.fullmatch(r"HUM-[0-9]+", frm) and re.fullmatch(U, task) and re.fullmatch(U, mid):
            rows.add((str(m.get("ts", "")), b.group(1), task, mid, frm, b.group(2)))
for r in sorted(rows):
    print("\t".join(r[1:]))
for p in sorted(bad):
    print("!\t" + p)
EOF_PY
}

# _spl_lane_end_followup REC: file the follow-up issue of an overruled end
# once, say so in the topic, tell the holder. A failed filing is tried again
# like a post; a retry first looks for the issue (its title names the answer),
# so a filing whose answer was lost is not filed twice.
_spl_lane_end_followup() {
  local rec="$1" poll topic lane key spec epic msg from es new="" link title out="" n rc=0
  # split on a non-blank: read folds empty tab fields
  IFS=$'\x1f' read -r poll topic lane key spec epic < <(tr '\t' '\037' <"$rec/post")
  IFS=$'\t' read -r msg from <"$rec/overrule"
  es="$(li_epic_spec "$spec" "$epic" 2>&1)" && { spec="${es%%$'\t'*}"; epic="${es#*$'\t'}"; }
  title="Overruled: the end of $lane ($key), answer ${msg:0:8}"
  if [[ -e "$rec/filing" ]]; then
    out="$(ISSUE_ASSIGNEE='' ISSUE_STATUS='' ISSUE_EPIC="$epic" ISSUE_LIMIT=500 DRY_RUN=0 do_spl_issue_list 2>&1 6<&- 8>&-)" || rc=$?
    (( rc == 0 )) && new="$(_spl_lane_end_key "$title" <<<"$out")"
  fi
  if (( rc == 0 )) && [[ -z "$new" ]]; then
    : >"$rec/filing"
    out="$(_spl_lane_end_file "$title" "$topic" "$epic" "$spec" "$from" "$lane" "$key" "$poll" "$msg" 2>&1 6<&- 8>&-)" || rc=$?
    new="$(_spl_lane_end_key <<<"$out")"
  fi
  if (( rc != 0 )); then
    echo "$(( $(date +%s) + ${LANE_END_RETRY_MIN:-10} * 60 ))" >"$rec/followup-next"
    n="$(_spl_lane_end_tries "$rec/followup-tries")"
    do_log "WARN $lane $key: the follow-up issue was not filed (rc $rc, try $n of ${LANE_END_TRIES:-5}): $(grep -m 1 FATAL <<<"$out" | cut -c1-200)"
    (( n < ${LANE_END_TRIES:-5} )) && return 0
    : >"$rec/followup-failed"; _spl_lane_end_log "$lane.$key" overrule-failed "from=$from msg=$msg tries=$n"
    _spl_lane_end_note "$topic" "lane-end-post (spec 206 R16): $from OVERRULED the end of $lane ($key) in topic $topic (msg $msg) and the follow-up issue could not be filed after $n tries: $(grep -m 1 FATAL <<<"$out" | cut -c1-200). File it by hand and answer in the topic."
    return 0
  fi
  printf '%s\n' "${new:-unknown}" >"$rec/followup"
  link="filed"; [[ -n "$new" ]] && link="[$new](${SPL_WUI_URL:-}/issues?issue=$new)"
  _spl_lane_end_log "$lane.$key" overruled "from=$from msg=$msg followup=${new:-unknown}"
  ( DESK_PLANNED_CHECK=0 DESK_TASK="$topic" DESK_TO="$from" DESK_KIND=note DESK_BODY_FILE='' DESK_ACK=0 DRY_RUN=0 \
    DESK_BODY="**Planned, not built yet.** The end of $lane ($key) is overruled. Follow-up issue: $link. What must change?" \
    do_spl_desk_reply ) >/dev/null 2>&1 6<&- 8>&- || do_log "WARN $lane $key: the follow-up ${new:-} is filed, the line in topic $topic failed"
  _spl_lane_end_note "$topic" "lane-end-post (spec 206 R16): $from overruled the end of $lane ($key) in topic $topic (msg $msg). Follow-up issue ${new:-filed, key not read} (eval). Act on it."
}

# _spl_lane_end_file TITLE TOPIC EPIC SPEC FROM LANE KEY POLL MSG: file the
# follow-up issue. Unset, not empty: a set ISSUE_* goes to the hub as a flag.
# The description carries its own Context / Why, Scope & Non-Goals,
# Acceptance Criteria, Traceability anchor and Type & Priority lines
# (SPL-8203..8207, spec 135 section 12), so a caller's ISSUE_CONTEXT,
# ISSUE_SCOPE, ISSUE_ACCEPTANCE, ISSUE_ANCHOR and ISSUE_TYPE_PRIO are unset
# too: one line each, not two.
_spl_lane_end_file() (
  unset ISSUE_PARENT ISSUE_DESCRIPTION_FILE ISSUE_OWNER_GO ISSUE_LABELS ISSUE_ASSIGNEE ISSUE_PRIORITY ISSUE_LEVEL ISSUE_DEADLINE ISSUE_CONTEXT ISSUE_SCOPE ISSUE_ACCEPTANCE ISSUE_ANCHOR ISSUE_TYPE_PRIO
  ISSUE_TITLE="$1" ISSUE_DISCUSSIONS="$2" ISSUE_EPIC="$3" ISSUE_KIND=issue ISSUE_STATUS=eval DRY_RUN=0 \
    ISSUE_DESCRIPTION="Spec: $4

Context / Why: $5 overruled the end of lane $6 ($7) in discussion $2, so the work $7 tracked is not finished; this issue holds what must change.
Scope & Non-Goals: in scope: what $5 says must change in the work of $7; out of scope: $7's other work, already landed or ended.
Acceptance Criteria: what $5 says must change in the work of $7 is on master, and $5 accepts it in discussion $2.
Traceability anchor: epic $3, spec $4, discussion /t/$2, follows $7.
Type & Priority: Chore, prio 5 (the default; a priority set on the discussion wins)

$5 overruled the end of lane $6 on $7.

- The end post: msg:$8
- The answer: msg:$9
- The issue it follows: $7

Next step: ask $5 what must change, then plan it." do_spl_issue_create
)

# _spl_lane_end_key [TITLE], an issue action's output on stdin -> the key of
# the issue it created, or with TITLE of the listed issue with that title.
_spl_lane_end_key() {
  python3 -c '
import json, re, sys
for l in sys.stdin:
    try:
        r = json.loads(l).get("result") or {}
        if sys.argv[1:]:
            hits = [i for i in r.get("issues") or [] if i.get("title") == sys.argv[1]]
        else:
            hits = [r.get("issue", r) or {}]
        k = str(hits[0].get("key", "")) if hits else ""
    except (ValueError, AttributeError):
        continue
    if re.fullmatch(r"[A-Z][A-Z0-9]{0,9}-[1-9][0-9]*", k):
        print(k); break' "$@"
}
