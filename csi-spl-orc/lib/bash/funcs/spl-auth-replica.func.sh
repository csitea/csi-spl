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
spl_auth_replica_spool() {
  if [[ -n "${AUTH_REPLICA_HUB_CMD:-}" ]]; then "$AUTH_REPLICA_HUB_CMD" auth-replica "$@"; return; fi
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
    SPOOL_HUB_URL="$SPL_HUB_URL" SPOOL_TENANT="$tenant" "$SPL_SPOOL" auth-replica "$@" </dev/null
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

# spl_auth_replica_kind: the kind this run is for (SPL-8932): AR_KIND, which a
#   tick sets once, else AUTH_REPLICA_KIND, else the one kind the registry
#   (cnf env.box.agent_cred_sync.<kind>.main) switches on with replicate: true.
#   A kind that is not in the registry or is switched off, no kind on, or two
#   on and none named = a message on stderr, exit 2.
spl_auth_replica_kind() {
  local cnf on k
  [[ -z "${AR_KIND:-}" ]] || { printf '%s' "$AR_KIND"; return 0; }
  cnf="$(spl_auth_replica_cnf_file)"
  on="$(yq -r '.env.box.agent_cred_sync // {} | to_entries | .[] | select(.value.main.replicate == true) | .key' "$cnf" 2>/dev/null)" ||
    { echo "FATAL the cnf could not be read (${cnf:-no cnf file known}): no kind to replicate is known" >&2; return 2; }
  k="${AUTH_REPLICA_KIND:-$on}"
  [[ "$k" != *$'\n'* ]] || { echo "FATAL more than one kind is switched on in cnf env.box.agent_cred_sync (${on//$'\n'/, }): name one in AUTH_REPLICA_KIND" >&2; return 2; }
  [[ "$k" =~ ^[a-z][a-z0-9-]{0,15}$ ]] || { echo "FATAL no kind to replicate: cnf env.box.agent_cred_sync switches none on, or '$k' is no kind token" >&2; return 2; }
  if ! grep -qxF -- "$k" <<<"$on"; then
    if [[ -n "$(AR_KIND="$k" spl_auth_replica_slot '.files[0]')" ]]; then echo "FATAL kind '$k' is switched off (cnf env.box.agent_cred_sync.$k.main.replicate is not true)" >&2
    else echo "FATAL kind '$k' is not in the registry (cnf env.box.agent_cred_sync)" >&2; fi
    return 2
  fi
  printf '%s' "$k"
}

# spl_auth_replica_slot <yq path>: a value of the kind's registry entry; an
#   absent key = empty, exit 0; a failed read = exit != 0.
spl_auth_replica_slot() {
  local k; k="$(spl_auth_replica_kind)" || return 2
  yq -r ".env.box.agent_cred_sync.\"$k\".main | $1 // \"\"" "$(spl_auth_replica_cnf_file)" 2>/dev/null
}

# spl_auth_replica_cred <user> <op> [file]: one agent-login-cred.sh op on
#   <user>'s agent login of the kind (AUTH_REPLICA_CRED_CMD, tests: stands in
#   for the helper). A kind with helper_ops: slot in the registry has its own
#   stat, ident, acct and probe in the helper; every other kind goes through
#   the helper's file ops, driven by its registry entry (_arc_file_op).
spl_auth_replica_cred() {
  local helper="${AUTH_REPLICA_CRED_CMD:-$PROJ_PATH/src/bash/scripts/agent-login-cred.sh}" u="$1" k ops; shift
  k="$(spl_auth_replica_kind)" || return 2
  ops="$(spl_auth_replica_slot .helper_ops)" || return 2
  if [[ "$ops" == slot ]]; then env LOGIN_KIND="$k" LOGIN_AGENT_USER="$u" bash "$helper" "$@"
  elif [[ "$1" == f* ]]; then env -u LOGIN_KIND LOGIN_AGENT_USER="$u" bash "$helper" "$@"
  else _arc_file_op "$helper" "$u" "$k" "$1"; fi
}

# _arc_file_op <helper> <user> <kind> stat|ident|acct|probe: the answer of the
#   slot op of that name, from the file ops. A kind with no account key in the
#   registry has one label, acct-<8 hex of the sha256 of its name> (spec 058
#   auth-replicator.md section 6).
_arc_file_op() {
  local run=(env -u LOGIN_KIND LOGIN_AGENT_USER="$2" bash "$1") f sha exp acct args
  f="$(spl_auth_replica_slot '.files[0]')"; acct="$(spl_auth_replica_slot .account)" || return 1
  case "$4" in
    stat | ident)
      read -r sha exp < <("${run[@]}" fstat "$f" "$(spl_auth_replica_slot .expiry)")
      [[ -n "$sha" ]] || return 1
      if [[ "$sha" == none ]]; then echo none; else echo "$sha $((${exp:-0} * 1000))"; fi ;;
    acct) if [[ -n "$acct" ]]; then "${run[@]}" facct "$acct"; else printf 'acct-%s\n' "$(printf '%s' "$3" | sha256sum | cut -c1-8)"; fi ;;
    probe) mapfile -t args < <(spl_auth_replica_slot '.proof_args[]' | sed '/^$/d')
      "${run[@]}" fprobe "$(spl_auth_replica_slot .proof)" "$(spl_auth_replica_slot '.proof_env // "-"')" "${args[@]}" ;;
    *) echo "auth-replica: no file op for '$4'" >&2; return 2 ;;
  esac
}

# spl_auth_replica_tmpdir: a fresh 0700 directory for one sign-in, on tmpfs
# when the box has /dev/shm (the sign-in never touches a disk there); the
# caller removes it. AUTH_REPLICA_TMP (tests) is the parent.
spl_auth_replica_tmpdir() {
  local p="${AUTH_REPLICA_TMP:-}"
  [[ -n "$p" ]] || { [[ -d /dev/shm && -w /dev/shm ]] && p=/dev/shm || p="${TMPDIR:-/tmp}"; }
  (umask 077 && mktemp -d "$p/spl-auth-replica.XXXXXXXX")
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

# spl_auth_replica_cnf_file: the cnf file, AUTH_REPLICA_CNF (tests) or the app's.
spl_auth_replica_cnf_file() {
  local cnf="${AUTH_REPLICA_CNF:-}"
  if [[ -z "$cnf" && "$(basename "${PROJ_PATH:-}")" =~ ^([a-z]+-[a-z]+)-orc$ ]]; then
    cnf="$APP_PATH/${BASH_REMATCH[1]}-cnf/${BASH_REMATCH[1]}/all.env.yaml"
  fi
  printf '%s' "$cnf"
}

# spl_auth_replica_cnf <key> <default>: cnf env.box.auth_replicator.<key>.
spl_auth_replica_cnf() {
  local v
  v="$(yq -r ".env.box.auth_replicator.$1 // \"\"" "$(spl_auth_replica_cnf_file)" 2>/dev/null)"
  printf '%s' "${v:-$2}"
}
