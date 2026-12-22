#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: a watchdog instance's start is never lost to a peer's lock probe
#          (SPL-8936, spec 093 section 6.6, spec 102 10.4.2). A peer tests a
#          lock with `flock -n <lock> true`, which holds a FREE lock for an
#          instant (spl_wd_upd_quorum every tick, do_spl_wd_peers, the
#          starter's own check). A loop that met such a probe at its start
#          exited "already runs"; an acting peer restarted it, a dry one
#          (WD_INST_DRY=1) only logged "would restart", so it stayed dead
#          until the crontab starter (wd-self-update case 8, n=5 of 2 runs).
#          The instant is widened here to a fixture: a process that holds
#          run.<inst>.lock while the loop or the starter reaches it.
#   1. a probe holds run.2.lock as the started loop takes it: the loop waits
#      for it (WD_LOCK_WAIT), holds the lock under a new pid and ticks
#   2. the probe dies mid-hold (killed): the waiting loop takes the lock
#   3. the starter's own check meets a probe (lock held, no live pid): it
#      waits for the probe and starts the instance (it said "runs" before)
#   4. control: a live instance (its pid alive, the lock held) -> the starter
#      says "runs" at once, no wait, nothing started; a second loop of the
#      same instance waits only WD_LOCK_WAIT, then exits "already runs"
#   5. failure paths: no flock on PATH and a lock dir the starter cannot
#      write -> FATAL, exit 1 (both said "another starter holds", exit 0)
#   6. a peer's judge holds run.<inst>.start.lock (spl_wd_peer_check, every
#      tick) as the starter reaches it: the starter waits WD_LOCK_WAIT and
#      starts the instance (SPL-8983: it said "another starter holds" and a
#      dry judge never starts it: wd-self-update case 8 red 3 of 11 on one
#      box); control: a starter that holds it for good -> after WD_LOCK_WAIT
#      "another starter holds", nothing started
# Nothing real is touched: the state dir, the locks and ./run are this
# test's own (a stub ./run that sources this tree's watchdog).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
for b in jq setsid flock; do command -v "$b" >/dev/null || { echo "FAIL: $b is required"; exit 1; }; done
S="$T/spool"; D="$S/dispatch"; W="$D/wd"
mkdir -p "$T/bin" "$T/sit" "$W"
printf 'SPOOL_AGENT_USER=%s\nSPOOL_BOX_USER=%s\nSPOOL_BOX_TAG=box1\nSPOOL_DESK_BOX=box1\n' "$(id -un)" "$(id -un)" > "$S/box.env"
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/bin/ps"
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/bin/tmux"
printf '#!/usr/bin/env bash\necho "send $*" >> "%s/sent"\n' "$T" > "$T/bin/send"
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/sit/s1.sh"
# ./run as spl_lease_detach starts it. PROBE_HOLD=<s>: before the loop takes
# its lock, a "peer probe" holds run.<inst>.lock for <s> s (its pid in
# $T/probe.pid); the loop starts only once the probe holds it.
cat > "$T/bin/run" <<'EOF'
#!/usr/bin/env bash
do_log() { echo "$*"; }
do_require_bin() { command -v "$1" >/dev/null; }
export WD_PEERS=0
if [ -n "${PROBE_HOLD:-}" ] && [ -n "${WD_INST:-}" ]; then
  lk="$SPOOL_ROOT/dispatch/wd/run.$WD_INST.lock"
  setsid flock "$lk" sleep "$PROBE_HOLD" </dev/null >/dev/null 2>&1 &
  echo "$!" > "$T/probe.pid"
  while flock -n "$lk" true; do sleep 0.05; done   # fixture: until the probe holds it
fi
source "$PROJ_PATH/src/bash/run/spl-watchdog.func.sh"
"$2"
EOF
chmod +x "$T/bin/"* "$T/sit/"*
export T
WAIT_S=60
wd_env=(PROJ_PATH="$PROJ_ROOT" APP_PATH="$PROJ_ROOT" SPOOL_ROOT="$S" SPOOL_BOX_ENV="$S/box.env" LEASE_PROC_ROOT="$T/proc"
  WD_PS_CMD="$T/bin/ps" ROTATE_TMUX="$T/bin/tmux" WD_SEND="$T/bin/send" WD_TAKEOVER_CMD=true WD_SITUATIONS="$T/sit"
  LEASE_TRANSCRIPT_CMD=true WD_RUN="$T/bin/run" ROTATE_BOX=box1 SPL_ORG_APP=csi-spl WD_INST_START_WAIT="$WAIT_S"
  WD_TICK=2 WD_SELF_UPDATE=0)
# starter [VAR=v...]: the crontab starter, as the cron line runs it (dry loops)
# (ST_TO=<s>: its time cap, default 120)
starter() {
  timeout "${ST_TO:-120}" env "${wd_env[@]}" WD_INST_DRY=1 "$@" bash -c '
    do_log() { echo "$*"; }
    source "$PROJ_PATH/src/bash/run/spl-wd-inst-start.func.sh"
    do_spl_wd_inst_start' 2>&1
}
held() { [[ -f "$1" ]] && ! flock -n "$1" true; }
pidof_inst() { cat "$W/run.$1.pid" 2>/dev/null || true; }
probe_pid() { cat "$T/probe.pid" 2>/dev/null || true; }
# live <inst>: a live pid in run.<inst>.pid that is not the probe, and the
# lock held. Probed only once that pid is live (the loop writes it after it
# took the lock), so this test adds no probe of a free lock of its own.
live() {
  local p; p="$(pidof_inst "$1")"
  [[ -n "$p" && "$p" != "$(probe_pid)" ]] && kill -0 "$p" 2>/dev/null && held "$W/run.$1.lock"
}
# settled <inst>: the start is decided: live, or the loop said "already runs"
settled() { live "$1" || grep -q 'already runs' "$W/run.$1.out" 2>/dev/null; }
tick_seq() { local n; n="$(jq -r '.tick_seq // 0' "$W/heartbeat.$1.json" 2>/dev/null)"; echo "${n:-0}"; }
sandbox_pids() { grep -lzxF -- "SPOOL_ROOT=$S" /proc/[0-9]*/environ 2>/dev/null | cut -d/ -f3; }
kill_round() {
  local p; p="$(sandbox_pids)"
  [[ -n "$(probe_pid)" ]] && kill -KILL -- "-$(probe_pid)" 2>/dev/null
  # shellcheck disable=SC2086 # one pid per word
  [[ -n "${p// /}" ]] && kill -KILL $p 2>/dev/null
  [[ -z "$(sandbox_pids)" ]] && ! held "$W/run.2.lock"
}
reset_box() { wait_event "$WAIT_S" kill_round; rm -rf "$W" "$T/probe.pid"; mkdir -p "$W"; }
trap 'wait_event 10 kill_round; rm -rf "$T"' EXIT

# ---- 1. a probe holds the lock as the loop starts --------------------------------
reset_box
out="$(starter WD_INSTANCES=2 PROBE_HOLD=1)"
wait_event "$WAIT_S" settled 2
if live 2; then
  pass "1 a probe held run.2.lock at the loop's start: the loop waited and holds it (pid $(pidof_inst 2))"
else
  fail "1 start lost to the probe: instance 2 is dead: $(tail -n 3 "$W/run.2.out" 2>/dev/null) / $out"
fi
b="$(tick_seq 2)"
wait_event "$WAIT_S" eval '(( $(tick_seq 2) >= b + 1 ))' && pass "1 the dry loop ticks (tick_seq $b -> $(tick_seq 2))" || fail "1 no tick: $(tick_seq 2)"

# ---- 2. the probe dies while the loop waits ------------------------------------------
reset_box
# the starter waits for the new pid, so it runs beside the kill
starter WD_INSTANCES=2 PROBE_HOLD=600 WD_LOCK_WAIT="$WAIT_S" > "$T/out.2" &
sp=$!
wait_event "$WAIT_S" eval '[[ -n "$(probe_pid)" ]]'
# the probe dies only once the loop waits on its lock (a `flock -w <n> 7` of
# this sandbox); a loop that never waits (flock -w 0) has exited by then
lock_waiter() {
  local f c
  for f in $(sandbox_pids); do
    c="$({ tr '\0' ' ' < "/proc/$f/cmdline"; } 2>/dev/null)"
    [[ "$c" =~ ^flock\ -w\ [1-9][0-9]*\ 7\ $ ]] && return 0
  done
  return 1
}
wait_event 20 eval 'lock_waiter || grep -q "already runs" "$W/run.2.out" 2>/dev/null'
# its process group: the probe's sleep child holds the lock fd too
kill -KILL -- "-$(probe_pid)" 2>/dev/null
wait_event "$WAIT_S" settled 2
wait "$sp"; out="$(cat "$T/out.2")"
live 2 && pass "2 the probe died mid-hold: the waiting loop took the lock" ||
  fail "2 probe died: instance 2 dead: $(tail -n 3 "$W/run.2.out" 2>/dev/null) / $out"

# ---- 3. the starter's own check meets a probe ----------------------------------------
reset_box
: > "$W/run.2.lock"
setsid flock "$W/run.2.lock" sleep 1 </dev/null >/dev/null 2>&1 &
echo "$!" > "$T/probe.pid"
wait_event "$WAIT_S" held "$W/run.2.lock"
out="$(starter WD_INSTANCES=2)"
wait_event "$WAIT_S" settled 2
[[ "$out" == *"instance 2 started from"* ]] && live 2 &&
  pass "3 a probe held the lock at the starter's check (no live pid): it waited and started instance 2" ||
  fail "3 starter vs probe: $out"

# ---- 4. control: a live instance -----------------------------------------------------
p2="$(pidof_inst 2)"
out="$(ST_TO=15 starter WD_INSTANCES=2 WD_LOCK_WAIT=30)"
[[ "$out" == *"instance 2 runs (pid $p2)"* && "$out" != *"started from"* && "$(pidof_inst 2)" == "$p2" ]] &&
  pass "4 control: instance 2 alive (pid $p2) -> the starter says it runs at once (no WD_LOCK_WAIT=30 wait), starts nothing" ||
  fail "4 live: $out"
out="$(timeout 20 env "${wd_env[@]}" WD_INST=2 WD_LOCK_WAIT=1 DRY_RUN=1 "$T/bin/run" -a do_spl_watchdog 2>&1)"; rc=$?
[[ "$rc" == 0 && "$out" == *"instance 2 already runs"* && "$(pidof_inst 2)" == "$p2" ]] &&
  pass "4 a second loop of a live instance waits WD_LOCK_WAIT=1 and exits 'already runs'" || fail "4 duplicate: rc $rc $out"
out="$(timeout 20 env "${wd_env[@]}" WD_INST=2 WD_LOCK_WAIT=x DRY_RUN=1 "$T/bin/run" -a do_spl_watchdog 2>&1)"; rc=$?
[[ "$rc" != 0 && "$out" == *"WD_LOCK_WAIT must be a whole number"* ]] &&
  pass "4 WD_LOCK_WAIT=x: FATAL, the loop does not start" || fail "4 bad WD_LOCK_WAIT: rc $rc $out"

# ---- 5. failure paths ---------------------------------------------------------------
reset_box
# PATH without flock: every other command of PATH, linked
mkdir -p "$T/nofl"
IFS=: read -ra dirs <<<"$PATH"
for d in "${dirs[@]}"; do
  for f in "$d"/*; do
    n="${f##*/}"
    [[ "$n" == flock || -e "$T/nofl/$n" || ! -x "$f" ]] || ln -s "$f" "$T/nofl/$n"
  done
done
out="$(starter WD_INSTANCES=2 PATH="$T/nofl")"; rc=$?
[[ "$rc" != 0 && "$out" == *"flock is required"* && ! -f "$W/run.2.pid" ]] &&
  pass "5 no flock on PATH: FATAL, exit $rc, nothing started" || fail "5 no flock: rc $rc $out"
ro="$T/ro"; mkdir -p "$ro"; chmod 555 "$ro"
if [[ -w "$ro" ]]; then
  pass "5 skip: this user can write a 555 dir (root), the unwritable-dir case proves nothing here"
else
  out="$(starter WD_INSTANCES=2 WD_STATE_DIR="$ro")"; rc=$?
  [[ "$rc" != 0 && "$out" == *"cannot open $ro/run.2.start.lock"* ]] &&
    pass "5 lock dir unwritable: FATAL, exit $rc (not 'another starter holds')" || fail "5 ro dir: rc $rc $out"
fi
chmod 755 "$ro"

# ---- 6. a peer's judge holds the start lock -------------------------------------------
reset_box
: > "$W/run.2.start.lock"
setsid flock "$W/run.2.start.lock" sleep 1 </dev/null >/dev/null 2>&1 &
echo "$!" > "$T/probe.pid"
wait_event "$WAIT_S" held "$W/run.2.start.lock"
out="$(starter WD_INSTANCES=2)"
wait_event "$WAIT_S" settled 2
[[ "$out" == *"instance 2 started from"* ]] && live 2 &&
  pass "6 a judge held run.2.start.lock at the starter's start: it waited and started instance 2" ||
  fail "6 starter vs judge: $out"
reset_box
: > "$W/run.2.start.lock"
setsid flock "$W/run.2.start.lock" sleep 600 </dev/null >/dev/null 2>&1 &
echo "$!" > "$T/probe.pid"
wait_event "$WAIT_S" held "$W/run.2.start.lock"
out="$(ST_TO=15 starter WD_INSTANCES=2 WD_LOCK_WAIT=1)"; rc=$?
[[ "$rc" == 0 && "$out" == *"another starter holds run.2.start.lock"* && ! -f "$W/run.2.pid" ]] &&
  pass "6 control: another starter holds it past WD_LOCK_WAIT=1 -> 'another starter holds', nothing started" ||
  fail "6 control: rc $rc $out"
kill -KILL -- "-$(probe_pid)" 2>/dev/null

echo "wd-start-race: $fails failure(s)"
[[ $fails -eq 0 ]]
