#!/bin/bash
#------------------------------------------------------------------------------
# @description Put a spawn request in line (owner HUM-10, t1 c9beaa77; rdb
# @description 0180): the ask goes queued on the hub with its position, and its
# @description sender is told on its task "queued, position N of M, placed when
# @description the box has room". From then on the asks tick never re-raises,
# @description escalates or dead-letters it; the placer (do_spl_spawn_place)
# @description takes it when it is position 1 and the box has room. The
# @description acting orchestrator runs this instead of acking a spawn request
# @description it cannot place now. Enqueueing a queued ask again keeps its
# @description place (and sets a new placement when one is given).
# @description Every request carries its work class (SPL-1817, rdb 0195): the
# @description queue places by class and the placer keeps the bands of the live
# @description lanes; the rule's one home is
# @description csi-spl-doc/doc/md/fleet-rules-index.md.
# @description No queued row without an issue (SPL-8780; owner HUM-10, t1
# @description 2d3c710f msg 03e81620): a SPAWN_PLACE brief with no `Issue:` key
# @description gets its issue filed here, before the row is queued (status todo,
# @description held by the filing desk until the lane is placed; title from its
# @description `Issue-Note: ("...")`, else its heading; its epic, spec, class,
# @description priority and discussion), and the key is written into the brief
# @description and onto the row; the placement links it and files none. An issue
# @description that cannot be filed refuses the ask (one FATAL line, nothing
# @description queued, the brief as it was). An ask queued again keeps its key.
# @description Rows queued before this: do_spl_spawn_queue_issue_backfill.
# @description A SPAWN_PLACE brief with no `Issue:` key names a spec folder on
# @description origin/master (`Spec:` line) and its epic (`Epic: SPL-<n>`, or
# @description the spec's pin), or the ask is not queued (one FATAL line): the
# @description enqueue files its issue, and there is no issue without an
# @description epic and a git spec (owner HUM-10, t1 7a98c2d1 msg 5863d0d6).
# @description An epic that is done, diss or archived on the hub refuses the
# @description ask the same way (SPL-2508): the hub would refuse the lane's
# @description issue under it ("unknown_parent") at launch. An epic the hub
# @description auto-closed (SPL-1729) is reopened instead, never refused (SPL-3060).
# @description A SPAWN_PLACE brief that names no discussion, on an ask whose
# @description topic is no hub topic (a dispatch-<word> task), is refused the
# @description same way, with the placer's "lane refused, no discussion" line
# @description (SPL-5325; the placer's check, spl_spawn_place_no_links).
# @description A SPAWN_PLACE brief whose Discussion:/Topic: line names an id
# @description gets the lane's discussion resolved here (SPL-9039, spec 153
# @description 3.21): the first the hub's lane put takes of those lines,
# @description ASK_DISCUSSION and its Issue: key's discussions, written as the
# @description brief's first Discussion: line; none is one FATAL line naming
# @description the brief and the line, nothing queued.
# @description An ask whose topic (its discussion, else a hub topic or a
# @description dispatch-<topic8> task, plus the hub uuids on the SPAWN_PLACE
# @description brief's Topic:, Discussion: and Ask-Topic: lines, SPL-7234) or
# @description ASK_DISCUSSION is archived on the hub
# @description is refused the same way (SPL-5671), with the placer's read
# @description (spl_spawn_topic_archived): at the head the placer would decline
# @description it (SPL-4955). Re-raise the request on a live task. A read that
# @description fails, or a binary or hub too old for it, queues as before with
# @description one WARN line.
# @description An ask whose topic (as above, plus the SPAWN_PLACE brief's
# @description Ask-Topic:, Discussion: and Topic: lines) or ASK_DISCUSSION is
# @description paused on the hub (spec 179 5.2 row 4, row B4) is refused the
# @description same way, one FATAL line naming who paused it and since when:
# @description a paused discussion gets no new lane. Resume it first. A read
# @description that fails or is too old queues as before with one WARN line;
# @description the placer then holds the row (spl_spawn_place_paused_hold).
# @description SPAWN_AFTER (spec 157 4.2, SPL-5874) makes a dependent row: it
# @description is written into the row's brief as `After: <x>` (+ `After-Delay:`)
# @description and the placer holds the row until <x> has landed on origin/master
# @description (spl-spawn-after.func.sh). An unknown key or slug, a diss key, the
# @description row's own slug or a row with no brief here is refused (one FATAL
# @description line, nothing queued); a hand-written After: line is checked the same.
# @description A SPAWN_PLACE hand pin (hand-<box>-<slug>, <box>hand-<slug>) that
# @description names no known box is refused (one FATAL line naming the known
# @description boxes, nothing queued; SPL-7944, spl_spawn_place_pin_unknown).
# @description SPAWN_BOX names the box a SPAWN_PLACE row must start on, and the
# @description queue keeps no box of its own: the placer reads a row's box only
# @description from its slug's hand pin (spl_spawn_place_pin_r). So SPAWN_BOX
# @description set with a slug that pins another box or none, or with no
# @description SPAWN_PLACE, is refused (one FATAL line naming the box asked for,
# @description the box the slug pins or none, and the slug that pins it,
# @description hand-<box>-<slug>; nothing queued, no brief changed; SPL-9234).
# @description SPAWN_BOX equal to the slug's pin, or unset: as before.
# @description A docs lane on a key it does not own shares it (SPL-6167): a
# @description SPAWN_PLACE brief of kind specs_and_docs with an `Issue: <KEY>`
# @description line and no `Issue-Role:` line gets `Issue-Role: shared`
# @description appended once KEY's card is read from the hub (its scope is never
# @description this placement's lane, which does not exist yet), so the lane
# @description can /exit-clean without closing KEY. A failed card read leaves
# @description the brief as it is, with one WARN line.
# @description The data rule (SPL-7604; owner HUM-10, t1 bc110159, msgs
# @description 6bc5e849, b846aec4): a SPAWN_PLACE of qwen or codex whose kind
# @description is secret or orchestration, or whose brief is under the data
# @description rule (spl_spawn_place_data_rule), is refused (one FATAL line,
# @description nothing queued); claude, grok, mistral and agy may take it.
# @description An R7 seat (a SPAWN_PLACE slug ending in -reviewer or -r7;
# @description a bare -review is a language review, none) sets the reviewer of its brief's `Issue:` key to the
# @description slug (SPL-7202, spec 039 section Reviewer); the placement sets
# @description the agent <ID>@<box>. A refused write leaves the reviewer as it
# @description was (one line) and the ask is queued anyway.
# @description An R7 seat whose SPAWN_PLACE slug ends in -reviewer is refused
# @description (one FATAL line, nothing queued) when its brief holds no line
# @description that asks for the `review: <you>@<box> ... ran: ... | log: ...`
# @description first line: without it the seat's verdict cannot be checked by
# @description do_spl_review_line_check (SPL-8443). SPAWN_HEADER_CHECK=off skips it.
# @description DRY_RUN=1 (SPL-8525) runs every check above and prints what it
# @description would do (the ask, class, flag, placement, its priority and
# @description discussion now) as DRY_RUN lines: nothing is written to the hub
# @description (no queue op, discussion, epic reopen or reviewer), no line into
# @description the brief, the sender is not told. Unset or 0: as before.
# @description No row without a live discussion and an issue (SPL-9316, owner
# @description HUM-10, t1 3830d600 msg 21135251): the discussion
# @description spl_spawn_links_discussion finds is put on the hub row before
# @description anything is filed or queued; none, only archived ones, a hub that
# @description answered for none of them, or an ask with neither SPAWN_PLACE nor
# @description an issue key is refused (one FATAL line).
# @description The queued priority is the discussion's (ASK_DISCUSSION, a
# @description helper's parent's, else the hub's resolve of a dispatch-<topic8>
# @description topic), else 3; the operator workspace's own priority of the
# @description ask, newer write wins (spec 153 3.22.6). The SPAWN_PLACE brief's
# @description first `Priority: N` line (1..5) goes with the queue op (`spool
# @description ask queue --brief`, rdb 0413, SPL-8975): the hub ranks by it
# @description when the discussion has no priority, and by the less urgent of
# @description the two when both are set, so a brief never ranks a row above
# @description its discussion and a P2 brief in a P1 discussion is not a P1.
# @description Only the seat that holds its role queues (SPL-9992, cnf
# @description env.box.role_holder_gate, spl_role_holder_gate): a dispatcher
# @description (002, 003) without the dispatch lease is refused, and an
# @description orchestrator (001) without the orch lease for a row pinned to
# @description another box (one FATAL line naming the holder, nothing queued). A
# @description lane, a human and a cron job are not asked.
# @description A row the hub parks in place of queueing (its discussion is
# @description archived, spec 153 3.44) is told as PARKED with the hub's reason,
# @description never as queued; rc 0, the row is stored and comes back in line
# @description when the discussion is unarchived (SPL-9351).
# @param DRY_RUN (optional) - 1 prints what it would queue and writes nothing; unset (the default) or 0 queues
# @param SPAWN_CLASS (required) - ci (a CI-red fix on trunk), refactor, bug or feature; no default, never guessed
# @param SPAWN_URGENT (optional) - 1: a bug placed even over its band (owner-reported prd breakage; the dispatcher's call)
# @param SPAWN_BYPASS (optional) - the owner message id (a UUID) that explicitly asked for this feature outside the bands; ONLY on the owner's ask, recorded and listed by do_spl_spawn_share. The owner's review-seat GO (SPL_SPAWN_REVIEW_SEAT_GO) also takes a review seat of class refactor or bug (SPL-3349), queued as a feature + bypass, the hub's one flag ahead of the bands (SPL-5638); unset on a review seat (a SPAWN_PLACE slug ending in -reviewer, or a -panel-seat panel seat since SPL-6834; no SPAWN_URGENT) it IS that GO (SPL-3762)
# @param ASK_ID (required) - the ask id, or its first 8 hex digits (do_spl_asks_open prints them)
# @param SPAWN_PLACE (optional) - <vendor>:<slug>: the placer launches it itself, `spawn-window.sh <vendor> auto <workdir> <brief> <slug>`, with the brief file <slug>.md under SPAWN_PLACE_BRIEF_DIR on the orch box. Unset: the placer hands it to the orchestrator when it is next
# @param SPAWN_BOX (optional) - the box the row must start on (local = this box): only checked, never stored; it must be the box SPAWN_PLACE's hand pin names (hand-<box>-<slug> or <box>hand-<slug>), else the ask is refused (SPL-9234); unset (the default): the slug alone decides
# @param SPAWN_KIND (optional) - the lane's task kind (spec 115); unset reads the "Kind:" of the brief <slug>.md. A mistral placement of any kind but specs_and_docs or i18n is refused (owner HUM-10, t1 b61851fb, msg 91bf8278: mistral does docs and reviews only) while cnf env.box.agent_split.mistral_coding_allowed is not true; a mistral placement of a review seat (Kind: review, reviews or code_review, or a -reviewer, -review or panel-seat slug) is refused while env.box.agent_split.mistral_review_allowed is not true (owner HUM-10, t1 91992830, msgs 65a45673 and 591ca574)
# @param ASK_DISCUSSION (optional) - the owner topic the ask works for, a lowercase UUID (spec 150 row B10b): the queue ranks by its priority. The hub fills it while the ask has none, never overwrites; unset, the hub's resolve of a topic dispatch-<topic8> stands
# @param SPAWN_PARENT_LANE (optional) - the agent id (<ID> or <ID>@<box>) of the live lane this is a helper of (spec 153 3.22.9, row Q9): needs SPAWN_PLACE; the parent's priority (its issue's, 1..5) allows cnf env.box.prio_helpers helpers at once (queued or live, counted by the `Parent-Lane:` line of their briefs); at the allowance the ask is refused (one FATAL line, nothing queued), under it the brief gets `Parent-Lane: <ID>` and the ask the parent's discussion
# @param SPAWN_ISSUE (optional) - the issue key of an ask queued with no SPAWN_PLACE (it has no brief to name one); a placed row's key is its brief's
# @param SPAWN_TAKEOVER_OF (optional) - the agent id (<ID> or <ID>@<box>) of the lane this one takes over (a -takeover or -takeover-r<N> lane, SPL-8307): needs SPAWN_PLACE; the brief gets `Takeover-Of: <ID>[@<box>]`, which travels to the lane's lifetime/brief.md, so do_spl_accepted_close also sends the original lane its ACCEPTED when the takeover lands. A brief that already names another lane is refused (one FATAL line, nothing queued)
# @param SPAWN_PARENT_PRIO_CMD (optional) - test seam: <cmd> <issue key> prints that issue's priority; unset reads it from the hub through the desk
# @param SPAWN_AFTER (optional) - an issue key (SPL-123) or a row slug the row waits on: placed only once it has landed on origin/master (an issue key: a commit closing it by the close rule; a slug: its lane's issue so); needs SPAWN_PLACE and its brief here
# @param SPAWN_AFTER_DELAY (optional) - whole minutes after that landing before the row is placed, default 0 (none); the rounds rulebook R16 allows 30
# @param SPAWN_HEADER_CHECK (optional) - the SPAWN_PLACE brief's header lines (spec 193 O3, do_spl_brief_header_check: Issue, Epic, Spec, Kind, Topic): warn (default) logs one WARN naming each missing field and queues; refuse refuses the ask (one FATAL line); off skips it, and the brief contract too
# @param BRIEF_CONTRACT_CHECK (optional) - a coding brief's contract (spec 208 1.2: Inputs, Outputs, Edge cases, Touched modules, Red test): warn, refuse or off, overriding cnf env.box.brief_contract.mode (default warn)
# @param BRIEF_TEXT_CHECK (optional) - the brief's text (spec 157 J7.1, do_spl_brief_header_check): off or refuse, overriding cnf env.box.brief_text.mode
# @param SPAWN_ALLOW_PAUSED_HOLD (optional, internal) - 1: an ask of a paused topic is queued anyway (one INFO line), held by the placer until the resume (spec 179 5.2 row 4); never set by hand
# @param SPAWN_PLACE_PAUSED_CMD (optional, tests) - as do_spl_spawn_place
# @param ASK_BY (optional) - the acting agent, <ID>@<box>; default this machine's orchestrator
# @param ASKS_FLEET ASKS_ENV ASKS_TENANT ASKS_DESK_BOX ASKS_HUB_CMD (optional) - as do_spl_asks_open
# @example ASK_ID=8a70dfd7 SPAWN_CLASS=refactor ./run -a do_spl_spawn_enqueue
# @example DRY_RUN=1 ASK_ID=8a70dfd7 SPAWN_CLASS=bug SPAWN_PLACE=claude:hub-pg-split ASK_DISCUSSION=59f725e4-08ca-4e6e-8490-1902a708eba3 ./run -a do_spl_spawn_enqueue
# @example ASK_ID=8a70dfd7 SPAWN_CLASS=bug SPAWN_PLACE=claude:hub-pg-split ./run -a do_spl_spawn_enqueue
# @example ASK_ID=9d54a51b SPAWN_CLASS=feature SPAWN_PLACE=claude:c002-spec170-b3 SPAWN_AFTER=SPL-5001 SPAWN_AFTER_DELAY=30 ./run -a do_spl_spawn_enqueue
# @example ASK_ID=8a70dfd7 SPAWN_CLASS=feature SPAWN_PLACE=claude:c091-helper-tests SPAWN_PARENT_LANE=c-091 ./run -a do_spl_spawn_enqueue
# @example ASK_ID=8a70dfd7 SPAWN_CLASS=bug ASK_DISCUSSION=59f725e4-08ca-4e6e-8490-1902a708eba3 ./run -a do_spl_spawn_enqueue
# @example ASK_ID=8a70dfd7 SPAWN_CLASS=feature SPAWN_BYPASS=8cb6cc7d-7628-4ac3-be00-86e427bb3487 ./run -a do_spl_spawn_enqueue
# @example ASK_ID=de5714db SPAWN_CLASS=bug SPAWN_BYPASS=994f2257-8ad1-4010-88c8-4f0a16230937 SPAWN_PLACE=agy:c002-ar1-05-agy-r7-reviewer ./run -a do_spl_spawn_enqueue
#------------------------------------------------------------------------------

do_spl_spawn_enqueue() {
  local by id row pos len text rc=0
  SPAWN_ENQUEUE_PARKED=""  # the hub's reason when it parked the row; a caller that reports the row reads it (spl_review_go_lander)
  # SPL-8525: read by the helpers below (dynamic scope); a work group's spl_spawn_q_enqueue never sets it
  local SPL_SPAWN_Q_DRY=0
  case "${DRY_RUN:-}" in
    ""|0) ;;
    1) SPL_SPAWN_Q_DRY=1 ;;
    *) do_log "FATAL DRY_RUN must be 1 (print only) or 0 (unset = 0), got '$DRY_RUN'"; return 1 ;;
  esac
  spl_spawn_q_init || return 1
  spl_spawn_q_role_ok || return 1  # SPL-9992: before any read or write of the hub
  spl_asks_discussion_ok || return 1
  by="$(spl_asks_by)" || return 1
  id="$(spl_spawn_q_resolve)" || return 1
  spl_spawn_q_box_pin_ok "$id" || return 1  # SPL-9234: before any write
  # before the archive read: a helper takes its parent's discussion (spec 153 3.22.9)
  spl_spawn_q_parent "$id" || return 1
  spl_spawn_q_takeover "$id" || return 1
  spl_spawn_q_enqueue_archived "$id" || return 1
  spl_spawn_q_enqueue_paused "$id" || return 1
  # before the queue op: the position it answers ranks by this discussion's priority
  spl_spawn_q_discussion "$id"
  row="$(spl_spawn_q_enqueue "$id" "$by" "${SPAWN_PLACE:-}" "${SPAWN_CLASS:-}" "${SPAWN_URGENT:-0}" "${SPAWN_BYPASS:-}")" || rc=$?
  (( rc == 0 )) || return "$rc"
  (( SPL_SPAWN_Q_DRY == 0 )) || return 0
  pos="$(jq -r '.position // 0' <<<"$row")"
  len="$(jq -r '.queue_len // 0' <<<"$row")"
  text="queued, position $pos of $len, placed when the box has room${SPAWN_AFTER:+ and $SPAWN_AFTER has landed on origin/master} (ask ${id:0:8}; the queue: \`./run -a do_spl_spawn_queue\`)"
  SPAWN_ENQUEUE_PARKED="$(spl_spawn_q_parked "$row")"
  [[ -z "$SPAWN_ENQUEUE_PARKED" ]] || text="PARKED, not in the queue: $SPAWN_ENQUEUE_PARKED (ask ${id:0:8}). It starts only after that discussion is unarchived: the hub then puts it back in the queue by itself"
  # SPAWN_ENQUEUE_TOLD: 0 = the sender was not told; a caller that reports it reads it (spl_review_standing_up)
  # shellcheck disable=SC2034 # read by that caller
  if SPAWN_ENQUEUE_TOLD=1 && ! spl_spawn_q_reply "$row" "$by" "$text"; then
    SPAWN_ENQUEUE_TOLD=0
    do_log "WARN ask ${id:0:8} is $([[ -n "$SPAWN_ENQUEUE_PARKED" ]] && echo parked || echo queued) but its sender was not told"
  fi
}

# Why the hub parked ROW (a queue op's answer: state paused, the reason in
# parked; spec 153 3.44); nothing for a queued row or an older hub's answer.
spl_spawn_q_parked() {  # ROW
  jq -r 'if .state == "paused" then .parked // "" | if . == "" then "the hub parked it and gave no reason" else . end else empty end' <<<"$1"
}

# The one log line of a queue op that went through. "OK ask <id> queued" is
# what dispatchers take as proof, so a parked row never gets it.
spl_spawn_q_enqueue_said() {  # ID CLASS FLAG PLACE ROW
  local why; why="$(spl_spawn_q_parked "$5")"
  if [[ -n "$why" ]]; then do_log "PARKED ask ${1:0:8} ($2${3:+, $3}), not in the queue: $why${4:+, placement $4}" >&2; return 0; fi
  do_log "OK ask ${1:0:8} queued ($2${3:+, $3}): position $(jq -r '.position // 0' <<<"$5") of $(jq -r '.queue_len // 0' <<<"$5")${4:+, placement $4}" >&2
}

# SPL-9992: a role seat queues only while it holds its role
# (spl_role_holder_gate). A row its slug pins to no box, or to this one, is a
# row of this box: an orchestrator queues it without the orch lease too.
spl_spawn_q_role_ok() {
  # shellcheck disable=SC2034 # set by spl_spawn_place_pin_r, kept off the caller
  local own=own REPLY="" PIN_SLUG="" PIN_KNOWN=""
  declare -F spl_role_holder_gate >/dev/null || source "$PROJ_PATH/lib/bash/funcs/spl-desk-lease-gate.func.sh" || return 1
  if [[ -n "${SPAWN_PLACE:-}" ]]; then
    declare -F spl_spawn_place_pin_r >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
    SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" SPAWN_PLACE_ONLY_BOX="" spl_spawn_place_pin_r "${SPAWN_PLACE#*:}"
    [[ -z "$REPLY" || "$REPLY" == "$ASKS_BOX" ]] || own=""
  fi
  spl_role_holder_gate do_spl_spawn_enqueue "$own"
}

# SPL-9234: SPAWN_BOX is no field of the queue: the placer starts a row on
# the box its SPAWN_PLACE slug's hand pin names (spl_spawn_place_pin_r, the
# one parse, so a box id with dashes reads whole) or, unpinned, on the box
# its pick chooses. An enqueue with SPAWN_BOX=deb and a hand-sat- slug said
# OK and the row stayed pinned to sat (row 4a354216, 2026-12-23). So a
# SPAWN_BOX the slug does not pin is refused here, before anything is
# written: one FATAL line with the box asked for, the box the slug pins (or
# none) and the slug that would pin it. local is this box (ASKS_BOX).
spl_spawn_q_box_pin_ok() {  # ID
  [[ -n "${SPAWN_BOX:-}" ]] || return 0
  local want="$SPAWN_BOX" place="${SPAWN_PLACE:-}" pin bare
  [[ "$want" != local || -z "${ASKS_BOX:-}" ]] || want="$ASKS_BOX"
  if [[ -z "$place" ]]; then
    do_log "FATAL ask ${1:0:8} not queued: SPAWN_BOX=$want is never stored on the row and no SPAWN_PLACE slug pins it: queue it as SPAWN_PLACE=<vendor>:hand-$want-<slug> (SPL-9234)" >&2
    return 1
  fi
  declare -F spl_spawn_place_pin_r >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" SPAWN_PLACE_ONLY_BOX="" spl_spawn_place_pin_r "${place#*:}"
  pin="$REPLY" bare="$PIN_SLUG"
  [[ "$pin" != "$want" ]] || return 0
  do_log "FATAL ask ${1:0:8} not queued: SPAWN_BOX=$want, but SPAWN_PLACE=$place pins ${pin:-none}; the placer takes the box from the slug only, so pin it as SPAWN_PLACE=${place%%:*}:hand-$want-$bare (SPL-9234)" >&2
  return 1
}

# SPL-10169 (spec 157 4.25): a brief with a "Box-only: <box>" line is queued
# only with a slug hand-pinned to that box, the one thing the placer reads the
# box from. One FATAL line says how to fix it; nothing is written before it.
spl_spawn_q_box_only_ok() {  # ID PLACEMENT
  # shellcheck disable=SC2034 # read or set by spl_spawn_place_pin_r, kept off the caller
  local REPLY PIN_SLUG PIN_KNOWN only fix SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" SPAWN_PLACE_ONLY_BOX=""
  spl_spawn_place_box_only_r "${2#*:}"; only="$REPLY"
  spl_spawn_place_pin_r "${2#*:}"
  [[ -n "$only" && "$only" != "$REPLY" ]] || return 0
  if [[ "$only" == *[\ ?]* ]]; then fix='keep one line "Box-only: <box>" with one box id'
  else fix="queue it as SPAWN_PLACE=${2%%:*}:hand-$only-$PIN_SLUG, or correct the line"; fi
  do_log "FATAL ask ${1:0:8} not queued: its brief says \"Box-only: $only\", but SPAWN_PLACE=$2 pins ${REPLY:-none}: $fix (SPL-10169)" >&2
  return 1
}

# SPL-8307: SPAWN_TAKEOVER_OF=<ID>[@<box>] records which lane a takeover
# lane takes over, as a `Takeover-Of:` line of its brief (the brief is the one
# record that travels with the lane, to lifetime/brief.md on any box). The
# original may be retired already (an R7 FAIL retires its author), so its
# liveness is not checked here: do_spl_accepted_close checks it at the land.
spl_spawn_q_takeover() {  # ID
  [[ -n "${SPAWN_TAKEOVER_OF:-}" ]] || return 0
  local id="$1" of="$SPAWN_TAKEOVER_OF" brief
  [[ "$of" =~ ^[acgmoqu]-[0-9]{3}(@[A-Za-z0-9][A-Za-z0-9._-]*)?$ ]] || { spl_spawn_q_takeover_no "$id" "SPAWN_TAKEOVER_OF must be an agent id <ID> or <ID>@<box>"; return 1; }
  [[ -n "${SPAWN_PLACE:-}" ]] || { spl_spawn_q_takeover_no "$id" "a takeover needs SPAWN_PLACE (its own brief carries the link)"; return 1; }
  declare -F spl_spawn_place_brief >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
  brief="$(SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" spl_spawn_place_brief "${SPAWN_PLACE#*:}")"
  [[ -n "$brief" ]] || { spl_spawn_q_takeover_no "$id" "no brief for placement $SPAWN_PLACE"; return 1; }
  ! grep -qiE '^Takeover-Of: *' "$brief" || grep -qixE "Takeover-Of: *$of *" "$brief" ||
    { spl_spawn_q_takeover_no "$id" "brief $brief names another lane ($(grep -m1 -iE '^Takeover-Of:' "$brief"))"; return 1; }
  if (( ${SPL_SPAWN_Q_DRY:-0} )); then
    do_log "DRY_RUN ask ${id:0:8} would take over lane $of: Takeover-Of: $of not written into $brief" >&2
    return 0
  fi
  grep -qixE "Takeover-Of: *$of *" "$brief" ||
    { { [[ ! -s "$brief" || -z "$(tail -c1 "$brief")" ]] || printf '\n'; printf 'Takeover-Of: %s\n' "$of"; } >>"$brief"; } ||
    { spl_spawn_q_takeover_no "$id" "cannot write Takeover-Of: $of into $brief"; return 1; }
  do_log "INFO ask ${id:0:8} takes over lane $of: Takeover-Of: $of in $brief (do_spl_accepted_close also accepts $of on the land)" >&2
}

# One FATAL line: ask ID is not queued as a takeover, and WHY.
spl_spawn_q_takeover_no() {  # ID WHY
  do_log "FATAL ask ${1:0:8} not queued: takeover of $SPAWN_TAKEOVER_OF: $2 (SPL-8307)" >&2
}

# ASK_DISCUSSION onto an ask the hub already has (spec 150 row B10b): the put
# fills it while the row has none, and the answer goes to the journal (a direct
# put, not the sync's replay: a queued ask has no op to replay). Never fails the
# enqueue: the ask is queued at the priority it has, and the WARN says so.
spl_spawn_q_discussion() {  # ID
  [[ -n "${ASK_DISCUSSION:-}" ]] || return 0
  local rec out row got
  if (( ${SPL_SPAWN_Q_DRY:-0} )); then
    do_log "DRY_RUN would put discussion $ASK_DISCUSSION on ask ${1:0:8} (the hub fills it while the row has none)" >&2
    return 0
  fi
  rec="$(spool_ask_journal_get "$1")" || { do_log "WARN ask ${1:0:8} is not in this machine's journal: discussion not set" >&2; return 0; }
  rec="$(jq -c --arg d "$ASK_DISCUSSION" '. + {discussion: $d}' <<<"$rec")"
  if ! out="$(spl_asks_put_rec "$rec" 2>&1)"; then
    do_log "WARN the hub did not take the discussion of ask ${1:0:8} (run this enqueue again): $(tail -1 <<<"$out" | cut -c1-200)" >&2
    return 0
  fi
  row="$(jq -c '.asks[0] // empty' <<<"$out" 2>/dev/null)"
  [[ -n "$row" ]] || { do_log "WARN the hub's put answer of ask ${1:0:8} has no row" >&2; return 0; }
  spl_asks_mirror "[$row]" >&2
  got="$(jq -r '.discussion // ""' <<<"$row")"
  if [[ -z "$got" ]]; then
    do_log "WARN the hub did not store the discussion of ask ${1:0:8} (an older hub?)" >&2
  elif [[ "$got" != "$ASK_DISCUSSION" ]]; then
    do_log "WARN ask ${1:0:8} keeps its discussion ${got:0:8}: a set one is never overwritten" >&2
  fi
  return 0
}

# Spec 153 3.22.9 (row Q9, case C125; decided O3 = A: a lower number gets
# more): a lane may queue helper lanes up to an allowance by its priority,
# cnf env.box.prio_helpers. SPAWN_PARENT_LANE=<ID>[@<box>] names the parent,
# a live lane of the lane map; its issue's priority (1..5, the hub's 5 when
# unset) picks the allowance, and its open helpers are the briefs whose
# `Parent-Lane: <ID>` line names it and whose row is queued or placing, or
# whose lane is live. At the allowance the ask is refused with the numbers;
# under it the brief gets that line and the ask the parent's discussion, so
# the helper follows the parent's priority. A helper is a normal request: its
# own brief, issue and lane. Every read that fails refuses (if-else, never a
# guess): a helper that cannot be counted is not queued.
spl_spawn_q_parent() {  # ID
  [[ -n "${SPAWN_PARENT_LANE:-}" ]] || return 0
  local id="$1" par="${SPAWN_PARENT_LANE%@*}" box="" brief lanes row topic key prio allow open n
  [[ "$SPAWN_PARENT_LANE" != *@* ]] || box="${SPAWN_PARENT_LANE#*@}"
  [[ "$par" =~ ^[acgmoqu]-[0-9]{3}$ ]] || { spl_spawn_q_parent_no "$id" "SPAWN_PARENT_LANE must be an agent id <ID> or <ID>@<box>"; return 1; }
  [[ -n "${SPAWN_PLACE:-}" ]] || { spl_spawn_q_parent_no "$id" "a helper needs SPAWN_PLACE (its own brief and lane)"; return 1; }
  declare -F spl_spawn_place_brief >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
  brief="$(SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" spl_spawn_place_brief "${SPAWN_PLACE#*:}")"
  [[ -n "$brief" ]] || { spl_spawn_q_parent_no "$id" "no brief for placement $SPAWN_PLACE"; return 1; }
  ! grep -qiE '^Parent-Lane: *' "$brief" || grep -qixE "Parent-Lane: *$par *" "$brief" ||
    { spl_spawn_q_parent_no "$id" "brief $brief names another parent ($(grep -m1 -iE '^Parent-Lane:' "$brief"))"; return 1; }
  lanes="$(spl_spawn_q_parent_lanes)" || { spl_spawn_q_parent_no "$id" "the lane map could not be read from the hub"; return 1; }
  row="$(jq -c --arg p "$par" --arg b "$box" 'first(.[] | select(.agent_id == $p and ($b == "" or .agent_box == $b))) // empty' <<<"$lanes")"
  [[ -n "$row" ]] || { spl_spawn_q_parent_no "$id" "no live lane $SPAWN_PARENT_LANE in the lane map"; return 1; }
  topic="$(jq -r '.topic // ""' <<<"$row")"; key="$(jq -r '.issue_key // ""' <<<"$row")"
  [[ "$key" =~ ^[A-Z][A-Z0-9]*-[0-9]+$ ]] || { spl_spawn_q_parent_no "$id" "the parent lane has no issue (issue_key '${key}'), so no priority"; return 1; }
  prio="$(spl_spawn_q_parent_prio "$key")" || { spl_spawn_q_parent_no "$id" "the priority of its issue $key could not be read"; return 1; }
  allow="$(P="$prio" yq -r '.env.box.prio_helpers[env(P)] // ""' "${SPAWN_PLACE_CNF:-$APP_PATH/csi-spl-cnf/csi-spl/all.env.yaml}" 2>/dev/null)"
  [[ "$allow" =~ ^[0-9]+$ ]] || { spl_spawn_q_parent_no "$id" "cnf env.box.prio_helpers has no number for priority $prio"; return 1; }
  open="$(set -o pipefail; spl_spawn_q_parent_open "$par" "$brief" "$lanes" | sort)" || { spl_spawn_q_parent_no "$id" "the spawn queue could not be read from the hub"; return 1; }
  n="$(grep -c . <<<"$open")"
  (( n < allow )) || { spl_spawn_q_parent_no "$id" "the parent is at priority $prio, which allows $allow helper(s) at once (cnf env.box.prio_helpers), and has $n open${open:+: $(tr '\n' ' ' <<<"$open" | sed 's/ $//')}"; return 1; }
  if [[ "$topic" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]; then
    [[ -z "${ASK_DISCUSSION:-}" || "$ASK_DISCUSSION" == "$topic" ]] ||
      { spl_spawn_q_parent_no "$id" "ASK_DISCUSSION $ASK_DISCUSSION is not the parent's discussion $topic: a helper works for its parent's"; return 1; }
    ASK_DISCUSSION="$topic"
  fi
  if (( ${SPL_SPAWN_Q_DRY:-0} )); then
    do_log "DRY_RUN ask ${id:0:8} would be helper $((n + 1)) of $allow of lane $par (priority $prio): Parent-Lane: $par not written into $brief" >&2
    return 0
  fi
  grep -qixE "Parent-Lane: *$par *" "$brief" ||
    { { [[ ! -s "$brief" || -z "$(tail -c1 "$brief")" ]] || printf '\n'; printf 'Parent-Lane: %s\n' "$par"; } >>"$brief"; } ||
    { spl_spawn_q_parent_no "$id" "cannot write Parent-Lane: $par into $brief"; return 1; }
  do_log "INFO ask ${id:0:8} is helper $((n + 1)) of $allow of lane $par (priority $prio, cnf env.box.prio_helpers)${ASK_DISCUSSION:+, with its discussion ${ASK_DISCUSSION:0:8}}: Parent-Lane: $par in $brief" >&2
}

# One FATAL line: ask ID is not queued as a helper, and WHY.
spl_spawn_q_parent_no() {  # ID WHY
  do_log "FATAL ask ${1:0:8} not queued: helper of $SPAWN_PARENT_LANE: $2 (spec 153 3.22.9)" >&2
}

# The live lanes of the lane map, as a JSON array; rc 1 when the hub did not
# answer (a local-only map would miss a parent or a helper on another box).
# SPAWN_SHARE_LANES_CMD is the share's lane map seam (spl_spawn_share_lanes).
spl_spawn_q_parent_lanes() {
  local out
  if [[ -n "${SPAWN_SHARE_LANES_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    out="$($SPAWN_SHARE_LANES_CMD 2>/dev/null)"
  else
    out="$(LANE_FORMAT=json timeout "${SPAWN_SHARE_TIMEOUT:-90}" bash "$PROJ_PATH/run" -a do_spl_lane_map 2>/dev/null | grep -E '^\{' | tail -1)"
  fi
  jq -e -c 'select((.hub // "ok") == "ok") | [.lanes[] | select(.state == "live")]' <<<"$out" 2>/dev/null
}

# The priority 1..5 of issue KEY: SPAWN_PARENT_PRIO_CMD <key> (tests), else
# the hub's issue get (0 or none = the hub's default 5); rc 1 when unread.
spl_spawn_q_parent_prio() {  # KEY
  local p
  if [[ -n "${SPAWN_PARENT_PRIO_CMD:-}" ]]; then
    p="$(timeout "${LI_HUB_TIMEOUT:-20}" "$SPAWN_PARENT_PRIO_CMD" "$1" 2>/dev/null </dev/null)" || return 1
  else
    p="$(spl_spawn_q_issue_get "$1" | jq -r '.priority // 0' 2>/dev/null)" || return 1
  fi
  [[ "$p" =~ ^[0-5]$ ]] || return 1
  (( p > 0 )) || p=5
  printf '%s\n' "$p"
}

# The open helpers of lane PARENT, one brief name per line: each brief of the
# briefs dir with `Parent-Lane: PARENT`, but OWN (the brief being queued),
# whose row is queued or placing (its placement names that brief) or whose
# lane is live (its branch is <ID>-<slug of that brief>). A placed row and its
# live lane are one helper. rc 1 when the queue could not be read.
spl_spawn_q_parent_open() {  # PARENT OWN LANES
  local d="${SPAWN_PLACE_BRIEF_DIR:-${SPOOL_ROOT:-/var/spool-hub}/dispatch/briefs}" rows f slug
  local -A kid=() one=()
  while IFS= read -r f; do
    [[ -n "$f" && "$f" != "$2" ]] && kid["$f"]=1
  done < <(grep -lixE "Parent-Lane: *$1 *" "$d"/*.md 2>/dev/null)
  (( ${#kid[@]} )) || return 0
  rows="$(spl_spawn_q_rows)" || return 1
  while IFS= read -r slug; do
    [[ -n "$slug" ]] || continue
    f="$(spl_spawn_place_brief "$slug")"
    [[ -n "$f" && -n "${kid[$f]:-}" && -z "${one[$f]:-}" ]] || continue
    one["$f"]=1; basename "$f" .md
  done < <(jq -r '.[] | .placement // "" | sub("^[^:]*:"; "")' <<<"$rows" 2>/dev/null
    jq -r '.[] | (.branch // "") as $b | (.agent_id + "-") as $p | if ($b | startswith($p)) then $b[($p | length):] else "" end' <<<"$3" 2>/dev/null)
}

# One ask into the queue: the checks, the hub's queue op, the bypass record;
# the hub's row on stdout, the log on stderr. The one path every queue row
# takes: a single enqueue, and each row a work group feeds
# (spl-spawn-group-put.func.sh; a single ask is a group of one row, width 1).
# The queue op of spl_spawn_q_enqueue (SPL-8520): with a brief, the row also
# gets its Issue: key and the brief as a hub blob, so a placer on any box
# reads it (spl_spawn_brief_fetch). A hub or desk binary that refuses them
# (too old, or the upload failed) queues the row without them, one WARN line;
# a closed ask (rc 3) is not retried.
spl_spawn_q_enqueue_op() {  # ID BY PLACE CLASS FLAG BYPASS_MSG [BRIEF]
  local key="" rc=0
  [[ -z "${7:-}" ]] || key="$(li_key_from_brief "$7" 2>/dev/null)" || key=""
  [[ -n "${7:-}" ]] || { spl_spawn_q_op queue "$1" "$2" "" "$3" "$4" "$5" "$6" "${SPAWN_Q_ROW_KEY:-}"; return; }
  spl_spawn_q_op queue "$1" "$2" "" "$3" "$4" "$5" "$6" "$key" "$7" || rc=$?
  (( rc == 1 )) || return "$rc"
  if [[ -n "$key" ]]; then  # SPL-8780: a refused blob must not cost the row its issue
    do_log "WARN ask ${1:0:8}: the hub did not take its issue key with its brief blob: trying the key alone" >&2
    rc=0; spl_spawn_q_op queue "$1" "$2" "" "$3" "$4" "$5" "$6" "$key" || rc=$?
    (( rc == 1 )) || return "$rc"
  fi
  do_log "WARN ask ${1:0:8}: the hub did not take its issue key and brief blob: queued without them (a placer on another box cannot read the brief)" >&2
  spl_spawn_q_op queue "$1" "$2" "" "$3" "$4" "$5" "$6"
}

spl_spawn_q_enqueue() {  # ID BY PLACE CLASS URGENT(0|1) BYPASS_MSG
  # bymsg, never msg: the run's do_log sets a GLOBAL msg, which would overwrite a local msg here (SPL-3762)
  local id="$1" by="$2" place="$3" class="$4" bymsg="$6" flag="" seat="" row rc=0
  [[ -z "$place" || "$place" =~ ^[a-z]{2,16}:[a-z0-9][a-z0-9._-]{0,63}$ ]] ||
    { do_log "FATAL SPAWN_PLACE must be <vendor>:<slug> (lowercase), got '$place'" >&2; return 1; }
  spl_spawn_enqueue_mistral_ok "$place" >&2 || return 1
  spl_spawn_enqueue_data_rule_ok "$place" >&2 || return 1
  [[ "$class" =~ ^(ci|refactor|bug|feature)$ ]] ||
    { do_log "FATAL SPAWN_CLASS must be ci, refactor, bug or feature (got '$class'; no default: classify the request)" >&2; return 1; }
  declare -F spl_spawn_after_enqueue >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-after.func.sh"
  [[ -n "$place" ]] || spl_spawn_after_enqueue "$id" "" "" || return 1
  [[ "$5" == 1 ]] && flag=urgent
  declare -F spl_spawn_links_row >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-links.func.sh"
  local ASK_DISCUSSION="${ASK_DISCUSSION:-}" SPAWN_Q_ROW_KEY="${SPAWN_Q_ROW_KEY:-}"  # this row's only (SPL-9316)
  [[ -n "$place" ]] || spl_spawn_links_row "$id" "" "" || return 1
  local ciseat=""; spl_spawn_q_ci_seat "$id" "$place" "$class" "$bymsg" && { ciseat=1; bymsg=""; }  # SPL-8893
  if [[ -z "$ciseat" && -z "$bymsg" && "$5" != 1 ]] && spl_spawn_q_review_seat_go "$place" "$SPL_SPAWN_REVIEW_SEAT_GO" "${SPAWN_KIND:-}"; then
    bymsg="$SPL_SPAWN_REVIEW_SEAT_GO"  # SPL-3762: the standing GO, as SPAWN_BYPASS=<GO> would record it
    do_log "INFO ask ${id:0:8} is a review seat ($place) with no SPAWN_BYPASS: the standing review-seat GO ${bymsg:0:8} applies" >&2
  fi
  if [[ -n "$bymsg" ]]; then
    [[ "$bymsg" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] ||
      { do_log "FATAL SPAWN_BYPASS must be the owner's message id (a full lowercase UUID), got '$bymsg'" >&2; return 1; }
    flag=bypass
  fi
  [[ "$flag" != bypass || "$class" == feature ]] || ! spl_spawn_q_review_seat_go "$place" "$bymsg" "${SPAWN_KIND:-}" || seat=1
  [[ "$flag" != urgent || "$class" == bug ]] || { do_log "FATAL SPAWN_URGENT goes with SPAWN_CLASS=bug only" >&2; return 1; }
  [[ "$flag" != bypass || "$class" == feature || -n "$seat" ]] ||
    { do_log "FATAL SPAWN_BYPASS goes with SPAWN_CLASS=feature only (the review-seat GO ${SPL_SPAWN_REVIEW_SEAT_GO:0:8} also takes a review seat: a SPAWN_PLACE slug ending in -reviewer, or a panel seat -panel-seat[-<n>|-<vendor>[-<suffix>]])" >&2; return 1; }
  [[ -z "$bymsg" || "$5" != 1 ]] || { do_log "FATAL SPAWN_URGENT and SPAWN_BYPASS exclude each other" >&2; return 1; }
  if [[ -n "$seat" ]]; then  # the hub flags bypass on a feature only (rdb 0195): an unflagged seat sat at its class's place (SPL-5638)
    do_log "INFO ask ${id:0:8} is a $class review seat ($place): queued as feature + bypass on the review-seat GO ${bymsg:0:8} (SPL-5638)" >&2
    class=feature
  fi
  if [[ -n "$place" ]]; then  # the lane's issue is filed from this brief, below (SPL-8780)
    . "$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh" >&2 || return 1
    declare -F spl_spawn_place_brief >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
    local unpin; unpin="$(SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" spl_spawn_place_pin_unknown "$place")" &&
      { do_log "FATAL SPAWN_PLACE=$place refused: its hand pin $unpin (SPL-7944)" >&2; return 1; }
    local brief; brief="$(SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" spl_spawn_place_brief "${place#*:}")"
    spl_spawn_q_box_only_ok "$id" "$place" || return 1  # SPL-10169
    [[ -z "$brief" ]] || LI_REFUSED="ask not queued" li_brief_epic_spec "$brief" >/dev/null || return 1
    [[ -z "$brief" ]] || spl_spawn_q_enqueue_header "$brief" || return 1  # spec 193 O3
    [[ -z "$brief" ]] || spl_spawn_q_enqueue_review_line "$place" "$brief" || return 1  # SPL-8443
    [[ -z "$brief" ]] || spl_spawn_q_enqueue_author_summary "$place" "$brief" || return 1  # spec 208 part 9
    [[ -z "$brief" ]] || { place="$(spl_spawn_q_enqueue_cross "$place" "$brief")" || return 1; }  # SPL-10219
    local closed; closed="$([[ -z "$brief" ]] || li_brief_epic_closed "$brief")"
    [[ "$closed" != *$'\t'auto-closed ]] || { spl_spawn_q_enqueue_reopen "$brief" "${place#*:}" "${closed%$'\t'auto-closed}"; closed=""; }
    [[ -z "$closed" ]] || { do_log "FATAL ask not queued: $closed" >&2; return 1; }
    [[ -z "$brief" ]] || spl_spawn_q_enqueue_links "$id" "$brief" || return 1
    [[ -z "$brief" ]] || spl_spawn_q_enqueue_discussion "$id" "$brief" || return 1  # SPL-9039
    spl_spawn_links_row "$id" "$brief" "$place" || return 1  # SPL-9316: a live discussion, on the hub row
    # After:, Issue-Role: and the row's issue (SPL-8780), under one lock, all or nothing
    declare -F spl_spawn_q_enqueue_brief >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-queue-issue.func.sh"
    spl_spawn_q_issue_load && spl_spawn_q_issue_locked spl_spawn_q_enqueue_brief "$id" "$by" "$place" "$brief" || return  # 3 = closed
  fi
  if (( ${SPL_SPAWN_Q_DRY:-0} )); then  # before the queue op: no row, no issue key, no brief blob (SPL-8520) on the hub
    spl_spawn_q_enqueue_dry "$id" "$by" "$place" "$class" "$flag" "$bymsg"
    return
  fi
  row="$(spl_spawn_q_enqueue_op "$id" "$by" "$place" "$class" "$flag" "$bymsg" "${brief:-}")" || rc=$?
  (( rc == 0 )) || return "$rc"
  if [[ "$flag" == bypass ]]; then
    local what="feature "; [[ -z "$seat" ]] || what="review-seat "
    spl_spawn_share_bypass_record "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$id" "$bymsg" "$by" "$(jq -r '.summary // ""' <<<"$row")" ||
      do_log "WARN the bypass of ask ${id:0:8} is not in the local bypass log" >&2
    do_log "INFO ask ${id:0:8} is a ${what}BYPASS on owner msg ${bymsg:0:8}: recorded, listed by do_spl_spawn_share${seat:+, placed ahead of the bands}" >&2
  fi
  if [[ -n "$place" ]]; then  # SPL-7202: an R7 seat's slug, the reviewer until it is placed
    declare -F spl_spawn_reviewer_set >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-placed.func.sh"
    spl_spawn_reviewer_set "$id" "$place" "${place#*:}"
  fi
  spl_spawn_q_enqueue_said "$id" "$class" "$flag" "$place" "$row"
  printf '%s\n' "$row"
}

# SPL-10219: the placement a review seat queues as, on stdout. PLACE as it is,
# unless its vendor wrote the change (spl_spawn_place_review_same): then the
# first vendor of the review precedence that is in, one INFO line; every
# vendor out: as it is, the placer judges again. An R7 seat whose brief names a
# 40-hex sha to review but no author, neither an "Author:" line nor a lane id,
# is refused.
spl_spawn_q_enqueue_cross() {  # PLACE BRIEF
  local v="${1%%:*}" slug="${1#*:}" to
  if [[ "$slug" == *-reviewer ]] && grep -qE '\b[0-9a-f]{40}\b' "$2" && ! grep -qiE '^Author:' "$2" && [[ -z "$(spl_spawn_place_authors "$2")" ]]; then
    do_log "FATAL ask not queued: R7 seat $1: brief $2 has no 'Author: <ID>@<box>' line, so its vendor cannot be checked against the author's (SPL-10219)" >&2
    return 1
  fi
  if spl_spawn_place_review_any "$2" && spl_spawn_place_review_same "$2" "$v"; then
    spl_spawn_place_pin_r "$slug"
    to="$(spl_spawn_place_review_pick "$2" "" "$REPLY")" || to="$v"
    [[ "$to" == "$v" ]] || do_log "INFO review seat $1: $v wrote the change, queued as $to, the next vendor of the review precedence (SPL-10219)" >&2
    v="$to"
  fi
  printf '%s:%s\n' "$v" "$slug"
}

# spl_spawn_after_enqueue (spec 157 4.2), which writes SPAWN_AFTER into
# BRIEF; under DRY_RUN=1 (SPL-8525) it checks and writes a throwaway copy.
spl_spawn_q_enqueue_after() {  # ID PLACE BRIEF
  if (( ! ${SPL_SPAWN_Q_DRY:-0} )) || [[ -z "${SPAWN_AFTER:-}" || -z "$3" ]]; then spl_spawn_after_enqueue "$@"; return; fi
  local copy rc=0
  copy="$(mktemp)" && cp "$3" "$copy" || { rm -f "$copy"; do_log "FATAL DRY_RUN: no copy of brief $3 to check SPAWN_AFTER on" >&2; return 1; }
  spl_spawn_after_enqueue "$1" "$2" "$copy" || rc=$?
  rm -f "$copy"
  (( rc != 0 )) || do_log "DRY_RUN would write After: $SPAWN_AFTER${SPAWN_AFTER_DELAY:+ (After-Delay: $SPAWN_AFTER_DELAY)} into $3" >&2
  return "$rc"
}

# SPL-8525: DRY_RUN=1 of do_spl_spawn_enqueue, every check passed: one line
# with what the queue op would write, and the row's priority and discussion
# as the hub's book holds them now (else the journal's), nothing written. The
# priority is the discussion's, else 3 (fleet-rules-index.md, the spawn queue
# row); no line of the brief sets it.
spl_spawn_q_enqueue_dry() {  # ID BY PLACE CLASS FLAG BYPASS_MSG
  local row prio disc
  row="$(jq -c --arg i "$1" 'first(.[] | select(.ask_id == $i)) // empty' <<<"${ASKS_ROWS:-[]}" 2>/dev/null)"
  [[ -n "$row" ]] || row="$(spool_ask_journal_get "$1" 2>/dev/null)"
  prio="$(jq -r '"\(.priority // 3) (\(.priority_source // "default"))"' <<<"${row:-"{}"}" 2>/dev/null)"
  disc="$(jq -r '.discussion // ""' <<<"${row:-"{}"}" 2>/dev/null)"
  [[ -n "$disc" || -z "${ASK_DISCUSSION:-}" ]] || disc="$ASK_DISCUSSION (would be set)"
  do_log "DRY_RUN ask ${1:0:8} would be queued by $2: class $4${5:+, $5${6:+ on owner msg ${6:0:8}}}, placement ${3:-none}, priority ${prio:-3 (default)}, discussion ${disc:-none}; nothing written to the hub or the brief, the sender not told" >&2
}

# Spec 193 4.7 O3 (row B7): the placed brief's header lines, checked by
# do_spl_brief_header_check (spl-brief-header-check.func.sh) against the cnf
# kinds (SPAWN_PLACE_CNF, as the mistral check reads them). SPAWN_HEADER_CHECK
# =refuse refuses the ask with its one FATAL line naming every missing field;
# warn, the default until the dispatcher's GO (on 2026-12-02 28 of the 48
# queued briefs lacked a field, 27 of them only Issue:, whose issue the enqueue
# files since SPL-8780), logs one WARN and queues; off skips it.
spl_spawn_q_enqueue_header() {  # BRIEF
  local mode="${SPAWN_HEADER_CHECK:-warn}" cnf out
  [[ "$mode" =~ ^(warn|refuse|off)$ ]] || { do_log "FATAL SPAWN_HEADER_CHECK must be warn, refuse or off, got '$mode'" >&2; return 1; }
  [[ "$mode" != off ]] || return 0
  declare -F spl_brief_header_missing >/dev/null || source "$PROJ_PATH/src/bash/run/spl-brief-header-check.func.sh"
  cnf="${SPAWN_PLACE_CNF:-$(spl_brief_header_cnf)}"
  if [[ "$mode" == refuse ]]; then spl_brief_header_refuse "$1" "$cnf" "ask not queued, brief header (spec 193 O3)" || return 1
  elif ! out="$(spl_brief_header_missing "$1" "$cnf")"; then
    do_log "WARN brief header (spec 193 O3, SPAWN_HEADER_CHECK=warn): brief $1: $(paste -sd';' <<<"$out" | sed 's/;/; /g')" >&2
  fi
  # spec 208 1.2 (SPL-9259): a coding brief's contract, its own cnf switch
  # (env.box.brief_contract.mode, warn until the dispatch holder's GO); a NEW
  # row only: the placer never reads it, so a queued row is placed as before
  spl_brief_contract_gate "$1" "$cnf" "ask not queued, brief contract (spec 208 1.2)" || return 1
  # spec 157 J7.1 (SPL-9995): the text itself, its own cnf switch (env.box.brief_text.mode)
  spl_brief_text_gate "$1" "$cnf" "ask not queued, brief text (spec 157 J7.1)"
}

# SPL-8443: an R7 seat (a placement slug ending in -reviewer) whose brief
# does not ask for the `review: <you>@<box> <vendor> PASS|FAIL <sha> ran: ...
# | read: ... | log: ...` first line sends a verdict do_spl_review_line_check
# cannot verify, and the round is redone (c-382 SPL-8435, c-388 SPL-8422 r2 on
# 2026-12-18; n=2, a brief with the line got a checked one back, n=1). Such a
# brief is refused here, while its writer can add the line. Any other slug,
# and SPAWN_HEADER_CHECK=off (a restore of a row checked at its first
# enqueue), is not read.
spl_spawn_q_enqueue_review_line() {  # PLACE BRIEF
  [[ "${1#*:}" == *-reviewer && "${SPAWN_HEADER_CHECK:-warn}" != off ]] || return 0
  grep -qE 'review: <you>@<box>.*ran:.*\|[[:space:]]*log:' "$2" && return 0
  do_log "FATAL ask not queued: R7 seat $1: brief $2 asks for no \`review: <you>@<box> <vendor> PASS|FAIL <40-hex sha> ran: <each command> | read: <real outputs> | log: <you>@<box>:<session log>\` first line, so do_spl_review_line_check could not verify its verdict (SPL-8443): add that line to the brief" >&2
  return 1
}

# Spec 208 part 9 (SPL-9262; owner HUM-10: "Fixed 5-line author summary
# incl. blast radius, checked before the R7 seat"): an R7 seat (a slug ending
# in -reviewer or -r7) is queued only with the author's 5-line
# `Author-Summary:` block in its brief (the READY's block, pasted by the
# brief's writer; the template r7-brief-template.md has its place), checked
# by spl_author_summary_check, the tier against the part 10 classifier when
# the brief's `Head:` sha is in this checkout. A bad or partial block is
# refused with the missing lines: the writer answers the author's READY with
# them. No author READY, no block needed: a brief with no block is refused
# only when its `Author:` line names a READY msg (`READY [msg] <id>`) and its
# head was made on a tree that has this check (spl-author-summary-check.func.sh).
# A docs-only post-land seat, a plan or spec review, a READY sent before part 9
# or one from another repo still gets its review, one INFO line saying why.
# SPAWN_HEADER_CHECK=off (a restore of a row checked at its first enqueue)
# reads nothing.
spl_spawn_q_enqueue_author_summary() {  # PLACE BRIEF
  [[ "${1#*:}" =~ (-reviewer|-r7)$ && "${SPAWN_HEADER_CHECK:-warn}" != off ]] || return 0
  declare -F spl_author_summary_check >/dev/null || source "$PROJ_PATH/src/bash/run/spl-author-summary-check.func.sh"
  local text repo sha out head="" ready='READY([[:space:]]+msg)?[[:space:]]+`?[0-9a-f]{8}'
  text="$(cat "$2")" || { do_log "FATAL ask not queued: R7 seat $1: brief $2 cannot be read" >&2; return 1; }
  repo="${SPAWN_SUMMARY_REPO:-$(git -C "$PROJ_PATH" rev-parse --show-toplevel 2>/dev/null)}"
  sha="$(grep -m1 -E '^Head:' "$2")"; [[ "$sha" =~ (^|[^0-9a-f])([0-9a-f]{40})([^0-9a-f]|$) ]] && sha="${BASH_REMATCH[2]}" || sha=""
  [[ -n "$sha" && -n "$repo" ]] && git -C "$repo" cat-file -e "$sha^{commit}" 2>/dev/null && head="$sha"
  if ! spl_author_summary_has_block "$text"; then
    if [[ ! "$(grep -m1 -E '^Author:' "$2")" =~ $ready ]]; then
      do_log "INFO R7 seat $1: brief $2 has no Author-Summary: block and its Author: line names no READY msg <id>: no author READY to take one from (spec 208 part 9), queued" >&2
      return 0
    fi
    if [[ -z "$head" ]] || ! git -C "$repo" cat-file -e "$head:csi-spl-orc/src/bash/run/spl-author-summary-check.func.sh" 2>/dev/null; then
      do_log "INFO R7 seat $1: brief $2 has no Author-Summary: block; its head ${sha:-(none)} predates spec 208 part 9 or is not in this checkout: queued as a READY sent before the check" >&2
      return 0
    fi
  fi
  out="$(spl_author_summary_check "$text" "${head:+$repo}" "$head" origin/master)" && return 0
  do_log "FATAL ask not queued: R7 seat $1: brief $2: missing 5-line author summary (spec 208 part 9): ${out#FAIL author-summary: }. Answer the author's READY with these lines, then paste its full Author-Summary: block into the brief" >&2
  return 1
}

# SPL-6167 (bug round 33 row 01, the holder's option A, msg 08e9399f): a
# docs lane placed on an issue it does not own shares that issue. For a
# placed brief of kind specs_and_docs (SPAWN_KIND, else its Kind:) with an
# `Issue: <KEY>` line and no `Issue-Role:` line, KEY's card is read once from
# the hub; unless its scope is the brief of this placement's lane, the brief
# gets `Issue-Role: shared`, which the exit gate's li_review_lane honours
# (c-655 on SPL-6086, ae541e19: its docs commit never closed the key, so
# /exit-clean refused it). A discussion key, an earlier lane's key and a card
# with no scope line all share. The placer writes a filed key only into the
# lane's lifetime/brief.md, and at the enqueue no lane exists yet, so no card
# names this placement's lane: every card read shares. A failed read changes
# nothing and logs one WARN, never a guess. SPL-6181 (b34-02): the line goes on
# a line of its own: a brief whose last byte is not a newline gets one first,
# so the ^-anchored greps (the guard below, li_review_lane) see it and a
# re-queue appends nothing; a brief that ends in a newline gets no blank line.
spl_spawn_q_enqueue_shared() {  # ID BRIEF
  local brief="$2" kind key
  kind="${SPAWN_KIND:-}"
  declare -F spl_lane_mix_brief_kind >/dev/null || source "$PROJ_PATH/src/bash/run/spl-lane-mix.func.sh"
  [[ -n "$kind" ]] || kind="$(spl_lane_mix_brief_kind "$brief")"
  [[ "$kind" == specs_and_docs ]] || return 0
  key="$(li_key_from_brief "$brief")" && ! li_filed_at_enqueue "$brief" || return 0  # SPL-8780: a key filed for this row is its own
  ! grep -qiE '^[-*_ >]*Issue[- ]Role[*_ ]*:' "$brief" || return 0
  if (( ${SPL_SPAWN_Q_DRY:-0} )); then
    do_log "DRY_RUN ask ${1:0:8}: would read the card of $key and write Issue-Role: shared into $brief (SPL-6167)" >&2
    return 0
  fi
  if ! spl_spawn_q_issue_card "$key" >/dev/null; then
    do_log "WARN ask ${1:0:8}: the card of $key could not be read: brief $brief left as it is (no Issue-Role: line, so the lane may not exit on $key)" >&2
    return 0
  fi
  { [[ ! -s "$brief" || -z "$(tail -c1 "$brief")" ]] || printf '\n'; printf 'Issue-Role: shared\n'; } >>"$brief" ||
    { do_log "WARN ask ${1:0:8}: cannot write Issue-Role: shared into $brief" >&2; return 0; }
  do_log "INFO ask ${1:0:8}: $key is not this lane's own issue (a docs lane on it): Issue-Role: shared written into $brief (SPL-6167)" >&2
}

# spl_spawn_q_issue_card KEY -> the text (the card) of issue KEY on the hub,
# its description plus its set fields (spl_spawn_q_issue_text), through the
# lease's desk as do_spl_issue_status reads it; rc 1 when the read fails or
# has no text. The test seam LI_HUB_CARD_CMD <key>
# prints it, the twin of li_hub_read's LI_HUB_STATUS_CMD; under SPOOL_TEST=1
# without the seam nothing is read (rc 1).
spl_spawn_q_issue_card() {  # KEY
  local out
  if [[ -n "${LI_HUB_CARD_CMD:-}" ]]; then
    out="$(timeout "${LI_HUB_TIMEOUT:-20}" "$LI_HUB_CARD_CMD" "$1" 2>/dev/null </dev/null)" || return 1
  else
    out="$(spl_spawn_q_issue_get "$1" | spl_spawn_q_issue_text "$1")" || return 1
  fi
  [[ -n "$out" ]] || return 1
  printf '%s\n' "$out"
}

# spl_spawn_q_issue_text KEY: stdin = issue KEY as the hub's issue get answers
# it; prints its text: the description, then each of its 11 fields (SPL-9355,
# spec 135 14.5) as `Name: value`. Left out: a field that is unset (blank or
# `to be defined`) and one whose line in the description says the same, as the
# hub keeps the two in step (14.4). rc 1 when stdin is not issue KEY.
spl_spawn_q_issue_text() {  # KEY
  jq -er --arg k "$1" '
    def bare: sub("^[\\s*]+"; "") | sub("\\s+$"; "");
    select(type == "object" and .key == $k) | . as $i | (.description // "") as $d
    | [["attr_context", "Context / Why"], ["attr_scope", "Scope & Non-Goals"], ["attr_acceptance", "Acceptance Criteria"],
       ["attr_anchor", "Traceability anchor"], ["attr_type", "Type & Priority"], ["dod_ac", "AC verified"], ["dod_review", "Review passed"],
       ["dod_go", "GO given"], ["dod_checks", "Checks green"], ["dod_trace", "Traceability complete"], ["dod_deploy", "Deployed"]]
    | map(. as [$f, $name] | ($i[$f] // "" | bare) as $v
        | select($v != "" and ($v | ascii_downcase) != "to be defined")
        | ("^\\s*([-*]\\s+)?(\\[[ xX]\\]\\s+)?\\**" + $name + "\\**\\s*:") as $rx
        | select(any($d | split("\n")[] | select(test($rx; "i")) | sub($rx; ""; "i") | bare;
            . == $v or ($f == "attr_type" and test("^" + $v + "([\\s,;:.(]|$)"))) | not)
        | "\($name): \($v)")
    | if length == 0 then $d else ([$d | select(. != "")] + ["The fields of the issue (a field wins over its line above):"] + .) | join("\n\n") end' 2>/dev/null
}

# spl_spawn_q_issue_get KEY -> issue KEY as the hub's agent issue get answers
# it (one JSON object), through the lease's desk; rc 1 when the read fails.
# Under SPOOL_TEST=1 nothing is read (rc 1): a test sets its command seam.
spl_spawn_q_issue_get() {  # KEY
  [[ "${SPOOL_TEST:-}" != 1 ]] || return 1
  (
    declare -F spl_lane_issue_desk >/dev/null || source "$PROJ_PATH/src/bash/run/spl-lane-issue.func.sh"
    spl_lane_issue_desk "${SPOOL_ROOT:-/var/spool-hub}" 0 >&2 || exit 1
    spl_desk_issue_run get --ref "$1" 2>/dev/null </dev/null | tail -n 1 |
      jq -ec '(.result.issue // .result) | select(type == "object")' 2>/dev/null
  )
}

# The placer's links check (spl_spawn_place_no_links, SPL-4797) at the enqueue
# (SPL-5325): a placed brief that names no discussion, on an ask whose topic is
# no hub topic (a dispatch-<word> task), is refused now, while its writer can
# fix it, not when the row reaches the head (3 rows on 2026-11-11, one lost its
# slot). The row is the journal's (the hub's mirror), else the loaded book; an
# ask in neither is left to the placer.
spl_spawn_q_enqueue_links() {  # ID BRIEF
  local row why
  row="$(spl_spawn_q_row "$1")"
  [[ -n "$row" ]] || return 0
  why="$(spl_spawn_place_no_links "$row" "$2")"
  [[ -z "$why" ]] || { do_log "FATAL ask not queued: $why" >&2; return 1; }
}

# SPL-9039 (spec 153 3.21): a brief whose Discussion:/Topic: line names an id
# the hub's lane put refuses (a spool task uuid, version 5: "topic X names no
# single discussion", rdb 0264) placed a lane the lane map never saw (c-370,
# c-372 on 2026-12-22). When BRIEF names one, the lane's discussion is
# resolved here, the first that the hub takes of: the brief's Discussion: and
# Topic: lines, ASK_DISCUSSION, the discussions linked to its Issue: key. It
# is written into BRIEF as its first `Discussion:` line, where the spawn's
# lane write reads it (li_discussion_named_in_brief), unless that already
# reads it. None: one FATAL line naming BRIEF and the line, nothing queued.
# A read the hub did not answer, with nothing resolved: one WARN line, queued
# as before. A brief that names no discussion is the links check's above.
spl_spawn_q_enqueue_discussion() {  # ID BRIEF
  local named t full="" rc unread="" first key
  named="$(spl_spawn_q_brief_topics "$2")"
  [[ -n "$named" ]] || return 0
  first="$(head -1 <<<"$named")"
  key="$(li_key_from_brief "$2" 2>/dev/null)" || key=""
  while IFS= read -r t; do
    [[ -n "$t" ]] || continue
    rc=0; full="$(spl_spawn_q_discussion_of "${t#*$'\t'}")" || rc=$?
    (( rc == 0 )) && break
    full=""; (( rc != 2 )) || unread+="${unread:+, }${t#*$'\t'}"
  done < <(printf '%s\n' "$named"; [[ -z "${ASK_DISCUSSION:-}" ]] || printf 'ASK_DISCUSSION\t%s\n' "$ASK_DISCUSSION"
    [[ -z "$key" ]] || spl_spawn_q_issue_discussions "$key")
  if [[ -z "$full" && -n "$unread" ]]; then
    do_log "WARN ask ${1:0:8}: the hub did not answer whether $unread is a discussion: queued as before (SPL-9039)" >&2; return 0
  fi
  [[ -n "$full" ]] || { do_log "FATAL ask ${1:0:8} not queued: brief $2 names ${first#*$'\t'} on its ${first%%$'\t'*} line, which is no hub discussion (a spool task uuid?), and neither ASK_DISCUSSION nor ${key:-an Issue: key}'s discussions name one: put the lane's discussion on a 'Discussion: <uuid>' line (SPL-9039, rdb 0264)" >&2; return 1; }
  t="$(li_discussion_named_in_brief "$2" 2>/dev/null)"
  [[ -z "$t" || "$full" != "$t"* ]] || return 0
  if (( ${SPL_SPAWN_Q_DRY:-0} )); then
    do_log "DRY_RUN would write 'Discussion: $full' into $2: the lane's discussion (SPL-9039)" >&2; return 0
  fi
  spl_spawn_q_brief_discussion_put "$2" "$full" || return 1
  do_log "INFO ask ${1:0:8}: its lane's discussion is $full, written into $2 as its first Discussion: line (SPL-9039)" >&2
}

# The ids BRIEF names on its Discussion: lines, then its Topic: lines (bare
# or bold, at a line start; Ask-Topic: is the placer's), one "<Field>:<TAB><id>"
# per line, an id a full uuid or 8 hex. Nothing when it names none.
spl_spawn_q_brief_topics() {  # BRIEF
  local f
  for f in Discussion Topic; do
    sed -nE "s/^[-*_ >]*${f}[*_ ]*:[*_ ]*\`?([0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}|[0-9a-f]{8})([^0-9A-Za-z-].*)?\$/${f}:\t\1/p" "$1" 2>/dev/null
  done | awk -F'\t' '!seen[$2]++'
}

# The full id of the hub discussion T is, as the hub's lane put resolves it
# (laneTopic, internal/hub/box_lane.go): a full uuid of another version is
# taken as it is; a version-5 uuid or 8 hex is asked of the hub, through the
# archive read that answers the resolved `.topic` (SPAWN_PLACE_ARCHIVED_CMD
# is its seam, as spl_spawn_topic_archived). rc 1 none, 2 the hub did not
# answer (or ignored --topic).
spl_spawn_q_discussion_of() {  # T
  local out
  [[ "$1" =~ ^[0-9a-f]{8}((-[0-9a-f]{4}){3}-[0-9a-f]{12})?$ ]] || return 1
  if [[ "$1" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-46-9a-f][0-9a-f]{3}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]; then printf '%s\n' "$1"; return 0; fi
  if [[ -n "${SPAWN_PLACE_ARCHIVED_CMD:-}" ]]; then
    out="$($SPAWN_PLACE_ARCHIVED_CMD "$1" 2>&1)"
  else
    out="$(spl_lane_hub --fleet "$LANE_FLEET" --archived --topic "$1" 2>&1)"
  fi
  jq -e '(.lanes | type == "array") and (.lanes | length == 0)' >/dev/null 2>&1 <<<"$out" || return 2
  out="$(jq -r '.topic // ""' <<<"$out")"
  [[ "$out" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || return 1
  printf '%s\n' "$out"
}

# The discussions linked to issue KEY, one "issue <KEY>:<TAB><id>" per line,
# the tenant's default one left out; SPAWN_DISCUSSION_ISSUE_CMD <key> (tests)
# else the hub's issue get. A failed read prints nothing.
spl_spawn_q_issue_discussions() {  # KEY
  local js
  if [[ -n "${SPAWN_DISCUSSION_ISSUE_CMD:-}" ]]; then
    js="$($SPAWN_DISCUSSION_ISSUE_CMD "$1" 2>/dev/null </dev/null)"
  else
    js="$(spl_spawn_q_issue_get "$1")"
  fi
  jq -r --arg k "$1" '(.default_discussion // "") as $d | (.discussions // [])[]
    | (.task_id // "" | ascii_downcase) | select(. != "" and . != $d) | "issue \($k):\t\(.)"' <<<"$js" 2>/dev/null
}

# Writes `Discussion: ID` into BRIEF as its first Discussion: line: after its
# first heading, else on top; the file keeps its inode and mode. 1 when it
# cannot be written (one FATAL line).
spl_spawn_q_brief_discussion_put() {  # BRIEF ID
  local body
  if body="$(awk -v l="Discussion: $2" 'NR == 1 && /^#/ { print; print ""; print l; next }
      NR == 1 { print l; print "" } { print }' "$1")" && [[ -w "$1" ]] && printf '%s\n' "$body" >"$1"; then
    return 0
  fi
  do_log "FATAL brief $1 takes no 'Discussion: $2' line: not queued, write it there by hand (SPL-9039)" >&2
  return 1
}

# The row of ask ID: the journal's (the hub's mirror), else the loaded book's;
# nothing for an ask in neither.
spl_spawn_q_row() {  # ID
  local row
  row="$(spool_ask_journal_get "$1" 2>/dev/null)" ||
    row="$(jq -c --arg i "$1" 'first(.[] | select(.ask_id == $i)) // empty' <<<"${ASKS_ROWS:-[]}" 2>/dev/null)"
  printf '%s' "$row"
}

# SPL-5671: the placer's archive read (spl_spawn_topic_archived) at the
# enqueue. An ask whose topic (spl_spawn_place_row_topic) or ASK_DISCUSSION is
# archived is refused now, while its sender can re-raise it on a live task, not
# declined at the head (asks db9ba132, 8b754281, 75457836, e1de40f2, 34ba5041
# on 2026-11-15/16, each re-raised by hand). A failed or too-old read is one
# WARN line and the ask queues as before. SPL-7234: the row's topics are the
# placer's (spl_spawn_place_archive_topics, SPL-7213), with the SPAWN_PLACE of
# this enqueue: also the hub uuids on its brief's Topic:, Discussion: and
# Ask-Topic: lines.
spl_spawn_q_enqueue_archived() {  # ID
  local row topic at rc
  declare -F spl_spawn_topic_archived >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
  row="$(spl_spawn_q_row "$1")"
  row="$(jq -c --arg p "${SPAWN_PLACE:-}" 'if $p != "" then .placement = $p else . end' <<<"${row:-"{}"}")"
  while IFS= read -r topic; do
    rc=0; at="$(spl_spawn_topic_archived "$topic")" || rc=$?
    case "$rc" in
      0) do_log "FATAL ask ${1:0:8} not queued: its topic $topic was archived at $at, so the placer would decline it (SPL-4955): re-raise the request on a live task (SPL-5671)" >&2
         return 1 ;;
      2) do_log "WARN ask ${1:0:8}: the archive state of topic $topic could not be read: queued as before. $at" >&2 ;;
      3) do_log "WARN ask ${1:0:8}: the spool binary or hub is too old to read the archive state of topic $topic: queued as before" >&2 ;;
    esac
  done < <({ [[ -z "${ASK_DISCUSSION:-}" ]] || echo "$ASK_DISCUSSION"; spl_spawn_place_archive_topics "$row"; } | awk 'NF && !seen[$0]++')
  return 0
}

# Spec 179 5.2 row 4 (row B4): the placer's pause read at the enqueue. An ask
# whose topic (spl_spawn_place_row_topics, with the SPAWN_PLACE of this
# enqueue) or ASK_DISCUSSION is paused gets no new lane: one FATAL line and
# nothing queued, unless SPAWN_ALLOW_PAUSED_HOLD=1 (queued, the placer holds
# it). A failed or too-old read is one WARN line and the ask queues as before.
spl_spawn_q_enqueue_paused() {  # ID
  local row why ts=()
  declare -F spl_spawn_paused_why >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
  row="$(spl_spawn_q_row "$1")"
  row="$(jq -c --arg p "${SPAWN_PLACE:-}" 'if $p != "" then .placement = $p else . end' <<<"${row:-"{}"}")"
  mapfile -t ts < <({ [[ -z "${ASK_DISCUSSION:-}" ]] || echo "$ASK_DISCUSSION"; spl_spawn_place_row_topics "$row"; } | awk '!seen[$0]++')
  (( ${#ts[@]} > 0 )) || return 0
  spl_spawn_paused_reset
  spl_spawn_paused_why queued "${ts[@]}" || return 0
  why="$SPL_SPAWN_PAUSED_WHY"
  if [[ "${SPAWN_ALLOW_PAUSED_HOLD:-0}" == 1 ]]; then
    do_log "INFO ask ${1:0:8}: its $why; queued anyway (SPAWN_ALLOW_PAUSED_HOLD=1), the placer holds it until the resume (spec 179)" >&2
    return 0
  fi
  do_log "FATAL ask ${1:0:8} not queued: its $why: a paused discussion gets no new lane; resume it first (spec 179)" >&2
  return 1
}

# The owner's review-seat GO (HUM-10, msg 994f2257, 2026-10-16): every review
# seat is queued ahead of features, whatever its class (SPL-3349). A review
# seat is a placement whose slug ends in -reviewer, or a panel seat
# (SPL-6834: -panel-seat, -panel-seat-<digits>, -panel-seat-<vendor>[-<suffix>],
# spl_spawn_place_seat_slug): mechanical, the slug is in hand at enqueue and at
# placement; a brief's Kind:/title is not (Kind: specs_and_docs is every docs
# lane too). KIND (SPAWN_KIND at enqueue) only rules out a panel slug of a
# coding kind. Any other bypass id stays
# feature-only. A refactor or bug seat is queued as a feature + bypass: the hub
# flags bypass on a feature only (rdb 0195), and an unflagged seat sat at its
# class's queue place (SPL-5638, n = 4). The placer also takes a logged seat
# first (spl_spawn_place_band).
SPL_SPAWN_REVIEW_SEAT_GO=994f2257-8ad1-4010-88c8-4f0a16230937
# Trunk red goes first (owner HUM-10, form 53e2a77c, 2026-12-21: "A — Yes:
# trunk red goes first, now and in the future"; SPL-8893): a review seat of a
# trunk-red fix keeps class ci, the head of the queue (the hub ranks ci 0,
# ahead of a feature + bypass row, askClassRank). It is recognised by the
# class the holder gives it, SPAWN_CLASS=ci on a review-seat slug: ci means
# "a CI-red fix on trunk" (fleet-rules-index.md section 2), so the holder who
# classified the fix lane ci classifies its seats the same way; no slug or
# brief convention is needed, and a slug ending -reviewer keeps the hub's
# reviewer record and the R7 first-line rule. No bypass is needed or kept: the
# hub flags bypass on a feature only (rdb 0195). Every other seat keeps the
# SPL-5638 rewrite to feature + bypass. -> 0 (one INFO line): a ci review seat.
spl_spawn_q_ci_seat() {  # ID PLACE CLASS BYPASS_MSG
  [[ "$3" == ci && ( -z "$4" || "$4" == "$SPL_SPAWN_REVIEW_SEAT_GO" ) ]] || return 1
  spl_spawn_q_review_seat_go "$2" "$SPL_SPAWN_REVIEW_SEAT_GO" "${SPAWN_KIND:-}" || return 1
  do_log "INFO ask ${1:0:8} is a ci review seat ($2): queued as ci at the head, no bypass (trunk red goes first, owner form 53e2a77c, SPL-8893)" >&2
}

spl_spawn_q_review_seat_go() {  # PLACE MSG [KIND] -> 0: the review-seat GO on a review seat
  [[ "$2" == "$SPL_SPAWN_REVIEW_SEAT_GO" && -n "$1" ]] || return 1
  declare -F spl_spawn_place_seat_slug >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-place.func.sh"
  spl_spawn_place_seat_slug "$1" "${3:-}"
}

# An epic the SPL-1729 close archived (li_brief_epic_closed's `auto-closed`
# field) never refuses the ask (SPL-3060): a spec epic is auto-closed as soon
# as its spec-writing issue lands, before any build row is filed (SPL-3028,
# SPL-3030 on 2026-10-23). It is reopened here the way the placer does
# (spl_spawn_place_reopen); a failed reopen is one WARN and the ask queues
# anyway: the placer tries the reopen again before it launches the row.
spl_spawn_q_enqueue_reopen() {  # BRIEF SLUG WHY
  local failed
  if (( ${SPL_SPAWN_Q_DRY:-0} )); then
    do_log "DRY_RUN would reopen the auto-closed epic of brief $2: $3 (SPL-3060)" >&2
    return 0
  fi
  failed="$(spl_spawn_place_reopen "$1" "$2" "$3" "Reopened by do_spl_spawn_enqueue: auto-closed (SPL-1729), queued brief $2 names it on its Epic: line, and its lane files its issue under it (SPL-3060).")"
  [[ -z "$failed" ]] || do_log "WARN ask queued with its epic still closed: $failed; the placer tries the reopen again before it launches" >&2
  return 0
}

# spl_spawn_enqueue_data_rule_ok <placement> -> refuses (one FATAL line) a
# placement of a vendor outside the data rule (claude, grok, mistral, agy;
# agy since owner HUM-10, t1 bc110159, msgs 6bc5e849, b846aec4) whose kind
# (SPAWN_KIND else the brief's "Kind:") is secret-class or whose brief carries
# a data-rule marker (spl_spawn_place_data_rule)
spl_spawn_enqueue_data_rule_ok() {
  local v="${1%%:*}" kind="${SPAWN_KIND:-}" brief dr
  [[ -n "$1" ]] || return 0
  case "$v" in claude|grok|mistral|agy) return 0 ;; esac
  declare -F spl_lane_mix_brief_kind >/dev/null || source "$PROJ_PATH/src/bash/run/spl-lane-mix.func.sh"
  declare -F spl_spawn_place_brief >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
  brief="$(spl_spawn_place_brief "${1#*:}")"
  [[ -n "$kind" ]] || kind="$(spl_lane_mix_brief_kind "$brief")"
  if [[ "$kind" == orchestration ]]; then dr="Kind: orchestration"
  else dr="$(spl_spawn_place_data_rule "$brief" "$kind")"; fi
  [[ -z "$dr" ]] && return 0
  do_log "FATAL SPAWN_PLACE=$1 refused: the brief is under the data rule ($dr): claude, grok, mistral or agy only; place it as claude:${1#*:}"
  return 1
}

# spl_spawn_enqueue_mistral_ok <placement> -> refuses (one FATAL line) a
# mistral placement that is a review seat (spl_lane_mix_review_target: its
# kind, SPAWN_KIND else the brief's "Kind:", or its slug; owner HUM-10 t1
# 91992830, 2026-11-24) or whose kind (none counting as coding) is coding:
# the review and coding rules of spl-lane-mix.func.sh
spl_spawn_enqueue_mistral_ok() {
  local why kind="${SPAWN_KIND:-}" brief cnf="${SPAWN_PLACE_CNF:-$APP_PATH/csi-spl-cnf/csi-spl/all.env.yaml}"
  [[ "$1" == mistral:* ]] || return 0
  declare -F spl_lane_mix_mistral_code_off >/dev/null || source "$PROJ_PATH/src/bash/run/spl-lane-mix.func.sh"
  declare -F spl_spawn_place_brief >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
  brief="$(spl_spawn_place_brief "${1#mistral:}")"
  [[ -n "$kind" ]] || kind="$(spl_lane_mix_brief_kind "$brief")"
  why="$(spl_lane_mix_mistral_review_off "$cnf" "$brief" "$kind")"
  if [[ -n "$why" ]]; then
    do_log "FATAL SPAWN_PLACE=$1 refused: $why; place it as agy:${1#mistral:} (claude:${1#mistral:} for an agy author)"
    return 1
  fi
  why="$(spl_lane_mix_mistral_code_off "$cnf" "$kind")"
  [[ -z "$why" ]] && return 0
  do_log "FATAL SPAWN_PLACE=$1 refused: $why; place it as claude:${1#mistral:}"
  return 1
}
