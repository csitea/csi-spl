#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spl-box-config.func.sh (SPL-9201): a box's roles and login peers
# come from configuration, never from a box name in code. Synthetic cnf, box.env
# and private overlay; nothing reads this machine's own.
#   1. spl_box_roles: box.env, plus login-replica on a desk the cnf trusts (by
#      name or through a box-hidden placeholder); BOX_CRONS_ROLES in the
#      environment, even empty, is the whole answer; not known = one WARN
#   2. spl_login_peers: LOGIN_PEERS, else box.env (`none` = no peer), else the
#      cnf's less this box on the refresher only
#   3. under SPOOL_TEST=1 with no box.env named: no role, no peer
#   4. every reader of the login peers takes the cnf's when box.env names none:
#      login check, login2 sync, cred sync, workspace copy, both cron scripts
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset BOX_CRONS_ROLES LOGIN_PEERS SPOOL_LOGIN_PEERS SPOOL_DESK_BOX SPOOL_BOX_TAG SPOOL_ROOT SPOOL_LIVE_ROOT
LIB="$PROJ_ROOT/lib/bash/funcs/spl-box-config.func.sh"
BE="$T/box.env"
cat >"$T/cnf.json" <<'J'
{"env":{"box":{"login_check":{"refresher_role":"src-role","peers":["box-a=dest-a","box-b=dest-b","box-c=dest-c"]},
"auth_replicator":{"trust":{"source":"box-a","replicas":["box-b","box-hidden-07"]}}}}}
J
printf 'workspaces:\n  box-hidden-07: wrong\nboxes:\n  box-hidden-07: box-h # a note\n' >"$T/priv.yaml"
lib() { # <function> [env...]
  local f="$1"; shift
  env SPOOL_BOX_ENV="$BE" SPL_BOX_CNF_JSON="$T/cnf.json" SPL_PRIVATE_CNF="$T/priv.yaml" "$@" \
    bash -c 'source "$0"; "$1" | paste -sd, -' "$LIB" "$f" 2>"$T/err"
}
is() { # <label> <want> <got>
  if [[ "$3" == "$2" ]]; then pass "$1"; else fail "$1: want '$2', got '$3' ($(cat "$T/err"))"; fi
}

printf 'SPOOL_BOX_TAG=box-b\nBOX_CRONS_ROLES=tunnel, home\n' >"$BE"
is "1. a trusted replica: its own roles plus login-replica" "tunnel,home,login-replica" "$(lib spl_box_roles)"
is "1. BOX_CRONS_ROLES in the environment is the whole answer" "x" "$(lib spl_box_roles BOX_CRONS_ROLES=x)"
is "1. an empty BOX_CRONS_ROLES in the environment: no role" "" "$(lib spl_box_roles BOX_CRONS_ROLES=)"
printf 'SPOOL_BOX_TAG=box-b\nBOX_CRONS_ROLES=login-replica\n' >"$BE"
is "1. a role named by hand as well is not doubled" "login-replica" "$(lib spl_box_roles)"
printf 'SPOOL_DESK_BOX=box-h\n' >"$BE"
is "1. a box-hidden placeholder resolves through the private overlay" "login-replica" "$(lib spl_box_roles)"
# SPL-9889: the repo's prd cnf trusts a third replica. Its box takes the role
# unnamed; a box trusted before keeps it, with no WARN, on an overlay that
# lacks the new line (its login never stops for a line another box needs)
PRD="$PROJ_ROOT/../csi-spl-cnf/csi-spl/prd.env.json"
printf 'boxes:\n  box-hidden-03: box-pc\n' >"$T/pc.yaml"; printf 'boxes:\n  box-hidden-02: box-h\n' >"$T/old.yaml"
printf 'SPOOL_DESK_BOX=box-pc\n' >"$BE"
is "1. the prd cnf's third replica takes login-replica without naming it" "login-replica" "$(lib spl_box_roles SPL_BOX_CNF_JSON="$PRD" SPL_PRIVATE_CNF="$T/pc.yaml")"
printf 'SPOOL_DESK_BOX=box-h\n' >"$BE"
is "1. an overlay without the third line: a box trusted before keeps its role" "login-replica" "$(lib spl_box_roles SPL_BOX_CNF_JSON="$PRD" SPL_PRIVATE_CNF="$T/old.yaml")"
[[ ! -s "$T/err" ]] && pass "1. and no WARN there" || fail "1. a WARN on a box trusted before: $(cat "$T/err")"
printf 'SPOOL_DESK_BOX=box-x\nBOX_CRONS_ROLES=tunnel\n' >"$BE"
is "1. an untrusted box: its own roles only" "tunnel" "$(lib spl_box_roles)"
[[ ! -s "$T/err" ]] && pass "1. and no WARN" || fail "1. a WARN on a known answer: $(cat "$T/err")"
is "1. no overlay: its own roles" "tunnel" "$(lib spl_box_roles SPL_PRIVATE_CNF="$T/none.yaml")"
grep -q 'WARN box config: cannot tell whether the cnf trusts this box' "$T/err" && pass "1. and a WARN says the answer is not known" || fail "1. no WARN: $(cat "$T/err")"
is "1. no cnf: its own roles" "tunnel" "$(lib spl_box_roles SPL_BOX_CNF_JSON="$T/none.json")"
grep -q "WARN box config: cannot read .* from the cnf $T/none.json" "$T/err" && pass "1. and a WARN names the cnf file" || fail "1. no cnf WARN: $(cat "$T/err")"

printf 'SPOOL_BOX_TAG=box-a\nBOX_CRONS_ROLES=home,src-role\n' >"$BE"
is "2. the refresher with no box.env value: the cnf's peers less itself" "box-b=dest-b,box-c=dest-c" "$(lib spl_login_peers)"
is "2. LOGIN_PEERS wins" "p=q,r=s" "$(lib spl_login_peers LOGIN_PEERS='p=q,r=s')"
is "2. an empty LOGIN_PEERS: no peer" "" "$(lib spl_login_peers LOGIN_PEERS=)"
is "2. a SPOOL_LOGIN_PEERS left in the shell is not read" "box-b=dest-b,box-c=dest-c" "$(lib spl_login_peers SPOOL_LOGIN_PEERS=old=x)"
printf 'SPOOL_LOGIN_PEERS="z=dest-z"\n' >>"$BE"
is "2. box.env's own value wins over the cnf" "z=dest-z" "$(lib spl_login_peers)"
printf 'SPOOL_BOX_TAG=box-a\nBOX_CRONS_ROLES=src-role\nSPOOL_LOGIN_PEERS=none\n' >"$BE"
is "2. none in box.env: no peer, the cnf's not taken" "" "$(lib spl_login_peers)"
printf 'SPOOL_BOX_TAG=box-a\nBOX_CRONS_ROLES=src-role\nSPOOL_LOGIN_PEERS=\n' >"$BE"
is "2. a line with no value: no peer" "" "$(lib spl_login_peers)"
printf 'SPOOL_BOX_TAG=box-a\nBOX_CRONS_ROLES=src-role\nSPOOL_LOGIN2_PEER=box-b=dest-b\n' >"$BE"
is "2. a box with an account of its own (SPOOL_LOGIN2_PEER) is never derived" "box-c=dest-c" "$(lib spl_login_peers)"
printf 'SPOOL_BOX_TAG=box-b\nBOX_CRONS_ROLES=src-role-2,home\n' >"$BE"
is "2. control: a box that is not the refresher has no peer" "" "$(lib spl_login_peers)"

for f in spl_box_roles spl_login_peers; do
  is "3. $f in a test with no box.env named: empty" "" "$(lib "$f" SPOOL_BOX_ENV=)"
done

# 4. the readers, on the refresher whose box.env names no peers
printf 'SPOOL_BOX_TAG=box-a\nBOX_CRONS_ROLES=src-role\n' >"$BE"
rd() { SNIPPET="$1" in_orc SPOOL_BOX_ENV="$BE" SPL_BOX_CNF_JSON="$T/cnf.json" "${@:2}" 2>"$T/err"; }
is "4. login check" "box-b=dest-b box-c=dest-c" "$(rd _lc_peer_list)"
is "4. login2 sync" "box-b box-c" "$(rd '_l2_main_peers | paste -sd" " -')"
is "4. cred sync" "dest-c" "$(rd '_cs_dest box-c box-a')"
is "4. workspace copy" "box-b=dest-b box-c=dest-c" "$(rd '_wlc_box_env() { echo "$SPOOL_BOX_ENV"; }; _wlc_lines | paste -sd" " -')"
printf '#!/bin/sh\necho "cred-sync $CRED_VENDOR $CRED_SRC_BOX->$CRED_DST_BOX"\n' >"$T/run"; chmod +x "$T/run"
for v in agy grok; do
  V="${v^^}_SYNC"
  out="$(env SPOOL_BOX_ENV="$BE" SPL_BOX_CNF_JSON="$T/cnf.json" "${V}_ALLOW_WORKTREE=1" "${V}_RUN_CMD=$T/run" \
    bash "$PROJ_ROOT/src/bash/scripts/$v-cred-sync-cron.sh" 2>"$T/err" | sed 's/^[^ ]* //' | paste -sd'|' -)"
  is "4. $v cred sync cron" "cred-sync $v box-a->box-b|cred-sync $v box-a->box-c" "$out"
done
(( fails == 0 )) && { echo "ALL PASS"; exit 0; }
echo "$fails FAILED"; exit 1
