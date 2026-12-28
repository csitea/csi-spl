#!/bin/bash
# spl-auth-replica-standin-renew.func.sh - the stand-in's renewal of the hub
# copy of the Claude login (SPL-9719, spec 058 auth-replicator.md section
# 2.9): fetch with the token, renew, publish, install without it, give the
# lease back. Called by spl_ars_tick (spl-auth-replica-standin-tick.func.sh).

# _ars_renew <state dir> <hub expiry s> <label>: fetch with the token, mark
# the token in use (BOX-2), renew, publish, install without the token. The
# 0700 dir is removed on every path.
_ars_renew() {
  local st="$1" hexp="$2" label="$3" d f out rc user nexp fexp ARS_UNPUBLISHED=0
  user="$(spl_auth_replica_agent_user 2>&1)" || { _ars_say "$user"; return 2; }
  d="$(spl_auth_replica_tmpdir)" || { _ars_say "FATAL no private temp directory"; return 1; }
  f="$d/$(spl_auth_replica_files files | sed -n 1p)"
  out="$(_ar_fetch "$d")" || { rm -rf -- "$d"; _ars_say "not renewed: the fetch says $out"; return 0; }
  fexp="$(jq -r '.claudeAiOauth.expiresAt // 0' "$f" 2>/dev/null)"; [[ "$fexp" =~ ^[0-9]+$ ]] || fexp=0
  if ((fexp / 1000 - hexp > 60 || hexp - fexp / 1000 > 60)); then
    rm -rf -- "$d"; _ars_say "the fetched copy is not the one about to end: renewed meanwhile, nothing to do"; return 0
  fi
  _ars_lease_or_say 2 "$hexp" || { rm -rf -- "$d"; return 0; }
  printf '%s\n' "$hexp" >"$st/standin.spent"
  (umask 077 && spl_auth_replica_cred "$user" renewfrom <"$f" >"$f.new" 2>"$d/err"); rc=$?
  if ((rc != 0)); then
    out="$(tail -n 1 "$d/err")"; rm -rf -- "$d"
    if ((rc == 3)); then rm -f -- "$st/standin.spent"; spl_ars_take 1 >/dev/null; _ars_say "not started ($out): the token was not used, tried again at the next tick"; return 0; fi
    _ars_say "FAILED the renewal ($out): its token may be spent, never tried again"; return 1
  fi
  mv -f -- "$f.new" "$f"; nexp="$(jq -r '.claudeAiOauth.expiresAt' "$f")"
  _ars_say "renewed the hub's login $label, now ends $(_ar_utc "$nexp")"
  _ars_publish "$d" "$label" "$nexp" ||
    { ARS_UNPUBLISHED=1; _ars_say "WARN the renewed login is not on the hub: installed here WITH its token, this box's publisher sends it at its next tick"; }
  _ars_install "$st" "$d" "$user" "$out"; rc=$?
  rm -rf -- "$d"
  # the lease back to BOX-1 once the renewed login is on the hub or here;
  # a renewal that is neither keeps BOX-2: a human signs in
  if ((ARS_UNPUBLISHED == 0 || rc == 0)); then
    spl_ars_release || _ars_say "WARN the lease is not given back (BOX-2 stays): the next copy needs a human sign-in unless the hub answers"
  else
    _ars_say "WARN the renewed login is neither on the hub nor installed here: BOX-2 stays, a human signs in"
  fi
}

# _ars_publish <dir> <label> <expiresAt ms>: the renewed copy to the hub, as
# a renewal (the same account, a later expiry), up to 3 tries; rc 1 = not
# stored (the token then stays in <dir>, the caller keeps it).
_ars_publish() {
  local n out
  for n in 1 2 3; do
    out="$(spl_auth_replica_spool publish --kind claude --dir "$1" --account "$2" --expires-at "$3" 2>&1)" &&
      { _ars_say "published the renewed login $2 (try $n)"; return 0; }
    _ars_say "WARN the publish failed (try $n): $(tail -n 1 <<<"$out")"
    [[ "$out" =~ refused: ]] && return 1
    sleep "${AUTH_REPLICA_RETRY_S:-5}"
  done
  return 1
}

# _ars_install <state dir> <dir> <user> <fetch answer>: the renewed login
# here, through the replicator's own install (strip, sync, fetched.sha, the
# seats' resume). A copy the hub did not take keeps its token (no strip).
_ars_install() {
  local here
  here="$(spl_box_key SPOOL_BOX_TAG)"
  AR_STANDIN_KEEP_TOKEN="${ARS_UNPUBLISHED:-0}" _ar_install "$1" "$2" "$3" "$here" 0 "$4"
}
