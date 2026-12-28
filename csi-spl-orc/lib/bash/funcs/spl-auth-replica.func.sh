#!/bin/bash
# spl-auth-replica.func.sh - the Auth Replicator's shared helpers (SPL-7854,
# spec 058 "Auth Replicator"): do_spl_auth_replica_publish (the source box)
# and do_spl_auth_replicator (a trusted replica) both talk to the hub as this
# box's fleet desk (spl_auth_replica_fleet, the desk id
# spl_desk_box_default), signed by its key, with `spool auth-replica ...`.
#
# spl_auth_replica_spool <args...>: one `spool auth-replica <args>` as the
#   desk; its stdout is the JSON answer, a refusal goes to stderr, exit != 0.
#   AUTH_REPLICA_HUB_CMD (tests) stands in for the hub: it gets the args.
spl_auth_replica_spool() { spl_auth_replica_hub auth-replica "$@"; }

# spl_auth_replica_hub <verb> <args...>: one `spool <verb> <args>` as the
#   desk: auth-replica, or lease (spl-auth-replica-lease.func.sh).
spl_auth_replica_hub() {
  if [[ -n "${AUTH_REPLICA_HUB_CMD:-}" ]]; then "$AUTH_REPLICA_HUB_CMD" "$@"; return; fi
  local env tenant box d
  read -r env tenant < <(spl_auth_replica_fleet)
  box="$(spl_desk_box_default)"
  [[ "$env" =~ ^(dev|prd)$ && "$tenant" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] ||
    { echo "auth-replica: no fleet env (dev|prd) and tenant in box.env (SPOOL_FLEET_ENV, SPOOL_FLEET_TENANT) or cnf env.box.auth_replicator.fleet" >&2; return 2; }
  ENV="$env" TENANT_ID="$tenant" do_spl_desk_cnf >/dev/null 2>&1 && spl_host_spool >/dev/null ||
    { echo "auth-replica: no hub URL or spool binary for $env" >&2; return 2; }
  d="$(ENV="$env" spl_desk_dir "$tenant" "$box" "$env" 2>/dev/null)"
  [[ -n "$d" && -d "$d/keys" ]] || { echo "auth-replica: no desk $tenant/$box in $env here" >&2; return 2; }
  timeout -k 1 "${AUTH_REPLICA_TIMEOUT:-60}" env SPOOL_ROOT="$d/spool" SPOOL_KEYS_DIR="$d/keys" SPOOL_BOX_ID="$box" \
    SPOOL_HUB_URL="$SPL_HUB_URL" SPOOL_TENANT="$tenant" "$SPL_SPOOL" "$@" </dev/null
}

# spl_auth_replica_fleet: "<env> <tenant>" of the fleet desk both actions talk
#   as: box.env SPOOL_FLEET_ENV + SPOOL_FLEET_TENANT when it names both, else
#   both from cnf env.box.auth_replicator.fleet (never one of each): a box
#   that also runs another workspace's desks needs no box-wide key
#   (SPL-8078). AUTH_REPLICA_ENV / AUTH_REPLICA_TENANT win over either.
spl_auth_replica_fleet() {
  local e t
  e="$(spl_box_key SPOOL_FLEET_ENV)"; t="$(spl_box_key SPOOL_FLEET_TENANT)"
  [[ -n "$e" && -n "$t" ]] || { e="$(spl_auth_replica_cnf fleet.env "")"; t="$(spl_auth_replica_cnf fleet.tenant "")"; }
  printf '%s %s\n' "${AUTH_REPLICA_ENV:-$e}" "${AUTH_REPLICA_TENANT:-$t}"
}

# spl_auth_replica_agent_user: the fleet agent user whose Claude login both
#   actions read and write: SPOOL_AGENT_USER of box.env (or the env), never
#   the user the cron runs as (owner HUM-10 via c-003 7f13ea60). None or not
#   a user name = a message on stderr, exit 2.
spl_auth_replica_agent_user() {
  local u
  u="$(spl_box_key SPOOL_AGENT_USER)"
  [[ "$u" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || { echo "FATAL box.env names no SPOOL_AGENT_USER (the fleet agent user whose login replicates), got '$u'" >&2; return 2; }
  printf '%s' "$u"
}

# spl_auth_replica_cred <user> <op> [file]: one agent-login-cred.sh op on
#   <user>'s agent login (AUTH_REPLICA_CRED_CMD, tests: stands in for the
#   helper).
spl_auth_replica_cred() {
  local helper="${AUTH_REPLICA_CRED_CMD:-$PROJ_PATH/src/bash/scripts/agent-login-cred.sh}" u="$1"; shift
  env LOGIN_KIND=claude LOGIN_AGENT_USER="$u" bash "$helper" "$@"
}

# spl_auth_replica_tmpdir: a fresh 0700 directory for one sign-in, on tmpfs
# when the box has /dev/shm (the sign-in never touches a disk there); the
# caller removes it. AUTH_REPLICA_TMP (tests) is the parent.
spl_auth_replica_tmpdir() {
  local p="${AUTH_REPLICA_TMP:-}"
  [[ -n "$p" ]] || { [[ -d /dev/shm && -w /dev/shm ]] && p=/dev/shm || p="${TMPDIR:-/tmp}"; }
  (umask 077 && mktemp -d "$p/spl-auth-replica.XXXXXXXX")
}

# The stand-in's own temp folders (spl-auth-replica-standin.func.sh):
# _ars_tmp_parent: where spl_auth_replica_tmpdir makes its folders too.
_ars_tmp_parent() {
  if [[ -n "${AUTH_REPLICA_TMP:-}" ]]; then echo "$AUTH_REPLICA_TMP"
  elif [[ -d /dev/shm && -w /dev/shm ]]; then echo /dev/shm; else echo "${TMPDIR:-/tmp}"; fi
}

# _ars_tmpdir: ARS_TMP = a fresh 0700 folder for a copy WITH its token, under a
# name only this step uses. An EXIT trap, before any trap already set, removes
# it when the cron's time limit (TERM) ends the tick; after a KILL _ars_sweep.
_ars_tmpdir() {
  local cur; local -a old=()
  ARS_TMP="$(umask 077; mktemp -d "$(_ars_tmp_parent)/spl-auth-standin.XXXXXXXX")" || return 1
  cur="$(trap -p EXIT)"; [[ "$cur" != *ARS_TMP* ]] || return 0
  eval "old=($cur)" # trap -- <the body already set> EXIT
  # shellcheck disable=SC2064  # the old body is expanded now
  trap "rm -rf -- \"\$ARS_TMP\"${old[2]:+; ${old[2]}}" EXIT
}

# _ars_sweep: the folders of that name a killed tick left. Under the tick lock
# only: there every one of them is a leftover.
_ars_sweep() {
  local d
  for d in "$(_ars_tmp_parent)"/spl-auth-standin.????????; do
    if [[ -d "$d" && ! -L "$d" && -O "$d" ]]; then rm -rf -- "$d" && _ars_say "WARN removed the folder of a tick that was cut off"; fi
  done
  return 0
}

# spl_auth_replica_state_dir: where the two actions keep their last run:
# AUTH_REPLICA_STATE_DIR, else <var app dir>/auth-replica (spl_run_paths, so
# the cron, which reads no profile, and a run by hand share one dir). No dir
# known = a message on stderr, exit 1; never /tmp (SPL-8078).
spl_auth_replica_state_dir() {
  local d="${AUTH_REPLICA_STATE_DIR:-}"
  [[ -n "$d" ]] || spl_var_app_subdir d auth-replica ||
    { echo "FATAL no state directory: neither AUTH_REPLICA_STATE_DIR nor SPL_VAR_APP_DIR is known" >&2; return 1; }
  printf '%s' "$d"
}

# spl_auth_replica_cnf <key> <default>: cnf env.box.auth_replicator.<key>.
spl_auth_replica_cnf() {
  local cnf="${AUTH_REPLICA_CNF:-}" v
  if [[ -z "$cnf" && "$(basename "${PROJ_PATH:-}")" =~ ^([a-z]+-[a-z]+)-orc$ ]]; then
    cnf="$APP_PATH/${BASH_REMATCH[1]}-cnf/${BASH_REMATCH[1]}/all.env.yaml"
  fi
  v="$(yq -r ".env.box.auth_replicator.$1 // \"\"" "$cnf" 2>/dev/null)"
  printf '%s' "${v:-$2}"
}
