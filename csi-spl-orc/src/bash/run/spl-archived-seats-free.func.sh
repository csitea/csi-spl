#!/bin/bash
#------------------------------------------------------------------------------
# @description An archived discussion frees its agents, by code (SPL-3983;
# @description owner HUM-10, the owner's terminal, 2026-10-27: "the discusoin has been
# @description archieved -> the agents should be killed / freed", "they do not
# @description have any tasks once the archiving has occurred", "this should be
# @description a non-intelligence features as much as possible").
# @description It asks the hub for the live lanes of THIS box whose topic is
# @description archived (`spool lane --archived --box <box>`, lane_op archived:
# @description the hub lane row's topic, as the spawn put stored it, joined with
# @description the topic's archive stamp), and frees each one the code can
# @description prove is done: its window closed and its id retired with the
# @description existing path (tmux-close-window.sh --agent <id> --retire: the
# @description desk seat dropped, the lane row done, the worktree listed for the
# @description disk sweep, never removed), after its still open lane issue is
# @description put on hold with the reason "discussion archived by the owner"
# @description (SPL-4955: it is work left over; a diss used to discard it. Since
# @description SPL-5284 the hub has already closed an open issue of the topic at
# @description archive time, and a diss stays as it is).
# @description The hub row alone is not proof: the spawn path stores the first
# @description topic a brief MENTIONS. So a lane is freed only when its own brief
# @description (<spool root>/<id>/lifetime/brief.md) has an `Ask-Topic:` line
# @description (SPL-4955: the placer writes the queue row's topic there, the
# @description case a brief saying the topic only in prose missed), a `Task:`,
# @description a `Topic:` or a `Discussion:` line naming that topic (`Task:
# @description dispatch-<topic8>`, `Topic: [env tenant] <uuid>`). Every such
# @description line is read (SPL-7169: an R7 seat's Ask-Topic: is its review
# @description ask, its Topic: the reviewed topic); two ids match on the full
# @description uuid when both are full, else on the 8 hex. A line
# @description binds to NO topic when its value starts with `none`, `n/a`, `na`
# @description or `no topic` (any case, `**Topic:** None ...` too), even if it
# @description quotes a topic8 later on (SPL-5266: "Topic: none live (owner topic
# @description <t8> archived ...)" raised blockers for lanes that name no topic on
# @description purpose; SPL-5273: "Topic: n/a (was <t8>)", "Topic: no topic, <t8>
# @description archived"). Kept, and named in ONE blocker to the
# @description orchestrator (id, topic, reason, git counts): a lane bound to the
# @description topic but started after the archive, and one whose uncommitted or
# @description unpushed work could not be saved: it goes first to wip/<id>-<issue
# @description key, else topic8> on origin, proven there (do_spl_lane_save_wip,
# @description SPL-9613), in the lane's own background close step. The blocker is sent again only when a new (id,
# @description topic, reason) appears, and, SPL-6971, once a day per lane for a
# @description lane kept 24 h or more (an ask nobody answered kept c-914 and
# @description c-992 4 days). A lane started after the archive whose last
# @description close-ask from the GC (do_spl_gc, done and idle), made after its
# @description brief, has seen no post, no message and no heartbeat since is not kept for that: it goes on to the
# @description worktree check, and is freed there once it holds no unsaved work.
# @description Skipped, a line of the run's own output
# @description only (neither freed nor reported, SPL-4092: they do not belong to
# @description the archived topic, so every new lane of such a round re-raised
# @description the blocker): a role seat (001-003), a seat that answers a whole
# @description workspace (SPL-4955: its brief's heading says "standing ... seat",
# @description or it is on desks of 2+ workspaces, or on a desk box other than
# @description this box's own, in every user's root of the box; a plain lane's one desk dir is not one), a lane whose brief binds it
# @description to another topic or to none, and a lane not running on this box.
# @description SPL-5324: an archive frees a lane only once it has held
# @description ARCHIVED_SEATS_SETTLE_SEC seconds, default 30 (SPL-9614; owner
# @description HUM-10, msg 0818a9e4: "after 30 seconds of the archiving"): a
# @description topic archived and put back inside that time (2026-11-10: 23 s)
# @description frees nothing. A younger archive, or a stamp that is empty or
# @description unreadable, is a skip line; the hub stops answering a topic put
# @description back, so a later run never frees it. The follow-up keeps its own
# @description wait (ARCHIVED_FOLLOWUP_SETTLE_MIN, do_spl_archived_followup).
# @description SPL-7970: a lane mid-rotation (<id>/lifetime/rotate.lane.ctx names
# @description a phase other than DONE, FAIL or ABORT, written under
# @description ARCHIVED_SEATS_ROTATE_MAX_S ago) is a skip line: c-701's close cut
# @description its rotation at RETIRE and the lane was lost unseen. A close leaves
# @description the mark <lease dir>/lane-rotate/closed.<id>, with or without an
# @description issue, so do_spl_lane_rotate never reports the lane as lost.
# @description SPL-8069: a lane about to be freed whose open lane issue
# @description (lifetime/issue, no issue-end) links a live discussion other than
# @description the archived one, the workspace's issue backlog left out, is a
# @description skip line naming the issue and that discussion: its work moved
# @description there. One hub read per such lane (do_spl_issue_status, in the
# @description issue's own workspace), none for the others. A done, diss or
# @description archived issue, or one with no live link, frees it as before. A
# @description brief with `Issue-Role: shared` is kept alive only once its issue
# @description no longer links the archived topic: a shared issue linked to it
# @description and to a live one still frees the lane. A read that fails or
# @description carries no links frees nothing that run: one WARN, a later run decides.
# @description The lanes of one run are closed side by side, up to 8 at a time.
# @description A re-run frees nothing
# @description more: a freed lane's row is done and its window gone.
# @description Dry run unless DRY_RUN=0: it prints what it would free and keep.
# @param DRY_RUN (optional) - 1 (default) or 0
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param LANE_FLEET / LANE_BOX / LANE_ENV / LANE_TENANT / LANE_DESK_BOX (optional) - as do_spl_lane_map: default the dispatch lease.conf and this box's desk box
# @param LANE_HUB_CMD (optional, tests) - replaces the hub call: gets `lane --fleet F --archived --box B`, prints the hub's answer
# @param LANE_PANES_CMD (optional, tests) - replaces the tmux read: prints `<pane_dead> <window name>` lines
# @param ARCHIVED_SEATS_DESKS_CMD (optional, tests) - replaces the desk walk: gets the id, prints a `<workspace>/<desk box>` line per desk holding it
# @param ARCHIVED_SEATS_CLOSE_CMD (optional, tests) - replaces tmux-close-window.sh: gets `--agent <id> --retire`
# @param ARCHIVED_SEATS_SAVE_USER (optional) - the OS user that saves a lane's work, default SPOOL_AGENT_USER (else the box config's)
# @param LI_HUB_STATUS_CMD (optional, tests) - replaces the issue read (li_hub_read): gets the key, ISSUE_STATUS_LINKS=1 in its env
# @param ARCHIVED_SEATS_ISSUE_CMD (optional, tests) - replaces `./run -a do_spl_lane_issue` for the issue end: AGENT_ID, LANE_ISSUE_OP=end, LANE_ISSUE_REASON in its env
# @param ARCHIVED_SEATS_SEND (optional, tests) - the sender script, default spool-send.sh
# @param SPL_DESK_AS_CMD (optional, tests) - replaces `sudo -n -u`, as in spl_desk_moved_to
# @param ARCHIVED_SEATS_ROTATE_MAX_S (optional) - seconds an unfinished rotation ctx counts as in flight, default 3600
# @param ARCHIVED_SEATS_SETTLE_SEC (optional) - seconds an archive holds before its lanes are freed, default 30 (0..86400)
# @param ARCHIVED_SEATS_FROM (optional) - the blocker's sender, default the orch role seat (lease.conf LEASE_ORCH)
# @param ARCHIVED_SEATS_STATE_DIR (optional) - where the last blocker's keys live, default $XDG_STATE_HOME/csi-spl/archived-seats-free
# @param ARCHIVED_SEATS_GC_DIR (optional) - where the GC's close-ask stamps (<id>.closeask) live, default <spool root>/dispatch/gc (do_spl_gc's GC_STATE_DIR)
# @param ARCHIVED_SEATS_ASK_FILE (optional) - the 10 s tick's file: gets a script that makes the tick's two hub reads alone (spl_archived_seats_ask)
# @param ARCHIVED_SEATS_NOW (optional, tests) - the epoch the settle time and the 24 h re-ask count to, default now
# @example ./run -a do_spl_archived_seats_free
# @example DRY_RUN=0 ./run -a do_spl_archived_seats_free
#------------------------------------------------------------------------------
do_spl_archived_seats_free() {
  local root="${SPOOL_ROOT:-/var/spool-hub}" dry=1 json live id topic at verdict n_free=0 kept="" pids=() run=() notes
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  [[ "${ARCHIVED_SEATS_SETTLE_SEC:-30}" =~ ^(0|[1-9][0-9]{0,4})$ ]] && (( ${ARCHIVED_SEATS_SETTLE_SEC:-30} <= 86400 )) ||
    { do_log "FATAL ARCHIVED_SEATS_SETTLE_SEC must be 0..86400 seconds, got ${ARCHIVED_SEATS_SETTLE_SEC:-}"; return 1; }
  spl_lane_init || return 1
  [[ "$LANE_MODE" == hub ]] || { do_log "INFO no fleet (LEASE_FLEET unset): no lane map, nothing to free"; return 0; }
  spl_archived_seats_role_check || return 1
  json="$(spl_lane_hub --fleet "$LANE_FLEET" --archived --box "$LANE_BOX" 2>&1)"
  if ! jq -e '.lanes | type == "array"' >/dev/null 2>&1 <<<"$json"; then
    do_log "FATAL the hub did not answer the archived-lanes read of $LANE_BOX (a spool binary older than SPL-3983 has no --archived): nothing freed. $(head -c 300 <<<"$json")"
    return 1
  fi
  [[ -z "${ARCHIVED_SEATS_ASK_FILE:-}" ]] || spl_archived_seats_ask >"$ARCHIVED_SEATS_ASK_FILE"
  live="$(spl_lane_live_here)"
  [[ "$live" != null ]] || { do_log "WARN no tmux server to read on $LANE_BOX: nothing freed"; return 0; }
  notes="$(mktemp -d)" || { do_log "FATAL no temp dir: nothing freed"; return 1; }
  while IFS=$'\t' read -r id topic at; do
    [[ -n "$id" ]] || continue
    verdict="$(spl_archived_seat_verdict "$root" "$id" "$topic" "$at" "$live")"
    case "$verdict" in
      skip*) do_log "INFO $id: ${verdict#skip$'\t'}" ;;
      wait*) do_log "WARN $id: ${verdict#wait$'\t'}" ;;
      keep*) kept+="$id"$'\t'"$topic"$'\t'"${verdict#keep$'\t'}"$'\n'
             do_log "KEEP $id (topic $topic, archived $at): ${verdict#keep$'\t'}" ;;
      free|save*) n_free=$((n_free + 1))
            if ((dry)); then spl_archived_seat_free "$root" "$id" "$topic" "$at" 1 "$verdict"; continue; fi
            # side by side (SPL-9614), 8 at a time; a save can take minutes: the ninth waits for one of them, not for all
            while mapfile -t run <<<"$(jobs -rp)"; ((${#run[@]} >= 8)); do wait -n "${run[@]}" || true; done
            spl_archived_seat_free "$root" "$id" "$topic" "$at" 0 "$verdict" "$notes" &
            pids+=("$!") ;;
    esac
  done < <(jq -r '.lanes[] | [.agent_id, .topic, (.topic_archived_at // "")] | @tsv' <<<"$json")
  # by pid: a bare wait also waits for ./run's own log tees, which end after us
  ((${#pids[@]} == 0)) || wait "${pids[@]}" || true
  # the lanes whose save failed: still open, named like the other kept ones
  while IFS= read -r verdict; do kept+="$verdict"$'\n'; n_free=$((n_free - 1)); done < <(cat "$notes"/* 2>/dev/null)
  rm -rf "$notes"
  spl_archived_seats_blocker "$kept" "$dry"
  verdict="freed"; ((dry)) && verdict="to free (dry run)"
  do_log "OK $LANE_BOX: $n_free lane(s) $verdict, $(grep -c . <<<"$kept") kept"
}

# spl_archived_seats_role_check: 0 once spl_is_role_seat is there, loaded here
# when no other file did; else FATAL and 1: a missing check answers 127, which an
# `if` reads as "no role seat", so c-001 to c-003 would be closed (SPL-10393).
spl_archived_seats_role_check() {
  # shellcheck source=../features/spawn-agents/lib/spool-env.inc.sh
  declare -F spl_is_role_seat >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh" || true
  declare -F spl_is_role_seat >/dev/null || { do_log "FATAL the role seat check (spl_is_role_seat, spool-env.inc.sh) could not be loaded: no lane is judged or freed"; return 1; }
}

# spl_archived_seats_ask -> a script of its own: this run's hub call, as
# spl_lane_init set it up, for the lanes of archived topics, then of archived
# issues (spl_park_lane_rows). It holds paths, no key. The 10 s tick asks with
# it in place of two full actions (SPL-10329).
spl_archived_seats_ask() {
  declare -p LANE_HUB_CMD LANE_TIMEOUT LANE_DESK_AS LANE_DESK_DIR LANE_DESK_BOX LANE_TENANT LANE_SPOOL SPL_SPOOL SPL_HUB_URL LANE_FLEET LANE_BOX 2>/dev/null
  declare -f spl_lane_hub spl_lane_spool spl_lane_desk_spool
  # shellcheck disable=SC2016 # expanded by the script it writes
  echo 'spl_lane_hub --fleet "$LANE_FLEET" --archived --box "$LANE_BOX" && spl_lane_hub --fleet "$LANE_FLEET" --archived-issues --box "$LANE_BOX"'
}

# spl_archived_seat_verdict ROOT ID TOPIC AT LIVE -> `free`, or `keep<TAB>why`,
# or `save<TAB>...` (free it once its work is saved, spl_archived_seat_work),
# or `skip<TAB>why` (not running here, a role seat, or not bound to the
# archived topic: nothing to free, nothing to report), or `wait<TAB>why` (its issue
# could not be read: left open this run, one WARN).
spl_archived_seat_verdict() {
  local root="$1" id="$2" topic="$3" at="$4" live="$5" brief bound line
  jq -e --arg a "$id" 'index($a) != null' >/dev/null 2>&1 <<<"$live" ||
    { printf 'skip\tits lane row is live, but no window of it runs on this box\n'; return 0; }
  if spl_is_role_seat "$id"; then printf 'skip\ta role seat (001-003) is never freed by this rule\n'; return 0; fi
  local at_s="" settle="${ARCHIVED_SEATS_SETTLE_SEC:-30}"
  # date -d "" is today 00:00, so an empty stamp is asked first
  if [[ -z "$at" ]] || ! at_s="$(date -d "$at" +%s 2>/dev/null)"; then
    printf "skip\tits topic has no readable archive stamp ('%s'): nothing proves the archive held\n" "$at"; return 0
  fi
  if (( ${ARCHIVED_SEATS_NOW:-$(date +%s)} - at_s < settle )); then
    printf 'skip\tits topic was archived at %s, under %s s ago (ARCHIVED_SEATS_SETTLE_SEC): a later run decides\n' "$at" "$settle"; return 0
  fi
  if line="$(spl_archived_seat_rotating "$root" "$id")"; then
    printf 'skip\ta lane rotation is in flight (%s): a later run decides\n' "$line"; return 0
  fi
  line="$(spl_archived_seat_desks "$id")"
  if spl_archived_seat_workspace_wide "$line"; then
    printf 'skip\tit answers a whole workspace (%s): one archived topic never closes it\n' "$(tr '\n' ' ' <<<"$line" | sed 's/ *$//')"; return 0
  fi
  brief="$root/$id/lifetime/brief.md"
  if grep -m1 '^# ' "$brief" 2>/dev/null | grep -iE 'standing .*seat' >/dev/null; then
    printf 'skip\tits brief makes it a standing seat: one archived topic never closes it\n'; return 0
  fi
  bound="$(spl_archived_seat_topics "$brief")"
  if [[ -z "$bound" ]]; then
    printf 'skip\tits brief has no Ask-Topic:/Task:/Topic:/Discussion: line naming the topic: the lane row names it in passing only\n'; return 0
  fi
  if ! spl_archived_seat_bound "$bound" "$topic"; then
    printf 'skip\tits brief binds it to %s, not to the archived topic\n' "$(paste -sd' ' <<<"$bound")"; return 0
  fi
  if [[ -n "$at" && -f "$brief" ]] && (( $(stat -c %Y "$brief") > $(date -d "$at" +%s 2>/dev/null || echo 0) )) &&
    ! line="$(spl_archived_seat_gc_idle "$root" "$id")"; then
    printf 'keep\tits brief was written after the archive (%s): placed on an archived topic on purpose? %s\n' "$at" "$line"; return 0
  fi
  line="$(spl_archived_seat_live_issue "$root" "$id" "$topic")"
  if [[ -n "$line" ]]; then printf '%s\n' "$line"; return 0; fi
  spl_archived_seat_work "$root" "$id"
}

# spl_archived_seat_live_issue ROOT ID TOPIC -> nothing when the lane's open
# issue holds it to no live discussion (none, done, diss, archived, deleted, or
# only TOPIC, archived or gone links and the backlog), `skip<TAB>why` when it
# links a live one other than TOPIC (SPL-8069), `wait<TAB>why` when the read
# failed. Shared (the brief's `Issue-Role: shared`): skip only once the issue no
# longer links TOPIC, else every lane of it lived as long as any one topic.
# shellcheck disable=SC2034 # LI_WS_ROW / LI_WS_TENANT: set by spl_park_key_ws, read by li_hub_read
spl_archived_seat_live_issue() {  # ROOT ID TOPIC
  local d="$1/$2/lifetime" key ws="" out st n t s live="" own=0 LI_WS_ROW="" LI_WS_TENANT=""
  [[ -s "$d/issue" && ! -e "$d/issue-end" ]] || return 0
  key="$(head -1 "$d/issue")"
  [[ -s "$d/issue-tenant" ]] && ws="$(cut -f1 "$d/issue-tenant" | sed -n 1p)"
  # shellcheck source=/dev/null # lane-issue.inc.sh, its path from PROJ_PATH
  declare -F li_hub_read >/dev/null || . "$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh" >&2 ||
    { printf 'wait\tlane-issue.inc.sh could not be loaded: its issue %s is not read, a later run decides\n' "$key"; return 0; }
  spl_park_key_ws "$key" "$ws" 2>/dev/null || { printf 'wait\tits issue %s has no workspace to read it in: a later run decides\n' "$key"; return 0; }
  out="$(ISSUE_STATUS_LINKS=1 li_hub_read "$key")"
  st="$(li_status_of "$key" <<<"$out")"
  if [[ -z "$st" ]]; then
    grep -q not_found <<<"$out" && return 0
    printf 'wait\tthe hub read of its issue %s failed: a later run decides\n' "$key"; return 0
  fi
  [[ "$st" != "done" && "$st" != "diss" ]] || return 0
  awk -F'\t' -v k="$key" '$1 == "issue-status" && $2 == k && $4 != "" { f = 1 } END { exit !f }' <<<"$out" && return 0
  n="$(awk -F'\t' -v k="$key" '$1 == "issue-links" && $2 == k && $3 ~ /^[0-9]+$/ { n = $3 } END { print n + 0 }' <<<"$out")"
  (( n > 0 )) || { printf 'wait\tthe hub answered no discussion of its issue %s: a later run decides\n' "$key"; return 0; }
  while IFS=$'\t' read -r t s; do
    if spl_archived_seat_same_topic "$t" "$3"; then own=1; elif [[ "$s" == live && -z "$live" ]]; then live="$t"; fi
  done < <(awk -F'\t' -v k="$key" '$1 == "issue-link" && $2 == k && $3 != "" { print $3 "\t" $4 }' <<<"$out")
  [[ -n "$live" ]] || return 0
  ((own)) && grep -qiE '^[*]*Issue-Role[*]*:[*[:space:]]*shared' "$d/brief.md" 2>/dev/null && return 0
  printf 'skip\tits issue %s links the live discussion %s: its work goes on there (SPL-8069)\n' "$key" "${live:0:8}"
}

# spl_archived_seat_rotating ROOT ID: rc 0 + "phase <P>, ctx <N>s old" while
# ID's rotation is in flight (SPL-7970). An unfinished ctx older than
# ARCHIVED_SEATS_ROTATE_MAX_S (3600) is a dead worker: it holds nothing back.
spl_archived_seat_rotating() {
  local f="$1/$2/lifetime/rotate.lane.ctx" ph age
  ph="$(sed -n 's/^ROTATE_PHASE=//p' "$f" 2>/dev/null | tail -n1)"
  [[ -n "$ph" && ! "$ph" =~ ^(DONE|FAIL|ABORT)$ ]] || return 1
  age=$(( $(date +%s) - $(stat -c %Y "$f" 2>/dev/null || echo 0) ))
  (( age < ${ARCHIVED_SEATS_ROTATE_MAX_S:-3600} )) || return 1
  printf 'phase %s, ctx %ss old' "$ph" "$age"
}

# spl_archived_seat_work ROOT ID -> `free` (nothing unsaved in its worktree, or
# none), `save<TAB><worktree><TAB><changed> <unpushed>`, or `keep<TAB>why` (unreadable).
spl_archived_seat_work() {
  local wt n
  wt="$(spl_archived_seat_worktree "$1" "$2")"
  [[ -n "$wt" ]] || { echo free; return 0; }
  n="$(spl_archived_seat_git_counts "$wt")"
  case "$n" in
    "0 0") echo free ;;
    *\?*) printf 'keep\tunfinished work in %s: git cannot read it\n' "$wt" ;;
    *) printf 'save\t%s\t%s\n' "$wt" "$n" ;;
  esac
}

# spl_archived_seat_save ROOT ID TOPIC8 WORK DRY: the work of a `save` verdict
# (WORK, without the word) goes to wip/<id>-<issue key, else topic8> -> `free`
# once do_spl_lane_save_wip proved it on the remote, else `keep<TAB>why`. It runs
# as the box's agent user (SPOOL_AGENT_USER): the cron's user may have no push
# credential. A failed save is not tried again for 5 min: a run starts every 10 s.
spl_archived_seat_save() {
  local root="$1" id="$2" name wt n u h f out why="" as=()
  IFS=$'\t' read -r wt n <<<"$4"
  name="$(sed -n 1p "$root/$id/lifetime/issue" 2>/dev/null)"; name="${name:-$3}"
  if (($5)); then do_log "WOULD save $id's work first (${n% *} changed, ${n#* } unpushed) to wip/$id-$name" >&2; echo free; return 0; fi
  f="${ARCHIVED_SEATS_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/archived-seats-free}/save-failed.$id"
  if [[ -n "$(find "$f" -mmin -5 2>/dev/null)" ]]; then
    why="$(cat "$f")"
  else
    u="${ARCHIVED_SEATS_SAVE_USER:-${SPOOL_AGENT_USER:-$(sed -n 's/^SPOOL_AGENT_USER=\([a-z_][a-z0-9_-]*\)$/\1/p' "$root/box.env" 2>/dev/null | tail -n 1)}}"
    if [[ -n "$u" && "$u" != "$(id -un)" ]]; then
      h="$(getent passwd "$u" | cut -d: -f6)"; as=(sudo -n -u "$u" env HOME="$h" PATH="$h/.local/bin:$PATH")
    fi
    out="$(cd "$PROJ_PATH" && timeout 300 "${as[@]}" env ID="$id" SAVE_NAME="$name" SAVE_WORKTREE="$wt" DRY_RUN=0 \
      ./run -a do_spl_lane_save_wip 2>&1 </dev/null)" || why="the save did not run or did not end in 300 s"
    printf '%s\n' "$out" >&2
    if [[ -z "$why" ]] && grep -q "OK SAVE-WIP $id: " <<<"$out"; then rm -f "$f"; echo free; return 0; fi
    out="$(sed -n "s/.*FATAL SAVE-WIP $id: //p" <<<"$out" | tail -n 1)"; why="${out:-${why:-it did not say OK}}"
    mkdir -p "${f%/*}" && printf '%s\n' "$why" >"$f"
  fi
  printf 'keep\tunfinished work in %s: %s changed, %s unpushed; not saved: %s\n' "$wt" "${n% *}" "${n#* }" "$why"
}

# spl_archived_seat_gc_idle ROOT ID: 0 when the GC reported ID done and idle
# (the close-ask stamp spl_gc_close_ask writes, <gc dir>/<id>.closeask) after
# this lane's brief was written, and the lane has neither posted, got a message
# nor moved its heartbeat since; else 1 and the why (SPL-6971: such a keep was
# asked about once, nobody answered, and it ran 4 days). The stamp is never
# removed and ids are reused, so an older stamp is an earlier lane's.
spl_archived_seat_gc_idle() {
  local d="$1/$2" t f p
  if ! read -r t 2>/dev/null <"${ARCHIVED_SEATS_GC_DIR:-$1/dispatch/gc}/$2.closeask" || [[ ! "$t" =~ ^[0-9]+$ ]]; then
    printf '(the GC has not reported it done and idle)'; return 1
  fi
  if (( t < $(stat -c %Y "$d/lifetime/brief.md" 2>/dev/null || echo 0) )); then
    printf '(the GC close-ask predates its brief: an earlier lane of the same id)'; return 1
  fi
  f="$(ls -t "$d/outbox" 2>/dev/null | sed -n 1p)"
  if [[ -n "$f" ]] && (( $(stat -c %Y "$d/outbox/$f" 2>/dev/null || echo 0) > t )); then
    printf '(the GC reported it done and idle, but it posted since)'; return 1
  fi
  f="$(ls -td "$d"/inbox/* "$d"/archive/* 2>/dev/null | sed -n 1p)"
  if [[ -n "$f" ]] && (( $(stat -c %Y "$f" 2>/dev/null || echo 0) > t )); then
    printf '(the GC reported it done and idle, but it got a message since)'; return 1
  fi
  p="$(jq -r '.progress_ts // empty' "$d/heartbeat.json" 2>/dev/null)"
  if [[ -n "$p" ]] && (( $(date -d "$p" +%s 2>/dev/null || echo 0) > t )); then
    printf '(the GC reported it done and idle, but its heartbeat moved since)'; return 1
  fi
  return 0
}

# spl_archived_seat_desks ID -> `<workspace>/<desk box>`, one line per desk that
# holds ID's mailbox.
spl_archived_seat_desks() {
  if [[ -n "${ARCHIVED_SEATS_DESKS_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    $ARCHIVED_SEATS_DESKS_CMD "$1" 2>/dev/null; return 0
  fi
  { spl_desk_glob "*/*/spool/$1" "${LANE_ENV:-}" 2>/dev/null; spl_archived_seat_desks_closed "$1"; } |
    sed -E 's#^.*/desk/([^/]+/[^/]+)/spool/.*$#\1#' | sort -u
}

# spl_archived_seat_desks_closed ID -> ID's mailboxes under the roots
# spl_desk_glob skips: another user's, 0700 (measured 2026-11-07 on one box: 11
# workspaces under the agent user's, 4 under the box user's, which runs this
# cron). Read as that user, as in spl_desk_moved_to. A root left unread hides a
# workspace seat from the check above, so it would be freed: one WARN.
spl_archived_seat_desks_closed() {
  local me l u r
  local -a as=() roots=()
  me="$(id -un)"
  read -r -a as <<<"${SPL_DESK_AS_CMD:-sudo -n -u}"
  mapfile -t roots < <(spl_desk_roots "${LANE_ENV:-}")
  for l in "${roots[@]}"; do
    u="${l%%$'\t'*}" r="${l#*$'\t'}"
    [[ "$u" != "$me" && -n "$r" ]] || continue
    spl_desk_root_enterable "$r/desk" && continue
    if "${as[@]}" "$u" -- true </dev/null 2>/dev/null; then
      # shellcheck disable=SC2016 # expanded by the inner bash
      "${as[@]}" "$u" -- bash -c 'ls -d "$1"/desk/*/*/spool/"$2" 2>/dev/null' _ "$r" "$1" </dev/null
    else
      do_log "WARN $1: cannot read $u's desks as $me (no sudo -n rule to $u): a seat there is not seen" >&2
    fi
  done
  return 0
}

# spl_archived_seat_workspace_wide DESKS: 0 when the seat answers a workspace
# rather than one task: desks of 2+ workspaces, or a desk box other than this
# box's own (a responder or CI desk). A plain lane has one dir, on its
# workspace's desk of this box (measured 2026-11-07: 8 such lanes on one t1
# desk), so "has a desk dir" alone would exempt every lane.
spl_archived_seat_workspace_wide() {
  [[ -n "$1" ]] || return 1
  awk -F/ -v own="$LANE_BOX" '$2 != own { wide = 1 } !seen[$1]++ { n++ } END { exit !(wide || n > 1) }' <<<"$1"
}

# spl_archived_seat_binding LINE -> the topic a brief's binding line names:
# its first full uuid, else the 8 hex of a dispatch-<topic8> task, else a bare
# 8-hex short id; nothing for a line that names none (Task: dispatch-r15-01),
# and nothing for a line whose value starts with the word `none` (any case,
# markdown bold allowed, `**Topic:**` and `**Topic**:`): "Topic: none live (owner topic 476aff8f archived
# 11-05)" says the lane has NO topic, the topic8 after it is prose (SPL-5266).
spl_archived_seat_binding() {
  local line="${1:-}" t
  [[ -n "$line" ]] || return 0
  grep -qiE '^[*]*[A-Za-z-]+[*]*:[*[:space:]]*(none|n/a|na|no[[:space:]]+topic)([^A-Za-z0-9_-]|$)' <<<"$line" && return 0
  t="$(grep -oE '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' <<<"$line" | sed -n 1p)"
  [[ -n "$t" ]] || t="$(grep -oE '(^|[^0-9A-Za-z-])dispatch-[0-9a-f]{8}([^0-9A-Za-z-]|$)' <<<"$line" | grep -oE '[0-9a-f]{8}' | sed -n 1p)"
  [[ -n "$t" ]] || t="$(grep -oE '(^|[^0-9A-Za-z-])[0-9a-f]{8}([^0-9A-Za-z-]|$)' <<<"$line" | grep -oE '[0-9a-f]{8}' | sed -n 1p)"
  printf '%s' "$t"
}

# spl_archived_seat_topics BRIEF -> every topic the brief's binding lines
# name, one per line, first seen first: its `Ask-Topic:` lines, then its
# `Task:`, `Topic:` and `Discussion:` lines (markdown bold allowed), each read
# by spl_archived_seat_binding. A seat is bound to each of them: an R7 review
# seat reports on its review ask's task (Ask-Topic: <ask>) while its Topic:
# and Discussion: name the reviewed topic (SPL-7169: a-313 was never freed by
# the pause of its reviewed topic, the Ask-Topic: line alone was read).
# An 8-hex id whose full uuid is listed too is dropped (one topic, one read).
spl_archived_seat_topics() {
  local line
  { grep -E '^Ask-Topic:' "$1"; grep -E '^[*]*(Task|Topic|Discussion)[*]*:' "$1"; true; } 2>/dev/null |
    while IFS= read -r line; do spl_archived_seat_binding "$line"; echo; done |
    awk 'NF { l[++n] = $0; if (length($0) >= 36) full[substr($0, 1, 8)] = 1 }
      END { for (i = 1; i <= n; i++) if (!seen[l[i]]++ && !(length(l[i]) < 36 && l[i] in full)) print l[i] }'
}

# spl_archived_seat_same_topic A B: 0 when the two topic ids are one topic, in
# any case: the full uuid when both are full, else the first 8 hex (a Task:
# dispatch-<t8> line). The one matcher of the archive and the pause (SPL-7169).
spl_archived_seat_same_topic() {
  local a="${1,,}" b="${2,,}"
  if [[ ${#a} -ge 36 && ${#b} -ge 36 ]]; then [[ "$a" == "$b" ]]; else [[ "${a:0:8}" == "${b:0:8}" ]]; fi
}

# spl_archived_seat_bound TOPICS TOPIC: 0 when one of TOPICS (lines) is TOPIC.
spl_archived_seat_bound() {
  local b
  while IFS= read -r b; do [[ -n "$b" ]] && spl_archived_seat_same_topic "$b" "$2" && return 0; done <<<"$1"
  return 1
}

# spl_archived_seat_worktree ROOT ID -> the lane's own linked worktree (its
# registry rundir, named after the id, with a .git FILE); nothing for a seat
# that runs in a shared checkout or in no repo.
spl_archived_seat_worktree() {
  local d
  d="$(awk -F'\t' -v a="$2" '$1 == a { d = $4 } END { print d }' "$1/registry.tsv" 2>/dev/null)"
  [[ -n "$d" && "$(basename "$d")" == "$2" && -f "$d/.git" ]] && printf '%s' "$d"
}

# spl_archived_seat_git_counts DIR -> "<changed> <unpushed>": the porcelain
# lines, and the commits of HEAD on no remote branch. An unreadable tree
# answers "? ?", which keeps the lane.
spl_archived_seat_git_counts() {
  local g=(git -c safe.directory='*' -C "$1") c u
  c="$("${g[@]}" status --porcelain 2>/dev/null | wc -l)" || c="?"
  u="$("${g[@]}" rev-list --count HEAD --not --remotes 2>/dev/null)" || u="?"
  "${g[@]}" rev-parse --verify -q HEAD >/dev/null 2>&1 || { c="?" u="?"; }
  printf '%s %s' "${c:-?}" "${u:-?}"
}

# spl_archived_seat_free ROOT ID TOPIC AT DRY VERDICT NOTES: save the work of a
# `save` verdict (one that fails: the lane stays as it is, its kept line goes to
# NOTES/ID), put the lane's open issue on hold, then close and retire it.
spl_archived_seat_free() {
  local root="$1" id="$2" topic="$3" at="$4" dry="$5" key="" saved
  local reason="discussion archived by the owner (topic $topic, archived $at; SPL-3983): the hub closes its open issues at archive time and reopens them on an unarchive (SPL-5284)"
  if [[ "$6" == save* ]]; then
    saved="$(spl_archived_seat_save "$root" "$id" "${topic:0:8}" "${6#save$'\t'}" "$dry")"
    if [[ "$saved" != free ]]; then
      do_log "KEEP $id (topic $topic, archived $at): ${saved#keep$'\t'}"
      printf '%s\t%s\t%s\n' "$id" "$topic" "${saved#keep$'\t'}" >"$7/$id"; return 0
    fi
  fi
  [[ -s "$root/$id/lifetime/issue" && ! -e "$root/$id/lifetime/issue-end" ]] && key="$(head -1 "$root/$id/lifetime/issue")"
  if ((dry)); then
    do_log "WOULD free $id (topic $topic, archived $at)${key:+, its issue $key on hold}: tmux-close-window.sh --agent $id --retire"
    return 0
  fi
  if [[ -n "$key" ]]; then
    if [[ -n "${ARCHIVED_SEATS_ISSUE_CMD:-}" ]]; then
      AGENT_ID="$id" LANE_ISSUE_OP=end LANE_ISSUE_STATUS=onhold LANE_ISSUE_REASON="$reason" DRY_RUN=0 $ARCHIVED_SEATS_ISSUE_CMD
    else
      ( cd "$PROJ_PATH" && AGENT_ID="$id" LANE_ISSUE_OP=end LANE_ISSUE_STATUS=onhold LANE_ISSUE_REASON="$reason" DRY_RUN=0 \
          timeout 300 ./run -a do_spl_lane_issue </dev/null )
    fi || do_log "WARN $id: its issue $key was not put on hold (the close goes on)"
  fi
  if spl_archived_seat_close "$root" "$id"; then
    do_log "FREED $id (topic $topic, archived $at)${key:+, issue $key on hold}"
  else
    do_log "WARN $id: tmux-close-window.sh --agent $id --retire failed"
  fi
}

# spl_archived_seat_close ROOT ID: close and retire the lane; a test must give
# its own close command, so it never reaches a real window. The mark
# lane-rotate/closed.ID says it was on purpose (SPL-7970); it goes again when
# the lane's record is still there.
spl_archived_seat_close() {
  local close=("${PROJ_PATH}/src/bash/features/spawn-agents/scripts/tmux-close-window.sh") rc=0
  local mark="${LEASE_DIR:-$1/dispatch}/lane-rotate/closed.$2"
  if [[ -n "${ARCHIVED_SEATS_CLOSE_CMD:-}" ]]; then
    # shellcheck disable=SC2206 # a command line, split on purpose
    close=($ARCHIVED_SEATS_CLOSE_CMD)
  elif [[ "${SPOOL_TEST:-}" == 1 ]]; then
    do_log "FATAL SPOOL_TEST=1 and no ARCHIVED_SEATS_CLOSE_CMD: $2 is not closed"; return 1
  fi
  [[ ! -d "${mark%/*}" ]] || { echo archived-seats-free >"$mark"; } 2>/dev/null || do_log "WARN $2: cannot write $mark"
  SPOOL_ROOT="$1" timeout 300 bash "${close[@]}" --agent "$2" --retire </dev/null || rc=$?
  [[ ! -e "$1/agents/$2.json" ]] || rm -f "$mark"
  return "$rc"
}

# spl_archived_seats_blocker KEPT DRY: ONE blocker to the orchestrator naming
# every kept lane, sent only when a kept (id, topic, reason) is new since the
# last one (the state file holds the last set). SPL-6971: a lane kept 24 h or
# more is asked about again, once a day per lane, never once per run
# (kept.<box>.keys.asked holds each key's first seen and last asked epochs).
spl_archived_seats_blocker() {
  local kept="$1" dry="$2" dir f keys new ages due now body ids
  [[ -n "$kept" ]] || return 0
  dir="${ARCHIVED_SEATS_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/archived-seats-free}"
  f="$dir/kept.$LANE_BOX.keys"
  now="${ARCHIVED_SEATS_NOW:-$(date +%s)}"
  keys="$(awk -F'\t' 'NF { r = $3; sub(/:.*/, "", r); sub(/ in \/.*/, "", r); print $1 "\t" $2 "\t" r }' <<<"$kept" | sort -u)"
  new="$(comm -23 <(printf '%s\n' "$keys") <(sort -u "$f" 2>/dev/null))"
  ages="$(spl_archived_seats_ages "$f.asked" "$keys" "$now")"
  due="$(awk -F'\t' -v n="$now" 'n - $4 >= 86400 && n - $5 >= 86400 { print $1 }' <<<"$ages" | sort -u)"
  if [[ -n "$new" ]]; then
    ids='*'
    body="$(spl_archived_seats_body "$kept" '**BLOCKER** archived discussion, lanes kept on %s (SPL-3983): their topic is archived, but the code cannot free them.')"
  elif [[ -n "$due" ]]; then
    ids="$(tr '\n' ' ' <<<"$due")"
    kept="$(awk -F'\t' -v ids=" $ids" 'index(ids, " " $1 " ")' <<<"$kept")"
    body="$(spl_archived_seats_body "$kept" '**ASK** archived discussion, lanes still kept on %s 24 h or more (SPL-6971, asked once a day per lane): their topic is archived, but the code cannot free them.')"
  else
    do_log "INFO the kept lanes were all in the last blocker, none kept 24 h since its last ask: none sent"
    ((dry)) || { mkdir -p "$dir" && printf '%s\n' "$ages" >"$f.asked.tmp" && mv "$f.asked.tmp" "$f.asked"; }
    return 0
  fi
  if ((dry)); then do_log "WOULD send the orchestrator this blocker:"$'\n'"$body"; return 0; fi
  local send="${ARCHIVED_SEATS_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  if SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" bash "$send" --from "${ARCHIVED_SEATS_FROM:-$(spl_role_seat 1)}" --to orchestrator \
      --kind blocker --task archived-seats-free --body "$body" >/dev/null 2>&1 8>&- 9>&-; then
    mkdir -p "$dir" && printf '%s\n' "$keys" >"$f"
    awk -F'\t' -v OFS='\t' -v n="$now" -v ids=" $ids" 'ids == " *" || index(ids, " " $1 " ") { $5 = n } 1' <<<"$ages" >"$f.asked.tmp" && mv "$f.asked.tmp" "$f.asked"
    do_log "SENT the orchestrator one blocker: $(grep -c . <<<"$kept") kept lane(s)"
  else
    do_log "WARN the blocker to the orchestrator was not sent; the next run tries again"
  fi
}

# spl_archived_seats_ages FILE KEYS NOW -> `<id>\t<topic>\t<reason>\t<first
# seen>\t<last asked>` for each kept key: its row in FILE, else NOW for both (a
# new key, or one kept before FILE existed).
spl_archived_seats_ages() {
  awk -F'\t' -v OFS='\t' -v n="$3" 'FILENAME == ARGV[1] { if (NF >= 5) a[$1 FS $2 FS $3] = $4 OFS $5; next }
    NF { k = $1 FS $2 FS $3; print $1, $2, $3, (k in a ? a[k] : n OFS n) }' <(cat "$1" 2>/dev/null) - <<<"$2"
}

# spl_archived_seats_body KEPT HEAD -> the message: HEAD (its %s is the box),
# the decision asked, one line per kept lane, the rule.
spl_archived_seats_body() {
  # shellcheck disable=SC2059,SC2016 # HEAD is this file's own format string; the backticks are markdown
  printf "$2"' Decide each: free it (`tmux-close-window.sh --agent <id> --retire` on %s) or leave it.\n\n' "$LANE_BOX" "$LANE_BOX"
  awk -F'\t' 'NF { printf "- %s, topic %s: %s\n", $1, $2, $3 }' <<<"$1"
  printf '\nRule: csi-spl-doc/doc/md/fleet-rules-index.md (an archived discussion frees its agents); action do_spl_archived_seats_free.\n'
}
