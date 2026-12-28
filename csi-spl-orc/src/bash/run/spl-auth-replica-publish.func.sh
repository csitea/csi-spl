#!/bin/bash
#------------------------------------------------------------------------------
# @description The Auth Replicator's publishing side (SPL-7854, spec 058 "Auth
# @description Replicator"; owner HUM-10 t1 4c62d073 msg dcd766ae: "each time I
# @description update the Claude Code on the TAK box, it should also update the
# @description value for that endpoint"; both ways, poll 884e6c2e Q1 = B, msg
# @description 57d3813f): on a box the hub trusts (the source or a replica),
# @description publish the agent user's Claude login to the hub whenever this
# @description box renewed it (a refresher renewal or the owner's own /login)
# @description or the set of trusted boxes changed. Run by the cron row
# @description auth-replica-pub every 5 min (roles home, login-replica). A tick:
# @description   1. reads the login here (agent-login-cred.sh stat + acct);
# @description      none, or no account label = nothing published; the login
# @description      the replicator last wrote here (fetched.sha) is never sent
# @description      back (no ping-pong);
# @description   2. asks the hub which boxes to seal to (`spool auth-replica
# @description      recipients`, as the fleet desk) at most every
# @description      AUTH_REPLICA_RECHECK_S (600 s) while the login is unchanged;
# @description      a box the hub does not trust exits 0; the hub holding a
# @description      newer copy of the same account = nothing to publish (the
# @description      replicator takes it);
# @description   3. the same login sha AND the same recipients the stored copy
# @description      is sealed to = up to date; else the probe (`claude -p`)
# @description      must answer ok, then the cnf login files
# @description      (env.box.agent_cred_sync.claude.main) are copied into a
# @description      0700 tmpfs directory and `spool auth-replica publish` seals
# @description      them with age to the replicas' desk keys: the hub never
# @description      sees the login in the clear. The directory is removed on
# @description      every path. The hub's own rule (no_blob, other_account,
# @description      not_newer: a renewal never switches the account)
# @description      exits 0.
# @description The newest login wins (SPL-8158, spec 058 section 2.6; owner
# @description HUM-10 t1 45c362c9 answer 6e8417bd): a new login here whose
# @description account differs from the login before it (or that follows no
# @description login) is a human sign-in, recorded in <state>/login.state;
# @description it is published with a sign-in claim (--signed-in-at, and
# @description --base-gen: the hub generation this box last saw), which any
# @description trusted box may make and which may switch the account on the
# @description hub. A login of the same account is a renewal: no claim. A
# @description renewal of another account than the hub's is not sent (the
# @description replicator takes the hub's newer sign-in); a claim the hub
# @description refuses (stale_signin, signin_future) marks the login stale,
# @description exit 0.
# @description The login is the fleet agent user's (box.env SPOOL_AGENT_USER),
# @description whatever user the cron runs as; none named = FATAL, exit 2.
# @description Prints sha prefixes, the account label, box ids and times only.
# @description Dry run unless DRY_RUN=0.
# @param DRY_RUN (optional) - 1 (default) or 0
# @param AUTH_REPLICA_ENV (optional) - dev or prd, default box.env SPOOL_FLEET_ENV, else cnf env.box.auth_replicator.fleet.env
# @param AUTH_REPLICA_TENANT (optional) - the fleet workspace, default box.env SPOOL_FLEET_TENANT, else cnf env.box.auth_replicator.fleet.tenant
# @param AUTH_REPLICA_RECHECK_S (optional) - s between hub reads while the login is unchanged, default 600
# @param AUTH_REPLICA_HUB_CMD (optional, tests) - stands in for the hub: gets `auth-replica recipients|publish ...`
# @param AUTH_REPLICA_CRED_CMD (optional, tests) - the login helper, default agent-login-cred.sh
# @param AUTH_REPLICA_STATE_DIR (optional) - default <var app dir>/auth-replica
# @param AUTH_REPLICA_TMP (optional, tests) - the parent of the 0700 directory, default /dev/shm
# @example ./run -a do_spl_auth_replica_publish
# @example DRY_RUN=0 ./run -a do_spl_auth_replica_publish
#------------------------------------------------------------------------------
do_spl_auth_replica_publish() { _arn_locked _arp_run; }

# _arp_run: a renewed login a stand-in still keeps, one publish tick, then the renewal lease this box holds, if any,
# against the hub read back (spec 058 auth-replicator.md 2.9).
_arp_run() {
  local rc=0
  spl_ars_finish
  _arp_tick || rc=$?
  spl_arl_settle
  return "$rc"
}

# _arp_tick: one publish tick, under the Auth Replicator tick lock.
_arp_tick() {
  local dry="${DRY_RUN:-1}" st stat sha exp label prev now rc rcp want have hexp ARP_USER sgen sat skind hl
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  ARP_USER="$(spl_auth_replica_agent_user 2>&1)" || { _arp_say "$ARP_USER"; return 2; }
  st="$(spl_auth_replica_state_dir 2>&1)" || { _arp_say "$st"; return 1; }
  mkdir -p "$st" 2>/dev/null || { _arp_say "FATAL cannot create $st"; return 1; }
  stat="$(_arp_cred stat 2>/dev/null)"; label="$(_arp_cred acct 2>/dev/null)"
  read -r sha exp _ <<<"$stat"
  [[ "$stat" == none ]] && _arn_none "$st" "$dry"
  [[ "$sha" =~ ^[0-9a-f]{12}$ && "$exp" =~ ^[1-9][0-9]*$ && "$label" =~ ^acct-[0-9a-f]{8}$ ]] ||
    { _arp_say "nothing to publish: no Claude login with an account and an expiry here (${stat:-none}, ${label:-none})"; return 0; }
  [[ "$(cat "$st/fetched.sha" 2>/dev/null)" == "$sha" ]] &&
    { _arp_say "up to date ($label $sha, fetched from the hub: never sent back)"; return 0; }
  now="$(date +%s)"; prev="$(cat "$st/publish.last" 2>/dev/null)"
  read -r sgen sat skind <<<"$(_arn_classify "$st" "$dry" "$sha" "$label" "$now")"
  [[ "$skind" == signin ]] && prev=""
  if [[ "$prev" == "$sha "* ]] && (( now - ${prev##* } < ${AUTH_REPLICA_RECHECK_S:-600} )); then
    _arp_say "up to date ($label $sha, checked $(( (now - ${prev##* }) / 60 )) min ago)"; return 0
  fi
  rcp="$(spl_auth_replica_spool recipients --kind claude 2>&1)"; rc=$?
  if ((rc != 0)); then
    [[ "$rcp" =~ refused:\ (untrusted|revoked) ]] && { _arp_say "nothing to do: the hub answers ${BASH_REMATCH[1]} (this box is not trusted)"; return 0; }
    _arp_say "FAILED the hub read: $(tail -n 1 <<<"$rcp")"; return 1
  fi
  rcp="$(grep -m 1 '^{' <<<"$rcp")"
  _arn_hub_gen "$st" "$dry" "$(jq -r '.signin_gen // 0' <<<"$rcp" 2>/dev/null)" >/dev/null
  hl="$(jq -r '.account_label // empty' <<<"$rcp" 2>/dev/null)"
  [[ "$skind" == unknown ]] && _arn_baseline "$st" "$dry" "$sha" "$label" "$hl" "$(jq -r '.signin_gen // 0' <<<"$rcp" 2>/dev/null)"
  if [[ "$skind" != signin && -n "$hl" && "$hl" != "$label" ]]; then
    _arp_say "nothing to publish: the login here ($label) is a renewal of another account than the hub's sign-in ($hl, generation $(jq -r '.signin_gen // 0' <<<"$rcp")); the replicator takes the hub's"
    _arp_keep "$st" "$sha" "$now" "$dry"; return 0
  fi
  want="$(jq -r '[.recipients[].recipient] | sort | join(",")' <<<"$rcp" 2>/dev/null)"
  have="$(jq -r '(.sealed_to // []) | sort | join(",")' <<<"$rcp" 2>/dev/null)"
  [[ -n "$want" ]] || { _arp_say "nothing to publish: no other trusted box holds a desk key yet"; _arp_keep "$st" "$sha" "$now" "$dry"; return 0; }
  hexp="$(jq -r '.expires_at // empty' <<<"$rcp" | xargs -r -I{} date -u -d {} +%s 2>/dev/null)"
  if [[ "$skind" != signin && "$hl" == "$label" && "$hexp" =~ ^[0-9]+$ ]] && ((hexp > exp / 1000)); then
    _arp_say "nothing to publish: the hub holds a newer sign-in of $label (expires $(date -u -d "@$hexp" +%FT%TZ)); the replicator takes it"
    _arp_keep "$st" "$sha" "$now" "$dry"; return 0
  fi
  if [[ "$prev" == "$sha "* && "$want" == "$have" ]]; then
    _arp_say "up to date ($label $sha, sealed to $(jq -r '[.recipients[].box] | join(",")' <<<"$rcp"))"; _arp_keep "$st" "$sha" "$now" "$dry"; return 0
  fi
  [[ "$dry" == 1 ]] && { _arp_say "PLAN publish $label $sha (expires $(date -u -d "@$((exp / 1000))" +%FT%TZ))$([[ "$skind" == signin ]] && echo " as a sign-in (signed in $(date -u -d "@$sat" +%FT%TZ), base generation $sgen)") to $(jq -r '[.recipients[].box] | join(",")' <<<"$rcp") (DRY_RUN)"; return 0; }
  ARP_SIGNIN=(); [[ "$skind" == signin ]] && ARP_SIGNIN=(--signed-in-at "$(date -u -d "@$sat" +%FT%TZ)" --base-gen "$sgen")
  _arp_publish "$sha" "$exp" "$label" || return
  _arp_keep "$st" "$sha" "$now" 0
  case "$ARP_RESULT" in
    published) [[ "$skind" == signin ]] && _arn_published "$st" 0 "$sha" "$label" "$sgen" "$sat" "$ARP_OUT" ;;
    stale_signin | signin_future) _arn_put "$st" 0 "$sha" "$label" "$sgen" "$sat" stale ;;
  esac
  return 0
}

_arp_say() { echo "auth-replica-publish: $*"; }

_arp_cred() { spl_auth_replica_cred "$ARP_USER" "$@"; }

# _arp_keep <state dir> <sha> <now> <dry>: the last published / checked login.
_arp_keep() { [[ "$4" == 0 ]] && printf '%s %s\n' "$2" "$3" >"$1/publish.last"; return 0; }

# _arp_publish <sha> <expiresAt ms> <label>: probe, copy into a 0700 dir, publish.
_arp_publish() {
  local d pv out rc f acct files tok
  ARP_RESULT=""; ARP_OUT=""
  umask 077 # every file of the login lands 0600 in the 0700 directory
  # a stand-in's stripped copy, on the hub, would leave no box able to renew.
  # Only a login that WAS read says "no": a failed read or jq is tried again.
  tok="$(_arp_cred get 2>/dev/null | jq -r '.claudeAiOauth | objects | if (.refreshToken | type == "string" and length > 0) then "yes" else "no" end' 2>/dev/null)"
  [[ "$tok" != no ]] || { _arp_say "nothing published: the login here has no renewal token (another box renews it)"; return 0; }
  [[ "$tok" == yes ]] || { _arp_say "FAILED reading the login's renewal token: nothing published, tried again at the next tick"; return 1; }
  pv="$(_arp_cred probe 2>/dev/null | sed -n 1p)"
  [[ "${pv%% *}" == ok ]] || { _arp_say "REFUSED the login here does not probe ok (${pv%% *}): nothing published"; return 1; }
  mapfile -t files < <(spl_auth_replica_files files)
  acct="$(spl_auth_replica_files account)"
  [[ ${#files[@]} -ge 1 && -n "$acct" ]] || { _arp_say "FATAL no cnf env.box.agent_cred_sync.claude.main files and account"; return 1; }
  d="$(spl_auth_replica_tmpdir)" || { _arp_say "FATAL no private temp directory"; return 1; }
  for f in "${files[@]}"; do
    mkdir -p "$d/$(dirname "$f")" && _arp_cred fget "$f" >"$d/$f" 2>/dev/null && [[ -s "$d/$f" ]] ||
      { rm -rf -- "$d"; _arp_say "FAILED reading $f of the login: nothing published"; return 1; }
  done
  _arp_cred facctget "$acct" >"$d/$acct" 2>/dev/null && [[ -s "$d/$acct" ]] || { rm -rf -- "$d"; _arp_say "FAILED reading the account: nothing published"; return 1; }
  [[ "$(sha256sum "$d/${files[0]}" | cut -c1-12)" == "$1" ]] ||
    { rm -rf -- "$d"; _arp_say "the login changed while it was read: the next tick publishes it"; return 1; }
  out="$(spl_auth_replica_spool publish --kind claude --dir "$d" --account "$3" --expires-at "$2" "${ARP_SIGNIN[@]}" 2>&1)"; rc=$?
  rm -rf -- "$d"
  if ((rc != 0)); then
    [[ "$out" =~ refused:\ (not_newer|other_account|no_blob) ]] && { ARP_RESULT="${BASH_REMATCH[1]}"; _arp_say "nothing to do: the hub answers ${BASH_REMATCH[1]} (a renewal never switches the account)"; return 0; }
    [[ "$out" =~ refused:\ (stale_signin|signin_future) ]] && { ARP_RESULT="${BASH_REMATCH[1]}"; _arp_say "nothing to do: the hub answers ${BASH_REMATCH[1]} (it holds a newer sign-in; the replicator takes it)"; return 0; }
    _arp_say "FAILED the publish: $(tail -n 1 <<<"$out")"; return 1
  fi
  ARP_RESULT=published; ARP_OUT="$(grep -m 1 '^{' <<<"$out")"
  local how=""
  ((${#ARP_SIGNIN[@]})) && how=" as a sign-in, generation $(jq -r '.signin_gen // "?"' <<<"$ARP_OUT" 2>/dev/null)"
  _arp_say "published $3 $1$how to $(jq -r '"\(.sealed_to | join(",")) at \(.published_at)"' <<<"$ARP_OUT" 2>/dev/null)"
}

# spl_auth_replica_files files|account: the cnf claude main login's files
# (one per line) or its account file (env.box.agent_cred_sync.claude.main).
spl_auth_replica_files() {
  local cnf="${AUTH_REPLICA_CNF:-}"
  if [[ -z "$cnf" && "$(basename "${PROJ_PATH:-}")" =~ ^([a-z]+-[a-z]+)-orc$ ]]; then
    cnf="$APP_PATH/${BASH_REMATCH[1]}-cnf/${BASH_REMATCH[1]}/all.env.yaml"
  fi
  case "$1" in
    files) yq -r '.env.box.agent_cred_sync.claude.main.files // [] | .[]' "$cnf" 2>/dev/null ;;
    account) yq -r '.env.box.agent_cred_sync.claude.main.account // ""' "$cnf" 2>/dev/null ;;
  esac
}
