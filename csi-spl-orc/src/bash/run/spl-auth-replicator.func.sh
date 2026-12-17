#!/bin/bash
#------------------------------------------------------------------------------
# @description The Auth Replicator (SPL-7854, spec 058 "Auth Replicator"; owner
# @description HUM-10 t1 4c62d073 msgs c5eeae69, 63d8d654, 2ab64983, 57d3813f):
# @description on a box an owner or admin trusted (a replica, or the source
# @description taking a replica's renewal back), fetch the workspace's
# @description Claude Code sign-in from the hub and replace this box's agent
# @description login with it only when it is newer. Every
# @description env.box.auth_replicator.every_min minutes (cnf, default 30; the
# @description cron row ticks every 5 and skips until that much passed), and
# @description at every tick while the login here has expired or expires
# @description within env.box.auth_replicator.expiry_lead_min (cnf, 20)
# @description minutes (SPL-8077: no seat waits on a dead login for 30 min).
# @description Steps: `spool auth-replica enroll` registers the box's own desk
# @description key with the hub (SPL-8077: a shared box's join sends none; a
# @description failure is one WARN line, the fetch goes on); then
# @description `spool auth-replica fetch` as the box's fleet desk (its
# @description pinned key) opens the sealed copy into a fresh 0700 directory on
# @description tmpfs; then do_spl_agent_cred_sync copies it, source = that
# @description directory (auth-replica-peer.sh, read ops only), target = this
# @description box, with every guard of the sync: newer only, never another
# @description account label on the main login, temp + mv mode 600 with the
# @description old file kept as .bak-cred-<UTC>, a headless `claude -p` proof,
# @description and the old files put back when the proof fails. Running
# @description agents keep working: the same file swap the ssh sync does. The
# @description directory is removed on every path. When the login here is then
# @description the fetched one, its sha goes to <state>/fetched.sha, so
# @description do_spl_auth_replica_publish never sends it back. A box the hub
# @description does not trust (untrusted, revoked), with nothing published
# @description (no_blob) or that published the stored copy itself (own_copy)
# @description logs one line and exits 0. Prints names, the account label and
# @description times only, never a byte of the sign-in. The login is the fleet
# @description agent user's (box.env SPOOL_AGENT_USER, passed to the sync as
# @description CRED_AGENT_USER), whatever user the cron runs as; none named =
# @description FATAL, exit 2. The newest login wins (SPL-8158, spec 058
# @description section 2.6): a tick inside every_min still fetches when the
# @description hub holds a newer sign-in of another account; such a copy
# @description replaces the main login here (CRED_ACCOUNT_SWITCH=1 to the
# @description sync, every other guard kept) only when the login here is a
# @description known older one (<state>/login.state: a renewal, a fetched
# @description copy or a published sign-in of a lower generation, or a
# @description refused one), never a sign-in made here that the hub has not
# @description stored yet. Dry run unless DRY_RUN=0.
# @param DRY_RUN (optional) - 1 (default) or 0
# @param AUTH_REPLICA_FORCE (optional) - 1 = run now, whatever every_min says
# @param AUTH_REPLICA_ENV (optional) - dev or prd, default box.env SPOOL_FLEET_ENV, else cnf env.box.auth_replicator.fleet.env
# @param AUTH_REPLICA_TENANT (optional) - the fleet workspace, default box.env SPOOL_FLEET_TENANT, else cnf env.box.auth_replicator.fleet.tenant
# @param AUTH_REPLICA_HUB_CMD (optional, tests) - stands in for the hub: gets `auth-replica fetch --kind claude --dir <d>`
# @param AUTH_REPLICA_SYNC_CMD (optional, tests) - the sync, default do_spl_agent_cred_sync
# @param AUTH_REPLICA_STATE_DIR (optional) - default <var app dir>/auth-replica
# @param AUTH_REPLICA_TMP (optional, tests) - the parent of the 0700 directory, default /dev/shm
# @example ./run -a do_spl_auth_replicator
# @example AUTH_REPLICA_FORCE=1 DRY_RUN=0 ./run -a do_spl_auth_replicator
#------------------------------------------------------------------------------
do_spl_auth_replicator() { _arn_locked _ar_tick; }

# _ar_tick: one replicator tick, under the Auth Replicator tick lock.
_ar_tick() {
  local dry="${DRY_RUN:-1}" here st every last now d out rc fsha user sw
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  user="$(spl_auth_replica_agent_user 2>&1)" || { _ar_say "$user"; return 2; }
  here="$(spl_box_key SPOOL_BOX_TAG)"
  [[ "$here" =~ ^[a-z0-9][a-z0-9-]{0,31}$ && "$here" != auth-replica ]] || { _ar_say "FATAL box.env names no SPOOL_BOX_TAG"; return 2; }
  st="$(spl_auth_replica_state_dir 2>&1)" || { _ar_say "$st"; return 1; }
  mkdir -p "$st" 2>/dev/null || { _ar_say "FATAL cannot create $st"; return 1; }
  every="$(spl_auth_replica_cnf every_min 30)"
  [[ "$every" =~ ^[1-9][0-9]*$ ]] || { _ar_say "FATAL cnf env.box.auth_replicator.every_min must be minutes, got '$every'"; return 1; }
  now="$(date +%s)"; last="$(cat "$st/replicator.last" 2>/dev/null)"
  if [[ "${AUTH_REPLICA_FORCE:-0}" != 1 && "$last" =~ ^[0-9]+$ ]] && ((now - last < every * 60)) && ! _ar_expiring "$user" "$now" && ! _arn_hub_newer "$st" "$user"; then
    _ar_say "skip: the last fetch was $(((now - last) / 60)) min ago (every $every min)"; return 0
  fi
  d="$(spl_auth_replica_tmpdir)" || { _ar_say "FATAL no private temp directory"; return 1; }
  ((dry == 0)) && _ar_enroll
  out="$(_ar_fetch "$d")"; rc=$?
  if ((rc != 0)); then rm -rf -- "$d"; _ar_refused "$out" "$now" "$st" "$dry"; return; fi
  _ar_say "fetched $(jq -r '"\(.account_label) expires \(.expires_at), published \(.published_at)"' <<<"$out" 2>/dev/null)"
  fsha="$(sha256sum "$d/$(spl_auth_replica_files files | sed -n 1p)" 2>/dev/null | cut -c1-12)"
  sw="$(_arn_switch "$st" "$user" "$out" "$dry")"
  CRED_AGENT_USER="$user" CRED_VENDOR=claude CRED_SRC_BOX=auth-replica CRED_DST_BOX="$here" CRED_PEERS="auth-replica=$d" SPOOL_BOX_TAG="$here" \
    CRED_PEER_CMD="bash $PROJ_PATH/src/bash/scripts/auth-replica-peer.sh" CRED_ACCOUNT_SWITCH="$sw" DRY_RUN="$dry" ${AUTH_REPLICA_SYNC_CMD:-do_spl_agent_cred_sync}
  rc=$?
  rm -rf -- "$d"
  ((dry == 0 && rc == 0)) && printf '%s\n' "$now" >"$st/replicator.last"
  ((dry == 0 && rc == 0)) && [[ -n "$fsha" && "$(spl_auth_replica_cred "$user" stat 2>/dev/null | cut -d' ' -f1)" == "$fsha" ]] &&
    printf '%s\n' "$fsha" >"$st/fetched.sha"
  ((rc == 0)) && _arn_fetched "$st" "$user" "$fsha" "$out" "$dry"
  return "$rc"
}

_ar_say() { echo "auth-replicator: $*"; }

# _ar_expiring <user> <now>: 0 when the login here has expired (a dead file
# with expiresAt 0 too) or expires within cnf
# env.box.auth_replicator.expiry_lead_min (20) minutes, so every tick fetches
# until a newer one lands: the source renews that early (SPL-7898) and
# rotates the refresh token, and the copy here must arrive before its own
# claude refreshes with the old one (spec 058 section 9.1). No login file
# here keeps the every_min wait.
_ar_expiring() {
  local lead sha exp
  lead="$(spl_auth_replica_cnf expiry_lead_min 20)"; [[ "$lead" =~ ^[0-9]+$ ]] || lead=20
  read -r sha exp _ < <(spl_auth_replica_cred "$1" stat 2>/dev/null)
  [[ "$sha" =~ ^[0-9a-f]{12}$ ]] || return 1
  [[ "$exp" =~ ^[0-9]+$ ]] || exp=0
  ((exp / 1000 - $2 < lead * 60)) || return 1
  _ar_say "the login here $( ((exp / 1000 <= $2)) && echo "has expired" || echo "expires in $(((exp / 1000 - $2) / 60)) min"): fetching at every tick"
}

# _ar_enroll: this box's desk key registered, so the others can seal to it; a
# line only when it is new or refused. An untrusted or revoked box is the
# fetch's to report.
_ar_enroll() {
  local out
  if out="$(spl_auth_replica_spool enroll --kind claude 2>&1)"; then
    [[ "$out" == *'"state":"enrolled"'* ]] && _ar_say "registered this box's desk key with the hub"
  elif [[ ! "$out" =~ refused:\ (untrusted|revoked) ]]; then
    _ar_say "WARN this box's desk key is not registered: $(tail -n 1 <<<"$out")"
  fi
  return 0
}

# _ar_fetch <dir>: the sealed copy opened into dir; the JSON answer, or the
# refusal on stdout and exit != 0.
_ar_fetch() {
  local out
  out="$(spl_auth_replica_spool fetch --kind claude --dir "$1" 2>&1)" || { printf '%s' "$out" | tail -n 1; return 1; }
  grep -m 1 '^{' <<<"$out"
}

# _ar_refused <msg> <now> <state dir> <dry>: an untrusted, revoked or empty answer
# is the hub's word, not a failure (exit 0, and the next try waits every_min);
# anything else fails.
_ar_refused() {
  if [[ "$1" =~ refused:\ (stale_key) ]]; then
    _ar_say "not yet: the hub answers stale_key, the copy's publisher re-seals to this box's key at its next tick; the next tick tries again"
    return 0
  fi
  if [[ "$1" =~ refused:\ (untrusted|revoked|no_blob|own_copy) ]]; then
    _ar_say "nothing to do: the hub answers ${BASH_REMATCH[1]}"
    [[ "$4" == 0 ]] && printf '%s\n' "$2" >"$3/replicator.last"
    return 0
  fi
  _ar_say "FAILED the fetch: $1"; return 1
}
