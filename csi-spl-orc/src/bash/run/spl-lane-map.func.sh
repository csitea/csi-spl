#!/bin/bash
#------------------------------------------------------------------------------
# @description The fleet-wide lane map: who owns what, on EVERY machine of the
# @description fleet (CLE-77920, specs/058 G4 / N2). `git worktree list` sees one
# @description machine's lanes only, so a scope check on the home box was blind
# @description to the satellite. The spawn path writes one row per agent on the
# @description hub (`spool lane`, rdb 0096: <id>@<box>, repo, branch, scope,
# @description files, topic, state), exit-clean sets it done
# @description (do_spl_lane_put), and this action reads them all, joined with
# @description this machine's own worktrees so a lane spawned before the map
# @description existed (or while the hub was down) still shows (src local).
# @description Without a fleet (no LANE_FLEET / lease.conf LEASE_FLEET) the map
# @description is the local worktrees only - the one-machine behaviour.
# @description With LANE_CHECK it is the spawn path's collision check: exit 3
# @description when a LIVE lane of another agent owns an overlapping path. The
# @description table form then prints ONLY the verdict: `free`, or one line per
# @description overlap `<path> owned by <ID>@<box> <branch>` (token practice 01).
# @description A free path is exit 4 instead of 0 when another build lane with
# @description a live pane has `files: []`: its scope is unknown, so one line per
# @description such lane `unknown: <ID>@<box> <branch> has no files recorded; ask
# @description it or read its brief` replaces `free`.
# @description The hub read is tried up to 3 times inside 24 s (SPL-2180, SPL-3503, SPL-5685). A hub
# @description that still does not answer leaves the local map, marked: the
# @description table and the check open with `LOCAL-ONLY: the hub did not
# @description answer ...`, the check says exit 5 where it would have said
# @description `free` (other machines unread: not free), json says
# @description `hub: unreachable`, and ONE #alerts note is raised per box per
# @description outage, edited to Cleared by the next complete hub read of the
# @description same rows, live or every (spl_lane_hub_down_alert, SPL-5685,
# @description SPL-9379); an answer over the CLI's frame limit posts none.
# @description A try whose stderr says this machine has no DNS or no route reads `<box> offline, not the hub`.
# @description The default map is every live row, however old (SPL-9838: a cut at
# @description 2 h once hid 17 running agents from a pause order); only done and
# @description gone rows leave it. LANE_DONE=1 adds the done rows, LANE_ALL=1
# @description shows every row. The whole list of running agents: do_spl_live_agents.
# @description A hub row of another box, or a done one here, does not hide a lane
# @description with a live pane on this box (SPL-5003): the local row shows (src local,
# @description --check reads its worktree). With no pane, or tmux
# @description unreadable, the done row wins: a closed lane's worktree stays 24 h.
# @description The read asks the hub for the live rows only (`--state live`,
# @description SPL-4630: done rows were 88 % of the answer); LANE_DONE=1 and
# @description LANE_ALL=1 read every row. A worktree here with no live hub row then counts only
# @description while its pane is live (a closed lane's done row is not read),
# @description and stays when tmux is unreadable: unsure is not free.
# @description A role seat's row never goes done (the successor keeps the lane), so
# @description one with nothing running it reads `gone` once its box's reading shows
# @description no pane for it (SPL-5091): off the default map, on --all, owns nothing.
# @param LANE_FLEET (optional) - the fleet; default LEASE_FLEET (env, then <spool root>/dispatch/lease.conf)
# @param LANE_ENV / LANE_TENANT (optional) - the hub env (dev|prd|self) and the tenant holding the map; default LEASE_ENV / LEASE_TENANT
# @param LANE_DESK_BOX (optional) - the pinned desk box whose key signs the calls; default LEASE_DESK_BOX, then spl_desk_box_default
# @param LANE_FORMAT (optional) - table (default) or json
# @param LANE_DONE (optional) - 1 lists the live rows and the done ones (the hub keeps them a week)
# @param LANE_ALL (optional) - 1 lists every row: live, done, gone, and the worktrees here with no row and no pane; wins over LANE_DONE
# @param LANE_CHECK (optional) - comma-separated paths the caller is about to own; exit 3 on an overlap with another live lane, exit 4 when none overlaps but a live build lane has no files recorded
# @param LANE_AGENT (optional) - the caller's own id, skipped by LANE_CHECK
# @param LANE_ARCHIVED_TOPICS (optional) - comma-separated discussion ids: print only their archive state, one `<id> TAB <rc> TAB <at>` line each (spl_lane_topics_archived, SPL-8774), no map
# @param LANE_REPO_DIRS (optional) - space-separated repos whose local worktrees join the map; default the repo holding this tree
# @param LANE_WT_JOBS (optional) - how many lane worktrees --check reads at a time, default 8
# @param LANE_HUB_CMD (optional, tests) - replaces the hub call: gets `lane <args>`, prints the hub's answer
# @param LANE_HUB_TRIES / LANE_HUB_BACKOFF / LANE_HUB_BUDGET (optional) - the hub read: tries (default 3; 2 for a read of every row), seconds between them (default "1 2"), total seconds (default 24: 7 s a try; 10 s for a read of every row)
# @param LANE_HTTPS_CMD (optional, tests) - replaces the plain https request to the hub beside the last try; exit 0: the hub answered
# @param LANE_ALERT_GAP_S (optional) - seconds, default 900: an open alert record with no post id is posted again after it; an alert back within it of its clear edits the cleared post back to open (SPL-10267), later is a new post
# @param DRY_RUN (optional) - set and not 0: an alert (post, reopen, clear) is printed, not sent, and its record stays as it is (SPL-10312); unset or 0 sends it
# @param LANE_ALERT_DIR (optional) - where the alert's per-box stamp lives, default <spool root>/dispatch
# @param LANE_ALERT_AGENT (optional) - the alert's author, default lease.conf LEASE_ORCH
# @param LANE_ALERT_CMD (optional, tests) - replaces the #alerts post, its clear and its reopen: LANE_ALERT_OP=post|clear|reopen, LANE_ALERT_MSG, the text on stdin
# @param LANE_BOX_ROW_S (optional) - rewrite this box's BOX-0 load row when it is this old, default 300 s
# @param LANE_BOX_ROW_MAX_S (optional) - a box's BOX-0 row older than this is not read, default 3600 s
# @param LANE_PANES_CMD (optional, tests) - replaces the tmux read: prints `<pane_dead> <window name>` lines
# @example ./run -a do_spl_lane_map
# @example LANE_CHECK=csi-spl-orc/src/bash/run/,csi-spl-doc/specs/058-multi-machine-fleet/ LANE_AGENT=CLE-77920 ./run -a do_spl_lane_map
# @example LANE_FORMAT=json LANE_ALL=1 ./run -a do_spl_lane_map
#------------------------------------------------------------------------------

declare -F spl_desk_box_default >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-desk-box.func.sh"
declare -F spl_box_ci_jobs >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-box-ci.func.sh"
declare -F spl_box_cordon_active >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-box-cordon.func.sh"

do_spl_lane_map() {
  local rows hub_json="" fmt="${LANE_FORMAT:-table}" rc=0 live_here load hosts
  local g="${LANE_DONE_GRACE_S:-900}" bmax="${LANE_BOX_ROW_MAX_S:-3600}" cut clis=null active win gone
  [[ "$fmt" =~ ^(table|json)$ ]] || { do_log "FATAL LANE_FORMAT must be table or json"; return 1; }
  spl_lane_init || return 1
  [[ -z "${LANE_ARCHIVED_TOPICS:-}" ]] || { spl_lane_topics_archived "$LANE_ARCHIVED_TOPICS"; return; }
  if [[ "$LANE_MODE" == hub ]]; then
    if spl_lane_hub_read; then
      LANE_HUB_STATE=ok hub_json="$LANE_HUB_JSON"
      (( LANE_HUB_TRY > 1 )) && do_log "INFO the hub answered on try $LANE_HUB_TRY"
      spl_lane_alert_same_scope && spl_lane_hub_up_clear
    else
      LANE_HUB_STATE=unreachable hub_json=""
      do_log "WARN no complete answer from the hub in $LANE_HUB_SECS s ($LANE_HUB_TRIED tries, last: $LANE_HUB_WHY): this map shows only this machine's lanes (local worktrees)"
      spl_lane_hub_down_alert
    fi
  fi
  live_here="$(spl_lane_live_here)"
  rows="$(spl_lane_merge "${hub_json:-{\"lanes\":[]\}}" "$(spl_lane_local_rows)" "$live_here")" || { do_log "FATAL cannot merge the lane rows"; return 1; }
  [[ "$g" =~ ^[0-9]+$ ]] || g=900; [[ "$bmax" =~ ^[0-9]+$ ]] || bmax=3600
  cut=$(( g > bmax ? g : bmax ))
  [[ "$fmt" == json && -z "${LANE_CHECK:-}" ]] && clis="$(spl_lane_clis_here)"
  active="$(jq -c --argjson cut "$cut" '[.[] | select(.state != "done" or (.age_s >= 0 and .age_s < $cut))]' <<<"$rows")"
  load="$(spl_lane_load "$active" "$live_here" "$clis")"
  win="$(spl_lane_window_rows "$active" "$load" | jq -c '[.[] | select(.src == "window")]')"
  _LANE_CLIS_LAZY=$([[ "$clis" == null ]] && echo 1 || echo 0) spl_lane_box_report "$active" "$live_here" "$load"
  hosts="$(spl_lane_hosts "$active")"
  gone="$(spl_lane_seat_gone "$active" "$load" | jq -c '[.[] | select(.state == "gone") | "\(.agent_id)@\(.agent_box)"]')"
  # the box rows feed the load and the hosts only: they are no lane
  rows="$(jq -c --arg b "$LANE_BOX_ROW_ID" --argjson win "$win" --argjson gone "$gone" --arg all "${LANE_ALL:-0}" --arg d "${LANE_DONE:-0}" '
    [.[] | select(.agent_id != $b)
     | . as $r | if .state == "live" and ($gone | index("\($r.agent_id)@\($r.agent_box)")) != null then .state = "gone" else . end
     | select($all == "1" or .state == "live" or ($d == "1" and .state == "done"))] + $win' <<<"$rows")"

  if [[ "$fmt" == json ]]; then
    jq -c --arg f "${LANE_FLEET:-}" --arg h "$LANE_HUB_STATE" --argjson t "${LANE_HUB_TRIED:-0}" --argjson load "$load" --argjson hosts "${hosts:-[]}" \
      '{fleet: $f, hub: $h, hub_tries: $t, load: $load, hosts: $hosts, lanes: .}' <<<"$rows"
  elif [[ -z "${LANE_CHECK:-}" ]]; then
    [[ "$LANE_HUB_STATE" == unreachable ]] && spl_lane_local_only_line
    spl_lane_load_header "$load"
    spl_lane_table "$rows"
  fi
  if [[ -n "${LANE_CHECK:-}" ]]; then
    spl_lane_check "$rows" "$load" || rc=$?
  fi
  return "$rc"
}

# spl_lane_topics_archived IDS: the archive state of each comma-separated
# discussion id, one `<id> TAB <rc> TAB <at>` line per id, as the placer reads
# it (spl_spawn_topics_state, one batch; spl_spawn_topic_archived per id from
# an older hub): rc 0 archived at <at>, 1 live, 2 no readable answer (<at> is
# its last line), 3 a too-old binary or hub. The spawn's lane-row topic
# fallback (_spawn_lane_issue_topic, SPL-8774) takes only an rc 1 id: a done
# lane's row still names a discussion archived since (t1 feb11733, 316 rows).
spl_lane_topics_archived() {  # IDS
  local id m rc at
  local -a ids=()
  [[ "$LANE_MODE" == hub ]] || { do_log "FATAL no fleet hub on this machine: no archive state to read"; return 1; }
  declare -F spl_spawn_topic_archived >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-place.func.sh"
  IFS=, read -r -a ids <<<"$1"
  spl_spawn_topics_state archived "${ids[@]}"
  for id in "${ids[@]}"; do
    [[ "$id" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || continue
    m="${SPL_SPAWN_TOPICS_MEMO[$id]-${SPL_SPAWN_TOPICS_MEMO[@down]-}}"
    if [[ -z "$m" ]]; then rc=0; at="$(spl_spawn_topic_archived "$id")" || rc=$?; m="$rc"$'\t'"$at"; fi
    printf '%s\t%s\n' "$id" "$m"
  done
}

# LANE_MODE hub|local, LANE_HUB_STATE ok|unreachable|off, and the hub call's
# settings. Never fails for a missing fleet: that is the one-machine case.
spl_lane_init() {
  spl_lane_conf
  LANE_FLEET="${LANE_FLEET:-${LEASE_FLEET:-}}"
  LANE_ENV="${LANE_ENV:-${LEASE_ENV:-}}"
  LANE_TENANT="${LANE_TENANT:-${LEASE_TENANT:-}}"
  LANE_DESK_BOX="${LANE_DESK_BOX:-${LEASE_DESK_BOX:-$(spl_desk_box_default)}}"
  LANE_BOX="${LANE_BOX:-$(spl_desk_box_default)}"
  LANE_MODE=local LANE_HUB_STATE=off
  [[ -n "$LANE_FLEET" ]] || return 0
  local k
  for k in LANE_FLEET LANE_BOX; do
    [[ "${!k}" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "FATAL $k must be a lowercase slug ([a-z0-9-], up to 32), got '${!k}'"; return 1; }
  done
  LANE_MODE=hub
  [[ -n "${LANE_HUB_CMD:-}" ]] && return 0
  [[ "$LANE_TENANT" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "FATAL LANE_TENANT is not set (env, or LEASE_TENANT in lease.conf)"; return 1; }
  [[ "$LANE_ENV" =~ ^(dev|prd|self)$ ]] || { do_log "FATAL LANE_ENV must be dev, prd or self (env, or LEASE_ENV in lease.conf)"; return 1; }
  ENV="$LANE_ENV" do_spl_desk_cnf || return 1
  spl_lane_desk_at && return 0
  spl_host_spool || return 1
  LANE_DESK_DIR="$(spl_desk_dir "$LANE_TENANT" "$LANE_DESK_BOX")" || [[ $? -eq 1 ]] || return 1
  [[ -s "$LANE_DESK_DIR/pinned" ]] ||
    { do_log "FATAL $LANE_DESK_BOX is not pinned in $LANE_TENANT ($LANE_DESK_DIR): seat a desk there first (do_spl_desk_up)"; return 1; }
}

# spl_lane_desk_at: 0 when the desk moved under another user's 0700 root (spec
# 069 8.3.1, SPL-4985): LANE_DESK_DIR is that user's, and LANE_DESK_AS and
# LANE_SPOOL make spl_lane_desk_spool sign there as that user, with its binary.
# 1 when the desk is the caller's or not found: spl_lane_init goes on as before.
# Why: on 2026-11-01 the fleet desk moved and every box-user reader of this map
# (box-stats, the sweep's link check, the reap, the box pick) read "not pinned".
# The locate has a limit, the way the lease's has: a hung sudo must not stop a
# cron. Under SPOOL_TEST=1 only a test's own SPL_DESK_AS_CMD hops.
spl_lane_desk_at() {
  local mv u r h
  LANE_DESK_AS=() LANE_SPOOL=""
  [[ "${SPOOL_TEST:-}" != 1 || -n "${SPL_DESK_AS_CMD:-}" ]] || return 1
  mv="$(SPL_DESK_AS_CMD="timeout -k 1 ${LANE_HOP_TIMEOUT:-5} ${SPL_DESK_AS_CMD:-sudo -n -u}" spl_desk_moved_to "$LANE_TENANT" "$LANE_DESK_BOX" "$LANE_ENV")" || return 1
  u="${mv%%$'\t'*}"
  r="$(SPOOL_DESK_USER="$u" spl_desk_state_root "$LANE_ENV")" || return 1
  h="$(getent passwd "$u" 2>/dev/null | cut -d: -f6)"
  LANE_DESK_DIR="$r/desk/$LANE_TENANT/$LANE_DESK_BOX" LANE_SPOOL="$r/bin/spool"
  read -r -a LANE_DESK_AS <<<"${SPL_DESK_AS_CMD:-sudo -n -u}"
  LANE_DESK_AS+=("$u" -- env "HOME=$h")
}

# The fleet settings from the dispatch lease.conf (CLE-77911) for the keys
# not already in the environment. Read, never sourced: every agent may write
# that dir.
spl_lane_conf() {
  local f="${SPOOL_ROOT:-/var/spool-hub}/dispatch/lease.conf" k v
  [[ -f "$f" ]] || return 0
  while IFS='=' read -r k v; do
    [[ -z "${!k:-}" ]] && printf -v "$k" '%s' "$v"
  done < <(grep -E '^LEASE_(FLEET|ENV|TENANT|DESK_BOX|ORCH)=[a-z0-9][a-z0-9-]*$' "$f")
  return 0
}

# The hub's rows into LANE_HUB_JSON, tried LANE_HUB_TRIES times (default 3)
# with LANE_HUB_BACKOFF seconds between them (default "1 2", the last value
# repeats) inside LANE_HUB_BUDGET seconds (default 24): one dropped call no
# longer turns the fleet map into this machine's (SPL-2180). A try's timeout
# is its share of the budget: (budget - the backoff waits) / tries, at least
# 1 s, at most LANE_TIMEOUT and what is left, so a HUNG try leaves room for
# the next ones (SPL-3503: the whole budget on try 1 was "1 tries"). The default 24 s
# gives 7 s a try (SPL-5685): 15 s gave 4 s, at the home box's dial p99 of 3952 ms (n=7229,
# max 11.7 s); the real read took 1.1..2.2 s on a fleet box (n=32, 2026-10-26).
# A read of every row is 2 tries of 10 s in the same budget (SPL-10312; before,
# 10, 5 and 5 s): on the home box (3 % packet loss) it took 7.3 to 18.6 s (n=6,
# 2026-12-31, 1.5 MB), so a 5 s try could hardly end. Its last try has the live
# read beside it: LANE_HUB_LIVE_OK=1 when that one answered.
# LANE_HUB_TRY: the try that answered (0: none); LANE_HUB_TRIED: the tries made;
# LANE_HUB_SECS: the seconds the read took; LANE_HUB_WHY: what the last failed
# try did (its rc and its last stderr line). Each failed try is logged with its
# rc and error: the tries used to go to /dev/null, so an alert could not say
# whether the hub refused, timed out or sent a partial answer (SPL-4626).
# LANE_HUB_LIVE=1: the read that answered is for a map of the live lanes (no
# LANE_ALL=1, SPL-4630), so spl_lane_merge drops a worktree with no row and no
# pane, with LANE_DONE=1 too; 0 when no try answered: the local map stays whole.
spl_lane_hub_read() {
  local scope tries budget="${LANE_HUB_BUDGET:-24}" max="${LANE_TIMEOUT:-30}" start=$SECONDS left n out wait
  local share waits=0 w cut rc errf web="" live=""
  local -a back st=()
  scope="$(spl_lane_read_scope)"
  tries="${LANE_HUB_TRIES:-$([[ "$scope" == all ]] && echo 2 || echo 3)}"
  read -r -a back <<<"${LANE_HUB_BACKOFF:-1 2}"
  [[ "$tries" =~ ^[1-9][0-9]*$ ]] || tries=3
  [[ "$budget" =~ ^[1-9][0-9]*$ ]] || budget=24
  [[ "$max" =~ ^[1-9][0-9]*$ ]] || max=30
  for (( n = 1; n < tries; n++ )); do
    w="${back[n - 1]:-${back[${#back[@]} - 1]:-1}}"
    [[ "$w" =~ ^[0-9]+$ ]] || w=1
    waits=$(( waits + w ))
  done
  share=$(( (budget - waits) / tries ))
  [[ "$scope" == all ]] && share=$(( share - 1 )) # the 1 s `timeout -k 1` may add to a hung try
  (( share >= 1 )) || share=1
  (( share <= max )) || share=$max
  LANE_HUB_JSON="" LANE_HUB_TRY=0 LANE_HUB_TRIED=0 LANE_HUB_SECS=0 LANE_HUB_WHY="no try made" LANE_HUB_LIVE=0 LANE_HUB_WEB=0 LANE_HUB_LIVE_OK=0
  [[ "$scope" == all ]] || st=(--state live)
  errf="$(mktemp)" || errf=/dev/null
  for (( n = 1; n <= tries; n++ )); do
    left=$(( budget - (SECONDS - start) ))
    (( left > 0 )) || break
    LANE_HUB_TRIED=$n cut=$share rc=0
    (( cut <= left )) || cut=$left
    (( n < tries )) || { spl_lane_hub_web "$cut" & web=$!; }
    (( n < tries )) || [[ "$scope" == live ]] || { spl_lane_hub_live "$cut" >/dev/null 2>&1 & live=$!; }
    out="$(LANE_TIMEOUT=$cut spl_lane_hub --fleet "$LANE_FLEET" "${st[@]}" 2>"$errf")" || rc=$?
    if (( rc == 0 )) && spl_lane_is_list "$out"; then
      LANE_HUB_JSON="$out" LANE_HUB_TRY=$n LANE_HUB_SECS=$(( SECONDS - start )) LANE_HUB_LIVE=$(( ${LANE_ALL:-0} != 1 ))
      [[ "$errf" == /dev/null ]] || rm -f "$errf"
      return 0
    fi
    LANE_HUB_WHY="$(spl_lane_hub_why "$rc" "$cut" "$errf")"
    do_log "WARN the hub read try $n/$tries: $LANE_HUB_WHY"
    (( n < tries )) || break
    wait="${back[n - 1]:-${back[${#back[@]} - 1]:-1}}"
    [[ "$wait" =~ ^[0-9]+$ ]] || wait=1
    (( wait < budget - (SECONDS - start) )) || break
    sleep "$wait"
  done
  [[ -z "$web" ]] || { wait "$web" && LANE_HUB_WEB=1; }
  [[ -z "$live" ]] || { wait "$live" && LANE_HUB_LIVE_OK=1; }
  LANE_HUB_SECS=$(( SECONDS - start ))
  [[ "$errf" == /dev/null ]] || rm -f "$errf"
  return 1
}

# 0 = <answer> is a whole lane list. An empty one is none: `jq -e` of 1.6 ends
# with 0 on an empty input (SPL-8001), and "no answer" read as "no lanes".
spl_lane_is_list() { [[ "$1" == *[![:space:]]* ]] && jq -e '.lanes | type == "array"' >/dev/null 2>&1 <<<"$1"; }

# spl_lane_hub_live <s>: 0 when the hub sends the live rows in <s> seconds.
spl_lane_hub_live() { local o; o="$(LANE_TIMEOUT=$1 spl_lane_hub --fleet "$LANE_FLEET" --state live)" && spl_lane_is_list "$o"; }

# spl_lane_hub_web <s>: 0 when the hub answers one plain https request in <s>
# seconds. It runs beside the last try, so it takes nothing from the budget.
spl_lane_hub_web() {
  if [[ -n "${LANE_HTTPS_CMD:-}" ]]; then "$LANE_HTTPS_CMD"; return; fi
  [[ -z "${LANE_HUB_CMD:-}" ]] && curl -fsS -o /dev/null -m "$1" "$SPL_HUB_URL/version" 2>/dev/null
}

# 0 when the last try ran out of time before its request was sent, while the
# hub answered plain https: this machine's network is slow, the hub is up
# (SPL-10013). A try that waited for the hub's answer, or was refused, is no
# slow network: such waits hit two boxes in the same minute, one on a good link.
spl_lane_hub_slow() {
  [[ "${LANE_HUB_WEB:-0}" == 1 && "${LANE_HUB_WHY:-}" == "timed out after "*"no answer in the "@("name lookup"|"TCP connect"|"TLS handshake")* ]]
}

# spl_lane_hub_why <rc> <cut s> <stderr file>: one line, what a failed try did:
# a timeout (rc 124, or 137 when `timeout -k` had to kill), any other rc, or
# rc 0 with no lane list, then the try's last stderr line, at most 200 chars.
# A stderr that says this machine has no DNS or no route (spl_lane_box_offline,
# read on the whole line: the 200-char cut can end inside it) reads "<box>
# offline, not the hub" instead: 12 of 17 lane-map alerts in the 2026-11
# window were `lookup ... on [::1]:53` on a box with no link, and the alert
# sent people to check the hub (SPL-5685).
# Brackets stand in for parentheses: the alert puts this line in parentheses,
# which the alert fold strips from the fingerprint (alert-issue-fold.py norm).
spl_lane_hub_why() {
  local rc="$1" cut="$2" line why
  line="$(grep -v '^[[:space:]]*$' "$3" 2>/dev/null | tail -n 1 | tr -d '\000-\037' | tr '()' '[]')"
  case "$rc" in
    0) why="rc 0 but no lane list in the answer" ;;
    124 | 137) why="timed out after $cut s, rc $rc" ;;
    *) why="failed, rc $rc" ;;
  esac
  spl_lane_box_offline "$line" && why="$LANE_BOX offline, not the hub: no DNS or no route, rc $rc"
  line="${line:0:200}"
  echo "$why${line:+: $line}"
}

# spl_lane_box_offline <stderr line>: 0 when the line is this machine's
# network, not the hub: a DNS lookup that failed (Go's `lookup <host> on
# <resolver>:53`, `no such host`, `server misbehaving`, the libc "temporary
# failure in name resolution") or a dial with no route.
spl_lane_box_offline() {
  local l="${1,,}" rx='lookup [^ ]+ on [^ ]+:53'
  [[ "$l" =~ $rx || "$l" == *"no such host"* || "$l" == *"server misbehaving"* ||
     "$l" == *"temporary failure in name resolution"* || "$l" == *"network is unreachable"* || "$l" == *"no route to host"* ]]
}

# 0 when the last failed try said this machine is offline (spl_lane_hub_why).
spl_lane_hub_offline() { [[ "${LANE_HUB_WHY:-}" == "$LANE_BOX offline, not the hub"* ]]; }

# 0 when the last failed try was a hub answer over the CLI's frame limit
# (hubclient ErrFrameTooLarge, SPL-9286): the hub answered, it is not down.
spl_lane_hub_cut() { [[ "${LANE_HUB_WHY:-}" == *"hub answer over the frame limit"* ]]; }

# The rows this run's hub read asks for: `all` (LANE_ALL=1, LANE_DONE=1) or `live`.
spl_lane_read_scope() { [[ "${LANE_ALL:-0}" == 1 || "${LANE_DONE:-0}" == 1 ]] && echo all || echo live; }

# The marker of a one-box map: the first line of the table, and of the
# check's verdict. A caller must never read "free" or "every lane" from it.
spl_lane_local_only_line() {
  if spl_lane_hub_offline; then
    echo "LOCAL-ONLY: $LANE_BOX is offline (no DNS or no route), not the hub, after $LANE_HUB_TRIED tries; this map is $LANE_BOX's own lanes, not the fleet's"
  elif spl_lane_hub_slow; then
    echo "LOCAL-ONLY: slow network of $LANE_BOX, not the hub, after $LANE_HUB_TRIED tries; this map is $LANE_BOX's own lanes, not the fleet's"
  elif spl_lane_hub_cut; then
    echo "LOCAL-ONLY: the hub's answer was over the frame limit, $LANE_HUB_TRIED tries; this map is $LANE_BOX's own lanes, not the fleet's"
  else
    echo "LOCAL-ONLY: the hub did not answer after $LANE_HUB_TRIED tries; this map is $LANE_BOX's own lanes, not the fleet's"
  fi
}

# ONE open #alerts note per box while the map falls back to this machine's
# lanes (SPL-5685; before, one per 15 min for as long as the outage lasted:
# 12 notes for one night of the home box without a link). Posted on the path the lease
# and the asks tick use (do_spl_desk_post, kind note, never a blocker),
# authored by the orch seat (lease.conf LEASE_ORCH; LANE_ALERT_AGENT
# overrides). The record <LANE_ALERT_DIR, default <spool root>/dispatch>/
# lane-map.hub-down.<box> holds, one per line: the epoch it was posted, the
# post id (empty until the post answers, "unposted" when it could not), its
# author, its text and the scope of the read that failed (`live` or `all`,
# spl_lane_read_scope). While it is open no second note is posted; the first
# complete hub read of that scope edits that post in place to "Cleared"
# (spl_lane_alert_same_scope, spl_lane_hub_up_clear), as the asks alert does.
# A small live read that works says nothing about the every-row read that
# failed: it cleared that alert, and the next failed one was a new post, 4 for
# one box in 15 min of one outage (SPL-9379). An answer over the frame limit
# (spl_lane_hub_cut) raises nothing: the hub answered. A record with no post id
# older than LANE_ALERT_GAP_S (default 900 s: the post failed, or an
# epoch-only stamp from before) is posted again. A clear leaves
# <record>.cleared; the same alert back within LANE_ALERT_GAP_S of it edits
# that post back to open, no new post (spl_lane_alert_reopen, SPL-10267: 3
# posts in 2 min of one flapping read). A record that cannot be
# written posts nothing. The post runs in the background: the hub just
# failed, and the map must not wait on it. LANE_ALERT_CMD (tests) replaces it,
# in this shell: LANE_ALERT_OP=post|clear|reopen, LANE_ALERT_MSG the post id, the
# text on stdin; a post prints the post id as its last line.
spl_lane_hub_down_alert() {
  if spl_lane_hub_cut; then
    do_log "WARN no hub-down alert: the hub answered, over the frame limit ($(spl_lane_read_scope) rows)"
    return 0
  fi
  spl_lane_alert_raise lane-map.hub-down "$(spl_lane_hub_down_text)" "$(spl_lane_read_scope)" lane-map-hub-down
}

# spl_lane_alert_raise NAME TEXT SCOPE ALERT_KIND: the one open alert NAME of this box,
# its record <alert dir>/NAME.<box> (the hub-down alert, spl_lane_compare_tick's).
# SCOPE is the record's line 5; empty, the record has four lines.
spl_lane_alert_raise() {
  spl_lane_alert_dry && { do_log "DRY_RUN the ${1%%.*} alert of $LANE_BOX is not sent: $2"; return 0; }
  spl_lane_alert_locked "$1" spl_lane_alert_raise_locked "$@"
}

# 0 = the caller runs dry (DRY_RUN set, not 0): no alert is sent, no record
# written, so a dry run neither posts nor holds back a real one (SPL-10312).
spl_lane_alert_dry() { [[ "${DRY_RUN:-0}" != 0 ]]; }

# spl_lane_alert_locked NAME FUNC ARGS...: FUNC under an flock of
# <alert dir>/NAME.<box>.lock, so a raise and a clear of one alarm never
# interleave (SPL-10267: a clear between a raise's reads left a Cleared post
# under an open record). Background edits close fd 9. No lock: run as before.
spl_lane_alert_locked() {
  local lk="${LANE_ALERT_DIR:-${SPOOL_ROOT:-/var/spool-hub}/dispatch}/$1.$LANE_BOX.lock" fn="$2"
  shift 2
  { mkdir -p "$(dirname "$lk")" && : >>"$lk"; } 2>/dev/null || { "$fn" "$@"; return; }
  { flock -w "${LANE_ALERT_LOCK_S:-30}" 9 || do_log "WARN no lock on $lk in ${LANE_ALERT_LOCK_S:-30} s: going on without it"; "$fn" "$@"; } 9>>"$lk"
}

spl_lane_alert_raise_locked() {
  local dir="${LANE_ALERT_DIR:-${SPOOL_ROOT:-/var/spool-hub}/dispatch}" gap="${LANE_ALERT_GAP_S:-900}" f last=0 msg="" now text="$2" scope="${3:-}" who
  f="$dir/$1.$LANE_BOX"
  now="$(date +%s)"
  [[ -r "$f" ]] && { IFS= read -r last; IFS= read -r msg; } <"$f"
  [[ "$last" =~ ^[0-9]+$ ]] || last=0
  if [[ -n "$msg" && "$msg" != unposted ]] || (( now - last < gap )); then
    do_log "INFO the ${1%%.*} alert of $LANE_BOX is open since $(( now - last )) s ago (post ${msg:-pending}): no second one until it clears"
    return 0
  fi
  [[ ! -e "$f" ]] && spl_lane_alert_reopen "$1" "$f" "$now" "$text" "$scope" && return 0
  who="${LANE_ALERT_AGENT:-${LEASE_ORCH:-}}"
  if ! { mkdir -p "$dir" && printf '%s\n\n%s\n%s\n%s' "$now" "$who" "$text" "${scope:+$scope$'\n'}" >"$f.tmp.$$" && mv -f "$f.tmp.$$" "$f"; } 2>/dev/null; then
    rm -f "$f.tmp.$$" 2>/dev/null
    do_log "WARN cannot write $f: the ${1%%.*} alert is not raised"
    return 0
  fi
  if [[ -n "${LANE_ALERT_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    msg="$(LANE_ALERT_OP=post LANE_ALERT_MSG='' $LANE_ALERT_CMD <<<"$text" 2>/dev/null | tail -n 1)" || do_log "WARN the ${1%%.*} alert command failed"
    spl_lane_alert_msg_put "$f" "$now" "${msg:-unposted}"
  elif [[ -n "${LANE_HUB_CMD:-}" || -z "$who" ]]; then
    do_log "ALERT (not posted: ${who:-no LEASE_ORCH}, ${LANE_HUB_CMD:+stub hub}): $text"
    spl_lane_alert_msg_put "$f" "$now" unposted
    return 0
  else
    ( spl_lane_alert_post_bg "$f" "$now" "$who" "$text" "${4:-}" 7>&- 8>&- 9>&- & ) 2>/dev/null
  fi
  do_log "ALERT the ${1%%.*} alert of $LANE_BOX is raised; it stays open, no second one, until $([[ -n "$scope" ]] && echo "a complete $scope-rows read clears it" || echo "it clears")"
}

# spl_lane_alert_reopen NAME RECORD NOW TEXT SCOPE (SPL-10267): an alarm back
# within LANE_ALERT_GAP_S of its clear edits that cleared post back to TEXT plus
# one line (back when, how many times) and opens RECORD again with that post's
# id, so the next clear edits the same post: 0. The clear's leftover
# <record>.cleared holds: clear epoch, post id, author, times back. None, no
# post id, older than the gap, a clock gone back: 1, the caller posts a new
# one. A failed edit leaves no record and no leftover (logged): 1, a new post.
spl_lane_alert_reopen() {
  local c="$2.cleared" at="" msg="" by="" n="" body
  [[ -r "$c" ]] || return 1
  { IFS= read -r at; IFS= read -r msg; IFS= read -r by; IFS= read -r n; } <"$c" || true
  [[ "$at" =~ ^[0-9]+$ && -n "$msg" && "$msg" != unposted ]] && (( $3 >= at && $3 - at < ${LANE_ALERT_GAP_S:-900} )) || return 1
  n=$(( ${n//[^0-9]/} + 1 ))
  body="$4"$'\n\n'"Came back $(date -u -d "@$3" +%Y-%m-%dT%H:%M:%SZ), $(( ($3 - at) / 60 )) min after it cleared: back $n time(s) since it was posted."
  if [[ -n "${LANE_ALERT_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    LANE_ALERT_OP=reopen LANE_ALERT_MSG="$msg" $LANE_ALERT_CMD <<<"$body" >/dev/null 2>&1 ||
      { rm -f "$c"; do_log "WARN the ${1%%.*} alert of $LANE_BOX came back, but post $msg could not be edited: a new post"; return 1; }
  fi
  { printf '%s\n%s\n%s\n%s\n' "$at" "$msg" "$by" "$n" >"$c.tmp.$$" && mv -f "$c.tmp.$$" "$c" &&
    printf '%s\n%s\n%s\n%s\n%s' "$3" "$msg" "$by" "$4" "${5:+$5$'\n'}" >"$2.tmp.$$" && mv -f "$2.tmp.$$" "$2"; } 2>/dev/null ||
    { rm -f "$2.tmp.$$" "$c.tmp.$$" "$c"; do_log "WARN cannot write $2: the ${1%%.*} alert came back, a new post"; return 1; }
  [[ -n "${LANE_ALERT_CMD:-}" ]] || ( spl_lane_alert_reopen_bg "$2" "$3" "$msg" "$by" "$body" 7>&- 8>&- 9>&- & ) 2>/dev/null
  do_log "ALERT the ${1%%.*} alert of $LANE_BOX came back $(( ($3 - at) / 60 )) min after its clear: post $msg edited back to open (back $n time(s)), no new post"
}

# spl_lane_alert_reopen_bg <record> <epoch> <post id> <author> <body>: the edit;
# when it fails and the record is still this reopen's, the record and its
# leftover go, so no record claims an alarm nobody sees.
spl_lane_alert_reopen_bg() {
  local out
  out="$(dirname "$1")/lane-map.hub-down.out"
  ENV="$LANE_ENV" TENANT_ID="$LANE_TENANT" DESK_BOX="$LANE_DESK_BOX" DESK_AGENT="$4" MSG_ID="$3" DESK_BODY="$5" DRY_RUN=0 \
    timeout "${LANE_ALERT_TIMEOUT:-120}" "${PROJ_PATH:-.}/run" -a do_spl_desk_edit </dev/null >>"$out" 2>&1 && return 0
  [[ "$(sed -n 1,2p "$1" 2>/dev/null)" == "$2"$'\n'"$3" ]] && rm -f "$1" "$1.cleared"
  echo "WARN the reopen edit of post $3 failed: its record dropped, the next failed read posts a new one" >>"$out"
}

# spl_lane_alert_post_bg <record> <epoch> <author> <text> <alert kind>: the #alerts post,
# its output to <record dir>/lane-map.hub-down.out, its id into the record.
spl_lane_alert_post_bg() {
  local out msg
  out="$(ENV="$LANE_ENV" TENANT_ID="$LANE_TENANT" DESK_BOX="$LANE_DESK_BOX" DESK_AGENT="$3" DESK_CHANNEL=alerts \
    DESK_ALERT_KIND="$5" DESK_KIND=note DESK_BODY="$4" DRY_RUN=0 timeout "${LANE_ALERT_TIMEOUT:-120}" "${PROJ_PATH:-.}/run" -a do_spl_desk_post </dev/null 2>&1)"
  printf '%s\n' "$out" >>"$(dirname "$1")/lane-map.hub-down.out"
  msg="$(grep '^{' <<<"$out" | tail -n 1 | jq -r '.send.msg_id // .msg_id // empty' 2>/dev/null)"
  spl_lane_alert_msg_put "$1" "$2" "${msg:-unposted}"
}

# The alert's text: "<box> offline, not the hub" when the last try said this
# machine has no DNS or no route (spl_lane_box_offline), "slow network of
# <box>" when the hub answered plain https (spl_lane_hub_slow), else the hub's.
# First of all: the live read worked beside the failed read of every row, so
# `--check` works there and nothing is down (SPL-10312).
spl_lane_hub_down_text() {
  local tail="(last try ${LANE_HUB_WHY:-unknown}; fleet $LANE_FLEET), so the lane map and \`lane-map.sh --check\` there see that machine only and say LOCAL-ONLY (exit 5, not free)."
  local end
  end="One alert per outage, edited to Cleared when the hub answers again (the next complete read of the $(spl_lane_read_scope) rows)."
  if [[ "${LANE_HUB_LIVE_OK:-0}" == 1 ]]; then
    echo "**ALERT** lane map on $LANE_BOX: the list of every lane row did not arrive in ${LANE_HUB_SECS:-?} s, $LANE_HUB_TRIED tries (last try ${LANE_HUB_WHY:-unknown}; fleet $LANE_FLEET); the check of the live lanes works (\`lane-map.sh --check\`). Only \`lane-map.sh --all\` and \`--done\` there see that machine alone. Do: check the network of $LANE_BOX, the hub answers. $end"
  elif spl_lane_hub_offline; then
    echo "**ALERT** lane map on $LANE_BOX: $LANE_BOX offline, not the hub: no DNS or no route for ${LANE_HUB_SECS:-?} s, $LANE_HUB_TRIED tries $tail Do: check the network of $LANE_BOX (link, resolv.conf, sleep). $end"
  elif spl_lane_hub_slow; then
    echo "**ALERT** lane map on $LANE_BOX: slow network of $LANE_BOX, not the hub: the hub answered a plain https request, but no lane read in ${LANE_HUB_SECS:-?} s, $LANE_HUB_TRIED tries $tail Do: check the network of $LANE_BOX (link, DNS server). $end"
  else
    echo "**ALERT** lane map on $LANE_BOX: no complete answer from the hub in ${LANE_HUB_SECS:-?} s, $LANE_HUB_TRIED tries $tail Do: check the hub (\`./run -a do_check_hub_deploy\`) and the desk of $LANE_BOX. $end"
  fi
}

# spl_lane_alert_msg_put <record> <posted epoch> <post id>: the post id into
# line 2 of the record, only while the record is still that post's (a clear
# in between removed it: then nothing is written back).
spl_lane_alert_msg_put() {
  local f="$1" at="" skip by text scope=""
  [[ -r "$f" ]] || return 0
  { IFS= read -r at; IFS= read -r skip; IFS= read -r by; IFS= read -r text; IFS= read -r scope; } <"$f" || true # an older record has no scope line
  [[ "$at" == "$2" ]] || return 0
  printf '%s\n%s\n%s\n%s\n%s' "$at" "$3" "$by" "$text" "${scope:+$scope$'\n'}" >"$f.msg.$$" && mv -f "$f.msg.$$" "$f"
  : "$skip"
}

# spl_lane_alert_same_scope: 0 when the read that just answered may clear this
# box's open alert: the alert was raised by a read of the same scope, or its
# record names none (written before SPL-9379). 1, logged, when it was raised
# by the other read, which is still unproven.
spl_lane_alert_same_scope() {
  local f="${LANE_ALERT_DIR:-${SPOOL_ROOT:-/var/spool-hub}/dispatch}/lane-map.hub-down.$LANE_BOX" was
  [[ -r "$f" ]] || return 0
  was="$(sed -n 5p "$f" 2>/dev/null)" || return 0
  [[ -z "$was" || "$was" == "$(spl_lane_read_scope)" ]] && return 0
  do_log "INFO the lane-map alert of $LANE_BOX stays open: a read of the $was rows raised it, this one read the $(spl_lane_read_scope) rows"
  return 1
}

# The hub answered: an open lane-map alert of this box is edited in place to
# say it cleared and how long it was open, then its record goes. A post still
# pending (no id yet, younger than its timeout) keeps the record for a later
# read; one never posted just goes. The edit runs in the background.
spl_lane_hub_up_clear() { spl_lane_alert_clear lane-map.hub-down; }

# spl_lane_alert_clear NAME: the open alert NAME of this box, cleared.
spl_lane_alert_clear() {
  spl_lane_alert_dry || { spl_lane_alert_locked "$1" spl_lane_alert_clear_locked "$@"; return; }
  [[ ! -s "${LANE_ALERT_DIR:-${SPOOL_ROOT:-/var/spool-hub}/dispatch}/$1.$LANE_BOX" ]] || do_log "DRY_RUN the ${1%%.*} alert of $LANE_BOX stays open: its clear is not sent"
}
spl_lane_alert_clear_locked() {
  local dir="${LANE_ALERT_DIR:-${SPOOL_ROOT:-/var/spool-hub}/dispatch}" f at="" msg="" by="" text="" body now again=""
  f="$dir/$1.$LANE_BOX"
  [[ -s "$f" ]] || return 0
  { IFS= read -r at; IFS= read -r msg; IFS= read -r by; IFS= read -r text; } <"$f"
  [[ "$at" =~ ^[0-9]+$ ]] || at=0
  now="$(date +%s)"
  if [[ -z "$msg" && -n "$text" ]] && (( now - at < ${LANE_ALERT_TIMEOUT:-120} + 30 )); then
    do_log "INFO the ${1%%.*} alert of $LANE_BOX is still being posted: cleared on a later read"
    return 0
  fi
  rm -f "$f"
  [[ -n "$msg" && "$msg" != unposted ]] || { do_log "INFO the ${1%%.*} alert of $LANE_BOX had no post to clear"; return 0; }
  [[ "$(sed -n 2p "$f.cleared" 2>/dev/null)" == "$msg" ]] && again="$(sed -n '4{s/[^0-9]//g;p}' "$f.cleared")"
  { printf '%s\n%s\n%s\n%s\n' "$now" "$msg" "$by" "${again:-0}" >"$f.cleared.$$" && mv -f "$f.cleared.$$" "$f.cleared"; } 2>/dev/null || do_log "WARN cannot write $f.cleared: a return within the gap is a new post"
  [[ "$again" == 0 ]] && again=""
  body="Cleared $(date -u +%Y-%m-%dT%H:%M:%SZ) after $(( (now - at) / 60 )) min open, nothing to do.${again:+ It came back $again time(s) after a clear.} Was: $text"
  if [[ -n "${LANE_ALERT_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    LANE_ALERT_OP=clear LANE_ALERT_MSG="$msg" $LANE_ALERT_CMD <<<"$body" >/dev/null 2>&1 || do_log "WARN the ${1%%.*} alert clear command failed"
  else
    ( ENV="$LANE_ENV" TENANT_ID="$LANE_TENANT" DESK_BOX="$LANE_DESK_BOX" DESK_AGENT="$by" MSG_ID="$msg" DESK_BODY="$body" DRY_RUN=0 \
        timeout "${LANE_ALERT_TIMEOUT:-120}" "${PROJ_PATH:-.}/run" -a do_spl_desk_edit </dev/null >>"$dir/lane-map.hub-down.out" 2>&1 7>&- 8>&- 9>&- & ) 2>/dev/null
  fi
  do_log "OK the ${1%%.*} alert of $LANE_BOX cleared (post $msg edited, no new post)"
}

# `spool lane <args>` as this machine's desk box, under a timeout.
spl_lane_hub() { spl_lane_spool lane "$@"; }

# `spool <verb> <args>` as this machine's desk box, under a timeout.
spl_lane_spool() {
  if [[ -n "${LANE_HUB_CMD:-}" ]]; then "$LANE_HUB_CMD" "$@"; return; fi
  spl_lane_desk_spool "${LANE_TIMEOUT:-30}" "$@"
}

# spl_lane_desk_spool <timeout> <args...>: the spool binary on the map's desk,
# through its owner when the desk moved (spl_lane_desk_at). env, because sudo
# drops the environment. -k 1: a try that ignores the TERM (a stalled close
# handshake) is killed 1 s later, not after its own 10 s (SPL-4631).
spl_lane_desk_spool() {
  local t="$1"; shift
  timeout -k 1 "$t" "${LANE_DESK_AS[@]+"${LANE_DESK_AS[@]}"}" env SPOOL_ROOT="$LANE_DESK_DIR/spool" SPOOL_KEYS_DIR="$LANE_DESK_DIR/keys" SPOOL_BOX_ID="$LANE_DESK_BOX" \
    SPOOL_HUB_URL="$SPL_HUB_URL" SPOOL_TENANT="$LANE_TENANT" "${LANE_SPOOL:-$SPL_SPOOL}" "$@"
}

# The main checkouts of the repos in LANE_REPO_DIRS (default the repo holding
# this tree), one per line.
spl_lane_repo_tops() {
  local dirs="${LANE_REPO_DIRS:-}" d top
  if [[ -z "$dirs" ]]; then
    dirs="$(git -C "${PROJ_PATH:-.}" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
    dirs="${dirs%/.git}"
  fi
  for d in $dirs; do
    top="$(git -C "$d" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || continue
    printf '%s\n' "${top%/.git}"
  done
}

# The roots a lane worktree of main checkout TOP may sit under, one per
# line in _SPL_LANE_WT_ROOTS[TOP] (spl_wt_roots, SPL-8353: this box's cnf
# root, then <top>-wt), read once per top in this shell, not per lane.
spl_lane_wt_roots() {  # TOP
  [[ "$(declare -p _SPL_LANE_WT_ROOTS 2>/dev/null)" == "declare -A"* ]] || declare -gA _SPL_LANE_WT_ROOTS=()
  [[ -n "${_SPL_LANE_WT_ROOTS[$1]+x}" ]] && return 0
  declare -F spl_wt_roots >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-run-paths.func.sh"
  _SPL_LANE_WT_ROOTS[$1]="$(spl_wt_roots "$1")"
}

# This machine's lanes as rows: every worktree at <root>/<ID> of the repos
# in LANE_REPO_DIRS, for each root of spl_lane_wt_roots. A JSON array.
spl_lane_local_rows() {
  local top wt br roots
  for top in $(spl_lane_repo_tops); do
    spl_lane_wt_roots "$top"; wt="" br="" roots="${_SPL_LANE_WT_ROOTS[$top]}"
    while IFS= read -r line; do
      case "$line" in
        "worktree "*) wt="${line#worktree }" br="" ;;
        "branch "*) br="${line#branch refs/heads/}" ;;
        "") spl_lane_local_row "$top" "$wt" "$br" "$roots"; wt="" ;;
      esac
    done < <(git -C "$top" worktree list --porcelain 2>/dev/null; echo)
  done | jq -R -s -c --arg b "$LANE_BOX" '[split("\n")[] | select(length > 0) | split("\t")
    | {agent_id: .[0], agent_box: $b, repo: .[1], branch: .[2], scope: "", files: [], topic: "", state: "live", age_s: -1, src: "local"}]'
}

# One TSV line per lane worktree: id, repo, branch (a git ref holds no tab or
# newline). Names by parameter expansion and one jq for all rows, not a
# dirname/basename/jq fork per worktree (perf p7-02: 113 lanes were 4.4 s).
# ROOTS: the lane roots of TOP, one per line (default <top>-wt).
spl_lane_local_row() {
  local top="$1" wt="$2" br="$3" roots="${4:-$1-wt}" id
  [[ -n "$wt" && $'\n'"$roots"$'\n' == *$'\n'"${wt%/*}"$'\n'* ]] || return 0
  id="${wt##*/}"
  declare -F spl_is_agent_id >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  [[ "$id" =~ ^${SPOOL_PARTICIPANT_RX}$ ]] || return 0
  printf '%s\t%s\t%s\n' "$id" "${top##*/}" "$br"
}

# Hub rows win for an agent the hub knows; a local worktree the hub has no
# row for is kept, marked src local. So is one with no live hub row on its own
# box while its pane is live here (LIVE_HERE, spl_lane_live_here; SPL-5003): it
# replaces the done row of this box, the rows of other boxes stay (an id can
# have a row on two boxes), and pane_here marks it. A
# live pane is an open window, not proof of a running agent (the notice strip is
# a pane too), which fails safe: a clean tree reads free. A worktree alone is no lane: it
# stays 24 h after the close, every one reads state live, so with no pane or no
# LIVE_HERE (null: tmux unreadable) the done row wins, as a closed lane should.
# The local row keeps files: [], not the done row's: --check reads its worktree.
# A read of the live rows only (LANE_HUB_LIVE=1, SPL-4630) has no done row to
# win: a worktree with no live hub row then counts only while its pane is live
# here (pane_here); with its pane read and not live it is dropped, as the done
# row used to drop it. With tmux unreadable (LIVE_HERE null) it stays, src
# local: a lane spawned while the hub was down has no row either, and unsure is
# not free. A hub that ignores the filter answers done rows too: those still
# win as above.
# Both values are files, not --argjson. One argument longer than
# MAX_ARG_STRLEN (32 pages; 131072 bytes when the page is 4096) makes the
# kernel refuse the exec ("Argument list too long") and the map dies before
# it prints. The fleet's hub answer crossed that line; either input can.
# A subshell body with its own EXIT trap: the two files go on an INT or a TERM
# too, and a caller's traps stay (SPL-5624).
spl_lane_merge() (  # HUB_JSON LOCAL_ROWS [LIVE_HERE (JSON array or null)]
  local hubf="" locf="" rc=1
  trap 'rm -f ${hubf:+"$hubf"} ${locf:+"$locf"}' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  hubf="$(mktemp)" || exit 1
  locf="$(mktemp)" || exit 1
  # slurpfile yields a one-element array of the JSON value in the file.
  if printf '%s\n' "$1" >"$hubf" && printf '%s\n' "$2" >"$locf" &&
    jq -c -n --slurpfile hub "$hubf" --slurpfile loc "$locf" --argjson up "${3:-null}" --argjson liveonly "$([[ "${LANE_HUB_LIVE:-0}" == 1 ]] && echo true || echo false)" '
      ($hub[0].lanes // [] | map(. + {src: "hub"})) as $h
      | ($h | map({key: .agent_id, value: .}) | from_entries) as $byid
      | ($h | map(select(.state != "done") | {key: "\(.agent_id)@\(.agent_box)", value: true}) | from_entries) as $open
      | [ $loc[0][] | select($byid[.agent_id] != null and $open["\(.agent_id)@\(.agent_box)"] == null)
          | select(.agent_id as $a | ($up // []) | index($a) != null) | . + {pane_here: true} ] as $over
      | [ $h[] | select(. as $r | any($over[]; .agent_id == $r.agent_id and .agent_box == $r.agent_box) | not) ]
        + [ $loc[0][] | select(($byid[.agent_id] // null) == null)
            | if $liveonly and $up != null then select(.agent_id as $a | $up | index($a) != null) | . + {pane_here: true} else . end ]
        + $over
      | ([$loc[0][] | .agent_id]) as $here
      | map(. as $r | if $r.src == "hub" and ($here | index($r.agent_id)) != null then .src = "hub+local" else . end)'; then
    rc=0
  fi
  exit "$rc"
)

spl_lane_table() {
  jq -r '
    def cut($n): if length > $n then .[0:$n-1] + "~" else . end;
    (["AGENT@BOX", "STATE", "AGE", "REPO", "BRANCH", "TOPIC", "FILES", "SCOPE", "SRC"] | @tsv),
    (.[] | [ .agent_id + "@" + .agent_box, .state,
             (if .age_s < 0 then "-" elif .age_s < 3600 then "\(.age_s / 60 | floor)m" else "\(.age_s / 3600 | floor)h" end),
             .repo, (.branch | cut(40)), (.topic | cut(12)), (.files | join(",") | cut(60)), (.scope | cut(60)), .src ] | @tsv)' <<<"$1" |
    column -t -s $'\t'
}

# A live seat the box's window report names keeps a live row (SPL-7785). The
# hub row is keyed <id>@<box> and ids are reused, so a seat can run with no
# live row of its own: its put never reached the hub, or an older lane of that
# id on that box wrote done over it. Its pane was still on the box's report
# (this box: its tmux panes; another box: its fresh BOX-0 row), yet no box's
# map had a row, and --check read its files as nobody's (SPL-7785: one seat,
# 2026-12-12, n=2 boxes; two more seats, 2026-12-22, n=1). So every
# build lane in busy_ids of a load read from panes or a BOX-0 row (spl_lane_load;
# not src rows: those ids come from the rows already) with no live row of
# <id>@<box> gets one, src window, files [] (the check then calls it unknown,
# or reads its worktree here), as the hub's lanes view does (spec 153 3.41,
# laneWindowsOnly). A role seat of seat_ids with no live row gets one too, marked
# `seat: true` and "seat, window only" in SCOPE (SPL-9245): it runs, so the map
# names it, but it stays out of busy_ids, so the box load, the window ceiling and
# --check's unknown lanes do not count it. A done row of
# <id>@<box> younger than LANE_DONE_GRACE_S (900 s, the hub's window
# freshness) holds it off: that window is the closed lane's, its deferred close
# not done yet. An older done row is an earlier lane of the reused id.
spl_lane_window_rows() {  # ROWS LOAD (spl_lane_load)
  local grace="${LANE_DONE_GRACE_S:-900}"
  [[ "$grace" =~ ^[0-9]+$ ]] || grace=900
  jq -c --argjson load "$2" --argjson grace "$grace" '
    . as $rows
    | ([$rows[] | select(.state == "live" or (.state == "done" and .age_s >= 0 and .age_s < $grace))
        | "\(.agent_id)@\(.agent_box)"]) as $have
    | $rows + [ $load[] | select(.src == "panes" or .src == "box") | . as $b
        | (($b.busy_ids // [])[] | {id: ., seat: false}), (($b.seat_ids // [])[] | {id: ., seat: true})
        | select(("\(.id)@\($b.box)") as $k | $have | index($k) == null)
        | {agent_id: .id, agent_box: $b.box, repo: "", branch: "-", scope: "\(if .seat then "seat, " else "" end)window only: no live lane row",
           files: [], topic: "", state: "live", age_s: -1, src: "window"}
          + (if .seat then {seat: true} else {} end) + (if $b.here then {pane_here: true} else {} end) ]' <<<"$1"
}

# A live role seat row with nothing running it reads state gone (SPL-5091). The
# hub keeps it live for ever (lane-map.sh refuses done for a seat), and most dead
# seats have no identity file, so the box's own reading decides: seat_ids of the
# load. null there (nothing to read, or a BOX-0 row that may be cut) leaves the
# row as it is: unsure is not gone. Plain lanes are not touched.
spl_lane_seat_gone() {  # ROWS LOAD (spl_lane_load)
  declare -F spl_is_role_seat >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  jq -c --argjson load "$2" --arg seat "^${SPL_ROLE_SEAT_RX}$" '
    map(. as $r
      | ([$load[] | select(.box == $r.agent_box)] | first | .seat_ids) as $up
      | if $r.state == "live" and ($r.agent_id | test($seat)) and $up != null and ($up | index($r.agent_id)) == null
        then .state = "gone" else . end)' <<<"$1"
}

# The reserved id of a box's LOAD row in the lane map: one row per box,
# BOX-0@<box>, scope `mem_kb=<MemAvailable> [ci=<n>] [gw=<n>] [cli=<kind>,...] [wk=<kind>:<pct>[@<reset epoch>],...] [wkr=...] [wka=claude:<account key>] [cordon=<box>:<until>,...] [hw=<ACTION>:<pct>@<at> [hwby=<mark>:<n>><max>,...]] ws=<hash>:<y|n|?>,... [noid=<vendor>:<name>:<w|n>,...] live=<id>,...`: the agents
# with a live tmux pane on that box and its free memory, as that box itself
# read them. The hub stores it like any lane (no field of its own, no hub
# change); this action writes it (spl_lane_box_report) and the map never
# shows it as a lane. A legacy-grammar id no agent can hold.
LANE_BOX_ROW_ID=BOX-0

# LANE_TM: the tmux command on the box user's socket, hopping to that user
# when this is someone else (the panes live there).
spl_lane_tm() {
  local user sock
  user="${SPOOL_BOX_USER:-$(stat -c %U "${SPOOL_ROOT:-/var/spool-hub}" 2>/dev/null)}"
  case "$user" in ''|root|UNKNOWN) user="$(id -un)" ;; esac
  sock="${SPOOL_TMUX_SOCKET:-/tmp/tmux-$(id -u "$user" 2>/dev/null || id -u)/default}"
  LANE_TM=(tmux -u -S "$sock")
  [[ "$(id -un)" == "$user" ]] || LANE_TM=(sudo -n -u "$user" tmux -u -S "$sock")
}

# The agent ids with a live pane on THIS box, as a JSON array, from the tmux
# window names (the id is their first token, as the 40-window ceiling counts
# them; spool_id_of_window); dead panes do not count. null when tmux cannot
# be read (no server): the load then falls back to the rows.
spl_lane_live_here() {
  local out dead name id
  if [[ -n "${LANE_PANES_CMD:-}" ]]; then
    out="$($LANE_PANES_CMD 2>/dev/null)" || { echo null; return 0; }
  else
    spl_lane_tm
    out="$(timeout 10 "${LANE_TM[@]}" list-panes -a -F '#{pane_dead} #{window_name}' 2>/dev/null)" || { echo null; return 0; }
  fi
  declare -F spool_id_of_window_var >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  while read -r dead name; do
    [[ "$dead" == 0 ]] || continue
    spool_id_of_window_var id "$name"
    [[ -n "$id" ]] && printf '%s\n' "$id"
  done <<<"$out" | sort -u | jq -R -s -c 'split("\n") | map(select(length > 0))'
}

# The vendor kinds this box can start (spool_vendor_clis: the agent user's
# `command -v` of each *_BIN, plus the login for codex, agy and grok), as a
# JSON array; null = could not measure.
spl_lane_clis_here() {
  local out
  declare -F spool_vendor_clis >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  out="$(spool_vendor_clis 2>/dev/null)" || { echo null; return 0; }
  jq -R -c 'split(",") | map(select(length > 0))' <<<"$out"
}

# The agent ids with a running vendor CLI process on THIS box (SPL-9519), as
# a JSON array: a process whose argv[0] (argv[1] behind a node, bun, deno or
# python loader) is one of LANE_VENDOR_CLIS, its id from its `--name <id>@<box>`
# argument (claude), else from its SPOOL_AGENT_ID (read through its owner,
# proc-owner.inc.sh: the agents run as the agent user). Fork-free per process
# but the one environ read. null when the process table cannot be read.
# LANE_PROC_ROOT replaces /proc (tests); a test's tmux (LANE_PANES_CMD) with
# no LANE_PROC_ROOT reads no process (null): a stubbed box has no real ones.
LANE_VENDOR_CLIS='claude agy antigravity grok vibe Vibe-CLI qwen codex cursor-agent gemini'
spl_lane_procs_here() {
  local root="${LANE_PROC_ROOT:-/proc}" out pid id
  _lane_proc_libs
  local -a need=()
  [[ -n "${LANE_PANES_CMD:-}" && -z "${LANE_PROC_ROOT:-}" ]] && { echo null; return 0; }
  out="$(_lane_vendor_procs "$root")" || { echo null; return 0; }
  {
    while read -r pid _ id; do
      [[ -n "$pid" ]] || continue
      if spl_is_agent_id "${id%%@*}" 2>/dev/null; then printf '%s\n' "${id%%@*}"; else need+=("$pid"); fi
    done <<<"$out"
    (( ${#need[@]} == 0 )) || spool_proc_env_get "$root" SPOOL_AGENT_ID "${need[@]}" | while read -r _ id; do
      spl_is_agent_id "$id" 2>/dev/null && printf '%s\n' "$id"
    done
  } | sort -u | jq -R -s -c 'split("\n") | map(select(length > 0))'
}

_lane_proc_libs() {
  declare -F spool_proc_env_get >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/proc-owner.inc.sh"
  declare -F spl_is_agent_id >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
}

# 0 when PID, named like a vendor CLI, runs a plain tool: a test's stand-in,
# `exec -a claude sleep 600` (SPL-10141). Its program file (exe) is the proof, not
# its variables: a real agent with another SPOOL_ROOT stays listed, and a CLI a
# shell starts is a process of its own. comm, which every user may read, keeps
# the owner's sudo to the suspects. Either one unread: no stand-in, it counts.
_lane_standin() {  # ROOT PID
  local c="" x
  { read -r c <"$1/$2/comm"; } 2>/dev/null
  case "$c" in sleep | sh | bash | dash) ;; *) return 1 ;; esac
  x="$(readlink "$1/$2/exe" 2>/dev/null)" || x="$(spool_proc_as_owner "$1" "$2" readlink "$1/$2/exe")"
  case "${x##*/}" in sleep | sh | bash | dash) ;; *) return 1 ;; esac
}

# "<pid> <cli> <its --name, - for none>" of each running vendor CLI process
# under ROOT, no stand-in; 1 when the process table cannot be read.
_lane_vendor_procs() {  # ROOT
  local f pid b i name seen=0
  local -a argv=()
  [[ -d "$1" ]] || return 1
  for f in "$1"/[0-9]*/cmdline; do
    [[ -r "$f" ]] || continue
    seen=1 pid="${f%/cmdline}"; pid="${pid##*/}"
    mapfile -d '' -t argv 2>/dev/null <"$f" || continue
    b="${argv[0]:-}"; b="${b##*/}"
    case "$b" in node|nodejs|bun|deno|python|python[0-9]*) b="${argv[1]:-}"; b="${b##*/}" ;; esac
    b="${b// /-}"
    [[ -n "$b" && " $LANE_VENDOR_CLIS " == *" $b "* ]] && ! _lane_standin "$1" "$pid" || continue
    name=""
    for (( i = 1; i + 1 < ${#argv[@]}; i++ )); do
      [[ "${argv[i]}" == --name ]] && { name="${argv[i + 1]//[^A-Za-z0-9@._-]/-}"; break; }
    done
    printf '%s %s %s\n' "$pid" "$b" "${name:--}"
  done
  (( seen ))
}

# How long, in seconds, a test's stand-in or the login check's probe is excused
# here and in the alert of spec 058 12.8 (nowindow-alert.inc.sh, SPL-10042).
LANE_STANDIN_MAX_S=3600

# "<start ticks> <whole seconds it has run, - when that cannot be read>" of a
# process, both - when its stat file cannot be read. Its name, the text up to
# the last ")", may hold blanks, brackets and newlines.
_lane_proc_age() {  # ROOT PID
  local up="" hz s="" age=-
  local -a st=()
  { s="$(<"$1/$2/stat")"; } 2>/dev/null || true
  read -r -a st <<<"${s##*) }"
  [[ "${st[19]:-}" =~ ^[0-9]+$ ]] || { echo "- -"; return 0; }
  { read -r up _ <"$1/uptime"; } 2>/dev/null || true
  up="${up%%.*}" hz="$(getconf CLK_TCK)"
  if [[ "$up" =~ ^[0-9]+$ && "$hz" =~ ^[1-9][0-9]*$ ]] && (( up >= st[19] / hz )); then age=$(( up - st[19] / hz )); fi
  echo "${st[19]} $age"
}

# The agents on THIS box with NO agent id (SPL-9721; owner HUM-10, t1 f11c6364
# msg 18a45213: no agent's work is hidden), as a JSON array of
# {name, vendor, window}: a vendor CLI process with no id in --name nor in
# SPOOL_AGENT_ID, that no other vendor CLI started (that one is its agent). name: its --name, else its
# tmux window's, else its CLI, a second one of the same name with -2; window:
# has it one. Read only: a session a person opened by hand is listed, never
# ended. null when the panes or the processes cannot be read. An environ that
# cannot be read proves no missing id: that process is left out, one INFO line.
# Left out too: the login check's probe, a process with SPL_LOGIN_PROBE=1, no id
# and no window (SPL-10042), while it has run for LANE_STANDIN_MAX_S or less; an
# age that cannot be read excuses nothing. Anything that sets it is hidden that
# long; only lc_probe and lc_fprobe of agent-login-cred.sh do, on the CLI alone.
# LANE_PANE_PIDS_CMD ("<pane pid> <window name>" lines) replaces tmux (tests).
spl_lane_idless_here() {
  local root="${LANE_PROC_ROOT:-/proc}" procs panes pid cli name id up win age
  local -A at=() cliof=() has=() used=()
  _lane_proc_libs
  [[ -n "${LANE_PANES_CMD:-}" && ( -z "${LANE_PROC_ROOT:-}" || -z "${LANE_PANE_PIDS_CMD:-}" ) ]] && { echo null; return 0; }
  if [[ -n "${LANE_PANE_PIDS_CMD:-}" ]]; then panes="$($LANE_PANE_PIDS_CMD 2>/dev/null)" || { echo null; return 0; }
  else spl_lane_tm; panes="$(timeout 10 "${LANE_TM[@]}" list-panes -a -F '#{pane_pid} #{window_name}' 2>/dev/null)" || { echo null; return 0; }; fi
  procs="$(_lane_vendor_procs "$root")" || { echo null; return 0; }
  while read -r pid name; do [[ -z "$pid" ]] || at[$pid]="${name:-window}"; done <<<"$panes"
  while read -r pid cli _; do [[ -z "$pid" ]] || cliof[$pid]="$cli"; done <<<"$procs"
  (( ${#cliof[@]} )) || { echo '[]'; return 0; }
  while read -r pid id; do spl_is_agent_id "$id" 2>/dev/null && has[$pid]=1; done < <(spool_proc_env_get "$root" SPOOL_AGENT_ID "${!cliof[@]}")
  while read -r pid cli name; do
    [[ -n "$pid" && -z "${has[$pid]:-}" ]] && ! spl_is_agent_id "${name%%@*}" 2>/dev/null || continue
    win="" up="$pid"
    while [[ "$up" =~ ^[0-9]+$ ]] && (( up > 1 )); do
      [[ "$up" == "$pid" || -z "${cliof[$up]:-}" ]] || continue 2
      [[ -n "$win" ]] || win="${at[$up]:-}"
      up="$(awk '$1 == "PPid:" {print $2; exit}' "$root/$up/status" 2>/dev/null)"
    done
    if [[ "$(spool_proc_environ "$root" "$pid" | tr -d '\0' | wc -c)" == 0 ]]; then
      [[ ! -d "$root/$pid" ]] || do_log "INFO the environment of $cli (pid $pid) cannot be read: not said to have no agent id" >&2
      continue
    fi
    if [[ -z "$win" && "$(spool_proc_env_get "$root" SPL_LOGIN_PROBE "$pid")" == "$pid 1" ]]; then
      read -r _ age < <(_lane_proc_age "$root" "$pid")
      [[ -d "$root/$pid" ]] || continue  # it ended meanwhile
      [[ "$age" == - ]] || (( age > LANE_STANDIN_MAX_S )) || continue
    fi
    name="${name%%@*}"; [[ "$name" != - && -n "$name" ]] || name="${win%%@*}"
    name="${name:-$cli}"; name="${name//[^A-Za-z0-9._-]/-}"; name="${name:0:40}"
    used[$name]=$(( ${used[$name]:-0} + 1 )); (( used[$name] == 1 )) || name+="-${used[$name]}"
    case "$cli" in antigravity) cli=agy ;; vibe | Vibe-CLI) cli=mistral ;; cursor-agent) cli=cursor ;; esac
    printf '%s\t%s\t%s\n' "$name" "$cli" "$win"
  done <<<"$procs" | jq -R -s -c 'split("\n") | map(select(length > 0) | split("\t") | {name: .[0], vendor: .[1], window: (.[2] != "")})'
}

# The process tokens of a BOX-0 row (SPL-9519), from the window ids WIN and
# the process ids PROCS (JSON arrays): ` pn=<n>` the agents with a CLI process,
# ` px=<ids>` those with no window, ` pw=<ids>` the windows with no process
# (each left out when empty); "" when PROCS is null (not measured). A reader
# rebuilds the process set as (live - pw) + px, and pn checks that nothing was
# cut (spl_live_agents_box).
spl_lane_proc_scope() {  # WIN PROCS
  jq -r -n --argjson w "${1:-[]}" --argjson p "${2:-null}" '
    if $p == null then "" else
      " pn=\($p | length)"
      + (($p - $w) | if length > 0 then " px=\(join(","))" else "" end)
      + (($w - $p) | if length > 0 then " pw=\(join(","))" else "" end)
    end'
}

# The load per box, as a JSON array of
# {box, here, live, busy, busy_ids, seats, seat_ids, clean_ids, mem, mem_kb, clis, cordon, src}: the
# agents live on the box NOW, split into busy (build lanes, their ids in
# busy_ids) and seats; clean_ids, from another box's BOX-0 row, are its lanes
# with `files: []` and a clean worktree (spl_lane_clean_here) (001-003 and the ids lease.conf
# names: they run the fleet, they are not build load). seat_ids: the seats running
# there, null when unknown (src rows, or a BOX-0 row at its 500-char cut, whose
# live= may have lost ids; spl_lane_seat_gone). src says where the
# live agents come from:
#   panes  this box: its tmux panes (spl_lane_live_here)
#   box    another box: its BOX-0 row younger than LANE_BOX_ROW_MAX_S, plus
#          its lanes written live after that row, minus those written done
#   rows   no such row (an older box, tmux unreadable here): the live rows of
#          the last LANE_RECENT_S (2 h; rows with no age only while the hub is
#          down), the measure before the box rows
# live = the box is up: a pane or BOX-0 source, or any such row. mem =
# MemAvailable (here /proc/meminfo, LANE_MEMINFO in the tests; another box its
# BOX-0 row), "?" unknown. clis = the vendor kinds the box can start (SPL-1649:
# here CLIS_HERE, another box the cli= of its BOX-0 row), null unknown (an older
# box, rows only): spawn-window.sh places a lane only where its kind is.
# cordon = the live cordons that box wrote, {"<box>": until_epoch} (SPL-4380:
# do_spl_box_cordon writes its marker on the orch holder's box only; here
# spl_box_cordon_active, another box the cordon= of its BOX-0 row), {} none:
# spawn-window.sh reads them on every box. The boxes: this one first, then the lease.conf
# rankings (LEASE_PRIORITY*), then any other box a row names.
# spawn-window.sh places a lane by it; the table prints it as its header.
spl_lane_load() {  # ROWS (every merged row, done and BOX-0 too) LIVE_HERE (JSON array or null) [CLIS_HERE (JSON array or null)]
  declare -F spl_is_role_seat >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  local f="${SPOOL_ROOT:-/var/spool-hub}/dispatch/lease.conf" conf_boxes="" seat_ids="" kb
  if [[ -r "$f" ]]; then
    conf_boxes="$(sed -n 's/^LEASE_PRIORITY[A-Z_]*=\([a-z0-9,-]*\)$/\1/p' "$f" | tr ',' '\n' | grep -E '^[a-z0-9][a-z0-9-]{0,31}$')"
    seat_ids="$(sed -n 's/^LEASE_\(MASTER\|FAILOVER\|ORCH\)=\([A-Za-z0-9-]*\)$/\2/p' "$f")"
  fi
  kb="$(awk '$1 == "MemAvailable:" {print $2; exit}' "${LANE_MEMINFO:-/proc/meminfo}" 2>/dev/null)"
  [[ "$kb" =~ ^[0-9]+$ ]] || kb=null
  jq -c --arg here "$LANE_BOX" --argjson herekb "$kb" --argjson herelive "${2:-null}" --argjson hereclis "${3:-null}" --arg h "$LANE_HUB_STATE" \
    --argjson herecordon "$(spl_box_cordon_active)" --argjson now "$(date +%s)" \
    --argjson max "${LANE_RECENT_S:-7200}" --argjson boxmax "${LANE_BOX_ROW_MAX_S:-3600}" --arg brid "$LANE_BOX_ROW_ID" \
    --arg conf "$conf_boxes" --arg seats "$seat_ids" --arg seatrx "^${SPL_ROLE_SEAT_RX}$" '
    ($seats | split("\n") | map(select(length > 0))) as $ids
    | def seat: test($seatrx) or (. as $a | $ids | index($a) != null);
      def gb: if . == null then "?" else (. / 104857.6 | round) as $t | "\($t / 10 | floor).\($t % 10)G" end;
      def field($k): [capture($k + "=(?<v>[^ ]*)")][0].v // "";
    [.[] | select(.agent_id == $brid and .state == "live" and .age_s >= 0 and .age_s < $boxmax)] as $reports
    | [.[] | select(.agent_id != $brid)] as $lanes
    | [$lanes[] | select(.state == "live" and ((.age_s >= 0 and .age_s < $max) or (.age_s < 0 and $h != "ok")))] as $recent
    | ([$here] + ($conf | split("\n")) + [$recent[].agent_box] + [$reports[].agent_box] | map(select(length > 0))) as $all
    | reduce $all[] as $b ([]; if index($b) then . else . + [$b] end)
    | map(. as $b
        | ([$reports[] | select(.agent_box == $b)] | sort_by(.age_s) | first) as $rep
        | (if $b == $here and $herelive != null then {src: "panes", ids: $herelive, kb: $herekb, clis: $hereclis}
           elif $rep != null then
             [$lanes[] | select(.agent_box == $b and .age_s >= 0 and .age_s < $rep.age_s)] as $since
             | {src: "box",
                ids: (($rep.scope | field("live") | split(",") | map(select(length > 0)))
                      + [$since[] | select(.state == "live") | .agent_id]
                      - [$since[] | select(.state == "done") | .agent_id]),
                clean: (($rep.scope | field("clean") | split(",") | map(select(length > 0)))
                        - [$since[] | .agent_id]),
                kb: ($rep.scope | field("mem_kb") | if test("^[0-9]+$") then tonumber else null end),
                clis: ([$rep.scope | capture("(^| )cli=(?<v>[^ ]*)")][0].v
                       | if . == null then null else split(",") | map(select(test("^[a-z]+$"))) end),
                cordon: ($rep.scope | field("cordon") | split(",")
                         | map(capture("^(?<b>[a-z0-9][a-z0-9-]{0,31}):(?<u>[0-9]{1,12})$") | {(.b): (.u | tonumber)})
                         | add // {} | with_entries(select(.value > $now)))}
           else {src: "rows", ids: [$recent[] | select(.agent_box == $b) | .agent_id], kb: (if $b == $here then $herekb else null end),
                 clis: (if $b == $here then $hereclis else null end)}
           end) as $x
        | ($x.ids | unique) as $u
        | {box: $b, here: ($b == $here), live: ($x.src != "rows" or ($u | length) > 0),
           busy: ([$u[] | select(seat | not)] | length), busy_ids: [$u[] | select(seat | not)], seats: ([$u[] | select(seat)] | length),
           seat_ids: (if $x.src == "panes" or ($x.src == "box" and ($rep.scope | length) < 500) then [$u[] | select(seat)] else null end),
           clean_ids: ($x.clean // []), mem: ($x.kb | gb), mem_kb: $x.kb, clis: $x.clis,
           cordon: (if $b == $here then $herecordon else $x.cordon // {} end), src: $x.src})' <<<"$1"
}

# Which box hosts which customer workspace (SPL-10382, spec 159 5.3), from the
# ws= of every BOX-0 row (ws_lane_report), however old: [{box, age_s, ws:
# {"<ws_lane_hash>": "y|n|?"}, unread}]. ws null = unknown: an older box, or a
# ws= that does not read or that the 500-char cut hit; unread = the box could
# not read every claim. A box with no entry is unknown too. Beside the load, not
# in it: a box in the load is taken as up by its readers, and an old row is not.
spl_lane_hosts() {  # ROWS
  jq -c --arg brid "$LANE_BOX_ROW_ID" '
    [.[] | select(.agent_id == $brid and .state == "live" and .age_s >= 0)] | group_by(.agent_box)
    | map(min_by(.age_s)
        | ([(.scope // "") | capture("(^| )ws=(?<v>[^ ]+) ")][0].v // "" | if . == "-" then [] else split(",") end) as $w
        | (.scope // "" | test("(^| )ws=- ") or ($w | length > 0 and all(test("^([0-9a-f]{12}:[yn?]|[?])$")))) as $ok
        | {box: .agent_box, age_s, ws: (if $ok then [$w[] | select(. != "?") | split(":") | {(.[0]): .[1]}] | add // {} else null end),
           unread: ($ok and ($w | index(["?"]) != null))})' <<<"$1"
}

# Publish THIS box's load as its BOX-0 row, so the other boxes read real
# activity, free memory, its active CI runner jobs (ci=<N>,
# lib/bash/funcs/spl-box-ci.func.sh) and its vendors' weekly usage (wk=,
# lib/bash/funcs/spl-box-quota.func.sh) here. Only in a fleet, with the hub
# answering and the panes read; at most once per LANE_BOX_ROW_S (300 s), but at
# once when the CI job count or the cordons this box wrote (cordon=, SPL-4380)
# changed. Best effort: a refusal is one line on
# stderr, never the map's exit code; every write leaves a line in a file (_lane_box_trace).
# _lane_lm_key " acct=x lm=backup" -> "acct=x+lm=backup" ("-" for none): the
# row's login fields as the change check above reads them back.
_lane_lm_key() { local k; k="$(xargs <<<"$1" | tr ' ' '+')"; echo "${k:--}"; }

spl_lane_box_report() {  # ROWS LIVE_HERE LOAD
  [[ "$LANE_MODE" == hub && "$LANE_HUB_STATE" == ok && "${2:-null}" != null ]] || return 0
  local age was ci scope out id wk wkr wka="" b cordon wascordon lm waslm hw washw pt noid gw ws
  ci="$(spl_box_ci_jobs)"
  declare -F spl_claude_login_wk >/dev/null ||
    source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-claude-login.func.sh"
  # acct=<own label> [lm=backup] (SPL-5695): the peer finds its backup's % by label
  lm="$(spl_claude_login_scope)"
  cordon="$(jq -r --arg b "$LANE_BOX" '.[] | select(.box == $b) | .cordon // {} | to_entries | map("\(.key):\(.value)") | join(",")' <<<"$3")"
  # hw=<ACTION>:<pct>@<at> (SPL-9075): the cached governor reading, published
  # at once when its ACTION changed (spl-box-hwload.func.sh)
  declare -F spl_box_hwload_scope >/dev/null ||
    source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-box-hwload.func.sh"
  hw="$(spl_box_hwload_scope)"
  # gw=<n> (SPL-9951): the gate runs waiting for a slot here
  declare -F spl_box_gate_line >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-box-gate-line.func.sh"
  gw="$(spl_box_gate_line)"
  read -r age was wascordon waslm washw < <(jq -r --arg id "$LANE_BOX_ROW_ID" --arg b "$LANE_BOX" \
    '[.[] | select(.agent_id == $id and .agent_box == $b and .state == "live")] | min_by(.age_s)
     | if . == null then "-1 - - - -" else "\(.age_s) \((.scope // "") | [capture("(^| )ci=(?<n>[0-9]+)")][0].n // "0") \((.scope // "") | [capture("(^| )cordon=(?<v>[^ ]*)")][0].v // "-") \((.scope // "") | [scan("(?:^| )((?:acct|lm)=[^ ]*)")] | map(.[0]) | join("+") | if . == "" then "-" else . end) \((.scope // "") | [capture("(^| )hw=(?<v>[A-Z_]+)")][0].v // "-")" end' <<<"$1")
  [[ "$age" =~ ^[0-9]+$ ]] && (( age < ${LANE_BOX_ROW_S:-300} )) && [[ "$was" == "$ci" && "$wascordon" == "${cordon:--}" && "$waslm" == "$(_lane_lm_key "$lm")" ]] &&
    [[ "$washw" == "$(sed -E 's/^ hw=([A-Z_]+):.*/\1/; s/^$/-/' <<<"$hw")" ]] && return 0
  declare -F spl_box_quota_here >/dev/null ||
    source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-box-quota.func.sh"
  # on a backup Claude login (SPL-5695) wk= carries the ACTIVE login's %
  wk="$(spl_claude_login_wk "$(spl_box_quota_known)")"
  wkr="$(spl_box_quota_wkr)"
  # SPL-7104: no claude reading while the usage endpoint refuses this box ->
  # a peer's on the same login (spl_box_quota_borrow), so every pick reads it;
  # wka=claude:<account key> (own login only) lets the peers borrow this one
  if [[ ",$wk" != *",claude:"* ]] && b="$(spl_box_quota_borrow "$1" "$LANE_BOX_ROW_ID" "$LANE_BOX")" && [[ -n "$b" ]]; then
    wk="${b%%~*}${wk:+,$wk}"; wkr="claude:peer:${b##*~}${wkr:+,$wkr}"
  fi
  [[ ",$wk" == *",claude:"* && "$lm" != *lm=backup* ]] && wka="$(spl_box_quota_acct)" && [[ -n "$wka" ]] && wka="claude:$wka"
  # ci=<N> only while N > 0, gw=<n> left out when it cannot be read, cli=<kinds> ("-" none, left out when unknown)
  # wk=<kind>:<pct>[@<reset>],... (left out when never measured) and cordon=<box>:<until>,...
  # (left out when none), wkr=<kind>:<source>:<read at>,... with wk=,
  # wka=claude:<account key> with a claude wk= (SPL-7104), before live=: the cut below never drops them
  # ws= (SPL-10382): always written, a row without it is an older box
  declare -F ws_lane_report >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/ws-lane-user.inc.sh"
  ws="$(ws_lane_report 2>/dev/null)"
  # pn= / px= / pw= (SPL-9519): the CLI processes, for do_spl_live_agents on the other boxes
  local clis_lazy=null
  [[ "${_LANE_CLIS_LAZY:-0}" == 1 ]] && clis_lazy="$(spl_lane_clis_here)"
  pt="$(spl_lane_proc_scope "$2" "$(spl_lane_procs_here)")"
  # noid=<vendor>:<name>:<w|n>,... (SPL-9721): the agents with no id, w = in a
  # tmux window, for the hub's Lanes view (spec 153 3.41.4); left out when none
  noid="$(spl_lane_idless_here | jq -r 'if . == null or length == 0 then "" else
    " noid=" + (map("\(.vendor):\(.name):\(if .window then "w" else "n" end)") | join(",")) end')"
  scope="$(jq -r --arg b "$LANE_BOX" --argjson ids "$2" --argjson clis_lazy "${clis_lazy:-null}" --arg ci "$ci" --arg wk "$wk" --arg wkr "$wkr" --arg wka "$wka" --arg cordon "$cordon" --arg lm "$lm" --arg hw "$hw" --arg gw "$gw" --arg pt " ws=${ws:-?}$pt$noid" \
    '.[] | select(.box == $b) | (if $clis_lazy != null then $clis_lazy else .clis end) as $cl | "mem_kb=\(.mem_kb // "?")\(if $ci == "0" then "" else " ci=\($ci)" end)\(if $gw == "" then "" else " gw=\($gw)" end)\(
      if $cl == null then "" elif ($cl | length) == 0 then " cli=-" else " cli=\($cl | join(","))" end)\(
      if $wk == "" then "" else " wk=\($wk)" end)\(if $wk == "" or $wkr == "" then "" else " wkr=\($wkr)" end)\(
      if $wka == "" then "" else " wka=\($wka)" end)\(if $cordon == "" then "" else " cordon=\($cordon)" end)\($lm)\($pt)\($hw) live=\($ids | join(","))"' <<<"$3")"
  scope="${scope:0:500}"
  # whole ids only: a cut one could name a shorter id that is not clean
  for id in $(spl_lane_clean_here "$1" "$2"); do
    (( ${#scope} + ${#id} + 8 <= 500 )) || break
    if [[ "$scope" == *" clean="* ]]; then scope+=",$id"; else scope+=" clean=$id"; fi
  done
  out="$(spl_lane_hub --fleet "$LANE_FLEET" --agent "$LANE_BOX_ROW_ID" --box "$LANE_BOX" --scope "$scope" --state live 2>&1)" ||
    { do_log "INFO the load of $LANE_BOX was not published ($LANE_BOX_ROW_ID@$LANE_BOX): $(tail -1 <<<"$out")" >&2; _lane_box_trace refused "$scope" "$2"; return 0; }
  _lane_box_trace published "$scope" "$2"
}

# One line per BOX-0 write (SPL-9245) in <LANE_ALERT_DIR, default <spool
# root>/dispatch>/lane-map.box-report.<box>.log: the UTC time, published or
# refused, and the ids it names, read back from the sent SCOPE. Before, a
# success left nothing, so nobody could tell afterwards whether a report had
# named a missing agent. A live= list the 500-char cut shortened says CUT and how
# many run. A file, not stderr: callers read the map with 2>&1. Past 1 MiB (a
# week or more) it becomes .1, under a lock. Best effort, always 0.
_lane_box_trace() {  # published|refused SCOPE LIVE_HERE (JSON array)
  local f sent all cut=""
  f="${LANE_ALERT_DIR:-${SPOOL_ROOT:-/var/spool-hub}/dispatch}/lane-map.box-report.$LANE_BOX.log"
  sent="$(sed -nE 's/^(.* )?live=([^ ]*).*$/\2/p' <<<"$2")"
  all="$(jq -r 'join(",")' <<<"$3")"
  [[ "$sent" == "$all" ]] || cut=" CUT at 500 chars, $(jq length <<<"$3") run here"
  {
    mkdir -p "${f%/*}" && (
      flock -w 2 9 || exit 0
      (( $(stat -c %s "$f" 2>/dev/null || echo 0) < 1048576 )) || mv -f "$f" "$f.1"
      printf '%s %s live=%s%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" "${sent:--}" "$cut" >>"$f"
      chmod 0664 "$f" "$f.lock"
    ) 9>>"$f.lock"
  } 2>/dev/null
  return 0
}

# The BOX-0 row without a spawn (c-615): the lane map runs only on spawns
# and checks, so a box that spawned nothing for an hour aged past
# LANE_BOX_ROW_MAX_S and read `(no live row)` on every other box, its live
# lanes invisible. The box-stats cron calls this every 5 min: one hub read,
# then spl_lane_box_report as the map writes it (same row, same LANE_BOX_ROW_S
# rate limit). Needs spl_lane_init first. Best effort, always 0. LANE_REFRESH_ROWS:
# the rows it read, "" for none (spl_lane_compare_tick reads them).
spl_lane_box_refresh() {  # LIVE_HERE (JSON array or null)
  LANE_REFRESH_ROWS=""
  [[ "$LANE_MODE" == hub && "${1:-null}" != null ]] || return 0
  local hub_json rows
  # live rows only, as the map reads them (SPL-9286: every row is over 1 MiB)
  hub_json="$(spl_lane_hub --fleet "$LANE_FLEET" --state live 2>/dev/null)" && jq -e '.lanes | type == "array"' >/dev/null 2>&1 <<<"$hub_json" ||
    { do_log "INFO the hub did not answer: the BOX-0 row of $LANE_BOX was not refreshed" >&2; return 0; }
  LANE_HUB_STATE=ok
  rows="$(spl_lane_merge "$hub_json" '[]')" || return 0
  # shellcheck disable=SC2034 # read by do_post_box_stats
  LANE_REFRESH_ROWS="$rows"
  spl_lane_box_report "$rows" "$1" "$(spl_lane_load "$rows" "$1" "$(spl_lane_clis_here)")"
}

# This box's hardware sample for the hub's history (rdb 0117), posted by
# do_post_box_stats every 5 min from the box-stats cron (the lane map runs only
# on spawns and checks, so its BOX-0 tick is no clock; that cron also keeps the
# BOX-0 row fresh, spl_lane_box_refresh).
# As one JSON object: /proc/loadavg (LANE_LOADAVG), nproc
# (LANE_NPROC), /proc/meminfo (LANE_MEMINFO), the live agent count and the
# disks (spl_lane_box_disks). Fails when load, cpus or memory cannot be read,
# so nothing half-read is sent; unreadable disks are [].
spl_lane_box_sample() {  # LIVE_HERE (JSON array)
  local l1 l5 l15 cpus mem total avail swap disks
  read -r l1 l5 l15 _ 2>/dev/null <"${LANE_LOADAVG:-/proc/loadavg}" || return 1
  cpus="${LANE_NPROC:-$(nproc 2>/dev/null)}"
  mem="$(awk '$1 ~ /^(MemTotal|MemAvailable|SwapTotal|SwapFree):$/ {v[$1] = $2}
    END {if (("MemTotal:" in v) && ("MemAvailable:" in v)) print v["MemTotal:"], v["MemAvailable:"], v["SwapTotal:"] - v["SwapFree:"]}' \
    "${LANE_MEMINFO:-/proc/meminfo}" 2>/dev/null)"
  [[ "$l1 $l5 $l15" =~ ^[0-9.]+\ [0-9.]+\ [0-9.]+$ && "$cpus" =~ ^[0-9]+$ && "$mem" =~ ^[0-9]+\ [0-9]+\ -?[0-9]+$ ]] || return 1
  read -r total avail swap <<<"$mem"
  (( swap < 0 )) && swap=0
  disks="$(spl_lane_box_disks)"
  jq -n -c --arg b "$LANE_BOX" --argjson l1 "$l1" --argjson l5 "$l5" --argjson l15 "$l15" --argjson c "$cpus" \
    --argjson t "$total" --argjson a "$avail" --argjson s "$swap" --argjson ids "${1:-[]}" --argjson d "$disks" \
    '{box: $b, load1: $l1, load5: $l5, load15: $l15, cpus: $c, mem_total_kb: $t, mem_avail_kb: $a,
      swap_used_kb: $s, agents_live: ($ids | length), disks: $d}'
}

# The real filesystems as [{mount, total_kb, avail_kb, used_kb}] (rdb 0121):
# POSIX df in kB minus the memory, image and EFI-variable mounts, one row per mount, at
# most 16 (the hub's cap), under a timeout (a hung network mount must not hold
# the tick). used_kb is df's Used: df's Use% is used / (used + avail), and
# total - avail would also count the root-reserved blocks (c-542: sat / read
# 47% for df's 45%); a row whose Used is not a number goes without it.
# LANE_DF_CMD replaces df in the tests. [] when df prints nothing usable.
spl_lane_box_disks() {
  local out
  if [[ -n "${LANE_DF_CMD:-}" ]]; then out="$($LANE_DF_CMD 2>/dev/null)"
  else out="$(timeout 10 df -kP -x tmpfs -x devtmpfs -x overlay -x squashfs -x efivarfs 2>/dev/null)"; fi
  awk 'NR > 1 && $2 ~ /^[0-9]+$/ && $4 ~ /^[0-9]+$/ {
         m = $6; for (i = 7; i <= NF; i++) m = m " " $i
         u = ($3 ~ /^[0-9]+$/) ? $3 : ""
         if (m ~ /^\// && !(m in seen)) { seen[m] = 1; printf "%s\t%s\t%s\t%s\n", m, $2, $4, u } }' <<<"$out" |
    head -n 16 | jq -R -s -c 'split("\n") | map(select(length > 0) | split("\t")
      | {mount: .[0], total_kb: (.[1] | tonumber), avail_kb: (.[2] | tonumber)}
        + (if (.[3] // "") == "" then {} else {used_kb: (.[3] | tonumber)} end))'
}

# The lanes live on THIS box (LIVE_HERE) whose row has `files: []` and whose
# worktree here is clean (spl_lane_wt_changes prints nothing): they edit
# nothing, so --check on the other boxes need not call them unknown. One id
# per line. A lane whose worktree is not found here is not clean.
spl_lane_clean_here() {  # ROWS LIVE_HERE (JSON array)
  local scan
  scan="$(spl_lane_wt_scan "$(jq -c --arg b "$LANE_BOX" --argjson ids "${2:-[]}" \
    '[.[] | select(.state == "live" and .agent_box == $b and (.files | length) == 0 and (.agent_id as $a | $ids | index($a)) != null)]' <<<"$1")")"
  jq -r 'to_entries[] | select(.value | length == 0) | .key' <<<"$scan"
}

# The worktree of lane ID here: <top>-wt/<ID> of a LANE_REPO_DIRS repo, or
# <repo>-wt/<ID> beside it for the row's REPO, or <root>/<ID> under this
# box's cnf lane root of that top (spl_lane_wt_roots, SPL-8353). Fails when
# there is none. TOPS (spl_lane_repo_tops' lines) is read when not given: a
# scan passes it once, not two git calls per worktree (perf p8-04).
spl_lane_wt_dir() {  # ID REPO [TOPS]
  local top d r tops
  if (( $# >= 3 )); then tops="$3"; else tops="$(spl_lane_repo_tops)"; fi
  for top in $tops; do
    for d in "${top}-wt/$1" ${2:+"$(dirname "$top")/$2-wt/$1"}; do
      [[ -e "$d/.git" ]] && { printf '%s\n' "$d"; return 0; }
    done
    spl_lane_wt_roots "$top"
    while IFS= read -r r; do
      [[ -n "$r" && -e "$r/$1/.git" ]] && { printf '%s\n' "$r/$1"; return 0; }
    done <<<"${_SPL_LANE_WT_ROOTS[$top]}"
  done
  return 1
}

# The paths a worktree changes, one per line: its commits not on the
# default branch (origin/HEAD, else origin/master or origin/main), its
# uncommitted edits and its untracked files. Fails when git cannot tell.
spl_lane_wt_changes() {  # WT
  local base b out
  base="$(git -C "$1" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)"
  for b in origin/master origin/main; do
    [[ -z "$base" ]] && git -C "$1" rev-parse -q --verify "$b^{commit}" >/dev/null 2>&1 && base="$b"
  done
  [[ -n "$base" ]] || return 1
  out="$(timeout 20 git -C "$1" diff --name-only "$base...HEAD" && timeout 20 git -C "$1" diff --name-only HEAD &&
    timeout 20 git -C "$1" ls-files --others --exclude-standard)" || return 1
  sort -u <<<"$out" | sed '/^$/d'
}

# {"<id>": [changed paths, at most 200]} for the rows of this box in ROWS
# (a JSON array) whose worktree is here; a lane git cannot read is left out.
# The repo tops are read once; the worktrees' git reads run LANE_WT_JOBS
# (default 8) at a time, each into its own file, joined in the rows' order
# (perf p8-04: 26 worktrees were 52 repo_tops calls and 78 git reads in turn).
# It waits on its own workers' pids only, never a bare `wait` / `wait -n`:
# under ./run those also wait on run.sh's two log tees, which live until the
# action exits, so the scan hung forever (SPL-5519).
# The body is a subshell with its own EXIT trap, so the temp dir goes on every
# exit, an INT or a TERM too, and a caller's traps are left as they were
# (SPL-5624: an interrupted scan left a /tmp/tmp.* dir behind). A subshell
# drops a finished job it did not wait on from its job table, and `wait -n`
# then says "no such job" for it and keeps it in the pool, so a worker that
# is gone (kill -0 fails: reaped) leaves `running` before each wait.
spl_lane_wt_scan() (  # ROWS
  local id repo wt top tops tmp="" n=0 i j done_pid wt_rows=() wt_ids=() pids=() running=()
  trap '[[ -z "$tmp" ]] || rm -rf "$tmp"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  tops="$(spl_lane_repo_tops)"
  for top in $tops; do spl_lane_wt_roots "$top"; done  # once here, not in each lane's subshell
  tmp="$(mktemp -d)" || exit 1
  mapfile -t wt_rows < <(jq -r --arg b "$LANE_BOX" '.[] | select(.agent_box == $b) | [.agent_id, .repo] | @tsv' <<<"$1")
  for i in "${wt_rows[@]}"; do
    IFS=$'\t' read -r id repo <<<"$i"
    wt="$(spl_lane_wt_dir "$id" "$repo" "$tops")" || continue
    n=$((n + 1)); wt_ids[n]="$id"
    if (( ${#running[@]} >= ${LANE_WT_JOBS:-8} )); then
      done_pid=""
      for j in "${!running[@]}"; do kill -0 "${running[j]}" 2>/dev/null || unset 'running[j]'; done
      (( ${#running[@]} == 0 )) || wait -n -p done_pid "${running[@]}"
      [[ -n "$done_pid" ]] || running=()
      for j in "${!running[@]}"; do [[ "${running[j]}" == "$done_pid" ]] && unset 'running[j]'; done
    fi
    { spl_lane_wt_changes "$wt" >"$tmp/$n.out" && : >"$tmp/$n.ok"; } &
    pids+=("$!") running+=("$!")
  done
  (( ${#pids[@]} == 0 )) || wait "${pids[@]}"
  for ((i = 1; i <= n; i++)); do
    [[ -e "$tmp/$i.ok" ]] || continue
    jq -R -s -c --arg id "${wt_ids[i]}" '{($id): (split("\n") | map(select(length > 0)) | .[0:200])}' <"$tmp/$i.out"
  done | jq -s -c 'add // {}'
)

# One line per box above the table, e.g. `BOX box-a (here)  busy 8  seats 1  mem 12.3G`;
# a box read from its rows (no BOX-0 row) says so.
spl_lane_load_header() {
  jq -r '.[] | "BOX \(.box)\(if .here then " (here)" else "" end)  busy \(.busy)  seats \(.seats)  mem \(.mem)\(if .live | not then "  (no live row)" elif .src == "rows" then "  (rows < 2h)" else "" end)"' <<<"$1"
}

# Exit 3 when a live lane of another agent lists a path that overlaps one in
# LANE_CHECK (one is the other, or contains it at a / boundary). A trailing
# `/*` or `/**` (a row written as `internal/store/*`) is that directory: as a
# literal it matched nothing, so a file under it read free.
# A build lane of another agent, live on its box NOW (busy_ids of the load:
# its pane here, its box's BOX-0 row there, else its row younger than 2 h),
# with `files: []` cannot say `owned`, so `free` would be a guess (two
# near-collisions, 2026-10-10). Such a lane:
#   - worktree on this box: its changed paths (spl_lane_wt_changes) stand in
#     for its files, an overlap is exit 3 `... (changed in its worktree; no
#     files recorded)`; a clean worktree edits nothing and does not count
#   - on another box: not counted when that box's BOX-0 row lists it clean
#   - else exit 4, one `unknown: <ID>@<box> <branch> ...` line per lane
#     instead of `free`; a caller that reads any non-zero as taken stays safe
# Seats (001-003, lease.conf ids) run the fleet and never count; nor do old
# `live` rows with no pane.
# A subshell body with its own EXIT trap: the scan's file goes on an INT or a
# TERM mid-scan too, and a caller's traps stay (SPL-5624).
spl_lane_check() (  # ROWS LOAD (spl_lane_load)
  local rows="$1" load="${2:-[]}" cand hits unknown chf=""
  trap '[[ -z "$chf" ]] || rm -f "$chf"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  cand="$(jq -c --arg me "${LANE_AGENT:-}" --argjson load "$load" '
    [.[] | select(.state == "live" and .agent_id != $me and (.files | length) == 0) as $l
     | select(any($load[]; .box == $l.agent_box and ((.busy_ids // []) | index($l.agent_id)) != null))]' <<<"$rows")"
  chf="$(mktemp)" || return 1
  spl_lane_wt_scan "$cand" >"$chf" || echo '{}' >"$chf"
  rows="$(jq -c --slurpfile ch "$chf" --arg here "$LANE_BOX" '
    map(if .state == "live" and (.files | length) == 0 and .agent_box == $here and $ch[0][.agent_id] != null
        then .files = $ch[0][.agent_id] | .from_wt = true else . end)' <<<"$rows")"
  hits="$(jq -r --arg me "${LANE_AGENT:-}" --arg want "$LANE_CHECK" '
    def norm: sub("^\\./"; "") | sub("(/+\\*{1,2})+/*$"; "") | sub("/+$"; "");
    def over($a; $b): $a == $b or ($a | startswith($b + "/")) or ($b | startswith($a + "/"));
    ($want | split(",") | map(norm) | map(select(length > 0))) as $w
    | .[] | select(.state == "live" and .agent_id != $me) as $l
    | $l.files[] | norm as $f
    | $w[] | select(over(.; $f))
    | "\(.) owned by \($l.agent_id)@\($l.agent_box) \($l.branch)\(if $l.from_wt then " (changed in its worktree; no files recorded)" else "" end)"' <<<"$rows" | sort -u)"
  unknown="$(jq -r --slurpfile ch "$chf" --arg here "$LANE_BOX" --argjson load "$load" '
    .[] | select((.agent_box == $here and $ch[0][.agent_id] != null) | not) as $l
    | select(any($load[]; .box == $l.agent_box and ((.clean_ids // []) | index($l.agent_id)) != null) | not)
    | "unknown: \(.agent_id)@\(.agent_box) \(.branch) has no files recorded; ask it or read its brief"' <<<"$cand" | sort -u)"
  if [[ "$LANE_HUB_STATE" == unreachable ]]; then
    do_log "WARN the collision check saw this machine only (the hub did not answer)"
    spl_lane_local_only_line
  fi
  if [[ -n "$hits" ]]; then
    printf '%s\n' "$hits"
    do_log "WARN $(wc -l <<<"$hits") path(s) overlap another live lane: keep the new scope disjoint, or talk to that agent first"
    return 3
  fi
  if [[ -n "$unknown" ]]; then
    printf '%s\n' "$unknown"
    do_log "WARN no live lane lists $LANE_CHECK, but $(wc -l <<<"$unknown") live lane(s) record no files: their scope is unknown, not free"
    return 4
  fi
  if [[ "$LANE_HUB_STATE" == unreachable ]]; then
    do_log "WARN no lane on THIS machine owns $LANE_CHECK; the other machines were not read: not free (exit 5)"
    return 5
  fi
  echo free
  do_log "INFO no live lane of another agent owns $LANE_CHECK"
)
