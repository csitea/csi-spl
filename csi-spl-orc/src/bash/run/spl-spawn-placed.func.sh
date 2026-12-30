#!/bin/bash
#------------------------------------------------------------------------------
# @description Close a spawn request as placed (owner HUM-10, t1 c9beaa77;
# @description rdb 0180): the ask goes done with the reason "placed:
# @description <ID>@<box>", its carrying message leaves the inbox, and its
# @description sender is told on its task "placed: <ID>@<box>". The next one in
# @description line moves up. The placer (do_spl_spawn_place) runs it itself
# @description for a placement it launched; the orchestrator runs it after
# @description placing one the placer handed to it. An R7 seat (a placement
# @description slug ending in -reviewer or -r7) sets <ID>@<box> as the
# @description reviewer of its brief's `Issue:` key (SPL-7202, spec 039).
# @param ASK_ID (required) - the ask id, or its first 8 hex digits
# @param PLACED_AS (required) - the new agent, <ID>@<box>
# @param ASK_BY (optional) - the acting agent, <ID>@<box>; default this machine's orchestrator
# @param ASKS_FLEET ASKS_ENV ASKS_TENANT ASKS_DESK_BOX ASKS_HUB_CMD (optional) - as do_spl_asks_open
# @example ASK_ID=8a70dfd7 PLACED_AS=c-281@box-b ./run -a do_spl_spawn_placed
#------------------------------------------------------------------------------

do_spl_spawn_placed() {
  local as="${PLACED_AS:-}" by id
  [[ "$as" =~ ^[a-zA-Z0-9-]{3,16}@[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "FATAL PLACED_AS must be the new agent, <ID>@<box>, got '$as'"; return 1; }
  spl_spawn_q_init || return 1
  by="$(spl_asks_by)" || return 1
  id="$(spl_spawn_q_resolve)" || return 1
  spl_spawn_placed_close "$id" "$by" "$as" || return
  spl_spawn_placed_record "$REPLY" "$as"
}

# SPL-10219: a review seat placed by hand gets the placer's record of a claude
# seat on a claude author too (spl_spawn_place_review_fallthrough). Never fails.
spl_spawn_placed_record() {  # PLACEMENT AS
  local place="$1" brief pin
  [[ "$place" == *:* && "$2" == c-* ]] || return 0
  declare -F spl_spawn_place_brief >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
  brief="$(spl_spawn_place_brief "${place#*:}")"
  spl_spawn_place_pin_r "${place#*:}"; pin="$REPLY"
  spl_spawn_place_review_fallthrough "$brief" claude "" "$2" "${place#*:}" "$pin" || :
}

# done "placed: AS" on the hub, the sender told, the inbox file archived; an
# R7 seat's issue gets AS as its reviewer (SPL-7202, below). REPLY: its placement.
spl_spawn_placed_close() {  # ID BY AS
  local row rc=0
  row="$(spl_spawn_q_op "done" "$1" "$2" "placed: $3")" || rc=$?
  (( rc == 0 )) || return "$rc"
  spl_spawn_q_reply "$row" "$2" "placed: $3" || do_log "WARN ask ${1:0:8} is placed but its sender was not told"
  spl_asks_archive_msg "$1"
  spl_spawn_reviewer_set "$1" "$(jq -r '.placement // ""' <<<"$row")" "$3"  # SPL-7202: an R7 seat's agent
  do_log "OK ask ${1:0:8} placed: $3"
  REPLY="$(jq -r '.placement // ""' <<<"$row")"
}

# SPL-7202 (spec 039 section Reviewer; owner HUM-10, owner topic 283e1d2c,
# msg 42d8973b: "add a reviewer field to every issue, set when the review is
# queued"): an R7 seat sets the reviewer of the issue its brief's `Issue:`
# line names, the seat's slug at the enqueue and its agent <ID>@<box> once
# placed. An R7 seat is a placement whose slug ends in -reviewer or -r7. A
# bare -review is none: 38 of the 40 dispatch briefs ending -review with an
# Issue: line were language reviews (agy-i18n-review, bg-review), and placed
# after the R7 they would replace its reviewer (R7 review of 0224ad0cd0).
# A panel seat is none either: several sit on one issue. Never the
# desk, never a clear: a write the hub refuses (it takes a member or an agent id, so
# the slug today, rc bad_reviewer) or a failed write is one line and the
# reviewer stays as it was; the enqueue and the placement go on either way.
# A member reviewer (HUM-<n>, SPL-9229; owner msg 25d38f55: "HUMANS MUST be
# able to be the reviewers of issues") is kept: the seat's write says "kept"
# and changes nothing, and so does one whose read of the issue fails.
spl_spawn_reviewer_seat() {  # PLACEMENT -> 0: an R7 seat
  [[ "${1#*:}" =~ -(reviewer|r7)$ ]]
}

spl_spawn_reviewer_set() {  # ID PLACEMENT VALUE
  local place="$2" val="$3" brief key out rc=0
  spl_spawn_reviewer_seat "$place" || return 0
  declare -F spl_spawn_place_brief >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
  declare -F li_filed_at_enqueue >/dev/null || . "$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh" >&2
  brief="$(SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" spl_spawn_place_brief "${place#*:}")"
  ! li_filed_at_enqueue "$brief" || return 0  # SPL-8780: the seat's own issue, not the one it reviews
  key="$(li_key_from_brief "$brief" 2>/dev/null)" ||
    { do_log "WARN ask ${1:0:8}: R7 seat $place has no brief with an Issue: line here: no reviewer set" >&2; return 0; }
  out="$(spl_spawn_reviewer_write "$key" "$val" 2>&1)" || rc=$?
  if (( rc == 0 )) && [[ "$out" == *"kept the member reviewer "* ]]; then
    do_log "INFO ask ${1:0:8}: $key keeps its member reviewer, not set to $val (R7 seat $place, SPL-9229)" >&2
  elif (( rc == 0 )); then
    do_log "INFO ask ${1:0:8}: $key reviewer set to $val (R7 seat $place, SPL-7202)" >&2
  elif [[ "$out" == *bad_reviewer* ]]; then
    do_log "INFO ask ${1:0:8}: the hub takes no reviewer '$val' for $key (a member or an agent id only): left as it is, set at placement (SPL-7202)" >&2
  else
    do_log "WARN ask ${1:0:8}: $key reviewer not set to $val: $(tail -1 <<<"$out" | cut -c1-200)" >&2
  fi
  return 0
}

# spl_spawn_reviewer_write KEY VALUE: `spool issue update --ref KEY --reviewer
# VALUE` through the lease's desk, as spl_spawn_q_issue_get reads. The test
# seam LI_HUB_REVIEWER_CMD <key> <value> stands in for the hub; under
# SPOOL_TEST=1 without it nothing is written (rc 1). Either way the write
# takes at most LI_HUB_TIMEOUT (default 20) seconds: the spool client has no
# HTTP timeout, and a stalled hub would stall the placer's tick here.
spl_spawn_reviewer_write() {  # KEY VALUE
  if [[ -n "${LI_HUB_REVIEWER_CMD:-}" ]]; then
    timeout "${LI_HUB_TIMEOUT:-20}" "$LI_HUB_REVIEWER_CMD" "$1" "$2" </dev/null
    return
  fi
  [[ "${SPOOL_TEST:-}" != 1 ]] || { echo "SPOOL_TEST=1: no hub write" >&2; return 1; }
  spl_spawn_reviewer_bounded "${LI_HUB_TIMEOUT:-20}" spl_spawn_reviewer_hub "$1" "$2" 1 </dev/null
}

# spl_spawn_reviewer_hub KEY VALUE [KEEP]: the desk's `spool issue update`.
# KEEP 1 (an R7 seat's write): a member reviewer HUM-<n> stays (SPL-9229), rc 0
# and one "kept the member reviewer" line; an issue that cannot be read is not
# written, rc 1. Read and write run as the desk's owner, one after the other.
spl_spawn_reviewer_hub() {  # KEY VALUE [KEEP]
  local cur
  declare -F spl_lane_issue_desk >/dev/null || source "$PROJ_PATH/src/bash/run/spl-lane-issue.func.sh"
  spl_spawn_reviewer_moved "$1" "$2" "${3:-0}" && return "$SPAWN_REVIEWER_HOP_RC"
  spl_lane_issue_desk "${SPOOL_ROOT:-/var/spool-hub}" 0 >&2 || return 1
  if [[ "${3:-0}" == 1 ]]; then
    cur="$(RUN_STDOUT_IS_DATA=1 spl_desk_issue_run get --ref "$1" | tail -n 1 |
      jq -er '(.result.issue // .result) | select(type == "object" and has("key")) | "reviewer=" + (.reviewer // "")' 2>/dev/null)" ||
      { echo "the current reviewer of $1 is unreadable: not written" >&2; return 1; }
    [[ ! "${cur#reviewer=}" =~ ^HUM-[0-9]+$ ]] || { echo "kept the member reviewer ${cur#reviewer=} of $1"; return 0; }
  fi
  RUN_STDOUT_IS_DATA=1 spl_desk_issue_run update --ref "$1" --reviewer "$2"
}

# spl_spawn_reviewer_moved KEY VALUE KEEP: 0 when the lease's desk moved and the
# write just re-ran as its owner (do_spl_issue_reviewer_set), whose rc is in
# SPAWN_REVIEWER_HOP_RC; 1 when it runs here. Why (SPL-7251): the placer cron
# runs as the box user and the desk is 0700 under the agent user, so on sat
# 2026-12-04 every R7 placement of the night said "FATAL no seated desk" and
# its reviewer stayed empty. The same hop as do_spl_epic_reopen's.
spl_spawn_reviewer_moved() {  # KEY VALUE KEEP
  # shellcheck disable=SC2034 # ISSUE_*: spl_desk_action_hop passes them by name
  local ENV="${ENV:-}" TENANT_ID="${TENANT_ID:-}" ISSUE_REF="$1" ISSUE_REVIEWER="$2" ISSUE_REVIEWER_KEEP_MEMBER="$3" box hop_to
  spl_lane_issue_where "${SPOOL_ROOT:-/var/spool-hub}" >/dev/null 2>&1 || return 1
  box="${DESK_BOX:-$(spl_desk_box_default)}"
  hop_to="$(spl_desk_action_hop_to "$TENANT_ID" "$box")" || return 1
  SPAWN_REVIEWER_HOP_RC=0
  DRY_RUN=0 spl_desk_action_hop do_spl_issue_reviewer_set "$hop_to" "$TENANT_ID" "$box" "${DESK_AGENT:-}" \
    ISSUE_REF ISSUE_REVIEWER ISSUE_REVIEWER_KEEP_MEMBER || SPAWN_REVIEWER_HOP_RC=$?
}

# spl_spawn_reviewer_bounded SECONDS CMD...: CMD (a function too, which
# timeout(1) cannot run) in its own process group, the whole group killed
# after SECONDS: rc 124 and "timed out after <n>s". Timed out = the watchdog
# ran its kill (rc 0), not "the watchdog is gone": it may still be exiting
# when CMD's wait returns, so once its sleep is over it ignores TERM, and
# our kill of its group cannot turn its rc 0 into 143 (delta R7 of
# dd41cf994c: 3 in 150 timeouts returned 143 with no line). set +e: a
# caller's set -e must not leave the watchdog behind. Job notices go nowhere.
spl_spawn_reviewer_bounded() {
  local t="$1"; shift
  ( exec 3>&2 2>/dev/null; set -m +e
    ( "$@" ) 2>&3 3>&- & p=$!
    ( sleep "$t"; trap '' TERM; kill -TERM -- "-$p" ) >/dev/null 3>&- </dev/null & w=$!
    wait "$p"; rc=$?
    kill -TERM -- "-$w"; wait "$w" && { echo "timed out after ${t}s" >&3; exit 124; }
    exit "$rc" )
}
