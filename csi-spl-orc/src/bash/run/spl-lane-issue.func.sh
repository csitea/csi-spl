#!/bin/bash
#------------------------------------------------------------------------------
# @description A lane's issue, by code (owner HUM-10, t1 5ea2e615 msg 346238a8:
# @description "the concrete decision on what needs to be done and the tracking
# @description of the statuses must be reflected in the issues"). The rule:
# @description csi-spl-doc/doc/md/lane-issue-and-docs.md.
# @description   LANE_ISSUE_OP=place (the spawn path, spawn-core.inc.sh): link the
# @description     brief's `Issue: <KEY>` (or LANE_ISSUE_KEY) to the lane: status
# @description     wip, assignee the lane (kept when the brief says Issue-Role: shared
# @description     or another live agent holds it, SPL-7723), a comment; no key: create the issue,
# @description     title = the brief's heading, description = its text up to
# @description     the first `## ` + the topic link, under the spec 135 section
# @description     7.1 card (`## Source` + `## Restart`, owner Q4A); the key is
# @description     then posted back in the topic. Writes the key to
# @description     <spool root>/<id>/lifetime/issue and an `Issue:` line into
# @description     lifetime/brief.md. The issue the lane came from
# @description     (li_origin_from_brief, spec 153 3.12) goes to
# @description     lifetime/origin-issue, for the lane's row, and next to the
# @description     topic link under the card's `## Source`.
# @description     A filed issue needs a spec and an epic (owner HUM-10, t1
# @description     7a98c2d1 msg 5863d0d6: no issue without an epic and a git
# @description     spec): the brief's `Spec:` line (else its first
# @description     csi-spl-doc/specs/NNN-<slug>), a folder on origin/master,
# @description     and its `Epic: <KEY>` line, else the spec's pin ("Epic
# @description     SPL-74" in spec.md), else the tenant's one epic titled
# @description     "Spec NNN - ..." (the spec import's mapping). Missing:
# @description     refused in one FATAL line, nothing filed.
# @description     The required attributes go out as the create's own flags,
# @description     one field each, and the description gets no line of them
# @description     (spl_lane_issue_attrs, SPL-9355; `Context / Why:` from the
# @description     brief's own line, LANE_ISSUE_CONTEXT, or its heading and
# @description     topic; SPL-8204: `Scope & Non-Goals:` from the brief's own
# @description     line, LANE_ISSUE_SCOPE, or the brief's scope, a bug's
# @description     reproduction; SPL-8205: `Acceptance Criteria:` from the
# @description     brief's own line, LANE_ISSUE_ACCEPTANCE, or the brief's
# @description     tests, a bug's reproduction showing the expected result;
# @description     SPL-8206: `Traceability anchor:` from the brief's own line,
# @description     LANE_ISSUE_ANCHOR, or its epic, spec and discussion;
# @description     SPL-8207: the type, the first word of the brief's own
# @description     `Type & Priority:` line or LANE_ISSUE_TYPE_PRIO, or its class);
# @description     the hub will refuse a new issue without them (step 2).
# @description     A brief line `Kind: answer` (or LANE_ISSUE_ANSWER=1) labels
# @description     a filed issue `answer`: an evaluation or an answer to the owner.
# @description   LANE_ISSUE_OP=enqueue (do_spl_spawn_enqueue, SPL-8780): files
# @description     the issue of a queued row's BRIEF before any lane exists:
# @description     status todo, held by the filing desk until the lane is
# @description     placed (spl-lane-issue-enqueue.func.sh). AGENT_ID is the
# @description     dispatcher who queues it.
# @description   LANE_ISSUE_OP=discussion (whoever takes a discussion, at its
# @description     first answer; owner Q1A, spec 135 section 9): files the
# @description     discussion's issue, status eval, assignee AGENT_ID, title
# @description     LANE_ISSUE_TITLE, description LANE_ISSUE_TEXT + the topic
# @description     link, under the same card; `answer` label with
# @description     LANE_ISSUE_ANSWER=1; LANE_ISSUE_SPEC and LANE_ISSUE_EPIC as
# @description     the brief's lines above. Acks, chatter and announcements file
# @description     none. Prints the key and posts it back in the topic.
# @description   LANE_ISSUE_OP=end (the lane, when it ends without landing):
# @description     status LANE_ISSUE_STATUS (diss, onhold or blocked), a comment
# @description     with LANE_ISSUE_REASON, and lifetime/issue-end. The lane is
# @description     the actor when its box's desk seats and announces it, else
# @description     the desk acts and the comment names the lane (SPL-2287);
# @description     a lane the hub refuses from_not_announced is retried once
# @description     as the desk. The comment goes BEFORE the status change: the
# @description     close of an epic's last open issue auto-closes the epic
# @description     (SPL-1729), whose cascade archives this issue in the same
# @description     transaction, and a later comment answered not_found
# @description     (SPL-3064). An issue already at the target status (done
# @description     too) is ended: one OK line, no hub write, issue-end written.
# @description     A lane that only reviews or shares the key (li_review_lane:
# @description     placed on it, and an `Issue-Role: shared` brief line or a
# @description     review heading with an Author: line naming another lane or
# @description     a placement) is refused in one line naming the owner, any
# @description     status, nothing changed (SPL-6099): its exit needs no end.
# @description     A shared brief with no Author: line and no review heading
# @description     may end the key onhold, no other status, when no other live
# @description     lane of the fleet holds it (SPL-7824).
# @description   LANE_ISSUE_OP=end LANE_ISSUE_STATUS=done (SPL-2229: the lane's
# @description     work landed in ANOTHER repo, so no csi-spl commit can close
# @description     its key): LANE_LANDED_REPO=<name> LANE_LANDED_SHA=<sha>. The
# @description     name resolves ONLY through the cnf (spl_landed_repo: a
# @description     `name` of env.box.landed_repos, SPL-2420, or the basename
# @description     of a `src_dir` in csi-spl-cnf/csi-spl/all.env.yaml or
# @description     <ENV>.env.yaml, or the `repo` of a row of the workspace
# @description     box map, SPL-3794), never a lane-given path or URL; its clone
# @description     must be on this box (else refused, naming the cnf's box);
# @description     it is fetched (as its owner, or SPOOL_BOX_USER), then the
# @description     sha must pass `git merge-base --is-ancestor <sha>
# @description     origin/<trunk>` (the cnf's trunk, else origin/HEAD, else
# @description     master, else main). A `github: <owner>/<repo>` row with
# @description     no src_dir (SPL-4471: a clone no git may touch) is read
# @description     on GitHub only, from any box: `gh api` commits/<sha> and
# @description     compare/<trunk>...<sha> "behind" or "identical". Rows
# @description     also come from the box-side SPOOL_LANDED_REPOS_FILE
# @description     (default $SPOOL_ROOT/landed-repos.yaml, never in git,
# @description     the cnf's shape): a repo whose name stays out of the tree.
# @description     A landed_repos row may name more branches that count as
# @description     landed (`branches: [<branch>, ...]`, SPL-10300: work on a
# @description     customer's long-lived work branch); a lane never names one.
# @description     Then: status done, a comment naming
# @description     repo + sha, and lifetime/issue-end with both, which li_gate
# @description     passes. Anything else is refused in one line, nothing changed.
# @description     Landed is not live: the dispatcher's ACCEPTED still checks the
# @description     served build; this only replaces the orchestrator's hand-set
# @description     done (the SPL-1813 path, which stays).
# @description   LANE_ISSUE_OP=end LANE_ISSUE_STATUS=done (SPL-3471: an apply-only
# @description     lane, a terraform apply, an IAM grant or a prd action, lands no
# @description     commit): LANE_APPLIED_EVIDENCE="owner=<owner msg uuid>
# @description     accepted=<ACCEPTED msg uuid>". The owner msg must be on the
# @description     hub from a human (HUM-<n>); the ACCEPTED msg addressed to
# @description     this lane, from a role seat or a human (never the lane), its
# @description     body starting with ACCEPTED (spl-lane-issue-applied.func.sh,
# @description     which also says how a same-box ACCEPTED is checked). Then:
# @description     status done, one comment naming both ids, lifetime/issue-end
# @description     that li_gate passes. Anything else: one line, nothing changed.
# @description   A workspace lane (a `Workspace: <tenant>` brief line with a row
# @description     in the box map $SPOOL_ROOT/workspace-repos.tsv,
# @description     workspace-repo.inc.sh): its issue is filed, linked and ended
# @description     IN THAT WORKSPACE, as the map's desk agent (owner HUM-10 msgs
# @description     ca8a036d, dbead7a1: visible to all its members and agents),
# @description     under the brief's own Epic: line if any, with no csi-spl spec
# @description     check, and the key is not posted back in its topic (the
# @description     issue links it). lifetime/issue-tenant records the workspace
# @description     for the end and the exit gate; the closer closes it on
# @description     landing in the workspace's repo (ISSUE_CLOSE_WORKSPACE).
# @description     A Workspace: line with no map row: refused, nothing filed.
# @description     No Workspace: line and no key, a Topic: / Discussion: line
# @description     whose topic the desks of another workspace on this box read
# @description     (the lease's workspace asked first): place and enqueue add
# @description     `Workspace: <tenant>` to the brief and file there (SPL-10083,
# @description     spl-lane-issue-topic-ws.func.sh).
# @description   LANE_ISSUE_OP=assign (SPL-7172; do_spl_desk_up runs it when it
# @description     seats an agent): a placement the hub refused the lane as
# @description     assignee (bad_assignee: the hub takes only an agent its
# @description     roster announces, and a box announces only the agents seated
# @description     on its desk) left the issue with its holder (a new issue:
# @description     the placing desk, its reporter; never unassigned, SPL-7967)
# @description     and wrote lifetime/issue-assignee-pending (key, tenant, env,
# @description     placeholder). This assigns the lane to that key in that
# @description     tenant and removes the file; still not announced: kept, rc 0.
# @description   LANE_ISSUE_KEY on end or assign (SPL-8479): the key is the
# @description     lane's own (lifetime/issue, or the pending assignee file),
# @description     never the caller's; a LANE_ISSUE_KEY that differs from it
# @description     is refused in one FATAL line, nothing read from or written
# @description     to the hub: another issue moves with do_spl_issue_update.
# @description   LANE_ISSUE_OP=drop (SPL-8780): the queued row of BRIEF was
# @description     declined or dropped before placement: the issue filed at
# @description     its enqueue (`Issue-Filed: at the enqueue`), still todo,
# @description     ends diss with LANE_ISSUE_REASON; any other key, or one a
# @description     lane took, is left (spl-lane-issue-enqueue.func.sh).
# @description   LANE_ISSUE_OP=seat (SPL-8490; spawn-window.sh runs it once the
# @description     lane's window is up, on every spawn path): a pending
# @description     assignee seats the lane on this box's pinned desk
# @description     (do_spl_desk_up, which then assigns it), or, where the desk
# @description     scans the fleet spool root itself, retries the assign until
# @description     the sidecar announces it. No pinned desk: a WARN, no key
# @description     minted. Never fails (spl-lane-issue-seat.func.sh).
# @description Landing moves the issue on (the landed-fix rule: a commit on
# @description master that cites the key). Dry run unless DRY_RUN=0.
# @param AGENT_ID (required) - the lane's spool id, e.g. c-123
# @param LANE_ISSUE_OP (optional) - place (default) | enqueue | drop | discussion | end | assign | seat
# @param LANE_ISSUE_SEAT_TRIES (optional, seat) - assign tries on a desk that scans the fleet root, default 4
# @param LANE_ISSUE_SEAT_WAIT (optional, seat) - seconds between those tries, default 8
# @param LANE_ISSUE_PLACEMENT (needed, enqueue; optional, drop) - the queued row's <vendor>:<slug>
# @param BRIEF (optional, place; needed, enqueue and drop) - the brief file; default <spool root>/<id>/lifetime/brief.md
# @param LANE_ISSUE_KEY (optional) - place: an existing key to link, e.g. SPL-123; default the brief's Issue: line. end and assign take the lane's own key only: a different key is refused, nothing changed (SPL-8479; another issue: do_spl_issue_update ISSUE_REF=<key>)
# @param LANE_ISSUE_SPEC (place: default the brief's; needed, discussion) - the spec folder, csi-spl-doc/specs/NNN-<slug>, on origin/master
# @param LANE_ISSUE_EPIC (optional, place/discussion) - the level-1 epic key; default the brief's Epic: line, the spec's pin, the hub's "Spec NNN - ..." epic
# @param LANE_ISSUE_TOPIC (optional, place) - the discussion's topic id or its 8-hex short id; default the first one after "topic" (or "dispatch-") in the brief. The issue links it (SPL-1593, rdb 0194); none, or one the hub cannot resolve to exactly one topic of the tenant, links the tenant's default discussion and logs one WARN line naming the brief - a placement never fails on the link
# @param LANE_ISSUE_POST (optional, place/discussion) - 0: do not post a filed key back in its topic (default 1)
# @param LANE_ISSUE_ASKED_BY (optional, place) - the dispatcher another box's spawn request came from, <id>@<box> (spawn-remote.sh --serve sets it); the note in the topic names it and the lane's box; unset for a local spawn
# @param LANE_ISSUE_ANSWER (optional, place/discussion) - 1: label the filed issue `answer` (an evaluation, an answer to the owner)
# @param LANE_ISSUE_TITLE (needed, discussion) - what the work is
# @param LANE_ISSUE_TEXT (optional, discussion) - the owner's words that ask for it
# @param LANE_ISSUE_CONTEXT (optional) - the issue's `Context / Why:` value (SPL-8203); default the brief's own line, else its heading and topic (place) or the title and topic (discussion)
# @param LANE_ISSUE_SCOPE (optional) - the issue's `Scope & Non-Goals:` value (SPL-8204; a bug: its reproduction and expected vs actual); default the brief's own line, else a pointer to the brief's scope (place) or the discussion's decision (discussion)
# @param LANE_ISSUE_ACCEPTANCE (optional) - the issue's `Acceptance Criteria:` value (SPL-8205; what must be true for it to be done); default the brief's own line, else a pointer to the brief's tests (place) or the discussion's decision (discussion)
# @param LANE_ISSUE_ANCHOR (optional) - the issue's `Traceability anchor:` value (SPL-8206); default the brief's own line, else the epic, the spec and the discussion the issue is filed under
# @param LANE_ISSUE_TYPE_PRIO (optional) - the issue's type, its first word: Feature, Bug or Chore, e.g. `Bug, prio 2` (SPL-8207; the rest is not sent); default the brief's own `Type & Priority:` line, else its class (spl_lane_issue_type)
# @param LANE_ISSUE_STATUS (optional, end) - diss (default) | onhold (alias paused) | blocked | done (landed in another repo, or applied)
# @param LANE_ISSUE_REASON (needed, end and drop; optional with done) - why the lane ends without landing, or why its queued row was dropped
# @param LANE_LANDED_REPO (needed, end done in another repo) - the repo's cnf name, e.g. csi-rel or dvn-web
# @param LANE_LANDED_SHA (needed, end done in another repo) - the landed commit, 7-40 hex
# @param LANE_APPLIED_EVIDENCE (needed, end done applied) - "owner=<owner msg uuid> accepted=<ACCEPTED msg uuid>"
# @param LANE_APPLIED_OWNER_TENANT (optional, end done applied) - the workspace whose hub holds the owner msg, e.g. csitea; default TENANT_ID (the ACCEPTED is always read in TENANT_ID)
# @param ENV TENANT_ID (optional) - default LEASE_ENV / LEASE_TENANT of <spool root>/dispatch/lease.conf
# @param DESK_AGENT (optional) - the seated desk that files it; default the first seated of LEASE_MASTER, LEASE_ORCH, LEASE_FAILOVER
# @param DESK_BOX (optional) - default this box's desk box
# @param LANE_ISSUE_BOX (optional) - the box the lane runs on, when a desk on another box files its issue (spawn-remote.sh --issue sets it); default DESK_BOX
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param DRY_RUN (optional) - 1 (default) or 0
# @example AGENT_ID=c-123 BRIEF=/var/spool-hub/dispatch/x/brief.md DRY_RUN=0 ./run -a do_spl_lane_issue
# @example AGENT_ID=c-002 LANE_ISSUE_OP=discussion LANE_ISSUE_TOPIC=<uuid> LANE_ISSUE_TITLE='Evaluate the runner VM' LANE_ISSUE_ANSWER=1 DRY_RUN=0 ./run -a do_spl_lane_issue
# @example AGENT_ID=c-123 LANE_ISSUE_OP=end LANE_ISSUE_REASON='superseded by c-130' DRY_RUN=0 ./run -a do_spl_lane_issue
# @example AGENT_ID=c-123 LANE_ISSUE_OP=end LANE_ISSUE_STATUS=done LANE_LANDED_REPO=dvn-web LANE_LANDED_SHA=9c74186 DRY_RUN=0 ./run -a do_spl_lane_issue
# @example AGENT_ID=c-123 LANE_ISSUE_OP=end LANE_ISSUE_STATUS=done LANE_APPLIED_EVIDENCE='owner=<uuid> accepted=<uuid>' DRY_RUN=0 ./run -a do_spl_lane_issue
#------------------------------------------------------------------------------
do_spl_lane_issue() {
  declare -F spl_lane_issue_title >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-lane-issue-enqueue.func.sh"
  # shellcheck source=../features/spawn-agents/lib/lane-issue.inc.sh
  . "$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh" || return 1
  local root="${SPOOL_ROOT:-/var/spool-hub}" id="${AGENT_ID:-}" op="${LANE_ISSUE_OP:-place}" dry=1
  [[ "$id" =~ ^[A-Za-z]{1,3}-[0-9]{2,5}$ ]] || { do_log "FATAL AGENT_ID must be a lane's spool id like c-123, got: '$id'"; return 1; }
  [[ "$op" =~ ^(place|enqueue|drop|discussion|end|assign|seat)$ ]] || { do_log "FATAL LANE_ISSUE_OP must be place, enqueue, drop, discussion, end, assign or seat, got: '$op'"; return 1; }
  [[ "${LANE_ISSUE_STATUS:-}" == paused ]] && LANE_ISSUE_STATUS=onhold # SPL-6895: paused is onhold's alias, local and remote ends alike
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  SLI_LIFE="$(spl_lane_issue_life "$root" "$id")"
  # The lane's own box, read before a workspace's map row sets DESK_BOX; the hop
  # below forwards it with every LANE_* (SPL-7969).
  [[ -z "${LANE_ISSUE_BOX:-}" || "$LANE_ISSUE_BOX" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "FATAL LANE_ISSUE_BOX must be a box id like box-a, got: '$LANE_ISSUE_BOX'"; return 1; }
  local LANE_ISSUE_BOX="${LANE_ISSUE_BOX:-${DESK_BOX:-}}"
  spl_lane_issue_foreign_key "$id" "$op" || return 1
  [[ "$op" != end ]] || spl_lane_issue_shared "$id" || return 1
  spl_lane_issue_ws "$root" "$id" "$op" "$dry" || return 1
  spl_lane_issue_where "$root" || return 1
  # A desk that moved is 0700 under its owner: the seat scan below sees nothing
  # and the hub leg says "no desk for" (spec 069 8.4, R7 W2 of SPL-4985). The
  # taught end line runs as the box user, so the whole action re-runs as the owner.
  if [[ "$op" == end && -n "$SLI_WS" ]] && li_desk_elsewhere "$ENV" "$TENANT_ID" "$DESK_BOX"; then
    spl_lane_issue_end_far "$root" "$id" "$dry"; return
  fi
  local box="${DESK_BOX:-$(spl_desk_box_default)}" hop_to v
  local -a vars=(AGENT_ID BRIEF SPOOL_LANDED_REPOS_FILE SPOOL_WORKSPACE_REPOS_MAP)
  if hop_to="$(spl_desk_action_hop_to "$TENANT_ID" "$box")"; then
    while read -r v; do vars+=("$v"); done < <(compgen -v LANE_)
    spl_desk_action_hop do_spl_lane_issue "$hop_to" "$TENANT_ID" "$box" "${DESK_AGENT:-}" "${vars[@]}"; return $?
  fi
  spl_lane_issue_desk "$root" "$dry" || return 1
  [[ "$op" == assign ]] && op=assign_pending
  "spl_lane_issue_$op" "$root" "$id" "$dry"
}

# spl_lane_issue_life ROOT ID -> the lane's lifetime dir, which an end reads
# its key from and writes issue-end to: <root>/<id>/lifetime while the lane's
# spool dir exists, else the newest retired generation's
# <root>/.retired/<id>.<spawned-utc>[.<n>]/lifetime. A close
# (tmux-close-window.sh --retire, agent-id-retire.sh) moves the dir there, and
# an end after it found no key (c-168 closed before its exit-clean,
# 2026-10-29: SPL-4274 was ended through a hand-made spool root; SPL-4320). A
# live dir always wins, so a reused id never ends an older generation's issue,
# and <root>/<id> is never recreated.
spl_lane_issue_life() {
  local g
  if [[ ! -d "$1/$2" ]]; then
    g="$(for g in "$1/.retired/$2".*; do [[ -d "$g/lifetime" ]] && printf '%s\n' "${g##*/}"; done | LC_ALL=C sort -t. -k2,2 -k3,3n | tail -1)"
    [[ -n "$g" ]] && { printf '%s\n' "$1/.retired/$g/lifetime"; return 0; }
  fi
  printf '%s\n' "$1/$2/lifetime"
}

# spl_lane_issue_shared ID: an end of an issue the lane does not own is
# refused in one line naming the owner, nothing read or written (SPL-6099:
# the panel seats m-484 / m-486 ended their rounds' SPL-6081 / SPL-6080 diss
# while the rounds' rows were live). Not owning = li_review_lane: the key the
# lane was placed on, and an `Issue-Role: shared` brief line, or a review
# heading with an Author: line naming another lane or a placement. Such a
# lane's /exit-clean passes with no end (li_gate); the owner ends or lands it.
#
# SPL-7824 (c-024 on SPL-7557, paused): a shared brief with no Author: line and
# no review heading names no other owner. Its onhold end alone goes through, and
# only when no other live lane of the fleet holds the key (li_share_owner, which
# /exit-clean asks too); a holder that cannot be read refuses it.
spl_lane_issue_shared() {
  local d="${SLI_LIFE%/lifetime}" key owner rc=0
  key="$(spl_lane_issue_key "$SLI_LIFE")" || return 0
  owner="$(li_review_lane "${d%/*}" "${d##*/}" "$key")" || return 0
  if [[ "${LANE_ISSUE_STATUS:-diss}" == onhold ]]; then
    owner="$(li_share_owner "${d%/*}" "${d##*/}" "$key")" || rc=$?
    case $rc in
      1) do_log "INFO $key: lane $1 shares it by its brief, but no Author: is named and no other live lane of the fleet holds it: it may put it on hold (SPL-7824)"; return 0 ;;
      2) do_log "FATAL refused, nothing changed: cannot tell whether another lane holds $key: $owner; lane $1 only shares it by its brief, and on a PAUSED its /exit-clean passes with no end"; return 1 ;;
    esac
  fi
  do_log "FATAL refused, nothing changed: $key is $owner's, lane $1 only reviews or shares it (lifetime/origin-issue + its brief): its /exit-clean passes with no end, and $owner lands or ends $key"
  return 1
}

# spl_lane_issue_foreign_key ID OP: end and assign act on the lane's own key
# (lifetime/issue; assign: the key of lifetime/issue-assignee-pending), never
# on LANE_ISSUE_KEY. A caller that set it to another key meant another issue,
# and the end would have dissed the lane's own instead (SPL-8479: c-116's dry
# run of an end with LANE_ISSUE_KEY=SPL-8245 named its seed issue SPL-8228).
# Refused in one FATAL line, nothing read from or written to the hub. Unset,
# empty or equal to the lane's key: rc 0, the end unchanged.
spl_lane_issue_foreign_key() {
  local want="${LANE_ISSUE_KEY:-}" own="" p="$SLI_LIFE/issue-assignee-pending"
  [[ "$2" =~ ^(end|assign)$ && -n "$want" ]] || return 0
  [[ "$2" == assign && -s "$p" ]] && own="$(cut -f1 "$p" | sed -n 1p)"
  [[ -n "$own" ]] || own="$(spl_lane_issue_key "$SLI_LIFE")" || own=""
  [[ "$want" == "$own" ]] && return 0
  do_log "FATAL refused, nothing changed: LANE_ISSUE_OP=$2 acts on lane $1's own issue (${own:-none}), never on LANE_ISSUE_KEY=$want; to change $want use: cd csi-spl-orc && ISSUE_REF=$want ./run -a do_spl_issue_update"
  return 1
}

# spl_lane_issue_key LIFE -> the key of the lane whose lifetime dir is LIFE.
spl_lane_issue_key() {
  local d="${1%/lifetime}"
  li_key_of_agent "${d%/*}" "${d##*/}"
}

# spl_lane_issue_ws ROOT ID OP [DRY]: a workspace lane (workspace-repo.inc.sh) acts
# in its workspace. Place reads the brief's Workspace: line (none and no key:
# the workspace of its topic, spl_lane_issue_topic_ws, SPL-10083), end the lane's
# lifetime/issue-tenant (in SLI_LIFE); the map row sets ENV, TENANT_ID,
# DESK_AGENT and DESK_BOX (SLI_WS = the tenant, SLI_WS_ROW = the row). A lane
# of the lease's tenant sets SLI_WS empty. A workspace without a valid map row: FATAL.
spl_lane_issue_ws() {
  local root="$1" id="$2" op="$3" t="" row rc=0 brief="${BRIEF:-$1/$2/lifetime/brief.md}" from=""
  SLI_WS="" SLI_WS_ROW=""
  case "$op" in
    place|enqueue|drop) t="$(wr_tenant_of_brief "$brief")" ;;
    end|assign|seat) [[ -s "$SLI_LIFE/issue-tenant" ]] && t="$(cut -f1 "$SLI_LIFE/issue-tenant" | sed -n 1p)" ;;
  esac
  # Any Workspace: line, t1 included (wr_tenant_of_brief answers nothing for
  # t1), is the author's: no topic probe. Its line regex, the same.
  if [[ -z "$t" && "$op" =~ ^(place|enqueue)$ ]] &&
    ! wr_first_capture "$brief" "^[-*_ >]*Workspace[*_ ]*:[*_\` ]*(${WR_TENANT_RE})[*_\` ]*([[:space:]].*)?\$" >/dev/null; then
    declare -F spl_lane_issue_topic_ws >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-lane-issue-topic-ws.func.sh"
    row="$(spl_lane_issue_topic_ws "$root" "$brief")" || rc=$?
    (( rc != 2 )) || return 1
    if (( rc == 0 )); then
      t="${row%%$'\t'*}" from=" (its topic ${row#*$'\t'} is a topic of $t)"
      wr_row "$t" >/dev/null 2>&1 && { spl_lane_issue_ws_stamp "$brief" "$t" "${row#*$'\t'}" "${4:-1}" || return 1; }
    fi
    row="" rc=0
  fi
  [[ -n "$t" ]] || return 0
  row="$(wr_row "$t")" || rc=$?
  if (( rc != 0 )); then
    (( rc == 1 )) && do_log "FATAL refused, nothing filed: lane $id works in workspace $t$from, which has no row in the box map $(wr_map) (tenant, env, repo, clone, trunk, live url, desk agent, desk box; csi-spl-doc/doc/md/lane-issue-and-docs.md section 5)"
    return 1
  fi
  SLI_WS="$t" SLI_WS_ROW="$row"
  ENV="$(wr_field "$row" 1)" TENANT_ID="$t" DESK_AGENT="$(wr_field "$row" 6)" DESK_BOX="$(wr_field "$row" 7)"
  export ENV TENANT_ID DESK_AGENT DESK_BOX
}

# spl_lane_issue_where ROOT: ENV and TENANT_ID from the fleet lease when unset.
spl_lane_issue_where() {
  local conf="$1/dispatch/lease.conf"
  _sli_conf() { sed -n "s/^$1=\([A-Za-z0-9_.-]*\)\$/\1/p" "$conf" 2>/dev/null | tail -1; }
  ENV="${ENV:-$(_sli_conf LEASE_ENV)}"; TENANT_ID="${TENANT_ID:-$(_sli_conf LEASE_TENANT)}"
  [[ -n "$ENV" && -n "$TENANT_ID" ]] || { do_log "FATAL set ENV and TENANT_ID (no LEASE_ENV / LEASE_TENANT in $conf)"; return 1; }
  export ENV TENANT_ID
}

# spl_lane_issue_desk ROOT DRY: spl_lane_issue_where, then DESK_AGENT from the
# fleet lease when unset; the desk must be seated on this box (a live run only).
spl_lane_issue_desk() {
  local conf="$1/dispatch/lease.conf" a box
  spl_lane_issue_where "$1" || return 1
  SLI_BOX="${DESK_BOX:-$(spl_desk_box_default)}"    # the desk's box
  SLI_LANE_BOX="${LANE_ISSUE_BOX:-$SLI_BOX}"          # the lane's
  if [[ -z "${DESK_AGENT:-}" ]]; then
    do_spl_desk_cnf >/dev/null || return 1
    box="$SLI_BOX"
    local d first=""
    d="$(spl_desk_dir "$TENANT_ID" "$box")" || [[ $? -eq 1 ]] || return 1
    d+=/spool
    # The lease's seats first, then any other agent of the desk: the first
    # one the desk sidecar announces (SPL-1707), else the first seated.
    for a in $(_sli_conf LEASE_MASTER) $(_sli_conf LEASE_ORCH) $(_sli_conf LEASE_FAILOVER) \
             $(find "$d" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null | grep -E '^[A-Za-z]{1,3}-[0-9]{2,5}$' | sort); do
      [[ -d "$d/$a" ]] || continue
      first="${first:-$a}"
      spl_lane_issue_announced "$1" "$box" "$a" && { DESK_AGENT="$a"; break; }
    done
    if [[ -z "${DESK_AGENT:-}" ]]; then DESK_AGENT="$first"
    elif [[ "$DESK_AGENT" != "$first" ]]; then
      do_log "WARN the $box desk does not announce $first (the run report says it does not run, no lease mirror seats it on $box): filing as $DESK_AGENT" >&2
    fi
  fi
  if [[ -z "${DESK_AGENT:-}" ]]; then
    (( $2 )) && { DESK_AGENT="<a seated desk>"; return 0; }
    do_log "FATAL no seated desk of the lease (LEASE_MASTER, LEASE_ORCH, LEASE_FAILOVER) on this box in $TENANT_ID: set DESK_AGENT, or seat one with do_spl_desk_up"
    return 1
  fi
  export DESK_AGENT
}

# spl_lane_issue_announced FLEET_ROOT BOX ID: the desk sidecar on BOX announces
# ID, by its own rule (hubclient agent_run.go + agent_drop.go). With a fresh
# run report (FLEET_ROOT/dispatch/agent-run.tsv, at most 5 min old): an id it
# says runs, one a rotation holds, or a role seat (spl_is_role_seat) a lease mirror
# names on BOX; an older or no report drops nothing. A hub cli session acts
# only as an agent its box announced: on 2026-10-13 a satellite box's role seats were on a
# usage-limit screen, the lease moved to another box, that desk left c-002 out, and
# every spawn there was refused from_not_announced at this step.
spl_lane_issue_announced() {
  local fleet="$1" box="$2" id="$3" rep="$1/dispatch/agent-run.tsv" st f
  [[ -f "$rep" ]] || return 0
  (( $(date +%s) - $(stat -c %Y "$rep" 2>/dev/null || echo 0) <= 300 )) || return 0
  st="$(awk -F'\t' -v id="$id" '$1 == id { v = $2 "\t" $3 } END { print v }' "$rep")"
  [[ "$st" == run || "$st" == run$'\t'* || "$st" == $'stop\theld:'* ]] && return 0
  declare -F spl_is_role_seat >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  spl_is_role_seat "$id" || return 1
  for f in lease lease.orch; do
    [[ "$(awk 'NR == 1 { print $1 }' "$fleet/dispatch/$f" 2>/dev/null)" == "$id@$box" ]] && return 0
  done
  return 1
}

# spl_lane_issue_hub OP ARGS: the hub call, or the plan line in a dry run.
spl_lane_issue_hub() {
  if (( SLI_DRY )); then do_log "INFO DRY_RUN would: spool issue $* (as $DESK_AGENT, $ENV/$TENANT_ID)" >&2; return 0; fi
  spl_desk_issue_run "$@"
}

# spl_lane_issue_same A B: rc 0 when A and B name one agent. A bare id is the
# one of this desk's box: every machine numbers its lanes on its own, so
# c-123@box-a and c-123@box-b are two agents (spec 061 3.3.1).
spl_lane_issue_same() {
  local a="$1" b="$2"
  [[ -n "$a" && -n "$b" ]] || return 1
  [[ "$a" == *@* ]] || a+="@${SLI_BOX:-}"
  [[ "$b" == *@* ]] || b+="@${SLI_BOX:-}"
  [[ "$a" == "$b" ]]
}

# spl_lane_issue_refused ANSWER WHO -> what a bad_assignee answer says of WHO:
# two boxes announce the id, or no box does (SPL-7969: both read as the second).
spl_lane_issue_refused() {
  if [[ "$1" == *' is ambiguous'* ]]; then printf 'the hub calls %s ambiguous, more than one box announces the id' "$2"
  else printf "the hub's roster does not announce %s (not seated on the %s desk)" "$2" "$TENANT_ID"; fi
}

# spl_lane_issue_assign OP ARGS: the call with --assignee the lane ($id of
# the caller) as <id>@<the lane's box>: the hub refuses a bare id that two
# boxes announce (SPL-7969). It takes only agents its roster announces
# (checkAssignee), and a box announces only the agents seated on its desk of that tenant: a
# lane is seated only when it has a desk role or posts through spool_reply
# (do_spl_desk_up_all, spool-mcp.sh --seat). Not announced (bad_assignee):
# the call again WITHOUT --assignee, so the issue is never unassigned (owner
# msgs fa1c4990, 5eed8c23, SPL-7967: the hub refuses to clear an assignee and
# gives a new issue its reporter): an update keeps the current holder, a
# create is held by the placing desk until the lane is seated. That holder is
# a placeholder, not a keeper (SPL-7172: 21 wip issues stayed c-002@<box>):
# lifetime/issue-assignee-pending.new (a file: the call runs in a $( )
# subshell, where a variable is lost) holds "<id>\t<placeholder>", from which
# the placement writes lifetime/issue-assignee-pending; do_spl_desk_up assigns
# the lane once it is seated (LANE_ISSUE_OP=assign) and takes the issue from
# the placeholder. The lane stays named in the description and the placement
# comment.
spl_lane_issue_assign() {
  local out rc=0 who="$id@$SLI_LANE_BOX"
  if [[ -n "${SLI_ROW:-}" ]]; then  # SPL-8780: a queued row has no lane yet: the hub's reporter holds the issue
    out="$(RUN_STDOUT_IS_DATA=1 spl_lane_issue_hub "$@" 2>&1)" || { do_log "FATAL spool issue $1 for the queued row $SLI_ROW: $out" >&2; return 1; }
    printf '%s\n' "$out"; return 0
  fi
  (( SLI_DRY )) && { spl_lane_issue_hub "$@" --assignee "$who"; return; }
  out="$(RUN_STDOUT_IS_DATA=1 spl_lane_issue_hub "$@" --assignee "$who" 2>&1)" || rc=$?
  if (( rc != 0 )) && [[ "$out" == *bad_assignee* ]]; then
    do_log "WARN $(spl_lane_issue_refused "$out" "$who"): the issue keeps its holder (a new one: the placing desk) until do_spl_desk_up seats $id (lifetime/issue-assignee-pending)" >&2
    rc=0; out="$(RUN_STDOUT_IS_DATA=1 spl_lane_issue_hub "$@" 2>&1)" || rc=$?
    mkdir -p "$SLI_LIFE" && printf '%s\t%s\n' "$id" "$(spl_lane_issue_assignee_of <<<"$out")" >"$SLI_LIFE/issue-assignee-pending.new"
  fi
  (( rc == 0 )) || { do_log "FATAL spool issue $1 for $id: $out" >&2; return 1; }
  printf '%s\n' "$out"
}

# spl_lane_issue_assign_pending ROOT ID DRY (LANE_ISSUE_OP=assign, SPL-7172):
# the lane's pending assignee, retried. lifetime/issue-assignee-pending holds
# "<key>\t<tenant>\t<env>\t<placeholder>" (written by a placement the hub
# answered bad_assignee; the placeholder held it meanwhile and never keeps it)
# and, only for a lane on another box than the desk's, "\t<lane's box>". Without
# it the lane is on the box that seats it (DESK_BOX of do_spl_desk_up). Nothing pending, or another tenant / env: one OK line, no hub
# call. Still not announced: one INFO line, the file kept, rc 0. Assigned:
# the file removed. do_spl_desk_up runs it after it seats an agent.
spl_lane_issue_assign_pending() {
  local p="$SLI_LIFE/issue-assignee-pending" key ten env held out rc=0 keep who box
  [[ -s "$p" ]] || { do_log "OK $2 has no pending assignee"; return 0; }
  IFS=$'\t' read -r key ten env _ <"$p"
  held="$(sed -n 1p "$p" | cut -f4)" box="$(sed -n 1p "$p" | cut -f5)"  # not by read: an empty field would shift them
  SLI_LANE_BOX="${box:-$SLI_LANE_BOX}" who="$2@${box:-$SLI_LANE_BOX}"
  [[ "$key" =~ ^${LI_KEY_RE}$ ]] || { do_log "FATAL $p holds no issue key: '$key'"; return 1; }
  [[ "$ten" == "$TENANT_ID" && "$env" == "$ENV" ]] || { do_log "OK $key of $2 is in $ten ($env), not $TENANT_ID ($ENV): nothing assigned here"; return 0; }
  SLI_DRY="$3"
  if keep="$(spl_lane_issue_keeper "$1" "$key" "$2" "$SLI_LIFE/brief.md" "$held")"; then
    spl_lane_issue_hub comment --ref "$key" --body "Lane $2 is seated on $key; the assignee is left as it is: $keep." >/dev/null || return 1
    (( SLI_DRY )) || rm -f "$p"
    do_log "OK $key is not assigned to $2: $keep (SPL-7723)"; return 0
  fi
  (( SLI_DRY )) && { spl_lane_issue_hub update --ref "$key" --assignee "$who"; return 0; }
  out="$(RUN_STDOUT_IS_DATA=1 spl_lane_issue_hub update --ref "$key" --assignee "$who" 2>&1)" || rc=$?
  if (( rc != 0 )) && [[ "$out" == *bad_assignee* ]]; then
    do_log "INFO $(spl_lane_issue_refused "$out" "$who"): $key stays with ${held:-its holder}, $p kept"; return 0
  fi
  (( rc == 0 )) || { do_log "FATAL spool issue update --ref $key --assignee $who: $out"; return 1; }
  rm -f "$p"; do_log "OK $key is assigned to $who"
}

# spl_lane_issue_assignee_of [unstarted]: the assignee of the issue in a spool
# issue answer on stdin (its last JSON line); "" when there is none or it does
# not parse. `unstarted`: also "" for an issue still todo with its reporter,
# which nobody has started (filed at the enqueue, SPL-8780).
spl_lane_issue_assignee_of() {
  python3 -c '
import json, sys
j = [l for l in sys.stdin.read().splitlines() if l.startswith("{")]
try:
    r = json.loads(j[-1]).get("result") or {}
    i = r.get("issue", r) or {}
    a = i.get("assignee") or ""
    if sys.argv[1:] == ["unstarted"] and i.get("status") == "todo" and a.split("@")[0] == (i.get("created_by") or "").split("@")[0]:
        a = ""
    print(a)
except Exception:
    pass' "$@" 2>/dev/null
}

# spl_lane_issue_keeper ROOT KEY ID BRIEF [PLACEHOLDER] -> why the placed key KEY keeps its
# assignee, rc 0; rc 1: lane ID may take it (SPL-7723: SPL-7711 went c-039 ->
# c-055 at a desk up and -> c-060 at an R7 seat's placement, SPL-7712 c-047 ->
# c-049). Kept: BRIEF says `Issue-Role: shared` (the lane works on another
# lane's issue), or the hub names another agent as the assignee and that agent
# is live (spl_lane_issue_holder_live). Taken: no assignee, the lane itself, a
# member (HUM-*), a gone agent, the PLACEHOLDER (optional 5th arg: who held it
# for the lane while the hub did not announce it, SPL-7967), an issue still
# todo with its reporter (SPL-8780: filed at the enqueue), or an unreadable
# issue. A dry run reads nothing.
spl_lane_issue_keeper() {
  local a
  if grep -qiE '^[-*_ >]*Issue[- ]Role[*_ ]*:[*_` ]*shared([^A-Za-z]|$)' "$4" 2>/dev/null; then
    printf '%s\n' 'the brief says Issue-Role: shared'; return 0
  fi
  (( SLI_DRY )) && return 1
  a="$(RUN_STDOUT_IS_DATA=1 spl_desk_issue_run get --ref "$2" 2>/dev/null | spl_lane_issue_assignee_of unstarted)"
  [[ -n "$a" && "$a" != HUM-* ]] || return 1
  if spl_lane_issue_same "$a" "$3@$SLI_LANE_BOX" || spl_lane_issue_same "$a" "${5:-}"; then return 1; fi
  spl_lane_issue_holder_live "$1" "$a" || return 1
  printf '%s\n' "$a holds it, a live agent"
}

# spl_lane_issue_holder_live ROOT ASSIGNEE: rc 1 only when this box proves the
# agent gone: ASSIGNEE (<id> or <id>@<box>) is on this desk's box and its desk
# sidecar does not announce it (spl_lane_issue_announced: a fresh run report
# without it). An agent of another box, or no fresh report, counts as live:
# keeping a stale assignee costs a comment, taking a live one's issue costs it
# its lane.
spl_lane_issue_holder_live() {
  local id="${2%%@*}" box=""
  [[ "$2" == *@* ]] && box="${2#*@}"
  [[ -z "$box" || "$box" == "${SLI_BOX:-}" ]] || return 0
  spl_lane_issue_announced "$1" "${SLI_BOX:-}" "$id"
}

# spl_lane_issue_reviews ID KEY BRIEF (SPL-6294, b40-02): rc 0 when the lane
# only reviews KEY by li_review_lane's review heading + Author: line, read from
# BRIEF with SLI_ORIGIN as its origin (lifetime/origin-issue is written after
# the placement). An R7 seat is placed on a fix that landed first (rulebook
# 2.11.3): the closer set the key done, and a wip here reopened it for good.
# Such a placement leaves the status and the assignee alone. The copy drops
# its `Issue-Role:` lines, so li_review_lane judges by heading + Author: only:
# an R7 seat's brief carries `Issue-Role: shared` (doc row 1.6, the enqueue
# stamp) and is still a reviewer; a shared row lane with no review heading is
# not one and may reopen its shared key (SPL-6152).
spl_lane_issue_reviews() {
  local tmp rc=1
  [[ -r "$3" && "$SLI_ORIGIN" == "$2" ]] || return 1
  tmp="$(mktemp -d)" || return 1
  mkdir -p "$tmp/$1/lifetime" && grep -viE '^[-*_ >]*Issue[- ]Role[*_ ]*:' "$3" >"$tmp/$1/lifetime/brief.md"
  printf '%s\n' "$2" >"$tmp/$1/lifetime/origin-issue" &&
    li_review_lane "$tmp" "$1" "$2" >/dev/null && rc=0
  rm -rf "$tmp"; return "$rc"
}

spl_lane_issue_place() {
  local root="$1" id="$2" life="$1/$2/lifetime" brief key topic topic0 title desc out rc=0 st=wip keep filed=""
  SLI_DRY="$3"
  rm -f "$life/issue-assignee-pending.new"
  brief="${BRIEF:-$life/brief.md}"
  key="${LANE_ISSUE_KEY:-$(li_key_from_brief "$brief")}"
  topic="${LANE_ISSUE_TOPIC:-$(spl_lane_issue_topic "$brief")}"; topic0="$topic"
  ! li_filed_at_enqueue "$brief" || filed=1  # SPL-8780: the lane's own issue, never its origin
  SLI_ORIGIN="$(li_origin_from_brief "$brief" "$([[ -n "$filed" ]] || printf %s "$key")")"
  if [[ -n "$key" ]]; then
    [[ "$key" =~ ^${LI_KEY_RE}$ ]] || { do_log "FATAL LANE_ISSUE_KEY must be an issue key like SPL-12, got: '$key'"; return 1; }
    if spl_lane_issue_reviews "$id" "$key" "$brief"; then st='status and assignee left as they are'
      spl_lane_issue_hub comment --ref "$key" --body "Review lane $id placed on $key, $st.${topic:+ Topic: $(spl_lane_issue_link "$topic")}" >/dev/null || return 1
    elif keep="$(spl_lane_issue_keeper "$root" "$key" "$id" "$brief")"; then st="wip, assignee kept: $keep"
      spl_lane_issue_hub update --ref "$key" --status wip >/dev/null || return 1
      spl_lane_issue_hub comment --ref "$key" --body "Lane $id placed on $key, status wip; the assignee is left as it is: $keep.${topic:+ Topic: $(spl_lane_issue_link "$topic")}" >/dev/null || return 1
    else
      spl_lane_issue_assign update --ref "$key" --status wip >/dev/null || return 1
      spl_lane_issue_hub comment --ref "$key" --body "Lane $id placed on $key, status wip.${topic:+ Topic: $(spl_lane_issue_link "$topic")}" >/dev/null || return 1
    fi
    spl_lane_issue_source_links "$key" "$topic" "$brief"
    [[ -z "$filed" ]] || spl_lane_issue_post "$key" "$(li_filed_topic "$brief")" "$(spl_lane_issue_title "$brief")" progress
  else
    [[ -r "$brief" ]] || { do_log "FATAL no issue key and no readable brief to file one from ($brief): pass LANE_ISSUE_KEY=<KEY> or BRIEF=<file>"; return 1; }
    if [[ -n "${SLI_WS:-}" ]]; then
      SLI_SPEC="${LANE_ISSUE_SPEC:-}" SLI_EPIC="${LANE_ISSUE_EPIC:-$(li_epic_from_brief "$brief")}"
    else
      spl_lane_issue_guard "${LANE_ISSUE_SPEC:-$(li_spec_from_file "$brief")}" "${LANE_ISSUE_EPIC:-$(li_epic_from_brief "$brief")}" || return 1
    fi
    title="$(spl_lane_issue_title "$brief")"
    [[ -n "$title" ]] || { do_log "FATAL the brief $brief has no heading to title the issue with"; return 1; }
    [[ -n "$topic" ]] || {
      topic="$(spl_lane_issue_default_topic)"
      do_log "WARN brief $brief names no topic: the issue links the default discussion $topic of $TENANT_ID (SPL-1593)" >&2
    }
    spl_lane_issue_attrs "$brief" "$topic" "$title"
    desc="$(mktemp)"
    { spl_lane_issue_card '<new>' "$topic" "$brief" 'the lane starts from its brief'
      spl_lane_issue_text "$brief"
      printf '\n- Lane: %s\n' "$id"
      [[ "$topic" =~ ^[0-9a-f]{8}-[0-9a-f-]{27}$ ]] && printf -- '- Topic: %s\n' "$(spl_lane_issue_link "$topic")"
    } >"$desc"
    grep -qiE '^Kind:[[:space:]]*answer[[:space:]]*$' "$brief" && LANE_ISSUE_ANSWER=1
    out="$(spl_lane_issue_file wip "$title" "$desc" "$brief")" || rc=$?
    key="${out%%$'\t'*}"; [[ -n "${out#*$'\t'}" ]] && topic="${out#*$'\t'}"
    (( rc == 0 )) && spl_lane_issue_keyed "$key" "$desc" "$topic" && spl_lane_issue_post "$key" "$topic" "$title" progress
    rm -f "$desc"
    (( rc == 0 )) || return 1
  fi
  spl_lane_issue_more_topics "$key" "$brief" "$topic" "$topic0"
  if (( SLI_DRY )); then do_log "OK DRY_RUN $id -> issue $key ($st); nothing written. Re-run with DRY_RUN=0."; return 0; fi
  mkdir -p "$life" && printf '%s\n' "$key" >"$life/issue" || { do_log "FATAL cannot write $life/issue"; return 1; }
  chmod 0664 "$life/issue" 2>/dev/null
  rm -f "$life/origin-issue" "$life/issue-assignee-pending"
  if [[ -s "$life/issue-assignee-pending.new" ]]; then
    printf '%s\t%s\t%s\t%s%s\n' "$key" "$TENANT_ID" "$ENV" "$(cut -f2 "$life/issue-assignee-pending.new")" "$([[ "$SLI_LANE_BOX" == "$SLI_BOX" ]] || printf '\t%s' "$SLI_LANE_BOX")" >"$life/issue-assignee-pending" && chmod 0664 "$life/issue-assignee-pending" 2>/dev/null
  fi
  rm -f "$life/issue-assignee-pending.new"
  [[ -z "$SLI_ORIGIN" ]] || { printf '%s\n' "$SLI_ORIGIN" >"$life/origin-issue" && chmod 0664 "$life/origin-issue" 2>/dev/null; }
  if [[ -n "${SLI_WS:-}" ]]; then
    printf '%s\t%s\n' "$SLI_WS" "$ENV" >"$life/issue-tenant" || { do_log "FATAL cannot write $life/issue-tenant"; return 1; }
    chmod 0664 "$life/issue-tenant" 2>/dev/null
  fi
  if [[ -w "$life/brief.md" ]] && ! li_key_from_brief "$life/brief.md" >/dev/null; then printf '\nIssue: %s\n' "$key" >>"$life/brief.md"; fi
  do_log "OK $id carries issue $key ($st)${SLI_WS:+ in workspace $SLI_WS}"
}

# spl_lane_issue_file STATUS TITLE DESC_FILE [BRIEF] -> "<key>\t<topic>" ("<new>"
# in a dry run): created with the flags of SLI_ATTRS (spl_lane_issue_attrs),
# the lane ($id of the caller) assigned, labelled
# `answer` when LANE_ISSUE_ANSWER=1, and with the brief's class when its
# `Class:` is bug, refactor or alert (spl_lane_issue_class): the hub's prio
# default reads it (SPL-4725, hub/issue_prio_default.go). <topic> is the discussion the hub linked
# (SPL-1593) from the card's Source line. When the hub resolves none (no such
# topic in the tenant, an ambiguous short id), one WARN line names the brief
# and the create runs once more on the tenant's default discussion: a
# placement never fails on the link (c-002, dispatch-fcf09921 msg c5c7d032).
# A workspace issue the hub refuses for its missing epic (issue_attrs_required,
# spec 135 section 12.5) is filed once more under that workspace's oldest open
# epic, with one WARN line; the fleet's own workspace gets no such retry.
spl_lane_issue_file() {
  local out key rc=0 def err epic
  local -a lab=() ep=() names=()
  local n cls
  [[ "${LANE_ISSUE_ANSWER:-0}" == 1 ]] && names+=(answer)
  cls="$(spl_lane_issue_class "${4:-}")"
  [[ -n "$cls" ]] && names+=("$cls")
  for n in "${names[@]}"; do spl_lane_issue_label "$n" || return 1; done
  if (( ${#names[@]} )); then lab+=(--labels "$(IFS=,; printf '%s' "${names[*]}")"); fi
  # A workspace issue may stand alone (no epic in that workspace yet).
  [[ -n "${SLI_EPIC:-}" || -z "${SLI_WS:-}" ]] && ep=(--epic "${SLI_EPIC:-}")
  [[ -z "${SLI_PRIO:-}" ]] || lab+=(--priority "$SLI_PRIO")
  err="$(mktemp)"
  out="$(spl_lane_issue_assign create --title "$2" --description-file "$3" "${SLI_ATTRS[@]}" --status "$1" "${lab[@]}" "${ep[@]}" 2>"$err")" || rc=$?
  if (( rc != 0 )) && [[ -n "${SLI_WS:-}" && ${#ep[@]} -gt 0 ]] && grep -q unknown_parent "$err"; then
    do_log "WARN brief ${4:-<none>}: epic $SLI_EPIC is no epic of workspace $SLI_WS (unknown_parent): the issue is filed without one" >&2
    ep=(); rc=0; out="$(spl_lane_issue_assign create --title "$2" --description-file "$3" "${SLI_ATTRS[@]}" --status "$1" "${lab[@]}" 2>"$err")" || rc=$?
  fi
  if (( rc != 0 )) && [[ -n "${SLI_WS:-}" ]] && grep -qE 'issue_attrs_required.*missing: ([^.]*; )?epic[;.]' "$err" && epic="$(spl_lane_issue_oldest_epic)"; then
    do_log "WARN brief ${4:-<none>}: workspace $SLI_WS files no issue without an epic: the issue goes under its oldest open epic $epic (SPL-9355)" >&2
    ep=(--epic "$epic"); rc=0; out="$(spl_lane_issue_assign create --title "$2" --description-file "$3" "${SLI_ATTRS[@]}" --status "$1" "${lab[@]}" "${ep[@]}" 2>"$err")" || rc=$?
  fi
  def="$(spl_lane_issue_default_topic)"
  if (( rc != 0 )) && [[ "$(cat "$err")" =~ (discussion_required|unknown_discussion|ambiguous_discussion) ]] &&
    ! grep -qx "/t/$def" "$3"; then
    do_log "WARN brief ${4:-<none>}: topic $(sed -n '2p' "$3") did not resolve in $TENANT_ID (${BASH_REMATCH[1]}): the issue links the default discussion $def (SPL-1593)" >&2
    sed -i "2s|.*|/t/$def|" "$3"
    rc=0; out="$(spl_lane_issue_assign create --title "$2" --description-file "$3" "${SLI_ATTRS[@]}" --status "$1" "${lab[@]}" "${ep[@]}" 2>"$err")" || rc=$?
  fi
  cat "$err" >&2; rm -f "$err"
  (( rc == 0 )) || return 1
  (( SLI_DRY )) && { printf '<new>\t%s\n' "$(sed -n '2s|^/t/||p' "$3")"; return 0; }
  key="$(printf '%s' "$out" | python3 -c 'import json,sys
j = [l for l in sys.stdin.read().splitlines() if l.startswith("{")]
r = json.loads(j[-1]).get("result") or {}
r = r.get("issue", r) if isinstance(r, dict) else {}
r = r if isinstance(r, dict) else {}
ds = [d.get("task_id", "") for d in r.get("discussions") or [] if isinstance(d, dict)]
print(r.get("key", "") + "\t" + (ds[0] if ds else ""))' 2>/dev/null)" || rc=$?
  [[ $rc -eq 0 && "${key%%$'\t'*}" =~ ^${LI_KEY_RE}$ ]] || { do_log "FATAL the hub filed no key for $id: $out" >&2; return 1; }
  printf '%s\n' "$key"
}

# spl_lane_issue_oldest_epic -> the key of the oldest open epic or feature of
# the workspace (the hub's own "open": live, not done, not diss; the same age:
# the lower number); rc 1 when it has none or the read fails.
spl_lane_issue_oldest_epic() {
  declare -F spl_issue_list_fetch >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-issue-list.func.sh"
  RUN_STDOUT_IS_DATA=1 spl_issue_list_fetch --kind epic,feature --status eval,todo,wip,blocked,onhold,qas --limit 100 | python3 -c 'import json, sys
j = [l for l in sys.stdin.read().splitlines() if l.startswith("{")]
r = json.loads(j[-1])["result"]
es = [((e.get("created_at") or "").rstrip("Z"), int(e["key"].rsplit("-", 1)[1]), e["key"]) for e in r.get("issues") or []]
print(min(es)[2]) if es else sys.exit(1)' 2>/dev/null
}

# spl_lane_issue_attrs BRIEF TOPIC TITLE: sets SLI_ATTRS, the create flags of
# the five required attributes (SPL-8203..8207, csi-spl-doc/doc/help/issues.md
# section 7), each a field of its own on the issue: no line goes into the
# description (SPL-9355, spec 135 section 14.4). Each value is LANE_ISSUE_<ATTR>
# when set, else the brief's own `Name: value` line, else derived from the
# brief (its heading; a bug's brief: its reproduction) or, with no brief
# (LANE_ISSUE_OP=discussion), from the title; both name the topic. The anchor
# reads SLI_EPIC and SLI_SPEC as spl_lane_issue_guard set them; a workspace
# issue may have neither.
spl_lane_issue_attrs() {
  local brief="$1" topic="$2" title="$3" link="none" why scope accept src anchor
  [[ "$topic" =~ ^[0-9a-f]{8}(-[0-9a-f-]{27})?$ ]] && link="$TENANT_ID /t/$topic"
  SLI_ATTRS=()
  if [[ -r "$brief" ]]; then
    src="the brief of ${SLI_ROW:+the queued row }${SLI_ROW:-lane $id}"
    why="$title. The why: $src and discussion $link."
    scope="in scope: what $src names, its files not to touch excluded; out of scope: anything else, filed as its own issue."
    accept="what $src asks for is on master, the tests it names pass and its files not to touch are unchanged."
    if [[ "$(spl_lane_issue_class "$brief")" == bug ]]; then
      scope="a bug: its reproduction and expected vs actual result are in $src; in scope: that fix only."
      accept="the reproduction in $src shows the expected result, not the actual one, and a test that was red on the bug is green."
    fi
  else
    why="discussion $link asks: $title"
    scope="in scope: what discussion $link decides for: $title; out of scope: anything else it raises, filed as its own issue."
    accept="what discussion $link decides for: $title is done, and the answer is posted back there."
  fi
  spl_lane_issue_attr --context "$brief" 'Context / Why' "${LANE_ISSUE_CONTEXT:-}" "$why"
  spl_lane_issue_attr --scope "$brief" 'Scope & Non-Goals' "${LANE_ISSUE_SCOPE:-}" "$scope"
  spl_lane_issue_attr --acceptance "$brief" 'Acceptance Criteria' "${LANE_ISSUE_ACCEPTANCE:-}" "$accept"
  anchor="${SLI_EPIC:+epic $SLI_EPIC, }${SLI_SPEC:+spec $SLI_SPEC, }discussion $link"
  spl_lane_issue_attr --anchor "$brief" 'Traceability anchor' "${LANE_ISSUE_ANCHOR:-}" "$anchor"
  SLI_ATTRS+=(--type "$(spl_lane_issue_type "$brief")")
}

# spl_lane_issue_type BRIEF -> Feature, Bug or Chore, the only types the hub
# takes (SPL-8207): the first word, in any case, of LANE_ISSUE_TYPE_PRIO, else
# of the brief's own `Type & Priority:` line; when that is none of the three,
# Bug for a Class: bug or alert brief, Chore for refactor, ci or an answer,
# else Feature. The priority is the issue's own column, never sent from here.
spl_lane_issue_type() {
  local v
  for v in "${LANE_ISSUE_TYPE_PRIO:-}" "$(spl_lane_issue_attr_line "$1" 'Type & Priority')"; do
    if [[ "${v,,}" =~ ^[[:space:]]*(feature|bug|chore)([^a-z]|$) ]]; then printf '%s' "${BASH_REMATCH[1]^}"; return 0; fi
  done
  case "$(spl_lane_issue_class "$1")" in
    bug | alert) printf Bug ;;
    refactor) printf Chore ;;
    *) if [[ "${LANE_ISSUE_ANSWER:-0}" == 1 ]] ||
         { [[ -r "$1" ]] && grep -qiE '^(Kind:[[:space:]]*answer|Class:[[:space:]]*ci)[[:space:]]*$' "$1"; }; then printf Chore; else printf Feature; fi ;;
  esac
}

# spl_lane_issue_attr FLAG BRIEF NAME OVERRIDE DERIVED: adds FLAG and its value
# to SLI_ATTRS: OVERRIDE, else BRIEF's own line NAME, else DERIVED; on one
# line, at most 2000 characters, more than spl_lane_issue_text copies.
spl_lane_issue_attr() {
  local v="$4"
  [[ -n "$v" ]] || v="$(spl_lane_issue_attr_line "$2" "$3")"
  v="$(printf '%s' "${v:-$5}" | tr '\t\r\n' '   ' | sed 's/^ *//; s/ *$//')"
  SLI_ATTRS+=("$1" "${v:0:2000}")
}

# spl_lane_issue_attr_line BRIEF NAME -> the value of BRIEF's first
# `NAME: value` line (list marker and bold allowed, the name in any case).
spl_lane_issue_attr_line() {
  local n
  [[ -r "$1" ]] || return 0
  n="$(printf '%s' "$2" | sed 's/[][\.*^$/&|()+?{}]/\\&/g')"
  grep -m1 -iE "^[[:space:]]*([-*][[:space:]]+)?(\*\*)?$n(\*\*)?[[:space:]]*:" "$1" | sed -E 's/^[^:]*:(\*\*)?[[:space:]]*//'
}

# spl_lane_issue_text BRIEF -> the brief's text for the description: below its
# heading, up to the first `## `, at most 1500 characters, without the
# attribute lines spl_lane_issue_attrs reads (the first of each name, when it
# has a value): that value is a field. A `Type & Priority:` line whose first
# word is no type stays, no field takes it (spec 135 section 14.1).
spl_lane_issue_text() {
  awk 'NR == 1 { next } /^## / { exit }
    { n += length($0) + 1; if (n > 1500) exit
      l = tolower($0); sub(/^[ \t]*([-*][ \t]+)?(\*\*)?/, "", l)
      if (match(l, /^(context \/ why|scope & non-goals|acceptance criteria|traceability anchor|type & priority)(\*\*)?[ \t]*:(\*\*)?[ \t]*/)) {
        v = substr(l, RLENGTH + 1); name = substr(l, 1, 5)
        if (!seen[name]++ && v ~ /[^ \t\r]/ && (name != "type " || v ~ /^(feature|bug|chore)([^a-z]|$)/)) next
      }
      print }' "$1"
}

# spl_lane_issue_class BRIEF -> the brief's `Class:` when it is one the hub's
# prio default knows (alert prio 1, bug and refactor 2; owner HUM-10, t1
# 6c9aa54b msg c1a3ab4b, t1 e1139a1e msg 4e1adcfa, t1 3aac280f msg 1ee85284),
# lower case; nothing for
# ci, feature, none or no brief. Text after the class word is allowed
# ("Class: bug. Kind: ...", the \b of spl_spawn_share_briefs). The label
# carries it to the hub (SPL-4725).
spl_lane_issue_class() {
  [[ -r "${1:-}" ]] || return 0
  grep -m1 -oiE '^Class:[[:space:]]*(bug|refactor|alert)\b' "$1" | sed -E 's/^[^:]*:[[:space:]]*//' | tr '[:upper:]' '[:lower:]'
  return 0
}

# spl_lane_issue_guard SPEC EPIC: no issue without an epic and a git spec
# (li_epic_spec, lane-issue.inc.sh). Sets SLI_SPEC and SLI_EPIC; with no
# epic given or pinned, the tenant's one epic titled "Spec NNN - ..." (the
# mapping of spec-import-issues.py), read from the hub (a dry run plans it).
spl_lane_issue_guard() {
  local out n keys
  out="$(li_epic_spec "$1" "$2")" || return 1
  SLI_SPEC="${out%%$'\t'*}"; SLI_EPIC="${out#*$'\t'}"
  [[ -n "$SLI_EPIC" ]] && return 0
  n="${SLI_SPEC#csi-spl-doc/specs/}"; n="${n:0:3}"
  if (( SLI_DRY )); then
    SLI_EPIC="<the epic titled Spec $n>"
    do_log "INFO DRY_RUN would: look up the epic titled 'Spec $n - ...' on the hub for $SLI_SPEC" >&2
    return 0
  fi
  declare -F spl_issue_list_fetch >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-issue-list.func.sh"
  out="$(RUN_STDOUT_IS_DATA=1 spl_issue_list_fetch --kind epic --status eval,todo,wip,diss,blocked,onhold,qas,done --limit 100 2>&1)" ||
    { do_log "FATAL refused, nothing filed: $LI_EPIC_SPEC_RULE: the epic of $SLI_SPEC could not be read from the hub: $(printf '%s' "$out" | tail -1)" >&2; return 1; }
  keys="$(printf '%s' "$out" | python3 -c 'import json, re, sys
n = sys.argv[1]
j = [l for l in sys.stdin.read().splitlines() if l.startswith("{")]
r = (json.loads(j[-1]).get("result") or {}) if j else {}
r = json.loads(r) if isinstance(r, str) else r
seen = set()
for e in (r.get("epics") or []) + (r.get("issues") or []):
    if isinstance(e, dict) and re.match(r"Spec\s+" + n + r"\b", e.get("title") or "") and e.get("key"):
        seen.add(e["key"])
print(" ".join(sorted(seen)))' "$n" 2>/dev/null)"
  if [[ -z "$keys" || "$keys" == *" "* ]]; then
    [[ -n "$keys" ]] && keys="more than one ($keys)" || keys=no
    do_log "FATAL refused, nothing filed: $LI_EPIC_SPEC_RULE: $SLI_SPEC has $keys epic titled 'Spec $n - ...' on the hub. Add an 'Epic: SPL-<n>' line to the brief (LANE_ISSUE_EPIC)" >&2
    return 1
  fi
  SLI_EPIC="$keys"
}

# spl_lane_issue_topic BRIEF -> the topic the brief names: its first full
# topic id after "topic", else the first 8-hex short id after "topic" or
# "dispatch-" (the hub resolves it inside the tenant), else nothing.
spl_lane_issue_topic() {
  local u='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' t
  t="$(grep -m1 -oiE "topic[^0-9a-f]{0,40}$u" "$1" 2>/dev/null | grep -oiE "$u\$")"
  [[ -n "$t" ]] || t="$(grep -m1 -oiE '(topic[^0-9a-f]{0,40}|dispatch-)[0-9a-f]{8}([^0-9a-f-]|$)' "$1" 2>/dev/null | grep -oiE '[0-9a-f]{8}' | tail -1)"
  printf '%s' "${t,,}"
}

# spl_lane_issue_more_topics KEY BRIEF TOPIC... : every further `Topic: <full
# uuid>` line of the brief is linked to KEY too (SPL-6096: a round row taken
# from an owner topic names it in a second line, and the issue linked only the
# first). The TOPIC args (the linked one, the brief's first) and the uuids
# they shorten are skipped. Best effort: a refused link is a WARN, never a
# failed placement; a dry run prints the call.
spl_lane_issue_more_topics() {
  local key="$1" brief="$2" t s out
  local u='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'
  [[ -r "$brief" ]] || return 0
  for t in $(grep -oiE "^[[:space:]]*Topic:[[:space:]]*$u([^0-9a-f-]|\$)" "$brief" | grep -oiE "$u" | tr 'A-F' 'a-f' | awk '!seen[$0]++'); do
    for s in "${@:3}"; do [[ -n "$s" && "$t" == "${s,,}"* ]] && continue 2; done
    (( SLI_DRY )) && { spl_lane_issue_hub link --ref "$key" --discussion "$t"; continue; }
    out="$(RUN_STDOUT_IS_DATA=1 spl_lane_issue_hub link --ref "$key" --discussion "$t" 2>&1)" ||
      do_log "WARN $key: the hub did not link the brief's further topic $t: $(tail -1 <<<"$out" | cut -c1-200)" >&2
  done
  return 0
}

# spl_lane_issue_default_topic -> the tenant's default discussion, the twin
# of rdb issue_discussion_default: its "Issue backlog" topic (owner msg
# e3c349e2), t1 too since rdb 0310 (SPL-6212, owner msg 564f9723 "B").
spl_lane_issue_default_topic() {
  local h
  h="$(printf 'spool-issue-backlog:%s' "$TENANT_ID" | sha256sum | cut -c1-32)"
  printf '%s-%s-%s-%s-%s' "${h:0:8}" "${h:8:4}" "${h:12:4}" "${h:16:4}" "${h:20:12}"
}

# spl_lane_issue_label NAME: the label is in the tenant's catalogue (an
# existing one is fine, the hub answers label_exists).
spl_lane_issue_label() {
  local out rc=0
  out="$(spl_lane_issue_hub label --name "$1" --color '#5b8def' 2>&1)" || rc=$?
  (( rc == 0 )) || [[ "$out" == *exist* || "$out" == *conflict* ]] || { do_log "FATAL label $1: $out" >&2; return 1; }
}

# spl_lane_issue_discussion ROOT ID DRY: the first answer in a discussion files
# its issue (owner Q1A): eval, the taker assigned, the topic linked.
spl_lane_issue_discussion() {
  local id="$2" topic="${LANE_ISSUE_TOPIC:-}" title desc key out rc=0
  SLI_DRY="$3"
  [[ "$topic" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] ||
    { do_log "FATAL LANE_ISSUE_TOPIC must be the discussion's topic uuid, got: '$topic'"; return 1; }
  title="$(printf '%s' "${LANE_ISSUE_TITLE:-}" | tr '\t\n\r' '   ' | sed 's/^ *//; s/ *$//' | cut -c1-200)"
  [[ -n "$title" ]] || { do_log "FATAL LANE_ISSUE_TITLE must name the work (an evaluation or an answer counts: LANE_ISSUE_ANSWER=1); acks, chatter and announcements file no issue"; return 1; }
  spl_lane_issue_guard "${LANE_ISSUE_SPEC:-}" "${LANE_ISSUE_EPIC:-}" || return 1
  desc="$(mktemp)"
  SLI_ORIGIN=""
  spl_lane_issue_attrs '' "$topic" "$title"
  { spl_lane_issue_card '<new>' "$topic" '' 'the first answer in the topic'
    [[ -n "${LANE_ISSUE_TEXT:-}" ]] && printf '%s\n\n' "$LANE_ISSUE_TEXT"
    printf -- '- Taken by: %s\n- Topic: %s\n' "$id" "$(spl_lane_issue_link "$topic")"
  } >"$desc"
  out="$(spl_lane_issue_file eval "$title" "$desc")" || rc=$?
  key="${out%%$'\t'*}"; [[ -n "${out#*$'\t'}" ]] && topic="${out#*$'\t'}"
  (( rc == 0 )) && spl_lane_issue_keyed "$key" "$desc" "$topic" && spl_lane_issue_post "$key" "$topic" "$title" planned
  rm -f "$desc"
  (( rc == 0 )) || return 1
  if (( SLI_DRY )); then do_log "OK DRY_RUN topic $topic -> a new issue (eval); nothing filed. Re-run with DRY_RUN=0."; return 0; fi
  printf '%s\n' "$key"
  do_log "OK topic $topic -> issue $key (eval, $id)" >&2
}

# spl_lane_issue_end_far ROOT ID DRY: a workspace lane whose desk is on another
# box ends its issue through that box (SPL-5093, spawn-remote.sh --issue-end),
# the only one the hub lets act as that desk. The reply's issue-end is written
# to SLI_LIFE here, where li_gate reads it.
spl_lane_issue_end_far() {
  local root="$1" id="$2" dry="$3" key out
  key="$(spl_lane_issue_key "$SLI_LIFE")" || { do_log "FATAL $id carries no issue key ($SLI_LIFE/issue)"; return 1; }
  if (( dry )); then do_log "OK DRY_RUN $key -> ${LANE_ISSUE_STATUS:-diss} through box $DESK_BOX; nothing sent. Re-run with DRY_RUN=0."; return 0; fi
  out="$(SPOOL_ROOT="$root" SPOOL_AGENT_ID='' bash "$PROJ_PATH/src/bash/features/spawn-agents/scripts/spawn-remote.sh" --issue-end \
    --box "$DESK_BOX" --id "$id" --key "$key" --tenant "$SLI_WS" --life "$SLI_LIFE" --status "${LANE_ISSUE_STATUS:-diss}" \
    --reason "${LANE_ISSUE_REASON:-}" --repo "${LANE_LANDED_REPO:-}" --sha "${LANE_LANDED_SHA:-}" --evidence "${LANE_APPLIED_EVIDENCE:-}" 2>&1)" ||
    { do_log "FATAL $key was not ended through box $DESK_BOX: $(tail -1 <<<"$out")"; return 1; }
  do_log "OK $key -> ${LANE_ISSUE_STATUS:-diss} through box $DESK_BOX"
}

spl_lane_issue_end() {
  local root="$1" id="$2" key st="${LANE_ISSUE_STATUS:-diss}" why
  SLI_DRY="$3"
  if [[ "$st" == "done" ]]; then
    if [[ -n "${LANE_APPLIED_EVIDENCE:-}" ]]; then spl_lane_issue_applied "$root" "$id"; else spl_lane_issue_landed "$root" "$id"; fi
    return
  fi
  why="$(printf '%s' "${LANE_ISSUE_REASON:-}" | tr '\t\n\r' '   ' | sed 's/^ *//; s/ *$//')"
  [[ -n "$why" ]] || { do_log "FATAL LANE_ISSUE_REASON must say why $id ends without landing (dropped by its gate, superseded by ...)"; return 1; }
  [[ "$st" =~ ^(diss|onhold|blocked)$ ]] || { do_log "FATAL LANE_ISSUE_STATUS must be diss, onhold (alias paused), blocked or done (landed in another repo: LANE_LANDED_REPO + LANE_LANDED_SHA; applied: LANE_APPLIED_EVIDENCE), got: '$st'"; return 1; }
  key="$(spl_lane_issue_key "$SLI_LIFE")" || { do_log "FATAL $id carries no issue key ($SLI_LIFE/issue)"; return 1; }
  spl_lane_issue_actor "$root" "$id"
  spl_lane_issue_close "$key" "$st" "Lane $id ended without landing ($st): $why" || return 1
  if (( SLI_DRY )); then do_log "OK DRY_RUN $key -> $st; nothing written. Re-run with DRY_RUN=0."; return 0; fi
  printf '%s\t%s\t%s\n' "$st" "$why" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >"$SLI_LIFE/issue-end" ||
    { do_log "FATAL cannot write $SLI_LIFE/issue-end"; return 1; }
  do_log "OK $key -> $st: $why"
}

# spl_lane_issue_actor FLEET_ROOT ID: an end books the LANE as the actor of
# its status change where the hub can (SPL-2287: SPL-2236's diss was booked to
# the dispatcher c-002). The hub books the --as agent (issues_agent.go
# agentUpdateIssue -> applyPatch updated_by -> the issue_events trigger) and
# takes only an agent the calling desk's box announces (ws.go senderRefusal),
# i.e. a seat in that desk's own spool (hubclient scanAgents). A lane seated
# there and announced acts itself (DESK_AGENT=ID); otherwise the desk acts and
# SLI_BY, appended to the comment, names whom it booked for: issue_events has
# no note column, so the event itself cannot carry the lane.
spl_lane_issue_actor() {
  local d
  SLI_BY="" SLI_DESK="$DESK_AGENT" SLI_LANE="$2"
  [[ -n "${SPL_STATE_DIR:-}" ]] || do_spl_desk_cnf >/dev/null 2>&1
  d="$(spl_desk_dir "$TENANT_ID" "$SLI_BOX")" || [[ $? -eq 1 ]] || d=""
  if [[ -n "$d" && -d "$d/spool/$2" ]] && spl_lane_issue_announced "$1" "$SLI_BOX" "$2"; then
    DESK_AGENT="$2"; return 0
  fi
  SLI_BY=" (booked by desk $DESK_AGENT for lane $2: the hub books only an agent its box announces)"
}

# spl_lane_issue_close KEY STATUS BODY: an end's comment, then its status
# change (SPL-3064). The status change goes last: closing an epic's last open
# issue auto-closes the epic (SPL-1729), and that cascade archives the epic
# AND this issue in the same transaction, after which `comment` (live rows
# only) answers not_found. Measured on prd t1 2026-10-23, n=2: SPL-3056 and
# SPL-3055 diss with archived_at = updated_at, their epics SPL-3038 / SPL-3035
# auto_closed, the lanes' comment refused and lifetime/issue-end never written.
# An issue already at STATUS (`get` answers archived rows too) is ended: one
# OK line and no hub write, so a retry after such a run succeeds.
spl_lane_issue_close() {
  local key="$1" st="$2" body="$3" cur
  if (( ! SLI_DRY )); then
    cur="$(spl_lane_issue_status "$key")"
    if [[ "${cur%% *}" == "$st" ]]; then
      do_log "OK $key is already $st${cur#"$st"}: nothing to change, the end is recorded" >&2
      return 0
    fi
    # SPL-4955: a hold never reopens an issue whose work landed or was
    # discarded meanwhile, nor takes one out of review
    if [[ "$st" == onhold && " done diss qas " == *" ${cur%% *} "* ]]; then
      do_log "OK $key is already ${cur%% *}: a hold changes nothing, the end is recorded" >&2
      return 0
    fi
  fi
  spl_lane_issue_act comment --ref "$key" --body "$body" || return 1
  spl_lane_issue_act update --ref "$key" --status "$st"
}

# spl_lane_issue_status KEY -> "<status>", "<status> (archived)", or empty
# when the read fails (the writes then say why).
spl_lane_issue_status() {
  spl_desk_issue_run get --ref "$1" 2>/dev/null | python3 -c 'import json, sys
try:
    i = json.load(sys.stdin)["result"]["issue"]
except Exception:
    sys.exit(0)
print(str(i.get("status", "")) + (" (archived)" if i.get("archived") else ""))' 2>/dev/null
}

# spl_lane_issue_act OP ARGS: one end call as DESK_AGENT, SLI_BY appended to
# a --body. The lane acting itself (spl_lane_issue_actor) and refused
# from_not_announced (the run report said it runs, its box's sidecar had not
# announced it yet: c-174 on 2026-10-23) is retried once as the desk, and the
# comment then names the lane.
spl_lane_issue_act() {
  local out rc=0
  local -a a
  _sli_args() { local j; a=("$@"); for ((j = 0; j < ${#a[@]}; j++)); do [[ "${a[j]}" == --body ]] && a[j + 1]+="$SLI_BY"; done; }
  _sli_args "$@"
  (( SLI_DRY )) && { spl_lane_issue_hub "${a[@]}" >/dev/null; return; }
  out="$(spl_lane_issue_hub "${a[@]}" 2>&1 >/dev/null)" || rc=$?
  if (( rc != 0 )) && [[ "$out" == *from_not_announced* && "$DESK_AGENT" == "${SLI_LANE:-}" && -n "${SLI_DESK:-}" && "$SLI_DESK" != "$DESK_AGENT" ]]; then
    do_log "WARN the hub does not announce $DESK_AGENT yet: $1 as the desk $SLI_DESK" >&2
    DESK_AGENT="$SLI_DESK"
    SLI_BY=" (booked by desk $DESK_AGENT for lane $SLI_LANE: the hub books only an agent its box announces)"
    _sli_args "$@"; rc=0
    out="$(spl_lane_issue_hub "${a[@]}" 2>&1 >/dev/null)" || rc=$?
  fi
  (( rc == 0 )) || { printf '%s\n' "$out" >&2; return 1; }
}

# spl_lane_issue_landed ROOT ID: end done, the work landed in another repo
# (SPL-2229). The check runs first, also in a dry run; a refusal changes nothing.
spl_lane_issue_landed() {
  local root="$1" id="$2" repo="${LANE_LANDED_REPO:-}" sha="${LANE_LANDED_SHA:-}" key clone out full trunk why label
  key="$(spl_lane_issue_key "$SLI_LIFE")" || { do_log "FATAL $id carries no issue key ($SLI_LIFE/issue)"; return 1; }
  if [[ -n "${SLI_WS:-}" && "$repo" == "$(wr_field "$SLI_WS_ROW" 2)" ]]; then
    trunk="$(wr_field "$SLI_WS_ROW" 4)"; [[ "$trunk" == - ]] && trunk=""
    clone="$(wr_field "$SLI_WS_ROW" 3)"$'\t'"$trunk"
  else
    clone="$(spl_landed_repo "$repo")" || return 1
  fi
  [[ "$sha" =~ ^[0-9a-f]{7,40}$ ]] || { do_log "FATAL LANE_LANDED_SHA must be a commit sha (7-40 lower-case hex), got: '$sha'"; return 1; }
  out="$(spl_lane_issue_on_trunk "$repo" "${clone%%$'\t'*}" "$sha" "${clone#*$'\t'}")" || return 1
  full="${out%%$'\t'*}"; trunk="${out#*$'\t'}"
  label="$repo"
  spl_landed_repo_is_box_row "${clone%%$'\t'*}" && label="a workspace repo"
  why="landed in $label ${full:0:12} on origin/$trunk"
  [[ -n "${LANE_ISSUE_REASON:-}" ]] && why+=": $(printf '%s' "$LANE_ISSUE_REASON" | tr '\t\n\r' '   ')"
  spl_lane_issue_actor "$root" "$id"
  spl_lane_issue_close "$key" "done" "Lane $id $why (another repo, no csi-spl commit). Landed, not live: the dispatcher's ACCEPTED checks the served build." || return 1
  if (( SLI_DRY )); then do_log "OK DRY_RUN $key -> done ($why); nothing written. Re-run with DRY_RUN=0."; return 0; fi
  printf 'done\t%s\t%s\t%s\t%s\n' "$why" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$repo" "$full" >"$SLI_LIFE/issue-end" ||
    { do_log "FATAL cannot write $SLI_LIFE/issue-end"; return 1; }
  do_log "OK $key -> done: $why"
}

# spl_landed_repo_rows -> "name<TAB>src_dir<TAB>trunk<TAB>box<TAB>src"
# ("-" = unset: read collapses an empty tab field; src = cnf, map, gh or box) per repo
# the fleet knows (SPL-2420): each env.box.landed_repos entry, and each other
# map with an absolute `src_dir` (a hosted site, named by its basename), from
# all.env.yaml then <ENV>.env.yaml (a later row wins), after the rows of the
# workspace box map (spl_landed_repo_map_rows), so a public row wins a name. A
# landed_repos row with `github: <owner>/<repo>` and no src_dir (SPL-4471) is
# "<name>\tgh:<owner>/<repo>\t<trunk>\t<box>\tgh": read on GitHub only, its
# clone never touched. Last, the GitHub-only rows of the box-side
# SPOOL_LANDED_REPOS_FILE (default $SPOOL_ROOT/landed-repos.yaml; never in
# git, the cnf's env.box.landed_repos shape): a repo whose name the tree must
# not carry. That file is read only when spl_landed_repo_box_file_ok, and a
# row of it never takes a name an earlier row has (one WARN, row dropped): a
# lane must not point a known name at a repo it controls. Its rows keep src
# box, so no message has to name them (SPL-5083); one with a src_dir is a clone
# on this box, for a git host that is not GitHub (SPL-10300). A test sandbox
# (SPOOL_TEST=1) reads LANE_LANDED_CNF and a set SPOOL_LANDED_REPOS_FILE only,
# else no cnf: never the live clones. A cnf src_dir is ${SPL_ORG_DIR}/<repo>,
# expanded here (spl_cnf_path_expand, SPL-5527: no literal path in the cnf).
declare -F spl_cnf_path_expand >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-run-paths.func.sh"
spl_landed_repo_rows() { spl_landed_repo_rows_all | cut -f1-5; }

# spl_landed_repo_rows_all -> the rows above plus a 6th field, the row's own
# `branches` (space-separated, "-" = none; SPL-10300). Only
# spl_landed_repo_branches reads it, so every other reader keeps its 5 columns.
spl_landed_repo_rows_all() {
  local d f bf br='([.branches] | flatten | map(select(. != null)) | join(" "))'
  local -a cnfs=()
  d="${APP_PATH:-$PROJ_PATH/..}/csi-spl-cnf/csi-spl"
  if [[ "${SPOOL_TEST:-}" == 1 ]]; then cnfs=("${LANE_LANDED_CNF:-}"); bf="${SPOOL_LANDED_REPOS_FILE:-}"
  else cnfs=("$d/all.env.yaml" "$d/${ENV:-none}.env.yaml"); bf="${SPOOL_LANDED_REPOS_FILE:-${SPOOL_ROOT:-/var/spool-hub}/landed-repos.yaml}"; fi
  {
    spl_landed_repo_map_rows
    for f in "${cnfs[@]}"; do
      [[ -r "$f" ]] || continue
      yq -r '.. | select(tag == "!!map" and has("src_dir")) |
        [(.name // (.src_dir | split("/") | .[-1])), .src_dir, (.trunk // ""), (.box // ""), "cnf", '"$br"'] | @tsv' "$f" 2>/dev/null
      yq -r '.env.box.landed_repos[]? | select(has("github") and (has("src_dir") | not)) |
        [(.name // ""), "gh:" + .github, (.trunk // ""), (.box // ""), "gh", '"$br"'] | @tsv' "$f" 2>/dev/null
    done
    if [[ -n "$bf" && -r "$bf" ]] && spl_landed_repo_box_file_ok "$bf"; then
      yq -r '.env.box.landed_repos[]? | select(has("github") or has("src_dir")) |
        [(.name // ""), (.src_dir // ("gh:" + .github)), (.trunk // ""), (.box // ""), "box", '"$br"'] | @tsv' "$bf" 2>/dev/null
    fi
  } | spl_cnf_path_expand | awk -F'\t' -v OFS='\t' '($2 ~ /^\// || ($5 ~ /^(gh|box)$/ && $2 ~ /^gh:[A-Za-z0-9][A-Za-z0-9._-]*\/[A-Za-z0-9][A-Za-z0-9._-]*$/)) &&
    $1 ~ /^[A-Za-z0-9][A-Za-z0-9._-]*$/ && $1 !~ /\.\./ && $2 !~ /\.\./ {
    if ($5 == "box" && ($1 in seen)) { print "WARN a row of the box-side landed-repos file takes a name an earlier row has: dropped" > "/dev/stderr"; next }
    seen[$1] = 1
    if ($3 == "") $3 = "-"; if ($4 == "") $4 = "-"; if ($6 == "") $6 = "-"; print }'
}

# spl_landed_repo_branches NAME CLONE -> the branches, one per line, that the
# row of NAME with that CLONE says count as landed beside the trunk
# (SPL-10300); none without the field. The row that wins the name is read (the
# last, as in spl_landed_repo). A value that is no plain branch name is dropped.
spl_landed_repo_branches() {
  spl_landed_repo_rows_all 2>/dev/null |
    awk -F'\t' -v n="$1" -v c="$2" '$1 == n { b = ($2 == c) ? $6 : "" } END { print b }' | tr ' ' '\n' |
    grep -E '^[A-Za-z0-9][A-Za-z0-9._/-]*$' | grep -vF '..'
  return 0
}

# spl_landed_repo_box_file_ok FILE: true when FILE is owned by root or by the
# owner of SPOOL_ROOT and is neither group- nor other-writable (SPOOL_ROOT is
# group-writable for every agent: a file any lane can write must not name the
# repo a check reads). Else one WARN on stderr, and FILE adds no rows.
spl_landed_repo_box_file_ok() {
  local own mode root_own
  own="$(stat -L -c %u "$1" 2>/dev/null)" && mode="$(stat -L -c %a "$1" 2>/dev/null)" || return 1
  root_own="$(stat -L -c %u "${SPOOL_ROOT:-/var/spool-hub}" 2>/dev/null)"
  if [[ "$own" == 0 || "$own" == "$root_own" ]] && (( (8#$mode & 8#022) == 0 )); then return 0; fi
  do_log "WARN the box-side landed-repos file $1 is not owned by root or the spool root's owner, or is group/other-writable (mode $mode): ignored, it adds no landed repo" >&2
  return 1
}

# spl_landed_repo_map_rows -> one spl_landed_repo_rows row ("map") per row of
# the workspace box map (SPL-3794, workspace-repo.inc.sh: box-side, never in
# git), read through wr_tenants / wr_row: name = repo, src_dir = clone,
# trunk, box = desk_box (the map's clone is on the box that holds the map, its
# desk's box; measured 2026-10-27, n=1). No map: no rows. A malformed row is
# skipped with one WARN that names no repo. A test sandbox (SPOOL_TEST=1)
# reads SPOOL_WORKSPACE_REPOS_MAP only, never the spool root's map.
spl_landed_repo_map_rows() {
  local ws row
  [[ "${SPOOL_TEST:-}" == 1 && -z "${SPOOL_WORKSPACE_REPOS_MAP:-}" ]] && return 0
  # shellcheck source=../features/spawn-agents/lib/workspace-repo.inc.sh
  declare -F wr_tenants >/dev/null || . "$PROJ_PATH/src/bash/features/spawn-agents/lib/workspace-repo.inc.sh" || return 0
  while read -r ws; do
    row="$(wr_row "$ws" 2>/dev/null)"
    case $? in
      0) printf '%s\t%s\t%s\t%s\tmap\n' "$(wr_field "$row" 2)" "$(wr_field "$row" 3)" "$(wr_field "$row" 4)" "$(wr_field "$row" 7)" ;;
      2) do_log "WARN the workspace box map ($(wr_map)) has a malformed row: skipped, its repo is no landed repo" >&2 ;;
    esac
  done < <(wr_tenants)
}

# spl_landed_repo_shown NAME CLONE [clone] -> how a message names the repo:
# NAME (with " (CLONE)" for "clone"), or "a workspace repo" when CLONE is a
# clone of the workspace box map or a box-side row: a refusal never prints a
# customer's repo name or path (SPL-3794, SPL-5083).
spl_landed_repo_shown() {
  if spl_landed_repo_map_rows 2>/dev/null | awk -F'\t' -v c="$2" '$2 == c { f = 1 } END { exit !f }' || spl_landed_repo_is_box_row "$2"; then
    printf 'a workspace repo'
  elif [[ "${3:-}" == clone ]]; then printf '%s (%s)' "$1" "$2"
  else printf '%s' "$1"; fi
}

# spl_landed_repo_is_box_row CLONE: true when CLONE (gh:<owner>/<repo> or a path) comes
# from the box-side landed-repos file, whose rows the tree must not name.
spl_landed_repo_is_box_row() {
  spl_landed_repo_rows 2>/dev/null | awk -F'\t' -v c="$1" '$2 == c && $5 == "box" { f = 1 } END { exit !f }'
}

# spl_landed_repo_gh_shown NAME REPO -> how a GitHub refusal names the repo:
# "NAME on GitHub (REPO)", or no name and no owner for a box-side row.
spl_landed_repo_gh_shown() {
  if spl_landed_repo_is_box_row "gh:$2"; then printf 'a workspace repo on GitHub'
  else printf '%s on GitHub (%s)' "$1" "$2"; fi
}

# spl_landed_repo_box -> this box's tag: SPOOL_BOX_TAG, else the spool
# root's box.env, else the short hostname.
spl_landed_repo_box() {
  local v="${SPOOL_BOX_TAG:-}" f="${SPOOL_ROOT:-/var/spool-hub}/box.env"
  [[ -z "$v" && -r "$f" ]] && v="$(sed -n 's/^SPOOL_BOX_TAG=["'\'']\{0,1\}\([A-Za-z0-9._-]*\).*/\1/p' "$f" | tail -n1)"
  printf '%s' "${v:-$(hostname -s)}"
}

# spl_landed_repo NAME -> "<clone>\t<trunk>" of a repo the cnf or the
# workspace box map knows, its clone on THIS box (trunk empty = found on the
# clone); a GitHub-only row gives "gh:<owner>/<repo>\t<trunk>" on any box. The one resolver of do_spl_lane_issue (end done), spl_desk_live_proof
# (LIVE_REPO) and do_spl_done_claim_check. A path, a URL, an unknown name and
# a clone that is not on this box are refused, one FATAL line on stderr: a
# lane must not point the check at a repo it controls. The refusal lists the
# public names only, and counts the map's and the box-side file's (SPL-3794,
# SPL-5083).
spl_landed_repo() {
  local name="$1" n p t b s hit="" known="" nws=0 where
  [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ && "$name" != *..* ]] ||
    { do_log "FATAL LANE_LANDED_REPO must be a repo NAME the cnf knows, not a path or URL, got: '$name'" >&2; return 1; }
  while IFS=$'\t' read -r n p t b s; do
    if [[ "$s" == map || "$s" == box ]]; then nws=$((nws + 1)); else known+=" $n"; fi
    [[ "$n" == "$name" ]] && hit="$p"$'\t'"$t"$'\t'"$b"$'\t'"$s"
  done < <(spl_landed_repo_rows)
  (( nws )) && known="${known:- none} and $nws workspace repo(s)"
  [[ -n "$hit" ]] || { do_log "FATAL LANE_LANDED_REPO '$name' is no repo the cnf knows (src_dir names:${known:- none}): refused, nothing changed" >&2; return 1; }
  IFS=$'\t' read -r p t b s <<<"$hit"
  [[ "$t" == - ]] && t=""
  [[ "$p" == gh:* ]] && { printf '%s\t%s\n' "$p" "$t"; return 0; }
  if [[ ! -d "$p/.git" ]]; then
    if [[ "$s" == map ]]; then
      do_log "FATAL the workspace box map's clone of that repo is not a git repo on this box ($(spl_landed_repo_box)); its desk is on box $b: run it there: refused, nothing changed" >&2
      return 1
    fi
    where="the cnf names no box for it (env.box.landed_repos[].box)"
    [[ "$b" != - ]] && where="its clone is on box $b: run it there"
    if [[ "$s" == box ]]; then
      do_log "FATAL the box-side landed-repos file's clone of that repo is not a git repo on this box ($(spl_landed_repo_box)); ${where/the cnf names/the row names}: refused, nothing changed" >&2
      return 1
    fi
    do_log "FATAL the cnf's clone of $name, $p, is not a git repo on this box ($(spl_landed_repo_box)); $where: refused, nothing changed" >&2
    return 1
  fi
  printf '%s\t%s\n' "$p" "$t"
}

# spl_landed_repo_git CLONE ARGS...: git in CLONE as its owner, or
# SPOOL_BOX_USER (sudo -n when that is not the caller); SLR_TIMEOUT=<s> caps it.
spl_landed_repo_git() {
  local c="$1" u
  local -a pre=()
  shift
  [[ -n "${SLR_TIMEOUT:-}" ]] && pre=(timeout "$SLR_TIMEOUT")
  u="${SPOOL_BOX_USER:-$(stat -c %U "$c")}"
  [[ "$u" == "$(id -un)" ]] || pre+=(sudo -n -u "$u")
  "${pre[@]}" git -c safe.directory='*' -C "$c" "$@"
}

# spl_landed_repo_trunk NAME CLONE [TRUNK] -> the trunk branch, after a fetch
# of the clone (an unfetched clone answers "not landed"; SLR_NO_FETCH=1 skips
# it): TRUNK (the cnf's),
# else origin/HEAD, master, main. A failed fetch or a missing trunk: one FATAL.
spl_landed_repo_trunk() {
  local name="$1" c="$2" t="${3:-}" b
  [[ "$c" == gh:* ]] && { spl_landed_repo_gh_trunk "$name" "${c#gh:}" "$t"; return; }
  [[ "${SLR_NO_FETCH:-}" == 1 ]] ||
    SLR_TIMEOUT="${LANE_LANDED_FETCH_TIMEOUT:-120}" spl_landed_repo_git "$c" fetch -q origin </dev/null >&2 ||
    { do_log "FATAL cannot fetch $(spl_landed_repo_shown "$name" "$c" clone) as ${SPOOL_BOX_USER:-$(stat -c %U "$c")}: not checked, refused, nothing changed" >&2; return 1; }
  [[ -n "$t" ]] || { t="$(spl_landed_repo_git "$c" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null)"; t="${t#origin/}"; }
  [[ -z "$t" ]] || spl_landed_repo_git "$c" rev-parse -q --verify "refs/remotes/origin/$t" >/dev/null ||
    { do_log "FATAL $(spl_landed_repo_shown "$name" "$c") has no origin/$t: refused, nothing changed" >&2; return 1; }
  for b in master main; do
    [[ -n "$t" ]] || { spl_landed_repo_git "$c" rev-parse -q --verify "refs/remotes/origin/$b" >/dev/null && t="$b"; }
  done
  [[ -n "$t" ]] || { do_log "FATAL $(spl_landed_repo_shown "$name" "$c") has no origin/master or origin/main: refused, nothing changed" >&2; return 1; }
  printf '%s\n' "$t"
}

# spl_landed_repo_gh REPO PATH JQ: `gh api repos/<REPO>[/PATH] --jq JQ` as
# the caller, capped by LANE_LANDED_FETCH_TIMEOUT (120 s).
spl_landed_repo_gh() {
  timeout "${LANE_LANDED_FETCH_TIMEOUT:-120}" gh api "repos/$1${2:+/$2}" --jq "$3" </dev/null 2>/dev/null
}

# spl_landed_repo_gh_trunk NAME REPO [TRUNK] -> the trunk of a GitHub-only row
# (SPL-4471): TRUNK, else the repo's default branch; it must exist on GitHub.
spl_landed_repo_gh_trunk() {
  local t="${3:-}"
  [[ -n "$t" ]] || t="$(spl_landed_repo_gh "$2" "" .default_branch)"
  [[ -n "$t" ]] ||
    { do_log "FATAL cannot read $(spl_landed_repo_gh_shown "$1" "$2"): not checked, refused, nothing changed" >&2; return 1; }
  [[ "$(spl_landed_repo_gh "$2" "branches/$t" .name)" == "$t" ]] ||
    { do_log "FATAL cannot read origin/$t of $(spl_landed_repo_gh_shown "$1" "$2"): no such branch, or gh refused (auth, rate limit): refused, nothing changed" >&2; return 1; }
  printf '%s\n' "$t"
}

# spl_landed_repo_gh_commit REPO SHA -> the full sha of a commit of REPO on
# GitHub, else false.
spl_landed_repo_gh_commit() {
  local full
  full="$(spl_landed_repo_gh "$1" "commits/$2" .sha)" && [[ "$full" =~ ^[0-9a-f]{40}$ && "$full" == "$2"* ]] && printf '%s\n' "$full"
}

# spl_landed_repo_gh_on REPO FULL TRUNK: true when TRUNK contains FULL. The
# compare is base=TRUNK, head=FULL: "behind" (head is an ancestor of base) or
# "identical" is landed; "ahead" or "diverged" is not (a-371, 2026-10-14,
# read "behind" the other way round).
spl_landed_repo_gh_on() {
  [[ "$(spl_landed_repo_gh "$1" "compare/$3...$2" .status)" =~ ^(behind|identical)$ ]]
}

# spl_landed_repo_on CLONE FULL BRANCH: true when origin's BRANCH contains FULL
# (a clone's origin/<BRANCH> as last fetched, or GitHub's).
spl_landed_repo_on() {
  if [[ "$1" == gh:* ]]; then spl_landed_repo_gh_on "${1#gh:}" "$2" "$3"
  else spl_landed_repo_git "$1" merge-base --is-ancestor "$2" "refs/remotes/origin/$3" 2>/dev/null; fi
}

# spl_landed_repo_on_branch CLONE FULL BRANCH: spl_landed_repo_on for a branch
# of the row. In a clone the branch is fetched by its own name first: a plain
# fetch keeps the origin/<BRANCH> of a branch that is gone on origin.
spl_landed_repo_on_branch() {
  [[ "$1" == gh:* ]] ||
    SLR_TIMEOUT="${LANE_LANDED_FETCH_TIMEOUT:-120}" spl_landed_repo_git "$1" fetch -q origin "+refs/heads/$3:refs/remotes/origin/$3" </dev/null >/dev/null 2>&1 ||
    { do_log "WARN origin/$3, a branch the repo's row names, cannot be fetched (gone on origin?): it does not count" >&2; return 1; }
  spl_landed_repo_on "$@"
}

# spl_lane_issue_on_trunk NAME CLONE SHA [TRUNK] -> "<full sha>\t<branch>":
# fetched first (spl_landed_repo_trunk), then an ancestor of origin/<trunk>,
# else of a branch the repo's own row names (spl_landed_repo_branches);
# a GitHub-only row (CLONE gh:<owner>/<repo>) is read on GitHub instead.
spl_lane_issue_on_trunk() {
  local name="$1" c="$2" sha="$3" t full b more=""
  t="$(spl_landed_repo_trunk "$name" "$c" "${4:-}")" || return 1
  if [[ "$c" == gh:* ]]; then
    full="$(spl_landed_repo_gh_commit "${c#gh:}" "$sha")" ||
      { do_log "FATAL $sha is no commit of $(spl_landed_repo_gh_shown "$name" "${c#gh:}"): refused, nothing changed" >&2; return 1; }
  else
    full="$(spl_landed_repo_git "$c" rev-parse -q --verify "$sha^{commit}" 2>/dev/null)" ||
      { do_log "FATAL $sha is no commit of $(spl_landed_repo_shown "$name" "$c"), even after a fetch: refused, nothing changed" >&2; return 1; }
  fi
  spl_landed_repo_on "$c" "$full" "$t" && { printf '%s\t%s\n' "$full" "$t"; return 0; }
  while read -r b; do
    spl_landed_repo_on_branch "$c" "$full" "$b" && { printf '%s\t%s\n' "$full" "$b"; return 0; }
    more+=", nor on its row's origin/$b"
  done < <(spl_landed_repo_branches "$name" "$c")
  do_log "FATAL $(spl_landed_repo_shown "$name" "$c") ${full:0:12} is not on origin/$t (a branch only?)$more: not landed, refused, nothing changed" >&2
  return 1
}

# spl_lane_issue_link TOPIC -> the topic's web link, from the desk cnf's WUI.
spl_lane_issue_link() {
  [[ -n "${SPL_WUI_URL:-}" ]] || do_spl_desk_cnf >/dev/null 2>&1
  printf '%s/t/%s' "${SPL_WUI_URL:-}" "$1"
}

# spl_lane_issue_origin_line KEY: the origin link under the card's `## Source`.
spl_lane_issue_origin_line() {
  [[ -n "${SPL_WUI_URL:-}" ]] || do_spl_desk_cnf >/dev/null 2>&1
  printf 'origin issue: %s/issues?issue=%s' "${SPL_WUI_URL:-}" "$1"
}

# spl_lane_issue_source_msgs BRIEF -> one lowercase uuid per Source-Msg: line
# in BRIEF (spec 195 section 5.3 G8), deduplicated in order; nothing if none.
spl_lane_issue_source_msgs() {
  [[ -r "${1:-}" ]] || return 0
  awk '
    /^[[:space:]]*(\*\*)?[Ss][Oo][Uu][Rr][Cc][Ee]-[Mm][Ss][Gg](\*\*)?:(\*\*)?[[:space:]]*/ {
      s = tolower($0)
      sub(/^[[:space:]]*(\*\*)?source-msg(\*\*)?:(\*\*)?[[:space:]]*(\*\*)?/, "", s)
      sub(/[[:space:]].*$/, "", s)
      gsub(/^\*\*|\*\*$/, "", s)
      if (split(s, p, "-") == 5 && length(p[1]) == 8 && length(p[2]) == 4 && length(p[3]) == 4 && length(p[4]) == 4 && length(p[5]) == 12 && s ~ /^[0-9a-f-]+$/ && !seen[s]++) print s
    }
  ' "$1"
}

# spl_lane_issue_source_links KEY TOPIC [BRIEF]: a lane placed on an existing
# issue: the issue's `## Source` gains the discussion, origin issue (spec 153
# 3.12) and source message ids (spec 195 G8) it lacks. An 8-hex topic goes in
# only as the full uuid the issue links; the issue's own key is no origin of
# itself. Best effort: a placement never fails on it.
spl_lane_issue_source_links() {
  (( SLI_DRY )) && return 0
  local line="" smsgs="" desc rc=0
  [[ -n "$SLI_ORIGIN" && "$SLI_ORIGIN" != "$1" ]] && line="$(spl_lane_issue_origin_line "$SLI_ORIGIN")"
  smsgs="$(spl_lane_issue_source_msgs "${3:-}")"
  desc="$(mktemp)"
  RUN_STDOUT_IS_DATA=1 spl_lane_issue_hub get --ref "$1" 2>/dev/null | python3 -c '
import json, re, sys
topic, line, smsgs = sys.argv[1], sys.argv[2], [x for x in sys.argv[3].splitlines() if x]
j = [l for l in sys.stdin.read().splitlines() if l.startswith("{")]
r = (json.loads(j[-1]).get("result") or {}) if j else {}
r = r.get("issue", r) if isinstance(r, dict) else {}
if not isinstance(r, dict) or "description" not in r:
    sys.exit(4)
d = r["description"] or ""
if len(topic) == 8:
    full = [x.get("task_id", "") for x in r.get("discussions") or [] if x.get("task_id", "").startswith(topic)]
    topic = full[0] if len(full) == 1 else ""
add = []
if topic and "/t/" + topic not in d:
    add.append("/t/" + topic)
if line and line not in d:
    add.append(line)
for sm in smsgs:
    sline = "Source-Msg: " + sm
    if sline not in d:
        add.append(sline)
if not add:
    sys.exit(3)
if re.search(r"^## Source$", d, re.M):
    print(re.sub(r"^## Source\n", lambda m: m.group(0) + "\n".join(add) + "\n", d, count=1, flags=re.M))
else:
    print("## Source\n" + "\n".join(add) + "\n\n" + d)
' "$2" "$line" "$smsgs" >"$desc" || rc=$?
  if (( rc == 0 )); then
    RUN_STDOUT_IS_DATA=1 spl_lane_issue_hub update --ref "$1" --description-file "$desc" >/dev/null 2>&1 ||
      do_log "WARN $1: its description did not take the discussion and origin links" >&2
  fi
  rm -f "$desc"
  return 0
}

# spl_lane_issue_card KEY TOPIC BRIEF NEXT: the card that starts a filed
# issue's description (spec 135 section 7.1, owner Q4A: no column, no
# migration). The lane keeps it current with do_spl_issue_update
# ISSUE_DESCRIPTION_FILE=...; the owner's words follow it.
spl_lane_issue_card() {
  local spec="" avoid="" scope="the topic"
  if [[ -r "$3" ]]; then
    scope="the brief of ${SLI_ROW:+the queued row }${SLI_ROW:-lane $id}"
    spec="${SLI_SPEC:-$(li_spec_from_file "$3")}"
    avoid="$(grep -m1 -iE 'not touch' "$3" | sed -E 's/^[-* ]+//' | cut -c1-200)"
  fi
  printf '## Source\n%s\n' "$([[ -n "$2" ]] && echo "/t/$2" || echo none)"
  [[ -z "${SLI_ORIGIN:-}" ]] || printf '%s\n' "$(spl_lane_issue_origin_line "$SLI_ORIGIN")"
  local sm
  while IFS= read -r sm; do
    [[ -n "$sm" ]] && printf 'Source-Msg: %s\n' "$sm"
  done < <(spl_lane_issue_source_msgs "$3")
  printf '\n## Restart\n'
  spec="${spec:-${SLI_SPEC:-}}"
  printf -- '- key: %s\n- spec: %s\n- scope: %s\n- must not touch: %s\n' "$1" "${spec:-none}" "$scope" "${avoid:-see the brief}"
  printf -- '- test: see the brief\n- last citing sha: none\n- next: %s\n- open question: none\n- docs: none yet\n\n' "$4"
}

# spl_lane_issue_keyed KEY DESC_FILE [TOPIC]: the filed issue's card names
# its own key, unknown until the create, and the topic the hub linked (a short
# id resolved). A failure warns: the issue stands.
spl_lane_issue_keyed() {
  (( SLI_DRY )) && return 0
  [[ "${3:-}" =~ ^[0-9a-f]{8}-[0-9a-f-]{27}$ ]] && sed -i "2s|.*|/t/$3|" "$2"
  sed -i "0,/^- key: <new>\$/s//- key: $1/" "$2" &&
    RUN_STDOUT_IS_DATA=1 spl_lane_issue_hub update --ref "$1" --description-file "$2" >/dev/null 2>&1 ||
    do_log "WARN $1 is filed, but its card still says key <new>: spool issue update --ref $1 --description-file <the card>" >&2
  return 0
}

# spl_lane_issue_post KEY TOPIC TITLE STATE: the key, posted back in the topic
# it came from (owner Q4A) by the desk that filed it; LANE_ISSUE_POST=0 skips.
# STATE (how-to-post.md rule 15) is the caller's: `progress` for a placed lane,
# which is building now (**In progress**, SPL-6912: t1 78f0138c msg d4ebf6f8
# read a placement's "Planned, not built yet" as a plan that never runs),
# `planned` for a discussion's first answer, where nothing is built yet,
# `queued` for a row's issue filed at its enqueue (SPL-8780): the placement
# then posts `progress`.
# A failed post warns: the issue stands and the key is printed.
# LANE_ISSUE_ASKED_BY (SPL-7922): the spawn came from another box. The hub
# takes a post only from an agent the posting box announces, so this desk
# posts it, and the note names the lane's box and the dispatcher who asked:
# without them it read as a post of this box's own, idle role seat.
spl_lane_issue_post() {
  [[ "$2" =~ ^[0-9a-f]{8}-[0-9a-f-]{27}$ && "$2" != "$(spl_lane_issue_default_topic)" && "${LANE_ISSUE_POST:-1}" != 0 ]] || return 0
  # A workspace topic is the customer's own talk: the issue links it, the
  # fleet posts nothing there for it.
  [[ -z "${SLI_WS:-}" ]] || { do_log "INFO $1 links topic $2 of workspace $SLI_WS; nothing posted there" >&2; return 0; }
  local body="**Planned, not built yet.** Tracked as **$1**: $3 (lane $id)."
  local who="lane $id"
  [[ "${LANE_ISSUE_ASKED_BY:-}" =~ ^[A-Za-z]{1,3}-[0-9]{1,5}@[a-z0-9][a-z0-9-]*$ ]] && who="lane $id@$SLI_LANE_BOX, asked by $LANE_ISSUE_ASKED_BY"
  [[ "${4:-planned}" != queued ]] || body="**Planned, not built yet.** Tracked as **$1**: $3 (queued; its lane starts when a box has room)."
  [[ "${4:-planned}" == progress ]] && body="**In progress** ($who, since $(date -u +%H:%M)Z): tracked as **$1**: $3."
  if (( SLI_DRY )); then do_log "INFO DRY_RUN would: post '$body' in topic $2 (as $DESK_AGENT)" >&2; return 0; fi
  # the filing post names its issue, not an ask: DESK_PLANNED_CHECK=0 (SPL-3525)
  DESK_PLANNED_CHECK=0 DESK_TASK="$2" DESK_BODY="$body" DESK_BOX="$SLI_BOX" DRY_RUN=0 RUN_STDOUT_IS_DATA=1 do_spl_desk_reply >/dev/null 2>&1 ||
    do_log "WARN $1 is filed, but posting it back in topic $2 failed: post it by hand" >&2
  return 0
}
