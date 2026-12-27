#!/bin/bash
# spl-auth-replica-newest.func.sh - the newest login wins, the box side
# (SPL-8158, spec 058 "Auth Replicator" section 2.6; owner HUM-10 t1
# 45c362c9 form e35ddebb answer 6e8417bd): which login on this box is a
# human sign-in (it switches the account on every trusted box) and which is a
# renewal (claude's own refresh: it only renews), and when the replicator may
# switch the account here to the hub's newer sign-in.
#
# State, in the Auth Replicator's state dir (spl_auth_replica_state_dir):
#   login.state  one line "<sha12> <label> <gen> <at> <kind>": the login here,
#                its sign-in generation (for kind signin: the generation the
#                box last saw before it, the claim's base), the sign-in time
#                (epoch s, 0 = unknown) and its kind:
#                  none      no login here
#                  renewal   claude's own refresh of the login before it
#                  signin    a human sign-in, not stored by the hub yet
#                  published a sign-in the hub stored (gen = its generation)
#                  stale     a sign-in the hub refused (a newer one is stored)
#                  fetched   the hub's copy, written here by the replicator
#                  unknown   a login from before this code (no login.state):
#                            generation unknown; gen = the hub's stored
#                            generation when the replicator first compared
#                            them, at = that time (0 = not compared yet)
#   hub.gen      the stored generation the box last read from the hub
#
# A new login here is a sign-in when the login before it was none or of
# another account; with the same account it is a renewal and inherits the
# generation, time and kind (a renewal of a pending sign-in is still that
# sign-in). With no login.state yet (a box upgraded to this code) it is
# unknown: never a claim (an upgrade cannot make a stale box win the push),
# and never switched to a hub sign-in stored before the box first compared
# them (an upgrade cannot make the hub's older copy win the pull, R7 W1); a
# sign-in the hub stores after that (a higher generation) does switch it.

# _arn_state <dir>: "<sha> <label> <gen> <at> <kind>" of login.state, or empty.
_arn_state() {
  local l
  l="$(sed -n 1p "$1/login.state" 2>/dev/null)"
  [[ "$l" =~ ^([0-9a-f]{12}|none)\ (acct-[0-9a-f]{8}|-)\ [0-9]+\ [0-9]+\ (none|renewal|signin|published|stale|fetched|unknown)$ ]] && printf '%s' "$l"
}

# _arn_put <dir> <dry> <sha> <label> <gen> <at> <kind>: write login.state (not in a dry run).
_arn_put() {
  [[ "$2" == 0 ]] || return 0
  printf '%s %s %s %s %s\n' "$3" "$4" "$5" "$6" "$7" >"$1/login.state.tmp" && mv -f "$1/login.state.tmp" "$1/login.state"
}

# _arn_hub_gen <dir> [<dry> <gen>]: the stored generation last read (0 =
# none); with a gen, records it first (not in a dry run).
_arn_hub_gen() {
  local g
  [[ "${2:-1}" == 0 && "${3:-}" =~ ^[0-9]+$ ]] && printf '%s\n' "$3" >"$1/hub.gen"
  g="$(sed -n 1p "$1/hub.gen" 2>/dev/null)"
  [[ "$g" =~ ^[0-9]+$ ]] && printf '%s' "$g" || printf 0
}

# _arn_classify <dir> <dry> <sha> <label> <now>: the login here, classified
# and recorded; prints "<gen> <at> <kind>".
_arn_classify() {
  local st="$1" dry="$2" sha="$3" label="$4" now="$5" psha plabel pgen pat pkind
  read -r psha plabel pgen pat pkind <<<"$(_arn_state "$st")"
  if [[ "$psha" == "$sha" && "$plabel" == "$label" ]]; then printf '%s %s %s' "$pgen" "$pat" "$pkind"; return 0; fi
  if [[ -z "$psha" ]]; then set -- 0 0 unknown
  elif [[ "$pkind" == none || "$plabel" != "$label" ]]; then set -- "$(_arn_hub_gen "$st")" "$now" signin
  elif [[ "$pkind" == signin ]]; then set -- "$pgen" "$pat" signin
  else set -- "$pgen" "$pat" "$([[ "$pkind" == stale || "$pkind" == unknown ]] && echo "$pkind" || echo renewal)"
  fi
  _arn_put "$st" "$dry" "$sha" "$label" "$1" "$2" "$3"
  printf '%s %s %s' "$1" "$2" "$3"
}

# _arn_none <dir> <dry>: no login here (the next one is a sign-in).
_arn_none() { _arn_put "$1" "$2" none - 0 0 none; }

# _arn_published <dir> <dry> <sha> <label> <gen> <at> <answer JSON>: a stored
# sign-in claim takes the generation the hub answered.
_arn_published() {
  local g
  g="$(jq -r '.signin_gen // empty' <<<"$7" 2>/dev/null)"
  [[ "$g" =~ ^[1-9][0-9]*$ ]] || g="$5"
  _arn_put "$1" "$2" "$3" "$4" "$g" "$6" published
  _arn_hub_gen "$1" "$2" "$g" >/dev/null
}

# _arn_switch <dir> <user> <fetch answer JSON> <dry>: prints 1 when the
# replicator may switch the main login here to the fetched copy's other
# account (the replicator then hands the sync the standing go and the
# trusted list), else 0 with the reason on stderr. Records the
# hub generation. The same account = 0 (the sync's newer-only rule holds);
# an unknown login here not compared yet takes the hub's generation as its
# first-compare baseline also then (R7 r2 W1: a box upgraded while it holds
# the hub's account), so the next sign-in of another account switches it.
_arn_switch() {
  local st="$1" fl fg lsha llabel psha plabel pgen pat pkind
  fl="$(jq -r '.account_label // empty' <<<"$3" 2>/dev/null)"; fg="$(jq -r '.signin_gen // 0' <<<"$3" 2>/dev/null)"
  [[ "$fg" =~ ^[0-9]+$ ]] || fg=0
  _arn_hub_gen "$st" "$4" "$fg" >/dev/null
  read -r lsha _ < <(spl_auth_replica_cred "$2" stat 2>/dev/null)
  llabel="$(spl_auth_replica_cred "$2" acct 2>/dev/null)"
  [[ "$llabel" =~ ^acct-[0-9a-f]{8}$ && "$fl" =~ ^acct-[0-9a-f]{8}$ ]] || { echo 0; return 0; }
  [[ "$fl" != "$llabel" ]] || { _arn_baseline "$st" "$4" "$lsha" "$llabel" "$fl" "$fg"; echo 0; return 0; }
  read -r psha plabel pgen pat pkind <<<"$(_arn_state "$st")"
  if [[ "$psha" != "$lsha" || "$plabel" != "$llabel" ]]; then
    echo "auth-replicator: no account switch: the login here ($llabel) is not classified yet; the publisher's next tick does it" >&2; echo 0; return 0
  fi
  if [[ "$pkind" == signin ]]; then
    echo "auth-replicator: no account switch: the login here ($llabel) is a sign-in the hub has not stored yet; the publisher sends it first" >&2; echo 0; return 0
  fi
  if [[ "$pkind" == unknown ]] && ! _arn_unknown_older "$st" "$4" "$psha" "$plabel" "$pgen" "$pat" "$fg" "$fl"; then echo 0; return 0; fi
  if [[ "$pkind" == stale ]] || ((pgen < fg)); then
    echo "auth-replicator: the hub holds the newer sign-in $fl (generation $fg, the login here $llabel generation $pgen): switching the account" >&2; echo 1; return 0
  fi
  echo "auth-replicator: no account switch: the login here ($llabel, generation $pgen) is not older than the hub's ($fl, generation $fg)" >&2; echo 0
}

# _arn_baseline <dir> <dry> <sha> <label> <hub label> <hub gen>: an unknown
# login here (from before this code) not compared yet, of the hub's account:
# the hub's generation becomes its first-compare baseline (R7 r2 W1), so a
# box upgraded while it holds the hub's account switches on the next sign-in
# of another account. Called by the replicator (_arn_switch) and the
# publisher (it reads the hub's answer every AUTH_REPLICA_RECHECK_S).
_arn_baseline() {
  local psha plabel pgen pat pkind
  read -r psha plabel pgen pat pkind <<<"$(_arn_state "$1")"
  [[ "$pkind" == unknown && "$pat" == 0 && "$psha" == "$3" && "$plabel" == "$4" && "$5" == "$4" && "$6" =~ ^[0-9]+$ ]] || return 0
  _arn_put "$1" "$2" "$3" "$4" "$6" "$(date +%s)" unknown
}

# _arn_unknown_older <dir> <dry> <sha> <label> <gen> <at> <hub gen> <hub
# label>: 0 when an unknown login here (from before this code) is older than
# the hub's sign-in, i.e. the hub stored it after the first compare. The
# first compare records the hub's generation as the baseline: no switch.
_arn_unknown_older() {
  if [[ "$6" == 0 ]]; then
    _arn_put "$1" "$2" "$3" "$4" "$7" "$(date +%s)" unknown
    echo "auth-replicator: no account switch: the login here ($4) is from before the newest-login code (generation unknown); the hub's sign-in $8 (generation $7) is no newer than it; a later sign-in switches it" >&2; return 1
  fi
  (($5 < $7)) && return 0
  echo "auth-replicator: no account switch: the login here ($4) is from before the newest-login code; the hub's sign-in $8 (generation $7) is no newer than the hub's generation when the box first compared them ($5)" >&2; return 1
}

# _arn_fetched <dir> <user> <fetched sha> <fetch answer JSON> <dry>: the login
# here is now the fetched copy: record its generation and sign-in time.
_arn_fetched() {
  local lsha fl fg fat
  lsha="$(spl_auth_replica_cred "$2" stat 2>/dev/null | cut -d' ' -f1)"
  [[ -n "$3" && "$lsha" == "$3" ]] || return 0
  fl="$(jq -r '.account_label // empty' <<<"$4" 2>/dev/null)"; fg="$(jq -r '.signin_gen // 0' <<<"$4" 2>/dev/null)"
  fat="$(jq -r '.signed_in_at // empty' <<<"$4" 2>/dev/null | xargs -r -I{} date -u -d {} +%s 2>/dev/null)"
  [[ "$fl" =~ ^acct-[0-9a-f]{8}$ ]] || return 0
  _arn_put "$1" "$5" "$3" "$fl" "${fg:-0}" "${fat:-0}" fetched
}

# _arn_locked <fn> [args]: runs one publisher or replicator tick under the
# box's one Auth Replicator tick lock (<state dir>/tick.lock, R7 W2): the two
# crons never interleave, so a publish tick never classifies the copy the
# replicator is writing (before its fetched.sha) as a sign-in. Held by a
# holder process (flock -o ... tail --pid), never an fd of the tick: a child
# the tick starts (the claude -p proof) cannot keep it. A dry run takes no
# lock. Busy past AUTH_REPLICA_LOCK_WAIT_S (120; the cron's timeout is 240) s:
# this tick skips, rc 0.
_arn_locked() {
  local st lock tok hp rc=0 lw="${AUTH_REPLICA_LOCK_WAIT_S:-120}" t0=$SECONDS
  [[ "${DRY_RUN:-1}" == 0 ]] && st="$(spl_auth_replica_state_dir 2>/dev/null)" && mkdir -p "$st" 2>/dev/null || { "$@"; return; }
  [[ "$lw" =~ ^[0-9]+$ ]] || lw=120
  lock="$st/tick.lock"; tok="$BASHPID.$RANDOM.$SECONDS"
  flock -w "$lw" -o -E 4 "$lock" bash -c 'printf "%s\n" "$2" >"$3"; exec tail --pid="$1" -s 0.2 -f /dev/null' _ "$BASHPID" "$tok" "$lock.holder" \
    </dev/null >/dev/null 2>&1 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- &
  hp=$!
  until grep -qxF "$tok" "$lock.holder" 2>/dev/null; do
    kill -0 "$hp" 2>/dev/null && ((SECONDS - t0 < lw + 5)) && { sleep 0.05; continue; }
    kill "$hp" 2>/dev/null; echo "auth-replica: busy: another tick holds $lock (waited ${lw}s): this tick skips"; return 0
  done
  "$@" || rc=$?
  kill "$hp" 2>/dev/null; wait "$hp" 2>/dev/null
  return "$rc"
}

# _arn_hub_newer <dir> <user>: 0 when the hub holds a newer sign-in of
# another account than the login here, one the replicator may switch to
# (_arn_switch), or a renewal of the same account that ends later than the
# login here (SPL-9719: a renewal revokes the old login at once, so every
# trusted box takes it at its next tick, not after every_min): it then
# fetches at this tick, so a sign-in or a renewal on another box spreads
# within one tick.
_arn_hub_newer() {
  local r hl hexp exp
  r="$(spl_auth_replica_spool recipients --kind claude 2>/dev/null)" || return 1
  r="$(grep -m 1 '^{' <<<"$r")"
  if [[ "$(_arn_switch "$1" "$2" "$r" 1 2>/dev/null)" == 1 ]]; then
    echo "auth-replicator: the hub holds a newer sign-in of another account ($(jq -r '.account_label' <<<"$r")): fetching at this tick"; return 0
  fi
  hl="$(jq -r '.account_label // empty' <<<"$r" 2>/dev/null)"
  hexp="$(jq -r '.expires_at // empty' <<<"$r" | xargs -r -I{} date -u -d {} +%s 2>/dev/null)"
  read -r _ exp _ < <(spl_auth_replica_cred "$2" stat 2>/dev/null)
  [[ "$hexp" =~ ^[0-9]+$ && "$exp" =~ ^[0-9]+$ && "$hl" == "$(spl_auth_replica_cred "$2" acct 2>/dev/null)" ]] && ((hexp > exp / 1000 + 60)) || return 1
  echo "auth-replicator: the hub holds a renewal of $hl that ends later ($(date -u -d "@$hexp" +%FT%TZ)) than the login here: fetching at this tick"
}
