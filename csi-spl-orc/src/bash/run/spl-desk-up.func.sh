#!/bin/bash
#------------------------------------------------------------------------------
# @description Seat an agent that ALREADY runs in a terminal pane on this
# @description machine at a cloud tenant, so a signed-in human can DM it from
# @description the WUI and the message lands in that pane. The "desk" is the
# @description box the pane's agent answers from:
# @description   1. the desk box (DESK_BOX) gets its own SPOOL_ROOT + key under
# @description      the state dir; the FIRST run mints the key and pins it with
# @description      the tenant root key (`spool hub-pin`, POST /v1/pins: the
# @description      documented pin path); later runs reuse key and pin
# @description   2. the desk agent (DESK_AGENT) gets its inbox/outbox/archive
# @description   3. a `spool hub-run` sidecar for that root, carrying
# @description      SPOOL_NOTIFY_CMD (specs/028): every message the hub
# @description      dispatches to DESK_AGENT is written into its inbox AND
# @description      typed into the pane whose window name carries the id, under
# @description      the safe-poke rules (never over unsent text). It also
# @description      carries SPL_VAR_APP_DIR and SPL_WT_ROOT as spl_run_paths
# @description      resolves them (SPL-6880): box-stats' fresh du dir and
# @description      box_df's agent roots are read from its env
# @description   4. the wait for the hub roster to announce DESK_AGENT under
# @description      DESK_BOX - which is also what makes the agent show ONLINE
# @description      in the WUI roster and on its DM page
# @description   5. a lane whose brief says `Channel: <tenant> #<channel>` for
# @description      this tenant joins that channel on DESK_BOX (SPL-9183): the
# @description      hub hands a channel post only to its subscribed agents;
# @description      a private channel and one pinned to other boxes are skipped
# @description Prints one JSON line (box, agent, hub, pin, sidecar pid, the DM
# @description URL a human opens, and the exact `do_spl_desk_reply` line the
# @description agent answers with) and nothing secret: the root key is copied
# @description into a 0600 scratch file and removed.
# @description The sidecar is a plain background process: it dies with the box.
# @description Stop it with do_spl_desk_down; re-run this action to restart it.
# @description Adding a seat never restarts a live sidecar (SPL-3713): hub-run
# @description picks the new inbox up on its own rescan. Only a re-seat
# @description restarts a sidecar whose spool binary was rebuilt, and any
# @description call restarts one whose DESK_BOX_POKE differs (read at exec).
# @description On a box enrolled into one workspace (do_spl_box_workspace_setup,
# @description spec 108 3.5) any other TENANT_ID is refused, the action runs as
# @description that workspace's OS user, and its state dir is the workspace's.
# @description Dry run unless DRY_RUN=0.
# @param ENV (required) - dev or prd, or self for a self-hosted hub (SPOOL_HUB_URL,
# @param   no cnf: do_spl_desk_cnf)
# @param TENANT_ID (required) - the tenant slug the agent is seated in
# @param DESK_AGENT (required) - the agent id of the pane (spl_is_agent_id)
# @param ROOT_KEY_JSON - needed on the FIRST run of a desk (the 0600 JSON
# @param   do_spl_tenant_create wrote, field root_private_key); later runs reuse
# @param   the pin and need no key. `-` reads it from stdin (spec 069 8.3: a
# @param   desk user hands over a root key it cannot read; copied to a 0600
# @param   scratch file, removed after the pin). Or, instead of it, SPOOL_JOIN_TOKEN: a
# @param   workspace admin's join token (spec 073 / 108, do_spl_desk_pin join
# @param   mode); it is used once and unset before the sidecar starts
# @param DESK_PIN_MODE (optional) - root (default): the first run pins with
# @param   ROOT_KEY_JSON or SPOOL_JOIN_TOKEN as above. fleet (spec 158 4.3.2): no
# @param   root key and no token; the desk's own key is enrolled with `spool
# @param   fleet-enrol`, signed by the operator workspace's pinned desk of the same
# @param   box id (DESK_FLEET_OP_TENANT names it). do_spl_desk_fleet_seat sets both
# @param DESK_BOX (optional) - default box-desk. The box this machine's panes answer from
# @param DESK_NOTIFY_CMD (optional) - the terminal-leg renderer (specs/028),
# @param   default <org>-<app>-orc/src/bash/features/spawn-agents/scripts/spool-notify.sh.
# @param   `off` seats the agent with NO terminal leg (inbox only)
# @param DESK_POKE (optional) - 1 (default) types the poke line into THIS
# @param   AGENT's prompt under the safe-poke rules; 0 leaves that one prompt
# @param   alone and shows the message only. Use 0 where a person watches the
# @param   pane and the prompt is theirs: an agent with 0 is told nothing it can
# @param   act on. PER AGENT since 2026-09-22 - it writes the marker file
# @param   <spool root>/<agent>/.no-poke, because one sidecar serves the whole
# @param   box and muting it muted every seat. REFUSED for an orchestrator or
# @param   dispatcher seat (spl_desk_od_ids): those are never muted
# @param DESK_BOX_POKE (optional) - 1 (default) or 0 for the WHOLE box: the
# @param   sidecar's SPOOL_POKE. 0 silences every agent on this box, which is
# @param   almost never what you want - mute the one seat with DESK_POKE=0.
# @param   A live sidecar carrying a different value is RESTARTED, because that
# @param   flag is only read at exec
# @param DESK_SIDECAR (optional) - own (default): start the sidecar here.
# @param   service: the box's own service connects each pinned desk (hub-ws.sh of
# @param   csi-spl-iac/cnf/box-os): start none, wait for its hub-run (spec 158 10.7)
# @param DESK_SERVICE_WAIT_SECS (optional) - default 60: that wait, per seat
# @param DESK_WAIT_SECS (optional) - roster wait, default 30 (hub-run rescans every 10s)
# @param DESK_WUI_URL (optional) - the WUI origin for the printed DM URL,
# @param   default https://<env.dns.fqdn> (ENV=self: the hub URL, the compose stack's one origin)
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=dev TENANT_ID=t1 DESK_AGENT=CLE-00 ROOT_KEY_JSON=<root key file> DRY_RUN=0 ./run -a do_spl_desk_up
#------------------------------------------------------------------------------
do_spl_desk_up() {
  do_require_bin python3 yq flock || return 1
  spl_box_env_apply || return 1
  spl_box_ws_guard "${TENANT_ID:-}" || return 1
  spl_desk_once do_spl_desk_cnf || return 1
  local dry=1
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  local tenant="${TENANT_ID:-}" box="${DESK_BOX:-$(spl_desk_box_default)}" agent="${DESK_AGENT:-}"
  local rkj="${ROOT_KEY_JSON:-}" wait="${DESK_WAIT_SECS:-30}"
  spl_desk_validate "$tenant" "$box" "$agent" || return 1
  [[ "$wait" =~ ^[0-9]+$ ]] || { do_log "FATAL DESK_WAIT_SECS must be a whole number, got: '$wait'"; return 1; }

  local hub="$SPL_HUB_URL" d
  d="$(spl_desk_dir "$tenant" "$box")" || [[ $? -eq 1 ]] || return 1
  spl_desk_moved_refuse "$tenant" "$box" do_spl_desk_up && return 1
  local notify="${DESK_NOTIFY_CMD-$APP_PATH/$SPL_ORG_APP-orc/src/bash/features/spawn-agents/scripts/spool-notify.sh}"
  [[ "$notify" == off || -x "$notify" ]] || { do_log "FATAL DESK_NOTIFY_CMD '$notify' is not executable (use 'off' for no terminal leg)"; return 1; }
  local poke="${DESK_POKE:-1}" boxpoke="${DESK_BOX_POKE:-1}"
  [[ "$poke" == 0 || "$poke" == 1 ]] || { do_log "FATAL DESK_POKE must be 0 or 1, got: '$poke'"; return 1; }
  [[ "$boxpoke" == 0 || "$boxpoke" == 1 ]] || { do_log "FATAL DESK_BOX_POKE must be 0 or 1, got: '$boxpoke'"; return 1; }
  if [[ "$poke" == 0 ]] && spl_desk_is_od "$agent"; then
    do_log "FATAL $agent is an orchestrator or dispatcher seat in lease.conf: such a seat is never muted, so DESK_POKE=0 is refused (prd 2026-10-11: a hand mute kept six ws-b posts from every dispatcher prompt)"
    return 1
  fi

  local wui="${DESK_WUI_URL:-$SPL_WUI_URL}"
  if (( dry )); then
    do_log "INFO DRY_RUN would: keygen + $(spl_desk_pin_how) $box under $tenant at $hub (first run only; state $d)"
    do_log "INFO DRY_RUN would: seat $agent on $box and $([[ "${DESK_SIDECAR:-own}" == own ]] && echo start || echo "wait for the box service's connection, not start") a spool hub-run sidecar with SPOOL_NOTIFY_CMD=$notify"
    do_log "INFO DRY_RUN would: print the DM URL $wui/dm/$agent@$box and the reply line"
    do_log "OK DRY_RUN nothing was touched. Re-run with DRY_RUN=0 to seat $agent."
    return 0
  fi
  spl_desk_up_caller_ok "$agent" || return 1
  do_require_bin curl setsid || return 1
  spl_desk_once spl_host_spool || return 1
  # spec 147 5.2: a vendor at its workspace cap is refused before any dir or
  # process (spl-agent-caps.func.sh); the hub's SetRoster gate is the authority.
  spl_desk_cap_check "$d" "$box" "$tenant" "$hub" "$agent" || return 1
  local seat_new=0
  spl_desk_seat_real "$d/spool" "$agent" || seat_new=$?; (( seat_new < 2 )) || return 1
  mkdir -p "$d/spool/$agent/inbox" "$d/spool/$agent/outbox" "$d/spool/$agent/archive" "$d/spool/.hub" "$d/keys" ||
    { do_log "FATAL cannot create the desk state under $d"; return 1; }
  chmod go-rwx "$d/spool/$agent" "$d/spool/$agent"/{inbox,outbox,archive} && spl_desk_once chmod -R go-rwx "$d" || return 1

  local pub rkj_tmp="" prc=0
  if [[ "$rkj" == - && ! -s "$d/pinned" ]]; then rkj_tmp="$(spl_desk_key_stdin)" || return 1; rkj="$rkj_tmp"; fi
  pub="$(spl_desk_pin "$d" "$box" "$tenant" "$hub" "$rkj")" || prc=$?
  [[ -n "$rkj_tmp" ]] && rm -f "$rkj_tmp"
  (( prc == 0 )) || return "$prc"
  unset SPOOL_JOIN_TOKEN
  spl_desk_mute "$d" "$agent" "$poke"
  spl_desk_purge_pokes "$d" "$agent" "$poke"
  spl_desk_connect "$d" "$box" "$tenant" "$hub" "$notify" "$boxpoke" "$seat_new" || return 1
  local pid="$SPL_DESK_PID" announced=0
  spl_desk_wait_roster "$d" "$box" "$agent" "$wait" && announced=1
  local notice_pane
  notice_pane="$(spl_desk_show_pane "$d" "$agent" "$notify")"
  [[ -n "$notice_pane" ]] && do_log "INFO the notice pane of $agent is $notice_pane (its window's own split; blue, newest first)"

  local reply="ENV=$ENV TENANT_ID=$tenant DESK_AGENT=$agent${DESK_BOX:+ DESK_BOX=$box} DRY_RUN=0 DESK_BODY='<your answer>' ./run -a do_spl_desk_reply"
  python3 - "$ENV" "$tenant" "$hub" "$box" "$agent" "$pub" "$d" "$pid" "$announced" "$notify" "$wui/dm/$agent@$box" "$reply" "${notice_pane:-}" <<'EOF_PY'
import json, sys
env, tenant, hub, box, agent, pub, state, pid, announced, notify, dm_url, reply, notice = sys.argv[1:]
print(json.dumps({"env": env, "tenant": tenant, "hub": hub, "box": box, "agent": agent,
                  "box_pubkey": pub, "state_dir": state, "sidecar_pid": int(pid),
                  "roster_announced": announced == "1", "notify_cmd": notify,
                  "notice_pane": notice or None,
                  "dm_url": dm_url, "reply_cmd": reply}, sort_keys=True))
EOF_PY
  (( announced )) || {
    do_log "FAIL $agent is not announced on $box within ${wait}s: see $d/spool/.hub/hub-run.log"; return 1; }
  spl_desk_up_seated "$tenant" "$box" "$agent" "$wui" "$d"
  do_log "OK the terminal leg is $notify (prompt poke for $agent: $poke, box-wide: $boxpoke); the agent answers with: $reply"
}

# spl_desk_connect <args of spl_desk_sidecar>: the desk's one connection. With
# DESK_SIDECAR=service the box's service owns it: wait for its hub-run (the same
# pid file) and never start, restart or stop one, so no second connection and no
# sign-in relay. Not up in time is rc 1; the seat's dir and the pin stay, and the
# service announces the seat when it connects.
spl_desk_connect() {
  [[ "${DESK_SIDECAR:-own}" == service ]] || { spl_desk_sidecar "$@"; return; }
  local pidf="$1/spool/.hub/hub-run.pid" secs="${DESK_SERVICE_WAIT_SECS:-60}" i
  for ((i = 0; i <= secs * 5; i++)); do
    if spl_desk_alive "$pidf"; then
      SPL_DESK_PID="$(cat "$pidf")"
      do_log "INFO the box's service holds the connection of $2 to $3 (pid $SPL_DESK_PID)"; return 0
    fi
    sleep 0.2
  done
  do_log "FAIL the box's service has not connected $2 to $3 within ${secs}s (DESK_SIDECAR=service starts no sidecar here): the seat is announced once it does"
  return 1
}

# spl_desk_once <cmd> [args]: run <cmd>, at most once per reconcile pass
# (SPL-9452). do_spl_desk_up_all seats every agent of a desk through
# do_spl_desk_up, and each seat read the same cnf, judged the same spool binary
# and walked the whole desk tree with chmod -R again: ~1.6 CPU-s a seat, 3 more
# on a big desk, on a tick that changed nothing. The pass owns the memory, a
# map SPL_DESK_ONCE local to do_spl_desk_up_all / do_spl_desk_up_tenants, so it
# ends with the pass: every tick does each step in full once. Only a success is
# remembered. With no pass around it (a hand do_spl_desk_up) it always runs.
# The key holds what the steps read: env, state dir, tree, hub.
spl_desk_once() {
  declare -p SPL_DESK_ONCE >/dev/null 2>&1 || { "$@"; return; }
  [[ -n "${SPL_DESK_ONCE["$*|${ENV:-}|${SPL_STATE_DIR:-}|${APP_PATH:-}|${SPOOL_HUB_URL:-}"]:-}" ]] && return 0
  "$@" || return
  # keyed after the run: do_spl_cloud_cnf is what sets SPL_STATE_DIR
  SPL_DESK_ONCE["$*|${ENV:-}|${SPL_STATE_DIR:-}|${APP_PATH:-}|${SPOOL_HUB_URL:-}"]=1
}

# spl_desk_up_seated <tenant> <box> <agent> <wui> [state dir]: the OK line of a
# seat, its channel (spl_desk_up_channel, given the state dir), then
# the agent's pending issue assignee (SPL-7172): a lane the hub could not
# assign at its placement (not on the roster: bad_assignee) left
# <fleet root>/<agent>/lifetime/issue-assignee-pending; announced now, the
# lane is assigned (do_spl_lane_issue LANE_ISSUE_OP=assign). Every seat of
# every box passes here, and only a seated agent is on the hub's roster.
# Best effort: a failed assign is a WARN, never a failed seat.
spl_desk_up_seated() {
  local fleet p
  fleet="$(spl_desk_fleet_root)"
  do_log "OK $3 is seated on $2 in $1 ($ENV): a human DMs it at $4/dm/$3@$2"
  [[ -z "${5:-}" ]] || spl_desk_up_channel "$5" "$1" "$2" "$3"
  p="$fleet/$3/lifetime/issue-assignee-pending"
  [[ -n "$fleet" && -s "$p" ]] || return 0
  [[ "$(cut -f2,3 "$p" | sed -n 1p)" == "$1"$'\t'"$ENV" ]] || return 0
  ( TENANT_ID="$1" SPOOL_ROOT="$fleet" AGENT_ID="$3" LANE_ISSUE_OP=assign DESK_AGENT='' DESK_BOX="$2" DRY_RUN=0 do_spl_lane_issue ) ||
    do_log "WARN $3 is seated, but its pending issue assignee ($(cut -f1 "$p" | sed -n 1p)) was not set: AGENT_ID=$3 LANE_ISSUE_OP=assign DRY_RUN=0 ./run -a do_spl_lane_issue"
  return 0
}

# spl_desk_fleet_root: the fleet spool root, where a lane keeps lifetime/.
spl_desk_fleet_root() { printf '%s' "${SPOOL_FLEET_ROOT-${SPL_WS_SPOOL_ROOT:-/var/spool-hub}}"; }

# spl_desk_up_channel <state dir> <tenant> <box> <agent>: a seated lane joins
# the channel its brief names (`Channel: <tenant> #<channel>`, the first
# Channel: line of <fleet root>/<agent>/lifetime/brief.md), SPL-9183. The hub
# hands a channel post only to the channel's subscribed agents
# (channel_subscriptions), never to a seat that merely holds the topic. Seating
# was two hand steps (this action, then do_spl_channel_agent_add_op); on prd
# 2026-12-22 a customer-channel seat got only the first, had no subscription
# row at all, and none of the 7 owner posts of its topic reached its desk
# inbox; a second seat missed 12 of 12 the same way, 2026-12-27..12-30. The add is the operator path's, as the desk reconcile's
# (system=1: a humans-only channel is skipped; brief=1: so is a private or
# private-scope channel and one pinned to other boxes only, decided by the
# add's SQL guard in its own transaction). Once per seat: the marker
# <seat>/.channel-seat holds the joined "<tenant> #<channel>"; a skip leaves
# "skipped ..." and a failed add "failed ...", each retried at most hourly
# (a channel opened later is joined then), so a reconcile tick does not open
# a proxy per seat. An orchestrator or dispatcher seat (the channel
# reconcile do_spl_dispatch_subscribe seats those), a brief of another tenant
# or with no channel, and ENV=self join nothing. A failure is a WARN with the
# command, never a failed seat.
spl_desk_up_channel() {
  local d="$1" tenant="$2" box="$3" agent="$4" brief t="" c="" ch mark want
  [[ "${ENV:-}" == dev || "${ENV:-}" == prd ]] || return 0
  spl_desk_is_od "$agent" && return 0
  brief="$(spl_desk_fleet_root)/$agent/lifetime/brief.md"
  [[ -r "$brief" ]] || return 0
  read -r t c _ < <(awk '/^Channel:/ { print $2, $3; exit }' "$brief") || true
  [[ "$t" == "$tenant" && "$c" =~ ^#([a-z0-9][a-z0-9-]{0,63})$ ]] || return 0
  ch="${BASH_REMATCH[1]}" mark="$d/spool/$agent/.channel-seat" want="$tenant #${BASH_REMATCH[1]}"
  [[ "$(cat "$mark" 2>/dev/null)" == "$want" ]] && return 0
  [[ -n "$(find "$mark" -mmin -60 2>/dev/null)" ]] && return 0
  spl_desk_channel_add "$tenant" "$ch" "$box" "$agent"
  case $? in
  0) printf '%s\n' "$want" >"$mark"
    do_log "OK $agent is in #$ch of $tenant on $box, the channel its brief names: the channel's posts reach its desk inbox" ;;
  3) printf 'skipped %s\n' "$want" >"$mark" ;;
  *)
    printf 'failed %s\n' "$want" >"$mark"
    do_log "WARN $agent is seated, but not in #$ch of $tenant, the channel its brief names: no post of #$ch reaches its desk inbox. Run: ENV=$ENV TENANT_ID=$tenant CHANNEL=$ch AGENTS=$agent AGENT_BOX=$box DRY_RUN=0 ./run -a do_spl_channel_agent_add_op" ;;
  esac
  return 0
}

# spl_desk_channel_add <tenant> <channel> <box> <agent>: the operator add of
# do_spl_channel_agent_add_op, as the env's project SA, with system=1 and
# brief=1; rc 3 = skipped by the brief guard (private or pinned elsewhere).
spl_desk_channel_add() {
  ( do_gcp_pin_account "$SPL_CNF" && do_gcp_require_live_account "$GCP_ACCOUNT" &&
    spl_via_proxy _spl_channel_agent_add_op_run "$1" "$2" "$3" "$4" 0 1 1 )
}

# spl_desk_seat_real <desk spool dir> <agent>: 0 when <agent> already has a
# REAL dir there (an existing seat), 1 when it has none (a new seat), 2 when a
# symlink in its place could not be removed. A link to another id is never a
# seat (SPL-8483): the hub's agent scan (spool.ScanAgents, spec 058 L2) skips
# links and counts only <ID> or <ID>@<box> dirs, so a seat behind one (a-001
# -> c-001 on prd sat, 2026-12-18) was never announced and
# spl_desk_wait_roster waited out its ~100 s on every reconcile tick, in every
# workspace. That link is replaced by a real dir (the caller's mkdir -p); its
# target, and the mail in it, is left as it is. The one link kept is spec 058
# L3's compat link <ID> -> <ID>@<box>, a relative link to a real dir in the
# same spool dir: the scan counts its target dir.
spl_desk_seat_real() {
  local s="$1" a="$2" t
  if [[ -L "$s/$a" ]]; then
    t="$(readlink "$s/$a")"
    # only a direct child of $s (no "/" in the target) to a real dir: a link
    # out of $s named <ID>@<box> is no compat link (R7 W1 round 1)
    [[ "$t" != */* && "$t" == "$a@"* && -d "$s/$t" && ! -L "$s/$t" ]] && return 0
    do_log "WARN $s/$a is a symlink to $(readlink "$s/$a"): the hub never announces a linked seat (spec 058), so it is replaced by a real dir; the target is left as it is"
    rm -f "$s/$a" || { do_log "FATAL cannot remove the symlink $s/$a"; return 2; }
    return 1
  fi
  [[ -d "$s/$a" ]]
}

# spl_desk_up_caller_ok <desk agent>: 0 unless the caller is a LANE that is
# not DESK_AGENT (SPL-2227). The caller resolves as for the desk Qto write
# (_spl_desk_doctree_caller, SPL-2078). Unlike that write, a role seat
# (spl_ars_is_seat) may start any desk, and a caller with no agent id (the desk
# cron, do_spl_desk_up_all under it, a human shell) is not checked. A lane
# seating itself (spool-agent.sh, spool-mcp.sh --seat) stays open. Run only
# before a real start: dry runs stay open. The rule:
# csi-spl-doc/specs/137-qto-only-doc-editor/unified-fs.md section 6.
spl_desk_up_caller_ok() {
  local agent="$1" who=""
  _spl_desk_doctree_caller who
  who="${who%@*}"
  [[ -z "$who" || "$who" == "$agent" ]] && return 0
  spl_ars_is_seat "$who" && return 0
  do_log "FATAL DESK_AGENT=$agent is not you ($who): a lane never starts a desk; send c-001 the command (csi-spl-doc/specs/137-qto-only-doc-editor/unified-fs.md section 6)"
  return 1
}

# spl_desk_show_pane <state dir> <agent> <notify cmd>: re-attach the agent's
# notice pane, so ONE command brings a desk back. Prints its pane id.
#
# Neither the sidecar nor the pane survives a reboot - the sidecar is a
# detached process and the pane belongs to a tmux server that also died. After
# the box came back on 2026-09-21 the desk was reachable again in one action
# while the notices still rendered NOWHERE, which is the failure the owner
# complained about wearing a different hat. So the pane is part of "up".
#
# Only for a pane that paints a TUI: on the normal screen the notifier writes
# to the tty and a split would be noise. Never fatal - a desk with no window
# is still a desk, and the inbox is still the record.
spl_desk_show_pane() {
  local d="$1" agent="$2" notify="$3" feat
  [[ "$notify" == off ]] && return 0
  feat="$APP_PATH/$SPL_ORG_APP-orc/src/bash/features/spawn-agents"
  [[ -r "$feat/lib/spool-poke-queue.inc.sh" ]] || return 0
  (
    export SPOOL_ROOT="$d/spool"
    # shellcheck disable=SC1091
    . "$feat/lib/spool-env.inc.sh" && . "$feat/lib/spool-notify.inc.sh" && . "$feat/lib/spool-poke-queue.inc.sh" || exit 0
    spool_env_resolve
    local pane
    pane="$(spool_pane_of "$agent")"
    [ -n "$pane" ] || exit 0
    spool_tmux_argv
    spool_strip_wanted "$pane" "$agent" || exit 0
    spool_show_notice_pane "$agent" "$pane"
  ) 2>/dev/null
}

# spl_desk_validate <tenant> <box> <agent>: the shared id rules of the desk
# actions. box-wui is the hub's own signing box and is never a desk.
# An action that names no agent passes the agent as none.
spl_desk_validate() {
  local tenant="$1" box="$2" agent="$3"
  spl_require_tenant_slug "$tenant" || return 1
  [[ "$box" =~ ^[a-z0-9][a-z0-9-]{0,31}$ && "$box" != box-wui ]] || { do_log "FATAL DESK_BOX '$box' is not a box id (box-wui is reserved)"; return 1; }
  declare -F spl_is_agent_id >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  [[ "${DESK_SIDECAR:-own}" =~ ^(own|service)$ && "${DESK_SERVICE_WAIT_SECS:-60}" =~ ^[0-9]{1,4}$ ]] ||
    { do_log "FATAL DESK_SIDECAR must be own or service and DESK_SERVICE_WAIT_SECS whole seconds, got: '${DESK_SIDECAR:-}' '${DESK_SERVICE_WAIT_SECS:-}'"; return 1; }
  [[ "$agent" == none ]] || spl_is_agent_id "$agent" || { do_log "FATAL DESK_AGENT '$agent' is not an agent id (e.g. CLE-00)"; return 1; }
}

# spl_desk_spool <state dir> <box> <tenant> <hub> -- <spool args>: the desk
# box's `spool`. SPOOL_MIRROR_LOCAL stays unset: a desk answers humans on
# box-wui, never itself.
spl_desk_spool() {
  local d="$1" box="$2" tenant="$3" hub="$4"; shift 4; [[ "${1:-}" == -- ]] && shift
  SPOOL_ROOT="$d/spool" SPOOL_KEYS_DIR="$d/keys" SPOOL_BOX_ID="$box" \
    SPOOL_HUB_URL="$hub" SPOOL_TENANT="$tenant" "$SPL_SPOOL" "$@"
}

# spl_desk_pin <state dir> <box> <tenant> <hub> <root key json>: the box key and
# its hub pin, once per desk. Prints the box public key, and nothing else: the
# caller captures stdout, so every log line goes to stderr. Before SPL-2634 they
# went to stdout and were captured: the dev desks on sat failed every tick from
# 2026-10-14 to 2026-10-19 with only "FAIL could not seat c-001" in the log.
# With no root key and no join token it asks the hub (spl_desk_pin_check):
# exit 3 = not pinned yet, so the caller can tell it from a fault.
spl_desk_pin() {
  local d="$1" box="$2" tenant="$3" hub="$4" rkj="$5" pub key out rc=0
  if [[ -s "$d/pinned" ]]; then cat "$d/pinned"; return 0; fi
  case "${DESK_PIN_MODE:-root}" in
    root) ;; fleet) spl_desk_fleet_enrol "$d" "$box" "$tenant" "$hub" "$rkj"; return $? ;;
    *) do_log "FATAL DESK_PIN_MODE must be root or fleet, got: '$DESK_PIN_MODE'" >&2; return 1 ;;
  esac
  if [[ -z "$rkj" && -n "${SPOOL_JOIN_TOKEN:-}" ]]; then
    pub="$(spl_desk_box_pub "$d" "$box" "$tenant" "$hub")" || return 1
    spl_desk_join_hub "$d" "$box" "$tenant" "$hub" >&2 || return 1
    printf '%s\n' "$pub" >"$d/pinned"
    cat "$d/pinned"; return 0
  fi
  if [[ -z "$rkj" ]]; then spl_desk_pin_check "$d" "$box" "$tenant" "$hub"; return $?; fi
  [[ -s "$rkj" ]] || { do_log "FATAL ROOT_KEY_JSON $rkj is missing or empty" >&2; return 1; }
  [[ "$(stat -c %a "$rkj")" == 600 ]] || { do_log "FATAL $rkj must be mode 0600" >&2; return 1; }
  pub="$(spl_desk_spool "$d" "$box" "$tenant" "$hub" -- keygen 2>&1)" || { do_log "FATAL keygen for $box: $pub" >&2; return 1; }
  key="$(umask 077 && mktemp)" || return 1
  spl_root_key_to_file "$rkj" "$key" ||
    { rm -f "$key"; do_log "FATAL $rkj holds no tenant root key (a create JSON with root_private_key, or a bare base64 key)" >&2; return 1; }
  out="$(spl_desk_spool "$d" "$box" "$tenant" "$hub" -- hub-pin --box "$box" --pubkey "$pub" --root-key "$key" 2>&1)" || rc=$?
  rm -f "$key"
  (( rc == 0 )) || { do_log "FATAL hub-pin $box under $tenant: $out" >&2; spl_desk_repin_hint "$box" "$tenant" "$out" >&2; return 1; }
  printf '%s\n' "$pub" >"$d/pinned"
  do_log "INFO pinned $box ($pub) under $tenant at $hub" >&2
  cat "$d/pinned"
}

# spl_desk_key_stdin: ROOT_KEY_JSON=- (spec 069 row B7). Stdin into a 0600
# scratch file; prints its path, which the caller removes. Empty stdin: refused.
spl_desk_key_stdin() {
  local f
  f="$(umask 077 && mktemp)" || return 1
  cat >"$f" || { rm -f "$f"; return 1; }
  [[ -s "$f" ]] || { rm -f "$f"; do_log "FATAL ROOT_KEY_JSON=- but stdin is empty: pipe the tenant create JSON in" >&2; return 1; }
  printf '%s' "$f"
}

# spl_desk_pin_check <state dir> <box> <tenant> <hub>: a desk with no pin file
# and no root key. Mint (or reuse) the box key and ask the hub (`spool
# hub-sync`, do_spl_desk_pin's check mode) whether it is pinned: an admin may
# have pinned it from another box (BOX_PUBKEY mode), which writes no file here.
# Pinned: write <state>/pinned, print the key, 0. Not pinned or not reachable:
# one line with the admin command, 3. Logs go to stderr, as in spl_desk_pin.
# A desk do_spl_desk_move gave to another user (spl_desk_moved_to, SPL-4699):
# no key, no admin command (a pin of this user's key takes the desk from that
# user's live sidecar), 1.
spl_desk_pin_check() {
  local d="$1" box="$2" tenant="$3" hub="$4" pub out mv
  if mv="$(spl_desk_moved_to "$tenant" "$box")"; then
    do_log "FAIL desk $box of $tenant ($ENV) lives under ${mv%%$'\t'*}'s state root (do_spl_desk_move): no key minted as $(id -un) and no do_spl_desk_pin offered, a pin of this user's key would take the desk from ${mv%%$'\t'*}'s live sidecar; run the action as ${mv%%$'\t'*}" >&2
    return 1
  fi
  mkdir -p "$d/keys" && chmod go-rwx "$d" "$d/keys" || { do_log "FATAL cannot create $d/keys" >&2; return 1; }
  pub="$(spl_desk_box_pub "$d" "$box" "$tenant" "$hub")" || { do_log "$pub" >&2; return 1; }
  if out="$(spl_desk_spool "$d" "$box" "$tenant" "$hub" -- hub-sync 2>&1)"; then
    printf '%s\n' "$pub" >"$d/pinned"
    do_log "INFO the hub accepts $box ($pub) under $tenant: pinned from another box, $d/pinned written" >&2
    cat "$d/pinned"; return 0
  fi
  do_log "FAIL desk $box of $tenant ($ENV) is NOT PINNED at $hub, so no agent can be seated on it (hub said: $(printf '%s' "$out" | tail -n 1 | cut -c1-200)). A tenant admin, on the box with the root key, runs: ENV=$ENV TENANT_ID=$tenant DESK_BOX=$box BOX_PUBKEY=$pub ROOT_KEY_JSON=<the tenant create JSON> DRY_RUN=0 ./run -a do_spl_desk_pin. Or seat it on this box with ROOT_KEY_JSON (the tenant's saved create JSON) or SPOOL_JOIN_TOKEN (a workspace admin's join token)" >&2
  return 3
}

# spl_desk_od_ids: the orchestrator and dispatcher seat ids, LEASE_ORCH /
# LEASE_MASTER / LEASE_FAILOVER of <spool root>/dispatch/lease.conf, space
# separated; none on a box with no lease.conf. Read from the file each time, so
# a role change needs no edit here.
spl_desk_od_ids() {
  local f="${SPOOL_ROOT:-/var/spool-hub}/dispatch/lease.conf"
  [[ -f "$f" ]] || return 0
  sed -n 's/^LEASE_\(ORCH\|MASTER\|FAILOVER\)=\([A-Za-z0-9_-]\{1,\}\)$/\2/p' "$f" | tr '\n' ' '
}

# spl_desk_is_od <agent>: 0 when <agent> is an orchestrator or dispatcher seat.
spl_desk_is_od() {
  [[ -n "$1" && " $(spl_desk_od_ids) " == *" $1 "* ]]
}

# spl_desk_od_unmute <state dir> <agent>: 0 when <agent> is an orchestrator or
# dispatcher seat, whose .no-poke marker it removes and logs; 1 for any other
# seat, whose marker it leaves alone. Those seats are never muted: on prd
# 2026-10-10 a hand DESK_POKE=0 muted c-001..003 in ws-b and ws-d, the
# seated-only reconcile kept that mute on every tick, and six human posts of
# 2026-10-11 reached no dispatcher prompt.
spl_desk_od_unmute() {
  local d="$1" agent="$2" m="$1/spool/$2/.no-poke"
  spl_desk_is_od "$agent" || return 1
  if [[ -e "$m" ]]; then
    if rm -f "$m" 2>/dev/null; then
      do_log "WARN removed the mute of $agent in $d: an orchestrator or dispatcher seat is never muted"
    else
      do_log "FAIL cannot remove $m: $agent stays muted"
    fi
  fi
  return 0
}

# spl_desk_mute <state dir> <agent> <poke>: the PER-AGENT prompt leg, as the
# marker file the notifier reads.
#
# A file rather than a variable, and per agent rather than per box, because the
# box-wide SPOOL_POKE is the one sidecar's environment: it is read once at exec
# and it is shared by every seat. On 2026-09-22 the orchestrator seat wanted a
# quiet prompt, the only knob available muted the whole box, and two owner DMs
# reached nobody while every check read green.
spl_desk_mute() {
  local d="$1" agent="$2" poke="$3" m="$1/spool/$2/.no-poke"
  if [[ "$poke" == 0 ]]; then
    : >"$m" 2>/dev/null || { do_log "FAIL cannot write $m; $agent will still be poked"; return 1; }
    do_log "INFO $agent is MUTED (DESK_POKE=0): its prompt is never typed into, and only that one seat is affected"
  elif [[ -e "$m" ]]; then
    rm -f "$m" 2>/dev/null
    do_log "INFO $agent is no longer muted: its prompt takes the poke line again"
  fi
  return 0
}

# spl_desk_purge_pokes <state dir> <agent> <poke>: with the prompt leg OFF,
# leave nothing behind that could still ring it. A queue and its daemon outlive
# the sidecar that made them, so a desk restarted with DESK_POKE=0 would
# otherwise still be storming its own prompt from the PREVIOUS run - which is
# exactly what happened here on 2026-09-21: 24 entries and a live daemon
# survived a restart meant to stop them.
spl_desk_purge_pokes() {
  local d="$1" agent="$2" poke="$3" q="$1/spool/$2/.pokes" pid n
  [[ "$poke" == 0 ]] || return 0
  pid="$(cat "$q/retry.pid" 2>/dev/null)"
  if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
    kill "$pid" 2>/dev/null; do_log "INFO stopped the poke-retry daemon of $agent (pid $pid): DESK_POKE=0"
  fi
  local -a pk=("$q"/*.poke); [[ -e "${pk[0]-}" ]] || pk=(); n=${#pk[@]}
  rm -f "$q"/*.poke "$q/retry.pid" 2>/dev/null
  (( n > 0 )) && do_log "INFO dropped $n queued poke(s) for $agent: DESK_POKE=0, and every one of those messages is in its inbox"
  return 0
}

# spl_desk_alive <pid file>: 0 when that pid is a live `spool hub-run`.
spl_desk_alive() {
  local pid
  pid="$(cat "$1" 2>/dev/null)" || return 1
  [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null &&
    tr '\0' ' ' <"/proc/$pid/cmdline" 2>/dev/null | grep ' hub-run' >/dev/null
}

# SPL-2803: the ids a desk sidecar keeps past the dead-agent drop
# (SPOOL_AGENT_KEEP): the desk service ids (SPL_DESK_AGENT_IDS: the
# responder, the ops desk). They act from cron with no live process, so the
# run report never says they run; dropped, the issue closer (acting as the
# responder) was refused from_not_announced an hour after every sidecar start.
spl_desk_keep_ids() {
  # shellcheck source=../../../lib/bash/funcs/spl-desk-agents.func.sh
  [[ -n "${SPL_DESK_AGENT_IDS:-}" ]] || source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-desk-agents.func.sh"
  printf '%s' "${SPL_DESK_AGENT_IDS:-}"
}

# spl_desk_sidecar <state dir> <box> <tenant> <hub> <notify cmd> [<box poke>
# [<new seat 0|1>]]: ONE live
# `spool hub-run` for this root, under a lock (two would both drain the queue).
# Sets SPL_DESK_PID to its pid. It carries SPOOL_NOTIFY_CMD: the sidecar is the
# process that writes a human's WUI message into the local inbox, so it is the
# one that has to ring the pane (specs/028 FR-001).
#
# It is started through spl_desk_detach, NOT a plain `setsid ... &`: run.sh
# pipes its own output through a reader process, and a daemon that inherits
# those pipe fds holds them open for ever - the reader never sees EOF and
# `./run` never returns. Measured on this box 2026-09-21: the sidecar held
# run.sh's fd 61/62/63 and the action hung after every step had passed.
spl_desk_sidecar() {
  local d="$1" box="$2" tenant="$3" hub="$4" notify="$5" poke="${6:-1}" seat_new="${7:-0}"
  # $poke here is the BOX-wide SPOOL_POKE, not one agent's: this process serves
  # every seat on the box. A single agent is spared with spl_desk_mute.
  local hubd="$d/spool/.hub" pidf
  pidf="$hubd/hub-run.pid"
  SPL_DESK_PID=""
  exec 9>"$hubd/hub-run.lock" || { do_log "FATAL cannot open $hubd/hub-run.lock"; return 1; }
  flock 9
  spl_desk_sidecar_recycle "$pidf" "$box" "$poke" "$seat_new" || { flock -u 9; exec 9>&-; return 1; }
  if spl_desk_alive "$pidf"; then
    SPL_DESK_PID="$(cat "$pidf")"
    do_log "INFO the hub-run sidecar of $box is already live (pid $SPL_DESK_PID, log $hubd/hub-run.log)"
  else
    # SPOOL_TRACE is passed THROUGH, never defaulted (CLE-3435). Unset - which
    # is every ordinary desk - the spool binary's stopwatch stays off and costs
    # nothing; do_spl_latency_probe sets it to time the hops this sidecar
    # crosses.
    #
    # SPOOL_FLEET_ROOT (specs/058 N1): an agent-to-agent DM from another
    # machine is also written into <fleet root>/<agent>/inbox, the inbox a
    # harness agent reads with `spool recv` - the receiving half of
    # spool-send.sh's hub relay. Default the harness root when it exists;
    # SPOOL_FLEET_ROOT= (empty) turns the copy off. On a box enrolled into
    # one workspace (spec 108 3.5) the harness root is that workspace's own.
    local fleet="${SPOOL_FLEET_ROOT-${SPL_WS_SPOOL_ROOT:-/var/spool-hub}}"
    [[ -n "$fleet" && -d "$fleet" ]] || fleet=""
    # t1 bc1a43e1 fix B: an agent the fleet's run report has said does not
    # run for longer than cnf env.box.agent_drop_after_minutes leaves this
    # box's roster (hubclient/agent_drop.go). Empty (ENV=self) or 0 = never.
    local drop
    drop="$(yq -r '.env.box.agent_drop_after_minutes // ""' "${SPL_CNF:-/dev/null}" 2>/dev/null)" || drop=""
    [[ "$drop" =~ ^[0-9]*$ ]] || { do_log "FATAL cnf env.box.agent_drop_after_minutes must be whole minutes, got '$drop'"; flock -u 9; exec 9>&-; return 1; }
    # SPL-2165: the fallback queue's periodic line and its WARN age, from
    # cnf env.box.fallback_queue (hubclient/queue_health.go). Empty = off.
    local qlog qwarn
    qlog="$(yq -r '.env.box.fallback_queue.log_every_minutes // ""' "${SPL_CNF:-/dev/null}" 2>/dev/null)" || qlog=""
    qwarn="$(yq -r '.env.box.fallback_queue.warn_after_minutes // ""' "${SPL_CNF:-/dev/null}" 2>/dev/null)" || qwarn=""
    [[ "$qlog$qwarn" =~ ^[0-9]*$ ]] || { do_log "FATAL cnf env.box.fallback_queue minutes must be whole minutes, got '$qlog' / '$qwarn'"; flock -u 9; exec 9>&-; return 1; }
    # spec 192 L3 (owner Q1 A): the sign-in relay, on only while cnf
    # env.box.signin_relay_kinds names a kind.
    local relay; relay="$(spl_desk_signin_relay_cmd "$tenant")"
    # SPL-6880: box-stats' fresh du dir ($SPL_VAR_APP_DIR/box-stats) and
    # box_df's agent roots (SPL_WT_ROOT, SPL_VAR_APP_DIR) are read from the
    # sidecar's own env; spl_run_paths is their one definer (an env var of
    # the same name wins). Unresolved: passed empty, and the readers degrade.
    spl_run_paths || do_log "WARN spl_run_paths resolved no tree: the sidecar of $box starts without SPL_VAR_APP_DIR / SPL_WT_ROOT"
    SPL_VAR_APP_DIR="${SPL_VAR_APP_DIR:-}" SPL_WT_ROOT="${SPL_WT_ROOT:-}" \
    SPOOL_ROOT="$d/spool" SPOOL_KEYS_DIR="$d/keys" SPOOL_BOX_ID="$box" \
    SPOOL_SIGNIN_RELAY_CMD="$relay" \
    SPOOL_HUB_URL="$hub" SPOOL_TENANT="$tenant" SPOOL_NOTIFY_CMD="$notify" SPOOL_POKE="$poke" \
    SPOOL_TRACE="${SPOOL_TRACE:-}" SPOOL_FLEET_ROOT="$fleet" SPOOL_AGENT_DROP_AFTER="$drop" \
    SPOOL_AGENT_KEEP="$(spl_desk_keep_ids)" \
    SPOOL_QUEUE_LOG_EVERY="$qlog" SPOOL_QUEUE_WARN_AFTER="$qwarn" \
      spl_desk_detach "$hubd/hub-run.log" "$SPL_SPOOL" hub-run
    SPL_DESK_PID=$!
    printf '%s\n' "$SPL_DESK_PID" >"$pidf"
    do_log "INFO started the hub-run sidecar of $box (pid $SPL_DESK_PID, log $hubd/hub-run.log)"
  fi
  flock -u 9; exec 9>&-
  [[ -n "$SPL_DESK_PID" ]]
}

# spl_desk_signin_relay_cmd <tenant>: the sidecar's SPOOL_SIGNIN_RELAY_CMD
# (spec 192 row L3, owner Q1 A), or nothing while cnf
# env.box.signin_relay_kinds is empty: the relay stays off. The command runs
# do_spl_ws_signin_relay as the user the box binds to <tenant>: this desk's
# own user on a claimed box (spl_box_ws_guard made it W's), the fleet's agent
# user on a box with no claim (through `sudo -n` when the desk runs as another
# user), there with the box's operator workspace (SPOOL_FLEET_TENANT). The
# sidecar splits it on spaces and runs it with no shell.
spl_desk_signin_relay_cmd() {
  local t="$1" kinds run au pre=""
  kinds="$(yq -r '.env.box.signin_relay_kinds // ""' "${SPL_CNF:-/dev/null}" 2>/dev/null)" || kinds=""
  [[ -n "${kinds//[[:space:],]/}" ]] || return 0
  run="$APP_PATH/$SPL_ORG_APP-orc/run"
  if [[ "$run" == *[[:space:]]* || ! -x "$run" ]]; then
    do_log "WARN the sign-in relay stays off: '$run' is not an executable path without spaces" >&2; return 0
  fi
  local -a envv=(env "ENV=${ENV:-}" "TENANT_ID=$t" "SPOOL_TENANT=$t")
  if [[ -z "$(spl_box_ws_claim)" ]]; then
    au="${SPOOL_AGENT_USER:-$( (SPOOL_ENV_NO_BINS=1 spool_env_resolve >/dev/null 2>&1; printf '%s' "${SPOOL_AGENT_USER:-}") )}"
    if [[ ! "$au" =~ ^[a-z_][a-z0-9_-]{0,31}$ || "$au" == root ]]; then
      do_log "WARN the sign-in relay stays off: no fleet agent user for this box (box.env SPOOL_AGENT_USER)" >&2; return 0
    fi
    envv+=("SPOOL_AGENT_USER=$au")
    # SPL-7930: the relay checks the desk's workspace against the BOX's
    # operator workspace; passed here because sudo -n drops the env that
    # finds box.env. Unresolved: left out, and the relay reads box.env itself.
    local ft="${SPOOL_FLEET_TENANT:-$( (SPOOL_ENV_NO_BINS=1 spool_env_resolve >/dev/null 2>&1; printf '%s' "${SPOOL_FLEET_TENANT:-}") )}"
    [[ "$ft" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] && envv+=("SPOOL_FLEET_TENANT=$ft")
    if [[ "$(id -un)" != "$au" ]]; then
      pre="sudo -n --preserve-env=SIGNIN_RELAY_OP,SIGNIN_RELAY_KIND,SIGNIN_RELAY_ID,SIGNIN_RELAY_PEERS,DRY_RUN -u $au "
      # sudo resets PATH to secure_path, which misses the user's own
      # ~/.local/bin: the CLI goes in by its absolute path (SPL-6656 R7 W1).
      local cb; cb="$(spl_desk_user_claude_bin "$au")"
      if [[ -z "$cb" ]]; then
        do_log "WARN the sign-in relay stays off: no claude CLI on $au's login PATH" >&2; return 0
      fi
      envv+=("SPL_CLAUDE_BIN=$cb")
    fi
  fi
  printf '%s%s %s -a do_spl_ws_signin_relay\n' "$pre" "${envv[*]}" "$run"
}

# spl_desk_user_claude_bin <user>: <user>'s claude CLI as an absolute path
# without spaces, resolved once by that user's login shell; nothing if none.
spl_desk_user_claude_bin() {
  local b
  b="$(sudo -n -u "$1" bash -lc 'command -v claude' 2>/dev/null </dev/null | tail -n 1)"
  [[ "$b" =~ ^/[^[:space:]]+$ ]] && printf '%s' "$b"
  return 0
}

# spl_desk_sidecar_recycle <pid file> <box> <box poke> <new seat 0|1>: stop the
# live sidecar when it has to be restarted, under the caller's lock; 1 when it
# will not stop. A live sidecar that may serve on is left alone.
#
# SPOOL_POKE is read by the sidecar ONCE, at exec. A live sidecar carrying a
# different value than this call asks for is not a desk that can be fixed by
# asking again: re-running with DESK_POKE=1 against a SPOOL_POKE=0 process
# changed nothing and reported success, which is how two owner messages sat
# unread in an agent inbox on 2026-09-22 while every check read green. So the
# mismatch RESTARTS it, on every call, a new seat too.
#
# A stale binary (SPL-952) restarts it only on a RE-seat. Adding a seat needs
# nothing from the live sidecar - hub-run picks the new inbox up on its own
# rescan - and the seat call's own spl_host_spool rebuilds the binary whenever
# its tree is newer, so the stale branch fired on the very call that rebuilt
# it: seating agents one by one restarted the box link each time and the WUI
# showed the box offline (SPL-3713; prd sat 2026-10-26..27: all 432 restarts
# in the reconcile log were this branch). The reconcile tick re-seats every
# agent, so a stale sidecar is still restarted within one tick.
spl_desk_sidecar_recycle() {
  local pidf="$1" box="$2" poke="$3" seat_new="$4" livepoke stale=0 w
  spl_desk_alive "$pidf" || return 0
  livepoke="$(spl_desk_sidecar_poke "$(cat "$pidf")")"
  # SPL-952: a sidecar still running a spool binary that has since been
  # rebuilt validates with the OLD code. Measured on prd 2026-09-26: a 15 h
  # old hub-run moved a DESK_KIND=blocker line to .hub/rejected/ because its
  # binary predated the kind, while the rebuilt file on disk accepted it.
  spl_desk_sidecar_stale "$(cat "$pidf")" && stale=1
  if [[ -n "$livepoke" && "$livepoke" != "$poke" ]]; then
    do_log "INFO the live sidecar of $box runs SPOOL_POKE=$livepoke but this call asks for $poke; restarting it, because that flag is only read at exec"
  elif [[ "$stale" == 1 && "$seat_new" == 1 ]]; then
    do_log "INFO the live sidecar of $box runs a spool binary that has been rebuilt since it started; adding a seat needs nothing from it, so it keeps running (left for the next re-seat, e.g. the reconcile tick)"
    return 0
  elif [[ "$stale" == 1 ]]; then
    do_log "INFO the live sidecar of $box runs a spool binary that has been rebuilt since it started; restarting it on the new one"
  else
    return 0
  fi
  kill "$(cat "$pidf")" 2>/dev/null || true
  for ((w = 0; w < 75; w++)); do spl_desk_alive "$pidf" || break; sleep 0.2; done
  spl_desk_alive "$pidf" && { do_log "FATAL the sidecar of $box will not stop, so it cannot be restarted"; return 1; }
  rm -f "$pidf"
}

# spl_desk_sidecar_stale <pid>: true when that process runs a binary whose file
# has been replaced since it started. A rebuild writes a new file, so the
# kernel shows the running image as "<path> (deleted)".
spl_desk_sidecar_stale() {
  local pid="$1" exe
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  exe="$(readlink "/proc/$pid/exe" 2>/dev/null)" || return 1
  [[ "$exe" == *" (deleted)" ]]
}

# spl_desk_sidecar_poke <pid>: the SPOOL_POKE that process was started with, or
# nothing when it cannot be read.
#
# From /proc/<pid>/environ, which is the value the process actually runs under -
# not what a config file or this action would set now. That distinction is the
# whole point: the flag is read at exec, so only the process itself knows it.
spl_desk_sidecar_poke() {
  local pid="$1" v
  [[ "$pid" =~ ^[0-9]+$ && -r "/proc/$pid/environ" ]] || return 0
  v="$(tr '\0' '\n' <"/proc/$pid/environ" 2>/dev/null | sed -n 's/^SPOOL_POKE=//p' | tail -n 1)"
  [[ "$v" == 0 || "$v" == 1 ]] && printf '%s' "$v"
  return 0
}

# spl_desk_detach <log file> <cmd> [args]: start CMD as a session leader whose
# ONLY open descriptors are /dev/null and LOG. Every descriptor above fd 2 -
# run.sh's logging pipes, the flock fd, a caller's command substitution - is
# closed in the child before the exec, so nothing upstream ever waits on this
# daemon. The pid of the started job is $! in the caller.
spl_desk_detach() {
  local log="$1"; shift
  setsid bash -c '
    log="$1"; shift
    exec </dev/null >>"$log" 2>&1
    for f in /proc/$$/fd/*; do
      n="${f##*/}"
      case "$n" in 0|1|2) continue ;; esac
      eval "exec $n>&-" 2>/dev/null || true
    done
    exec "$@"' _ "$log" "$@" &
}

# spl_desk_wait_roster <state dir> <box> <agent> <secs>: 0 once the sidecar's
# roster cache announces AGENT under BOX - the same fact that turns the agent
# ONLINE in the WUI roster. ROSTER gets its own `local`: bash expands every
# word of one `local` before it assigns any, so a sibling `$d` there would read
# the caller's `d`, not this function's.
spl_desk_wait_roster() {
  local d="$1" box="$2" agent="$3" secs="$4" i
  local roster="$d/spool/.hub/roster.json"
  for ((i = 0; i < secs * 5; i++)); do
    if [[ -r "$roster" ]] && grep -oE "\"$box\":\[[^]]*\]" "$roster" 2>/dev/null | grep "\"$agent\"" >/dev/null; then
      do_log "INFO the hub announces $agent on $box (roster $roster)"; return 0
    fi
    spl_desk_alive "$d/spool/.hub/hub-run.pid" || { do_log "FATAL the hub-run sidecar of $box died: $(tail -n 3 "$d/spool/.hub/hub-run.log" 2>/dev/null)"; return 1; }
    sleep 0.2
  done
  return 1
}
