#!/usr/bin/env bash
#------------------------------------------------------------------------------
# auth-replica-peer.sh <dir> <op> <file> [jq] - do_spl_agent_cred_sync's peer
# command (CRED_PEER_CMD) for the Auth Replicator (SPL-7854, spec 058 "Auth
# Replicator"): the "peer" is the sign-in `spool auth-replica fetch` just
# opened into <dir>, a 0700 directory of this user. Served: the READ ops of
# agent-login-cred.sh (fstat, fget, facct, facctget, facctmail) on a plain relative file
# under <dir>, read as this user with no sudo; anything else is refused,
# exit 2, before any file is touched. Every write op of the sync runs on the
# target (here), never through this script.
# Env (tests): AUTH_REPLICA_PEER_HELPER (default agent-login-cred.sh next to this).
#------------------------------------------------------------------------------
set -uo pipefail
here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
helper="${AUTH_REPLICA_PEER_HELPER:-$here/agent-login-cred.sh}"
refuse() { echo "auth-replica-peer: refused: $1" >&2; exit 2; }
dir="${1:-}" op="${2:-}" f="${3:-}" jq="${4:-}"
(( $# >= 3 && $# <= 4 )) || refuse "takes <dir> <op> <file> [jq]"
[[ -d "$dir" && "$dir" == /* && "$(stat -c %a "$dir" 2>/dev/null)" == 700 && "$(stat -c %U "$dir" 2>/dev/null)" == "$(id -un)" ]] ||
  refuse "the directory is not this user's 0700 directory"
case "$op" in fstat|fget|facct|facctget|facctmail) ;; *) refuse "op '$op' is not served (read ops only)" ;; esac
[[ "$f" =~ ^[A-Za-z0-9_.][A-Za-z0-9_./-]*$ && "$f" != *..* ]] || refuse "the file is not a plain relative path"
[[ -z "$jq" || ( "$op" == fstat && "$jq" =~ ^\.[A-Za-z0-9_.]+$ ) ]] || refuse "bad jq path"
exec env LOGIN_AGENT_USER="$(id -un)" LOGIN_SUDO="" LOGIN_AGENT_HOME="$dir" LOGIN_KIND=claude \
  bash "$helper" "$op" "$f" ${jq:+"$jq"}
