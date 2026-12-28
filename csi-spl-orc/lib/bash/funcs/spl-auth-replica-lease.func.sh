#!/bin/bash
# spl-auth-replica-lease.func.sh - who may use the renewal token of the Claude
# login (SPL-9719; the rules and every end of a renewal: spec 058
# auth-replicator.md 2.9). The token works once in the fleet, so a box takes
# the hub's lease of THAT login copy before it uses it: fleet auth-replica,
# role claude-login-<the copy's expiry, epoch s>, a compare-and-set row.
#   no row, BOX-1@<desk>  free (BOX-1: given back)
#   BOX-2@<desk>          <desk> uses, or may have used, the token: no other
#                         box and no later tick takes it, whatever its age
#   BOX-3@<desk>          the same, and the dispatch holder was told
# A later copy has its own role, so it ends the BOX-2 of the copy before it.
# <state>/lease.copy names the copy this box took. Off while cnf
# standin.order is empty: then no lease is read or taken.

# Every read here has three answers: yes, no, could not read. The last changes
# nothing: one line, BOX-2 and a kept login stay, the next tick reads again.

# spl_arl_order: cnf standin.order, comma joined; "" = off. rc 1 = could not
# read: no cnf, no such list, or an entry that is no box name (a cnf cut short
# is never "off"). The parentheses and the <> matter: yq 4.43.1 (the pinned
# one) joins nothing to "read:" without them, and an empty entry to "".
spl_arl_order() {
  local v re='^read:(<[a-z0-9][a-z0-9-]*>(,<[a-z0-9][a-z0-9-]*>)*)?$'
  v="$(spl_auth_replica_cnf 'standin.order | select(tag == "!!seq") | ("read:" + (map("<" + . + ">") | join(",")))' "")"
  [[ "$v" =~ $re ]] || return 1
  v="${v#read:}"; v="${v//</}"; printf '%s' "${v//>/}"
}

# spl_arl_num <key>: the whole number at cnf standin.<key>; rc 1 = could not
# read. No default: one would pass for the cnf's own value.
spl_arl_num() {
  local v; v="$(spl_auth_replica_cnf "standin.$1" "")"
  [[ "$v" =~ ^[0-9]{1,6}$ ]] && printf '%s' "$v"
}

# spl_arl_me: this box's desk name; rc 1 = could not read (box-desk is only the
# default of a box.env that is not there or names none).
spl_arl_me() {
  local v; v="$(spl_desk_box_default)"
  [[ -n "$v" && "$v" != box-desk ]] && printf '%s' "$v"
}

# spl_arl_hub: the hub's copy, "<expiry s> <published by|-> <label|->"; rc 1 = silent.
spl_arl_hub() {
  local r
  r="$(spl_auth_replica_spool recipients --kind claude 2>/dev/null)" || return 1
  grep -m 1 '^{' <<<"$r" | jq -er 'def f: if . == null or . == "" then "-" else . end;
    "\(if (.expires_at | f) == "-" then 0 else (.expires_at | fromdateiso8601) end) \(.published_by | f) \(.account_label | f)"' 2>/dev/null
}

# _arl_row <copy> [--holder H --if-gen G]: "<holder|-> <gen> <age s> <won>"; rc 1 = silent.
_arl_row() {
  local r
  r="$(spl_auth_replica_hub lease --fleet auth-replica --role "claude-login-$1" "${@:2}" 2>/dev/null)" || return 1
  grep -m 1 '^{' <<<"$r" | jq -er '"\(if .holder == "" then "-" else .holder end) \(.gen) \(.age_s) \(.won)"' 2>/dev/null
}

# _arl_unmark <copy>: <state>/lease.copy gone, unless login-check just wrote a newer one.
_arl_unmark() {
  local f; f="$(spl_auth_replica_state_dir)/lease.copy"
  [[ "$(cat "$f" 2>/dev/null)" != "$1" ]] || rm -f "$f"
}

# spl_arl_take <copy>: BOX-2 for this box, then the hub read again: a later
# copy there = the token of <copy> is no longer the one to use. rc 1 = not
# taken, the token must not be used; why on stdout.
spl_arl_take() {
  local st h g won exp me
  [[ "$1" =~ ^[1-9][0-9]{9}$ ]] || { echo "the login names no expiry"; return 1; }
  me="$(spl_arl_me)" || { echo "this box's name cannot be read from box.env"; return 1; }
  read -r h g _ < <(_arl_row "$1") && [[ "$g" =~ ^[0-9]+$ ]] || { echo "the hub does not answer the lease"; return 1; }
  [[ "$h" == - || "$h" == BOX-1@* ]] || { echo "the renewal is held by $h"; return 1; }
  st="$(spl_auth_replica_state_dir)" && mkdir -p "$st" && echo "$1" >"$st/lease.copy" || { echo "the state directory cannot be written"; return 1; }
  read -r _ _ _ won < <(_arl_row "$1" --holder "BOX-2@$me" --if-gen "$g")
  [[ "$won" != false ]] || { _arl_unmark "$1"; echo "another box took the renewal first"; return 1; }
  read -r exp _ < <(spl_arl_hub)
  [[ "$won" != true ]] || ! [[ "$exp" =~ ^[0-9]+$ ]] || ((exp > $1)) || return 0
  spl_arl_back "$1" || echo "WARN the lease is not given back"
  echo "the hub does not answer, or holds a later copy"; return 1
}

# spl_arl_back <copy>: this box's BOX-2 (or 3) back to BOX-1. ONLY when the
# token was provably not used, or the hub was read back and holds the renewal.
# BOX-1 already = given back before, only the answer or the unmark failed.
spl_arl_back() {
  local h g won me; me="$(spl_arl_me)" || return 1
  read -r h g _ < <(_arl_row "$1")
  [[ "$h" != "BOX-1@$me" ]] || { _arl_unmark "$1"; return 0; }
  [[ "$h" == "BOX-2@$me" || "$h" == "BOX-3@$me" ]] || return 1
  read -r _ _ _ won < <(_arl_row "$1" --holder "BOX-1@$me" --if-gen "$g")
  [[ "$won" == true ]] && _arl_unmark "$1"
}

# spl_arl_settle: the publisher's last step (the renewing box's and a
# stand-in's): the lease this box holds, against the hub read back. The hub's
# later copy published by this box = the renewal, with its token (a login
# without one is never published): given back. Published by another box: that
# BOX-2 has ended. No later copy: BOX-2 stays, spl_arl_tell.
spl_arl_settle() {
  local st x exp by me
  st="$(spl_auth_replica_state_dir)" && [[ -e "$st/lease.copy" && "${DRY_RUN:-1}" == 0 ]] || return 0
  x="$(cat "$st/lease.copy" 2>/dev/null)"; [[ "$x" =~ ^[1-9][0-9]{9}$ ]] && me="$(spl_arl_me)" ||
    { echo "auth-replica-lease: WARN lease.copy or this box's name cannot be read: BOX-2 stays"; return 0; }
  read -r exp by _ < <(spl_arl_hub) || { echo "auth-replica-lease: WARN the hub does not answer: BOX-2 stays"; return 0; }
  ((exp > x)) || { spl_arl_tell "$x"; return 0; }
  if [[ "$by" != "$me" ]]; then _arl_unmark "$x"; echo "auth-replica-lease: the hub holds a later copy of another box: done"
  elif spl_arl_back "$x"; then echo "auth-replica-lease: the hub holds the renewed login: the lease is given back"
  else echo "auth-replica-lease: WARN the lease is not given back: tried again at the next tick"; fi
}

# spl_arl_tell <copy> [now]: ONE blocker per copy, from whichever box sees it
# first: its BOX-2 is older than cnf standin.silent_after_s (or "now": this
# box knows the renewal failed) and the hub holds no later copy. The write to
# BOX-3 picks the sender; a send that fails, or an answer to that write that
# cannot be read, puts BOX-2 back: tried again once that row is as old again.
spl_arl_tell() {
  local h g age won exp max to from
  read -r h g age _ < <(_arl_row "$1") && [[ "$h" == BOX-2@* ]] || return 0
  if [[ "${2:-}" != now ]]; then
    max="$(spl_arl_num silent_after_s)" || { echo "auth-replica-lease: WARN silent_after_s cannot be read from the cnf: no blocker in this tick"; return 0; }
    ((age >= max)) || return 0
  fi
  read -r exp _ < <(spl_arl_hub) && ((exp <= $1)) || return 0
  read -r _ _ _ won < <(_arl_row "$1" --holder "BOX-3@${h#*@}" --if-gen "$g")
  [[ "$won" != false ]] || return 0
  [[ "$won" == true ]] || { _arl_row "$1" --holder "$h" --if-gen "$((g + 1))" >/dev/null; echo "auth-replica-lease: WARN the hub's answer cannot be read, no blocker sent: BOX-2 put back, tried again once it is silent_after_s old"; return 0; }
  declare -F _lc_alert_to >/dev/null || source "$PROJ_PATH/src/bash/run/spl-agent-login-check.func.sh"
  _lc_deps; local SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
  to="$(LC_TAG="$(spl_box_key SPOOL_BOX_TAG)" _lc_alert_to 2>/dev/null)"; from="$(_lc_alert_from 2>/dev/null)"
  if SPOOL_ROOT="$SPOOL_ROOT" SPOOL_ASKS=0 bash "${AUTH_REPLICA_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}" \
    --from "${from:-orchestrator}" --to "${to:-orchestrator}" --kind blocker --task dispatch-auth-replica-standin --no-ask \
    --body "BLOCKED BY a renewal of the Claude login on ${h#*@} that is not on the hub IN the Auth Replicator, BECAUSE its renewal token may be used and no box may use it again. The login ends $(date -u -d "@$1" +%FT%TZ), or has ended already. A human: bring ${h#*@} back (it publishes a renewal it kept), or run claude /login as the fleet agent user on any trusted box; the replicator spreads it." >/dev/null 2>&1
  then echo "auth-replica-lease: BLOCKER sent to ${to:-orchestrator}: the renewal on ${h#*@} is not on the hub"
  else _arl_row "$1" --holder "$h" --if-gen "$((g + 1))" >/dev/null; echo "auth-replica-lease: WARN the blocker was not sent: BOX-2 put back, tried again once it is silent_after_s old"; fi
}
