#!/bin/bash
#------------------------------------------------------------------------------
# @description The Auth Replicator (SPL-7854, spec 058 "Auth Replicator"; owner
# @description HUM-10 t1 4c62d073 msgs c5eeae69, 63d8d654, 2ab64983, 57d3813f):
# @description on a box an owner or admin trusted (a replica, or the source
# @description taking a replica's renewal back), fetch the workspace's
# @description Claude Code sign-in from the hub and install it as this box's
# @description agent login on EVERY run, also when it is the same or of the
# @description same expiry (SPL-8156, owner HUM-10 t1 45c362c9 msg 2f0d2487:
# @description "I want the login auth to BE replicate even if nothing has
# @description changed"; never an older one, never another account). Every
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
# @description box, CRED_ALWAYS=1, with every guard of the sync: never older; another
# @description account label on the main login only between two TRUSTED accounts
# @description (SPL-8387: the standing go, owner HUM-10 t1 811203de msg d39c2734
# @description "set it now to replicate the auth automatically", passed as
# @description CRED_REPLACE_ACCOUNT; the trusted list, msgs 2e1298b8 and 176565ca:
# @description one list for the whole fleet, the private overlay's section
# @description claude_trusted_accounts plus cnf env.box.auth_replicator.trusted_accounts,
# @description handed to the sync as CRED_REPLACE_TRUSTED, sha256 of each lowercased
# @description address, never an address); any other account still REFUSED, exit 2;
# @description an unlabelled target still refused; temp + mv mode 600 with the
# @description old file kept as .bak-cred-<UTC>, a headless `claude -p` proof,
# @description and the old files put back when the proof fails. Running
# @description agents keep working: the same file swap the ssh sync does. The
# @description directory is removed on every path. When the login here is then
# @description the fetched one, its sha goes to <state>/fetched.sha, so
# @description do_spl_auth_replica_publish never sends it back. A box the hub
# @description does not trust (untrusted, revoked), with nothing published
# @description (no_blob) or that published the stored copy itself (own_copy)
# @description logs one line and exits 0. One line per real run: "login
# @description <sha12 before> -> <sha12 after>, expires <UTC>, changed=yes|no".
# @description changed compares the login's renewal-blind id (agent-login-cred.sh
# @description ident: the sorted JSON without refreshToken and
# @description refreshTokenExpiresAt), never the file sha (SPL-8374: a box that
# @description strips the renewal token and the hub copy that carries it are
# @description one login; counted as a change, every seat restarted each run).
# @description On a box whose box.env says it does not renew the login (cnf
# @description login_renew.box_env_key, SPOOL_LOGIN_RENEW=0; unset = cnf
# @description login_renew.default, 1) the fetched login loses its renewal token (the
# @description kind's registry entry, strip_refresh) before the install (SPL-8436), so that box
# @description never holds the renewal token; the box that renews is unchanged.
# @description Then the resume, only for a kind whose registry entry says resume: true
# @description (SPL-10220; SPL-8156, owner msgs ca68fe31 and 3daa84d5):
# @description changed=yes (a renewal) starts ONE plain `claude -p` as the
# @description agent user (a flock, <state>/checker.lock: one at a time) with
# @description a fixed prompt: run do_spl_auth_replica_resume with
# @description AUTH_REPLICA_CHANGED=1 (every running claude seat resumes its
# @description own session), answer its last line and RESUME-DONE <rc>, exit;
# @description the replicator sends that line as one spool note to the dispatch
# @description lease holder (the claude's window has no agent id, so a send from
# @description there is refused, SPL-9904); that claude is also the proof the new login works. When it does not
# @description start, fails or never answers RESUME-DONE, the replicator logs
# @description it and runs the same action itself (no model in that path, so
# @description a spent limit still heals). changed=no runs the shell action
# @description alone: only seats stuck on the login or limit screen restart.
# @description A resume after a renewal is done only when it ran to its end
# @description (exit 0 or 1, SPL-8361; 76 = it left a seat whose own check runs,
# @description SPL-8862: still pending, the next tick looks again). <state>/resume.pending, the epoch of
# @description the try, is written BEFORE the first try and removed only by
# @description such an end; any other end (75: the tick lock still held or not
# @description openable; another checker running; the tick killed) keeps it, and every later
# @description tick of this cron, also one that skips or fails its fetch, runs
# @description the shell resume again with AUTH_REPLICA_SINCE=<that epoch>: a
# @description seat restarted since then is left alone, so a retry cut off by
# @description the cron's time limit goes on where it stopped. A seat still marked
# @description stopped (login-check's state dir, stopped.<id>) after a resume that
# @description ran is tried again by each next tick (SPL-9904), until the resume
# @description starts it or gives it up with one note.
# @description Every tick, however it ends (skipped, refused, failed, a dry run),
# @description looks once at the seats parked on Claude's account dialog
# @description (SPL-8508, _ar_parked): the resume does it when it ran to its end,
# @description else its AUTH_REPLICA_PARKED_ONLY=1 step alone, which stops and
# @description restores no seat and never changes this tick's exit.
# @description A tick the login check starts (SPL-10026, AUTH_REPLICA_DEAD_SHA)
# @description fetches whatever every_min and the file's expiry say, while the
# @description login here is still that one; the hub's same dead copy is not
# @description installed and no seat is restarted onto it. An untrusted or
# @description revoked answer leaves <state>/untrusted, any other removes it:
# @description the login check starts nothing while it is there.
# @description Every tick, however it ends, on a box that renews: a main claude
# @description login with no renewal token is one blocker to the dispatch holder
# @description and one to the orchestrator, with the time the login ends; again only
# @description for another login or end time (SPL-10460, <state>/no-renewal.*).
# @description Prints names, the account label and
# @description times only, never a byte of the sign-in. The login is the fleet
# @description agent user's (box.env SPOOL_AGENT_USER, passed to the sync as
# @description CRED_AGENT_USER), whatever user the cron runs as; none named =
# @description FATAL, exit 2. The newest login wins (SPL-8158, spec 058
# @description section 2.6): a tick inside every_min still fetches when the
# @description hub holds a newer sign-in of another account; such a copy
# @description replaces the main login here (the standing go and the trusted
# @description list go to the sync only then: both accounts trusted, never an
# @description older token, every other guard kept) only when the login here is a
# @description known older one (<state>/login.state: a renewal, a fetched
# @description copy or a published sign-in of a lower generation, or a
# @description refused one), never a sign-in made here that the hub has not
# @description stored yet. Dry run unless DRY_RUN=0.
# @param DRY_RUN (optional) - 1 (default) or 0
# @param AUTH_REPLICA_FORCE (optional) - 1 = run now, whatever every_min says
# @param AUTH_REPLICA_DEAD_SHA (optional) - set by the login check: the sha12 of the login here that probes expired; fetch now, unless another tick replaced it or fetched in the last 50 s
# @param AUTH_REPLICA_KIND (optional) - the kind whose sign-in is fetched, default the one kind cnf env.box.agent_cred_sync.<kind>.main.replicate switches on; unknown or off = FATAL, exit 2
# @param AUTH_REPLICA_ENV (optional) - dev or prd, default box.env SPOOL_FLEET_ENV, else cnf env.box.auth_replicator.fleet.env
# @param AUTH_REPLICA_TENANT (optional) - the fleet workspace, default box.env SPOOL_FLEET_TENANT, else cnf env.box.auth_replicator.fleet.tenant
# @param AUTH_REPLICA_HUB_CMD (optional, tests) - stands in for the hub: gets `auth-replica fetch --kind <kind> --dir <d>`
# @param SPL_PRIVATE_CNF (optional) - the private overlay that holds claude_trusted_accounts, default the user's own
# @param AUTH_REPLICA_SYNC_CMD (optional, tests) - the sync, default do_spl_agent_cred_sync
# @param SPOOL_LOGIN_RENEW (optional) - box.env (key name: cnf env.box.auth_replicator.login_renew.box_env_key): 0 = another box renews, the renewal token is stripped before the install; unset = cnf login_renew.default
# @param AUTH_REPLICA_STATE_DIR (optional) - default <var app dir>/auth-replica
# @param AUTH_REPLICA_TMP (optional, tests) - the parent of the 0700 directory, default /dev/shm
# @param AUTH_REPLICA_CHECKER_CMD (optional, tests) - stands in for the checker claude: gets the prompt as $1
# @param AUTH_REPLICA_CHECKER_TIMEOUT (optional) - s the checker claude may run, default 900
# @param AUTH_REPLICA_RESUME_CMD (optional, tests) - the resume action, default do_spl_auth_replica_resume
# @example ./run -a do_spl_auth_replicator
# @example AUTH_REPLICA_FORCE=1 DRY_RUN=0 ./run -a do_spl_auth_replicator
#------------------------------------------------------------------------------
do_spl_auth_replicator() { _arn_locked _ar_run; }

# _ar_run: one tick, then the resume still pending from an earlier one, then
# the parked seats unless a resume looked at them; the tick's exit. The Auth Replicator tick lock (_arn_locked) goes around both.
# A kind with no resume, or none resolved: the tick alone.
_ar_run() {
  local rc AR_TRIED=0 AR_RAN=0 AR_LOOKED=0 AR_KIND=""
  _ar_tick; rc=$?
  _ar_renewal_alarm
  _ar_resumes || return "$rc"
  # a tick for a dead login starts no seat: the cron row's own tick retries
  ((AR_TRIED)) || [[ -n "${AUTH_REPLICA_DEAD_SHA:-}" ]] || _ar_retry
  ((AR_LOOKED)) || _ar_parked
  return "$rc"
}

# _ar_resumes: 0 when the kind's seats are resumed after an install (registry
# resume: true). An entry that cannot be read = 0 too: the resume itself then
# says it did not run, and stays pending.
_ar_resumes() {
  local r rc
  r="$(spl_auth_replica_slot .resume 2>/dev/null)"; rc=$?
  ((rc != 2)) || return 1 # no kind resolved
  ((rc != 0)) || [[ "$r" == true ]]
}

# _ar_parked: the seats parked on Claude's account dialog (SPL-8508), on a
# tick whose resume did not run to its end (AR_LOOKED=0) or that had none. No
# seat is stopped or restored. One line when a seat is parked or no pane can be
# read, one WARN when the look itself fails, else silent. After a resume that
# did not run it does not wait for login-check's lock a second time.
_ar_parked() {
  local out rc last lw="${AUTH_REPLICA_RESUME_LOCK_WAIT:-}"
  [[ "${DRY_RUN:-1}" == [01] ]] || return 0
  ((AR_TRIED || AR_RAN)) && lw=0
  _ar_resume_load
  out="$(AUTH_REPLICA_PARKED_ONLY=1 AUTH_REPLICA_CHANGED=0 AUTH_REPLICA_SINCE="" AUTH_REPLICA_RESUME_LOCK_WAIT="$lw" DRY_RUN="${DRY_RUN:-1}" \
    ${AUTH_REPLICA_RESUME_CMD:-do_spl_auth_replica_resume} 2>&1)"; rc=$?
  last="$(tail -n 1 <<<"$out")"
  if ((rc > 1)); then _ar_say "WARN the look at the parked seats failed (exit $rc): $last"; return 0; fi
  [[ -n "$out" && ! "$last" =~ \ parked=0(\ |$) ]] || return 0
  sed '$d; s/^/  /' <<<"$out"; _ar_say "$last"
}

# _ar_tick: one tick, the fetch to the resume. AR_TRIED=1 = the resume after
# a renewal was tried in it.
_ar_tick() {
  local dry="${DRY_RUN:-1}" here st every last now d out rc fsha user before after aexp bid aid ch sw go tr k
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  user="$(spl_auth_replica_agent_user 2>&1)" || { _ar_say "$user"; return 2; }
  k="$(spl_auth_replica_kind 2>&1)" || { _ar_say "$k"; return 2; }
  AR_KIND="$k"
  here="$(spl_box_key SPOOL_BOX_TAG)"
  [[ "$here" =~ ^[a-z0-9][a-z0-9-]{0,31}$ && "$here" != auth-replica ]] || { _ar_say "FATAL box.env names no SPOOL_BOX_TAG"; return 2; }
  st="$(spl_auth_replica_state_dir 2>&1)" || { _ar_say "$st"; return 1; }
  mkdir -p "$st" 2>/dev/null || { _ar_say "FATAL cannot create $st"; return 1; }
  every="$(spl_auth_replica_cnf every_min 30)"
  [[ "$every" =~ ^[1-9][0-9]*$ ]] || { _ar_say "FATAL cnf env.box.auth_replicator.every_min must be minutes, got '$every'"; return 1; }
  now="$(date +%s)"; last="$(cat "$st/replicator.last" 2>/dev/null)"
  if [[ -n "${AUTH_REPLICA_DEAD_SHA:-}" ]]; then
    _ar_dead_due "$user" "$now" "$last" || return 0
  elif [[ "${AUTH_REPLICA_FORCE:-0}" != 1 && "$last" =~ ^[0-9]+$ ]] && ((now - last < every * 60)) && ! _ar_expiring "$user" "$now" && ! _arn_hub_newer "$st" "$user"; then
    _ar_say "skip: the last fetch was $(((now - last) / 60)) min ago (every $every min)"; return 0
  fi
  d="$(spl_auth_replica_tmpdir)" || { _ar_say "FATAL no private temp directory"; return 1; }
  ((dry == 0)) && _ar_enroll
  out="$(_ar_fetch "$d")"; rc=$?
  if ((rc != 0)); then rm -rf -- "$d"; _ar_refused "$out" "$now" "$st" "$dry"; return; fi
  rm -f -- "$st/untrusted"
  _ar_say "fetched $(jq -r '"\(.account_label) expires \(.expires_at), published \(.published_at)"' <<<"$out" 2>/dev/null)"
  _ar_strip_renewal "$d" || { rm -rf -- "$d"; return 1; }
  before="$(spl_auth_replica_cred "$user" stat 2>/dev/null | cut -d' ' -f1)"; bid="$(_ar_ident "$user")"
  fsha="$(sha256sum "$d/$(spl_auth_replica_files files | sed -n 1p)" 2>/dev/null | cut -c1-12)"
  if [[ -n "${AUTH_REPLICA_DEAD_SHA:-}" && "$fsha" == "$before" ]]; then
    rm -rf -- "$d"; _ar_say "the hub still holds the login $before, which probes expired here: nothing installed"; return 0
  fi
  sw="$(_arn_switch "$st" "$user" "$out" "$dry")"
  go=""; tr=""; ((sw)) && { go="$(_ar_go)"; tr="$(_ar_trusted "$(spl_auth_replica_slot .trusted)")"; }
  CRED_AGENT_USER="$user" CRED_VENDOR="$AR_KIND" CRED_SRC_BOX=auth-replica CRED_DST_BOX="$here" CRED_PEERS="auth-replica=$d" SPOOL_BOX_TAG="$here" \
    CRED_PEER_CMD="bash $PROJ_PATH/src/bash/scripts/auth-replica-peer.sh" CRED_ALWAYS=1 DRY_RUN="$dry" \
    CRED_REPLACE_ACCOUNT="$go" CRED_REPLACE_TRUSTED="$tr" ${AUTH_REPLICA_SYNC_CMD:-do_spl_agent_cred_sync}
  rc=$?
  rm -rf -- "$d"
  ((dry == 0 && rc == 0)) && printf '%s\n' "$now" >"$st/replicator.last"
  ((dry == 0 && rc == 0)) && [[ -n "$fsha" && "$(spl_auth_replica_cred "$user" stat 2>/dev/null | cut -d' ' -f1)" == "$fsha" ]] &&
    printf '%s\n' "$fsha" >"$st/fetched.sha"
  ((rc == 0)) && _arn_fetched "$st" "$user" "$fsha" "$out" "$dry"
  ((dry == 0 && rc == 0)) || return "$rc"
  read -r after aexp _ < <(spl_auth_replica_cred "$user" stat 2>/dev/null)
  aid="$(_ar_ident "$user")"; ch=no; [[ "$bid" != "$aid" ]] && ch=yes
  if [[ "$bid" == unreadable || "$aid" == unreadable ]]; then
    _ar_say "WARN the login's id cannot be read (jq missing or failing): changed= falls back to the file sha"
    ch=no; [[ "${before:-none}" != "${after:-none}" ]] && ch=yes
  fi
  _ar_say "login ${before:-none} -> ${after:-none} (id $bid -> $aid), expires $(_ar_utc "$aexp"), changed=$ch"
  _ar_resumes || return 0
  if [[ "$ch" == yes ]]; then _ar_checker "$st" "$user" "$here"; elif [[ -z "${AUTH_REPLICA_DEAD_SHA:-}" ]]; then _ar_resume 0; fi
  return 0
}

# _ar_dead_due <user> <now> <last>: 0 when a tick the login check started for
# AUTH_REPLICA_DEAD_SHA has work: that login is still here (the cron row's
# tick, waited for at the lock, may have replaced it) and no fetch started in
# the last 50 s.
_ar_dead_due() {
  local sha
  read -r sha _ < <(spl_auth_replica_cred "$1" stat 2>/dev/null)
  if [[ "$sha" != "$AUTH_REPLICA_DEAD_SHA" ]]; then _ar_say "skip: the login that probed expired ($AUTH_REPLICA_DEAD_SHA) is no longer here (${sha:-none})"; return 1; fi
  if [[ "$3" =~ ^[0-9]+$ ]] && (($2 - $3 < 50)); then _ar_say "skip: the last fetch was $(($2 - $3)) s ago"; return 1; fi
  _ar_say "the login here ($sha) probes expired: fetching now"
}

# _ar_ident <user>: the login's renewal-blind id (agent-login-cred.sh ident);
# "none" when there is no login, "unreadable" when the helper cannot read it
# (jq missing or failing, a broken file): the caller then compares the file
# sha, never two equal "none"s (R7 c-339 W1).
_ar_ident() {
  local out id
  out="$(spl_auth_replica_cred "$1" ident 2>/dev/null)" || { printf unreadable; return 0; }
  read -r id _ <<<"$out"
  if [[ "$id" =~ ^[0-9a-f]{12}$ || "$id" == none ]]; then printf '%s' "$id"; else printf unreadable; fi
}

# _ar_strip_renewal <dir>: on a box that does not renew the login (box.env
# <cnf login_renew.box_env_key> = 0; unset = cnf login_renew.default), the
# fetched login loses the jq paths of the kind's registry entry, strip_refresh, in
# <dir>, BEFORE the sync installs it (SPL-8436: only one box renews, the
# others never hold the renewal token, not even until a box cron strips it).
# The id (_ar_ident) is blind to both keys, so the install stays changed=no.
# A box that renews, or a kind with no strip_refresh (each box renews its own
# copy): nothing touched. A bad value, an entry that cannot be read, a
# helper_ops: slot kind with no strip_refresh or a failed strip = FATAL, exit 1,
# nothing installed.
_ar_strip_renewal() {
  local key renew f paths ops
  renew="$(_ar_renews)" || { echo "$renew"; return 1; }
  read -r renew key <<<"$renew"
  ((renew)) && return 0
  paths="$(spl_auth_replica_slot '.strip_refresh // [] | join(", ")')" && ops="$(spl_auth_replica_slot .helper_ops)" &&
    [[ "$paths" =~ ^(\.[A-Za-z0-9_.]+(, \.[A-Za-z0-9_.]+)*)?$ && ( -n "$paths" || "$ops" != slot ) ]] ||
    { _ar_say "FATAL $key=0 and cnf env.box.agent_cred_sync.$AR_KIND.main.strip_refresh names no renewal token: nothing installed"; return 1; }
  [[ -n "$paths" ]] || return 0
  f="$1/$(spl_auth_replica_files files | sed -n 1p)"
  if ! { [[ -f "$f" ]] && (umask 077 && jq -c "del($paths)" "$f" >"$f.strip" 2>/dev/null) &&
    [[ -s "$f.strip" ]] && mv -f -- "$f.strip" "$f"; }; then
    rm -f -- "$f.strip"; _ar_say "FATAL $key=0 and the fetched login's renewal token cannot be stripped (jq missing or failing): nothing installed"; return 1
  fi
  _ar_say "$key=0 (another box renews the login): the renewal token stripped before the install"
}

# _ar_renews: "<0|1> <key>", whether this box renews the login, from box.env's
# <key> (cnf login_renew); a bad key or value = the FATAL line, exit 1.
_ar_renews() {
  local key renew
  key="$(spl_auth_replica_cnf login_renew.box_env_key SPOOL_LOGIN_RENEW)"
  [[ "$key" =~ ^[A-Z_][A-Z0-9_]*$ ]] || { _ar_say "FATAL cnf env.box.auth_replicator.login_renew.box_env_key is no box.env key, got '$key'"; return 1; }
  renew="$(spl_box_key "$key")"; [[ -n "$renew" ]] || renew="$(spl_auth_replica_cnf login_renew.default 1)"
  [[ "$renew" == 0 || "$renew" == 1 ]] || { _ar_say "FATAL box.env $key must be 0 or 1, got '$renew'"; return 1; }
  echo "$renew $key"
}

# _ar_renewal_alarm (SPL-10460): this box renews the claude login and the login
# here has no renewal token: a blocker to the dispatch holder and one to the
# orchestrator (one when they are the same). <state>/no-renewal.<role> holds the
# "<id> <expiresAt>" last sent, written after the send: a failed send is tried
# by the next tick. Never changes the tick's exit.
_ar_renewal_alarm() {
  local st user renew has id exp tag role to holder body send="${LOGIN_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  [[ "$AR_KIND" == claude && "${DRY_RUN:-1}" == [01] ]] || return 0
  renew="$(_ar_renews)" || { echo "$renew"; return 0; }
  [[ "$renew" == 1\ * ]] || return 0
  user="$(spl_auth_replica_agent_user 2>/dev/null)" && st="$(spl_auth_replica_state_dir 2>/dev/null)" || return 0
  has="$(spl_auth_replica_cred "$user" renewal 2>/dev/null)" && read -r id exp < <(spl_auth_replica_cred "$user" ident 2>/dev/null) ||
    { _ar_say "WARN the login's renewal token cannot be told (jq missing or failing)"; return 0; }
  [[ "$has" == no ]] || return 0
  tag="$(spl_box_key SPOOL_BOX_TAG)"
  body="**auth-replicator@${tag:-box}**: this box renews the fleet's Claude login, and the login here has no renewal token: nothing can renew it. It ends at $(_ar_utc "$exp"). A person must sign in again on this box before then."
  _ar_say "the login here has no renewal token and this box renews it: it ends at $(_ar_utc "$exp")"
  declare -F _lc_alert_to >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/spl-agent-login-check.func.sh"
  _lc_deps; SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
  holder="$(LC_TAG="$tag" _lc_alert_to)"
  for role in holder orchestrator; do
    to=orchestrator; [[ "$role" == orchestrator ]] || to="$holder"
    [[ "$role" == holder && "$to" == orchestrator ]] && continue
    [[ "$(cat "$st/no-renewal.$role" 2>/dev/null)" != "$id $exp" ]] || continue
    [[ "${DRY_RUN:-1}" == 0 ]] || { _ar_say "PLAN a blocker to $to: the missing renewal token"; continue; }
    if SPOOL_ROOT="$SPOOL_ROOT" SPOOL_ASKS=0 bash "$send" --from "$(_lc_alert_from)" --to "$to" --kind blocker \
      --task dispatch-auth-replica-renewal --no-ask --body "$body" >/dev/null 2>&1; then
      echo "$id $exp" >"$st/no-renewal.$role" || _ar_say "WARN cannot write $st/no-renewal.$role: the blocker may be sent again"
    else _ar_say "WARN the blocker about the missing renewal token to $to was not sent: the next tick tries again"; fi
  done
}

_ar_utc() { [[ "$1" =~ ^[0-9]+$ ]] && date -u -d "@$(($1 / 1000))" +%FT%TZ || echo '?'; }

# _ar_resume <changed> [state dir] [since]: the shell resume, its lines
# indented; its exit is reported, never the replicator's, and settles the
# pending mark of a changed login. Seats restarted since <since> stay.
_ar_resume() {
  local rc; AR_RAN=1
  _ar_resume_load
  AUTH_REPLICA_CHANGED="$1" AUTH_REPLICA_SINCE="${3:-}" DRY_RUN=0 ${AUTH_REPLICA_RESUME_CMD:-do_spl_auth_replica_resume} 2>&1 | sed 's/^/  /'
  rc="${PIPESTATUS[0]}"; ((rc == 0 || rc == 76)) || _ar_say "WARN the resume exited $rc"
  ((rc > 1 && rc != 76)) || AR_LOOKED=1
  [[ "$1" != 1 ]] || _ar_settle "$2" "$rc" "$3"
  return 0
}

_ar_resume_load() {
  [[ -n "${AUTH_REPLICA_RESUME_CMD:-}" ]] || declare -F do_spl_auth_replica_resume >/dev/null ||
    source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/spl-auth-replica-resume.func.sh"
}

# _ar_settle <state dir> <rc> <since>: the one owner of <state>/resume.pending.
# 0 or 1 = the resume ran to its end: the mark goes, unless it is of a later
# renewal than this try. 76 = it ran, but left a seat whose own check runs
# (SPL-8862): the mark stays. Anything else = it did not: the mark stays, or is
# made with <since>, for the next tick.
_ar_settle() {
  local f="$1/resume.pending" at
  at="$(cat "$f" 2>/dev/null)"
  if [[ "$2" == 0 || "$2" == 1 ]]; then
    [[ "$at" =~ ^[0-9]+$ ]] && ((at > $3)) || rm -f -- "$f"
    return 0
  fi
  [[ -n "$at" ]] || { echo "$3" >"$f"; } 2>/dev/null || { _ar_say "WARN cannot write $f: no tick retries the resume"; return 0; }
  [[ "$2" != 76 ]] || { _ar_say "a seat's own check runs: the next tick looks at it again"; return 0; }
  _ar_say "WARN the resume did not run to its end (exit $2): the next tick tries it again"
}

# _ar_retry: the resume still pending from an earlier tick, by the shell
# alone: no second checker claude for one renewal. In a dry run a plan only.
# None pending: the seats a resume left stopped (_ar_left).
_ar_retry() {
  local st at
  st="$(spl_auth_replica_state_dir 2>/dev/null)" && [[ -e "$st/resume.pending" ]] || { _ar_left; return 0; }
  at="$(cat "$st/resume.pending" 2>/dev/null)"
  if ! [[ "$at" =~ ^[0-9]{1,12}$ ]]; then
    at="$(date +%s)"; [[ "${DRY_RUN:-1}" != 0 ]] || echo "$at" >"$st/resume.pending"
  fi
  [[ "${DRY_RUN:-1}" == 0 ]] || { _ar_say "PLAN run the resume that is pending since $(date -u -d "@$at" +%FT%TZ)"; return 0; }
  _ar_say "the resume after a renewal is pending since $(date -u -d "@$at" +%FT%TZ): trying it again"
  _ar_resume 1 "$st" "$at"
}

# _ar_left: the resume for the seats still marked stopped (SPL-9904), unless
# one ran in this tick; it counts the tries and gives a seat up, not this.
_ar_left() {
  local d f ids=""
  ((${AR_RAN:-0})) && return 0
  declare -F _lc_state_dir >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/spl-agent-login-check.func.sh"
  d="$(_lc_state_dir 2>/dev/null)" || return 0
  for f in "$d"/stopped.*; do [[ -e "$f" ]] && ids+=" ${f##*/stopped.}"; done
  [[ -n "$ids" ]] || return 0
  [[ "${DRY_RUN:-1}" == 0 ]] || { _ar_say "PLAN run the resume again for the seats still stopped:$ids"; return 0; }
  _ar_say "still stopped after a resume:$ids: trying again"
  _ar_resume 0
}

# _ar_checker <state dir> <user> <tag>: ONE plain claude after a renewal
# (owner 3daa84d5). RESUME-DONE 0 or 1 in its answer = the resume ran; 75 =
# it did not run, 76 = it left a seat whose check runs: pending for the next tick; any other number or no such line
# = the shell resume runs here. Another checker running = skipped, pending.
# The mark is written first, with this renewal's epoch (an earlier renewal's
# mark moves to it), so a tick killed during the try (the cron's timeout 240)
# leaves the resume pending.
_ar_checker() {
  local out rc n at
  AR_TRIED=1; at="$(date +%s)"
  { echo "$at" >"$1/resume.pending"; } 2>/dev/null || _ar_say "WARN cannot write $1/resume.pending: a tick killed now leaves no retry"
  exec 7>>"$1/checker.lock" || { _ar_resume 1 "$1" "$at"; return 0; }
  flock -n 7 || { _ar_say "checker: another one runs - skipped"; exec 7>&-; _ar_settle "$1" 75 "$at"; return 0; }
  out="$(_ar_claude "$2" "$(_ar_prompt "$3")" 2>&1)"; rc=$?
  exec 7>&-
  n="$(sed -nE 's/^RESUME-DONE ([0-9]+)$/\1/p' <<<"$out" | tail -n 1)"
  if ((rc == 0)); then
    [[ ! "$n" =~ ^(0|1|75|76)$ ]] || _ar_note "$3" "$n" "$out"
    case "$n" in
      0 | 1) AR_LOOKED=1; _ar_say "checker: claude ran the resume, RESUME-DONE $n"; _ar_settle "$1" "$n" "$at"; return 0 ;;
      75 | 76) ((n == 75)) || AR_LOOKED=1; _ar_settle "$1" "$n" "$at"; return 0 ;;
    esac
  fi
  _ar_say "WARN checker: the claude did not finish (exit $rc: $(tail -n 1 <<<"$out" | cut -c1-160)); the shell resume runs instead"
  _ar_resume 1 "$1" "$at"
}

# _ar_claude <user> <prompt>: claude -p as the agent user, in this checkout,
# in its own window login-checker@<tag> of the box's tmux server, closed when
# it ends (spl_claude_window, the post-renewal probe's; SPL-9721, owner HUM-10
# t1 f11c6364 msg 18a45213). No window = no claude, exit 3: the shell resume.
_ar_claude() {
  if [[ -n "${AUTH_REPLICA_CHECKER_CMD:-}" ]]; then bash -c "$AUTH_REPLICA_CHECKER_CMD \"\$1\"" _ "$2"; return; fi
  local t="${AUTH_REPLICA_CHECKER_TIMEOUT:-900}" d sock st
  [[ "$t" =~ ^[1-9][0-9]*$ ]] || t=900
  d="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
  declare -F spl_claude_window >/dev/null || source "$d/spl-post-renewal-probe.func.sh"
  declare -F _ai_restore_window >/dev/null || source "$d/spl-agent-identity-restore.func.sh"
  declare -F _arr_socket >/dev/null || source "$d/spl-auth-replica-resume.func.sh"
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
  # shellcheck source=../features/spawn-agents/lib/agent-identity.inc.sh
  source "$PROJ_PATH/src/bash/features/spawn-agents/lib/agent-identity.inc.sh" || return 3
  st="$(spl_auth_replica_state_dir)" || return 3
  sock="$(_arr_socket)"; [[ -z "$sock" ]] || export SPOOL_TMUX_SOCKET="$sock"
  spl_claude_window "$t" "$1" login-checker "$st/checker/out" "$2" auth-replicator
  printf '%s\n' "$CW_OUT"
  return "$CW_RC"
}

# _ar_note <tag> <rc> <the checker's answer>: the resume's last line as one
# note to the dispatch lease holder, as login-check sends its own (_lc_alert):
# from this cron job, not from the checker's window, which has no agent id
# (spool-send.sh exits 10 there, SPL-9904).
_ar_note() {
  local to line send="${LOGIN_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  declare -F _lc_alert_to >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/spl-agent-login-check.func.sh"
  _lc_deps
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
  line="$(sed -nE 's/^.*(auth-replica-resume@[a-z0-9-]+: .{1,400}).*$/\1/p' <<<"$3" | tail -n 1)"
  to="$(LC_TAG="$1" _lc_alert_to)"
  SPOOL_ROOT="$SPOOL_ROOT" SPOOL_ASKS=0 bash "$send" --from "$(_lc_alert_from)" --to "$to" --kind note \
    --task dispatch-auth-replica-resume --no-ask \
    --body "${line:-auth-replica-resume@$1: the checker named no result line} (exit $2)" >/dev/null 2>&1 ||
    _ar_say "WARN the note about the resume to $to was not sent"
}

# _ar_prompt <tag>: the checker's fixed prompt.
_ar_prompt() {
  printf '%s\n' "You are the Auth Replicator's checker on box $1: a new Claude login was just installed here. Do exactly these steps, nothing else:" \
    "1. Run: cd $PROJ_PATH && ${AUTH_REPLICA_KIND:+AUTH_REPLICA_KIND=$AR_KIND }AUTH_REPLICA_CHANGED=1 DRY_RUN=0 ./run -a do_spl_auth_replica_resume ; echo RC=\$?" \
    "2. Answer with two lines, exactly: the auth-replica-resume@ line of step 1, unchanged; then RESUME-DONE <the RC of step 1>. Then stop."
}

_ar_say() { echo "auth-replicator: $*"; }

# _ar_go: the owner's standing go for the account move (SPL-8387, HUM-10 t1
# 811203de msg d39c2734); the sync honours it only between two trusted
# accounts. A function, not a top-level constant: the ./run loader keeps
# this file lazy (run-eager-files.tst.sh).
_ar_go() { echo d39c2734-73fb-4893-a5a4-e123f2dc481d; }

# _ar_trusted <section>: the fleet's trusted accounts of the kind (cnf
# env.box.auth_replicator.trusted_accounts, empty in this public repo, plus
# the private overlay's section, for a tick the one the kind's registry entry
# names, trusted) as
# the sha256 of each lowercased address, comma joined; "none" when there is
# none, the kind names no section or the overlay does not read. No address reaches argv or a line.
_ar_trusted() {
  local oa cnf list more="" a out="" sec
  sec="$1"; [[ "$sec" =~ ^[a-z_]+$ ]] || { echo none; return 0; }
  oa="$(basename "$PROJ_PATH")"; oa="${oa%-orc}"
  cnf="${AUTH_REPLICA_CNF:-$PROJ_PATH/../$oa-cnf/$oa/all.env.yaml}"
  list="$(yq -r '.env.box.auth_replicator.trusted_accounts // [] | .[]' "$cnf" 2>/dev/null)"
  # shellcheck source=/dev/null
  declare -F spl_private_list_strict >/dev/null || source "$PROJ_PATH/../$oa-iac/lib/bash/funcs/spl-private-cnf.func.sh" 2>/dev/null
  if [[ -s "$(spl_private_cnf_path 2>/dev/null)" ]]; then
    more="$(spl_private_list_strict "$sec" 2>/dev/null)" || { _ar_say "WARN the private overlay's $sec does not read: no account is trusted" >&2; more=""; }
  fi
  while IFS= read -r a; do
    [[ "$a" == *?@?* ]] && out+="${out:+,}$(printf '%s' "${a,,}" | sha256sum | cut -c1-64)"
  done <<<"$list"$'\n'"$more"
  printf '%s\n' "${out:-none}"
}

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
  if out="$(spl_auth_replica_spool enroll --kind "$AR_KIND" 2>&1)"; then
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
  out="$(spl_auth_replica_spool fetch --kind "$AR_KIND" --dir "$1" 2>&1)" || { printf '%s' "$out" | tail -n 1; return 1; }
  grep -m 1 '^{' <<<"$out"
}

# _ar_refused <msg> <now> <state dir> <dry>: an untrusted, revoked or empty answer
# is the hub's word, not a failure (exit 0, and the next try waits every_min);
# anything else fails.
_ar_refused() {
  if [[ "$4" == 0 ]]; then
    if [[ "$1" =~ refused:\ (untrusted|revoked) ]]; then : >"$3/untrusted"
    elif [[ "$1" == *"refused: "* ]]; then rm -f -- "$3/untrusted"; fi
  fi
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
