#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_dispatch_setup reads the desks of the desk OWNER, not of the
#          runner (SPL-7894). The rotation's heal runs as the box user while
#          the desks live under the agent user: under the runner's $HOME it
#          found no pinned desk ("FATAL no workspace") and every heal failed.
#   1. RED: the runner's HOME has no pin, the desk user's (SPOOL_DESK_USER)
#      has two: setup finds both, its state dir is the desk user's root
#   2. RED (SPL-8510): no desk user, the BOX user (SPOOL_BOX_USER, box.env)
#      owns the desks, never the agent user (SPOOL_AGENT_USER): a box whose box.env
#      sets no SPOOL_DESK_USER keeps its desks under the box user, and the
#      heal looked under the agent user's home (13 heal failures in a row)
#   2b. RED (SPL-8510): the agent user alone is no desk owner: the box user is
#      the runner, so the state dir is the runner's HOME root, as before
#   3. RED: the owner's desk root is 0700 to the runner: the tenants are
#      listed and step 7 checks each seat as the owner (sudo -n -u <owner>);
#      a desk not seated yet plans do_spl_desk_up under that same hop
#   4. CONTROL: SPL_STATE_DIR still overrides the owner's root
#   5. CONTROL: the owner is the runner itself: the runner's HOME, as before
#   6. RED (SPL-8485): DRY_RUN=0 under the owner hop: the desk_up behind the
#      sudo (which resets the environment) still receives ENV, as planned
# A sandbox HOME per user under $T, getent and sudo as shell stubs (no real
# user, no real sudo), no hub, no tmux. Synthetic users and slugs only.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
trap 'chmod -R u+rwx "$T" 2>/dev/null; rm -rf "$T"' EXIT

OA="$(basename "$PROJ_ROOT" | sed 's/-orc$//')"
RH="$T/home-runner" OH="$T/home-owner" S="$T/spool" R="$T/repo" CALLS="$T/calls"
OST="$OH/.local/share/$OA/cloud/prd"
mkdir -p "$S" "$RH/.local/share/$OA/cloud/prd/desk/ws-a/box-desk/spool"
git init -q "$R" && git -C "$R" config maintenance.auto false &&
  git -C "$R" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
pin() { mkdir -p "$1/desk/$2/box-desk/spool"; echo "pub-$2" >"$1/desk/$2/box-desk/pinned"; }
pin "$OST" ws-a; pin "$OST" ws-b; pin "$OST" e2e-x
mkdir -p "$OST/desk/ws-a/box-desk/spool/c-002"

# run <code> <env assignments...>: <code> in the sandbox as the runner
run() {
  local code="$1"; shift
  ( cd "$T" && env -u AGENT_ID -u SPOOL_AGENT_ID -u TMUX_PANE -u SPOOL_DESK_USER -u SPL_STATE_DIR -u DISPATCH_TENANTS \
      -u DISPATCH_DESK_USER -u DISPATCH_AGENT_USER -u SPOOL_BOX_TAG -u SPOOL_BOX_USER \
      PROJ_PATH="$PROJ_ROOT" APP_PATH="$R" SPOOL_ROOT="$S" HOME="$RH" SPL_CNF=/dev/null SPL_ORG_APP="$OA" \
      OH="$OH" OST="$OST" CALLS="$CALLS" DISPATCH_BOX_USER=boxuser SPOOL_AGENT_USER="$(id -un)" \
      SPOOL_DESK_BOX=box-desk LEASE_ALLOW_STALE=1 LEASE_ORCH=c-001 LEASE_MASTER=c-002 LEASE_FAILOVER=c-003 \
      ENV=prd CODE="$code" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { return 0; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/spl-dispatch-*.func.sh "$PROJ_PATH"/src/bash/run/spl-desk-up.func.sh; do source "$f"; done
    source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
    getent() { [[ "$1 $2" == "passwd owner" ]] && echo "owner:x:4242:4242::$OH:/bin/bash"; }
    # the owner hop: record it, then run the command with the root opened
    sudo() {
      echo "sudo $*" >>"$CALLS"
      [[ "$1 $2 $3" == "-n -u owner" ]] || return 99
      shift 3; chmod 700 "$OST/desk"; "$@"; local rc=$?; chmod 000 "$OST/desk"; return $rc
    }
    eval "$CODE"' )
}
show='spl_dispatch_cnf && echo "DIR=$DISPATCH_STATE_DIR" && echo "TEN=$DISPATCH_TENANTS"'

# --- 1. the desk user's root, not the runner's HOME ---------------------------------
out="$(run "$show" SPOOL_DESK_USER=owner 2>&1)"
[[ "$out" == *"DIR=$OST"* && "$out" == *"TEN=ws-a ws-b"* ]] &&
  pass "1. SPOOL_DESK_USER: setup reads the desk user's root and finds ws-a ws-b (not e2e-x)" ||
  fail "1. got: $out"

# --- 2. no desk user: the box user, never the agent user (SPL-8510) -----------------
printf 'SPOOL_BOX_USER=owner\nSPOOL_AGENT_USER=agentuser\n' >"$T/box.env"
out="$(run "$show" SPOOL_BOX_ENV="$T/box.env" SPOOL_AGENT_USER=agentuser 2>&1)"
[[ "$out" == *"DIR=$OST"* && "$out" == *"TEN=ws-a ws-b"* ]] &&
  pass "2. box.env SPOOL_BOX_USER=owner, SPOOL_AGENT_USER=agentuser, no SPOOL_DESK_USER: the box user's root, ws-a ws-b" ||
  fail "2. got: $out"
out="$(run "$show" SPOOL_BOX_USER=owner SPOOL_AGENT_USER=agentuser 2>&1)"
[[ "$out" == *"DIR=$OST"* && "$out" == *"TEN=ws-a ws-b"* ]] &&
  pass "2. env SPOOL_BOX_USER=owner beats SPOOL_AGENT_USER=agentuser" || fail "2. env got: $out"
out="$(run "$show" SPOOL_AGENT_USER=owner DISPATCH_BOX_USER="$(id -un)" 2>&1)"
[[ "$out" == *"DIR=$RH/.local/share/$OA/cloud/prd"* ]] &&
  pass "2b. SPOOL_AGENT_USER=owner alone is no desk owner: the state dir is the runner's HOME root" || fail "2b. got: $out"

# --- 3. the owner's root is 0700 to the runner: the reads hop to the owner --------
chmod 000 "$OST/desk"
: >"$CALLS"
out="$(run "$show" SPOOL_DESK_USER=owner 2>&1)"
[[ "$out" == *"TEN=ws-a ws-b"* ]] && grep -q '^sudo -n -u owner find ' "$CALLS" &&
  pass "3. an unreadable owner root: the pinned desks are listed as the owner (sudo -n -u owner find)" ||
  fail "3. got: $out calls: $(cat "$CALLS")"
out="$(run 'do_spl_dispatch_setup' SPOOL_DESK_USER=owner DISPATCH_STEPS=7 DRY_RUN=1 2>&1)"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK   desk c-002 in ws-a"* && "$out" == *"PLAN desk sudo -n -u owner do_spl_desk_up ENV=prd TENANT_ID=ws-b DESK_AGENT=c-002"* ]] &&
  pass "3. step 7 checks the seat as the owner: ws-a seated, ws-b plans do_spl_desk_up under the owner hop" ||
  fail "3. step 7 rc=$rc: $out"
chmod 700 "$OST/desk"

# --- 4. CONTROL SPL_STATE_DIR overrides ---------------------------------------------
pin "$T/other" ws-o
out="$(run "$show" SPOOL_DESK_USER=owner SPL_STATE_DIR="$T/other" 2>&1)"
[[ "$out" == *"DIR=$T/other"* && "$out" == *"TEN=ws-o"* ]] &&
  pass "4. CONTROL SPL_STATE_DIR still wins over the owner's root" || fail "4. got: $out"

# --- 5. CONTROL the owner is the runner: its HOME, as before ------------------------
out="$(run "$show" SPOOL_DESK_USER="$(id -un)" 2>&1)"
[[ "$out" == *"FATAL no workspace: set DISPATCH_TENANTS (none pinned under $RH/.local/share/$OA/cloud/prd/desk)"* ]] &&
  pass "5. CONTROL owner = runner: the runner's HOME root (no pin there: the FATAL)" || fail "5. got: $out"

# --- 6. the hop drops the caller's env: ENV rides in the desk_up argv ------------
# sudo is replayed with env -i (its env_reset); "$PROJ_PATH/run" becomes a recorder
chmod 000 "$OST/desk"
: >"$CALLS"
code6='spl_dispatch_cnf || exit 1; SPL_DISPATCH_DRY=0
sudo() {
  echo "sudo $*" >>"$CALLS"; [[ "$1 $2 $3" == "-n -u owner" ]] || return 99; shift 3
  if [[ "${*: -1}" == do_spl_desk_up ]]; then
    env -i PATH="$PATH" "${@:1:$#-3}" bash -c "echo \"desk_up ENV=\${ENV:-unset} TENANT_ID=\$TENANT_ID\"" >>"$CALLS"; return
  fi
  chmod 700 "$OST/desk"; "$@"; local rc=$?; chmod 000 "$OST/desk"; return $rc
}
spl_dispatch_desks c-002'
out="$(run "$code6" SPOOL_DESK_USER=owner 2>&1)"; rc=$?
[[ $rc -eq 0 && "$out" == *"PLAN desk sudo -n -u owner do_spl_desk_up ENV=prd TENANT_ID=ws-b DESK_AGENT=c-002 DESK_BOX=box-desk"* ]] &&
  grep -qx 'desk_up ENV=prd TENANT_ID=ws-b' "$CALLS" &&
  pass "6. the owner hop: the desk_up of ws-b receives ENV=prd, and the PLAN names what runs" ||
  fail "6. rc=$rc: $out calls: $(cat "$CALLS")"
chmod 700 "$OST/desk"

echo "dispatch-setup-desk-owner: $fails failure(s)"
[[ $fails -eq 0 ]]
