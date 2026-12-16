#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Test suite for rel-01: systemd service failure & crash detector (SPL-2210)
# Tests do_os_systemd_unit_check against stubs on PATH; live box is untouched.
#   1. Healthy system (state=running, 0 failed units) -> exits 0, no alert
#   2. Failed unit in DRY_RUN=1 (default) -> exits 1, PLAN note, no note sent, no stamp
#   3. Failed unit in DRY_RUN=0 -> exits 1, structured alert sent, crash logs, stamp created
#   4. Throttling by stamp file -> exits 1, note suppressed when within throttle duration
#   5. Alert unthrottled on timeout -> exits 1, note sent when stamp is expired
#   6. Alert unthrottled on new failure -> exits 1, note sent when new failed unit added
#   7. Explicit ignore list (cnf/systemd-unit-ignore.tsv) -> exits 0, 0 false alerts
#   8. Mixed units (some ignored, some failed) -> exits 1, alerts only on unignored unit
#   9. System recovery in DRY_RUN=0 -> exits 0, clears existing stamp file
#  10. Bullet glyph parsing in systemctl output -> parsed correctly
#  11. Invocation via csi-spl-utl ./run harness -> works end-to-end
#  12. Failed send does not write stamp file -> exits 1, logs failure, no stamp written
#  13. Sender identity respects SPOOL_AGENT_ID when provided -> exits 1, uses SPOOL_AGENT_ID
#  14. Box-local ignore file ($XDG_CONFIG_HOME/csi-spl/systemd-unit-ignore.tsv) -> exits 0, no alert
#  15. An unlisted failed unit next to a box-local one still alerts, alone
#  16. Red control: the loader without the box-local path alerts on case 14's unit
#  17. SYSTEMD_UNIT_IGNORE_FILE replaces the box-local file -> its unit alerts again
#  18. do_systemd_unit_ignore_add: dry run writes nothing; DRY_RUN=0 writes one line, 0644;
#      a second add is a no-op; the file is printed; $HOME/.config without XDG_CONFIG_HOME
#  19. do_systemd_unit_ignore_add refuses a value that is not one unit name, writes nothing
#  20. do_systemd_unit_ignore_add via ./run, then the check ignores the unit (end to end)
#  21. do_systemd_unit_ignore_add on an unwritable dir -> exit 1, ERROR, nothing written
#------------------------------------------------------------------------------
set -uo pipefail

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

TEST_DIR=$(cd "$(dirname "$0")" && pwd)
UTL_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
FUNC_SH="$UTL_ROOT/src/bash/run/systemd-unit-health.func.sh"

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

BIN_DIR="$T/bin"
STATE_DIR="$T/state"
CNF_DIR="$T/cnf"
LOG_DIR="$T/log"
mkdir -p "$BIN_DIR" "$STATE_DIR" "$CNF_DIR" "$LOG_DIR"

STAMP_FILE="$STATE_DIR/systemd-unit-alert.stamp"
IGNORE_FILE="$CNF_DIR/systemd-unit-ignore.tsv"
SEND_LOG="$T/spool-send.log"

# Stub binaries
SYS_RUNNING_FILE="$T/sys_running.out"
SYS_RUNNING_RC="$T/sys_running.rc"
SYS_FAILED_FILE="$T/sys_failed.out"
SYS_FAILED_RC="$T/sys_failed.rc"
JOURNAL_LOGS_FILE="$T/journal.out"

cat > "$BIN_DIR/systemctl" << 'S_EOF'
#!/bin/bash
if [[ "$*" == *"is-system-running"* ]]; then
  cat "${SYS_RUNNING_FILE:-/dev/null}" 2>/dev/null || echo "running"
  exit "$(cat "${SYS_RUNNING_RC:-/dev/null}" 2>/dev/null || echo 0)"
elif [[ "$*" == *"--failed"* ]]; then
  cat "${SYS_FAILED_FILE:-/dev/null}" 2>/dev/null || true
  exit "$(cat "${SYS_FAILED_RC:-/dev/null}" 2>/dev/null || echo 0)"
fi
echo "systemctl stub called with $*"
exit 0
S_EOF
chmod +x "$BIN_DIR/systemctl"

cat > "$BIN_DIR/journalctl" << 'J_EOF'
#!/bin/bash
unit=""
args=("$@")
for ((i=0; i<${#args[@]}; i++)); do
  if [[ "${args[$i]}" == "-u" && $((i+1)) -lt ${#args[@]} ]]; then
    unit="${args[$((i+1))]}"
    break
  fi
done
if [[ -n "$unit" && -f "$T/journal-$unit.out" ]]; then
  cat "$T/journal-$unit.out"
elif [[ -f "${JOURNAL_LOGS_FILE:-/dev/null}" ]]; then
  cat "${JOURNAL_LOGS_FILE:-/dev/null}"
else
  echo "(journalctl default stub for $unit)"
fi
exit 0
J_EOF
chmod +x "$BIN_DIR/journalctl"

cat > "$BIN_DIR/spool-send.sh" << 'SEND_EOF'
#!/bin/bash
echo "CALL spool-send: $*" >> "${SEND_LOG:-/dev/null}"
exit 0
SEND_EOF
chmod +x "$BIN_DIR/spool-send.sh"

export PATH="$BIN_DIR:$PATH"
export SYS_RUNNING_FILE SYS_RUNNING_RC SYS_FAILED_FILE SYS_FAILED_RC JOURNAL_LOGS_FILE SEND_LOG T
export SYSTEMD_UNIT_STATE_DIR="$STATE_DIR"
export SYSTEMD_UNIT_STAMP_FILE="$STAMP_FILE"
export SYSTEMD_UNIT_IGNORE_FILE="$IGNORE_FILE"
export SYSTEMD_UNIT_ALERT_SEND_BIN="$BIN_DIR/spool-send.sh"
export SYSTEMCTL_BIN="$BIN_DIR/systemctl"
export JOURNALCTL_BIN="$BIN_DIR/journalctl"
export PROJ_PATH="$UTL_ROOT"
export DEV_BOX="PC"
unset SPOOL_AGENT_ID SYSTEMD_UNIT_ALERT_FROM SYSTEMD_UNIT_IGNORE_LOCAL_FILE
# The box-local ignore list lives in the sandbox, never the caller's config dir.
export XDG_CONFIG_HOME="$T/xdg"
LOCAL_IGNORE="$XDG_CONFIG_HOME/csi-spl/systemd-unit-ignore.tsv"
ADD_SH="$UTL_ROOT/src/bash/run/systemd-unit-ignore-add.func.sh"

# Helper to execute check
run_check() {
  local dry="${1:-1}"
  (
    # shellcheck source=/dev/null
    source "$FUNC_SH"
    DRY_RUN="$dry" do_os_systemd_unit_check
  )
}

# -----------------------------------------------------------------------------
# Case 1: Healthy system
# -----------------------------------------------------------------------------
echo "running" > "$SYS_RUNNING_FILE"
echo 0 > "$SYS_RUNNING_RC"
: > "$SYS_FAILED_FILE"
echo 0 > "$SYS_FAILED_RC"
: > "$IGNORE_FILE"
rm -f "$STAMP_FILE" "$SEND_LOG"

out=$(run_check 1 2>&1); rc=$?
if [[ $rc -eq 0 && "$out" == *"systemd units healthy: state=running, failed=0"* && ! -f "$STAMP_FILE" ]]; then
  pass "1. Healthy system exits 0 with healthy log and no stamp"
else
  fail "1. Healthy system failed (rc=$rc, out=$out)"
fi

# -----------------------------------------------------------------------------
# Case 2: Failed unit in DRY_RUN=1 (default)
# -----------------------------------------------------------------------------
echo "degraded" > "$SYS_RUNNING_FILE"
echo 1 > "$SYS_RUNNING_RC"
cat > "$SYS_FAILED_FILE" << 'CASE2_EOF'
docker.service loaded failed failed Docker Application Container Engine
CASE2_EOF
cat > "$T/journal-docker.service.out" << 'CASE2_EOF'
Oct 16 12:00:01 host dockerd[123]: panic: fatal error
Oct 16 12:00:02 host systemd[1]: docker.service: Main process exited, code=exited, status=2/INVALIDARGUMENT
Oct 16 12:00:02 host systemd[1]: docker.service: Failed with result 'exit-code'.
Oct 16 12:00:03 host systemd[1]: Failed to start Docker Application Container Engine.
Oct 16 12:00:04 host systemd[1]: docker.service: Scheduled restart job, restart counter is at 5.
CASE2_EOF
rm -f "$STAMP_FILE" "$SEND_LOG"

out=$(run_check 1 2>&1); rc=$?
if [[ $rc -eq 1 ]] && grep -q "PLAN note to orchestrator:" <<< "$out" \
   && grep -q "docker.service" <<< "$out" \
   && grep -q "panic: fatal error" <<< "$out" \
   && [[ ! -f "$STAMP_FILE" ]] && [[ ! -f "$SEND_LOG" ]]; then
  pass "2. Failed unit in DRY_RUN=1 exits 1, prints PLAN with crash logs, sends no note, writes no stamp"
else
  fail "2. Failed unit in DRY_RUN=1 failed (rc=$rc, out=$out)"
fi

# -----------------------------------------------------------------------------
# Case 3: Failed unit in DRY_RUN=0
# -----------------------------------------------------------------------------
rm -f "$STAMP_FILE" "$SEND_LOG"
out=$(run_check 0 2>&1); rc=$?
if [[ $rc -eq 1 ]] && [[ -f "$STAMP_FILE" ]] && [[ -f "$SEND_LOG" ]] \
   && grep -q "CALL spool-send:.*--from systemd-unit-health@" "$SEND_LOG" \
   && grep -q "CALL spool-send:.*--to orchestrator.*--kind note" "$SEND_LOG" \
   && grep -q "panic: fatal error" "$SEND_LOG" \
   && grep -q "^UNITS=docker.service" "$STAMP_FILE"; then
  pass "3. Failed unit in DRY_RUN=0 exits 1, sends structured spool note with default sender, writes stamp file"
else
  fail "3. Failed unit in DRY_RUN=0 failed (rc=$rc, stamp_exists=$(test -f "$STAMP_FILE" && echo 1 || echo 0))"
fi

# -----------------------------------------------------------------------------
# Case 4: Throttling by stamp file
# -----------------------------------------------------------------------------
: > "$SEND_LOG"
out=$(run_check 0 2>&1); rc=$?
if [[ $rc -eq 1 ]] && [[ ! -s "$SEND_LOG" ]] \
   && grep -q "alert throttled by" <<< "$out"; then
  pass "4. Throttling suppresses duplicate spool note while unit is still failed"
else
  fail "4. Throttling failed (rc=$rc, out=$out, send_lines=$(wc -l < "$SEND_LOG" 2>/dev/null || echo 0))"
fi

# -----------------------------------------------------------------------------
# Case 5: Alert unthrottled on timeout
# -----------------------------------------------------------------------------
: > "$SEND_LOG"
# Set stamp file mtime to 2500 seconds ago (older than throttle 1800s)
past_time=$(( $(date +%s) - 2500 ))
touch -d "@$past_time" "$STAMP_FILE"
out=$(run_check 0 2>&1); rc=$?
if [[ $rc -eq 1 ]] && [[ -s "$SEND_LOG" ]] \
   && grep -q "CALL spool-send:" "$SEND_LOG"; then
  pass "5. Alert fires again once throttle duration has expired"
else
  fail "5. Alert unthrottled on timeout failed (rc=$rc, out=$out)"
fi

# -----------------------------------------------------------------------------
# Case 6: Alert unthrottled when NEW unit fails
# -----------------------------------------------------------------------------
# Current stamp file only has docker.service. Now cron.service also fails.
cat > "$SYS_FAILED_FILE" << 'CASE6_EOF'
docker.service loaded failed failed Docker Application Container Engine
cron.service   loaded failed failed Regular background program processing daemon
CASE6_EOF
cat > "$T/journal-cron.service.out" << 'CASE6_EOF'
Oct 16 12:05:01 host cron[567]: (CRON) STARTUP (fork ok)
Oct 16 12:05:02 host cron[567]: (CRON) DEATH (can't lock /var/run/crond.pid)
CASE6_EOF
: > "$SEND_LOG"
# Set stamp file timestamp to fresh (0 seconds ago)
touch "$STAMP_FILE"
out=$(run_check 0 2>&1); rc=$?
if [[ $rc -eq 1 ]] && [[ -s "$SEND_LOG" ]] \
   && grep -q "cron.service" "$SEND_LOG" \
   && grep -q "^UNITS=docker.service cron.service" "$STAMP_FILE"; then
  pass "6. Alert fires immediately when new failed unit is detected, even within throttle window"
else
  fail "6. Alert unthrottled on new failure failed (rc=$rc, out=$out)"
fi

# -----------------------------------------------------------------------------
# Case 7: Explicit ignore list (cnf/systemd-unit-ignore.tsv)
# -----------------------------------------------------------------------------
cat > "$SYS_FAILED_FILE" << 'CASE7_EOF'
docker.service loaded failed failed Docker Application Container Engine
CASE7_EOF
cat > "$IGNORE_FILE" << 'CASE7_EOF'
# Ignored units
docker.service	known test failure
CASE7_EOF
rm -f "$STAMP_FILE" "$SEND_LOG"
out=$(run_check 0 2>&1); rc=$?
if [[ $rc -eq 0 ]] && [[ ! -f "$SEND_LOG" ]] \
   && grep -q "systemd units healthy" <<< "$out"; then
  pass "7. Ignored unit in cnf/systemd-unit-ignore.tsv emits 0 false alerts and exits 0"
else
  fail "7. Ignore list failed (rc=$rc, out=$out)"
fi

# -----------------------------------------------------------------------------
# Case 8: Mixed units (some ignored, some failed)
# -----------------------------------------------------------------------------
cat > "$SYS_FAILED_FILE" << 'CASE8_EOF'
docker.service loaded failed failed Docker Application Container Engine
cron.service   loaded failed failed Regular background program processing daemon
CASE8_EOF
cat > "$IGNORE_FILE" << 'CASE8_EOF'
docker.service
CASE8_EOF
cat > "$T/journal-cron.service.out" << 'CASE8_EOF'
Oct 16 12:05:01 host cron[567]: (CRON) STARTUP (fork ok)
Oct 16 12:05:02 host cron[567]: (CRON) DEATH (can't lock /var/run/crond.pid)
CASE8_EOF
rm -f "$STAMP_FILE" "$SEND_LOG"
out=$(run_check 0 2>&1); rc=$?
if [[ $rc -eq 1 ]] && [[ -s "$SEND_LOG" ]] \
   && grep -q "cron.service" "$SEND_LOG" \
   && ! grep -q "docker.service" "$SEND_LOG"; then
  pass "8. Mixed units alert only on unignored failed unit"
else
  fail "8. Mixed units failed (rc=$rc, out=$out)"
fi

# -----------------------------------------------------------------------------
# Case 9: System recovery clears stamp file
# -----------------------------------------------------------------------------
touch "$STAMP_FILE"
: > "$SYS_FAILED_FILE"
echo "running" > "$SYS_RUNNING_FILE"
echo 0 > "$SYS_RUNNING_RC"
: > "$IGNORE_FILE"
out=$(run_check 0 2>&1); rc=$?
if [[ $rc -eq 0 ]] && [[ ! -f "$STAMP_FILE" ]]; then
  pass "9. Healthy system in DRY_RUN=0 clears existing stamp file"
else
  fail "9. System recovery stamp cleanup failed (rc=$rc, stamp_exists=$(test -f "$STAMP_FILE" && echo 1 || echo 0))"
fi

# -----------------------------------------------------------------------------
# Case 10: Bullet glyph parsing in systemctl output
# -----------------------------------------------------------------------------
echo "degraded" > "$SYS_RUNNING_FILE"
echo 1 > "$SYS_RUNNING_RC"
cat > "$SYS_FAILED_FILE" << 'CASE10_EOF'
● custom-daemon.service loaded failed failed Custom Internal Daemon
CASE10_EOF
rm -f "$STAMP_FILE" "$SEND_LOG"
out=$(run_check 1 2>&1); rc=$?
if [[ $rc -eq 1 ]] && grep -q "custom-daemon.service" <<< "$out"; then
  pass "10. Bullet glyph '●' in systemctl output parsed cleanly"
else
  fail "10. Bullet glyph parsing failed (rc=$rc, out=$out)"
fi

# -----------------------------------------------------------------------------
# Case 11: Invocation via csi-spl-utl ./run harness
# -----------------------------------------------------------------------------
echo "running" > "$SYS_RUNNING_FILE"
echo 0 > "$SYS_RUNNING_RC"
: > "$SYS_FAILED_FILE"
out=$(cd "$UTL_ROOT" && DRY_RUN=1 ./run -a do_os_systemd_unit_check 2>&1); rc=$?
if [[ $rc -eq 0 ]] && grep -q "systemd units healthy" <<< "$out"; then
  pass "11. Invocation via csi-spl-utl ./run -a do_os_systemd_unit_check succeeds"
else
  fail "11. Invocation via ./run failed (rc=$rc, out=$out)"
fi

# -----------------------------------------------------------------------------
# Case 12: Failed send does not write stamp file
# -----------------------------------------------------------------------------
echo "degraded" > "$SYS_RUNNING_FILE"
echo 1 > "$SYS_RUNNING_RC"
cat > "$SYS_FAILED_FILE" << 'CASE12_EOF'
docker.service loaded failed failed Docker Application Container Engine
CASE12_EOF
cat > "$BIN_DIR/failing-send.sh" << 'FAIL_SEND_EOF'
#!/bin/bash
exit 1
FAIL_SEND_EOF
chmod +x "$BIN_DIR/failing-send.sh"
rm -f "$STAMP_FILE" "$SEND_LOG"

out=$(SYSTEMD_UNIT_ALERT_SEND_BIN="$BIN_DIR/failing-send.sh" run_check 0 2>&1); rc=$?
if [[ $rc -eq 1 ]] && [[ ! -f "$STAMP_FILE" ]] && grep -q "failed to send spool note" <<< "$out"; then
  pass "12. Failed send logs failure and does not write stamp file"
else
  fail "12. Failed send stamp prevention failed (rc=$rc, stamp_exists=$(test -f "$STAMP_FILE" && echo 1 || echo 0))"
fi

# -----------------------------------------------------------------------------
# Case 13: Sender identity respects SPOOL_AGENT_ID when provided
# -----------------------------------------------------------------------------
echo "degraded" > "$SYS_RUNNING_FILE"
echo 1 > "$SYS_RUNNING_RC"
cat > "$SYS_FAILED_FILE" << 'CASE13_EOF'
docker.service loaded failed failed Docker Application Container Engine
CASE13_EOF
rm -f "$STAMP_FILE" "$SEND_LOG"
out=$(SPOOL_AGENT_ID="a-999" run_check 0 2>&1); rc=$?
if [[ $rc -eq 1 ]] && grep -q "CALL spool-send:.*--from a-999" "$SEND_LOG"; then
  pass "13. Sender identity respects SPOOL_AGENT_ID when present"
else
  fail "13. SPOOL_AGENT_ID sender override failed (rc=$rc, out=$out)"
fi

# -----------------------------------------------------------------------------
# Case 14: Box-local ignore file, read when SYSTEMD_UNIT_IGNORE_FILE is unset
# -----------------------------------------------------------------------------
echo "degraded" > "$SYS_RUNNING_FILE"
echo 1 > "$SYS_RUNNING_RC"
cat > "$SYS_FAILED_FILE" << 'CASE14_EOF'
example-desktop.service loaded failed failed Example desktop service
CASE14_EOF
mkdir -p "$(dirname "$LOCAL_IGNORE")"
printf '# box-local\nexample-desktop.service\tdesktop service, not fleet\n' > "$LOCAL_IGNORE"
rm -f "$STAMP_FILE" "$SEND_LOG"
out=$(SYSTEMD_UNIT_IGNORE_FILE='' run_check 0 2>&1); rc=$?
if [[ $rc -eq 0 ]] && [[ ! -f "$SEND_LOG" ]] \
   && grep -qF "ignoring failed unit example-desktop.service (present in $LOCAL_IGNORE)" <<< "$out"; then
  pass "14. A unit in the box-local ignore file raises no alert and exits 0"
else
  fail "14. Box-local ignore file failed (rc=$rc, out=$out)"
fi

# -----------------------------------------------------------------------------
# Case 15: An unlisted failed unit next to a box-local one still alerts
# -----------------------------------------------------------------------------
cat > "$SYS_FAILED_FILE" << 'CASE15_EOF'
example-desktop.service loaded failed failed Example desktop service
cron.service   loaded failed failed Regular background program processing daemon
CASE15_EOF
rm -f "$STAMP_FILE" "$SEND_LOG"
out=$(SYSTEMD_UNIT_IGNORE_FILE='' run_check 0 2>&1); rc=$?
if [[ $rc -eq 1 ]] && grep -q "cron.service" "$SEND_LOG" 2>/dev/null \
   && ! grep -q "example-desktop.service" "$SEND_LOG" \
   && grep -q "^UNITS=cron.service$" "$STAMP_FILE"; then
  pass "15. An unlisted failed unit still alerts, without the box-local ignored one"
else
  fail "15. Unlisted unit next to a box-local one failed (rc=$rc, out=$out)"
fi

# -----------------------------------------------------------------------------
# Case 16: Red control: a loader that skips the box-local file alerts on case 14
# -----------------------------------------------------------------------------
RED_DIR="$T/red/run"
mkdir -p "$RED_DIR"
cp "$ADD_SH" "$RED_DIR/"
grep -v 'files+=("$(systemd_unit_ignore_local_file)")' "$FUNC_SH" > "$RED_DIR/systemd-unit-health.func.sh"
cat > "$SYS_FAILED_FILE" << 'CASE16_EOF'
example-desktop.service loaded failed failed Example desktop service
CASE16_EOF
rm -f "$STAMP_FILE" "$SEND_LOG"
out=$(SYSTEMD_UNIT_IGNORE_FILE='' bash -c 'spl_box_name() { echo PC; }; source "$1"; DRY_RUN=0 do_os_systemd_unit_check' _ "$RED_DIR/systemd-unit-health.func.sh" 2>&1); rc=$?
if ! cmp -s "$FUNC_SH" "$RED_DIR/systemd-unit-health.func.sh" \
   && [[ $rc -eq 1 ]] && grep -q "example-desktop.service" "$SEND_LOG" 2>/dev/null; then
  pass "16. Red control: without the box-local path the same unit alerts (the case 14 check can go red)"
else
  fail "16. Red control did not go red (rc=$rc, out=$out)"
fi

# -----------------------------------------------------------------------------
# Case 17: SYSTEMD_UNIT_IGNORE_FILE replaces the box-local file
# -----------------------------------------------------------------------------
printf 'other.service\n' > "$IGNORE_FILE"
rm -f "$STAMP_FILE" "$SEND_LOG"
out=$(run_check 0 2>&1); rc=$?
if [[ $rc -eq 1 ]] && grep -q "example-desktop.service" "$SEND_LOG" 2>/dev/null; then
  pass "17. SYSTEMD_UNIT_IGNORE_FILE replaces the defaults: the box-local unit alerts again"
else
  fail "17. SYSTEMD_UNIT_IGNORE_FILE override failed (rc=$rc, out=$out)"
fi
: > "$IGNORE_FILE"

# -----------------------------------------------------------------------------
# Case 18: do_systemd_unit_ignore_add: dry run, write, idempotent, $HOME default
# -----------------------------------------------------------------------------
# shellcheck source=/dev/null
run_add() { ( source "$ADD_SH"; do_systemd_unit_ignore_add ); }
ADD_HOME="$T/add-home"
ADD_FILE="$ADD_HOME/.config/csi-spl/systemd-unit-ignore.tsv"
mkdir -p "$ADD_HOME"
out_dry=$(env -u XDG_CONFIG_HOME HOME="$ADD_HOME" UNIT=example-desktop.service REASON="desktop service" bash -c "$(declare -f run_add); ADD_SH='$ADD_SH' run_add" 2>&1); rc_dry=$?
out_w1=$(env -u XDG_CONFIG_HOME HOME="$ADD_HOME" UNIT=example-desktop.service REASON=$'desktop\tservice, not fleet ' DRY_RUN=0 bash -c "$(declare -f run_add); ADD_SH='$ADD_SH' run_add" 2>&1); rc_w1=$?
out_w2=$(env -u XDG_CONFIG_HOME HOME="$ADD_HOME" UNIT=example-desktop.service DRY_RUN=0 bash -c "$(declare -f run_add); ADD_SH='$ADD_SH' run_add" 2>&1); rc_w2=$?
want=$'example-desktop.service\tdesktop service, not fleet'
if [[ $rc_dry -eq 0 ]] && grep -qF "PLAN append to $ADD_FILE" <<< "$out_dry" && [[ $rc_w1 -eq 0 ]] \
   && [[ $rc_w2 -eq 0 ]] && grep -q "already in $ADD_FILE: nothing to add" <<< "$out_w2" \
   && [[ "$(cat "$ADD_FILE")" == "$want" ]] && [[ "$(stat -c %a "$ADD_FILE")" == "644" ]] \
   && grep -qF "$want" <<< "$out_w2"; then
  pass "18. The add action: dry run plans only, DRY_RUN=0 writes one 0644 line under \$HOME/.config, a second add is a no-op, the file is printed"
else
  fail "18. The add action failed (dry=$rc_dry w1=$rc_w1 w2=$rc_w2, file=$(cat "$ADD_FILE" 2>/dev/null), out=$out_dry $out_w1 $out_w2)"
fi
# A dry run before the first write must not have created the file: checked on a fresh home.
out=$(env -u XDG_CONFIG_HOME HOME="$T/dry-home" UNIT=example-desktop.service bash -c "$(declare -f run_add); ADD_SH='$ADD_SH' run_add" 2>&1); rc=$?
if [[ $rc -eq 0 && ! -e "$T/dry-home/.config/csi-spl/systemd-unit-ignore.tsv" ]] && grep -q "does not exist yet" <<< "$out"; then
  pass "18b. The add action in dry run writes nothing"
else
  fail "18b. Dry run wrote something (rc=$rc, out=$out)"
fi
# A last line without its newline is not glued to the new unit.
printf 'first.service' > "$ADD_FILE"
out=$(env -u XDG_CONFIG_HOME HOME="$ADD_HOME" UNIT=second.service DRY_RUN=0 bash -c "$(declare -f run_add); ADD_SH='$ADD_SH' run_add" 2>&1); rc=$?
if [[ $rc -eq 0 && "$(cat "$ADD_FILE")" == $'first.service\nsecond.service' ]]; then
  pass "18c. The add action ends an unterminated last line before it appends"
else
  fail "18c. Unterminated last line failed (rc=$rc, file=$(cat "$ADD_FILE"))"
fi

# -----------------------------------------------------------------------------
# Case 19: the add action refuses a value that is not one unit name
# -----------------------------------------------------------------------------
BAD_FILE="$T/bad/systemd-unit-ignore.tsv"
c19_ok=1
for bad in "" "example-desktop" "example-desktop.servicex" "xexample-desktop.service;rm" "a b.service" \
           $'example-desktop.service\n' $'other.service\nexample-desktop.service' "'example-desktop.service'" \
           "example-desktop.service other.service" "../example-desktop.service"; do
  out=$(SYSTEMD_UNIT_IGNORE_LOCAL_FILE="$BAD_FILE" UNIT="$bad" DRY_RUN=0 run_add 2>&1); rc=$?
  if [[ $rc -ne 2 ]] || ! grep -q "ERROR UNIT must be one systemd unit name" <<< "$out"; then
    c19_ok=0; echo "  case 19: accepted UNIT=[$bad] rc=$rc"
  fi
done
for good in "example-desktop.service" "getty@tty1.service" "dev-disk-by\\x2duuid.swap" "user-1000.slice"; do
  out=$(SYSTEMD_UNIT_IGNORE_LOCAL_FILE="$BAD_FILE" UNIT="$good" run_add 2>&1); rc=$?
  [[ $rc -eq 0 ]] || { c19_ok=0; echo "  case 19: refused UNIT=[$good] rc=$rc"; }
done
if [[ $c19_ok -eq 1 && ! -e "$BAD_FILE" ]]; then
  pass "19. The add action refuses every value that is not one unit name (exit 2) and writes nothing"
else
  fail "19. The add action's unit name check failed"
fi

# -----------------------------------------------------------------------------
# Case 20: add via ./run, then the check ignores the unit (end to end)
# -----------------------------------------------------------------------------
E2E_XDG="$T/e2e-xdg"
cat > "$SYS_FAILED_FILE" << 'CASE20_EOF'
example-desktop.service loaded failed failed Example desktop service
CASE20_EOF
rm -f "$STAMP_FILE" "$SEND_LOG"
out_add=$(cd "$UTL_ROOT" && XDG_CONFIG_HOME="$E2E_XDG" UNIT=example-desktop.service DRY_RUN=0 ./run -a do_systemd_unit_ignore_add 2>&1); rc_add=$?
out=$(XDG_CONFIG_HOME="$E2E_XDG" SYSTEMD_UNIT_IGNORE_FILE='' run_check 0 2>&1); rc=$?
if [[ $rc_add -eq 0 && $rc -eq 0 ]] && [[ ! -f "$SEND_LOG" ]] \
   && [[ "$(cat "$E2E_XDG/csi-spl/systemd-unit-ignore.tsv")" == "example-desktop.service" ]]; then
  pass "20. ./run -a do_systemd_unit_ignore_add, then the check raises no alert for that unit"
else
  fail "20. End to end failed (add=$rc_add check=$rc, out=$out_add $out)"
fi

# -----------------------------------------------------------------------------
# Case 21: the add action on an unwritable dir fails fast and writes nothing
# -----------------------------------------------------------------------------
RO_DIR="$T/ro"
mkdir -p "$RO_DIR"
chmod 0555 "$RO_DIR"
out=$(SYSTEMD_UNIT_IGNORE_LOCAL_FILE="$RO_DIR/sub/systemd-unit-ignore.tsv" UNIT=example-desktop.service DRY_RUN=0 run_add 2>&1); rc=$?
out2=$(SYSTEMD_UNIT_IGNORE_LOCAL_FILE="$RO_DIR/systemd-unit-ignore.tsv" UNIT=example-desktop.service DRY_RUN=0 run_add 2>&1); rc2=$?
chmod 0755 "$RO_DIR"
if [[ $(id -u) -eq 0 ]]; then
  pass "21. skipped as root: a 0555 dir is writable to root"
elif [[ $rc -eq 1 && $rc2 -eq 1 ]] && grep -q "ERROR cannot create the dir" <<< "$out" \
   && grep -q "ERROR cannot write" <<< "$out2" && [[ -z "$(ls -A "$RO_DIR")" ]]; then
  pass "21. The add action on an unwritable dir exits 1 with an ERROR and writes nothing"
else
  fail "21. Unwritable dir failed (rc=$rc rc2=$rc2, out=$out $out2)"
fi

echo "=========================================="
echo "systemd-unit-health: $fails failure(s)"
echo "=========================================="
[[ "$fails" -eq 0 ]]
