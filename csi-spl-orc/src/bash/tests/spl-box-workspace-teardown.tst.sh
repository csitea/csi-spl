#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_box_workspace_teardown (spec 203 row B6): one workspace off
#          this box, on fake bases and a fake state root under $T.
#   1. refusals, nothing run as root: protected workspaces, no ENV, no
#      CONFIRM_TENANT_ID, a box claimed by another workspace (rc 3), a home
#      with no claim (rc 3), an OS user whose home is another dir, a home that
#      also holds another ENV's state, a symlinked home
#   2. shared desks: the dry run touches nothing; DRY_RUN=0 stops the live
#      sidecar, removes desk/<WS> and leaves another workspace's desk and its
#      sidecar alone; a second run is a no-op; a symlinked desk dir is refused;
#      a desk root of another user that cannot be entered is refused
#   3. a sidecar the reconcile cron restarts while the dir is renamed is
#      stopped by the next round
#   4. RED CONTROL: a planted leftover desk/<WS> dir fails the verify (rc 3)
#   5. dedicated and hosted homes with real throwaway OS users (needs
#      passwordless sudo + useradd: SKIP otherwise): processes, home, user,
#      group and claim gone, the neighbour untouched, a second run passes
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
skip() { echo "SKIP: $1"; }
export IN_ORC_RUN="spl-box-workspace-teardown spl-box-workspace-setup spl-fleet-ws-host provision-spool-root spl-desk-down spl-desk-up"
SPOOL_BOX_USER="$(id -un)"; export SPOOL_BOX_USER # no other user's desk root is read
S="$T/state/dev"
td() { SNIPPET="${SNIP:-do_spl_box_workspace_teardown}" in_orc TENANT_ID=wsa "$@" >"$T/o" 2>&1; rc=$?; }
has() { grep -q -- "$1" "$T/o"; }

# --- 1. refusals ------------------------------------------------------------------
orc_stub 1 sudo
: >"$T/calls.log"
for t in t1 csitea system; do
  td TENANT_ID=$t CONFIRM_TENANT_ID=$t DRY_RUN=0
  ((rc != 0)) && has 'is protected' && pass "protected workspace $t is refused" || fail "$t rc=$rc: $(cat "$T/o")"
done
td ENV=stg; ((rc != 0)) && has 'ENV must be dev or prd' && pass "a bad ENV is refused" || fail "ENV rc=$rc"
for c in "" wsb; do
  td DRY_RUN=0 CONFIRM_TENANT_ID="$c"
  ((rc != 0)) && has 'needs CONFIRM_TENANT_ID' && pass "DRY_RUN=0 with CONFIRM_TENANT_ID='$c' is refused" || fail "confirm '$c' rc=$rc: $(cat "$T/o")"
done
W="$T/ws"; mkdir -p "$W/wsb" "$T/ws2/wsa"; echo wsb >"$W/claim"
td SPL_WS_BASE="$W" DRY_RUN=0 CONFIRM_TENANT_ID=wsa
((rc == 3)) && has "belongs to workspace 'wsb'" && [[ -d "$W/wsb" ]] && pass "a box claimed by another workspace: rc 3" || fail "claim rc=$rc: $(cat "$T/o")"
td SPL_WS_BASE="$T/ws2" DRY_RUN=0 CONFIRM_TENANT_ID=wsa
((rc == 3)) && has 'does not name' && [[ -d "$T/ws2/wsa" ]] && pass "a home with no claim: rc 3" || fail "no claim rc=$rc: $(cat "$T/o")"
[[ ! -s "$T/calls.log" ]] && pass "the refusals ran nothing as root" || fail "root calls: $(cat "$T/calls.log")"

# sudo that just runs the command: the checks below refuse before any removal
printf '#!/bin/bash\necho "sudo $*" >>"$STUB_LOG"\n[[ "$1" == -n ]] && shift\nexec "$@"\n' >"$T/stub/sudo"
D="$T/ws3"; mkdir -p "$D/wsa/state/dev" "$D/wsa/state/prd" "$D/wsa/spool"; echo wsa >"$D/claim"
td SPL_WS_BASE="$D" SPL_WS_USER=nobody DRY_RUN=0 CONFIRM_TENANT_ID=wsa
((rc == 3)) && has "not this workspace's user" && [[ -d "$D/wsa" ]] && pass "an OS user whose home is another dir is refused" || fail "user rc=$rc: $(cat "$T/o")"
td SPL_WS_BASE="$D" SPL_WS_USER="$(id -un)" DRY_RUN=0 CONFIRM_TENANT_ID=wsa
((rc == 3)) && has 'the caller' && pass "the caller's own user is refused" || fail "caller rc=$rc: $(cat "$T/o")"
td SPL_WS_BASE="$D" SPL_WS_USER=spl-none-wsa DRY_RUN=0 CONFIRM_TENANT_ID=wsa
((rc == 3)) && has "also holds 'prd'" && [[ -d "$D/wsa/state/prd" ]] && pass "a home that also holds prd's state is refused for dev" || fail "other env rc=$rc: $(cat "$T/o")"
mkdir -p "$T/ws4" && ln -s "$D/wsa" "$T/ws4/wsa" && echo wsa >"$T/ws4/claim"
td SPL_WS_BASE="$T/ws4" SPL_WS_USER=spl-none-wsa DRY_RUN=0 CONFIRM_TENANT_ID=wsa
((rc == 3)) && has 'is a symlink' && [[ -d "$D/wsa/spool" ]] && pass "a symlinked home is refused" || fail "symlink rc=$rc: $(cat "$T/o")"
rm -rf "$D/wsa/state/prd"
: >"$T/calls.log"
td SPL_WS_BASE="$D" SPL_WS_USER=spl-none-wsa
((rc == 0)) && has "rm -rf --one-file-system -- '$D/wsa'" && has "rm -f -- '$D/claim'" && [[ -d "$D/wsa" ]] && ! grep -qE 'rm |userdel|pkill' "$T/calls.log" &&
  pass "CONTROL the same home with dev only: the dry run prints the commands and runs none" || fail "dry home rc=$rc: $(cat "$T/o" "$T/calls.log")"

# --- 2. shared desks ---------------------------------------------------------------
sidecar() { # <desk dir>: a live process that reads as its hub-run sidecar
  mkdir -p "$1/spool/.hub" "$1/spool/c-101/inbox"
  bash -c 'exec -a "spool hub-run" sleep 300' & echo $! >"$1/spool/.hub/hub-run.pid"
  disown
}
alive() { kill -0 "$1" 2>/dev/null; }
sidecar "$S/desk/wsa/box-a"; pa=$(cat "$S/desk/wsa/box-a/spool/.hub/hub-run.pid")
sidecar "$S/desk/wsb/box-a"; pb=$(cat "$S/desk/wsb/box-a/spool/.hub/hub-run.pid")
trap 'kill "$pb" 2>/dev/null; rm -rf "$T"' EXIT
td
((rc == 0)) && has "would stop the sidecar(s) of box-a and remove $S/desk/wsa" && alive "$pa" && [[ -d "$S/desk/wsa/box-a/spool/c-101" ]] &&
  pass "desks: the dry run names the dir, stops and removes nothing" || fail "dry desks rc=$rc: $(cat "$T/o")"
td DRY_RUN=0 CONFIRM_TENANT_ID=wsa
((rc == 0)) && ! alive "$pa" && [[ ! -e "$S/desk/wsa" && ! -e "$S/desk/.wdel-wsa" ]] &&
  pass "desks: the sidecar is stopped and desk/wsa is gone" || fail "desks rc=$rc: $(cat "$T/o")"
alive "$pb" && [[ -d "$S/desk/wsb/box-a/spool/c-101" ]] && pass "another workspace's desk and sidecar are untouched" || fail "wsb was touched"
td DRY_RUN=0 CONFIRM_TENANT_ID=wsa
((rc == 0)) && has "no desk dir of 'wsa'" && pass "a second run is a no-op" || fail "again rc=$rc: $(cat "$T/o")"
ln -s "$S/desk/wsb" "$S/desk/wsa"
td DRY_RUN=0 CONFIRM_TENANT_ID=wsa
((rc != 0)) && has 'is a symlink' && [[ -d "$S/desk/wsb/box-a" ]] && pass "a symlinked desk dir is refused" || fail "link rc=$rc: $(cat "$T/o")"
rm -f "$S/desk/wsa"
printf '#!/bin/bash\nexit 1\n' >"$T/stub/sudo"
td SPOOL_BOX_USER=nobody SNIP='spl_desk_state_root(){ echo /nonexistent/nobody; }; do_spl_box_workspace_teardown'
((rc != 0)) && has "cannot read nobody's desk root" && pass "a desk root of a user we cannot become is refused, not skipped" || fail "root rc=$rc: $(cat "$T/o")"

# --- 3. a sidecar restarted during the rename ----------------------------------------
sidecar "$S/desk/wsa/box-a"; p1=$(cat "$S/desk/wsa/box-a/spool/.hub/hub-run.pid")
# the first mv is the action's rename: plant a new live sidecar just before it
cat >"$T/stub/mv" <<'STUB'
#!/bin/bash
if [[ "${*: -1}" == */.wdel-wsa && ! -e "$RACE_PID" ]]; then
  bash -c 'exec -a "spool hub-run" sleep 300' >/dev/null 2>&1 & echo $! >"$RACE_PID"
  cp "$RACE_PID" "${*: -2:1}/box-a/spool/.hub/hub-run.pid"
fi
exec /bin/mv "$@"
STUB
chmod +x "$T/stub/mv"
td DRY_RUN=0 CONFIRM_TENANT_ID=wsa RACE_PID="$T/race.pid"
p2=$(cat "$T/race.pid" 2>/dev/null)
((rc == 0)) && [[ -n "$p2" ]] && ! alive "$p1" && ! alive "$p2" && [[ ! -e "$S/desk/wsa" && ! -e "$S/desk/.wdel-wsa" ]] &&
  pass "a sidecar restarted during the rename is stopped too" || fail "race rc=$rc p2=$p2: $(cat "$T/o")"
rm -f "$T/stub/mv"

# --- 4. RED CONTROL: a leftover ----------------------------------------------------------
SNIP='spl_wdel_desk_left wsa' td
((rc == 0)) && pass "verify passes with no desk dir" || fail "verify clean rc=$rc: $(cat "$T/o")"
for l in wsa .wdel-wsa; do
  mkdir -p "$S/desk/$l"
  SNIP='spl_wdel_desk_left wsa' td
  ((rc == 3)) && has "leftover desk dir of 'wsa': $S/desk/$l" && pass "RED CONTROL: a leftover desk/$l fails the verify, rc 3" || fail "leftover $l rc=$rc: $(cat "$T/o")"
  rmdir "$S/desk/$l"
done

# --- 5. real homes and users ---------------------------------------------------------------
rm -f "$T/stub/sudo"
P="spl-t$$-"
cleanup_users() { local u; for u in wsa wsb wsh; do sudo -n pkill -KILL -u "$P$u"; sudo -n userdel "$P$u"; done 2>/dev/null; sudo -n rm -rf "$R"; }
if sudo -n sh -c "command -v useradd" >/dev/null 2>&1; then
  R=$(mktemp -d /tmp/box-ws-down.XXXXXX); chmod 711 "$R"
  trap 'kill "$pb" 2>/dev/null; cleanup_users; rm -rf "$T"' EXIT
  for t in wsa wsb; do
    SNIPPET=do_spl_box_workspace_setup in_orc SPL_WS_BASE="$R/$t" SPL_WS_USER_PREFIX="$P" TENANT_ID=$t DRY_RUN=0 >"$T/s" 2>&1 || fail "setup $t: $(tail -3 "$T/s")"
  done
  # AGY_CLI_INSTALLER: an empty installer, the host step downloads no agy here
  SNIPPET=do_spl_fleet_ws_host in_orc SPOOL_ROOT="$T/spool" AGY_CLI_INSTALLER=/dev/null SPL_FLEET_WS_BASE="$R/fleet" SPL_WS_USER_PREFIX="$P" TENANT_ID=wsh FLEET_WS_DESK=0 OWNER_GO=0123abcd DRY_RUN=0 >"$T/s" 2>&1 ||
    fail "host wsh: $(tail -3 "$T/s")"
  gone() { # <user> <path>...
    local u="$1" x; shift
    ! getent passwd "$u" >/dev/null && ! getent group "$u" >/dev/null || return 1
    for x in "$@"; do sudo -n test ! -e "$x" || return 1; done
  }
  sudo -n -u "${P}wsa" sleep 300 & disown
  sudo -n -u "${P}wsb" sleep 300 & disown
  wait_event 10 pgrep -u "${P}wsa" >/dev/null; wait_event 10 pgrep -u "${P}wsb" >/dev/null
  td SPL_WS_BASE="$R/wsa" SPL_WS_USER_PREFIX="$P" DRY_RUN=0 CONFIRM_TENANT_ID=wsa
  ((rc == 0)) && gone "${P}wsa" "$R/wsa/wsa" "$R/wsa/claim" && pass "dedicated: processes, home, user, group and claim are gone" || fail "dedicated rc=$rc: $(cat "$T/o")"
  pgrep -u "${P}wsb" >/dev/null && sudo -n test -d "$R/wsb/wsb/spool" && pass "CONTROL the neighbour's user, process and home are untouched" || fail "wsb was touched"
  td SPL_WS_BASE="$R/wsa" SPL_WS_USER_PREFIX="$P" DRY_RUN=0 CONFIRM_TENANT_ID=wsa
  ((rc == 0)) && pass "dedicated: a second run passes" || fail "dedicated again rc=$rc: $(cat "$T/o")"
  sudo -n rm -rf "$R/wsb/wsb" # a run that died after the home: user and claim left
  td TENANT_ID=wsb SPL_WS_BASE="$R/wsb" SPL_WS_USER_PREFIX="$P" DRY_RUN=0 CONFIRM_TENANT_ID=wsb
  ((rc == 0)) && gone "${P}wsb" "$R/wsb/claim" && pass "a half-done teardown is finished by the next run" || fail "resume rc=$rc: $(cat "$T/o")"
  td TENANT_ID=wsh SPL_FLEET_WS_BASE="$R/fleet" SPL_WS_USER_PREFIX="$P" DRY_RUN=0 CONFIRM_TENANT_ID=wsh
  ((rc == 0)) && gone "${P}wsh" "$R/fleet/wsh" && pass "hosted: home, marker, user and group are gone" || fail "hosted rc=$rc: $(cat "$T/o")"
else
  skip "part 5 needs passwordless sudo and useradd"
fi

echo "=== $( ((fails)) && echo "$fails FAILED" || echo "all passed") ==="
exit $((fails > 0))
