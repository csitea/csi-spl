#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the box beat and the fence of spec 102 10.2 (T017), in a sandbox:
#          spl_wd_fence (the tick's one call) and spl_wd_takeover's gate.
#          The hub is a stub that answers the beat with an ack, or is silent
#          (rc 124 at once, as the timeout returns; two ticks really hang past
#          WD_BEAT_TIMEOUT, SPL-10288); the wip push, kill, spool-send.sh
#          and the restart are stubs that log. The clock is the NOW of each
#          tick, 30 s apart.
#   1. hub answering: 11 ticks over 5 min -> never fenced, nothing TERMed
#   2. a 1 min gap (silent ticks 90 s after the last ack) -> not fenced
#   3. hub silent for 2 min -> fenced: <wd>/fenced, every lane's wip pushed
#      and then TERMed, the seat untouched, ONE note to the orchestrator; a
#      takeover is refused and the restart is never started; the next tick
#      sends no second note and TERMs nothing again
#   4. the hub answers again -> unfenced, the takeover runs (the control of
#      the gate); WD_BEAT=0 (no hub) -> never fenced however old the ack
#   5. DRY_RUN=1 fences but pushes, TERMs and sends nothing
#   6. an m- lane is TERMed only through its vibe: a row that points at a
#      node (spl_wd_agents' fallback) gets its wip push and NO kill, logged
#      "no agent process to TERM"; a row on the vibe pid is TERMed; a c-
#      lane on a bare node (no agent CLI below it) is not TERMed either
#      (fences of 2026-10-11, m-834/m-874; sat 2026-10-15, c-973)
#   7. the TERM reaches the agent CLI: a row on a wrapper with the CLI as its
#      child TERMs the CLI (real processes, real kill); a CLI that ignores
#      TERM is logged "still alive after TERM" (PC box 2026-10-16: 7 of 8
#      TERMed agents ran on); a kill refused (EPERM: the agent runs as
#      another user) goes through the owner hop
#   8. a wip push that failed while fenced is retried once at UNFENCED, for
#      that lane only; a lane whose push succeeded is not pushed again
#   9. SPL-2257: a box back from a 7 min suspend (its tick saw the gap and
#      wrote resume) is not fenced for WD_FENCE_RESUME_GRACE (180 s) while it
#      re-beats: the hub acks within the grace -> never fenced, one "RESUME
#      detected" line; the hub still silent after the grace -> fenced as
#      today; a box that did not sleep is fenced as in 3 (no regression).
#      RED control: WD_FENCE_RESUME_GRACE=0 (the code before) fences on the
#      first tick after the wake (the PC box 2026-10-16 20:01:16Z, 11 lanes TERMed)
#  10. SPL-2529: no beat ack, yet the hub answers its liveness probe (sat
#      2026-10-18 07:00-07:11Z: a planned prd DB apply; /version 200, every
#      beat timed out) -> HELD, not fenced: <wd>/held, nothing pushed, TERMed
#      or sent, a takeover refused ("held:"), one HELD line; the next ack
#      lifts it (UNHELD, the takeover runs). The probe failing as well (the
#      network is gone) fences and TERMs as in 3. RED control: with the probe
#      off (the code before) the same silence fences and TERMs both lanes
#  11. SPL-2599: three instances share one WD_DIR (sat 2026-10-18 07:11Z:
#      UNFENCED instance 3 and 2, then 11 lanes fenced again, every wip
#      retry run twice). Instance A acks and unfences while instance B is
#      mid fence pass: B fences no lane after A's UNFENCED; B whose fence
#      was due before A's ack does not fence the box; two instances
#      unfencing at once retry a failed wip push once and log one UNFENCED.
#      RED control: SPL_WD_FENCE_NOLOCK=1 (the code before) shows each race
#  12. SPL-3197: every beat appends one line to <wd>/beat.log (BEAT <inst>
#      tick= sent= ack= ms=): a hub that acks after 2 s -> 2 ticks, 2 lines
#      with ack= a time and ms >= 2000; a silent hub -> ack=none and the
#      BEAT no ack line in wd.log as before; the file keeps its last
#      WD_BEAT_LOG_MAX lines; a tick past WD_TICK appends its step times
#      (TICK ... <step>=<ms>), a tick inside WD_TICK appends none
#  13. SPL-3669: a lane that stopped before the fence and holds an ACCEPTED
#      is marked done at UNFENCED (lifetime/done, "skipped, done"): S3 no
#      longer hits it, so it is never restarted; a lane busy at the fence is
#      still hit; a retired lane is done. RED control: origin/master's
#      spl_wd_unfence marks nothing and S3 hits the done lane too
#  14. SPL-3774: the FENCED note is not lost when it cannot be sent (one box
#      2026-10-26 02:58-06:51Z: no uplink, the orchestrator on another box,
#      the hub relay down; 8 lanes TERMed and no note anywhere). The send
#      fails at the fence -> logged, the body kept in
#      <wd>/fence.notice.pending; at UNFENCED ONE note to the orchestrator
#      with the duration, the lanes TERMed, the last dial error class
#      (<LEASE_DIR>/dial.log) and the held text, and the file is removed.
#      A send that fails at UNFENCED too keeps the file. A send that worked
#      at the fence -> no second note at UNFENCED. RED control: the code
#      before sends nothing at UNFENCED (the commit body has the run)
#  15. SPL-4359: UNFENCED writes <wd>/fence.restart.<id> ("<fence epoch>
#      <unfence epoch>") for each lane the fence TERMed that is not done, the
#      marker that keeps its S3 restart out of task_restart_max and the
#      hourly limit. Controls: the seat and a done lane get none; nothing
#      while still fenced; a DRY_RUN=1 pass writes none (R7 c-773 W1).
#      RED control: origin/master writes no marker
#  16. SPL-4628: one box 2026-11-01 had a 56033 s beat gap and a day later
#      no line of it was left (wd.log rotates, beat.log keeps ~5.5 h). A
#      tick after a planted old last.tick (spl_wd_resume, the tick's gap
#      check) over WD_GAP_KEEP_S (600 s) appends ONE line to <wd>/gap.log
#      (GAP <inst> from= to= s= boot=), naming no cause; a 540 s gap gets
#      RESUME and no line; the file keeps its last WD_GAP_LOG_MAX lines.
#      RED control: origin/master writes no gap.log (the commit body has the run)
#  17. SPL-5326: a standing seat spawned as a lane id is not TERMed (one box
#      2026-11-11 05:04Z: 5 topic seats TERMed, then restarted by S3). Its
#      brief opens "# Seat brief:", or it carries lifetime/standing, or a
#      restart seed nests over its seat brief: no wip push, no TERM, not in
#      the FENCED note. Control: a "# Lane brief:" lane and a lane with no
#      brief are pushed and TERMed as in 3. SPL-5577: the one rule of the lane
#      rotation and the GC (spl_seat_standing): a lane brief that says "You
#      are a STANDING seat" is not TERMed either (red on origin/master 163f10dc8)
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
RUN_DIR="$PROJ_ROOT/src/bash/run"
T0=1800000000   # 2027-01-15T08:00:00Z
mkdir -p "$T/bin"
export T

# ---- stubs -------------------------------------------------------------------
# the hub: "$T/hub" says ok (an ack), slow (an ack after 2 s), hang (no answer:
# the real timeout kills it) or silent: rc 124 and no output at once, what
# that timeout returns, so a silent tick costs no WD_BEAT_TIMEOUT wait (SPL-10288).
# "$T/hub.calls" keeps start/end of every call; a killed call has no end.
cat > "$T/bin/hub" <<'STUB'
#!/usr/bin/env bash
echo "beat $*" >> "$T/beats"; echo "start $$" >> "$T/hub.calls"
[ "$(cat "$T/hub")" != slow ] || { sleep 2; echo ok > "$T/hub"; }
case "$(cat "$T/hub")" in
  ok) echo '{"ok":true,"box":"box1","beat_at":"2027-01-15T08:00:00Z","box_down_min":2}' ;;
  hang) sleep 5 ;;
  *) echo "end $$" >> "$T/hub.calls"; exit 124 ;;
esac
echo "end $$" >> "$T/hub.calls"
STUB
printf '#!/usr/bin/env bash\necho "wip $ID" >> "$T/acts"\n' > "$T/bin/wip"
printf '#!/usr/bin/env bash\necho "kill $*" >> "$T/acts"\n' > "$T/bin/kill"
# spool-send.sh: "$T/sendfail" present -> rc 12, not delivered (the hub relay is down)
printf '#!/usr/bin/env bash\n[ -e "$T/sendfail" ] && { echo "fail $*" >> "$T/sendfails"; exit 12; }\necho "send $*" >> "$T/sent"\n' > "$T/bin/send"
printf '#!/usr/bin/env bash\necho "restart $ID $CAUSE" >> "$T/restarts"\n' > "$T/bin/restart"
# the hub's liveness probe: "$T/probe" says up (the hub answers) or down
printf '#!/usr/bin/env bash\necho probe >> "$T/probes"\n[ "$(cat "$T/probe" 2>/dev/null)" = up ]\n' > "$T/bin/probe"
chmod +x "$T/bin/"*

# one seat (c-001) and two lanes, as spl_wd_agents lists them: id pid pane
mkdir -p "$T/tick"
printf 'c-001\t101\t%%1\nc-050\t150\t%%2\nc-051\t151\t%%3\n' > "$T/tick/agents"
printf '101 1 500 claude\n150 1 500 claude\n151 1 500 claude\n' > "$T/tick/ps"

# wd FN ARGS: one call in a fresh shell over the sandbox state (files only,
# as three instances share it)
wd() {
  ( set +u
    do_log() { echo "$*"; }
    # shellcheck source=../run/spl-watchdog.func.sh
    source "$RUN_DIR/spl-watchdog.func.sh"
    export SPOOL_ROOT="$T/spool" WD_DIR="$T/wd" WD_LOG="$T/wd.log" WD_SEND="$T/bin/send" WD_FROM=c-001 WD_BOX=box1
    export WD_BEAT_CMD="$T/bin/hub" WD_BEAT_TIMEOUT="${WD_BEAT_TIMEOUT:-1}" WD_WIP_CMD="$T/bin/wip" WD_KILL_CMD="$T/bin/kill"
    export WD_FENCE_TERM_WAIT="${WD_FENCE_TERM_WAIT:-0}" WD_HUB_PROBE_CMD="${WD_HUB_PROBE_CMD-$T/bin/probe}"
    export WD_TAKEOVER_CMD="$T/bin/restart" RESTART_MAX_PER_HOUR=3 WD_TICK_SEQ=1
    "$@" )
}
reset() { rm -rf "$T/wd" "$T/spool" "$T/acts" "$T/sent" "$T/sendfail" "$T/sendfails" "$T/restarts" "$T/beats" "$T/probes" "$T/wd.log"; mkdir -p "$T/wd" "$T/spool"; echo down > "$T/probe"; }
# ticks FROM TO MODE: one fence call per 30 s from T0+FROM to T0+TO with the hub in MODE
ticks() {
  local s; echo "$3" > "$T/hub"
  for (( s = $1; s <= $2; s += 30 )); do DRY_RUN="${DRY:-0}" wd spl_wd_fence $(( T0 + s )) "$T/tick"; done
}
n() { if [[ -f "$T/$1" ]]; then grep -c -- "$2" "$T/$1"; else echo 0; fi; }

# ---- 1. the hub answering: never fenced --------------------------------------
reset
ticks 0 300 ok
[[ ! -e "$T/wd/fenced" && "$(n acts .)" == 0 && "$(n beats 'put --pid')" == 11 ]] &&
  pass "1. hub answering: 11 beats in 5 min, never fenced, nothing TERMed" ||
  fail "1. hub answering: fenced=$([[ -e "$T/wd/fenced" ]] && echo yes || echo no) acts=$(n acts .) beats=$(n beats 'put --pid')"
[[ "$(cat "$T/wd/beat.ack")" == $(( T0 + 300 )) && "$(cat "$T/wd/beat.down_min")" == 2 ]] &&
  pass "1. the ack and the hub's box_down_min are kept" || fail "1. beat.ack=$(cat "$T/wd/beat.ack") down_min=$(cat "$T/wd/beat.down_min" 2>/dev/null)"

# ---- 2. a 1 min gap: not fenced ----------------------------------------------
ticks 330 390 silent
ticks 420 420 ok
[[ ! -e "$T/wd/fenced" && "$(n acts .)" == 0 && "$(n sent .)" == 0 ]] &&
  pass "2. a 90 s gap with no ack -> not fenced" || fail "2. a gap fenced the box: $(cat "$T/acts" "$T/sent" 2>/dev/null)"
grep -q "BEAT: no ack" "$T/wd.log" && pass "2. the missed acks are logged" || fail "2. no BEAT line in wd.log"

# ---- 3. the hub silent for 2 min: fenced --------------------------------------
reset
ticks 0 0 ok
ticks 30 90 silent
[[ ! -e "$T/wd/fenced" ]] && pass "3. 90 s without an ack: not yet fenced" || fail "3. fenced before box_down_min"
ticks 120 120 hang
[[ -e "$T/wd/fenced" ]] && pass "3. 120 s without an ack, the last beat hung: fenced" || fail "3. not fenced after box_down_min"
grep -qx "kill -TERM 150" "$T/acts" && grep -qx "kill -TERM 151" "$T/acts" &&
  pass "3. both lanes TERMed" || fail "3. lanes not TERMed: $(cat "$T/acts" 2>/dev/null)"
for l in 50 51; do
  w="$(grep -nx "wip c-0$l" "$T/acts" | cut -d: -f1)"; k="$(grep -nx "kill -TERM 1$l" "$T/acts" | cut -d: -f1)"
  [[ -n "$w" && -n "$k" ]] && (( w < k )) && pass "3. c-0$l: wip push before TERM" || fail "3. c-0$l: wip line '$w', kill line '$k'"
done
[[ "$(n acts c-001)" == 0 && "$(n acts ' 101')" == 0 ]] && pass "3. the seat is untouched" || fail "3. the seat was touched: $(cat "$T/acts")"
[[ "$(n sent 'FENCED')" == 1 ]] && grep -q -- "--to orchestrator --kind note" "$T/sent" &&
  pass "3. ONE note to the orchestrator" || fail "3. notes: $(cat "$T/sent" 2>/dev/null)"
out="$(LEASE_NOW=$(( T0 + 130 )) wd spl_wd_takeover c-050 S3 "dead")"; rc=$?
[[ "$rc" != 0 && "$out" == fenced:* && ! -s "$T/restarts" ]] &&
  pass "3. a fenced box starts nothing: takeover refused ($out)" || fail "3. takeover while fenced: rc=$rc out=$out restarts=$(cat "$T/restarts" 2>/dev/null)"
ticks 150 150 silent
[[ "$(n sent 'FENCED')" == 1 && "$(n acts 'kill')" == 2 && "$(n acts 'wip')" == 2 ]] &&
  pass "3. the next fenced tick: no second note, nothing TERMed twice" || fail "3. repeated: sent=$(n sent FENCED) kills=$(n acts kill) wips=$(n acts wip)"

# ---- 4. the hub back: unfenced; no hub: never fenced ---------------------------
ticks 180 180 ok
[[ ! -e "$T/wd/fenced" ]] && grep -q UNFENCED "$T/wd.log" && pass "4. the next ack lifts the fence" || fail "4. still fenced after an ack"
out="$(LEASE_NOW=$(( T0 + 190 )) wd spl_wd_takeover c-050 S3 "dead")"
wait_event 5 test -s "$T/restarts"   # the restart starts detached
grep -q "restart c-050 S3" "$T/restarts" 2>/dev/null && pass "4. control: unfenced, the takeover runs" || fail "4. control: no takeover after the fence lifted ($out)"
reset
echo $(( T0 - 3600 )) > "$T/wd/beat.ack"
echo silent > "$T/hub"
WD_BEAT=0 DRY_RUN=0 wd spl_wd_fence "$T0" "$T/tick"
[[ ! -e "$T/wd/fenced" && "$(n acts .)" == 0 && "$(n beats .)" == 0 ]] &&
  pass "4. WD_BEAT=0 (no hub): no beat, never fenced" || fail "4. WD_BEAT=0 fenced or beat"

# ---- 5. a dry run fences and acts on nothing -----------------------------------
reset
ticks 0 0 ok
DRY=1 ticks 30 120 silent
[[ -e "$T/wd/fenced" && "$(n acts .)" == 0 && "$(n sent .)" == 0 ]] && grep -q "FENCE-DRY c-050" "$T/wd.log" &&
  pass "5. DRY_RUN=1: fenced, nothing pushed, TERMed or sent" || fail "5. dry run acted: $(cat "$T/acts" "$T/sent" 2>/dev/null)"

# ---- 6. an m- lane: TERM its vibe, never a node ---------------------------------
reset
mkdir -p "$T/tick6"
printf 'm-060\t160\t%%4\nm-061\t161\t%%5\nc-062\t162\t%%6\n' > "$T/tick6/agents"
printf '160 1 500 node\n161 1 500 vibe\n162 1 500 node\n' > "$T/tick6/ps"
echo ok > "$T/hub"; DRY_RUN=0 wd spl_wd_fence "$T0" "$T/tick6"
echo silent > "$T/hub"; DRY_RUN=0 wd spl_wd_fence $(( T0 + 120 )) "$T/tick6"
[[ "$(n acts 'kill -TERM 160')" == 0 ]] && grep -qx "wip m-060" "$T/acts" &&
  pass "6. m- lane on a node pid: wip pushed, NO kill" || fail "6. m-060 node pid: $(cat "$T/acts" 2>/dev/null)"
grep -q "FENCE m-060: .*no agent process to TERM" "$T/wd.log" &&
  pass "6. m- lane with no vibe: logged 'no agent process to TERM'" || fail "6. no skip line for m-060: $(grep m-060 "$T/wd.log")"
grep -qx "kill -TERM 161" "$T/acts" && pass "6. m- lane on its vibe pid: TERMed" || fail "6. m-061 vibe not TERMed: $(cat "$T/acts" 2>/dev/null)"
[[ "$(n acts 'kill -TERM 162')" == 0 ]] && grep -qx "wip c-062" "$T/acts" &&
  pass "6. c- lane on a bare node pid: wip pushed, NO kill" || fail "6. c-062 node pid: $(cat "$T/acts" 2>/dev/null)"

# ---- 7. the TERM reaches the agent CLI (real processes) ------------------------
# fence7 TICKDIR: an acked tick, then a fenced one over the real ps and kill
fence7_tick() { unset WD_KILL_CMD; spl_wd_ps > "$2/ps"; spl_wd_fence "$1" "$2"; }
fence7() {
  echo ok > "$T/hub"; DRY_RUN=0 wd fence7_tick "$T0" "$1"
  echo silent > "$T/hub"; DRY_RUN=0 wd fence7_tick $(( T0 + 120 )) "$1"
}
reset
mkdir -p "$T/tick7" "$T/cli"
# The CLI is a copy of bash, not of sleep: on ubuntu-26.04 sleep is a
# multi-call coreutils that dispatches on argv[0] and exits at once as
# "claude" (SPL-3297). It blocks on a read of a fifo, so it has no child.
cp "$(command -v bash)" "$T/cli/claude"; mkfifo "$T/cli/claude.fifo"
bash -c '"$1" -c "exec 3<>\"\$1\"; read -r -t 300 -u 3 _" _ "$2"; :' _ "$T/cli/claude" "$T/cli/claude.fifo" 2>/dev/null & wrap=$!
cli_up() { cli="$(ps -o pid= --ppid "$wrap" | tr -d ' ')"; [[ -n "$cli" ]]; }
wait_event 5 cli_up
printf 'c-070\t%s\t%%7\n' "$wrap" > "$T/tick7/agents"
WD_FENCE_TERM_WAIT=3 fence7 "$T/tick7"
if ps -o pid= -p "$cli" >/dev/null; then
  fail "7. wrapper row: the CLI $cli under wrapper $wrap still runs after the fence ($(grep 'FENCE c-070' "$T/wd.log"))"
else pass "7. wrapper row: the CLI under it is TERMed"; fi
grep -q "FENCE c-070: wip push rc=0, TERM pid $cli\$" "$T/wd.log" &&
  pass "7. the log names the CLI pid" || fail "7. log: $(grep 'FENCE c-070' "$T/wd.log")"
kill -KILL "$wrap" "$cli" 2>/dev/null; wait "$wrap" 2>/dev/null
reset
printf '#!/bin/bash\ntrap "" TERM\nwhile :; do sleep 0.2; done\n' > "$T/cli/agy"; chmod +x "$T/cli/agy"
"$T/cli/agy" & ign=$!
is_agy() { [[ "$(ps -o comm= -p "$ign")" == agy ]]; }
wait_event 5 is_agy
printf 'a-071\t%s\t%%8\n' "$ign" > "$T/tick7/agents"
WD_FENCE_TERM_WAIT=1 fence7 "$T/tick7"
grep -q "FENCE a-071: pid $ign still alive after TERM" "$T/wd.log" &&
  pass "7. a CLI that ignores TERM: logged 'still alive after TERM'" || fail "7. no still-alive line: $(grep 'a-071' "$T/wd.log")"
kill -KILL "$ign" 2>/dev/null; wait "$ign" 2>/dev/null
printf '#!/usr/bin/env bash\necho "hop $*" >> "$T/acts"\n' > "$T/bin/hop"; chmod +x "$T/bin/hop"
# kill refuses as for another user's pid; the hop is a stub that logs
fence7_eperm() {
  unset WD_KILL_CMD; kill() { return 1; }
  # shellcheck source=../features/spawn-agents/lib/proc-owner.inc.sh
  source "$PROJ_ROOT/src/bash/features/spawn-agents/lib/proc-owner.inc.sh"
  SPOOL_OWNER_HOP=force SPOOL_OWNER_HOP_CMD="$T/bin/hop" spl_wd_fence_kill 4711
}
reset; wd fence7_eperm
grep -qx "hop test kill -TERM 4711" "$T/acts" &&
  pass "7. a refused kill (EPERM) goes through the owner hop" || fail "7. no owner hop: $(cat "$T/acts" 2>/dev/null)"

# ---- 8. a failed wip push is retried once at UNFENCED --------------------------
reset
printf '#!/usr/bin/env bash\necho "wip $ID" >> "$T/acts"\n[ "$ID" != c-050 ] || [ -e "$T/net" ]\n' > "$T/bin/wipnet"
chmod +x "$T/bin/wipnet"; rm -f "$T/net"
fence8_tick() { WD_WIP_CMD="$T/bin/wipnet"; spl_wd_fence "$@"; }
ticks8() { local s; echo "$3" > "$T/hub"; for (( s = $1; s <= $2; s += 30 )); do DRY_RUN=0 wd fence8_tick $(( T0 + s )) "$T/tick"; done; }
ticks8 0 0 ok
ticks8 30 120 silent
[[ "$(n acts 'wip c-050')" == 1 && "$(n acts 'wip c-051')" == 1 ]] && grep -q "FENCE c-050: wip push rc=1" "$T/wd.log" &&
  pass "8. fenced: c-050's wip push failed, c-051's passed" || fail "8. fenced pushes: $(cat "$T/acts" 2>/dev/null)"
touch "$T/net"
ticks8 150 150 ok
[[ "$(n acts 'wip c-050')" == 2 ]] && grep -q "UNFENCED c-050: wip push retried, rc=0" "$T/wd.log" &&
  pass "8. UNFENCED: c-050's failed push retried once, rc logged" || fail "8. no retry for c-050: $(cat "$T/acts" 2>/dev/null) | $(grep UNFENCED "$T/wd.log")"
[[ "$(n acts 'wip c-051')" == 1 ]] && pass "8. UNFENCED: c-051 (pushed) is not pushed again" || fail "8. c-051 pushed $(n acts 'wip c-051') times"
ticks8 180 180 ok
[[ "$(n acts 'wip c-050')" == 2 ]] && ! ls "$T/wd"/fence.wipfail.* >/dev/null 2>&1 &&
  pass "8. the retry runs once: no state left, no second retry" || fail "8. after: wips=$(n acts 'wip c-050') files=$(cd "$T/wd" && echo fence.wipfail.*)"

# ---- 9. a resume from a suspend: re-beat first, fence only after the grace ------
# sleep9 GRACE: the last ack at T0, the box asleep T0+30..T0+450, its first
# tick awake at T0+454 writes resume (as spl_wd_tick does on a tick gap)
sleep9() {
  reset; ticks 0 0 ok
  echo $(( T0 + 454 )) > "$T/wd/resume"; echo 424 > "$T/wd/resume.gap"
  export WD_FENCE_RESUME_GRACE="$1"
}
sleep9 180
ticks 454 574 silent
[[ ! -e "$T/wd/fenced" && "$(n acts .)" == 0 && "$(n sent .)" == 0 ]] &&
  pass "9. woke 424 s after the last ack, hub silent 120 s of the 180 s grace: not fenced" ||
  fail "9. fenced inside the resume grace: $(cat "$T/acts" "$T/sent" 2>/dev/null)"
[[ "$(n wd.log 'RESUME detected (slept 424s), fence held for 180s')" == 1 ]] &&
  pass "9. one 'RESUME detected (slept 424s), fence held for 180s' line" || fail "9. resume lines: $(grep RESUME "$T/wd.log")"
ticks 604 604 ok
ticks 634 664 ok
[[ ! -e "$T/wd/fenced" && "$(n acts .)" == 0 ]] && pass "9. the hub acks inside the grace: never fenced, nothing TERMed" ||
  fail "9. acked inside the grace yet fenced: $(cat "$T/acts" 2>/dev/null)"
sleep9 180
ticks 454 634 silent
[[ -e "$T/wd/fenced" ]] && grep -qx "kill -TERM 150" "$T/acts" &&
  pass "9. the hub still silent after the grace: fenced as today" || fail "9. not fenced after the grace: $(cat "$T/acts" 2>/dev/null)"
sleep9 0
ticks 454 454 silent
[[ -e "$T/wd/fenced" ]] && grep -qx "kill -TERM 150" "$T/acts" &&
  pass "9. RED control: grace 0 (the code before) fences the first tick after the wake" ||
  fail "9. RED control: grace 0 did not fence at the wake: $(cat "$T/acts" 2>/dev/null)"
sleep9 180; rm -f "$T/wd/resume"
ticks 30 120 silent
[[ -e "$T/wd/fenced" ]] && pass "9. no resume: hub silent 120 s -> fenced as in 3" || fail "9. no resume yet not fenced"
unset WD_FENCE_RESUME_GRACE

# ---- 10. the hub answers, its beat does not: held, never fenced --------------
reset
ticks 0 0 ok
echo up > "$T/probe"
ticks 30 150 silent
[[ ! -e "$T/wd/fenced" && -e "$T/wd/held" && "$(n acts .)" == 0 && "$(n sent .)" == 0 ]] &&
  pass "10. no ack for 150 s, the hub's probe answers: held, not fenced; nothing pushed, TERMed or sent" ||
  fail "10. fenced=$([[ -e "$T/wd/fenced" ]] && echo yes || echo no) held=$([[ -e "$T/wd/held" ]] && echo yes || echo no) acts=$(tr '\n' ' ' < "$T/acts" 2>/dev/null) sent=$(n sent .)"
[[ "$(n wd.log 'HELD: no beat ack')" == 1 ]] && pass "10. one HELD line over two held ticks" || fail "10. HELD lines: $(grep HELD "$T/wd.log" 2>/dev/null)"
[[ "$(n probes probe)" == 2 ]] && pass "10. the probe runs only once the fence is due (2 of 5 ticks)" || fail "10. probes: $(n probes probe)"
out="$(LEASE_NOW=$(( T0 + 160 )) wd spl_wd_takeover c-050 S3 "dead")"; rc=$?
[[ "$rc" != 0 && "$out" == held:* && ! -s "$T/restarts" ]] &&
  pass "10. a held box starts nothing: takeover refused ($out)" || fail "10. takeover while held: rc=$rc out=$out restarts=$(cat "$T/restarts" 2>/dev/null)"
ticks 180 180 ok
[[ ! -e "$T/wd/held" && "$(n wd.log 'UNHELD')" == 1 && "$(n acts .)" == 0 ]] &&
  pass "10. the next ack lifts the hold (UNHELD), still nothing TERMed" ||
  fail "10. after the ack: held=$([[ -e "$T/wd/held" ]] && echo yes || echo no) unheld=$(n wd.log UNHELD) acts=$(n acts .)"
out="$(LEASE_NOW=$(( T0 + 190 )) wd spl_wd_takeover c-050 S3 "dead")"
wait_event 5 test -s "$T/restarts"   # the restart starts detached
grep -q "restart c-050 S3" "$T/restarts" 2>/dev/null && pass "10. control: unheld, the takeover runs" || fail "10. no takeover after the hold lifted ($out)"
reset
ticks 0 0 ok
echo up > "$T/probe"; ticks 30 120 silent
echo down > "$T/probe"; ticks 150 150 silent
[[ -e "$T/wd/fenced" && "$(n sent FENCED)" == 1 ]] && grep -qx "kill -TERM 150" "$T/acts" && grep -qx "kill -TERM 151" "$T/acts" &&
  pass "10. held, then the probe fails too (network gone): fenced, both lanes TERMed, one note" ||
  fail "10. probe down after a hold: fenced=$([[ -e "$T/wd/fenced" ]] && echo yes || echo no) acts=$(tr '\n' ' ' < "$T/acts" 2>/dev/null)"
reset
ticks 0 0 ok
echo up > "$T/probe"; WD_HUB_PROBE_CMD="" ticks 30 120 silent
[[ -e "$T/wd/fenced" ]] && grep -qx "kill -TERM 150" "$T/acts" &&
  pass "10. RED control: probe off (the code before) fences and TERMs on the same silence" ||
  fail "10. RED control: probe off did not fence: $(cat "$T/acts" 2>/dev/null)"

# ---- 11. instances race at UNFENCED (one WD_DIR, SPL-2599) ---------------------
# midpass11: instance B (2) starts a fenced tick; between the seat and its
# first lane instance A (3) gets an ack and unfences (A's whole tick)
midpass11() {
  spl_wd_fence_is_seat() {
    [[ "$1" == c-001 ]] && return 0
    if [[ ! -e "$T/a11.done" ]]; then
      touch "$T/a11.done"; echo ok > "$T/hub"
      WD_INST=3 spl_wd_fence $(( T0 + 181 )) "$T/tick"
    fi
    return 1
  }
  WD_INST=2 spl_wd_fence "$@"
}
# race11 NOLOCK: the box fenced (both lanes pushed and TERMed), then midpass11;
# prints: kills, FENCE lines after A's UNFENCED, box state
race11() {
  reset; rm -f "$T/a11.done"
  ticks 0 0 ok; ticks 30 120 silent
  echo silent > "$T/hub"; SPL_WD_FENCE_NOLOCK="$1" DRY_RUN=0 wd midpass11 $(( T0 + 180 )) "$T/tick"
  echo "$(n acts kill) $(awk '/UNFENCED instance 3/ {u = 1; next} u && / FENCE c-05/' "$T/wd.log" | wc -l) $([[ -e "$T/wd/fenced" ]] && echo fenced || echo free)"
}
r="$(race11 "")"
[[ "$r" == "2 0 free" ]] && pass "11. B mid fence pass while A unfences: B fences no lane after UNFENCED (kills 2, box free)" ||
  fail "11. B fenced after A's UNFENCED: kills, FENCE lines after UNFENCED, state = $r"
r="$(race11 1)"
[[ "$r" != "2 0 free" ]] && pass "11. RED control: no fence lock (the code before) re-fences after UNFENCED ($r)" ||
  fail "11. RED control: no fence lock did not re-fence ($r)"
# stale11: instance B's fence is due, then instance A acks before B fences
stale11() {
  spl_wd_hub_reachable() { echo ok > "$T/hub"; WD_INST=3 spl_wd_fence $(( T0 + 121 )) "$T/tick"; return 1; }
  WD_INST=2 spl_wd_fence "$@"
}
stale_run() {
  reset; ticks 0 0 ok; ticks 30 90 silent
  echo silent > "$T/hub"; SPL_WD_FENCE_NOLOCK="$1" DRY_RUN=0 wd stale11 $(( T0 + 120 )) "$T/tick"
  echo "$(n acts kill) $(n sent FENCED) $([[ -e "$T/wd/fenced" ]] && echo fenced || echo free)"
}
r="$(stale_run "")"
[[ "$r" == "0 0 free" ]] && pass "11. B's fence due before A's ack: B fences nothing, sends no note" ||
  fail "11. stale due fenced: kills, notes, state = $r"
r="$(stale_run 1)"
[[ "$r" != "0 0 free" ]] && pass "11. RED control: no fence lock fences on the stale due ($r)" ||
  fail "11. RED control: no fence lock did not fence on the stale due ($r)"
# retry_run NOLOCK: c-050's fence wip push failed; two instances unfence at
# once: instance 3 starts once instance 2 is inside its retry push (the stub
# marks $T/wip.in.<pid>), so 2 has taken the fence state and not yet lifted it.
# Locked, the retry push is slow (1 s). NOLOCK (the RED control), the push
# holds until both instances are inside it (a barrier, 50 s cap, under
# WD_FENCE_WIP_TIMEOUT's 60): the overlap is certain, never a 0.3 s race lost
# on a loaded runner (CI run 49326868398 read 2 1 1 0). Prints: c-050 pushes,
# retry lines, UNFENCED lines, UNHELD lines
retry_run() {
  local i
  reset; rm -f "$T/net" "$T"/wip.in.*
  if [[ "$1" == 1 ]]; then
    printf '#!/usr/bin/env bash\n: > "$T/wip.in.$$"\nfor (( n = 500; n > 0; n-- )); do m=("$T"/wip.in.*); (( ${#m[@]} >= 2 )) && break; sleep 0.1; done\necho "wip $ID" >> "$T/acts"\n' > "$T/bin/wipslow"
  else
    printf '#!/usr/bin/env bash\n: > "$T/wip.in.$$"\nsleep 1\necho "wip $ID" >> "$T/acts"\n' > "$T/bin/wipslow"
  fi
  chmod +x "$T/bin/wipslow"
  ticks8 0 0 ok; ticks8 30 120 silent
  echo ok > "$T/hub"
  for i in 2 3; do
    # instance 3 once instance 2 is in its retry push: its beat's tmp file is named by $$, shared here
    ( fence11_tick() { WD_WIP_CMD="$T/bin/wipslow"; WD_INST=$i spl_wd_fence "$@"; }
      (( i == 3 )) && wait_event 50 compgen -G "$T/wip.in.*" > /dev/null
      SPL_WD_FENCE_NOLOCK="$1" DRY_RUN=0 wd fence11_tick $(( T0 + 150 )) "$T/tick" ) &
  done
  wait
  echo "$(n acts 'wip c-050') $(n wd.log 'UNFENCED c-050') $(n wd.log 'UNFENCED instance') $(n wd.log UNHELD)"
}
r="$(retry_run "")"
[[ "$r" == "2 1 1 0" ]] && pass "11. two instances unfence at once: c-050's wip retried once, one UNFENCED line, no UNHELD" ||
  fail "11. concurrent unfence: c-050 pushes, retry lines, UNFENCED lines, UNHELD lines = $r"
r="$(retry_run 1)"
[[ "$r" != "2 1 1 0" ]] && pass "11. RED control: no fence lock retries once per instance ($r)" ||
  fail "11. RED control: no fence lock retried once ($r)"

# ---- 12. every beat leaves a line in beat.log (SPL-3197) ------------------------
# beat_ok12: the BEAT lines with an ack time and ms >= 2000
beat_ok12() { awk '/^BEAT / {delete v; for (i = 2; i <= NF; i++) {split($i, a, "="); v[a[1]] = a[2]} if (v["ack"] ~ /^20/ && v["ms"] >= 2000) n++} END {print n + 0}' "$T/wd/beat.log" 2>/dev/null || echo 0; }
reset
for s in 0 30; do echo slow > "$T/hub"; WD_BEAT_TIMEOUT=5 DRY_RUN=0 wd spl_wd_fence $(( T0 + s )) "$T/tick"; done
[[ "$(n wd/beat.log '^BEAT ')" == 2 && "$(beat_ok12)" == 2 ]] &&
  pass "12. a hub that acks after 2 s: 2 ticks, 2 beat.log lines with ack= and ms >= 2000" ||
  fail "12. beat.log after 2 slow acks: $(cat "$T/wd/beat.log" 2>/dev/null || echo 'no file')"
grep -q "^BEAT - tick=2027-01-15T08:00:30.000Z sent=20[^ ]*Z ack=20[^ ]*Z ms=[0-9]*\$" "$T/wd/beat.log" 2>/dev/null &&
  pass "12. the line names the tick, the call start and the ack" || fail "12. line format: $(tail -1 "$T/wd/beat.log" 2>/dev/null)"
ticks 60 60 hang
grep -q " ack=none ms=[0-9]* rc=124 err=-\$" <<<"$(tail -1 "$T/wd/beat.log" 2>/dev/null)" && grep -q "BEAT: no ack" "$T/wd.log" &&
  pass "12. control: a hung hub, killed by the timeout, writes ack=none rc=124 and the BEAT no ack line" ||
  fail "12. control: silent beat: $(tail -1 "$T/wd/beat.log" 2>/dev/null) | $(grep -c 'BEAT: no ack' "$T/wd.log")"
WD_BEAT_LOG_MAX=3 ticks 90 180 ok
[[ "$(n wd/beat.log '^BEAT ')" == 3 ]] && grep -q "tick=2027-01-15T08:03:00.000Z" "$T/wd/beat.log" &&
  pass "12. beat.log keeps its last WD_BEAT_LOG_MAX lines" || fail "12. trim: $(wc -l < "$T/wd/beat.log" 2>/dev/null) lines"
# slow12 TICK_S SLEEP: one tick of WD_TICK s whose peers step takes SLEEP s
# shellcheck disable=SC2034 # WD_TICK is read by spl_wd_tick_slow
slow12() { WD_TICK="$1"; spl_wd_tick_t0; sleep "$2"; spl_wd_step peers; spl_wd_tick_slow "$T0"; }
reset
wd slow12 30 0
[[ "$(n wd/beat.log '^TICK ')" == 0 ]] && pass "12. control: a tick inside WD_TICK writes no TICK line" || fail "12. TICK line for a fast tick"
wd slow12 1 1.2
grep -q "^TICK - tick=2027-01-15T08:00:00.000Z ms=1[0-9][0-9][0-9] peers=1[0-9][0-9][0-9]\$" "$T/wd/beat.log" 2>/dev/null &&
  pass "12. a tick past WD_TICK appends its step times" || fail "12. TICK line: $(grep TICK "$T/wd/beat.log" 2>/dev/null || echo none)"

# ---- 13. a lane done before the fence is not revived at UNFENCED (SPL-3669) -----
# c-050 stopped (heartbeat idle) 60 s before the fence and holds an ACCEPTED;
# c-051 was mid tool. Both are TERMed by the fence. At UNFENCED c-050 gets
# lifetime/done ("skipped, done"), so S3 (s3.sh) no longer hits it and the
# restart is never asked; c-051 has no marker and S3 still hits it.
# RED control: the code before (origin/master's spl_wd_unfence) writes no
# marker, and S3 hits c-050 too (the commit body has the run).
reset
iso13() { date -u -d "@$1" +%FT%TZ; }
for l in 050 051; do
  mkdir -p "$T/spool/c-$l/lifetime" "$T/spool/c-$l/archive"
  echo '{"started":"2026-01-01T00:00:00Z"}' > "$T/spool/c-$l/lifetime/session.json"
done
printf '{"state":"idle","ts":"%s"}\n' "$(iso13 $(( T0 + 60 )))" > "$T/spool/c-050/heartbeat.json"
printf '{"state":"in-tool","ts":"%s"}\n' "$(iso13 $(( T0 + 60 )))" > "$T/spool/c-051/heartbeat.json"
echo '{"v":1,"kind":"result","body":"ACCEPTED c-050: landed"}' > "$T/spool/c-050/archive/m1.json"
echo '{"v":1,"kind":"result","body":"ACCEPTED c-051: landed"}' > "$T/spool/c-051/archive/m1.json"
ticks 0 0 ok
ticks 30 120 silent
[[ "$(n acts 'kill -TERM 150')" == 1 && "$(n acts 'kill -TERM 151')" == 1 ]] &&
  pass "13. fenced: both lanes TERMed" || fail "13. fence TERMs: $(cat "$T/acts" 2>/dev/null)"
ticks 150 150 ok
grep -q "UNFENCED c-050: skipped, done (stopped $(iso13 $(( T0 + 60 ))), before the fence at $(iso13 $(( T0 + 120 ))), and ACCEPTED)" "$T/wd.log" &&
  [[ -e "$T/spool/c-050/lifetime/done" ]] &&
  pass "13. UNFENCED: c-050 (stopped before the fence, ACCEPTED) skipped, lifetime/done written" ||
  fail "13. c-050 not skipped: $(grep UNFENCED "$T/wd.log")"
[[ ! -e "$T/spool/c-051/lifetime/done" ]] && ! grep -q "UNFENCED c-051: skipped" "$T/wd.log" &&
  pass "13. UNFENCED: c-051 (busy at the fence) is not marked done" || fail "13. c-051 marked done"
# s313 ID: s3.sh over the lane's lifetime, its pane a bare bash (as after the TERM)
s313() {
  local c="$T/ctx13.$1"; rm -rf "$c"; mkdir -p "$c"
  wd spl_wd_lifetime "$1" "$c"; echo '$' > "$c/pane"; echo bash > "$c/tree"; echo bash > "$c/fg"
  WD_CTX="$c" bash "$PROJ_ROOT/src/bash/features/watchdog/situations/s3.sh" "$1" - "%$1"
}
[[ -z "$(s313 c-050)" ]] && pass "13. S3 no longer hits c-050: never restarted" || fail "13. S3 still hits c-050: $(s313 c-050)"
grep -q '^HIT S3 ' <<<"$(s313 c-051)" && pass "13. control: S3 still hits c-051 (restarted as before)" || fail "13. control: no S3 hit for c-051"
printf 'c-099\tx\n' > "$T/spool/registry.retired.tsv"
[[ "$(SPOOL_ROOT="$T/spool" wd spl_wd_unfence_done c-099 "$T0")" == retired:* ]] &&
  [[ -z "$(SPOOL_ROOT="$T/spool" wd spl_wd_unfence_done c-051 $(( T0 + 120 )))" ]] &&
  pass "13. a retired lane is done; a busy one is not" || fail "13. spl_wd_unfence_done: $(wd spl_wd_unfence_done c-099 "$T0")"

# ---- 14. the FENCED note survives a dead uplink (SPL-3774) ----------------------
reset
export LEASE_DIR="$T/lease14"; rm -rf "$LEASE_DIR"; mkdir -p "$LEASE_DIR"
iso14() { date -u -d "@$1" +%FT%TZ; }
{ echo "$(iso14 $(( T0 - 600 ))) ms=9 rc=1 try=1 tenant=t1 --fleet main --role orch :: dial tcp 192.0.2.1:443: connect: connection refused"
  echo "$(iso14 $(( T0 + 150 ))) ms=9 rc=1 try=1 tenant=t1 --fleet main --role orch :: dial: lookup hub.example.net on [::1]:53: read udp [::1]:4711->[::1]:53: read: connection refused"
  echo "$(iso14 $(( T0 + 160 ))) ms=9 rc=0 try=1 tenant=t1 --fleet main --role dispatch :: ok"; } > "$LEASE_DIR/dial.log"
ticks 0 0 ok
touch "$T/sendfail"
ticks 30 120 silent
[[ -e "$T/wd/fenced" && "$(n sent .)" == 0 && "$(n sendfails FENCED)" == 1 ]] && grep -q "FENCED (spec 102" "$T/wd/fence.notice.pending" 2>/dev/null &&
  pass "14. the FENCED send fails: the body is kept in fence.notice.pending" || fail "14. pending: $(cat "$T/wd/fence.notice.pending" 2>&1) sendfails=$(n sendfails FENCED)"
grep -q "FENCED: the note to the orchestrator was not delivered (spool-send rc=12)" "$T/wd.log" &&
  pass "14. the failed send is logged" || fail "14. no failure line: $(grep FENCED "$T/wd.log")"
ticks 150 150 silent
[[ "$(n sendfails FENCED)" == 1 ]] && pass "14. the next fenced tick sends nothing again" || fail "14. sendfails=$(n sendfails FENCED)"
rm -f "$T/sendfail"
ticks 180 180 ok
[[ "$(n sent .)" == 1 ]] && grep -q -- "--to orchestrator --kind note --task wd-fence-box1 --body UNFENCED (spec 102 10.2): box box1 was fenced 60 s, $(iso14 $(( T0 + 120 ))) to $(iso14 $(( T0 + 180 )))" "$T/sent" &&
  pass "14. UNFENCED: ONE note to the orchestrator with the fence duration" || fail "14. unfence note: $(cat "$T/sent" 2>/dev/null)"
grep -q "lanes TERMed: c-050 c-051;" "$T/sent" 2>/dev/null && pass "14. the note names the lanes TERMed" || fail "14. lanes: $(cat "$T/sent" 2>/dev/null)"
grep -q "last dial error: no-resolver (dial: lookup hub.example.net on \[::1\]:53" "$T/sent" 2>/dev/null &&
  pass "14. the note names the last dial error class since the fence (no-resolver, not the older tcp)" || fail "14. class: $(cat "$T/sent" 2>/dev/null)"
grep -q "The FENCED note was not delivered then: $(iso14 $(( T0 + 120 ))) FENCED (spec 102 10.2): box box1" "$T/sent" 2>/dev/null && [[ ! -e "$T/wd/fence.notice.pending" ]] &&
  pass "14. the note carries the held text; fence.notice.pending is removed" || fail "14. held text: $(cat "$T/sent" 2>/dev/null) pending=$(ls "$T/wd")"
# a send that fails at UNFENCED as well keeps the file
reset; mkdir -p "$LEASE_DIR"; : > "$LEASE_DIR/dial.log"
ticks 0 0 ok; touch "$T/sendfail"; ticks 30 120 silent; ticks 150 150 ok
[[ -s "$T/wd/fence.notice.pending" && "$(n sendfails UNFENCED)" == 1 ]] && grep -q "UNFENCED: the held FENCED note was not delivered either (spool-send rc=12)" "$T/wd.log" &&
  grep -q "last dial error: none logged" "$T/sendfails" &&
  pass "14. the UNFENCED send fails too: logged, fence.notice.pending kept" || fail "14. unfence fail: $(ls "$T/wd") $(grep UNFENCED "$T/wd.log")"
# control: the FENCED send works -> no second note at UNFENCED
reset; mkdir -p "$LEASE_DIR"
ticks 0 0 ok; ticks 30 120 silent; ticks 150 150 ok
[[ "$(n sent .)" == 1 && "$(n sent FENCED)" == 1 && "$(n sent UNFENCED)" == 0 && ! -e "$T/wd/fence.notice.pending" ]] &&
  pass "14. control: the FENCED note was delivered -> no second note at UNFENCED" || fail "14. control: $(cat "$T/sent" 2>/dev/null)"
unset LEASE_DIR

# ---- 15. UNFENCED marks each lane it TERMed for an uncounted restart (SPL-4359) ----
# one box 2026-10-30 (n=2 seats): the S3 restarts after UNFENCED counted toward
# task_restart_max and held c-423 out. UNFENCED writes fence.restart.<id>
# ("<fence epoch> <unfence epoch>") for each lane the fence TERMed and that is
# not done; do_spl_agent_restart reads it (agent-restart.tst.sh case 22). The
# seat (never TERMed) and a done lane get none. RED control: origin/master
# writes no marker
reset
mkdir -p "$T/spool/c-050/lifetime" "$T/spool/c-050/archive"
printf '{"state":"idle","ts":"%s"}\n' "$(date -u -d "@$(( T0 + 60 ))" +%FT%TZ)" > "$T/spool/c-050/heartbeat.json"
echo '{"v":1,"kind":"result","body":"ACCEPTED c-050: landed"}' > "$T/spool/c-050/archive/m1.json"
ticks 0 0 ok
ticks 30 120 silent
ticks 150 150 ok
[[ "$(cat "$T/wd/fence.restart.c-051" 2>/dev/null)" == "$(( T0 + 120 )) $(( T0 + 150 ))" ]] &&
  pass "15. UNFENCED: the TERMed lane c-051 gets fence.restart.c-051 (fence and unfence epochs)" ||
  fail "15. marker: $(cat "$T/wd/fence.restart.c-051" 2>&1)"
[[ ! -e "$T/wd/fence.restart.c-001" && ! -e "$T/wd/fence.restart.c-050" ]] &&
  pass "15. control: the seat and the done lane c-050 get no marker" || fail "15. extra markers: $(echo "$T"/wd/fence.restart.*)"
reset; ticks 0 0 ok; ticks 30 120 silent
if compgen -G "$T/wd/fence.restart.*" >/dev/null; then fail "15. marker before UNFENCED"; else pass "15. control: no marker while still fenced"; fi
reset; DRY=1 ticks 0 0 ok; DRY=1 ticks 30 120 silent; DRY=1 ticks 150 150 ok
if compgen -G "$T/wd/fence.restart.*" >/dev/null; then fail "15. DRY_RUN=1 wrote a marker: $(echo "$T"/wd/fence.restart.*)"
else pass "15. control: a DRY_RUN=1 pass that sees the fence lift writes no marker"; fi

# ---- 16. a tick gap over 10 min leaves one kept line (SPL-4628) ----------------
# gap16 LAST NOW [INST]: last.tick planted at LAST, the tick at NOW sees the gap
gap16() {
  local sfx="${3:+.$3}"
  echo "$1" > "$T/wd/last.tick$sfx"
  WD_TICK=30 WD_INST="${3:-}" WD_SFX="$sfx" WD_BOOT_ID_FILE="$T/boot_id" \
    wd spl_wd_resume "$2" "$(cat "$T/wd/last.tick$sfx")"
}
reset; echo 0f8e2a1c-boot > "$T/boot_id"
gap16 $(( T0 - 56033 )) "$T0" 2
[[ "$(n wd/gap.log .)" == 1 ]] &&
  grep -qx "GAP 2 from=2027-01-14T16:26:07.000Z to=2027-01-15T08:00:00.000Z s=56033 boot=0f8e2a1c-boot: no tick ran" "$T/wd/gap.log" &&
  pass "16. a planted tick 56033 s old: one GAP line in gap.log (instance, from, to, s, boot)" ||
  fail "16. gap.log: $(cat "$T/wd/gap.log" 2>&1)"
[[ "$(n wd.log 'RESUME instance 2 tick gap 56033s')" == 1 && "$(cat "$T/wd/resume.2.gap")" == 56033 ]] &&
  pass "16. the RESUME line and resume.gap as before" || fail "16. resume: $(cat "$T/wd.log" 2>&1)"
! grep -qiE 'suspend|freeze|sleep' "$T/wd/gap.log" &&
  pass "16. the line names no cause" || fail "16. a cause in: $(cat "$T/wd/gap.log")"
reset
gap16 $(( T0 - 540 )) "$T0"
[[ ! -e "$T/wd/gap.log" && "$(n wd.log 'RESUME tick gap 540s')" == 1 ]] &&
  pass "16. control: a 540 s gap gets RESUME and no kept line" || fail "16. 540 s: $(cat "$T/wd/gap.log" 2>&1)"
gap16 $(( T0 - 30 )) "$T0"
[[ ! -e "$T/wd/gap.log" && "$(n wd.log RESUME)" == 1 ]] &&
  pass "16. control: a 30 s tick: no RESUME, no line" || fail "16. 30 s: $(cat "$T/wd.log" 2>&1)"
reset
for g in 601 700 800; do WD_GAP_LOG_MAX=2 gap16 $(( T0 - g )) "$T0"; done
[[ "$(n wd/gap.log .)" == 2 && "$(head -n 1 "$T/wd/gap.log")" == *" s=700 "* ]] &&
  pass "16. 3 gaps with WD_GAP_LOG_MAX=2: the last 2 kept" || fail "16. trim: $(cat "$T/wd/gap.log" 2>&1)"

# ---- 17. a standing seat spawned as a lane id is never TERMed (SPL-5326) -------
reset
printf 'c-001\t101\t%%1\nc-050\t150\t%%2\nc-051\t151\t%%3\nc-507\t157\t%%4\nc-545\t145\t%%5\nc-981\t198\t%%6\nc-614\t164\t%%7\n' > "$T/tick/agents"
printf '101 1 500 claude\n150 1 500 claude\n151 1 500 claude\n157 1 500 claude\n145 1 500 claude\n198 1 500 claude\n164 1 500 claude\n' > "$T/tick/ps"
mkdir -p "$T/spool/c-050/lifetime" "$T/spool/c-507/lifetime" "$T/spool/c-545/lifetime" "$T/spool/c-981/lifetime" "$T/spool/c-614/lifetime"
printf '# Lane brief: the #dev reviewer\n\nYou are a STANDING seat: review each post.\n' > "$T/spool/c-614/lifetime/brief.md"
printf '# Lane brief: bug - the fence TERMs standing seats\n\nWork.\n' > "$T/spool/c-050/lifetime/brief.md"
printf '# Seat brief: acme #ops topic 0123abcd - answer the posts in this one topic (standing seat, claude, runs ON box1)\n\nWork.\n' > "$T/spool/c-507/lifetime/brief.md"
: > "$T/spool/c-545/lifetime/standing"
printf '# Brief: you are c-981@box1, restarted by the watchdog (rebirth)\n\n## A. Your brief (x)\n\n# Seat brief: acme #ops topic 4567cdef (standing seat)\n\n## B. The handoff\n\n# Lane brief: quoted\n' > "$T/spool/c-981/lifetime/brief.md"
ticks 0 0 ok
ticks 30 120 silent
[[ -e "$T/wd/fenced" ]] && grep -qx "kill -TERM 150" "$T/acts" && grep -qx "kill -TERM 151" "$T/acts" && grep -qx "wip c-050" "$T/acts" &&
  pass "17. control: a '# Lane brief:' lane and a lane with no brief are pushed and TERMed" || fail "17. lanes: $(cat "$T/acts" 2>/dev/null)"
[[ "$(n acts 'c-507\| 157$')" == 0 ]] && pass "17. a '# Seat brief:' lane id is not pushed or TERMed" || fail "17. seat brief touched: $(cat "$T/acts")"
[[ "$(n acts 'c-545\| 145$')" == 0 ]] && pass "17. lifetime/standing: not pushed or TERMed" || fail "17. standing touched: $(cat "$T/acts")"
[[ "$(n acts 'c-981\| 198$')" == 0 ]] && pass "17. a restart seed nested over a seat brief: not TERMed" || fail "17. nested seed touched: $(cat "$T/acts")"
[[ "$(n acts 'c-614\| 164$')" == 0 ]] && pass "17. a 'You are a STANDING seat' lane brief: not pushed or TERMed (SPL-5577)" || fail "17. standing brief touched: $(cat "$T/acts")"
printf 'c-001\t101\t%%1\nc-050\t150\t%%2\nc-051\t151\t%%3\n' > "$T/tick/agents"
printf '101 1 500 claude\n150 1 500 claude\n151 1 500 claude\n' > "$T/tick/ps"

# ---- 18. a lane the fence TERMed is judged after UNFENCED, window or not (SPL-6638) ----
# One box's fence, 2026-11-07: 19 TERMed lanes restarted, c-939 did not: its
# window closed with the TERM, so spl_wd_agents (windows, processes, expected
# seats) never listed it again and S3 never judged it. Now the lanes with a
# fresh fence.restart.<id> (UNFENCED's marker) are listed with no pid and no
# pane, as an expected seat is. RED control: origin/master lists no c-939.
reset; mkdir -p "$T/t18"; : > "$T/t18/panes"; : > "$T/t18/ps"
echo "$(( T0 + 100 )) $(( T0 + 150 ))" > "$T/wd/fence.restart.c-939"
LEASE_NOW=$(( T0 + 200 )) wd spl_wd_agents "$T/t18" >/dev/null 2>&1
[[ "$(awk -F'\t' '$1 == "c-939"' "$T/t18/agents.raw" 2>/dev/null)" == "c-939	-	-" ]] &&
  pass "18. a fence.restart.c-939 50 s old: c-939 listed (no pid, no pane), so S3 judges it" ||
  fail "18. agents: $(cat "$T/t18/agents.raw" 2>&1)"
LEASE_NOW=$(( T0 + 150 + 3600 )) wd spl_wd_agents "$T/t18" >/dev/null 2>&1
[[ -z "$(awk -F'\t' '$1 == "c-939"' "$T/t18/agents.raw" 2>/dev/null)" ]] &&
  pass "18. control: the marker past WD_FENCE_RESTART_TTL (3600 s): not listed" || fail "18. listed past the TTL: $(cat "$T/t18/agents.raw")"
rm -f "$T/wd/fence.restart.c-939"; LEASE_NOW=$(( T0 + 200 )) wd spl_wd_agents "$T/t18" >/dev/null 2>&1
[[ -z "$(awk -F'\t' '$1 == "c-939"' "$T/t18/agents.raw" 2>/dev/null)" ]] &&
  pass "18. control: no marker, no window, no process: a lane is not listed (as before)" || fail "18. listed with no marker: $(cat "$T/t18/agents.raw")"
out="$(wd spl_wd_fence_why)"; rc=$?
[[ $rc -ne 0 && -z "$out" ]] && pass "18. spl_wd_fence_why: not fenced, rc 1, nothing" || fail "18. fence_why unfenced rc=$rc out=$out"
echo "$T0" > "$T/wd/fenced"; out="$(wd spl_wd_fence_why)"; rc=$?
[[ $rc -eq 0 && "$out" == "fenced since 2027-01-15T08:00:00Z: "* ]] && pass "18. spl_wd_fence_why: fenced, rc 0, the epoch named" || fail "18. fence_why fenced rc=$rc out=$out"
rm -f "$T/wd/fenced"; : > "$T/wd/held"
out="$(env -u WD_DIR WD_STATE_DIR="$T/wd" bash -c 'do_log() { :; }; source "$1"; spl_wd_fence_why' _ "$RUN_DIR/spl-watchdog.func.sh" 2>/dev/null)"; rc=$?
[[ $rc -eq 0 && "$out" == held:* ]] && pass "18. spl_wd_fence_why without WD_DIR reads WD_STATE_DIR: held" || fail "18. fence_why held rc=$rc out=$out"

# ---- cost: only the two hang ticks wait for the beat timeout (SPL-10288) --------
# A hub call killed by the timeout has a start and no end line; each one costs
# WD_BEAT_TIMEOUT (1 s). ~100 silent ticks that hung made this file 140 s.
killed="$(awk '$1 == "start" {s[$2]} $1 == "end" {delete s[$2]} END {print length(s)}' "$T/hub.calls" 2>/dev/null)"
[[ "$killed" == 2 ]] && pass "cost: 2 hub calls killed by the beat timeout (cases 3 and 12), the silent ones answer at once" ||
  fail "cost: ${killed:-no} hub calls killed by the beat timeout, want 2 (a silent tick hangs again?)"

if (( fails )); then echo "wd-fence: $fails FAILED"; exit 1; fi
echo "wd-fence: all passed"
