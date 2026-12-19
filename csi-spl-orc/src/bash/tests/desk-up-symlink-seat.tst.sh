#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: a desk seat behind a symlink is made a real dir before the roster
#          wait (SPL-8483). On prd sat 2026-12-18 (n=8 customer workspaces,
#          origin/master f6abdb6e02) a-001 and a-003 in desk/<ws>/sat/spool/
#          were links to c-001 / c-003. do_spl_desk_up took the link for a
#          seated dir ([[ -d ]] follows it), the hub's agent scan
#          (spool.ScanAgents, spec 058) skips links, so the seat was never
#          announced and every reconcile tick waited ~100 s per workspace.
#   1. RED on origin/master: a-001 -> c-001 is seated; afterwards a-001 is a
#      real dir (no link), the roster (a stub that, like ScanAgents, sees
#      real dirs only) announces it, it is a NEW seat, a WARN names the link
#   2. the link's target c-001 and the mail in it are left as they were
#   3. CONTROL: an existing real dir stays a seated one (seat_new=0), no WARN
#   4. CONTROL: no entry at all is a new seat, made a real dir
#   5. CONTROL: spec 058 L3's compat link a-002 -> a-002@box-desk is a seat
#      the scan counts (its target dir): kept as it is, an existing seat
#   6. a link OUT of the desk spool whose target is named <ID>@<box>
#      (a-004 -> <elsewhere>/a-004@sat, R7 W1 round 1) is no compat link: it
#      is replaced by a real dir, a new seat, and nothing is written into the
#      external target
# No cloud, tmux or spool call: every seam past the seat step is stubbed.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
D="$T/desk"

# up <agent>: one DRY_RUN=0 do_spl_desk_up of <agent> on desk $D
up() {
  env -u AGENT_ID -u SPOOL_AGENT_ID -u MCP_BOT_AGENT_ID -u TMUX_PANE -u CLE_TMUX_PANE -u SPOOL_DESK_BOX \
      PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPL_STATE_DIR="$T/state/prd" D="$D" \
      SPL_ORG_APP="$(basename "$PROJ_ROOT" | sed 's/-orc$//')" \
      SPOOL_ROOT="$T/spool" SPOOL_BOX_USER="$(id -un)" SPOOL_TMUX_SOCKET="$T/nosuch.sock" \
      SPOOL_BOX_ENV="$T/no-box.env" ENV=prd TENANT_ID=csitea DESK_BOX=box-desk DESK_AGENT="$1" \
      DESK_NOTIFY_CMD=off DESK_WAIT_SECS=0 DRY_RUN=0 bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { return 0; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/*.func.sh; do source "$f"; done
    spl_box_ws_guard() { return 0; }
    do_spl_desk_cnf() { SPL_HUB_URL=https://hub.example.com SPL_WUI_URL=https://example.com; return 0; }
    spl_desk_dir() { echo "$D"; }
    spl_desk_moved_refuse() { return 1; }
    spl_desk_cap_check() { return 0; }
    spl_host_spool() { :; }
    spl_desk_pin() { echo pub; }
    spl_desk_mute() { :; }
    spl_desk_purge_pokes() { :; }
    spl_desk_sidecar() { echo "SIDECAR seat_new=$7"; SPL_DESK_PID=1; }
    spl_desk_wait_roster() {
      local e
      for e in "$1/spool/$3" "$1/spool/$3"@*; do
        [[ -d "$e" && ! -L "$e" ]] && { echo "ANNOUNCED $3"; return 0; }
      done
      echo "TIMEOUT $3 not announced"; return 1
    }
    spl_desk_show_pane() { :; }
    spl_desk_up_seated() { :; }
    do_spl_desk_up' 2>&1
}

mkdir -p "$D/spool/c-001/inbox" "$D/spool/c-001/outbox" "$D/spool/c-001/archive"
echo '{"m":1}' >"$D/spool/c-001/inbox/m1.json"
ln -s c-001 "$D/spool/a-001"

# --- 1. a seat behind a link becomes a real, announced, new seat ---------------
out=$(up a-001); rc=$?
[[ -d "$D/spool/a-001" && ! -L "$D/spool/a-001" ]] &&
  pass "1. a-001 -> c-001 is replaced by a real dir" || fail "1. a-001 is still a link or gone: $(ls -la "$D/spool") rc=$rc $out"
[[ $rc -eq 0 && "$out" == *"ANNOUNCED a-001"* && "$out" != *TIMEOUT* ]] &&
  pass "1. the roster (real dirs only, as ScanAgents) announces a-001" || fail "1. not announced (rc=$rc): $out"
[[ "$out" == *"SIDECAR seat_new=1"* ]] && pass "1. it is seated as a NEW seat" || fail "1. seat_new: $out"
[[ "$out" == *"WARN $D/spool/a-001 is a symlink to c-001"* ]] &&
  pass "1. a WARN names the link and its target" || fail "1. no WARN: $out"
# --- 2. the target and its mail are untouched -----------------------------------------
[[ -d "$D/spool/c-001" && ! -L "$D/spool/c-001" && -f "$D/spool/c-001/inbox/m1.json" && ! -e "$D/spool/a-001/inbox/m1.json" ]] &&
  pass "2. c-001 and its mail are left as they were" || fail "2. c-001 changed: $(find "$D/spool" | sort)"
# --- 3. CONTROL: a real dir stays an existing seat -------------------------------------
out=$(up c-001); rc=$?
[[ $rc -eq 0 && "$out" == *"SIDECAR seat_new=0"* && "$out" == *"ANNOUNCED c-001"* && "$out" != *WARN* ]] &&
  pass "3. CONTROL a real seat dir stays an existing seat, no WARN" || fail "3. real dir (rc=$rc): $out"
# --- 4. CONTROL: nothing there is a new seat ------------------------------------------
out=$(up a-003); rc=$?
[[ $rc -eq 0 && "$out" == *"SIDECAR seat_new=1"* && -d "$D/spool/a-003" && ! -L "$D/spool/a-003" && "$out" != *WARN* ]] &&
  pass "4. CONTROL no entry is a new seat with a real dir" || fail "4. new seat (rc=$rc): $out"

# --- 5. CONTROL: the qualified compat link is kept ----------------------------------
mkdir -p "$D/spool/a-002@box-desk/inbox"; ln -s a-002@box-desk "$D/spool/a-002"
out=$(up a-002); rc=$?
[[ $rc -eq 0 && -L "$D/spool/a-002" && "$(readlink "$D/spool/a-002")" == a-002@box-desk && "$out" == *"SIDECAR seat_new=0"* && "$out" == *"ANNOUNCED a-002"* && "$out" != *WARN* ]] &&
  pass "5. CONTROL the compat link a-002 -> a-002@box-desk is kept, an existing seat" || fail "5. compat link (rc=$rc): $(ls -la "$D/spool") $out"

# --- 6. an external <ID>@<box> link is no compat link --------------------------------
mkdir -p "$T/ext/a-004@sat/inbox"; ln -s "$T/ext/a-004@sat" "$D/spool/a-004"
out=$(up a-004); rc=$?
[[ -d "$D/spool/a-004" && ! -L "$D/spool/a-004" ]] &&
  pass "6. a-004 -> $T/ext/a-004@sat is replaced by a real dir" || fail "6. a-004 is still a link or gone: $(ls -la "$D/spool") rc=$rc $out"
[[ $rc -eq 0 && "$out" == *"SIDECAR seat_new=1"* && "$out" == *"ANNOUNCED a-004"* && "$out" == *"WARN $D/spool/a-004 is a symlink to $T/ext/a-004@sat"* ]] &&
  pass "6. it is announced as a NEW seat, a WARN names the external link" || fail "6. external link (rc=$rc): $out"
[[ "$(find "$T/ext" | sort | tr '\n' ' ')" == "$T/ext $T/ext/a-004@sat $T/ext/a-004@sat/inbox " ]] &&
  pass "6. nothing is written into the external target" || fail "6. external target changed: $(find "$T/ext" | sort)"

echo "=== $([[ $fails -eq 0 ]] && echo 'all desk-up-symlink-seat.tst.sh assertions' || echo "$fails FAILED")"
[[ $fails -eq 0 ]]
