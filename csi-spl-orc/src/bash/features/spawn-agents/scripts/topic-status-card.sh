#!/usr/bin/env bash
# topic-status-card.sh — one live status card per owner issue topic (SDLC
# round 1 row 07, SPL-2089; plan csi-spl-doc/doc/md/sdlc-round-1-plan.md
# sections 2 and 3). The owner asked "what is the status" 32 times across 28
# topics in 7 days (prd t1, plan section 0); the card answers it before he asks.
#
# One tick (--once): on the box whose desk holds the dispatch lease only,
#   1. reads the tenant's issues (do_spl_issue_list, every status, kind issue)
#      and keeps the topics (rdb 0194 discussions) where one of them moved in
#      the last CARD_WINDOW_H hours; the tenant's default discussion is left
#      out (every unlinked issue lands there), and so are the night-reflection
#      issues (SPL-7538: linked to every origin topic of the night, they always
#      end diss and filled the owner's cards); a topic where only a spawn ask
#      moved is kept too (SPL-5542: the asks book, do_spl_asks_open ASKS_ALL=1,
#      kind task, its rdb 0241 discussion; a topic carried over with an ask and
#      no issue had no card and the owner asked for its status 3 days later);
#   2. per issue of such a topic: its status, the lane that carries it (the
#      fleet lane map: a lane's scope is the brief heading its issue was titled
#      with; else this box's <spool root>/<id>/lifetime/issue), the landed sha
#      (li_landed: the landed-fix rule) and whether dev and prd serve it
#      (do_check_deploy_lag); queued spawn asks of the topic
#      (do_spl_spawn_queue) add a row with their place in line; per spawn ask
#      of the topic one row: its state (placed once done "placed: <ID>@<box>"),
#      the lane it placed and that lane's issue, the landed sha and dev / prd
#      once that issue landed (the newest CARD_CLOSED_MAX closed asks shown);
#   3. posts the card ONCE per topic (do_spl_desk_reply, kind note) and from
#      then on EDITS that same message in place (do_spl_desk_edit, the pattern
#      of spl_asks_alert_clear in spl-asks-tick.func.sh): no new message row,
#      the old text kept as a revision. An unchanged card calls the hub not
#      at all. The work moving (a state, a lane, a sha, dev / prd, a row, queued
#      -> placing) edits it at once; the place in line moving ALONE at most
#      once every CARD_PLACE_EVERY_S after its last edit (SPL-9917: every row
#      that entered or left the queue edited every card with a queued ask,
#      14.5 edits a tick), so the place says from when it is: "12/90 (17:20Z)";
#   4. per issue of such a topic that turned done inside the window and has
#      landed, ONE new result post (SPL-6433): "<key> done: landed <sha> on
#      master; live on dev / prd: yes or not yet", posted once
#      (<topic>.done lists the keys posted). The card is an edit of an older
#      message and tells the topic nothing new: a "Planned, not built yet"
#      topic whose work landed heard nothing until the owner asked "Status ?!"
#      (80e54ed8, 035cb09e, 11-24). An archived topic gets it too: the card
#      never reads the archive flag, and the post is a new, unarchived row.
# A spawn ask's row says "placed" only while its lane is live; an ended lane
# reads "lane <state>": the desk reply refuses a post that names a lane
# placed that the lane map does not show live (how-to-post.md rule 19), and
# refused 80e54ed8's first card every tick from 11-17 to 11-24. A refused
# post's WARN names the refusal (its first FATAL lines).
# A DM topic gets no card (SPL-2584): the hub refuses the post (the desk
# reply's exit 6) and <topic>.dm keeps the topic skipped from then on.
# State: <CARD_STATE_DIR>/<topic>.card = msg id, author, sha256 of the card
# without its "as of" line and its places in line (time alone never edits it),
# the places, the epoch of its last edit; landed.tsv caches
# "<key>\t<sha>" once a key landed, served.tsv "<sha>\t<env>" once that env
# serves the sha. Only the box that posted a
# message can edit it: a lease that moves to another box starts that box's
# own card per topic there (at most one more message per topic). A lease that
# moves between agents on THIS box keeps the old author editing its card while
# its desk is seated; once that edit fails (its desk is gone: do_spl_desk_edit
# runs as the stored author only) the new holder posts one new card and
# becomes its author (SPL-2528: one message per lease move, never per tick).
#
# Safe degradation: a source that cannot be read (issues, lane map, queue)
# skips the whole tick with one WARN line and edits nothing; a failed edit
# keeps the card file and is retried next tick, never re-posted; a deploy
# probe that cannot tell shows "?" and is asked again next tick.
#
# Trigger: the box-crons.manifest row topic-status-card (3-59/5, --once through
# src/bash/scripts/topic-status-card-cron.sh, SPL-2117), installed by
# do_install_box_crons.
#
# One topic (--print --topic <uuid>, SPL-6835): the card of that one topic,
# whatever its age, to stdout, no hub write; it adds one "open forms" row (the
# topic's agent polls no person answered yet, read as the desk's poll answer
# check reads them: a person's post "Poll: <poll msg id>" + "Answer: <keys>")
# and a "Waits" line with the four counts the dispatcher answers an owner's
# status ask from (runbook-dispatcher.md section 3): open issues, live lanes,
# queued asks, open forms. "resolved" only when all four are 0. On 11-29 the
# holder told 14 topics "resolved" by hand from the issues, the lane map and
# the polls; 5 still had spawn asks in line, and it posted 21 corrections.
#
# --print takes no lock (SPL-7621 W2): it writes no card, so it never waits on
# or is turned away by a cron tick that holds <state>/.lock (the desk reply's
# Waits-0 gate ran it while a tick held the lock and got no Waits line).
# --print --waits-only --topic <uuid> (SPL-7621 W4, the desk reply's gate):
# the Waits line and its verdict line only; no git fetch, no landed sha, no
# deploy probe and no result post, which the four counts do not read.
#
# Usage: topic-status-card.sh [--once | --print [--waits-only] [--topic <uuid>]]
#   --once   one tick (default)       --print  the cards to stdout, no hub write
#   --topic  with --print only: that one topic, with its open forms
#   --waits-only  with --print --topic only: the Waits line, fast
# Env: SPOOL_ROOT, CARD_STATE_DIR (default <spool root>/topic-status-card),
#   CARD_WINDOW_H (default 24), CARD_GIT_DIR (default this repo), CARD_FETCH
#   (default 1: git fetch origin master first), CARD_CLOSED_MAX (default 10:
#   the newest done/diss issues shown per card, the rest counted), CARD_NOW
#   (epoch, tests).
#   Each source is a command, replaceable (tests): CARD_LEASE_CMD,
#   CARD_ISSUES_CMD, CARD_LANES_CMD, CARD_QUEUE_CMD, CARD_ASKS_CMD, CARD_LAG_CMD (args: ENV
#   SHA), CARD_POST_CMD (args: TOPIC BODY_FILE), CARD_EDIT_CMD (args: MSG
#   BODY_FILE), CARD_TAIL_CMD (args: TOPIC; the topic's hub-tail NDJSON,
#   default topic-text.sh --ndjson); post and edit run with DESK_AGENT set to
#   the card's author.
# Exit: 0 ran, or nothing to do on this box; 1 a source or the hub failed
# (the next tick retries); 64 usage.
set -uo pipefail

_here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=../lib/spool-env.inc.sh
. "$_here/../lib/spool-env.inc.sh"
# shellcheck source=../lib/lane-issue.inc.sh
. "$_here/../lib/lane-issue.inc.sh"
SPOOL_ENV_NO_BINS=1 spool_env_resolve

CARD_ORC="$(cd "$_here/../../../../.." && pwd)"
CARD_DIR="${CARD_STATE_DIR:-$SPOOL_ROOT/topic-status-card}"
CARD_GIT="${CARD_GIT_DIR:-$(cd "$CARD_ORC/.." && pwd)}"
# shellcheck disable=SC2031 # spool_env_resolve set it in this shell
CARD_HERE="${SPOOL_DESK_BOX:-${SPOOL_BOX_TAG:-}}"
# A place in line that moved alone edits a card at most this often (SPL-9917).
CARD_PLACE_EVERY_S=1800
CARD_UUID='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

# _card_conf KEY -> the value of KEY in the dispatch lease.conf.
_card_conf() { sed -n "s/^$1=\([A-Za-z0-9_.@-]*\)\$/\1/p" "$SPOOL_ROOT/dispatch/lease.conf" 2>/dev/null | tail -1; }

# _card_run VAR=VAL... ACTION: an orc action, its data on stdout.
_card_run() {
  local a="${*: -1}"
  (cd "$CARD_ORC" && env "${@:1:$#-1}" RUN_STDOUT_IS_DATA=1 ./run -a "$a" 2>>"${CARD_ERR:-/dev/null}" </dev/null)
}

# _card_desk -> ENV, TENANT_ID and DESK_BOX of every hub call, from the lease.
_card_desk() { printf 'ENV=%s TENANT_ID=%s DESK_BOX=%s' "$(_card_conf LEASE_ENV)" "$(_card_conf LEASE_TENANT)" "$CARD_HERE"; }

card_lease_holder() {
  if [ -n "${CARD_LEASE_CMD:-}" ]; then $CARD_LEASE_CMD; return; fi
  _card_run "SPOOL_ROOT=$SPOOL_ROOT" LEASE_CMD=show do_spl_dispatch_lease
}

card_issues() {
  if [ -n "${CARD_ISSUES_CMD:-}" ]; then $CARD_ISSUES_CMD; return; fi
  # shellcheck disable=SC2046 # the desk triple, split on purpose
  _card_run $(_card_desk) "DESK_AGENT=$CARD_AUTHOR" ISSUE_ASSIGNEE= ISSUE_KIND=issue \
    ISSUE_STATUS=eval,todo,wip,blocked,onhold,qas,done,diss ISSUE_SORT=updated ISSUE_LIMIT=200 \
    DRY_RUN=0 do_spl_issue_list | grep '^{' | tail -1
}

card_lanes() {
  if [ -n "${CARD_LANES_CMD:-}" ]; then $CARD_LANES_CMD; return; fi
  bash "$_here/lane-map.sh" list --all --json 2>/dev/null </dev/null | grep '^{' | tail -1
}

card_queue() {
  if [ -n "${CARD_QUEUE_CMD:-}" ]; then $CARD_QUEUE_CMD; return; fi
  _card_run SPAWN_QUEUE_FORMAT=json SPAWN_QUEUE_SHARE=0 do_spl_spawn_queue | grep '^{' | tail -1
}

card_asks() {
  if [ -n "${CARD_ASKS_CMD:-}" ]; then $CARD_ASKS_CMD; return; fi
  _card_run "SPOOL_ROOT=$SPOOL_ROOT" ASKS_ALL=1 ASKS_FORMAT=json do_spl_asks_open | grep '^{' | tail -1
}

# card_tail TOPIC -> the topic's hub-tail NDJSON (every post), or 1.
card_tail() {
  if [ -n "${CARD_TAIL_CMD:-}" ]; then $CARD_TAIL_CMD "$1"; return; fi
  bash "$_here/topic-text.sh" --spool-root "$SPOOL_ROOT" --ndjson "$1" 2>/dev/null </dev/null
}

# card_open_forms TOPIC -> the count of the topic's agent polls (a post with a
# ```poll fence, from no person) that no person answered: no person's post
# opens with "Poll: <its msg id>" and holds an "Answer:" line (the format and
# the reading of _spl_poll_ack_scan / _spl_poll_ack_topic in
# spl-desk-poll-ack.func.sh). A form past its end time (its line `Ends:
# 2026-12-26T10:30Z`, SPL-9830, the test of search.PollEnded) is not open.
# 1 when the topic cannot be read.
card_open_forms() {
  local nd now
  now="$(TZ=UTC printf '%(%Y-%m-%dT%H:%M:%S)T' "${CARD_NOW:--1}")"
  nd="$(card_tail "$1")" || return 1
  nd="$(grep '^{' <<<"$nd")" || return 1
  jq -s -e --arg now "$now" 'def person: (.from // "" | tostring | test("^(HUM|RSP|GST)-"));
    def ended: [capture("(^|\n)```poll[ \t\r]*\n([^`\n][^\n]*\n|\n)*?[ \t]*ends:[ \t]*(?<e>[0-9]{4}-[0-9]{2}-[0-9]{2}[T ][0-9]{2}:[0-9]{2}(:[0-9]{2})?)Z"; "i")
      | .e | sub(" "; "T")] | length > 0 and .[0] <= $now;
    [.[] | select(person) | (.body // "" | tostring | split("\n")) as $l
      | select(any($l[1:][]; test("^Answer(\\s+[0-9]+)?:\\s+[A-Za-z0-9,]+")))
      | ($l[0] | capture("^Poll:\\s*(?<p>[0-9a-f-]{36})\\s*$")? | .p)] as $ans
    | [.[] | select((person | not) and (.body // "" | tostring | contains("```poll") and (ended | not))) | .msg_id // empty]
    | unique | map(select(. as $i | $ans | index($i) | not)) | length' <<<"$nd" 2>/dev/null
}

# card_waits TOPIC BODY -> "<open issues> <live lanes> <queued asks>" of the
# card BODY of TOPIC: issues not done or diss, the distinct lanes the card
# shows live, the spawn asks not closed plus the queue rows of no such ask.
card_waits() {
  local iss lanes asks ids extra
  iss="$(jq --arg t "$1" '[.[] | select(.topic == $t and (.status | IN("done", "diss") | not))] | length' <<<"$CARD_ROWS")"
  lanes="$(grep -oE '[A-Za-z0-9-]+@[a-z0-9-]+ \(live\)' <<<"$2" | sort -u | grep -c .)"
  asks="$(jq --arg t "$1" '[.[] | select(.discussion == $t and (.state | IN("done", "declined", "dead") | not))] | length' <<<"${CARD_ASKS_OF[$1]:-[]}")"
  ids="$(jq -c --arg t "$1" '[.[] | select(.discussion == $t) | .ask_id]' <<<"${CARD_ASKS_OF[$1]:-[]}")"
  extra="$(jq --arg t "$1" --argjson ids "$ids" '[.queue[]? | select((.ask_id // "") as $i | $ids | index($i) | not)
    | select((.topic // "") as $q | $q != "" and ($t | startswith($q[0:8])))] | length' <<<"$CARD_QUEUE")"
  printf '%s %s %s' "$iss" "$lanes" "$(( asks + extra ))"
}

# card_topic_print TOPIC: the card of TOPIC, its open forms row and its Waits
# line (SPL-6835), to stdout; nothing is written to the hub.
card_topic_print() {
  local body forms iss lanes asks
  body="$(card_body "$1")"
  forms="$(card_open_forms "$1")" || forms='?'
  read -r iss lanes asks <<<"$(card_waits "$1" "$body")"
  if [ "${CARD_WAITS_ONLY:-0}" = 1 ]; then printf '## %s\n' "$1"
  else
    printf '## %s\n%s\n' "$1" "$body"
    printf '| - | open forms: polls no person answered | %s | - | - | - | - | - |\n' "$forms"
  fi
  printf '\n**Waits**: %s open issues, %s live lanes, %s queued asks, %s open forms.\n' "$iss" "$lanes" "$asks" "$forms"
  if [ "$iss$lanes$asks$forms" = 0000 ]; then
    printf 'Nothing waits here: it may be called resolved.\n'
  else
    printf 'Not resolved: never tell the owner "resolved" or "nothing waits on you" for this topic.\n'
  fi
}

# card_index: what the rows look up, read ONCE a tick into maps (SPL-9496: a
# walk of the whole trunk per key not landed yet, and a grep over every
# lifetime/issue per row, took a tick past its 240 s limit). No map outlives
# the tick, so every tick is a full pass.
#   CARD_LANDED key -> sha (landed.tsv)     CARD_SERVED "sha env" (served.tsv)
#   CARD_CLOSES key -> the newest trunk sha that closes it (li_landed_all);
#               CARD_CLOSES_OK=0 when the trunk was not read: li_landed per key
#   CARD_LANE_OF "=scope" -> "<id>@<box> (<state>)", CARD_LANE_KEY id@box ->
#               "<issue key>\t<state>": the newest lane wins
#   CARD_LANE_FILE key -> the last id whose lifetime/issue names it
#   CARD_ASKS_OF topic -> its spawn asks (the whole book is 1 MB per jq)
card_index() {
  local k v key st word scope out
  declare -gA CARD_LANDED=() CARD_SERVED=() CARD_CLOSES=() CARD_LANE_OF=() CARD_LANE_KEY=() CARD_LANE_FILE=() CARD_ASKS_OF=()
  CARD_CLOSES_OK=0
  while IFS=$'\t' read -r k key st word scope; do
    CARD_LANE_KEY[$k]="$key"$'\t'"$st"; CARD_LANE_OF["=$scope"]="$k ($word)"
  done < <(jq -r '[.lanes[]?] | sort_by(.updated_at) | .[] | ["\(.agent_id)@\(.agent_box)",
    (.issue_key // "" | if . == "" then "-" else . end), (.state // "" | if . == "" then "-" else . end),
    "\(.state)", (.scope // "" | gsub("[\t\n|]"; " "))] | join("\t")' <<<"$CARD_LANES")
  while IFS=: read -r v k; do
    v="${v#"$SPOOL_ROOT/"}"; [ -n "$k" ] && CARD_LANE_FILE[$k]="${v%%/*}"
  done < <(grep -H '' "$SPOOL_ROOT"/*/lifetime/issue 2>/dev/null)
  while IFS=$'\t' read -r k v; do [ -n "$k" ] && CARD_ASKS_OF[$k]="$v"; done \
    < <(jq -r 'group_by(.discussion)[] | .[0].discussion + "\t" + tojson' <<<"$CARD_ASKS")
  [ "${CARD_WAITS_ONLY:-0}" = 1 ] && return 0
  while IFS=$'\t' read -r k v; do [ -n "$k" ] && CARD_LANDED[$k]="$v"; done < <(cat "$CARD_DIR/landed.tsv" 2>/dev/null)
  while IFS=$'\t' read -r k v; do [ -n "$k" ] && CARD_SERVED["$k $v"]=1; done < <(cat "$CARD_DIR/served.tsv" 2>/dev/null)
  out="$(li_landed_all "$CARD_GIT")" || { say "WARN the trunk could not be read in one pass; landed shas are read key by key"; return 0; }
  CARD_CLOSES_OK=1
  while IFS=$'\t' read -r k v; do
    [ -z "$k" ] || [ -n "${CARD_CLOSES[$k]:-}" ] || CARD_CLOSES[$k]="$v"
  done <<<"$out"
}

# card_served ENV SHA -> yes (every component current), pending, lagging or ?.
# An answer other than yes is asked again next tick, and once a tick: an issue
# linked to 8 topics probed its sha 8 times (CARD_PROBES, this tick's answers).
card_served() {
  local out word
  [ -n "${CARD_SERVED["$2 $1"]:-}" ] && { echo yes; return; }
  word="$(sed -n "s/^$2 $1 //p" "$CARD_PROBES" 2>/dev/null)"
  [ -n "$word" ] && { echo "$word"; return; }
  if [ -n "${CARD_LAG_CMD:-}" ]; then out="$($CARD_LAG_CMD "$1" "$2" 2>/dev/null)"
  else out="$(_card_run "ENV=$1" "SHA=$2" do_check_deploy_lag)"
  fi
  case "$out" in
    *" lagging "*) word=lagging ;;
    *" unknown "*|"") word='?' ;;
    *" pending "*) word=pending ;;
    *) word=yes; printf '%s\t%s\n' "$2" "$1" >>"$CARD_DIR/served.tsv" ;;
  esac
  printf '%s %s %s\n' "$2" "$1" "$word" >>"$CARD_PROBES"
  echo "$word"
}

# card_lane KEY TITLE -> "<id>@<box> (<state>)" of the lane carrying KEY, or -.
card_lane() {
  local id="${CARD_LANE_OF["=$2"]:-}"
  [ -z "$id" ] && [ -n "${CARD_LANE_FILE[$1]:-}" ] && id="${CARD_LANE_FILE[$1]}@$CARD_HERE"
  printf '%s' "${id:--}"
}

# card_lane_issue ID@BOX -> "<issue key>\t<state>" of the lane ID@BOX: the
# lane map, else this box's <spool root>/<id>/lifetime/issue; "-" for unknown.
card_lane_issue() {
  local key=- st=-
  IFS=$'\t' read -r key st <<<"${CARD_LANE_KEY[$1]:-}"
  if [ "${key:--}" = - ] && [ "${1#*@}" = "$CARD_HERE" ]; then
    key="$(head -1 "$SPOOL_ROOT/${1%@*}/lifetime/issue" 2>/dev/null)"
  fi
  printf '%s\t%s' "${key:--}" "${st:--}"
}

# card_ask_rows TOPIC -> one card row per spawn ask of TOPIC: its issue (the
# placed lane's), summary, state, lane, place in line, landed sha, dev, prd.
card_ask_rows() {
  local st sum lane q key ls sha landed dev prd
  while IFS=$'\t' read -r st sum lane q; do
    key=- ls=- landed=- dev=- prd=-
    if [ "$lane" != - ]; then
      IFS=$'\t' read -r key ls <<<"$(card_lane_issue "$lane")"
      [ "$ls" != - ] && lane="$lane ($ls)"
    fi
    # SPL-6433: "placed" only while the lane is live (how-to-post.md rule 19):
    # the desk reply refuses every post that names an ended lane placed.
    [ "$st" = placed ] && [ "$ls" != live ] && st="lane ${ls/#-/unknown}"
    if [[ "$key" =~ ^[A-Z]+-[0-9]+$ ]] && [ "${CARD_WAITS_ONLY:-0}" != 1 ]; then
      sha="$(card_landed "$key")"
      [ -n "$sha" ] && { landed="\`${sha:0:12}\`"; dev="$(card_served dev "$sha")"; prd="$(card_served prd "$sha")"; }
    fi
    printf '| %s | %s | %s | %s | %s | %s | %s | %s |\n' "$key" "${sum:0:60}" "$st" "$lane" "$q" "$landed" "$dev" "$prd"
  done < <(jq -r --arg t "$1" --arg at "$CARD_PLACE_AT" --argjson n "${CARD_CLOSED_MAX:-10}" '[.[] | select(.discussion == $t)] | sort_by(.created_at)
    | ([.[] | select(.state | IN("done", "declined", "dead"))] | .[0:(length - $n | if . < 0 then 0 else . end)] | map(.ask_id)) as $old
    | .[] | select(.ask_id as $k | $old | index($k) | not)
    | [ (if .state == "done" and (.reason | startswith("placed: ")) then "placed" else .state end),
        (.summary | gsub("[\t\n|]"; " ")),
        ([.reason | capture("^placed: (?<a>[A-Za-z0-9-]+@[a-z0-9-]+)") | .a][0] // "-"),
        (if .state == "queued" and (.position // 0) > 0 then "\(.position)/\(.queue_len) (\($at))"
         elif .state == "acked" and .enqueued_at != "" then "placing" else "-" end) ] | @tsv' <<<"${CARD_ASKS_OF[$1]:-[]}")
  jq -r --arg t "$1" --argjson n "${CARD_CLOSED_MAX:-10}" '[.[] | select(.discussion == $t and (.state | IN("done", "declined", "dead")))]
    | length - $n | select(. > 0) | "| +\(.) | older closed spawn asks not shown | | | | | | |"' <<<"${CARD_ASKS_OF[$1]:-[]}"
}

# card_landed KEY -> the newest trunk sha that closes KEY, or nothing. A
# landed key stays landed: landed.tsv keeps its first sha.
card_landed() {
  local sha="${CARD_LANDED[$1]:-}"
  if [ -z "$sha" ]; then
    if [ "$CARD_CLOSES_OK" = 1 ]; then sha="${CARD_CLOSES[$1]:-}"
    else sha="$(li_landed "$CARD_GIT" "$1" 2>/dev/null)"; sha="${sha%%$'\n'*}"
    fi
    [ -n "$sha" ] && ! grep -qxF "$1"$'\t'"$sha" "$CARD_DIR/landed.tsv" 2>/dev/null &&
      printf '%s\t%s\n' "$1" "$sha" >>"$CARD_DIR/landed.tsv"
  fi
  printf '%s' "$sha"
}

# card_row KEY STATUS TITLE -> one table row of the card; no landed sha and
# no deploy probe under --waits-only (CARD_WAITS_ONLY=1).
card_row() {
  local sha="" dev='-' prd='-' landed='-'
  [ "${CARD_WAITS_ONLY:-0}" = 1 ] || sha="$(card_landed "$1")"
  if [ -n "$sha" ]; then
    landed="\`${sha:0:12}\`"; dev="$(card_served dev "$sha")"; prd="$(card_served prd "$sha")"
  fi
  printf '| %s | %s | %s | %s | - | %s | %s | %s |\n' "$1" "${3:0:60}" "$2" "$(card_lane "$1" "$3")" "$landed" "$dev" "$prd"
}

# card_body TOPIC -> the card of TOPIC, without its "as of" line.
card_body() {
  local key st title ids
  printf '**Status card**: edited in place as the work moves, no need to ask.\n\n'
  printf '| issue | what | state | lane | queue | landed | dev | prd |\n|---|---|---|---|---|---|---|---|\n'
  while IFS=$'\t' read -r key st title; do
    card_row "$key" "$st" "$title"
  done < <(jq -r --arg t "$1" --argjson n "${CARD_CLOSED_MAX:-10}" '[.[] | select(.topic == $t)]
    | ([.[] | select(.status == "done" or .status == "diss")] | .[0:(length - $n | if . < 0 then 0 else . end)] | map(.key)) as $old
    | .[] | select(.key as $k | $old | index($k) | not) | [.key, .status, .title] | @tsv' <<<"$CARD_ROWS")
  jq -r --arg t "$1" --argjson n "${CARD_CLOSED_MAX:-10}" '[.[] | select(.topic == $t and (.status == "done" or .status == "diss"))]
    | length - $n | select(. > 0) | "| +\(.) | older done/diss issues not shown | | | | | | |"' <<<"$CARD_ROWS"
  card_ask_rows "$1"
  ids="$(jq -c --arg t "$1" '[.[] | select(.discussion == $t) | .ask_id]' <<<"${CARD_ASKS_OF[$1]:-[]}")"
  jq -r --arg t "$1" --arg at "$CARD_PLACE_AT" --argjson ids "$ids" '[.queue[]? | select((.ask_id // "") as $i | $ids | index($i) | not)
    | select((.topic // "") as $q | $q != "" and ($t | startswith($q[0:8])))] | sort_by(.ask_id // "", .summary // "") | .[]
    | "| - | \(.summary // "" | gsub("[\t\n|]"; " ") | .[0:60]) | queued | - | \(if .state == "acked" then "placing" else "\(.position)/\(.queue_len) (\($at))" end) | - | - | - |"' <<<"$CARD_QUEUE"
}

# CARD_REFLECTION_RX: the title of a night-reflection lane's issue (SPL-7538).
# Such a lane links its issue to every origin topic of the night and always
# ends diss; it is no work of the topic. The title is the one mark the issue
# list carries: the lane issue is titled with its brief's heading (spl-lane-
# issue.func.sh), which brief-reflection.tpl.md fixes; the label is only the
# class (refactor, shared by every refactor brief) and the reflection-<night>
# slug is not stored on the issue.
CARD_REFLECTION_RX="^Lane brief: the night.s reflection"

# card_rows ISSUES_JSON ASK_TOPICS_JSON -> [{topic,key,status,title}]: every
# issue of a topic where one issue (or a spawn ask: ASK_TOPICS_JSON) moved
# inside the window, the default discussion and the night-reflection issues
# left out: a topic where only such an issue moved gets no card change.
card_rows() {
  local now="${CARD_NOW:-$(date +%s)}" win="${CARD_WINDOW_H:-24}"
  TZ=UTC jq -c --argjson since "$(( now - win * 3600 ))" --argjson asked "${2:-[]}" --arg rx "$CARD_REFLECTION_RX" '.result as $r
    | [$r.issues[]? | select((.kind // "issue") == "issue" and ((.title // "") | test($rx) | not)) | . as $i
       | (.discussions // [])[] | select(.task_id != ($r.default_discussion // ""))
       | {topic: .task_id, key: $i.key, status: $i.status, title: ($i.title // "" | gsub("[\t\n|]"; " ")),
          at: (($i.updated_at // "") | sub("\\.[0-9]+"; "") | (fromdateiso8601? // 0))}] # TZ=UTC jq
    | ([.[] | select(.at >= $since) | .topic] + $asked | unique) as $moved
    | [.[] | select(.topic as $t | $moved | index($t))]
    | sort_by(.key | ltrimstr("SPL-") | tonumber? // 0)' <<<"$1"
}

# card_post TOPIC BODY_FILE -> the new message id; the desk reply's exit code
# on a failure (6: the hub refused it as a DM, SPL-2584).
card_post() {
  local out
  if [ -n "${CARD_POST_CMD:-}" ]; then out="$(DESK_AGENT="$CARD_AUTHOR" $CARD_POST_CMD "$1" "$2" 2>>"${CARD_ERR:-/dev/stderr}")" || return $?
  else
    # shellcheck disable=SC2046 # the desk triple, split on purpose
    out="$(_card_run $(_card_desk) "DESK_AGENT=$CARD_AUTHOR" "DESK_TASK=$1" DESK_KIND=note \
      "DESK_TO=$(_card_conf ASKS_OWNER)" "DESK_BODY_FILE=$2" DRY_RUN=0 do_spl_desk_reply)" || return $?
  fi
  grep '^{' <<<"$out" | tail -1 | jq -r '.msg_id // .send.msg_id // empty' 2>/dev/null
}

# card_edit AUTHOR MSG BODY_FILE: the same message, edited in place.
card_edit() {
  if [ -n "${CARD_EDIT_CMD:-}" ]; then DESK_AGENT="$1" $CARD_EDIT_CMD "$2" "$3" >/dev/null 2>&1; return; fi
  # shellcheck disable=SC2046 # the desk triple, split on purpose
  _card_run $(_card_desk) "DESK_AGENT=$1" "MSG_ID=$2" "DESK_BODY_FILE=$3" DRY_RUN=0 do_spl_desk_edit >/dev/null
}

# _card_places BODY_FILE -> CARD_WORK, the card with every place in line
# blanked, and CARD_PLACES, those places without their time. No process: it
# runs for every topic on every tick.
_card_places() {
  local rx='\| ([0-9]+/[0-9]+) \([0-9]{2}:[0-9]{2}Z\) \|'
  CARD_WORK="$(<"$1")" CARD_PLACES=""
  while [[ "$CARD_WORK" =~ $rx ]]; do
    CARD_PLACES+="${BASH_REMATCH[1]} "
    CARD_WORK="${CARD_WORK/"${BASH_REMATCH[0]}"/| in line |}"
  done
}

# _card_now -> the epoch now (CARD_NOW in tests).
_card_now() { printf '%(%s)T' "${CARD_NOW:--1}"; }

# _card_record TOPIC MSG AUTHOR HASH: the card file of a post or an edit that
# just went through, with CARD_PLACES and the time of it.
_card_record() { printf '%s\n%s\n%s\n%s\n%s\n' "$2" "$3" "$4" "$CARD_PLACES" "$(_card_now)" >"$CARD_DIR/$1.card"; }

# _card_post_new TOPIC BODY_FILE HASH VERB: post a new card as CARD_AUTHOR
# and record it. A topic the hub refuses the card in as a DM (exit 6,
# dm_not_blocker: a card is no blocker, SPL-2584) gets <topic>.dm and no card
# from then on: a status card goes into channel topics only.
_card_post_new() {
  local msg rc=0 why
  msg="$(CARD_ERR="$CARD_DIR/.err.$$" card_post "$1" "$2")" || { rc=$?; msg=""; }
  why="$(grep -m2 FATAL "$CARD_DIR/.err.$$" 2>/dev/null | tr '\n' ' ')"; rm -f "$CARD_DIR/.err.$$"
  if [ "$rc" = 6 ]; then
    : >"$CARD_DIR/$1.dm"
    say "INFO card ${1:0:8} is a DM topic: no status card there (how-to-post.md rule 18)"; return 0
  fi
  [[ "$msg" =~ $CARD_UUID ]] || { say "WARN card ${1:0:8} did not post (rc $rc${why:+: $why}); retried next tick"; return 1; }
  _card_record "$1" "$msg" "$CARD_AUTHOR" "$3"
  say "OK card ${1:0:8} $4 as $msg"
}

# card_sync TOPIC BODY_FILE: post once, else edit when the work on the card
# changed, or when only its places in line did and its last edit is
# CARD_PLACE_EVERY_S old; a card whose earlier author can no longer edit it is
# re-posted by the holder. A card file from before SPL-9917 has no places and
# no time: a card with a place in line is edited once.
card_sync() {
  local f="$CARD_DIR/$1.card" hash msg by old places="" at=""
  _card_places "$2"
  hash="$(sha256sum <<<"$CARD_WORK" | cut -c1-64)"
  printf '\n_as of %s_\n' "$(date -u +%Y-%m-%dT%H:%MZ)" >>"$2"
  [ -s "$f" ] || { _card_post_new "$1" "$2" "$hash" posted; return; }
  { IFS= read -r msg; IFS= read -r by; IFS= read -r old; IFS= read -r places; IFS= read -r at; } <"$f"
  if [ "$hash" = "$old" ]; then
    [ "$CARD_PLACES" = "$places" ] && return 0
    [ $(( $(_card_now) - ${at:-0} )) -ge "$CARD_PLACE_EVERY_S" ] || return 0
  fi
  if ! card_edit "$by" "$msg" "$2"; then
    if [ "$by" != "$CARD_AUTHOR" ]; then
      say "INFO card ${1:0:8} ($msg): its author $by can no longer edit it; $CARD_AUTHOR holds the lease now"
      _card_post_new "$1" "$2" "$hash" "re-posted by $CARD_AUTHOR"; return
    fi
    say "WARN card ${1:0:8} ($msg) could not be edited; retried next tick, never re-posted"; return 1
  fi
  _card_record "$1" "$msg" "$by" "$hash"
  say "OK card ${1:0:8} edited in place ($msg, no new message)"
}

# _card_array JSON PATH NAME: PATH of JSON is an array, else one WARN line.
_card_array() {
  # an empty answer is no answer: under -e jq 1.6 exits 0 on it, jq 1.7 exits 4 (SPL-8637)
  [[ "$1" == *[![:space:]]* ]] && jq -e "$2 | type == \"array\"" >/dev/null 2>&1 <<<"$1" && return 0
  say "WARN $3 could not be read; no card touched this tick"
  return 1
}

# card_ask_topics ISSUES_JSON -> the topics where a spawn ask of CARD_ASKS
# moved inside the window, the default discussion left out, as a JSON array.
card_ask_topics() {
  local now="${CARD_NOW:-$(date +%s)}" win="${CARD_WINDOW_H:-24}"
  TZ=UTC jq -c --argjson since "$(( now - win * 3600 ))" --arg dflt "$(jq -r '.result.default_discussion // ""' <<<"$1")" \
    '[.[] | select(.discussion != $dflt and ((.updated_at | sub("\\.[0-9]+"; "") | fromdateiso8601? // 0) >= $since)) # TZ=UTC jq
      | .discussion] | unique' <<<"$CARD_ASKS"
}

# card_sources -> CARD_ROWS, CARD_LANES, CARD_QUEUE, CARD_ASKS (the spawn
# asks that name their topic) and CARD_TOPICS, or 1 with one WARN line.
card_sources() {
  local issues asked
  issues="$(card_issues)" || issues=""
  _card_array "$issues" .result.issues "the issue list" || return 1
  CARD_LANES="$(card_lanes)" || CARD_LANES=""
  _card_array "$CARD_LANES" .lanes "the lane map" || return 1
  # the places are as of this moment, before the queue is read: never newer
  CARD_PLACE_AT="$(TZ=UTC printf '%(%H:%MZ)T' "${CARD_NOW:--1}")"
  CARD_QUEUE="$(card_queue)" || CARD_QUEUE=""
  _card_array "$CARD_QUEUE" .queue "the spawn queue" || return 1
  CARD_ASKS="$(card_asks)" || CARD_ASKS=""
  _card_array "$CARD_ASKS" .asks "the asks book" || return 1
  CARD_ASKS="$(jq -c --arg u "${CARD_UUID:1:-1}" '[.asks[] | select((.kind // "") == "task" and (.discussion // "" | test("^" + $u + "$")))
    | {ask_id, discussion, state, summary: (.summary // ""), reason: (.reason // ""), position, queue_len,
       enqueued_at: (.enqueued_at // ""), created_at: (.created_at // ""), updated_at: (.updated_at // "")}]' <<<"$CARD_ASKS")"
  asked="$(card_ask_topics "$issues")"
  # --topic: that one topic, whatever its age (SPL-6835)
  [ -n "${CARD_ONLY:-}" ] && asked="[\"$CARD_ONLY\"]"
  CARD_ROWS="$(card_rows "$issues" "$asked")"
  CARD_TOPICS="$(jq -r --argjson a "$asked" '[.[].topic] + $a | unique | .[]' <<<"$CARD_ROWS")"
}

# card_done_lines TOPIC -> "<key>\t<sha>" per issue of TOPIC that turned done
# inside the window and has landed on trunk, and whose result line is not
# posted yet (<topic>.done lists the keys already posted, SPL-6433).
card_done_lines() {
  local now="${CARD_NOW:-$(date +%s)}" win="${CARD_WINDOW_H:-24}" key sha
  while IFS= read -r key; do
    grep -qxF "$key" "$CARD_DIR/$1.done" 2>/dev/null && continue
    sha="$(card_landed "$key")"
    [ -n "$sha" ] && printf '%s\t%s\n' "$key" "$sha"
  done < <(jq -r --arg t "$1" --argjson since "$(( now - win * 3600 ))" \
    '.[] | select(.topic == $t and .status == "done" and (.at // 0) >= $since) | .key' <<<"$CARD_ROWS")
}

# _card_live ENV SHA -> yes, or "not yet (<the probe's word>)".
_card_live() {
  local w
  w="$(card_served "$1" "$2")"
  if [ "$w" = yes ]; then echo yes; else echo "not yet ($w)"; fi
}

# card_done_body LINES -> the result post: one line per issue, then how it
# was checked (the desk reply's rule 22 wants it for a done claim).
card_done_body() {
  local key sha
  while IFS=$'\t' read -r key sha; do
    printf '**%s done**: landed `%s` on master; live on dev: %s, prd: %s.\n\n' \
      "$key" "${sha:0:12}" "$(_card_live dev "$sha")" "$(_card_live prd "$sha")"
  done <<<"$1"
  printf 'checked: the issue is done in the hub, its closing commit is on origin/master (the landed-fix rule), dev and prd by do_check_deploy_lag; the status card of this topic keeps the rest.\n'
}

# card_done_sync TOPIC MODE: one result post (SPL-6433) for the issues of
# TOPIC that turned done and landed since the last one, so a topic whose
# planned work lands hears it without asking; the card alone is an edit of an
# older message and posts nothing new. A failed post is retried next tick
# while the issue is inside the window; a DM topic (exit 6) gets none. A
# refusal as a duplicate (exit 7, duplicate_to_human, how-to-post.md rule 18)
# is final: the person already got this text from an agent in the last 24 h,
# e.g. the same result posted in another topic of that issue, so the issues
# are marked done and not tried again (SPL-7107: d6c53e6f retried every tick).
card_done_sync() {
  local lines body msg rc=0 why
  lines="$(card_done_lines "$1")"
  [ -n "$lines" ] || return 0
  body="$CARD_DIR/.done.$1.$$"
  card_done_body "$lines" >"$body"
  if [ "$2" = --print ]; then printf '### result post\n'; cat "$body"; rm -f "$body"; return 0; fi
  msg="$(CARD_ERR="$CARD_DIR/.err.$$" card_post "$1" "$body")" || rc=$?
  why="$(grep -m2 FATAL "$CARD_DIR/.err.$$" 2>/dev/null | tr '\n' ' ')"; rm -f "$CARD_DIR/.err.$$" "$body"
  [ "$rc" = 6 ] && return 0
  if [ "$rc" = 7 ]; then
    cut -f1 <<<"$lines" >>"$CARD_DIR/$1.done"
    say "INFO result ${1:0:8} not posted: the person already got this text in the last 24 h (rc 7, duplicate_to_human${why:+: $why}); marked done, not retried: $(cut -f1 <<<"$lines" | tr '\n' ' ')"
    return 0
  fi
  if ! [[ "$msg" =~ $CARD_UUID ]]; then
    say "WARN result ${1:0:8} did not post (rc $rc${why:+: $why}); retried next tick"; return 1
  fi
  cut -f1 <<<"$lines" >>"$CARD_DIR/$1.done"
  say "OK result ${1:0:8} posted as $msg: $(cut -f1 <<<"$lines" | tr '\n' ' ')"
}

card_main() {
  local mode="${1:---once}" holder topic rc=0 body
  CARD_ONLY="" CARD_WAITS_ONLY=0
  if [ "$mode" = --print ] && [ "${2:-}" = --waits-only ]; then
    CARD_WAITS_ONLY=1; set -- "$1" "${@:3}"
    [ "$#" = 3 ] || mode=bad
  fi
  if [ "$#" -gt 1 ]; then
    [ "$mode" = --print ] && [ "$2" = --topic ] && [ "$#" = 3 ] && [[ "$3" =~ $CARD_UUID ]] || mode=bad
    CARD_ONLY="${3:-}"
  fi
  case "$mode" in --once|--print) ;; *) echo "usage: topic-status-card.sh [--once | --print [--waits-only] [--topic <uuid>]]" >&2; return 64 ;; esac
  [[ "${CARD_WINDOW_H:-24}" =~ ^[1-9][0-9]*$ ]] || { echo "topic-status-card.sh: CARD_WINDOW_H must be a whole number of hours" >&2; return 64; }
  holder="$(card_lease_holder | awk 'NF { print $1; exit }')"
  [[ "$holder" == *@* ]] || { say "WARN no dispatch lease holder read; nothing done"; return 1; }
  if [ "${holder#*@}" != "$CARD_HERE" ]; then
    say "INFO the dispatch lease is held on ${holder#*@}, this box is ${CARD_HERE:-unset}: the cards are kept there"
    return 0
  fi
  CARD_AUTHOR="${holder%@*}"
  if [ "$mode" = --print ]; then
    mkdir -p "$CARD_DIR" 2>/dev/null || true
  else
    mkdir -p "$CARD_DIR" || return 1
    exec 9>"$CARD_DIR/.lock"
    flock -n 9 || { say "INFO another tick is running"; return 0; }
  fi
  if [ "${CARD_FETCH:-1}" = 1 ] && [ "$CARD_WAITS_ONLY" = 0 ]; then
    timeout 60 git -C "$CARD_GIT" fetch -q origin master 2>/dev/null || say "WARN git fetch failed; landed shas as of the last fetch"
  fi
  card_sources || return 1
  card_index
  CARD_PROBES="$CARD_DIR/.probes.$$"
  trap 'rm -f "$CARD_PROBES"' EXIT
  if [ -n "$CARD_ONLY" ]; then
    card_topic_print "$CARD_ONLY"
    [ "$CARD_WAITS_ONLY" = 1 ] || card_done_sync "$CARD_ONLY" --print
    return 0
  fi
  for topic in $CARD_TOPICS; do
    [[ "$topic" =~ $CARD_UUID ]] || continue
    [ -e "$CARD_DIR/$topic.dm" ] && continue
    body="$CARD_DIR/.body.$topic.$$"
    card_body "$topic" >"$body"
    if [ "$mode" = --print ]; then printf '## %s\n' "$topic"; cat "$body"; echo
    else card_sync "$topic" "$body" || rc=1
    fi
    rm -f "$body"
    card_done_sync "$topic" "$mode" || rc=1
  done
  return "$rc"
}

card_main "$@"
