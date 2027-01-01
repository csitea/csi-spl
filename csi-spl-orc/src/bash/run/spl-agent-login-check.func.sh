#!/bin/bash
#------------------------------------------------------------------------------
# @description The agent login self-heal (owner HUM-10, 2026-10-11: "it has one
# @description script to execute"): ONE action, the same on every box, run by
# @description the box cron every minute (row agent-login-check of
# @description cnf/box-crons/box-crons.manifest, do_install_box_crons). A tick:
# @description   1. scan: every live claude agent of the identity map whose pane
# @description      footer shows a dead login ("Login expired", "Please run
# @description      /login") or a usage-limit screen ("hit your ... limit") AND
# @description      whose transcript's last answer is an API error is STUCK.
# @description   2. probe: `claude -p` as the agent user (agent-login-cred.sh
# @description      probe): ok | expired | limited | unknown. Every
# @description      LOGIN_PROBE_EVERY s (300), and at once when a pane is stuck.
# @description   3. peers (SPOOL_LOGIN_PEERS in box.env, "<tag>=<ssh dest>,...",
# @description      set with box-config.sh; empty = none): the box that names
# @description      peers is the ONE refresher. When its credential's sha
# @description      prefix differs from a peer's and it probes ok here, it is
# @description      pushed (temp + mv, the old one kept as .bak-login-<UTC>,
# @description      mode 600; a peer with SPOOL_LOGIN_RENEW=0 in its box.env
# @description      drops the renewal token from it, SPL-9559, so the two are
# @description      compared by the login's id). A peer's is never overwritten
# @description      by an older one. The refresher PULLS a peer's differing
# @description      credential that probes ok there, once per tick (the same
# @description      temp + mv, .bak-login-<UTC>, mode 600), then re-probes,
# @description      when this box probes expired (10-14: refresher expired,
# @description      peer live, 5 lanes stopped), or when this box probes ok
# @description      and the peer's is NEWER (10-25: a peer's renewal killed
# @description      the older copy here at its next refresh, 4 panes on
# @description      "Login expired"). A newer peer credential that does not
# @description      work there, or one with the same expiry, is reported
# @description      only. It pulls because the refresher can ssh its peers,
# @description      a peer may not reach it (NAT). Limited = no copy, alert
# @description      only.
# @description   3a. early renew (SPL-7898), first in the tick, on the refresher
# @description      only: when this box's credential expires in under
# @description      LOGIN_RENEW_LEAD_MIN (20) minutes it is renewed at once in
# @description      a throwaway copy (agent-login-cred.sh renew), written
# @description      here, and pushed to the peers in the same tick, so every
# @description      box holds the new login before any claude reaches its own
# @description      ~5 min refresh window (12-13 17:00Z and 12-14 00:55Z: the
# @description      refresher renewed inside that window, its push landed
# @description      2.5 and 14.7 min later, and the peer's own claude refreshed
# @description      with the rotated token and died). It holds the CLI's own
# @description      refresh lock, so no live claude uses the same renewal token
# @description      (SPL-9237). A try that did not use the token (rc 3) is
# @description      repeated at the next tick; any other is the only one for
# @description      its credential: it warns and the vendor's own refresh
# @description      decides. Every try and its end is a "renew login-check@"
# @description      line of cron.log, with its time.
# @description   4. repair, only while the probe says ok: stop each stuck
# @description      agent - its pane (and the wrapper that would relaunch
# @description      claude in it), then ITS OWN claude pid (TERM, KILL after
# @description      LOGIN_STOP_WAIT s) - then do_spl_agent_identity_restore
# @description      for that seat alone, seat by seat, at most once per tick.
# @description      A seat is stopped only when the restore can bring it back
# @description      (session, worktree, adapter, transcript) and it is still
# @description      stuck at the moment of the stop; a seat restored, or whose
# @description      claude started, under the cool-down (cnf
# @description      env.box.login_check.cooldown_min, 10 min) ago is left
# @description      alone. No /login step (owner a7499dc2). A dead login on
# @description      disk is never restored into.
# @description   5. expiry (spec 132 section 3): this box's credential sample
# @description      goes to <state>/cred.log when it changed ("<UTC> <sha12>
# @description      <expiresAt ms> peers=<n>", read by do_spl_agent_login_proof),
# @description      and an expiry under LOGIN_EXPIRY_WARN_MIN (60) minutes,
# @description      not renewed, is an early warning: the refresher is silent.
# @description   6. alert: one spool message to the dispatch lease holder with
# @description      the counts before and after, when it acted or when a
# @description      problem first shows (deduplicated by its state: an early
# @description      warning once per credential, an unreachable peer once).
# @description Never prints credential content: sha256 prefixes (12) only.
# @description   7. post-renewal probe (SPL-8162): when this box's credential
# @description      sha12 differs from the one the last probe saw and the probe
# @description      says ok, do_spl_post_renewal_probe starts detached (every
# @description      seat checked, the dead and stuck restarted); PROBE_VIA=claude,
# @description      or shell while the Auth Replicator's own checker claude
# @description      runs (its checker.lock held) or the sha is the one it
# @description      fetched (fetched.sha): never two claudes for one renewal.
# @description      The first sha seen is recorded only.
# @description   8. the Auth Replicator at once (SPL-10026), on a box with its role
# @description      (home, login-replica) that the hub trusts: a renewal of 3a
# @description      starts one publish tick after the push to the peers; a probe
# @description      that says expired starts one fetch tick, at most one a
# @description      minute. Both detached, through the cron rows' own scripts,
# @description      logs and lock; the 5-minute rows go on as before.
# @description Each tick writes its state dir to <wd>/login-state.dir (SPL-9185),
# @description where a watchdog run from a private clone finds the probe.
# @description A healthy box: 0 actions, one summary line. One tick at a time
# @description (flock). Dry run unless DRY_RUN=0: plans, probes, no change.
# @param DRY_RUN (optional) - 1 (default) or 0
# @param LOGIN_PROBE_EVERY (optional) - s between probes on a healthy box, default 300 (0 = every tick); a changed credential re-probes at once
# @param LOGIN_STOP_WAIT (optional) - s a stopped claude gets before KILL, default 15
# @param LOGIN_COOLDOWN_MIN (optional) - minutes a just restored or started seat is left alone; default cnf env.box.login_check.cooldown_min (10)
# @param LOGIN_STATE_DIR (optional) - default <SPL_VAR_APP_DIR>/agent-login-check
# @param   (SPL_VAR_APP_DIR, spl_run_paths); the tick fails when neither is known
# @param LOGIN_PEERS (optional) - overrides SPOOL_LOGIN_PEERS of box.env
# @param LOGIN_RENEW_LEAD_MIN (optional) - the refresher renews its login this many minutes before its expiry, default 20 (0 = off)
# @param LOGIN_ALERT_TO (optional) - default the dispatch lease holder
# @param LOGIN_EXPIRY_WARN_MIN (optional) - early warning under this many minutes to expiry, default 60 (0 = off)
# @param LOGIN_PROBE_KICK_CMD (optional) - tests: replaces the detached start of the post-renewal probe, gets PROBE_VIA as $1
# @param LOGIN_REPLICA_KICK_CMD (optional) - tests: replaces the detached start of an Auth Replicator tick, gets publish|fetch as $1
# @param AUTH_REPLICA_STATE_DIR (optional) - the Auth Replicator's state dir (its checker.lock, fetched.sha and untrusted mark), default <SPL_VAR_APP_DIR>/auth-replica
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param WD_STATE_DIR (optional) - the watchdog dir whose login-state.dir gets this tick's state dir (SPL-9185), default ${LEASE_DIR:-$SPOOL_ROOT/dispatch}/wd
# @example ./run -a do_spl_agent_login_check
# @example DRY_RUN=0 ./run -a do_spl_agent_login_check
#------------------------------------------------------------------------------
# _lc_deps: spl_role_seat, the role seat ids in their live vendor letter
# (SPL-1695), sourced on the first call, not at source time, so the ./run
# loader keeps this file lazy (spec 027, p7-04)
_lc_deps() {
  declare -F spl_role_seat >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../features/spawn-agents/lib/spool-env.inc.sh"
}

# _lc_foot_re login|limit: the footer regex of a pane stuck on an expired
# login or a hit limit; spl_wd_login_human reads the login one too
_lc_foot_re() {
  case "$1" in
    login) printf '%s' 'login expired|please run /login|oauth (session|token) (has )?expired|could not be refreshed' ;;
    limit) printf '%s' '(you[^[:space:]]* )?hit your ([a-z]+ )?limit|usage limit reached' ;;
  esac
}

do_spl_agent_login_check() {
  local dry="${DRY_RUN:-1}" every="${LOGIN_PROBE_EVERY:-300}" wait="${LOGIN_STOP_WAIT:-15}"
  _lc_deps
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  [[ "$every" =~ ^[0-9]+$ && "$wait" =~ ^[0-9]+$ ]] || { do_log "FATAL LOGIN_PROBE_EVERY and LOGIN_STOP_WAIT must be seconds"; return 1; }
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
  local feat="$PROJ_PATH/src/bash/features/spawn-agents"
  # shellcheck source=../features/spawn-agents/lib/agent-identity.inc.sh
  source "$feat/lib/agent-identity.inc.sh" || return 1
  if [[ "${SPOOL_TEST:-}" == 1 ]]; then spool_test_guard || return 96; fi
  LC_STATE="$(_lc_state_dir)" || return 1
  LC_CRED="${LOGIN_CRED_CMD:-bash $PROJ_PATH/src/bash/scripts/agent-login-cred.sh}"
  mkdir -p "$LC_STATE" 2>/dev/null || { do_log "FATAL cannot create $LC_STATE"; return 1; }
  _lc_state_publish "$LC_STATE"
  exec 8>>"$LC_STATE/tick.lock" || return 1
  flock -n 8 || { echo "login-check: another tick holds $LC_STATE/tick.lock - skipped"; return 0; }
  LC_TAG="$(ai_tag)"; LC_DRY="$dry"
  LC_COOL="$(_lc_cooldown_min)" || return 1; LC_COOL=$((LC_COOL * 60))
  [[ -n "${SPOOL_AGENT_USER:-}" ]] || SPOOL_AGENT_USER="$(SPOOL_AGENT_USER=''; _spool_box_env_load; printf '%s' "${SPOOL_AGENT_USER:-}")"
  LC_NOTE=() ; LC_WARN=() ; LC_WKEY="" ; LC_COPIED=0 ; LC_PULLED=0 ; LC_STOPPED=0 ; LC_RESTORED=0 ; LC_FAILED=0

  local stuck0 verdict0 verdict stuck1="" alerted=0
  _lc_renew
  stuck0="$(_lc_scan)"
  verdict0="$(_lc_probe "$every" "$stuck0")"
  verdict="$verdict0"
  _lc_peers verdict
  [[ "${verdict%% *}" != expired ]] || _lc_replica_kick fetch
  _lc_pool
  [[ -n "$stuck0" ]] && _lc_repair "$verdict" "$stuck0" "$wait"
  _lc_expiry
  if (( LC_STOPPED + LC_COPIED > 0 )) && [[ "$dry" == 0 ]]; then stuck1="$(_lc_scan)"; else stuck1="$stuck0"; fi
  _lc_alert "$verdict0" "$verdict" "$stuck0" "$stuck1" && alerted=1
  _lc_probe_kick "$verdict"
  echo "login-check@${LC_TAG:-box}: probe=${verdict%% *} stuck_login=$(_lc_n login "$stuck0") stuck_limit=$(_lc_n limit "$stuck0") copied=$LC_COPIED stopped=$LC_STOPPED restored=$LC_RESTORED failed=$LC_FAILED alerted=$alerted$([[ "$dry" == 1 ]] && echo ' (DRY_RUN)')"
  exec 8>&-
  (( LC_FAILED == 0 ))
}

# SPL-8162: after a renewal (this box's credential sha12 changed since the last
# probe), start the post-renewal probe detached, outside this tick's lock (the
# probe waits for it). Only while the login probes ok: a restart into a dead
# login comes back dead, and the sha is kept unseen until it is ok.
_lc_probe_kick() {
  [[ "$LC_DRY" == 0 && "${1%% *}" == ok ]] || return 0
  local sha last via=claude ar
  sha="$($LC_CRED stat 2>/dev/null | cut -d' ' -f1)"
  [[ "$sha" =~ ^[0-9a-f]{12}$ ]] || return 0
  last="$(cat "$LC_STATE/probe.sha" 2>/dev/null)"
  [[ "$sha" == "$last" ]] && return 0
  printf '%s\n' "$sha" >"$LC_STATE/probe.sha" 2>/dev/null || return 0
  [[ -n "$last" ]] || { echo "  post-renewal probe: first credential seen ($sha), recorded only"; return 0; }
  ar="${AUTH_REPLICA_STATE_DIR:-$(dirname "$LC_STATE")/auth-replica}"
  # the replicator's renewal: its own checker claude ran or runs; no second one
  if [[ "$(cat "$ar/fetched.sha" 2>/dev/null)" == "$sha" ]]; then via=shell
  elif [[ -e "$ar/checker.lock" ]] && ! flock -n "$ar/checker.lock" true 2>/dev/null; then via=shell; fi
  echo "  post-renewal probe started ($last -> $sha, PROBE_VIA=$via)"
  if [[ -n "${LOGIN_PROBE_KICK_CMD:-}" ]]; then bash -c "$LOGIN_PROBE_KICK_CMD \"\$1\"" _ "$via" 8>&-; return 0; fi
  # a test never starts a real probe: it would run claude -p against live tmux
  [[ "${SPOOL_TEST:-}" == 1 ]] && { echo "  post-renewal probe NOT started: SPOOL_TEST=1 and no LOGIN_PROBE_KICK_CMD stub"; return 0; }
  _lc_probe_start "$via"
}

# Start the probe detached. The redirections are on the whole background
# subshell, and exec leaves no shell behind it: on ./run alone, that subshell
# kept the tick's lock (8) and output while the probe waited 300 s for the
# lock (SPL-9303).
_lc_probe_start() {
  ( cd "$PROJ_PATH" && PROBE_VIA="$1" DRY_RUN=0 exec setsid nohup ./run -a do_spl_post_renewal_probe ) \
    >>"$(dirname "$LC_STATE")/post-renewal-probe.out" 2>&1 </dev/null 8>&- &
}

# _lc_replica_kick publish|fetch (SPL-10026): one Auth Replicator tick now, not
# at the next 5-minute row: publish after a renewal here, fetch while the login
# here probes expired (a revoked one looks valid for hours in its file). Only on
# a box with the replicator's role that the hub did not refuse (<ar>/untrusted,
# written by the replicator); a fetch at most once a minute (50 s: a cron
# minute may start late). Its failure is a line of the replicator's own log,
# never this tick's.
_lc_replica_kick() {
  local what="$1" ar at now sha=""
  [[ "$LC_DRY" == 0 ]] || return 0
  ar="${AUTH_REPLICA_STATE_DIR:-$(dirname "$LC_STATE")/auth-replica}"
  [[ ! -e "$ar/untrusted" ]] && spl_box_roles 2>/dev/null | grep -xE 'home|login-replica' >/dev/null || return 0
  if [[ "$what" == fetch ]]; then
    sha="$($LC_CRED stat 2>/dev/null | sed -n 1p | cut -d' ' -f1)"
    [[ "$sha" =~ ^[0-9a-f]{12}$ ]] || return 0
    now="$(date +%s)"; at="$(cat "$LC_STATE/replica.fetch" 2>/dev/null)"
    [[ "$at" =~ ^[0-9]+$ ]] && (( now - at < 50 )) && return 0
    printf '%s\n' "$now" 2>/dev/null >"$LC_STATE/replica.fetch" || return 0
  fi
  echo "  auth replica $what started at once ($([[ "$what" == fetch ]] && echo "the login $sha probes expired" || echo "the login was renewed here"))"
  if [[ -n "${LOGIN_REPLICA_KICK_CMD:-}" ]]; then bash -c "$LOGIN_REPLICA_KICK_CMD \"\$1\"" _ "$what" 8>&-; return 0; fi
  [[ "${SPOOL_TEST:-}" == 1 ]] && { echo "  auth replica $what NOT started: SPOOL_TEST=1 and no LOGIN_REPLICA_KICK_CMD stub"; return 0; }
  mkdir -p "$ar" 2>/dev/null; _lc_replica_start "$what" "$ar" "$sha"
}

# Detached and without this tick's lock (8), as _lc_probe_start: the resume
# after a fetch waits for that lock. The cron rows' scripts bring the time
# limit and the masked log. A fetch waits 30 s for the replicator's lock, less
# than the minute to the next one, so none pile up.
_lc_replica_start() {
  local script=auth-replica-publish-cron.sh log=publish.log
  local -a set=(SPOOL_ROOT="$SPOOL_ROOT")
  if [[ "$1" == fetch ]]; then
    script=auth-replicator-cron.sh; log=replicator.log
    set+=(AUTH_REPLICA_DEAD_SHA="$3" AUTH_REPLICA_LOCK_WAIT_S=30)
  fi
  ( exec setsid nohup env "${set[@]}" bash "$PROJ_PATH/src/bash/scripts/$script" ) >>"$2/$log" 2>&1 </dev/null 8>&- &
}

# The cross-box Claude login failover (SPL-5695, spec 060 add-on
# claude-account-failover.md), under this tick's lock: with a login2 peer
# (box.env SPOOL_LOGIN2_PEER) its sync, both directions, every tick; with cnf
# env.box.claude_login_pool.enabled true, the login mode.
_lc_pool() {
  local d oa cnf
  d="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
  if grep -q '^SPOOL_LOGIN2_PEER=.' "${SPOOL_BOX_ENV:-$SPOOL_ROOT/box.env}" 2>/dev/null; then
    declare -F do_spl_agent_login2_sync >/dev/null || source "$d/spl-agent-login2-sync.func.sh"
    L2_IN_TICK=1 DRY_RUN="$LC_DRY" LOGIN_STATE_DIR="$LC_STATE" do_spl_agent_login2_sync 2>&1 | sed 's/^/  /'
  fi
  oa="$(basename "$PROJ_PATH")"; oa="${oa%-orc}"
  cnf="${LOGIN_CNF:-$PROJ_PATH/../$oa-cnf/$oa/all.env.yaml}"
  [[ "${LOGIN_MODE_ENABLED:-$(yq -r '.env.box.claude_login_pool.enabled // false' "$cnf" 2>/dev/null)}" == true ]] || return 0
  declare -F do_spl_claude_login_mode >/dev/null || source "$d/spl-claude-login-mode.func.sh"
  DRY_RUN="$LC_DRY" LOGIN_STATE_DIR="$LC_STATE" LOGIN_CNF="$cnf" do_spl_claude_login_mode 2>&1 | sed 's/^/  /'
}

# The cool-down in minutes: LOGIN_COOLDOWN_MIN, else cnf
# env.box.login_check.cooldown_min, else 10.
_lc_cooldown_min() {
  local m="${LOGIN_COOLDOWN_MIN:-}" oa cnf
  if [[ -z "$m" ]]; then
    oa="$(basename "$PROJ_PATH")"; oa="${oa%-orc}"
    cnf="${LOGIN_CNF:-$PROJ_PATH/../$oa-cnf/$oa/all.env.yaml}"
    m="$(yq -r '.env.box.login_check.cooldown_min // ""' "$cnf" 2>/dev/null)"
  fi
  m="${m:-10}"
  [[ "$m" =~ ^[0-9]+$ ]] || { do_log "FATAL the login check cool-down must be whole minutes, got: '$m'"; return 1; }
  echo "$m"
}

# How many lines of the scan carry WHAT (login | limit).
_lc_n() { [[ -z "$2" ]] && { echo 0; return; }; awk -v w="$1" '$4 == w' <<<"$2" | wc -l; }

# Every live claude agent: "<id> <pid> <pane>" (LOGIN_AGENTS_CMD in the tests).
_lc_agents() {
  if [[ -n "${LOGIN_AGENTS_CMD:-}" ]]; then bash -c "$LOGIN_AGENTS_CMD"; return 0; fi
  local id pid pane live
  live="$(ai_tmux list-panes -a -F '#{pane_id}' 2>/dev/null)"
  while IFS= read -r id; do
    [[ -n "$id" ]] || continue
    # ai_alive_fast fills AI_REC in its own subshell here: read the kind apart
    [[ "$(ai_field "$id" kind)" =~ ^(claude|)$ ]] || continue
    pid="$(ai_alive_fast "$id")" || continue
    pane="$(ai_pane_of "$id" "$live")" || continue
    echo "$id $pid $pane"
  done < <(ai_live_ids)
}

# The stuck agents: "<id> <pid> <pane> login|limit". Two signals each: the
# pane's footer AND the transcript's last answer being an API error, so a
# pane that merely shows the words (an agent discussing them) is not stuck.
_lc_scan() {
  local id pid pane what
  while read -r id pid pane; do
    [[ -n "$pane" ]] || continue
    what="$(_lc_stuck_now "$pid" "$pane")" || continue
    echo "$id $pid $pane $what"
  done < <(_lc_agents)
}

# login | limit when PANE's footer shows the banner AND PID's last transcript
# answer is an API error; non-zero otherwise.
_lc_stuck_now() {
  local pid="$1" pane="$2" foot what
  foot="$(_lc_capture "$pane" | grep -v '^[[:space:]]*$' | _lc_foot "${LOGIN_PANE_TAIL:-8}")"
  if grep -qiE "$(_lc_foot_re login)" <<<"$foot"; then what=login
  elif grep -qiE "$(_lc_foot_re limit)" <<<"$foot"; then what=limit
  else return 1; fi
  [[ "$(_lc_turn "$pid")" == error ]] || return 1
  echo "$what"
}

# The footer of the non-blank pane lines on stdin: the last N. When those end
# on the usage-limit choice dialog ("What do you want to do?" over "1. Stop
# and wait for limit to reset"), the N lines above the dialog and the dialog:
# its 8 lines push the banner out of the last N (c-001@sat, c-003@sat
# 2026-10-14, about 15 h unrepaired).
_lc_foot() {
  awk -v n="$1" '{ l[NR] = $0 }
    /^[[:space:]]*What do you want to do\?[[:space:]]*$/ { q = NR }
    /^[[:space:]]*(❯[[:space:]]*)?1\. Stop and wait for limit to reset[[:space:]]*$/ && q && NR - q <= 2 { d = q }
    END { s = NR - n + 1; if (d && d > NR - n) s = d - n; if (s < 1) s = 1; for (i = s; i <= NR; i++) print l[i] }'
}

_lc_capture() {
  if [[ -n "${LOGIN_CAPTURE_CMD:-}" ]]; then bash -c "$LOGIN_CAPTURE_CMD \"\$1\"" _ "$1"; return 0; fi
  ai_tmux capture-pane -p -t "$1" 2>/dev/null || true
}

# ok | error | "" for PID's last transcript answer (spl_lease_last_turn).
_lc_turn() {
  if [[ -n "${LOGIN_TURN_CMD:-}" ]]; then bash -c "$LOGIN_TURN_CMD \"\$1\"" _ "$1"; return 0; fi
  declare -F spl_lease_last_turn >/dev/null ||
    source "$(dirname "${BASH_SOURCE[0]}")/spl-dispatch-lease.func.sh"
  spl_lease_last_turn "$1" || true
}

# This box's probe verdict line, fresh when EVERY s passed, a pane is stuck
# or the credential is not the one the cached verdict was probed with, else
# the cached one. <state>/probe: "<epoch> <verdict line>", then "cred <sha12>"
# (the stat prefix cred.log writes, never content). SPL-6100, sat 2026-11-20:
# an expired probe at 19:59:06Z was reused for 5 min after a new credential
# landed at 19:59:11Z, and alerted. An old file with no cred line re-probes.
_lc_probe() {
  local every="$1" stuck="$2" now at line key had="" k
  now="$(date +%s)"
  key="$($LC_CRED stat 2>/dev/null | sed -n 1p | cut -d' ' -f1)"
  [[ "$key" =~ ^[0-9a-f]{12}$ ]] || key=none
  if [[ -z "$stuck" && "$every" -gt 0 && -r "$LC_STATE/probe" ]]; then
    { read -r at line; read -r k had; } <"$LC_STATE/probe"
    if [[ "$at" =~ ^[0-9]+$ && -n "$line" && "$k" == cred && "$had" == "$key" ]] && (( now - at < every )); then
      echo "$line"; return 0
    fi
  fi
  line="$($LC_CRED probe 2>/dev/null | sed -n 1p)"
  [[ -n "$line" ]] || line="unknown no probe output"
  printf '%s %s\ncred %s\n' "$now" "$line" "$key" >"$LC_STATE/probe" 2>/dev/null || true
  echo "$line"
}

# The login-check state dir: spl_claude_login_state_dir (LOGIN_STATE_DIR,
# else <SPL_VAR_APP_DIR>/agent-login-check), sourced on the first call so the
# ./run loader keeps this file lazy; rc 1 with a FATAL line when neither is known.
_lc_state_dir() {
  declare -F spl_claude_login_state_dir >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/bash/funcs/spl-claude-login.func.sh"
  spl_claude_login_state_dir ||
    { echo "FATAL cannot derive the login check state dir (no tree for spl_run_paths): set LOGIN_STATE_DIR" >&2; return 1; }
}

# _lc_state_publish DIR: write DIR to the watchdog dir's login-state.dir
# (spl_claude_login_state_publish, SPL-9185). The lib is sourced here: the
# one _lc_state_dir sources runs in its caller's $(...) and is gone after it.
_lc_state_publish() {
  declare -F spl_claude_login_state_publish >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/bash/funcs/spl-claude-login.func.sh"
  spl_claude_login_state_publish "$1"
}

# spl_lc_login_ok_after T NOW: 0 when this box's probe (<state>/probe) says
# ok, was taken after epoch T and not after NOW, at most WD_LOGIN_HEAL_GRACE
# s (900) before NOW: a usage limit marked at T is over (SPL-5617, sat
# 2026-11-14: probe ok at 18:22Z, the 11-19 limit stamps still held the
# seats). 1 otherwise: no probe, an older or stale one, any other verdict.
spl_lc_login_ok_after() {
  local t="$1" now="$2" at="" verdict=""
  read -r at verdict _ 2>/dev/null <"$(_lc_state_dir)/probe" || return 1
  [[ "$at" =~ ^[0-9]+$ && "$t" =~ ^[0-9]+$ && "$now" =~ ^[0-9]+$ && "$verdict" == ok ]] || return 1
  (( at > t && at <= now && now - at <= ${WD_LOGIN_HEAL_GRACE:-900} ))
}

# One credential op on box DEST ("" = this box): stat | ident | probe | get | put.
_lc_cred_at() {
  local dest="$1" op="$2" script
  if [[ -z "$dest" ]]; then $LC_CRED "$op"; return; fi
  if [[ -n "${LOGIN_PEER_CMD:-}" ]]; then bash -c "$LOGIN_PEER_CMD \"\$1\" \"\$2\"" _ "$dest" "$op"; return; fi
  script="$(cat "$PROJ_PATH/src/bash/scripts/agent-login-cred.sh")" || return 1
  ssh -o BatchMode=yes -o ConnectTimeout="${LOGIN_SSH_TIMEOUT:-30}" "$dest" "bash -c $(printf '%q' "$script") _ $op"
}

# The peers, "<tag>=<ssh dest>" separated by commas or blanks: LOGIN_PEERS,
# else box.env's SPOOL_LOGIN_PEERS, else the cnf's on the refresher box
# (spl_login_peers).
_lc_peer_list() {
  declare -F spl_login_peers >/dev/null || source "$PROJ_PATH/lib/bash/funcs/spl-box-config.func.sh" || return 1
  spl_login_peers | paste -sd' ' -
}

# Bring every peer's credential in line with the newest one that works.
# VAR names the caller's verdict, refreshed when this box's credential changed.
_lc_peers() {
  local -n _v="$1"
  local p tag dest
  for p in $(_lc_peer_list); do
    tag="${p%%=*}"; dest="${p#*=}"
    [[ "$tag" =~ ^[a-z0-9][a-z0-9-]{0,31}$ && -n "$dest" && "$dest" != "$p" ]] || { LC_NOTE+=("peer '$p' is no <tag>=<dest>"); continue; }
    _lc_peer_one "$tag" "$dest" "$1" || true
  done
}

# _lc_same_login DEST: 0 when this box and DEST hold one login by its
# renewal-blind id (SPL-9559): a peer with SPOOL_LOGIN_RENEW=0 keeps no renewal
# token, so its file sha is never the one here. An id that cannot be read = 1.
_lc_same_login() {
  local here there
  here="$(_lc_cred_at "" ident 2>/dev/null)"; there="$(_lc_cred_at "$1" ident 2>/dev/null)"
  [[ "$here" =~ ^[0-9a-f]{12}\ [0-9]+$ && "$here" == "$there" ]]
}

# Push this box's credential to peer TAG when their sha prefixes differ and
# this one works (g-839 / owner 09e6331e: the box that names peers is the one
# refresher), unless they are one login by its id. A peer whose credential is
# NEWER, or differs with the same expiry, is never overwritten: a NEWER one
# that works there is pulled
# (_lc_pull) while this box's login is ok, else reported (LC_WARN). When
# this box's own login is expired, a live peer credential is pulled.
_lc_peer_one() {
  local tag="$1" dest="$2" vname="$3" ls ps lsha lexp psha pexp got why=""
  local -n _pv="$vname"
  ls="$(_lc_cred_at "" stat 2>/dev/null)"; ps="$(_lc_cred_at "$dest" stat 2>/dev/null)"
  read -r lsha lexp _ <<<"$ls"; read -r psha pexp _ <<<"$ps"
  if [[ ! "$lsha" =~ ^[0-9a-f]{12}$ || ! "$psha" =~ ^[0-9a-f]{12}$ ]]; then
    LC_WARN+=("peer $tag: no credential to compare (here ${lsha:-none}, there ${psha:-unreachable})"); LC_WKEY+=" peer-nocred:$tag"; return 1
  fi
  [[ "$lsha" == "$psha" ]] && return 0
  (( pexp == lexp )) && _lc_same_login "$dest" && return 0
  if [[ "${_pv%% *}" == expired ]]; then why="own probe expired"
  elif [[ "${_pv%% *}" == ok ]] && (( pexp > lexp )); then why="the peer's is newer"; fi
  if [[ -n "$why" && "$LC_PULLED" == 0 ]]; then _lc_pull "$tag" "$dest" "$vname" "$lsha" "$psha" "$why" && return 0; fi
  if (( pexp > lexp )); then LC_WARN+=("peer $tag holds a NEWER credential ($psha there, $lsha here): reported, not overwritten"); return 1; fi
  if (( pexp == lexp )); then LC_WARN+=("peer $tag: credentials differ ($lsha here, $psha there) with the same expiry: not copied"); return 1; fi
  if [[ "${_pv%% *}" != ok ]]; then LC_WARN+=("peer $tag: this box's newer credential does not work (${_pv%% *}): not pushed"); return 1; fi
  if [[ "$LC_DRY" == 1 ]]; then LC_NOTE+=("PLAN push the credential here -> $tag ($lsha here, $psha there)"); return 0; fi
  got="$(_lc_cred_at "" get | _lc_cred_at "$dest" put 2>/dev/null | tail -n 1)"
  if [[ "$got" == "$lsha" ]] || { [[ "$got" =~ ^[0-9a-f]{12}$ ]] && _lc_same_login "$dest"; }; then
    LC_COPIED=$((LC_COPIED + 1)); LC_NOTE+=("pushed the credential here -> $tag (now $got there; was $psha)")
  else
    LC_FAILED=$((LC_FAILED + 1)); LC_NOTE+=("FAILED to push the credential here -> $tag")
  fi
}

# Peer TAG's credential differs and WHY ("own probe expired": this box's
# login is dead; "the peer's is newer": the peer renewed, and the older copy
# here stops refreshing): pull it when it probes ok THERE (10-14: the
# refresher held a dead login, its peer a live one it renewed itself; the
# peer names no peers and cannot ssh back, so nothing pushed and 5 lanes
# stopped; 10-25: the newer peer one was only reported while this box still
# probed ok, and this box died at its next refresh). The same put as a push
# (temp + mv, the old one kept as .bak-login-<UTC>, mode 600), then a fresh
# probe here into the caller's verdict VNAME. Once per tick. Non-zero = the
# peer's is not live there: the caller reports as before.
_lc_pull() {
  local tag="$1" dest="$2" vname="$3" lsha="$4" psha="$5" why="$6" pv got
  local -n _qv="$vname"
  pv="$(_lc_cred_at "$dest" probe 2>/dev/null | sed -n 1p)"
  [[ "${pv%% *}" == ok ]] || { LC_WARN+=("peer $tag: $why, but the peer's ($psha) does not work there (${pv%% *}): not pulled"); return 1; }
  LC_PULLED=1
  if [[ "$LC_DRY" == 1 ]]; then LC_NOTE+=("PLAN pull the credential of $tag -> here ($psha there, $lsha here, $why)"); return 0; fi
  got="$(_lc_cred_at "$dest" get 2>/dev/null | _lc_cred_at "" put 2>/dev/null | tail -n 1)"
  if [[ "$got" != "$psha" ]]; then
    LC_FAILED=$((LC_FAILED + 1)); LC_NOTE+=("FAILED to pull the credential of $tag -> here"); return 0
  fi
  LC_COPIED=$((LC_COPIED + 1)); LC_NOTE+=("pulled peer $tag $psha because $why")
  _qv="$(_lc_probe 0 "")"
}

# SPL-7898: on the refresher (a box that names peers), a credential that
# expires in under LOGIN_RENEW_LEAD_MIN minutes is renewed now and pushed in
# the same tick, before the scan and the probe can hold the tick (the refresher 12-13:
# one tick held the lock 14 min). One try per credential (<state>/renew, written
# before the try, so a killed one is not repeated); only a try that did not use
# the renewal token (rc 3) drops the marker and is repeated (SPL-9237).
_lc_renew() {
  local lead="${LOGIN_RENEW_LEAD_MIN:-20}" now sha exp left out rc v
  [[ "$lead" =~ ^[0-9]+$ ]] || lead=20
  (( lead > 0 )) && [[ -n "$(_lc_peer_list)" ]] || return 0
  now="${LOGIN_NOW:-$(date +%s)}"
  read -r sha exp _ <<<"$($LC_CRED stat 2>/dev/null | sed -n 1p)"
  [[ "$sha" =~ ^[0-9a-f]{12}$ && "$exp" =~ ^[0-9]+$ ]] || return 0
  left=$(( exp / 1000 - now ))
  (( left > 0 && left < lead * 60 )) || return 0
  [[ "$(cat "$LC_STATE/renew" 2>/dev/null)" == "$sha" ]] && return 0
  if [[ "$LC_DRY" == 1 ]]; then LC_NOTE+=("PLAN renew the credential $sha here ($((left / 60)) min left), then push it to the peers"); return 0; fi
  if ! printf '%s' "$sha" 2>/dev/null >"$LC_STATE/renew"; then
    _lc_renew_log "NOT tried for $sha: its marker cannot be written"
    LC_WARN+=("renew of the credential $sha not tried: its marker cannot be written"); LC_WKEY+=" renew-marker:$sha"; return 0
  fi
  _lc_renew_log "try for $sha, $((left / 60)) min before its expiry"
  out="$($LC_CRED renew 2>&1)"; rc=$?; out="$(tail -n 1 <<<"$out")"
  if [[ "$rc" == 0 && "$out" =~ ^[0-9a-f]{12}\ [0-9]+$ ]]; then
    _lc_renew_log "renewed $sha -> ${out%% *}, $((left / 60)) min before its expiry"
    LC_NOTE+=("renewed the credential $sha -> ${out%% *}, $((left / 60)) min before its expiry")
    # shellcheck disable=SC2034  # read by name in _lc_peers
    v="ok renewed"; _lc_peers v
    _lc_replica_kick publish
  elif [[ "$rc" == 3 ]]; then
    rm -f "$LC_STATE/renew"
    _lc_renew_log "NOT started for $sha (${out:-no output}): tried again at the next tick"
    LC_WARN+=("renew of the credential $sha not started (${out:-no output}): tried again each minute"); LC_WKEY+=" renew-wait:$sha"
  else
    _lc_renew_log "FAILED for $sha (${out:-no output}): its renewal token may be used, not tried again"
    LC_WARN+=("renew of the credential $sha failed (${out:-no output}): the vendor's own refresh decides, as before"); LC_WKEY+=" renew:$sha"
  fi
}

# One line of the renewal in cron.log, with its own time (the cron stamps a
# whole tick with one time).
_lc_renew_log() { echo "renew login-check@${LC_TAG:-box}: $* [$(date -u +%Y-%m-%dT%H:%M:%SZ)]"; }

# This box's credential, spec 132 section 3: a sample line in <state>/cred.log
# when it changed since the last one ("<UTC> <sha12> <expiresAt ms>
# peers=<n>", the proof's input; DRY_RUN=0 only), and the early warning when it
# expires in under LOGIN_EXPIRY_WARN_MIN minutes: a renewal moves expiresAt
# about 8 h on, so a credential that close to its end was not renewed (the
# refresher is silent). The warning keys on the sha: one alert per credential.
_lc_expiry() {
  local warn="${LOGIN_EXPIRY_WARN_MIN:-60}" now sha exp peers line last left
  [[ "$warn" =~ ^[0-9]+$ ]] || warn=60
  now="${LOGIN_NOW:-$(date +%s)}"
  read -r sha exp _ <<<"$($LC_CRED stat 2>/dev/null | sed -n 1p)"
  [[ "$sha" =~ ^[0-9a-f]{12}$ && "$exp" =~ ^[0-9]+$ ]] || return 0
  if [[ "$LC_DRY" == 0 ]]; then
    peers="$(_lc_peer_list | wc -w)"
    line="$sha $exp peers=$peers"
    last="$(tail -n 1 "$LC_STATE/cred.log" 2>/dev/null | cut -d' ' -f2-)"
    [[ "$line" == "$last" ]] || printf '%s %s\n' "$(date -u -d "@$now" +%Y-%m-%dT%H:%M:%SZ)" "$line" >>"$LC_STATE/cred.log" 2>/dev/null || true
  fi
  (( warn > 0 && exp > 0 && exp / 1000 - now < warn * 60 )) || return 0
  left=$(( (exp / 1000 - now) / 60 ))
  LC_WARN+=("early warning: this box's credential $sha expires in $left min and was not renewed (refresher silent?): a person runs the vendor's login on this box (claude /login)")
  LC_WKEY+=" expiry:$sha"
  echo "WARN login-check@${LC_TAG:-box}: credential $sha expires in $left min, not renewed"
}

# Stop the stuck agents and restore them, only while this box's login works.
_lc_repair() {
  local verdict="$1" stuck="$2" wait="$3" id pid pane what why
  if [[ "${verdict%% *}" != ok ]]; then
    LC_NOTE+=("$(wc -l <<<"$stuck") stuck agent(s) left as they are: this box's login is ${verdict%% *} (a restart would come back dead)")
    return 0
  fi
  # One seat at a time, each at most once per tick: never stop a seat this run
  # cannot restore, nor one that is no longer stuck (c-002 ece2ab8a: a pass
  # that stopped all, then restored all, left two seats stopped).
  while read -r id pid pane what; do
    if why="$(_lc_cooling "$id" "$pid")"; then LC_NOTE+=("$id left alone: $why"); continue; fi
    if ! why="$(_lc_restorable "$id")"; then LC_WARN+=("$id is stuck ($what) but cannot be restored: $why; not stopped"); continue; fi
    if [[ "$LC_DRY" == 1 ]]; then LC_NOTE+=("PLAN stop $id (pane $pane, pid $pid, $what) and restore it"); continue; fi
    # the pane re-read right before the stop: still on the banner = stop and
    # restore; its claude gone and a bare shell left = restore, nothing to
    # stop; anything else recovered = left alone
    if ! _lc_stuck_now "$pid" "$pane" >/dev/null; then
      if _lc_bare "$pid" "$pane"; then
        LC_NOTE+=("$id: its claude exited, pane $pane is a bare shell; restored without a stop")
        _lc_restore "$id"; date +%s >"$LC_STATE/restored.$id" 2>/dev/null || true
      else LC_NOTE+=("$id recovered before the stop; left alone"); fi
      continue
    fi
    if _lc_stop "$id" "$pid" "$pane" "$wait"; then
      LC_STOPPED=$((LC_STOPPED + 1))
      _lc_restore "$id"
      date +%s >"$LC_STATE/restored.$id" 2>/dev/null || true
    else
      LC_FAILED=$((LC_FAILED + 1)); LC_NOTE+=("FAILED to stop $id (pid $pid)")
    fi
  done <<<"$stuck"
}

# 0 when PID is gone and PANE runs only a shell (the adapter's fallback).
_lc_bare() {
  local pid="$1" pane="$2" cmd
  if [[ -n "${LOGIN_GONE_CMD:-}" ]]; then bash -c "$LOGIN_GONE_CMD \"\$1\"" _ "$pid" || return 1
  else [[ ! -d "/proc/$pid" ]] || return 1; fi
  if [[ -n "${LOGIN_PANECMD_CMD:-}" ]]; then cmd="$(bash -c "$LOGIN_PANECMD_CMD \"\$1\"" _ "$pane")"
  else cmd="$(ai_tmux display-message -p -t "$pane" '#{pane_current_command}' 2>/dev/null)"; fi
  [[ "$cmd" =~ ^-?(bash|sh|zsh|dash)$ ]]
}

# Why ID is left alone this tick, when it is: this action restored it, or its
# claude started, less than the cool-down ago - a resumed session still shows
# the old banner and error until it answers its kick.
_lc_cooling() {
  local id="$1" pid="$2" cool="$LC_COOL" at age
  at="$(cat "$LC_STATE/restored.$id" 2>/dev/null)"
  if [[ "$at" =~ ^[0-9]+$ ]] && (( $(date +%s) - at < cool )); then echo "restored by this check $(( $(date +%s) - at ))s ago"; return 0; fi
  age="$(ps -o etimes= -p "$pid" 2>/dev/null | tr -d ' ')"
  if [[ "$age" =~ ^[0-9]+$ ]] && (( age < cool )); then echo "its claude started ${age}s ago"; return 0; fi
  return 1
}

# 0 when the restore can bring ID back: its record names a session and a
# worktree that exists, an adapter for its kind exists, and (claude) the
# transcript is in the agent user's home. Else prints why, non-zero.
_lc_restorable() {
  local id="$1" sid wt kind home slug own
  sid="$(ai_field "$id" session_id)"; wt="$(ai_field "$id" worktree)"; kind="$(ai_field "$id" kind)"
  kind="${kind:-claude}"
  [[ -n "$sid" ]] || { echo "its session is unknown"; return 1; }
  # a closed home is asked as the user the seat is restored as (SPL-10383)
  declare -F spool_agent_dir >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/agent-dir.inc.sh"
  [[ -d "$wt" ]] || SPOOL_AGENT_USER="${IDENTITY_RESTORE_USER:-}" spool_agent_dir "$wt" >/dev/null || { echo "its worktree ${wt:-?} is gone"; return 1; }
  [[ -r "${IDENTITY_RESTORE_ADAPTER_DIR:-$PROJ_PATH/src/bash/features/spawn-agents/scripts}/restore-$kind.sh" ]] || { echo "no restore adapter for $kind"; return 1; }
  [[ "$kind" == claude ]] || return 0
  home="${LOGIN_AGENT_HOME:-$(getent passwd "${SPOOL_AGENT_USER:-$(id -un)}" | cut -d: -f6)}"
  declare -F spl_claude_project_slug >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-claude-project-slug.func.sh"
  slug="$(spl_claude_project_slug "$wt")"
  own="$(stat -c %U "$home" 2>/dev/null)"
  if [[ -z "$own" || "$own" == "$(id -un)" ]]; then test -f "$home/.claude/projects/$slug/$sid.jsonl"
  else sudo -n -u "$own" test -f "$home/.claude/projects/$slug/$sid.jsonl"; fi || { echo "its transcript $sid is not in the agent user's home"; return 1; }
}

# Stop ONE agent: its pane first (the restore-claude.sh wrapper in it would
# relaunch claude in place, restore-core's kick fallback, so the restore then
# SKIPs "already running"; g-839), then its own claude pid, TERM and KILL
# after WAIT s. Never a pattern. The pid must still be that agent
# (ai_alive_fast) unless the tests stub the kill.
_lc_stop() {
  local id="$1" pid="$2" pane="$3" wait="$4" i
  if [[ -n "${LOGIN_KILL_CMD:-}" ]]; then
    bash -c "$LOGIN_KILL_CMD pane \"\$1\"; $LOGIN_KILL_CMD TERM \"\$2\"" _ "$pane" "$pid"; return
  fi
  [[ "$(ai_alive_fast "$id")" == "$pid" ]] || { LC_NOTE+=("$id: pid $pid is no longer that agent"); return 1; }
  ai_tmux kill-pane -t "$pane" 2>/dev/null || LC_NOTE+=("$id: pane $pane was already gone")
  _lc_kill TERM "$pid" || return 1
  for ((i = 0; i < wait; i++)); do [[ -d "/proc/$pid" ]] || return 0; sleep 1; done
  _lc_kill KILL "$pid"; sleep 1; [[ ! -d "/proc/$pid" ]]
}

_lc_kill() {  # SIG PID - as the pid's owner when that is another user
  local own; own="$(stat -c %U "/proc/$2" 2>/dev/null)" || return 0
  if [[ "$own" == "$(id -un)" ]]; then kill "-$1" "$2"; else sudo -n -u "$own" kill "-$1" "$2"; fi
}

_lc_restore() {
  local ids="$1" out rc
  if [[ -n "${LOGIN_RESTORE_CMD:-}" ]]; then out="$(IDENTITY_RESTORE_IDS="$ids" IDENTITY_RESTORE_CAUSE=login-check DRY_RUN=0 bash -c "$LOGIN_RESTORE_CMD" 2>&1)"; rc=$?
  else out="$(IDENTITY_RESTORE_IDS="$ids" IDENTITY_RESTORE_CAUSE=login-check DRY_RUN=0 IDENTITY_RESTORE_PAUSE="${LOGIN_RESTORE_PAUSE:-3}" do_spl_agent_identity_restore 2>&1)"; rc=$?; fi
  printf '%s\n' "$out" | sed 's/^/  restore: /'
  LC_RESTORED=$((LC_RESTORED + $(grep -c '^STARTED ' <<<"$out")))
  (( rc == 0 )) || { LC_FAILED=$((LC_FAILED + 1)); LC_NOTE+=("the restore of $ids exited $rc"); }
  return 0
}

# One message to the dispatch lease holder when the tick acted, or when a
# problem (a stuck pane, a login that is not ok) first shows or changes.
# A dry run counts its PLAN lines as acts, so a planned copy is printed even
# on a box with nothing stuck. Returns 0 when it sent.
_lc_alert() {
  local v0="$1" v1="$2" s0="$3" s1="$4" sig last="" body to n acted=$((LC_COPIED + LC_STOPPED + LC_FAILED))
  if [[ "$LC_DRY" == 1 ]]; then for n in "${LC_NOTE[@]}"; do [[ "$n" == PLAN\ * ]] && acted=$((acted + 1)); done; fi
  sig="${v1%% *} $(_lc_n login "$s1") $(_lc_n limit "$s1") ${#LC_WARN[@]}${LC_WKEY}"
  [[ -r "$LC_STATE/alert" ]] && last="$(cat "$LC_STATE/alert")"
  if (( acted == 0 )); then
    [[ "${v1%% *}" == unknown ]] && return 1
    [[ "$sig" == "ok 0 0 0" || "$sig" == "$last" ]] && { [[ "$sig" == "ok 0 0 0" && "$LC_DRY" == 0 ]] && printf '%s' "$sig" >"$LC_STATE/alert"; return 1; }
  fi
  to="$(_lc_alert_to)"
  body="$(_lc_alert_body "$v0" "$v1" "$s0" "$s1")"
  if [[ "$LC_DRY" == 1 ]]; then echo "PLAN alert to $to:"; printf '%s\n' "$body" | sed 's/^/  /'; return 1; fi
  printf '%s' "$sig" >"$LC_STATE/alert" 2>/dev/null || true
  local send="${LOGIN_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  SPOOL_ROOT="$SPOOL_ROOT" SPOOL_ASKS=0 bash "$send" --from "$(_lc_alert_from)" --to "$to" --kind note \
    --task "${LOGIN_ALERT_TASK:-dispatch-sat-login}" --no-ask --body "$body" >/dev/null 2>&1 ||
    { do_log "WARN the alert to $to was not sent"; return 1; }
  echo "ALERT sent to $to"
}

_lc_alert_body() {
  local v0="$1" v1="$2" s0="$3" s1="$4" n sha
  sha="$($LC_CRED stat 2>/dev/null | cut -d' ' -f1)"
  printf '**login-check@%s**: claude login %s -> %s; stuck panes before: %s login, %s limit; after: %s login, %s limit; copied %s, stopped %s, restored %s, failed %s; credential sha %s.\n' \
    "${LC_TAG:-box}" "${v0%% *}" "${v1%% *}" "$(_lc_n login "$s0")" "$(_lc_n limit "$s0")" "$(_lc_n login "$s1")" "$(_lc_n limit "$s1")" \
    "$LC_COPIED" "$LC_STOPPED" "$LC_RESTORED" "$LC_FAILED" "${sha:-?}"
  [[ -n "$s0" ]] && printf -- '- stuck: %s\n' "$(awk '{printf "%s%s (%s)", (NR>1?", ":""), $1, $4}' <<<"$s0")"
  for n in "${LC_NOTE[@]}" "${LC_WARN[@]}"; do printf -- '- %s\n' "$n"; done
  [[ "${v1%% *}" == ok ]] || printf -- '- probe: %s\n' "${v1#* }"
}

# The dispatch lease holder ("<ID>@<box> <epoch>"); bare when on this box.
_lc_alert_to() {
  [[ -n "${LOGIN_ALERT_TO:-}" ]] && { echo "$LOGIN_ALERT_TO"; return 0; }
  local h=""
  read -r h _ 2>/dev/null <"$SPOOL_ROOT/dispatch/lease" || true
  [[ "$h" =~ ^${SPOOL_AGENT_ID_RX}(@[a-z0-9][a-z0-9-]*)?$ ]] || { echo orchestrator; return 0; }
  [[ "${h#*@}" == "$LC_TAG" ]] && h="${h%@*}"
  echo "$h"
}

_lc_alert_from() {
  local o
  declare -F spl_owner_digest_lease_conf >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-owner-digest-post.func.sh"
  o="$(spl_owner_digest_lease_conf "$SPOOL_ROOT" LEASE_ORCH "")"
  [[ "$o" =~ ^${SPOOL_AGENT_ID_RX}$ ]] || o="$(spl_role_seat 1)"
  echo "${LOGIN_FROM:-$o}"
}
