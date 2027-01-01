#!/bin/bash
#------------------------------------------------------------------------------
# @description Start again, after a reboot or a tmux server restart, every
# @description agent the identity map ($SPOOL_ROOT/agents) says the restart
# @description killed: each record that still says alive with no live process,
# @description or that the first pass after the restart flipped to dead (gone
# @description between IDENTITY_RESTORE_SINCE, default the boot time, and
# @description IDENTITY_RESTORE_WINDOW minutes later). An agent that exited on
# @description its own is not brought back. Each one resumes ITS OWN session in ITS OWN
# @description worktree, in a NEW window (never a pane id from before the
# @description restart: tmux reuses them), through the restore-<kind>.sh
# @description adapter, as the box's AGENT user (SPOOL_AGENT_USER; owner rule
# @description 2026-10-01: every programmatic start runs as the agent user),
# @description never as the user the record says it ran as. A claude transcript
# @description that is only in that recorded user's home is copied into the
# @description agent user's ~/.claude/projects first (the jsonl and its <sid>/
# @description dir, owned by the agent user; an existing copy is never
# @description overwritten). After the starts, any agent CLI (one carrying an
# @description agent id) that runs as the BOX user is an ALERT and the exit is
# @description non-zero. A record is REFUSED,
# @description named and skipped - never guessed - when its session is unknown
# @description or on two records, already running, its worktree is gone, or
# @description it is a lane recorded in a repository's main worktree with no
# @description linked worktree of its own to start in (SPL-7936), or
# @description its transcript is not under its worktree's project dir or
# @description belongs to another agent. Two exceptions to "session unknown":
# @description an m- lane continues its worktree's last vibe session, and a role
# @description seat (c-001..g-003, any vendor) with its <id>/handoff.md starts
# @description a NEW session kicked to that handoff (session '-', SPL-2638).
# @description Each started agent gets a fresh row
# @description in the spool registry (and IDENTITY_LEGACY_REGISTRY, if set);
# @description then the windows are named from the map (reconcile) and the
# @description map is checked. Each window and claude --name is "<ID>@<tag>"
# @description (specs/058): the tag from SPOOL_BOX_TAG, BOX_TAG, else box.env.
# @description Each start holds the agent's id lock (spec 102 4.2,
# @description <spool root>/<id>/lifetime/restart.lock) until the run ends:
# @description an id another actor holds is REFUSED; a start and its outcome
# @description are logged to rotate.log (run id <ts>-restore-<id>).
# @description Under that lock each id is read again right before its start
# @description (SPL-3771: two boot passes started one id twice): started
# @description already by this run, or a live window or process carrying it,
# @description is a SKIP; a worktree gone since the plan is a REFUSE naming the
# @description path - never a start in another directory.
# @description A window named for the id is live only while a harness process
# @description (agent CLI) carries the id (SPL-4007, spl_lease_agent_pid), not
# @description because its pane runs "not a plain shell": a dead seat's window
# @description (a bare shell, SPL-3979, or a launcher with no harness under it)
# @description gets the agent started IN it (respawn-pane -k, the same pane,
# @description renamed), so its tmux window never disappears and is never
# @description closed by hand first. Only a pane younger than
# @description IDENTITY_RESTORE_COMING_UP_S with a process under it is a start
# @description still coming up, and a SKIP.
# @description A grok seat (its session read from grok's own store at record
# @description time, SPL-2507) comes back on grok only when grok can start: no
# @description grok cli, no sign-in or its weekly limit is ONE "FALLBACK <id>"
# @description line naming why; the seat is not started and its role falls to
# @description claude (lease failover, the rotation's successor rule).
# @description IDENTITY_RESTORE_IDS is a restore by hand, the admin's act that
# @description clears a 6.1 hold (<id>/lifetime/heldout, restore-core.inc.sh);
# @description without it the adapters run with RESTORE_KEEP_HOLD=1.
# @description The run goes to the BOX tmux socket whichever user runs it,
# @description through that socket's owner, never the caller's own socket or
# @description $TMUX (SPL-5139: a run as the agent user started a private server
# @description no poke reaches). A socket another user owns, or one with no
# @description owner to read when the caller is not the box user, is a REFUSE
# @description of the whole run, the dry run too.
# @description A started agent must have its tmux window after the settle
# @description (SPL-8341, the fleet rule "an agent runs only in a tmux
# @description window"): one whose pane is gone has what it left running ended
# @description (pid and start time) and counts as FAILED.
# @description A lane (not a role seat 001..003) comes back with its hub lane
# @description row (SPL-9013): one whose task brief and lifetime/issue name no
# @description issue, or no discussion while its issue has none of its own,
# @description is REFUSED and not resumed, and the orchestrator is told; after
# @description a start the spawn's own put writes the row (issue, topic,
# @description branch), a topic the hub refuses retried with the issue's other
# @description lane, then the issue's own discussion; a row not written is a
# @description FAILED line, told to the orchestrator.
# @description An agy lane of a workspace hosted on this box comes back as that
# @description workspace's OS user, named by the box's claim (spec 159 5.3). One
# @description that may not start (no agy sign-in, the claim is gone) is REFUSED
# @description before any window opens, the orchestrator is told once, and its
# @description lifetime/ws-wait lets do_spl_ws_vendor_restart bring it back.
# @description Dry run unless DRY_RUN=0: prints the socket and the plan (RESTORE / REFUSE / SKIP / FALLBACK), and each lane's row (LANE).
# @param DRY_RUN (optional) - 1 (default) or 0
# @param IDENTITY_RESTORE_IDS (optional) - only these ids ("CLE-07 CLE-12"); the since rule is not applied, and each id not started is named with why (SKIP: no record on this box, already running (pid N); REFUSE ...)
# @param IDENTITY_RESTORE_CAUSE (optional) - why the seats were down, for their restore note: login-renewal, login-check, machine-start or by-hand (_rs_cause, restore-core.inc.sh); none or another word = a neutral sentence
# @param IDENTITY_RESTORE_SINCE (optional) - UTC (2026-10-01T03:33:00Z); default the boot time
# @param IDENTITY_RESTORE_WINDOW (optional) - minutes after SINCE a death still counts as the restart's, default 15
# @param IDENTITY_RESTORE_SESSION (optional) - the tmux session for a record without one, default main
# @param IDENTITY_RESTORE_PAUSE (optional) - seconds between starts, default 5
# @param IDENTITY_RESTORE_COMING_UP_S (optional) - a pane with no harness younger than this many seconds is a start still coming up (SKIP), default 60
# @param IDENTITY_LEGACY_REGISTRY (optional) - a second registry.tsv to append the new rows to
# @param IDENTITY_RESTORE_ADAPTER_DIR (optional) - where restore-<kind>.sh live (tests only)
# @param IDENTITY_RESTORE_USER (optional) - the user to start agents as, default the box's SPOOL_AGENT_USER
# @param IDENTITY_COPY_OWNER (optional) - the owner a copied transcript gets, default that user (tests only)
# @param IDENTITY_COPY_SUDO (optional) - the prefix that runs the copy, default "sudo -n" unless root (tests only)
# @param IDENTITY_SOCKET_OWNER (optional) - the owner the socket check reads, default the socket's own (read only under SPOOL_TEST=1)
# @param GROK_BIN (optional) - the grok cli a grok seat restarts with, default grok on the agent user's login PATH
# @param SPOOL_TMUX_SOCKET (optional) - default the box user's socket, /tmp/tmux-<uid>/default
# @param SPOOL_ROOT (optional) - default /var/spool-hub; exported for the length of the run, so the lane row's code finds it (an @reboot job has none, SPL-10350)
# @example ./run -a do_spl_agent_identity_restore
# @example DRY_RUN=0 ./run -a do_spl_agent_identity_restore
# @example IDENTITY_RESTORE_IDS="CLE-07" IDENTITY_RESTORE_CAUSE=by-hand DRY_RUN=0 ./run -a do_spl_agent_identity_restore
#------------------------------------------------------------------------------
declare -F spl_agent_id_lock >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-rotate-lib.func.sh"

do_spl_agent_identity_restore() {
  local dry="${DRY_RUN:-1}" since="${IDENTITY_RESTORE_SINCE:-}" pause="${IDENTITY_RESTORE_PAUSE:-5}"
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  [[ "$pause" =~ ^[0-9]+$ ]] || { do_log "FATAL IDENTITY_RESTORE_PAUSE must be seconds, got: '$pause'"; return 1; }
  local feat="$PROJ_PATH/src/bash/features/spawn-agents"
  # shellcheck source=../features/spawn-agents/lib/agent-identity.inc.sh
  source "$feat/lib/agent-identity.inc.sh" || return 1
  # shellcheck source=../features/spawn-agents/lib/spool-env.inc.sh
  source "$feat/lib/spool-env.inc.sh" || return 1
  # shellcheck source=../features/spawn-agents/lib/agent-dir.inc.sh
  source "$feat/lib/agent-dir.inc.sh" || return 1
  local agent_user box_user box_sock
  read -r box_user agent_user box_sock < <(SPOOL_ENV_NO_BINS=1 spool_env_resolve >/dev/null 2>&1; printf '%s %s %s\n' "$SPOOL_BOX_USER" "$SPOOL_AGENT_USER" "$SPOOL_TMUX_SOCKET")
  agent_user="${IDENTITY_RESTORE_USER:-$agent_user}"
  [[ -n "$agent_user" ]] || { do_log "FATAL no agent user: set SPOOL_AGENT_USER in \$SPOOL_ROOT/box.env (or IDENTITY_RESTORE_USER)"; return 1; }
  local -x SPOOL_TMUX_SOCKET="$box_sock" SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
  _ai_restore_socket "$box_user" || return 1
  local win="${IDENTITY_RESTORE_WINDOW:-15}" until
  [[ "$win" =~ ^[0-9]+$ ]] || { do_log "FATAL IDENTITY_RESTORE_WINDOW must be minutes, got: '$win'"; return 1; }
  [[ -n "$since" ]] || since="$(_ai_boot_time)"
  until="$(date -u -d "$since + $win minutes" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)"
  local plan line kind id user sid wt sess title from adapter brief pane dead rid why reg="${SPOOL_ROOT:-/var/spool-hub}/registry.tsv"
  local n=0 refused=0 failed=0 now started=() tag keep=1; local -A AI_STARTED_PANE=()
  # Ids named by hand are the admin's restart (spec 102 6.1): the adapter
  # clears their hold. The automatic pass (the boot) keeps every hold.
  [[ -n "${IDENTITY_RESTORE_IDS:-}" ]] && keep=""
  # The box tag, resolved ONCE before any window exists: each agent comes back
  # as "<ID>@<tag>" (specs/058), its window and its CLI --name alike. An
  # @reboot job reads no profile, so ai_tag falls back to box.env.
  tag="$(ai_tag)"
  plan="$(ai_panes | ai_py restore-plan --since "$since" --until "$until" --ids "${IDENTITY_RESTORE_IDS:-}" --agent-user "$agent_user" --lane-users "$(_ai_restore_ws_users "$agent_user" "$box_user")")" || return 1
  _ai_restore_head "$since" "$until" "$agent_user" "${tag:-none}"
  while IFS= read -r line; do
    case "$line" in
      SKIP$'\t'*)   echo "SKIP    ${line#SKIP$'\t'}" | sed 's/\t/: /' ;;
      REFUSE$'\t'*) echo "REFUSE  ${line#REFUSE$'\t'}" | sed 's/\t/: /'; refused=$((refused + 1)) ;;
      RESTORE$'\t'*)
        IFS=$'\t' read -r _ id kind user sid wt sess title from <<< "$line"
        [[ "$user" == - ]] && user=""; [[ "$sess" == - ]] && sess=""; [[ "$title" == - ]] && title=""; [[ "$from" == - ]] && from=""
        sess="${sess:-${IDENTITY_RESTORE_SESSION:-main}}"
        adapter="${IDENTITY_RESTORE_ADAPTER_DIR:-$feat/scripts}/restore-$kind.sh"
        brief="${SPOOL_ROOT:-/var/spool-hub}/$id/brief.md"; [[ -f "$brief" ]] || brief=""; rid="$(date -u +%Y%m%dT%H%M%SZ)-restore-$id"
        if ! spl_agent_id_lock "$id" do_spl_agent_identity_restore "$rid"; then
          echo "REFUSE  $id: $SPL_ID_LOCK_WHY"; refused=$((refused + 1)); continue
        fi
        why="$(_ai_restore_recheck "$id" "$wt" "${started[*]}")"; [[ -z "$why" ]] || { _ai_restore_skip "$id" "$wt" "$why" || refused=$((refused + 1)); continue; }
        if [[ "$kind" == grok ]] && _ai_grok_fallback "$id" "${user:-$agent_user}" "$dry" "$rid"; then refused=$((refused + 1)); continue; fi
        [[ "$kind" != agy ]] || why="$(_ai_restore_ws_why "$id" "$user")" || { _ai_restore_ws_wait "$id" "$user" "$sid" "$why" "$dry"; refused=$((refused + 1)); continue; }
        why="$(_ai_restore_lane check "$id" "$wt")" || { _ai_restore_unlinked "$id" "$why" "$dry"; refused=$((refused + 1)); continue; }
        dead="$(_ai_dead_pane "$id")"
        if [[ "$dry" == 1 ]]; then
          [[ -n "$from" ]] && echo "COPY    $id: transcript $sid from $from's home to $user's"
          echo "RESTORE $id: $kind session $sid in $wt, as ${user:-the agent user}, $([[ -n "$dead" ]] || echo "new ")window '$(SPOOL_BOX_TAG="$tag" spool_decorate "$id")${title:+ $title}' $([[ -n "$dead" ]] && echo "in place of its dead pane $dead" || echo "in '$sess'")"
          _ai_restore_lane put-dry "$id" "$wt"; continue
        fi
        if [[ -n "$from" ]] && ! _ai_copy_transcript "$from" "$user" "$wt" "$sid"; then
          echo "FAILED  $id: cannot copy transcript $sid from $from's home to $user's"; failed=$((failed + 1)); continue
        fi
        [[ -x "$adapter" || -r "$adapter" ]] || { echo "FAILED  $id: no adapter $adapter"; failed=$((failed + 1)); continue; }
        _ai_rlog "$rid" RESTORE START "$kind session $sid in $wt"
        pane="$(_ai_restore_window "$sess" "$(SPOOL_BOX_TAG="$tag" spool_decorate "$id")${title:+ $title}" "$dead" \
          "env ${user:+SPOOL_AGENT_USER=$user }${tag:+SPOOL_BOX_TAG=$tag }${keep:+RESTORE_KEEP_HOLD=1 }RESTORE_CAUSE=$(_ai_restore_cause) bash '$adapter' '$id' '$wt' '$sid'${brief:+ '$brief'}")"
        [[ -n "$pane" ]] || { echo "FAILED  $id: tmux printed no pane"; failed=$((failed + 1)); _ai_rlog "$rid" FAIL FAIL "tmux printed no pane"; continue; }
        now="$(date -u +%Y%m%dT%H%M%SZ)"
        printf '%s\t%s\t%s\t%s\t%s\n' "$id" "$kind" "$pane" "$wt" "$now" >> "$reg" 2>/dev/null
        [[ -n "${IDENTITY_LEGACY_REGISTRY:-}" ]] && printf '%s\t%s\t%s\t%s\t%s\n' "$id" "$kind" "$pane" "$wt" "$now" >> "$IDENTITY_LEGACY_REGISTRY" 2>/dev/null
        echo "STARTED $id: $kind session $sid in $wt [$pane]${dead:+ in place}"; started+=("$id"); AI_STARTED_PANE[$id]="$pane"
        _ai_rlog "$rid" DONE OK "$kind session $sid in $wt [$pane]"; rm -f "${SPOOL_ROOT:?}/${id:?}/lifetime/ws-wait"
        _ai_restore_lane_row "$id" "$wt" || failed=$((failed + 1))
        n=$((n + 1)); (( pause == 0 )) || sleep "$pause"
        ;;
    esac
  done <<< "$plan"
  _ai_restore_finish "$dry" "$n" "$refused" "$failed" "$box_user" "$agent_user" "${started[@]}"
}

# The two libs of a hosted workspace's lane, and the agent hop's settings; the
# callers below run in a $(...), so nothing of it stays.
_ai_restore_ws_env() {  # AGENT-USER
  # shellcheck source=../features/spawn-agents/lib/workspace-repo.inc.sh
  . "$feat/lib/workspace-repo.inc.sh" && . "$feat/lib/ws-lane-user.inc.sh" || return 1
  SPOOL_AGENT_USER="$1"; SPOOL_ENV_NO_BINS=1 spool_env_resolve >/dev/null 2>&1
}

# "<id>=<OS user> " per agy record that is a lane of a hosted workspace: the
# user of the box's claim; else (claim gone, no workspace named) the user it
# ran as, never the fleet's: _ai_restore_ws_why then refuses it by name.
_ai_restore_ws_users() {  # AGENT-USER BOX-USER
  local f id t u ran
  _ai_restore_ws_env "$1" || return 1
  for f in "$(ai_dir)"/*.json; do
    id="${f##*/}"; id="${id%.json}"
    ai_load "$id" && [[ "${AI_REC[kind]:-}" == agy ]] || continue
    t="$(ws_lane_tenant "$id")" ran="${AI_REC[user]:-}"; [[ "$t" != t1 ]] || t=""
    case "$ran" in null|"$1"|"$2") ran="" ;; esac
    [[ -n "$t$ran" ]] || continue
    if ! u="$(ws_lane_user agy "$t")"; then
      u="$ran"  # with no workspace named, only when a workspace here owns that user
      [[ -n "$t" ]] || ! SPOOL_AGENT_USER="$ran" ws_lane_refusal agy "" >/dev/null || u=""
    fi
    [[ -z "$u" ]] || printf '%s=%s ' "$id" "${u%% *}"
  done
}

# 1 and the reason when agy seat ID may not start as USER (ws_lane_refusal).
_ai_restore_ws_why() {  # ID USER
  local t
  _ai_restore_ws_env "$2" || { echo "the workspace libs do not load"; return 1; }
  t="$(ws_lane_tenant "$1")"
  ws_lane_refusal agy "$t" || return 1
  [[ "$2" == "$agent_user" ]] || ws_lane_user agy "$t" >/dev/null ||
    { echo "it ran as '$2', and workspace '$t' is not hosted on this box any more"; return 1; }
}

# Such a seat stays down: one REFUSE line; a real run keeps "<user> <session>"
# in lifetime/ws-wait and tells the orchestrator, once per session.
_ai_restore_ws_wait() {  # ID USER SESSION WHY DRY
  local f="$SPOOL_ROOT/$1/lifetime/ws-wait"
  echo "REFUSE  $1: $4"
  [[ "$5" == 0 && "$(cat "$f" 2>/dev/null)" != "$2 $3" ]] || return 0
  mkdir -p "${f%/*}" && printf '%s %s\n' "$2" "$3" > "$f" || echo "WARN    $1: cannot write $f: restore it by id later"
  _ai_restore_tell "$1" "restore of $1 on $(_ai_box): it stays down, nothing is lost: $4. When that is solved: TENANT_ID=<workspace> VENDOR_KIND=agy WS_VENDOR_USER=$2 WS_VENDOR_LOGIN=ok DRY_RUN=0 ./run -a do_spl_ws_vendor_restart"
}

# The hub lane row of a restored lane (SPL-9013; owner HUM-10, t1 09da753a
# msg 0936b49f: "A lane without a discussion link or id and issue MUST NOT
# EXIST"). The spawn's own read and put (spawn-core.inc.sh _spawn_lane_fields,
# _spawn_lane_put), on the lane's task brief (<id>/lifetime/brief.md, else
# <id>/brief.md), lifetime/issue, its worktree's branch and repo. A role seat
# (001..003) and BOX-<n> are no lane: nothing to check, no put.
#   check    before the start: rc 1 and the reason when the lane names no
#            issue, or no discussion and its issue has none of its own
#   put-dry  the row a real run would put, one LANE line
#   put      the put, in the foreground (SPAWN_LANE_PUT_WAIT=1): the brief's
#            topic, a refused one retried with the issue's other lane and then
#            its own discussion; rc 1 and the hub's last line when no row was
#            written
# IDENTITY_RESTORE_LANE_DIR (tests) is the scripts dir whose lane-map.sh puts;
# IDENTITY_RESTORE_LANE_ROW=0 (read only under SPOOL_TEST=1) skips it all.
_ai_restore_lane() {  # MODE ID WORKTREE
  local mode="$1" id="$2" wt="$3"
  spl_is_role_seat "$id" && return 0
  [[ "$id" == BOX-* ]] && return 0
  [[ "${SPOOL_TEST:-}" == 1 && "${IDENTITY_RESTORE_LANE_ROW:-1}" == 0 ]] && return 0
  # shellcheck disable=SC2034 # TITLE BRIEF BRANCH REPO SLUG SPAWN_LANE_TOPIC: spawn-core's globals, read by its put
  (
    # shellcheck source=../features/spawn-agents/scripts/spawn-core.inc.sh
    . "$feat/scripts/spawn-core.inc.sh" || { echo "cannot read spawn-core.inc.sh"; exit 1; }
    local root="${SPOOL_ROOT:-/var/spool-hub}" own="" gcd
    TITLE="$id" BRIEF="$root/$id/lifetime/brief.md" _SP_DIR="${IDENTITY_RESTORE_LANE_DIR:-$feat/scripts}"
    [[ -r "$BRIEF" || ! -r "$root/$id/brief.md" ]] || BRIEF="$root/$id/brief.md"
    unset SPAWN_LANE_TOPIC LANE_ISSUE_TOPIC SPAWN_ISSUE SPAWN_LANE_SCOPE SPAWN_LANE_FILES
    _spawn_lane_fields
    [[ -n "$_SL_ISSUE" ]] || { echo "names no issue (lifetime/issue, the brief's Issue: line; $BRIEF)"; exit 1; }
    [[ -n "$_SL_TOPIC" ]] || own="$(_spawn_lane_own_topic "$_SL_ISSUE")"
    [[ -n "$_SL_TOPIC" || -n "$own" ]] || { echo "names no discussion (the brief's Topic:/Discussion: line; $BRIEF), and its issue $_SL_ISSUE has none of its own"; exit 1; }
    if [[ "$mode" == check ]]; then _ai_restore_archived "${_SL_TOPIC:-$own}" && exit 1; exit 0; fi
    BRANCH="$(_ai_wt_git "$wt" rev-parse --abbrev-ref HEAD)" gcd="$(_ai_wt_git "$wt" rev-parse --path-format=absolute --git-common-dir)"
    REPO="${gcd%/.git}" SLUG="${BRANCH#"$id"-}"
    [[ -n "$own" ]] && SPAWN_LANE_TOPIC="$own"
    if [[ "$mode" == put-dry ]]; then
      SPAWN_DRY_RUN=1 _spawn_lane_put 2>/dev/null | sed -nE "s/^PLAN lane +/LANE    $id: /p"; exit 0
    fi
    SPAWN_DRY_RUN=0 SPAWN_LANE_PUT_WAIT=1 _spawn_lane_put 2>/dev/null && exit 0
    tail -1 "$root/$id/lane-unlinked.log" 2>/dev/null | cut -c1-300; exit 1
  )
}

# 0 and the why when TOPIC is archived: such a lane works for no live
# discussion (SPL-9316). 1 when it is live, or the hub did not say.
_ai_restore_archived() {  # TOPIC
  local rc at
  IFS=$'\t' read -r _ rc at < <(bash "$_SP_DIR/lane-map.sh" archived --topics "$1" 2>/dev/null | tail -1)
  [[ "$rc" == 0 ]] || return 1
  echo "works for discussion $1, archived at ${at:-an unknown time}"
}

# The put after a start: nothing when its row landed, else rc 1, one FAILED
# line and the orchestrator told; the lane keeps its pane.
_ai_restore_lane_row() {  # ID WORKTREE
  local why
  why="$(_ai_restore_lane put "$1" "$2")" && return 0
  echo "FAILED  $1: its hub lane row is not written: $why"
  _ai_restore_tell "$1" "restore of $1 on $(_ai_box): its pane is up but its hub lane row is not written ($why). Put it by hand (lane-map.sh put, with the issue's own discussion)."
  return 1
}

# This box's configured name (spl_box_name, SPL-4201), not the OS one.
_ai_box() {
  declare -F spl_box_name >/dev/null || . "$PROJ_PATH/lib/bash/funcs/spl-desk-box.func.sh" 2>/dev/null || { echo "this box"; return 0; }
  spl_box_name
}

# git in a lane worktree as the box user, else as the user the lane starts as
# (the caller's user; a worktree closed to the box user, SPL-7926); nothing
# when neither can read it.
_ai_wt_git() {  # WORKTREE GIT-ARGS...
  local wt="$1" as="${user:-${agent_user:-}}"; shift
  git -c safe.directory='*' -C "$wt" "$@" 2>/dev/null && return 0
  [[ -n "$as" && "$(id -un)" != "$as" ]] || return 0
  sudo -n -u "$as" git -c safe.directory='*' -C "$wt" "$@" 2>/dev/null </dev/null || true
}

# A lane the check refused: one REFUSE line naming it and why; a real run also
# tells the orchestrator (the owner's rule: such a lane must not exist).
_ai_restore_unlinked() {  # ID WHY DRY
  echo "REFUSE  $1: a lane with no discussion and issue is not resumed (SPL-9013): it $2"
  [[ "$3" == 1 ]] || _ai_restore_tell "$1" "restore of $1 on $(_ai_box) REFUSED: it $2. A lane without a discussion and an issue is not resumed; give it both (lifetime/issue, the brief's Topic: line) and restore it by id, or end it."
}

# One blocker to the orchestrator; a send that fails is one WARN line.
# IDENTITY_RESTORE_SEND (tests) replaces spool-send.sh.
_ai_restore_tell() {  # ID BODY
  local send="${IDENTITY_RESTORE_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" bash "$send" --from "$(spl_role_seat 1)" --to orchestrator --kind blocker \
    --task "restore-lane-row-$1" --body "$2" </dev/null >/dev/null 2>&1 ||
    echo "WARN    $1: the line to the orchestrator was not sent"
}

# The run's last step: its count line; after a real run that started any,
# the settle, the window names from the map and the map check, then the
# run-as check of the started ids (an ALERT is one more failure). 0 = none
# failed.
_ai_restore_finish() {  # DRY N REFUSED FAILED BOX-USER AGENT-USER STARTED-ID...
  local dry="$1" n="$2" refused="$3" failed="$4" box_user="$5" agent_user="$6"; shift 6
  echo "restore: $n started, $refused refused, $failed failed"
  if [[ "$dry" == 0 && "$n" -gt 0 ]]; then
    sleep "${IDENTITY_RESTORE_SETTLE:-10}"
    _ai_restore_windows "$@" || failed=$((failed + $?))
    ai_reconcile --apply | grep -vE '^SKIP pid' || true
    ai_check
  fi
  if [[ "$dry" == 0 && "$n" -gt 0 && "$box_user" != "$agent_user" ]] && ! _ai_runas_check "$box_user" "$@"; then
    failed=$((failed + 1))
  fi
  (( failed == 0 ))
}

# Every STARTED-ID still has the pane it was started in (AI_STARTED_PANE, the
# caller's); one that has none is ended and named (seat_window_or_end: the
# re-check proved no other process carried the id before the start). The exit
# code is how many had none.
_ai_restore_windows() {  # STARTED-ID...
  local id bad=0
  # shellcheck source=../features/spawn-agents/lib/seat-tree.inc.sh
  source "$PROJ_PATH/src/bash/features/spawn-agents/lib/seat-tree.inc.sh" || return 1
  # shellcheck disable=SC2034 # seat-tree.inc.sh reads both
  local SEAT_TREE_TAG=restore SEAT_TM=(ai_tmux)
  for id in "$@"; do
    seat_window_or_end "$id" "${AI_STARTED_PANE[$id]}" 0 2>&1 && continue
    echo "FAILED  $id: no tmux window after its start"; bad=$((bad + 1))
    _ai_rlog "$(date -u +%Y%m%dT%H%M%SZ)-restore-$id" FAIL FAIL "no tmux window after its start (pane ${AI_STARTED_PANE[$id]})"
  done
  return "$bad"
}

# The box socket this run uses, or a REFUSE (1) when a start there would not
# land on the box's server: another user owns it, or no owner can be read and
# the caller is not the box user, so a start would make a server of its own.
_ai_restore_socket() {  # BOX-USER
  local owner me
  owner="$(ai_socket_owner "$SPOOL_TMUX_SOCKET")"; me="$(id -un)"
  [[ "${SPOOL_TEST:-}" == 1 && -n "${IDENTITY_SOCKET_OWNER:-}" ]] && owner="$IDENTITY_SOCKET_OWNER"
  if [[ -n "$owner" && "$owner" != "$1" ]]; then
    echo "REFUSE  tmux socket $SPOOL_TMUX_SOCKET belongs to $owner, not the box user $1: nothing started"; return 1
  fi
  if [[ -z "$owner" && "$me" != "$1" ]]; then
    echo "REFUSE  tmux socket $SPOOL_TMUX_SOCKET has no owner to read and $me is not the box user $1: nothing started"; return 1
  fi
  echo "restore: tmux socket $SPOOL_TMUX_SOCKET, owner ${owner:-none yet}, run by $me"
}

_ai_boot_time() {
  date -u -d "@$(awk '/^btime/{print $2}' /proc/stat)" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null
}

# The caller's IDENTITY_RESTORE_CAUSE for the pane's command line, which the
# new pane does not inherit; nothing unless it has the shape of a cause word.
# Always passed, also empty: a value in the tmux server's own environment
# never reaches a note.
_ai_restore_cause() {
  [[ ! "${IDENTITY_RESTORE_CAUSE:-}" =~ ^[a-z]+(-[a-z]+)*$ ]] || printf '%s' "$IDENTITY_RESTORE_CAUSE"
}

# The run's first line: what it restores. A restore by id applies no since
# window (SPL-3378), so it names the ids, not the window.
_ai_restore_head() {  # SINCE UNTIL AGENT-USER TAG
  if [[ -n "${IDENTITY_RESTORE_IDS:-}" ]]; then
    echo "restore: by id ($IDENTITY_RESTORE_IDS), from $(ai_dir), as $3, box tag $4"
  else
    echo "restore: agents the restart at $1 killed (dead by $2), from $(ai_dir), as $3, box tag $4"
  fi
}

# Why ID must not start NOW, read again under its id lock right before the
# start; nothing when it may. The plan is read once, before any start: a box's
# reboot 2026-10-26 ran two boot passes (the agent-boot-restore cron and the
# box-sessions boot), both planned m-799, and the second started it again 13 s
# after the first ended and freed the lock - two live sessions, one id
# (SPL-3771). "gone" = its worktree is not a directory any more: the adapter
# would run it in another cwd. Else a line: already started by this run, a
# harness process that carries the id (named by its window when one is named
# for the id), or a window of the id whose start is still coming up
# (_ai_pane_coming_up; the id's own notice strip, which a poke redraws, is
# none: SPL-9904). A window is live only through its harness (SPL-4007,
# orch panel row B1): a pane whose process is "not a plain shell" (a launcher
# with nothing under it, 5 of 9 dead seats on 2026-10-27) is not, and the
# start reuses it (_ai_dead_pane).
_ai_restore_recheck() {  # ID WORKTREE STARTED-IDS
  local id="$1" wid name pane ppid hp
  # a dir closed to the box user is asked as the user it starts as (SPL-7926)
  [[ -d "$2" ]] || SPOOL_AGENT_USER="${user:-${agent_user:-${SPOOL_AGENT_USER:-}}}" spool_agent_dir "$2" >/dev/null || { echo gone; return 0; }
  [[ " $3 " == *" $id "* ]] && { echo "already started by this run"; return 0; }
  hp="$(_ai_harness_pid "$id")"
  while IFS=$'\t' read -r _ _ pane ppid name; do
    spool_id_of_window_var wid "$name"
    [[ "$wid" == "$id" ]] || continue
    [[ -n "$hp" ]] && { echo "a live window already carries it ($name, $pane)"; return 0; }
    _ai_is_strip "$id" "$pane" && continue
    _ai_pane_coming_up "$ppid" && { echo "a start is still coming up in its window ($name, $pane)"; return 0; }
  done < <(ai_panes)
  [[ -z "$hp" ]] || echo "already running (pid $hp)"
}

# The pid of a harness process (an agent CLI) that carries ID, nothing when
# none: the lease's own reader (spl_lease_agent_pid: claude, grok, agy, vibe),
# else the identity map's (every kind it knows, argv-renamed CLIs included).
_ai_harness_pid() {  # ID
  local pid
  pid="$(LEASE_PROC_ROOT="${AI_PROC_ROOT:-/proc}" spl_lease_agent_pid "$1" 2>/dev/null)"
  [[ -n "$pid" ]] || pid="$(ai_panes | ai_py restore-plan --ids "$1" 2>/dev/null |
    awk -F'\t' -v i="$1" '$1 == "SKIP" && $2 == i && $3 ~ /^already running/ { gsub(/[^0-9]/, "", $3); print $3; exit }')"
  printf '%s' "$pid"
}

# 0 when PANE is ID's own notice strip. Another id's strip, or a mark that
# cannot be read, is not: such a pane is judged like any other.
_ai_is_strip() {  # ID PANE
  [[ "$(ai_tmux display-message -p -t "$2" '#{@spool_notices}' 2>/dev/null)" == "$1" ]]
}

# The first pane of a window named for ID that is not its notice strip, else
# the strip (its window lost the agent's own pane); nothing when none. Called once the
# re-check found no harness carrying ID: that pane is dead whatever it runs,
# and the restore starts the agent in it (respawn-pane -k), so its window
# never disappears and nobody closes it by hand first.
_ai_dead_pane() {  # ID
  local wid name pane ppid strip=""
  while IFS=$'\t' read -r _ _ pane ppid name; do
    spool_id_of_window_var wid "$name"
    [[ "$wid" == "$1" ]] || continue
    _ai_is_strip "$1" "$pane" || { echo "$pane"; return 0; }
    strip="${strip:-$pane}"
  done < <(ai_panes)
  [[ -z "$strip" ]] || echo "$strip"
}

# A pane the agent runs in carries no notice-strip mark: the next poke would
# kill it as an old strip, and the agent would run on with no window (SPL-8341).
_ai_unmark_strip() {  # PANE
  local o
  for o in @spool_notices @spool_notices_v @spool_notices_rv @spool_notices_logs; do ai_tmux set-option -pu -t "$1" "$o" 2>/dev/null || true; done
}

# 0 when the pane whose process is PANE-PID is a start still coming up: it
# began less than IDENTITY_RESTORE_COMING_UP_S (default 60) seconds ago and
# something other than a bare shell runs in it (a launcher whose harness has
# not exec'd yet). An older pane with no harness is dead; an age that cannot
# be read counts as old.
_ai_pane_coming_up() {  # PANE-PID
  local p="${AI_PROC_ROOT:-/proc}" lim="${IDENTITY_RESTORE_COMING_UP_S:-60}" st up hz
  [[ "$lim" =~ ^[0-9]+$ ]] || lim=60
  st="$(sed -E 's/^.*\) //' "$p/$1/stat" 2>/dev/null | awk '{print $20}')"
  up="$(awk '{print int($1)}' "$p/uptime" 2>/dev/null)"
  hz="$(getconf CLK_TCK 2>/dev/null)"
  [[ "$st" =~ ^[0-9]+$ && "$up" =~ ^[0-9]+$ && "$hz" =~ ^[1-9][0-9]*$ ]] || return 1
  (( up - st / hz < lim )) || return 1
  ! _ai_pane_gone "$1"
}

# 0 when the pane whose process is PANE-PID runs no harness: that process is
# a bare shell (or gone), or every process under it is. tmux runs a launcher
# as `sh -c '<launcher>'`, a cmdline that is never a shell's; when the
# session ends the launcher execs `bash --norc` under it (SPL-3979). A
# wrapper with nothing under it, or with any other process under it, is not
# gone: only a young one counts as a start coming up (_ai_pane_coming_up).
_ai_pane_gone() {  # PANE-PID
  local p="${AI_PROC_ROOT:-/proc}" k n=0
  _ai_bare_shell "$1" && return 0
  while read -r k; do
    _ai_bare_shell "$k" || return 1; n=$((n + 1))
  done < <(cat "$p"/[0-9]*/stat 2>/dev/null | awk -v r="$1" '{s = $0; sub(/^.*\) /, "", s); split(s, f, " "); kid[f[2]] = kid[f[2]] " " $1}
    END {q[1] = r; n = 1; for (i = 1; i <= n; i++) {c = split(kid[q[i]], a, " "); for (j = 1; j <= c; j++) {print a[j]; q[++n] = a[j]}}}')
  (( n > 0 ))
}

_ai_bare_shell() {  # PID
  local cmd
  cmd="$(tr '\0' ' ' < "${AI_PROC_ROOT:-/proc}/$1/cmdline" 2>/dev/null)"
  [[ -z "$cmd" || "$cmd" =~ ^-?(ba|da|z)?sh(\ --norc)?\ ?$ ]]
}

# The pane a start runs in: DEAD (a dead window of the id) respawned in place
# and renamed, else a new window in SESSION. Prints the pane id.
_ai_restore_window() {  # SESSION NAME DEAD CMD
  if [[ -n "$3" ]]; then
    _ai_unmark_strip "$3"
    ai_tmux respawn-pane -k -t "$3" "$4" 2>/dev/null || return 0
    ai_tmux rename-window -t "$3" "$2" 2>/dev/null; echo "$3"; return 0
  fi
  ai_tmux has-session -t "=$1" 2>/dev/null || ai_tmux_new_session -d -s "$1" 2>/dev/null ||
    { [[ -z "$TMUX_SERVER_NOTE" ]] || echo "$1: $TMUX_SERVER_NOTE" >&2; }
  ai_tmux new-window -d -t "=$1:" -n "$2" -P -F '#{pane_id}' "$4" 2>/dev/null | grep -xE '%[0-9]+' | sed -n 1p
}

# The re-check's one line: a gone worktree is a REFUSE (1, counted), the
# rest a SKIP (0).
_ai_restore_skip() {  # ID WORKTREE WHY
  [[ "$3" == gone ]] || { echo "SKIP    $1: $3"; return 0; }
  echo "REFUSE  $1: its worktree $2 is gone; not started in another directory (the orchestrator decides)"; return 1
}

# A grok seat comes back on grok only when grok can start; else ONE line
# names why and the seat is not started (0 = it fell back). Its role goes to
# claude: the fleet lease fails over and the rotation's successor rule
# (spl_rotate_role_vendor) picks claude for the same reason. The id is never
# restarted on another CLI.
_ai_grok_fallback() {  # ID USER DRY RID
  local why
  why="$(_ai_grok_why "$2")"
  [[ -n "$why" ]] || return 1
  echo "FALLBACK $1: grok cannot start ($why): not restored on grok, its role falls to claude"
  [[ "$3" == 1 ]] || _ai_rlog "$4" RESTORE FALLBACK "grok cannot start ($why): its role falls to claude"
  return 0
}

# Why grok cannot start a restored seat as USER, nothing when it can: no grok
# CLI on the user's login PATH (GROK_BIN, default grok), no sign-in
# (~/.grok/auth.json empty or missing), or its weekly limit: the NEWEST
# watchdog verdict of all grok seats of this box is S2 kind=limit
# (spl_rotate_grok_out, the rotation's own check, SPL-2555). File reads only.
_ai_grok_why() {  # USER
  local u="$1" bin="${GROK_BIN:-grok}" home su=()
  [[ "$(id -un)" == "$u" ]] || su=(sudo -n -u "$u")
  if [[ "$bin" == /* ]]; then
    [[ -x "$bin" ]] || "${su[@]}" test -x "$bin" 2>/dev/null || { echo "no grok cli at $bin"; return 0; }
  else
    "${su[@]}" bash -lc 'command -v "$0"' "$bin" >/dev/null 2>&1 || { echo "no grok cli '$bin' on $u's PATH"; return 0; }
  fi
  home="$(_ai_home "$u")"
  [[ -n "$home" ]] && { [[ -s "$home/.grok/auth.json" ]] || "${su[@]}" test -s "$home/.grok/auth.json" 2>/dev/null; } ||
    { echo "no grok sign-in for $u (${home:-?}/.grok/auth.json)"; return 0; }
  local lim
  lim="$(spl_rotate_grok_out)"
  [[ -z "$lim" ]] || echo "its limit: $lim"
  return 0
}

# One rotate.log line under the restore's run id (<ts>-restore-<id>), so
# spl_wd_rotating sees the start in flight until its DONE / FAIL line.
_ai_rlog() {  # RID PHASE RESULT DETAIL
  echo "$(date -u +%FT%TZ) $1 $2 $3 ${4:-}" >> "${ROTATE_LOG:-${SPOOL_ROOT:-/var/spool-hub}/dispatch/rotate.log}" 2>/dev/null || true
}

_ai_home() {  # USER
  local kv
  for kv in ${AI_TRANSCRIPT_HOME_MAP:-}; do [[ "${kv%%:*}" == "$1" ]] && { printf '%s' "${kv#*:}"; return 0; }; done
  getent passwd "$1" 2>/dev/null | cut -d: -f6
}

# FROM's transcript of SID (launch cwd WT) into TO's ~/.claude/projects, owned
# by TO: the jsonl plus its <sid>/ dir when present. An existing copy is kept.
_ai_copy_transcript() {  # FROM TO WT SID
  local fh th slug own="${IDENTITY_COPY_OWNER:-$2}" su
  if [[ -n "${IDENTITY_COPY_SUDO+x}" ]]; then su="$IDENTITY_COPY_SUDO"
  elif [[ "$(id -u)" == 0 ]]; then su=""; else su="sudo -n"; fi
  fh="$(_ai_home "$1")"; th="$(_ai_home "$2")"
  [[ -n "$fh" && -n "$th" ]] || return 1
  declare -F spl_claude_project_slug >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-claude-project-slug.func.sh"
  slug="$(spl_claude_project_slug "$3")"
  local src="$fh/.claude/projects/$slug" dst="$th/.claude/projects/$slug"
  local d made=()
  # shellcheck disable=SC2086  # su is a command prefix, split on purpose
  for d in "$th/.claude" "$th/.claude/projects" "$dst"; do $su test -d "$d" || made+=("$d"); done
  # shellcheck disable=SC2086
  $su mkdir -p "$dst" && $su cp -an "$src/$4.jsonl" "$dst/" || return 1
  # shellcheck disable=SC2086
  if (( ${#made[@]} )); then $su chown "$own:" "${made[@]}" || return 1; fi
  # shellcheck disable=SC2086
  if $su test -d "$src/$4"; then $su cp -an "$src/$4" "$dst/" || return 1; fi
  # shellcheck disable=SC2086
  $su chown "$own:" "$dst" "$dst/$4.jsonl" || return 1
  # shellcheck disable=SC2086
  if $su test -d "$dst/$4"; then $su chown -R "$own:" "$dst/$4" || return 1; fi
  # shellcheck disable=SC2086
  $su test -s "$dst/$4.jsonl" && echo "COPIED  transcript $4 from $1's home to $2's ($dst)"
}

# The owner rule's own check (2026-10-01), narrowed to what this run started:
# an agent CLI (claude, grok, agy, qwen, mistral's vibe - whose process reads
# "Vibe CLI", specs/110 T007) that runs as the BOX user and carries
# the id of an agent this run started. The box user's own interactive CLI has
# no agent id and is not flagged; the whole-box check is the boot action's.
_ai_runas_check() {  # BOX-USER ID...
  local pid args aid bad=0 box="$1"; shift
  local ids=" $* "
  while read -r pid args; do
    [[ "${args%% *}" =~ (^|/)(claude|grok|agy|qwen|vibe)$ || "$args" == "Vibe CLI" || "$args" == "Vibe CLI "* ]] || continue
    aid="$(tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null | sed -nE 's/^(SPOOL_AGENT_ID|MCP_BOT_AGENT_ID)=//p' | sed -n 1p)"
    [[ -n "$aid" && "$ids" == *" $aid "* ]] || continue
    echo "ALERT   pid $pid ($aid) runs as $box, not the agent user: $args"; bad=1
  done < <(ps -u "$box" -o pid=,args= 2>/dev/null)
  return "$bad"
}
