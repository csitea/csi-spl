#!/usr/bin/env bash
# spawn-window.sh — create an agent's tmux window DETACHED in the box user's
# session and start its launcher in it.
#
# Usage: spawn-window.sh <claude|grok|agy|qwen|mistral|codex> <TITLE|auto> <WORKDIR> [BRIEF_FILE] [SLUG]
#   TITLE "auto" allocates (and claims) the next free id with next-agent-id.sh;
#   an explicit TITLE is validated and claimed as-is (exit 3 when taken, unless
#   SPAWN_REUSE_ID=1, which respawns an id whose spool dir already exists).
#   SPAWN_ID_FIXED=c-333, or the brief's `Agent-Id: c-333` line, turns auto
#   into that pre-numbered id (FIXED ID below, SPL-7593).
#   stdout: "<ID> <PANE>" — the agent id and its pane id (%NN). Capture the pane
#   id, never a window index: indices move when the window bar is re-sorted.
#
# DRY RUN: SPAWN_DRY_RUN=1 claims no id, makes no window and pokes nothing: it
# prints `PLAN claim` / `PLAN window`, then runs the launcher in THIS process,
# where spawn-core's own dry run prints the rest of the plan (worktree, lane,
# spool dir, registry, launch) and changes nothing. The last stdout line is
# "<ID> -" (no pane). Before CLE-77968 the flag reached only the pane, after
# the claim and the window: a "dry run" spawned a real agent.
#
# VISIBILITY (hard requirement, unchanged from the box engine): the window goes
# into SPOOL_SESSION when set, else the session a client is ATTACHED to on the
# box user's socket ($SPOOL_TMUX_SOCKET), else that server's first session. It
# is created with `new-window -d` and nothing here ever runs select-window or
# refresh-client, so a spawn never steals the attached client's focus. Prove it
# with `tmux -S $SPOOL_TMUX_SOCKET list-windows -a`. Run it as anyone: tmux calls
# hop to $SPOOL_BOX_USER when needed.
#
# START CHECK: a claude or codex window is watched up to SPAWN_START_CHECK_WAIT
# (45 s) for its input box (lib/start-check.inc.sh; codex's is its "›"
# composer or its "? for shortcuts" footer, SPL-5300). A known dialog on it (Settings
# Warning, trust prompt, auth/login, usage limit, auto-mode offer) = exit 11
# at once, "<ID> <PANE>" still printed and the dialog named on stderr; the
# window stays for a human and nothing is typed into it. A spawn request's
# start (SPAWN_ASK_ID set) instead has its window killed by its pane id and
# the claim released, no "<ID> <PANE>" line: the ask goes back in line, so a
# live session would run the brief a second time (SPL-7510). No box in time, the
# pane still alive: one WARN, exit 0, the window kept for a human. The pane
# ended or tmux went away (SPL-2627): exit 4 like a pane gone before its
# seed, no "<ID> <PANE>" line (it is printed after the check), the window
# killed and the claim released. SPAWN_START_CHECK=0 skips it (the
# rotation and the agent restart run their own after the pid is known).
#
# LAUNCHER REFUSED (SPL-8103): the launcher in the pane writes one line to
# SPAWN_START_FILE (<spool>/<ID>/lifetime/start.txt): "launched" before it
# execs the CLI, or "refused: <why>" when it stops on an ERROR (_sp_fail),
# which keeps the pane open on a shell. That line ends the start check at
# once; a kind with no input-box check waits for it when it is a spawn request
# (SPAWN_ASK_ID), up to SPAWN_START_CHECK_WAIT. A refusal exits 19 with no
# "<ID> <PANE>" line: a spawn request's window is killed (the placer puts the
# ask back in line), a hand spawn's window stays. Nothing of that start is
# left (SPL-9316): the launcher removes the worktree and the branch it made,
# this script the id dir it claimed. What it did not make, or what holds work
# or mail, is kept and the REFUSED line says so.
#
# NO WINDOW (SPL-8341; the fleet rule "an agent runs only in a tmux window",
# fleet-rules-index.md section 2): before "<ID> <PANE>" is printed, tmux must
# still show the pane. Gone: every CLI this start left running behind its pty
# relay is ended by pid and start time, the claim is released, exit 4. A window
# this script kills ends its seat's process tree too, not only the pane.
#
# Exit: 0 ok, 2 usage, 3 id taken, 4 tmux printed no pane id, the new pane
# is gone before its seed, it ended during the start check, or no window is
# left after it (all release the claim), 5 no session,
# 6 this machine is draining (do_spl_box_leave; do_spl_box_join ends it),
# 7 refused by the peer gate (spec 068 L5: a seat spawns only under the
# `spawn` mutex with its fence held; do_spl_peer_gate says why), 8 the
# remote spawn on an explicit SPAWN_BOX did not start (PLACEMENT below),
# 9 the requester is a lane, 10 HOLD: every fleet box is at or above the
# load target's high mark (LOAD TARGET below), or the lane's box never runs
# its brief's workspace (NEVER A WORKSPACE below), so queue the lane, 11 the
# new session is stopped on a dialog (START CHECK above), 12 the lane has
# no issue (LANE ISSUE below), 13 the box has no <kind> CLI (VENDOR CLI
# below; codex: or no login, CODEX OFF), 14 this box cannot resolve the hub
# API host (HUB DNS below),
# 15 the owner-order ledger refused, or the brief its orders go into is not
# writable, or orders would go to a hosted workspace (OWNER ORDERS below), 16 another placer holds or already placed
# this spawn request (ASK CLAIM below), here or on the box the spawn went to
# (spawn-remote exit 16: no exit 8 and no start here instead), 17 the
# CLI does not take the cnf model (MODEL REFUSED, spec 184 section 11), 18
# WORKDIR is in a git checkout the box user's git refuses to read (GIT
# REFUSED below, SPL-7907: nothing claimed, no window), 19 the launcher
# refused the start in its pane (_sp_fail, LAUNCHER REFUSED below, SPL-8103).
# Only c-001, c-002 and c-003 (any box), or a
# shell with no agent id, may spawn. The id is the caller's SPOOL_AGENT_ID
# or MCP_BOT_AGENT_ID, else the window or registry row of $TMUX_PANE, else
# the closest ancestor that still carries the id (`sudo -u` strips it from
# the child). SPAWN_ALLOW_LANE=1 with a reason in SPAWN_ALLOW_REASON allows
# a lane and appends one line to $SPOOL_ROOT/spawn-allow.log. The registry
# row's last column is that requester ("-" when there is no agent id).
#
# PEER GATE: with <spool root>/peer/seats present, a seat (PEER_SEAT, else
# SPOOL_AGENT_ID) spawns only for the message it holds (PEER_MSG, PEER_GEN):
# do_spl_peer_gate re-checks that fence and takes the fleet mutex `spawn`
# first, so two seats never spawn at once past the 40-window ceiling. A dry
# run only reads the mutex. No seats file (order A) = the gate is not called.
#
# PLACEMENT (owner GO 2026-10-03, real load 2026-10-04): a NEW lane (TITLE
# auto) starts on the fleet box with the fewest BUSY agents, so lanes stop
# piling onto the box the orchestrator runs on. The count is the fleet lane
# map's load (`lane-map.sh --json`, .load): the agents with a live pane on each
# box NOW (this box reads its tmux, another box its own BOX-0 report row; an
# older box without one falls back to its rows of the last 2 h), role seats
# not counted; boxes from lease.conf. Fewest busy wins; on a tie the most free
# memory (MemAvailable; unknown ranks last); then here. A box below
# SPAWN_MEM_FLOOR_MB free (default 4096) is skipped, and only a box that is up
# (a pane, a report or a live row) is a candidate; with no candidate the lane
# stays here. The lane then starts there through `spawn-remote.sh --box <box>`, and
# stdout is its "<ID>@<box> <PANE>". It runs only in a fleet (LANE_FLEET, or
# LEASE_FLEET in lease.conf) and only while THIS box holds the orch lease (the
# remote serve accepts nobody else). A remote spawn that fails, is refused or
# does not answer within SPAWN_REMOTE_WAIT falls back to this box, with a
# WARN on stderr, after withdrawing that request (spawn-remote.sh --cancel)
# so the target's serve does not start it later. Before that fallback starts
# anything, one more read of the reply (spawn-remote.sh --reply, SPL-8593):
# a far box that answered after the wait has started the lane, so stdout is
# its "<ID>@<box> <PANE>" and exit 0. Then a fresh lane map read looks for a live lane on any box whose
# branch carries this SLUG (a remote that started it but answered late, the
# relay took 4 min on 2026-10-21, SPL-2801): if one does, stdout is its
# "<ID>@<box> -" and exit 0, nothing starts here. pick=hold (exit 10) files
# no request; a request already filed is withdrawn the same way.
# SPAWN_BOX=<box> always wins (local, or this box's id, =
# here), and never falls back (exit 8): lanes that need one box's checkout
# or browser set it. The remote serve's spawn-window never re-places: that
# box does not hold the orch lease. An explicit
# TITLE is never moved without SPAWN_BOX. Seams (tests): SPAWN_PLACE_MAP_CMD
# prints the lane map JSON, SPAWN_REMOTE_CMD replaces spawn-remote.sh; a dry
# run without SPAWN_REMOTE_CMD prints the PLAN and stops ("auto@<box> -").
#
# BOX PIN (SPL-10181): with no SPAWN_BOX, a SLUG or a brief file name that
# starts with a hand pin (hand-<box>-, read by the placer's own parse,
# spl_spawn_place_pin_r; a known box only) is that SPAWN_BOX, on a hand start
# too: on 2026-12-30 one with a hand-<box>- slug went to the box the load pick
# chose. Refused before anything starts, exit 10, one HOLD line with both
# boxes, the ask not claimed: a SPAWN_BOX that is not the slug's pin, and a
# brief whose "Box: <box> ONLY" line names another box than the chosen one
# (the fallback to this box included). No override. A pin in the file name
# alone yields to SPAWN_BOX: the placer passes the bare slug and moves a review
# seat off a full box that way (SPL-6617). A respawn and a role seat keep
# their box and are not judged.
#
# LOAD TARGET (owner HUM-10, t1 c13e8023): before the busy count, the same
# new lane asks do_spl_box_pick, which reads the hub's fleet load target
# (rdb 0118: the band, 50..75 % of cores by default, and the box fill order)
# and each box's latest load5 / cpus. `pick=<box>` places the lane there;
# `pick=hold` (every box at or above its high mark) spawns NOTHING and exits
# 10 so the requester queues the lane; no pick line (the action failed) falls
# back to the busy count above, with a WARN. SPAWN_BOX still wins, and the
# 40-window ceiling is unchanged. Seams: SPAWN_BOX_PICK_CMD replaces the
# action; SPAWN_BOX_PICK=0 skips it (the busy count alone). A spawner that is
# not the desk user (spool_desk_user: SPOOL_DESK_USER, else SPOOL_BOX_USER)
# runs the action as the desk user, with its HOME, whose state dir holds the
# seated desk (seam SPAWN_PICK_HOP_CMD, default "sudo -n -u").
#
# VENDOR CLI (SPL-1649): a lane goes only to a box that can start its kind.
# Measured, never listed by hand: this box runs spool_vendor_clis (the agent
# user's `command -v` of each *_BIN, as spool-harness.sh execs it); another
# box publishes the same in the cli= of its BOX-0 load row, read from the lane
# map's .load[].clis. Before it, an agy lane placed on a box without agy ended
# in `agent command 'agy' not found`, three watchdog restarts, three registry
# rows. The load target pick (BOX_PICK_KIND) and the busy count both skip a
# box measured without the kind; `pick=nokind` = exit 13. A pick of this box
# that lacks it (an older pick action) is overruled (WARN) by the filtered
# busy count; no box left and this one lacks it too = exit 13, nothing
# spawned. An explicit SPAWN_BOX (this box or another) measured without it =
# exit 13 at once, and so does the fallback to this box after a failed remote
# spawn. Every other path that starts the lane HERE is checked once, where
# they meet (SPL-5397): the orch lease held on another box, no fleet, a named
# TITLE, a respawn (SPAWN_REUSE_ID=1), the busy count's pick of this box.
# Before, the lease path skipped it: a placer tick began while one box held the
# lease, the lease moved to another box mid-tick, and agy seat a-494 started
# on the first box, which has no agy (2026-11-10 16:30Z). A box nobody measured (an older box:
# no cli= in its row) stays a candidate. Seam: SPOOL_VENDOR_CLIS_CMD prints
# this box's kinds ("claude,qwen").
#
# HUB DNS (SPL-4253, drill finding #5 on a box, 2026-10-29): a box that cannot
# resolve the hub API host refused two launches in 10 min at the lane issue
# step (exit 12, an id claimed each time) while the bench still read it
# healthy: a 1-2 min DNS loss never benches a box. So the box that LAUNCHES
# resolves the host first (do_spl_uplink_probe UPLINK_PROBE_CMD=dns, cnf
# env.dns.api_fqdn of LANE_ENV / lease.conf LEASE_ENV, timeout
# SPAWN_HUB_DNS_TIMEOUT_S, default 5): on the target box that is the remote
# serve's own spawn-window, so the check runs ON the target. It runs after the
# session check and before any id claim. On failure it prints one line naming
# the box, the host and the reason, then exits 14 with nothing claimed. The
# requester then re-picks: its fallback starts the lane here, after the same
# check here. If this box fails the check too, the exit is 14 and the placer
# puts the row back in line. Only in a fleet, and only on a real launch of a new
# id: a dry run and a respawn (SPAWN_REUSE_ID=1) skip it. A probe that cannot
# judge (no host in the cnf, the action failed) never refuses: a WARN. Seam:
# SPAWN_HUB_DNS_CMD replaces the action (prints its `uplink-dns` line).
#
# CORDON (SPL-4318): a box cordoned by do_spl_box_cordon (a live
# <spool root>/dispatch/cordon/<box>, read by spl_box_cordon_active, the
# reader do_spl_box_pick uses) gets no lane on the three paths that place
# without the pick: the busy count (no pick line) skips cordoned boxes and
# holds (exit 10) when none is left; the orch lease held on another box and a
# failed remote spawn hold (exit 10) instead of starting on a cordoned box
# here. SPAWN_BOX still wins. The marker is written on the orch holder's box
# only, so in a fleet every box reads the cordons the boxes publish in their
# BOX-0 load rows (cordon=, spl-lane-map.func.sh) with its own (SPL-4380 W3).
# A NEW named id (not auto) on a cordoned box is
# refused (exit 10, SPL-4380 W4); a respawn of an id (SPAWN_REUSE_ID=1: the
# watchdog restart, the rotation) stays on its own box.
#
# WEEKLY MARK AT THE START (SPL-9959): the pick leaves out a box whose weekly
# reading of KIND is at or over its mark, but a pin on this box and a request
# served for another box start with no pick. A NEW auto id there reads the
# pick's line of this box first: at or over the mark -> exit 10, "HOLD ...
# waiting: <kind> weekly N% >= M% on <box>", nothing claimed; a review seat
# then goes to the next vendor (spl_spawn_place_review_next). A SPAWN_BOX pin
# the far box holds for this exits 10 too, not 8. Not judged: a named or fixed
# id, a respawn, a role seat, no fleet, SPAWN_BOX_PICK=0; no reading is a WARN.
# SPAWN_WEEKLY_OK=1 starts it all the same (also on a far box), with a WARN and
# a row in <spool root>/dispatch/weekly-override.log.
#
# ASK CLAIM (SPL-7233): a lane of a spawn request starts only once this
# placer holds the ask at the hub (do_spl_spawn_claim: the hub's ack, which
# refuses a second placer and a closed ask). The ask is SPAWN_ASK_ID (the
# placer passes it, spawn-remote carries it to the far box), else the one open
# ask whose placement slug is SLUG. The placer is SPAWN_ASK_BY, else the
# requester @ this box. It is claimed before a remote request is filed and
# again before a local start (the far box's serve, and the fallback here).
# Another placer holds it, or it was placed (an ask of the slug closed
# "placed:" in the last SPAWN_CLAIM_RECENT_MIN minutes): one REFUSED line
# naming that placer, exit 16, nothing claimed or spawned. On 2026-12-03 a
# hand placement on one box and a request served there took no claim
# between them: c-483/c-484 and c-517/c-518 started for one ask each. An ask
# this process claimed out of the queue goes back in line when the spawn
# does not start (any exit but 0). Only in a fleet, on a real launch of a new
# id; no slug and no SPAWN_ASK_ID, or a hub that cannot judge (a WARN),
# launches unclaimed. SPAWN_ASK_CLAIM=0 skips it. Seam: SPAWN_ASK_CLAIM_CMD
# replaces the action (it gets ASK_ID, CLAIM_SLUG, ASK_BY, CLAIM_RELEASE).
# An ask placed to a seat that closed since claims nothing and launches, one
# line saying so (do_spl_spawn_claim, SPL-7619).
#
# LANE LINKS (SPL-9316, spec 153 3.43; owner HUM-10, t1 3830d600): a new lane
# starts only with a live discussion and an issue. do_spl_spawn_links reads
# them from the spawn request, SPAWN_LANE_TOPIC / SPAWN_ISSUE, the brief and
# the issue, before the ask claim, the remote request and the id claim, and
# what it answers is exported as SPAWN_LANE_TOPIC / SPAWN_ISSUE: a hand
# placement carries the request's discussion and issue into its lane row. None:
# one REFUSED line naming what is missing, exit 20, nothing claimed or spawned.
# The lane's put then runs in the foreground (SPAWN_LANE_PUT_WAIT=1): a row the
# hub did not write is a refused start (exit 19), not a lane nobody sees. Only
# in a fleet, on a real launch of a new id: a dry run, a respawn, a role seat
# (001-003) and an od pool seat (SPAWN_LANE_LINKS=od with an od-* slug: it
# takes locked jobs, it is no lane of a discussion) skip it. A hub that does not answer refuses nothing here (a WARN): the put
# decides. Seam: SPAWN_LINKS_CMD replaces the action.
set -uo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=../lib/spool-env.inc.sh
. "$HERE/../lib/spool-env.inc.sh"
spool_env_resolve

usage() { sed -n '5p' "${BASH_SOURCE[0]}" | sed 's/^# *//' >&2; exit 2; }

KIND="${1:-}"; TITLE="${2:-}"
spool_spawn_kind_ok "$KIND" || usage
[ -n "$TITLE" ] && [ -n "${3:-}" ] || usage
LAUNCHER="$HERE/spawn-$KIND.sh"
[ -r "$LAUNCHER" ] || { echo "spawn-window: no launcher $LAUNCHER" >&2; exit 2; }
# The tries journal (spec 115 section 6): ONE row per spawn, appended under a
# flock to $SPOOL_ROOT/dispatch/attempts.tsv on exit, read by
# do_spl_lane_mix_journal. `task_id kind vendor id start_epoch outcome source
# owner_orders=<n>` (the 8th column: the owner orders copied into the brief,
# spec 168 B2; every reader reads columns 1-6):
# outcome `run` on a started lane, `fail:F1` on any other non-zero exit; exit
# 10 (HOLD), exit 16 (another placer has the ask: no vendor failed) and a dry
# run write nothing. task_id is LANE_MIX_TASK, else
# SPAWN_LANE_TOPIC, else "-"; kind is LANE_MIX_KIND. A journal that cannot be
# written is one WARN, never a changed exit code.
SW_START="$(date -u +%s)"; SW_JOURNAL_ID=""
sw_journal() {
  local rc="$1" outcome f id
  case "$rc" in 0) outcome=run ;; 10|16) return 0 ;; *) outcome=fail:F1 ;; esac
  [ "${SPAWN_DRY_RUN:-0}" != 1 ] || return 0
  id="${SW_JOURNAL_ID:-$TITLE}"; [ "$id" != auto ] || id="auto-$$"
  f="${SPOOL_ROOT}/dispatch/attempts.tsv"
  { mkdir -p "${f%/*}" && (
      flock -w 10 9 || exit 1
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "${LANE_MIX_TASK:-${SPAWN_LANE_TOPIC:--}}" \
        "${LANE_MIX_KIND:--}" "$KIND" "$id" "$SW_START" "$outcome" spawn-window "owner_orders=${SW_OWNER_ORDERS:-0}" >&9
    ) 9>>"$f"; } 2>/dev/null || echo "spawn-window: WARN no journal row in $f" >&2
}
SW_SLUG="${5:-}" SW_ASK_HELD=""
# ASK CLAIM (header). The action, as the desk user (its state holds the hub
# key, as do_spl_box_pick runs), with its env; stdout its "claim ..." line.
# ACTION run as the desk user (the hub key), or SEAM (tests) in its place.
sw_desk_run() {  # ACTION SEAM VAR=value...
  local action="$1" seam="$2" hop=() k desk_user
  shift 2
  if [ -n "$seam" ]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    env "$@" $seam 2>&1
    return $?  # never bare: in the EXIT trap (sw_ask_close) a bare return gives the status before the trap
  fi
  desk_user="$(spool_desk_user)"
  if [ "$(id -un)" != "$desk_user" ]; then
    # shellcheck disable=SC2206 # a command prefix, split on purpose
    hop=(${SPAWN_PICK_HOP_CMD:-sudo -n -u} "$desk_user" env HOME="$(_spool_home_of "$desk_user")")
    for k in ENV LANE_FLEET LANE_ENV LANE_TENANT LANE_DESK_BOX LANE_BOX SPOOL_DESK_BOX SPOOL_BOX_ENV SPAWN_CLAIM_RECENT_MIN FIXED_ID_HOLD_S; do
      [ -n "${!k:-}" ] && hop+=("$k=${!k}")
    done
  fi
  timeout "${SPAWN_ASK_CLAIM_TIMEOUT:-60}" "${hop[@]}" env "SPOOL_ROOT=$SPOOL_ROOT" "$@" \
    bash "${SPAWN_ORC_RUN:-$HERE/../../../../../run}" -a "$action" 2>&1
}
sw_ask_claim_run() { sw_desk_run do_spl_spawn_claim "${SPAWN_ASK_CLAIM_CMD:-}" "$@"; }
# 0 claimed or nothing to claim (launch), 16 refused (one REFUSED line).
sw_ask_claim() {
  local by out rc=0 line id prior args=()
  [ "${SPAWN_ASK_CLAIM:-1}" != 0 ] && [ "${SPAWN_DRY_RUN:-0}" != 1 ] && [ "${SPAWN_REUSE_ID:-0}" != 1 ] || return 0
  [ -n "${SPAWN_ASK_ID:-}${SW_SLUG}" ] || return 0
  [ -n "${LANE_FLEET:-$(_spool_fleet_conf LEASE_FLEET)}" ] || return 0
  by="${SPAWN_ASK_BY:-}"
  if [ -z "$by" ] && [ "${SPAWN_REQUESTER:--}" != - ]; then
    by="$SPAWN_REQUESTER"; [[ "$by" == *@* ]] || by="$by@$(spool_fleet_box)"
  fi
  if [ -n "${SPAWN_ASK_ID:-}" ]; then args=("ASK_ID=$SPAWN_ASK_ID"); else args=("CLAIM_SLUG=$SW_SLUG"); fi
  [ -z "$by" ] || args+=("ASK_BY=$by")
  out="$(sw_ask_claim_run "${args[@]}")" || rc=$?
  line="$(grep -E '^claim (ok|none|refused) ' <<<"$out" | tail -1)"
  case "$rc:$line" in
    0:"claim ok "*)
      read -r _ _ id prior by <<<"$line"
      prior="${prior#prior=}" by="${by#by=}"
      export SPAWN_ASK_ID="$id"
      # held by this process from the queue: back in line if the spawn fails
      [ "$prior" = acked ] || [ -n "$SW_ASK_HELD" ] || SW_ASK_HELD="$id $by"
      echo "spawn-window: ask ${id:0:8} claimed by $by (was $prior)" >&2 ;;
    0:"claim none "*"its claim is released"*) echo "spawn-window: ${line#claim none } (SPL-7619)" >&2 ;;
    0:"claim none "*) ;;
    3:"claim refused "*)
      echo "spawn-window: REFUSED ${SW_SLUG:-$TITLE}: ${line#claim refused } (hub claim, SPL-7233); nothing was spawned" >&2
      return 16 ;;
    *) echo "spawn-window: WARN the ask claim did not judge (exit ${rc}: $(tail -1 <<<"$out" | cut -c1-200)): launching unclaimed" >&2 ;;
  esac
  return 0
}
# The links check applies: a fleet, a real launch, a new id that is no role seat.
sw_links_on() {
  case "${SPAWN_LANE_LINKS:-1}:${SW_SLUG}:${SPOOL_TEST:-0}" in od:od-*:*|0:*:1) return 1 ;; esac
  [ "${SPAWN_DRY_RUN:-0}" != 1 ] && [ "${SPAWN_REUSE_ID:-0}" != 1 ] || return 1
  [ -n "${LANE_FLEET:-$(_spool_fleet_conf LEASE_FLEET)}" ] || return 1
  ! spl_is_role_seat "$TITLE"
}
# LANE LINKS (header): 0 linked, or not judged; 20 refused (one REFUSED line).
sw_links() {  # BRIEF
  local out rc=0 line args=()
  sw_links_on || return 0
  if [ -n "${SPAWN_ASK_ID:-}" ]; then args=("ASK_ID=$SPAWN_ASK_ID"); elif [ -n "$SW_SLUG" ]; then args=("CLAIM_SLUG=$SW_SLUG"); fi
  out="$(sw_desk_run do_spl_spawn_links "${SPAWN_LINKS_CMD:-}" "${args[@]}" "LINKS_BRIEF=${1:-}" \
    "LINKS_TOPIC=${SPAWN_LANE_TOPIC:-}" "LINKS_ISSUE=${SPAWN_ISSUE:-}")" || rc=$?
  line="$(grep -E '^links (ok|refused) ' <<<"$out" | tail -1)"
  case "$rc:$line" in
    0:"links ok "*)
      if [[ "$line" =~ \ discussion=([0-9a-f-]{36})\ issue=([A-Z][A-Z0-9]{1,9}-[0-9]{1,9}|file)$ ]]; then
        export SPAWN_LANE_TOPIC="${BASH_REMATCH[1]}"
        [ "${BASH_REMATCH[2]}" = file ] || export SPAWN_ISSUE="${BASH_REMATCH[2]}"
        return 0
      fi ;;
    3:"links refused "*)
      echo "spawn-window: REFUSED ${SW_SLUG:-$TITLE}: ${line#links refused } (a lane needs a live discussion and an issue, SPL-9316); nothing was spawned" >&2
      return 20 ;;
  esac
  echo "spawn-window: WARN the lane links were not judged (exit ${rc}: $(tail -1 <<<"$out" | cut -c1-200)): the lane row's put decides" >&2
  return 0
}
# The ask this process claimed out of the queue, back in line (exit != 0).
sw_ask_release() {
  [ -n "$SW_ASK_HELD" ] && [ "$1" != 0 ] || return 0
  local out
  out="$(sw_ask_claim_run "ASK_ID=${SW_ASK_HELD% *}" "ASK_BY=${SW_ASK_HELD#* }" CLAIM_RELEASE=1)" &&
    grep -q '^claim released ' <<<"$out" &&
    echo "spawn-window: ask ${SW_ASK_HELD:0:8} is back in line (the spawn did not start)" >&2
  return 0
}
# SPL-9543: the ask this process claimed out of the queue, closed "placed:
# <ID>@<box>" once its lane started (exit 0 and a seat line), so no hand close
# is needed: before, a claim then a start on this box left it acked, and the
# placer's "one at a time" held the whole queue behind it (2026-12-25, 20566a29
# and 3d71b9eb). A claim taken from a placer that holds it (prior acked) is
# that placer's to close; a row already closed is left as it is.
sw_ask_close() {
  [ -n "$SW_ASK_HELD" ] && [ "$1" = 0 ] && [ -n "$SW_PLACED_AS" ] || return 0
  local as="$SW_PLACED_AS" out
  [[ "$as" == *@* ]] || as="$as@$(spool_fleet_box)"
  if out="$(sw_desk_run do_spl_spawn_placed "${SPAWN_ASK_PLACED_CMD:-}" "ASK_ID=${SW_ASK_HELD% *}" "PLACED_AS=$as" "ASK_BY=${SW_ASK_HELD#* }")"; then
    echo "spawn-window: ask ${SW_ASK_HELD:0:8} closed placed: $as (SPL-9543)" >&2
  else
    echo "spawn-window: WARN ask ${SW_ASK_HELD:0:8} was not closed placed: $as: $(tail -1 <<<"$out" | cut -c1-200); the placer closes it when it sees the lane (SPL-9543)" >&2
  fi
  return 0
}
SW_PLACED_AS=""
trap 'rc=$?; [ -z "${SW_FIXED_CARRY:-}" ] || rm -f "$SW_FIXED_CARRY"; sw_ask_release "$rc"; sw_ask_close "$rc"; sw_journal "$rc"' EXIT
# Before a claim, a window, or a remote placement: a lane must not start one.
SPAWN_REQUESTER="$(spool_spawn_gate)" || exit $?
export SPAWN_REQUESTER
[ ! -e "${SPOOL_ROOT}/dispatch/box.leave" ] || { echo "spawn-window: this machine is draining ($(head -c 200 "${SPOOL_ROOT}/dispatch/box.leave")): spawn on another box, or run ./run -a do_spl_box_join here" >&2; exit 6; }
# shellcheck source=../lib/spool-fleet.inc.sh
. "$HERE/../lib/spool-fleet.inc.sh"
# shellcheck source=../../../run/spl-box-cordon.func.sh
. "$HERE/../../../run/spl-box-cordon.func.sh"
# The live cordons as JSON {"<box>": until_epoch}: this box's markers, and in a
# fleet those every box published in its BOX-0 row (the lane map's
# .load[].cordon): the marker is written on the orch holder's box only.
sw_cordon_map() {
  local here; here="$(spl_box_cordon_active)"
  [ -n "${LANE_FLEET:-$(_spool_fleet_conf LEASE_FLEET)}" ] || { printf '%s\n' "$here"; return 0; }
  sw_load_map
  jq -c --argjson here "${here:-{\}}" --argjson now "$(date +%s)" \
    'reduce (.load[]?.cordon // {} | to_entries[] | select((.value | type) == "number" and .value > $now)) as $e
       ($here; .[$e.key] = ([.[$e.key] // 0, $e.value] | max))' <<<"${SW_MAP:-{\}}" 2>/dev/null || printf '%s\n' "$here"
}
# 0 when BOX has a live cordon (CORDON above).
sw_cordoned() {  # BOX
  local m; m="$(sw_cordon_map)"
  # no map is no cordon: under -e jq 1.6 exits 0 on empty input, jq 1.7 exits 4 (SPL-8637)
  [[ "$m" == *[![:space:]]* ]] && jq -e --arg b "$1" 'has($b)' >/dev/null 2>&1 <<<"$m"
}
sw_hold_cordon() {  # BOX WHY
  echo "spawn-window: HOLD ${TITLE}: $(spl_box_cordon_says "$1") and $2. Queue it; nothing was spawned." >&2
  return 10
}
# The lane map did not come (a timeout, the hub down) and this box is cordoned:
# exit 10, the ask stays queued and the next tick tries again. Not a cordon hold
# (SPL-9887): a priority 1 job held as CORDONED let lower ones start before it.
sw_hold_map_unread() {  # BOX
  echo "spawn-window: HOLD ${TITLE}: $(spl_box_map_unread_says "$1"), and it starts nothing new itself (a cordon): tried again next tick. Queue it; nothing was spawned." >&2
  return 10
}
# A NEW named id on a cordoned box (CORDON above, SPL-4380 W4): refused, exit
# 10 so the placer puts it back in line; a respawn (SPAWN_REUSE_ID=1) never gets here.
sw_refuse_cordon_named() {  # BOX
  echo "spawn-window: REFUSED ${TITLE}: $(spl_box_cordon_says "$1"), a new id never starts there; lift it with BOX=$1 CORDON_CMD=off DRY_RUN=0 ./run -a do_spl_box_cordon, or place it with SPAWN_BOX=<another box>. Queue it; nothing was spawned." >&2
  return 10
}
# Withdraw a remote request this process filed and will not use. OUT is
# spawn-remote's stdout (`task <id>` once the request is filed and no agent
# line came back). A SPAWN_REMOTE_CMD stub filed nothing here. HOLD calls
# this before rc 10; the local fallback calls it before starting here.
sw_withdraw_remote() {  # BOX OUT
  local task
  [ -z "${SPAWN_REMOTE_CMD:-}" ] || return 0
  [ -n "${1:-}" ] || return 0
  task="$(printf '%s\n' "${2:-}" | sed -n 's/^task //p' | tail -1)"
  [ -n "$task" ] || return 0
  if bash "$HERE/spawn-remote.sh" --cancel --box "$1" --task "$task" >/dev/null 2>&1; then
    echo "spawn-window: withdrew remote request $task on $1" >&2
    return 0
  fi
  echo "spawn-window: WARN could not withdraw remote request $task on $1: it may still spawn there" >&2
  return 1
}
# The far seat of a remote request this process filed, as "<ID>@<box> <PANE>",
# when its reply came after the wait (SPL-8593: the far box had started
# a-523, the reply sat in the inbox, and a-149 started here too). One read,
# after the withdraw: a reply already in the inbox wins over the fallback.
sw_late_reply() {  # BOX OUT
  local task late
  [ -n "${1:-}" ] || return 0
  task="$(printf '%s\n' "${2:-}" | sed -n 's/^task //p' | tail -1)"
  [ -n "$task" ] || return 0
  if [ -n "${SPAWN_REMOTE_CMD:-}" ]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    late="$($SPAWN_REMOTE_CMD --reply --box "$1" --task "$task" 2>/dev/null)"
  else
    late="$(bash "$HERE/spawn-remote.sh" --reply --box "$1" --task "$task" 2>/dev/null)"
  fi
  printf '%s\n' "$late" | grep -E '^[A-Za-z][A-Za-z0-9-]*@[a-z0-9-]+ (%[0-9]+|-)$' | tail -1
}
# The lane map JSON, read at most once per process (SW_MAP).
sw_load_map() {
  [ -z "${SW_MAP_READ:-}" ] || return 0
  SW_MAP_READ=1
  if [ -n "${SPAWN_PLACE_MAP_CMD:-}" ]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    SW_MAP="$($SPAWN_PLACE_MAP_CMD 2>/dev/null | grep -m1 '^{')"
  else
    SW_MAP="$(timeout "${SPAWN_PLACE_TIMEOUT:-60}" bash "$HERE/lane-map.sh" --json 2>/dev/null | grep -m1 '^{')"
  fi
}
# The live lane that already carries SLUG on any box, as "<ID>@<box>", or
# nothing (SPL-2801). A remote that answers after SPAWN_REMOTE_WAIT has still
# started its lane; its row (branch "<ID>-<slug>", or "<ID>-<slug>-<n>" when
# that branch was taken, spawn-core) is on the hub.
# The map is read FRESH: the one placement read is a whole wait old.
sw_slug_live() {  # SLUG
  local s
  s="$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]' | tr ' _/' '---' | tr -cd 'a-z0-9-' | sed -E 's/-+/-/g; s/^-//; s/-$//')"
  [ -n "$s" ] || return 0
  SW_MAP_READ=""; sw_load_map
  jq -r --arg s "$s" '.lanes[]? | select(.state == "live" and (.agent_id as $id | (.branch // "") | test("^\($id)-\($s)(-[0-9]+)?$")))
    | "\(.agent_id)@\(.agent_box)"' <<<"${SW_MAP:-}" 2>/dev/null | sed -n 1p
}
# 0 when BOX is measured without the $KIND CLI (VENDOR CLI above); a box
# nobody measured is 1 (a candidate). Sets SW_CLIS to what was measured.
sw_lacks_kind() {  # BOX
  SW_CLIS=""
  if [ "$1" = "$(spool_fleet_box)" ]; then
    SW_CLIS="$(spool_vendor_clis 2>/dev/null)" || return 1
  else
    sw_load_map
    SW_CLIS="$(jq -r --arg b "$1" '.load[]? | select(.box == $b) | .clis
      | if . == null then "?" else join(",") end' <<<"${SW_MAP:-}" 2>/dev/null | head -1)"
    case "$SW_CLIS" in ""|"?") return 1 ;; esac
  fi
  [[ ",$SW_CLIS," != *",$KIND,"* ]]
}
sw_refuse_kind() {  # BOX WHY
  echo "spawn-window: REFUSED ${TITLE} (${KIND}) on $1: $2 (measured there: ${SW_CLIS:-none}); nothing was spawned" >&2
  return 13
}
# The busy count (PLACEMENT above) over the boxes that can start $KIND.
sw_place_by_busy() {  # HERE
  local here="$1" floor best cordon
  sw_load_map
  # an empty map is no map: under -e jq 1.6 exits 0 on it, jq 1.7 exits 4 (SPL-8637)
  { [[ "${SW_MAP:-}" == *[![:space:]]* ]] && jq -e '.load | type == "array"' >/dev/null 2>&1 <<<"$SW_MAP"; } || {
    ! sw_lacks_kind "$here" || { sw_refuse_kind "$here" "no lane map load and this box has no ${KIND} CLI"; return; }
    ! sw_cordoned "$here" || { sw_hold_map_unread "$here"; return; }
    echo "spawn-window: WARN no lane map load (hub or lane map down): starting here" >&2; return 0; }
  floor="${SPAWN_MEM_FLOOR_MB:-4096}"
  [[ "$floor" =~ ^[0-9]+$ ]] || { echo "spawn-window: SPAWN_MEM_FLOOR_MB must be a number of MB, got '$floor'" >&2; return 2; }
  cordon="$(sw_cordon_map)"
  best="$(jq -r --arg here "$here" --argjson floor "$((floor * 1024))" --arg kind "$KIND" --argjson cordon "${cordon:-null}" '
    [.load[] | select((.live or .box == $here) and (.mem_kb == null or .mem_kb >= $floor)
                      and (.clis == null or (.clis | index($kind)) != null)
                      and (.box as $b | $cordon // {} | has($b) | not))]
    | sort_by([.busy, -(.mem_kb // -1), (if .box == $here then 0 else 1 end)])
    | .[0].box // "-"' <<<"$SW_MAP")"
  case "$best" in
    "$here") return 0 ;;
    -) ! sw_lacks_kind "$here" || { sw_refuse_kind "$here" "no fleet box with room has a ${KIND} CLI and this one has none"; return; }
       ! sw_cordoned "$here" || { sw_hold_cordon "$here" "no other fleet box has room"; return; }
       return 0 ;;
  esac
  printf '%s' "$best"
}
# NEVER A WORKSPACE (SPL-8884, owner rule c-001 ruling f90ad39b: no csitea
# row runs on one named box). A box's own never_workspaces (cnf
# env.box.pick.per_box.<box>, or the private overlay's box_pick item for a box
# id the repo may not name; spl-box-limits.func.sh) lists the workspaces whose
# lanes never run on it. The brief's workspaces (spl_brief_workspaces: its
# Channel:, Workspace:, Topic:, Discussion: and Ask-Topic: lines) go to the
# load pick as BOX_PICK_WORKSPACES, so the pick leaves that box out; and the
# box the lane would start on, whichever path chose it (a SPAWN_BOX pin, the
# pick, the busy count, here, and this box again before the fallback that
# starts here when the remote spawn did not start), is checked once more:
# listed -> exit 10, HOLD,
# nothing claimed, the placer keeps the ask queued with the reason. Limits
# that do not read hold too (fail closed); a respawn (SPAWN_REUSE_ID=1, it
# keeps its box): as before.
# THE DISCUSSION TOO (SPL-9384): two review briefs named no workspace while
# their discussion was in the refused one, and seats started there. So the
# lane's discussion is looked up on the hub (spl_lane_workspaces), once, and
# only when a box that has a list can get the lane: any box when the pick
# chooses, else the one box to be checked. No workspace found: "?", refused by
# every box with a list, one line says why. A role seat and an od pool seat
# work for no discussion and are not looked up. SPAWN_LANE_WORKSPACES carries
# a found answer to the far box (spawn-remote.sh "workspaces:"), which may
# hold no desk that sees the discussion; with it set, nothing is looked up.
sw_ws_load() {  # BRIEF
  local d
  [ -z "${SW_WS_LIB:-}" ] || return 0
  # Through run/ (a link in the tests' script copies, SPL-8518), resolved
  # physically, so a copy of scripts/ finds the tree's orc root as well.
  SW_WS_ORC="$(cd -P "$HERE/../../../run/../../.." 2>/dev/null && pwd)" || return 1
  d="$SW_WS_ORC/lib/bash/funcs/spl-box-limits.func.sh"
  # shellcheck source=../../../../../lib/bash/funcs/spl-box-limits.func.sh
  . "$d" || return 1
  SW_WS_LIB=1
  BOX_PICK_WORKSPACES="${BOX_PICK_WORKSPACES:-$(spl_brief_workspaces "${1:-}" | paste -sd, -)}"
  if [ -n "${SPAWN_LANE_WORKSPACES:-}" ]; then
    SW_WS_READ=1 BOX_PICK_WORKSPACES="${BOX_PICK_WORKSPACES:+$BOX_PICK_WORKSPACES,}$SPAWN_LANE_WORKSPACES"
  fi
  [ -z "$BOX_PICK_WORKSPACES" ] || export BOX_PICK_WORKSPACES
}
# The per-box limits (spl_box_limits), or rc 1 and its FATAL line.
sw_ws_limits() {
  local orc="$SW_WS_ORC" cnf
  cnf="${BOX_PICK_CNF:-$orc/../$(basename "$orc" | sed 's/-orc$//')-cnf/$(basename "$orc" | sed 's/-orc$//')/all.env.yaml}"
  declare -F do_log >/dev/null || do_log() { echo "$*"; }
  SPL_PRIVATE_WARN=0 spl_box_limits "$cnf" 2>&1
}
# The discussion's workspace into BOX_PICK_WORKSPACES, once, when BOX (none:
# any box) has a never_workspaces list. Limits that do not read: sw_ws_check.
sw_ws_hub() {  # BRIEF [BOX]
  local own why
  [ -z "${SW_WS_READ:-}" ] && [ "${SPAWN_REUSE_ID:-0}" != 1 ] && ! spl_is_role_seat "$TITLE" || return 0
  [[ "$SW_SLUG" != od-* ]] || return 0
  own="$(sw_ws_limits)" && spl_box_ws_listed "$own" "${2:-}" || return 0
  SW_WS_READ=1
  # its one stderr line, the reason, comes out named for this lane
  why="$( { BOX_PICK_WORKSPACES="$(spl_lane_workspaces "${1:-}" "${SPAWN_LANE_TOPIC:-}" "${BOX_PICK_WORKSPACES:-}")"; } 2>&1; printf '\n%s' "${BOX_PICK_WORKSPACES:-?}")"
  BOX_PICK_WORKSPACES="${why##*$'\n'}"
  export BOX_PICK_WORKSPACES
  if [[ ",$BOX_PICK_WORKSPACES," == *",?,"* ]]; then
    SW_WS_WHY="$(sed -n 's/^workspace unknown: \(.*\): not on a box with .*$/\1/p' <<<"$why" | head -1)"
    echo "spawn-window: ${TITLE}: $(grep -m1 '^workspace unknown' <<<"$why")" >&2
  else
    export SPAWN_LANE_WORKSPACES="$BOX_PICK_WORKSPACES"
  fi
}
sw_ws_check() {  # BOX BRIEF
  local own w
  sw_ws_hub "${2:-}" "$1"
  [ -n "${BOX_PICK_WORKSPACES:-}" ] && [ "${SPAWN_REUSE_ID:-0}" != 1 ] || return 0
  if ! own="$(sw_ws_limits)"; then
    echo "spawn-window: HOLD ${TITLE}: the per-box limits do not read ($(tail -1 <<<"$own" | cut -c1-160)), so box $1 cannot be cleared for workspace ${BOX_PICK_WORKSPACES}. Queue it; nothing was spawned." >&2
    return 10
  fi
  # One box's limits that do not read ({bad}) hold it the same way: the pick
  # would leave it out, but a hand pin (SPAWN_BOX) skips the pick (SPL-9042).
  # A role seat keeps its box, as a respawn does.
  w="$(jq -r --arg b "$1" '.[$b] | objects | .bad // empty' <<<"$own" 2>/dev/null)"
  if [ -n "$w" ] && ! spl_is_role_seat "$TITLE"; then
    echo "spawn-window: HOLD ${TITLE}: the limits of box $1 do not read ($w), so it cannot be cleared for workspace ${BOX_PICK_WORKSPACES} (SPL-9042). Queue it; nothing was spawned." >&2
    return 10
  fi
  w="$(spl_box_ws_never "$own" "$1" "$BOX_PICK_WORKSPACES")" || return 0
  if [ "$w" = "?" ]; then
    echo "spawn-window: HOLD ${TITLE}: a lane whose workspace is unknown never runs on $1 (its never_workspaces; SPL-9384). Queue it; nothing was spawned.${SW_WS_WHY:+ Why unknown: $SW_WS_WHY.}" >&2
    return 10
  fi
  echo "spawn-window: HOLD ${TITLE}: workspace $w never runs on $1 (its never_workspaces; SPL-8884). Queue it; nothing was spawned." >&2
  return 10
}
# The load target's whole answer (do_spl_box_pick): one BOX line per box, then
# the pick line.
sw_pick_out() {
  local k pick_hop=()
  # The desk state (the seated desk, its hub key) lives under the DESK
  # user's HOME (spool_desk_user, spec 069 section 8.3): another spawner
  # hops there, the way lane-map.sh does.
  local desk_user; desk_user="$(spool_desk_user)"
  if [ "$(id -un)" != "$desk_user" ]; then
    # shellcheck disable=SC2206 # a command prefix, split on purpose
    pick_hop=(${SPAWN_PICK_HOP_CMD:-sudo -n -u} "$desk_user" env HOME="$(_spool_home_of "$desk_user")" "SPOOL_ROOT=$SPOOL_ROOT")
    for k in ENV BOX_PICK_SINCE BOX_PICK_OVERFLOW BOX_PICK_HIGH BOX_PICK_FULL BOX_PICK_OWN_RUNS BOX_PICK_CNF BOX_PICK_KIND BOX_PICK_REVIEW_SEAT BOX_PICK_LANES_PER_CORE BOX_PICK_ROOM BOX_PICK_WORKSPACES LANE_FLEET LANE_ENV LANE_TENANT LANE_DESK_BOX LANE_BOX SPOOL_DESK_BOX SPOOL_BOX_ENV; do
      [ -n "${!k:-}" ] && pick_hop+=("$k=${!k}")
    done
    # The weekly stop knobs beat cnf weekly_max_pct (spl_box_quota_max,
    # spl_box_quota_vendor_max): without them the hop dropped an owner's
    # "95% for 5 hours" and the pick held at the cnf's 90 (SPL-5604). Only
    # these two names: BOX_QUOTA_RESET and _REVIEW_SEAT_MAX_PCT stay out.
    for k in $(compgen -v BOX_QUOTA_WEEKLY_MAX_PCT); do
      [[ "$k" =~ ^BOX_QUOTA_WEEKLY_MAX_PCT(_[A-Z]+)?$ && -n "${!k:-}" ]] && pick_hop+=("$k=${!k}")
    done
  fi
  if [ -n "${SPAWN_BOX_PICK_CMD:-}" ]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    $SPAWN_BOX_PICK_CMD 2>&1
  else
    timeout "${SPAWN_PLACE_TIMEOUT:-60}" "${pick_hop[@]}" bash "${SPAWN_ORC_RUN:-$HERE/../../../../../run}" -a do_spl_box_pick 2>&1
  fi
}
# THE FALLBACK KEEPS THE HIGH MARK (SPL-9730): a start that came back from
# another box starts here only when this box takes a lane by the rules the pick
# has: read again (the first pick is minutes old), its load5 under the high mark
# of its band and no rule that keeps it out ("not picked"). On 2026-12-27 such a
# lane started on a box at 227 % of its cores, throttled. Prints why not and
# returns 0; 1 = it may start here, also with no reading of this box (the pick
# off, or the hub silent): one WARN then, as before.
sw_here_full() {  # HERE
  local line why
  [ "${SPAWN_BOX_PICK:-1}" != 0 ] || return 1
  line="$(BOX_PICK_KIND="$KIND" sw_pick_out | grep -E "^BOX $1 " | tail -1)"
  if [ -z "$line" ]; then
    echo "spawn-window: WARN no load reading of $1 before the fallback: not held by its load" >&2
    return 1
  fi
  why="$(awk -F'  +' '{ for (i = 2; i <= NF; i++) if ($i ~ /not picked/) { sub(/: not picked.*/, "", $i); print $i; exit } }' <<<"$line")"
  if [ -z "$why" ] && [[ "$line" =~ load5\ ([0-9.]+)\ +cpus\ ([1-9][0-9]*)\ .*\ band\ ([0-9]+)\.\.([0-9]+)\  ]]; then
    why="$(awk -v l="${BASH_REMATCH[1]}" -v c="${BASH_REMATCH[2]}" -v h="${BASH_REMATCH[4]}" 'BEGIN { p = l * 100 / c; if (p >= h) printf "load5 %.0f%% of its cores, at or over its high mark %d%%", p, h }')"
  fi
  [ -n "$why" ] || return 1
  printf '%s' "$why"
}
# WEEKLY MARK AT THE START (header): 10 and the HOLD line, else 0.
sw_weekly_check() {  # HERE
  local line over
  [ "$TITLE" = auto ] && [ "${SPAWN_REUSE_ID:-0}" != 1 ] && [ "${SPAWN_BOX_PICK:-1}" != 0 ] || return 0
  [ -n "${LANE_FLEET:-$(_spool_fleet_conf LEASE_FLEET)}" ] && ! sw_picks_box || return 0
  line="$(BOX_PICK_KIND="$KIND" sw_pick_out | grep -E "^BOX $1 " | tail -1)"
  [ -n "$line" ] || { echo "spawn-window: WARN no pick line of $1: ${KIND}'s weekly mark is not judged" >&2; return 0; }
  over="$(grep -oE " ${KIND} weekly [0-9]+% >= [0-9]+%: not picked" <<<"$line")" || return 0
  over="${over# }" over="${over%: not picked}"
  if [ "${SPAWN_WEEKLY_OK:-0}" = 1 ]; then
    echo "spawn-window: WARN ${over} on $1, started all the same (SPAWN_WEEKLY_OK=1)" >&2
    [ "${SPAWN_DRY_RUN:-0}" = 1 ] || printf '%s\t%s\t%s\t%s\t%s\n' "$(date -u +%FT%TZ)" "$1" "$over" "${SPAWN_REQUESTER:--}" "${SW_SLUG:--}" 2>/dev/null >>"$SPOOL_ROOT/dispatch/weekly-override.log" ||
      echo "spawn-window: WARN no row in $SPOOL_ROOT/dispatch/weekly-override.log" >&2
    return 0
  fi
  echo "spawn-window: HOLD ${TITLE}: waiting: ${over} on $1: queue the lane, nothing was spawned (SPAWN_WEEKLY_OK=1 starts it all the same)" >&2
  return 10
}
# 0 when place_box asks the load pick for a box: a new lane with no pin, in a
# fleet whose orch lease is held here (or by nobody).
sw_picks_box() {
  local holder=""
  [ -z "${SPAWN_BOX:-}" ] && [ "$TITLE" = auto ] && [ "${SPAWN_BOX_PICK:-1}" != 0 ] || return 1
  [ -n "${LANE_FLEET:-$(_spool_fleet_conf LEASE_FLEET)}" ] || return 1
  [ -r "$SPOOL_ROOT/dispatch/lease.orch" ] && read -r holder _ <"$SPOOL_ROOT/dispatch/lease.orch"
  case "$holder" in ""|*@"$(spool_fleet_box)") return 0 ;; esac
  return 1
}
# The box this lane starts on; "" = here.
place_box() {
  local want="${SPAWN_BOX:-}" here holder="" fleet
  here="$(spool_fleet_box)"
  case "$want" in local|"$here")
    ! sw_lacks_kind "$here" || { sw_refuse_kind "$here" "SPAWN_BOX names a box with no ${KIND} CLI for the agent user"; return; }
    return 0 ;;
  esac
  if [ -n "$want" ]; then
    [[ "$want" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { echo "spawn-window: SPAWN_BOX must be local or ONE box id, got '$want'" >&2; return 2; }
    ! sw_lacks_kind "$want" || { sw_refuse_kind "$want" "SPAWN_BOX names a box with no ${KIND} CLI for the agent user"; return; }
    printf '%s' "$want"; return 0
  fi
  if [ "$TITLE" != auto ]; then
    [ "${SPAWN_REUSE_ID:-0}" = 1 ] || ! sw_cordoned "$here" || { sw_refuse_cordon_named "$here"; return; }
    return 0
  fi
  fleet="${LANE_FLEET:-$(_spool_fleet_conf LEASE_FLEET)}"
  [ -n "$fleet" ] || return 0
  [ -r "$SPOOL_ROOT/dispatch/lease.orch" ] && read -r holder _ <"$SPOOL_ROOT/dispatch/lease.orch"
  case "$holder" in ""|*@"$here") ;;
    *) ! sw_cordoned "$here" || { sw_hold_cordon "$here" "the orch lease is held on another box ($holder)"; return; }
       return 0 ;;
  esac
  if [ "${SPAWN_BOX_PICK:-1}" != 0 ]; then
    local out pick
    export BOX_PICK_KIND="$KIND"
    out="$(sw_pick_out)"
    pick="$(sed -n 's/^pick=\([a-z0-9][a-z0-9-]*\)\( .*\)\{0,1\}$/\1/p' <<<"$out" | tail -1)"
    # The pick leaves out the boxes measured without the kind; this box is
    # re-checked here (cheap, and an older pick action does not know the kind).
    if [ "$pick" = "$here" ] && sw_lacks_kind "$here"; then
      echo "spawn-window: WARN load target picked $pick, which has no ${KIND} CLI (measured: ${SW_CLIS:-none}): placing by the busy count among the boxes that have it" >&2
      pick=""; out=""
    fi
    case "$pick" in
      nokind)
        sw_withdraw_remote "${SW_REMOTE_BOX:-}" "${SW_REMOTE_OUT:-}"
        echo "spawn-window: REFUSED ${TITLE} (${KIND}): $(sed -n 's/^pick=nokind reason=//p' <<<"$out" | sed -n 1p); nothing was spawned" >&2
        return 13 ;;
      hold)
        sw_withdraw_remote "${SW_REMOTE_BOX:-}" "${SW_REMOTE_OUT:-}"
        echo "spawn-window: HOLD ${TITLE}: $(sed -n 's/^pick=hold reason=//p' <<<"$out" | sed -n 1p). Queue it; nothing was spawned." >&2
        return 10 ;;
      "") [ -z "$out" ] || echo "spawn-window: WARN no load target pick ($(tail -1 <<<"$out" | cut -c1-200)): placing by the busy count" >&2 ;;
      "$here") echo "spawn-window: ${TITLE} stays on $here (load target: $(sed -n 's/^pick=[^ ]* reason=//p' <<<"$out" | sed -n 1p))" >&2; return 0 ;;
      *) echo "spawn-window: load target: $(sed -n 's/^pick=[^ ]* reason=//p' <<<"$out" | sed -n 1p)" >&2
         printf '%s' "$pick"; return 0 ;;
    esac
  fi
  sw_place_by_busy "$here"
}
# FIXED ID (SPL-7593, spec 061 section 8): SPAWN_ID_FIXED=c-333, or the
# brief's `Agent-Id: c-333` line (the queue placer and spawn-remote.sh carry
# the brief), turns TITLE auto into that id. It then starts like a named TITLE:
# here, or on SPAWN_BOX (a hand-<box>- pin), never moved by the load pick.
# Refused (exit 3, nothing claimed) while it is live on ANY box: a live lane
# row or a live pane in the fleet lane map, or a window here; a map not read
# from the hub in a fleet cannot prove that, so it refuses too. Refused (exit
# 3) when this box retired it less than SPAWN_ID_REUSE_DAYS (7) days ago, or
# a dead one left its spool dir here, unless "reuse" (`Agent-Id: c-333
# reuse`, SPAWN_ID_REUSE=1): then that dir is kept, mail and all, and not
# claimed again. A respawn (SPAWN_REUSE_ID=1: restart, rotation) keeps its id
# and skips all of it. Auto-numbering never hands a fixed id out
# (next-agent-id.sh rule 7, cnf env.box.fixed_agent_ids).
# shellcheck source=../lib/fixed-agent-id.inc.sh
. "$HERE/../lib/fixed-agent-id.inc.sh"
SW_FIXED="" SW_FIXED_REUSE=0 SW_FIXED_KEPT=0 SW_CLAIMED=0
# 0 when a window here belongs to ID: its OWN id (spool_id_of_window_var), not
# a mention in another window's title ("c-049 > fix-c-333-bug", R7 W1).
sw_fixed_window_here() {  # ID
  local w wid
  spool_tmux_argv
  while IFS= read -r w; do
    spool_id_of_window_var wid "$w"
    [ "$wid" != "$1" ] || return 0
  done < <("${SPOOL_TM[@]}" list-windows -a -F '#{window_name}' 2>/dev/null)
  return 1
}
sw_fixed_resolve() {  # BRIEF
  local want id box
  [ "${SPAWN_REUSE_ID:-0}" != 1 ] || return 0
  want="$(fai_wanted "${1:-}")" || return 2
  [ -n "$want" ] || return 0
  id="${want%% *}"; [ "$want" = "$id" ] || SW_FIXED_REUSE=1
  if [ "$TITLE" != auto ] && [ "$TITLE" != "$id" ]; then
    echo "spawn-window: REFUSED ${TITLE}: the fixed id asked for is ${id} (SPAWN_ID_FIXED or the brief's Agent-Id line); nothing was spawned" >&2
    return 2
  fi
  # The vendor letter first (R7 W2): before tmux, the hub or a far box.
  if [ "$(spl_kind_of_agent_id "$id")" != "$KIND" ]; then
    echo "spawn-window: REFUSED ${id}: it is not a ${KIND} id (its letter is $(spl_kind_of_agent_id "$id")); nothing was spawned" >&2
    return 2
  fi
  TITLE="$id" SW_FIXED="$id"
  if sw_fixed_window_here "$id"; then
    box="$(spool_fleet_box)"
  else
    sw_load_map
    box="$(fai_live_box "$id" "${SW_MAP:-}")"
    if [ -z "$box" ] && [ -n "${LANE_FLEET:-$(_spool_fleet_conf LEASE_FLEET)}" ] && ! fai_map_ok "${SW_MAP:-}"; then
      echo "spawn-window: REFUSED ${id}: the fleet lane map did not come from the hub, so nothing proves ${id} is live on no other box; try again; nothing was spawned" >&2
      return 3
    fi
  fi
  if [ -n "$box" ]; then
    echo "spawn-window: REFUSED ${id}: it is live on ${box} (a fixed id runs once in the fleet: send to ${id}@${box%%,*}, or retire it there first); nothing was spawned" >&2
    return 3
  fi
  local note=""; [ "$SW_FIXED_REUSE" != 1 ] || note=" (reuse allowed)"
  echo "spawn-window: fixed id ${id}${note}: live on no box" >&2
}
# 0 claim it as usual; 1 reuse the spool dir it left here (no claim);
# 3 refused (one REFUSED line). Only for a fixed id, on the box that starts it.
sw_fixed_local() {
  local at
  at="$(fai_retired_recent "$SW_FIXED")"
  if [ -n "$at" ] && [ "$SW_FIXED_REUSE" != 1 ]; then
    echo "spawn-window: REFUSED ${SW_FIXED}: retired on $(spool_fleet_box) at ${at}, under ${SPAWN_ID_REUSE_DAYS:-7} days ago; to start it again say so: 'Agent-Id: ${SW_FIXED} reuse' in the brief, or SPAWN_ID_REUSE=1; nothing was spawned" >&2
    return 3
  fi
  [ -e "${SPOOL_ROOT}/${SW_FIXED}" ] || [ -L "${SPOOL_ROOT}/${SW_FIXED}" ] || return 0
  if [ "$SW_FIXED_REUSE" != 1 ]; then
    echo "spawn-window: REFUSED ${SW_FIXED}: a dead ${SW_FIXED} left its spool dir ${SPOOL_ROOT}/${SW_FIXED} on $(spool_fleet_box); to reuse it (its mail stays) say so: 'Agent-Id: ${SW_FIXED} reuse' in the brief, or SPAWN_ID_REUSE=1; nothing was spawned" >&2
    return 3
  fi
  return 1
}
# The hub claim (R7 N1): the lease row fixed-<id> by compare-and-set, so of
# two boxes starting it at once one wins (do_spl_fixed_id_claim). No fleet:
# one box, the local claim is the lock. A hub that cannot judge refuses.
# 0 claimed (or no fleet, or a dry run: a PLAN line, unless the seam
# SPAWN_FIXED_CLAIM_CMD stands in for the hub), 3 refused (one REFUSED line).
sw_fixed_claim() {
  local fleet out rc=0 line
  fleet="${LANE_FLEET:-$(_spool_fleet_conf LEASE_FLEET)}"
  [ -n "$fleet" ] || return 0
  if [ "${SPAWN_DRY_RUN:-0}" = 1 ] && [ -z "${SPAWN_FIXED_CLAIM_CMD:-}" ]; then
    printf 'PLAN %-10s %s\n' fixed "claim hub lease fixed-${SW_FIXED} for ${SW_FIXED}@$(spool_fleet_box)"
    return 0
  fi
  out="$(sw_desk_run do_spl_fixed_id_claim "${SPAWN_FIXED_CLAIM_CMD:-}" "FIXED_ID=$SW_FIXED" "FIXED_BOX=$(spool_fleet_box)" "LEASE_FLEET=$fleet")" || rc=$?
  line="$(grep -E '^fixed (ok|refused|unknown) ' <<<"$out" | tail -1)"
  case "$rc:$line" in
    0:"fixed ok "*) echo "spawn-window: fixed id ${SW_FIXED} claimed at the hub (${line#fixed ok "$SW_FIXED" })" >&2; return 0 ;;
    3:"fixed refused "*) echo "spawn-window: REFUSED ${SW_FIXED}: ${line#fixed refused "$SW_FIXED" } (hub claim fixed-${SW_FIXED}); nothing was spawned" >&2; return 3 ;;
  esac
  echo "spawn-window: REFUSED ${SW_FIXED}: the hub claim did not judge (exit ${rc}: $(tail -1 <<<"${line:-$out}" | cut -c1-200)), so nothing proves no other box starts it now; try again; nothing was spawned" >&2
  return 3
}
# The brief a far box gets for a fixed id (R7 W4): SPAWN_ID_FIXED and
# SPAWN_ID_REUSE are this box's env and do not cross spawn-remote.sh, so the
# id (and "reuse") ride in the brief's Agent-Id line, the one the far box's
# spawn-window reads. Prints the temp file; rc 2 with no brief to carry it.
sw_fixed_carry() {  # BRIEF
  local f r=""
  [ -n "${1:-}" ] && [ -r "$1" ] || {
    echo "spawn-window: REFUSED ${SW_FIXED}: a fixed id placed on another box needs a brief (its Agent-Id line carries the id there); nothing was spawned" >&2
    return 2
  }
  f="$(mktemp)" || return 2
  [ "$SW_FIXED_REUSE" != 1 ] || r=" reuse"
  { grep -v '^Agent-Id:' "$1"; printf 'Agent-Id: %s%s\n' "$SW_FIXED" "$r"; } > "$f"
  printf '%s' "$f"
}
# BOX PIN (header). The known box the hand pin of NAME names, or nothing.
sw_pin_of() (  # NAME; a subshell: the placer's functions stay out of this one
  [[ "$1" == *hand-* ]] || exit 0
  # shellcheck source=../../../run/spl-spawn-place.func.sh
  . "$HERE/../../../run/spl-spawn-place.func.sh" || { echo "spawn-window: REFUSED ${TITLE}: spl-spawn-place.func.sh does not load, so the box pin of $1 is not read; nothing was spawned" >&2; exit 2; }
  SPOOL_DESK_BOX="$(spool_fleet_box)" SPAWN_PLACE_ONLY_BOX="" spl_spawn_place_pin_r "$1"
  [ "$PIN_KNOWN" != 1 ] || printf '%s' "$REPLY"
)
sw_pin_judged() { [ "${SPAWN_REUSE_ID:-0}" != 1 ] && ! spl_is_role_seat "$TITLE"; }
sw_refuse_box() {  # WHY
  echo "spawn-window: HOLD ${SW_SLUG:-$TITLE}: refused, $1 (SPL-10181). Queue it; nothing was spawned." >&2
  return 10
}
# SPAWN_BOX from the pin when it is not set; 10 when it names another box.
sw_box_pin() {  # BRIEF
  local pin what="slug $SW_SLUG" want="${SPAWN_BOX:-}" file="${1##*/}"
  sw_pin_judged || return 0
  pin="$(sw_pin_of "$SW_SLUG")" || return
  if [ -n "$want" ]; then
    [ "$want" != local ] || want="$(spool_fleet_box)"
    [ -z "$pin" ] || [ "$pin" = "$want" ] || sw_refuse_box "its slug pins it to $pin, but SPAWN_BOX names $want"
    return
  fi
  [ -n "$pin" ] || { what="brief file $file"; pin="$(sw_pin_of "${file%.md}")" || return; }
  [ -n "$pin" ] || return 0
  SPAWN_BOX="$pin"
  echo "spawn-window: ${TITLE}: its ${what} pins it to ${pin}, as SPAWN_BOX=${pin} would (SPL-10181)" >&2
}
# 10 when BRIEF's "Box: <box> ONLY" line (the pattern spl_spawn_place_pin_stays
# reads) names another box than BOX, the one this lane would start on.
sw_box_only() {  # BOX BRIEF
  local line only
  sw_pin_judged && [ -n "${2:-}" ] && [ -r "$2" ] || return 0
  line="$(grep -m1 -oiE '^[-*_ ]*Box:[*_ ]*[a-z0-9][a-z0-9.-]*[*_ ]+only\b' "$2")" || return 0
  only="$(sed -E 's/^[-*_ ]*Box:[*_ ]*//I; s/[*_ ]+only$//I' <<<"$line")"
  [ "${only,,}" = "$1" ] || sw_refuse_box "its brief says \"Box: ${only,,} ONLY\", not on $1"
}
# RESUME-LANE (spec 150 3.4.1 step 4, row B16c, case C414b): a brief with a
# `Resume-Lane: <id>` line is the resume ask of a lane a priority 1 ask
# paused. Before any box is picked (its worktree and paused.json are on this
# box), do_spl_lane_resume restores <id> in its own worktree and session:
# its "<id> <pane>" line, exit 0, no new id. Its rc 3 (no paused.json here,
# the worktree gone, or the restore did not start it) falls through to a
# fresh lane on this brief, which takes the work from the wip ref (handover
# Mode B). Any other rc: REFUSED, exit 1, the ask goes back in line. A dry
# run prints the plan and spawns as before. SPAWN_RESUME_CMD replaces the
# action (tests).
sw_resume_lane() {  # BRIEF
  local id out rc=0
  [ -n "${1:-}" ] && [ -r "$1" ] || return 0
  id="$(sed -nE 's/^[*]*Resume-Lane[*]*: *([a-z]-[0-9]{3})\b.*/\1/p' "$1" | sed -n 1p)"
  [ -n "$id" ] || return 0
  if [ -n "${SPAWN_RESUME_CMD:-}" ]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    out="$(env RESUME_LANE="$id" RESUME_BRIEF="$1" DRY_RUN="${SPAWN_DRY_RUN:-0}" SPOOL_ROOT="$SPOOL_ROOT" $SPAWN_RESUME_CMD 2>&1)" || rc=$?
  else
    out="$(env RESUME_LANE="$id" RESUME_BRIEF="$1" DRY_RUN="${SPAWN_DRY_RUN:-0}" SPOOL_ROOT="$SPOOL_ROOT" \
      bash "${SPAWN_ORC_RUN:-$HERE/../../../../../run}" -a do_spl_lane_resume 2>&1 6>&- 7>&- 8>&- 9>&-)" || rc=$?
  fi
  if [ "${SPAWN_DRY_RUN:-0}" = 1 ]; then
    echo "PLAN resume      Resume-Lane: $id: $(grep -m1 '^resume-mode' <<<"$out" | cut -f3 | sed 's/^A$/restore in its worktree/; s/^B$/a fresh lane (Mode B)/')"
    return 0
  fi
  case "$rc" in
    0) grep -E "^$id %[0-9]+\$" <<<"$out" | tail -1
       echo "spawn-window: RESUMED $id in its worktree (Resume-Lane:, spec 150 3.4.1)" >&2
       exit 0 ;;
    3) echo "spawn-window: Resume-Lane: $id not restored here: a fresh lane on its brief (handover Mode B)" >&2 ;;
    *) echo "spawn-window: REFUSED Resume-Lane: $id: do_spl_lane_resume exit $rc: $(tail -1 <<<"$out")" >&2
       exit 1 ;;
  esac
}
sw_resume_lane "${4:-}"
SW_FIXED_CARRY=""
sw_box_pin "${4:-}" || exit $?
sw_fixed_resolve "${4:-}" || exit $?
sw_ws_load "${4:-}" || { echo "spawn-window: REFUSED ${TITLE}: spl-box-limits.func.sh does not load" >&2; exit 2; }
if sw_picks_box; then sw_ws_hub "${4:-}"; fi
TARGET="$(place_box)" || exit $?
sw_box_only "${TARGET:-$(spool_fleet_box)}" "${4:-}" || exit $?
sw_ws_check "${TARGET:-$(spool_fleet_box)}" "${4:-}" || exit $?
# codex: its own check below (CODEX OFF) names it, login included.
if [ -z "$TARGET" ] && [ "$KIND" != codex ] && sw_lacks_kind "$(spool_fleet_box)"; then
  sw_refuse_kind "$(spool_fleet_box)" "the lane would start here and this box has no ${KIND} CLI for the agent user"; exit 13
fi
if [ -n "$TARGET" ]; then
  echo "spawn-window: placing ${TITLE} on ${TARGET} (${SPAWN_BOX:+SPAWN_BOX}${SPAWN_BOX:-fewest busy agents, then most free memory}), not on $(spool_fleet_box)" >&2
  if [ -n "$SW_FIXED" ] && { [ -z "${4:-}" ] || [ ! -r "${4:-}" ]; }; then
    sw_fixed_carry "${4:-}" >/dev/null; exit 2
  fi
  if [ "${SPAWN_DRY_RUN:-0}" = 1 ] && [ -z "${SPAWN_REMOTE_CMD:-}" ]; then
    printf 'PLAN %-10s %s\n' place "$TARGET" remote "spawn-remote.sh --box $TARGET $KIND $TITLE ${*:3}"
    printf '%s@%s -\n' "$TITLE" "$TARGET"
    exit 0
  fi
  rargs=("${@:3}")
  if [ -n "$SW_FIXED" ]; then
    rargs[1]="$(sw_fixed_carry "${4:-}")" || exit 2
    SW_FIXED_CARRY="${rargs[1]}"
  fi
  sw_links "${4:-}" || exit $?
  sw_ask_claim || exit $?
  if [ -n "${SPAWN_REMOTE_CMD:-}" ]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    out="$($SPAWN_REMOTE_CMD --box "$TARGET" "$KIND" "$TITLE" "${rargs[@]}")"; rc=$?
  else
    out="$(bash "$HERE/spawn-remote.sh" --box "$TARGET" "$KIND" "$TITLE" "${rargs[@]}")"; rc=$?
  fi
  [ -z "$SW_FIXED_CARRY" ] || rm -f "$SW_FIXED_CARRY"
  line="$(printf '%s\n' "$out" | grep -E '^[A-Za-z][A-Za-z0-9-]*@[a-z0-9-]+ (%[0-9]+|-)$' | tail -1)"
  if [ "$rc" -eq 0 ] && [ -n "$line" ]; then printf '%s\n' "$line"; SW_JOURNAL_ID="${line%% *}"; SW_PLACED_AS="$SW_JOURNAL_ID"; exit 0; fi
  if [ "$rc" -eq 16 ]; then
    echo "spawn-window: REFUSED ${SW_SLUG:-$TITLE}: the spawn on ${TARGET} was refused there: another placer holds or already placed its ask (hub claim, SPL-7233); nothing was spawned" >&2
    exit 16
  fi
  if [ "$rc" -eq 10 ] && [ -n "${SPAWN_BOX:-}" ]; then
    echo "spawn-window: HOLD ${TITLE}: $(sed -n 's/^hold //p' <<<"$out" | tail -1)" >&2; exit 10
  fi
  [ -z "${SPAWN_BOX:-}" ] || { echo "spawn-window: the spawn on SPAWN_BOX=${TARGET} did not start (spawn-remote exit ${rc})" >&2; exit 8; }
  SW_REMOTE_BOX="$TARGET" SW_REMOTE_OUT="$out"
  sw_withdraw_remote "$TARGET" "$out"
  late="$(sw_late_reply "$TARGET" "$out")"
  if [ -n "$late" ]; then
    echo "spawn-window: the spawn on ${TARGET} answered after the wait (spawn-remote exit ${rc}): ${late%% *} runs it there: not starting it again here" >&2
    printf '%s\n' "$late"; SW_JOURNAL_ID="${late%% *}"; SW_PLACED_AS="$SW_JOURNAL_ID"; exit 0
  fi
  dup="$(sw_slug_live "${5:-}")"
  if [ -n "$dup" ]; then
    echo "spawn-window: the spawn on ${TARGET} did not answer in time (spawn-remote exit ${rc}), but ${dup} already runs slug ${5}: not starting it again here" >&2
    printf '%s -\n' "$dup"; SW_JOURNAL_ID="$dup"; SW_PLACED_AS="$dup"; exit 0
  fi
  ! sw_lacks_kind "$(spool_fleet_box)" || { sw_refuse_kind "$(spool_fleet_box)" "the spawn on ${TARGET} did not start (spawn-remote exit ${rc}) and this box has no ${KIND} CLI"; exit 13; }
  ! sw_cordoned "$(spool_fleet_box)" || { sw_hold_cordon "$(spool_fleet_box)" "the spawn on ${TARGET} did not start (spawn-remote exit ${rc})"; exit 10; }
  sw_box_only "$(spool_fleet_box)" "${4:-}" || exit $?
  # NEVER A WORKSPACE on the fallback too (SPL-8884 R7 W1): the check above
  # cleared TARGET, not this box, which the pick may have left out for it.
  sw_ws_check "$(spool_fleet_box)" "${4:-}" || exit $?
  if full="$(sw_here_full "$(spool_fleet_box)")"; then
    echo "spawn-window: HOLD ${TITLE}: the spawn on ${TARGET} did not start (spawn-remote exit ${rc}) and $(spool_fleet_box) takes none: ${full} (SPL-9730). Queue it; nothing was spawned." >&2
    exit 10
  fi
  echo "spawn-window: WARN the spawn on ${TARGET} did not start (spawn-remote exit ${rc}: 3 not sent, 4 refused, 5 no answer within ${SPAWN_REMOTE_WAIT:-300}s, 10 its weekly mark): starting here instead" >&2
fi
[ -n "$TARGET" ] || sw_weekly_check "$(spool_fleet_box)" || exit $?
# CODEX OFF (spec 161, owner HUM-10 msg 9c70e4f7): a codex lane starts here
# only when the agent user has the codex CLI and its login (spool_codex_ready);
# else one REFUSED line and exit 13, before any claim or window.
[ "$KIND" != codex ] || spool_codex_ready "${TITLE/#auto/a new codex lane}" || exit 13
# GIT REFUSED (SPL-7907): a WORKDIR in a checkout git refuses to read (e.g.
# dubious ownership) is refused here, before any claim or window: the launcher
# in the pane would fail on it with the window left open and no session, and
# the start check would pass that as a WARN (exit 0). Judged as the box user,
# who runs the launcher's git in the pane; a check that cannot run is a WARN.
# A dir closed to the box user is judged as the agent user (SPL-7926).
sw_git_refused() {
  local wd="$1" why rc=0 run=()
  [ "$(id -un)" = "$SPOOL_BOX_USER" ] || run=(sudo -n -u "$SPOOL_BOX_USER")
  # shellcheck disable=SC2016 # $1 and $2 expand in the inner shell
  why="$("${run[@]}" env SPOOL_AGENT_USER="$SPOOL_AGENT_USER" SPAWN_REUSE_ID="${SPAWN_REUSE_ID:-0}" \
    bash -c '. "$1/../lib/git-refused.inc.sh" && { spool_agent_dir "$2" >/dev/null || exit 0; spool_git_refused "$2"; }' _ "$HERE" "$wd" 2>&1)" || rc=$?
  case "$rc" in
    0) return 0 ;;
    3) echo "spawn-window: REFUSED ${TITLE/#auto/a new $KIND lane}: ${why}; nothing was claimed or spawned" >&2; return 18 ;;
  esac
  echo "spawn-window: WARN the git check of ${wd} as ${SPOOL_BOX_USER} did not judge (exit ${rc}: $(tail -1 <<<"$why" | cut -c1-200)): launching" >&2
  return 0
}
sw_git_refused "$3" || exit $?
if [ -f "${SPOOL_ROOT}/peer/seats" ]; then
  gate_dry=0; [ "${SPAWN_DRY_RUN:-0}" = 1 ] && gate_dry=1
  PEER_GATE_ROLE=spawn PEER_GATE_DRY="$gate_dry" SPOOL_ROOT="$SPOOL_ROOT" \
    bash "${SPAWN_ORC_RUN:-$HERE/../../../../../run}" -a do_spl_peer_gate >&2 ||
    { rc=$?; echo "spawn-window: refused by the peer gate (do_spl_peer_gate exit $rc: 3 fence lost, 4 fence unconfirmed, 5 spawn mutex held, 6 hub unreachable, 1 usage)" >&2; exit 7; }
fi

# The session first: an id is claimed only once there is a window to put it
# in, so a spawn that cannot start leaves no orphan claim behind.
spool_tmux_argv
sess="${SPOOL_SESSION:-}"
if [ -z "$sess" ]; then
  sess="$("${SPOOL_TM[@]}" list-sessions -F '#{session_attached} #{session_id}' 2>/dev/null | awk '$1 > 0 {print $2; exit}')"
  [ -n "$sess" ] || sess="$("${SPOOL_TM[@]}" list-sessions -F '#{session_id}' 2>/dev/null | head -1)"
fi
[ -n "$sess" ] || { echo "spawn-window: no tmux session on ${SPOOL_TMUX_SOCKET}" >&2; exit 5; }

# HUB DNS (header): 0 resolves or not judged, 14 this box cannot resolve it.
sw_hub_dns() {
  local env out rc=0 line
  [ "${SPAWN_DRY_RUN:-0}" != 1 ] && [ "${SPAWN_REUSE_ID:-0}" != 1 ] || return 0
  [ -n "${LANE_FLEET:-$(_spool_fleet_conf LEASE_FLEET)}" ] || return 0
  env="${LANE_ENV:-$(_spool_fleet_conf LEASE_ENV)}"
  if [ -n "${SPAWN_HUB_DNS_CMD:-}" ]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    out="$($SPAWN_HUB_DNS_CMD 2>&1)" || rc=$?
  else
    out="$(env ${env:+ENV="$env"} UPLINK_PROBE_CMD=dns UPLINK_DNS_TIMEOUT_S="${SPAWN_HUB_DNS_TIMEOUT_S:-5}" \
      timeout 60 bash "${SPAWN_ORC_RUN:-$HERE/../../../../../run}" -a do_spl_uplink_probe 2>&1)" || rc=$?
  fi
  line="$(grep -E '^uplink-dns (ok|FAIL|unknown)' <<<"$out" | tail -1)"
  case "$rc:$line" in
    0:"uplink-dns ok "*) return 0 ;;
    *:"uplink-dns FAIL "*)
      echo "spawn-window: REFUSED ${TITLE/#auto/a new $KIND lane} on $(spool_fleet_box): this box cannot resolve the hub API host (${line#uplink-dns FAIL }); nothing was claimed, re-pick another box or keep the row queued" >&2
      return 14 ;;
  esac
  echo "spawn-window: WARN the hub DNS check on $(spool_fleet_box) did not judge (exit ${rc}: $(tail -1 <<<"${line:-$out}" | cut -c1-200)): launching" >&2
  return 0
}
sw_hub_dns || exit $?
sw_links "${4:-}" || exit $?
sw_ask_claim || exit $?

DRY=0; [ "${SPAWN_DRY_RUN:-0}" = 1 ] && DRY=1
if [ "$TITLE" = auto ]; then
  if [ "$DRY" = 1 ]; then
    TITLE="$(bash "$HERE/next-agent-id.sh" --kind "$KIND" --no-reserve)" || exit $?
  else
    TITLE="$(bash "$HERE/next-agent-id.sh" --kind "$KIND")" || exit $?
    SW_CLAIMED=1
  fi
else
  spool_valid_id "$TITLE" || exit 2
  # A role seat respawned by its rotation keeps its id under another vendor
  # (ROTATE_ROLE_VENDOR, SPL-1605); every other kind/id mismatch is refused.
  [ "$(spl_kind_of_agent_id "$TITLE")" = "$KIND" ] ||
    { [ "${SPAWN_REUSE_ID:-0}" = 1 ] && spool_spawn_is_seat "$TITLE"; } ||
    { echo "spawn-window: ${TITLE} is not a ${KIND} id" >&2; exit 2; }
  fixed_rc=0; [ -z "$SW_FIXED" ] || sw_fixed_local || fixed_rc=$?
  [ "$fixed_rc" != 3 ] || exit 3
  [ -z "$SW_FIXED" ] || sw_fixed_claim || exit 3
  if [ "$fixed_rc" = 1 ]; then
    if [ "$DRY" = 1 ]; then
      printf 'PLAN %-10s %s\n' fixed "reuse ${SPOOL_ROOT}/${TITLE} (no claim; its mail stays)"
    else
      mkdir -p "${SPOOL_ROOT}/${TITLE}/inbox" "${SPOOL_ROOT}/${TITLE}/outbox" "${SPOOL_ROOT}/${TITLE}/archive"
      SW_FIXED_KEPT=1
      echo "spawn-window: fixed id ${TITLE}: reusing its spool dir ${SPOOL_ROOT}/${TITLE} (no claim)" >&2
    fi
  elif [ "${SPAWN_REUSE_ID:-0}" != 1 ]; then
    if [ "$DRY" = 1 ]; then
      [ ! -e "${SPOOL_ROOT}/${TITLE}" ] || { echo "spawn-window: ${TITLE} is taken (${SPOOL_ROOT}/${TITLE})" >&2; exit 3; }
    else
      bash "$HERE/next-agent-id.sh" --claim "$TITLE" >/dev/null || exit $?
      SW_CLAIMED=1
    fi
  fi
fi
shift 2

# LANE ISSUE (owner HUM-10, t1 5ea2e615 msg 346238a8; the rule:
# csi-spl-doc/doc/md/lane-issue-and-docs.md): a git lane with a brief starts
# only with an issue. do_spl_lane_issue links the key in SPAWN_ISSUE or the
# brief's `Issue: <KEY>` line (status wip, assignee the lane), or files one
# from the brief, and writes <spool root>/<id>/lifetime/issue, which
# spawn-core puts in the seed. It runs on the box that launches (the remote
# serve's spawn-window included), after the claim and before the window, so a
# refusal reaches the spawner: exit 12, the fresh claim released. A respawn
# (SPAWN_REUSE_ID=1) keeps the key it has. SPAWN_ISSUE_CREATE=0 refuses a
# brief with no key instead of filing one. Seam: SPAWN_ISSUE_CMD replaces the
# action (tests).
sw_issue() {  # WORKDIR BRIEF
  local wd="$1" brief="${2:-}" key hop=() where=() out rc=0
  [ -n "$brief" ] && [ "${SPAWN_REUSE_ID:-0}" != 1 ] || return 0
  git -C "$wd" remote get-url origin >/dev/null 2>&1 || return 0
  # shellcheck source=../lib/lane-issue.inc.sh
  . "$HERE/../lib/lane-issue.inc.sh"
  key="${SPAWN_ISSUE:-$(li_key_from_brief "$brief")}"
  if [ -z "$key" ] && [ "${SPAWN_ISSUE_CREATE:-1}" = 0 ]; then
    echo "spawn-window: REFUSED ${TITLE}: a lane without an issue key does not start. Put 'Issue: <KEY>' in the brief, pass SPAWN_ISSUE=<KEY>, or file one: cd csi-spl-orc && AGENT_ID=${TITLE} BRIEF=${brief} DRY_RUN=0 ./run -a do_spl_lane_issue" >&2
    return 12
  fi
  if [ "$DRY" = 1 ]; then
    printf 'PLAN %-10s %s\n' issue "${key:+link ${key} -> wip, assignee ${TITLE}}${key:-file one from ${brief} (wip, assignee ${TITLE})} -> ${SPOOL_ROOT}/${TITLE}/lifetime/issue"
    return 0
  fi
  # env, workspace, desk box: three words on purpose
  read -r -a where <<<"$(li_desk_where "$brief")"
  [ -n "${SPAWN_ISSUE_CMD:-}" ] || li_desk_hop hop "${where[@]}"
  if [ -z "${SPAWN_ISSUE_CMD:-}" ] && li_desk_elsewhere "${where[@]}"; then
    # The desk is on another box: that box files it (SPL-5093, spawn-remote.sh).
    out="$(bash "$HERE/spawn-remote.sh" --issue --box "${where[2]}" --id "$TITLE" --lane-box "$(spl_desk_box_default)" ${key:+--key "$key"} \
      ${SPAWN_LANE_TOPIC:+--topic "$SPAWN_LANE_TOPIC"} --wait "${SPAWN_ISSUE_REMOTE_WAIT:-150}" "$brief" 2>&1)" || rc=$?
  elif [ -n "${SPAWN_ISSUE_CMD:-}" ]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    out="$(AGENT_ID="$TITLE" BRIEF="$brief" LANE_ISSUE_KEY="$key" LANE_ISSUE_TOPIC="${SPAWN_LANE_TOPIC:-}" $SPAWN_ISSUE_CMD 2>&1)" || rc=$?
  else
    out="$(timeout "${SPAWN_ISSUE_TIMEOUT:-120}" "${hop[@]}" env SPOOL_ROOT="$SPOOL_ROOT" AGENT_ID="$TITLE" BRIEF="$brief" \
      LANE_ISSUE_KEY="$key" LANE_ISSUE_TOPIC="${SPAWN_LANE_TOPIC:-}" LANE_ISSUE_ASKED_BY="${LANE_ISSUE_ASKED_BY:-}" DRY_RUN=0 \
      bash "${SPAWN_ORC_RUN:-$HERE/../../../../../run}" -a do_spl_lane_issue 2>&1)" || rc=$?
  fi
  key="$(li_key_of_agent "$SPOOL_ROOT" "$TITLE")"
  if [ "$rc" -ne 0 ] || [ -z "$key" ]; then
    echo "spawn-window: REFUSED ${TITLE}: no issue placed (exit ${rc}): $(printf '%s' "$out" | grep -E 'FATAL|WARN' | grep -v 'failed at line' | tail -2 | tr '\n' ' ' | cut -c1-400). A lane without an issue key does not start; fix it, or put an existing 'Issue: <KEY>' in the brief and spawn again" >&2
    return 12
  fi
  echo "spawn-window: ${TITLE} carries issue ${key} (wip)" >&2
}
# A refused issue releases the id this call just claimed (empty spool dirs,
# and the notice strip's .pokes of a window that died in the start check).
sw_release_claim() {
  [ "$DRY" = 1 ] || [ "${SPAWN_REUSE_ID:-0}" = 1 ] || [ "$SW_FIXED_KEPT" = 1 ] && return 0
  rm -f "${SPOOL_ROOT}/${TITLE}/lifetime/issue" "${SPOOL_ROOT}/${TITLE}/lifetime/start.txt" 2>/dev/null
  rm -rf "${SPOOL_ROOT:?}/${TITLE:?}/.pokes" 2>/dev/null
  rmdir "${SPOOL_ROOT}/${TITLE}/inbox" "${SPOOL_ROOT}/${TITLE}/outbox" "${SPOOL_ROOT}/${TITLE}/archive" \
    "${SPOOL_ROOT}/${TITLE}/lifetime" 2>/dev/null || true
  sw_rmdir_id
}
# The emptied id dir. SPOOL_DIR_LAYOUT=qualified: <ID> is a link to <ID>@<box>
# and rmdir takes no link, so the dir goes first, then the link (SPL-9316).
sw_rmdir_id() {
  local d="${SPOOL_ROOT}/${TITLE}" real
  [ -L "$d" ] || { rmdir "$d" 2>/dev/null || true; return 0; }
  real="$(readlink "$d")"
  [[ "$real" == "${TITLE}@"* && "$real" != */* ]] || return 0
  rmdir "${SPOOL_ROOT}/${real}" 2>/dev/null && rm -f "$d" 2>/dev/null
  return 0
}
# The id dir of a refused start (SPL-9316), with what the start wrote in it:
# its logs and lifetime/. Only a dir this run claimed, no CLI ran in it, so
# nothing in it is an agent's; one with a message in it is kept. The launcher
# wrote as the box user: what this user may not remove is removed as that one.
# SW_RELEASED says what happened.
sw_release_start() {
  local d="${SPOOL_ROOT:?}/${TITLE:?}" m
  if [ "$SW_CLAIMED" != 1 ] || [ -n "$SW_FIXED" ]; then SW_RELEASED="KEPT ${d}: not claimed by this start, or its worktree or branch is kept"; return 0; fi
  m="$(find "$d/inbox" "$d/outbox" "$d/archive" -mindepth 1 -print -quit 2>/dev/null)"
  if [ -n "$m" ]; then SW_RELEASED="KEPT ${d}: it holds a message (${m#"$d"/})"; return 0; fi
  rm -rf "$d/lifetime" "$d/.pokes" "$d/lane.log" "$d/lane-unlinked.log" 2>/dev/null ||
    { [ "$(id -un)" != "$SPOOL_BOX_USER" ] &&
      sudo -n -u "$SPOOL_BOX_USER" rm -rf "$d/lifetime" "$d/.pokes" "$d/lane.log" "$d/lane-unlinked.log" 2>/dev/null; }
  sw_release_claim
  SW_RELEASED="the claim on ${TITLE} released"
  [ ! -e "$d" ] && [ ! -L "$d" ] || SW_RELEASED="KEPT ${d}: not empty ($(find "$d/" -mindepth 1 -printf '%P ' 2>/dev/null | cut -c1-120))"
}
sw_issue "$@" || { rc=$?; sw_release_claim; exit "$rc"; }

# DESK SEAT (SPL-8490): a lane the hub refused as its issue's assignee at the
# issue step (lifetime/issue-assignee-pending: its box's desk did not announce
# it) is seated now that its window is up, whatever started it: the queue
# placer, a hand spawn, or the far box's serve of a spawn-remote request.
# do_spl_lane_issue LANE_ISSUE_OP=seat runs as the desk user (the issue
# step's hop) and seats it on the pinned desk, which assigns the key; it never
# mints a desk key. Best effort: the spawn is never failed for it, and one
# line on stderr says what happened or why not, with the command to run.
# A dry run prints the PLAN line. Seam: SPAWN_SEAT_CMD replaces the action.
sw_seat() {  # WORKDIR BRIEF
  local brief="${2:-}" hop=() where=() out rc=0 p="${SPOOL_ROOT}/${TITLE}/lifetime/issue-assignee-pending"
  [ -n "$brief" ] && [ "${SPAWN_REUSE_ID:-0}" != 1 ] || return 0
  git -C "$1" remote get-url origin >/dev/null 2>&1 || return 0
  if [ "$DRY" = 1 ]; then
    printf 'PLAN %-10s %s\n' seat "a pending issue assignee: LANE_ISSUE_OP=seat AGENT_ID=${TITLE} ./run -a do_spl_lane_issue (the desk seat, then the assign)"
    return 0
  fi
  [ -s "$p" ] || return 0
  # shellcheck source=../lib/lane-issue.inc.sh
  declare -F li_desk_where >/dev/null || . "$HERE/../lib/lane-issue.inc.sh"
  read -r -a where <<<"$(li_desk_where "$brief")"
  if [ -n "${SPAWN_SEAT_CMD:-}" ]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    out="$(AGENT_ID="$TITLE" LANE_ISSUE_OP=seat SPOOL_ROOT="$SPOOL_ROOT" $SPAWN_SEAT_CMD 2>&1)" || rc=$?
  elif li_desk_elsewhere "${where[@]}"; then
    out="WARN ${TITLE} is not seated: the brief's desk is on ${where[2]}, not this box; that box's desk does not scan this box's lanes"; rc=0
  else
    li_desk_hop hop "${where[@]}"
    out="$(timeout "${SPAWN_SEAT_TIMEOUT:-150}" "${hop[@]}" env SPOOL_ROOT="$SPOOL_ROOT" AGENT_ID="$TITLE" LANE_ISSUE_OP=seat DRY_RUN=0 \
      bash "${SPAWN_ORC_RUN:-$HERE/../../../../../run}" -a do_spl_lane_issue 2>&1)" || rc=$?
  fi
  out="$(printf '%s\n' "$out" | grep -E '(^|[^A-Z])(OK|WARN|FATAL) ' | grep -v 'failed at line' | tail -1 | sed -E 's/^.*[^A-Z]((OK|WARN|FATAL) )/\1/' | cut -c1-400)"
  if [ "$rc" -ne 0 ]; then
    echo "spawn-window: WARN seat ${TITLE}: exit ${rc}: ${out:-no output}; its issue keeps its holder until: cd csi-spl-orc && AGENT_ID=${TITLE} LANE_ISSUE_OP=seat DRY_RUN=0 ./run -a do_spl_lane_issue" >&2
  else
    echo "spawn-window: seat ${TITLE}: ${out:-done}" >&2
  fi
  return 0
}

# OWNER ORDERS (spec 168 section 4, B2; owner HUM-10 poll 10af03a3 answer A):
# the owner's explicit orders on the brief's paths, from the ledger of each
# `Repo:` line (lib/owner-orders.inc.sh), are appended to the brief word for
# word, before the launcher copies it and writes the seed; the seed says they
# rank above the rest. A ledger that refuses (unreadable, malformed: any
# match exit but 0 and 3), or a brief the orders cannot be written into,
# refuses the spawn: exit 15, the claim released. A respawn keeps the brief
# it has; a brief that already carries the section gets nothing twice. A dry
# run changes no brief: it prints the PLAN line, and SPAWN_OWNER_ORDERS_PREVIEW
# =<file> receives the brief as the spawn would write it (tests). The count
# goes to the journal row (owner_orders=<n>).
# An agy lane that runs as a hosted workspace's own user (SPL-10387) gets no
# order: its brief is copied into that workspace's home. A brief that already
# carries the section is refused, on a respawn the recorded one, which is what
# is copied then; so is a start while the box's claims do not read.
SW_OWNER_ORDERS=0
# sw_ws_hosted BRIEF: 0 = such a lane, by the box's claim (the launcher starts
# it as that user or refuses it), 1 = any other, 2 = the claims do not read
sw_ws_hosted() (
  [ "$KIND" = agy ] || exit 1
  # shellcheck source=../lib/workspace-repo.inc.sh
  . "$HERE/../lib/workspace-repo.inc.sh" || exit 2
  # shellcheck source=../lib/ws-lane-user.inc.sh
  . "$HERE/../lib/ws-lane-user.inc.sh" || exit 2
  t="$(wr_tenant_of_brief "$1")" || exit 1
  _wlu_bases || exit 2
  while read -r w _ h; do
    # a start from the workspace's own spool root reads that root's ledger
    [ "$w" != "$t" ] || [ "$SPOOL_ROOT" = "$h/spool" ] || exit 0
  done < <(_wlu_hosted)
  exit 1
)
# sw_ws_orders_refusal BRIEF WS: 0 and the reason on stdout = refuse the start
sw_ws_orders_refusal() {
  local f="$1" rec="${SPOOL_ROOT}/${TITLE}/lifetime/brief.md"
  [ "$2" != 2 ] || { echo "the workspaces hosted on this box do not read (cnf env.box), so whether its brief goes into a workspace's home is unknown"; return 0; }
  { [ "${SPAWN_REUSE_ID:-0}" != 1 ] || [ ! -s "$rec" ]; } || f="$rec"
  [ "$2" = 0 ] && grep -qxF "$OO_HEADING" "$f" 2>/dev/null || return 1
  echo "${f} carries this box's owner orders, and this lane runs as a hosted workspace's own user: take the section 'Owner orders on these paths' out of it, then start the lane again"
}
sw_owner_orders() {  # WORKDIR BRIEF
  local brief="${2:-}" sec ws=0 why note=""
  [ -n "$brief" ] || return 0
  # shellcheck source=../lib/owner-orders.inc.sh
  . "$HERE/../lib/owner-orders.inc.sh"
  sw_ws_hosted "$brief" || ws=$?
  if why="$(sw_ws_orders_refusal "$brief" "$ws")"; then
    echo "spawn-window: REFUSED ${TITLE}: ${why}" >&2
    return 15
  fi
  [ "${SPAWN_REUSE_ID:-0}" != 1 ] || return 0
  sec="$(mktemp)" || return 15
  if [ "$ws" = 0 ]; then
    OO_COUNT=0 OO_ALREADY=0 note=" (this lane runs as a hosted workspace's own user: this box's owner orders stay out of its brief)"
  elif ! oo_section "$brief" "$sec"; then
    rm -f "$sec"
    echo "spawn-window: REFUSED ${TITLE}: the owner-order ledger refused (above); a lane does not start without the owner's orders on its paths. Fix the ledger: cd csi-spl-orc && ORDER_CMD=list ./run -a do_spl_owner_order" >&2
    return 15
  fi
  SW_OWNER_ORDERS="$OO_COUNT"
  if [ "$DRY" = 1 ]; then
    [ -z "${SPAWN_OWNER_ORDERS_PREVIEW:-}" ] || cat "$brief" "$sec" >"$SPAWN_OWNER_ORDERS_PREVIEW"
  elif [ "$OO_COUNT" -gt 0 ] && ! cat "$sec" >>"$brief"; then
    rm -f "$sec"
    echo "spawn-window: REFUSED ${TITLE}: ${OO_COUNT} owner order(s) cover this brief but ${brief} is not writable" >&2
    return 15
  fi
  rm -f "$sec"
  [ "$OO_ALREADY" != 1 ] || note=" (the brief already carries the section)"
  # A real spawn's stdout is "<ID> <PANE>" for its callers: the line goes to stderr.
  if [ "$DRY" = 1 ]; then printf 'PLAN %-10s %s\n' owner-orders "${OO_COUNT} copied -> ${brief}${note}"
  else printf 'PLAN %-10s %s\n' owner-orders "${OO_COUNT} copied -> ${brief}${note}" >&2; fi
}
sw_owner_orders "$@" || { rc=$?; sw_release_claim; exit "$rc"; }

# CATEGORY (spec 143 4.4, SPL-2790): the brief's "Kind:" (as the lane mix
# reads it) and line-start "Category: <path>" go to
# <spool root>/<id>/lifetime/category.json, {"work_kind", "category_path"}:
# the lane's own record of what its tokens are spent on. The placer records
# the same on the hub's request (do_spl_spawn_place). A brief with neither
# writes nothing; a failed write is one WARN line, never a failed spawn.
sw_category() {  # WORKDIR BRIEF
  local brief="${2:-}" kind="" cat="" f="${SPOOL_ROOT}/${TITLE}/lifetime/category.json"
  if [ -n "$brief" ] && [ -r "$brief" ]; then
    kind="$(grep -m1 -oE 'Kind:[*_ ]*[A-Za-z0-9_]+' "$brief" | sed -E 's/^Kind:[*_ ]*//' | tr '[:upper:]' '[:lower:]')"
    cat="$(grep -m1 -oE '^Category:[*_ ]*[a-z0-9_]+(/[a-z0-9_]+)*' "$brief" | sed -E 's/^Category:[*_ ]*//')"
  fi
  # A respawn (a rotation) starts from a seed with no "Kind:": the lane's kind
  # is the one its first spawn recorded. Read it, never rewrite the record.
  if [ -z "$kind" ] && [ "${SPAWN_REUSE_ID:-0}" = 1 ] && [ -z "${SPAWN_TASK_KIND:-}" ]; then
    # jq, as restore-core's _rs_model reads it: any JSON spacing, one value.
    kind="$(jq -r '.work_kind // empty' "$f" 2>/dev/null || true)"
    [[ "$kind" =~ ^[a-z0-9_]+$ ]] || return 0
    export SPAWN_TASK_KIND="$kind"
    [ "$DRY" != 1 ] || printf 'PLAN %-10s %s\n' category "work_kind ${kind} <- $f (respawn, record kept)"
    return 0
  fi
  [ -n "$kind$cat" ] || return 0
  # spec 184 7.1.2: the launcher's spool_agent_model reads the task kind here.
  [ -z "$kind" ] || export SPAWN_TASK_KIND="$kind"
  if [ "$DRY" = 1 ]; then
    printf 'PLAN %-10s %s\n' category "work_kind ${kind:-none}, category_path ${cat:-none} -> $f"
    return 0
  fi
  { mkdir -p "${f%/*}" && printf '{"work_kind":"%s","category_path":"%s"}\n' "$kind" "$cat" >"$f"; } 2>/dev/null ||
    echo "spawn-window: WARN ${TITLE}: ${f} not written (work_kind ${kind:-none}, category_path ${cat:-none})" >&2
}
sw_category "$@"

# spec 184 section 11 (SPL-7759; owner 5d24fb2f "this should not repeat",
# relayed by c-003 msg 662833b8; it replaces row L4, Q5 "fb", which started a
# refused model once more on the CLI default): a model the CLI refuses is a
# REFUSED START, never a start on the CLI default. On 2026-12-11 that default
# was the model the owner had chosen against (agy Hydrogen) and spent a week
# of quota in 16 minutes. Two ways the CLI refuses it:
#   - its live list (spool_agent_models, read as the agent user) does not
#     hold it: refused before a window exists (a vendor with no list, exit 4,
#     skips this; a full claude-* name passes on syntax alone, G8);
#   - the start check sees the CLI quit with the model on its line (the
#     "session ended" banner, rc 3, or the pane ended, rc 5): the window is
#     killed.
# Either way: the line of spool_model_refusal (the wanted id, the live list,
# what to do) on stderr and in the lane journal, <spool root>/<id>/lifetime/
# journal.log, one alert (spool_model_alert), the claim released, exit 17.
# A dry run prints the line and alerts no one.
# Test: tests/test-spawn-window-model-fallback.sh
# shellcheck source=../lib/model-guard.inc.sh
. "$HERE/../lib/model-guard.inc.sh"
# A killed window ends its seat's tree, and a start that left no window is
# ended and refused (NO WINDOW in the header, SPL-8341).
# shellcheck source=../lib/seat-tree.inc.sh
. "$HERE/../lib/seat-tree.inc.sh"
# shellcheck disable=SC2034  # seat-tree.inc.sh prints it
SEAT_TREE_TAG=spawn-window
sw_model_refuse() {  # LINE
  local j="${SPOOL_ROOT}/${TITLE}/lifetime/journal.log"
  echo "spawn-window: ${TITLE}: $1" >&2
  [ "$DRY" != 1 ] || exit 17
  { mkdir -p "${j%/*}" && printf '%s spawn-window %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" >>"$j"; } 2>/dev/null ||
    echo "spawn-window: WARN ${TITLE}: ${j} not written" >&2
  spool_model_alert "${TITLE}: $1" "$TITLE" "${SPAWN_LANE_TOPIC:-}"
  sw_release_claim
  exit 17
}
sw_model_live() {
  local m list
  m="$(spool_agent_model "$KIND" 2>/dev/null)" && [ -n "$m" ] || return 0
  # shellcheck source=../lib/agent-models.inc.sh
  . "$HERE/../lib/agent-models.inc.sh" 2>/dev/null || return 0
  list="$(spool_agent_models "$KIND" 2>/dev/null)" || {
    echo "spawn-window: WARN ${TITLE}: the ${KIND} live model list is unread: ${m} is not checked before the start" >&2; return 0; }
  grep -qxF -- "$m" <<<"$list" && return 0
  { [ "$KIND" = claude ] && [[ "$m" == claude-* ]]; } && return 0
  sw_model_refuse "$(spool_model_refusal "$KIND" "$m" "$list")"
}
# SPL-7771: the settings' cells, asked once here and exported: the live
# check below and the launcher (sw_pane_cmd passes SPAWN_MODEL_MAP) read them.
# Never for a lane of another workspace (its brief, its spool dir).
spool_agent_model_map_load "${2:-}" "${SPOOL_ROOT}/${TITLE}"
sw_model_live

# sw_model_quit RC WHY: the start check saw the CLI quit with a model this
# start recorded (lifetime/model.txt, written by the launcher at or after
# SW_START): the window is killed and the start refused (sw_model_refuse,
# exit 17). Returns 1 otherwise: nothing done.
sw_model_quit() {
  local rc="$1" why="$2" f="${SPOOL_ROOT}/${TITLE}/lifetime/model.txt" m t
  { [ "$rc" -eq 5 ] || { [ "$rc" -eq 3 ] && [ "$why" = "session ended" ]; }; } || return 1
  m="$(head -n1 "$f" 2>/dev/null)"; t="$(stat -c %Y "$f" 2>/dev/null || echo 0)"
  [ -n "$m" ] && [ "$m" != cli-default ] && [ "$t" -ge "$SW_START" ] || return 1
  seat_kill_window "$TITLE" "$pane"
  sw_model_refuse "${KIND} model refused: wanted ${m}, the CLI quit at start with it on its line. The start is refused, not run on the CLI default (owner 5d24fb2f, SPL-7759). Fix: set cnf env.box.agent_model to a model the ${KIND} CLI takes."
}

if [ "$DRY" = 1 ]; then
  printf 'PLAN %-10s %s\n' claim "${TITLE} -> ${SPOOL_ROOT}/${TITLE}" \
    window "new-window -d -t ${sess}: -n $(spool_decorate "$TITLE") (socket ${SPOOL_TMUX_SOCKET})"
  sw_seat "$@"
  bash "$LAUNCHER" "$TITLE" "$@" || exit $?
  printf '%s -\n' "$TITLE"
  exit 0
fi

# Size the session first: a detached window otherwise gets 80x24 for good.
"${SPOOL_TM[@]}" set-option -t "$sess" default-size "$(spool_tmux_default_size)" 2>/dev/null || true

# The launcher runs as the box user inside the pane and hops to the agent user
# itself. The SPOOL_* settings this caller resolved travel with it, because the
# tmux server does not inherit this process's environment. SPAWN_REUSE_ID
# too: the launcher re-checks the kind/id pair and keeps a respawn's brief
# (a role seat under ROTATE_ROLE_VENDOR failed live without it, SPL-1605).
# The allowlist's for line stays at column 0: lane-rotate.tst.sh case 15 reads it.
sw_pane_cmd() {  # ARGS... -> cmd
  local v envs=()
for v in SPOOL_ROOT SPOOL_BOX_USER SPOOL_DESK_USER SPOOL_AGENT_USER SPOOL_RUN_AS_AGENT SPOOL_TMUX_SOCKET \
         SPOOL_BOX_TAG SPOOL_ORCHESTRATOR_ID SPOOL_BIN CLAUDE_BIN SPAWN_CLAUDE_CONFIG_DIR SPAWN_CLAUDE_EXTRA_FLAGS GROK_BIN AGY_BIN QWEN_BIN MISTRAL_BIN CODEX_BIN SPOOL_MISTRAL_MAX_PRICE SPAWN_GIT_IDENTITY \
         SPAWN_TASK_KIND SPAWN_MODEL SPAWN_MODEL_MAP SPOOL_AGENT_MODEL_CNF SPAWN_REUSE_ID SPAWN_REQUESTER SPAWN_LANE_SCOPE SPAWN_LANE_FILES SPAWN_LANE_TOPIC SPAWN_ISSUE SPAWN_LANE_PUT_WAIT SPAWN_KEEP_START SPAWN_PROMPT_HEAD_FILE SPAWN_START_FILE LANE_FLEET LANE_ENV LANE_TENANT LANE_DESK_BOX; do
    [ -n "${!v:-}" ] && envs+=("$v=${!v}")
done
  printf -v cmd '%q ' env "${envs[@]}" bash "$LAUNCHER" "$TITLE" "$@"
}
# SPL-8103: the launcher's start line (spawn-core.inc.sh _sp_start_mark):
# "launched" before it execs the CLI, or "refused: <why>" from _sp_fail.
SPAWN_START_FILE="${SPOOL_ROOT}/${TITLE}/lifetime/start.txt"
rm -f "$SPAWN_START_FILE" 2>/dev/null || true
export SPAWN_START_FILE
# LANE LINKS (header): the launcher waits for its lane row and refuses without it
if sw_links_on; then export SPAWN_LANE_PUT_WAIT=1; else unset SPAWN_LANE_PUT_WAIT; fi
# a fixed id's refused start removes nothing (SPL-9316)
if [ -n "$SW_FIXED" ]; then export SPAWN_KEEP_START=1; else unset SPAWN_KEEP_START; fi
sw_pane_cmd "$@"

# The pane id is the first line that IS one: an after-new-window hook that
# prints shares new-window -P's output.
out="$("${SPOOL_TM[@]}" new-window -d -t "${sess}:" -n "$(spool_decorate "$TITLE")" -P -F '#{pane_id}' "$cmd")"; rc=$?
pane="$(printf '%s\n' "$out" | grep -m1 -xE '%[0-9]+')"
# A failed new-window made no window (the server died, SPL-2353): its claim
# goes, as for a refused issue. A window that printed no pane keeps its id.
if [ -z "$pane" ]; then
  [ "$rc" -eq 0 ] || { sw_release_claim; out="${out:-<nothing>}; the claim on ${TITLE} is released"; }
  echo "spawn-window: new-window (rc=$rc) printed no pane id: ${out:-<nothing>}" >&2; exit 4
fi
# A pane gone right after new-window (the server died, SPL-2408) never ran its
# launcher to the seed: a failed spawn, its claim released like the above.
# tmux's exit code says it (no server, no such pane), not its output.
if ! "${SPOOL_TM[@]}" display-message -p -t "$pane" '#{pane_id}' >/dev/null 2>&1; then
  seat_window_or_end "$TITLE" "$pane" "$SW_START" || true
  sw_release_claim
  echo "spawn-window: the pane ${pane} of ${TITLE} is gone before its seed (tmux server died?); the claim on ${TITLE} is released" >&2; exit 4
fi

# The notice strip is split NOW, before the CLI has painted anything, so the
# TUI starts at the size it will keep and never takes a mid-session resize.
#
# This is the fix for the distortion reported by the owner (2026-09-22): a
# HEIGHT split (-v) of a pane that has already painted its UI destroys the
# top rows and moves everything under them, corrupting the screen. A WIDTH
# split (-h) leaves every row where it is, so the CLI's row anchor survives.
# Measured by spool-strip-resize-proof.sh on tmux 3.5a.
#
# Splitting BEFORE the CLI paints costs nothing: the pane has drawn nothing yet,
# and there is no later resize to survive. A CLI already running when its strip
# arrives takes exactly one width change, once, and it is still not free: a WIDTH
# split clips every transcript line at the new width, permanently, because no
# process holds a copy to repaint.
#
# Never fatal: a window with no strip is still a window, the notifier will
# split one on the first message, and a spawn that failed for this would be a
# far worse outcome than a missing strip.
#
# The agy CLI paints on the NORMAL screen (alternate_on 0), so without a mark
# the notifier would read its pane as a bare shell: no strip, and every notice
# written into the tty over agy's UI. The launcher knows what it started, so
# it says so on the pane (@spool_strip, lib/spool-poke-queue.inc.sh).
if [ "$KIND" = agy ]; then
  "${SPOOL_TM[@]}" set-option -p -t "$pane" @spool_strip 1 2>/dev/null || true
fi
if [ "${SPOOL_SHOW_PANE:-auto}" != 0 ]; then
  # shellcheck source=../lib/spool-notify.inc.sh
  if . "$HERE/../lib/spool-notify.inc.sh" 2>/dev/null &&
     . "$HERE/../lib/spool-poke-queue.inc.sh" 2>/dev/null; then
    spool_show_notice_pane "$TITLE" "$pane" >/dev/null 2>&1 || true
  fi
fi

sw_gone() { [ "$("${SPOOL_TM[@]}" display-message -p -t "$1" '#{pane_dead}' 2>/dev/null || echo 1)" = 1 ]; }
# SPL-8103: the launcher's refusal (_sp_fail), written at or after SW_START;
# prints its why, returns 1 when there is none. The pane outlives it on a
# shell for a human, so no pane_dead and no exit code would ever say so.
sw_start_refused() {
  local f="$SPAWN_START_FILE" l
  [ "$(stat -c %Y "$f" 2>/dev/null || echo 0)" -ge "$SW_START" ] || return 1
  l="$(head -n1 "$f" 2>/dev/null)"
  [[ "$l" == "refused: "* ]] || return 1
  printf '%s\n' "${l#refused: }"
}
# A refused start exits 19 with no "<ID> <PANE>" line. A spawn request
# (SPAWN_ASK_ID) has its window killed, so the placer puts the ask back in
# line with the why in its log, instead of closing it as placed. A hand spawn
# keeps its window, the ERROR on it, for a human. Both release the id
# (sw_release_start); the launcher's why names its worktree and branch.
sw_start_refuse() {
  local why tail
  why="$(sw_start_refused)" || return 0
  # a kept worktree keeps its id: the next lane of that id would take it over
  case "$why" in *"; KEPT "*) SW_CLAIMED=0 ;; esac
  if [ -n "${SPAWN_ASK_ID:-}" ]; then
    seat_kill_window "$TITLE" "$pane"
    sw_release_start
    tail="its window is stopped, ${SW_RELEASED}; ask ${SPAWN_ASK_ID:0:8} goes back in line (SPL-8103)"
  else
    sw_release_start
    tail="its window is kept for a human, ${SW_RELEASED} (SPL-8103)"
  fi
  echo "spawn-window: REFUSED ${TITLE} ${pane}: the launcher refused the start: ${why}; ${tail}" >&2
  exit 19
}
# A launcher with no input-box check (every kind but claude and codex) is
# watched for its start line, up to SPAWN_START_CHECK_WAIT, for a spawn
# request only: the placer reads this exit code. Its pane ending stops the
# wait; no line in time is no refusal, as before.
sw_start_wait() {  # PANE WAIT
  local end=$(( $(date -u +%s) + $2 ))
  until [ -s "$SPAWN_START_FILE" ] && [ "$(stat -c %Y "$SPAWN_START_FILE" 2>/dev/null || echo 0)" -ge "$SW_START" ]; do
    sw_gone "$1" && return 0
    [ "$(date -u +%s)" -lt "$end" ] || return 0
    sleep "${START_CHECK_POLL:-1}"
  done
}

# "<ID> <PANE>" goes out only once the start check has not failed the spawn:
# the od pool, the claude handover and the peer restart grep it without
# reading the exit code, so a pane that ended must never print it (SPL-2627).
rc=0
# the put's own time (spool lane's tries) is not the CLI's start time
[ "${SPAWN_LANE_PUT_WAIT:-0}" != 1 ] || [ "${SPAWN_START_CHECK:-1}" = 0 ] || sw_start_wait "$pane" "${SPAWN_LANE_ROW_WAIT:-240}"
if { [ "$KIND" = claude ] || [ "$KIND" = codex ]; } && [ "${SPAWN_START_CHECK:-1}" != 0 ]; then
  # codex 0.166.0 idle (o-629, 2026-11-11, n=1): "› Ask Codex to do anything"
  # over "? for shortcuts"; its trust dialog is named before this is read.
  # shellcheck disable=SC2034  # read by spool_start_check
  [ "$KIND" = codex ] && START_CHECK_READY_RE='^› |\? for shortcuts'
  # shellcheck source=../lib/start-check.inc.sh
  . "$HERE/../lib/start-check.inc.sh"
  sw_capture() { "${SPOOL_TM[@]}" capture-pane -p -e -t "$1" 2>/dev/null; }
  # a refused launcher ends the check at once, as a gone pane does (SPL-8103)
  sw_gone_or_refused() { sw_start_refused >/dev/null || sw_gone "$1"; }
  why="$(spool_start_check "$pane" "${SPAWN_START_CHECK_WAIT:-45}" sw_capture sw_gone_or_refused)"; rc=$?
  sw_start_refuse
  # spec 184 section 11: the CLI quit with a model on its line -> refused.
  sw_model_quit "$rc" "$why"
  # The pane ended or tmux went away: no session will ever ack, a failed
  # spawn like the pane gone before its seed. Its dead window goes with the
  # claim; a server that is gone took it already.
  if [ "$rc" -eq 5 ]; then
    seat_kill_window "$TITLE" "$pane"
    seat_window_or_end "$TITLE" "$pane" "$SW_START" || true
    sw_release_claim
    echo "spawn-window: ${TITLE} ${pane}: ${why} (start check); the claim on ${TITLE} is released" >&2
    exit 4
  fi
elif [ -n "${SPAWN_ASK_ID:-}" ] && [ "${SPAWN_START_CHECK:-1}" != 0 ]; then
  sw_start_wait "$pane" "${SPAWN_START_CHECK_WAIT:-45}"
fi
sw_start_refuse

# A START FAIL of a spawn request (SPAWN_ASK_ID) puts the ask back in line
# (sw_ask_release, or the placer's re-queue): its session is stopped here, by
# the pane id this run holds, before the re-place. Left alive, it came up once
# the dialog's cause was fixed and ran the brief beside the re-placed lane
# (SPL-7510, 2026-12-08: four lanes ran one brief after a login outage). The
# claim is released like a pane gone before its seed; no "<ID> <PANE>" line.
if [ "$rc" -eq 3 ] && [ -n "${SPAWN_ASK_ID:-}" ]; then
  seat_kill_window "$TITLE" "$pane"
  sw_release_claim
  echo "spawn-window: START FAIL ${TITLE} ${pane}: the session is stopped on a '${why}' dialog; nothing was answered: fix its cause$(spool_start_hint "$why"); its window is stopped so ask ${SPAWN_ASK_ID:0:8} is placed once (SPL-7510)" >&2
  exit 11
fi

# NO WINDOW (SPL-8341): tmux must still show the pane, whatever the kind and
# whatever the start check read; else what the start left running is ended.
if ! seat_window_or_end "$TITLE" "$pane" "$SW_START"; then
  sw_release_claim
  echo "spawn-window: REFUSED ${TITLE}: no tmux window after the start; the claim on ${TITLE} is released" >&2
  exit 4
fi

printf '%s %s\n' "$TITLE" "$pane"
SW_PLACED_AS="$TITLE"

# spec 184 section 11 (SPL-7759): the first model call must run the model this
# start recorded; model-call-watch.sh stops the seat at the first one that
# does not (agy and claude: the CLIs whose session log it reads). Detached: it
# outlives this run. SPAWN_MODEL_WATCH=0 skips it.
case "$KIND" in
  agy|claude) [ "${SPAWN_MODEL_WATCH:-1}" = 0 ] || { mkdir -p "${SPOOL_ROOT}/${TITLE}/lifetime" 2>/dev/null
    MODEL_WATCH_SINCE="$SW_START" setsid -f bash "$HERE/model-call-watch.sh" "$TITLE" "$KIND" - "$pane" "${SPAWN_LANE_TOPIC:-}" \
      </dev/null >>"${SPOOL_ROOT}/${TITLE}/lifetime/model-watch.log" 2>&1 || true; } ;;
esac

case "$rc" in
  0) ;;
  3) echo "spawn-window: START FAIL ${TITLE} ${pane}: the session is stopped on a '${why}' dialog; nothing was answered: fix its cause$(spool_start_hint "$why"), then the window" >&2
     exit 11 ;;
  *) echo "spawn-window: WARN ${TITLE} ${pane}: ${why} (start check)" >&2 ;;
esac

# The desk seat last: after the model watch (it must see the first model
# call) and never for a start that failed on a dialog (exit 11 above).
sw_seat "$@"