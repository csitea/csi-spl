#!/bin/bash
#------------------------------------------------------------------------------
# An approved change is never forgotten (spec 206 section 2.18, SPL-9514; owner
# HUM-10, t1 587aedf5 msgs 9fd0d036, 33899413; the case: SPL-8528, a GO sent by
# hand to an author told to exit, found 6 days later). The check runs on the
# review-go tick (no cron of its own), at most once in REVIEW_GO_LOST_EVERY
# minutes: it queues the lander of each approved change that nobody lands and
# tells the holder.
# Approved = a PASS row of automation.log, or a `GO <40-hex sha>` message in
# the outbox of a role seat here (001..003: a hand GO of before this file),
# REVIEW_GO_LOST_HOURS (2) hours to REVIEW_GO_LOST_DAYS (14) days old.
# Nobody lands it = not on origin/master (an ancestor, or each commit there by
# patch-id or by subject and files), no later FAIL of the sha, no newer GO that
# carries the same commits, no live lane and no waiting spawn queue row of its
# issue, no waiting land queue entry of the sha. An ask that is not in the
# spawn queue (parked) covers nothing. A LANDER row or a lander brief covers
# nothing either: its lander may be gone, and only a live lane or a waiting row
# shows that it is not.
# Never queued (spec 206 section 2.18): the issue is not open on the hub (done,
# diss) or is onhold, or the lander's ask or its topic is paused or waits on
# the owner: one INFO line, looked at again on the next check. Its lander's ask
# was declined, or a newer sha of the issue got a FAIL: the holder is told.
# Each find writes `LOST <ts> <msg> <task> <author> <sha> <issue> <queued|told>`:
# a sha's lander is queued once; still lost 24 h later, the holder is told
# again. Only told, never queued: master has the commits' subjects with other
# files, or later commits of the issue (a reworked land?), or no origin branch
# ends at the sha. GOs whose commit git no longer has cannot be compared: one
# note names them all, once. At most REVIEW_GO_LOST_MAX (3) changes a check,
# the oldest first; the others wait for the next check.
# Cost per check: one read each of the log, the outbox names, master's log,
# origin's refs; only when something is lost, one of the lane map, the asks
# (the spawn queue is part of them), the open issues, the topics' pause and the
# land queue. One of these unread: nothing is queued, one WARN.
#------------------------------------------------------------------------------

# _spl_review_go_lost <holder> <log> <dry>: the check, see above. Always 0.
_spl_review_go_lost() {
  declare -F spl_review_go_lander >/dev/null || source "$PROJ_PATH/src/bash/run/spl-review-go-lander.func.sh"
  [[ "${REVIEW_GO_LOST:-1}" != 0 && "${REVIEW_GO_LANDER:-1}" != 0 ]] || return 0
  local stamp="${2%/*}/review-go-lost.stamp" repo rows state landq row why n=0 gone=() max="${REVIEW_GO_LOST_MAX:-3}"
  if [[ "$3" == 0 ]]; then
    [[ -z "$(find "$stamp" -mmin "-${REVIEW_GO_LOST_EVERY:-15}" 2>/dev/null)" ]] || return 0
    touch "$stamp" 2>/dev/null
  fi
  repo="$(_spl_review_go_repo)"
  timeout 120 git -C "$repo" fetch --quiet origin master >/dev/null 2>&1 ||
    { do_log "WARN lost GO check: origin master not fetched, nothing checked"; return 0; }
  rows="$(_spl_review_go_lost_rows "$2" "$repo")" || { do_log "WARN lost GO check: the records or origin could not be read, nothing checked"; return 0; }
  [[ -n "$rows" ]] || { do_log "INFO lost GO check: every approved change is on master or too new"; return 0; }
  rows="$(_spl_review_go_lost_ctx "$rows")"
  state="$(_spl_review_go_lost_state "$rows")" || { do_log "WARN lost GO check: ${state:-the state} is unread, nothing queued"; return 0; }
  landq="$(cd "$repo" && LAND_QUEUE_CMD=show do_spl_land_queue 2>/dev/null)" || { do_log "WARN lost GO check: the land queue is unread, nothing queued"; return 0; }
  while IFS= read -r row; do
    _spl_review_go_lost_covered "$row" "$landq" "$2" && continue
    why="$(_spl_review_go_lost_judge "$row" <<<"$state")"
    case "$why" in
      covered) continue ;;
      free) if [[ "$row" == *$'\tgone\t'* ]]; then gone+=("$row"); continue; fi ;;
      "held "*) do_log "INFO lost GO check: $(cut -f6 <<<"$row" | cut -c1-12) gets no lander: ${why#held }"; continue ;;
      "declined "*) row="${row/$'\tlost\t'/$'\t'"$why"$'\t'}" ;;
      *) do_log "WARN lost GO check: $(cut -f6 <<<"$row" | cut -c1-12) could not be judged, nothing queued"; continue ;;
    esac
    n=$((n + 1)); [[ "$3" == 0 ]] && (( n > max )) || _spl_review_go_lost_one "$1" "$2" "$3" "$row"
  done <<<"$rows"
  (( ${#gone[@]} == 0 )) || _spl_review_go_lost_gone "$1" "$2" "$3" "${gone[@]}"
  do_log "INFO lost GO check: $n approved change(s) with nobody landing them$([[ "$3" == 0 ]] && (( n > max )) && echo ", $max taken now"), ${#gone[@]} GO(s) whose commit is gone"
}

# _spl_review_go_lost_gone <holder> <log> <dry> <row>...: the GOs whose commit
# is neither here nor on an origin branch: one note for all, a LOST row each.
_spl_review_go_lost_gone() {
  local holder="$1" log="$2" dry="$3" row list="" ts mid task author sha; shift 3
  for row in "$@"; do
    IFS=$'\t' read -r ts mid task author _ sha _ <<<"$row"
    list+="${list:+, }${sha:0:12} (${author%@*}, GO $ts)"
    [[ "$dry" == 1 ]] || printf 'LOST %s %s %s %s %s - told\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$mid" "$task" "${author%@*}" "$sha" >>"$log"
  done
  if [[ "$dry" == 1 ]]; then echo "PLAN LOST $# GO(s) whose commit is gone: $list"; return 0; fi
  _spl_lander_note "$holder" "LOST GO (SPL-9514): $# approved commit(s) are neither in this repository nor on an origin branch, so the check cannot tell whether they landed: $list. Told once."
}

# _spl_review_go_lost_ctx <rows>: each row plus the lander's topic and the
# issue of its author brief (`-` when none).
_spl_review_go_lost_ctx() {
  local row task sha branch brief t k
  while IFS= read -r row; do
    IFS=$'\t' read -r _ _ task _ _ sha _ branch _ <<<"$row"
    brief="$(_spl_review_go_lost_brief "$branch" "$sha")"
    t="$(_spl_lander_disc "$brief" "" "$task")" k="$(_spl_lander_field "$brief" Issue 'SPL-[0-9]+')"
    printf '%s\t%s\t%s\n' "$row" "${t:--}" "${k:--}"
  done <<<"$1"
}

# _spl_review_go_lost_state <rows with ctx>: {lanes, asks (a done one only if a lander's), open
# (issue key -> status of each open issue), paused (topics)}, one read each;
# rc 1 and the source's name when one is unread.
_spl_review_go_lost_state() {
  local d="$PROJ_PATH/src/bash/run" lanes asks open t topics paused=()
  declare -F spl_spawn_q_init >/dev/null || source "$d/spl-spawn-queue.func.sh"
  declare -F spl_spawn_topics_state >/dev/null || source "$d/spl-spawn-place.func.sh"
  declare -F spl_issue_list_fetch >/dev/null || source "$d/spl-issue-list.func.sh"
  declare -F spl_lane_issue_desk >/dev/null || source "$d/spl-lane-issue.func.sh"
  lanes="$(_spl_review_go_lanes 2>/dev/null | jq -c '.lanes | arrays | map({state, issue_key, branch, scope})' 2>/dev/null)"
  [[ -n "$lanes" ]] || { echo "the lane map"; return 1; }
  spl_spawn_q_init >/dev/null 2>&1 && asks="$(spl_asks_hub_list 2>/dev/null | jq -c 'arrays | map(select(.state != "done" or ((.placement // "") | test("-land(-|$)")))
    | {state, enqueued_at, issue_key, placement, summary, discussion, reason, updated_at})' 2>/dev/null)"
  [[ -n "${asks:-}" ]] || { echo "the spawn queue"; return 1; }
  open="$( (spl_lane_issue_desk "$SPOOL_ROOT" 0 && RUN_STDOUT_IS_DATA=1 spl_issue_list_fetch --status eval,todo,wip,blocked,onhold,qas --limit 100) 2>/dev/null |
    grep '^{' | tail -n1 | jq -c '.result.issues | arrays | select(length > 0) | map({key, value: .status}) | from_entries' 2>/dev/null)"
  [[ -n "$open" ]] || { echo "the issues' status"; return 1; }
  mapfile -t topics < <({ cut -f12 <<<"$1"; jq -r '.[] | select((.placement // "") | test("-land(-|$)")) | .discussion // empty' <<<"$asks"; } | grep -E '^[0-9a-f]{8}' | sort -u)
  spl_spawn_topics_state paused "${topics[@]}" 2>/dev/null
  for t in "${topics[@]}"; do
    [[ -n "${SPL_SPAWN_TOPICS_MEMO[$t]:-}" ]] || { echo "the topics' pause"; return 1; }
    [[ "${SPL_SPAWN_TOPICS_MEMO[$t]}" != 0$'\t'* ]] || paused+=("$t")
  done
  printf '%s\n' "$lanes" "$asks" "$open" | jq -sc --arg p "${paused[*]}" '{lanes: .[0], asks: .[1], open: .[2], paused: ($p | split(" "))}'
}

# _spl_review_go_lost_covered <row> <land queue> <log>: 0 when a land queue
# entry holds the sha, or a FAIL of the sha stands.
_spl_review_go_lost_covered() {
  local sha failed v
  IFS=$'\t' read -r _ _ _ _ _ sha _ _ _ _ failed _ <<<"$1"
  grep -qF " ${sha:0:12} " <<<"$2" && return 0
  declare -F spl_review_verdict_newest >/dev/null || source "$PROJ_PATH/src/bash/run/spl-review-verdict.func.sh"
  v="$(spl_review_verdict_newest "$3" "$sha")"
  [[ "$v" != "cannot "* ]] || { do_log "WARN lost GO check: ${sha:0:12} not judged: $v"; return 0; }
  [[ "$v" == "FAIL "* || ( -z "$v" && "$failed" == 1 ) ]]
}

# _spl_review_go_lost_judge <row with ctx>, the state on stdin: `covered` (a
# live lane or a waiting queue row of its issue), `held <why>` (no lander, not
# told), `declined <why>` (no lander, told) or `free`. The lander's ask is the
# newest one placed as `...spl<n>-land...`, no reviewer's; one that names
# another sha is another change's. A parked (open) ask decides nothing.
_spl_review_go_lost_judge() {
  local sha issue topic key
  IFS=$'\t' read -r _ _ _ _ _ sha issue _ _ _ _ topic key <<<"$1"
  jq -r --arg k "$issue" --arg b "$key" --arg t "$topic" --arg h "$sha" '
    ($k | ascii_downcase | gsub("-"; "")) as $n | $h[0:12] as $s | . as $x
    | def ours: test("(^|[^a-z0-9])" + $n + "([^0-9]|$)"; "i");
      def lander: ((.placement // "") | sub("^[^:]*:"; "")) as $p
        | $k != "-" and ($p | test("(^|-)" + $n + "-land(-|$)")) and ($p | test("-reviewer") | not)
          and ([$p | match("-land-([0-9a-f]{8})(-again)?$").captures[0].string] | . == [] or .[0] == $h[0:8]);
      ([$k, $b] | map(select(. != "-")) | unique) as $keys
    | ([.asks[] | select(lander)] | sort_by(.updated_at // "") | last // {}) as $a
    | if any(.lanes[] | select(.state == "live"); ($k != "-" and (.issue_key == $k or ((.branch // "") | ours))) or ((.scope // "") | contains($s)))
        or any(.asks[] | select(.state == "queued" or (.state == "acked" and (.enqueued_at // "") != ""));
          ($k != "-" and (.issue_key == $k or ((.placement // "") | ours))) or ((.summary // "") | contains($s))) then "covered"
      elif any($keys[]; $x.open[.] == null) then "held \($keys | map(select($x.open[.] == null)) | join(", ")) is not open (done, diss or archived)"
      elif any($keys[]; $x.open[.] == "onhold") then "held \($keys | join(", ")) is on hold"
      elif $a.state == "paused" or $a.state == "needs_owner" then "held the ask of its lander is \($a.state)"
      elif any($t, $a.discussion // ""; . as $d | $d != "" and any($x.paused[]; . == $d)) then "held its topic is paused"
      elif $a.state == "declined" then "declined \($a.reason // "" | gsub("[\t\r\n]"; " ") | .[0:200])"
      else "free" end' 2>/dev/null
}

# _spl_review_go_lost_one <holder> <log> <dry> <row>: queue the lander of one
# lost change (once) or tell the holder, and write its LOST row.
_spl_review_go_lost_one() {
  local ts mid task author rid sha issue branch how told failed act=told why brief rows0
  IFS=$'\t' read -r ts mid task author rid sha issue branch how told failed <<<"$4"
  why="$issue ${sha:0:12} (author $author, GO $ts) is approved, not on origin/master, and no live lane or queue row lands it"
  [[ "$3" == 1 ]] && echo "PLAN LOST $why$(case "$how" in lost) ;; failed*|declined*) echo "; no lander: $how" ;; *) echo "; master may carry it reworked ($how)" ;; esac)$([[ "$branch" == - ]] && echo '; no origin branch ends at it')"
  if [[ "$told" == 0 && "$how" == lost && "$branch" != - ]]; then
    brief="$(_spl_review_go_lost_brief "$branch" "$sha")"
    rows0="$(grep -c "^LANDER .* $sha " "$2" 2>/dev/null)"
    _spl_lander_lost="$why" _spl_review_go_gone=lost spl_review_go_lander "$1" "$mid" "$task" "${author%@*}" "$([[ "$author" == *@* ]] && echo "${author#*@}")" "$rid" "$sha" "$branch" "$brief" "$2" "$3"
    [[ "$(grep -c "^LANDER .* $sha " "$2" 2>/dev/null)" == "$rows0" ]] || act=queued
  elif [[ "$3" == 0 ]]; then
    if [[ "$how" == subject ]]; then why+=". Its commit subjects are on master with other files: check whether a reworked land carries it"
    elif [[ "$how" == issue ]]; then why+=". Master has later commits of $issue: check whether they carry it"
    elif [[ "$how" == failed:* ]]; then why+=". A newer commit of $issue, ${how#*:}, got a FAIL after this GO"
    elif [[ "$how" == declined* ]]; then why+=". The ask of its lander was declined: ${how#declined }"
    elif [[ "$branch" == - ]]; then why+=". No origin branch ends at the sha: its author's branch was moved or deleted"
    else why+=". A lander was queued or asked for before, and the change is still not on master"; fi
    _spl_lander_note "$1" "LOST GO (SPL-9514): $why. The next step is yours: land it, or say why not."
  fi
  [[ "$3" == 1 ]] || printf 'LOST %s %s %s %s %s %s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$mid" "$task" "${author%@*}" "$sha" "$issue" "$act" >>"$2"
}

# _spl_review_go_lost_rows <log> <repo>: one TSV row per approved change that
# is not on master: ts msg task author[@box] reviewer sha issue branch
# <lost|failed:<sha 12>|subject|issue|gone> <a LOST row before: 0|1> <a later FAIL line: 0|1>.
_spl_review_go_lost_rows() {
  python3 "$PROJ_PATH/src/bash/scripts/spl-review-go-lost.py" "$1" "$2" "$SPOOL_ROOT" "$(date -u -d "${REVIEW_GO_NOW:-now}" +%s)" "${REVIEW_GO_LOST_HOURS:-2}" "${REVIEW_GO_LOST_DAYS:-14}"
}
