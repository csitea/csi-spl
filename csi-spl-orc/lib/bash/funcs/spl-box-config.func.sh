#!/bin/bash
#------------------------------------------------------------------------------
# @description What differs from box to box is read from configuration, never
# @description from a box name in code (owner HUM-10, t1 db3b180a, msgs 36558442
# @description and 10a9667d; SPL-9201, spec 058 section 11). Three readers, one
# @description home each, for every action and cron script:
# @description   spl_box_cnf <dotted key>  a value of the fleet's rendered cnf
# @description   spl_box_roles             this box's cron roles
# @description   spl_login_peers           the peers this box pushes logins to
# @description A box's own keys come through spl_box_key (the environment, else
# @description box.env). Under SPOOL_TEST=1 with no SPOOL_BOX_ENV named, the
# @description roles and the peers are empty, as every key is.
# @param SPL_BOX_CNF_JSON (optional) - the rendered cnf read, default
# @param   csi-spl-cnf/csi-spl/<SPOOL_FLEET_ENV of box.env, else prd>.env.json
# @param   of the checkout this file sits in
# @example spl_box_roles
#------------------------------------------------------------------------------

_sbc_need_key() {
  declare -F spl_box_key >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-cloud-cnf.func.sh"
}

# _sbc_key <KEY>: spl_box_key with SPOOL_ROOT honoured as the live root, as the
# cron scripts name it. A SPOOL_ROOT of its own (a test, a second hub) names
# its box.env too.
_sbc_key() {
  local f="${SPOOL_BOX_ENV:-}"
  _sbc_need_key || return 1
  [[ -z "$f" && -z "${SPOOL_LIVE_ROOT:-}" && "${SPOOL_ROOT:-/var/spool-hub}" != /var/spool-hub ]] && f="$SPOOL_ROOT/box.env"
  SPOOL_BOX_ENV="$f" SPOOL_LIVE_ROOT="${SPOOL_LIVE_ROOT:-${SPOOL_ROOT:-/var/spool-hub}}" spl_box_key "$1"
}

# _sbc_has_line <KEY>: box.env has a line of it, with or without a value.
_sbc_has_line() {
  local f="${SPOOL_BOX_ENV:-${SPOOL_LIVE_ROOT:-${SPOOL_ROOT:-/var/spool-hub}}/box.env}"
  [[ "${SPOOL_TEST:-}" == 1 && -z "${SPOOL_BOX_ENV:-}" ]] && return 1
  grep -qE "^[[:space:]]*(export[[:space:]]+)?$1=" "$f" 2>/dev/null
}

# spl_box_cnf <dotted key>: one value of the rendered cnf, a list one item per
# line; nothing when the key is absent. rc 1, one WARN, on no readable cnf.
spl_box_cnf() {
  local f="${SPL_BOX_CNF_JSON:-}" e
  if [[ -z "$f" ]]; then
    e="$(_sbc_key SPOOL_FLEET_ENV)"
    f="$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-cnf/csi-spl/${e:-prd}.env.json"
  fi
  jq -r --arg k "$1" 'getpath($k | split(".")) | if type == "array" then .[] elif . == null then empty else . end' "$f" 2>/dev/null ||
    { echo "WARN box config: cannot read $1 from the cnf $f" >&2; return 1; }
}

# _sbc_desk <cnf desk>: the desk id, a box-hidden-NN placeholder looked up in
# the private overlay's boxes: section (private-overlay.md); empty when that
# file does not map it.
_sbc_desk() {
  [[ "$1" == box-hidden-* ]] || { printf '%s' "$1"; return 0; }
  awk -v k="$1" '
    /^[^[:space:]#]/ { s = ($0 ~ /^boxes:/); next }
    s && $1 == k ":" { print $2; exit }' "${SPL_PRIVATE_CNF:-$HOME/.gcp/.csi/csi-spl-private.yaml}" 2>/dev/null
}

# _sbc_trusted_here: 0 this box is a trusted Auth Replicator desk of the cnf
# (env.box.auth_replicator.trust), 1 it is not, 2 not known: a placeholder
# this user's private overlay does not map, or no cnf.
_sbc_trusted_here() {
  local me d name unknown=0 list
  me="$(_sbc_key SPOOL_DESK_BOX)"; [[ -n "$me" ]] || me="$(_sbc_key SPOOL_BOX_TAG)"
  [[ -n "$me" ]] || return 1
  list="$(spl_box_cnf env.box.auth_replicator.trust.source && spl_box_cnf env.box.auth_replicator.trust.replicas)" || return 2
  for d in $list; do
    name="$(_sbc_desk "$d")"
    [[ "$name" == "$me" ]] && return 0
    [[ -n "$name" ]] || unknown=1
  done
  ((unknown)) && return 2
  return 1
}

# spl_box_roles: this box's cron roles (box-crons.manifest `roles`), one per
# line. BOX_CRONS_ROLES in the environment, even empty, is the whole answer.
# Else BOX_CRONS_ROLES of box.env, plus login-replica on a box the cnf trusts
# in the Auth Replicator: trusting a box is what makes it need both rows, so
# nobody has to name that role by hand as well.
spl_box_roles() {
  local raw r seen=" " rc=0
  if [[ -n "${BOX_CRONS_ROLES+x}" ]]; then raw="$BOX_CRONS_ROLES"
  else
    raw="$(_sbc_key BOX_CRONS_ROLES)"
    _sbc_trusted_here || rc=$?
    case "$rc" in
      0) raw+=" login-replica" ;;
      2) echo "WARN box config: cannot tell whether the cnf trusts this box in the Auth Replicator (no cnf, or a box-hidden placeholder the private overlay does not map): the role login-replica is not derived" >&2 ;;
    esac
  fi
  for r in ${raw//,/ }; do
    [[ "$seen" == *" $r "* ]] && continue
    seen+="$r "; printf '%s\n' "$r"
  done
}

# spl_login_peers: "<tag>=<ssh dest>" per line, the boxes this one pushes the
# agent logins to. LOGIN_PEERS in the environment, even empty, is the whole
# answer; else SPOOL_LOGIN_PEERS of box.env (the file only: a shell that loaded
# it earlier may hold an old value), where `none` or a line with no value
# means no peer; else, only on the one refresher (its roles name cnf
# env.box.login_check.refresher_role), cnf env.box.login_check.peers less this
# box and less the box of SPOOL_LOGIN2_PEER: that key says the two boxes hold
# accounts of their own, and a push would write one over the other
# (claude-account-failover.md). Any other box has none: a second refresher
# would race the first.
spl_login_peers() {
  local raw p me="" own="" role
  if [[ -n "${LOGIN_PEERS+x}" ]]; then raw="$LOGIN_PEERS"
  else
    raw="$(unset SPOOL_LOGIN_PEERS; _sbc_key SPOOL_LOGIN_PEERS)"
    if [[ -z "$raw" ]]; then
      _sbc_has_line SPOOL_LOGIN_PEERS && return 0
      p="$(spl_box_roles 2>/dev/null)"
      [[ -n "$p" ]] || return 0
      role="$(spl_box_cnf env.box.login_check.refresher_role)" || return 0
      [[ -n "$role" ]] && grep -qxF -- "$role" <<<"$p" || return 0
      raw="$(spl_box_cnf env.box.login_check.peers)" || return 0
      me="$(_sbc_key SPOOL_BOX_TAG)"
      own="$(unset SPOOL_LOGIN2_PEER; _sbc_key SPOOL_LOGIN2_PEER)"; own="${own%%=*}"
    fi
  fi
  [[ "$raw" == none ]] && return 0
  for p in ${raw//,/ }; do
    [[ -n "$me" && "${p%%=*}" == "$me" ]] && continue
    [[ -n "$own" && "${p%%=*}" == "$own" ]] || printf '%s\n' "$p"
  done
}
