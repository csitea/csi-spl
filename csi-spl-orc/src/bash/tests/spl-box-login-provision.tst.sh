#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-7869 do_spl_box_login_provision writes a box's login sync keys
# into box.env from cnf, idempotently, then runs do_install_box_crons. The cnf
# is a synthetic rendered <env>.env.json (a placeholder agent user and box
# tags); do_install_box_crons is a stub that records its env. Nothing reads
# the box's real box.env or crontab.
#   1. the refresher, dry run: PLAN lines (the agent user from cnf, the peers
#      less this box), box.env unchanged, the install a dry run with its roles
#   2. DRY_RUN=0: the keys set where they were (one line each, duplicates and
#      the export form folded), every other line kept in order, a backup, the
#      mode kept; a second run changes nothing and makes no backup
#   3. a box that is not the refresher (no agent user in its box.env): the
#      agent user is planned, no peers; peers already there are kept, WARN
#   4. BOX_PROV_ROLES_ADD makes a box the refresher; a role is never doubled
#   5. refusals, exit 2, box.env untouched, no install: no box.env, no tag,
#      no agent user in cnf (never the running user), no refresher role, a
#      malformed cnf peer, a malformed role
#   6. BOX_PROV_INSTALL=0 skips the install
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

CO="$T/co"; mkdir -p "$CO/csi-spl-cnf/csi-spl"
cnf() { # <agent user> <refresher role> <peers json list>
  printf '{"env":{"steps":{"060-gcp-vm-satellite":{"box_agent_user":"%s"}},"box":{"login_check":{"refresher_role":"%s","peers":%s}}}}\n' \
    "$1" "$2" "$3" >"$CO/csi-spl-cnf/csi-spl/prd.env.json"
}
BE="$T/box.env"
prov() {
  : >"$T/install"
  SNIPPET='do_install_box_crons() { echo "install DRY_RUN=$DRY_RUN BOX_CRONS_ROLES=$BOX_CRONS_ROLES SPOOL_BOX_ENV=$SPOOL_BOX_ENV" >>"$INSTALL_LOG"; }; do_spl_box_login_provision' \
    IN_ORC_RUN=spl-box-login-provision in_orc INSTALL_LOG="$T/install" BOX_PROV_CHECKOUT="$CO" SPOOL_BOX_ENV="$BE" "$@" 2>&1
}
backups() { find "$T" -maxdepth 1 -name 'box.env.bak-login-prov-*' | wc -l; }

# --- 1. the refresher, dry run ---------------------------------------------------
cnf agentu src-role '["peer-b=dest-b","box-a=dest-self","peer-c=dest-c"]'
printf '# box-local\nSPOOL_BOX_TAG=box-a\nBOX_CRONS_ROLES=home,src-role\nSPOOL_LOGIN_PEERS=peer-b=old\nOTHER=x # kept\n' >"$BE"
cp "$BE" "$T/be.orig"
out="$(prov)"; rc=$?
[[ $rc -eq 0 ]] && grep -q "PLAN SPOOL_AGENT_USER: '' -> 'agentu'" <<<"$out" \
  && grep -q "PLAN SPOOL_LOGIN_PEERS: 'peer-b=old' -> 'peer-b=dest-b,peer-c=dest-c'" <<<"$out" \
  && grep -q "OK BOX_CRONS_ROLES=home,src-role (unchanged)" <<<"$out" && cmp -s "$BE" "$T/be.orig" && [[ "$(backups)" == 0 ]] \
  && [[ "$(cat "$T/install")" == "install DRY_RUN=1 BOX_CRONS_ROLES=home,src-role SPOOL_BOX_ENV=$BE" ]] \
  && pass "1. the refresher, dry run: the plan, box.env unchanged, the install a dry run" || fail "1. dry run (rc $rc: $out | $(cat "$T/install"))"

# --- 2. DRY_RUN=0, then again ------------------------------------------------------
printf '# box-local\nSPOOL_BOX_TAG=box-a\nexport SPOOL_AGENT_USER=old-u\nBOX_CRONS_ROLES=home,src-role\nSPOOL_LOGIN_PEERS=peer-b=old\nOTHER=x # kept\nSPOOL_LOGIN_PEERS="peer-b=older"\n' >"$BE"
chmod 0640 "$BE"
out="$(prov DRY_RUN=0)"; rc=$?
want='# box-local
SPOOL_BOX_TAG=box-a
SPOOL_AGENT_USER=agentu
BOX_CRONS_ROLES=home,src-role
OTHER=x # kept
SPOOL_LOGIN_PEERS=peer-b=dest-b,peer-c=dest-c'
[[ $rc -eq 0 && "$(cat "$BE")" == "$want" && "$(backups)" == 1 && "$(stat -c %a "$BE")" == 640 ]] \
  && grep -q "SET SPOOL_AGENT_USER: 'old-u' -> 'agentu'" <<<"$out" && grep -q "install DRY_RUN=0" "$T/install" \
  && pass "2. DRY_RUN=0: the keys set in place, the rest kept, one backup, mode kept, the install run" || fail "2. write (rc $rc: $out | $(cat "$BE"))"
cp "$BE" "$T/be.2"
out="$(prov DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 && "$(backups)" == 1 ]] && cmp -s "$BE" "$T/be.2" && [[ "$(grep -c '(unchanged)' <<<"$out")" == 3 ]] && ! grep -qE 'SET|PLAN' <<<"$out" \
  && pass "2. a second run changes nothing, no backup" || fail "2. idempotent (rc $rc: $out)"

# --- 3. not the refresher --------------------------------------------------------------
printf 'SPOOL_BOX_TAG=peer-b\n' >"$BE"
out="$(prov)"; rc=$?
[[ $rc -eq 0 ]] && grep -q "PLAN SPOOL_AGENT_USER: '' -> 'agentu'" <<<"$out" && grep -q "OK BOX_CRONS_ROLES= (unchanged)" <<<"$out" \
  && ! grep -q SPOOL_LOGIN_PEERS <<<"$out" && grep -q "install DRY_RUN=1 BOX_CRONS_ROLES= " "$T/install" \
  && pass "3a. not the refresher: the agent user planned, no peers" || fail "3a. peer box (rc $rc: $out)"
printf 'SPOOL_BOX_TAG=peer-b\nSPOOL_LOGIN_PEERS=box-a=x\n' >"$BE"; cp "$BE" "$T/be.3"
out="$(prov DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 ]] && grep -q "WARN peer-b is not the refresher .* kept, two refreshers race" <<<"$out" && grep -qx 'SPOOL_LOGIN_PEERS=box-a=x' "$BE" \
  && grep -qx 'SPOOL_AGENT_USER=agentu' "$BE" \
  && pass "3b. peers on a box that is not the refresher: kept, WARN" || fail "3b. second refresher (rc $rc: $out)"

# --- 4. BOX_PROV_ROLES_ADD ---------------------------------------------------------------
printf 'SPOOL_BOX_TAG=box-a\nBOX_CRONS_ROLES=home\n' >"$BE"
out="$(prov BOX_PROV_ROLES_ADD=src-role,home)"; rc=$?
[[ $rc -eq 0 ]] && grep -q "PLAN BOX_CRONS_ROLES: 'home' -> 'home,src-role'" <<<"$out" \
  && grep -q "PLAN SPOOL_LOGIN_PEERS: '' -> 'peer-b=dest-b,peer-c=dest-c'" <<<"$out" \
  && grep -q "BOX_CRONS_ROLES=home,src-role " "$T/install" \
  && pass "4. BOX_PROV_ROLES_ADD makes the refresher, no role doubled" || fail "4. roles add (rc $rc: $out)"

# --- 5. refusals ---------------------------------------------------------------------------
refused() { # <label> <grep> [env...]
  local label="$1" pat="$2"; shift 2
  [[ -f "$BE" ]] && cp "$BE" "$T/be.r"
  local nb; nb="$(backups)"
  out="$(prov DRY_RUN=0 "$@")"; rc=$?
  if [[ $rc -eq 2 && ! -s "$T/install" ]] && grep -q "REFUSED $pat" <<<"$out" && { [[ ! -f "$BE" ]] || cmp -s "$BE" "$T/be.r"; } && [[ "$(backups)" == "$nb" ]]; then
    pass "5. $label: refused, exit 2, nothing written or installed"
  else fail "5. $label (rc $rc: $out)"; fi
}
rm -f "$BE"; refused "no box.env" "no readable box.env"
printf 'BOX_CRONS_ROLES=src-role\n' >"$BE"; refused "no SPOOL_BOX_TAG" "box.env has no SPOOL_BOX_TAG"
printf 'SPOOL_BOX_TAG=box-a\nBOX_CRONS_ROLES=src-role\n' >"$BE"
cnf "" src-role '["peer-b=dest-b"]'; refused "no agent user in cnf" "cnf has no agent user"
cnf agentu "" '["peer-b=dest-b"]'; refused "no refresher role in cnf" "cnf has no env.box.login_check.refresher_role"
cnf agentu src-role '["peer b"]'; refused "a malformed cnf peer" "cnf peer 'peer' is not"
cnf agentu src-role '["peer-b=dest-b"]'; refused "a malformed role" "'Bad_Role' is no role" BOX_PROV_ROLES_ADD=Bad_Role

# --- 6. BOX_PROV_INSTALL=0 ----------------------------------------------------------------
out="$(prov BOX_PROV_INSTALL=0)"; rc=$?
[[ $rc -eq 0 && ! -s "$T/install" ]] && grep -q "do_install_box_crons skipped" <<<"$out" \
  && pass "6. BOX_PROV_INSTALL=0 skips the install" || fail "6. no install (rc $rc: $out)"

(( fails == 0 )) && echo "ALL PASS: spl-box-login-provision" || { echo "FAILED: $fails"; exit 1; }
