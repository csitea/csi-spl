#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9761 (spec 011, step (a) of bash-thin-glue-analysis.md section
#          6): pin what do_spl_spawn_place does today on the paths no other
#          spawn-place test checks, before it leaves Bash. Real
#          do_spl_spawn_place, the fill loop, the tick, the take, the launch
#          and what follows it; the hub, the slow holds, the box pick and the
#          launcher are stubs. Nothing here reaches a hub, tmux or crontab.
#   1. the action's own returns: rc 1 when the asks init fails; rc 0 and one
#      INFO line with no fleet hub, with nobody holding the orch role, and
#      with the role on another box and the home placer off
#   2. two placers at once: a run that finds <asks dir>/.place.lock held
#      returns 0, skipped, on the holder's and on the home placer's path; it
#      launches nothing and leaves .place.run and the queue as they were
#   3. a hub that does not answer: rc 0, one WARN, nothing launched
#   4. an empty queue: rc 0, one INFO, nothing launched, no gap slot taken
#   5. a launcher exit 0 that names no lane: the row stays claimed and is
#      written to .place.unread and .place.handed (the queue view and the
#      PRIO-01 rule read .place.unread); never launched again
#   6. a launcher exit 11 that stopped its START FAIL session: one INFO line
#      names that session (SPL-7510)
# RED control: copy this file into a copy of csi-spl-orc whose
# spl-spawn-place.func.sh carries a planted change (one per case group).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1: rc=${rc:-} sent '$(sent)' $(tail -c 900 "$T/out" 2>/dev/null)"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
command -v flock >/dev/null || { echo "FAIL: flock is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
export SPOOL_TEST=1 SPAWN_PLACE_P1_OPEN='{"discussions":0,"issues":0,"topics":[],"keys":[]}'
A="$T/asks"
reset() { rm -rf "${A:?}" "$T/spool" "$T/how"; mkdir -p "$A" "$T/spool/dispatch/cordon" "$T/briefs"; : >"$T/sent"; : >"$T/told"; echo 100 >"$T/n"; }
row() {  # ID: a queued bug row at priority 1, queued from this box, with its brief here
  echo "# Lane brief: $1" >"$T/briefs/lane-$1.md"
  jq -n -c --arg i "$1" '{ask_id: $i, state: "queued", class: "bug", priority: 1, placement: ("claude:lane-" + $i), enqueued_at: $i, writer_box: "box-a", wait_s: 3600}'
}
q() { printf '%s\n' "$@" | jq -s -c 'to_entries | map(.value + {position: (.key + 1), queue_len: length})' >"$T/q.json"; }
state() { jq -r --arg i "$1" '.[] | select(.ask_id == $i) | .state' "$T/q.json"; }
cat >"$T/pick" <<'E2'
echo "BOX box-a  load5 19  cpus 25  76%  x  band 70..85 (box)  idle 60% mem 40 GB"; echo "pick=box-a"
E2
# the launcher: runs $T/how when it exists, else prints a new lane
cat >"$T/launch" <<'E2'
echo "$SPAWN_ASK_ID" >>"$T/sent"
[[ ! -e "$T/how" ]] || . "$T/how"
n="$(cat "$T/n")"; echo $((n + 1)) >"$T/n"; echo "c-$n %1"
E2
run() {  # [env...]: one run of the placer; returns its rc; $T/sent = one ask id per launch since reset
  env SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$A" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" SPAWN_SHARE_DISPATCH=c-002@box-a RHYTHM_NOW=2026-01-15T12:00Z \
    SPAWN_PLACE_BRIEF_DIR="$T/briefs" T="$T" A="$A" ASKS_BOX=box-a LANE_BOX=box-a SPAWN_PLACE_BOXES="box-a" SPAWN_PLACE_FILL_IN_FLIGHT_PER_BOX=0 \
    SPAWN_PLACE_WINDOWS_CMD="echo 12" SPAWN_PLACE_PICK_CMD="bash $T/pick" SPAWN_PLACE_LAUNCH_CMD="bash $T/launch" "$@" bash -c '
    do_log() { printf "%s\n" "$*"; }
    source "$1/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
    source "$1/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    source "$1/src/bash/run/spl-spawn-queue.func.sh"
    source "$1/src/bash/run/spl-spawn-share.func.sh"
    source "$1/src/bash/run/spl-box-cordon.func.sh"
    source "$1/src/bash/run/spl-spawn-place.func.sh"
    spl_asks_init() { LANE_MODE="${MODE:-hub}"; return "${INIT_RC:-0}"; }; spl_asks_holder() { echo "${HOLDER-c-001@box-a}"; }
    spl_box_cordon_publish() { :; }; spl_spawn_q_send() { printf "%s|%s\n" "$3" "$5" >>"$T/told"; }
    spl_spawn_share() { return 1; }; spl_ww_state() { :; }; spl_spawn_group_feed() { :; }
    spl_spawn_q_rows() { [[ -z "${HUB_DOWN:-}" ]] || return 1; cat "$T/q.json"; }
    spl_lane_spool() { echo "{\"rows\": []}"; }
    set_q() { jq -c --arg i "$1" "map($2)" "$T/q.json" >"$T/q2" && mv "$T/q2" "$T/q.json"; }
    spl_spawn_q_op() {
      [[ "$1" != ack ]] || set_q "$2" "if .ask_id == \$i then . + {state: \"acked\", acked_by: \"$3\", quiet_s: 0} else . end"
      [[ "$1" != queue ]] || set_q "$2" "if .ask_id == \$i then .state = \"queued\" else . end"; }
    spl_asks_hub() { jq "{asks: .}" "$T/q.json"; }
    spl_spawn_placed_close() { jq -c --arg i "$1" "map(select(.ask_id != \$i))" "$T/q.json" >"$T/q2" && mv "$T/q2" "$T/q.json"; }
    spl_spawn_brief_fetch() { :; }; spl_spawn_brief_missing_warn() { :; }; spl_spawn_place_replied_close() { return 1; }; spl_spawn_place_replied() { :; }
    spl_spawn_place_acked_free() { return 1; }; spl_spawn_place_holds_send() { :; }; spl_spawn_place_stalled() { return 1; }; spl_spawn_place_supply() { :; }
    spl_spawn_place_seat_alarm() { :; }; spl_spawn_after_alarm() { :; }; spl_spawn_place_dark_alarm() { :; }; spl_spawn_place_seats() { echo "[]"; }
    for f in work_window_hold home_hold review_vendor agy_hold away_hold pin_hold agy_box_hold after_hold paused_hold; do eval "spl_spawn_place_$f() { printf %s \"\$1\"; }"; done
    spl_spawn_place_drop_archived() { return 1; }; spl_spawn_q_issue_reuse() { :; }; spl_spawn_place_epic_closed() { :; }; spl_spawn_place_origin_closed() { :; }
    spl_spawn_place_no_links() { :; }; spl_spawn_place_vendor() { echo "$1"; }; spl_spawn_place_category() { :; }; spl_spawn_place_ask_topic() { :; }
    spl_spawn_place_asker() { :; }; spl_spawn_place_review_next() { return 1; }; spl_review_notify_placed() { :; }; spl_spawn_after_launched() { :; }
    spl_box_hwload_note() { :; }; spl_spawn_place_band_sample() { :; }; spl_spawn_place_burn_hub() { :; }; spl_spawn_place_gap_sample() { return 1; }
    spl_spawn_place_seat_take() { return 1; }; spl_spawn_place_preempt_take() { return 1; }; spl_spawn_place_home_p1_send() { :; }
    do_spl_spawn_place' _ "$PROJ_ROOT" >"$T/out" 2>&1
}
sent() { paste -sd, "$T/sent" 2>/dev/null; }
said() { grep -qE -- "$1" "$T/${2:-out}"; }  # REGEX [FILE]
quiet() { [[ -z "$(sent)" && "$(state r1)" == queued && ! -e "$A/.place.last" ]]; }  # nothing launched, the row untouched

# 1. the action's own returns ------------------------------------------------------------
reset; q "$(row r1)"; run INIT_RC=1; rc=$?
(( rc == 1 )) && quiet && pass "1 the asks init fails: rc 1, nothing launched" || fail "1 init"
reset; q "$(row r1)"; run MODE=file; rc=$?
(( rc == 0 )) && quiet && said '^INFO no fleet hub here: no spawn queue to place$' && pass "1 no fleet hub: rc 0, one INFO line, nothing launched" || fail "1 no hub"
reset; q "$(row r1)"; run HOLDER=; rc=$?
(( rc == 0 )) && quiet && said '^INFO nobody holds the orch role right now: nothing placed$' && pass "1 nobody holds the orch role: rc 0, one INFO line, nothing launched" || fail "1 no holder"
reset; q "$(row r1)"; run HOLDER=c-001@box-b SPAWN_PLACE_HOME=0; rc=$?
(( rc == 0 )) && quiet && said '^INFO the orch role is held on box-b \(c-001@box-b\): its machine places$' && pass "1 the role on another box, home placer off: rc 0, nothing launched" || fail "1 home off"

# 2. two placers at once (the lock) ------------------------------------------------------------
reset; q "$(row r1)"; mkdir -p "$A/.place.run"; : >"$A/.place.run/keep"
exec 7>>"$A/.place.lock"; flock -n 7 || echo "FAIL: the test could not take the lock"
run; rc=$?
(( rc == 0 )) && quiet && said '^INFO another placer tick is running: skipped$' && [[ -e "$A/.place.run/keep" ]] &&
  pass "2 the holder's placer finds the lock held: rc 0, skipped, nothing launched, .place.run left as it was" || fail "2 holder lock"
run HOLDER=c-001@box-b LEASE_ORCH=c-009@box-a; rc=$?
(( rc == 0 )) && quiet && said '^INFO another placer tick is running: skipped$' && ! said 'here c-009@box-a places only' && [[ -e "$A/.place.run/keep" ]] &&
  pass "2 the home placer finds the lock held: rc 0, skipped before its line, nothing launched" || fail "2 home lock"
exec 7>&-
run; rc=$?
(( rc == 0 )) && [[ "$(sent)" == r1 && -z "$(state r1)" && -e "$A/.place.last" && ! -e "$A/.place.run/keep" ]] &&
  pass "2 CONTROL the lock free: the row is launched and closed, the gap slot taken, .place.run emptied" || fail "2 control"
reset; q "$(row r1)"; run HOLDER=c-001@box-b LEASE_ORCH=c-009@box-a; rc=$?
(( rc == 0 )) && said '^INFO the orch role is held on box-b \(c-001@box-b\): its machine places; here c-009@box-a places only the rows queued here whose brief is here$' &&
  [[ "$(sent)" == r1 ]] && pass "2 CONTROL the home placer, lock free: its line, and its own row is launched" || fail "2 home control"

# 3. a hub that does not answer ------------------------------------------------------------
reset; q "$(row r1)"; run HUB_DOWN=1; rc=$?
(( rc == 0 )) && quiet && said '^WARN the hub did not answer: nothing placed this tick$' && pass "3 the hub does not answer: rc 0, one WARN, nothing launched" || fail "3 hub down"

# 4. an empty queue ------------------------------------------------------------
reset; echo '[]' >"$T/q.json"; run; rc=$?
(( rc == 0 )) && [[ -z "$(sent)" && ! -e "$A/.place.last" && ! -s "$A/.place.wait" ]] &&
  said '^INFO the spawn queue is empty, or holds only asks for the holder while one is with it, or only asks the priority barrier holds$' &&
  pass "4 an empty queue: rc 0, one INFO line, nothing launched, no gap slot, no wait line" || fail "4 empty"

# 5. exit 0, no lane named ------------------------------------------------------------
reset; q "$(row r1)" "$(row r2)"; echo 'echo "started %42"; exit 0' >"$T/how"; run; rc=$?
(( rc == 0 )) && [[ "$(sent)" == r1 && "$(state r1)" == acked ]] && [[ "$(cat "$A/.place.unread")" == r1 && "$(cat "$A/.place.handed")" == r1 ]] &&
  said '^WARN ask r1: the launch of claude:lane-r1 exited 0 but printed no agent id; held, not retried, until it is recorded' &&
  said '^blocker\|.*ask r1 \(claude:lane-r1\) exited 0 with no agent id read' told &&
  pass "5 exit 0 with no id: rc 0, the row stays claimed, one line each in .place.unread and .place.handed, one blocker" || fail "5 unread"
rm -f "$T/how"; run SPAWN_PLACE_GAP_MIN=0 SPAWN_PLACE_FILL_LOAD_PER_START=0.1; rc=$?  # the claimed row counts as a start coming on box-a (SPL-9730): keep it under the band
[[ "$(sent)" == r1,r2 && "$(state r1)" == acked && "$(grep -c . "$A/.place.unread")" == 1 ]] &&
  pass "5 the next run launches the row behind it, never that one again" || fail "5 again"

# 6. exit 11 after the launcher stopped its START FAIL session ----------------------------------------
reset; q "$(row r1)"
echo "echo \"spawn-window: START FAIL c-777 %7: the session is stopped on a 'trust' dialog; nothing was answered: fix its cause; its window is stopped so ask r1 is placed once (SPL-7510)\" >&2; exit 11" >"$T/how"
run; rc=$?
(( rc == 0 )) && [[ "$(sent)" == r1 ]] && said '^INFO ask r1: the launcher stopped its START FAIL session c-777 %7 before the re-place \(SPL-7510\)$' &&
  pass "6 exit 11 with a START FAIL line: rc 0, one INFO line names the stopped session" || fail "6 start fail"
reset; q "$(row r1)"; echo 'exit 11' >"$T/how"; run
! said 'START FAIL session' && [[ "$(sent)" == r1 ]] && pass "6 CONTROL exit 11 with no such line: no line about a stopped session" || fail "6 control"

echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"; exit 1
