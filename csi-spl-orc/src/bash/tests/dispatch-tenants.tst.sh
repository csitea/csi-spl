#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_dispatch_tenants and the dispatcher brief that names it (spec
#          158 section 4.3 item 3a, row S5 = T10b, M13). The brief rendered by
#          do_spl_dispatch_setup carried "a desk in every workspace: <list>",
#          frozen at setup: a workspace seated later was not in it.
#   1. RED: the rendered brief carries no workspace list; it names
#      do_spl_dispatch_tenants as ONE command, under the desk user's hop
#   2. RED: a desk dir pinned AFTER the setup is printed by
#      do_spl_dispatch_tenants, and so is a workspace the hub lists with no
#      desk dir here; test workspaces, a bad id and the "pinned" column are not
#   3. the hub refuses (box not listed): the desk dirs alone, rc 0, a WARN on
#      stderr and nothing but workspace ids on stdout
#   4. no pinned operator desk here: the desk dirs alone, the hub never called
#   5. DISPATCH_SKIP_TENANTS leaves a workspace out of both sources
#   6. the rotation seed passes a brief that names the command unchanged;
#      CONTROL: a legacy brief's list is still replaced by the live desks
# A sandbox state dir and spool root under $T, a fake spool binary
# (fleet-workspaces only), no hub, no tmux. Synthetic slugs only.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
trap 'rm -rf "$T"' EXIT

ST="$T/state/prd" S="$T/spool" R="$T/repo" CALLS="$T/calls" FAKE="$T/fake-spool"
mkdir -p "$S" "$T/home"
git init -q "$R" && git -C "$R" config maintenance.auto false &&
  git -C "$R" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
cat >"$FAKE" <<'EOF_FAKE'
#!/bin/bash
echo "tenant=$SPOOL_TENANT box=$SPOOL_BOX_ID args=$*" >>"$CALLS"
case "$1" in
  fleet-workspaces)
    [[ -n "${FAKE_UNLISTED:-}" ]] && { echo 'spool: GET /v1/fleet/workspaces: 403 fleet_box_not_listed' >&2; exit 1; }
    printf '%b' "${FAKE_LIST:-}" ;;
  *) echo "fake spool: unexpected $1" >&2; exit 1 ;;
esac
EOF_FAKE
chmod +x "$FAKE"

pin() { mkdir -p "$ST/desk/$1/box-desk/spool"; echo "pub-$1" >"$ST/desk/$1/box-desk/pinned"; }
# the operator workspace's pinned desk on this box: it signs the hub list
pin t1; mkdir -p "$ST/desk/t1/box-desk/keys"; echo k >"$ST/desk/t1/box-desk/keys/box-box-desk.key"
pin ws-a; pin ws-b; pin e2e-x

# run <fn> <env assignments...>: one call of <fn> in the sandbox
run() {
  local fn="$1"; shift
  ( cd "$T" && env -u AGENT_ID -u SPOOL_AGENT_ID -u TMUX_PANE -u SPOOL_DESK_USER -u SPOOL_BOX_TAG -u DISPATCH_TENANTS \
      PROJ_PATH="$PROJ_ROOT" APP_PATH="$R" SPOOL_ROOT="$S" SPL_STATE_DIR="$ST" HOME="$T/home" SPL_CNF=/dev/null \
      SPL_ORG_APP="$(basename "$PROJ_ROOT" | sed 's/-orc$//')" FAKE="$FAKE" CALLS="$CALLS" \
      DISPATCH_BOX_USER=boxuser SPOOL_AGENT_USER="$(id -un)" SPOOL_DESK_BOX=box-desk LEASE_ALLOW_STALE=1 \
      LEASE_ORCH=c-001 LEASE_MASTER=c-002 LEASE_FAILOVER=c-003 ENV=prd TENANT_ID=t1 FN="$fn" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { return 0; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/spl-dispatch-*.func.sh "$PROJ_PATH"/src/bash/run/spl-desk-up.func.sh; do source "$f"; done
    source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
    do_spl_desk_cnf() { SPL_HUB_URL=https://hub.example.com; return 0; }
    spl_host_spool() { SPL_SPOOL="$FAKE"; return 0; }
    "$FN"' )
}
tenants() { run do_spl_dispatch_tenants "$@" 2>"$T/err"; }
calls() { cat "$CALLS" 2>/dev/null; }

# --- 1. the rendered brief names the command, carries no list ----------------------
run do_spl_dispatch_setup DISPATCH_STEPS=3 DRY_RUN=0 >"$T/o" 2>&1; rc=$?
b="$S/dispatch/briefs/brief-dispatcher-c-003.md"
[[ $rc -eq 0 && -s "$b" ]] && pass "1. setup renders the failover brief (rc 0)" || fail "1. setup rc=$rc: $(tail -5 "$T/o")"
line="$(grep 'in every workspace:' "$b" 2>/dev/null)"
[[ "$line" == *'`sudo -u boxuser env ENV=prd ./run -a do_spl_dispatch_tenants --quiet` prints, run from `'"$R"'-wt/c-003/csi-spl-orc`'* ]] &&
  pass "1. the brief names do_spl_dispatch_tenants as ONE command under the desk hop, from the seat's worktree" ||
  fail "1. no tenants command in the brief: '$line'"
! grep -qE 'ws-a|ws-b' "$b" && pass "1. the rendered brief carries no workspace list (ws-a, ws-b absent)" ||
  fail "1. the brief still lists workspaces: $(grep -nE 'ws-a|ws-b' "$b")"

# --- 2. a desk pinned after the setup, and a hub-only workspace, are printed -------
pin ws-late; : >"$CALLS"
out="$(tenants FAKE_LIST='ws-a\nws-hub\nt1 pinned\ne2e-y\nBad_Id!\n')"; rc=$?
[[ $rc -eq 0 && "$out" == *ws-late* ]] && pass "2. a desk dir pinned after the setup is printed" ||
  fail "2. the late desk is missing (rc=$rc): '$out' $(cat "$T/err")"
[[ "$out" == *ws-hub* && ! -e "$ST/desk/ws-hub" ]] && pass "2. a workspace the hub lists with no desk dir here is printed" ||
  fail "2. the hub-only workspace is missing: '$out'"
[[ "$out" == $'t1\nws-a\nws-b\nws-hub\nws-late' ]] &&
  pass "2. exactly the union, sorted, once each: no test workspace, no bad id, no 'pinned' column" || fail "2. list: '$out'"
[[ "$(calls)" == "tenant=t1 box=box-desk args=fleet-workspaces" ]] &&
  pass "2. the hub list is read once, signed as the t1 desk of this box" || fail "2. calls: $(calls)"

# --- 3. the hub refuses: desk dirs alone, rc 0, WARN on stderr only ----------------
out="$(tenants FAKE_UNLISTED=1)"; rc=$?
[[ $rc -eq 0 && "$out" == $'t1\nws-a\nws-b\nws-late' ]] &&
  pass "3. the hub refuses: the desk dirs alone, rc 0" || fail "3. rc=$rc out='$out'"
grep -q 'WARN the fleet.s workspace list was not read from the hub (prd)' "$T/err" && grep -q fleet_box_not_listed "$T/err" &&
  pass "3. ...with a WARN and the hub's error on stderr, nothing but ids on stdout" || fail "3. stderr: $(cat "$T/err")"

# --- 4. no pinned operator desk: the hub is not called ----------------------------
: >"$CALLS"
out="$(tenants TENANT_ID=ws-none FAKE_LIST='ws-hub\n')"; rc=$?
[[ $rc -eq 0 && "$out" == $'t1\nws-a\nws-b\nws-late' && -z "$(calls)" ]] && grep -q 'no pinned desk box-desk of the operator workspace ws-none' "$T/err" &&
  pass "4. no pinned operator desk: the desk dirs alone, the hub never called" || fail "4. rc=$rc out='$out' calls=$(calls) err=$(cat "$T/err")"

# --- 5. DISPATCH_SKIP_TENANTS ---------------------------------------------------------
out="$(tenants FAKE_LIST='ws-hub\nws-b\n' DISPATCH_SKIP_TENANTS='ws-b ws-hub')"
[[ "$out" == $'t1\nws-a\nws-late' ]] && pass "5. DISPATCH_SKIP_TENANTS leaves a workspace out of both sources" || fail "5. '$out'"

# --- 6. the rotation seed keeps the command; CONTROL: a legacy list is refreshed ---
seed="$(run spl_disp_seed_workspaces DESK_BOX=box-desk <"$b" 2>&1)"
[[ "$seed" == "$(cat "$b")" ]] && pass "6. the rotation seed passes a brief that names the command unchanged" ||
  fail "6. the seed changed the brief: $(diff <(cat "$b") <(printf '%s\n' "$seed") | sed -n 1,5p)"
seed="$(echo '- a desk (DESK_AGENT=c-003) in every workspace: ws-a. Posts arrive.' | run spl_disp_seed_workspaces DESK_BOX=box-desk 2>&1)"
[[ "$seed" == *'in every workspace: t1, ws-a, ws-b, ws-late. Posts arrive.'* ]] &&
  pass "6. CONTROL a legacy brief's frozen list is still replaced by the live desks" || fail "6. CONTROL: '$seed'"

echo "dispatch-tenants: $fails failure(s)"
[[ $fails -eq 0 ]]
