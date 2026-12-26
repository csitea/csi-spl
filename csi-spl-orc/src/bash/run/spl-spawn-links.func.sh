#!/bin/bash
#------------------------------------------------------------------------------
# @description No queue row and no lane without a live discussion and an issue
# @description (spec 153 3.43, SPL-9316; owner HUM-10, t1 3830d600, msg
# @description 21135251). spawn-window.sh runs this action before it claims an
# @description ask, an id or a window for a new lane, and exports what it
# @description answers, so the lane row carries the discussion and the issue of
# @description the spawn request, on a hand placement too. do_spl_spawn_enqueue
# @description uses the same resolver (spl_spawn_links_discussion) for a row.
# @description The discussion is the first live one of: the ask's own,
# @description LINKS_TOPIC, the brief's (Discussion: and Topic: lines, a /t/
# @description link), the ask's topic, the discussions of the issue, a dispatch-<topic8>
# @description the brief mentions. An archived one never counts, the issue backlog too.
# @description The issue is LINKS_ISSUE, the brief's Issue: line, the ask's, or
# @description "file": the brief names an epic and a spec, so the spawn files it.
# @description Reads only. One stdout line: "links ok discussion=<uuid>
# @description issue=<KEY|file>" (exit 0), "links refused <what is missing>"
# @description (exit 3); exit 1: the hub did not answer, nothing judged.
# @param ASK_ID (optional) - the spawn request, a full ask id or its first 8 hex digits
# @param CLAIM_SLUG (optional) - the placement slug to find the open ask by, when ASK_ID is unset
# @param LINKS_BRIEF (optional) - the lane's brief file
# @param LINKS_TOPIC (optional) - the discussion the caller names
# @param LINKS_ISSUE (optional) - the issue key the caller names
# @param ASKS_FLEET ASKS_ENV ASKS_TENANT ASKS_DESK_BOX ASKS_HUB_CMD (optional) - as do_spl_asks_open
# @example ASK_ID=8a70dfd7 LINKS_BRIEF=/tmp/brief.md ./run -a do_spl_spawn_links
#------------------------------------------------------------------------------

do_spl_spawn_links() {
  local rows row="{}" id="" key disc rc=0 miss=""
  spl_spawn_q_init >&2 && spl_spawn_links_load || return 1
  if [[ -n "${ASK_ID:-}${CLAIM_SLUG:-}" ]]; then
    rows="$(spl_asks_hub_list)" || { do_log "WARN the hub did not answer the asks read: links not judged" >&2; return 1; }
    if [[ -n "${ASK_ID:-}" ]]; then
      id="$(jq -r --arg w "$ASK_ID" '[.[] | select(.ask_id | startswith($w)) | .ask_id] | unique | if length == 1 then .[0] else "" end' <<<"$rows")"
    else
      id="$(spl_spawn_claim_by_slug "$rows" "$CLAIM_SLUG")" && [[ "$id" =~ ^[0-9a-f-]{36}$ ]] || id=""
    fi
    [[ -z "$id" ]] || row="$(jq -c --arg i "$id" 'first(.[] | select(.ask_id == $i))' <<<"$rows")"
  fi
  key="$(spl_spawn_links_issue "$row" "${LINKS_BRIEF:-}" "${LINKS_ISSUE:-}")" || miss="$key"
  [[ -z "$miss" ]] || key=""
  disc="$(ASK_DISCUSSION="${LINKS_TOPIC:-}" spl_spawn_links_discussion "$row" "${LINKS_BRIEF:-}" "${key#file}")" || rc=$?
  if (( rc == 2 )); then do_log "WARN links not judged: $disc" >&2; return 1; fi
  (( rc == 0 )) || miss="$disc${miss:+; $miss}"
  [[ -z "$miss" ]] || { echo "links refused $miss"; return 3; }
  echo "links ok discussion=$disc issue=$key"
}

# The files the functions below call, sourced once.
spl_spawn_links_load() {
  local d="$PROJ_PATH/src/bash/run"
  declare -F li_key_from_brief >/dev/null || . "$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh" >&2 || return 1
  declare -F spl_spawn_topic_archived >/dev/null || source "$d/spl-spawn-place.func.sh" || return 1
  declare -F spl_spawn_q_discussion_of >/dev/null || source "$d/spl-spawn-enqueue.func.sh" || return 1
  declare -F spl_spawn_claim_by_slug >/dev/null || source "$d/spl-spawn-claim.func.sh"
}

# The issue of a lane: NAMED, else BRIEF's Issue: line, else ROW's issue_key,
# else "file" when BRIEF names the epic and the spec to file one under. rc 1
# and what is missing on stdout when there is none.
spl_spawn_links_issue() {  # ROW BRIEF NAMED
  local k="$3" why
  [[ -n "$k" || -z "$2" ]] || k="$(li_key_from_brief "$2")"
  [[ -n "$k" ]] || k="$(jq -r '.issue_key // ""' <<<"$1" 2>/dev/null)"
  if [[ "$k" =~ ^${LI_KEY_RE}$ ]]; then printf '%s\n' "$k"; return 0; fi
  if [[ -n "$2" ]] && why="$(li_brief_epic_spec "$2" 2>/dev/null)" && [[ -n "$why" ]]; then echo file; return 0; fi
  echo "no issue: ${2:-no brief,} names no 'Issue: <KEY>' line and no 'Epic: SPL-<n>' + 'Spec: <folder>' pair, and no ask carries one"
  return 1
}

# The live discussion a queue row or a lane works for, a full uuid on stdout.
# Each candidate is resolved as the hub's lane put does
# (spl_spawn_q_discussion_of) and its archive state read
# (spl_spawn_topic_archived); a full uuid the hub holds no message of is none
# (spl_spawn_links_unknown). rc 0 found: one the hub names live, else one
# whose archive state it did not answer (one WARN line, as SPL-5671). rc 1:
# none, the reason on stdout. rc 2: none, and the hub left a candidate
# unread, so a "none" is not proven; the reason on stdout.
spl_spawn_links_discussion() {  # ROW BRIEF KEY
  local from t full at rc maybe="" dead="" unread="" no=""
  local -A seen=()
  while IFS=$'\t' read -r from t; do
    [[ -n "$t" && -z "${seen[$t]:-}" ]] || continue
    seen["$t"]=1; rc=0
    full="$(spl_spawn_q_discussion_of "$t")" || rc=$?
    case "$rc" in
      0) ;;
      2) unread+="${unread:+, }$t"; continue ;;
      *) no+="${no:+, }$t ($from)"; continue ;;
    esac
    seen["$full"]=1; rc=0
    at="$(spl_spawn_topic_archived "$full")" || rc=$?
    case "$rc" in
      1) rc=1; [[ "$t" != "$full" ]] || { rc=0; spl_spawn_links_unknown "$full" || rc=$?; }
         case "$rc" in
           0) no+="${no:+, }$t ($from)" ;;
           2) maybe="${maybe:-$full}" ;;
           *) printf '%s\n' "$full"; return 0 ;;
         esac ;;
      0) dead+="${dead:+, }$full ($from, archived at $at)" ;;
      *) maybe="${maybe:-$full}" ;;
    esac
  done < <(spl_spawn_links_candidates "$@")
  if [[ -n "$maybe" ]]; then
    do_log "WARN the archive state of discussion $maybe could not be read: taken as live" >&2
    printf '%s\n' "$maybe"; return 0
  fi
  if [[ -n "$unread" ]]; then echo "the hub did not answer whether $unread is a discussion"; return 2; fi
  echo "no live discussion:${dead:+ $dead;}${no:+ no hub discussion: $no;} name one on a 'Discussion: <uuid>' line of the brief"
  return 1
}

# 0 when the hub holds no message of the full uuid ID, so it is no discussion
# (SPL-9316). The hub answers a full uuid back unread and stampless, which
# reads as live; its 8 hex are looked up (TopicsByPrefix), so they must answer
# ID. 1: it does, or not judged: a version-5 uuid (the hub resolved it), or a
# hub that names no topic for the full id either. 2: no readable answer. The
# 8 hex answer none for none and for two topics alike, so then the hub's own
# messages of ID tell (spl_spawn_links_held, SPL-9651): a live id whose 8 hex
# another topic shares is not refused.
spl_spawn_links_unknown() {  # ID
  local by8 got
  [[ "${1:14:1}" != 5 ]] || return 1
  by8="$(spl_spawn_links_named "${1:0:8}")" || return 2
  [[ "$by8" != "$1" ]] || return 1
  got="$(spl_spawn_links_named "$1")" || return 2
  [[ "$got" == "$1" ]] || return 1
  [[ -z "$by8" ]] || return 0  # the one topic of those 8 hex is another
  spl_spawn_links_held "$1"
  case $? in 0) return 1 ;; 1) return 0 ;; *) return 2 ;; esac
}

# 0 when the hub serves a message of the full uuid ID (spool tail --url
# through this machine's desk), 1 when it answers it serves none, 2: no
# readable answer.
spl_spawn_links_held() {  # ID
  local out rc=0
  if [[ -n "${SPAWN_LINKS_TAIL_CMD:-}" ]]; then out="$($SPAWN_LINKS_TAIL_CMD "$1" 2>&1)" || rc=$?
  else out="$(spl_lane_spool tail --url "$1" --json 2>&1)" || rc=$?; fi
  if (( rc == 0 )) && [[ "$out" == *"\"task_id\":\"$1\""* ]]; then return 0; fi
  if (( rc != 0 )) && [[ "$out" == *"no messages visible"* ]]; then return 1; fi
  return 2
}

# The full id the hub's archive read names for T, "" for none; rc 1: no
# readable answer.
spl_spawn_links_named() {  # T
  local out
  if [[ -n "${SPAWN_PLACE_ARCHIVED_CMD:-}" ]]; then out="$($SPAWN_PLACE_ARCHIVED_CMD "$1" 2>&1)"
  else out="$(spl_lane_hub --fleet "$LANE_FLEET" --archived --topic "$1" 2>&1)"; fi
  jq -er 'if (.lanes | type) == "array" then .topic // "" else error("no answer") end' 2>/dev/null <<<"$out"
}

# The candidates in order, one "<where it is named><TAB><id>" per line.
spl_spawn_links_candidates() {  # ROW BRIEF KEY
  local t
  jq -r '"the row\t\(.discussion // "")"' <<<"$1" 2>/dev/null
  printf 'the caller\t%s\n' "${ASK_DISCUSSION:-}"
  if [[ -n "$2" ]]; then
    spl_spawn_q_brief_topics "$2"
    printf 'the brief\t%s\n' "$(li_discussion_named_in_brief "$2")"
  fi
  t="$(jq -r '.topic // ""' <<<"$1" 2>/dev/null)"
  printf "the ask's topic\t%s\n" "${t#dispatch-}"
  [[ -z "$3" ]] || spl_spawn_q_issue_discussions "$3"
  # last: any dispatch-<topic8> the brief mentions, a weak name (SPL-5144)
  [[ -z "$2" ]] || printf 'the brief\t%s\n' "$(li_discussion_from_brief "$2")"
}

# The enqueue's gate, before anything is filed or queued: ask ID gets the live
# discussion of its row, brief and issue on its hub row (one put, only while
# the row has none), and an ask with no SPAWN_PLACE brief must carry an issue.
# Before, the enqueue read the brief's discussion and left the row without
# it: the Lanes page showed a dash for 30 of 108 rows on 2026-12-23. Sets the
# caller's ASK_DISCUSSION, which the issue filing links, and SPAWN_Q_ROW_KEY.
# One FATAL line and rc 1 when either is missing or the hub did not take it.
spl_spawn_links_row() {  # ID BRIEF PLACE
  local row disc key rc=0 out got
  spl_spawn_links_load || return 1
  [[ "${SPOOL_TEST:-}" != 1 || "${SPAWN_LINKS:-1}" != 0 ]] || return 0
  row="$(jq -c --arg i "$1" 'first(.[] | select(.ask_id == $i)) // empty' <<<"${ASKS_ROWS:-[]}" 2>/dev/null)"
  got="$(spool_ask_journal_get "$1" 2>/dev/null)" || got=""
  # the book was read before ASK_DISCUSSION was put: the journal has the answer
  row="$(jq -c -s '(.[0] // {}) as $b | (.[1] // {}) as $j | $j + $b
    | .discussion = (if ($b.discussion // "") != "" then $b.discussion else ($j.discussion // "") end)' <<<"${row:-"{}"} ${got:-"{}"}" 2>/dev/null)"
  if [[ "$(jq -r '.ask_id // ""' <<<"$row")" != "$1" ]]; then  # an ask put this minute (a work group's) is in neither yet
    row="$(spl_asks_hub_list | jq -c --arg i "$1" 'first(.[] | select(.ask_id == $i)) // empty' 2>/dev/null)"
    [[ -n "$row" ]] || { do_log "FATAL ask ${1:0:8} not queued: the hub did not answer with its row, so its discussion is not known: run it again (SPL-9316)" >&2; return 1; }
  fi
  key="${SPAWN_Q_ROW_KEY:-}"
  [[ -n "$key" || -n "$3" ]] || key="${SPAWN_ISSUE:-}"
  key="$(spl_spawn_links_issue "$row" "$2" "$key")" || {
    [[ -n "$3" ]] || { do_log "FATAL ask ${1:0:8} not queued: $key; an ask with no SPAWN_PLACE takes SPAWN_ISSUE=<KEY> (SPL-9316)" >&2; return 1; }
    key=""; }  # a placed row: spl_spawn_q_issue refuses or files, with its own line
  key="${key#file}"
  disc="$(spl_spawn_links_discussion "$row" "$2" "$key")" || rc=$?
  (( rc == 0 )) || { do_log "FATAL ask ${1:0:8} not queued: $disc$([[ $rc != 2 ]] || echo ': nothing was queued, run it again') (SPL-9316)" >&2; return 1; }
  ASK_DISCUSSION="$disc"
  [[ -n "$3" ]] || SPAWN_Q_ROW_KEY="$key"
  got="$(jq -r '.discussion // ""' <<<"$row")"
  [[ "$got" != "$disc" ]] || return 0
  if (( ${SPL_SPAWN_Q_DRY:-0} )); then do_log "DRY_RUN would put discussion $disc on ask ${1:0:8} (SPL-9316)" >&2; return 0; fi
  if out="$(spl_asks_put_rec "$(jq -c --arg d "$disc" '. + {discussion: $d}' <<<"$row")" 2>&1)"; then
    row="$(jq -c '.asks[0] // empty' <<<"$out" 2>/dev/null)"
    got="$(jq -r '.discussion // ""' <<<"${row:-"{}"}")"
    [[ "$got" != "$disc" ]] || { spl_asks_mirror "[$row]" >&2; do_log "INFO ask ${1:0:8} works for discussion $got, on its row (SPL-9316)" >&2; return 0; }
  fi
  do_log "FATAL ask ${1:0:8} not queued: the hub did not store its live discussion $disc${got:+, the row keeps $got}: $(tail -1 <<<"$out" | cut -c1-200) (SPL-9316)" >&2
  return 1
}
