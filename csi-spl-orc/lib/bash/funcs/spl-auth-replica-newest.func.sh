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
#   hub.gen      the stored generation the box last read from the hub
#
# A new login here is a sign-in when the login before it was none or of
# another account; with the same account it is a renewal and inherits the
# generation, time and kind (a renewal of a pending sign-in is still that
# sign-in). With no login.state yet (a box upgraded to this code) it is a
# renewal of unknown generation: never a claim, so an upgrade cannot make a
# stale box win.

# _arn_state <dir>: "<sha> <label> <gen> <at> <kind>" of login.state, or empty.
_arn_state() {
  local l
  l="$(sed -n 1p "$1/login.state" 2>/dev/null)"
  [[ "$l" =~ ^([0-9a-f]{12}|none)\ (acct-[0-9a-f]{8}|-)\ [0-9]+\ [0-9]+\ (none|renewal|signin|published|stale|fetched)$ ]] && printf '%s' "$l"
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
  if [[ -z "$psha" ]]; then set -- 0 0 renewal
  elif [[ "$pkind" == none || "$plabel" != "$label" ]]; then set -- "$(_arn_hub_gen "$st")" "$now" signin
  elif [[ "$pkind" == signin ]]; then set -- "$pgen" "$pat" signin
  else set -- "$pgen" "$pat" "$([[ "$pkind" == stale ]] && echo stale || echo renewal)"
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
# account (CRED_ACCOUNT_SWITCH), else 0 with the reason on stderr. Records the
# hub generation. The same account = 0 (the sync's newer-only rule holds).
_arn_switch() {
  local st="$1" fl fg lsha llabel psha plabel pgen pkind
  fl="$(jq -r '.account_label // empty' <<<"$3" 2>/dev/null)"; fg="$(jq -r '.signin_gen // 0' <<<"$3" 2>/dev/null)"
  [[ "$fg" =~ ^[0-9]+$ ]] || fg=0
  _arn_hub_gen "$st" "$4" "$fg" >/dev/null
  read -r lsha _ < <(spl_auth_replica_cred "$2" stat 2>/dev/null)
  llabel="$(spl_auth_replica_cred "$2" acct 2>/dev/null)"
  [[ "$llabel" =~ ^acct-[0-9a-f]{8}$ && "$fl" =~ ^acct-[0-9a-f]{8}$ && "$fl" != "$llabel" ]] || { echo 0; return 0; }
  read -r psha plabel pgen _ pkind <<<"$(_arn_state "$st")"
  if [[ "$psha" != "$lsha" || "$plabel" != "$llabel" ]]; then
    echo "auth-replicator: no account switch: the login here ($llabel) is not classified yet; the publisher's next tick does it" >&2; echo 0; return 0
  fi
  if [[ "$pkind" == signin ]]; then
    echo "auth-replicator: no account switch: the login here ($llabel) is a sign-in the hub has not stored yet; the publisher sends it first" >&2; echo 0; return 0
  fi
  if [[ "$pkind" == stale ]] || ((pgen < fg)); then
    echo "auth-replicator: the hub holds the newer sign-in $fl (generation $fg, the login here $llabel generation $pgen): switching the account" >&2; echo 1; return 0
  fi
  echo "auth-replicator: no account switch: the login here ($llabel, generation $pgen) is not older than the hub's ($fl, generation $fg)" >&2; echo 0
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

# _arn_hub_newer <dir> <user>: 0 when the hub holds a newer sign-in of
# another account than the login here, one the replicator may switch to
# (_arn_switch): it then fetches at this tick, not after every_min, so a
# sign-in on another box spreads within one tick.
_arn_hub_newer() {
  local r
  r="$(spl_auth_replica_spool recipients --kind claude 2>/dev/null)" || return 1
  r="$(grep -m 1 '^{' <<<"$r")"
  [[ "$(_arn_switch "$1" "$2" "$r" 1 2>/dev/null)" == 1 ]] || return 1
  echo "auth-replicator: the hub holds a newer sign-in of another account ($(jq -r '.account_label' <<<"$r")): fetching at this tick"
}
