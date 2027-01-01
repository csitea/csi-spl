#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_desk_up puts a seated lane in the channel its brief names
#          (SPL-9183). The hub hands a channel post only to the channel's
#          subscribed agents. Measured on prd (read-only, origin/master
#          5933a0b5c0): a seat placed 2026-12-22 for a topic of a customer
#          channel had NO channel_subscriptions row, and 0 of the topic's 7
#          owner posts reached its desk inbox, while the 4 subscribed seats of
#          that channel got all 7; a second seat, of another channel, missed
#          12 of 12 between its own replies, 12-27..12-30. Seating was
#          do_spl_desk_up plus a second hand step, do_spl_channel_agent_add_op,
#          that was skipped for both.
#   1. RED on origin/master: a new seat whose brief says
#      `Channel: csitea #ops` is added to #ops (the operator add, stubbed,
#      logs its args), the marker holds "csitea #ops", an OK line says so
#   2. a second desk up (a reconcile tick) adds nothing: once per seat
#   3. a failed add is a WARN with the exact command, the seat rc 0, the marker
#      "failed ..."; a tick within the hour adds nothing, one after it retries
#   4. CONTROL: a brief of another tenant, a brief with no Channel: line, a
#      channel with no tenant, and no brief at all add nothing
#   5. CONTROL: an orchestrator or dispatcher seat adds nothing (its channels
#      are do_spl_dispatch_subscribe's)
#   6. CONTROL: ENV=self adds nothing
#   7. the add says skipped (rc 3: private, or pinned to other boxes): no WARN,
#      the marker "skipped ...", no retry within the hour, one after it; the
#      add is asked with brief=1. The SQL of the skip: dispatch-inbound-pg 12.
# No cloud, tmux or spool call: every seam past the seat step is stubbed.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
D="$T/desk" F="$T/fleet" ADDS="$T/adds.log"

# up <agent> [VAR=value...]: one DRY_RUN=0 do_spl_desk_up of <agent> on desk $D
up() {
  local a="$1"; shift
  env -u AGENT_ID -u SPOOL_AGENT_ID -u MCP_BOT_AGENT_ID -u TMUX_PANE -u CLE_TMUX_PANE -u SPOOL_DESK_BOX \
      PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPL_STATE_DIR="$T/state/prd" D="$D" ADDS="$ADDS" \
      SPL_ORG_APP="$(basename "$PROJ_ROOT" | sed 's/-orc$//')" SPOOL_FLEET_ROOT="$F" \
      SPOOL_ROOT="$T/spool" SPOOL_BOX_USER="$(id -un)" SPOOL_TMUX_SOCKET="$T/nosuch.sock" \
      SPOOL_BOX_ENV="$T/no-box.env" ENV=prd TENANT_ID=csitea DESK_BOX=box-desk DESK_AGENT="$a" \
      DESK_NOTIFY_CMD=off DESK_WAIT_SECS=0 DRY_RUN=0 ADD_RC=0 "$@" bash -c '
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
    spl_desk_sidecar() { SPL_DESK_PID=1; }
    spl_desk_wait_roster() { return 0; }
    spl_desk_show_pane() { :; }
    spl_desk_od_ids() { echo "c-001 c-002 c-003"; }
    spl_desk_channel_add() { echo "add|$*" >>"$ADDS"; return "$ADD_RC"; }
    do_spl_desk_up' 2>&1
}
brief() {  # <agent> <Channel: line or empty>
  mkdir -p "$F/$1/lifetime"
  printf '# Seat brief\n\nTask: dispatch-x\n%s\nTopic: 00000000\n' "$2" >"$F/$1/lifetime/brief.md"
}
adds() { cat "$ADDS" 2>/dev/null; }
M="$D/spool/c-950/.channel-seat"

# --- 1. a new seat joins the channel of its brief ----------------------------------
brief c-950 'Channel: csitea #ops'
out=$(up c-950); rc=$?
[[ $rc -eq 0 && "$(adds)" == "add|csitea ops box-desk c-950" ]] &&
  pass "1. a new seat whose brief says csitea #ops is added to #ops on its box" || fail "1. no add (rc=$rc): adds=[$(adds)] $out"
[[ "$(cat "$M" 2>/dev/null)" == "csitea #ops" && "$out" == *"OK c-950 is in #ops of csitea on box-desk"* ]] &&
  pass "1. the marker holds csitea #ops and an OK line says so" || fail "1. marker/OK: [$(cat "$M" 2>/dev/null)] $out"

# --- 2. a reconcile tick adds nothing more -------------------------------------------
: >"$ADDS"
out=$(up c-950); rc=$?
[[ $rc -eq 0 && -z "$(adds)" ]] && pass "2. a second desk up adds nothing (once per seat)" || fail "2. re-add (rc=$rc): $(adds)"

# --- 3. a failed add: WARN + command, retried hourly ----------------------------------
rm -f "$M"; : >"$ADDS"
out=$(up c-950 ADD_RC=1); rc=$?
[[ $rc -eq 0 && "$(adds)" == "add|csitea ops box-desk c-950" && "$(cat "$M")" == "failed csitea #ops" ]] &&
  pass "3. a failed add leaves the seat rc 0 and the marker 'failed csitea #ops'" || fail "3. failed add (rc=$rc): [$(cat "$M" 2>/dev/null)] $out"
[[ "$out" == *"WARN c-950 is seated, but not in #ops of csitea"*"ENV=prd TENANT_ID=csitea CHANNEL=ops AGENTS=c-950 AGENT_BOX=box-desk DRY_RUN=0 ./run -a do_spl_channel_agent_add_op"* ]] &&
  pass "3. the WARN carries the exact add command" || fail "3. WARN: $out"
: >"$ADDS"
out=$(up c-950); rc=$?
[[ $rc -eq 0 && -z "$(adds)" ]] && pass "3. a tick within the hour does not retry" || fail "3. early retry: $(adds)"
touch -d '-2 hours' "$M"
out=$(up c-950); rc=$?
[[ $rc -eq 0 && "$(adds)" == "add|csitea ops box-desk c-950" && "$(cat "$M")" == "csitea #ops" ]] &&
  pass "3. a tick after the hour retries, and the marker turns to csitea #ops" || fail "3. retry (rc=$rc): [$(cat "$M")] $(adds)"

# --- 4. CONTROLS: nothing to join ------------------------------------------------------
: >"$ADDS"
brief c-951 'Channel: t1 #spool-hub-ops'; up c-951 >/dev/null
brief c-952 ''; up c-952 >/dev/null
brief c-953 'Channel: refactoring'; up c-953 >/dev/null
up c-954 >/dev/null
[[ -z "$(adds)" && ! -e "$D/spool/c-951/.channel-seat" ]] &&
  pass "4. CONTROL another tenant's channel, no Channel: line, no tenant, no brief: no add" || fail "4. controls: $(adds)"

# --- 5. CONTROL: an OD seat ------------------------------------------------------------
brief c-002 'Channel: csitea #ops'
out=$(up c-002); rc=$?
[[ $rc -eq 0 && -z "$(adds)" ]] && pass "5. CONTROL a dispatcher seat adds nothing" || fail "5. OD add: $(adds)"

# --- 6. CONTROL: ENV=self --------------------------------------------------------------
brief c-955 'Channel: csitea #ops'
out=$(env PROJ_PATH="$PROJ_ROOT" SPOOL_FLEET_ROOT="$F" ADDS="$ADDS" D="$D" ENV=self bash -c '
  do_log() { echo "$*"; }
  source "$PROJ_PATH/src/bash/run/spl-desk-up.func.sh"
  spl_desk_od_ids() { echo c-001; }
  spl_desk_channel_add() { echo "add|$*" >>"$ADDS"; }
  spl_desk_up_channel "$D" csitea box-desk c-955' 2>&1); rc=$?
[[ $rc -eq 0 && -z "$(adds)" ]] && pass "6. CONTROL ENV=self adds nothing" || fail "6. self add (rc=$rc): $(adds) $out"

# --- 7. a skip is a decision: marker "skipped", hourly retry, no WARN ------------------
brief c-956 'Channel: csitea #ops'; M7="$D/spool/c-956/.channel-seat"; : >"$ADDS"
out=$(up c-956 ADD_RC=3); rc=$?
[[ $rc -eq 0 && "$(adds)" == "add|csitea ops box-desk c-956" && "$(cat "$M7")" == "skipped csitea #ops" && "$out" != *WARN* ]] &&
  pass "7. a skipped add: seat rc 0, marker 'skipped csitea #ops', no WARN" || fail "7. skip (rc=$rc): [$(cat "$M7" 2>/dev/null)] $out"
: >"$ADDS"; up c-956 ADD_RC=3 >/dev/null; [[ -z "$(adds)" ]] && pass "7. no retry of a skip within the hour" || fail "7. early: $(adds)"
touch -d '-2 hours' "$M7"; up c-956 >/dev/null
[[ "$(adds)" == "add|csitea ops box-desk c-956" && "$(cat "$M7")" == "csitea #ops" ]] &&
  pass "7. after the hour the retry joins a channel opened since" || fail "7. retry: [$(cat "$M7")] $(adds)"
grep -q '_spl_channel_agent_add_op_run "$1" "$2" "$3" "$4" 0 1 1 )' "$PROJ_ROOT/src/bash/run/spl-desk-up.func.sh" &&
  pass "7. spl_desk_channel_add asks the add with system=1 brief=1" || fail "7. spl_desk_channel_add does not pass brief=1"

echo "=== $([[ $fails -eq 0 ]] && echo 'all desk-up-channel-seat.tst.sh assertions' || echo "$fails FAILED")"
[[ $fails -eq 0 ]]
