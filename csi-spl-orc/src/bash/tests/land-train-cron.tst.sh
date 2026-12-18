#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the land train's schedule (spec 206 F3 = SPL-7813): the box-crons
# row land-train and its script land-train-cron.sh, on a stub ./run.
#   1. the manifest row runs land-train-cron.sh every minute, on every box
#      (the action itself skips off the lease holder's box)
#   2. the script is executable and refuses an agent worktree (rc 2)
#   3. a tick runs do_spl_land_train with LAND_TRAIN_CMD=run and DRY_RUN=0
#   4. idle ticks (SKIP off the holder's box, no queued entry, a train that
#      waits) print nothing; a train's lines are logged
#   5. LAND_TRAIN_CRON=0 in the dispatch lease.conf: the action never runs
#   6. a failed action: one WARN line, rc 1
#   7. the job declares its stuck max (timeout + 600) on its cron-no-stack lock
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
M="$PROJ_ROOT/cnf/box-crons/box-crons.manifest"
CRON="$PROJ_ROOT/src/bash/scripts/land-train-cron.sh"

# --- 1. the manifest row --------------------------------------------------------------
grep -qE '^land-train +\| \* \* \* \* \* +\| src/bash/scripts/land-train-cron.sh +\| land-train/cron.log +\| *\| *desk:any *$' "$M" &&
  pass "1. manifest row land-train runs land-train-cron.sh every minute, every box, as desk:any (R14b)" || fail "1. no manifest row land-train"

# --- 2. executable, refuses a worktree ------------------------------------------------
[[ -x "$CRON" ]] && pass "2. the cron script is executable" || fail "2. $CRON not executable"
mkdir -p "$T/x-wt/c-1/csi-spl-orc/src/bash/scripts"; cp "$CRON" "$T/x-wt/c-1/csi-spl-orc/src/bash/scripts/"
bash "$T/x-wt/c-1/csi-spl-orc/src/bash/scripts/land-train-cron.sh" >"$T/cout" 2>&1; rc=$?
[[ $rc == 2 ]] && grep -q 'agent worktree' "$T/cout" && pass "2. the cron script refuses an agent worktree (rc 2)" || fail "2. worktree: rc=$rc $(cat "$T/cout")"

# a checkout with a stub ./run: it logs its call and prints $STUB_OUT, exits $STUB_RC
O="$T/orc/csi-spl-orc"; mkdir -p "$O/src/bash/scripts" "$O/lib/bash/funcs" "$T/spool/dispatch"
cp "$CRON" "$O/src/bash/scripts/"
cp "$PROJ_ROOT/lib/bash/funcs/spl-desk-cron-lock.func.sh" "$O/lib/bash/funcs/"
cat >"$O/run" <<'EOF'
#!/bin/bash
echo "LAND_TRAIN_CMD=$LAND_TRAIN_CMD DRY_RUN=$DRY_RUN $*" >>"$STUB_LOG"
printf '%b' "${STUB_OUT:-}"
exit "${STUB_RC:-0}"
EOF
chmod +x "$O/run"
export STUB_LOG="$T/calls"
tick() { SPOOL_ROOT="$T/spool" bash "$O/src/bash/scripts/land-train-cron.sh" >"$T/cout" 2>&1; }

# --- 3. a tick runs the train live ----------------------------------------------------
: >"$STUB_LOG"; tick; rc=$?
[[ $rc == 0 ]] && grep -qx 'LAND_TRAIN_CMD=run DRY_RUN=0 -a do_spl_land_train' "$STUB_LOG" &&
  pass "3. a tick runs do_spl_land_train LAND_TRAIN_CMD=run DRY_RUN=0" || fail "3. call: rc=$rc $(cat "$STUB_LOG") $(cat "$T/cout")"

# --- 4. idle ticks are quiet, a train is logged ---------------------------------------
for idle in 'SKIP LAND-TRAIN: the dispatch lease is held by c-001 on another machine: the train runs only where the holder is\n' \
  'land queue: empty\nland train: no queued entry\n' 'land train: waits, 1 entry, the oldest queued 40 s of 300 s\n' \
  'SKIP LAND-TRAIN: another train runs (x/lock)\n'; do
  STUB_OUT="$idle" tick; [[ -s "$T/cout" ]] && { fail "4. an idle tick printed: $(cat "$T/cout")"; idle_bad=1; }
done
[[ -z "${idle_bad:-}" ]] && pass "4. idle ticks print nothing"
STUB_OUT='land train: leaves with 2 of 2 queued (max 4, oldest 12 s)\n10:00:00Z PUSHED abc\n' tick
grep -q 'land train: leaves with 2 of 2' "$T/cout" && grep -q 'PUSHED abc' "$T/cout" &&
  pass "4. a train's lines are logged" || fail "4. train lines: $(cat "$T/cout")"

# --- 5. the off switch ----------------------------------------------------------------
echo LAND_TRAIN_CRON=0 >"$T/spool/dispatch/lease.conf"; : >"$STUB_LOG"; tick; rc=$?
[[ $rc == 0 && ! -s "$STUB_LOG" ]] && pass "5. LAND_TRAIN_CRON=0 in lease.conf: the action never runs" || fail "5. off: rc=$rc $(cat "$STUB_LOG")"
echo LAND_TRAIN_CRON=1 >"$T/spool/dispatch/lease.conf"; : >"$STUB_LOG"; tick
[[ -s "$STUB_LOG" ]] && pass "5. LAND_TRAIN_CRON=1: it runs" || fail "5. on: nothing ran"

# --- 6. a failed action ---------------------------------------------------------------
STUB_OUT='GAVE-UP LAND-TRAIN: cannot claim the land slot on origin\n' STUB_RC=1 tick; rc=$?
[[ $rc == 1 ]] && grep -q 'GAVE-UP LAND-TRAIN' "$T/cout" && grep -q 'WARN do_spl_land_train rc=1' "$T/cout" &&
  pass "6. a failed action: its line, one WARN, rc 1" || fail "6. failed: rc=$rc $(cat "$T/cout")"

# --- 7. the stuck max on the cron-no-stack lock ---------------------------------------
echo "pid=1 start=2 job=x" >"$T/lock"
CRON_NO_STACK_LOCK="$T/lock" LAND_TRAIN_CRON_TIMEOUT_S=100 tick
grep -qx 'pid=1 start=2 job=x max=700' "$T/lock" && pass "7. the job declares max=timeout+600 on its lock" || fail "7. lock: $(cat "$T/lock")"
LAND_TRAIN_CRON_TIMEOUT_S=abc tick; rc=$?
[[ $rc == 2 ]] && grep -q 'FATAL LAND_TRAIN_CRON_TIMEOUT_S' "$T/cout" && pass "7. a bad timeout is refused (rc 2)" || fail "7. bad timeout: rc=$rc $(cat "$T/cout")"

echo "---"
[[ $fails == 0 ]] && echo "land-train-cron: all passed" || echo "land-train-cron: $fails FAILED"
exit $((fails > 0))
